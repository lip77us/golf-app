"""
scoring/tests/test_tilt.py
--------------------------
Tilt — a Stableford with a multiplier (`~/Downloads/handoff-for-code 26/tilt`).

The pure walk is tested first, then the engine on real rounds (play order,
net strokes, corrections re-deriving every later hole, the pool), then the
score-entry card.
"""
from django.test import TestCase

from games.models import TiltGame
from services import tilt as T
from services.tilt import (base_points, best_run, multiplier_up, tilt_hole_card,
                           tilt_standings, tilt_summary, walk)

from ._helpers import make_foursome, make_round, make_tee, submit_hole

NAMES = ('Paul Lipkin', 'Dave Moran', 'Sam Reid', 'Mike Hale')


class TableTests(TestCase):

    def test_the_fixed_table(self):
        self.assertEqual(
            [base_points(d) for d in (-4, -3, -2, -1, 0, 1, 2, 5)],
            [16, 16, 8, 4, 2, 0, -4, -4])

    def test_only_a_net_birdie_or_better_raises_the_multiplier(self):
        self.assertEqual(
            [multiplier_up(d) for d in (-4, -3, -2, -1, 0, 1, 2)],
            [3, 3, 2, 1, 0, 0, 0])


class WalkTests(TestCase):

    def test_birdies_stack_and_a_par_resets(self):
        w = walk([(1, -1), (2, -1), (3, 0), (4, 0)])
        self.assertEqual([h['mult'] for h in w], [1, 2, 3, 1])
        self.assertEqual([h['pts'] for h in w], [4, 8, 6, 2])

    def test_an_eagle_counts_as_two_birdies(self):
        w = walk([(1, -2), (2, 0)])
        self.assertEqual([h['mult'] for h in w], [1, 3])
        self.assertEqual(w[1]['pts'], 6)

    def test_an_albatross_counts_as_three_birdies(self):
        self.assertEqual(walk([(1, -3), (2, 0)])[1]['mult'], 4)

    def test_there_is_no_cap(self):
        w = walk([(h, -1) for h in range(1, 11)])
        self.assertEqual(w[-1]['mult'], 10)
        self.assertEqual(w[-1]['pts'], 40)

    def test_a_net_double_on_a_multiplier_is_negative_at_that_multiplier(self):
        w = walk([(1, -1), (2, -1), (3, 2)])      # ×1, ×2, ×3
        self.assertEqual(w[2]['pts'], -12)
        self.assertEqual(w[2]['nxt'], 1)

    def test_a_bogey_scores_nothing_but_still_resets(self):
        w = walk([(1, -1), (2, 1), (3, 0)])
        self.assertEqual((w[1]['pts'], w[1]['nxt']), (0, 1))
        self.assertEqual(w[2]['mult'], 1)

    def test_best_run_is_points_over_consecutive_holes_on_a_multiplier(self):
        # holes 2..4 are played on ×2 ×3 ×4: 8 + 12 + 16 = 36
        w = walk([(1, -1), (2, -1), (3, -1), (4, -1), (5, 0)])
        self.assertEqual(best_run(w), {'points': 8 + 12 + 16 + 10,
                                       'from': 2, 'to': 5})

    def test_best_run_is_none_without_a_multiplier(self):
        self.assertIsNone(best_run(walk([(1, 0), (2, 1)])))


class _Base(TestCase):
    mode = 'gross'
    handicaps = (0, 0, 0, 0)

    def setUp(self):
        self.tee = make_tee()
        self.round = make_round(self.tee.course, active_games=['tilt'])
        self.fs = make_foursome(
            self.round, list(zip(NAMES, self.handicaps)), tee=self.tee)
        self.pid = {m.player.name.split()[0]: m.player_id
                    for m in self.fs.memberships.select_related('player')}
        TiltGame.objects.create(round=self.round, handicap_mode=self.mode,
                                net_percent=100)

    def _par(self, hole):
        return self.tee.hole(hole)['par']

    def _hole(self, hole, over):
        par = self._par(hole)
        submit_hole(self.fs, hole, [
            (self.pid[n.split()[0]], par + o) for n, o in zip(NAMES, over)])

    def _row(self, first):
        return next(r for r in tilt_standings(self.round)
                    if r['player_name'].split()[0] == first)


