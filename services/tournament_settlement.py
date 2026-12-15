"""
services/tournament_settlement.py
---------------------------------
Every money decision in the individual-play spec lands here
(docs/design-review/handoff-individual-play/SPEC.md §9).

Seven pots over two days, entries taken at signup and prizes that only
resolved when the last card came in — and what a golfer wants is **one
number**: does he pay or does he collect. So the row is the answer and the
card is the proof; open it and every line that produced the number is there,
each entry a debit, each prize a credit, each naming the game that caused it.

Scope
~~~~~
**Tournament-scope games only** — the five the TD set. Foursome side bets
(skins, Nassau, spots, rabbit, survivor, sixes) are settled inside the
foursome and never appear in these totals. The reason is ownership: the TD did
not set them, does not know the stakes and is not collecting for them. Folding
them in would make him responsible for money he never handled, and would make
a golfer's net number depend on a bet three of his playing partners agreed to
on the first tee. ``services/settlement.py`` is the CASUAL, round-scoped
settlement and is untouched by this.

Two things make the arithmetic less obvious than it sounds
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
* **The carve-out.** Mini Singles day 2 takes its pot OUT OF the championship
  pool rather than charging an entry, so the championship shows $640 in and
  $640 out with $160 of that leaving for another game's table. It is modelled
  as an explicit transfer so both sides balance and the total still sums to
  zero.
* **Not everybody staked the same.** Six of sixteen are out of the day bet for
  two different reasons and neither pays into it, so they list six entries
  where the ten who can win it list seven.

The checks
~~~~~~~~~~
**By game** is the TD's check, not the golfer's: entries in, prizes out, and
the difference. A game that does not balance BLOCKS the whole settlement and
says WHICH ONE — the mistake is always in a payout table, and it is always
found faster by naming the game than by naming a dollar figure.

The day bet resolves last: it cannot settle until the championship does, so
Settle stays off until every round is closed.

And the footer is the one number that proves the screen: **collected minus
paid must be zero**. It is a closed system — the golfers fund it entirely — so
any other answer is an arithmetic bug, not a rounding preference.
"""
from collections import defaultdict

from core.models import RoundStatus
from services.payout import carve_out
from tournament.models import FoursomeMembership

# Rounding slack. Splits divide by three (a levelled group) and by two (a
# halved final), so a pot can land a cent out honestly. Anything wider than
# this is a payout table that does not add up.
CENT_SLACK = 0.05


def _real_player_ids(round_obj) -> list:
    return list(
        FoursomeMembership.objects
        .filter(foursome__round=round_obj, player__is_phantom=False)
        .values_list('player_id', flat=True)
    )


def _field(tournament) -> dict:
    """``{player_id: name}`` for every real golfer in the tournament."""
    rows = (FoursomeMembership.objects
            .filter(foursome__round__tournament=tournament,
                    player__is_phantom=False)
            .values_list('player_id', 'player__name')
            .distinct())
    return {pid: name for pid, name in rows}


class _Pot:
    """
    One tournament-scope pot: what went in, what came out, and whether it
    balances.

    ``transfer_in`` funds a pot from another game's pool rather than from
    entries (Mini Singles day 2); ``transfer_out`` is the matching debit on the
    pool it came from (the championship).
    """

    def __init__(self, key, label, round_number=None):
        self.key          = key
        self.label        = label
        self.round_number = round_number
        self.entries      = []       # {'player_id', 'amount'}
        self.prizes       = []       # {'player_id', 'amount', 'detail'}
        self.transfer_in  = 0.0
        self.transfer_out = 0.0

    def enter(self, player_ids, amount):
        if amount <= 0:
            return
        for pid in player_ids:
            self.entries.append({'player_id': pid, 'amount': round(amount, 2)})

    def pay(self, player_id, amount, detail=''):
        if not amount or player_id is None:
            return
        self.prizes.append({'player_id': player_id,
                            'amount': round(float(amount), 2),
                            'detail': detail})

    @property
    def entries_in(self):
        return round(sum(e['amount'] for e in self.entries) + self.transfer_in, 2)

    @property
    def prizes_out(self):
        return round(sum(p['amount'] for p in self.prizes) + self.transfer_out, 2)

    @property
    def difference(self):
        return round(self.entries_in - self.prizes_out, 2)

    @property
    def balanced(self):
        return abs(self.difference) <= CENT_SLACK

    def as_dict(self):
        return {
            'key'         : self.key,
            'label'       : self.label,
            'round_number': self.round_number,
            'entries_in'  : self.entries_in,
            'prizes_out'  : self.prizes_out,
            'difference'  : self.difference,
            'balanced'    : self.balanced,
            'transfer_in' : self.transfer_in,
            'transfer_out': self.transfer_out,
        }


