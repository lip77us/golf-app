"""The Following lock-screen card: one card for every golfer you follow."""
from decimal import Decimal
from unittest import mock

from django.contrib.auth import get_user_model
from django.test import TestCase, override_settings

from accounts.models import Account, Follow
from core.models import Course, Player
from scoring.models import HoleScore
from services import live_activity_following as laf
from tournament.models import (
    Foursome, FollowingActivity, FoursomeMembership, LiveActivityStartToken,
    Round, Watcher,
)

User = get_user_model()


def _user(name, phone):
    acct = Account.objects.create(name=f"{name}'s Golf")
    u = User.objects.create_user(username=phone, account=acct, phone=phone)
    Player.objects.create(account=acct, name=name, phone=phone, user=u,
                          handicap_index=Decimal('10.0'))
    return u


def _card(kind='skins', game='SKINS', number='2', money='+$20 so far'):
    return {'kind': kind,
            'header': {'game': game, 'segment': 'HOLE 4'},
            'number': {'text': number, 'colour': 'blue'},
            'sides': [],
            'state': {'word': game, 'to_play': ''},
            'footer': {'context': 'Thru 3', 'money': money}}


class _Base(TestCase):
    def setUp(self):
        self.me = _user('Paul', '+13105550101')
        self.golfers = []

    def golfer(self, name, phone, *, thru=3, tournament=None, private=False):
        g = _user(name, phone)
        Follow.objects.create(follower=self.me, golfer=g, status=Follow.APPROVED)
        course = Course.objects.create(account=g.account, name=f'{name} GC')
        rnd = Round.objects.create(account=g.account, course=course,
                                   status='in_progress', active_games=['skins'],
                                   tournament=tournament)
        fs = Foursome.objects.create(round=rnd, group_number=1)
        p = Player.objects.get(user=g)
        FoursomeMembership.objects.create(
            foursome=fs, player=p, course_handicap=10, playing_handicap=10,
            private_from_followers=private)
        for h in range(1, thru + 1):
            HoleScore.objects.create(foursome=fs, player=p, hole_number=h,
                                     gross_score=4, handicap_strokes=0)
        self.golfers.append(g)
        return g, rnd

    def state(self, **kw):
        with mock.patch('services.live_activity_registry.activity_state',
                        return_value=_card(**kw)):
            return laf.following_state(self.me)


class WhoIsOnTheCardTests(_Base):
    def test_nobody_playing_is_no_card(self):
        self.assertEqual(self.state(), {})

    def test_he_must_have_scored(self):
        self.golfer('Dave', '+13105550102', thru=0)
        self.assertEqual(self.state(), {})

    def test_a_private_round_is_not_on_it(self):
        self.golfer('Dave', '+13105550102', private=True)
        self.assertEqual(self.state(), {})

    def test_a_requested_follow_is_not_on_it(self):
        self.golfer('Dave', '+13105550102')
        Follow.objects.update(status=Follow.REQUESTED)
        self.assertEqual(self.state(), {})

    def test_a_finished_round_is_not_on_it(self):
        _, rnd = self.golfer('Dave', '+13105550102')
        rnd.status = 'complete'; rnd.save()
        self.assertEqual(self.state(), {})

    def test_a_round_i_am_playing_in_gets_my_own_card(self):
        _, rnd = self.golfer('Dave', '+13105550102')
        p = Player.objects.create(account=rnd.account, name='Paul',
                                  phone=self.me.phone,
                                  handicap_index=Decimal('9'))
        FoursomeMembership.objects.create(
            foursome=rnd.foursomes.first(), player=p, course_handicap=9,
            playing_handicap=9)
        self.assertEqual(self.state(), {})


class OneGolferTests(_Base):
    def test_his_own_card_retitled(self):
        self.golfer('Dave', '+13105550102')
        s = self.state()
        self.assertEqual(s['header']['game'], 'FOLLOWING · SKINS')
        self.assertEqual(s['who'], 'DAVE · DAVE GC')
        self.assertEqual(s['kind'], 'skins')          # drawn by every build
        self.assertEqual(s['footer']['money'], '+$20 so far')


