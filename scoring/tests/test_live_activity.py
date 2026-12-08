"""
scoring/tests/test_live_activity.py
-----------------------------------
The Sixes lock-screen state (docs/design-review/handoff-sixes-lock/SPEC.md).

The activity is a PROJECTION of `sixes_summary` — it computes nothing about the
match — so these tests check the projection, not the golf: that the number wears
the leading side's colour, that the rows do not swap under the reader, that the
pips are the shape of the round, and that the one personal number stays in the
quietest slot.
"""
from django.test import TestCase

from services.live_activity import (
    BLUE, NEUTRAL, ORANGE, pairing_push, segment_ordinal, sixes_activity_state,
    sixes_final_state,
)
from services.sixes import calculate_sixes, setup_sixes
from ._helpers import make_foursome, make_round, make_tee, submit_hole


def _teams(a, b, c, d):
    base = {'team_select_method': 'long_drive',
            'team1_player_ids': [a, b], 'team2_player_ids': [c, d]}
    return [
        {**base, 'start_hole':  1, 'end_hole':  6},
        {**base, 'start_hole':  7, 'end_hole': 12},
        {**base, 'start_hole': 13, 'end_hole': 18},
    ]


class LiveActivityStateTests(TestCase):

    def setUp(self):
        self.tee   = make_tee()
        self.round = make_round(self.tee.course)
        self.fs = make_foursome(
            self.round,
            [('Paul', 0), ('Dave', 0), ('Sam', 0), ('Lee', 0)],
            tee=self.tee,
        )
        self.pid = {m.player.name: m.player_id
                    for m in self.fs.memberships.select_related('player')}
        setup_sixes(
            self.fs,
            _teams(self.pid['Paul'], self.pid['Dave'],
                   self.pid['Sam'],  self.pid['Lee']),
            handicap_mode='gross',
        )

    def _play(self, hole, t1, t2):
        submit_hole(self.fs, hole, [
            (self.pid['Paul'], t1), (self.pid['Dave'], t1),
            (self.pid['Sam'],  t2), (self.pid['Lee'],  t2),
        ])
        # The API recalculates on every post; a unit test has to say so.
        calculate_sixes(self.fs)

    def _state(self, **kw):
        return sixes_activity_state(self.fs, **kw)

    # -- the number ------------------------------------------------------

    def test_all_square_is_neutral_never_a_sides_colour(self):
        """Mint is the app's colour, not a side's — an all-square number that
        wore one would say a side was up."""
        s = self._state()
        self.assertEqual(s['number']['text'], 'ALL SQ')
        self.assertEqual(s['number']['colour'], NEUTRAL)

    def test_the_number_wears_the_leading_sides_colour(self):
        par = self.tee.hole(1)['par']
        self._play(1, par, par + 1)          # blue wins the hole
        s = self._state()
        self.assertEqual(s['number']['text'], '1 UP')
        self.assertEqual(s['number']['colour'], BLUE)

    def test_the_other_side_leading_flips_the_colour_not_the_rows(self):
        """The rows must NOT reorder when the lead changes — a board that
        re-sorts under the reader is unreadable at a glance."""
        par = self.tee.hole(1)['par']
        self._play(1, par + 1, par)          # orange wins
        s = self._state()
        self.assertEqual(s['number']['colour'], ORANGE)
        self.assertEqual(s['sides'][0]['colour'], BLUE)     # still first
        self.assertTrue(s['sides'][1]['leading'])
        self.assertFalse(s['sides'][0]['leading'])

    # -- the sides -------------------------------------------------------

    def test_both_pairings_are_named(self):
        """Never "you are 2 up" — four golfers read the same string, and the
        pairing changes mid-round."""
        s = self._state()
        names = {side['names'] for side in s['sides']}
        self.assertEqual(len(names), 2)
        for n in names:
            self.assertIn('&', n)

    # -- the state slot --------------------------------------------------

    def test_dormie_when_the_lead_equals_the_holes_left(self):
        par = self.tee.hole(1)['par']
        self._play(1, par, par + 1)      # blue wins
        self._play(2, par, par + 1)      # blue wins
        self._play(3, par, par)          # halved
        self._play(4, par, par)          # halved
        s = self._state()
        # Two up with two of the six to play — the one fact that changes how
        # the next hole gets played.
        self.assertEqual(s['state']['word'], 'DORMIE')
        self.assertEqual(s['state']['to_play'], '2 TO PLAY')

    def test_the_state_slot_is_never_the_money(self):
        s = self._state(player_id=self.pid['Paul'])
        self.assertIn(s['state']['word'], ('DORMIE', '—'))
        self.assertNotIn('$', s['state']['word'])

    # -- pips ------------------------------------------------------------

    def test_three_pips_always(self):
        """Identical in every state — the one element that never moves."""
        self.assertEqual(len(self._state()['pips']), 3)

    def test_a_won_segment_takes_the_winning_sides_colour(self):
        par = self.tee.hole(1)['par']
        for h in range(1, 7):                # blue takes segment 1
            self._play(h, par, par + 1)
        self.assertEqual(self._state()['pips'][0], BLUE)

    # -- footer ----------------------------------------------------------

    def test_thru_is_in_the_footer_not_on_the_sides_line(self):
        s = self._state(thru=4)
        self.assertIn('Thru 4', s['footer']['context'])
        for side in s['sides']:
            self.assertNotIn('thru', side['names'].lower())

    def test_money_is_the_one_personal_number_and_it_is_in_the_footer(self):
        par = self.tee.hole(1)['par']
        for h in range(1, 7):
            self._play(h, par, par + 1)      # blue wins segment 1
        paul = self._state(player_id=self.pid['Paul'])
        sam  = self._state(player_id=self.pid['Sam'])

        # The ONLY slot that differs between two phones in the same group.
        self.assertNotEqual(paul['footer']['money'], sam['footer']['money'])
        for slot in ('header', 'number', 'sides', 'state', 'pips'):
            self.assertEqual(paul[slot], sam[slot])

    # -- header ----------------------------------------------------------

    def test_the_header_names_the_segment_and_its_holes(self):
        self.assertEqual(self._state()['header']['segment'],
                         'SEGMENT 1 · HOLES 1-6')
        self.assertEqual(self._state()['header']['game'], 'SIXES')

    def test_high_low_says_so_and_counts_points(self):
        fs2 = make_foursome(
            self.round,
            [('A', 0), ('B', 0), ('C', 0), ('D', 0)],
            tee=self.tee, group_number=2,
        )
        pid = {m.player.name: m.player_id
               for m in fs2.memberships.select_related('player')}
        setup_sixes(fs2, _teams(pid['A'], pid['B'], pid['C'], pid['D']),
                    handicap_mode='gross', scoring_format='high_low')
        s = sixes_activity_state(fs2)
        self.assertEqual(s['header']['game'], 'SIXES · HIGH-LOW')
        self.assertIn(s['number']['text'], ('ALL SQ',))


