"""Wolf Hammer on the wire."""
from decimal import Decimal

from django.test import TestCase
from django.urls import reverse
from rest_framework.test import APIClient

from accounts.models import Account, User
from core.models import Course, Player, Tee
from tournament.models import Foursome, FoursomeMembership, Round

HOLES = [{'number': n, 'par': 4, 'stroke_index': n, 'yards': 400}
         for n in range(1, 19)]
NAMES = ('Paul Lipkin', 'Larry Stone', 'Jim Moran', 'Ryan Hale')


class WolfHammerEndpointTests(TestCase):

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
            status='in_progress', active_games=[], primary_game='wolf_hammer')
        self.fs = Foursome.objects.create(round=self.round, group_number=1)
        self.pid = {}
        for name in NAMES:
            p = Player.objects.create(account=self.acct, name=name,
                                      handicap_index=Decimal('0'))
            FoursomeMembership.objects.create(
                foursome=self.fs, player=p, tee=self.tee,
                course_handicap=0, playing_handicap=0)
            self.pid[name.split()[0]] = p.id

    def url(self, name, *a):
        return reverse(name, args=[self.fs.id, *a])

    def setup_game(self, **kw):
        body = {'order': [self.pid[n.split()[0]] for n in NAMES],
                'dot_value': '1.00', 'handicap_mode': 'gross', **kw}
        return self.client.post(self.url('api-wolf-hammer-setup'), body,
                                format='json')

    def post(self, name, body, method='post'):
        return getattr(self.client, method)(self.url(name), body, format='json')

    def score(self, hole, gross):
        r = self.client.post(
            self.url('api-score-submit'),
            {'hole_number': hole,
             'scores': [{'player_id': self.pid[n], 'gross_score': g}
                        for n, g in gross.items()]}, format='json')
        assert r.status_code in (200, 201), r.content
        return r

    def test_setup_saves_and_turns_the_game_on(self):
        r = self.setup_game()
        self.assertEqual(r.status_code, 201, r.content)
        self.round.refresh_from_db()
        self.assertEqual(self.round.active_games, ['wolf_hammer'])
        g = self.client.get(self.url('api-wolf-hammer-setup')).data
        self.assertTrue(g['configured'])
        self.assertIn('hole', g['junk'])
        self.assertEqual(len(g['catalogue']), 29)

    def test_an_unconfigured_setup_get_carries_the_defaults(self):
        g = self.client.get(self.url('api-wolf-hammer-setup')).data
        self.assertFalse(g['configured'])
        self.assertIn('hole', g['junk'])

    def test_straight_net_is_refused(self):
        r = self.setup_game(handicap_mode='net')
        self.assertEqual(r.status_code, 400)

    def test_a_bad_order_says_why(self):
        r = self.setup_game(order=[1, 2, 3, 3])
        self.assertEqual(r.status_code, 400)

    def test_the_call_comes_back_with_the_card(self):
        self.setup_game()
        r = self.post('api-wolf-hammer-call',
                      {'hole_number': 1, 'call': 'blind'})
        self.assertEqual(r.status_code, 200, r.content)
        self.assertEqual(r.data['wolf_hammer_hole']['call']['total_mult'], 4)

    def test_a_refusal_is_a_400_with_the_sentence(self):
        self.setup_game()
        r = self.post('api-wolf-hammer-hammer',
                      {'hole_number': 1, 'answer': 'take',
                       'first_thrower': 1})
        self.assertEqual(r.status_code, 400)
        self.assertIn('call', r.data['detail'])

    def test_the_hammer_and_its_undo(self):
        self.setup_game()
        self.post('api-wolf-hammer-call',
                  {'hole_number': 1, 'call': 'partner',
                   'partner_id': self.pid['Larry']})
        r = self.post('api-wolf-hammer-hammer',
                      {'hole_number': 1, 'answer': 'take', 'first_thrower': 1})
        self.assertEqual(r.data['wolf_hammer_hole']['hammer']['riding'], 2)
        r = self.post('api-wolf-hammer-hammer', {'hole_number': 1},
                      method='delete')
        self.assertEqual(r.data['wolf_hammer_hole']['hammer']['riding'], 0)

    def test_the_junk_ticks(self):
        self.setup_game()
        r = self.post('api-wolf-hammer-junk',
                      {'hole_number': 1, 'player_id': self.pid['Paul'],
                       'kinds': ['sandy']})
        self.assertEqual(r.status_code, 200, r.content)
        card = r.data['wolf_hammer_hole']
        paul = next(c for c in card['checklist']
                    if c['player_id'] == self.pid['Paul'])
        self.assertEqual(paul['ticked'], ['sandy'])

    def test_a_posted_score_returns_the_card_with_the_save(self):
        self.setup_game()
        r = self.score(1, {'Paul': 4, 'Larry': 5, 'Jim': 5, 'Ryan': 5})
        self.assertIn('wolf_hammer_hole', r.data)

    def test_the_leaderboard_and_settlement_see_it(self):
        self.setup_game()
        self.post('api-wolf-hammer-call', {'hole_number': 1, 'call': 'blind'})
        self.score(1, {'Paul': 3, 'Larry': 5, 'Jim': 5, 'Ryan': 5})
        lb = self.client.get(
            reverse('api-leaderboard', args=[self.round.id])).data
        block = lb['games']['wolf_hammer']['by_group'][0]['summary']
        self.assertEqual(block['thru'], 1)
        self.assertAlmostEqual(sum(p['net'] for p in block['players']), 0)
        from services.settlement import round_settlement
        self.round.refresh_from_db()
        s = round_settlement(self.round, min_games=1)
        self.assertIsNotNone(s)

    def test_a_cross_account_user_cannot_reach_it(self):
        other = User.objects.create_user(
            username='mallory', account=Account.objects.create(name='X'))
        c = APIClient()
        c.force_authenticate(other)
        r = c.get(self.url('api-wolf-hammer'))
        self.assertEqual(r.status_code, 404)