# ---------------------------------------------------------------------------
# The pots
# ---------------------------------------------------------------------------

def _championship_pot(tournament, field_ids):
    """The 36-hole pot, with the Mini Singles carve-out leaving from the top."""
    method = tournament.scoring_method or 'stroke'
    if method == 'tilt':
        config = getattr(tournament, 'tilt_championship_config', None)
        from services.tilt_championship import (
            tilt_championship_standings as standings_fn)
        label = 'Tilt'
    elif method == 'stableford':
        config = getattr(tournament, 'stableford_championship_config', None)
        from services.stableford_championship import (
            stableford_championship_standings as standings_fn)
        label = 'Stableford Championship'
    else:
        config = getattr(tournament, 'low_net_championship_config', None)
        from services.low_net_championship import (
            low_net_championship_standings as standings_fn)
        label = 'Championship'
    if config is None:
        return None, 0.0

    pot = _Pot('championship', label)
    fee = float(config.entry_fee)
    pot.enter(field_ids, fee)

    pool = round(fee * len(field_ids), 2)
    carved, _remaining = carve_out(pool, tournament.mini_singles_carve_pct)
    if carved and getattr(tournament, 'mini_singles_config', None) is not None:
        # Leaves for another game's table rather than being paid to a golfer.
        pot.transfer_out = carved

    for row in standings_fn(tournament):
        pot.pay(row['player_id'], row.get('payout'),
                detail=f"{_ordinal(row['rank'])} — {label}")
    return pot, carved


def _ordinal(n):
    return f"{n}{ {1: 'st', 2: 'nd', 3: 'rd'}.get(n, 'th') }".replace(' ', '')


#: How each of the one-pool group games is read into a pot, keyed by the slug
#: in :data:`services.group_field.ONE_POOL_GAMES` — `(config attribute, the
#: summary key holding the ranked rows, label)`. A label of None means take it
#: from the summary's own `name`, which Better Ball has because the TD names it.
#:
#: **Driven off that list rather than written out as a branch each**, because
#: writing them out is how this broke: Irish Rumble, 40 Balls and the ball game
#: had blocks and **Hot Seat and Better Ball did not**, so their entry fees were
#: collected and their pots never reached a receipt. Hot Seat was reported by a
#: TD who had already worked his own money out by hand. The docstring above even
#: named Better Ball while not handling it.
#:
#: `TestEveryOnePoolGameSettles` asserts this table covers `ONE_POOL_GAMES`
#: exactly, so a sixth game cannot be added to the family without either a spec
#: here or a failing test.
_ONE_POOL_SPECS = {
    'irish_rumble': ('irish_rumble_config', 'overall', 'Irish Rumble'),
    'better_ball' : ('better_ball_config',  'overall', None),
    'hot_spot'    : ('hot_spot_config',     'overall', 'Hot Seat'),
    'forty_balls' : ('forty_balls_config',  'results', '40 Balls'),
}


def _one_pool_summary(slug, round_obj):
    """That game's summary. Imported lazily, as the per-game blocks did."""
    if slug == 'irish_rumble':
        from services.irish_rumble import irish_rumble_summary
        return irish_rumble_summary(round_obj)
    if slug == 'better_ball':
        from services.better_ball import better_ball_summary
        return better_ball_summary(round_obj)
    if slug == 'hot_spot':
        from services.hot_spot import hot_spot_summary
        return hot_spot_summary(round_obj)
    if slug == 'forty_balls':
        from services.forty_balls import forty_balls_summary
        return forty_balls_summary(round_obj)
    raise KeyError(slug)


