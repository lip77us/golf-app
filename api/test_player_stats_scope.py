"""api/test_player_stats_scope.py — whose rounds count in Your stats.

Paul, 7 Dec 2026: stats only counted rounds he started. They now count every
round he PLAYED, including ones in another account that carry his verified
phone; tournaments are an option; and money counts even from a round too short
to score.
"""
from decimal import Decimal
from unittest import mock

from accounts.models import Account
from api.test_home_stats import HomeStatsTests as _Base
from core.models import Course, Player
from scoring.tests._helpers import make_tee, submit_round
from services.skins import setup_skins, calculate_skins
from tournament.models import Foursome, FoursomeMembership, Round, Tournament


class _Scope(_Base):
    test_fewer_than_two_rounds_is_not_enough = None
    test_five_rounds = None
    test_money_hidden_without_a_stake = None

    def setUp(self):
        super().setUp()
        self.stats = '/api/stats/'
        self.user.phone = '+17075550123'
        self.user.save()

    def _friend_round(self, mine=3, theirs=5, holes=range(1, 19), bet='2.00'):
        """A round in somebody ELSE's account where a golfer carrying my phone
        number (formatted differently, as typed) was a player."""
        acct = Account.objects.create(name='Friend')
        host = Player.objects.create(account=acct, name='Host Host',
                                     handicap_index=Decimal('0.0'))
        guest = Player.objects.create(account=acct, name='Me Guest',
                                      handicap_index=Decimal('0.0'),
                                      phone='(707) 555-0123')
        course = Course.objects.create(account=acct, name='Tilden',
                                       golf_api_id=self.course.golf_api_id or 'api-1')
        tee = make_tee(course)
        rnd = Round.objects.create(account=acct, course=course, status='complete',
                                   active_games=['skins'], primary_game='skins',
                                   bet_unit=Decimal(bet))
        fs = Foursome.objects.create(round=rnd, group_number=1)
        for p in (guest, host):
            FoursomeMembership.objects.create(foursome=fs, player=p, tee=tee,
                                              course_handicap=0, playing_handicap=0)
        setup_skins(fs, handicap_mode='gross')
        submit_round(fs, {h: [(guest, mine), (host, theirs)] for h in holes})
        calculate_skins(fs)
        return rnd


class FriendsRoundsCountTests(_Scope):
    def test_a_round_in_a_friends_account_counts(self):
        self._round(4, 5)
        self._friend_round()
        d = self.c.get(self.stats).data
        self.assertEqual(d['count'], 2)

    def test_the_home_card_counts_it_too(self):
        self._round(4, 5)
        self._friend_round()
        d = self.c.get('/api/home/stats/').data
        self.assertEqual(d['count'], 2)

    def test_without_a_verified_phone_nothing_is_borrowed(self):
        self.user.phone = None
        self.user.save()
        self._round(4, 5)
        self._friend_round()
        self.assertEqual(self.c.get(self.stats).data['count'], 1)

    def test_a_different_number_does_not_match(self):
        self._round(4, 5)
        self._friend_round()
        self.user.phone = '+17075550999'
        self.user.save()
        self.assertEqual(self.c.get(self.stats).data['count'], 1)

    def test_his_money_there_is_his_own_row_not_mine(self):
        # He wins every hole in the friend's round: the money must follow the
        # Player row in THAT account, or it reads as the host's loss.
        self._friend_round(mine=3, theirs=5)
        m = self.c.get(self.stats).data['money']
        self.assertGreater(m['total'], 0)
        self.assertEqual(m['record'], {'won': 1, 'lost': 0})

    def test_the_same_course_in_two_accounts_is_one_course(self):
        self.course.golf_api_id = 'api-1'
        self.course.save()
        self._round(4, 5)
        self._friend_round()
        d = self.c.get(self.stats).data
        self.assertEqual(len(d['filters']['courses']), 1)
        self.assertEqual(len(d['courses']), 1)
        self.assertEqual(d['courses'][0]['rounds'], 2)
        cid = d['filters']['courses'][0]['id']
        self.assertEqual(self.c.get(self.stats + f'?course={cid}').data['count'], 2)


