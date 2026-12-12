"""
scoring/tests/test_poker_golf.py
--------------------------------
Poker Golf: the hand ranking (short hands, kickers), the deal order, the
deck running out, and the pot.

The deal is random but seeded, so the engine tests build hands directly where
they are about RANKING and use `deck(seed)` to find which card an event takes
where they are about the DEAL.
"""

from django.test import TestCase

from games.models import PokerGolfGreenie

from scoring.models import HoleScore
from services.poker_golf import (best_hand, deal, deck, poker_golf_summary,
                                 pick_greenie, setup_poker_golf, settle,
                                 tally_ticks, PokerGolfExcluded, EVENTS,
                                 default_types)
from ._helpers import make_tee, make_round, make_foursome


def C(s):
    """'As' -> (14, 's'), 'Td' -> (10, 'd')"""
    return ('23456789TJQKA'.index(s[0]) + 2, s[1])


def H(*cards):
    return [C(c) for c in cards]


class RankingTests(TestCase):
    def beats(self, a, b):
        return best_hand(H(*a))['score'] > best_hand(H(*b))['score']

    def test_normal_poker_order(self):
        self.assertTrue(self.beats(['As', 'Ad', 'Ac', 'Ks', 'Kd'],       # full
                                   ['2s', '5s', '9s', 'Js', 'Ks']))      # flush
        self.assertTrue(self.beats(['2s', '3d', '4c', '5h', '6s'],       # straight
                                   ['9s', '9d', '9c', 'Ks', '2d']))      # trips

    def test_short_hand_aces_beat_pair_of_fours_in_six(self):
        """Design: AA (2 cards) beats a pair of 4s in 6."""
        self.assertTrue(self.beats(['As', 'Ad'],
                                   ['4s', '4d', '9c', 'Kh', '2d', '7s']))

    def test_kickers_count_and_the_longer_hand_wins_a_tie(self):
        self.assertTrue(self.beats(['As', 'Ad', '2c'], ['As', 'Ad']))     # AA2 > AA
        self.assertTrue(self.beats(['As', 'Ad', 'Kc'], ['Ah', 'Ac', 'Qd']))

    def test_straight_and_flush_need_five_cards(self):
        two_pair_cat = best_hand(H('2s', '3s', '4s', '5s'))['score'][0]
        self.assertEqual(two_pair_cat, 0)           # four to a flush is nothing

    def test_wheel_is_a_five_high_straight(self):
        b = best_hand(H('As', '2d', '3c', '4h', '5s'))
        self.assertEqual(b['score'], [4, 5])
        self.assertEqual(b['name'], 'Straight, Five high')

    def test_best_five_of_fifteen(self):
        cards = H('As', 'Ad', 'Ac', 'Ks', 'Kd', '2c', '3h', '5d', '7s', '8c',
                  '9h', 'Td', 'Jc', 'Qd', '4h')
        b = best_hand(cards)
        self.assertEqual(len(b['five']), 5)
        self.assertTrue(b['name'].startswith('Straight') or
                        b['name'].startswith('Full house'))

    def test_names(self):
        self.assertEqual(best_hand(H('As', 'Ad', 'Ac', 'Ks', 'Kd'))['name'],
                         'Full house, Aces over Kings')
        self.assertEqual(best_hand(H('6s', '6d'))['name'], 'Pair of Sixes')
        self.assertEqual(best_hand([])['name'], 'No cards')

    def test_deck_is_52_unique_and_stable(self):
        d = deck(101)
        self.assertEqual(len(set(d)), 52)
        self.assertEqual(d, deck(101))
        self.assertNotEqual(d, deck(102))


