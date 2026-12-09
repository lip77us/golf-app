"""Stop watching (handoff-stop-watching): the watcher row really goes, his
Live Activity ends, nobody is told, Undo restores it exactly, and a follow's
"this round only" sticks."""
from decimal import Decimal
from unittest import mock

from django.contrib.auth import get_user_model
from django.test import TestCase
from rest_framework.test import APIClient

from accounts.models import Account, Follow
from core.models import Course, Player
from services import following
from services.live_activity_registry import board_recipients
from tournament.models import (
    Foursome, FoursomeMembership, LiveActivityToken, Round, Tournament,
    WatchStop, Watcher,
)

User = get_user_model()


def _user(name, phone):
    acct = Account.objects.create(name=f"{name}'s Golf")
    u = User.objects.create_user(username=phone, account=acct, phone=phone)
    p = Player.objects.create(account=acct, name=name, phone=phone, user=u,
                              handicap_index=Decimal('10.0'))
    return u, p


def _api(user):
    c = APIClient()
    c.force_authenticate(user)
    return c


class _Base(TestCase):
    def setUp(self):
        self.dave, self.dave_p = _user('Dave', '+13105550102')
        self.paul, self.paul_p = _user('Paul', '+13105550101')
        course = Course.objects.create(account=self.dave.account, name='Claremont')
        self.round = Round.objects.create(
            account=self.dave.account, course=course, status='in_progress',
            active_games=['nassau'])
        self.fs = Foursome.objects.create(round=self.round, group_number=1)
        FoursomeMembership.objects.create(
            foursome=self.fs, player=self.dave_p, course_handicap=10,
            playing_handicap=10)

    def watch(self, *, via_follow=False, name='Paul', invited_by=None):
        return Watcher.objects.create(
            round=self.round, phone=self.paul.phone, name=name,
            invited_by=invited_by or self.dave_p, via_follow=via_follow)

    def stop(self, **body):
        return _api(self.paul).post(
            f'/api/rounds/{self.round.id}/stop-watching/', body, format='json')

    def undo(self):
        return _api(self.paul).delete(
            f'/api/rounds/{self.round.id}/stop-watching/')


class StopTests(_Base):
    def test_the_watcher_row_is_gone_and_he_leaves_the_recipients(self):
        self.watch()
        self.assertIn(self.paul.id, board_recipients(self.round))
        r = self.stop()
        self.assertEqual(r.status_code, 200)
        self.assertFalse(Watcher.objects.filter(round=self.round).exists())
        self.assertNotIn(self.paul.id, board_recipients(self.round))

    def test_his_live_activity_is_ended_and_the_token_dropped(self):
        self.watch()
        LiveActivityToken.objects.create(round=self.round, user=self.paul,
                                         token='abc')
        with mock.patch('services.live_activity_push.send_state') as send:
            with self.captureOnCommitCallbacks(execute=True):
                self.stop()
        send.assert_called_once()
        self.assertEqual(send.call_args.kwargs.get('event'), 'end')
        self.assertFalse(LiveActivityToken.objects.filter(round=self.round).exists())

    def test_somebody_elses_activity_is_untouched(self):
        self.watch()
        other, _ = _user('Zed', '+13105550109')
        LiveActivityToken.objects.create(round=self.round, user=other, token='z')
        with mock.patch('services.live_activity_push.send_state'):
            with self.captureOnCommitCallbacks(execute=True):
                self.stop()
        self.assertTrue(LiveActivityToken.objects.filter(user=other).exists())

    def test_nobody_is_notified(self):
        self.watch()
        with mock.patch('services.push.send_push') as sp, \
                mock.patch('services.following._notify') as n:
            self.stop()
        sp.assert_not_called()
        n.assert_not_called()

    def test_not_a_watcher_is_a_404(self):
        self.assertEqual(self.stop().status_code, 404)

    def test_someone_elses_row_is_not_touched(self):
        other, _ = _user('Zed', '+13105550109')
        Watcher.objects.create(round=self.round, phone=other.phone, name='Zed')
        self.watch()
        self.stop()
        self.assertEqual(Watcher.objects.filter(round=self.round).count(), 1)

    def test_a_completed_round_just_leaves_the_list(self):
        self.round.status = 'complete'
        self.round.save()
        self.watch()
        self.assertEqual(self.stop().status_code, 200)
        self.assertFalse(Watcher.objects.exists())


class UndoTests(_Base):
    def test_undo_recreates_the_row_exactly(self):
        w = self.watch(name='Paulie', via_follow=True)
        self.stop()
        self.assertEqual(self.undo().status_code, 200)
        back = Watcher.objects.get(round=self.round)
        self.assertEqual((back.name, back.invited_by_id, back.via_follow),
                         ('Paulie', self.dave_p.id, True))
        self.assertFalse(WatchStop.objects.exists())

    def test_undo_with_nothing_to_undo_is_a_404(self):
        self.assertEqual(self.undo().status_code, 404)

    def test_undo_does_not_need_him_to_still_be_able_to_read_the_round(self):
        """After stopping he is no longer a reader, so undo cannot be gated on
        reading — it is authorised by the stop record."""
        self.watch()
        self.stop()
        self.assertEqual(
            _api(self.paul).get(f'/api/rounds/{self.round.id}/leaderboard/'
                                ).status_code, 404)
        self.assertEqual(self.undo().status_code, 200)


