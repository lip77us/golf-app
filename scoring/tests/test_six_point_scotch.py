"""
scoring/tests/test_six_point_scotch.py
--------------------------------------
Six Point Scotch (`~/Downloads/handoff-for-code 26/six-point-scotch`).

Sides are Paul + Larry (PL/LS) v Jim + Ryan (JM/RH), gross unless a test says
otherwise, so the arithmetic is the scores. Par on every hole of the helper
course is read off the tee; hole 1 is a par 4, hole 3 a par 3.
"""
import json
import os
import pathlib

from django.test import TestCase

from games.models import ScotchGame
from services import six_point_scotch as S
from services.six_point_scotch import (
    ScotchLocked, ScotchRefused, call_press, clear_closest, net_by_player,
    pick_closest, scotch_hole_card, scotch_summary, setup_six_point_scotch,
    side_label, take_back_press,
)

from ._helpers import make_foursome, make_round, make_tee, submit_hole

NAMES = ('Paul Lipkin', 'Larry Stone', 'Jim Moran', 'Ryan Hale')


class _Base(TestCase):
    mode = 'gross'
    handicaps = (0, 0, 0, 0)
    umby = True
    stake = 1
    press_mode = 'off'

    def setUp(self):
        self.tee = make_tee()
        self.round = make_round(self.tee.course,
                                active_games=['six_point_scotch'])
        self.fs = make_foursome(
            self.round, list(zip(NAMES, self.handicaps)), tee=self.tee)
        self.pid = {m.player.name.split()[0]: m.player_id
                    for m in self.fs.memberships.select_related('player')}
        self.game = setup_six_point_scotch(
            self.fs, [self.pid['Paul'], self.pid['Larry']],
            [self.pid['Jim'], self.pid['Ryan']],
            handicap_mode=self.mode, umby=self.umby, stake=self.stake,
            press_mode=self.press_mode)

    def par(self, hole):
        return self.tee.hole(hole)['par']

    def play(self, hole, over, closest='nobody'):
        """`over` = strokes over par for Paul, Larry, Jim, Ryan. `closest` is
        a first name, 'nobody' or None (leave it unanswered)."""
        submit_hole(self.fs, hole, [
            (self.pid[n.split()[0]], self.par(hole) + o)
            for n, o in zip(NAMES, over)])
        if closest == 'nobody':
            pick_closest(self.fs, hole, nobody=True)
        elif closest:
            pick_closest(self.fs, hole, self.pid[closest])

    def hole(self, n):
        return next(h for h in scotch_summary(self.fs)['holes']
                    if h['hole'] == n)