def _group_game_pots(tournament):
    """
    The group games — **re-drawn every round**, so each appears once per round,
    entered separately and won separately. A group that wins the ball on both
    days collects twice.

    A round carries at most ONE of the :data:`ONE_POOL_GAMES` family (Irish
    Rumble, Better Ball, Hot Seat, 40 Balls), so no two of those ever appear
    for the same round number. The ball game is NOT in that family and is
    handled separately below — a round may run it alongside a group game.

    They all pay a GROUP, and the place splits among its real golfers: the
    borrowed 4th is not a person and cannot be paid.
    """
    from services.group_field import ONE_POOL_GAMES
    from services.red_ball import red_ball_summary

    pots = []
    for round_obj in tournament.rounds.order_by('round_number'):
        players = _real_player_ids(round_obj)
        n = round_obj.round_number

        for slug in ONE_POOL_GAMES:
            attr, rows_key, label = _ONE_POOL_SPECS[slug]
            if getattr(round_obj, attr, None) is None:
                continue
            summary = _one_pool_summary(slug, round_obj)
            name = label or summary.get('name') or slug
            pot = _Pot(slug, f'{name} · R{n}', n)
            rows = summary.get(rows_key) or []
            # **The entrants are the golfers of the groups the BOARD reports**,
            # not every golfer in the round. 40 Balls may be played by four of
            # a sixty-player event's fifteen groups, and a group that is not
            # playing must not be charged.
            #
            # Behaviour-preserving for a full field, which is every other
            # round: the board lists every group, scored or not, DQ'd or not
            # — and a DQ'd group did enter, which is exactly why the entry is
            # read off the rows rather than off the ranking.
            entrants = []
            for row in rows:
                fs_id = row.get('foursome_id')
                if fs_id is None and row.get('group_number') is not None:
                    fs_id = _foursome_id_for_group(round_obj,
                                                   row['group_number'])
                entrants.extend(_group_member_ids(round_obj, fs_id))
            pot.enter(entrants, float(summary.get('entry_fee') or 0))
            for row in rows:
                share = row.get('per_person_payout') or 0
                if not share:
                    continue
                ways = (row.get('split_ways') or row.get('n_real_players') or 1)
                # 40 Balls ranks by group NUMBER and the rest carry the
                # foursome id outright; both reach the same group.
                fs_id = row.get('foursome_id')
                if fs_id is None and row.get('group_number') is not None:
                    fs_id = _foursome_id_for_group(round_obj,
                                                   row['group_number'])
                who = row.get('group') or f"Group {row.get('group_number')}"
                for m in _group_member_ids(round_obj, fs_id):
                    pot.pay(m, share,
                            detail=f'{_ordinal(row["rank"])} — {who} '
                                   f'({ways} ways)')
            pots.append(pot)

        if getattr(round_obj, 'pink_ball_config', None) is not None:
            summary = red_ball_summary(round_obj)
            name = summary.get('game_name') or 'Ball game'
            pot = _Pot('pink_ball', f'{name} · R{n}', n)
            pot.enter(players, float(summary.get('entry_fee') or 0))
            for row in summary.get('results', []):
                share = row.get('per_person_payout') or 0
                if not share:
                    continue
                ways = row.get('split_ways') or 1
                fs_id = _foursome_id_for_group(round_obj, row['group_number'])
                for m in _group_member_ids(round_obj, fs_id):
                    pot.pay(m, share,
                            detail=f"{_ordinal(row['rank'])} — Group "
                                   f"{row['group_number']} ({ways} ways)")
            pots.append(pot)
    return pots


