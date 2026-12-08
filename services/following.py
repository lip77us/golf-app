"""Follow a golfer — the server half (handoff-follow-a-golfer, 8 Dec 2026).

You follow a golfer from My Golfers and he approves once.  From then on, when
his FIRST score of a round goes in you become a watcher on that round, and you
are told he teed off.

* **Pull, with approval.**  Automatic when each user already has the other in
  My Golfers (the same phone match the "On Halved" badge uses); otherwise the
  golfer approves.  Declining, unfollowing and removing a follower all delete
  the row, and nobody is told.
* **It starts at his first score**, not when the round is created.
* **Private** is per GOLFER (`FoursomeMembership.private_from_followers`): it
  hides the round from that golfer's followers only.
* A follower who is playing in the same round gets his own card, not a
  follower's, so he is skipped.

Not here: the Following Live Activity (one card for every golfer you follow).
That is a separate piece; this module is what feeds it.
"""
import logging

from django.db import transaction
from django.utils import timezone

logger = logging.getLogger(__name__)


# ── identity ────────────────────────────────────────────────────────────────

def display_name(user):
    """The golfer's own name: his linked Player, else the account's name."""
    from core.models import Player
    p = Player.objects.filter(user=user).order_by('id').first()
    return p.name if p else (user.account.name if user.account_id else '')


def user_for_player(player):
    """The Halved user a roster golfer is, by verified phone; None when the
    golfer is not on Halved.  Never the caller's own row."""
    from accounts.models import User
    from accounts.phone import normalize
    n = normalize(player.phone or '')
    if not n:
        return None
    return User.objects.filter(phone=n).first()


def _in_roster(owner, other):
    """Does `owner` have `other` (by phone) in his own account's My Golfers?"""
    from accounts.phone import normalize
    from core.models import Player
    if not other.phone or not owner.account_id:
        return False
    tail = other.phone[-4:]
    for p in Player.objects.filter(account_id=owner.account_id,
                                   phone__contains=tail,
                                   is_phantom=False):
        if normalize(p.phone) == other.phone:
            return True
    return False


# ── the request flow ────────────────────────────────────────────────────────

class FollowError(Exception):
    pass


@transaction.atomic
def request_follow(follower, player):
    """`follower` asks to follow the golfer behind roster `player`.

    Returns (Follow, created).  Auto-approves when each is already in the
    other's My Golfers, and the golfer is told either way."""
    from accounts.models import Follow
    golfer = user_for_player(player)
    if golfer is None:
        raise FollowError('That golfer is not on Halved yet.')
    if golfer.id == follower.id:
        raise FollowError('You cannot follow yourself.')

    f, created = Follow.objects.get_or_create(follower=follower, golfer=golfer)
    if not created:
        return f, False

    if _in_roster(golfer, follower):
        f.status = Follow.APPROVED
        f.approved_at = timezone.now()
        f.save(update_fields=['status', 'approved_at'])
        _notify(golfer, f'{display_name(follower)} is following your rounds',
                'They will see your rounds from your first score.',
                {'kind': 'follow_new', 'follow_id': str(f.id)})
    else:
        _notify(golfer, f'{display_name(follower)} wants to follow your rounds',
                'Open Halved to approve or decline.',
                {'kind': 'follow_request', 'follow_id': str(f.id)})
    return f, True


def approve(follow, by):
    """Only the golfer approves.  Idempotent."""
    from accounts.models import Follow
    if follow.golfer_id != by.id:
        raise FollowError('Only the golfer can approve.')
    if follow.status != Follow.APPROVED:
        follow.status = Follow.APPROVED
        follow.approved_at = timezone.now()
        follow.save(update_fields=['status', 'approved_at'])
    return follow


def remove(follow, by):
    """Decline, unfollow or remove a follower: either side deletes the row.
    Nobody is told."""
    if by.id not in (follow.follower_id, follow.golfer_id):
        raise FollowError('Not your follow.')
    follow.delete()


def _notify(user, title, body, data):
    try:
        from services.push import send_push, tokens_for_users
        tokens = tokens_for_users([user], 'follow')
        if tokens:
            send_push(tokens, title, body, {'type': 'follow', **data})
    except Exception:  # pragma: no cover - a push must never break the action
        logger.exception('follow push failed (user %s)', user.id)


# ── the first-score trigger ─────────────────────────────────────────────────

def scorers_not_started(foursome, player_ids):
    """Of `player_ids`, the real golfers with no score yet in this ROUND.
    Asked BEFORE the post writes, like the Slack round-start line."""
    from scoring.models import HoleScore
    ids = set(player_ids)
    if not ids:
        return set()
    have = set(HoleScore.objects.filter(
        foursome__round_id=foursome.round_id, player_id__in=ids)
        .values_list('player_id', flat=True))
    return ids - have


def on_first_scores(foursome, player_ids):
    """Each golfer's first score of the round just posted.  For every approved
    follower not playing in this round: make him a watcher and tell him.

    Best-effort and idempotent; never raises."""
    try:
        _on_first_scores(foursome, player_ids)
    except Exception:  # pragma: no cover - defensive
        logger.exception('following: first score failed (foursome %s)',
                         foursome.id)


def _on_first_scores(foursome, player_ids):
    from accounts.models import Follow, User
    from accounts.phone import normalize
    from tournament.models import FoursomeMembership, Watcher
    from services.push import users_for_round

    rnd = foursome.round
    members = (FoursomeMembership.objects
               .filter(foursome__round_id=rnd.id, player_id__in=player_ids,
                       player__is_phantom=False)
               .select_related('player'))
    playing_phones = {u.phone for u in users_for_round(rnd, include_watchers=False)}

    for m in members:
        if m.private_from_followers:
            continue
        n = normalize(m.player.phone or '')
        golfer = User.objects.filter(phone=n).first() if n else None
        if golfer is None:
            continue
        for f in (Follow.objects.filter(golfer=golfer, status=Follow.APPROVED)
                  .select_related('follower')):
            fu = f.follower
            if not fu.phone or fu.phone in playing_phones:
                continue
            w, created = Watcher.objects.get_or_create(
                round=rnd, phone=fu.phone,
                defaults={'name': display_name(fu), 'invited_by': m.player,
                          'via_follow': True})
            if not created:
                continue  # already watching (invited, or an earlier score)
            _notify(fu, f'{m.player.name} teed off',
                    f'{rnd.course.name}. On your lock screen.',
                    {'kind': 'follow_teeoff', 'round_id': str(rnd.id)})


def set_private(membership, private):
    """Flip a golfer's private switch.  Going private takes the round off his
    followers' phones: drop the watcher rows that exist only because of the
    follow, and keep any a person was invited to directly."""
    from tournament.models import Watcher
    membership.private_from_followers = bool(private)
    membership.save(update_fields=['private_from_followers'])
    if private:
        Watcher.objects.filter(
            round_id=membership.foursome.round_id, via_follow=True,
            invited_by=membership.player).delete()