class TwistTests(_Base):
    """Twist / re-twist: a single-hole press multiplying that hole's points."""

    def setUp(self):
        super().setUp()
        self.game.twist = True
        self.game.save()

    def _lead(self):
        # Hole 1: PL/LS take low ball + low total (4 points) — they lead.
        self.play(1, (0, 0, 1, 1), closest='nobody')

    def test_it_is_off_unless_the_game_plays_it(self):
        from services.six_point_scotch import ScotchRefused, set_twist
        self.game.twist = False
        self.game.save()
        self._lead()
        with self.assertRaises(ScotchRefused):
            set_twist(self.fs, 2, 1)

    def test_a_level_match_has_nobody_trailing_to_twist(self):
        from services.six_point_scotch import ScotchRefused, set_twist
        with self.assertRaises(ScotchRefused):
            set_twist(self.fs, 1, 1)

    def test_the_trailing_side_is_named_and_the_hole_doubles(self):
        from services.six_point_scotch import set_twist
        self._lead()
        card = scotch_hole_card(self.fs, 2)['twist']
        self.assertEqual((card['leader'], card['trailing']), (1, 2))
        self.assertTrue(card['can_set'])
        set_twist(self.fs, 2, 1)
        # JM/RH win low ball + low total on hole 2: 4 points, doubled.
        self.play(2, (1, 1, 0, 0), closest='nobody')
        h = self.hole(2)
        self.assertEqual((h['s1'], h['s2'], h['mult']), (0, 8, 2))

    def test_a_retwist_makes_it_four_times_and_the_leader_can_win_it(self):
        from services.six_point_scotch import set_twist
        self._lead()
        set_twist(self.fs, 2, 2)
        self.play(2, (0, 0, 1, 1), closest='nobody')
        h = self.hole(2)
        self.assertEqual((h['s1'], h['s2'], h['mult']), (16, 0, 4))
        self.assertEqual(scotch_summary(self.fs)['match'], 4 + 16)

    def test_the_umby_is_multiplied_too(self):
        from services.six_point_scotch import set_twist
        self._lead()
        set_twist(self.fs, 2, 1)
        self.play(2, (1, 1, -1, 1), closest='Jim')
        self.assertTrue(self.hole(2)['umby'])
        self.assertEqual(self.hole(2)['s2'], 24)

    def test_it_can_be_changed_until_the_scores_are_in_then_it_locks(self):
        from services.six_point_scotch import ScotchRefused, set_twist
        self._lead()
        set_twist(self.fs, 2, 1)
        set_twist(self.fs, 2, 0)
        self.assertEqual(scotch_hole_card(self.fs, 2)['twist']['level'], 0)
        self.play(2, (0, 0, 0, 0), closest=None)
        with self.assertRaises(ScotchRefused):
            set_twist(self.fs, 2, 1)

    def test_a_tie_on_a_twisted_hole_is_still_nothing(self):
        from services.six_point_scotch import set_twist
        self._lead()
        set_twist(self.fs, 2, 2)
        self.play(2, (0, 0, 0, 0), closest='nobody')
        h = self.hole(2)
        self.assertEqual((h['s1'], h['s2']), (0, 0))

    def test_a_stored_twist_is_ignored_when_the_game_stops_playing_them(self):
        from services.six_point_scotch import set_twist
        self._lead()
        set_twist(self.fs, 2, 1)
        self.game.twist = False
        self.game.save()
        self.play(2, (1, 1, 0, 0), closest='nobody')
        self.assertEqual(self.hole(2)['s2'], 4)

    def test_the_hole_line_and_chip_say_so(self):
        from services.six_point_scotch import set_twist
        self._lead()
        set_twist(self.fs, 2, 1)
        self.play(2, (1, 1, 0, 0), closest='nobody')
        self.assertIn('×2', scotch_hole_card(self.fs, 2)['hole_line']['text'])
        self.assertIn('Twists', scotch_summary(self.fs)['settings'])