def _skins_pool_pots(tournament):
    """
    The round-level skins pool — **the one pot in here that is not entered by
    the whole field.**

    Every other pot charges everybody who played: a group game ranks all the
    groups, the championship is the event. A skins pool is SPARSE — the TD
    ticks who is in, twenty of sixty at twenty dollars — so the entries are
    the participants and nobody else. That is the only thing that makes it
    different, and it is why it reads the roster rather than
    `_real_player_ids`.

    `MultiSkinsGame` is a `OneToOne` on the round, so this appears once per
    round and a two-day event running one each day collects and pays twice,
    exactly as the group games do.

    Only the pool this round HOSTS. A tournament round can also be LINKED
    into a casual pool hosted elsewhere (somebody pasted its watch link); that
    pool's money belongs to that round's organiser and has no business in this
    tournament's cash-out.

    A pool with no stake is skipped rather than drawn empty: a no-money game
    is a real state here (the setup screen has an explicit $0 opt-in) and a
    pot with nothing in and nothing out is a line that invites the question of
    where the money went.
    """
    from services.multi_skins import multi_skins_summary

    pots = []
    for round_obj in tournament.rounds.order_by('round_number'):
        if getattr(round_obj, 'multi_skins_game', None) is None:
            continue
        summary = multi_skins_summary(round_obj)
        players = summary.get('players') or []
        ante    = float((summary.get('money') or {}).get('bet_unit') or 0)
        if not players or ante <= 0:
            continue
        # **Nobody is charged until a skin has been won.** Every hole tying
        # is a real outcome of a pool with no carryover, and it awards
        # nothing — so collecting twenty antes against no prize would show
        # each golfer -$20 with no offsetting winner, which is not a pot and
        # would block Settle. Round skins applies the same rule per segment.
        if not any((row.get('skins_won') or 0) for row in players):
            continue
        n   = round_obj.round_number
        pot = _Pot('multi_skins', f'Multi-Group Skins · R{n}', n)
        pot.enter([row['player_id'] for row in players], ante)
        for row in players:
            won = row.get('skins_won') or 0
            pot.pay(row['player_id'], row.get('payout') or 0,
                    detail=('1 skin' if won == 1 else f'{won} skins'))
        pots.append(pot)
    return pots


def _foursome_id_for_group(round_obj, group_number):
    fs = round_obj.foursomes.filter(group_number=group_number).first()
    return fs.id if fs else None


def _group_member_ids(round_obj, foursome_id):
    if foursome_id is None:
        return []
    return list(
        FoursomeMembership.objects
        .filter(foursome_id=foursome_id, player__is_phantom=False)
        .values_list('player_id', flat=True)
    )


def _dream_round_pots(tournament, field_ids):
    """Gross and Net — **two games, not one with two columns.**

    A golfer may be in one, the other or both, so each has its own entry line
    and its own prize line, and each balances on its own. And there is no round
    suffix on either: the Dream Round is the one side game that spans the event,
    so `Dream Round · Gross` is the whole label.
    """
    config = getattr(tournament, 'dream_round_config', None)
    if config is None:
        return []

    from services.dream_round import dream_round_standings

    pots = []
    for pool in config.pools:
        fee = float(config.gross_entry_fee if pool == 'gross'
                    else config.net_entry_fee)
        pot = _Pot(f'dream_round_{pool}', f'Dream Round · {pool.title()}')
        pot.enter(field_ids, fee)

        # Read ONCE. The standings walk every round's cards for every golfer,
        # so calling it per paid place would rebuild the whole game per line.
        standings = dream_round_standings(tournament, pool)
        ways_by_rank = {}
        for row in standings:
            ways_by_rank[row['rank']] = ways_by_rank.get(row['rank'], 0) + 1

        for row in standings:
            if not row.get('payout'):
                continue
            # **The tie and the split are both named.** A golfer who expected
            # $60 for 2nd and got $30 needs the line to tell him why, and
            # `T2 (2 ways)` is the whole answer.
            place = f"T{row['rank']}" if row['tied'] else _ordinal(row['rank'])
            ways = ways_by_rank.get(row['rank'], 1)
            detail = (f"Dream Round {pool.title()}, {place}"
                      + (f' ({ways} ways)' if row['tied'] else ''))
            pot.pay(row['player_id'], row['payout'], detail=detail)
        pots.append(pot)
    return pots


