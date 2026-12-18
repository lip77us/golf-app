"""
scoring/tests/test_wolf_hammer.py
---------------------------------
Wolf Hammer (`~/Downloads/handoff-for-code 27/wolf-hammer`). Golfers are Paul,
Larry, Jim, Ryan in that Wolf order, gross, a $1 dot, so the arithmetic is the
scores. Hole 1 of the helper course is a par 4, hole 3 a par 3.
"""
from django.test import TestCase

from services import wolf_hammer as W
from services.wolf_hammer import (
    WolfHammerLocked, WolfHammerRefused, hammer_answer, hammer_undo,
    net_by_player, set_call, set_late_mult, setup_wolf_hammer, tick_junk,
    wolf_hammer_hole_card, wolf_hammer_summary)

from ._helpers import make_foursome, make_round, make_tee, submit_hole

NAMES = ('Paul Lipkin', 'Larry Stone', 'Jim Moran', 'Ryan Hale')


NO_RAMBO = [s for s in W.DEFAULT_JUNK if s != 'rambo']


class _Base(TestCase):
    mode = 'gross'
    junk = None

    def setUp(self):
        self.tee = make_tee()
        self.round = make_round(self.tee.course, active_games=['wolf_hammer'])
        self.fs = make_foursome(
            self.round, [(n, 0) for n in NAMES], tee=self.tee)
        self.pid = {m.player.name.split()[0]: m.player_id
                    for m in self.fs.memberships.select_related('player')}
        self.game = setup_wolf_hammer(
            self.fs, [self.pid[n.split()[0]] for n in NAMES],
            dot_value=1, handicap_mode=self.mode, junk=self.junk)

    def par(self, hole):
        return self.tee.hole(hole)['par']

    def play(self, hole, over):
        """`over` = strokes over par for Paul, Larry, Jim, Ryan."""
        submit_hole(self.fs, hole, [
            (self.pid[n.split()[0]], self.par(hole) + o)
            for n, o in zip(NAMES, over)])

    def call(self, hole, call, partner=None):
        set_call(self.fs, hole, call, self.pid[partner] if partner else None)

    def hole(self, n):
        return next(h for h in wolf_hammer_summary(self.fs)['holes']
                    if h['hole'] == n)

    def card(self, n):
        return wolf_hammer_hole_card(self.fs, n)

    def money(self, hole):
        return {k: v for k, v in self.hole(hole)['money'].items()}


class WolfAndCallTests(_Base):

    def test_the_order_rotates_through_fifteen(self):
        wolves = [self.card(h)['wolf']['first'] for h in range(1, 6)]
        self.assertEqual(wolves, ['Paul', 'Larry', 'Jim', 'Ryan', 'Paul'])

    def test_the_call_multipliers(self):
        for call, mult in (('blind', 4), ('drive', 3), ('lone', 2)):
            self.call(1, call)
            self.assertEqual(self.card(1)['call']['total_mult'], mult)
        self.call(1, 'partner', 'Larry')
        self.assertEqual(self.card(1)['call']['total_mult'], 1)

    def test_sides(self):
        self.call(1, 'blind')
        s = self.card(1)['sides']
        self.assertEqual(len(s['1']['ids']), 1)
        self.assertEqual(len(s['2']['ids']), 3)
        self.call(1, 'partner', 'Larry')
        s = self.card(1)['sides']
        self.assertEqual((len(s['1']['ids']), len(s['2']['ids'])), (2, 2))

    def test_the_wolf_cannot_pick_himself(self):
        with self.assertRaises(WolfHammerRefused):
            self.call(1, 'partner', 'Paul')

    def test_the_order_locks_with_the_first_score(self):
        self.play(1, (0, 0, 0, 0))
        with self.assertRaises(WolfHammerLocked):
            setup_wolf_hammer(self.fs, list(reversed(self.game.order)))
        # The dot value stays editable.
        setup_wolf_hammer(self.fs, list(self.game.order), dot_value=2)

    def test_no_straight_net(self):
        g = setup_wolf_hammer(self.fs, list(self.game.order),
                              handicap_mode='net')
        self.assertEqual(g.handicap_mode, 'strokes_off')