class RulesTests(_Base):

    def test_the_four_categories(self):
        # Paul birdies (low ball + birdie), Larry par, Jim/Ryan bogey; closest
        # Paul. Low total: 3+4 = 7 v 5+5 = 10 → PL/LS. All four → Umby.
        self.play(1, (-1, 0, 1, 1), closest='Paul')
        h = self.hole(1)
        self.assertTrue(h['umby'])
        self.assertEqual((h['s1'], h['s2']), (12, 0))

    def test_a_tied_category_is_cancelled_and_does_not_carry(self):
        # Low ball tied (both best nets 4); low total PL/LS 8 v JM/RH 9.
        self.play(1, (0, 0, 0, 1), closest='nobody')
        h = self.hole(1)
        self.assertEqual((h['s1'], h['s2']), (2, 0))      # only low total
        self.play(2, (0, 0, 0, 0), closest='nobody')
        self.assertEqual((self.hole(2)['s1'], self.hole(2)['s2']), (0, 0))
        # no carry into the next hole
        self.play(3, (0, 1, 1, 1), closest='nobody')
        self.assertEqual((self.hole(3)['s1'], self.hole(3)['s2']), (2 + 2, 0))

    def test_a_birdie_on_both_sides_cancels_the_birdie(self):
        self.play(1, (-1, 1, -1, 1), closest='nobody')
        cats = {c['key']: c for c in
                scotch_hole_card(self.fs, 1)['categories']}
        self.assertTrue(cats['birdie']['cancelled'])
        self.assertEqual(cats['birdie']['reason'], 'birdies on both sides')

    def test_the_birdie_is_natural_not_net(self):
        """Paul takes a stroke on this hole: a gross par is a net birdie and
        must NOT win the birdie point."""
        TestCase.setUp(self)   # fresh below
        tee = make_tee()
        rnd = make_round(tee.course, active_games=['six_point_scotch'])
        fs = make_foursome(rnd, [(NAMES[0], 18), (NAMES[1], 0),
                                 (NAMES[2], 0), (NAMES[3], 0)], tee=tee)
        pid = {m.player.name.split()[0]: m.player_id
               for m in fs.memberships.select_related('player')}
        setup_six_point_scotch(fs, [pid['Paul'], pid['Larry']],
                               [pid['Jim'], pid['Ryan']],
                               handicap_mode='net')
        submit_hole(fs, 1, [(pid[n.split()[0]], 4) for n in NAMES])
        pick_closest(fs, 1, nobody=True)
        cats = {c['key']: c for c in scotch_hole_card(fs, 1)['categories']}
        self.assertTrue(cats['birdie']['cancelled'])
        self.assertEqual(cats['birdie']['reason'], 'no birdie')

    def test_a_hole_that_is_not_all_four_is_not_an_umby(self):
        self.play(1, (-1, 0, 0, 1), closest='Jim')    # Jim pars and takes closest
        h = self.hole(1)
        self.assertFalse(h['umby'])
        self.assertEqual((h['s1'], h['s2']), (5, 1))

    def test_umby_off_pays_the_six(self):
        ScotchGame.objects.filter(pk=self.game.pk).update(umby=False)
        self.play(1, (-1, 0, 1, 1), closest='Paul')
        h = self.hole(1)
        self.assertFalse(h['umby'])
        self.assertEqual((h['s1'], h['s2']), (6, 0))

    def test_an_umby_counts_twelve_in_the_match_and_the_money(self):
        self.play(1, (-1, 0, 1, 1), closest='Paul')
        s = scotch_summary(self.fs)
        self.assertEqual(s['match'], 12)
        by = {p['name'].split()[0]: p['net'] for p in s['players']}
        self.assertEqual(by['Paul'], 12.0)
        self.assertEqual(by['Jim'], -12.0)
        self.assertAlmostEqual(sum(by.values()), 0)


class ClosestNeedsParTests(_Base):
    """On in regulation is not enough: the closest golfer has to make par."""

    def _closest(self, hole=1):
        return {c['key']: c for c in scotch_hole_card(self.fs, hole)['categories']}['closest']

    def test_a_bogey_voids_the_point(self):
        self.play(1, (0, 0, 1, 1), closest='Jim')
        c = self._closest()
        self.assertTrue(c['cancelled'])
        self.assertIn('missed par', c['reason'])
        # Nobody gets it and it settles — it is not left pending.
        self.assertTrue(self.hole(1)['settled'])

    def test_the_point_goes_to_nobody_not_the_other_side(self):
        # Paul is closest and bogeys; the other side does not inherit it.
        self.play(1, (1, 1, 0, 1), closest='Paul')
        self.assertIsNone(self._closest()['winner'])

    def test_a_par_still_wins_it(self):
        self.play(1, (0, 1, 1, 1), closest='Paul')
        self.assertEqual(self._closest()['winner'], 1)

    def test_a_birdie_still_wins_it(self):
        self.play(1, (-1, 1, 1, 1), closest='Paul')
        self.assertEqual(self._closest()['winner'], 1)