class ManyGolfersTests(_Base):
    def test_gated_until_the_build_falls_back_to_one_card(self):
        self.golfer('Dave', '+13105550102')
        self.golfer('Al', '+13105550103')
        s = self.state()
        self.assertNotEqual(s.get('kind'), 'following')
        self.assertEqual(s['header']['game'], 'FOLLOWING · SKINS')

    def _shipped(self):
        return mock.patch('services.live_activity_following._shipped',
                          return_value=True)

    def test_two_or_three_are_rows(self):
        self.golfer('Dave', '+13105550102')
        self.golfer('Al', '+13105550103', thru=5)
        with self._shipped():
            s = self.state(money='-$10 so far')
        self.assertEqual(s['kind'], 'following')
        self.assertEqual(s['header']['game'], 'FOLLOWING · 2 ROUNDS')
        self.assertEqual({r['label'] for r in s['rows']}, {'Dave', 'Al'})
        r = [x for x in s['rows'] if x['label'] == 'Al'][0]
        self.assertEqual(r['note'], 'Skins · Al GC · thru 5')
        self.assertEqual((r['money'], r['moneyColour']), ('−$10'.replace('−', '-'), 'orange'))

    def test_money_colour(self):
        self.assertEqual(laf._money(_card(money='+$20 so far')), ('+$20', 'blue'))
        self.assertEqual(laf._money(_card(money='−$5 so far')), ('−$5', 'orange'))
        self.assertEqual(laf._money(_card(money='')), ('', 'neutral'))

    def test_four_or_more_is_a_summary_that_counts_golfers(self):
        for i, n in enumerate(['A', 'B', 'C', 'D']):
            self.golfer(n, f'+1310555020{i}')
        with self._shipped():
            s = self.state()
        self.assertEqual(s['number']['text'], '4 golfers')
        self.assertEqual(s['rows'], [])
        self.assertIn('Open Halved', s['footer']['context'])
        for n in 'ABCD':
            self.assertIn(n, s['ribbon'])

    def test_one_event_is_named_in_the_header(self):
        from tournament.models import Tournament
        from datetime import date
        t = Tournament.objects.create(account=self.me.account, name='Club Champ',
                                      start_date=date(2026, 12, 8),
                                      end_date=date(2026, 12, 8))
        self.golfer('Dave', '+13105550102', tournament=t)
        self.golfer('Al', '+13105550103', tournament=t)
        with self._shipped():
            s = self.state()
        self.assertEqual(s['header']['game'], 'FOLLOWING · CLUB CHAMP')


class DeliveryTests(_Base):
    def setUp(self):
        super().setUp()
        LiveActivityStartToken.objects.create(user=self.me, token='STARTTOK')
        self.golfer('Dave', '+13105550102')

    def _go(self):
        with mock.patch('services.live_activity_push.is_enabled', return_value=True), \
                mock.patch('services.live_activity_registry.activity_state',
                           return_value=_card()), \
                mock.patch('services.live_activity_push.send_start',
                           return_value=True) as start, \
                mock.patch('services.live_activity_push.send_state',
                           return_value=True) as upd:
            laf.push_following(self.me)
        return start, upd

    def test_raises_a_card_with_round_zero(self):
        start, upd = self._go()
        start.assert_called_once()
        self.assertEqual(start.call_args.kwargs['round_id'], 0)
        upd.assert_not_called()

    def test_does_not_stack_a_second_start(self):
        self._go()
        start, _ = self._go()
        start.assert_not_called()

    def test_updates_once_the_phone_has_a_token(self):
        FollowingActivity.objects.update_or_create(
            user=self.me, defaults={'token': 'ACTTOK'})
        start, upd = self._go()
        upd.assert_called_once()
        self.assertEqual(upd.call_args.args[0], 'ACTTOK')
        start.assert_not_called()

    def test_ends_when_nobody_is_playing_any_more(self):
        FollowingActivity.objects.update_or_create(
            user=self.me, defaults={'token': 'ACTTOK'})
        Round.objects.update(status='complete')
        with mock.patch('services.live_activity_push.is_enabled', return_value=True), \
                mock.patch('services.live_activity_push.send_state') as upd:
            laf.push_following(self.me)
        self.assertEqual(upd.call_args.kwargs['event'], 'end')
        self.assertEqual(FollowingActivity.objects.get(user=self.me).token, '')

    def test_the_token_endpoint(self):
        from rest_framework.test import APIClient
        c = APIClient(); c.force_authenticate(self.me)
        c.post('/api/live-activity/following-token/', {'token': 'T1'})
        self.assertEqual(FollowingActivity.objects.get(user=self.me).token, 'T1')
        c.delete('/api/live-activity/following-token/')
        self.assertEqual(FollowingActivity.objects.get(user=self.me).token, '')


