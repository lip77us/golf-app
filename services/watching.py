"""
services/watching.py
--------------------
**Stop watching** (design: handoff-stop-watching, 8 Dec 2026).

A watcher could only "Remove from my list" (`HiddenRound`), which hides the
round but leaves the `Watcher` row, so the lock-screen card and the
notifications kept coming.  This really ends it:

* delete the caller's `Watcher` row(s) for the round or tournament — he drops
  out of `board_recipients()` and every watcher notification;
* send an END to his Live Activity for it, if one is running;
* tell NOBODY (the sharer's watcher list is simply one fewer).

What the deleted row carried is kept in a `WatchStop` so Undo can re-create it
exactly, and so a follow-sourced watch stays stopped for THIS round: the follow
trigger checks for one.  An invite is never blocked by it.

If the row exists only because he follows the golfer (`via_follow`), the
caller chooses: stop this round (his next round still comes), or UNFOLLOW him
as well (this round and every future one).
"""

import logging

from django.db import transaction

from accounts.phone import normalize

logger = logging.getLogger(__name__)

THIS_ROUND = 'round'
UNFOLLOW = 'unfollow'


class StopWatchingError(Exception):
    """Nothing to stop (not a watcher), or a bad request."""


def _phone(user) -> str:
    return normalize(getattr(user, 'phone', '') or '') or ''


def has_stopped(user, *, round_id=None) -> bool:
    """True when `user` has stopped watching this round — the follow trigger's
    question.  Also true when he stopped the tournament it belongs to."""
    from tournament.models import Round, WatchStop
    if WatchStop.objects.filter(user=user, round_id=round_id).exists():
        return True
    t = (Round.objects.filter(id=round_id)
         .values_list('tournament_id', flat=True).first())
    return bool(t and WatchStop.objects.filter(
        user=user, tournament_id=t).exists())


def stopped_round_ids(user) -> set:
    from tournament.models import WatchStop
    return set(WatchStop.objects.filter(user=user, round__isnull=False)
               .values_list('round_id', flat=True))


def _end_activity(user, round_ids):
    """End his Live Activity for each round, if one is running.  Never
    raises: a push that cannot be sent must not undo the stop."""
    from tournament.models import LiveActivityToken
    try:
        from services import live_activity_push as push
        rows = list(LiveActivityToken.objects.filter(
            user=user, round_id__in=list(round_ids)))
        for row in rows:
            try:
                push.send_state(row.token, {}, event='end')
            except Exception:  # pragma: no cover
                logger.exception('stop watching: end push, round %s',
                                 row.round_id)
        LiveActivityToken.objects.filter(
            id__in=[r.id for r in rows]).delete()
    except Exception:  # pragma: no cover
        logger.exception('stop watching: ending activity for user %s', user.id)


def _stop(user, watchers, *, round=None, tournament=None, mode=THIS_ROUND,
          round_ids=()):
    from accounts.models import Follow
    from services.following import user_for_player
    from tournament.models import WatchStop

    first = watchers[0]
    unfollowed = None
    if mode == UNFOLLOW:
        if not first.via_follow or first.invited_by is None:
            raise StopWatchingError('He is not watching because he follows '
                                    'anyone — there is nobody to unfollow.')
        golfer = user_for_player(first.invited_by)
        if golfer is not None:
            deleted, _ = Follow.objects.filter(
                follower=user, golfer=golfer).delete()
            if deleted:
                unfollowed = golfer

    WatchStop.objects.update_or_create(
        user=user, round=round, tournament=tournament,
        defaults=dict(phone=first.phone, name=first.name,
                      invited_by=first.invited_by, via_follow=first.via_follow,
                      round_ids=list(round_ids), unfollowed=unfollowed))
    for w in watchers:
        w.delete()
    return first


@transaction.atomic
def stop_round(user, round_obj, mode=THIS_ROUND) -> dict:
    from tournament.models import Watcher
    phone = _phone(user)
    watchers = list(Watcher.objects.filter(round=round_obj, phone=phone)
                    .select_related('invited_by')) if phone else []
    if not watchers:
        raise StopWatchingError('You are not watching this round.')
    first = _stop(user, watchers, round=round_obj, mode=mode)
    transaction.on_commit(lambda: _end_activity(user, [round_obj.id]))
    return {'stopped': True, 'via_follow': first.via_follow,
            'unfollowed': mode == UNFOLLOW}


@transaction.atomic
def stop_tournament(user, tournament, mode=THIS_ROUND) -> dict:
    """A tournament watch link writes TWO kinds of row — the tournament's and
    one per round — so stopping it takes them all."""
    from tournament.models import Watcher
    phone = _phone(user)
    if not phone:
        raise StopWatchingError('You are not watching this tournament.')
    t_rows = list(Watcher.objects.filter(tournament=tournament, phone=phone)
                  .select_related('invited_by'))
    r_rows = list(Watcher.objects.filter(
        round__tournament=tournament, phone=phone)
        .select_related('invited_by'))
    if not t_rows and not r_rows:
        raise StopWatchingError('You are not watching this tournament.')
    rows = t_rows + r_rows
    round_ids = [w.round_id for w in r_rows]
    first = _stop(user, rows, tournament=tournament, mode=mode,
                  round_ids=round_ids)
    all_round_ids = list(tournament.rounds.values_list('id', flat=True))
    transaction.on_commit(lambda: _end_activity(user, all_round_ids))
    return {'stopped': True, 'via_follow': first.via_follow,
            'unfollowed': mode == UNFOLLOW}


@transaction.atomic
def undo(user, *, round_id=None, tournament_id=None) -> dict:
    """Put the watcher row(s) back exactly as they were."""
    from accounts.models import Follow
    from tournament.models import Round, Watcher, WatchStop
    stop = WatchStop.objects.filter(
        user=user, round_id=round_id, tournament_id=tournament_id).first()
    if stop is None:
        raise StopWatchingError('There is nothing to undo.')

    def _make(**target):
        Watcher.objects.get_or_create(
            phone=stop.phone, **target,
            defaults={'name': stop.name, 'invited_by': stop.invited_by,
                      'via_follow': stop.via_follow})

    if stop.round_id:
        _make(round_id=stop.round_id)
    else:
        _make(tournament_id=stop.tournament_id)
        for rid in stop.round_ids or []:
            if Round.objects.filter(id=rid).exists():
                _make(round_id=rid)
    if stop.unfollowed_id:
        Follow.objects.get_or_create(
            follower=user, golfer_id=stop.unfollowed_id,
            defaults={'status': Follow.APPROVED})
    stop.delete()
    return {'restored': True}