class _Base(TestCase):
    def setUp(self):
        self.tee = make_tee()
        self.round = make_round(self.tee.course,
                                active_games=['stroke_play', 'poker_golf'])
        self.fs = make_foursome(
            self.round, [('A', 8), ('B', 10), ('C', 12), ('D', 14)],
            tee=self.tee)
        self.pid = {m.player.name: m.player_id
                    for m in self.fs.memberships.select_related('player')}
        self.game = setup_poker_golf(self.fs, ante=10, penalty=2,
                                     types=list(EVENTS))
        self.game.seed = 101
        self.game.save()

    def score(self, hole, name, gross):
        HoleScore.objects.update_or_create(
            foursome=self.fs, player_id=self.pid[name], hole_number=hole,
            defaults={'gross_score': gross})

    def tick(self, hole, name, *kinds):
        tally_ticks(self.fs, hole, [{'player_id': self.pid[name],
                                     'kinds': list(kinds)}])

    def hand(self, name):
        s = poker_golf_summary(self.fs)
        return next(p for p in s['players'] if p['name'] == name)


class DealTests(_Base):
    def test_birdie_deals_one_and_eagle_two_not_three(self):
        self.score(1, 'A', 3)            # hole 1 is par 4 -> birdie
        self.score(2, 'B', 3)            # hole 2: par 4? see below
        s = poker_golf_summary(self.fs)
        self.assertGreaterEqual(s['deck']['dealt'], 1)
        # an eagle on a par 4 (2) deals exactly two cards
        self.score(5, 'C', 2)
        a = self.hand('C')
        self.assertTrue(any(e for h in poker_golf_summary(self.fs)['holes']
                            for e in h['events']
                            if e['event'] == 'eagle' and len(e['cards']) == 2))

    def test_each_spot_counts_on_its_own(self):
        """A one-putt birdie deals 2."""
        self.score(1, 'A', 3)
        self.tick(1, 'A', 'oneputt')
        s = poker_golf_summary(self.fs)
        events = s['holes'][0]['events']
        self.assertEqual({e['event'] for e in events}, {'birdie', 'oneputt'})
        self.assertEqual(self.hand('A')['n_cards'], 2)

    def _needs_par(self, basis='gross'):
        self.game = setup_poker_golf(self.fs, ante=10, penalty=2,
                                     types=list(EVENTS), birdie_basis=basis)
        self.game.seed = 101
        self.game.save()
        # the reverse one-to-one is cached on the instance
        from tournament.models import Foursome
        self.fs = Foursome.objects.get(pk=self.fs.pk)

    def test_a_sandy_needs_par_or_better(self):
        self._needs_par()
        self.tick(1, 'A', 'sandy')
        self.assertEqual(self.hand('A')['n_cards'], 0)     # no score yet
        self.score(1, 'A', 5)                              # bogey on a par 4
        self.assertEqual(self.hand('A')['n_cards'], 0)
        self.score(1, 'A', 4)                              # par
        self.assertEqual(self.hand('A')['n_cards'], 1)

    def test_a_net_par_sandy_counts_in_net_mode_only(self):
        """D (index 14) takes a stroke on hole 5 (stroke index 1) off the low
        man in strokes-off, so a gross 5 is a net par there and a bogey in
        gross."""
        self._needs_par('gross')
        self.tick(5, 'D', 'sandy')
        self.score(5, 'A', 4)
        self.score(5, 'D', 5)
        self.assertEqual(self.hand('D')['n_cards'], 0)
        self._needs_par('net_so')
        self.assertEqual(self.hand('D')['n_cards'], 1)

    def test_the_summary_says_who_made_par(self):
        self._needs_par()
        self.score(1, 'A', 4)
        self.score(1, 'B', 6)
        ok = {(x['player_id'], x['hole']): x['ok']
              for x in poker_golf_summary(self.fs)['sandy_ok']}
        self.assertTrue(ok[(self.pid['A'], 1)])
        self.assertFalse(ok[(self.pid['B'], 1)])

    def test_a_chip_in_is_a_two_card_spot(self):
        self.tick(1, 'A', 'chipin')
        self.assertEqual(self.hand('A')['n_cards'], 2)
        ev = poker_golf_summary(self.fs)['holes'][0]['events'][0]
        self.assertEqual((ev['event'], ev['label'], len(ev['cards'])),
                         ('chipin', 'Chip-in', 2))

    def test_a_chip_in_birdie_counts_each_spot_on_its_own(self):
        self.score(1, 'A', 3)
        self.tick(1, 'A', 'chipin')
        self.assertEqual(self.hand('A')['n_cards'], 3)      # birdie 1 + chip-in 2

    def test_a_chip_in_eagle_deals_both(self):
        """Eagle is 2 cards (off the score), chip-in is 2 more (ticked)."""
        self.score(1, 'A', 2)                 # hole 1 is a par 4: an eagle
        self.tick(1, 'A', 'chipin')
        self.assertEqual(self.hand('A')['n_cards'], 4)
        events = poker_golf_summary(self.fs)['holes'][0]['events']
        self.assertEqual({e['event']: len(e['cards']) for e in events},
                         {'eagle': 2, 'chipin': 2})

    def test_deal_order_is_hole_then_card_order_then_event_order(self):
        d = deck(101)
        self.tick(1, 'B', 'oneputt')
        self.tick(1, 'A', 'oneputt')
        self.tick(2, 'A', 'oneputt')
        self.assertEqual(self.hand('A')['cards'][0]['rank'], d[0][0])
        self.assertEqual(self.hand('B')['cards'][0]['rank'], d[1][0])
        self.assertEqual(self.hand('A')['cards'][1]['rank'], d[2][0])

    def test_a_correction_rederives_the_deal(self):
        d = deck(101)
        self.tick(1, 'B', 'oneputt')
        self.tick(2, 'A', 'oneputt')
        self.assertEqual(self.hand('B')['cards'][0]['rank'], d[0][0])
        self.tick(1, 'A', 'oneputt')          # an earlier spot appears
        self.assertEqual(self.hand('A')['cards'][0]['rank'], d[0][0])
        self.assertEqual(self.hand('B')['cards'][0]['rank'], d[1][0])

    def test_ball_in_pocket_is_read_from_the_score(self):
        self.score(1, 'D', 12)             # way worse than net double bogey
        self.assertEqual(self.hand('D')['penalties'], 1)

    def test_three_putt_is_a_ticked_penalty_into_the_pot(self):
        self.tick(1, 'A', 'threeputt')
        s = poker_golf_summary(self.fs)
        self.assertEqual(s['pot']['penalty_count'], 1)
        self.assertEqual(s['pot']['total'], 42.0)         # 4 x 10 + 2

    def test_a_greenie_is_one_card_and_never_carries(self):
        pick_greenie(self.fs, 3, self.pid['A'])
        self.score(3, 'A', 3)
        for n in 'BCD':
            self.score(3, n, 4)
        self.assertEqual(self.hand('A')['n_cards'], 1)
        # a missed par 3 does not make the next one worth two
        pick_greenie(self.fs, 7, None)
        pick_greenie(self.fs, 12, self.pid['B'])
        for n in 'ABCD':
            self.score(7, n, 4)
            self.score(12, n, 3)
        self.assertEqual(self.hand('B')['n_cards'], 1)

    def test_only_ticked_kinds_are_accepted(self):
        self.tick(1, 'A', 'birdie', 'greenie', 'pocket', 'oneputt')
        self.assertEqual(self.hand('A')['n_cards'], 1)     # one-putt only

    def test_cannot_be_set_up_beside_spots(self):
        self.round.active_games = ['spots', 'poker_golf']
        self.round.save()
        with self.assertRaises(PokerGolfExcluded):
            setup_poker_golf(self.fs)