def _mini_singles_pots(tournament, carved):
    """Day 1 — a side bet per group. Day 2 — funded by the carve-out."""
    config = getattr(tournament, 'mini_singles_config', None)
    if config is None:
        return []

    from services.mini_singles import _day1_round, _day2_round, day1_group_payouts
    from services.tournament_match_play import tournament_match_play_summary

    pots = []
    day1 = _day1_round(tournament)
    if day1 is not None:
        pot = _Pot('mini_singles_day1', 'Mini Singles · day 1',
                   day1.round_number)
        pot.enter(_real_player_ids(day1), float(config.day1_entry_fee))
        for fs in day1.foursomes.order_by('group_number'):
            for pid, amount in day1_group_payouts(tournament, fs).items():
                pot.pay(pid, amount,
                        detail=f'Mini Singles — {fs.display_name}')
        pots.append(pot)

    day2 = _day2_round(tournament)
    if day2 is not None and day1 is not None and day2.pk != day1.pk:
        pot = _Pot('mini_singles_day2', "Mini Singles · champions' foursome",
                   day2.round_number)
        # No entry: the pot IS the carve-out, which is why 4th has nothing to
        # refund.
        pot.transfer_in = carved
        reserved = day2.foursomes.filter(is_champions_foursome=True).first()
        if reserved is not None:
            summary = tournament_match_play_summary(reserved)
            if summary:
                from services.payout import payouts_by_place, split_tied_places
                places = payouts_by_place(config.day2_payouts)
                ranks = {}
                for i, row in enumerate(summary['money']['payouts'], start=1):
                    if row['player_id'] is None:
                        continue
                    ranks[row['player_id']] = (
                        i - 1 if row['split'] and i % 2 == 0 else i)
                per_rank = split_tied_places(places, list(ranks.values()))
                for pid, rank in ranks.items():
                    pot.pay(pid, per_rank.get(rank),
                            detail=f'{_ordinal(rank)} — Mini Singles')
        pots.append(pot)
    return pots


def _day_bet_pot(tournament):
    """
    Final round only. The ineligible do not pay in, so their entry is never
    collected rather than refunded — and the pot cannot settle until the
    championship does.
    """
    from games.models import DayBetConfig
    from services.day_bet import day_bet_standings

    config = (DayBetConfig.objects
              .filter(round__tournament=tournament)
              .select_related('round')
              .order_by('-round__round_number').first())
    if config is None:
        return None

    round_obj = config.round
    rows = day_bet_standings(round_obj)
    pot  = _Pot('day_bet', f'Day bet · R{round_obj.round_number}',
                round_obj.round_number)
    pot.enter([r['player_id'] for r in rows if r['eligible']],
              float(config.entry_fee))
    for row in rows:
        if row.get('payout'):
            pot.pay(row['player_id'], row['payout'],
                    detail=f"{_ordinal(row['rank'])} — day bet")
    return pot


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

