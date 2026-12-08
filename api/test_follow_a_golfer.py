"""Follow a golfer (handoff-follow-a-golfer): approval, the first-score
trigger, private, and who is NOT a follower."""
from decimal import Decimal
from unittest import mock

from django.contrib.auth import get_user_model
from django.test import TestCase
from rest_framework.test import APIClient

from accounts.models import Account, Follow
from core.models import Course, Player
from services import following
from tournament.models import (
    Foursome, FoursomeMembership, Round, Watcher,
)

User = get_user_model()


def _user(name, phone, *, roster=()):
    """A Halved user with his own account, his own Player row, and the given
    other users in his My Golfers (by phone)."""
    acct = Account.objects.create(name=f"{name}'s Golf")
    u = User.objects.create_user(username=phone, account=acct, phone=phone)
    Player.objects.create(account=acct, name=name, phone=phone, user=u,
                          handicap_index=Decimal('10.0'))
    for other_name, other_phone in roster:
        Player.objects.create(account=acct, name=other_name, phone=other_phone,
                              handicap_index=Decimal('10.0'))
    return u


def _api(user):
    c = APIClient()
    c.force_authenticate(user)
    return c


class _Base(TestCase):
    def setUp(self):
        self.paul = _user('Paul', '+13105550101',
                          roster=[('Dave', '+13105550102')])
        # Dave has Paul in HIS list too — which used to auto-approve and no
        # longer does: every follow waits for the golfer.
        self.dave = _user('Dave', '+13105550102',
                          roster=[('Paul', '+13105550101')])
        # Hal does not have Paul → needs approval.
        self.hal = _user('Hal', '+13105550103')
        self.paul_roster_dave = Player.objects.get(
            account=self.paul.account, phone='+13105550102')

    def _request(self, follower, golfer_user):
        p = Player.objects.get(account=follower.account, phone=golfer_user.phone)
        return _api(follower).post('/api/following/request/', {'player_id': p.id})


class RequestFlowTests(_Base):
    def test_even_mutual_rosters_wait_for_the_golfer(self):
        """Reported from testing: Ryan followed Paul, who had Ryan in My
        Golfers, and it went through with no chance to approve."""
        r = self._request(self.paul, self.dave)
        self.assertEqual(r.status_code, 201)
        self.assertEqual(r.data['status'], 'requested')
        # and the golfer has something to approve
        reqs = _api(self.dave).get('/api/following/').data['requests']
        self.assertEqual([x['name'] for x in reqs], ['Paul'])
        self.assertEqual(_api(self.dave).post(
            f"/api/following/{r.data['id']}/").data['status'], 'approved')

    def test_otherwise_it_waits_for_the_golfer(self):
        Player.objects.create(account=self.paul.account, name='Hal',
                              phone=self.hal.phone, handicap_index=Decimal('9'))
        r = self._request(self.paul, self.hal)
        self.assertEqual(r.data['status'], 'requested')
        self.assertEqual(_api(self.hal).get('/api/following/').data['requests'][0]['name'], 'Paul')

    def test_only_the_golfer_approves(self):
        Player.objects.create(account=self.paul.account, name='Hal',
                              phone=self.hal.phone, handicap_index=Decimal('9'))
        fid = self._request(self.paul, self.hal).data['id']
        self.assertEqual(_api(self.paul).post(f'/api/following/{fid}/').status_code, 403)
        self.assertEqual(_api(self.hal).post(f'/api/following/{fid}/').data['status'], 'approved')

    def test_a_golfer_not_on_halved_is_refused(self):
        Player.objects.create(account=self.paul.account, name='Ghost',
                              phone='+13105559999', handicap_index=Decimal('9'))
        p = Player.objects.get(phone='+13105559999')
        r = _api(self.paul).post('/api/following/request/', {'player_id': p.id})
        self.assertEqual(r.status_code, 400)

    def test_either_side_can_delete_and_a_stranger_cannot(self):
        fid = self._request(self.paul, self.dave).data['id']
        self.assertEqual(_api(self.hal).delete(f'/api/following/{fid}/').status_code, 404)
        self.assertEqual(_api(self.dave).delete(f'/api/following/{fid}/').status_code, 204)
        self.assertFalse(Follow.objects.exists())

    def test_asking_twice_is_one_row(self):
        self._request(self.paul, self.dave)
        r = self._request(self.paul, self.dave)
        self.assertEqual(r.status_code, 200)
        self.assertEqual(Follow.objects.count(), 1)

    def test_you_cannot_follow_yourself(self):
        me = Player.objects.get(user=self.paul)
        r = _api(self.paul).post('/api/following/request/', {'player_id': me.id})
        self.assertEqual(r.status_code, 400)