class SettlingTests(_Base):

    def test_the_hole_waits_for_closest(self):
        self.play(1, (0, 0, 1, 1), closest=None)
        h = self.hole(1)
        self.assertTrue(h['scored'])
        self.assertFalse(h['settled'])
        self.assertEqual(scotch_summary(self.fs)['match'], 0)
        card = scotch_hole_card(self.fs, 1)
        self.assertTrue(card['needs_closest'])
        pick_closest(self.fs, 1, self.pid['Jim'])
        self.assertTrue(self.hole(1)['settled'])

    def test_a_hole_missing_a_score_does_not_settle(self):
        submit_hole(self.fs, 1, [(self.pid['Paul'], 4)])
        pick_closest(self.fs, 1, nobody=True)
        self.assertFalse(self.hole(1)['settled'])

    def test_picking_again_replaces_and_clearing_unpicks(self):
        self.play(1, (0, 0, 0, 1), closest='Paul')
        pick_closest(self.fs, 1, self.pid['Jim'])
        self.assertEqual(self.hole(1)['s2'], 1 + 0)   # Jim's side gets closest
        clear_closest(self.fs, 1)
        self.assertFalse(self.hole(1)['settled'])

    def test_a_corrected_score_rederives_the_match(self):
        self.play(1, (0, 0, 1, 1), closest='nobody')
        before = scotch_summary(self.fs)['match']
        self.play(1, (1, 1, 0, 0), closest='nobody')
        self.assertEqual(scotch_summary(self.fs)['match'], -before)

    def test_the_match_is_the_running_sum_of_differences(self):
        self.play(1, (0, 0, 1, 1), closest='nobody')      # +4
        self.play(2, (1, 1, 0, 0), closest='nobody')      # −4
        self.play(3, (0, 0, 0, 1), closest='Larry')       # +3
        s = scotch_summary(self.fs)
        self.assertEqual([h['match'] for h in s['holes'][:3]], [4, 0, 3])

    def test_the_sides_are_initials_not_colours(self):
        s = scotch_summary(self.fs)
        self.assertEqual([x['label'] for x in s['sides']],
                         ['PL/LS', 'JM/RH'])

    def test_a_shotgun_group_walks_its_own_order(self):
        self.fs.starting_hole = 10
        self.fs.save(update_fields=['starting_hole'])
        self.play(10, (0, 0, 1, 1), closest='nobody')
        self.play(11, (1, 1, 0, 0), closest='nobody')
        s = scotch_summary(self.fs)
        self.assertEqual([h['hole'] for h in s['holes']][:3], [10, 11, 12])
        self.assertEqual([h['match'] for h in s['holes'][:2]], [4, 0])


class SetupTests(_Base):

    def test_exactly_four_golfers_and_two_a_side(self):
        with self.assertRaises(ValueError):
            setup_six_point_scotch(self.fs, [self.pid['Paul']],
                                   [self.pid['Jim'], self.pid['Ryan']])
        with self.assertRaises(ValueError):
            setup_six_point_scotch(
                self.fs, [self.pid['Paul'], self.pid['Larry']],
                [self.pid['Larry'], self.pid['Ryan']])

    def test_the_sides_lock_once_a_score_is_in_but_the_rest_does_not(self):
        self.play(1, (0, 0, 1, 1))
        with self.assertRaises(ScotchLocked):
            setup_six_point_scotch(
                self.fs, [self.pid['Paul'], self.pid['Jim']],
                [self.pid['Larry'], self.pid['Ryan']])
        # a stake change is fine, and so is the same sides in a new order
        g = setup_six_point_scotch(
            self.fs, [self.pid['Larry'], self.pid['Paul']],
            [self.pid['Ryan'], self.pid['Jim']], stake=5)
        self.assertEqual(float(g.stake), 5.0)

    def test_the_closest_pick_must_be_in_the_match(self):
        with self.assertRaises(ScotchRefused):
            pick_closest(self.fs, 1, 999999)

    def test_side_label_is_both_initials(self):
        from core.models import Player
        a = Player(name='Paul Lipkin')
        b = Player(name='Larry Stone')
        self.assertEqual(side_label([a, b]), 'PL/LS')