class PairingPushTests(TestCase):
    """One push per pairing landing, and the copy for extra holes is
    method-neutral — half the time nothing was drawn."""

    def test_a_drawn_segment_names_its_holes_and_pairing(self):
        seg = {'start_hole': 7, 'end_hole': 12, 'is_extra': False,
               'team1': {'players_short': ['Paul', 'Sam']},
               'team2': {'players_short': ['Dave', 'Lee']}}
        push = pairing_push(seg, [{'is_extra': False}, seg])
        self.assertEqual(push['title'], 'New partners — holes 7-12')
        self.assertEqual(push['body'], 'Pairing 2: Paul & Sam v. Dave & Lee')

    def test_extra_holes_copy_never_says_drawn(self):
        seg = {'start_hole': 5, 'end_hole': 6, 'is_extra': True,
               'team1': {'players_short': ['Paul', 'Sam']},
               'team2': {'players_short': ['Dave', 'Lee']}}
        push = pairing_push(seg)
        self.assertEqual(push['title'], 'New partners — extra holes')
        self.assertEqual(push['body'], 'Extra holes 5-6: Paul & Sam v. Dave & Lee')
        self.assertNotIn('drawn', push['body'].lower())
        self.assertNotIn('drawn', push['title'].lower())

    def test_extra_holes_are_not_a_fourth_segment(self):
        segs = [{'is_extra': False}, {'is_extra': True}, {'is_extra': False}]
        self.assertEqual(segment_ordinal(segs, segs[0]), 1)
        self.assertEqual(segment_ordinal(segs, segs[2]), 2)


