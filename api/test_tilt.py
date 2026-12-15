"""Tilt on the wire: setup, the save's card, the leaderboard block."""
from decimal import Decimal

from django.test import TestCase
from django.urls import reverse
from rest_framework.test import APIClient

from accounts.models import Account, User
from core.models import Course, Player, Tee
from tournament.models import Foursome, FoursomeMembership, Round

HOLES = [{'number': n, 'par': 4, 'stroke_index': n, 'yards': 400}
         for n in range(1, 19)]


class TiltEndpointTests(TestCase):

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
            status='in_progress', active_games=[], primary_game='tilt')
        self.fs = Foursome.objects.create(round=self.round, group_number=1)
        self.pid = {}
        for name in ('Ann Archer', 'Ben Bell', 'Cal Cole'):
            p = Player.objects.create(account=self.acct, name=name,
                                      handicap_index=Decimal('0'))
            FoursomeMembership.objects.create(
                foursome=self.fs, player=p, tee=self.tee,
                course_handicap=0, playing_handicap=0)
            self.pid[name.split()[0]] = p.id

    def _setup(self, **kw):
        body = {'handicap_mode': 'gross', 'net_percent': 100,
                'entry_fee': '20.00',
                'payouts': [{'place': 1, 'amount': 40},
                            {'place': 2, 'amount': 20}], **kw}
        return self.client.post(
            reverse('api-tilt-setup', args=[self.round.id]), body,
            format='json')

    def _post_hole(self, hole, gross):
        r = self.client.post(
            reverse('api-score-submit', args=[self.fs.id]),
            {'hole_number': hole,
             'scores': [{'player_id': self.pid[n], 'gross_score': g}
                        for n, g in gross.items()]}, format='json')
        assert r.status_code in (200, 201), r.content
        return r

    def test_setup_saves_and_turns_the_game_on(self):
        r = self._setup()
        self.assertEqual(r.status_code, 201)
        self.round.refresh_from_db()
        self.assertEqual(self.round.active_games, ['tilt'])
        g = self.client.get(reverse('api-tilt-setup', args=[self.round.id]))
        self.assertTrue(g.data['configured'])
        self.assertEqual(g.data['entry_fee'], 20.0)

    def test_setup_before_configuring_returns_defaults(self):
        g = self.client.get(reverse('api-tilt-setup', args=[self.round.id]))
        self.assertFalse(g.data['configured'])
        self.assertEqual(g.data['num_players'], 3)

    def test_strokes_off_is_accepted_and_junk_is_refused(self):
        r = self._setup(handicap_mode='strokes_off')
        self.assertEqual(r.status_code, 201)
        self.assertEqual(r.data['handicap_mode'], 'strokes_off')
        self.assertEqual(self._setup(handicap_mode='bogus').status_code, 400)

    def test_the_save_returns_the_card_for_the_hole_just_posted(self):
        self._setup()
        r = self._post_hole(1, {'Ann': 3, 'Ben': 4, 'Cal': 6})
        card = r.data.get('tilt_hole')
        self.assertIsNotNone(card, 'the tray must not cost a second request')
        self.assertEqual([p['points_text'] for p in card['players']],
                         ['+4', '+2', '−4'])
        ann = card['players'][0]['tilt']
        self.assertEqual((ann['on'], ann['next']), (1, 2))

    def test_the_get_mirrors_it(self):
        self._setup()
        self._post_hole(1, {'Ann': 3, 'Ben': 4, 'Cal': 6})
        r = self.client.get(reverse('api-tilt-hole', args=[self.fs.id, 1]))
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.data['label'], 'Tilt')

    def test_the_leaderboard_carries_a_tilt_block_and_a_stroke_play_tab(self):
        self._setup()
        self._post_hole(1, {'Ann': 3, 'Ben': 4, 'Cal': 6})
        r = self.client.get(reverse('api-leaderboard', args=[self.round.id]))
        self.assertEqual(r.status_code, 200)
        games = r.data['games']
        self.assertIn('tilt', games)
        self.assertEqual(games['tilt']['results'][0]['player_name'], 'Ann Archer')
        self.assertIn('low_net_round', games)

    def test_the_foursome_reports_it_configured(self):
        self._setup()
        r = self.client.get(reverse('api-round-detail', args=[self.round.id]))
        fs = r.data['foursomes'][0]
        self.assertIn('tilt', fs['configured_games'])

    def test_another_account_cannot_set_it_up(self):
        other = User.objects.create_user(
            username='eve', account=Account.objects.create(name='Eve'))
        c = APIClient()
        c.force_authenticate(other)
        r = c.post(reverse('api-tilt-setup', args=[self.round.id]),
                   {'handicap_mode': 'net'}, format='json')
        self.assertEqual(r.status_code, 404)
