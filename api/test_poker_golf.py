"""api/test_poker_golf.py — the Poker Golf endpoints and settlement wiring.
(The ranking, deal and pot rules are covered by scoring/tests/test_poker_golf.py.)
"""
from decimal import Decimal

from django.contrib.auth import get_user_model
from django.test import TestCase
from django.urls import reverse
from rest_framework.test import APIClient

from accounts.models import Account
from core.models import Course, Player, Tee
from scoring.models import HoleScore
from tournament.models import Round, Foursome, FoursomeMembership

User = get_user_model()
HOLES = [{'number': n, 'par': (3 if n in (3, 7) else 4),
          'stroke_index': n, 'yards': 400} for n in range(1, 19)]


class PokerGolfEndpointTests(TestCase):
    def setUp(self):
        self.acct = Account.objects.create(name='Poker Club')
        self.user = User.objects.create_user(username='td', account=self.acct)
        self.user.is_account_admin = True
        self.user.save(update_fields=['is_account_admin'])
        course = Course.objects.create(account=self.acct, name='Pebble')
        self.tee = Tee.objects.create(
            course=course, tee_name='White', slope=113,
            course_rating=Decimal('72.0'), par=72, holes=HOLES)
        self.round = Round.objects.create(
            account=self.acct, course=course, status='in_progress',
            active_games=['low_net_round', 'poker_golf'],
            bet_unit=Decimal('1.00'))
        self.fs = Foursome.objects.create(round=self.round, group_number=1)
        self.players = [
            Player.objects.create(account=self.acct, name=n,
                                  handicap_index=Decimal('0'))
            for n in ('A', 'B', 'C', 'D')]
        for p in self.players:
            FoursomeMembership.objects.create(
                foursome=self.fs, player=p, tee=self.tee,
                course_handicap=0, playing_handicap=0)
        self.client = APIClient()
        self.client.force_authenticate(self.user)
        self.ids = [p.id for p in self.players]

    def url(self, name):
        return reverse(name, args=[self.fs.id])

    def setup_game(self, **over):
        body = {'ante': '10', 'penalty': '2'}
        body.update(over)
        return self.client.post(self.url('api-poker-golf-setup'), body,
                                format='json')

    def test_setup_returns_the_summary_with_defaults(self):
        r = self.setup_game()
        self.assertEqual(r.status_code, 201, r.data)
        self.assertTrue(r.data['configured'])
        self.assertEqual(r.data['deck']['left'], 52)
        self.assertEqual(r.data['pot']['total'], 40.0)
        self.assertEqual(len(r.data['players']), 4)

    def test_editing_setup_does_not_redeal(self):
        self.setup_game()
        from games.models import PokerGolfGame
        seed = PokerGolfGame.objects.get(foursome=self.fs).seed
        self.setup_game(ante='20')
        self.assertEqual(PokerGolfGame.objects.get(foursome=self.fs).seed, seed)

    def test_basis_is_a_setup_option_and_is_reported(self):
        self.assertEqual(self.setup_game(birdie_basis='net_so')
                         .data['birdie_basis'], 'net_so')
        self.assertEqual(self.setup_game().data['birdie_basis'], 'gross')

    def test_a_sandy_without_a_par_deals_nothing_and_the_summary_says_so(self):
        self.setup_game()
        HoleScore.objects.create(foursome=self.fs, player_id=self.ids[0],
                                 hole_number=2, gross_score=6)   # a double
        r = self.client.post(self.url('api-poker-golf-tick'), {
            'hole_number': 2,
            'entries': [{'player_id': self.ids[0], 'kinds': ['sandy']}]},
            format='json')
        a = next(p for p in r.data['players'] if p['player_id'] == self.ids[0])
        self.assertEqual(a['n_cards'], 0)
        ok = {(x['player_id'], x['hole']): x['ok'] for x in r.data['sandy_ok']}
        self.assertFalse(ok[(self.ids[0], 2)])

    def test_adding_spots_to_a_poker_golf_round_is_refused(self):
        """Reported from testing: Spots was added to a Poker Golf round from
        the hub's Add side game."""
        r = self.client.post(
            reverse('api-round-add-side-game', args=[self.round.id]),
            {'game': 'spots'}, format='json')
        self.assertEqual(r.status_code, 400)
        self.assertIn('Poker Golf', r.data['detail'])
        self.round.refresh_from_db()
        self.assertNotIn('spots', self.round.active_games)

    def test_adding_poker_golf_to_a_spots_round_is_refused(self):
        self.round.active_games = ['low_net_round', 'spots']
        self.round.save()
        r = self.client.post(
            reverse('api-round-add-side-game', args=[self.round.id]),
            {'game': 'poker_golf'}, format='json')
        self.assertEqual(r.status_code, 400)

    def test_other_side_games_still_add(self):
        r = self.client.post(
            reverse('api-round-add-side-game', args=[self.round.id]),
            {'game': 'skins'}, format='json')
        self.assertEqual(r.status_code, 200, r.data)

    def test_spots_setup_is_refused_on_a_poker_golf_round(self):
        r = self.client.post(self.url('api-spots-setup'),
                             {'bet_unit': '1.00'}, format='json')
        self.assertEqual(r.status_code, 400)

    def test_the_tick_endpoint_explains_an_impossible_one_putt(self):
        self.setup_game()
        self.client.post(self.url('api-poker-golf-greenie'),
                         {'hole_number': 3, 'player_id': self.ids[0]},
                         format='json')
        HoleScore.objects.create(foursome=self.fs, player_id=self.ids[0],
                                 hole_number=3, gross_score=3)
        r = self.client.post(self.url('api-poker-golf-tick'), {
            'hole_number': 3,
            'entries': [{'player_id': self.ids[0], 'kinds': ['oneputt']}]},
            format='json')
        self.assertEqual(r.status_code, 400)
        self.assertIn('putts', r.data['detail'])

    def test_refused_beside_spots(self):
        self.round.active_games = ['spots', 'poker_golf']
        self.round.save()
        r = self.setup_game()
        self.assertEqual(r.status_code, 400)
        self.assertIn('Spots', r.data['detail'])

    def test_tick_then_get_shows_the_card(self):
        self.setup_game()
        HoleScore.objects.create(foursome=self.fs, player_id=self.ids[0],
                                 hole_number=2, gross_score=4)   # a par
        r = self.client.post(self.url('api-poker-golf-tick'), {
            'hole_number': 2,
            'entries': [{'player_id': self.ids[0], 'kinds': ['sandy']}]},
            format='json')
        self.assertEqual(r.status_code, 200, r.data)
        a = next(p for p in r.data['players'] if p['player_id'] == self.ids[0])
        self.assertEqual(a['n_cards'], 1)
        self.assertEqual(r.data['deck']['left'], 51)
        g = self.client.get(self.url('api-poker-golf'))
        self.assertEqual(g.data['holes'][0]['events'][0]['event'], 'sandy')

    def test_greenie_pick_and_clear(self):
        self.setup_game()
        r = self.client.post(self.url('api-poker-golf-greenie'),
                             {'hole_number': 3, 'player_id': self.ids[1]},
                             format='json')
        self.assertEqual(r.status_code, 200)
        for pid in self.ids:
            HoleScore.objects.create(foursome=self.fs, player_id=pid,
                                     hole_number=3, gross_score=3)
        g = self.client.get(self.url('api-poker-golf'))
        b = next(p for p in g.data['players'] if p['player_id'] == self.ids[1])
        self.assertEqual(b['n_cards'], 1)
        d = self.client.delete(self.url('api-poker-golf-greenie'),
                               {'hole_number': 3}, format='json')
        self.assertEqual(d.status_code, 200)

    def test_leaderboard_carries_the_poker_block(self):
        self.setup_game()
        r = self.client.get(reverse('api-leaderboard', args=[self.round.id]))
        self.assertEqual(r.status_code, 200, getattr(r, 'data', None))
        self.assertIn('poker_golf', r.data['games'])
        self.assertIn('poker_golf', [
            g for g in self.client.get(
                reverse('api-round-detail', args=[self.round.id])
            ).data['foursomes'][0]['configured_games']])

    def test_it_settles_zero_sum_into_the_round(self):
        self.setup_game()
        from services.poker_golf import tally_ticks
        HoleScore.objects.create(foursome=self.fs, player_id=self.ids[0],
                                 hole_number=1, gross_score=4)
        tally_ticks(self.fs, 1, [{'player_id': self.ids[0],
                                  'kinds': ['sandy']}])
        self.round.status = 'complete'
        self.round.save()
        from services.settlement import round_settlement
        s = round_settlement(self.round, min_games=1)
        self.assertIsNotNone(s)
        self.assertIn('poker_golf', str(s))
