"""
services/live_activity_push.py
------------------------------
Delivery for the Sixes lock screen
(docs/design-review/handoff-sixes-lock/SPEC.md).

**This cannot go through FCM.**  A Live Activity update is its own APNs push
type — `apns-push-type: liveactivity`, addressed to a topic suffixed
`.push-type.liveactivity`, carrying a `content-state` rather than a
notification — and Firebase offers no way to set those.  So this is a direct
APNs client, and the only part of the notification stack that is.

Pluggable like `services.push`, and for the same reason:

  * `console` (default / dev) — logs what it would send, sends nothing.
  * `apns`                    — signs an ES256 provider token and posts over
                                HTTP/2.  Requires APNS_* env; see below.

Nothing here raises into the caller.  A lock screen that stops updating is a
lock screen that is merely stale; a scoring request that fails because of one
is a real problem.

Configuration
-------------
    LIVE_ACTIVITY_BACKEND   'console' | 'apns'
    APNS_KEY_ID             the 10-character Key ID of the .p8
    APNS_TEAM_ID            the 10-character Apple team id
    APNS_KEY_PATH           path to AuthKey_XXXXXXXXXX.p8  (use this locally —
                            the .env reader is line-based and cannot hold a
                            multi-line value)
    APNS_KEY_P8             the key's contents  (use this on Railway, whose
                            variables do hold newlines)
    APNS_BUNDLE_ID          defaults to us.lipkin.golfapp
    APNS_SANDBOX            '1' for builds installed by Xcode / `flutter run`.
                            TestFlight and the App Store are production.

The sandbox flag is the single most common reason a correct-looking push
vanishes: a development build's token is only valid against the sandbox host,
and the production host answers `BadDeviceToken` for it.
"""
import json
import logging
import os
import time

from django.conf import settings

logger = logging.getLogger(__name__)

# How long a board stays believable without a new score.  A foursome plays a
# hole in about fifteen minutes, so an hour is three holes — long enough to sit
# through the halfway house, short enough that an abandoned round starts
# admitting it rather than showing yesterday's match all evening.
#
# iOS will not remove the activity at this point; it flips `context.isStale`,
# and the view fades and says "No scores in a while".  Removal is still the
# eight-hour system cap, or the app ending it on round sign.
STALE_AFTER = 60 * 60

# How long a start push stands before the same phone is asked again.
# Long enough that scoring a hole every few minutes never re-asks, short
# enough that a phone which was genuinely off at the tee still gets a board
# during the round.
from datetime import timedelta as _timedelta
START_PUSH_COOLDOWN = _timedelta(minutes=15)

# The Swift type that conforms to ActivityAttributes, by name.  A push-to-start
# payload carries this string and iOS matches it against the conformer, so it is
# part of the wire protocol rather than an implementation detail: renaming the
# struct without changing it here means every start push is accepted by Apple
# and then silently dropped on the phone.
#
# Still `Sixes...` because that is what the struct is called.  It has served the
# Rabbit, Nassau and Skins boards since they were built -- the card is one
# layout with a `kind` discriminator, not four -- and renaming it is an Xcode
# project change (target, files, bundle) worth doing on its own rather than
# folded into a wire format.
ATTRIBUTES_TYPE = 'SixesActivityAttributes'

_PROD_HOST    = 'https://api.push.apple.com'
_SANDBOX_HOST = 'https://api.sandbox.push.apple.com'

# Apple rejects a provider token older than an hour and refuses one minted more
# than once every 20 minutes, so it is cached and refreshed well inside both.
_TOKEN_TTL = 45 * 60

_jwt_cache = {'token': None, 'issued': 0.0}


# --------------------------------------------------------------------------
# Configuration
# --------------------------------------------------------------------------

def is_enabled() -> bool:
    """The one switch for the whole feature, off unless set.

    Gates the STATE ENDPOINT as well as delivery, and that is the point.  
    Switching off only the sender would leave phones raising activities that
    then never move — a board frozen at the third hole is worse than no board,
    because it reads as broken rather than absent.  Off here means no phone
    ever starts one, so nothing needs taking down when it flips.

    Deliberately not derived from whether a key happens to be configured:
    going live should be a decision someone made, not a side effect of
    credentials existing.
    """
    return (os.environ.get('LIVE_ACTIVITY_ENABLED', '') or '').lower() \
        in ('1', 'true', 'yes')