class GreenieAndOnePuttTests(_Base):
    """Reported from testing: Jim had a greenie and a one-putt on a par 3
    with a 3. A greenie is on in one, so a 3 is two putts."""

    def _greenie(self, name, gross, hole=3):
        pick_greenie(self.fs, hole, self.pid[name])
        self.score(hole, name, gross)

    def test_a_greenie_and_a_one_putt_with_a_three_deals_only_the_greenie(self):
        """The score arriving AFTER both are recorded (or data from before
        the rule): the one-putt is kept but deals nothing."""
        pick_greenie(self.fs, 3, self.pid['A'])
        self.tick(3, 'A', 'oneputt')           # fine: no score to contradict
        self.score(3, 'A', 3)
        events = [e['event'] for h in poker_golf_summary(self.fs)['holes']
                  for e in h['events'] if e['player_id'] == self.pid['A']]
        self.assertEqual(events, ['greenie'])
        self.assertEqual(self.hand('A')['n_cards'], 1)

    def test_the_summary_says_why(self):
        self._greenie('A', 3)
        b = [x for x in poker_golf_summary(self.fs)['tick_blocked']
             if x['kind'] == 'oneputt']
        self.assertEqual(len(b), 1)
        self.assertIn('2 putts', b[0]['reason'])

    def test_a_two_is_the_one_score_they_agree_on(self):
        pick_greenie(self.fs, 3, self.pid['A'])
        self.score(3, 'A', 2)                   # on in one, one putt
        self.tick(3, 'A', 'oneputt')
        # greenie 1 + birdie 1 (a 2 on a par 3) + one-putt 1
        self.assertEqual(self.hand('A')['n_cards'], 3)
        self.assertEqual([x for x in poker_golf_summary(self.fs)['tick_blocked']
                          if x['kind'] == 'oneputt'], [])

    def test_before_the_score_is_in_nothing_is_contradicted(self):
        pick_greenie(self.fs, 3, self.pid['A'])
        self.tick(3, 'A', 'oneputt')
        self.assertEqual([x for x in poker_golf_summary(self.fs)['tick_blocked']
                          if x['kind'] == 'oneputt'], [])

    def test_a_one_putt_is_refused_on_a_greenie_with_a_three(self):
        self._greenie('A', 3)
        with self.assertRaises(ValueError):
            tally_ticks(self.fs, 3, [{'player_id': self.pid['A'],
                                      'kinds': ['oneputt']}])

    def test_a_greenie_is_refused_on_a_one_putt_with_a_three(self):
        self.tick(3, 'A', 'oneputt')
        self.score(3, 'A', 3)
        with self.assertRaises(ValueError):
            pick_greenie(self.fs, 3, self.pid['A'])

    def test_someone_elses_one_putt_is_unaffected(self):
        self._greenie('A', 3)
        self.tick(3, 'B', 'oneputt')
        self.score(3, 'B', 3)                   # a one-putt par, no greenie
        self.assertEqual(self.hand('B')['n_cards'], 1)


