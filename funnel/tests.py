"""Funnel events: recorded from the API, once where they should be once, and
the Friday summary that reads them."""
import datetime as dt
from decimal import Decimal
from io import StringIO
from unittest.mock import patch

from django.contrib.auth import get_user_model
from django.core.management import call_command
from django.test import TestCase, override_settings
from django.utils import timezone
from rest_framework.authtoken.models import Token
from rest_framework.test import APIClient

from accounts.models import Account
from core.models import Course, Player, Tee
from funnel.events import PACIFIC, track
from funnel.models import Event, WeeklySummary
from funnel.summary import build, last_week_ending, week_bounds
from tournament.models import Foursome, FoursomeMembership, Round


def _quiet(fn, *, label=''):
    fn()
    return False


class Base(TestCase):
    def setUp(self):
        for target in ('services.activity_feed.run_off_request',):
            p = patch(target, side_effect=_quiet)
            p.start()
            self.addCleanup(p.stop)
        self.api = APIClient()

    def names(self, user):
        return list(Event.objects.filter(user=user).values_list('name', flat=True))

    def signup(self, phone='4155550123', **extra):
        with patch('accounts.otp.PhoneOTP.check_code', return_value=True):
            body = self.api.post('/api/auth/otp/verify/',
                                 {'phone': phone, 'code': '1', **extra},
                                 format='json').json()
        self.api.credentials(HTTP_AUTHORIZATION=f"Token {body['token']}")
        return get_user_model().objects.get(username=body['username']), body


class SignupAndProfileTests(Base):
    def test_signup_records_platform_and_invite(self):
        user, _ = self.signup(platform='ios', invite_code='ABC23XYZ')
        e = Event.objects.get(user=user, name='signed_up')
        self.assertEqual(e.props, {'platform': 'ios', 'invite_code': 'ABC23XYZ'})

    def test_signing_in_again_is_not_a_signup(self):
        user, _ = self.signup()
        self.signup()
        self.assertEqual(self.names(user).count('signed_up'), 1)

    def test_profile_setup_records_name_and_handicap(self):
        user, body = self.signup()
        pid = body['player']['id']
        self.api.patch(f'/api/players/{pid}/',
                       {'name': 'Eric', 'handicap_index': '12.4'}, format='json')
        self.assertIn('name_set', self.names(user))
        self.assertIn('handicap_set', self.names(user))
        # Saving the same handicap again changes nothing.
        self.api.patch(f'/api/players/{pid}/', {'handicap_index': '12.4'},
                       format='json')
        self.assertEqual(self.names(user).count('handicap_set'), 1)

    def test_app_opened_lands_once_a_day(self):
        user, _ = self.signup()
        for _ in range(3):
            self.api.get('/api/invite/')
        self.assertEqual(self.names(user).count('app_opened'), 1)
        self.assertEqual(self.names(user).count('invite_link_opened'), 1)

    def test_a_failed_call_records_nothing(self):
        user, _ = self.signup()
        self.api.post('/api/rounds/', {}, format='json')  # 400
        self.assertNotIn('round_created', self.names(user))

    def test_a_broken_insert_never_breaks_the_request(self):
        user, _ = self.signup()
        with patch('funnel.models.Event.objects.bulk_create',
                   side_effect=RuntimeError('db down')):
            r = self.api.get('/api/invite/')
        self.assertEqual(r.status_code, 200)

    def test_deleting_the_account_deletes_its_events(self):
        user, _ = self.signup()
        self.assertTrue(Event.objects.filter(user=user).exists())
        self.api.delete('/api/auth/delete-account/')
        self.assertFalse(Event.objects.filter(user_id=user.pk).exists())


class RoundEventTests(Base):
    def setUp(self):
        super().setUp()
        self.account = Account.objects.create(name='Funnel Golf')
        self.user = get_user_model().objects.create_user(
            username='funnel', account=self.account, is_account_admin=True)
        self.api.credentials(
            HTTP_AUTHORIZATION=f'Token {Token.objects.create(user=self.user).key}')
        course = Course.objects.create(account=self.account, name='Tilden Park')
        holes = [{'number': n, 'par': 4, 'stroke_index': n, 'yards': 400}
                 for n in range(1, 19)]
        tee = Tee.objects.create(course=course, tee_name='White', slope=113,
                                 course_rating=Decimal('72.0'), par=72, holes=holes)
        self.round = Round.objects.create(
            account=self.account, course=course, status='in_progress',
            active_games=['low_net_round'], primary_game='low_net_round')
        self.fs = Foursome.objects.create(round=self.round, group_number=1)
        self.players = []
        for name in ('Paul', 'Jim'):
            p = Player.objects.create(account=self.account, name=name,
                                      handicap_index=Decimal('5.0'))
            FoursomeMembership.objects.create(
                foursome=self.fs, player=p, tee=tee,
                course_handicap=5, playing_handicap=5)
            self.players.append(p)
        self.players[0].user = self.user
        self.players[0].save()
        self.round.created_by = self.players[0]
        self.round.save()

    def score(self, hole):
        r = self.api.post(f'/api/foursomes/{self.fs.id}/scores/', {
            'hole_number': hole,
            'scores': [{'player_id': p.id, 'gross_score': 4}
                       for p in self.players]}, format='json')
        self.assertEqual(r.status_code, 200, r.content)

    def test_scores_count_once_per_group_and_finishing_once(self):
        self.score(1)
        self.score(2)
        for _ in range(2):
            self.api.post(f'/api/rounds/{self.round.id}/complete/', {}, format='json')
        names = self.names(self.user)
        self.assertEqual(names.count('score_entered'), 1)
        self.assertEqual(names.count('round_finished'), 1)

    def test_course_search_needs_a_query(self):
        with patch('services.golf_api_client.search_courses', return_value=[]):
            self.api.get('/api/courses/find/')
            self.assertNotIn('course_searched', self.names(self.user))
            self.api.get('/api/courses/find/', {'q': 'tilden'})
        e = Event.objects.get(user=self.user, name='course_searched')
        self.assertEqual(e.props, {'q_len': 6})  # the length, never the text

    def test_adding_a_golfer(self):
        r = self.api.post('/api/players/', {'name': 'Dave', 'handicap_index': '9'},
                          format='json')
        self.assertEqual(r.status_code, 201, r.content)
        self.assertIn('golfer_added', self.names(self.user))

    def test_timeline_and_backfill(self):
        self.score(1)
        Event.objects.all().delete()
        call_command('backfill_events', stdout=StringIO())
        call_command('backfill_events', stdout=StringIO())  # idempotent
        names = self.names(self.user)
        for n in ('signed_up', 'round_created', 'score_entered'):
            self.assertEqual(names.count(n), 1, n)
        self.assertTrue(all(e.props.get('backfill')
                            for e in Event.objects.filter(user=self.user)))
        out = StringIO()
        call_command('user_timeline', str(self.user.pk), '999999', stdout=out)
        text = out.getvalue()
        self.assertIn('Rounds they created: 1', text)
        self.assertIn('Holes with a score for them: 1', text)
        self.assertIn('round_created', text)
        self.assertIn('No such user', text)


