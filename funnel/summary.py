"""The Friday summary: how far this week's new golfers got, and who stopped where.

Posted to #halved-users (the signup channel) by ``manage.py funnel_weekly``.
Names and user ids only -- never a phone number (privacy policy section 4).
"""
import datetime as dt
from collections import defaultdict

from django.contrib.auth import get_user_model
from django.utils import timezone

from funnel.events import PACIFIC, STEPS
from funnel.models import Event


def real_users():
    """Every user except the App Store demo logins.

    ``seed_demo`` rebuilds them (``--reset``) for each review submission, which
    makes them look like a week of new signups.  Read from the command's own
    constants so a renamed demo account cannot slip back in.
    """
    from core.management.commands.seed_demo import (
        ACCOUNT_NAME, FRIEND_ACCOUNT_NAME)
    return get_user_model().objects.exclude(
        account__name__iexact=ACCOUNT_NAME).exclude(
        account__name__iexact=FRIEND_ACCOUNT_NAME)


def week_bounds(week_ending: dt.date):
    """[start, end) as aware datetimes: the seven Pacific days ending on
    [week_ending] inclusive."""
    end = dt.datetime.combine(week_ending + dt.timedelta(days=1),
                              dt.time.min, tzinfo=PACIFIC)
    return end - dt.timedelta(days=7), end


def last_week_ending(today: dt.date | None = None) -> dt.date:
    """The Thursday before [today] (a Friday run reports Fri-Thu)."""
    today = today or timezone.localtime(timezone.now(), PACIFIC).date()
    return today - dt.timedelta(days=(today.weekday() - 3) % 7 or 7)


def _signup_day(user):
    return timezone.localtime(user.date_joined, PACIFIC).date().isoformat()


def progress(users):
    """{user_id: set of step keys reached}, from every event they have."""
    by_user = defaultdict(list)
    for e in Event.objects.filter(user__in=users).only(
            'user_id', 'name', 'dedupe_key'):
        by_user[e.user_id].append(e)
    out = {}
    for u in users:
        names = {e.name for e in by_user[u.pk]}
        reached = {'signed_up'}  # joining IS the first step
        for key, _label, events in STEPS:
            if events & names:
                reached.add(key)
        signup_day = _signup_day(u)
        if any(e.name == 'app_opened' and e.dedupe_key > signup_day
               for e in by_user[u.pk]):
            reached.add('came_back')
        out[u.pk] = reached
    return out


def _furthest(reached):
    """The last step in order that this golfer reached, and the first one
    they have not."""
    last, missing = 'Signed up', None
    for key, label, _events in STEPS:
        if key == 'came_back':
            continue  # said separately; it is not a step further on
        if key in reached:
            last = label
        elif missing is None:
            missing = label
    return last, missing


def _name(user):
    from services.activity_feed import DEFAULT_PLAYER_NAME, _esc
    player = getattr(user, 'player_profile', None)
    name = player.name if player else ''
    return _esc(name) if name and name != DEFAULT_PLAYER_NAME else 'no name'


def _device(user):
    e = (Event.objects.filter(user=user, name='signed_up')
         .order_by('created_at').first())
    p = (e.props or {}).get('platform') if e else None
    return {'ios': 'iOS', 'android': 'Android'}.get(p, '')


def _funnel_lines(users, reached):
    n = len(users)
    lines = []
    for key, label, _events in STEPS:
        k = sum(1 for u in users if key in reached[u.pk])
        pct = f' ({round(100 * k / n)}%)' if n >= 5 else ''
        lines.append(f'  {label}: {k} of {n}{pct}')
    return lines


def build(week_ending: dt.date) -> str:
    start, end = week_bounds(week_ending)
    label = (f'{timezone.localtime(start, PACIFIC):%b %-d} – '
             f'{week_ending:%b %-d}')

    cohort = list(real_users().filter(date_joined__gte=start,
                                      date_joined__lt=end)
                  .select_related('player_profile').order_by('id'))
    reached = progress(cohort)

    lines = [f':bar_chart: *Halved weekly summary* · {label}', '']
    if cohort:
        lines.append(f'*New golfers this week: {len(cohort)}* '
                     '(how far each got, as of now)')
        lines += _funnel_lines(cohort, reached)
        lines += ['', '*Who stopped where*']
        for u in cohort:
            last, missing = _furthest(reached[u.pk])
            device = _device(u)
            back = ', came back' if 'came_back' in reached[u.pk] else ''
            where = f'got to "{last}"' + (f', not yet "{missing}"'
                                           if missing else ', did everything')
            lines.append(f'  • {u.pk} {_name(u)}'
                         f'{" (" + device + ")" if device else ""}: '
                         f'{where}{back}')
    else:
        lines.append('*No new golfers this week.*')

    # Four weeks of new golfers together: small weeks are too noisy alone.
    four = list(real_users().filter(date_joined__gte=end - dt.timedelta(days=28),
                                    date_joined__lt=end))
    if len(four) > len(cohort):
        four_reached = progress(four)
        lines += ['', f'*Last 4 weeks of new golfers ({len(four)})*']
        lines += _funnel_lines(four, four_reached)

    week = Event.objects.filter(created_at__gte=start, created_at__lt=end,
                                user__in=real_users())
    active = week.filter(name='app_opened').values('user').distinct().count()
    created = week.filter(name='round_created').count()
    finished = week.filter(name='round_finished').count()
    lines += ['', f'*Everyone this week:* {active} golfers used the app · '
                  f'{created} rounds created · {finished} finished']
    return '\n'.join(lines)