class GreenieExcludesSandyAndChipInTests(_Base):
    """Paul, 8 Dec: block a sandy and a chip-in beside a greenie too."""

    def test_a_sandy_and_a_chip_in_are_refused_beside_a_greenie(self):
        pick_greenie(self.fs, 3, self.pid['A'])
        for kind in ('sandy', 'chipin'):
            with self.assertRaises(ValueError):
                tally_ticks(self.fs, 3, [{'player_id': self.pid['A'],
                                          'kinds': [kind]}])

    def test_a_greenie_is_refused_beside_a_sandy_or_a_chip_in(self):
        for kind in ('sandy', 'chipin'):
            tally_ticks(self.fs, 3, [{'player_id': self.pid['B'],
                                      'kinds': [kind]}])
            with self.assertRaises(ValueError):
                pick_greenie(self.fs, 3, self.pid['B'])
            tally_ticks(self.fs, 3, [{'player_id': self.pid['B'], 'kinds': []}])

    def test_it_needs_no_score(self):
        pick_greenie(self.fs, 3, self.pid['A'])
        b = {x['kind'] for x in poker_golf_summary(self.fs)['tick_blocked']
             if x['player_id'] == self.pid['A']}
        self.assertTrue({'sandy', 'chipin'} <= b)

    def test_a_chip_in_for_another_golfer_is_fine(self):
        pick_greenie(self.fs, 3, self.pid['A'])
        self.tick(3, 'B', 'chipin')
        self.assertEqual(self.hand('B')['n_cards'], 2)

    def test_old_data_deals_nothing(self):
        """Ticks recorded before the pick: kept, but they deal nothing."""
        self.tick(3, 'A', 'chipin')
        self.assertEqual(self.hand('A')['n_cards'], 2)
        PokerGolfGreenie.objects.create(game=self.game, hole_number=3,
                                        player_id=self.pid['A'])
        self.assertEqual(self.hand('A')['n_cards'], 0)


