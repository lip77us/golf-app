"""The Wolf Hammer lock screen."""
from services.live_activity_wolf_hammer import (wolf_hammer_activity_state,
                                                wolf_hammer_final_state)

from .test_wolf_hammer import NO_RAMBO, _Base


class WolfHammerCardTests(_Base):
    junk = NO_RAMBO

    def _state(self, thru, who='Paul'):
        return wolf_hammer_activity_state(
            self.fs, player_id=self.pid[who], thru=thru)

    def _hole_one(self):
        self.call(1, 'blind')
        self.play(1, (-1, 1, 1, 1))          # Paul +24, the others -8 each

    def test_it_draws_as_the_match_card(self):
        from services.live_activity_registry import (UNSHIPPED_KINDS,
                                                     card_kind)
        self.assertEqual(card_kind('wolf_hammer'), 'match')
        self.assertNotIn('match', UNSHIPPED_KINDS)

    def test_the_headline_is_the_readers_tab_in_his_colour(self):
        self._hole_one()
        s = self._state(1)
        self.assertEqual(s['number'], {'text': '+$24', 'colour': 'blue'})
        self.assertEqual(s['header']['game'], 'WOLF HAMMER')
        o = self._state(1, who='Larry')
        self.assertEqual(o['number'], {'text': '−$8', 'colour': 'orange'})

    def test_the_state_slot_is_the_place_and_how_far_round(self):
        self._hole_one()
        self.assertEqual(self._state(1)['state'],
                         {'word': '1ST', 'to_play': 'THRU 1'})
        self.assertEqual(self._state(1, who='Larry')['state']['word'], 'T2')

    def test_the_line_names_the_next_wolf_and_the_leader(self):
        self._hole_one()
        line = self._state(1, who='Larry')['sides'][0]['names']
        self.assertIn('Larry is Wolf on 2', line)
        self.assertIn('Paul leads +$24', line)
        self.assertIn('$1 a dot', line)

    def test_the_footer_says_what_the_last_hole_paid_in_dots(self):
        self._hole_one()
        self.assertIn('LAST HOLE', self._state(1)['footer']['context'])

    def test_the_final_names_who_to_see(self):
        self._hole_one()
        f = wolf_hammer_final_state(self.fs, player_id=self.pid['Paul'])
        self.assertTrue(f['closed'])
        self.assertTrue(f['footer']['context'].startswith('Collect from'))
        f = wolf_hammer_final_state(self.fs, player_id=self.pid['Larry'])
        self.assertTrue(f['footer']['context'].startswith('Pay Paul'))