class PipTests(TestCase):
    """Three bars carry the whole round, so every combination has to be right —
    not just the one a happy-path round happens to produce."""

    def _pips(self, segs):
        from services.live_activity import _pips
        return _pips(segs)

    def test_a_fresh_round_is_one_live_and_two_unplayed(self):
        segs = [{'status': 'pending'}] * 3
        self.assertEqual(self._pips(segs), ['live', 'unplayed', 'unplayed'])

    def test_the_live_pip_advances_as_segments_finish(self):
        segs = [
            {'status': 'complete', 'winner': 'Team 1'},
            {'status': 'pending'},
            {'status': 'pending'},
        ]
        self.assertEqual(self._pips(segs), [BLUE, 'live', 'unplayed'])

    def test_each_side_and_a_halve_get_their_own_mark(self):
        segs = [
            {'status': 'complete', 'winner': 'Team 1'},
            {'status': 'complete', 'winner': 'Team 2'},
            {'status': 'complete', 'winner': 'Halved'},
        ]
        self.assertEqual(self._pips(segs), [BLUE, ORANGE, 'halved'])

    def test_a_voided_segment_is_neither_side(self):
        """A withdrawal voids a segment — it scores nothing, so it cannot wear
        a winner's colour."""
        segs = [
            {'status': 'complete', 'is_void': True, 'winner': 'Halved'},
            {'status': 'pending'},
            {'status': 'pending'},
        ]
        self.assertEqual(self._pips(segs)[0], 'void')

    def test_an_extra_is_marked_apart_rather_than_counted(self):
        """Three bars still count the three matches; the extra rides in the
        tail. It used to borrow the live pip and take no bar at all."""
        segs = [
            {'status': 'complete', 'winner': 'Team 1'},
            {'status': 'pending', 'is_extra': True},
            {'status': 'pending'},
            {'status': 'pending'},
        ]
        pips = self._pips(segs)
        self.assertEqual(pips[:3], [BLUE, 'live', 'unplayed'])
        self.assertEqual(pips[3], 'extra-live')

    def test_the_strip_does_not_read_as_finished_while_an_extra_is_played(self):
        """The reported bug. An extra is usually made by the LAST match
        closing out, so all three are complete and there is no live pip to
        borrow — the strip showed a finished round while a match was live."""
        segs = [
            {'status': 'complete', 'winner': 'Team 1'},
            {'status': 'complete', 'winner': 'Team 2'},
            {'status': 'complete', 'winner': 'Team 1'},
            {'status': 'pending', 'is_extra': True},
        ]
        pips = self._pips(segs)
        self.assertEqual(pips, [BLUE, ORANGE, BLUE, 'extra-live'])
        self.assertIn('extra-live', pips,
                      'something on the strip has to still be live')

    def test_a_halved_segment_is_finished_and_wears_its_mark(self):
        """A match that goes the distance all square is `halved`, not
        `complete`. Reading only `complete` drew a finished match as the LIVE
        one — round 390's segment 3, on the card for the rest of the day."""
        segs = [
            {'status': 'complete', 'winner': 'Team 1'},
            {'status': 'complete', 'winner': 'Team 1'},
            {'status': 'halved',   'winner': 'Halved'},
        ]
        self.assertEqual(self._pips(segs), [BLUE, BLUE, 'halved'])

    def test_a_halved_third_match_does_not_hold_the_card(self):
        """The reported freeze, at the level it happened: the live segment.
        Segment 3 halves on the 15th, an extra takes 16-18, and the board has
        to move onto it."""
        from services.live_activity import _live_segment
        segs = [
            {'status': 'complete', 'winner': 'Team 1'},
            {'status': 'complete', 'winner': 'Team 1'},
            {'status': 'halved',   'winner': 'Halved', 'start_hole': 10,
             'end_hole': 15},
            {'status': 'pending', 'is_extra': True, 'start_hole': 16,
             'end_hole': 18},
        ]
        live = _live_segment(segs)
        self.assertTrue(live.get('is_extra'),
                        'the extra is what is being played, not the halved match')
        self.assertEqual(live['start_hole'], 16)

    def test_a_finished_extra_stays_marked_as_one(self):
        segs = [
            {'status': 'complete', 'winner': 'Team 1'},
            {'status': 'complete', 'winner': 'Team 2'},
            {'status': 'complete', 'winner': 'Team 1'},
            {'status': 'complete', 'winner': 'Team 1', 'is_extra': True},
        ]
        self.assertEqual(self._pips(segs)[3], 'extra')

    def test_a_round_can_play_two_extras(self):
        """An extra that closes out early spawns another."""
        segs = [
            {'status': 'complete', 'winner': 'Team 1'},
            {'status': 'complete', 'winner': 'Team 2'},
            {'status': 'complete', 'winner': 'Team 1'},
            {'status': 'complete', 'winner': 'Team 2', 'is_extra': True},
            {'status': 'pending', 'is_extra': True},
        ]
        self.assertEqual(self._pips(segs)[3:], ['extra', 'extra-live'])