class ThreePuttOnAParThreeTests(_Base):
    """Paul, 8 Dec: you cannot have a 3-putt penalty with a par or a greenie
    on a par 3."""

    def test_a_three_putt_is_refused_when_the_score_is_par_or_better(self):
        self.score(3, 'A', 3)
        with self.assertRaises(ValueError):
            tally_ticks(self.fs, 3, [{'player_id': self.pid['A'],
                                      'kinds': ['threeputt']}])
        self.score(7, 'B', 2)
        with self.assertRaises(ValueError):
            tally_ticks(self.fs, 7, [{'player_id': self.pid['B'],
                                      'kinds': ['threeputt']}])

    def test_a_bogey_with_three_putts_is_fine(self):
        self.score(3, 'A', 4)
        self.tick(3, 'A', 'threeputt')
        self.assertEqual(poker_golf_summary(self.fs)['pot']['penalty_count'], 1)

    def test_it_is_only_a_par_three_rule(self):
        self.score(1, 'A', 4)                    # a par 4 par
        self.tick(1, 'A', 'threeputt')
        self.assertEqual(poker_golf_summary(self.fs)['pot']['penalty_count'], 1)

    def test_a_three_putt_is_refused_beside_a_greenie(self):
        pick_greenie(self.fs, 3, self.pid['A'])
        with self.assertRaises(ValueError):
            tally_ticks(self.fs, 3, [{'player_id': self.pid['A'],
                                      'kinds': ['threeputt']}])

    def test_a_greenie_is_refused_beside_a_three_putt(self):
        self.tick(3, 'A', 'threeputt')
        with self.assertRaises(ValueError):
            pick_greenie(self.fs, 3, self.pid['A'])

    def test_a_score_that_arrives_later_drops_the_penalty(self):
        """The tick predates the score: it is kept and charges nothing."""
        self.tick(3, 'A', 'threeputt')
        self.assertEqual(poker_golf_summary(self.fs)['pot']['penalty_count'], 1)
        self.score(3, 'A', 3)
        s = poker_golf_summary(self.fs)
        self.assertEqual(s['pot']['penalty_count'], 0)
        why = [x['reason'] for x in s['tick_blocked'] if x['kind'] == 'threeputt']
        self.assertTrue(why)


class SettleTests(_Base):
    def _hands(self):
        return {1: H('As', 'Ad'), 2: H('4s', '4d'), 3: [], 4: H('9s')}

    def test_best_hand_takes_the_pot_and_net_is_zero_sum(self):
        r = settle(self.game, self._hands(), {1: 0, 2: 1, 3: 0, 4: 0}, True)
        self.assertEqual(r['winners'], [1])
        self.assertEqual(r['pot'], 4200)
        self.assertEqual(sum(r['net'].values()), 0)
        self.assertEqual(r['net'][1], 4200 - 1000)
        self.assertEqual(r['net'][2], -1200)

    def test_a_golfer_with_no_cards_cannot_win_while_anyone_holds_one(self):
        r = settle(self.game, {1: [], 2: H('2s'), 3: [], 4: []},
                   {1: 0, 2: 0, 3: 0, 4: 0}, True)
        self.assertEqual(r['winners'], [2])

    def test_nobody_holds_a_card_everyone_gets_it_back(self):
        r = settle(self.game, {1: [], 2: [], 3: [], 4: []},
                   {1: 0, 2: 1, 3: 0, 4: 0}, True)
        self.assertEqual(r['winners'], [])
        self.assertTrue(all(v == 0 for v in r['net'].values()))

    def test_equal_hands_split_to_the_cent(self):
        self.game.ante = 2.50
        r = settle(self.game, {1: H('As'), 2: H('Ad'), 3: H('Ac'), 4: []},
                   {1: 0, 2: 0, 3: 0, 4: 0}, True)
        self.assertEqual(r['winners'], [1, 2, 3])
        self.assertEqual(sum(r['net'].values()), 0)