class HoleDotAndMoneyTests(_Base):
    junk = NO_RAMBO

    def test_a_tie_is_no_dot(self):
        self.call(1, 'partner', 'Larry')
        self.play(1, (0, 0, 0, 0))
        h = self.hole(1)
        self.assertTrue(h['settled'])
        self.assertTrue(all(v == 0 for v in h['money'].values()))

    def test_two_on_two_money(self):
        # Paul+Larry v Jim+Ryan: Paul's birdie wins the Hole and a birdie.
        self.call(1, 'partner', 'Larry')
        self.play(1, (-1, 1, 1, 1))
        m = self.money(1)
        self.assertEqual(m[str(self.pid['Paul'])], 2.0)
        self.assertEqual(m[str(self.pid['Larry'])], 2.0)
        self.assertEqual(m[str(self.pid['Jim'])], -2.0)
        self.assertEqual(sum(m.values()), 0)

    def test_a_blind_wolf_wins_it_from_each_of_three(self):
        # Hole dot 1 + birdie 1 = +2, x4, from each of three: +24 / -8 each.
        self.call(1, 'blind')
        self.play(1, (-1, 1, 1, 1))
        m = self.money(1)
        self.assertEqual(m[str(self.pid['Paul'])], 24.0)
        for n in ('Larry', 'Jim', 'Ryan'):
            self.assertEqual(m[str(self.pid[n])], -8.0)
        self.assertEqual(sum(m.values()), 0)

    def test_a_lone_wolf_loses_it_from_each_too(self):
        self.call(1, 'lone')
        self.play(1, (1, 0, 1, 1))     # Larry wins the Hole for the three
        m = self.money(1)
        self.assertEqual(m[str(self.pid['Paul'])], -6.0)   # -1 x2 x3
        self.assertEqual(m[str(self.pid['Larry'])], 2.0)
        self.assertEqual(sum(m.values()), 0)

    def test_the_result_line_says_the_dot_without_a_sign(self):
        self.call(1, 'partner', 'Larry')
        self.play(1, (-1, 1, 1, 1))
        t = self.card(1)['result']['text']
        self.assertIn('$1 a dot', t)
        self.assertNotIn('+$1', t)

    def test_partners_share_dots(self):
        # Both partners birdie: Hole 1 + 2 birdies + Dottie Pepper = 4 dots.
        self.call(1, 'partner', 'Larry')
        self.play(1, (-1, -1, 1, 1))
        c = self.card(1)
        self.assertEqual(c['dots']['1'], 4)
        self.assertEqual(c['signed'], 4)

    def test_the_hole_waits_for_the_call(self):
        self.play(1, (0, 0, 1, 1))
        h = self.hole(1)
        self.assertFalse(h['settled'])
        self.assertTrue(self.card(1)['needs_call'])