class WeeklySummaryTests(Base):
    def make(self, name, joined, account=None, **player):
        acct = Account.objects.create(name=account or f'{name} Golf')
        u = get_user_model().objects.create_user(username=name, account=acct)
        u.date_joined = joined
        u.save()
        Player.objects.create(account=acct, user=u, name=name,
                              handicap_index=Decimal('0.0'), **player)
        return u

    def test_last_week_ending_is_the_thursday_before(self):
        self.assertEqual(last_week_ending(dt.date(2026, 12, 11)), dt.date(2026, 12, 10))
        self.assertEqual(last_week_ending(dt.date(2026, 12, 10)), dt.date(2026, 12, 3))

    def test_the_summary(self):
        start, _end = week_bounds(dt.date(2026, 12, 10))
        joe = self.make('Joe', start + dt.timedelta(hours=10))
        eric = self.make('Eric', start + dt.timedelta(days=5))
        self.make('Old', start - dt.timedelta(days=3))
        track(eric, 'signed_up', props={'platform': 'ios'}, at=eric.date_joined)
        track(eric, 'handicap_set', at=eric.date_joined)
        track(eric, 'course_searched', once='day', at=eric.date_joined)
        track(joe, 'app_opened', once='day', at=joe.date_joined + dt.timedelta(days=2))
        text = build(dt.date(2026, 12, 10))
        self.assertIn('Dec 4 – Dec 10', text)
        self.assertIn('New golfers this week: 2', text)
        self.assertIn('Set a handicap: 1 of 2', text)
        self.assertIn(f'{eric.pk} Eric (iOS): got to "Searched for or added a course", '
                      'not yet "Added a golfer or shared an invite"', text)
        self.assertIn(f'{joe.pk} Joe: got to "Signed up", not yet "Set a handicap", '
                      'came back', text)
        self.assertIn('Last 4 weeks of new golfers (3)', text)
        self.assertNotIn('+1', text)  # never a phone number

    def test_the_app_store_demo_logins_are_left_out(self):
        # seed_demo --reset rebuilds them for every review submission, so they
        # would read as a week of new golfers and as real rounds.
        from core.management.commands.seed_demo import ACCOUNT_NAME
        start, _end = week_bounds(dt.date(2026, 12, 10))
        joe = self.make('Joe', start + dt.timedelta(hours=10))
        demo = self.make('Reviewer', start + dt.timedelta(hours=11),
                         account=ACCOUNT_NAME.lower())
        for u in (joe, demo):
            track(u, 'handicap_set', at=u.date_joined)
            track(u, 'app_opened', once='day', at=u.date_joined)
        track(demo, 'round_created', props={'round_id': 1}, at=demo.date_joined)
        text = build(dt.date(2026, 12, 10))
        self.assertIn('New golfers this week: 1', text)
        self.assertIn('Set a handicap: 1 of 1', text)
        self.assertNotIn('Reviewer', text)
        self.assertIn('1 golfers used the app · 0 rounds created', text)

    @override_settings(SLACK_ACTIVITY_WEBHOOK_URL='https://hooks.example/x')
    def test_posts_once_per_week(self):
        with patch('funnel.management.commands.funnel_weekly.httpx.post') as post:
            for _ in range(2):
                call_command('funnel_weekly', '--week-ending', '2026-12-10',
                             stdout=StringIO())
        self.assertEqual(post.call_count, 1)
        self.assertTrue(WeeklySummary.objects.filter(
            week_ending=dt.date(2026, 12, 10)).exists())

    def test_dry_run_posts_nothing(self):
        out = StringIO()
        with patch('funnel.management.commands.funnel_weekly.httpx.post') as post:
            call_command('funnel_weekly', '--dry-run', stdout=out)
        post.assert_not_called()
        self.assertIn('Halved weekly summary', out.getvalue())
