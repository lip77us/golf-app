"""The Following lock-screen card (handoff-follow-a-golfer, 8 Dec 2026).

ONE Live Activity per follower device, however many golfers he follows:

* **one golfer playing** — that golfer's own card for his game, retitled
  `FOLLOWING · <GAME>`, with the golfer and course in the small line.  It is
  built by the same builders as his own board, so it cannot disagree with it
  and an installed build already draws it.
* **two or three** — a row each: name, `game · course · thru N`, the standing
  with its unit, and the money.  Header `FOLLOWING · N ROUNDS`, or
  `FOLLOWING · <EVENT>` when they are all in one event.
* **four or more** — a summary: `N golfers`, their names, and "Open Halved for
  the details".  It counts golfers, not rounds.

Rows and the summary are a new card kind (`following`), held in
`UNSHIPPED_KINDS` until the build carrying `FollowingBoardView`.  Until then
two or more golfers fall back to the most recent golfer's full card, so an
installed phone never draws an "update the app" nag in their place.

**How it reaches a phone.** The app asks for the opening frame
(`GET /api/live-activity/following-state/`) when it opens and starts the
activity locally, exactly as a watched round's card does today; the server then
updates it by push. A push-to-start is also sent at tee-off but is a bonus, not
the path: iPhone push-to-start has never converted in production.

A follower who is PLAYING in a round gets his own card for it, not this one
(`services.following` never makes him a watcher there).
"""
import logging
import re
from datetime import timedelta

from django.utils import timezone

logger = logging.getLogger(__name__)

KIND = 'following'
# A start push is not repeated inside this window: a phone takes seconds to
# register the update token, and this runs on every score.
START_COOLDOWN = timedelta(minutes=15)

_MONEY = re.compile(r'([+−-])\s*\$\s*[\d,]+(?:\.\d+)?')


def _golfer_rows(user):
    """Rounds in progress for the golfers `user` follows, most recently
    updated first: [{golfer, round, foursome, player, thru, state}]."""
    from accounts.models import Follow
    from accounts.phone import normalize
    from scoring.models import HoleScore
    from services.live_activity_registry import activity_state
    from tournament.models import FoursomeMembership, Round

    playing_in = set(
        FoursomeMembership.objects.filter(
            player__user=user, foursome__round__status='in_progress')
        .values_list('foursome__round_id', flat=True))
    if user.phone:
        for m in (FoursomeMembership.objects
                  .filter(foursome__round__status='in_progress',
                          player__phone__contains=user.phone[-4:])
                  .select_related('player')):
            if normalize(m.player.phone or '') == user.phone:
                playing_in.add(m.foursome.round_id)

    from services.watching import stopped_round_ids
    stopped = stopped_round_ids(user)       # "stop watching this round"
    out = []
    follows = (Follow.objects.filter(follower=user, status=Follow.APPROVED)
               .select_related('golfer'))
    for f in follows:
        g = f.golfer
        ms = (FoursomeMembership.objects
              .filter(player__user=g, foursome__round__status='in_progress',
                      private_from_followers=False, player__is_phantom=False)
              .select_related('foursome__round__course',
                              'foursome__round__tournament', 'player')
              .order_by('-foursome__round_id'))
        for m in ms:
            rnd = m.foursome.round
            if rnd.id in playing_in or rnd.id in stopped:
                continue
            scored = (HoleScore.objects
                      .filter(foursome=m.foursome, player=m.player)
                      .values('hole_number').distinct().count())
            if not scored:
                continue                       # starts at his FIRST score
            state = activity_state(rnd, g)
            if not state:
                continue
            out.append({'golfer': g, 'round': rnd, 'foursome': m.foursome,
                        'player': m.player, 'thru': scored, 'state': state})
            break                              # one round per golfer
    out.sort(key=lambda r: -r['round'].id)
    return out


def _money(state):
    """(`+$20`, colour) from a card's footer money, else ('', 'neutral')."""
    text = ((state.get('footer') or {}).get('money') or '')
    m = _MONEY.search(text)
    if not m:
        return '', 'neutral'
    amt = m.group(0).replace(' ', '')
    return amt, ('blue' if amt.startswith('+') else 'orange')


def _name(g):
    from services.following import display_name
    return display_name(g)


