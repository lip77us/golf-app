"""Record funnel events.  ``track()`` never raises and never slows a request
by more than one small INSERT.

Event names (keep this list and ``STEPS`` in step with each other):

  signed_up           a phone number nobody had seen created an account
  name_set            profile setup replaced the default "New Golfer" name
  handicap_set        the golfer saved a handicap index on their own profile
  home_course_set     the golfer saved a home course
  course_searched     typed into course search / "near me" (once a day)
  course_added        added a course to their list (catalog, import, paste)
  golfer_added        added a golfer to their roster
  invite_link_opened  opened the share-your-invite-link sheet (once a day)
  follow_requested    asked to follow another golfer
  game_suggested      sent a "please add this game" request
  round_created       created a round
  round_joined        joined someone else's round
  score_entered       entered scores for a group (once per group)
  round_finished      finished a round
  app_opened          any signed-in API call (once a day, Pacific time)
"""
import logging
import zoneinfo

from django.db import transaction
from django.utils import timezone

logger = logging.getLogger(__name__)

# The operators are in California; "a day" and "a week" are theirs.
PACIFIC = zoneinfo.ZoneInfo('America/Los_Angeles')

# The funnel, in order.  Each step is reached by ANY of its events.
# "came_back" is computed, not recorded: an app_opened on a later Pacific
# day than the signup.
STEPS = [
    ('signed_up',    'Signed up',                     {'signed_up'}),
    ('handicap',     'Set a handicap',                {'handicap_set'}),
    ('course',       'Searched for or added a course', {'course_searched', 'course_added'}),
    ('golfers',      'Added a golfer or shared an invite',
                     {'golfer_added', 'invite_link_opened', 'follow_requested'}),
    ('round',        'Created or joined a round',     {'round_created', 'round_joined'}),
    ('score',        'Entered a score',               {'score_entered'}),
    ('finished',     'Finished a round',              {'round_finished'}),
    ('came_back',    'Came back on a later day',      set()),
]


def pacific_day(at=None) -> str:
    return timezone.localtime(at or timezone.now(), PACIFIC).date().isoformat()


def track(user, name, *, props=None, once=None, at=None):
    """Record [name] for [user].

    [once] makes the event land a single time per (user, name, once):
    ``once='day'`` means once per Pacific day, any other string is used as-is
    (e.g. ``'foursome:41'``).  Never raises: a failure is logged by exception
    type and the caller carries on.
    """
    if user is None or not getattr(user, 'is_authenticated', False):
        return
    try:
        from funnel.models import Event
        at = at or timezone.now()
        key = ''
        if once == 'day':
            key = pacific_day(at)
        elif once:
            key = str(once)[:60]
        # A savepoint, so a failed insert inside a caller's transaction
        # cannot poison the rest of that transaction.
        with transaction.atomic():
            Event.objects.bulk_create(
                [Event(user_id=user.pk, name=name, created_at=at,
                       props=props or {}, dedupe_key=key)],
                ignore_conflicts=bool(key),
            )
    except Exception as exc:  # noqa: BLE001 -- analytics must never break a request
        logger.warning('funnel event %s not recorded: %s',
                       name, type(exc).__name__)
