"""Tilt as a tournament's scoring method: totals across rounds, every round
starts at x1, best N of M, pool paid on the counting rounds."""
from datetime import date
from decimal import Decimal

from django.contrib.auth import get_user_model
from django.test import TestCase
from django.urls import reverse
from rest_framework.test import APIClient

from accounts.models import Account
from core.models import Course, Player, Tee
from scoring.models import HoleScore
from tournament.models import Foursome, FoursomeMembership, Round, Tournament

User = get_user_model()
HOLES = [{'number': i, 'par': 4, 'stroke_index': i} for i in range(1, 19)]


class TiltTournamentTests(TestCase):
    def setUp(self):
        self.acct = Account.objects.create(name='Club')
        self.user = User.objects.create_user(username='td', account=self.acct)
        self.client = APIClient()
        self.client.force_authenticate(self.user)
        course = Course.objects.create(account=self.acct, name='Pines')
        tee = Tee.objects.create(
            course=course, tee_name='White', slope=113,
            course_rating=Decimal('72.0'), par=72, sex='M',
            sort_priority=0, holes=HOLES)
        self.t = Tournament.objects.create(
            account=self.acct, name='Tilt Open', start_date=date(2026, 6, 6),
            active_games=[], scoring_method='tilt', total_rounds=2)
        self.pa = Player.objects.create(account=self.acct, name='A',
                                        handicap_index=Decimal('0.0'))
        self.pb = Player.objects.create(account=self.acct, name='B',
                                        handicap_index=Decimal('0.0'))
        self.rounds = []
        for rn in (1, 2):
            rd = Round.objects.create(
                account=self.acct, tournament=self.t, round_number=rn,
                course=course, status='complete' if rn == 1 else 'in_progress',
                active_games=[])
            fs = Foursome.objects.create(round=rd, group_number=1)
            self.rounds.append(rd)
            for p, scores in ((self.pa, lambda h: 3 if h <= 2 else 4),
                              (self.pb, lambda h: 4)):
                FoursomeMembership.objects.create(
                    foursome=fs, player=p, tee=tee,
                    course_handicap=0, playing_handicap=0)
                for h in range(1, 19):
                    HoleScore.objects.create(
                        foursome=fs, player=p, hole_number=h,
                        gross_score=scores(h), handicap_strokes=0)

    def _setup(self, **body):
        body.setdefault('handicap_mode', 'gross')
        return self.client.post(
            reverse('api-tournament-tilt-setup', args=[self.t.id]),
            body, format='json')

    def _result(self):
        return self.client.get(
            reverse('api-tournament-tilt', args=[self.t.id])).data

    def test_setup_activates_the_championship(self):
        r = self._setup(entry_fee='20.00',
                        payouts=[{'place': 1, 'amount': 30},
                                 {'place': 2, 'amount': 10}])
        self.assertEqual(r.status_code, 201, r.data)
        self.t.refresh_from_db()
        self.assertIn('tilt_championship', self.t.active_games)

    def test_every_round_starts_at_x1(self):
        # A: birdie 4 + birdie 8 (x2) + par on x3 = 6 + 15 pars = 48 a round.
        self._setup()
        a = next(r for r in self._result()['results']
                 if r['player_name'] == 'A')
        self.assertEqual(a['round_totals'], [48, 48])
        self.assertEqual(a['total_points'], 96)
        # round two's first hole is a plain x1 birdie, not a carried x3.
        first = a['round_holes'][1][0]
        self.assertEqual((first['hole'], first['points'], first['mult']),
                         (1, 4, 1))

    def test_ranks_and_pays_the_pool(self):
        self._setup(entry_fee='20.00',
                    payouts=[{'place': 1, 'amount': 30},
                             {'place': 2, 'amount': 10}])
        res = self._result()
        self.assertEqual([r['player_name'] for r in res['results']], ['A', 'B'])
        self.assertEqual([r['payout'] for r in res['results']], [30.0, 10.0])
        self.assertEqual(res['pool'], 40.0)

    def test_best_n_of_m(self):
        self._setup()
        self.t.rounds_to_count = 1
        self.t.save(update_fields=['rounds_to_count'])
        a = next(r for r in self._result()['results']
                 if r['player_name'] == 'A')
        self.assertEqual(a['total_points'], 48)
        self.assertEqual(a['round_counts'].count(True), 1)

    def test_the_live_round_chip_shows_only_during_a_round(self):
        self._setup()
        a = next(r for r in self._result()['results']
                 if r['player_name'] == 'A')
        # Round 2 is live and his last hole was a par: back to x1.
        self.assertEqual(a['next_mult'], 1)

    def test_a_round_is_scored_on_tilt_without_saying_so(self):
        from services.low_net_round import unstated_scoring_game
        self.assertEqual(unstated_scoring_game(self.rounds[0]), 'tilt')

    def test_the_round_board_has_a_tilt_block_that_pays_nothing(self):
        self._setup(entry_fee='20.00', payouts=[{'place': 1, 'amount': 40}])
        r = self.client.get(
            reverse('api-leaderboard', args=[self.rounds[0].id]))
        self.assertEqual(r.status_code, 200)
        tilt = r.data['games']['tilt']
        self.assertEqual(tilt['entry_fee'], 0.0)
        self.assertTrue(all(x['payout'] is None for x in tilt['results']))

    def test_the_tournament_board_carries_the_championship(self):
        self._setup()
        r = self.client.get(
            reverse('api-tournament-leaderboard', args=[self.t.id]))
        self.assertEqual(r.status_code, 200, r.content)
        self.assertIn('tilt_championship', r.data['games'])

    def test_the_championship_pot_settles(self):
        self._setup(entry_fee='20.00',
                    payouts=[{'place': 1, 'amount': 40}])
        from services.tournament_settlement import _championship_pot
        pot, _ = _championship_pot(self.t, [self.pa.id, self.pb.id])
        self.assertIsNotNone(pot)
        self.assertEqual(pot.label, 'Tilt')

    def test_the_save_returns_the_tilt_card_on_a_tournament_round(self):
        self._setup()
        rd = Round.objects.create(
            account=self.acct, tournament=self.t, round_number=3,
            course=self.rounds[0].course, status='in_progress',
            active_games=[])
        fs = Foursome.objects.create(round=rd, group_number=1)
        tee = Tee.objects.first()
        for p in (self.pa, self.pb):
            FoursomeMembership.objects.create(
                foursome=fs, player=p, tee=tee,
                course_handicap=0, playing_handicap=0)
        r = self.client.post(
            reverse('api-score-submit', args=[fs.id]),
            {'hole_number': 1,
             'scores': [{'player_id': self.pa.id, 'gross_score': 3},
                        {'player_id': self.pb.id, 'gross_score': 4}]},
            format='json')
        self.assertIn(r.status_code, (200, 201), r.content)
        card = r.data.get('tilt_hole')
        self.assertIsNotNone(card)
        self.assertEqual(card['players'][0]['tilt']['next'], 2)