def _backend() -> str:
    return getattr(settings, 'LIVE_ACTIVITY_BACKEND', None) \
        or os.environ.get('LIVE_ACTIVITY_BACKEND', 'console')


def _bundle_id() -> str:
    return os.environ.get('APNS_BUNDLE_ID', 'us.lipkin.golfapp')


def _host() -> str:
    return _SANDBOX_HOST if os.environ.get('APNS_SANDBOX') in ('1', 'true') \
        else _PROD_HOST


def _private_key() -> str | None:
    """The .p8 contents, from a path locally or the value itself on Railway."""
    path = os.environ.get('APNS_KEY_PATH')
    if path:
        try:
            with open(path) as fh:
                return fh.read()
        except OSError:
            logger.error('live_activity_push: cannot read APNS_KEY_PATH=%s',
                         path)
            return None
    return os.environ.get('APNS_KEY_P8') or None


def is_configured() -> bool:
    """True when a real send could succeed.  Checked by the management command
    so a misconfiguration reads as one line rather than a silent no-op."""
    return bool(_private_key()
                and os.environ.get('APNS_KEY_ID')
                and os.environ.get('APNS_TEAM_ID'))


# --------------------------------------------------------------------------
# Provider token
# --------------------------------------------------------------------------

def _provider_token():  # pragma: no cover - needs creds
    now = time.time()
    if _jwt_cache['token'] and now - _jwt_cache['issued'] < _TOKEN_TTL:
        return _jwt_cache['token']

    import jwt  # PyJWT[crypto]
    key = _private_key()
    if not key:
        return None
    token = jwt.encode(
        {'iss': os.environ['APNS_TEAM_ID'], 'iat': int(now)},
        key,
        algorithm='ES256',
        headers={'kid': os.environ['APNS_KEY_ID']},
    )
    _jwt_cache['token']  = token
    _jwt_cache['issued'] = now
    return token


# --------------------------------------------------------------------------
# Delivery
# --------------------------------------------------------------------------

def _apns_payload(state, *, event='update', dismiss_after=None,
                  alert=None) -> dict:
    """The `aps` envelope Apple expects for a Live Activity.

    `timestamp` is not decoration: iOS uses it to discard a push that arrives
    out of order, which on a golf course is routine rather than exotic.
    """
    now = int(time.time())
    aps = {
        'timestamp'     : now,
        'event'         : event,
        'content-state' : state,
    }
    if event == 'update':
        # Refreshed on every score, so the clock restarts whenever the group is
        # still playing and only runs out when they have genuinely stopped.
        aps['stale-date'] = now + STALE_AFTER
    if event == 'end':
        # A few minutes on the lock screen after the round is signed, then it
        # takes itself away.
        aps['dismissal-date'] = int(time.time() + (dismiss_after or 5 * 60))
    if alert:
        # **The only updates in the set that make a sound.** Everything else
        # moves the board silently, because a push for something the reader
        # watched happen is a phone telling him what he already knows. The two
        # that ring are cup-wide events landing in a group an hour away — see
        # services/live_activity_cup_push.py.
        aps['alert'] = {'title': alert.get('title', ''),
                        'body': alert.get('body', '')}
    return {'aps': aps}


def _apns_start_payload(state, *, round_id, course_name,
                        alert_body='Your match is under way.') -> dict:
    """The `aps` envelope for a push-to-start.

    Three things separate this from an update and every one of them is a
    silent failure if it is wrong:

      * `attributes-type` must be the Swift type's name EXACTLY.  Apple matches
        the string against the ActivityAttributes conformer; a mismatch is
        accepted by APNs and then dropped on the phone, which looks precisely
        like a push that never arrived.
      * `attributes` is the non-changing half of the activity — the fields the
        app passes to `Activity.request` when it starts one locally.  It must
        decode into that struct or the phone drops it just as quietly.
      * `alert` is required.  A start push raises UI without the app running,
        so iOS insists on something it could show; without it Apple rejects
        the push outright.
    """
    now = int(time.time())
    return {
        'aps': {
            'timestamp'       : now,
            'event'           : 'start',
            'content-state'   : state,
            'stale-date'      : now + STALE_AFTER,
            'attributes-type' : ATTRIBUTES_TYPE,
            'attributes'      : {
                'roundId'    : round_id,
                'courseName' : course_name or '',
            },
            'alert': {
                'title' : 'Halved',
                'body'  : alert_body,
            },
        }
    }


