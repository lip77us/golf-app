"""
services/skins.py
-----------------
Skins calculator — played within a single foursome by 2–4 real players
(phantom players are excluded).

Scoring rules
~~~~~~~~~~~~~
* Each hole is worth 1 skin.  The player with the BEST score-to-compare
  on a hole wins it outright.
* If two or more players tie for the best score:
    - carryover=True  → the skin carries to the next hole, accumulating
                         until one player wins outright.
    - carryover=False → the skin is killed (voided for that hole).
* Skins still in the pot after hole 18 (tied carry with no winner) are
  voided — the settlement denominator simply reflects skins actually won.

Handicap modes
~~~~~~~~~~~~~~
* Net (with net_percent) and Gross reuse scoring.handicap.build_score_index
  directly — same behavior as Points 5-3-1 and Sixes.
* Strokes-Off-Low uses the same course-wide SI helper as Points 5-3-1:
  the lowest playing handicap in the foursome plays to 0 and every
  other player gets (own HCP − low HCP) strokes allocated by hole SI.

Junk skins
~~~~~~~~~~
When allow_junk=True the UI lets scorers record extra junk skins
(birdies, sandies, chip-ins, etc.) per player per hole as a count.
Junk skins are stored in SkinsPlayerHoleResult and included in the
pool split alongside the regular per-hole skins.

Settlement
~~~~~~~~~~
Pool = number_of_real_players × Round.bet_unit.
payout_i = (skins_i / total_skins_won) × pool
where skins_i = regular_skins_i + junk_skins_i.
Players with zero skins receive nothing; the pool is always fully
distributed (sum of payouts = pool when total_skins > 0).

Workflow
~~~~~~~~
1. setup_skins(foursome, ...)  — creates the SkinsGame row.  Safe to
   call repeatedly (deletes and re-creates).
2. calculate_skins(foursome)   — called after every score submission by
   api.views._recalculate_games.  Replaces all SkinsHoleResult rows.
3. skins_summary(foursome)     — returns the JSON shape consumed by the
   mobile UI and the leaderboard.
"""

from decimal import Decimal

from django.db import transaction

from core.models import HandicapMode, MatchStatus
from games.models import (SkinsGame, SkinsGreenieResult, SkinsHoleResult,
                          SkinsPlayerHoleResult)
# **Junk uses the same named types as Spots.** One vocabulary, one greenie
# carry, one reading of birdies off the card — see `services/spot_types.py`
# for why that is a shared module rather than a second copy.
from services.spot_types import (SHEET_TYPES, SPOT_META, catalogue_block,
                                 default_types,
                                 derived_from_scores, greenie_plan,
                                 in_play_block, normalise_types,
                                 par_si_by_hole, types_block)
from core.models import SpotType
from scoring.handicap import build_score_index, _strokes_on_hole
from scoring.models import HoleScore
from core.handicap_math import round_half_up
from services import skin_rules


# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------

@transaction.atomic
def setup_skins(
    foursome,
    handicap_mode: str  = HandicapMode.NET,
    net_percent:   int  = 100,
    carryover:     bool = True,
    allow_junk:    bool = False,
    junk_types          = None,
    junk_greenie_carry: bool = True,
    junk_birdie_basis:  str  = 'gross',
    junk_net_percent:   int  = 100,
    payout_style:   str = 'pool',
    per_point_mode: str = 'first',
    per_point_rate      = 0,
    pool_ante           = None,
    loss_cap            = None,
    participant_player_ids = None,
    skin_minimum:   str = skin_rules.MIN_NONE,
    birdie_steal:  bool = False,
) -> 'SkinsGame':
    """
    Create (or replace) the Skins game for a foursome.

    Deleting the old SkinsGame cascades to all SkinsHoleResult and
    SkinsPlayerHoleResult rows, so the game starts fresh each time.
    net_percent is clamped to [0, 200].

    payout_style 'pool' keeps the classic ante-pool economics; 'per_point'
    settles total skins through services.wager at per_point_mode/rate.
    """
    SkinsGame.objects.filter(foursome=foursome).delete()
    net_percent = max(0, min(200, int(net_percent)))

    # Junk belongs to the game that owns the CARD.  It is tapped in during
    # score entry, so it is only available while Skins is the round's primary
    # game; a side Skins uses Spots for per-hole extras, which is why the
    # catalog un-excluded Spots from Skins ("a side Skins has junk off → no
    # overlap").  `skins_setup_screen` already hides the control -- this is
    # what makes it a RULE rather than a convention one client happens to
    # follow, and it lives in the service so every caller is covered.
    #
    # A null `primary_game` is LEFT ALONE: tournament and legacy rounds store
    # none, there is no server-side equivalent of the client's
    # `primaryGameOf` fallback, and guessing would switch junk off for rounds
    # that legitimately have it.
    primary = getattr(foursome.round, 'primary_game', None)
    if primary and primary != 'skins':
        allow_junk = False
        junk_types = []

    game = SkinsGame.objects.create(
        skin_minimum   = skin_rules.normalise_minimum(skin_minimum),
        birdie_steal   = bool(birdie_steal),
        foursome       = foursome,
        handicap_mode  = handicap_mode,
        net_percent    = net_percent,
        carryover      = carryover,
        allow_junk     = allow_junk,
        # Omitted means the defaults, the way Spots reads it. An EMPTY list
        # with junk ON is refused by the view, because junk that counts
        # nothing is a switch that does nothing.
        junk_types     = _junk_types_or_refuse(allow_junk, junk_types),
        junk_greenie_carry = bool(junk_greenie_carry),
        junk_birdie_basis  = (junk_birdie_basis
                              if junk_birdie_basis in ('gross', 'net_so')
                              else 'gross'),
        junk_net_percent   = max(50, min(130, int(junk_net_percent or 100))),
        payout_style   = payout_style if payout_style in ('pool', 'per_point') else 'pool',
        per_point_mode = per_point_mode if per_point_mode in ('average', 'all', 'first') else 'first',
        per_point_rate = Decimal(str(per_point_rate or 0)),
        pool_ante      = (Decimal(str(pool_ante))
                          if pool_ante not in (None, '') else None),
        loss_cap       = (Decimal(str(loss_cap)) if loss_cap not in (None, '') else None),
        participant_player_ids = list(participant_player_ids or []),
        status         = MatchStatus.PENDING,
    )
    return game


# ---------------------------------------------------------------------------
# Strokes-Off support (course-wide SI threshold — mirrors points_531.py)
# ---------------------------------------------------------------------------