class EngineTests(_Base):

    def test_points_carry_the_multiplier_the_golfer_was_on(self):
        self._hole(1, (-1, 0, 0, 0))     # Paul birdie ×1 = 4
        self._hole(2, (-1, 0, 0, 0))     # birdie on ×2 = 8
        self._hole(3, (0, 0, 0, 0))      # par on ×3 = 6
        r = self._row('Paul')
        self.assertEqual(r['holes'], {1: 4, 2: 8, 3: 6})
        self.assertEqual(r['mult'], {1: 1, 2: 2, 3: 3})
        self.assertEqual(r['total_points'], 18)
        self.assertEqual(r['next_mult'], 1)

    def test_each_golfer_has_his_own_multiplier(self):
        self._hole(1, (-1, 0, 1, 2))
        self._hole(2, (0, 0, 0, 0))
        self.assertEqual(self._row('Paul')['holes'][2], 4)     # par on ×2
        self.assertEqual(self._row('Dave')['holes'][2], 2)
        self.assertEqual(self._row('Mike')['holes'][2], 2)

    def test_the_next_hole_multiplier_is_reported(self):
        self._hole(1, (-1, -2, 0, 0))
        self.assertEqual(self._row('Paul')['next_mult'], 2)
        self.assertEqual(self._row('Dave')['next_mult'], 3)
        self.assertEqual(self._row('Sam')['next_mult'], 1)

    def test_a_corrected_score_rederives_every_later_hole(self):
        self._hole(1, (-1, 0, 0, 0))
        self._hole(2, (0, 0, 0, 0))
        self.assertEqual(self._row('Paul')['holes'][2], 4)
        self._hole(1, (0, 0, 0, 0))      # the birdie was really a par
        self.assertEqual(self._row('Paul')['holes'][2], 2)

    def test_a_shotgun_group_walks_its_own_play_order(self):
        """Off the 10th, hole 10 is the FIRST played: a birdie there puts him
        on ×2 for the 11th, and the 1st is nowhere near it."""
        self.fs.starting_hole = 10
        self.fs.save(update_fields=['starting_hole'])
        self._hole(10, (-1, 0, 0, 0))
        self._hole(11, (0, 0, 0, 0))
        r = self._row('Paul')
        self.assertEqual(r['mult'], {10: 1, 11: 2})
        self.assertEqual(r['holes'][11], 4)

    def test_ranked_by_points_and_ties_share_a_rank(self):
        self._hole(1, (-1, 0, 0, 1))
        rows = tilt_standings(self.round)
        self.assertEqual([r['rank'] for r in rows], [1, 2, 2, 4])


class NetTests(_Base):
    mode = 'net'
    handicaps = (18, 0, 0, 0)

    def test_net_birdies_are_what_raise_the_multiplier(self):
        """Paul takes a stroke on every hole: a gross par is a NET birdie."""
        self._hole(1, (0, 0, 0, 0))
        r = self._row('Paul')
        self.assertEqual(r['holes'][1], 4)
        self.assertEqual(r['next_mult'], 2)
        self.assertEqual(self._row('Dave')['next_mult'], 1)


class StrokesOffTests(_Base):
    """Strokes-off-low: everybody plays off the lowest handicap in the group."""
    mode = 'strokes_off'
    handicaps = (18, 10, 0, 0)

    def test_the_low_golfer_plays_scratch_and_others_play_the_difference(self):
        self._hole(1, (0, 0, 0, 0))
        # Paul gets 18 off the low (0): a stroke every hole → net birdie.
        self.assertEqual(self._row('Paul')['holes'][1], 4)
        self.assertEqual(self._row('Paul')['next_mult'], 2)
        # Dave gets 10: a stroke on the ten hardest holes only.
        dave = self._row('Dave')
        gets = 1 if dave['strokes'].get(1) else 0
        self.assertEqual(dave['holes'][1], 4 if gets else 2)
        # The two scratch golfers get nothing.
        self.assertEqual(self._row('Sam')['holes'][1], 2)

    def test_the_allowance_scales_the_difference(self):
        self.round.tilt_config.net_percent = 50
        self.round.tilt_config.save()
        self._hole(1, (0, 0, 0, 0))
        # 18 x 50% = 9 strokes: hole 1 (SI 7 on the test tee) still gets one.
        self.assertTrue(self._row('Paul')['strokes'].get(1))

    def test_the_hole_card_agrees_with_the_standings(self):
        from services.tilt import tilt_hole_card
        card = tilt_hole_card(self.fs, 1)
        paul = next(p for p in card['players'] if p['first'] == 'Paul')
        self.assertEqual(paul['strokes'], 1)