def send_start(start_token: str, state: dict, *, round_id, course_name,
               alert_body='Your match is under way.') -> bool:
    """Raise an activity on a phone that has not started one.  Never raises."""
    backend = _backend()
    payload = _apns_start_payload(state, round_id=round_id,
                                  course_name=course_name,
                                  alert_body=alert_body)
    try:
        if backend == 'apns':
            return _send_apns(start_token, payload)
        return _send_console(start_token, payload)
    except Exception:  # pragma: no cover - defensive
        logger.exception('live_activity_push: start send failed (%s)', backend)
        return False


def send_state(device_token: str, state: dict, *, event='update',
               alert=None) -> bool:
    """Push one activity state to one token.  Returns True if Apple took it.

    Never raises: the caller is a scoring request.
    """
    backend = _backend()
    payload = _apns_payload(state, event=event, alert=alert)
    try:
        if backend == 'apns':
            return _send_apns(device_token, payload)
        return _send_console(device_token, payload)
    except Exception:  # pragma: no cover - defensive
        logger.exception('live_activity_push: send failed (%s)', backend)
        return False


def _send_console(device_token, payload) -> bool:
    logger.info('[live-activity:console] → %s…\n%s',
                device_token[:12], json.dumps(payload, indent=2))
    return True


def _headers(provider_token: str) -> dict:
    """Split out from the send so the two strings that silently break delivery
    are testable without an Apple key."""
    return {
        'authorization' : f'bearer {provider_token}',
        'apns-push-type': 'liveactivity',
        # The activity topic is the bundle id with this suffix.  The bare
        # bundle id is the APP's topic and Apple rejects it here — which is
        # the failure that looks exactly like a working push that never lands.
        'apns-topic'    : f'{_bundle_id()}.push-type.liveactivity',
        'apns-priority' : '10',
    }


_client = None


def _http():  # pragma: no cover - needs creds
    """One long-lived HTTP/2 client, reused across pushes.

    This matters more than it looks.  The sends happen inside the score-post
    request, one per golfer in the group, and a fresh client per send means a
    fresh TLS and HTTP/2 handshake per send — four of them, sequentially, in
    front of the golfer waiting for their score to save.  APNs is built to be
    held open and multiplexed, so holding one connection turns four handshakes
    into four frames on a socket that is already warm.
    """
    global _client
    if _client is None:
        import httpx  # httpx[http2] — APNs is HTTP/2 only
        _client = httpx.Client(
            http2=True,
            timeout=httpx.Timeout(5.0, connect=3.0),
            limits=httpx.Limits(max_keepalive_connections=4),
        )
    return _client


def _send_apns(device_token, payload) -> bool:  # pragma: no cover - needs creds
    token = _provider_token()
    if token is None:
        logger.error('live_activity_push: LIVE_ACTIVITY_BACKEND=apns but no '
                     'APNS key configured')
        return False

    resp = _http().post(f'{_host()}/3/device/{device_token}',
                        headers=_headers(token),
                        content=json.dumps(payload))
    _record_start_result(device_token, payload, resp)
    if resp.status_code == 200:
        # **Log the ACCEPTED ones too.** Failures have always been logged and
        # dead tokens dropped, so a push that Apple rejects is already
        # visible. The case we could not see is the one actually happening:
        # seventeen phones are sent a start push on every cooldown lapse,
        # Apple takes it, and no activity ever registers — so the push is
        # accepted and discarded on the device. Without the apns-id there is
        # nothing to carry to Apple and no way to tell "delivered and
        # ignored" from "never sent".
        #
        # INFO, and only the token prefix: this runs once per recipient per
        # push, and a full device token in a log is a credential.
        logger.info('live_activity_push: APNs 200 %s… apns-id=%s push-type=%s',
                    device_token[:12],
                    resp.headers.get('apns-id', '?'),
                    payload.get('aps', {}).get('event', 'update'))
        return True
    logger.error('live_activity_push: APNs %s for %s… — %s',
                 resp.status_code, device_token[:12], resp.text)
    _forget_dead_token(device_token, resp)
    return False


def _record_start_result(device_token, payload, resp) -> None:  # pragma: no cover
    """Keep what Apple answered to the last START push on the token's row.

    Only start pushes, which are rare; an update goes to a different token. A
    row Apple calls dead is deleted straight after, so a rejection is also in
    the log with its reason."""
    if payload.get('aps', {}).get('event') != 'start':
        return
    try:
        reason = ''
        if resp.status_code != 200:
            try:
                reason = (resp.json() or {}).get('reason', '')
            except Exception:
                reason = ''
        from django.utils import timezone
        from tournament.models import LiveActivityStartToken
        LiveActivityStartToken.objects.filter(token=device_token).update(
            last_push_status=resp.status_code, last_push_reason=reason[:60],
            last_push_at=timezone.now())
    except Exception:
        logger.exception('live_activity_push: could not record a start result')