def _one(r):
    """The followed golfer's own full card, retitled."""
    from services.live_activity_registry import primary_game
    s = dict(r['state'])
    hdr = dict(s.get('header') or {})
    game = (hdr.get('game') or '').strip()
    hdr['game'] = f'FOLLOWING · {game}' if game else 'FOLLOWING'
    s['header'] = hdr
    s['who'] = f"{_name(r['golfer'])} · {r['round'].course.name}".upper()
    # The money on this card is HIS, which is the point; it is not the
    # follower's, so the personal colour rules do not apply -- the builder
    # already wrote it from the golfer's side.
    s.setdefault('kind', primary_game(r['round']))
    return s


def _row(r):
    s = r['state']
    game = ((s.get('header') or {}).get('game') or '').title()
    num = s.get('number') or {}
    st = s.get('state') or {}
    money, colour = _money(s)
    return {
        'label': _name(r['golfer']),
        'text': num.get('text') or '—',
        'colour': num.get('colour') or 'neutral',
        'note': f"{game} · {r['round'].course.name} · thru {r['thru']}",
        'unit': (st.get('word') or '').strip('— ').upper() or game.upper(),
        'money': money,
        'moneyColour': colour,
    }


def _shipped():
    from services.live_activity_registry import UNSHIPPED_KINDS
    return KIND not in UNSHIPPED_KINDS


def following_state(user) -> dict:
    """The Following card for `user`, or {} when nobody he follows is playing."""
    rows = _golfer_rows(user)
    if not rows:
        return {}
    if len(rows) == 1 or not _shipped():
        return _one(rows[0])

    zero = {'text': '', 'colour': 'neutral'}
    events = {r['round'].tournament_id for r in rows}
    if len(rows) <= 3:
        if len(events) == 1 and None not in events:
            head = f"FOLLOWING · {rows[0]['round'].tournament.name}".upper()
        else:
            head = f'FOLLOWING · {len(rows)} ROUNDS'
        return {
            'kind': KIND,
            'header': {'game': head, 'segment': ''},
            'number': zero,
            'rows': [_row(r) for r in rows],
            'sides': [],
            'state': {'word': '', 'to_play': ''},
            'footer': {'context': '', 'money': ''},
        }
    names = ', '.join(_name(r['golfer']) for r in rows)
    return {
        'kind': KIND,
        'header': {'game': 'FOLLOWING · IN PROGRESS', 'segment': ''},
        'number': {'text': f'{len(rows)} golfers', 'colour': 'blue'},
        'who': 'GOLFERS YOU FOLLOW, PLAYING NOW',
        'rows': [],
        'sides': [],
        'state': {'word': '', 'to_play': ''},
        'footer': {'context': 'Open Halved for the details · Open ›',
                   'money': ''},
        'ribbon': names,
    }


def followers_of_round(round_obj):
    """Approved followers of any golfer playing in this round."""
    from accounts.models import Follow
    from tournament.models import FoursomeMembership
    uids = set(FoursomeMembership.objects
               .filter(foursome__round=round_obj, player__user__isnull=False)
               .values_list('player__user_id', flat=True))
    if not uids:
        return []
    return list({f.follower for f in
                 Follow.objects.filter(golfer_id__in=uids, status=Follow.APPROVED)
                 .select_related('follower')})


def push_followers(round_obj, *, ended=False):
    """Refresh the Following card of everyone who follows a golfer in this
    round.  Never raises: the caller is a scoring request."""
    try:
        for u in followers_of_round(round_obj):
            push_following(u)
    except Exception:  # pragma: no cover - never blocks a score
        logger.exception('following: push failed (round %s)', round_obj.id)


def push_following(user) -> bool:
    """Update the user's running Following card, raise one if none is running,
    or end it when nobody he follows is playing any more."""
    from services import live_activity_push as push
    from tournament.models import FollowingActivity, LiveActivityStartToken
    if not push.is_enabled():
        return False

    state = following_state(user)
    act, _ = FollowingActivity.objects.get_or_create(user=user)

    if not state:
        if act.token:
            push.send_state(act.token, {}, event='end')
            act.token = ''
            act.save(update_fields=['token', 'updated_at'])
        return False

    if act.token:
        return push.send_state(act.token, state)

    now = timezone.now()
    if act.started_at and now - act.started_at < START_COOLDOWN:
        return False
    sent = False
    for row in LiveActivityStartToken.objects.filter(user=user):
        sent = push.send_start(row.token, state, round_id=0, course_name='',
                               alert_body='A golfer you follow is playing.') or sent
    if sent:
        act.started_at = now
        act.save(update_fields=['started_at', 'updated_at'])
    return sent