class PoolTests(_Base):

    def setUp(self):
        super().setUp()
        TiltGame.objects.filter(round=self.round).update(
            entry_fee=20, payouts=[{'place': 1, 'amount': 50},
                                    {'place': 2, 'amount': 30}])
        self.round = type(self.round).objects.get(pk=self.round.pk)

    def test_the_pool_pays_places_and_ties_split_the_places_they_share(self):
        self._hole(1, (-1, 0, 0, 1))
        s = tilt_summary(self.round)
        self.assertEqual(s['pool'], 80.0)
        by = {r['player_name'].split()[0]: r['payout'] for r in s['results']}
        self.assertEqual(by['Paul'], 50.0)
        self.assertEqual(by['Dave'], 15.0)   # T2 with Sam: places 2+3 = 30 / 2

    def test_excluded_golfers_are_ranked_but_not_paid(self):
        TiltGame.objects.filter(round=self.round).update(
            excluded_player_ids=[self.pid['Paul']])
        self.round = type(self.round).objects.get(pk=self.round.pk)
        self._hole(1, (-1, 0, 0, 1))
        by = {r['player_name'].split()[0]: r for r in
              tilt_summary(self.round)['results']}
        self.assertTrue(by['Paul']['excluded'])
        self.assertIsNone(by['Paul']['payout'])
        self.assertEqual(by['Paul']['rank'], 1)
        # the man behind him moves up a paid place
        self.assertEqual(by['Dave']['payout'], 40.0)

    def test_settlement_nets_zero_sum(self):
        from services.settlement import round_settlement
        self._hole(1, (-1, 0, 0, 1))
        s = round_settlement(self.round, min_games=1)
        self.assertIsNotNone(s)
        g = next(g for g in s['per_game'] if g['game'] == 'tilt')
        self.assertAlmostEqual(sum(g['nets'].values()), 0.0, places=2)
        # Paul wins 50 less his 20 entry; Mike pays his 20
        self.assertEqual(g['nets'][self.pid['Paul']], 30.0)
        self.assertEqual(g['nets'][self.pid['Mike']], -20.0)


class SummaryTests(_Base):

    def test_the_settings_chips(self):
        s = tilt_summary(self.round)
        self.assertIn('Tilt resets on anything but a birdie', s['settings'])
        self.assertEqual(s['settings'][0], 'Gross')

    def test_the_scorecard_carries_the_multiplier_on_each_hole(self):
        self._hole(1, (-1, 0, 0, 0))
        self._hole(2, (0, 0, 0, 0))
        card = tilt_summary(self.round)['scorecard']
        h2 = next(h for h in card['holes'] if h['hole'] == 2)
        paul = next(sc for sc in h2['scores']
                    if sc['player_id'] == self.pid['Paul'])
        self.assertEqual((paul['mult'], paul['points']), (2, 4))


class HoleCardTests(_Base):

    def _card(self, hole):
        return tilt_hole_card(self.fs, hole)

    @staticmethod
    def _p(card, first):
        return next(p for p in card['players'] if p['first'] == first)

    def test_no_card_for_a_round_that_does_not_play_tilt(self):
        self.round.active_games = ['skins']
        self.round.save(update_fields=['active_games'])
        self.assertEqual(self._card(1), {})

    def test_a_golfer_on_a_multiplier_is_marked_on_the_hole(self):
        self._hole(1, (-1, 0, 0, 0))
        c = self._card(2)
        self.assertEqual(self._p(c, 'Paul')['tilt']['on'], 2)
        self.assertEqual(self._p(c, 'Dave')['tilt']['on'], 1)

    def test_points_are_signed_and_carry_the_multiplier(self):
        self._hole(1, (-1, 0, 0, 0))
        self._hole(2, (0, 0, 2, 0))
        p = self._p(self._card(2), 'Paul')
        self.assertEqual((p['points'], p['points_text']), (4, '+4'))
        sam = self._p(self._card(2), 'Sam')
        self.assertEqual(sam['points_text'], '−4')

    def test_a_birdie_says_who_goes_on_and_a_par_says_who_comes_off(self):
        self._hole(1, (-1, 0, 0, 0))
        self.assertIn('Paul goes on ×2 for the 2nd.',
                      self._card(1)['tilt']['changes'])
        self._hole(2, (0, 0, 0, 0))
        self.assertIn('Paul’s par takes him off Tilt.',
                      self._card(2)['tilt']['changes'])

    def test_reopening_an_earlier_hole_reports_the_multiplier_as_of_it(self):
        self._hole(1, (-1, 0, 0, 0))
        self._hole(2, (-1, 0, 0, 0))
        self.assertEqual(self._p(self._card(1), 'Paul')['tilt']['on'], 1)
        self.assertEqual(self._p(self._card(2), 'Paul')['tilt']['on'], 2)
        self.assertEqual(self._p(self._card(2), 'Paul')['tilt']['next'], 3)

    def test_the_card_is_the_stableford_shape(self):
        from services.stableford import stableford_hole_card
        from games.models import StablefordGame
        self._hole(1, (0, 0, 0, 0))
        StablefordGame.objects.create(round=self.round, handicap_mode='gross')
        self.round.active_games = ['tilt', 'stableford']
        self.round.save(update_fields=['active_games'])
        st = stableford_hole_card(self.fs, 1)
        ti = self._card(1)
        self.assertEqual(set(st) - set(ti), set())
        self.assertEqual(set(st['players'][0]) - set(ti['players'][0]), set())
        self.assertEqual(set(st['standing'][0]) - set(ti['standing'][0]), set())


