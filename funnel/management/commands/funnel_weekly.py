"""Post the weekly new-golfer summary to Slack (#halved-users).

    python manage.py funnel_weekly               # last Fri-Thu, posts once
    python manage.py funnel_weekly --dry-run     # print it, post nothing
    python manage.py funnel_weekly --week-ending 2026-12-10 --force

Meant to run every Friday morning from a Railway cron service (see
docs/funnel.md).  Safe to run twice: a week that was already posted is
skipped unless --force.  Webhook: SLACK_FUNNEL_WEBHOOK_URL, else the signup
channel's SLACK_ACTIVITY_WEBHOOK_URL.
"""
import datetime as dt

import httpx
from django.conf import settings
from django.core.management.base import BaseCommand, CommandError

from funnel.models import WeeklySummary
from funnel.summary import build, last_week_ending


def _webhook():
    for name in ('SLACK_FUNNEL_WEBHOOK_URL', 'SLACK_ACTIVITY_WEBHOOK_URL'):
        url = (getattr(settings, name, '') or '').strip()
        if url:
            return url
    return ''


class Command(BaseCommand):
    help = 'Post the weekly new-golfer funnel summary to Slack.'

    def add_arguments(self, parser):
        parser.add_argument('--week-ending', help='Last day (YYYY-MM-DD, '
                            'Pacific) of the week to report. Default: the '
                            'most recent Thursday before today.')
        parser.add_argument('--dry-run', action='store_true',
                            help='Print the summary; post and record nothing.')
        parser.add_argument('--force', action='store_true',
                            help='Post even if this week was already posted.')

    def handle(self, *args, **opts):
        if opts['week_ending']:
            try:
                week_ending = dt.date.fromisoformat(opts['week_ending'])
            except ValueError as exc:
                raise CommandError('--week-ending must be YYYY-MM-DD') from exc
        else:
            week_ending = last_week_ending()

        text = build(week_ending)
        if opts['dry_run']:
            self.stdout.write(text)
            return

        if (WeeklySummary.objects.filter(week_ending=week_ending).exists()
                and not opts['force']):
            self.stdout.write(f'Week ending {week_ending} already posted; '
                              'use --force to post again.')
            return

        url = _webhook()
        if not url:
            raise CommandError('No Slack webhook set (SLACK_FUNNEL_WEBHOOK_URL '
                               'or SLACK_ACTIVITY_WEBHOOK_URL).')
        try:
            httpx.post(url, json={'text': text}, timeout=10).raise_for_status()
        except Exception as exc:
            # The URL is a credential: report the type only.
            raise CommandError(f'Slack post failed: {type(exc).__name__}') from None

        WeeklySummary.objects.update_or_create(
            week_ending=week_ending, defaults={'text': text})
        self.stdout.write(self.style.SUCCESS(
            f'Posted the summary for the week ending {week_ending}.'))