class TiltChampionshipFixtureTests(TiltTournamentTests):
    """Writes `mobile/test/fixtures/tilt_championship.json` (REGEN_TILT_FIXTURES=1)
    — real engine output for the Flutter board test. It subclasses for the
    fixture, so the parent's tests run a second time here; they are cheap."""

    def test_write_the_fixture(self):
        import json
        import os
        from pathlib import Path
        self._setup(entry_fee='20.00',
                    payouts=[{'place': 1, 'amount': 30},
                             {'place': 2, 'amount': 10}])
        out = self._result()
        if os.environ.get('REGEN_TILT_FIXTURES'):
            ids = {self.pa.id: 301, self.pb.id: 302}
            for r in out['results']:
                r['player_id'] = ids[r['player_id']]
            Path('mobile/test/fixtures/tilt_championship.json').write_text(
                json.dumps(out, indent=2, sort_keys=True) + '\n')
        self.assertTrue(out['results'])


class TiltWatchTests(TiltTournamentTests):
    """The spectator pages. (Subclasses for the tournament fixture.)"""

    def _page(self, view, rnd=None):
        rnd = rnd or self.rounds[1]
        return self.client.get(f'/watch/{rnd.watch_token}/?view={view}')

    def test_the_round_tab_and_the_championship_tab_both_render(self):
        self._setup(entry_fee='20.00', payouts=[{'place': 1, 'amount': 30}])
        r = self._page('tilt')
        self.assertEqual(r.status_code, 200)
        self.assertContains(r, 'Tilt')
        self.assertContains(r, 'Alb 16')
        c = self._page('tilt_championship')
        self.assertEqual(c.status_code, 200)
        self.assertContains(c, '48 · 48')
        self.assertContains(c, 'Every round starts at ×1')

    def test_the_tabs_are_offered(self):
        self._setup()
        r = self._page('tilt')
        self.assertContains(r, 'view=tilt_championship')