# Apple's way of saying "this address will never work again".
_DEAD_REASONS = {'BadDeviceToken', 'Unregistered', 'DeviceTokenNotForTopic',
                 'ExpiredToken'}


def _forget_dead_token(device_token, resp) -> None:  # pragma: no cover
    """Drop a token Apple has told us is dead.

    Not merely tidiness.  `push_start_to_absent` reads the update-token table
    to decide who is ALREADY carrying a card, so one stale row silently
    blocks that phone from ever being sent another board for that round —
    the golfer dismisses the card once and never sees one again.
    """
    try:
        reason = (resp.json() or {}).get('reason', '')
    except Exception:
        reason = ''
    if resp.status_code != 410 and reason not in _DEAD_REASONS:
        return
    try:
        from tournament.models import (LiveActivityStartToken,
                                       LiveActivityToken)
        # One of the two owns it; the tokens are distinct addresses.
        n = (LiveActivityToken.objects.filter(token=device_token).delete()[0]
             + LiveActivityStartToken.objects
               .filter(token=device_token).delete()[0])
        if n:
            logger.info('live_activity_push: dropped %s dead token(s) — %s',
                        n, reason or resp.status_code)
    except Exception:
        logger.exception('live_activity_push: could not drop a dead token')


# --------------------------------------------------------------------------
# The round-level entry point
# --------------------------------------------------------------------------

def push_start_to_absent(round_obj) -> int:
    """Raise the board on the phones that have not raised one themselves.

    This is the half the feature was missing.  An activity can only be started
    locally by `Activity.request`, which needs the app in the foreground — so
    the only golfer who ever got a lock screen was the one posting scores, and
    he is the one man in the group holding the phone anyway.  Everyone whose
    round it equally is got nothing.

    Sends to every recipient who has a start token and is NOT already running
    an activity for this round.  Skipping the ones already running is what
    keeps a second card off the scorer's lock screen; iOS would happily show
    two.

    Returns the number Apple accepted.  Never raises: the caller is a scoring
    request.
    """
    if not is_enabled():
        return 0

    from services.live_activity_registry import activity_state, board_recipients
    from tournament.models import (LiveActivityStartPush, LiveActivityStartToken,
                                   LiveActivityToken)

    recipients = board_recipients(round_obj)
    if not recipients:
        return 0

    # Already has a card for this round -> a start push would duplicate it.
    running = set(LiveActivityToken.objects
                  .filter(round=round_obj, user_id__in=recipients)
                  .values_list('user_id', flat=True))

    # Asked recently -> leave it alone.  This runs on every score, and a phone
    # takes several seconds to register the update token that puts it in
    # `running`; without this, every hole scored in that gap sent ANOTHER start
    # push, and a start push cannot see what is already on the lock screen, so
    # each one raised another card.
    from django.utils import timezone
    fresh = timezone.now() - START_PUSH_COOLDOWN
    asked = set(LiveActivityStartPush.objects
                .filter(round=round_obj, user_id__in=recipients,
                        sent_at__gte=fresh)
                .values_list('user_id', flat=True))

    absent = recipients - running - asked
    if not absent:
        return 0

    rows = list(LiveActivityStartToken.objects
                .filter(user_id__in=absent).select_related('user'))
    if not rows:
        return 0

    # **The conversion line.** A start push that works raises a card, after
    # which that phone has a `LiveActivityToken` and is served by
    # `push_round` instead — so `absent` should SHRINK round over round. It
    # has not: the same seventeen are pushed every cooldown lapse. Logging
    # the two counts together is what makes that visible without a database
    # query, and tells the next reader whether a fix worked.
    logger.info('live_activity_push: round %s start-push — %s running, '
                '%s absent, %s have a start token',
                round_obj.id, len(running), len(absent), len(rows))

    course_name = getattr(getattr(round_obj, 'course', None), 'name', '') or ''

    sent = 0
    for row in rows:
        try:
            state = activity_state(round_obj, row.user)
            if not state:
                continue
            if send_start(row.token, state,
                          round_id=round_obj.id, course_name=course_name):
                sent += 1
                # Recorded on SEND, not on success of the whole batch: one
                # phone per row, and a second device for the same user should
                # not re-arm the cooldown for the first.
                LiveActivityStartPush.objects.update_or_create(
                    round=round_obj, user_id=row.user_id)
        except Exception:  # pragma: no cover - one bad row never stops the rest
            logger.exception('live_activity_push: start round %s user %s',
                             round_obj.id, row.user_id)
    return sent