def _build_so_score_index(foursome, net_percent: int = 100) -> dict:
    """
    Return a gross-based score index with Strokes-Off adjustments baked in.

    The lowest playing handicap in the foursome plays to 0.  Every other
    player has SO = own_phcp − low.  Each of those players receives one
    stroke on every hole whose stroke_index ≤ SO.  If SO > 18 the
    remaining strokes wrap (full laps × all holes + partial lap by SI).
    """
    score_index = build_score_index(foursome, handicap_mode=HandicapMode.GROSS)

    memberships = list(
        foursome.memberships
        .select_related('player', 'tee')
        .filter(player__is_phantom=False)
    )
    if not memberships:
        return score_index

    phcps = [m.playing_handicap for m in memberships
             if m.playing_handicap is not None]
    low = min(phcps) if phcps else 0

    for m in memberships:
        if m.tee_id is None:
            continue
        so = round_half_up(max(0, (m.playing_handicap or 0) - low) * net_percent / 100)
        if so <= 0:
            continue

        per_player = score_index.get(m.player_id)
        if not per_player:
            continue

        full_laps = so // 18
        remainder = so % 18

        for hole_num, score in list(per_player.items()):
            si = m.tee.hole(hole_num).get('stroke_index', 18)
            strokes = full_laps + (1 if si <= remainder else 0)
            if strokes:
                per_player[hole_num] = score - strokes

    return score_index


# ---------------------------------------------------------------------------
# Mid-round withdrawal — segment plan
# ---------------------------------------------------------------------------

def _skins_withdrawal_plan(real_members, foursome) -> dict:
    """
    Derive the segment structure a mid-round withdrawal imposes on Skins.

    Returns::

        {
          'killed_holes' : set[int],   # abandoned holes — score for nobody
          'segments'     : [           # ordered, each a constant-roster run
              {'holes': [int, ...], 'roster': [player_id, ...]},
          ],
          'eligible'     : set[int],   # holes that belong to some segment
          'has_wd'       : bool,
          'withdrawals'  : [{'player_id', 'after_hole', 'killed_next_hole'}],
        }

    A real member is *active* on hole h iff they have not withdrawn before it —
    read along the group's PLAY ORDER by `services/withdrawal.py`, which is the
    one place that rule lives. (It used to compare hole numbers here, which is
    the same integer only when the round starts on the 1st.)  A hole
    is *eligible* (contested) when it is not killed and ≥ 2 players are active
    — fewer than two players is "game over", so those holes evaporate.
    Segments are maximal runs of consecutive eligible holes that share the same
    active roster; both a killed hole and a roster change start a new segment
    (so a pot can never carry across a withdrawal).

    With no withdrawals this yields exactly one segment over holes 1..18 with
    the full roster — i.e. the historical single-pool behaviour, unchanged.

    NOTE — per-skin payout styles (pay-the-winner / pay-those-above-you), if
    added to Skins later, don't use these fractional segment pots: they settle
    each segment as an independent closed game (void the killed hole, then a
    fresh calculation for the survivor segment). This helper still gives them
    the right hole→segment partition; only the money math differs.
    """
    from services.withdrawal import (
        active_pids, killed_holes, play_plan,
    )
    order, positions = play_plan(foursome)
    wd = {
        m.player_id: m.withdrew_after_hole
        for m in real_members
        if m.withdrew_after_hole is not None
    }
    killed = killed_holes(real_members, order, positions)

    segments: list = []
    eligible: set = set()
    cur = None  # current run: {'holes': [...], 'roster': [...]}
    # **The group's own play order, not 1..18.** A run of holes is consecutive
    # in the order they were PLAYED: 18 and 1 are adjacent off a shotgun and
    # are not adjacent numbers, so walking the numbers split a segment the
    # group never stopped in and joined two it did.
    for h in order:
        roster = active_pids(real_members, h, positions)
        if h in killed or len(roster) < 2:
            cur = None  # boundary — close the current run, carry dies
            continue
        eligible.add(h)
        if cur is not None and cur['roster'] == roster:
            cur['holes'].append(h)
        else:
            cur = {'holes': [h], 'roster': roster}
            segments.append(cur)

    return {
        'killed_holes': killed,
        'segments'    : segments,
        'eligible'    : eligible,
        'has_wd'      : bool(wd),
        'withdrawals' : [
            {'player_id'      : m.player_id,
             'after_hole'     : m.withdrew_after_hole,
             'killed_next_hole': m.withdrew_killed_next_hole}
            for m in real_members
            if m.withdrew_after_hole is not None
        ],
    }


# ---------------------------------------------------------------------------
# Calculator
# ---------------------------------------------------------------------------

def _gross_and_pars(foursome, player_ids):
    """({pid: {hole: gross}}, {pid: {hole: par}}) for the validation rules.

    `build_score_index` returns only the adjusted score, so the two new rules
    need gross and par fetched alongside rather than derived from it: a net
    score cannot tell you whether the gross was a par, which is the whole
    point of the gross-par minimum.

    Par is read from EACH GOLFER'S OWN TEE.  Every other game here takes one
    layout for the foursome, which is right when the question is about the
    hole; this question is about the golfer, and on a mixed-tee card the pars
    can differ (see services/skin_rules).
    """
    gross: dict = {}
    for hs in HoleScore.objects.filter(
            foursome=foursome, player_id__in=player_ids).only(
            'player_id', 'hole_number', 'gross_score'):
        if hs.gross_score is not None:
            gross.setdefault(hs.player_id, {})[hs.hole_number] = hs.gross_score

    pars: dict = {}
    for m in foursome.memberships.select_related('tee').all():
        if m.player_id not in player_ids or m.tee_id is None:
            continue
        pars[m.player_id] = {
            h['number']: h.get('par')
            for h in (m.tee.holes or []) if h.get('number')
        }
    return gross, pars


