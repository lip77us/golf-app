"""The Six Point Scotch lock screen and its one push, the Umby."""
from services.live_activity_scotch_push import scotch_alerts
from services.live_activity_six_point_scotch import (scotch_activity_state,
                                                     scotch_final_state)

from .test_six_point_scotch import _Base


class ScotchCardTests(_Base):

    def _state(self, thru, who='Paul'):
        return scotch_activity_state(self.fs, player_id=self.pid[who],
                                     thru=thru)

    def test_it_draws_as_the_match_card(self):
        from services.live_activity_registry import (UNSHIPPED_KINDS,
                                                     card_kind)
        self.assertEqual(card_kind('six_point_scotch'), 'match')
        self.assertNotIn('match', UNSHIPPED_KINDS)

    def test_the_headline_is_the_difference_in_the_readers_colour(self):
        self.play(1, (-1, 0, 1, 1), closest='Paul')        # Umby: 12 - 0
        s = self._state(1)
        self.assertEqual(s['number'], {'text': '+12', 'colour': 'blue'})
        self.assertEqual(s['header']['game'], 'SIX POINT SCOTCH')
        o = self._state(1, who='Jim')
        self.assertEqual(o['number']['colour'], 'orange')

    def test_sides_are_named_by_initials_reader_first_unless_behind(self):
        self.play(1, (-1, 0, 1, 1), closest='Paul')
        names = [s['names'] for s in self._state(1)['sides']]
        self.assertEqual(names, ['PL/LS · 12', 'JM/RH · 0'])
        names = [s['names'] for s in self._state(1, who='Jim')['sides']]
        self.assertEqual(names, ['PL/LS · 12', 'JM/RH · 0'])   # leader first

    def test_the_state_slot_names_the_leader_and_holes_left(self):
        self.play(1, (-1, 0, 1, 1), closest='Paul')
        st = self._state(1)['state']
        self.assertEqual(st, {'word': 'PL/LS LEADS', 'to_play': '17 TO PLAY'})

    def test_level_reads_all_square(self):
        self.assertEqual(self._state(0)['number']['text'], 'AS')
        self.assertEqual(self._state(0)['state']['word'], 'ALL SQUARE')

    def test_the_footer_carries_the_stake_and_the_readers_money(self):
        self.play(1, (-1, 0, 1, 1), closest='Paul')
        f = self._state(1)['footer']
        self.assertEqual(f['context'], '$1 a point')
        self.assertEqual(f['money'], '+$12')
        self.assertEqual(self._state(1, who='Jim')['footer']['money'], '−$12')

    def test_no_stake_means_no_footer(self):
        self.game.stake = 0
        self.game.save()
        self.play(1, (-1, 0, 1, 1), closest='Paul')
        self.fs.round = type(self.round).objects.get(pk=self.round.pk)
        f = self._state(1)['footer']
        self.assertEqual((f['context'], f['money']), ('', ''))

    def test_the_final_names_who_to_see(self):
        for h in range(1, 19):
            self.play(h, (0, 0, 1, 1), closest='Paul')
        f = scotch_final_state(self.fs, player_id=self.pid['Paul'])
        self.assertTrue(f['closed'])
        self.assertTrue(f['number']['text'].startswith('+$'))
        self.assertIn('Collect from JM/RH', f['footer']['context'])
        f2 = scotch_final_state(self.fs, player_id=self.pid['Jim'])
        self.assertIn('Pay PL/LS', f2['footer']['context'])


class UmbyPushTests(_Base):

    def test_the_first_call_is_a_baseline_and_announces_nothing(self):
        self.play(1, (-1, 0, 1, 1), closest='Paul')            # already an Umby
        self.assertEqual(scotch_alerts(self.round), {})
        self.game.refresh_from_db()
        self.assertEqual(self.game.announced, [1])

    def test_a_new_umby_rings_all_four_once(self):
        self.play(1, (0, 0, 0, 0))
        scotch_alerts(self.round)                              # baseline
        self.play(2, (-1, 0, 1, 1), closest='Paul')
        alerts = scotch_alerts(self.round)
        self.assertEqual(set(alerts), set(self.pid.values()))
        paul = alerts[self.pid['Paul']]
        self.assertEqual(paul['title'], 'Umby on 2')
        self.assertTrue(paul['body'].startswith('You took all six: 12 points.'))
        jim = alerts[self.pid['Jim']]
        self.assertTrue(jim['body'].startswith('Paul & Larry took all six'))
        self.assertEqual(scotch_alerts(self.round), {})        # once

    def test_nothing_else_pushes(self):
        self.play(1, (0, 0, 0, 0))
        scotch_alerts(self.round)
        self.play(2, (-1, 0, 0, 1), closest='Jim')             # a big hole, no Umby
        self.assertEqual(scotch_alerts(self.round), {})

    def test_it_is_silent_when_umby_is_off(self):
        self.game.umby = False
        self.game.save()
        self.play(1, (0, 0, 0, 0))
        scotch_alerts(self.round)
        self.play(2, (-1, 0, 1, 1), closest='Paul')
        self.assertEqual(scotch_alerts(self.round), {})