def _player_alert(round_obj, user, per_player):
    """The alert keyed to this user's golfer, if any."""
    from services.live_activity_registry import foursome_for, primary_game
    _, pid = foursome_for(round_obj, user, primary_game(round_obj))
    return per_player.get(pid) if pid is not None else None


def push_round(round_obj, *, final=False) -> int:
    """Send the current board to every activity registered for this round.

    Built per recipient, because the money line is the one slot that differs
    between the four golfers — everything else is the same string on all four
    phones, which is the whole design.

    Returns the number Apple accepted.
    """
    if not is_enabled():
        return 0

    from services.live_activity_registry import activity_state
    from tournament.models import LiveActivityToken

    rows = list(LiveActivityToken.objects.filter(round=round_obj)
                .select_related('user'))
    if not rows:
        return 0

    # **Once per posted score, not once per recipient.** The alert is a
    # property of the cup rather than of a phone, and asking inside the loop
    # would fire four pushes for one half-point and then re-fire it for the
    # group behind. It also records what it saw, which is what makes the
    # decided push fire exactly once.
    alert = None
    if not final:
        from services.live_activity_cup_push import cup_alert
        try:
            alert = cup_alert(round_obj)
        except Exception:  # pragma: no cover - never blocks a score
            logger.exception('live_activity_push: cup alert, round %s',
                             round_obj.id)

    # Annandale Friday's are PER GOLFER — a press or a closed bet rings only
    # the men in that match — so they come back keyed by player and are
    # matched to each row below. Asked once, for the same reason as the cup.
    per_player = {}
    if not final:
        from services.live_activity_annandale_push import annandale_alerts
        try:
            per_player = annandale_alerts(round_obj)
        except Exception:  # pragma: no cover - never blocks a score
            logger.exception('live_activity_push: annandale alerts, round %s',
                             round_obj.id)

    if not final:
        from services.live_activity_nassau_nine_push import nassau_nine_alerts
        try:
            per_player = {**per_player, **nassau_nine_alerts(round_obj)}
        except Exception:  # pragma: no cover - never blocks a score
            logger.exception('live_activity_push: nassau nine alerts, round %s',
                             round_obj.id)
        from services.live_activity_scotch_push import scotch_alerts
        try:
            per_player = {**per_player, **scotch_alerts(round_obj)}
        except Exception:  # pragma: no cover - never blocks a score
            logger.exception('live_activity_push: scotch alerts, round %s',
                             round_obj.id)
        from services.live_activity_claremont_push import claremont_alerts
        try:
            per_player = {**per_player, **claremont_alerts(round_obj)}
        except Exception:  # pragma: no cover - never blocks a score
            logger.exception('live_activity_push: claremont alerts, round %s',
                             round_obj.id)
        from services.live_activity_swat_push import swat_alerts
        try:
            per_player = {**per_player, **swat_alerts(round_obj)}
        except Exception:  # pragma: no cover - never blocks a score
            logger.exception('live_activity_push: swat alerts, round %s',
                             round_obj.id)
        from services.live_activity_multi_skins_push import multi_skins_alerts
        try:
            per_player = {**per_player, **multi_skins_alerts(round_obj)}
        except Exception:  # pragma: no cover - never blocks a score
            logger.exception('live_activity_push: multi skins alerts, round %s',
                             round_obj.id)

    sent = 0
    for row in rows:
        try:
            state = activity_state(round_obj, row.user, final=final)
            if not state:
                continue
            mine = alert
            if per_player:
                mine = _player_alert(round_obj, row.user, per_player) or alert
            if send_state(row.token, state,
                          event='end' if final else 'update',
                          alert=mine):
                sent += 1
        except Exception:  # pragma: no cover - one bad row never stops the rest
            logger.exception('live_activity_push: round %s user %s',
                             round_obj.id, row.user_id)

    if final:
        # The activity is over; a token that can no longer be delivered to is
        # only a way to waste the next request.
        LiveActivityToken.objects.filter(round=round_obj).delete()
    return sent
