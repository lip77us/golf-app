"""What a golfer has done in the app, one row per step.

Built to answer "user 207 signed up -- then what?" and "where do new golfers
stop?" (Ryan, 10 Dec 2026).  Before this the server kept no record of
activity at all: no access log, no analytics SDK, only the Slack notices for a
signup and for a round starting or finishing.

First-party only.  Rows live in our own Postgres, are never sent to an
analytics company, and go with the user: ``on_delete=CASCADE`` means deleting
an account deletes its events (privacy policy section 5).
"""
from django.conf import settings
from django.db import models
from django.db.models import Q


class Event(models.Model):
    user       = models.ForeignKey(settings.AUTH_USER_MODEL,
                                   on_delete=models.CASCADE,
                                   related_name='funnel_events')
    name       = models.CharField(max_length=40, db_index=True)
    created_at = models.DateTimeField(db_index=True)
    # Small facts that help read a timeline: platform, round id, query length.
    # Never a phone number, an email or a search's text.
    props      = models.JSONField(default=dict, blank=True)
    # Non-empty for events that should land once: "app_opened" once per day,
    # "score_entered" once per group.  The partial unique constraint below
    # makes a repeat insert a no-op (bulk_create ignore_conflicts).
    dedupe_key = models.CharField(max_length=60, blank=True, default='')

    class Meta:
        ordering = ['created_at', 'id']
        indexes = [models.Index(fields=['user', 'created_at'])]
        constraints = [
            models.UniqueConstraint(
                fields=['user', 'name', 'dedupe_key'],
                condition=~Q(dedupe_key=''),
                name='funnel_event_once',
            ),
        ]

    def __str__(self):
        return f'{self.user_id} {self.name} @ {self.created_at:%Y-%m-%d %H:%M}'


class WeeklySummary(models.Model):
    """One row per Friday summary posted, so a re-run never posts twice."""
    week_ending = models.DateField(unique=True)
    sent_at     = models.DateTimeField(auto_now_add=True)
    text        = models.TextField()

    class Meta:
        ordering = ['-week_ending']
        verbose_name_plural = 'weekly summaries'