class DeckEmptyTests(_Base):
    """52 cards over 4 golfers is likely, not exotic."""

    def _flood(self):
        # one hole, golfer A ticks one-putt + sandy; use direct events instead
        # by giving every golfer a one-putt, sandy and an eagle on many holes.
        for h in range(1, 19):
            for n in 'ABCD':
                self.tick(h, n, 'chipin')
                self.score(h, n, 4)

    def test_settles_the_moment_the_52nd_card_goes_out(self):
        self._flood()
        s = poker_golf_summary(self.fs)
        self.assertEqual(s['deck']['left'], 0)
        self.assertTrue(s['settled'])
        self.assertTrue(s['deck_empty'])
        self.assertLess(s['settled_on'], 8)
        self.assertEqual(s['last_card']['hole'], s['settled_on'])
        self.assertEqual(s['deck']['dealt'], 52)

    def test_spots_and_penalties_after_the_deck_are_lost(self):
        self._flood()
        self.tick(12, 'A', 'threeputt')
        s = poker_golf_summary(self.fs)
        self.assertEqual(s['pot']['penalty_count'], 0)
        self.assertTrue(s['lost'])
        self.assertTrue(all(x['hole'] >= s['settled_on'] for x in s['lost']))

    def test_net_is_zero_sum_when_settled(self):
        self._flood()
        s = poker_golf_summary(self.fs)
        self.assertAlmostEqual(sum(p['net'] for p in s['players']), 0.0,
                               places=2)
        self.assertEqual(sum(1 for p in s['players'] if p['winner']) >= 1, True)


class PokerFixtureRegenTests(_Base):
    """`REGEN_POKER_FIXTURES=1` rewrites the JSON mobile/test draws, so the
    Flutter tests read real engine output rather than hand-typed JSON."""

    def test_write_fixtures(self):
        import json
        import os
        if not os.environ.get('REGEN_POKER_FIXTURES'):
            self.skipTest('fixture writer')
        out = os.path.join(os.path.dirname(__file__), '..', '..', 'mobile',
                           'test', 'fixtures')
        os.makedirs(out, exist_ok=True)
        pick_greenie(self.fs, 3, self.pid['A'])
        self.score(1, 'A', 3)
        self.tick(1, 'A', 'oneputt')
        self.tick(1, 'B', 'sandy', 'threeputt')
        for n in 'ABCD':
            self.score(3, n, 4)
        self.score(3, 'A', 3)
        mid = poker_golf_summary(self.fs)
        json.dump(mid, open(os.path.join(out, 'poker_golf_mid.json'), 'w'),
                  indent=1)
        for h in range(1, 19):
            for n in 'ABCD':
                self.tick(h, n, 'chipin')
                self.score(h, n, 4)
        done = poker_golf_summary(self.fs)
        json.dump(done, open(os.path.join(out, 'poker_golf_settled.json'), 'w'),
                  indent=1)


class PenaltiesAreOffByDefaultTests(_Base):
    def test_a_new_game_deals_cards_only(self):
        g = setup_poker_golf(self.fs, ante=10, penalty=2)
        self.assertNotIn('pocket', g.types)
        self.assertNotIn('threeputt', g.types)
        self.assertEqual(default_types(), list(EVENTS[:6]))

    def test_a_chip_in_and_a_one_putt_cannot_share_a_hole(self):
        with self.assertRaises(ValueError):
            tally_ticks(self.fs, 3, [{'player_id': self.pid['A'],
                                      'kinds': ['chipin', 'oneputt']}])