@transaction.atomic
def calculate_skins(foursome) -> list:
    """
    Re-compute SkinsHoleResult rows for the foursome's game.

    * Reads all HoleScore rows through the appropriate score index
      (net / gross / strokes-off).
    * For each hole where *every* real player has a score:
        - One clear winner → award the accumulated pot.
        - Tie + carryover  → skin carries, pot grows.
        - Tie + no carryover → skin is killed, pot resets.
    * Bulk-replaces existing SkinsHoleResult rows atomically.
    * Updates the game's status field.

    Returns the list of newly-saved SkinsHoleResult instances.
    """
    try:
        game = foursome.skins_game
    except SkinsGame.DoesNotExist:
        return []

    real_members = list(
        foursome.memberships
        .select_related('player')
        .filter(player__is_phantom=False)
    )
    # Subset side game: restrict Skins to the chosen players (empty = all).
    # Filtering `real_members` here flows through the pool, per-hole winner,
    # carryover, junk, and withdrawal segments (docs/parallel-games.md).
    _subset = set(game.participant_player_ids or [])
    if _subset:
        real_members = [m for m in real_members if m.player_id in _subset]
    real_ids = [m.player_id for m in real_members]

    if not real_ids:
        game.status = MatchStatus.PENDING
        game.save(update_fields=['status'])
        SkinsHoleResult.objects.filter(game=game).delete()
        return []

    # Build the appropriate score index.
    if game.handicap_mode == HandicapMode.STROKES_OFF:
        score_index = _build_so_score_index(foursome, net_percent=game.net_percent)
    else:
        score_index = build_score_index(
            foursome,
            handicap_mode = game.handicap_mode,
            net_percent   = game.net_percent,
        )

    # Gross + par for the validation rules.  Cheap and unconditional: the
    # rules are read per hole below and a branch here would only move the
    # question somewhere it is harder to see.
    gross_index, par_index = _gross_and_pars(foursome, real_ids)

    # Wipe prior hole results — re-created from scratch each call.
    SkinsHoleResult.objects.filter(game=game).delete()

    # Mid-round withdrawals partition the round into constant-roster segments
    # (one segment over all 18 holes when nobody withdrew). The carry pot is
    # scoped to a segment — it never crosses a withdrawal or a killed hole.
    plan          = _skins_withdrawal_plan(real_members, foursome)
    total_eligible = len(plan['eligible'])
    rows          = []
    scored        = 0   # eligible holes where the active roster all scored

    for seg in plan['segments']:
        roster = seg['roster']
        pot    = 0   # skins accumulated in this segment's carry run
        for hole_num in seg['holes']:
            # Every *active* player on this hole must have a score for it to
            # be counted (withdrawn players are simply not expected).
            scores_by_id: dict = {}
            missing = False
            for pid in roster:
                s = score_index.get(pid, {}).get(hole_num)
                if s is None:
                    missing = True
                    break
                scores_by_id[pid] = s
            if missing:
                continue  # at least one active player missing — skip

            scored += 1
            pot    += 1  # this hole adds 1 to the pot

            # One decider for both engines (services/skin_rules).  With
            # both rules off this is the plain min() it has always been; an
            # EMPTY answer means nobody validated, which falls through to the
            # same carry / kill branches a tie does -- the skin simply was
            # not won.
            leaders = skin_rules.decide(
                scores_by_id,
                {pid: gross_index.get(pid, {}).get(hole_num) for pid in roster},
                {pid: par_index.get(pid, {}).get(hole_num) for pid in roster},
                minimum      = game.skin_minimum,
                birdie_steal = game.birdie_steal,
            )

            if len(leaders) == 1:
                # Outright winner — collects the whole pot.
                rows.append(SkinsHoleResult(
                    game        = game,
                    hole_number = hole_num,
                    winner_id   = leaders[0],
                    skins_value = pot,
                    is_carry    = False,
                ))
                pot = 0  # reset after a win

            elif game.carryover:
                # Tied hole with carryover — skin carries within this segment.
                rows.append(SkinsHoleResult(
                    game        = game,
                    hole_number = hole_num,
                    winner      = None,
                    skins_value = pot,   # current pot being carried
                    is_carry    = True,
                ))
                # pot keeps accumulating; do NOT reset

            else:
                # Tied hole without carryover — skin is killed.
                rows.append(SkinsHoleResult(
                    game        = game,
                    hole_number = hole_num,
                    winner      = None,
                    skins_value = 1,     # the 1 skin that died
                    is_carry    = False,
                ))
                pot = 0  # reset; next hole starts a fresh 1-skin pot

    if rows:
        SkinsHoleResult.objects.bulk_create(rows)

    # Status: pending / in_progress / complete. "Complete" means every
    # *eligible* (contested) hole has been scored — killed and game-over
    # holes are never expected, so a withdrawn round still completes.
    if total_eligible > 0 and scored >= total_eligible:
        game.status = MatchStatus.COMPLETE
    elif scored == 0 and not plan['has_wd']:
        game.status = MatchStatus.PENDING
    elif scored == 0 and total_eligible == 0:
        # All remaining holes evaporated (e.g. only one player left) — the
        # contested portion is settled, so the game is done.
        game.status = MatchStatus.COMPLETE if plan['has_wd'] else MatchStatus.PENDING
    elif scored == 0:
        game.status = MatchStatus.PENDING
    else:
        game.status = MatchStatus.IN_PROGRESS
    game.save(update_fields=['status'])

    return rows


# ---------------------------------------------------------------------------
# Summary (for the game screen and leaderboard)
# ---------------------------------------------------------------------------

def _junk_types_or_refuse(allow_junk, junk_types) -> list:
    """What goes in `junk_types`, with the one case that is an error.

    Omitted means the defaults, the way Spots reads it. **Junk ON with an
    EMPTY list is refused**: a switch that counts nothing is a switch that
    does nothing, and the handoff asks for at least one. Junk OFF keeps
    whatever was last picked, so turning it back on does not lose the
    group's agreement.
    """
    if junk_types is None:
        return default_types()
    picked = normalise_types(junk_types)
    if allow_junk and not picked:
        raise ValueError(
            'Pick at least one junk to count — junk that counts nothing '
            'pays nobody.')
    return picked


@transaction.atomic
def tally_skins_junk(foursome, hole_number: int, entries: list) -> SkinsGame:
    """Set which junk types each named golfer made on one hole.

    entries: ``[{'player_id': int, 'types': ['sandy', 'chippy']}, ...]``

    The list is the WHOLE truth for that golfer on that hole — what is absent
    is unticked, which makes the sheet's Done button a plain save rather than
    a diff.

    **Writing ticks clears that row's legacy `junk_count`.** A hole from
    before junk had names converts the moment anybody touches it, and the two
    can never be counted together. Only the untouched holes of an old round
    keep their history.
    """
    game = foursome.skins_game
    real_ids = {m.player_id for m in
                foursome.memberships.filter(player__is_phantom=False)}
    in_play = set(game.junk_types or [])
    allowed = {str(t) for t in SHEET_TYPES} & in_play
    for e in entries:
        pid = e.get('player_id')
        if pid not in real_ids:
            continue
        picked = {str(t) for t in (e.get('types') or [])} & allowed
        qs = SkinsPlayerHoleResult.objects.filter(
            game=game, player_id=pid, hole_number=hole_number)
        # The legacy row for this golfer and hole, if any, is now superseded.
        qs.filter(junk_type__isnull=True).delete()
        qs.filter(junk_type__in=allowed).exclude(
            junk_type__in=picked).delete()
        for t in picked:
            SkinsPlayerHoleResult.objects.get_or_create(
                game=game, player_id=pid, hole_number=hole_number,
                junk_type=t, defaults={'junk_count': 0})
    return game


@transaction.atomic
def pick_skins_greenie(foursome, hole_number: int, player_id=None) -> SkinsGame:
    """Who took the greenie on a par 3 — or that nobody did.

    `player_id=None` is **Nobody**, a real answer rather than a missing one:
    it is what rolls the carry. Clearing the hole back to undecided is
    `clear_skins_greenie`, and the two are different states.
    """
    game = foursome.skins_game
    if player_id is not None:
        real_ids = {m.player_id for m in
                    foursome.memberships.filter(player__is_phantom=False)}
        if player_id not in real_ids:
            raise ValueError('That golfer is not playing in this group.')
    SkinsGreenieResult.objects.update_or_create(
        game=game, hole_number=hole_number,
        defaults={'player_id': player_id})
    return game


@transaction.atomic
def clear_skins_greenie(foursome, hole_number: int) -> SkinsGame:
    """Un-answer a par 3 — undecided, which is not the same as Nobody."""
    game = foursome.skins_game
    SkinsGreenieResult.objects.filter(
        game=game, hole_number=hole_number).delete()
    return game


