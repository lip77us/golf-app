"""python manage.py live_activity_report [--days 60]

Why does a push-to-start raise a card on some phones and not others?  One line
per phone with a start token: what it reported about itself (iOS, app build,
Live Activities on or off), what Apple answered to the last start push, and how
many of the start pushes sent to that user were followed by an activity
registering for the same round.  Read-only.
"""
from datetime import timedelta

from django.core.management.base import BaseCommand
from django.utils import timezone

from tournament.models import (LiveActivityStartPush, LiveActivityStartToken,
                               LiveActivityToken)


class Command(BaseCommand):
    help = 'Per-phone push-to-start diagnostics (read-only).'

    def add_arguments(self, parser):
        parser.add_argument('--days', type=int, default=60)

    def handle(self, *args, days, **opts):
        since = timezone.now() - timedelta(days=days)
        rows = []
        for t in LiveActivityStartToken.objects.select_related('user'):
            sent = list(LiveActivityStartPush.objects.filter(
                user_id=t.user_id, sent_at__gte=since))
            ok = sum(1 for sp in sent if LiveActivityToken.objects.filter(
                round_id=sp.round_id, user_id=t.user_id).exists())
            rows.append((len(sent), ok, t))
        rows.sort(key=lambda r: -r[0])
        self.stdout.write('user  pushes conv  iOS                     app     '
                          'enabled  last Apple answer')
        for n, ok, t in rows:
            ena = {None: '?', True: 'yes', False: 'NO'}[t.activities_enabled]
            apple = (f'{t.last_push_status} {t.last_push_reason}'.strip()
                     if t.last_push_status else '-')
            self.stdout.write(
                f'{t.user_id:<5} {n:<6} {ok:<5} {t.ios_version or "?":<23} '
                f'{t.app_version or "?":<7} {ena:<8} {apple}')