class FirstScoreTests(_Base):
    def setUp(self):
        super().setUp()
        Follow.objects.create(follower=self.paul, golfer=self.dave,
                              status=Follow.APPROVED)
        # Dave plays in HIS account's round.
        course = Course.objects.create(account=self.dave.account, name='Claremont')
        self.round = Round.objects.create(account=self.dave.account, course=course,
                                          status='in_progress', active_games=['nassau'])
        self.fs = Foursome.objects.create(round=self.round, group_number=1)
        self.dave_p = Player.objects.get(user=self.dave)
        self.m = FoursomeMembership.objects.create(
            foursome=self.fs, player=self.dave_p, course_handicap=10,
            playing_handicap=10)

    def _fire(self):
        with mock.patch('services.following._notify') as n:
            following.on_first_scores(self.fs, [self.dave_p.id])
        return n

    def test_his_first_score_makes_the_follower_a_watcher_and_tells_him(self):
        n = self._fire()
        w = Watcher.objects.get(round=self.round)
        self.assertEqual(w.phone, self.paul.phone)
        self.assertTrue(w.via_follow)
        self.assertEqual(n.call_args.args[0], self.paul)
        self.assertIn('teed off', n.call_args.args[1])

    def test_it_is_idempotent(self):
        self._fire(); n = self._fire()
        self.assertEqual(Watcher.objects.count(), 1)
        n.assert_not_called()

    def test_a_private_golfer_is_not_followed(self):
        self.m.private_from_followers = True; self.m.save()
        self._fire()
        self.assertFalse(Watcher.objects.exists())

    def test_a_requested_follow_is_not_a_follow(self):
        Follow.objects.update(status=Follow.REQUESTED)
        self._fire()
        self.assertFalse(Watcher.objects.exists())

    def test_a_follower_playing_in_the_round_gets_his_own_card(self):
        # Paul is in the round (phone-matched player), so he is not a watcher.
        p = Player.objects.create(account=self.dave.account, name='Paul',
                                  phone=self.paul.phone, handicap_index=Decimal('9'))
        FoursomeMembership.objects.create(foursome=self.fs, player=p,
                                          course_handicap=9, playing_handicap=9)
        self._fire()
        self.assertFalse(Watcher.objects.exists())

    def test_only_his_own_followers_follow_this_round(self):
        # Hal follows nobody; Paul follows Dave. Another golfer's follower is
        # not pulled in by Dave's score.
        Follow.objects.create(follower=self.hal, golfer=self.paul,
                              status=Follow.APPROVED)
        self._fire()
        self.assertEqual(list(Watcher.objects.values_list('phone', flat=True)),
                         [self.paul.phone])

    def test_going_private_drops_the_follow_row_but_keeps_an_invite(self):
        self._fire()
        Watcher.objects.create(round=self.round, phone='+13105550103',
                               invited_by=self.dave_p)  # a direct invite
        following.set_private(self.m, True)
        self.assertEqual(list(Watcher.objects.values_list('phone', flat=True)),
                         ['+13105550103'])

    def test_scorers_not_started_ignores_golfers_who_already_scored(self):
        from scoring.models import HoleScore
        self.assertEqual(following.scorers_not_started(self.fs, [self.dave_p.id]),
                         {self.dave_p.id})
        HoleScore.objects.create(foursome=self.fs, player=self.dave_p,
                                 hole_number=1, gross_score=4, handicap_strokes=0)
        self.assertEqual(following.scorers_not_started(self.fs, [self.dave_p.id]), set())


class EndToEndTests(FirstScoreTests):
    def test_a_posted_score_triggers_it(self):
        from tournament.models import FoursomeMembership
        tee_needed = self.m  # the score endpoint needs a tee
        from core.models import Tee
        course = self.round.course
        tee = Tee.objects.create(course=course, tee_name='White', slope=120,
                                 course_rating=Decimal('70.0'), par=72, holes=[
            {'number': i, 'par': 4, 'stroke_index': i, 'yards': 380}
            for i in range(1, 19)])
        tee_needed.tee = tee; tee_needed.save()
        with mock.patch('services.following._notify'), \
                self.captureOnCommitCallbacks(execute=True):
            r = _api(self.dave).post(
                f'/api/foursomes/{self.fs.id}/scores/',
                {'hole_number': 1, 'scores': [
                    {'player_id': self.dave_p.id, 'gross_score': 4}]},
                format='json')
        self.assertEqual(r.status_code, 200, r.data)
        self.assertTrue(Watcher.objects.filter(round=self.round, via_follow=True).exists())