class ContractTests(TestCase):
    """The Python state and the Swift `ContentState` are one contract in two
    languages, and nothing else checks that they still agree.

    An APNs `content-state` payload decodes straight into the Swift struct, so a
    key renamed on this side does not fail a build — it fails on a lock screen,
    on a course, silently. These tests read the Swift source and compare.
    """

    SWIFT = 'mobile/ios/SixesActivity/SixesActivity.swift'

    def setUp(self):
        import os
        from django.conf import settings
        path = os.path.join(settings.BASE_DIR, self.SWIFT)
        with open(path) as fh:
            self.swift = fh.read()

        self.tee   = make_tee()
        self.round = make_round(self.tee.course)
        self.fs = make_foursome(
            self.round,
            [('Paul', 0), ('Dave', 0), ('Sam', 0), ('Lee', 0)],
            tee=self.tee,
        )
        pid = {m.player.name: m.player_id
               for m in self.fs.memberships.select_related('player')}
        self.paul = pid['Paul']
        setup_sixes(
            self.fs,
            _teams(pid['Paul'], pid['Dave'], pid['Sam'], pid['Lee']),
            handicap_mode='gross',
        )

    def test_every_top_level_slot_exists_in_the_swift_struct(self):
        state = sixes_activity_state(self.fs, player_id=self.paul)
        for key in state:
            self.assertTrue(
                f'let {key}:' in self.swift or f'var {key}:' in self.swift,
                f'`{key}` has no field in ContentState')

    def test_the_dispatched_payload_is_the_one_that_must_decode(self):
        """The builders are not what goes over the wire — the registry's state
        is, and it adds `kind`.  Testing the builder alone would miss anything
        the dispatcher puts on top."""
        from services.live_activity_registry import activity_state
        from django.contrib.auth import get_user_model
        submit_hole(self.fs, 1, [(self.paul, 4)])
        user = get_user_model().objects.create_user(
            username='reader', account=self.round.account)
        user.is_account_admin = True
        user.save(update_fields=['is_account_admin'])
        self.round.active_games = ['sixes']
        self.round.save(update_fields=['active_games'])

        state = activity_state(self.round, user)
        self.assertEqual(state['kind'], 'sixes')
        for key in state:
            self.assertTrue(
                f'let {key}:' in self.swift or f'var {key}:' in self.swift,
                f'`{key}` has no field in ContentState')

    def test_the_nested_keys_the_swift_decodes_are_all_emitted(self):
        state = sixes_activity_state(self.fs, player_id=self.paul, thru=3)
        self.assertEqual(set(state['header']), {'game', 'segment'})
        self.assertEqual(set(state['number']), {'text', 'colour'})
        self.assertEqual(set(state['state']),  {'word', 'to_play'})
        self.assertEqual(set(state['footer']), {'context', 'money'})
        for side in state['sides']:
            self.assertEqual(set(side), {'names', 'colour', 'leading'})

    def test_to_play_is_snake_case_because_swift_maps_it(self):
        """Swift renames exactly one key. If this side stops sending
        `to_play`, the CodingKeys mapping silently yields nothing."""
        self.assertIn('case toPlay = "to_play"', self.swift)
        self.assertIn('to_play', sixes_activity_state(self.fs)['state'])

    def test_final_is_always_present_so_the_optional_decodes(self):
        ordinary = sixes_activity_state(self.fs, player_id=self.paul)
        self.assertIn('final', ordinary)
        self.assertIsNone(ordinary['final'])

    def test_the_final_state_fills_the_three_fields_swift_draws(self):
        final = sixes_final_state(self.fs, player_id=self.paul)
        self.assertEqual(set(final['final']), {'amount', 'detail', 'collect'})
        self.assertEqual(final['header']['segment'], 'ROUND COMPLETE')

    def test_the_colours_the_server_names_are_the_ones_swift_switches_on(self):
        """`Sixes.side` and `Sixes.pip` switch on these literals; a colour name
        the Swift does not know falls through to a default and the side loses
        its identity."""
        for name in ('blue', 'orange'):
            self.assertIn(f'case "{name}":', self.swift)
        for name in ('halved', 'void', 'live'):
            self.assertIn(f'case "{name}":', self.swift)