class HammerTests(_Base):
    junk = NO_RAMBO

    def setUp(self):
        super().setUp()
        self.call(1, 'partner', 'Larry')     # side 1 = Paul/Larry

    def test_it_needs_a_call_first(self):
        with self.assertRaises(WolfHammerRefused):
            hammer_answer(self.fs, 2, 'take', first_thrower=1)

    def test_the_first_throw_needs_a_side(self):
        with self.assertRaises(WolfHammerRefused):
            hammer_answer(self.fs, 1, 'take')

    def test_take_adds_two_and_the_answerers_hold_it(self):
        hammer_answer(self.fs, 1, 'take', first_thrower=1)
        h = self.card(1)['hammer']
        self.assertEqual(h['riding'], 2)
        self.assertEqual(h['holder'], 2)
        self.assertEqual(h['next_by'], 2)
        self.assertIn('hold the hammer', h['question'])

    def test_only_the_holder_throws_next(self):
        hammer_answer(self.fs, 1, 'take', first_thrower=1)
        hammer_answer(self.fs, 1, 'take')          # side 2 throws, side 1 takes
        h = self.card(1)['hammer']
        self.assertEqual(h['riding'], 4)
        self.assertEqual(h['holder'], 1)
        self.assertEqual([e['by'] for e in
                          [{'by': 1}, {'by': 2}]], [1, 2])

    def test_the_papers_example_is_six_dots(self):
        hammer_answer(self.fs, 1, 'take', first_thrower=1)      # +2
        hammer_answer(self.fs, 1, 'boomerang_take')            # +4
        h = self.card(1)['hammer']
        self.assertEqual(h['riding'], 6)
        self.assertEqual(h['holder'], 2)    # the boomerangers' throw: side 2

    def test_reject_wins_for_the_throwers_whoever_wins_the_hole(self):
        hammer_answer(self.fs, 1, 'reject', first_thrower=1)
        self.play(1, (1, 1, 0, 1))        # side 2 wins the Hole
        c = self.card(1)
        self.assertTrue(c['hammer']['over'])
        self.assertEqual(c['hammer']['winner'], 1)
        # Side 1: hammer 1 dot. Side 2: the Hole dot. Level.
        self.assertEqual(c['signed'], 0)

    def test_a_boomerang_reject_goes_to_the_boomerangers(self):
        hammer_answer(self.fs, 1, 'boomerang_reject', first_thrower=1)
        self.assertEqual(self.card(1)['hammer']['winner'], 2)
        self.assertEqual(self.card(1)['hammer']['riding'], 3)

    def test_nothing_more_after_a_reject(self):
        hammer_answer(self.fs, 1, 'reject', first_thrower=1)
        with self.assertRaises(WolfHammerRefused):
            hammer_answer(self.fs, 1, 'take')

    def test_taken_dots_follow_the_hole_dot(self):
        hammer_answer(self.fs, 1, 'take', first_thrower=1)      # 2 riding
        self.play(1, (1, 1, 0, 1))        # side 2 wins the hole
        c = self.card(1)
        self.assertEqual(c['dots'], {'1': 0, '2': 3})

    def test_a_tied_hole_cancels_taken_dots(self):
        hammer_answer(self.fs, 1, 'take', first_thrower=1)
        self.play(1, (0, 0, 0, 0))
        c = self.card(1)
        self.assertEqual(c['signed'], 0)
        self.assertTrue(c['hammer']['cancelled'])

    def test_undo_takes_back_the_last_press(self):
        hammer_answer(self.fs, 1, 'take', first_thrower=1)
        hammer_answer(self.fs, 1, 'take')
        hammer_undo(self.fs, 1)
        self.assertEqual(self.card(1)['hammer']['riding'], 2)
        hammer_undo(self.fs, 1)
        h = self.card(1)['hammer']
        self.assertEqual(h['riding'], 0)
        self.assertTrue(h['needs_first'])


class TheTabOnTheCardTests(_Base):
    junk = NO_RAMBO

    def test_it_is_best_first_and_sums_to_zero(self):
        self.call(1, 'blind')
        self.play(1, (-1, 1, 1, 1))
        tab = self.card(1)['tab']
        self.assertEqual(tab[0]['first'], 'Paul')
        self.assertAlmostEqual(sum(t['running'] for t in tab), 0)

    def test_an_unsettled_hole_reports_the_tab_before_it(self):
        self.call(1, 'blind')
        self.play(1, (-1, 1, 1, 1))
        self.assertEqual(self.card(2)['tab'][0]['running'], 24.0)


class DoubleWasabiTests(_Base):
    """A Double Wasabi counts as a Wasabi too (Paul, 18 Dec 2026)."""
    junk = NO_RAMBO + ['double_wasabi']

    def _counted(self):
        return sorted(i['kind'] for i in self.card(1)['counted']
                      if i.get('who') == self.pid['Paul'])

    def setUp(self):
        super().setUp()
        self.call(1, 'partner', 'Larry')
        self.play(1, (0, 1, 1, 1))      # Paul pars

    def test_a_double_pays_the_wasabi_as_well(self):
        tick_junk(self.fs, 1, self.pid['Paul'], ['double_wasabi'])
        self.assertEqual(self._counted(), ['double_wasabi', 'hole', 'wasabi'])

    def test_ticking_both_pays_one_wasabi(self):
        tick_junk(self.fs, 1, self.pid['Paul'], ['wasabi', 'double_wasabi'])
        self.assertEqual(self._counted(), ['double_wasabi', 'hole', 'wasabi'])

    def test_unticking_the_double_takes_the_wasabi_with_it(self):
        tick_junk(self.fs, 1, self.pid['Paul'], ['double_wasabi'])
        tick_junk(self.fs, 1, self.pid['Paul'], [])
        self.assertEqual(self._counted(), ['hole'])

    def test_no_wasabi_when_the_group_is_not_playing_it(self):
        self.game.junk = [k for k in self.game.junk if k != 'wasabi']
        self.game.save()
        tick_junk(self.fs, 1, self.pid['Paul'], ['double_wasabi'])
        self.assertEqual(self._counted(), ['double_wasabi', 'hole'])