class HandicapTests(_Base):
    mode = 'strokes_off'
    handicaps = (0, 10, 18, 18)

    def test_strokes_off_the_low_golfer_move_the_nets(self):
        """Hole 5 is SI 1: Larry (10 off), Jim and Ryan (18 off) each get a
        stroke, Paul (the low golfer) none. A gross 5 all round is nets
        5 / 4 / 4 / 4: low ball tied (4 each), low total JM/RH 8 v PL/LS 9."""
        self.play(5, (1, 1, 1, 1), closest='nobody')
        h = self.hole(5)
        self.assertEqual((h['s1'], h['s2']), (0, 2))


class PressTests(_Base):
    press_mode = 'hand'

    def test_the_side_behind_may_press_the_side_ahead_may_not(self):
        self.play(1, (0, 0, 1, 1), closest='nobody')
        offer = scotch_summary(self.fs)['press_offer']
        self.assertEqual(list(offer), ['2'])
        self.assertEqual(offer['2']['from_hole'], 2)
        with self.assertRaises(ScotchRefused):
            call_press(self.fs, 1)

    def test_level_means_nobody_can_press(self):
        self.play(1, (0, 0, 0, 0), closest='nobody')
        self.assertEqual(scotch_summary(self.fs)['press_offer'], {})

    def test_a_press_is_its_own_bet_from_the_next_hole(self):
        self.play(1, (0, 0, 1, 1), closest='nobody')      # PL/LS +4
        call_press(self.fs, 2)
        self.play(2, (1, 1, 0, 0), closest='nobody')      # JM/RH +4 here
        s = scotch_summary(self.fs)
        self.assertEqual(s['match'], 0)
        press = s['presses'][0]
        self.assertEqual((press['side'], press['from_hole'], press['diff']),
                         (2, 2, -4))
        # the press is JM/RH's: from their side they are +4 on it
        by = {p['name'].split()[0]: p for p in s['players']}
        self.assertEqual(by['Jim']['match'], 0)
        self.assertEqual(by['Jim']['press'], 4)
        self.assertEqual(by['Jim']['net'], 4.0)
        self.assertEqual(by['Paul']['net'], -4.0)

    def test_a_press_cannot_be_called_twice_for_one_hole(self):
        self.play(1, (0, 0, 1, 1), closest='nobody')
        call_press(self.fs, 2)
        with self.assertRaises(ScotchRefused):
            call_press(self.fs, 2)

    def test_a_press_can_be_taken_back_until_a_hole_is_played_under_it(self):
        self.play(1, (0, 0, 1, 1), closest='nobody')
        call_press(self.fs, 2)
        take_back_press(self.fs, 2)
        self.assertEqual(scotch_summary(self.fs)['presses'], [])
        call_press(self.fs, 2)
        self.play(2, (0, 0, 1, 1), closest='nobody')
        with self.assertRaises(ScotchRefused):
            take_back_press(self.fs, 2)

    def test_after_pressing_the_side_presses_off_its_latest_press(self):
        self.play(1, (0, 0, 1, 1), closest='nobody')      # PL/LS +4
        call_press(self.fs, 2)                             # from hole 2
        self.play(2, (0, 0, 1, 1), closest='nobody')      # PL/LS +4 again
        # JM/RH is now behind on the match (8) AND on its press (4): it may
        # press again, off the latest press.
        offer = scotch_summary(self.fs)['press_offer']['2']
        self.assertEqual(offer['down'], 4)
        self.assertEqual(offer['from_hole'], 3)

    def test_no_presses_when_the_game_has_none(self):
        ScotchGame.objects.filter(pk=self.game.pk).update(press_mode='off')
        self.play(1, (0, 0, 1, 1), closest='nobody')
        self.assertEqual(scotch_summary(self.fs)['press_offer'], {})
        with self.assertRaises(ScotchRefused):
            call_press(self.fs, 2)