class ShortRoundMoneyTests(_Scope):
    def _short(self, bet, holes):
        rnd = Round.objects.create(account=self.account, course=self.course,
                                   status='complete', active_games=['skins'],
                                   primary_game='skins', bet_unit=Decimal(bet))
        fs = Foursome.objects.create(round=rnd, group_number=1)
        for p in (self.me, self.pal):
            FoursomeMembership.objects.create(foursome=fs, player=p, tee=self.tee,
                                              course_handicap=0, playing_handicap=0)
        setup_skins(fs, handicap_mode='gross')
        submit_round(fs, {h: [(self.me, 3), (self.pal, 5)] for h in holes})
        calculate_skins(fs)

    def test_a_match_that_ended_early_still_pays(self):
        # Six holes scored, not nine: no scoring stats, but the money is real.
        self._short('2.00', range(1, 7))
        d = self.c.get(self.stats).data
        self.assertEqual(d['count'], 1)
        self.assertGreater(d['money']['total'], 0)
        self.assertNotIn('scoring', d)

    def test_a_short_round_with_no_stake_says_nothing(self):
        self._short('0', range(1, 5))
        self.assertEqual(self.c.get(self.stats).data['count'], 0)


class TournamentOptionTests(_Scope):
    def _tournament_round(self):
        t = Tournament.objects.create(account=self.account, name='Member-Guest',
                                      scoring_method='stroke',
                                      start_date='2026-12-01',
                                      end_date='2026-12-01')
        rnd = Round.objects.create(account=self.account, course=self.course,
                                   tournament=t, status='complete',
                                   active_games=[])
        fs = Foursome.objects.create(round=rnd, group_number=1)
        for p in (self.me, self.pal):
            FoursomeMembership.objects.create(foursome=fs, player=p, tee=self.tee,
                                              course_handicap=0, playing_handicap=0)
        submit_round(fs, {h: [(self.me, 4), (self.pal, 5)] for h in range(1, 19)})
        return t

    def test_default_is_casual_only(self):
        self._round(4, 5)
        self._tournament_round()
        self.assertEqual(self.c.get(self.stats).data['count'], 1)

    def test_tournaments_alone_and_everything(self):
        self._round(4, 5)
        self._tournament_round()
        self.assertEqual(self.c.get(self.stats + '?include=tournament').data['count'], 1)
        self.assertEqual(self.c.get(self.stats + '?include=all').data['count'], 2)

    def test_an_unknown_value_means_casual(self):
        self._round(4, 5)
        self._tournament_round()
        self.assertEqual(self.c.get(self.stats + '?include=bogus').data['count'], 1)

    def test_tournament_money_is_added_once_per_event_when_final(self):
        t = self._tournament_round()
        fake = {'provisional': False, 'golfers': [
            {'player_id': self.me.id, 'staked': 20.0, 'won': 55.0, 'net': 35.0}]}
        with mock.patch('services.tournament_settlement.tournament_settlement',
                        return_value=fake):
            d = self.c.get(self.stats + '?include=tournament').data
        self.assertEqual(d['money']['tournaments'][0]['net'], 35.0)
        self.assertEqual(d['money']['total'], 35.0)
        self.assertEqual(d['money']['tournaments'][0]['name'], t.name)

    def test_provisional_tournament_money_is_not_counted(self):
        self._tournament_round()
        fake = {'provisional': True, 'golfers': [
            {'player_id': self.me.id, 'staked': 20.0, 'won': 55.0, 'net': 35.0}]}
        with mock.patch('services.tournament_settlement.tournament_settlement',
                        return_value=fake):
            d = self.c.get(self.stats + '?include=tournament').data
        self.assertNotIn('tournaments', d['money'])

    def test_casual_view_never_carries_tournament_money(self):
        self._round(4, 5)
        self._tournament_round()
        self.assertNotIn('tournaments', self.c.get(self.stats).data['money'])