class TrayLinesTests(_Base):
    """Under each name the tray says what changes for the NEXT hole."""

    def _line(self, card, first):
        row = next(r for r in card['standing']
                   if r['name'].split()[0] == first)
        return row['tilt']

    def test_on_up_and_off(self):
        self._hole(1, (-1, 0, 0, 0))
        c = self._card_(1)
        self.assertEqual(self._line(c, 'Paul')['line'], 'on Tilt ×2 for 2')
        self.assertEqual(self._line(c, 'Paul')['tone'], 'on')
        self.assertEqual(self._line(c, 'Dave')['line'], 'off Tilt')
        self._hole(2, (-1, 0, 0, 0))
        c = self._card_(2)
        self.assertEqual(self._line(c, 'Paul')['line'], 'up to ×3 for 3')
        self.assertEqual(self._line(c, 'Paul')['here'], 2)

    def test_the_last_hole_has_no_next_hole(self):
        for h in range(1, 18):
            self._hole(h, (0, 0, 0, 0))
        self._hole(18, (-1, 0, 0, 0))
        self.assertEqual(self._line(self._card_(18), 'Paul')['line'], '')

    def _card_(self, hole):
        return tilt_hole_card(self.fs, hole)


class FixtureRegenTests(_Base):
    """`mobile/test` draws REAL engine output. Set REGEN_TILT_FIXTURES=1."""
    import pathlib
    OUT = pathlib.Path(__file__).resolve().parents[2] / 'mobile/test/fixtures'

    def _write(self, name, payload):
        import json, os
        text = json.dumps(payload, indent=2, ensure_ascii=False, sort_keys=True)
        for i, n in enumerate(NAMES, start=1):
            text = text.replace(f'"player_id": {self.pid[n.split()[0]]},',
                                f'"player_id": {300 + i},')
            text = text.replace(f'"foursome_id": {self.fs.pk}',
                                '"foursome_id": 900')
        if os.environ.get('REGEN_TILT_FIXTURES'):
            (self.OUT / name).write_text(text + '\n')

    def test_the_tray(self):
        # Paul birdies twice (×1, ×2); Dave birdies then pars; Sam doubles
        # on ×2; Mike has an eagle.
        self._hole(1, (-1, -1, 0, -2))
        self._hole(2, (-1, 0, 0, 0))
        self._hole(3, (0, 0, 2, 0))
        self._write('tilt_hole3_tray.json', tilt_hole_card(self.fs, 3))
        self._write('tilt_hole2_tray.json', tilt_hole_card(self.fs, 2))

    def test_the_board(self):
        TiltGame.objects.filter(round=self.round).update(
            entry_fee=20, payouts=[{'place': 1, 'amount': 50},
                                   {'place': 2, 'amount': 30}])
        self.round = type(self.round).objects.get(pk=self.round.pk)
        self._hole(1, (-1, -1, 0, -2))
        self._hole(2, (-1, 0, 0, 0))
        self._hole(3, (0, 0, 2, 0))
        self._hole(4, (1, -1, 0, 0))
        self._write('tilt_summary.json', tilt_summary(self.round))