class FinalStateTests(TestCase):

    def setUp(self):
        self.tee   = make_tee()
        self.round = make_round(self.tee.course)
        self.fs = make_foursome(
            self.round,
            [('Paul', 0), ('Dave', 0), ('Sam', 0), ('Lee', 0)],
            tee=self.tee,
        )
        self.pid = {m.player.name: m.player_id
                    for m in self.fs.memberships.select_related('player')}
        setup_sixes(
            self.fs,
            _teams(self.pid['Paul'], self.pid['Dave'],
                   self.pid['Sam'],  self.pid['Lee']),
            handicap_mode='gross',
        )

    def _win_segment(self, holes):
        for h in holes:
            par = self.tee.hole(h)['par']
            submit_hole(self.fs, h, [
                (self.pid['Paul'], par), (self.pid['Dave'], par),
                (self.pid['Sam'], par + 1), (self.pid['Lee'], par + 1),
            ])
            calculate_sixes(self.fs)

    def test_it_says_what_you_won_and_who_to_see(self):
        self._win_segment(range(1, 7))       # blue takes segment 1
        winner = sixes_final_state(self.fs, player_id=self.pid['Paul'])
        loser  = sixes_final_state(self.fs, player_id=self.pid['Sam'])

        self.assertTrue(winner['final']['amount'].startswith('+'))
        self.assertTrue(winner['final']['collect'].startswith('Collect from'))
        self.assertTrue(loser['final']['amount'].startswith('-'))
        self.assertTrue(loser['final']['collect'].startswith('Pay'))

    def test_the_detail_names_the_segments_a_side_took(self):
        self._win_segment(range(1, 7))
        final = sixes_final_state(self.fs, player_id=self.pid['Paul'])
        self.assertIn('Blue won 1', final['final']['detail'])

    def test_all_square_says_there_is_nothing_to_settle(self):
        final = sixes_final_state(self.fs, player_id=self.pid['Paul'])
        self.assertEqual(final['final']['collect'],
                         'All square — nothing to settle')