def _junk_earned(foursome, game, real_members):
    """``(greenie_block, {pid: {hole: [(type, worth)]}})`` for junk.

    The same three sources Spots merges — ticks, the greenie pick, birdies off
    the card — plus a fourth that only junk has: **legacy untyped counts**.

    Sixteen of those exist, in four completed rounds from before junk had
    names. They are read and never rewritten, and they come back with a
    `None` type so the board shows the count without inventing a label for
    it. `tally_skins_junk` clears a row's count when it writes ticks for the
    same golfer and hole, so the two can never be added together.
    """
    in_play = set(game.junk_types or [])
    par_si  = par_si_by_hole(real_members)
    earned: dict = {}

    def _add(pid, hole, spot_type, worth):
        earned.setdefault(pid, {}).setdefault(hole, []).append(
            (spot_type if spot_type is None else str(spot_type), worth))

    rows = list(SkinsPlayerHoleResult.objects
                .filter(game=game).select_related('player'))
    for r in rows:
        if r.junk_type:
            if r.junk_type in in_play:
                meta = SPOT_META.get(SpotType(r.junk_type))
                if meta:
                    _add(r.player_id, r.hole_number, r.junk_type,
                         meta['worth'])
        elif r.junk_count:
            # A round played before junk had names. Its money is history.
            _add(r.player_id, r.hole_number, None, r.junk_count)

    plan = greenie_plan(foursome, greenies=game.greenies.all(),
                        carry=game.junk_greenie_carry)
    if str(SpotType.GREENIE) in in_play:
        for hole, (pid, worth) in plan['awards'].items():
            _add(pid, hole, SpotType.GREENIE, worth)

    for pid, holes_map in derived_from_scores(
            foursome, types=game.junk_types,
            basis=game.junk_birdie_basis,
            net_percent=game.junk_net_percent, par_si=par_si).items():
        for hole, got in holes_map.items():
            for spot_type, worth in got:
                _add(pid, hole, spot_type, worth)

    short = {m.player_id: (m.player.short_name or m.player.name)
             for m in real_members}
    greenie_block = {
        'carry'    : plan['carry'],
        'needs_par': True,
        'holes'    : [dict(h, winner_short=short.get(h['winner_id']))
                      for h in plan['holes']],
        'next'     : plan['next'],
    }
    return greenie_block, earned


def _play_order_for_skins(foursome) -> list:
    from services.hole_plan import play_order
    return play_order(foursome.round, foursome) or list(range(1, 19))