def tournament_settlement(tournament) -> dict:
    """
    One net number per golfer, itemised, plus the TD's by-game check.

    Returns::

        {
          'golfers'    : [{player_id, name, entries[], prizes[], net}, …],
          'games'      : [{key, label, entries_in, prizes_out, balanced, …}],
          'balanced'   : bool,          # every pot balances
          'blocking'   : [str, …],      # why Settle is off, named
          'can_settle' : bool,
          'total_collected', 'total_paid', 'sum_zero',
          'excluded_note': str,
        }
    """
    field = _field(tournament)
    field_ids = list(field.keys())

    champ, carved = _championship_pot(tournament, field_ids)
    pots = [p for p in [champ] if p is not None]
    pots += _mini_singles_pots(tournament, carved)
    pots += _group_game_pots(tournament)
    pots += _skins_pool_pots(tournament)
    pots += _dream_round_pots(tournament, field_ids)
    day_bet = _day_bet_pot(tournament)
    if day_bet is not None:
        pots.append(day_bet)

    # ── Per golfer ────────────────────────────────────────────────────────
    entries_by_pid = defaultdict(list)
    prizes_by_pid  = defaultdict(list)
    for pot in pots:
        for e in pot.entries:
            entries_by_pid[e['player_id']].append(
                {'game': pot.label, 'amount': e['amount']})
        for p in pot.prizes:
            prizes_by_pid[p['player_id']].append(
                {'game': pot.label, 'amount': p['amount'],
                 'detail': p['detail']})

    golfers = []
    for pid, name in field.items():
        entries = entries_by_pid.get(pid, [])
        prizes  = prizes_by_pid.get(pid, [])
        paid_in = sum(e['amount'] for e in entries)
        won     = sum(p['amount'] for p in prizes)
        golfers.append({
            'player_id': pid,
            'name'     : name,
            'entries'  : entries,
            'prizes'   : prizes,
            'staked'   : round(paid_in, 2),
            'won'      : round(won, 2),
            'net'      : round(won - paid_in, 2),
        })

    # Collects first, sorted by amount — the man owed the most wants to see it
    # first. Pays follow, and his total is always exactly what he staked.
    golfers.sort(key=lambda g: (-g['net'], g['name']))

    # ── The checks ────────────────────────────────────────────────────────
    #
    # **Order matters, and the true cause goes first.** An event with a round
    # still open has prizes that have not been awarded, so every arithmetic
    # check below it reports a consequence of that and nothing else.
    blocking = []
    rounds = list(tournament.rounds.all())
    # RoundStatus.COMPLETE is 'complete'.  Comparing to the literal
    # 'completed' matched nothing, so this blocked forever and Settle
    # could never be pressed on a finished tournament.
    event_closed = bool(rounds) and all(r.status == RoundStatus.COMPLETE
                                        for r in rounds)
    if not event_closed:
        blocking.append(
            'Every round has to be closed before the tournament settles — the '
            'day bet cannot resolve until the championship does.'
        )

    total_collected = round(sum(g['net'] for g in golfers if g['net'] > 0), 2)
    total_paid      = round(-sum(g['net'] for g in golfers if g['net'] < 0), 2)
    sum_zero        = abs(total_collected - total_paid) <= CENT_SLACK

    # **The arithmetic is not finished until the rounds are.** Reported from
    # testing: a live event showed `Dream Round · Net does not balance — $20.00
    # underpaid. The mistake is in its payout table` over a payout table that
    # was correct, and the setup screen said so on the same data.
    #
    # Dream Round pays nobody until a card is WHOLE — eighteen hole numbers
    # covered — so mid-event its entries are in and its prizes are zero. That
    # is the game working, not a table to go and fix, and the sum-zero check
    # then reports the same $20 a second time as an arithmetic bug.
    #
    # So these two run once the event is closed, which is also the only state
    # in which their answer is final. A wrong table is still caught — at the
    # moment the money is actually about to move.
    if event_closed:
        for pot in pots:
            if not pot.balanced:
                direction = 'over' if pot.difference < 0 else 'under'
                blocking.append(
                    f"{pot.label} does not balance — "
                    f"${abs(pot.difference):,.2f} {direction}paid. The "
                    f"mistake is in its payout table."
                )
        if not sum_zero:
            blocking.append(
                f'Collected (${total_collected:,.2f}) and paid '
                f'(${total_paid:,.2f}) do not cancel. The golfers fund this '
                f'entirely, so any other answer is an arithmetic bug.'
            )

    return {
        'golfers'        : golfers,
        'games'          : [p.as_dict() for p in pots],
        'balanced'       : all(p.balanced for p in pots),
        # **The money is not final yet.** The screen reads this before it
        # calls a pot's shortfall a mistake: mid-event a pot that has not
        # awarded its prizes is unfinished, not wrong.
        'provisional'    : not event_closed,
        'blocking'       : blocking,
        'can_settle'     : not blocking,
        'total_collected': total_collected,
        'total_paid'     : total_paid,
        'sum_zero'       : sum_zero,
        'excluded_note'  : (
            'Foursome side bets settle in the group. Skins, Nassau and spots '
            'are not included in these totals — the foursome sorts those out '
            'itself.'
        ),
    }