class ShippingGateTests(TestCase):
    """**The three-sided gate, checked once for the whole set.**

    A card exists in three places and all three have to agree: a builder in
    `BUILDERS`, a layout in the widget's `known` set, and `hasLiveActivity` in
    the Dart catalog. `UNSHIPPED_KINDS` is what holds the line between them —
    a kind sits in it from the moment its builder lands until the build
    carrying its Swift layout goes out.

    The failure it prevents is one-directional and silent: a kind the server
    will send but an installed build cannot draw renders `UnsupportedView` on
    somebody's lock screen, on a course, with no error anywhere. The reverse —
    a layout shipped ahead of the gate coming off — costs nothing and is the
    order every card in this set has been built in.

    These tests were written per card, once each, and said nothing about the
    cards nobody had thought to add a test for. This closes it over the set.
    """

    SWIFT = 'mobile/ios/SixesActivity/SixesActivityLiveActivity.swift'

    def _known(self):
        import os, re
        from django.conf import settings
        with open(os.path.join(settings.BASE_DIR, self.SWIFT)) as fh:
            swift = fh.read()
        body = re.search(r'static let known: Set<String> = \[(.*?)\]',
                         swift, re.S).group(1)
        return set(re.findall(r'"([a-z_]+)"', body))

    def test_no_ungated_kind_is_missing_a_layout(self):
        """The one direction that fails on a lock screen rather than in CI."""
        from services.live_activity_registry import (BUILDERS, card_kind,
                                                     UNSHIPPED_KINDS)
        known = self._known()
        for game in BUILDERS:
            # The BUILDERS key is the GAME — `sequoya_threes`, `low_net_round`
            # — and the widget knows cards. Two games can share one card, so
            # the gate and the layout are both keyed on what gets drawn.
            kind = card_kind(game)
            if kind in UNSHIPPED_KINDS:
                continue
            self.assertIn(
                kind, known,
                f'`{game}` sends card `{kind}`, which is off the gate with no '
                f'layout — every phone without one draws UnsupportedView')

    def test_every_layout_has_something_to_draw(self):
        """A `known` entry with no builder is a layout for a card the server
        can never send. Harmless, but it is how a set drifts: the string stops
        meaning *this ships* and starts meaning *somebody meant to*."""
        from services.live_activity_registry import BUILDERS, card_kind
        # `following` is built per USER, not per game, so no BUILDERS entry
        # exists for it by design (services/live_activity_following.py).
        buildable = {card_kind(g) for g in BUILDERS} | {'following'}
        for kind in self._known():
            self.assertIn(kind, buildable,
                          f'`{kind}` has a layout and no builder')

    def test_a_gated_kind_already_has_its_layout(self):
        """Because that is the order: the Swift lands first, and the gate comes
        off in the commit that bumps the build carrying it.

        **The invariant, not the census.** This asserted that the gate was
        non-empty, which was true of the week it was written and false the
        moment the seven came off — a test that has to be edited to let a
        release happen is a test measuring the calendar. What must always hold
        is the other direction: nothing sits in the gate that the widget could
        not draw if it were let out, which is trivially true of an empty gate
        and the real check on a full one.
        """
        from services.live_activity_registry import UNSHIPPED_KINDS
        self.assertEqual(UNSHIPPED_KINDS - self._known(), set(),
                         'a kind is gated with no layout waiting behind it')


