"""What has this golfer done?  One answer per user id.

    python manage.py user_timeline 207 208

Two parts:
  * "Now": read straight from the app's own tables -- profile, roster,
    courses, rounds, scores.  Works for every user, including ones who joined
    before funnel events existed.
  * "Events": the funnel timeline (funnel.Event), in Pacific time.

Prints user ids and names, never phone numbers.
"""
from django.contrib.auth import get_user_model
from django.core.management.base import BaseCommand
from django.utils import timezone

from funnel.events import PACIFIC
from funnel.models import Event


def _t(at):
    return f'{timezone.localtime(at, PACIFIC):%a %b %-d %Y %-I:%M %p} PT'


def snapshot(user):
    """Plain-language facts about [user] from the app's own tables."""
    from core.models import Course, Player
    from scoring.models import HoleScore
    from tournament.models import FoursomeMembership, Round

    lines = [f'Joined: {_t(user.date_joined)}']
    if user.last_login:
        lines.append(f'Last password/admin login: {_t(user.last_login)}')
    player = Player.objects.filter(user=user).select_related('home_course').first()
    if player is None:
        lines.append('No player profile.')
        return lines
    lines.append(f'Name: {player.name}')
    hi = player.handicap_index
    lines.append(f'Handicap index: {hi}' + (
        ' (the starting value: probably never entered)' if hi == 0 else ''))
    lines.append('Home course: ' + (player.home_course.name
                 if player.home_course_id else 'not set'))

    roster = (Player.objects.filter(account=user.account, is_phantom=False)
              .exclude(pk=player.pk))
    lines.append(f'Golfers on their roster: {roster.count()}')
    lines.append('Courses in their list: '
                 f'{Course.objects.filter(account=user.account).count()}')

    created = Round.objects.filter(created_by=player)
    in_rounds = (Round.objects
                 .filter(foursomes__memberships__player=player)
                 .distinct())
    scored = HoleScore.objects.filter(player=player,
                                      gross_score__isnull=False)
    lines.append(f'Rounds they created: {created.count()}'
                 f' ({created.filter(status="complete").count()} complete)')
    lines.append(f'Rounds they are in: {in_rounds.count()}'
                 f' ({in_rounds.filter(status="complete").count()} complete)')
    lines.append(f'Holes with a score for them: {scored.count()}')
    for r in in_rounds.select_related('course').order_by('-created_at')[:5]:
        lines.append(f'  · round {r.pk}: {r.course.name}, {r.date}, '
                     f'{r.primary_game or ",".join(r.active_games or [])}, '
                     f'{r.status}')
    return lines


class Command(BaseCommand):
    help = "Show what a golfer has done in the app (by user id)."

    def add_arguments(self, parser):
        parser.add_argument('user_ids', nargs='+', type=int)

    def handle(self, *args, **opts):
        User = get_user_model()
        for uid in opts['user_ids']:
            user = User.objects.filter(pk=uid).first()
            self.stdout.write(f'\n=== User {uid} ===')
            if user is None:
                self.stdout.write('No such user (deleted, or wrong id).')
                continue
            self.stdout.write('-- Now --')
            for line in snapshot(user):
                self.stdout.write(line)
            self.stdout.write('-- Events --')
            events = Event.objects.filter(user=user)
            if not events.exists():
                self.stdout.write('None recorded yet.')
            for e in events:
                extra = ''
                props = {k: v for k, v in (e.props or {}).items() if v not in (None, '')}
                if props:
                    extra = '  ' + ', '.join(f'{k}={v}' for k, v in props.items())
                self.stdout.write(f'{_t(e.created_at)}  {e.name}{extra}')