class AutoPressTests(_Base):
    press_mode = 'auto'

    def test_a_press_starts_by_itself_six_points_down(self):
        self.play(1, (0, 0, 1, 1), closest='nobody')      # +4: not yet
        self.assertEqual(scotch_summary(self.fs)['presses'], [])
        self.play(2, (0, 0, 1, 1), closest='nobody')      # +8: JM/RH is 8 down
        presses = scotch_summary(self.fs)['presses']
        self.assertEqual([(p['side'], p['from_hole'], p['auto'])
                          for p in presses], [(2, 3, True)])

    def test_it_presses_again_only_off_its_latest_press(self):
        for h in (1, 2):
            self.play(h, (0, 0, 1, 1), closest='nobody')   # press from 3
        self.play(3, (0, 0, 1, 1), closest='nobody')       # 4 down on the press
        self.assertEqual(len(scotch_summary(self.fs)['presses']), 1)
        self.play(4, (0, 0, 1, 1), closest='nobody')       # 8 down on it
        self.assertEqual(
            [(p['from_hole']) for p in scotch_summary(self.fs)['presses']],
            [3, 5])

    def test_an_umby_counts_twelve_toward_the_threshold(self):
        self.play(1, (-1, 0, 1, 1), closest='Paul')        # Umby: 12
        self.assertEqual(
            [p['from_hole'] for p in scotch_summary(self.fs)['presses']], [2])


class MoneyTests(_Base):

    def test_unstaked_is_zero(self):
        ScotchGame.objects.filter(pk=self.game.pk).update(stake=0)
        self.play(1, (0, 0, 1, 1), closest='nobody')
        self.assertEqual(net_by_player(self.fs), {})

    def test_each_golfer_wins_or_loses_the_stake_per_point(self):
        ScotchGame.objects.filter(pk=self.game.pk).update(stake=2)
        self.play(1, (0, 0, 1, 1), closest='nobody')       # +4 → $8 each
        n = net_by_player(self.fs)
        self.assertEqual(n[self.pid['Paul']], 8.0)
        self.assertEqual(n[self.pid['Larry']], 8.0)
        self.assertEqual(n[self.pid['Jim']], -8.0)
        self.assertAlmostEqual(sum(n.values()), 0)


class CardTests(_Base):

    def _cat(self, card, key):
        return next(c for c in card['categories'] if c['key'] == key)

    def test_the_tray_lists_the_four_in_order_with_reasons_and_tags(self):
        self.play(1, (0, 0, 1, 2), closest='Larry')
        c = scotch_hole_card(self.fs, 1)
        self.assertEqual([x['key'] for x in c['categories']],
                         ['low_ball', 'low_total', 'closest', 'birdie'])
        self.assertEqual(self._cat(c, 'low_ball')['reason'], 'net 4 v 5')
        self.assertEqual(self._cat(c, 'low_ball')['tag'], 'PL/LS 2')
        self.assertEqual(self._cat(c, 'low_total')['reason'], '8 v 11 net')
        self.assertEqual(self._cat(c, 'closest')['reason'], 'Larry')
        self.assertEqual(self._cat(c, 'birdie')['reason'], 'no birdie')
        self.assertTrue(self._cat(c, 'birdie')['cancelled'])

    def test_the_hole_line_and_the_umby_bar(self):
        self.play(1, (0, 0, 1, 2), closest='Larry')
        self.assertEqual(scotch_hole_card(self.fs, 1)['hole_line']['text'],
                         'PL/LS 5 – 0 JM/RH · PL/LS +5')
        self.play(2, (-1, 0, 1, 1), closest='Paul')
        h = scotch_hole_card(self.fs, 2)['hole_line']
        self.assertEqual(h['umby_text'], 'UMBY · PL/LS TOOK ALL SIX 12')

    def test_the_birdie_names_the_golfer_and_his_natural_gross(self):
        self.play(3, (-1, 0, 0, 0), closest='nobody')      # par 3 → a 2
        c = scotch_hole_card(self.fs, 3)
        self.assertEqual(self._cat(c, 'birdie')['reason'], 'Paul’s natural 2')

    def test_closest_not_picked_is_pending_and_names_the_options(self):
        self.play(1, (0, 0, 1, 1), closest=None)
        c = scotch_hole_card(self.fs, 1)
        self.assertTrue(c['needs_closest'])
        self.assertFalse(c['settled'])
        self.assertTrue(self._cat(c, 'closest')['pending'])
        self.assertEqual(len(c['closest_options']), 4)

    def test_the_match_and_money_are_as_of_the_hole(self):
        self.play(1, (0, 0, 1, 1), closest='nobody')       # +4
        self.play(2, (1, 1, 0, 0), closest='nobody')       # 0
        self.assertEqual(scotch_hole_card(self.fs, 1)['match']['value'], 4)
        self.assertEqual(scotch_hole_card(self.fs, 2)['match']['value'], 0)
        m = scotch_hole_card(self.fs, 1)['money']
        self.assertEqual([x['net'] for x in m], [4.0, 4.0, -4.0, -4.0])

    def test_the_press_offer_is_only_on_the_latest_settled_hole(self):
        ScotchGame.objects.filter(pk=self.game.pk).update(press_mode='hand')
        self.play(1, (0, 0, 1, 1), closest='nobody')
        self.play(2, (0, 0, 1, 1), closest='nobody')
        self.assertEqual(scotch_hole_card(self.fs, 1)['press'], {})
        text = scotch_hole_card(self.fs, 2)['press']['2']['text']
        self.assertEqual(
            text, 'JM/RH is 8 down. A press is a new bet on the points from '
                  'hole 3 to the 18th, $1 a point.')

    def test_a_card_for_a_round_with_no_game_is_empty(self):
        ScotchGame.objects.filter(pk=self.game.pk).delete()
        self.assertEqual(scotch_hole_card(self.fs, 1), {})