class WidgetLayoutTests(TestCase):
    """The half of the contract the JSON schema cannot check.

    A payload can decode perfectly and still draw nothing: a key the Swift
    struct has no `CodingKeys` entry for, a pip name with no `case` in the
    colour table. Both fail silently and both look like a server bug from the
    course.
    """

    BASE = 'mobile/ios/SixesActivity'

    def _swift(self, name):
        import os
        from django.conf import settings
        with open(os.path.join(settings.BASE_DIR, self.BASE, name)) as fh:
            return fh.read()

    def test_every_points_row_key_reaches_the_swift_row(self):
        """`is_reader` is the one that had to be added, and it is the one that
        matters: without it the reader's row is marked by nothing, because
        `colour` was reassigned to the leader."""
        contract = self._swift('SixesActivity.swift')
        keys = {'label', 'text', 'colour', 'note', 'award', 'award_best',
                'is_reader'}
        for key in keys:
            camel = ''.join(w if i == 0 else w.title()
                            for i, w in enumerate(key.split('_')))
            self.assertTrue(
                f'case {camel} = "{key}"' in contract
                or f'var {camel}:' in contract
                or f'let {camel}:' in contract,
                f'Points sends `{key}` and the Swift Row cannot decode it')

    def test_the_two_row_marks_are_separate_fields_in_swift_too(self):
        """Conflating them on either side of the wire is the same bug."""
        contract = self._swift('SixesActivity.swift')
        # Optional, not defaulted — a default does not make a key optional
        # to Swift's decoder, which is what took every card down in 2.9.0.
        self.assertIn('var isReader: Bool? = nil', contract)

    def test_every_cup_cell_the_server_emits_has_a_rendering(self):
        """Four cells, and one of them is drawn by a branch rather than the
        colour table: a HALVED point is both colours split down the middle,
        not the white a halved segment wears elsewhere. Here the half is a
        point each rather than a point nobody took."""
        palette = self._swift('SixesActivity.swift')
        widget = self._swift('SixesActivityLiveActivity.swift')
        for cell in ('out', 'blue', 'orange'):
            self.assertIn(f'case "{cell}":', palette,
                          f'cup cell `{cell}` has no colour')
        self.assertIn('if cell == "halved"', widget)


class FinalStateShapeTests(TestCase):
    """**The closing frame, checked across the set.**

    Two of these shipped broken and nothing caught it. `Final` in Swift is
    `{amount, detail, collect}` with none of them optional, and Banker and
    Sequoya were both sending `headline` — which does not fail loudly. APNs
    accepts the push, the phone cannot decode the content-state, and it drops
    the WHOLE thing: the board freezes on its last live frame and the card the
    round was building toward never appears.

    Every per-card test that existed asserted the contents of its own final.
    None asserted the shape, because the shape is the contract with the other
    language and no card owns it.
    """

    def _finals(self):
        """Every builder that emits a `final` block, by module."""
        import importlib, inspect, pkgutil, re, os
        from django.conf import settings
        out = []
        d = os.path.join(settings.BASE_DIR, 'services')
        for name in sorted(os.listdir(d)):
            if not name.startswith('live_activity') or not name.endswith('.py'):
                continue
            src = open(os.path.join(d, name)).read()
            for m in re.finditer(r"'final'\s*:\s*\{", src):
                # The literal keys of that dict, up to its close.
                tail = src[m.end():m.end() + 600]
                out.append((name, set(re.findall(r"'([a-z_]+)'\s*:", tail[:tail.find('},')]))))
        return out

    def test_every_final_block_uses_the_keys_swift_decodes(self):
        """`amount`, never `headline`. The failure is silent on the phone, so
        it has to be loud here."""
        for module, keys in self._finals():
            self.assertIn('amount', keys,
                          f'{module} sends a final with no `amount` — the '
                          f'phone drops the whole content-state')
            self.assertFalse(keys - {'amount', 'detail', 'collect'},
                             f'{module} sends a final key Swift has no field '
                             f'for: {keys - {"amount", "detail", "collect"}}')

    def test_the_swift_final_struct_is_still_those_three(self):
        """If this changes, the test above is checking the wrong contract."""
        import os
        from django.conf import settings
        swift = open(os.path.join(
            settings.BASE_DIR,
            'mobile/ios/SixesActivity/SixesActivity.swift')).read()
        body = swift.split('struct Final: Codable, Hashable {')[1]
        body = body[:body.index('}')]
        import re
        self.assertEqual(set(re.findall(r'let (\w+):', body)),
                         {'amount', 'detail', 'collect'})

    def test_every_card_signs_off_with_something(self):
        """A kind whose final is `{}` never sends an end push at all —
        `push_round` skips an empty state — so the activity lingers until iOS
        times it out rather than settling under a result.

        **Every card in the set now has one.** This began as a list of the
        three that did not (Rabbit, Nassau, Survivor) and is now an assertion
        that the list is empty, which is the only version of it that keeps
        working: a card added tomorrow with a `{}` final fails here instead of
        being quietly appended to an exceptions set.
        """
        from services.live_activity_registry import BUILDERS
        import inspect
        blank = set()
        for kind, fn in BUILDERS.items():
            src = inspect.getsource(fn)
            if 'if final:' in src and 'return {}' in src:
                blank.add(kind)
        self.assertEqual(blank, set(),
                         f'{blank} would leave an activity on a lock screen '
                         f'with no closing frame and no end push')