def _whole_dollar_shares(payout: dict, target: float, last_skin: dict = None) -> dict:
    """Round each share to whole dollars so they still sum to `target`.

    Paul, 30 Oct 2026: *"rounding to nearest dollar is fine."* Rounding each
    share on its own is not — a $40 pool won in three skins pays $13.33 three
    times, and three $13s under a header promising $40 is the thing he has
    said matters most: **the numbers have to add up.**

    So: floor every share, then hand the dollars that are left to the largest
    fractional parts (largest remainder). Ties go to the bigger share, then to
    whoever won the LATER skin (Paul, 7 Dec 2026 — a $40 pool, 3/2/2 skins,
    gave the dollar to Larry over Wendell on player id alone, which is an
    accident of who was added to the roster first), then to the lower player
    id, so two identical rounds settle identically.

    `last_skin` maps a golfer to where in the round his last skin fell (higher
    is later); a golfer missing from it counts as earliest.

    **Only when the pot is a whole number of dollars**, because otherwise no
    set of whole dollars can sum to it — a $2.50 ante over three golfers is
    $7.50, and that keeps its cents.
    """
    if not payout or abs(target - round(target)) > 0.005:
        return payout
    target = int(round(target))
    floors = {pid: int(v // 1) for pid, v in payout.items()}
    left = target - sum(floors.values())
    if left <= 0:
        return {pid: float(v) for pid, v in floors.items()}
    order = sorted(
        payout,
        key=lambda pid: (-(payout[pid] % 1), -payout[pid],
                         -(last_skin or {}).get(pid, -1), pid),
    )
    for pid in order[:left]:
        floors[pid] += 1
    return {pid: float(v) for pid, v in floors.items()}

def skin_worth(payout_style: str, per_point_mode: str, rate: float,
               n_golfers: int) -> float:
    """What ONE skin is worth: everybody's stake, the winner's included.

    Five golfers at $5 is a $25 skin, of which the winner nets $20 — he
    knows the $5 is his entry (Paul, 30 Oct 2026). Against the AVERAGE each
    golfer puts in `rate / n`, so that skin is worth one rate.

    **A per-skin price is the game's own `per_point_rate`, never the round's
    `bet_unit`** — a $5 Skins pool beside a $10 Nassau read "$10 a skin"
    until that was separated.

    Zero under a pool, which has no per-skin price at all: one pot is
    divided among however many skins get won, so every new skin makes the
    others worth less. The board and the lock card say that out loud rather
    than quoting a figure that would move.
    """
    if payout_style != 'per_point':
        return 0.0
    return rate if per_point_mode == 'average' else rate * max(0, n_golfers)


def skins_summary(foursome) -> dict:
    """
    JSON-serialisable summary of a Skins game.

    Shape:
        {
            'status'    : 'pending' | 'in_progress' | 'complete',
            'handicap'  : {'mode': str, 'net_percent': int},
            'carryover' : bool,
            'allow_junk': bool,
            'skin_minimum': 'none' | 'net_par' | 'gross_par',
            'birdie_steal': bool,
            'skin_rules'  : str,   # '' when neither rule is on
            'players'   : [
                {
                    'player_id'  : int,
                    'name'       : str,
                    'short_name' : str,
                    'roster_index': int,  # place on the CARD, for colour
                    'skins_won'  : int,   # regular per-hole skins
                    'junk_skins' : int,   # junk skins (0 if allow_junk=False)
                    'total_skins': int,
                    'payout'     : float, # pool × (total / grand_total)
                },
                ...  sorted by total_skins desc
            ],
            'holes'     : [
                {
                    'hole'        : int,
                    'par'         : int | null,
                    'winner_id'   : int | null,
                    'winner_short': str | null,
                    'skins_value' : int,
                    'is_carry'    : bool,
                    'is_dead'     : bool,   # played, no winner, no carry
                    'scores'      : [
                        {'player_id': int, 'gross': int, 'strokes': int},
                        ...
                    ],
                    'junk'        : [
                        {'player_id': int, 'short_name': str, 'count': int},
                        ...
                    ],
                },
                ...
            ],
            'money'     : {
                'bet_unit'   : float,
                'pool'       : float,   # num_players × bet_unit
                'total_skins': int,     # grand total skins won (denom)
            },
        }
    """
    try:
        game = foursome.skins_game
    except SkinsGame.DoesNotExist:
        bet_unit = float(foursome.round.bet_unit)
        # Empty/pending state: mirror the mobile casual defaults so the
        # setup screen lands on the same starting picks every game uses
        # (Strokes-Off Low, full handicap percent, carryover on, no junk).
        return {
            'status'    : MatchStatus.PENDING,
            'handicap'  : {'mode': HandicapMode.STROKES_OFF, 'net_percent': 100},
            'carryover' : True,
            'allow_junk': False,
            'skin_minimum': skin_rules.MIN_NONE,
            'birdie_steal': False,
            'skin_rules'  : '',
            'skin_rules_note': '',
            'skin_rule_copy' : skin_rules.copy_block(),
            'players'   : [],
            'holes'     : [],
            'money'     : {'bet_unit': bet_unit, 'pool': 0.0, 'total_skins': 0},
            'skin_worth': 0.0,
            # The junk CATALOGUE belongs here too, not only on a configured
            # game.  Without it a first-time setup drew the junk switch with
            # NO TYPE ROWS: nothing to tick, while the screen's own gate
            # ("junk on with nothing ticked is a switch that counts nothing")
            # refused to save.  The TD could neither pick junk nor get past
            # the form -- reported from the setup screen, 28 Oct 2026.
            #
            # `junk_catalogue` is the whole vocabulary and is always the same,
            # so it is safe to send before any game exists.  The three
            # in-play lists stay empty, because nothing has been chosen yet.
            'junk_catalogue'   : catalogue_block(),
            'junk_in_play'     : [],
            'junk_sheet_types' : [],
            # An ABSENCE, not a hand-built state: the client defaults every
            # greenie field (carry -> true), so spelling one out here would
            # only be a second shape to drift from the real one.
            'junk_greenie'     : {},
            'junk_birdie_basis': 'gross',
        }

    real_members = list(
        foursome.memberships
        .select_related('player')
        .filter(player__is_phantom=False)
    )
    # Subset side game: restrict to the chosen players (empty = all) so the pool,
    # standings, and per-hole scores only span participants.
    _subset = set(game.participant_player_ids or [])
    if _subset:
        real_members = [m for m in real_members if m.player_id in _subset]
    # The game's own ante when it has one; see SkinsGame.pool_ante.
    bet_unit    = float(game.pool_ante if game.pool_ante is not None
                        else foursome.round.bet_unit)
    num_players = len(real_members)
    pool        = num_players * bet_unit

    # ---- Regular skins per player -------------------------------------------
    regular_skins: dict = {m.player_id: 0 for m in real_members}
    hole_results = list(
        SkinsHoleResult.objects
        .filter(game=game)
        .select_related('winner')
        .order_by('hole_number')
    )
    for hr in hole_results:
        if hr.winner_id and hr.winner_id in regular_skins:
            regular_skins[hr.winner_id] += hr.skins_value

    # ---- Junk skins per player (only when allow_junk=True) ------------------
    # **A junk is worth a skin** — one share of the same pot, which is why
    # these fold straight into `total_skins_by_pid` below rather than
    # settling on their own. A greenie worth 2 is 2 junk; an eagle is 2.
    junk_skins: dict        = {m.player_id: 0 for m in real_members}
    junk_by_hole_player: dict = {}   # (hole_number, player_id) → entry dict
    junk_greenie: dict      = {'carry': True, 'needs_par': True,
                               'holes': [], 'next': None}

    if game.allow_junk:
        junk_greenie, earned = _junk_earned(foursome, game, real_members)
        for pid, holes_map in earned.items():
            if pid not in junk_skins:
                continue
            for hole, got in holes_map.items():
                worth = sum(w for _t, w in got)
                junk_skins[pid] += worth
                short = next((m.player.short_name or m.player.name
                              for m in real_members if m.player_id == pid), '')
                junk_by_hole_player[(hole, pid)] = {
                    'player_id' : pid,
                    'short_name': short,
                    'count'     : worth,
                    # Named, so the board can say "Greenie on 7 ×2" rather
                    # than "2 junk". The worth travels WITH each type: a
                    # carried greenie's belongs to the hole, not to the type.
                    'types'     : types_block([(t, w) for t, w in got
                                               if t is not None]),
                }

    # ---- Totals and payouts -------------------------------------------------
    total_skins_by_pid = {
        pid: regular_skins[pid] + junk_skins[pid]
        for pid in regular_skins
    }
    grand_total = sum(total_skins_by_pid.values())

    # Segment-aware settlement. A withdrawal partitions the round into
    # constant-roster segments. Each player antes one bet_unit spread evenly
    # over the 18 holes (bet_unit/18 per hole), and a withdrawn player stops
    # contributing the moment they leave — so a segment's pot is funded only by
    # the players actually IN it:
    #     seg_pot = holes_in_segment × roster_size × bet_unit / 18
    # split *within* the segment proportional to skins won there (regular +
    # junk). A killed/abandoned hole and any holes after the group drops below
    # two players are in no segment, so those stakes evaporate. With no
    # withdrawal there's one 18-hole segment with the full roster, so this is
    # identical to the historical "pool × skins / total_skins" split.
    plan        = _skins_withdrawal_plan(real_members, foursome)
    hr_by_hole  = {hr.hole_number: hr for hr in hole_results}
    payout_by_pid: dict = {m.player_id: 0.0 for m in real_members}
    # What each player actually anted (pool mode) — one bet_unit spread over 18
    # holes, only for the holes they were in play. Drives the signed net below.
    contribution_by_pid: dict = {m.player_id: 0.0 for m in real_members}
    pool_at_risk = 0.0
    for seg in plan['segments']:
        seg_pot      = len(seg['holes']) * len(seg['roster']) * bet_unit / 18.0
        pool_at_risk += seg_pot
        per_player_ante = len(seg['holes']) * bet_unit / 18.0
        seg_skins: dict = {}
        seg_total = 0
        for hole_num in seg['holes']:
            hr = hr_by_hole.get(hole_num)
            if hr is not None and hr.winner_id:
                seg_skins[hr.winner_id] = seg_skins.get(hr.winner_id, 0) + hr.skins_value
                seg_total += hr.skins_value
            if game.allow_junk:
                for (hn, pid), entry in junk_by_hole_player.items():
                    if hn == hole_num:
                        seg_skins[pid] = seg_skins.get(pid, 0) + entry['count']
                        seg_total     += entry['count']
        # Only settle a segment once its pot is actually AWARDED (a skin has
        # been won).  Until then the pot is undecided and nobody is charged —
        # charging the ante while distributing nothing breaks zero-sum (each
        # player shows −ante with no offsetting winner).
        if seg_total > 0:
            for pid in seg['roster']:
                if pid in contribution_by_pid:
                    contribution_by_pid[pid] += per_player_ante
            for pid, sk in seg_skins.items():
                if pid in payout_by_pid:
                    payout_by_pid[pid] += seg_pot * sk / seg_total

    # ── Signed net per player (settlement-ready, zero-sum) ────────────────────
    # Pool: net = pot share − ante (WD-aware, preserves the classic economics).
    # Per-skin: settle total skins through the shared wager engine (pay the
    # leader / pay everyone above you / vs the field average), which is itself
    # zero-sum; 'payout' then mirrors the signed net (no ante pool).
    if game.payout_style == 'per_point':
        from services.wager import (settle as _wager_settle, WagerConfig,
                                    PER_POINT, VS_AVERAGE, PAY_ABOVE, PAY_WINNER)
        _MODE = {'average': VS_AVERAGE, 'all': PAY_ABOVE, 'first': PAY_WINNER}
        cfg = WagerConfig(
            funding    = PER_POINT,
            settlement = _MODE.get(game.per_point_mode, PAY_WINNER),
            rate       = Decimal(str(game.per_point_rate or 0)),
            cap        = (Decimal(str(game.loss_cap))
                          if game.loss_cap is not None else None),
        )
        net_by_pid = {pid: float(v)
                      for pid, v in _wager_settle(dict(total_skins_by_pid), cfg).items()}
        payout_by_pid = {pid: net_by_pid.get(pid, 0.0) for pid in payout_by_pid}
    else:
        # Whole dollars, and they still add up — see `_whole_dollar_shares`.
        # Done HERE rather than on the board, because the receipt and the
        # settlement read these same figures: a board rounding on its own
        # would disagree with the text somebody is handed.
        _pos = {h: i for i, h in enumerate(
            _play_order_for_skins(foursome) )}
        _last = {}
        for hr in hole_results:
            if hr.winner_id:
                _last[hr.winner_id] = max(_last.get(hr.winner_id, -1),
                                          _pos.get(hr.hole_number, hr.hole_number))
        payout_by_pid = _whole_dollar_shares(
            payout_by_pid, sum(contribution_by_pid.values()), _last)
        net_by_pid = {pid: round(payout_by_pid[pid] - contribution_by_pid[pid], 2)
                      for pid in payout_by_pid}

    # Net strokes actually in play for each foursome member — drives
    # the "(N)" label on the scorecard so observers can see whose
    # handicap is feeding which gross-to-net adjustment.
    mode    = game.handicap_mode
    npct    = game.net_percent or 100
    phcps   = [
        (m.playing_handicap or 0) for m in real_members
        if m.playing_handicap is not None
    ]
    low_phcp = min(phcps) if phcps else 0

    def _phcp_in_play(phcp: int) -> int:
        if mode == HandicapMode.GROSS:
            return 0
        if mode == HandicapMode.STROKES_OFF:
            return round_half_up(max(0, phcp - low_phcp) * npct / 100)
        return round_half_up(phcp * npct / 100)   # NET

    # **A stable place in the ROSTER, which is what a golfer's colour
    # follows.** `players_out` is sorted by skins for the ledger, so an
    # index into it moves the moment somebody wins one — and the board's
    # own comment says a golfer must not change colour then, because the
    # hole tiles would stop matching the ledger swatches. Membership order
    # is the order the golfers sit on the card everywhere else.
    players_out: list = []
    for i, m in enumerate(real_members):
        pid    = m.player_id
        ts     = total_skins_by_pid[pid]
        players_out.append({
            'roster_index': i,
            'player_id'   : pid,
            'name'        : m.player.name,
            'short_name'  : m.player.short_name,
            'skins_won'   : regular_skins[pid],
            'junk_skins'  : junk_skins[pid],
            'total_skins' : ts,
            'payout'      : round(payout_by_pid[pid], 2),
            # Signed, zero-sum net for the Settlement view (+received / −owed).
            'net'         : round(net_by_pid[pid], 2),
            'withdrew_after_hole': m.withdrew_after_hole,
            'phcp_in_play': _phcp_in_play(m.playing_handicap or 0),
            'course_handicap': m.course_handicap,
            'handicap_index' : str(m.player.handicap_index or ''),
        })
    players_out.sort(key=lambda x: (-x['total_skins'], x['name']))

    # ---- Per-hole gross + strokes index (for the scorecard grid) ────────────
    # Gross scores straight from HoleScore — these are what the scorecard
    # shows.  We pair them with the net/strokes-off index that the skins
    # calculator already uses to derive how many strokes each player
    # received on each hole.
    real_pids = [m.player_id for m in real_members]
    gross_index: dict = {}
    for r in (
        HoleScore.objects
        .filter(foursome=foursome, player_id__in=real_pids)
        .exclude(gross_score=None)
        .values('player_id', 'hole_number', 'gross_score')
    ):
        gross_index.setdefault(r['player_id'], {})[r['hole_number']] = r['gross_score']

    if game.handicap_mode == HandicapMode.STROKES_OFF:
        score_index = _build_so_score_index(foursome, net_percent=game.net_percent)
    else:
        score_index = build_score_index(
            foursome,
            handicap_mode = game.handicap_mode,
            net_percent   = game.net_percent,
        )

    # Par per hole from the first scoring member's tee — the foursome
    # plays one course so every member's tee shares the same par layout.
    par_by_hole: dict = {}
    sample_tee = next(
        (m.tee for m in real_members if m.tee_id is not None),
        None,
    )
    si_by_hole: dict = {}
    if sample_tee is not None:
        for h in range(1, 19):
            par_by_hole[h] = sample_tee.hole(h).get('par')
            si_by_hole[h]  = sample_tee.hole(h).get('stroke_index')

    # ---- Holes grid ---------------------------------------------------------
    # Holes the group abandoned at a withdrawal — voided for everyone, their
    # pot fraction evaporates. Surfaced so the UI can label them.
    killed_holes = plan['killed_holes']
    # Each player's in-play stroke count (net% / strokes-off number), allocated
    # by stroke index. Matches how skins actually issues strokes, but computed
    # PROSPECTIVELY so the scorecard shows a player's stroke holes up front
    # (dots on every stroke hole, not only the ones already played).
    phcp_by_pid = {
        m.player_id: _phcp_in_play(m.playing_handicap or 0)
        for m in real_members
    }
    # **CH and the index, beside the effective handicap.** Three different
    # numbers: the index is who a golfer is, the CH is what he plays off
    # today, and `phcp_in_play` is what THIS game gives him after its own
    # allowance. The board showed none of them, so a net figure could not be
    # checked against anything (Paul, 31 Oct 2026).
    ch_by_pid = {m.player_id: m.course_handicap for m in real_members}
    idx_by_pid = {m.player_id: str(m.player.handicap_index or '')
                  for m in real_members}
    from services.hole_plan import play_order as _play_order
    in_play = _play_order(foursome.round, foursome) or list(range(1, 19))
    holes_out: list = []
    for hole_num in in_play:
        hr        = hr_by_hole.get(hole_num)
        is_killed = hole_num in killed_holes
        si        = si_by_hole.get(hole_num) or 18

        scores = []
        for pid in real_pids:
            gross   = gross_index.get(pid, {}).get(hole_num)   # None until scored
            strokes = _strokes_on_hole(phcp_by_pid.get(pid, 0), si)
            scores.append({
                'player_id': pid,
                'gross'    : gross,
                'strokes'  : strokes,
            })

        junk_entries = [
            v for (hn, _pid), v in junk_by_hole_player.items()
            if hn == hole_num
        ]

        winner_id   = hr.winner_id if hr else None
        is_carry    = hr.is_carry if hr else False
        # "Dead" hole = a played hole with no winner that is not part of
        # an active carry — i.e. the skin was killed (no-carryover rule).
        # Carries already light up via the running-pot total, so we keep
        # the dead-flag tight to the skin-killed case.
        is_dead = (hr is not None and winner_id is None and not is_carry)

        holes_out.append({
            'hole'         : hole_num,
            'par'          : par_by_hole.get(hole_num),
            'stroke_index' : si_by_hole.get(hole_num),
            'winner_id'    : winner_id,
            'winner_short': hr.winner.short_name if hr and hr.winner else None,
            'skins_value' : hr.skins_value if hr else 0,
            'is_carry'    : is_carry,
            'is_dead'     : is_dead,
            'is_killed'   : is_killed,
            'scores'      : scores,
            'junk'        : junk_entries,
        })

    return {
        'status'    : game.status,
        'handicap'  : {
            'mode'       : game.handicap_mode,
            'net_percent': game.net_percent,
        },
        'carryover' : game.carryover,
        'allow_junk': game.allow_junk,
        # The validation rules in force, plus a ready phrase for a board that
        # wants to state them.  Empty string when neither is on, so a client
        # can test it instead of rendering "no minimum" at a group playing
        # plain skins.
        'skin_minimum': game.skin_minimum,
        'birdie_steal': game.birdie_steal,
        'skin_rules'  : skin_rules.rules_line(game.skin_minimum,
                                              game.birdie_steal),
        # The CONSEQUENCE, and the catalogue a setup screen draws options
        # from. Both here for the reason the chips already were: this rule
        # was spelled in five places on the client and they had drifted.
        'skin_rules_note': skin_rules.rules_note(game.skin_minimum,
                                                 game.birdie_steal),
        'skin_rule_copy' : skin_rules.copy_block(),
        # What the group agreed junk means, for the leaderboard's Junk in
        # play card and the hole's tick sheet. Empty when junk is off.
        # The WHOLE list, so the setup checklist can draw an unticked row
        # without the client keeping its own copy of the names — the same
        # reason the Spots summary carries one.
        'junk_catalogue'   : catalogue_block(),
        'junk_in_play'     : in_play_block(game.junk_types or [])
                             if game.allow_junk else [],
        'junk_sheet_types' : in_play_block(
                                [t for t in (game.junk_types or [])
                                 if t in {str(x) for x in SHEET_TYPES}])
                             if game.allow_junk else [],
        'junk_greenie'     : junk_greenie,
        'junk_birdie_basis': game.junk_birdie_basis,
        'participant_player_ids': game.participant_player_ids or [],
        'players'   : players_out,
        'holes'     : holes_out,
        # The holes this round plays, IN PLAY ORDER, so the leaderboard grid
        # renders exactly those (14,15,…,18,1 for a shotgun; 10-18 for a back 9)
        # instead of a hardcoded 1..18.
        'holes_in_play': in_play,
        # Withdrawal context for the UI (empty list = normal round). Lets the
        # leaderboard explain a shrunken pool / voided holes.
        'withdrawals': plan['withdrawals'],
        'money'     : {
            'bet_unit'    : bet_unit,
            'pool'        : pool,                    # full ante pool
            # When a withdrawal voids holes, less than the full pool is
            # actually contested; pool_at_risk is what gets distributed.
            'pool_at_risk': round(pool_at_risk, 2),
            'total_skins' : grand_total,
        },
        # Payout mode (2-axis, maps to services.wager). Drives the settlement
        # math above and the setup UI.
        'payout_style'  : game.payout_style,
        'per_point_mode': game.per_point_mode,
        'per_point_rate': float(game.per_point_rate or 0),
        # **What one skin is worth, stated once.** It had three readers and
        # two writers — `live_activity_skins._skin_worth`, whose docstring
        # promised it was "the same figure the board quotes", and
        # `SkinsBoardData.skinWorth`, which derived it again in Dart with
        # nothing checking the promise. Both read this now.
        'skin_worth'    : skin_worth(game.payout_style, game.per_point_mode,
                                     float(game.per_point_rate or 0),
                                     len(real_members)),
        'loss_cap'      : (float(game.loss_cap)
                           if game.loss_cap is not None else None),
    }


def skins_hole_card(foursome, hole: int) -> dict:
    """Everything the Skins score-entry screen draws for ONE hole.

    (`~/Downloads/handoff-skins-score-entry`.)

    **Every figure is the engine's.** The winner, what the hole was worth,
    what rides on, the skins and the money all come off `skins_summary`,
    which already accounts for the things a formula on a phone cannot: the
    skin-validation rules, junk, a mid-round withdrawal's segmented pool,
    pool mode and the loss cap. The handoff's reference derives
    `net = stake × (golfers × won − total)`, which is right for per-point
    with none of those and wrong with any of them — the same `gross_to_par`
    lesson, in the one column that is money.

    Returns `{}` when no Skins game is set up for this foursome.
    """
    from services.hole_plan import play_order
    from services.player_labels import first_names
    from services import skin_rules

    # **Gated on the GAME, not its status.** `SkinsGame.status` stays
    # pending until a hole is scored, and the hole the keypad opens on is
    # by definition the one before that — an empty card there would mean
    # no keypad at all, which is this repo's recurring shipped-and-
    # unreachable shape.
    try:
        foursome.skins_game
    except SkinsGame.DoesNotExist:
        return {}
    summary = skins_summary(foursome)
    if not summary:
        return {}

    order = play_order(foursome.round, foursome) or list(range(1, 19))
    if hole not in order:
        return {}
    pos  = order.index(hole)
    half = len(order) // 2

    by_hole = {h['hole']: h for h in (summary.get('holes') or [])}
    row     = by_hole.get(hole) or {}
    totals  = {p['player_id']: p for p in (summary.get('players') or [])}

    members = {m.player_id: m.player
               for m in foursome.memberships.select_related('player')
               if not m.player.is_phantom}
    label = first_names({pid: p for pid, p in members.items() if pid in totals})

    # ── The golfers on this hole ─────────────────────────────────────────
    scored = {s['player_id']: s for s in (row.get('scores') or [])}
    # **Par is read from EACH GOLFER'S OWN TEE**, the same way the engine
    # reads it — the summary's hole `par` is one layout for the foursome,
    # which is right when the question is about the hole and wrong when it
    # is about the golfer. The steal turns on whether HE made a birdie.
    _, par_by_pid = _gross_and_pars(foursome, list(totals))
    pars = {pid: (par_by_pid.get(pid) or {}).get(hole) for pid in totals}

    players = []
    for pid, t in totals.items():
        sc = scored.get(pid) or {}
        gross, strokes = sc.get('gross'), (sc.get('strokes') or 0)
        net = (gross - strokes) if gross is not None else None
        players.append({
            'player_id'      : pid,
            'name'           : t.get('name') or '',
            'short'          : t.get('short_name') or '',
            'first'          : label.get(pid, ''),
            'roster_index'   : t.get('roster_index'),
            'course_handicap': t.get('course_handicap'),
            'strokes'        : strokes,
            'gross'          : gross,
            'net'            : net,
            # A NATURAL birdie — the thing the steal rule turns on, and the
            # only reason this flag exists. `is_natural_birdie` is the one
            # writer; deriving `gross < par` here would be a second.
            'birdie'         : skin_rules.is_natural_birdie(gross,
                                                            pars.get(pid)),
            'skins_won'      : t.get('skins_won') or 0,
            'junk_skins'     : t.get('junk_skins') or 0,
            'total_skins'    : t.get('total_skins') or 0,
            'money'          : (t.get('payout') if summary.get('payout_style')
                                == 'pool' else t.get('net')) or 0.0,
        })
    # **Nets low to high**, which is the design's order for the tray; a
    # golfer with no score sits last, and roster order breaks every tie so
    # the rows never swap under a thumb.
    players.sort(key=lambda p: (p['net'] is None, p['net'] if p['net']
                                is not None else 0, p['roster_index'] or 0))

    n_scored = sum(1 for p in players if p['gross'] is not None)
    hole_complete = n_scored == len(players) and len(players) > 0

    # ── What rides on this hole ──────────────────────────────────────────
    # A carried hole's stored `skins_value` is already the pot INCLUDING
    # itself, so two carried holes ride as three. `SkinsBoardData
    # .skinsRiding` reads the same rule for the NEXT hole.
    played_before = [by_hole[h] for h in order[:pos]
                     if h in by_hole and by_hole[h].get('scores')
                     and any(s.get('gross') is not None
                             for s in by_hole[h]['scores'])]
    prev = played_before[-1] if played_before else None
    riding = (row.get('skins_value') or 0) if row.get('skins_value') else (
        (prev['skins_value'] + 1) if prev and prev.get('is_carry') else 1)
    carried_in = max(0, riding - 1)

    # The hole the carry run started on, for `1 carried from 6`.
    carried_from = None
    if carried_in:
        run = []
        for h in reversed(played_before):
            if not h.get('is_carry'):
                break
            run.append(h['hole'])
        carried_from = run[-1] if run else None

    # ── Who took it, and why ─────────────────────────────────────────────
    winner_id = row.get('winner_id')
    live = [p for p in players if p['net'] is not None]
    best = min((p['net'] for p in live), default=None)
    tied = [p for p in live if p['net'] == best]

    outcome, line = 'pending', ''
    steal_by = None
    if hole_complete:
        if winner_id is not None:
            w = next((p for p in players if p['player_id'] == winner_id), None)
            # **A steal is "the rules changed the answer"**, asked of the
            # one writer rather than re-derived: run `decide` with the
            # steal off and see whether it would have tied.
            plain = skin_rules.decide(
                {p['player_id']: p['net'] for p in live},
                {p['player_id']: p['gross'] for p in live},
                pars,
                minimum=summary.get('skin_minimum') or 'none',
                birdie_steal=False)
            if len(plain) > 1 and winner_id in plain and w and w['birdie']:
                outcome  = 'steal'
                steal_by = winner_id
                beaten = next((p for p in tied
                               if p['player_id'] != winner_id), None)
                line = (f"Gross birdie steals. {w['first']}'s gross "
                        f"{w['gross']} beats {beaten['first']}'s net "
                        f"{beaten['net']}") if beaten else \
                       f"Gross birdie steals for {w['first']}"
            else:
                outcome = 'outright'
                s = 'skin' if riding == 1 else 'skins'
                line = (f"{w['first']} takes {riding} {s} with net "
                        f"{w['net']}") if w else ''
        elif row.get('is_carry'):
            outcome = 'carry'
            names = ', '.join(p['first'] for p in tied)
            line = f'Tied on net {best}: {names}'
        else:
            # Nobody qualified, or a tie with carryover off. Both are "the
            # skin was not won", which is what `decide` returning [] means.
            outcome = 'dead'
            line = (f'Tied on net {best}: '
                    + ', '.join(p['first'] for p in tied)) if tied else ''

    # ── The ledger ───────────────────────────────────────────────────────
    this_hole = {winner_id: riding} if winner_id is not None else {}
    for j in (row.get('junk') or []):
        this_hole[j['player_id']] = this_hole.get(j['player_id'], 0) + (
            j.get('count') or 0)
    ledger = sorted(
        [{
            'player_id'   : p['player_id'],
            'first'       : p['first'],
            'roster_index': p['roster_index'],
            'skins_won'   : p['skins_won'],
            'junk_skins'  : p['junk_skins'],
            'total_skins' : p['total_skins'],
            'this_hole'   : this_hole.get(p['player_id'], 0),
            'money'       : p['money'],
        } for p in players],
        key=lambda e: (-e['total_skins'], e['first']))

    money    = summary.get('money') or {}
    is_pool  = summary.get('payout_style') != 'per_point'
    worth    = float(summary.get('skin_worth') or 0)
    # **What the hole is worth to whoever takes it.** Not `riding × worth`,
    # which is the pot: the winner's own stake is already his. Zero under a
    # pool, where one pot is divided among however many skins get won, so
    # there is no per-skin figure that would still be true at the finish.
    others   = max(0, len(players) - 1)
    rate     = float(summary.get('per_point_rate') or 0)
    to_win   = 0.0 if is_pool else riding * (
        rate if summary.get('per_point_mode') == 'average' else rate * others)

    # **What happens to the skins that were not won** — the design's
    # orange right-hand note. Written here because the LAST hole is the
    # case a client would get wrong: there is nowhere for them to ride, so
    # they go unclaimed, which the engine's own module note confirms
    # ("skins still in the pot after hole 18 … are voided").
    rides_to = ''
    if outcome in ('carry', 'dead'):
        nxt_hole = order[pos + 1] if pos + 1 < len(order) else None
        if outcome == 'carry' and nxt_hole:
            rides_to = f'{riding + 1} ride to {nxt_hole}'
        else:
            rides_to = 'no skin'

    played_holes = len(played_before) + (1 if hole_complete else 0)
    won_total    = int(money.get('total_skins') or 0)
    nxt          = order[pos + 1] if pos + 1 < len(order) else None

    return {
        'hole'         : hole,
        'par'          : row.get('par'),
        'stroke_index' : row.get('stroke_index'),
        'nine'         : 'front nine' if pos < half else 'back nine',
        'thru'         : pos + 1,
        'stake'        : float(money.get('bet_unit') or 0),
        'skin_worth'   : worth,
        'is_pool'      : is_pool,
        'carry'        : bool(summary.get('carryover')),
        'skin_rules'   : summary.get('skin_rules') or '',
        'players'      : players,
        'scored'       : n_scored,
        'hole_complete': hole_complete,
        'riding'       : riding,
        'carried_in'   : carried_in,
        'carried_from' : carried_from,
        'hole_value'   : round(to_win, 2),
        'winner_id'    : winner_id,
        'winner_short' : row.get('winner_short'),
        'steal_by'     : steal_by,
        'outcome'      : outcome,
        'line'         : line,
        'rides_to'     : rides_to,
        'ledger'       : ledger,
        'skins_won'    : won_total,
        'holes_played' : played_holes,
        'holes_left'   : max(0, len(order) - pos - (1 if hole_complete else 0)),
        'round_over'   : hole_complete and pos == len(order) - 1,
        'next_hole'    : nxt,
    }