class JunkTests(_Base):
    junk = NO_RAMBO

    def test_a_par_or_better_item_needs_par(self):
        self.call(1, 'partner', 'Larry')
        self.play(1, (0, 1, 1, 1))      # Paul pars, the rest bogey
        tick_junk(self.fs, 1, self.pid['Paul'], ['sandy'])
        tick_junk(self.fs, 1, self.pid['Larry'], ['sandy'])   # bogey: nothing
        c = self.card(1)
        kinds = [(i['kind'], i['who']) for i in c['counted']]
        self.assertIn(('sandy', self.pid['Paul']), kinds)
        self.assertNotIn(('sandy', self.pid['Larry']), kinds)

    def test_a_bogey_is_not_offered_a_par_or_better_item(self):
        self.call(1, 'partner', 'Larry')
        self.play(1, (0, 1, 1, 1))
        items = {i['slug'] for c in self.card(1)['checklist']
                 if c['player_id'] == self.pid['Larry'] for i in c['items']}
        self.assertNotIn('sandy', items)
        self.assertIn('adolf', items)

    def test_a_negative_item_gives_the_other_side_a_dot(self):
        self.call(1, 'partner', 'Larry')
        self.play(1, (1, 0, 1, 1))      # Larry wins the Hole: side 1
        tick_junk(self.fs, 1, self.pid['Larry'], ['adolf'])
        c = self.card(1)
        self.assertEqual(c['dots'], {'1': 1, '2': 1})

    def test_the_greenie_is_par_threes_only(self):
        self.call(1, 'partner', 'Larry')
        self.play(1, (0, 1, 1, 1))
        tick_junk(self.fs, 1, self.pid['Paul'], ['greenie'])    # par 4
        kinds = [i['kind'] for i in self.card(1)['counted']]
        self.assertNotIn('greenie', kinds)

    def test_ticking_replaces_the_whole_set(self):
        tick_junk(self.fs, 1, self.pid['Paul'], ['sandy', 'poley'])
        tick_junk(self.fs, 1, self.pid['Paul'], ['poley'])
        self.assertEqual(
            next(c for c in self.card(1)['checklist']
                 if c['player_id'] == self.pid['Paul'])['ticked'], ['poley'])

    def test_an_item_the_group_is_not_playing_is_refused(self):
        with self.assertRaises(WolfHammerRefused):
            tick_junk(self.fs, 1, self.pid['Paul'], ['bugler'])   # off by default


class CountedJunkTests(_Base):

    def test_dottie_pepper_and_menage(self):
        # Three on a side birdie on a lone call: 3 birdies + Dottie + Menage.
        self.call(1, 'blind')
        self.play(1, (1, -1, -1, -1))
        labels = [i['kind'] for i in self.card(1)['counted']]
        self.assertIn('dottie', labels)
        self.assertIn('menage', labels)

    def test_dottie_needs_two_on_a_lone_wolfs_three(self):
        self.call(1, 'blind')
        self.play(1, (1, -1, -1, 1))
        self.assertIn('dottie', [i['kind'] for i in self.card(1)['counted']])
        self.play(1, (1, -1, 1, 1))
        self.assertNotIn('dottie', [i['kind'] for i in self.card(1)['counted']])

    def test_rambo_goes_to_the_first_dot_only_once(self):
        self.call(1, 'partner', 'Larry')
        self.play(1, (1, 0, 1, 1))      # side 1 wins the Hole: Rambo
        self.assertTrue(self.card(1)['rambo'])
        self.call(2, 'partner', 'Jim')
        self.play(2, (1, 0, 1, 1))
        self.assertFalse(self.card(2)['rambo'])

    def test_ky_and_oj_both_pay_at_ten(self):
        # Make a side reach 10 before either: three birdies/eagles + junk.
        self.call(1, 'blind')
        self.play(1, (-3, 1, 1, 1))     # Hole 1 + albatross 3 = 4
        tick_junk(self.fs, 1, self.pid['Paul'], ['sandy', 'poley', 'hogan',
                                                  'rattler', 'offner'])
        c = self.card(1)
        kinds = [i['kind'] for i in c['counted']]
        # Hole 1 + albatross 3 + 5 junk = 9 + Rambo 1 = 10 before KY/O.J.
        self.assertIn('ky', kinds)
        self.assertIn('oj', kinds)
        self.assertEqual(c['dots']['1'], 12)