class ContentStateDecodabilityTests(TestCase):
    """**A field that can be absent must be Optional, not defaulted.**

    Swift's synthesized `init(from:)` ignores a property's default value: a
    non-optional `var closed: Bool = false` is a REQUIRED key, and a payload
    without it throws `keyNotFound`. On a Live Activity that is invisible —
    APNs accepts the push, the phone cannot decode the content-state, and iOS
    drops it. No card, no error, nothing in any log.

    `closed` shipped that way and took down EVERY card on the build, for every
    game, because it sits on ContentState itself. Five more fields had the same
    shape. The only thing that caught it was decoding a real production payload
    with the real struct, by hand, after the round.

    This is the cheap version of that check: the defect has one spelling in the
    source, so look for the spelling.
    """

    SWIFT = 'mobile/ios/SixesActivity/SixesActivity.swift'

    def _source(self):
        import os
        from django.conf import settings
        with open(os.path.join(settings.BASE_DIR, self.SWIFT)) as fh:
            return fh.read()

    def test_no_property_is_non_optional_with_a_default(self):
        import re
        bad = re.findall(r'^\s*var\s+(\w+):\s*([A-Za-z<>\[\], ]+?)\s*=\s*\S',
                         self._source(), re.M)
        offenders = [f'{name}: {typ}' for name, typ in bad
                     if not typ.strip().endswith('?')]
        self.assertEqual(
            offenders, [],
            'a default does NOT make a key optional to Swift\'s decoder — '
            'these are required keys, and a payload without one is dropped '
            'silently by iOS: ' + ', '.join(offenders))

    def test_the_required_keys_are_the_ones_every_builder_sends(self):
        """The other half: what the struct demands, the server must supply.

        `let` with no default is required by construction, which is correct for
        the five slots every card has — but it means adding one is a breaking
        change to every builder at once.
        """
        import re
        src = self._source()
        # ContentState runs to the attributes struct that follows it. The
        # first cut of this stopped at `\n        }`, which is the end of the
        # first NESTED struct — it parsed 982 characters and found nothing.
        body = src[src.index('public struct ContentState'):
                   src.index('var roundId: Int')]
        # Its own slots sit at exactly eight spaces; nested struct members are
        # deeper, so the indent does the filtering.
        names = {m for m in re.findall(r'^        let (\w+):[^\n]*$', body, re.M)
                 if not re.search(rf'let {m}:[^\n]*\?', body)}
        self.assertEqual(
            names, {'header', 'number', 'sides', 'state', 'pips', 'footer'},
            'the required slots changed — every builder in BUILDERS has to '
            'send the new one, and a card that misses it goes dark with no '
            'error anywhere')