class NoDuplicateRoundCardTests(_Base):
    def test_a_follower_is_not_a_per_round_board_recipient(self):
        from services.live_activity_registry import board_recipients
        _, rnd = self.golfer('Dave', '+13105550102')
        Watcher.objects.create(round=rnd, phone=self.me.phone, via_follow=True)
        self.assertNotIn(self.me.id, board_recipients(rnd))
        Watcher.objects.update(via_follow=False)        # a direct invite
        self.assertIn(self.me.id, board_recipients(rnd))


class OpeningFrameTests(_Base):
    def test_the_app_can_ask_for_the_frame(self):
        from rest_framework.test import APIClient
        self.golfer('Dave', '+13105550102')
        c = APIClient(); c.force_authenticate(self.me)
        with mock.patch('services.live_activity_push.is_enabled', return_value=True), \
                mock.patch('services.live_activity_registry.activity_state',
                           return_value=_card()):
            r = c.get('/api/live-activity/following-state/')
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.data['state']['header']['game'], 'FOLLOWING · SKINS')

    def test_nothing_playing_is_an_empty_answer(self):
        from rest_framework.test import APIClient
        c = APIClient(); c.force_authenticate(self.me)
        with mock.patch('services.live_activity_push.is_enabled', return_value=True):
            self.assertEqual(c.get('/api/live-activity/following-state/').data, {})


class StartTokenDiagnosticsTests(_Base):
    def _post(self, **body):
        from rest_framework.test import APIClient
        c = APIClient(); c.force_authenticate(self.me)
        return c.post('/api/live-activity/start-token/',
                      {'token': 'TOK1', **body}, format='json')

    def test_the_phone_says_what_it_can_see(self):
        self._post(ios_version='Version 17.4 (Build 21E219)',
                   app_version='3.1.0+72', activities_enabled=False)
        t = LiveActivityStartToken.objects.get(token='TOK1')
        self.assertEqual(t.ios_version, 'Version 17.4 (Build 21E219)')
        self.assertEqual(t.app_version, '3.1.0+72')
        self.assertIs(t.activities_enabled, False)

    def test_an_older_build_says_nothing_and_that_is_unknown_not_off(self):
        self._post()
        t = LiveActivityStartToken.objects.get(token='TOK1')
        self.assertIsNone(t.activities_enabled)
        self.assertEqual(t.ios_version, '')

    def test_a_later_post_without_info_keeps_what_we_knew(self):
        self._post(ios_version='17.4', activities_enabled=True)
        self._post()
        t = LiveActivityStartToken.objects.get(token='TOK1')
        self.assertEqual(t.ios_version, '17.4')
        self.assertIs(t.activities_enabled, True)

    def test_apples_answer_is_kept_on_the_row(self):
        from services import live_activity_push as push
        LiveActivityStartToken.objects.create(user=self.me, token='TOK2')
        resp = mock.Mock(status_code=400)
        resp.json.return_value = {'reason': 'BadDeviceToken'}
        push._record_start_result('TOK2', {'aps': {'event': 'start'}}, resp)
        t = LiveActivityStartToken.objects.get(token='TOK2')
        self.assertEqual((t.last_push_status, t.last_push_reason),
                         (400, 'BadDeviceToken'))

    def test_an_update_push_does_not_touch_it(self):
        from services import live_activity_push as push
        LiveActivityStartToken.objects.create(user=self.me, token='TOK3')
        push._record_start_result('TOK3', {'aps': {'event': 'update'}},
                                  mock.Mock(status_code=200))
        self.assertIsNone(LiveActivityStartToken.objects.get(token='TOK3').last_push_status)

    def test_the_report_runs(self):
        from io import StringIO
        from django.core.management import call_command
        LiveActivityStartToken.objects.create(user=self.me, token='TOK4',
                                              ios_version='17.4', activities_enabled=False)
        out = StringIO(); call_command('live_activity_report', stdout=out)
        self.assertIn('NO', out.getvalue())