class FollowTests(_Base):
    def setUp(self):
        super().setUp()
        self.follow = Follow.objects.create(
            follower=self.paul, golfer=self.dave, status=Follow.APPROVED)
        self.watch(via_follow=True, invited_by=self.dave_p)

    def test_this_round_only_sticks_when_the_golfer_scores_again(self):
        self.stop(mode='round')
        self.assertTrue(Follow.objects.filter(pk=self.follow.pk).exists())
        with mock.patch('services.following._notify'):
            following.on_first_scores(self.fs, [self.dave_p.id])
        self.assertFalse(Watcher.objects.filter(round=self.round).exists())

    def test_his_next_round_still_comes(self):
        self.stop(mode='round')
        course = self.round.course
        nxt = Round.objects.create(account=self.dave.account, course=course,
                                   status='in_progress', active_games=['nassau'])
        fs2 = Foursome.objects.create(round=nxt, group_number=1)
        FoursomeMembership.objects.create(
            foursome=fs2, player=self.dave_p, course_handicap=10,
            playing_handicap=10)
        with mock.patch('services.following._notify'):
            following.on_first_scores(fs2, [self.dave_p.id])
        self.assertTrue(Watcher.objects.filter(round=nxt, phone=self.paul.phone
                                               ).exists())

    def test_unfollow_deletes_the_follow_too(self):
        r = self.stop(mode='unfollow')
        self.assertTrue(r.data['unfollowed'])
        self.assertFalse(Follow.objects.exists())

    def test_undoing_an_unfollow_restores_the_follow(self):
        self.stop(mode='unfollow')
        self.undo()
        self.assertTrue(Follow.objects.filter(
            follower=self.paul, golfer=self.dave,
            status=Follow.APPROVED).exists())
        self.assertTrue(Watcher.objects.filter(round=self.round).exists())

    def test_unfollow_is_refused_for_a_watch_that_is_not_a_follow(self):
        Watcher.objects.all().delete()
        self.watch(via_follow=False)
        r = self.stop(mode='unfollow')
        self.assertEqual(r.status_code, 404)
        self.assertTrue(Watcher.objects.exists())     # nothing half-done

    def test_a_new_invite_is_never_blocked_by_a_stop(self):
        self.stop(mode='round')
        Watcher.objects.create(round=self.round, phone=self.paul.phone,
                               name='Paul', invited_by=self.dave_p)
        self.assertIn(self.paul.id, board_recipients(self.round))

    def test_the_following_card_drops_a_stopped_round(self):
        from services.live_activity_following import _golfer_rows
        from scoring.models import HoleScore
        HoleScore.objects.create(foursome=self.fs, player=self.dave_p,
                                 hole_number=1, gross_score=4)
        with mock.patch('services.live_activity_registry.activity_state',
                        return_value={'kind': 'x'}):
            self.assertEqual(len(_golfer_rows(self.paul)), 1)
            self.stop(mode='round')
            self.assertEqual(_golfer_rows(self.paul), [])


class TournamentTests(TestCase):
    def setUp(self):
        self.dave, self.dave_p = _user('Dave', '+13105550102')
        self.paul, self.paul_p = _user('Paul', '+13105550101')
        self.t = Tournament.objects.create(account=self.dave.account,
                                           name='Cup', start_date='2026-12-08')
        course = Course.objects.create(account=self.dave.account, name='C')
        self.r1 = Round.objects.create(account=self.dave.account, tournament=self.t,
                                       course=course, round_number=1,
                                       status='in_progress', active_games=[])
        # a tournament watch link writes the tournament row AND a round row
        Watcher.objects.create(tournament=self.t, phone=self.paul.phone, name='P')
        Watcher.objects.create(round=self.r1, phone=self.paul.phone, name='P')

    def test_stopping_a_tournament_takes_every_row_and_undo_brings_them_back(self):
        r = _api(self.paul).post(f'/api/tournaments/{self.t.id}/stop-watching/')
        self.assertEqual(r.status_code, 200)
        self.assertFalse(Watcher.objects.exists())
        u = _api(self.paul).delete(f'/api/tournaments/{self.t.id}/stop-watching/')
        self.assertEqual(u.status_code, 200)
        self.assertEqual(Watcher.objects.count(), 2)

    def test_a_stopped_tournament_blocks_the_follow_trigger_for_its_rounds(self):
        from services.watching import has_stopped
        _api(self.paul).post(f'/api/tournaments/{self.t.id}/stop-watching/')
        self.assertTrue(has_stopped(self.paul, round_id=self.r1.id))


class ListTests(_Base):
    def test_the_shared_list_says_why_it_is_there(self):
        self.watch(via_follow=True, invited_by=self.dave_p, name='x')
        rows = _api(self.paul).get('/api/rounds/shared-with-me/').data
        row = next(r for r in rows if r['id'] == self.round.id)
        self.assertTrue(row['via_follow'])
        self.assertEqual(row['followed_name'], 'Dave')

    def test_a_direct_invite_is_not_a_follow(self):
        self.watch()
        row = _api(self.paul).get('/api/rounds/shared-with-me/').data[0]
        self.assertFalse(row['via_follow'])
        self.assertIsNone(row['followed_name'])

    def test_a_stopped_round_is_off_the_list(self):
        self.watch()
        self.stop()
        self.assertEqual(_api(self.paul).get('/api/rounds/shared-with-me/').data, [])
