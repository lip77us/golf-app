"""Fill in funnel events for golfers who joined before events were recorded.

    python manage.py backfill_events            # all users
    python manage.py backfill_events --dry-run  # count only

Rebuilt from what the app's own tables still hold, so it is approximate:
every backfilled row has ``props.backfill = true``, and steps with no
timestamp of their own (name, handicap, home course, a finished round) are
dated at signup or at the round's creation.  "Came back on a later day" cannot
be rebuilt.  Rosters and course lists are only credited to a golfer whose
account has no other user, since nothing records which member added them.

Safe to run again: every row carries a dedupe key, so a second run adds
nothing.
"""
from django.contrib.auth import get_user_model
from django.core.management.base import BaseCommand
from django.db.models import Count, Q

from funnel.events import track


class Command(BaseCommand):
    help = 'Backfill approximate funnel events from existing data.'

    def add_arguments(self, parser):
        parser.add_argument('--dry-run', action='store_true')

    def handle(self, *args, **opts):
        from core.models import Course, Player
        from scoring.models import HoleScore
        from services.activity_feed import DEFAULT_PLAYER_NAME
        from tournament.models import Round

        User = get_user_model()
        solo_accounts = set(
            User.objects.values('account').annotate(n=Count('id'))
            .filter(n=1).values_list('account', flat=True))
        planned = []

        def add(user, name, at, key, **props):
            planned.append((user, name, at, f'backfill:{key}',
                            {'backfill': True, **props}))

        for user in User.objects.all().order_by('id'):
            joined = user.date_joined
            add(user, 'signed_up', joined, 'signup')
            player = Player.objects.filter(user=user).first()
            if player is None:
                continue
            if player.name and player.name != DEFAULT_PLAYER_NAME:
                add(user, 'name_set', joined, 'name', approx=True)
            # Accounts start at 0.0; anything else was entered.
            if player.handicap_index not in (None, 0):
                add(user, 'handicap_set', joined, 'handicap', approx=True)
            if player.home_course_id:
                add(user, 'home_course_set', joined, 'home', approx=True)

            if user.account_id in solo_accounts:
                for p in (Player.objects.filter(account=user.account,
                                                is_phantom=False)
                          .exclude(pk=player.pk)):
                    add(user, 'golfer_added', p.created_at, f'player:{p.pk}')
                for c in Course.objects.filter(account=user.account):
                    add(user, 'course_added', c.created_at, f'course:{c.pk}')

            mine = set(Round.objects.filter(created_by=player)
                       .values_list('pk', flat=True))
            rounds = (Round.objects
                      .filter(Q(pk__in=mine)
                              | Q(foursomes__memberships__player=player))
                      .distinct())
            for r in rounds:
                created = r.pk in mine
                add(user, 'round_created' if created else 'round_joined',
                    r.created_at, f'round:{r.pk}', round_id=r.pk)
                if created and HoleScore.objects.filter(
                        foursome__round=r, gross_score__isnull=False).exists():
                    add(user, 'score_entered', r.created_at,
                        f'score:{r.pk}', round_id=r.pk, approx=True)
                if created and r.status == 'complete':
                    add(user, 'round_finished', r.created_at,
                        f'finished:{r.pk}', round_id=r.pk, approx=True)

        if opts['dry_run']:
            from collections import Counter
            for name, n in sorted(Counter(p[1] for p in planned).items()):
                self.stdout.write(f'{name}: {n}')
            self.stdout.write(f'{len(planned)} rows would be written '
                              '(fewer if some already exist).')
            return

        for user, name, at, key, props in planned:
            track(user, name, props=props, once=key, at=at)
        self.stdout.write(self.style.SUCCESS(
            f'Backfill done: {len(planned)} rows considered.'))
