"""Six Point Scotch on the wire."""
from decimal import Decimal

from django.test import TestCase
from django.urls import reverse
from rest_framework.test import APIClient

from accounts.models import Account, User
from core.models import Course, Player, Tee
from tournament.models import Foursome, FoursomeMembership, Round

HOLES = [{'number': n, 'par': 4, 'stroke_index': n, 'yards': 400}
         for n in range(1, 19)]


class ScotchEndpointTests(TestCase):

    def setUp(self):
        self.acct = Account.objects.create(name="Paul's Golf")
        self.user = User.objects.create_user(username='paul', account=self.acct)
        self.client = APIClient()
        self.client.force_authenticate(self.user)
        course = Course.objects.create(account=self.acct, name='Tilden')
        self.tee = Tee.objects.create(course=course, tee_name='White',
                                      slope=113, course_rating=Decimal('72.0'),
                                      par=72, holes=HOLES)
        self.round = Round.objects.create(
            account=self.acct, course=course, round_number=1,
            status='in_progress', active_games=[],
            primary_game='six_point_scotch')
        self.fs = Foursome.objects.create(round=self.round, group_number=1)
        self.pid = {}
        for name in ('Paul Lipkin', 'Larry Stone', 'Jim Moran', 'Ryan Hale'):
            p = Player.objects.create(account=self.acct, name=name,
                                      handicap_index=Decimal('0'))
            FoursomeMembership.objects.create(
                foursome=self.fs, player=p, tee=self.tee,
                course_handicap=0, playing_handicap=0)
            self.pid[name.split()[0]] = p.id

    def _setup(self, **kw):
        body = {'side1_ids': [self.pid['Paul'], self.pid['Larry']],
                'side2_ids': [self.pid['Jim'], self.pid['Ryan']],
                'handicap_mode': 'gross', 'stake': '1.00', **kw}
        return self.client.post(
            reverse('api-scotch-setup', args=[self.fs.id]), body, format='json')

    def _post_hole(self, hole, gross):
        r = self.client.post(
            reverse('api-score-submit', args=[self.fs.id]),
            {'hole_number': hole,
             'scores': [{'player_id': self.pid[n], 'gross_score': g}
                        for n, g in gross.items()]}, format='json')
        assert r.status_code in (200, 201), r.content
        return r

    def _closest(self, hole, **kw):
        return self.client.post(
            reverse('api-scotch-closest', args=[self.fs.id]),
            {'hole_number': hole, **kw}, format='json')

    def test_setup_saves_and_turns_the_game_on(self):
        r = self._setup()
        self.assertEqual(r.status_code, 201)
        self.assertEqual([s['label'] for s in r.data['sides']],
                         ['PL/LS', 'JM/RH'])
        self.round.refresh_from_db()
        self.assertEqual(self.round.active_games, ['six_point_scotch'])

    def test_a_bad_setup_says_why(self):
        r = self._setup(side2_ids=[self.pid['Larry'], self.pid['Ryan']])
        self.assertEqual(r.status_code, 400)
        self.assertIn('both sides', r.data['detail'])

    def test_the_save_returns_the_card(self):
        self._setup()
        r = self._post_hole(1, {'Paul': 4, 'Larry': 4, 'Jim': 5, 'Ryan': 5})
        card = r.data.get('six_point_scotch_hole')
        self.assertIsNotNone(card, 'the tray must not cost a second request')
        self.assertTrue(card['needs_closest'])
        self.assertFalse(card['settled'])

    def test_answering_closest_settles_the_hole_and_returns_the_card(self):
        self._setup()
        self._post_hole(1, {'Paul': 4, 'Larry': 4, 'Jim': 5, 'Ryan': 5})
        r = self._closest(1, nobody=True)
        self.assertEqual(r.status_code, 200)
        self.assertTrue(r.data['six_point_scotch_hole']['settled'])
        self.assertEqual(r.data['summary']['match'], 4)

    def test_closest_needs_an_answer(self):
        self._setup()
        self.assertEqual(self._closest(1).status_code, 400)

    def test_unpicking_returns_the_hole_to_waiting(self):
        self._setup()
        self._post_hole(1, {'Paul': 4, 'Larry': 4, 'Jim': 5, 'Ryan': 5})
        self._closest(1, nobody=True)
        r = self.client.delete(
            reverse('api-scotch-closest', args=[self.fs.id]),
            {'hole_number': 1}, format='json')
        self.assertEqual(r.status_code, 200)
        self.assertFalse(r.data['six_point_scotch_hole']['settled'])

    def test_a_press_by_hand_goes_through_the_endpoint(self):
        self._setup(press_mode='hand')
        self._post_hole(1, {'Paul': 4, 'Larry': 4, 'Jim': 5, 'Ryan': 5})
        self._closest(1, nobody=True)
        r = self.client.post(
            reverse('api-scotch-press', args=[self.fs.id]),
            {'side': 2, 'hole_number': 1}, format='json')
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.data['summary']['presses'][0]['from_hole'], 2)
        bad = self.client.post(
            reverse('api-scotch-press', args=[self.fs.id]),
            {'side': 1, 'hole_number': 1}, format='json')
        self.assertEqual(bad.status_code, 400)

    def test_a_twist_goes_through_the_endpoint(self):
        self._setup(twist=True)
        url = reverse('api-scotch-twist', args=[self.fs.id])
        # Level match: nobody is trailing.
        r = self.client.post(url, {'hole_number': 1, 'level': 1}, format='json')
        self.assertEqual(r.status_code, 400)
        self._post_hole(1, {'Paul': 4, 'Larry': 4, 'Jim': 5, 'Ryan': 5})
        self._closest(1, nobody=True)
        r = self.client.post(url, {'hole_number': 2, 'level': 1}, format='json')
        self.assertEqual(r.status_code, 200)
        tw = r.data['six_point_scotch_hole']['twist']
        self.assertEqual((tw['level'], tw['mult'], tw['trailing']), (1, 2, 2))
        r = self.client.post(url, {'hole_number': 2, 'level': 7}, format='json')
        self.assertEqual(r.status_code, 400)
        r = self.client.post(url, {}, format='json')
        self.assertEqual(r.status_code, 400)

    def test_the_leaderboard_and_foursome_report_it(self):
        self._setup()
        self._post_hole(1, {'Paul': 4, 'Larry': 4, 'Jim': 5, 'Ryan': 5})
        r = self.client.get(reverse('api-leaderboard', args=[self.round.id]))
        self.assertIn('six_point_scotch', r.data['games'])
        d = self.client.get(reverse('api-round-detail', args=[self.round.id]))
        self.assertIn('six_point_scotch',
                      d.data['foursomes'][0]['configured_games'])

    def test_another_account_is_refused(self):
        other = User.objects.create_user(
            username='eve', account=Account.objects.create(name='Eve'))
        c = APIClient()
        c.force_authenticate(other)
        r = c.post(reverse('api-scotch-setup', args=[self.fs.id]),
                   {'side1_ids': [1, 2], 'side2_ids': [3, 4]}, format='json')
        self.assertEqual(r.status_code, 404)
