"""The Tilt lock screen: Stableford's personal card plus one line."""
from django.test import TestCase

from games.models import TiltGame

from ._helpers import make_foursome, make_round, make_tee, submit_hole


class TiltCardTests(TestCase):

    def setUp(self):
        self.tee = make_tee()
        self.round = make_round(self.tee.course, active_games=['tilt'])
        self.round.primary_game = 'tilt'
        self.round.save(update_fields=['primary_game'])
        self.fs = make_foursome(
            self.round, [('Tom Hayes', 0), ('Sam Reid', 0)], tee=self.tee)
        self.pid = {m.player.name: m.player_id
                    for m in self.fs.memberships.select_related('player')}
        TiltGame.objects.create(round=self.round, handicap_mode='gross',
                                entry_fee=20,
                                payouts=[{'place': 1, 'amount': 40}])

    def _play(self, hole, hayes, reid):
        submit_hole(self.fs, hole, [(self.pid['Tom Hayes'], hayes),
                                    (self.pid['Sam Reid'], reid)])

    def _state(self, thru, who='Tom Hayes'):
        from services.live_activity_tilt import tilt_activity_state
        return tilt_activity_state(self.round, self.fs,
                                   player_id=self.pid[who], thru=thru)

    def _final(self, who='Tom Hayes'):
        from services.live_activity_tilt import tilt_final_state
        return tilt_final_state(self.round, self.fs, player_id=self.pid[who])

    def test_it_draws_as_the_stableford_card_so_no_build_is_waited_for(self):
        from services.live_activity_registry import (UNSHIPPED_KINDS,
                                                     card_kind)
        self.assertEqual(card_kind('tilt'), 'stableford')
        self.assertNotIn('stableford', UNSHIPPED_KINDS)
        self.assertEqual(self._state(0).get('kind') or 'stableford',
                         'stableford')

    def test_on_tilt_the_line_names_the_multiplier_and_the_hole(self):
        self._play(1, 3, 4)            # Hayes birdies -> x2 for the 2nd
        s = self._state(1)
        self.assertEqual(s['header']['game'], 'TILT')
        line = s['sides'][0]
        self.assertEqual(line['names'], '×2 ON DOUBLE TILT FOR THE 2ND')
        self.assertEqual(line['colour'], 'mint')

    def test_triple_tilt_is_a_sentence_never_the_chip(self):
        self._play(1, 3, 4)
        self._play(2, 3, 4)            # second birdie in a row -> x3
        self.assertEqual(self._state(2)['sides'][0]['names'],
                         '×3 ON TRIPLE TILT FOR THE 3RD')

    def test_off_tilt_the_line_says_who_leads_with_points(self):
        self._play(1, 3, 4)
        self._play(2, 5, 3)            # Hayes off Tilt; Sam birdies -> x2
        line = self._state(2)['sides'][0]['names']
        # Hayes 4 + 0 = 4, Sam 2 + 4 = 6: Sam leads, and is on x2.
        self.assertEqual(line, 'Sam Reid leads with 6, on ×2')

    def test_a_leader_off_tilt_is_told_who_is_second(self):
        self._play(1, 3, 4)
        self._play(2, 4, 4)            # Hayes par: off Tilt, still ahead
        line = self._state(2)['sides'][0]['names']
        self.assertEqual(line, 'Sam Reid is 2nd with 4')

    def test_points_are_never_on_the_line(self):
        self._play(1, 3, 4)
        self._play(2, 5, 3)
        self.assertNotIn(' on 6', self._state(2)['sides'][0]['names'])

    def test_the_headline_is_the_total(self):
        self._play(1, 3, 4)
        self.assertEqual(self._state(1)['number']['text'], '4 PTS')

    def test_the_final_headline_is_the_money_and_the_footer_the_best_run(self):
        par = {x['number']: x['par'] for x in self.tee.holes}
        for h in range(1, 19):
            self._play(h, par[h] - 1 if h in (11, 12, 13) else par[h],
                       par[h] + 1)
        f = self._final()
        self.assertTrue(f['closed'])
        self.assertTrue(f['number']['text'].startswith('+$'))
        self.assertIn('BEST RUN +', f['footer']['context'])
        self.assertIn('ON 12–14', f['footer']['context'])

    def test_no_pot_keeps_the_points_as_the_headline(self):
        TiltGame.objects.filter(round=self.round).update(entry_fee=0,
                                                         payouts=[])
        self.round = type(self.round).objects.get(pk=self.round.pk)
        for h in range(1, 19):
            self._play(h, 4, 5)
        self.assertTrue(self._final()['number']['text'].endswith('PTS'))


class TiltTournamentCardTests(TestCase):
    def test_a_tilt_tournament_round_resolves_the_tilt_card(self):
        from datetime import date
        from tournament.models import Tournament
        from services.live_activity_registry import primary_game
        tee = make_tee()
        t = Tournament.objects.create(
            account=tee.course.account, name='T', start_date=date(2026, 6, 6),
            active_games=[], scoring_method='tilt')
        rnd = make_round(tee.course, active_games=[])
        rnd.tournament = t
        rnd.save(update_fields=['tournament'])
        self.assertEqual(primary_game(rnd), 'tilt')