class FixtureRegenTests(_Base):
    """`mobile/test` draws REAL engine output. REGEN_SCOTCH_FIXTURES=1."""
    OUT = pathlib.Path(__file__).resolve().parents[2] / 'mobile/test/fixtures'
    press_mode = 'hand'

    def _write(self, name, payload):
        """Stable ids in the fixture (301..304), remapped STRUCTURALLY — a text
        replace of `2,` would also rewrite every other 2 in the file."""
        ids = {self.pid[n.split()[0]]: 300 + i
               for i, n in enumerate(NAMES, start=1)}

        def walk(o, key=None):
            if isinstance(o, dict):
                return {k: walk(v, k) for k, v in o.items()}
            if isinstance(o, list):
                return [walk(v, key) for v in o]
            if isinstance(o, int) and not isinstance(o, bool) and key in (
                    'player_id', 'player_ids', 'player'):
                return ids.get(o, o)
            if key == 'foursome_id':
                return 900
            return o
        text = json.dumps(walk(payload), indent=2, ensure_ascii=False,
                          sort_keys=True)
        if os.environ.get('REGEN_SCOTCH_FIXTURES'):
            (self.OUT / name).write_text(text + '\n')

    def test_the_tray(self):
        self.play(1, (-1, 0, 1, 1), closest='Paul')          # Umby
        self.play(2, (0, 0, 1, 1), closest='nobody')         # +4
        self.play(3, (0, 1, 0, 1), closest='Jim')
        self.play(4, (0, 0, 1, 2), closest='Larry')
        self._write('scotch_hole4_tray.json', scotch_hole_card(self.fs, 4))
        self._write('scotch_hole1_umby.json', scotch_hole_card(self.fs, 1))
        submit_hole(self.fs, 5, [(self.pid[n.split()[0]], self.par(5))
                                 for n in NAMES])
        self._write('scotch_hole5_pending.json', scotch_hole_card(self.fs, 5))

    def test_the_board(self):
        self.play(1, (-1, 0, 1, 1), closest='Paul')
        self.play(2, (0, 0, 1, 1), closest='nobody')
        self.play(3, (1, 1, 0, 0), closest='nobody')
        call_press(self.fs, 2)
        self.play(4, (1, 1, 0, 0), closest='Jim')
        self._write('scotch_summary.json', scotch_summary(self.fs))