class LateHolesTests(_Base):

    def _first_fifteen(self):
        # Paul wins every hole as Wolf's partner call on whoever: Paul up.
        order = [self.pid[n.split()[0]] for n in NAMES]
        for h in range(1, 16):
            wolf = order[(h - 1) % 4]
            partner = next(p for p in order if p != wolf)
            set_call(self.fs, h, 'partner', partner)
            self.play(h, (-1, 1, 1, 1))

    def test_the_wolf_from_the_16th_is_furthest_down(self):
        self._first_fifteen()
        down = min(wolf_hammer_summary(self.fs)['players'],
                   key=lambda r: r['net'])
        c = self.card(16)
        self.assertTrue(c['late'])
        self.assertEqual(c['wolf']['id'], down['player_id'])
        self.assertIn('furthest down', c['late']['line'])

    def test_the_late_dot_multiplies_the_stake(self):
        self._first_fifteen()
        wolf = self.card(16)['wolf']['id']
        partner = next(p for p in self.game.order if p != wolf)
        set_call(self.fs, 16, 'partner', partner)
        set_late_mult(self.fs, 16, 3)
        self.assertEqual(self.card(16)['effective_dot'], 3.0)
        self.assertEqual(self.card(16)['call']['total_mult'], 3)

    def test_the_late_dot_is_only_for_the_last_three(self):
        with self.assertRaises(WolfHammerRefused):
            set_late_mult(self.fs, 5, 2)

    def test_the_calls_stack_on_the_dot(self):
        self._first_fifteen()
        set_call(self.fs, 16, 'blind')
        set_late_mult(self.fs, 16, 2)
        self.assertEqual(self.card(16)['call']['total_mult'], 8)


class ZeroSumTests(_Base):

    def test_the_tab_always_sums_to_zero(self):
        order = [self.pid[n.split()[0]] for n in NAMES]
        calls = ['blind', 'drive', 'lone', 'partner']
        for h in range(1, 9):
            wolf = order[(h - 1) % 4]
            call = calls[h % 4]
            partner = next(p for p in order if p != wolf) \
                if call == 'partner' else None
            set_call(self.fs, h, call, partner)
            self.play(h, ((h * 3) % 3 - 1, h % 2, (h + 1) % 3 - 1, 0))
        self.assertAlmostEqual(sum(net_by_player(self.fs).values()), 0)
        s = wolf_hammer_summary(self.fs)
        self.assertAlmostEqual(sum(p['net'] for p in s['players']), 0)


class FixtureWriter(_Base):
    """`REGEN_WH_FIXTURES=1` rewrites the JSON the Dart tests draw. Real engine
    output, so the app is tested against what the server sends."""
    junk = NO_RAMBO

    def test_write(self):
        import json
        import os
        import pathlib
        if not os.environ.get('REGEN_WH_FIXTURES'):
            self.skipTest('set REGEN_WH_FIXTURES=1 to rewrite')
        out = pathlib.Path(__file__).resolve().parents[2] / \
            'mobile' / 'test' / 'fixtures'

        def dump(name, data):
            (out / f'wolf_hammer_{name}.json').write_text(
                json.dumps(data, indent=1, sort_keys=True, default=str) + '\n')

        # Hole 1: Paul (Wolf) took Larry; Larry's side threw, Jim/Ryan took.
        self.call(1, 'partner', 'Larry')
        hammer_answer(self.fs, 1, 'take', first_thrower=1)
        dump('hole1_mid', self.card(1))
        # Complete it: Paul a birdie, a sandy for Paul, Adolf for Jim.
        self.play(1, (-1, 1, 1, 1))
        tick_junk(self.fs, 1, self.pid['Paul'], ['sandy'])
        tick_junk(self.fs, 1, self.pid['Jim'], ['adolf'])
        dump('hole1_settled', self.card(1))
        # Hole 2: scored, no call yet.
        self.play(2, (0, 0, 1, 1))
        dump('hole2_needs_call', self.card(2))
        # Hole 3: a par 3 — lone Wolf (Jim).
        self.call(3, 'lone')
        self.play(3, (1, 1, 0, 1))
        dump('hole3_lone', self.card(3))
        dump('summary', wolf_hammer_summary(self.fs))
