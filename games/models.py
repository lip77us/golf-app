from django.db import models
from django.core.validators import MinValueValidator, MaxValueValidator

# Skin validation choices live with the RULE, not with the model — both
# SkinsGame and MultiSkinsGame carry the same two fields and one engine
# decides them (services/skin_rules.py).
from services.skin_rules import MIN_NONE, SKIN_MINIMUM_CHOICES

from core.models import (MatchStatus, TeamSelectMethod, HandicapMode, Player,
                         GameType, SpotType)
from tournament.models import Round, Foursome, TournamentTeam


# ---------------------------------------------------------------------------
# SIX'S (3 × 6-hole rotating-team best ball match play within foursome)
# ---------------------------------------------------------------------------

class SixesSegment(models.Model):
    """
    One 6-hole block of the Sixes game. Standard play has 3 segments
    (holes 1-6, 7-12, 13-18), but a segment can end early if a team wins
    before the 6th hole — the leftover holes form a 4th (extra) match.

    segment_number: 1, 2, 3; extra matches get segment_number=4+.
    is_extra: True for the bonus match created from leftover holes.
    status: 'pending', 'in_progress', 'complete', 'halved'.

    Team formation per segment:
      - Segment 1: long drive winner picks / long vs short drive pairing
      - Segment 2: random draw
      - Segment 3: remaining combination
      - Extra match: loser of previous match chooses partner (loser_choice)

    Scoring format (see `scoring_format` below):
      - classic:  1 point per hole.  Best ball: lowest net per team wins
                  the hole.  Match-play closeout (lead > holes remaining).
                  Extra matches collect leftover holes after early finishes.
      - high_low: 2 points per hole.  1 pt for best-net vs best-net (low),
                  1 pt for worst-net vs worst-net (high).  Closeout when
                  point lead exceeds 2 * holes remaining in the segment.
                  No extra matches — all 18 holes are played, post-closeout
                  scores are entered but don't add to that segment's points.
                  Overall round winner = count of segments won.
    """
    SCORING_FORMAT_CHOICES = (
        ('classic',  'Classic (best ball, 1 pt/hole)'),
        ('high_low', 'High-Low (best+worst, 2 pts/hole)'),
    )
    # Handicap allocation modes — orthogonal to handicap_mode below.
    # 'per_segment' is the historical Sixes behavior for STROKES_OFF mode
    # (player's SO is split across the 3 segments: floor(SO/3) plus 1 for
    # the first SO%3 matches).  'full_round' allocates all strokes on the
    # round-wide stroke index (a player with N strokes gets one on every
    # hole where SI <= N) — same as a normal NET round, just applied to
    # SO mode.  Has no effect when handicap_mode is 'net' or 'gross'
    # (those already allocate round-wide / not at all, respectively).
    HCAP_ALLOCATION_CHOICES = (
        ('per_segment', 'Spread across 3 segments'),
        ('full_round',  'Round-wide (strokes on hardest holes)'),
    )

    foursome            = models.ForeignKey(Foursome, on_delete=models.CASCADE, related_name='sixes_segments')
    segment_number      = models.PositiveSmallIntegerField()
    start_hole          = models.PositiveSmallIntegerField()
    end_hole            = models.PositiveSmallIntegerField()
    status              = models.CharField(max_length=20, choices=MatchStatus.choices, default=MatchStatus.PENDING)
    is_extra            = models.BooleanField(
                            default=False,
                            help_text="True for the 4th match created from leftover holes after an early finish."
                        )
    # Mid-round withdrawal: when a player can't continue, the TD may choose to
    # VOID the segment that contains/follows the withdrawal (vs. having the
    # remaining partner play solo). A voided segment awards 0 points and is
    # excluded from totals, money, and closeout. See docs/mid-round-withdrawal.md.
    is_void             = models.BooleanField(
                            default=False,
                            help_text="True if voided due to a mid-round withdrawal; "
                                      "scores 0 points and is excluded from totals.",
                        )
    # Handicap mode is per-foursome (the user picks it once when setting up Sixes).
    # We persist the value on every segment of the same foursome for simplicity;
    # setup_sixes keeps them in sync.  Gross mode ignores handicaps entirely;
    # Net mode uses playing_handicap × (net_percent / 100) allocated by SI.
    handicap_mode       = models.CharField(
                            max_length=20,
                            choices=HandicapMode.choices,
                            default=HandicapMode.NET,
                            help_text="How per-hole scores are adjusted for this match.",
                        )
    net_percent         = models.PositiveSmallIntegerField(
                            default=100,
                            validators=[MinValueValidator(0), MaxValueValidator(200)],
                            help_text="Percentage of playing handicap applied when handicap_mode='net'.",
                        )
    scoring_format      = models.CharField(
                            max_length=20,
                            choices=SCORING_FORMAT_CHOICES,
                            default='classic',
                            help_text=(
                                "Scoring rules.  'classic' = best-ball 1 pt/hole "
                                "with extras; 'high_low' = low+high 2 pts/hole, "
                                "3 segments only, strict point-based closeout."
                            ),
                        )
    handicap_allocation = models.CharField(
                            max_length=20,
                            choices=HCAP_ALLOCATION_CHOICES,
                            default='full_round',
                            help_text=(
                                "Only meaningful for handicap_mode='strokes_off'. "
                                "'full_round' (the default) allocates strokes by "
                                "round-wide stroke index — 'Straight up' on the "
                                "setup screen; 'per_segment' splits SO across the "
                                "3 matches, which was the original Sixes rule and "
                                "the default until 17 Sep 2026."
                            ),
                        )
    created_at          = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['segment_number', 'start_hole']

    def __str__(self):
        extra = ' (extra)' if self.is_extra else ''
        return f"Segment {self.segment_number}{extra} (holes {self.start_hole}–{self.end_hole}) — {self.foursome}"


class SixesTeam(models.Model):
    """
    One of the two teams in a SixesSegment.
    team_select_method records how this team was formed.
    is_winner is set when the segment completes.
    """
    segment             = models.ForeignKey(SixesSegment, on_delete=models.CASCADE, related_name='teams')
    players             = models.ManyToManyField(Player, related_name='sixes_teams')
    team_number         = models.PositiveSmallIntegerField()  # 1 or 2
    team_select_method  = models.CharField(max_length=20, choices=TeamSelectMethod.choices)
    is_winner           = models.BooleanField(default=False)

    def __str__(self):
        return f"Team {self.team_number} — {self.segment}"


class SixesHoleResult(models.Model):
    """
    Per-hole result for one hole within a SixesSegment.

    For classic format, this stores best-ball results (1 pt/hole).
    For high_low format, it also stores worst-net values + per-team points.

    winning_team is null on a halve (1-1 in high_low or tied in classic).
    holes_up_after: running point differential after this hole
        (positive = team1 leading, negative = team2 leading).  For classic
        this matches "holes up"; for high_low it's the points-up margin.
    team1_points / team2_points: points awarded this hole.
        classic:  exactly one of (1,0) / (0,0 halve) / (0,1).
        high_low: any combination of (0-2, 0-2) summing to 0 or 2.
    """
    segment             = models.ForeignKey(SixesSegment, on_delete=models.CASCADE, related_name='hole_results')
    hole_number         = models.PositiveSmallIntegerField()
    team1_best_net      = models.SmallIntegerField(null=True, blank=True)
    team2_best_net      = models.SmallIntegerField(null=True, blank=True)
    team1_worst_net     = models.SmallIntegerField(null=True, blank=True,
                            help_text="High-Low only: the higher of team 1's two nets.")
    team2_worst_net     = models.SmallIntegerField(null=True, blank=True,
                            help_text="High-Low only: the higher of team 2's two nets.")
    team1_points        = models.PositiveSmallIntegerField(
                            default=0,
                            help_text="Points awarded to team 1 on this hole (0/1 classic, 0-2 high_low)."
                        )
    team2_points        = models.PositiveSmallIntegerField(
                            default=0,
                            help_text="Points awarded to team 2 on this hole (0/1 classic, 0-2 high_low)."
                        )
    winning_team        = models.ForeignKey(
                            SixesTeam, on_delete=models.SET_NULL,
                            null=True, blank=True, related_name='holes_won'
                        )
    holes_up_after      = models.SmallIntegerField(
                            default=0,
                            help_text="Running point margin after this hole: +ve = team1 leading."
                        )
    counts_for_segment  = models.BooleanField(
                            default=True,
                            help_text=(
                                "High-Low only: False for holes played after "
                                "the segment closed out — the score is "
                                "recorded but doesn't add to segment points."
                            ),
                        )

    class Meta:
        unique_together = ('segment', 'hole_number')
        ordering = ['hole_number']

    def __str__(self):
        return f"Hole {self.hole_number} — {self.segment}"


# ---------------------------------------------------------------------------
# POINTS 5-3-1 (3-player hole-by-hole points, casual-round only)
# ---------------------------------------------------------------------------

class Points531Game(models.Model):
    """
    The Points 5-3-1 game for one Foursome.  Designed for exactly three
    real players (phantoms are ignored).  On every hole the lowest net
    score receives 5 points, 2nd 3 points, 3rd 1 point, with ties split
    evenly so each hole always pays out 9 points in total.

    Settlement follows a "par" of 3 points per hole (average points
    awarded to each of the 3 players): money for a player = (their
    points − 3 × holes_played) × bet_unit.  Across the 3 players this
    sums to zero.

    handicap_mode / net_percent are stored per-game so the match travels
    with its own handicap policy and supports Net (with percentage),
    Gross, and Strokes-Off-Low.  We keep the API surface identical to
    Sixes for UI reuse.
    """
    foursome            = models.OneToOneField(
                            Foursome, on_delete=models.CASCADE,
                            related_name='points_531_game',
                        )
    status              = models.CharField(
                            max_length=20,
                            choices=MatchStatus.choices,
                            default=MatchStatus.PENDING,
                        )
    handicap_mode       = models.CharField(
                            max_length=20,
                            choices=HandicapMode.choices,
                            default=HandicapMode.NET,
                            help_text="How per-hole scores are adjusted for ranking.",
                        )
    net_percent         = models.PositiveSmallIntegerField(
                            default=100,
                            validators=[MinValueValidator(0), MaxValueValidator(200)],
                            help_text="Percentage of playing handicap applied when handicap_mode='net'.",
                        )
    loss_cap            = models.DecimalField(
                            max_digits=8, decimal_places=2,
                            null=True, blank=True,
                            help_text=(
                                "Optional per-side loss cap (one table-wide value "
                                "applied per player). Null = uncapped; the "
                                "theoretical max 5-3-1 loss is 36 × bet_unit "
                                "(2 pts/hole below the mean × 18), so a null cap "
                                "and 36×bet_unit are equivalent. When set lower, "
                                "losers clip at the cap and winners are reduced "
                                "pro-rata — see services.wager.settle()."
                            ),
                        )
    # Money model (2-axis, shared with Skins/Spots/Stableford via
    # services.wager). ``bet_unit`` IS the value of one point (the rate) —
    # no separate rate field.
    #   pool                    — everyone antes bet_unit; the pot splits by
    #                             share of points (PROPORTIONAL). Entry is the cap.
    #   per_point + 'average'   — the CLASSIC 5-3-1: (points − mean) × bet_unit
    #                             (VS_AVERAGE). This is the default.
    #   per_point + 'all'       — pay everyone above you (PAY_ABOVE).
    #   per_point + 'first'     — only the leader collects (PAY_WINNER).
    PAYOUT_STYLES   = [('pool', 'Pool'), ('per_point', 'Per point')]
    payout_style    = models.CharField(max_length=12, choices=PAYOUT_STYLES,
                                       default='per_point')
    PER_POINT_MODES = [
        ('average', 'Settle vs the field average'),
        ('all',     'Pay everyone above you'),
        ('first',   'Pay the leader'),
    ]
    per_point_mode  = models.CharField(max_length=8, choices=PER_POINT_MODES,
                                       default='average')
    created_at          = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"Points 5-3-1 — Group {self.foursome.group_number}"


class Points531PlayerHoleResult(models.Model):
    """
    One row per (game, player, hole) recording the net score used for
    ranking and the points awarded.  Points are stored as a Decimal to
    accommodate tie-splits (e.g. 4.0 when two players tie for first:
    (5 + 3) / 2 = 4).  holes where the player has no gross yet are
    simply absent — calculate_points_531 only creates rows for holes
    where all three real players have reported a score, so the hole's
    9-point total invariant is always preserved on persisted rows.
    """
    game                = models.ForeignKey(
                            Points531Game, on_delete=models.CASCADE,
                            related_name='hole_results',
                        )
    player              = models.ForeignKey(
                            Player, on_delete=models.CASCADE,
                            related_name='points_531_hole_results',
                        )
    hole_number         = models.PositiveSmallIntegerField(
                            validators=[MinValueValidator(1), MaxValueValidator(18)]
                        )
    net_score           = models.SmallIntegerField(
                            help_text="The score used for ranking (net/gross/SO-adjusted, per game.handicap_mode).",
                        )
    points_awarded      = models.DecimalField(
                            max_digits=4, decimal_places=2,
                            help_text="Per-hole points — 5/3/1 by rank, tie-split so sum per hole is always 9.",
                        )

    class Meta:
        unique_together = ('game', 'player', 'hole_number')
        ordering        = ['hole_number', '-points_awarded']

    def __str__(self):
        return (f"Hole {self.hole_number} — {self.player.name} — "
                f"{self.points_awarded}pt ({self.game})")


# ---------------------------------------------------------------------------
# SKINS (per-hole individual contest, 2–4 real players, no phantoms)
# ---------------------------------------------------------------------------

class SkinsGame(models.Model):
    """
    The Skins game for one Foursome.  Designed for 2–4 real players
    (phantoms excluded).  On each hole the player with the best
    score-to-compare (net / gross / strokes-off) wins a skin outright.
    A tie either carries the skin to the next hole (carryover=True) or
    kills it (carryover=False).  Unresolved carries at the end of hole
    18 are voided — the denominator in the pool split simply shrinks.

    Optional junk skins (birdies, sandies, chip-ins, etc.) are manually
    entered per player per hole as an integer count when allow_junk=True.

    Settlement: each player chips in 1 × Round.bet_unit.  The pool is
    divided proportionally among players based on total skins won
    (regular + junk) out of the grand total awarded.  Zero-skin players
    receive nothing.
    """
    foursome        = models.OneToOneField(
                        Foursome, on_delete=models.CASCADE,
                        related_name='skins_game',
                    )
    status          = models.CharField(
                        max_length=20,
                        choices=MatchStatus.choices,
                        default=MatchStatus.PENDING,
                    )
    handicap_mode   = models.CharField(
                        max_length=20,
                        choices=HandicapMode.choices,
                        default=HandicapMode.NET,
                        help_text="How per-hole scores are adjusted for ranking.",
                    )
    net_percent     = models.PositiveSmallIntegerField(
                        default=100,
                        validators=[MinValueValidator(0), MaxValueValidator(200)],
                        help_text="Percentage of playing handicap applied when "
                                  "handicap_mode='net'.",
                    )
    carryover       = models.BooleanField(
                        default=True,
                        help_text="If True a tied hole carries its pot to the next "
                                  "hole; if False the tied skin is voided.",
                    )
    allow_junk      = models.BooleanField(
                        default=False,
                        help_text="If True the hole card offers a + Junk "
                                  "button and, on a par 3, the greenie pick.",
                    )

    # ── junk's own settings ──────────────────────────────────────────────
    #: Which named junk counts, from `core.SpotType` — the SAME vocabulary
    #: Spots uses, because a sandy is a sandy whichever pot it is paid out
    #: of. The last selection is kept when `allow_junk` goes off, so
    #: switching junk off and on again does not lose the group's agreement.
    junk_types      = models.JSONField(
                        default=list,
                        help_text="SpotType slugs counting as junk.",
                    )
    #: An unclaimed greenie rolls to the next par 3.
    junk_greenie_carry = models.BooleanField(default=True)
    #: **NOT `net_percent`, and not `handicap_mode`.** Those two decide who
    #: wins the SKIN. This decides whether a birdie counts as junk, which is
    #: a separate question: net skins with gross birdies is a valid setup.
    #: Junk having its own pair is the whole reason `services/spot_types.py`
    #: takes arguments rather than a game row — duck-typing would have
    #: walked straight into this collision.
    junk_birdie_basis  = models.CharField(
                        max_length=8,
                        choices=[('gross', 'Gross'), ('net_so', 'Net (SO)')],
                        default='gross',
                    )
    junk_net_percent   = models.SmallIntegerField(default=100)

    # ── Payout mode (2-axis, shared with Stableford; maps to services.wager) ──
    # 'pool' keeps the classic Skins economics (each player antes Round.bet_unit;
    # the pot splits by share of total skins — WD-aware, see services.skins).
    # 'per_point' settles on total skins via services.wager.settle at the chosen
    # per_point_mode/rate (pay leader / pay above / vs average).
    PAYOUT_STYLES  = [('pool', 'Pool'), ('per_point', 'Per skin')]
    payout_style   = models.CharField(max_length=12, choices=PAYOUT_STYLES,
                                      default='pool')
    PER_POINT_MODES = [
        ('average', 'Settle vs the field average'),
        ('all',     'Pay everyone above you'),
        ('first',   'Pay the leader'),
    ]
    per_point_mode = models.CharField(max_length=8, choices=PER_POINT_MODES,
                                      default='first')
    per_point_rate = models.DecimalField(
                        max_digits=6, decimal_places=2, default=0.00,
                        help_text="$ per skin of margin (per_point style).")
    # A SIDE game's own ante. The round's bet_unit belongs to the primary game,
    # and writing a Skins ante into it re-priced a finished Nassau.
    pool_ante      = models.DecimalField(
                        max_digits=8, decimal_places=2, null=True, blank=True,
                        help_text="Pool ante per player; null = the round's "
                                  "bet_unit, which is right when Skins IS the "
                                  "round's game.")
    loss_cap       = models.DecimalField(
                        max_digits=8, decimal_places=2, null=True, blank=True,
                        help_text="Optional per-player loss cap (per_point "
                                  "style); null = uncapped.")
    # Player IDs actually IN this Skins game (a SUBSET side game — e.g. 2 of a
    # 4-some). Empty = all real players in the foursome. Flows through the pool,
    # per-hole winner, carryover, junk, and WD segments. docs/parallel-games.md.
    participant_player_ids = models.JSONField(default=list)
    # ── Skin validation (services/skin_rules.py) ─────────────────────────
    # A skin cannot be won with a bad hole however many strokes you get, and
    # a natural birdie can outrank a manufactured one.  Both default OFF, so
    # every existing game keeps playing plain skins.
    skin_minimum    = models.CharField(
                        max_length=10, choices=SKIN_MINIMUM_CHOICES,
                        default=MIN_NONE,
                        help_text='Lowest score that can win a skin: no '
                                  'minimum, net par or better, or gross par '
                                  'or better (stricter — a net par made off '
                                  'a stroke is a gross bogey and fails).')
    birdie_steal    = models.BooleanField(
                        default=False,
                        help_text='A gross birdie or better beats any net '
                                  'score: if anybody makes one, only those '
                                  'players can win the hole.')
    created_at      = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"Skins — Group {self.foursome.group_number}"


class SkinsHoleResult(models.Model):
    """
    Calculated per-hole outcome for a SkinsGame.  One row per hole for
    which all real players have submitted a gross score.

    winner:      null on a carry or dead hole.
    skins_value: skins pot at the time of resolution.
                   - Won hole:  total skins awarded to winner (≥1 with carryover).
                   - Carry hole: current pot being carried (≥1).
                   - Dead hole (no-carryover tie): always 1 (the skin that died).
    is_carry:    True only when the skin carries (tie + carryover=True).
                 A null winner + is_carry=False means the skin was killed.
    """
    game            = models.ForeignKey(
                        SkinsGame, on_delete=models.CASCADE,
                        related_name='hole_results',
                    )
    hole_number     = models.PositiveSmallIntegerField(
                        validators=[MinValueValidator(1), MaxValueValidator(18)]
                    )
    winner          = models.ForeignKey(
                        Player, on_delete=models.SET_NULL,
                        null=True, blank=True,
                        related_name='skins_holes_won',
                    )
    skins_value     = models.PositiveSmallIntegerField(default=1)
    is_carry        = models.BooleanField(default=False)

    class Meta:
        unique_together = ('game', 'hole_number')
        ordering        = ['hole_number']

    def __str__(self):
        if self.winner:
            return (f"Hole {self.hole_number} — {self.winner.name} "
                    f"wins {self.skins_value} skin(s)")
        tag = 'carry' if self.is_carry else 'dead'
        return f"Hole {self.hole_number} — {tag} ({self.skins_value})"


class SkinsPlayerHoleResult(models.Model):
    """
    Manually entered junk-skin counts per player per hole.  Only rows
    with junk_count > 0 need to be persisted; the calculator includes
    these in the pool split alongside the regular per-hole skins.
    """
    game            = models.ForeignKey(
                        SkinsGame, on_delete=models.CASCADE,
                        related_name='junk_results',
                    )
    player          = models.ForeignKey(
                        Player, on_delete=models.CASCADE,
                        related_name='skins_junk_results',
                    )
    hole_number     = models.PositiveSmallIntegerField(
                        validators=[MinValueValidator(1), MaxValueValidator(18)]
                    )
    #: **DEPRECATED, and deliberately still here.** Junk used to be a bare
    #: count with no notion of what it was for. Sixteen rows across four
    #: COMPLETED rounds from May and July 2026 hold one — four of them a 2 —
    #: and those rounds were played and settled against exactly these
    #: numbers, so they are READ and never rewritten. A tick could not
    #: represent them anyway: "2 of something unnamed" has no name, and one
    #: of each type per hole is the rule.
    #:
    #: `tally_skins_junk` CLEARS this when it writes ticks for the same
    #: golfer and hole, so touching an old hole converts it and the two can
    #: never be counted together.
    junk_count      = models.PositiveSmallIntegerField(
                        default=0,
                        help_text="Legacy untyped junk. Read for history; "
                                  "new entries are typed ticks.",
                    )
    #: One named junk. Null means a legacy row — see `junk_count`.
    junk_type       = models.CharField(
                        max_length=12, choices=SpotType.choices,
                        null=True, blank=True,
                    )

    class Meta:
        # One of each TYPE per golfer per hole. A legacy row carries a NULL
        # type and Postgres treats nulls as distinct, so this does not
        # constrain those — there is only ever one per golfer per hole, from
        # code that no longer writes.
        unique_together = ('game', 'player', 'hole_number', 'junk_type')
        ordering        = ['hole_number', 'player_id', 'junk_type']

    def __str__(self):
        what = self.get_junk_type_display() if self.junk_type else \
            f"×{self.junk_count}"
        return (f"Junk {what} — {self.player.name} "
                f"hole {self.hole_number} ({self.game})")


class SkinsGreenieResult(models.Model):
    """Who took the greenie on one par 3 of a Skins round — or nobody.

    The twin of `SpotsGreenieResult`, and separate for the same reason the
    two games are separate: a greenie here is worth a SKIN's share of the
    skins pot, and there it is worth a spot in its own pot. What they share
    is the walk that works out the carry, which is
    `services.spot_types.greenie_plan` and is written once.
    """
    game        = models.ForeignKey(
                    SkinsGame, on_delete=models.CASCADE,
                    related_name='greenies',
                )
    hole_number = models.PositiveSmallIntegerField(
                    validators=[MinValueValidator(1), MaxValueValidator(18)]
                )
    player      = models.ForeignKey(
                    Player, on_delete=models.CASCADE, null=True, blank=True,
                    related_name='skins_greenies',
                    help_text="Null = nobody hit the green.",
                )

    class Meta:
        unique_together = ('game', 'hole_number')
        ordering        = ['hole_number']

    def __str__(self):
        who = self.player.name if self.player_id else 'nobody'
        return f"Greenie hole {self.hole_number} — {who} ({self.game})"


# ---------------------------------------------------------------------------
# SPOTS (capture add-on: user-defined per-hole achievements, separate pot)
# ---------------------------------------------------------------------------

class SpotsGame(models.Model):
    """
    Spots for one Foursome (2–4 real players).  A "spot" is a user-defined
    per-hole achievement the app can't detect (greenie, sandy, barky, …); the
    scorer tallies them by hand per player per hole, like junk.  Always a
    SEPARATE payout — never folded into the main game.

    Settlement (2-axis, shared with the other points games; maps to
    services.wager). ``bet_unit`` IS the per-spot rate (no separate field):
      - pool: everyone antes bet_unit; the pot splits by share of spots.
      - per_point + 'all'  = "pay around" (each spot pays the achiever bet_unit
        from every other active player — per-hole, withdrawal-aware).
      - per_point + 'first' = only the leader collects the deficit.
      - per_point + 'average' = settle vs the field average.
    """
    foursome     = models.OneToOneField(
                    Foursome, on_delete=models.CASCADE,
                    related_name='spots_game',
                )
    status       = models.CharField(
                    max_length=20, choices=MatchStatus.choices,
                    default=MatchStatus.PENDING,
                )
    bet_unit     = models.DecimalField(
                    max_digits=6, decimal_places=2, default=1,
                    help_text="Value of one spot.",
                )
    # 2-axis payout (maps to services.wager). Default preserves the historical
    # "pay around" behavior (per_point + 'all').
    payout_style   = models.CharField(
                    max_length=12,
                    choices=[('pool', 'Pool'), ('per_point', 'Per spot')],
                    default='per_point',
                )
    per_point_mode = models.CharField(
                    max_length=8,
                    choices=[('average', 'Settle vs the field average'),
                             ('all',     'Pay everyone above you'),
                             ('first',   'Pay the leader')],
                    default='all',
                )
    loss_cap       = models.DecimalField(
                    max_digits=8, decimal_places=2, null=True, blank=True,
                    help_text="Optional per-player loss cap (per_point style); "
                              "null = uncapped.")
    created_at   = models.DateTimeField(auto_now_add=True)

    # ── which spots this group is playing ──────────────────────────────────
    #: Ticked at setup and shown on the leaderboard, because the agreement is
    #: the point: the 18th-green argument is never "how many sandies" but "we
    #: weren't playing pollies". `SpotType` values; see `services.spots`.
    types          = models.JSONField(
                    default=list,
                    help_text="SpotType slugs in play. At least one.",
                )
    #: Nobody on a par 3 rolls the greenie to the next one. **The app keeps
    #: the count** — a card with "worth 3" written on it is what this
    #: replaces — and an unclaimed LAST par 3 voids the lot.
    greenie_carry  = models.BooleanField(
                    default=True,
                    help_text="An unclaimed greenie rolls to the next par 3.",
                )
    #: Birdies and eagles are read off the scores, so they need to know
    #: against what. `net_so` is strokes off the LOW golfer in the group, not
    #: full course handicap, which would make a net birdie too easy.
    birdie_basis   = models.CharField(
                    max_length=8,
                    choices=[('gross', 'Gross'), ('net_so', 'Net (SO)')],
                    default='gross',
                )
    #: The allowance the strokes-off figure is taken at. **Spots owns its own
    #: handicap** rather than inheriting the primary game's — the rule the
    #: parallel-games work settled for every side game. 100 needs no slider,
    #: which is why the setup screen shows only the Gross/Net control.
    net_percent    = models.SmallIntegerField(
                    default=100,
                    help_text="Allowance for the strokes-off birdie basis.",
                )

    def __str__(self):
        return f"Spots — Group {self.foursome.group_number}"


class SpotsPlayerHoleResult(models.Model):
    """
    Manually entered spot counts per player per hole.  Only rows with count > 0
    need persisting; the settlement reads these directly (no detection).
    """
    game        = models.ForeignKey(
                    SpotsGame, on_delete=models.CASCADE,
                    related_name='hole_results',
                )
    player      = models.ForeignKey(
                    Player, on_delete=models.CASCADE,
                    related_name='spots_results',
                )
    hole_number = models.PositiveSmallIntegerField(
                    validators=[MinValueValidator(1), MaxValueValidator(18)]
                )
    #: **A tick of ONE named type, not a count.** One of each per golfer per
    #: hole is the rule — two bunkers on a par 5 is one sandy — so the row's
    #: existence IS the fact and the unique constraint below enforces it.
    #: What a tick is WORTH belongs to the type (`services.spots.SPOT_META`),
    #: never to the row: an eagle is 2 and a snake is −1 wherever they appear.
    #:
    #: This replaced a signed `count`, which could record "three spots of some
    #: unnamed kind" and a negative for a penalty. Nothing had ever used it —
    #: zero Spots games in production — and the types carry both jobs better:
    #: the named type says WHAT, and `SNAKE` is the penalty.
    spot_type   = models.CharField(max_length=12, choices=SpotType.choices)

    class Meta:
        unique_together = ('game', 'player', 'hole_number', 'spot_type')
        ordering        = ['hole_number', 'player_id', 'spot_type']

    def __str__(self):
        return (f"{self.get_spot_type_display()} — {self.player.name} "
                f"hole {self.hole_number} ({self.game})")


class SpotsGreenieResult(models.Model):
    """Who took the greenie on one par 3 — or nobody.

    **A pick, not a tally**, which is what separates greenie from every other
    type: closest to the pin has exactly one winner, and `player=None` means
    the green was missed by all of them.

    What a greenie is WORTH is deliberately NOT stored. It is derived by
    walking the par 3s in the group's play order at read time, so correcting
    an earlier hole moves every later one — the same reason Survivor's legs
    are derived rather than written down. Storing it would let the card and
    the money disagree after an edit.
    """
    game        = models.ForeignKey(
                    SpotsGame, on_delete=models.CASCADE,
                    related_name='greenies',
                )
    hole_number = models.PositiveSmallIntegerField(
                    validators=[MinValueValidator(1), MaxValueValidator(18)]
                )
    player      = models.ForeignKey(
                    Player, on_delete=models.CASCADE, null=True, blank=True,
                    related_name='spots_greenies',
                    help_text="Null = nobody hit the green.",
                )

    class Meta:
        unique_together = ('game', 'hole_number')
        ordering        = ['hole_number']

    def __str__(self):
        who = self.player.name if self.player_id else 'nobody'
        return f"Greenie hole {self.hole_number} — {who} ({self.game})"


# ---------------------------------------------------------------------------
# WOLF (3- or 4-player rotating-wolf game, casual-round only)
# ---------------------------------------------------------------------------

class WolfGame(models.Model):
    """
    The Wolf game for one Foursome.  Designed for 3 or 4 real players
    (phantoms excluded).  On every hole one player is the Wolf — derived
    from ``wolf_order`` (a seat rotation the group sets, like Pink Ball's
    carrier order): wolf for hole H = wolf_order[(H-1) % n].  In a
    4-player game, holes 17–18 instead hand the Wolf to whoever is in
    last place (fewest points so far) when ``last_place_wolf_1718`` is on.

    The Wolf either takes a partner (4-player only → 2v2), goes Lone Wolf
    (1-vs-rest), or Blind Wolf (1-vs-rest, declared pre-tee).  Best ball
    per side decides the hole.

    Scoring is zero-based: each scored hole has a pot that the winning
    side splits (+) and the losing side splits (−), so the table always
    nets to zero.  Pot sizing:
        * Lone hole  → pot = lone_wolf_points  (default 3)
        * Blind hole → pot = blind_wolf_points (default 6)
        * Partner    → each winner gets team_win_points (default 1), or
                       2× that when the NON-wolf side wins and
                       non_wolf_bonus is on ("a clean win against the
                       team that had the pick advantage").
    Options:
        * wolf_loses_ties — a tied hole is awarded to the non-wolf side
          instead of being a push (the Wolf must win outright).
        * non_wolf_bonus  — non-wolf side's clean win pays double (above).

    Settlement: money for a player = their total points × Round.bet_unit.
    Because every hole nets to zero, the players' money sums to zero too.
    """
    foursome              = models.OneToOneField(
                                Foursome, on_delete=models.CASCADE,
                                related_name='wolf_game',
                            )
    status                = models.CharField(
                                max_length=20,
                                choices=MatchStatus.choices,
                                default=MatchStatus.PENDING,
                            )
    # The group has actually CHOSEN who is Wolf first (set the order by hand
    # or drew it) — as opposed to the roster order setup falls back to. The
    # play screen asks on the first tee until this is true.
    order_chosen          = models.BooleanField(default=False)
    handicap_mode         = models.CharField(
                                max_length=20,
                                choices=HandicapMode.choices,
                                default=HandicapMode.NET,
                                help_text="How per-hole scores are adjusted for ranking.",
                            )
    net_percent           = models.PositiveSmallIntegerField(
                                default=100,
                                validators=[MinValueValidator(0), MaxValueValidator(200)],
                                help_text="Percentage of playing handicap applied when "
                                          "handicap_mode='net'.",
                            )
    # Rotation order — JSON list of real player ids.  wolf for hole H =
    # wolf_order[(H-1) % len].  Empty falls back to membership order.
    wolf_order            = models.JSONField(
                                default=list, blank=True,
                                help_text="Ordered player ids; the Wolf rotates through "
                                          "this list one hole at a time.",
                            )
    lone_wolf_points      = models.PositiveSmallIntegerField(
                                default=3,
                                help_text="Pot for a Lone Wolf hole (Wolf goes alone "
                                          "after watching the drives).",
                            )
    blind_wolf_points     = models.PositiveSmallIntegerField(
                                default=6,
                                help_text="Pot for a Blind Wolf hole (Wolf declares "
                                          "alone before any tee shots).",
                            )
    team_win_points       = models.PositiveSmallIntegerField(
                                default=1,
                                help_text="Points each winner nets on a partner (2v2) hole.",
                            )
    wolf_loses_ties       = models.BooleanField(
                                default=False,
                                help_text="If True a tied hole is awarded to the non-wolf "
                                          "side instead of being a push.",
                            )
    non_wolf_bonus        = models.BooleanField(
                                default=False,
                                help_text="If True a clean win by the non-wolf side on a "
                                          "partner hole pays double.",
                            )
    last_place_wolf_1718  = models.BooleanField(
                                default=True,
                                help_text="4-player only: on holes 17 & 18 the player in "
                                          "last place becomes the Wolf (catch-up rule).",
                            )
    require_lone_or_blind = models.BooleanField(
                                default=False,
                                help_text="4-player only: every player must go Lone or "
                                          "Blind at least once in holes 1-16.  Once a "
                                          "player has been Wolf 3 times all as partner, "
                                          "their next (last) Wolf turn locks out the "
                                          "partner option.",
                            )
    # Optional per-player loss cap. Null = uncapped. Wolf points already net to
    # zero per hole, so money is points × bet_unit; a cap clips losers and
    # rescales winners pro-rata via services.wager.settle().
    loss_cap              = models.DecimalField(
                                max_digits=8, decimal_places=2,
                                null=True, blank=True,
                                help_text="Optional per-player loss cap; "
                                          "null = uncapped.",
                            )
    created_at            = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"Wolf — Group {self.foursome.group_number}"


class WolfHoleDecision(models.Model):
    """
    The Wolf's choice on a single hole.  One row per hole the Wolf has
    acted on; absent rows mean "no decision yet" (the hole is not scored
    even if all gross scores are in).

    decision:
        * 'pending' — placeholder; treated as no decision.
        * 'partner' — Wolf + ``partner`` vs the rest (4-player only).
        * 'lone'    — Wolf alone vs the rest (declared after drives).
        * 'blind'   — Wolf alone vs the rest (declared before drives).
    partner: the chosen teammate; only meaningful for decision='partner'.
    The Wolf's own identity is NOT stored here — it is derived from the
    game's rotation so it always stays consistent if the order changes.
    """
    PENDING = 'pending'
    PARTNER = 'partner'
    LONE    = 'lone'
    BLIND   = 'blind'
    DECISION_CHOICES = [
        (PENDING, 'Pending'),
        (PARTNER, 'Partner'),
        (LONE,    'Lone Wolf'),
        (BLIND,   'Blind Wolf'),
    ]

    game        = models.ForeignKey(
                    WolfGame, on_delete=models.CASCADE,
                    related_name='decisions',
                )
    hole_number = models.PositiveSmallIntegerField(
                    validators=[MinValueValidator(1), MaxValueValidator(18)]
                )
    decision    = models.CharField(
                    max_length=10, choices=DECISION_CHOICES, default=PENDING,
                )
    partner     = models.ForeignKey(
                    Player, on_delete=models.SET_NULL,
                    null=True, blank=True,
                    related_name='wolf_partner_holes',
                )

    class Meta:
        unique_together = ('game', 'hole_number')
        ordering        = ['hole_number']

    def __str__(self):
        return f"Hole {self.hole_number} — {self.decision} ({self.game})"


class WolfPlayerHoleResult(models.Model):
    """
    One calculated row per (game, player, hole) once that hole has both a
    Wolf decision and a gross score for every real player.  Records the
    net score used for ranking, the player's role on the hole, and the
    points awarded (Decimal — uneven sides in a 3-player Lone hole split
    the pot into halves, e.g. ±1.5).
    """
    ROLE_WOLF     = 'wolf'
    ROLE_PARTNER  = 'partner'
    ROLE_OPPONENT = 'opponent'
    ROLE_CHOICES  = [
        (ROLE_WOLF,     'Wolf'),
        (ROLE_PARTNER,  'Partner'),
        (ROLE_OPPONENT, 'Opponent'),
    ]

    game        = models.ForeignKey(
                    WolfGame, on_delete=models.CASCADE,
                    related_name='hole_results',
                )
    player      = models.ForeignKey(
                    Player, on_delete=models.CASCADE,
                    related_name='wolf_hole_results',
                )
    hole_number = models.PositiveSmallIntegerField(
                    validators=[MinValueValidator(1), MaxValueValidator(18)]
                )
    net_score   = models.SmallIntegerField(
                    help_text="The score used for ranking (net/gross/SO-adjusted).",
                )
    role        = models.CharField(
                    max_length=10, choices=ROLE_CHOICES, default=ROLE_OPPONENT,
                )
    points      = models.DecimalField(
                    max_digits=5, decimal_places=2,
                    help_text="Per-hole points; zero-based so each hole sums to 0.",
                )

    class Meta:
        unique_together = ('game', 'player', 'hole_number')
        ordering        = ['hole_number', '-points']

    def __str__(self):
        return (f"Hole {self.hole_number} — {self.player.name} — "
                f"{self.points} ({self.role})")


# ---------------------------------------------------------------------------
# RABBIT (3-player "catch the rabbit" game, casual-round only)
# ---------------------------------------------------------------------------

class RabbitGame(models.Model):
    """
    The Rabbit game for one Foursome (exactly 3 real players; phantoms
    ignored).  The first player to win a hole outright catches the rabbit
    and runs ahead; they hold it until an opponent beats them on a hole.

    accumulate:
        * True  — the holder builds a lead: +1 for each hole they win as
          rabbit, −1 for each hole they lose; they only lose the rabbit
          when the lead drops to 0 (then it's up for grabs).
        * False — "stop after one": the holder loses the rabbit on the
          first hole they're beaten (lead is effectively capped at 1).

    num_segments: 1 (one 18-hole match), 2 (two 9-hole matches) or 3
        (three 6-hole matches).  The rabbit resets at the start of each
        segment; whoever holds it when a segment ends wins that segment's
        share of the pot (whole / half / third).  A segment that ends with
        the rabbit loose is a push.

    Settlement: pot = Round.bet_unit; each segment is worth
        pot / num_segments, paid by the two non-holders equally (zero-sum).
    """
    foursome      = models.OneToOneField(
                        Foursome, on_delete=models.CASCADE,
                        related_name='rabbit_game',
                    )
    status        = models.CharField(
                        max_length=20,
                        choices=MatchStatus.choices,
                        default=MatchStatus.PENDING,
                    )
    handicap_mode = models.CharField(
                        max_length=20,
                        choices=HandicapMode.choices,
                        default=HandicapMode.NET,
                        help_text="How per-hole scores are adjusted for ranking.",
                    )
    net_percent   = models.PositiveSmallIntegerField(
                        default=100,
                        validators=[MinValueValidator(0), MaxValueValidator(200)],
                        help_text="Percentage of playing handicap applied when "
                                  "handicap_mode='net'.",
                    )
    accumulate    = models.BooleanField(
                        default=True,
                        help_text="True: rabbit builds a lead (+1 win / −1 loss), "
                                  "lost only when the lead hits 0.  False: lost on "
                                  "the first hole the rabbit is beaten.",
                    )
    num_segments  = models.PositiveSmallIntegerField(
                        default=1,
                        validators=[MinValueValidator(1), MaxValueValidator(3)],
                        help_text="1 = one 18-hole match, 2 = two 9-hole matches, "
                                  "3 = three 6-hole matches.",
                    )
    # Handicap allocation — mirrors SixesSegment.  Only meaningful for
    # handicap_mode='strokes_off' with more than one segment; a no-op for
    # net/gross or a single 18-hole match.
    ALLOC_PER_SEGMENT = 'per_segment'
    ALLOC_FULL_ROUND  = 'full_round'
    ALLOCATION_CHOICES = [
        (ALLOC_PER_SEGMENT, 'Spread across the matches'),
        (ALLOC_FULL_ROUND,  'Straight up (round-wide SI)'),
    ]
    handicap_allocation = models.CharField(
                        max_length=20,
                        choices=ALLOCATION_CHOICES,
                        default=ALLOC_FULL_ROUND,
                        help_text="Strokes-Off only: 'full_round' (the default) "
                                  "allocates strokes round-wide by stroke index "
                                  "— 'Straight up' on the setup screen; "
                                  "'per_segment' splits each golfer's strokes "
                                  "evenly across the matches, allocated to the "
                                  "hardest holes in each range.  No effect for "
                                  "net/gross or 1 segment.  Defaulted per_segment "
                                  "until 22 Sep 2026, when it followed Sixes.",
                    )
    extra_rabbits = models.BooleanField(
                        default=False,
                        help_text="ACCUMULATE ONLY.  When a leg is decided early "
                                  "(the holder's lead exceeds the holes left), the "
                                  "next leg starts on the very next hole and any "
                                  "leftover holes start a fresh 'extra' rabbit "
                                  "(loose) — up to two.  A rabbit that runs a "
                                  "single hole is worth half the stake.  No effect "
                                  "in stop-after-one mode.",
                    )
    carry         = models.BooleanField(
                        default=False,
                        help_text="A rabbit that ends LOOSE carries its stake "
                                  "into the next one, so the next holder wins "
                                  "that stake plus everything carried in. "
                                  "Without it a loose rabbit simply pays "
                                  "nothing. Carries accumulate across "
                                  "consecutive loose rabbits; a loose LAST "
                                  "rabbit has nothing to carry into, so that "
                                  "stake is never won. Off by default — it "
                                  "changes what every later rabbit is worth.",
                    )
    created_at    = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"Rabbit — Group {self.foursome.group_number}"


class RabbitHoleResult(models.Model):
    """
    Calculated per-hole state for a RabbitGame.  One row per hole that has
    a gross score for all three real players.

    winner:  the outright hole winner (strictly lowest score), or null on a
             tie for low.
    holder:  who holds the rabbit *after* this hole, or null if it's loose.
    lead:    the holder's lead after this hole (0 when loose).
    event:   what happened — 'grab' (caught a loose rabbit), 'extend'
             (rabbit won, lead grew), 'held' (rabbit held, no lead change),
             'beaten' (rabbit lost a hole, lead dropped but still held),
             'freed' (rabbit's lead hit 0 → loose), 'tie' / 'none'
             (no change).
    """
    GRAB   = 'grab'
    EXTEND = 'extend'
    HELD   = 'held'
    BEATEN = 'beaten'
    FREED  = 'freed'
    TIE    = 'tie'
    NONE   = 'none'
    EVENT_CHOICES = [
        (GRAB, 'Grabbed'), (EXTEND, 'Extended'), (HELD, 'Held'),
        (BEATEN, 'Beaten'), (FREED, 'Freed'), (TIE, 'Tie'), (NONE, 'None'),
    ]

    game        = models.ForeignKey(
                    RabbitGame, on_delete=models.CASCADE,
                    related_name='hole_results',
                )
    hole_number = models.PositiveSmallIntegerField(
                    validators=[MinValueValidator(1), MaxValueValidator(18)]
                )
    segment     = models.PositiveSmallIntegerField(default=1)
    winner      = models.ForeignKey(
                    Player, on_delete=models.SET_NULL, null=True, blank=True,
                    related_name='rabbit_holes_won',
                )
    holder      = models.ForeignKey(
                    Player, on_delete=models.SET_NULL, null=True, blank=True,
                    related_name='rabbit_holes_held',
                )
    lead        = models.PositiveSmallIntegerField(default=0)
    event       = models.CharField(
                    max_length=10, choices=EVENT_CHOICES, default=NONE,
                )

    class Meta:
        unique_together = ('game', 'hole_number')
        ordering        = ['hole_number']

    def __str__(self):
        h = self.holder.short_name if self.holder else 'loose'
        return f"Hole {self.hole_number} — rabbit: {h} (+{self.lead})"


# ---------------------------------------------------------------------------
# HONORS (side-game-only carry-token points game)
# ---------------------------------------------------------------------------

class HonorsGame(models.Model):
    """
    The Honors side game for one Foursome (2–4 real players; phantoms
    ignored).  A single carry token — "the honor" — passes to whoever wins
    a hole outright (strictly lowest score-to-compare, no tie).  The holder
    keeps it until another player wins a hole outright; a tied hole never
    beats the holder ("a tie doesn't beat you").  Each hole a player is
    holding the honor they score 1 point, so a player's points = the number
    of holes they held the honor.

    Always a SIDE game (never a primary) — it's a leaderboard overlay
    derived from the entered scores, like Skins/Stableford in their side
    role.  It does not affect score entry.

    handicap_mode / net_percent are stored per-game so the honor travels
    with its own handicap policy: Net (with percentage), Gross, and
    Strokes-Off-Low.

    Settlement uses the shared wager engine (services.wager) on the point
    totals — ``bet_unit`` (the round stake) is the value of one point:
      * pool                  — everyone antes bet_unit; the pot splits by
                                share of points (PROPORTIONAL). Entry is the cap.
      * per_point + 'average' — settle vs the field average (VS_AVERAGE).
                                This is the default.
      * per_point + 'all'     — pay everyone above you (PAY_ABOVE).
      * per_point + 'first'   — only the leader collects (PAY_WINNER).
    """
    foursome            = models.OneToOneField(
                            Foursome, on_delete=models.CASCADE,
                            related_name='honors_game',
                        )
    status              = models.CharField(
                            max_length=20,
                            choices=MatchStatus.choices,
                            default=MatchStatus.PENDING,
                        )
    handicap_mode       = models.CharField(
                            max_length=20,
                            choices=HandicapMode.choices,
                            default=HandicapMode.NET,
                            help_text="How per-hole scores are adjusted for ranking.",
                        )
    net_percent         = models.PositiveSmallIntegerField(
                            default=100,
                            validators=[MinValueValidator(0), MaxValueValidator(200)],
                            help_text="Percentage of playing handicap applied when "
                                      "handicap_mode='net'.",
                        )
    # Honors is always a side game, so the round's bet_unit is never its own.
    stake          = models.DecimalField(
                        max_digits=8, decimal_places=2, null=True, blank=True,
                        help_text="$ per point; null = the round's bet_unit "
                                  "(rounds set up before this existed).")
    loss_cap            = models.DecimalField(
                            max_digits=8, decimal_places=2,
                            null=True, blank=True,
                            help_text=(
                                "Optional per-side loss cap (one table-wide value "
                                "applied per player). Null = uncapped. When set, "
                                "losers clip at the cap and winners are reduced "
                                "pro-rata — see services.wager.settle()."
                            ),
                        )
    PAYOUT_STYLES   = [('pool', 'Pool'), ('per_point', 'Per point')]
    payout_style    = models.CharField(max_length=12, choices=PAYOUT_STYLES,
                                       default='per_point')
    PER_POINT_MODES = [
        ('average', 'Settle vs the field average'),
        ('all',     'Pay everyone above you'),
        ('first',   'Pay the leader'),
    ]
    per_point_mode  = models.CharField(max_length=8, choices=PER_POINT_MODES,
                                       default='average')
    # Subset side game: which real players are IN the honors game.  Empty list
    # = all real players in the foursome (backward compatible).  A non-empty
    # subset restricts who competes for the honor AND who settles — mirrors
    # SkinsGame.participant_player_ids (docs/parallel-games.md).
    participant_player_ids = models.JSONField(default=list, blank=True)
    created_at          = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"Honors — Group {self.foursome.group_number}"


class HonorsHoleResult(models.Model):
    """
    Calculated per-hole state for a HonorsGame.  One row per hole that has
    a gross score for every real player.

    winner:  the outright hole winner (strictly lowest score), or null on a
             tie for low.
    holder:  who holds the honor *after* this hole, or null if it's loose
             (nobody has won a hole outright yet).  The holder scores 1 point
             for this hole.
    """
    game        = models.ForeignKey(
                    HonorsGame, on_delete=models.CASCADE,
                    related_name='hole_results',
                )
    hole_number = models.PositiveSmallIntegerField(
                    validators=[MinValueValidator(1), MaxValueValidator(18)]
                )
    winner      = models.ForeignKey(
                    Player, on_delete=models.SET_NULL, null=True, blank=True,
                    related_name='honors_holes_won',
                )
    holder      = models.ForeignKey(
                    Player, on_delete=models.SET_NULL, null=True, blank=True,
                    related_name='honors_holes_held',
                )

    class Meta:
        unique_together = ('game', 'hole_number')
        ordering        = ['hole_number']

    def __str__(self):
        h = self.holder.short_name if self.holder else 'loose'
        return f"Hole {self.hole_number} — honor: {h}"


# ---------------------------------------------------------------------------
# MULTI-FOURSOME SKINS (Round-scoped, pooled across every participating group)
# ---------------------------------------------------------------------------

class MultiSkinsGame(models.Model):
    """
    Round-level skins pool that crosses foursomes.  Each player opts in
    individually; the roster is explicit (not the union of every
    foursome's roster).  Lowest score on a hole wins 1 skin; any tie
    kills the skin.  No carryover, no junk — intentionally simple.

    Settlement: pool = bet_unit × participants; payout is proportional
    to skins won.  Players with zero skins receive nothing.
    """
    round           = models.OneToOneField(
                        Round, on_delete=models.CASCADE,
                        related_name='multi_skins_game',
                    )
    # Lock-screen push events already sent (`services.live_activity_multi_
    # skins_push`). NULL until the first score is pushed: a baseline.
    announced       = models.JSONField(
                        null=True, blank=True, default=None,
                        help_text="Lock-screen push events already sent.",
                    )
    status          = models.CharField(
                        max_length=20,
                        choices=MatchStatus.choices,
                        default=MatchStatus.PENDING,
                    )
    handicap_mode   = models.CharField(
                        max_length=20,
                        choices=HandicapMode.choices,
                        default=HandicapMode.NET,
                        help_text="How per-hole scores are adjusted for ranking.",
                    )
    net_percent     = models.PositiveSmallIntegerField(
                        default=100,
                        validators=[MinValueValidator(0), MaxValueValidator(200)],
                        help_text="Percentage of playing handicap applied when "
                                  "handicap_mode='net'.",
                    )
    bet_unit        = models.DecimalField(
                        max_digits=6, decimal_places=2, default=10.00,
                        help_text="Dollar entry fee per participating player.",
                    )
    # ── Skin validation (services/skin_rules.py) ─────────────────────────
    # A skin cannot be won with a bad hole however many strokes you get, and
    # a natural birdie can outrank a manufactured one.  Both default OFF, so
    # every existing game keeps playing plain skins.
    skin_minimum    = models.CharField(
                        max_length=10, choices=SKIN_MINIMUM_CHOICES,
                        default=MIN_NONE,
                        help_text='Lowest score that can win a skin: no '
                                  'minimum, net par or better, or gross par '
                                  'or better (stricter — a net par made off '
                                  'a stroke is a gross bogey and fails).')
    birdie_steal    = models.BooleanField(
                        default=False,
                        help_text='A gross birdie or better beats any net '
                                  'score: if anybody makes one, only those '
                                  'players can win the hole.')
    participants    = models.ManyToManyField(
                        Player,
                        related_name='multi_skins_games',
                        help_text="Players who paid into this pool. A player "
                                  "may belong to any foursome in this round.",
                    )
    created_at      = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"Multi-Skins — Round {self.round_id}"


class MultiSkinsHoleResult(models.Model):
    """
    Calculated per-hole outcome for a MultiSkinsGame.  One row per hole
    for which every participant has submitted a gross score.

    winner: the player with the unique lowest score.  None when the
            best score is tied (skin dies).
    """
    game            = models.ForeignKey(
                        MultiSkinsGame, on_delete=models.CASCADE,
                        related_name='hole_results',
                    )
    hole_number     = models.PositiveSmallIntegerField(
                        validators=[MinValueValidator(1), MaxValueValidator(18)]
                    )
    winner          = models.ForeignKey(
                        Player, on_delete=models.SET_NULL,
                        null=True, blank=True,
                        related_name='multi_skins_holes_won',
                    )

    class Meta:
        unique_together = ('game', 'hole_number')
        ordering        = ['hole_number']

    def __str__(self):
        if self.winner:
            return f"Hole {self.hole_number} — {self.winner.name}"
        return f"Hole {self.hole_number} — dead"


class MultiSkinsLinkedRound(models.Model):
    """
    A foursome round LINKED into a cross-round Multi-Group Skins pool
    (docs/multi-skins-cross-round.md).

    The pool is anchored on a host round's `MultiSkinsGame`; other foursome
    rounds attach here so their gross scores feed the shared pool.  Which
    players in the linked round contribute is NOT stored — it is the
    phone-matched overlap of the pool roster with the round's players,
    resolved at scoring time.  The link record itself is the standing
    read grant for the linked round's scores (possible cross-account).

    Same-course + ≥1-overlap are enforced at creation (join endpoint).
    """
    game        = models.ForeignKey(
                    MultiSkinsGame, on_delete=models.CASCADE,
                    related_name='linked_rounds',
                )
    round       = models.ForeignKey(
                    Round, on_delete=models.CASCADE,
                    related_name='linked_skins_pools',
                    help_text="A round whose scores feed this pool.",
                )
    linked_by   = models.ForeignKey(
                    Player, on_delete=models.SET_NULL,
                    null=True, blank=True,
                    related_name='+',
                    help_text="Player who linked this round to the pool.",
                )
    created_at  = models.DateTimeField(auto_now_add=True)

    class Meta:
        unique_together = ('game', 'round')

    def __str__(self):
        return f"Pool R{self.game.round_id} ← Round {self.round_id}"


# ---------------------------------------------------------------------------
# NASSAU (9-9-18 fixed-team best ball match play with auto-press)
# ---------------------------------------------------------------------------

NASSAU_RESULT_CHOICES = [
    ('team1',  'Team 1'),
    ('team2',  'Team 2'),
    ('halved', 'Halved'),
]

NASSAU_PRESS_MODE_CHOICES = [
    ('none',   'No presses'),
    ('manual', 'Manual — losing team calls it, winning team must accept'),
    ('auto',   'Auto at 2-down'),
    ('both',   'Manual + auto at 2-down'),
]

NASSAU_PRESS_TYPE_CHOICES = [
    ('manual', 'Manual'),
    ('auto',   'Auto'),
]

NASSAU_VARIANT_CHOICES = [
    ('none',         'Standard Nassau'),
    ('tiebreak_2nd', '2nd-Ball Tie-Break'),
    ('claremont',    'Claremont'),
]

NASSAU_PRESS_SIDE_CHOICES = [
    ('top',    'Top (best-ball Nassau)'),
    ('bottom', 'Bottom (Claremont 2-pt game)'),
]


class NassauGame(models.Model):
    """
    The Nassau game for one Foursome. Teams are fixed for all 18 holes.

    Three simultaneous bets each worth Round.bet_unit:
      - Front 9  (holes 1–9)
      - Back 9   (holes 10–18)
      - Overall  (all 18)

    Tied 9-hole bets are a push — no money changes hands for that segment.

    Press bets:
      - press_unit: explicit dollar amount per press (separate from bet_unit)
      - press_mode: none / manual / auto / both
        Manual presses: losing team calls it any time; winning team must accept
        (cannot decline).  Auto presses: fire automatically when the losing
        team falls 2 holes down within a nine.  Both modes can coexist.

    Handicap modes: net (with net_percent allowance), gross, strokes_off_low.

    Variants:
      none         — standard Nassau (default)
      tiebreak_2nd — when best balls tie, 2nd best ball breaks the tie
                     (foursomes only; 2-player games ignore this)
      claremont    — adds a simultaneous 2-point game (bottom bet):
                       Point 1 per hole = best ball
                       Point 2 per hole = 2nd best ball
                     Bottom also runs front9/back9/overall with its own
                     independent presses firing at ±2 bottom-points down.

    front9_result / back9_result / overall_result: set when each top bet concludes.
    bottom_front9_result / bottom_back9_result / bottom_overall_result:
        Claremont only — set when each bottom bet concludes.
    """
    # A foursome can hold MORE THAN ONE Nassau-family match at once — e.g. a
    # team Nassau AND a Singles Match with different teams (the "Larry case").
    # Each match is one row, discriminated by game_type; at most one row per
    # (foursome, game_type).  game_type is the same slug carried in
    # Round.active_games: 'nassau', 'nassau_nine', or 'match_18'.
    foursome            = models.ForeignKey(Foursome, on_delete=models.CASCADE, related_name='nassau_games')
    game_type           = models.CharField(
                            max_length=20,
                            choices=[
                                (GameType.NASSAU,      'Nassau'),
                                (GameType.NASSAU_NINE, 'Nassau Nine'),
                                (GameType.MATCH_18,    'Singles Match'),
                                # Internal child slots for a Triple Nassau — one
                                # 1v1 Nassau per pair (P·D / P·S / D·S).  Grouped
                                # by the triple_game FK; never a Round.active_games
                                # slug on their own (that's 'triple_nassau').
                                ('triple_1',           'Triple Nassau — match 1'),
                                ('triple_2',           'Triple Nassau — match 2'),
                                ('triple_3',           'Triple Nassau — match 3'),
                                # Annandale Friday's three better-ball
                                # Nassaus, grouped by the annandale_game FK.
                                ('af_1',               'Annandale Friday — match 1'),
                                ('af_2',               'Annandale Friday — match 2'),
                                ('af_3',               'Annandale Friday — match 3'),
                            ],
                            default=GameType.NASSAU,
                            help_text="Which Nassau-family match this row is; "
                                      "matches the Round.active_games slug.",
                        )
    # Set only on the three child matches of a Triple Nassau — links them to
    # their container so they're scored/settled as a group and handicapped on
    # their own pair.  Null for a standalone Nassau / Singles Match.
    triple_game         = models.ForeignKey(
                            'TripleNassauGame', on_delete=models.CASCADE,
                            null=True, blank=True, related_name='matches',
                        )
    # Set only on the three child matches of an Annandale Friday. Null
    # everywhere else.
    annandale_game      = models.ForeignKey(
                            'AnnandaleFridayGame', on_delete=models.CASCADE,
                            null=True, blank=True, related_name='matches',
                        )
    # Lock-screen push events already sent (Nassau Nine only) — press and
    # close-out keys (`services.live_activity_nassau_nine_push`). NULL until
    # the first score is pushed, which takes a baseline, not a backlog.
    announced           = models.JSONField(
                            null=True, blank=True, default=None,
                            help_text="Lock-screen push events already sent.",
                        )
    handicap_mode       = models.CharField(
                            max_length=20,
                            choices=HandicapMode.choices,
                            default=HandicapMode.NET,
                            help_text="How individual scores are adjusted before best-ball comparison.",
                        )
    net_percent         = models.PositiveSmallIntegerField(
                            default=100,
                            validators=[MinValueValidator(0), MaxValueValidator(200)],
                            help_text="Percentage of playing handicap applied when handicap_mode='net'.",
                        )
    press_mode          = models.CharField(
                            max_length=10,
                            choices=NASSAU_PRESS_MODE_CHOICES,
                            default='none',
                        )
    press_unit          = models.DecimalField(
                            max_digits=8, decimal_places=2, default='0.00',
                            help_text="Dollar amount per press bet (separate from Round.bet_unit).",
                        )
    # Optional per-side loss cap. Only meaningful once the match can escalate
    # (presses or Claremont); with neither, max loss is a fixed bet_unit × 3 so
    # no cap is needed. With 2 sides the cap is a simple clamp of the net total
    # to ±cap, and it also gates pressing (a side at the cap can't press —
    # see calculate_nassau / add_manual_press). Null = uncapped.
    loss_cap            = models.DecimalField(
                            max_digits=8, decimal_places=2, null=True, blank=True,
                            help_text="Per-side loss cap (presses/Claremont only); "
                                      "null = uncapped.",
                        )
    variant             = models.CharField(
                            max_length=20,
                            choices=NASSAU_VARIANT_CHOICES,
                            default='none',
                            help_text="Game variant: standard, 2nd-ball tie-break, or Claremont.",
                        )
    # Which of the three bets are live. Turning Front and Back off leaves an
    # Overall-only game — i.e. a straight 18-hole match.
    play_front          = models.BooleanField(default=True)
    play_back           = models.BooleanField(default=True)
    play_overall        = models.BooleanField(default=True)
    # "Nassau Nine": treat every hole PLAYED as one match segment (no front/back
    # split), so a single match + its presses run over the whole (often 9-hole)
    # round. The match is carried on the 'front' bet; back/overall are unused.
    single_match        = models.BooleanField(default=False)
    # Top (standard Nassau) results
    front9_result       = models.CharField(max_length=10, choices=NASSAU_RESULT_CHOICES, null=True, blank=True)
    back9_result        = models.CharField(max_length=10, choices=NASSAU_RESULT_CHOICES, null=True, blank=True)
    overall_result      = models.CharField(max_length=10, choices=NASSAU_RESULT_CHOICES, null=True, blank=True)
    # Bottom (Claremont) results — null when variant != 'claremont'
    bottom_front9_result  = models.CharField(max_length=10, choices=NASSAU_RESULT_CHOICES, null=True, blank=True)
    bottom_back9_result   = models.CharField(max_length=10, choices=NASSAU_RESULT_CHOICES, null=True, blank=True)
    bottom_overall_result = models.CharField(max_length=10, choices=NASSAU_RESULT_CHOICES, null=True, blank=True)
    status              = models.CharField(max_length=20, choices=MatchStatus.choices, default=MatchStatus.PENDING)

    class Meta:
        # At most one match of each type per foursome (a team Nassau + a Singles
        # Match can coexist; two team Nassaus cannot).
        unique_together = ('foursome', 'game_type')

    def __str__(self):
        return f"{self.get_game_type_display()} — Group {self.foursome.group_number}"


class TripleNassauGame(models.Model):
    """
    Container for a Triple Nassau — three players, three simultaneous 1-v-1
    Nassaus (a round-robin) driven by one setup.

    The three matches are ordinary child ``NassauGame`` rows (game_type
    triple_1/2/3, linked by ``NassauGame.triple_game``), so the whole per-match
    Nassau engine — Front 9 / Back 9 / Overall, presses, close-out, loss cap —
    is reused as-is.  What differs is handicap (each match is allocated on its
    OWN pair, not the field low) and settlement (each player's two matches are
    netted).  Config (handicap mode, net %, stake, press rule, loss cap) is the
    same across all three and stored on each child.

    ``player_order`` is the roster in display order (the three colour-coded
    players); the pairings are the three combinations of it.

    status rolls up from the child matches:
        pending     — no holes scored yet
        in_progress — at least one hole scored
        complete    — all three matches through 18 holes
    """
    foursome     = models.ForeignKey(
                       Foursome, on_delete=models.CASCADE,
                       related_name='triple_nassau_games',
                   )
    player_order = models.JSONField(
                       default=list,
                       help_text="Player PKs in display order (3 entries).",
                   )
    status       = models.CharField(
                       max_length=20, choices=MatchStatus.choices,
                       default=MatchStatus.PENDING,
                   )
    created_at   = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"Triple Nassau — Group {self.foursome.group_number}"


class AnnandaleFridayGame(models.Model):
    """
    Container for an Annandale Friday — one group of 5 or 6 on one card,
    split into teams that make three better-ball Nassaus.

    ``teams`` is the split in display order, a list of player-id lists:
    three pairs for six golfers, or a pair and a three for five. The three
    matches are derived from it (``services.annandale_friday.matches_for``)
    and stored as ordinary child ``NassauGame`` rows (af_1/2/3), so the whole
    Nassau engine — presses, close-out, Claremont, loss cap — is reused.

    Unlike Triple Nassau the handicap is the FIELD's: off the low man of the
    whole group, so a golfer takes the same strokes into every match.
    Settlement nets each golfer's matches (two each, or all three for the
    pair in a five).
    """
    foursome   = models.OneToOneField(
                     Foursome, on_delete=models.CASCADE,
                     related_name='annandale_friday_game',
                 )
    teams      = models.JSONField(
                     default=list,
                     help_text="Player PKs per team, in display order.",
                 )
    status     = models.CharField(
                     max_length=20, choices=MatchStatus.choices,
                     default=MatchStatus.PENDING,
                 )
    # The lock-screen pushes already sent — press and close-out keys
    # (`services.live_activity_annandale_push`). NULL until the first score
    # is pushed, which takes a baseline rather than announcing a backlog.
    announced  = models.JSONField(
                     null=True, blank=True, default=None,
                     help_text="Lock-screen push events already sent.",
                 )
    created_at = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"Annandale Friday — Group {self.foursome.group_number}"


class NassauTeam(models.Model):
    """
    One of the two teams in a NassauGame.
    team_number: 1 or 2.
    Players are assigned once and fixed for the whole round.
    """
    game                = models.ForeignKey(NassauGame, on_delete=models.CASCADE, related_name='teams')
    players             = models.ManyToManyField(Player, related_name='nassau_teams')
    team_number         = models.PositiveSmallIntegerField()   # 1 or 2

    def __str__(self):
        return f"Team {self.team_number} — {self.game}"


class NassauHoleScore(models.Model):
    """
    Best ball score for each team on each hole of a NassauGame.
    winner: 'team1', 'team2', or 'halved'. Null if not yet played.
    front9_up_after / back9_up_after / overall_up_after track top-bet margins.

    Variant fields (null when variant == 'none'):
      team1_2nd_net / team2_2nd_net:
          Second-best adjusted score per team.  Set for 'tiebreak_2nd' and
          'claremont'; null for standard Nassau or 2-player matches.
      bottom_delta:
          Net bottom points earned by team1 on this hole: +2, +1, 0, -1, -2.
          Claremont only.
      bottom_front9_up_after / bottom_back9_up_after / bottom_overall_up_after:
          Running bottom-points margin.  Claremont only.
    """
    game                = models.ForeignKey(NassauGame, on_delete=models.CASCADE, related_name='hole_scores')
    hole_number         = models.PositiveSmallIntegerField()
    team1_best_net      = models.SmallIntegerField(null=True, blank=True)
    team2_best_net      = models.SmallIntegerField(null=True, blank=True)
    winner              = models.CharField(max_length=10, choices=NASSAU_RESULT_CHOICES, null=True, blank=True)
    # Running top margins within each nine
    front9_up_after     = models.SmallIntegerField(
                            null=True, blank=True,
                            help_text="Running front-9 margin after this hole (holes 1-9 only)."
                        )
    back9_up_after      = models.SmallIntegerField(
                            null=True, blank=True,
                            help_text="Running back-9 margin after this hole (holes 10-18 only)."
                        )
    overall_up_after    = models.SmallIntegerField(
                            null=True, blank=True,
                            help_text="Running overall margin after this hole (all 18)."
                        )
    # 2nd-ball fields (tiebreak_2nd + claremont variants only)
    team1_2nd_net       = models.SmallIntegerField(null=True, blank=True)
    team2_2nd_net       = models.SmallIntegerField(null=True, blank=True)
    # Claremont bottom fields
    bottom_delta        = models.SmallIntegerField(
                            null=True, blank=True,
                            help_text="Net bottom points for team1 this hole: +2..−2. Claremont only."
                        )
    bottom_front9_up_after    = models.SmallIntegerField(null=True, blank=True)
    bottom_back9_up_after     = models.SmallIntegerField(null=True, blank=True)
    bottom_overall_up_after   = models.SmallIntegerField(null=True, blank=True)

    class Meta:
        unique_together = ('game', 'hole_number')
        ordering = ['hole_number']

    def __str__(self):
        return f"Hole {self.hole_number} — {self.game}"


class NassauPress(models.Model):
    """
    A press bet within a NassauGame — either auto-triggered or manually called.

    nine:             'front' (holes 1-9) or 'back' (holes 10-18)
    side:             'top'    — standard best-ball Nassau press
                      'bottom' — Claremont 2-pt game press (fires at ±2 pts down)
    press_type:       'auto' (2-down trigger) or 'manual' (losing team)
    triggered_on_hole: hole after which the press was called
    start_hole:       first hole counted in this press
    end_hole:         last hole of that nine (9 for front, 18 for back)
    result:           set when the press concludes (None while active)
    holes_up:         final margin: +ve = team1 won.  For bottom presses this
                      is the net bottom-points margin (not hole count).
    """
    game                = models.ForeignKey(NassauGame, on_delete=models.CASCADE, related_name='presses')
    nine                = models.CharField(
                            max_length=5,
                            choices=[('front', 'Front 9'), ('back', 'Back 9')]
                        )
    side                = models.CharField(
                            max_length=10,
                            choices=NASSAU_PRESS_SIDE_CHOICES,
                            default='top',
                            help_text="'top' = Nassau best-ball press; 'bottom' = Claremont 2-pt press.",
                        )
    press_type          = models.CharField(
                            max_length=10,
                            choices=NASSAU_PRESS_TYPE_CHOICES,
                            default='auto',
                        )
    triggered_on_hole   = models.PositiveSmallIntegerField()
    start_hole          = models.PositiveSmallIntegerField()
    end_hole            = models.PositiveSmallIntegerField()
    result              = models.CharField(max_length=10, choices=NASSAU_RESULT_CHOICES, null=True, blank=True)
    holes_up            = models.SmallIntegerField(
                            null=True, blank=True,
                            help_text="Final margin of this press: +ve = team1 won."
                        )

    class Meta:
        ordering = ['side', 'triggered_on_hole']

    def __str__(self):
        return (
            f"{self.get_press_type_display()} {self.side} press "
            f"hole {self.triggered_on_hole} ({self.nine}) — {self.game}"
        )


# ---------------------------------------------------------------------------
# IRISH RUMBLE (all foursomes vs each other, best N balls per segment)
# ---------------------------------------------------------------------------

class IrishRumbleConfig(models.Model):
    """
    Defines the Irish Rumble structure for a round.

    The `variant` field selects one of four named scoring patterns; the
    `segments` JSON is derived from the variant + course pars at setup
    time and stored verbatim so the scoring code stays variant-agnostic.

    Variants:
      * classic         — H1-6:1, H7-12:2, H13-17:3, H18:4 (original)
      * arizona_shuffle — H1-3:1, H4-6:2, H7-9:3, H10-12:1, H13-15:2, H16-18:3
      * shuffle         — Par-driven: P3→3 balls, P4→2 balls, P5→1 ball
      * custom          — TD picks per-hole balls-to-count (1-4)

    `custom_balls` stores the TD's 18-element list for the custom variant;
    it's null/empty for the named variants (segments are computed from
    variant + par at save time).

    For a 3-some foursome, balls_to_count is automatically capped at
    the number of real players in that group (phantom excluded from count).

    A double-bogey cap (max 2 over par per hole) is always applied before
    taking the best-N scores — this is the Stableford-style damage limiter.

    For strokes_off mode, the low handicap reference is the lowest
    playing_handicap across ALL foursomes in the round (not just within
    each group), so every player competes from the same baseline.
    """
    VARIANT_CHOICES = (
        ('classic',         'Classic'),
        ('arizona_shuffle', 'Arizona Shuffle'),
        ('shuffle',         'Shuffle (par-based)'),
        ('custom',          'Custom (per-hole)'),
    )

    round               = models.OneToOneField(Round, on_delete=models.CASCADE, related_name='irish_rumble_config')
    variant             = models.CharField(
                            max_length=20,
                            choices=VARIANT_CHOICES,
                            default='classic',
                            help_text=(
                                "Scoring pattern.  The segments JSON below is "
                                "derived from variant + course par at setup."
                            ),
                        )
    custom_balls        = models.JSONField(
                            null=True, blank=True,
                            help_text=(
                                "Custom variant: 18-element list of per-hole "
                                "balls-to-count (1-4 each).  Null for named variants."
                            ),
                        )
    handicap_mode       = models.CharField(
                            max_length=20,
                            choices=HandicapMode.choices,
                            default=HandicapMode.NET,
                        )
    net_percent         = models.PositiveSmallIntegerField(
                            default=100,
                            help_text="Percentage of playing handicap applied when handicap_mode='net'.",
                        )
    entry_fee           = models.DecimalField(
                            max_digits=8, decimal_places=2, default=0.00,
                            help_text="Entry fee per foursome; total pool = entry_fee × num_foursomes.",
                        )
    payouts             = models.JSONField(
                            default=list,
                            help_text=(
                                "Payout per finishing place. "
                                "Example: [{'place': 1, 'amount': 60.00}, "
                                "{'place': 2, 'amount': 30.00}]"
                            ),
                        )
    segments            = models.JSONField(
                            help_text="List of segment dicts with start_hole, end_hole, balls_to_count."
                        )

    def balls_for_group(self, segment_index, player_count):
        """
        Returns actual balls to count for a group, capped by real player count.
        segment_index is 0-based.
        """
        configured = self.segments[segment_index]['balls_to_count']
        return min(configured, player_count)

    def __str__(self):
        return f"Irish Rumble config — {self.round}"


class HotSpotConfig(models.Model):
    """
    Hot Spot for a round: one ANCHOR per hole whose score always counts, plus
    the best net of the other three.

    Shares Irish Rumble's engine (``_build_ir_score_index`` for handicap and
    the cap, ``ensure_irish_rumble_phantom`` for the borrowed 4th) and Rumble's
    money model verbatim — a field pool paid to the winning GROUP and split
    among its REAL golfers.  What is NOT shared is the per-hole selection, and
    that is the game: Rumble takes the best N of four, Hot Spot takes one named
    golfer plus the best of the rest.

    The anchor ORDER is not here.  It belongs to each group, who set it on the
    first tee, so it lives on ``Foursome.hot_spot_order``.

    The cap is a RULE, not a setting (the handoff: "every score is capped at
    net double bogey ... including the anchor's"), so the service passes
    ``force_cap=True`` the way Better Ball and individual play do, rather than
    reading ``Round.net_max_double_bogey``.  Without it the whole point of the
    format — that a blow-up from the anchor has to be carried — would be
    unbounded, and one hole would decide the field.
    """
    SCORING_CHOICES = (
        ('to_par',     'Strokes to par'),
        ('stableford', 'Stableford'),
    )
    # What happens over the last two holes, which do not divide by four.
    #   keep_rotating   — the rotation just carries on, so the first two
    #                     golfers in the order anchor five holes and the other
    #                     two anchor four.
    #   best_2          — no anchor; the best two nets count.
    #   three_then_four — no anchor; three count on the 17th and all four on
    #                     the 18th, which is how Rumble finishes.
    FINISH_CHOICES = (
        ('keep_rotating',   'Keep rotating'),
        ('best_2',          'Best 2'),
        ('three_then_four', '3 then 4'),
    )

    round           = models.OneToOneField(
                        Round, on_delete=models.CASCADE,
                        related_name='hot_spot_config')
    scoring         = models.CharField(
                        max_length=12, choices=SCORING_CHOICES, default='to_par')
    handicap_mode   = models.CharField(
                        max_length=20, choices=HandicapMode.choices,
                        default=HandicapMode.NET,
                        help_text="Net or gross only — there is no low golfer "
                                  "to play strokes off against a whole field.")
    net_percent     = models.PositiveSmallIntegerField(
                        default=85,
                        help_text="Allowance applied to the playing handicap. "
                                  "85% by default, as the handoff specifies; "
                                  "the setup slider runs 50-130.")
    finish_rule     = models.CharField(
                        max_length=20, choices=FINISH_CHOICES,
                        default='keep_rotating')
    entry_fee       = models.DecimalField(
                        max_digits=8, decimal_places=2, default=0.00,
                        help_text="Entry fee per foursome; pool = fee x groups.")
    payouts         = models.JSONField(
                        default=list,
                        help_text="Payout per finishing place, as Irish Rumble: "
                                  "[{'place': 1, 'amount': 50.00}, ...]")

    def __str__(self):
        return f"Hot Spot config — {self.round}"


class HotSpotResult(models.Model):
    """
    One row per foursome — Hot Spot has no segments, so unlike
    ``IrishRumbleSegmentResult`` there is nothing to key a second dimension on.

    ``total`` is null while the group still has an unscored hole, which is what
    keeps an unfinished group off the ranking rather than at the top of it.
    """
    round       = models.ForeignKey(Round, on_delete=models.CASCADE,
                                    related_name='hot_spot_results')
    foursome    = models.ForeignKey('tournament.Foursome', on_delete=models.CASCADE,
                                    related_name='hot_spot_results')
    total       = models.IntegerField(
                    null=True, blank=True,
                    help_text="Net-to-par under to_par scoring, or total points "
                              "under stableford.  Null until every hole is in.")
    holes_in    = models.PositiveSmallIntegerField(
                    default=0, help_text="Holes fully scored, for the live board.")
    rank        = models.PositiveSmallIntegerField(null=True, blank=True)

    class Meta:
        unique_together = ('round', 'foursome')
        ordering = ('rank', 'foursome__group_number')

    def __str__(self):
        return f"Hot Spot — {self.foursome} = {self.total}"


class IrishRumbleSegmentResult(models.Model):
    """
    The total net score for a Foursome in one Irish Rumble segment.
    score is the sum of the best N net scores across the segment holes.
    rank is set when all foursomes have completed the segment.
    """
    round               = models.ForeignKey(Round, on_delete=models.CASCADE, related_name='irish_rumble_results')
    foursome            = models.ForeignKey(Foursome, on_delete=models.CASCADE, related_name='irish_rumble_results')
    segment_index       = models.PositiveSmallIntegerField()  # 0-based, matches IrishRumbleConfig.segments
    balls_counted       = models.PositiveSmallIntegerField()
    total_net_score     = models.SmallIntegerField(null=True, blank=True)
    rank                = models.PositiveSmallIntegerField(null=True, blank=True)

    class Meta:
        unique_together = ('round', 'foursome', 'segment_index')

    def __str__(self):
        return f"Group {self.foursome.group_number} — Segment {self.segment_index} — {self.total_net_score}"


# ---------------------------------------------------------------------------
# BETTER BALL CONFIG (best N of 4, fixed for all eighteen)
# ---------------------------------------------------------------------------

class BetterBallConfig(models.Model):
    """
    Better Ball for a round — one control, and everything else is a read-back.

    The same competition as Irish Rumble (every group's best N nets ranked
    against the whole field, a pool paid to the winning group) with the count
    **fixed for all eighteen holes**. That single difference is the game:
    Rumble's count moves as the round goes on and the movement is what the
    group plays around; Better Ball's is chosen once and never changes, so a
    group knows on the first tee exactly how many balls it needs all day.

    **Its own row rather than a flag on IrishRumbleConfig.** The side-games
    step toggles each game independently, so a TD can run both — two boards off
    one set of cards, which is a thing events do. One OneToOne row could not
    hold two.

    **No `segments` field.** Rumble stores a derived segment list because its
    count varies by hole and the engine walks a generic list; here the list is
    always one entry spanning the round, so storing it would be storing
    `balls_to_count` twice and inviting the two to disagree. `segments()`
    derives it.

    The net double-bogey cap is a RULE here, not the round's setting — see
    `services.better_ball`.
    """
    round           = models.OneToOneField(
                        Round, on_delete=models.CASCADE,
                        related_name='better_ball_config')
    balls_to_count  = models.PositiveSmallIntegerField(
                        default=2,
                        validators=[MinValueValidator(1), MaxValueValidator(4)],
                        help_text=('Nets counted per group per hole, 1-4. '
                                   'Fixed for all eighteen holes — a count '
                                   'that moves is Irish Rumble.'),
                    )
    # **A field the TD can overwrite, not a label.** The app titles the game
    # from the count and keeps doing so until he types something; after that it
    # stops renaming it, because a name somebody chose should not move when he
    # changes his mind about the count. Blank means "still following the
    # count" — the `Auto` tag on the setup screen is this field being empty.
    name            = models.CharField(
                        max_length=40, blank=True, default='',
                        help_text=('TD-chosen name. Blank = derived from the '
                                   'ball count (see services.better_ball).'),
                    )
    handicap_mode   = models.CharField(
                        max_length=20, choices=HandicapMode.choices,
                        default=HandicapMode.NET)
    # **Set here, not inherited.** Better Ball is the main game, so the
    # allowance is a property of the format rather than something handed down.
    # The default follows the count off the published table
    # (services.team_handicap.SHAMBLE_PCT_BY_BALLS) and stops following once
    # the TD moves it.
    net_percent     = models.PositiveSmallIntegerField(
                        default=85,
                        help_text='Percentage of playing handicap in net mode.')
    entry_fee       = models.DecimalField(
                        max_digits=8, decimal_places=2, default=0.00,
                        help_text='Entry per GOLFER; pool = fee × field size.')
    payouts         = models.JSONField(
                        default=list,
                        help_text=("Payout per finishing place, e.g. "
                                   "[{'place': 1, 'amount': 70.00}]"))

    def segments(self) -> list:
        """The one segment, in the shape Rumble's engine already walks."""
        return [{'start_hole': 1, 'end_hole': 18,
                 'balls_to_count': self.balls_to_count}]

    def display_name(self) -> str:
        from services.better_ball import default_name
        return self.name or default_name(self.balls_to_count)

    def __str__(self):
        return f'Better Ball config — {self.round}'


# ---------------------------------------------------------------------------
# LOW NET ROUND CONFIG (individual low-net game within a round)
# ---------------------------------------------------------------------------

class LowNetRoundConfig(models.Model):
    """
    Configuration for the Low Net individual game within a round.

    A double-bogey cap (max 2 over par per hole) is always applied.
    For strokes_off mode, the low handicap reference is the lowest
    playing_handicap across ALL foursomes in the round.

    payouts is a JSON list defining the payout structure:
        [{"place": 1, "amount": 60.00}, {"place": 2, "amount": 30.00}, ...]
    entry_fee is collected from each player; total pool is distributed
    per the payouts list.
    """
    round               = models.OneToOneField(Round, on_delete=models.CASCADE, related_name='low_net_config')
    handicap_mode       = models.CharField(
                            max_length=20,
                            choices=HandicapMode.choices,
                            default=HandicapMode.NET,
                        )
    net_percent         = models.PositiveSmallIntegerField(
                            default=100,
                            help_text="Percentage of playing handicap applied when handicap_mode='net'.",
                        )
    entry_fee           = models.DecimalField(
                            max_digits=8, decimal_places=2, default=0.00,
                            help_text="Entry fee per player.",
                        )
    payouts             = models.JSONField(
                            default=list,
                            help_text=(
                                "Payout per finishing place. "
                                "Example: [{'place': 1, 'amount': 60.00}, "
                                "{'place': 2, 'amount': 30.00}]"
                            ),
                        )
    excluded_player_ids = models.JSONField(
                            default=list,
                            help_text=(
                                "Player IDs excluded from prize payouts. "
                                "Excluded players still appear in standings "
                                "so their score is visible, but they receive "
                                "no payout."
                            ),
                        )
    participant_player_ids = models.JSONField(
                            default=list,
                            help_text=(
                                "Player IDs actually IN this game (a SUBSET side "
                                "game — e.g. 2 of a 4-some). Empty = all real "
                                "players in the round. excluded_player_ids must "
                                "be a subset of these. See docs/parallel-games.md."
                            ),
                        )

    def __str__(self):
        return f"Low Net config — {self.round}"


class StablefordGame(models.Model):
    """
    Configuration for the casual Stableford game within a round.

    Points are awarded per hole by the player's score relative to par (net or
    gross), via an EDITABLE 6-bucket table. With the standard table
    (5/4/3/2/1/0) Stableford is identical in ranking to low-net-with-a-double-
    bogey-cap; the table is what lets it diverge (e.g. Modified Stableford
    8/5/2/0/-1/-3 rewarding birdies and penalising bogeys, including negatives).

    Money mirrors Low Net: an entry fee per player forms the pool, distributed
    to the top finishers per the `payouts` list; excluded players appear in
    standings but receive nothing.
    """
    round         = models.OneToOneField(
                        Round, on_delete=models.CASCADE,
                        related_name='stableford_config')
    # Net (variable %) or Gross only — Strokes-Off is intentionally not offered.
    handicap_mode = models.CharField(
                        max_length=20, choices=HandicapMode.choices,
                        default=HandicapMode.NET)
    net_percent   = models.PositiveSmallIntegerField(default=100)

    # Editable points table, keyed by score relative to par. Defaults are the
    # standard Stableford values; values may be negative (Modified Stableford).
    pts_albatross = models.SmallIntegerField(default=5)  # -3 or better
    pts_eagle     = models.SmallIntegerField(default=4)  # -2
    pts_birdie    = models.SmallIntegerField(default=3)  # -1
    pts_par       = models.SmallIntegerField(default=2)  #  0
    pts_bogey     = models.SmallIntegerField(default=1)  # +1
    pts_double    = models.SmallIntegerField(default=0)  # +2 or worse

    # Settlement style:
    #   pool      — entry-fee pool split among the top `places` (Low-Net style).
    #   per_point — no pool; each player settles vs every opponent at
    #               per_point_rate × the points margin ("pay everyone above you").
    PAYOUT_STYLES = [('pool', 'Pool (places paid)'), ('per_point', 'Per point')]
    payout_style   = models.CharField(max_length=12, choices=PAYOUT_STYLES,
                                      default='pool')
    per_point_rate = models.DecimalField(
                        max_digits=6, decimal_places=2, default=0.00,
                        help_text="$ per point of margin vs each opponent "
                                  "(per_point style).")
    # per_point settlement (all map to services.wager.settle):
    #   average — STANDARD: settle vs the field average (Points 5-3-1 economics)
    #   all     — pay everyone above you (= n × average; advanced)
    #   first   — only the leader(s) collect the margin (advanced)
    PER_POINT_MODES = [
        ('average', 'Settle vs the field average'),
        ('all',     'Pay everyone above you'),
        ('first',   'Pay first'),
    ]
    per_point_mode = models.CharField(max_length=8, choices=PER_POINT_MODES,
                                      default='average')
    # Optional per-player loss cap (per_point only). Null = uncapped. When set,
    # losers clip at the cap and winners reduce pro-rata (services.wager.settle).
    loss_cap       = models.DecimalField(
                        max_digits=8, decimal_places=2, null=True, blank=True,
                        help_text="Optional per-player loss cap (per_point "
                                  "style); null = uncapped.")

    entry_fee           = models.DecimalField(
                            max_digits=8, decimal_places=2, default=0.00,
                            help_text="Entry fee per player (pool style).")
    payouts             = models.JSONField(
                            default=list,
                            help_text="Payout per finishing place, e.g. "
                                      "[{'place': 1, 'amount': 60}].")
    excluded_player_ids = models.JSONField(default=list)
    # Player IDs actually IN this game (a SUBSET side game). Empty = all real
    # players in the round. excluded_player_ids ⊆ these. docs/parallel-games.md.
    participant_player_ids = models.JSONField(default=list)

    def points_for_diff(self, diff: int) -> int:
        """Stableford points for a net/gross score `diff` strokes over par."""
        if diff <= -3:
            return self.pts_albatross
        return {
            -2: self.pts_eagle,
            -1: self.pts_birdie,
            0:  self.pts_par,
            1:  self.pts_bogey,
        }.get(diff, self.pts_double)

    def __str__(self):
        return f"Stableford config — {self.round}"


class TiltGame(models.Model):
    """
    Configuration for Tilt — a Stableford with a multiplier (No Laying Up).

    The points table is FIXED (16/8/4/2/0/-4) and is not stored; only how the
    score is adjusted for handicap and the pot are configurable. Nothing about
    the multiplier is stored either: it is derived on every read by walking each
    golfer's holes in play order (`services/tilt.py`).

    Money is the standard pool: an entry fee per golfer paid to places, ties
    splitting the places they share, excluded golfers ranked but unpaid.
    """
    round         = models.OneToOneField(
                        Round, on_delete=models.CASCADE,
                        related_name='tilt_config')
    handicap_mode = models.CharField(
                        max_length=20, choices=HandicapMode.choices,
                        default=HandicapMode.NET)
    net_percent   = models.PositiveSmallIntegerField(default=100)
    entry_fee     = models.DecimalField(max_digits=8, decimal_places=2,
                                        default=0.00)
    payouts       = models.JSONField(default=list)
    excluded_player_ids = models.JSONField(default=list, blank=True)

    def __str__(self):
        return f"Tilt config — {self.round}"


class TiltChampionshipConfig(models.Model):
    """
    Tilt as a tournament's scoring method — total Tilt points across the rounds
    that COUNT (best N of M like the Stableford Championship). The points table
    is fixed, and every round starts at x1: nothing carries between rounds.
    Pool-paid on the counting rounds when the last round closes.
    """
    tournament    = models.OneToOneField(
                        'tournament.Tournament', on_delete=models.CASCADE,
                        related_name='tilt_championship_config')
    handicap_mode = models.CharField(
                        max_length=20, choices=HandicapMode.choices,
                        default=HandicapMode.NET)
    net_percent   = models.PositiveSmallIntegerField(default=100)
    entry_fee     = models.DecimalField(max_digits=8, decimal_places=2,
                                        default=0.00)
    payouts       = models.JSONField(default=list)
    excluded_player_ids = models.JSONField(default=list, blank=True)

    def __str__(self):
        return f"Tilt championship config — {self.tournament}"


class ScotchGame(models.Model):
    """
    Six Point Scotch for one foursome — a Fourball worth six points a hole.

    Two fixed sides of two for all 18. Each hole pays: low ball 2, low total 2,
    closest to the pin in regulation 1, a natural birdie 1; a tied category is
    cancelled (to nobody, no carry); one side taking all six is the **Umby** and
    the hole pays 12. A hole settles on the DIFFERENCE and the match is the
    running sum.

    Only SETUP and the two things the app cannot see are stored — which side a
    golfer is on, who was closest, and presses called by hand. Everything else
    (the hole's points, the match, auto presses, the money) is derived on every
    read from the scores, so a corrected score re-derives it all.
    """
    foursome      = models.OneToOneField(
                        Foursome, on_delete=models.CASCADE,
                        related_name='scotch_game')
    # Card-ordered player ids per side.
    side1_ids     = models.JSONField(default=list)
    side2_ids     = models.JSONField(default=list)
    handicap_mode = models.CharField(
                        max_length=20, choices=HandicapMode.choices,
                        default=HandicapMode.STROKES_OFF)
    net_percent   = models.PositiveSmallIntegerField(default=100)
    umby          = models.BooleanField(default=True)
    #: Umbys already announced — NULL until the first push records a baseline.
    announced     = models.JSONField(null=True, blank=True, default=None)
    stake         = models.DecimalField(max_digits=8, decimal_places=2,
                                        default=0)
    PRESS_MODES   = [('off', 'Off'), ('hand', 'By hand'), ('auto', 'Auto')]
    press_mode    = models.CharField(max_length=6, choices=PRESS_MODES,
                                     default='off')
    auto_press_at = models.PositiveSmallIntegerField(default=6)
    #: Twist / Rack — a single-hole press that multiplies that hole's points.
    #: The side leading the match tees off first; the trailing side may twist
    #: (×2) after seeing those shots, and the leader may re-twist (×4).
    twist         = models.BooleanField(default=False)

    def __str__(self):
        return f"Six Point Scotch — {self.foursome}"


class ScotchClosest(models.Model):
    """Who was closest to the pin in regulation on a hole — a golfer, or
    `nobody` (closest of those on the green in regulation: nobody was). No row
    means the hole has not been answered, and an unanswered hole does not
    settle."""
    game        = models.ForeignKey(ScotchGame, on_delete=models.CASCADE,
                                    related_name='closest_picks')
    hole_number = models.PositiveSmallIntegerField()
    player      = models.ForeignKey(Player, null=True, blank=True,
                                    on_delete=models.CASCADE, related_name='+')
    nobody      = models.BooleanField(default=False)

    class Meta:
        constraints = [models.UniqueConstraint(
            fields=['game', 'hole_number'], name='scotch_one_closest_a_hole')]


class ScotchPress(models.Model):
    """A press called BY HAND: a new bet on the points from `start_hole` to the
    last hole, by the side that was behind. Auto presses are never stored —
    they are derived from the scores."""
    game       = models.ForeignKey(ScotchGame, on_delete=models.CASCADE,
                                   related_name='presses')
    side       = models.PositiveSmallIntegerField()   # 1 or 2 — who pressed
    start_hole = models.PositiveSmallIntegerField()
    created    = models.DateTimeField(auto_now_add=True)

    class Meta:
        constraints = [models.UniqueConstraint(
            fields=['game', 'side', 'start_hole'],
            name='scotch_one_press_a_side_a_hole')]


class ScotchTwist(models.Model):
    """A hole that was twisted: level 1 = ×2 (the trailing side twisted),
    level 2 = ×4 (the leading side re-twisted). No row = the hole is ×1. What
    the multiplier does to the points is derived on every read."""
    game        = models.ForeignKey(ScotchGame, on_delete=models.CASCADE,
                                    related_name='twists')
    hole_number = models.PositiveSmallIntegerField()
    level       = models.PositiveSmallIntegerField(default=1)

    class Meta:
        constraints = [models.UniqueConstraint(
            fields=['game', 'hole_number'], name='scotch_one_twist_a_hole')]


class LowNetChampionshipConfig(models.Model):
    """
    Configuration for the Low Net Championship game spanning a full Tournament.

    Mirrors LowNetRoundConfig but scoped to a Tournament instead of a Round.
    The calculator aggregates each player's capped net total across every
    round in the tournament (rounds_to_count = None means all rounds count;
    N-of-M selection is deferred until a future release).

    A double-bogey cap (max 2 over par per hole) is always applied, matching
    the per-round behaviour.

    payouts is a JSON list defining the prize structure:
        [{"place": 1, "amount": 200.00}, {"place": 2, "amount": 100.00}, ...]
    entry_fee is per player; prize_pool = entry_fee × player_count.
    """
    tournament          = models.OneToOneField(
                            'tournament.Tournament',
                            on_delete=models.CASCADE,
                            related_name='low_net_championship_config',
                        )
    handicap_mode       = models.CharField(
                            max_length=20,
                            choices=HandicapMode.choices,
                            default=HandicapMode.NET,
                        )
    net_percent         = models.PositiveSmallIntegerField(
                            default=100,
                            help_text="Percentage of playing handicap applied when handicap_mode='net'.",
                        )
    entry_fee           = models.DecimalField(
                            max_digits=8, decimal_places=2, default=0.00,
                            help_text="Per-player entry fee.",
                        )
    payouts             = models.JSONField(
                            default=list,
                            help_text=(
                                "Payout per finishing place. "
                                "Example: [{'place': 1, 'amount': 200.00}, "
                                "{'place': 2, 'amount': 100.00}]"
                            ),
                        )
    # Golfers who are RANKED but cannot be paid — a guest, or somebody whose
    # index nobody knows and who is therefore playing for the card rather than
    # the money. They keep their place on the board, so their scores are visible
    # and honest; the prize ranking is recomputed over the eligible alone, so
    # the golfer behind an excluded man moves UP a paid place rather than that
    # place going unclaimed. Mirrors LowNetRoundConfig and the Stableford
    # configs, which have had this from the start.
    excluded_player_ids = models.JSONField(default=list, blank=True)

    def __str__(self):
        return f"Low Net Championship config — {self.tournament}"


class StablefordChampionshipConfig(models.Model):
    """
    Configuration for the Stableford Championship — total Stableford points
    accumulated across every round of a Tournament (all rounds count; N-of-M
    is deferred, matching the Low Net Championship). Mirrors the casual
    StablefordGame's scoring (editable 6-bucket table, Net% or Gross) but is
    scoped to the Tournament and is pool-paid (entry_fee + payouts).
    """
    tournament    = models.OneToOneField(
                        'tournament.Tournament', on_delete=models.CASCADE,
                        related_name='stableford_championship_config')
    handicap_mode = models.CharField(max_length=20, choices=HandicapMode.choices,
                                     default=HandicapMode.NET)
    net_percent   = models.PositiveSmallIntegerField(default=100)

    pts_albatross = models.SmallIntegerField(default=5)
    pts_eagle     = models.SmallIntegerField(default=4)
    pts_birdie    = models.SmallIntegerField(default=3)
    pts_par       = models.SmallIntegerField(default=2)
    pts_bogey     = models.SmallIntegerField(default=1)
    pts_double    = models.SmallIntegerField(default=0)

    entry_fee           = models.DecimalField(max_digits=8, decimal_places=2,
                                              default=0.00)
    payouts             = models.JSONField(default=list)
    excluded_player_ids = models.JSONField(default=list)

    def points_for_diff(self, diff: int) -> int:
        if diff <= -3:
            return self.pts_albatross
        return {-2: self.pts_eagle, -1: self.pts_birdie, 0: self.pts_par,
                1: self.pts_bogey}.get(diff, self.pts_double)

    def __str__(self):
        return f"Stableford Championship config — {self.tournament}"


# ---------------------------------------------------------------------------
# PINK BALL CONFIG (round-level settings for the survivor pool game)
# ---------------------------------------------------------------------------

class PinkBallConfig(models.Model):
    """
    Round-level configuration for the ball game — the survivor pool where one
    ball per group rotates and the last group still holding it wins.

    **The app never asks the colour.** It is commonly Pink Ball; one group buys
    red balls and calls it Red Ball, another runs Devil Ball, or Beer Ball
    because the ball had a stein printed on it. What the app needs to know is
    what the group CALLS the game, so ``game_name`` is free text and that
    string is the game's name on every surface: the leaderboard tab, the
    carrier badge, the lost-ball control, the chat line and the settlement row.

    Sixteen characters — the iPhone 13 mini cap the Cup work derived, the
    narrowest screen supported. It fits a leaderboard tab without truncating
    and a carrier badge on a score-entry row that already holds a name and a
    CH chip.

    **No default and no memory of last week.** The field starts empty every
    tournament: the ball in the bag this week is the one being named, and Save
    does not fire until it has a name (enforced at the API, not in the column,
    so existing rows migrate cleanly). The game is re-drawn each round — the
    name carries across, the pot does not.

    See docs/design-review/handoff-individual-play/SPEC.md §6.
    """
    round       = models.OneToOneField(
                      Round, on_delete=models.CASCADE,
                      related_name='pink_ball_config'
                  )
    game_name   = models.CharField(
                      max_length=16, blank=True, default='',
                      help_text='What this group calls the game — "Pink Ball", '
                                '"Devil Ball", "Beer Ball". 16 characters. No '
                                'default; required to save.',
                  )
    entry_fee   = models.DecimalField(
                      max_digits=8, decimal_places=2, default=0.00,
                      help_text="Entry fee per golfer; total pool = entry_fee × field size.",
                  )
    payouts     = models.JSONField(
                      default=list,
                      help_text=(
                          "Payout per finishing place. "
                          "Example: [{'place': 1, 'amount': 60.00}, "
                          "{'place': 2, 'amount': 30.00}]"
                      ),
                  )

    class Meta:
        verbose_name = 'Ball Game Config'

    @property
    def display_name(self) -> str:
        """The name every surface reads. Falls back only for legacy rows."""
        return self.game_name.strip() or 'Pink Ball'

    def __str__(self):
        return f"{self.display_name} config — {self.round}"


# ---------------------------------------------------------------------------
# RED BALL / PINK BALL (survivor pool — last ball standing wins)
# ---------------------------------------------------------------------------

class PinkBallHoleResult(models.Model):
    """
    Tracks the red/pink ball for one foursome on one hole.

    Survival rules:
    - The designated player (from Foursome.pink_ball_order) must carry the
      physical ball on their assigned hole.
    - If the ball is lost (OB, water, unplayable and not recovered), ball_lost
      is set to True and that foursome is eliminated from the contest.
    - net_score records the designated player's net score while the ball is
      still alive (used for tiebreaking among survivors).
    - is_winner is set True on the final hole for the winning foursome.
    """
    round               = models.ForeignKey(Round, on_delete=models.CASCADE, related_name='pink_ball_results')
    foursome            = models.ForeignKey(Foursome, on_delete=models.CASCADE, related_name='pink_ball_results')
    hole_number         = models.PositiveSmallIntegerField(
                            validators=[MinValueValidator(1), MaxValueValidator(18)]
                        )
    pink_ball_player    = models.ForeignKey(Player, on_delete=models.PROTECT, related_name='pink_ball_holes')
    net_score           = models.PositiveSmallIntegerField(null=True, blank=True)
    ball_lost           = models.BooleanField(
                            default=False,
                            help_text="True if the physical ball was lost on this hole, eliminating this foursome."
                        )
    is_winner           = models.BooleanField(default=False)

    class Meta:
        unique_together = ('round', 'foursome', 'hole_number')
        ordering = ['hole_number']

    def __str__(self):
        status = ' ❌ LOST' if self.ball_lost else ''
        return f"Red Ball — Group {self.foursome.group_number} — Hole {self.hole_number} — {self.net_score}{status}"


class PinkBallResult(models.Model):
    """
    Round-level red ball result for one foursome.

    eliminated_on_hole: the hole number where the ball was lost.
                        Null means the foursome survived all 18 holes.
    total_net_score:    sum of the designated player's net scores across all
                        holes played while the ball was alive. Used to rank
                        survivors and as a secondary tiebreaker for eliminated
                        foursomes that went out on the same hole.
    rank:               1 = winner. Foursomes that survive rank above those
                        that don't; among non-survivors, later elimination hole
                        = better rank; ties broken by lower total_net_score.
    """
    round               = models.ForeignKey(Round, on_delete=models.CASCADE, related_name='pink_ball_round_results')
    foursome            = models.ForeignKey(Foursome, on_delete=models.CASCADE, related_name='pink_ball_round_result')
    eliminated_on_hole  = models.PositiveSmallIntegerField(
                            null=True, blank=True,
                            help_text="Hole where ball was lost. Null = survived all 18."
                        )
    total_net_score     = models.SmallIntegerField(null=True, blank=True)
    rank                = models.PositiveSmallIntegerField(null=True, blank=True)

    class Meta:
        unique_together = ('round', 'foursome')
        ordering        = ['rank']

    def __str__(self):
        if self.eliminated_on_hole:
            return f"Red Ball — Group {self.foursome.group_number} — Lost hole {self.eliminated_on_hole} — Rank {self.rank}"
        return f"Red Ball — Group {self.foursome.group_number} — SURVIVED — Rank {self.rank}"


# ---------------------------------------------------------------------------
# SCRAMBLE
# ---------------------------------------------------------------------------

class ScrambleHoleScore(models.Model):
    """
    One team score per hole in a scramble. The team is the Foursome.
    chosen_player records whose drive/shot was selected (optional, for stats).
    gross_score is the team's score for the hole.
    net_score = gross_score - team_handicap_strokes_on_hole (stored for performance).
    """
    foursome            = models.ForeignKey(Foursome, on_delete=models.CASCADE, related_name='scramble_scores')
    hole_number         = models.PositiveSmallIntegerField(
                            validators=[MinValueValidator(1), MaxValueValidator(18)]
                        )
    gross_score         = models.PositiveSmallIntegerField(null=True, blank=True)
    handicap_strokes    = models.PositiveSmallIntegerField(default=0)
    net_score           = models.PositiveSmallIntegerField(null=True, blank=True)
    chosen_player       = models.ForeignKey(
                            Player, on_delete=models.SET_NULL,
                            null=True, blank=True, related_name='scramble_drives_used'
                        )

    class Meta:
        unique_together = ('foursome', 'hole_number')
        ordering = ['hole_number']

    def __str__(self):
        return f"Scramble — Group {self.foursome.group_number} — Hole {self.hole_number} — {self.gross_score}"


class TeamHoleScore(models.Model):
    """One side's score for a single hole in a "team ball" cup format.

    The side plays one ball, so there is no per-golfer score — the row is the
    side.  Serves every one-ball game:
      * Scramble — the whole group is one side → one row per hole.
      * Foursomes / Two-man Chapman — two pairs share the group → two rows per
        hole, one per side.
      * Team Play — the team is a SLOT inside the playing group → one row per
        team per hole, with a NULL team FK and `team_play_slot` telling the
        pairs apart (see below).
    The side is a :class:`TournamentTeam` in the cup formats.  ``chosen_player``
    is reserved for a future drive-tracking layer (unused by the cup formats —
    the group polices its own drive/turn rules; the app records only the team
    score).  Team Play records its drives in
    :class:`tournament.models.TeamDrivePick` instead, which serves both of its
    formats — a shamble has no row here to hang a chosen_player off.
    """
    foursome         = models.ForeignKey(
                         Foursome, on_delete=models.CASCADE,
                         related_name='team_hole_scores')
    # NULL for Team Play, which has no TournamentTeam roster layer — the side
    # is identified by `team_play_slot` instead.  The cup formats always set
    # it: Foursomes and Chapman put two sides in one group and could not tell
    # them apart otherwise.
    team             = models.ForeignKey(
                         TournamentTeam, on_delete=models.CASCADE,
                         related_name='+', null=True, blank=True)
    # Team Play only: which team inside the playing group this row belongs to.
    #
    # A four-man event has one team per group and every row sits at slot 1, so
    # nothing that existed before this field moves.  A pairs event puts TWO
    # teams in one group and both carry a NULL `team`, so without the slot the
    # (foursome, team, hole) key matches both rows at once.
    team_play_slot   = models.PositiveSmallIntegerField(default=1)
    hole_number      = models.PositiveSmallIntegerField(
                         validators=[MinValueValidator(1), MaxValueValidator(18)])
    gross_score      = models.PositiveSmallIntegerField(null=True, blank=True)
    handicap_strokes = models.PositiveSmallIntegerField(default=0)
    net_score        = models.PositiveSmallIntegerField(null=True, blank=True)
    chosen_player    = models.ForeignKey(
                         Player, on_delete=models.SET_NULL, null=True, blank=True,
                         related_name='+')

    class Meta:
        unique_together = ('foursome', 'team', 'team_play_slot', 'hole_number')
        ordering = ['hole_number']

    def __str__(self):
        return (f"TeamHoleScore — Group {self.foursome.group_number} — "
                f"team {self.team_id}/{self.team_play_slot} — "
                f"Hole {self.hole_number} — {self.gross_score}")


class ScrambleResult(models.Model):
    """
    Final scramble result for a Foursome in a Round.
    total_gross / total_net are summed from ScrambleHoleScore rows.
    drives_used is a JSON dict: {player_id: count} for validation against min_drives_per_player.
    rank is set when all groups complete.
    """
    round               = models.ForeignKey(Round, on_delete=models.CASCADE, related_name='scramble_results')
    foursome            = models.ForeignKey(Foursome, on_delete=models.CASCADE, related_name='scramble_result')
    total_gross         = models.PositiveSmallIntegerField(null=True, blank=True)
    total_net           = models.PositiveSmallIntegerField(null=True, blank=True)
    drives_used         = models.JSONField(default=dict)
    rank                = models.PositiveSmallIntegerField(null=True, blank=True)

    class Meta:
        unique_together = ('round', 'foursome')

    def __str__(self):
        return f"Scramble result — Group {self.foursome.group_number} — {self.total_net} net"


# ---------------------------------------------------------------------------
# MATCH PLAY (within foursome, 2 × 9 holes, single elimination or points)
# ---------------------------------------------------------------------------

class DayBetConfig(models.Model):
    """
    The **day bet** — the final round's 18-hole stroke play side bet, and the
    only board in the set whose result is not knowable while it is being
    played (docs/design-review/handoff-individual-play/SPEC.md §7).

    It exists to pay a great single round from somebody with nothing left to
    play for: Brown shooting 68 on Sunday from twelfth place is the man it is
    for. So the last round strips it down twice over, and the two exclusions
    are not the same thing:

    * **Not here at all** — the Mini Singles day-2 finalists. They are playing
      a match, not posting a stroke card, so they are neither charged nor
      ranked. An absence, not an exclusion; no row.
    * **Here but italic** — the championship money winners. They play the
      round and appear on the board but cannot collect, and do not contribute:
      their entry is returned at settlement. Only known when the championship
      closes, which is why they stay visible until then.

    Sixteen − four − two = ten who both fund the pot and can win it. The
    **places scale with the round, not the entry list**: ten pays three
    places, a smaller field drops to two, then one.

    The DQ reads the TOURNAMENT's own handicap setting rather than naming a
    scoring type — a net event disqualifies the net money winners, a gross
    event the gross ones.

    Round-scoped rather than tournament-scoped so a future "a bet every day"
    variant is a configuration change and not a rewrite; today only the final
    round carries one.
    """
    round       = models.OneToOneField(
                    Round, on_delete=models.CASCADE,
                    related_name='day_bet_config')
    entry_fee   = models.DecimalField(
                    max_digits=8, decimal_places=2, default=0.00,
                    help_text='Per eligible golfer. The ineligible do not pay '
                              'in, so the pool is provisional until the '
                              'championship closes.')
    payouts     = models.JSONField(
                    default=list,
                    help_text="[{'place': 1, 'amount': 100.00}, …]. Trimmed to "
                              "the number of places the eligible field supports.")

    def __str__(self):
        return f"Day bet — {self.round}"


class MiniSinglesConfig(models.Model):
    """
    Tournament-level configuration for the **Mini Singles Bracket** — the
    two-stage game the individual-play spec describes
    (docs/design-review/handoff-individual-play/SPEC.md §4).

    It is not one bracket inside one foursome. It is a bracket in EVERY group
    on day 1, and on day 2 the group winners are pulled into one foursome that
    plays its own bracket for the title. Everyone else plays a normal
    stroke-play round — which is exactly why it is a side game and not the
    championship: run it as the main event and three quarters of the field is
    out of contention on Saturday afternoon.

    Optional, at the TD's discretion. Nothing downstream may assume it exists:
    no carve-out is taken from the championship pool and no foursome is
    reserved on day 2 unless this row is present.

    Two pots, funded differently:

    * **Day 1** — a side bet entered per golfer and paid inside each group
      (``day1_entry_fee`` / ``day1_payouts``). It exists so the 3rd-place
      match is worth playing; 3rd does not get his entry back.
    * **Day 2** — the championship CARVE-OUT, a percentage off the top of the
      championship pool set at tournament setup
      (``Tournament.mini_singles_carve_pct``). There is no day-2 entry, so 4th
      has nothing to refund.
    """

    # A short field and a withdrawal are the same problem — a seat nobody can
    # fill — so the TD answers once at setup rather than being asked on Sunday
    # morning.
    EMPTY_SEAT_RULES = [
        ('promote', 'Promote the best runner-up'),
        ('points',  'Points, then a match'),
        ('short',   'Play it short-handed'),
    ]

    tournament      = models.OneToOneField(
                        'tournament.Tournament', on_delete=models.CASCADE,
                        related_name='mini_singles_config')
    # Strokes off low is the DEFAULT here and this is the one game where that
    # is right: a match has two players and a low man to anchor to. It is the
    # reverse of the field games, which inherit full net because there is no
    # single opponent to take strokes off against. Set once, governs both days.
    handicap_mode   = models.CharField(
                        max_length=20, choices=HandicapMode.choices,
                        default=HandicapMode.STROKES_OFF)
    net_percent     = models.PositiveSmallIntegerField(default=100)

    day1_entry_fee  = models.DecimalField(
                        max_digits=8, decimal_places=2, default=0.00,
                        help_text='Per golfer. Everybody in the field is in a '
                                  'day-1 bracket; the pot is paid inside each group.')
    day1_payouts    = models.JSONField(
                        default=list,
                        help_text="[{'place': 1, 'amount': 24.00}, …] per group.")
    day2_payouts    = models.JSONField(
                        default=list,
                        help_text='Day-2 places, paid out of the championship '
                                  'carve-out. 4th takes nothing — there is no '
                                  'day-2 entry to refund.')

    empty_seat_rule = models.CharField(
                        max_length=10, choices=EMPTY_SEAT_RULES,
                        default='promote',
                        help_text='Three groups, or a winner who withdraws — '
                                  'one rule, set once, never asked on Sunday.')

    def __str__(self):
        return f"Mini Singles config — {self.tournament}"


class MatchPlayBracket(models.Model):
    """
    The overall match play structure for one Foursome in one Round.
    For a 4-some: standard single elimination (2 semis on holes 1-9;
    Final + 3rd Place match on holes 10-18).
    bracket_type: 'single_elim' only (three_player_points kept for legacy).

    entry_fee   — amount each real player pays into the prize pool.
    payout_config — JSON dict mapping place label to dollar amount, e.g.:
        {"1st": 48.00, "2nd": 24.00, "3rd": 8.00, "4th": 0.00}
    prize_pool is derived as entry_fee × number of real players and stored
    for display convenience.
    """
    foursome            = models.ForeignKey(Foursome, on_delete=models.CASCADE, related_name='match_play_brackets')
    bracket_type        = models.CharField(
                            max_length=25,
                            choices=[('single_elim', 'Single Elimination'), ('three_player_points', '3-Player Points')]
                        )
    winner              = models.ForeignKey(
                            Player, on_delete=models.SET_NULL,
                            null=True, blank=True, related_name='match_play_wins'
                        )
    status              = models.CharField(max_length=20, choices=MatchStatus.choices, default=MatchStatus.PENDING)
    # Per-bracket handicap configuration so a match-play side game can use
    # Strokes-Off-Low (best golfer plays to 0) within the foursome even when
    # the round-wide handicap mode is set differently for other games like
    # Stroke Play.  Defaults to NET / 100 so existing brackets — which were
    # implicitly inheriting round.handicap_mode — keep their previous
    # behaviour after migration; new brackets explicitly carry the chosen
    # mode.  See services/tournament_match_play.py for the resolution rule.
    handicap_mode       = models.CharField(
                            max_length=20,
                            choices=HandicapMode.choices,
                            default=HandicapMode.NET,
                            help_text="Per-bracket handicap mode (net/gross/strokes_off).",
                        )
    net_percent         = models.PositiveSmallIntegerField(
                            default=100,
                            help_text="Percentage of handicap applied when mode=net (0–200).",
                        )
    entry_fee           = models.DecimalField(
                            max_digits=7, decimal_places=2, default=0.00,
                            help_text="Per-player entry fee for the match play prize pool."
                        )
    payout_config       = models.JSONField(
                            default=dict, blank=True,
                            help_text=(
                                'Dict of place → dollar amount. '
                                'E.g. {"1st": 48.00, "2nd": 24.00, "3rd": 8.00, "4th": 0.00}'
                            )
                        )

    def __str__(self):
        return f"Match Play — Group {self.foursome.group_number} — {self.bracket_type}"


class MatchPlayMatch(models.Model):
    """
    A single head-to-head 9-hole match within a bracket.
    round_number: 1=semi/opening, 2=final.
    start_hole: 1 or 10 (first or second 9).
    For 3-player-points brackets there is no round 2 here —
    the final is a separate MatchPlayMatch with round_number=2.
    holes_up tracks the running margin (positive = player1 leading).
    result: 'player1', 'player2', 'halved', or None if incomplete.
    """
    bracket             = models.ForeignKey(MatchPlayBracket, on_delete=models.CASCADE, related_name='matches')
    round_number        = models.PositiveSmallIntegerField()   # 1=opening, 2=final
    start_hole          = models.PositiveSmallIntegerField()   # 1 or 10
    player1             = models.ForeignKey(Player, on_delete=models.PROTECT, related_name='mp_matches_as_p1')
    player2             = models.ForeignKey(Player, on_delete=models.PROTECT, related_name='mp_matches_as_p2')
    status              = models.CharField(max_length=20, choices=MatchStatus.choices, default=MatchStatus.PENDING)
    result              = models.CharField(
                            max_length=10,
                            choices=[('player1','Player 1'),('player2','Player 2'),('halved','Halved')],
                            null=True, blank=True
                        )
    finished_on_hole    = models.PositiveSmallIntegerField(
                            null=True, blank=True,
                            help_text="Hole number the match was conceded/won (for early finish tracking)."
                        )
    # A halved match SPLITS THE MONEY — 1st and 2nd are added together and
    # shared, and nobody is played off for cash. But some things need exactly
    # one name: the trophy, and the seat in the next stage. Those go to the
    # LAST HOLE WON — read the card backwards to the most recent hole either
    # golfer took outright. Null unless result == 'halved'; null even then if
    # every hole was halved, which is a true dead heat with no last hole to
    # read. See docs/design-review/handoff-individual-play/SPEC.md §4.
    trophy_player       = models.ForeignKey(
                            Player, on_delete=models.SET_NULL,
                            null=True, blank=True,
                            related_name='mp_trophies_on_last_hole',
                            help_text='Halved match only: who takes the trophy '
                                      'and the next-stage seat, by last hole won.',
                        )

    def __str__(self):
        return f"R{self.round_number}: {self.player1.name} vs {self.player2.name} — {self.bracket}"


class MatchPlayHoleResult(models.Model):
    """
    Result of one hole within a MatchPlayMatch.
    winner is null on a halve.
    p1_net / p2_net stored for display.
    holes_up_after is the running margin after this hole
    (positive = player1 leading, negative = player2 leading).
    """
    match               = models.ForeignKey(MatchPlayMatch, on_delete=models.CASCADE, related_name='hole_results')
    hole_number         = models.PositiveSmallIntegerField()
    p1_net              = models.PositiveSmallIntegerField(null=True, blank=True)
    p2_net              = models.PositiveSmallIntegerField(null=True, blank=True)
    winner              = models.ForeignKey(
                            Player, on_delete=models.SET_NULL,
                            null=True, blank=True, related_name='mp_holes_won'
                        )
    holes_up_after      = models.SmallIntegerField(default=0)

    class Meta:
        unique_together = ('match', 'hole_number')
        ordering = ['hole_number']

    def __str__(self):
        return f"Hole {self.hole_number} — {self.match}"


# ---------------------------------------------------------------------------
# THREE-PERSON MATCH (tournament game: 9-hole 5-3-1 seeding + 9-hole match play)
# ---------------------------------------------------------------------------

class ThreePersonMatch(models.Model):
    """
    Tournament game for a 3-player group.

    Nine holes of Points 5-3-1 scoring.  After hole 9, final standings are
    determined by cumulative points.  Tied positions are resolved by sudden-
    death match play on holes 10-18.  Phase 2 (leader vs runner_up) always
    calculates retroactively from hole 10 once both finalists are known.

    Payout: entry_fee × real players = prize pool, payout_config maps place
    labels ('1st', '2nd', '3rd') to dollar amounts; tied players split.
    """

    STATUS_PENDING     = 'pending'
    STATUS_IN_PROGRESS = 'in_progress'
    STATUS_TIEBREAK    = 'tiebreak'
    STATUS_PHASE2      = 'phase2'
    STATUS_COMPLETE    = 'complete'

    STATUS_CHOICES = [
        ('pending',     'Pending'),
        ('in_progress', 'In Progress'),
        ('tiebreak',    'Tiebreak'),
        ('phase2',      'Phase 2'),
        ('complete',    'Complete'),
    ]

    foursome            = models.OneToOneField(
                            Foursome, on_delete=models.CASCADE,
                            related_name='three_person_match',
                        )
    status              = models.CharField(
                            max_length=20,
                            choices=STATUS_CHOICES,
                            default='pending',
                        )
    handicap_mode       = models.CharField(
                            max_length=20,
                            choices=HandicapMode.choices,
                            default=HandicapMode.NET,
                        )
    net_percent         = models.PositiveSmallIntegerField(
                            default=100,
                            validators=[MinValueValidator(0), MaxValueValidator(200)],
                        )
    entry_fee           = models.DecimalField(
                            max_digits=7, decimal_places=2, default=0.00,
                            help_text="Per-player entry fee for the prize pool.",
                        )
    payout_config       = models.JSONField(
                            default=dict, blank=True,
                            help_text=(
                                "Dict of place → dollar amount. "
                                "E.g. {'1st': 48.00, '2nd': 24.00, '3rd': 0.00}"
                            ),
                        )

    # ── Seeding (set once phase 1 resolves) ──────────────────────────────────
    # The player who finished 1st in 5-3-1 phase.
    phase1_leader       = models.ForeignKey(
                            Player, on_delete=models.SET_NULL,
                            null=True, blank=True, related_name='+',
                            help_text="1st-place finisher after the 5-3-1 phase.",
                        )
    # The player who will face the leader in match play (2nd-place seed).
    phase1_runner_up    = models.ForeignKey(
                            Player, on_delete=models.SET_NULL,
                            null=True, blank=True, related_name='+',
                            help_text="2nd-place seed entering the match play phase.",
                        )
    # When status='tiebreak_23': the two players battling for the runner-up slot.
    phase1_tied_a       = models.ForeignKey(
                            Player, on_delete=models.SET_NULL,
                            null=True, blank=True, related_name='+',
                            help_text="Tied-for-2nd candidate A (only set during tiebreak_23).",
                        )
    phase1_tied_b       = models.ForeignKey(
                            Player, on_delete=models.SET_NULL,
                            null=True, blank=True, related_name='+',
                            help_text="Tied-for-2nd candidate B (only set during tiebreak_23).",
                        )

    # ── Phase 2 match play details ────────────────────────────────────────────
    # First hole of the pure 1v1 match play (usually 10, may be later after
    # a tiebreak extends past hole 9).
    phase2_start_hole   = models.PositiveSmallIntegerField(
                            null=True, blank=True,
                            help_text="First hole of the pure match play phase.",
                        )
    # Running margin accumulated during the tiebreak_23 best-ball match.
    # Positive = leader is ahead entering phase 2.
    phase2_carryover    = models.SmallIntegerField(
                            default=0,
                            help_text=(
                                "Best-ball match margin at the end of the "
                                "tiebreak_23 phase (+ve = leader ahead)."
                            ),
                        )

    # ── Final result ──────────────────────────────────────────────────────────
    match_winner        = models.ForeignKey(
                            Player, on_delete=models.SET_NULL,
                            null=True, blank=True,
                            related_name='three_person_match_wins',
                        )

    created_at          = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"Three-Person Match — Group {self.foursome.group_number}"


class ThreePersonMatchP1HoleResult(models.Model):
    """
    Phase 1 (5-3-1) per-hole, per-player result.
    Created for every hole scored during the 5-3-1 phase (holes 1–9 plus
    any tiebreak-extension holes).  Mirrors Points531PlayerHoleResult so
    the same tie-split allocator can be reused.
    """
    game                = models.ForeignKey(
                            ThreePersonMatch, on_delete=models.CASCADE,
                            related_name='phase1_results',
                        )
    player              = models.ForeignKey(
                            Player, on_delete=models.CASCADE,
                            related_name='tpm_p1_hole_results',
                        )
    hole_number         = models.PositiveSmallIntegerField(
                            validators=[MinValueValidator(1), MaxValueValidator(18)]
                        )
    net_score           = models.SmallIntegerField()
    points_awarded      = models.DecimalField(max_digits=4, decimal_places=2)

    class Meta:
        unique_together = ('game', 'player', 'hole_number')
        ordering        = ['hole_number', '-points_awarded']

    def __str__(self):
        return (
            f"TPM P1 Hole {self.hole_number} — {self.player.name} — "
            f"{self.points_awarded}pt"
        )


class ThreePersonMatchP2HoleResult(models.Model):
    """
    Match play hole results for the Three-Person Match.

    phase='tiebreak' — holes played during the tiebreak_23 concurrent phase.
        main_* fields track the best-ball match (leader vs best of tied_a/b).
        tb_*   fields track the sub-match (tied_a vs tied_b).
    phase='phase2'   — holes played in the pure 1v1 match play phase.
        main_* fields track the leader vs runner_up match.
        tb_*   fields are unused (null).

    main_leader_wins: True=leader won the hole, False=opponent won, None=halved.
    tb_a_wins:        True=tied_a won the hole, False=tied_b won, None=halved.
    main_margin_after / tb_margin_after:
        Running margin after this hole.  Positive = leader / tied_a is ahead.
    """
    PHASE_TIEBREAK = 'tiebreak'
    PHASE_PHASE2   = 'phase2'
    PHASE_CHOICES  = [('tiebreak', 'Tiebreak'), ('phase2', 'Phase 2')]

    game                = models.ForeignKey(
                            ThreePersonMatch, on_delete=models.CASCADE,
                            related_name='phase2_results',
                        )
    hole_number         = models.PositiveSmallIntegerField(
                            validators=[MinValueValidator(1), MaxValueValidator(18)]
                        )
    phase               = models.CharField(max_length=10, choices=PHASE_CHOICES)

    # Main match (leader vs runner_up / best-ball)
    main_leader_net     = models.SmallIntegerField(null=True, blank=True)
    main_opp_net        = models.SmallIntegerField(
                            null=True, blank=True,
                            help_text=(
                                "During tiebreak: min(tied_a_net, tied_b_net). "
                                "During phase2: runner_up's net score."
                            ),
                        )
    main_leader_wins    = models.BooleanField(
                            null=True, blank=True,
                            help_text="True=leader wins hole, False=opp wins, None=halved.",
                        )
    main_margin_after   = models.SmallIntegerField(
                            default=0,
                            help_text="Running margin after hole (+ve = leader ahead).",
                        )

    # Tiebreak sub-match (only populated when phase='tiebreak')
    tb_a_net            = models.SmallIntegerField(null=True, blank=True)
    tb_b_net            = models.SmallIntegerField(null=True, blank=True)
    tb_a_wins           = models.BooleanField(
                            null=True, blank=True,
                            help_text="True=tied_a wins hole, False=tied_b wins, None=halved.",
                        )
    tb_margin_after     = models.SmallIntegerField(
                            default=0,
                            help_text="Sub-match margin after hole (+ve = tied_a ahead).",
                        )

    class Meta:
        unique_together = ('game', 'hole_number')
        ordering        = ['hole_number']

    def __str__(self):
        return f"TPM P2 Hole {self.hole_number} [{self.phase}] — {self.game}"


# ---------------------------------------------------------------------------
# QUOTA NASSAU  (2-player Stableford-quota comparison, Nassau style)
# ---------------------------------------------------------------------------
#
# How quota works
# ~~~~~~~~~~~~~~~
# Each player has a personal quota = 36 − course_handicap_index.
# A player with quota 18 is expected to earn 18 Stableford points over
# 18 holes (i.e. every hole at bogey = 1 pt, par = 2 pts, etc.).
# Being above quota ≡ under par in traditional match-play terms;
# below quota ≡ over par.
#
# Nassau-style comparison
# ~~~~~~~~~~~~~~~~~~~~~~~
# Front 9:  compare (p1_stableford_f9 − quota/2) vs (p2_stableford_f9 − quota/2).
# Back 9:   compare (p1_stableford_b9 − quota/2) vs (p2_stableford_b9 − quota/2).
# Overall:  compare (p1_stableford_18 − quota)   vs (p2_stableford_18 − quota).
# Higher score-vs-quota wins the segment; equal = halved.
#
# Live progress display
# ~~~~~~~~~~~~~~~~~~~~~
# After hole H, a player's running score-vs-quota is:
#     stableford_thru_H − (quota × H / 18)
# This is the "against par" equivalent the UI shows as the round progresses.
#
# Multiple matches per foursome
# ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
# A foursome with 2 players from each Ryder Cup team yields 2 cross-team
# matches per group (e.g. A1 vs B1 and A2 vs B2).  All live under one
# QuotaNassauGame container (one per foursome).
# ---------------------------------------------------------------------------

QUOTA_RESULT_CHOICES = [
    ('player1', 'Player 1'),
    ('player2', 'Player 2'),
    ('halved',  'Halved'),
]


class QuotaNassauGame(models.Model):
    """
    Container for all 1v1 Quota Nassau matches within a foursome.

    status rolls up from its QuotaNassauMatch children:
        pending     — no holes scored yet
        in_progress — at least one hole scored
        complete    — all matches through 18 holes
    """
    foursome   = models.ForeignKey(
                     Foursome, on_delete=models.CASCADE,
                     related_name='quota_nassau_games'
                 )
    status     = models.CharField(
                     max_length=20,
                     choices=MatchStatus.choices,
                     default=MatchStatus.PENDING
                 )
    created_at = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"Quota Nassau — Group {self.foursome.group_number}"


class QuotaNassauMatch(models.Model):
    """
    A single 1v1 Quota Nassau match between two players.

    player1_quota / player2_quota store 36 − course_handicap_index at the
    time of setup so the match is immune to later handicap edits.

    Segment results ('player1' | 'player2' | 'halved') are set by
    calculate_quota_nassau(); null means the segment is not yet resolved.
    """
    game          = models.ForeignKey(
                        QuotaNassauGame, on_delete=models.CASCADE,
                        related_name='matches'
                    )
    player1       = models.ForeignKey(
                        Player, on_delete=models.PROTECT,
                        related_name='quota_nassau_as_p1'
                    )
    player2       = models.ForeignKey(
                        Player, on_delete=models.PROTECT,
                        related_name='quota_nassau_as_p2'
                    )
    player1_quota = models.SmallIntegerField(
                        help_text="36 − player1's course handicap index at setup time."
                    )
    player2_quota = models.SmallIntegerField(
                        help_text="36 − player2's course handicap index at setup time."
                    )
    front9_result  = models.CharField(
                         max_length=10, choices=QUOTA_RESULT_CHOICES,
                         null=True, blank=True
                     )
    back9_result   = models.CharField(
                         max_length=10, choices=QUOTA_RESULT_CHOICES,
                         null=True, blank=True
                     )
    overall_result = models.CharField(
                         max_length=10, choices=QUOTA_RESULT_CHOICES,
                         null=True, blank=True
                     )
    status         = models.CharField(
                         max_length=20,
                         choices=MatchStatus.choices,
                         default=MatchStatus.PENDING
                     )

    class Meta:
        unique_together = ('game', 'player1', 'player2')

    def __str__(self):
        return (
            f"{self.player1.short_name} (Q{self.player1_quota}) vs "
            f"{self.player2.short_name} (Q{self.player2_quota}) — {self.game}"
        )


class QuotaNassauHoleResult(models.Model):
    """
    Per-hole detail for a QuotaNassauMatch.

    Stableford points each player earned on this hole, plus running
    score-vs-quota accumulators used by the live-progress display.

    score_vs_quota_after
        Running (stableford_total − quota × hole / 18) for each player.
        Positive = above quota = under par equivalent.
        Negative = below quota = over par equivalent.

    front9_margin_after / back9_margin_after / overall_margin_after
        (p1_score_vs_quota − p2_score_vs_quota) after this hole within
        the relevant segment. Positive = player1 is ahead.
        Stored separately per nine so the UI can show independent segment
        progress bars without recomputing.
    """
    match        = models.ForeignKey(
                       QuotaNassauMatch, on_delete=models.CASCADE,
                       related_name='hole_results'
                   )
    hole_number  = models.PositiveSmallIntegerField(
                       validators=[MinValueValidator(1), MaxValueValidator(18)]
                   )
    p1_stableford          = models.SmallIntegerField(
                                 null=True, blank=True,
                                 help_text="Stableford points player1 earned this hole (0–5)."
                             )
    p2_stableford          = models.SmallIntegerField(
                                 null=True, blank=True,
                                 help_text="Stableford points player2 earned this hole (0–5)."
                             )
    # Running score-vs-quota for each player after this hole
    p1_score_vs_quota      = models.DecimalField(
                                 max_digits=6, decimal_places=2,
                                 null=True, blank=True,
                                 help_text=(
                                     "p1 cumulative stableford − (quota × hole/18). "
                                     "+ve = above quota, −ve = below."
                                 )
                             )
    p2_score_vs_quota      = models.DecimalField(
                                 max_digits=6, decimal_places=2,
                                 null=True, blank=True,
                             )
    # Segment running margins  (p1_score_vs_quota − p2_score_vs_quota)
    # Only the relevant nine is populated per hole (the other is null).
    front9_margin_after    = models.DecimalField(
                                 max_digits=6, decimal_places=2,
                                 null=True, blank=True,
                                 help_text="Front-9 margin after this hole (holes 1–9 only)."
                             )
    back9_margin_after     = models.DecimalField(
                                 max_digits=6, decimal_places=2,
                                 null=True, blank=True,
                                 help_text="Back-9 margin after this hole (holes 10–18 only)."
                             )
    overall_margin_after   = models.DecimalField(
                                 max_digits=6, decimal_places=2,
                                 null=True, blank=True,
                                 help_text="Overall (18-hole) running margin after this hole."
                             )

    class Meta:
        unique_together = ('match', 'hole_number')
        ordering        = ['hole_number']

    def __str__(self):
        return f"Hole {self.hole_number} — {self.match}"


# ---------------------------------------------------------------------------
# TRIPLE CUP  (One-Round Ryder Cup: 3 × 6-hole segments per foursome)
# ---------------------------------------------------------------------------
#
# A foursome plays a single 18-hole match split into three segments:
#   Holes 1–6   Fourball     — best-ball match play
#   Holes 7–12  Foursomes    — alternate-shot match play
#   Holes 13–18 Singles      — head-to-head match play (2 matches in 2v2)
#
# Number of matches scales by group size (per-match scoring model):
#   2v2: 4 matches (1 fourball + 1 foursomes + 2 singles) → 4 pv
#   2v1: 4 matches (solo carries every segment; phantom in fourball) → 4 pv
#   1v1: 3 matches (one per segment, all played as singles) → 3 pv
#
# Each match is recorded as a TripleCupMatch with its own two TripleCupTeams.
# Per-hole results live on TripleCupHoleResult.  Teams are fixed once the
# game is set up — no rotating-team logic like Sixes.
# ---------------------------------------------------------------------------

TRIPLE_CUP_SEGMENT_CHOICES = [
    ('fourball',  'Fourball'),
    ('foursomes', 'Foursomes (Alt-Shot)'),
    ('singles',   'Singles'),
]

TRIPLE_CUP_RESULT_CHOICES = [
    ('team1',  'Team 1'),
    ('team2',  'Team 2'),
    ('halved', 'Halved'),
]


class TripleCupGame(models.Model):
    """
    The One-Round Ryder Cup game for one Foursome.  Holds the shared
    config knobs; the actual matches and hole-by-hole results live on
    TripleCupMatch / TripleCupHoleResult rows.

    fourball_percent / alt_shot_low_pct + alt_shot_high_pct / singles_percent
        One allowance per segment.  Four-ball and singles take a % of each
        player's playing handicap; alt-shot takes a weighted share of the
        PAIR's two handicaps, which is its allowance — it is NOT scaled by
        anything else.  `low + high` is a share of the combined figure, so
        50 + 50 is the USGA half-of-combined and 40 + 40 is 40% of combined
        (the same thing as 80% of half).  Weighting the two separately is
        what allows e.g. 0.6 × low + 0 × high.

    phantom_score_mode
        Only used in 2v1 (one player vs two) during the fourball
        segment.  The solo player's "team" needs a second ball, so we
        synthesise a phantom score per hole — net par by default.

    group_size
        Denormalised player count at setup time (2, 3, or 4).  The
        scorer reads this once instead of repeatedly counting real
        memberships, and it travels with the game across roster edits.
    """
    foursome            = models.OneToOneField(
                            Foursome, on_delete=models.CASCADE,
                            related_name='triple_cup_game',
                        )
    status              = models.CharField(
                            max_length=20,
                            choices=MatchStatus.choices,
                            default=MatchStatus.PENDING,
                        )
    handicap_mode       = models.CharField(
                            max_length=20,
                            choices=HandicapMode.choices,
                            default=HandicapMode.NET,
                            help_text="How per-hole scores are adjusted for ranking.",
                        )
    net_percent         = models.PositiveSmallIntegerField(
                            default=100,
                            validators=[MinValueValidator(0), MaxValueValidator(200)],
                            help_text="Percentage of playing handicap applied when handicap_mode='net'.",
                        )
    alt_shot_low_pct    = models.PositiveSmallIntegerField(
                            default=50,
                            validators=[MinValueValidator(0), MaxValueValidator(100)],
                            help_text="% of the lower partner's handicap used in foursomes (alt-shot).",
                        )
    alt_shot_high_pct   = models.PositiveSmallIntegerField(
                            default=50,
                            validators=[MinValueValidator(0), MaxValueValidator(100)],
                            help_text="% of the higher partner's handicap used in foursomes (alt-shot).",
                        )
    #: **Half strokes in alternate shot.** Off by default; the whole-stroke
    #: rule above is unchanged when this is false.
    #:
    #: When on, the two teams' combined alt-shot figures are differenced
    #: BEFORE rounding and the difference is rounded to the nearest HALF
    #: rather than the nearest whole. The whole part allocates exactly as it
    #: does today (course-wide SI, rendered where it lands in the segment);
    #: the leftover half is awarded on the HARDEST HOLE INSIDE the alt-shot
    #: segment — the lowest stroke index among those six.
    #:
    #: A half stroke in a one-ball match-play format can change exactly one
    #: thing: a hole where the two sides' nets are otherwise EQUAL. It can
    #: never turn a loss into a win. So it is scored as a tie-break on that
    #: one hole and no stroke value anywhere becomes fractional — which is
    #: what keeps this server-side: `strokes` stays an int on the wire, and
    #: the shipped client casts it with `as int?` and would throw on a 4.5.
    alt_shot_half_strokes = models.BooleanField(
                            default=False,
                            help_text=(
                                "Round the alt-shot differential to the "
                                "nearest half stroke; the half is played on "
                                "the hardest hole in the segment and wins "
                                "that hole if the nets are level."
                            ),
                        )
    #: **One allowance per segment, because the three are different games.**
    #: A Triple Cup plays four-ball, alt-shot and singles in one round, and
    #: the handicap allowance a format is played off is a property of THAT
    #: format — WHS says 90% for four-ball match play and 100% for singles.
    #: Until these existed there was a single `net_percent` driving all
    #: three, so "90% four-ball and full-index singles" could not be
    #: expressed at all: setting one set the other.
    #:
    #: `net_percent` is kept as the value these DEFAULT from at setup, so a
    #: caller that knows nothing about segments (the cup round, which passes
    #: the round's own allowance) behaves exactly as before.
    fourball_percent    = models.PositiveSmallIntegerField(
                            default=90,
                            validators=[MinValueValidator(0), MaxValueValidator(200)],
                            help_text=("% of playing handicap in the four-ball "
                                       "segment. WHS four-ball match play is 90%."),
                        )
    singles_percent     = models.PositiveSmallIntegerField(
                            default=100,
                            validators=[MinValueValidator(0), MaxValueValidator(200)],
                            help_text=("% of playing handicap in the singles "
                                       "segment. WHS singles match play is 100%."),
                        )
    group_size          = models.PositiveSmallIntegerField(
                            default=4,
                            validators=[MinValueValidator(2), MaxValueValidator(4)],
                            help_text="Real-player count at setup: 2, 3, or 4.",
                        )
    foursomes_first     = models.BooleanField(
                            default=False,
                            help_text=(
                                "Play the foursomes (alt-shot) segment on holes "
                                "1-6 and fourball on 7-12.  Default False = "
                                "fourball first.  Singles is always 13-18."
                            ),
                        )
    created_at          = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"Triple Cup — Group {self.foursome.group_number}"


class TripleCupMatch(models.Model):
    """
    One match within a TripleCupGame.

    For 2v2: match_number 1..4 → fourball / foursomes / singles A / singles B.
    For 2v1: match_number 1..4 → fourball (with phantom for the solo) /
                                 foursomes / solo-vs-p1 / solo-vs-p2.
    For 1v1: match_number 1..3 → segment 1 (1-6) / segment 2 (7-12) /
                                 segment 3 (13-18), all 'singles'.

    holes_up_after_final / finished_on_hole are written by the scorer
    when the match reaches a decided state (one side leads by more
    holes than remain).  result is null while the match is in progress
    or pending.
    """
    game                = models.ForeignKey(
                            TripleCupGame, on_delete=models.CASCADE,
                            related_name='matches',
                        )
    match_number        = models.PositiveSmallIntegerField(
                            validators=[MinValueValidator(1), MaxValueValidator(4)],
                            help_text="1..4 within the game.",
                        )
    segment             = models.CharField(
                            max_length=20,
                            choices=TRIPLE_CUP_SEGMENT_CHOICES,
                        )
    label               = models.CharField(
                            max_length=40,
                            blank=True,
                            help_text="Display label e.g. 'Singles 1' or 'Match 2'.",
                        )
    start_hole          = models.PositiveSmallIntegerField()
    end_hole            = models.PositiveSmallIntegerField()
    status              = models.CharField(
                            max_length=20,
                            choices=MatchStatus.choices,
                            default=MatchStatus.PENDING,
                        )
    result              = models.CharField(
                            max_length=10,
                            choices=TRIPLE_CUP_RESULT_CHOICES,
                            null=True, blank=True,
                            help_text="Set when match is decided.",
                        )
    holes_up_after_final = models.SmallIntegerField(
                            default=0,
                            help_text="Final margin: +ve = team1 won, -ve = team2.",
                        )
    finished_on_hole    = models.PositiveSmallIntegerField(
                            null=True, blank=True,
                            help_text="Hole where the match was mathematically clinched.",
                        )
    # Alt-shot only: which player on each team tees off the first
    # hole of the foursomes segment.  The partner tees off the next
    # hole and they alternate from there.  Null for non-foursomes
    # segments and for the solo side of 2v1 (no alternation needed).
    team1_first_tee_player = models.ForeignKey(
                                Player, on_delete=models.SET_NULL,
                                null=True, blank=True,
                                related_name='+',
                                help_text="Foursomes only: team1 player who tees off the first segment hole.",
                            )
    team2_first_tee_player = models.ForeignKey(
                                Player, on_delete=models.SET_NULL,
                                null=True, blank=True,
                                related_name='+',
                                help_text="Foursomes only: team2 player who tees off the first segment hole.",
                            )

    class Meta:
        unique_together = ('game', 'match_number')
        ordering        = ['match_number']

    def __str__(self):
        return f"Match {self.match_number} ({self.segment}) — {self.game}"

    def active_player_id(self, team_number: int, hole_number: int) -> int | None:
        """For a foursomes match, return the player ID on *team_number*
        whose turn it is to play on *hole_number*.  Returns None when
        not a foursomes match or the first-tee-off player isn't set.
        Alternation: position = hole - start_hole; active = first-tee
        if position even, else the partner."""
        if self.segment != 'foursomes':
            return None
        first = (self.team1_first_tee_player_id if team_number == 1
                 else self.team2_first_tee_player_id)
        if first is None:
            return None
        team = next((t for t in self.teams.all()
                     if t.team_number == team_number), None)
        if team is None:
            return None
        pids = list(team.players.values_list('id', flat=True))
        if first not in pids:
            return None
        position = hole_number - self.start_hole
        if position < 0:
            return None
        if position % 2 == 0:
            return first
        # Solo side (1 real player) has no alternation — always the same.
        if len(pids) == 1:
            return pids[0]
        partner = next((p for p in pids if p != first), None)
        return partner


class TripleCupTeam(models.Model):
    """
    One side of a TripleCupMatch.  team_number is 1 or 2; players is the
    M2M of real players competing for that side in this match.

    Phantoms are never stored here — the phantom for 2v1 fourball is
    synthesised in the scorer from TripleCupGame.phantom_score_mode and
    doesn't need a Player row.
    """
    match               = models.ForeignKey(
                            TripleCupMatch, on_delete=models.CASCADE,
                            related_name='teams',
                        )
    team_number         = models.PositiveSmallIntegerField()  # 1 or 2
    players             = models.ManyToManyField(
                            Player,
                            related_name='triple_cup_teams',
                        )
    is_winner           = models.BooleanField(default=False)

    class Meta:
        unique_together = ('match', 'team_number')
        ordering        = ['team_number']

    def __str__(self):
        return f"Team {self.team_number} — {self.match}"


class TripleCupHoleResult(models.Model):
    """
    Per-hole result for a TripleCupMatch.

    team1_net / team2_net are the scores compared on this hole:
      - Fourball:   best (lowest) net of the team's real players.
                    In 2v1 fourball the solo side's net is
                    min(solo_net, phantom_score) per TripleCupGame
                    .phantom_score_mode.
      - Foursomes:  the team's single alt-shot net.  The gross comes
                    from whichever player on the team recorded a score
                    that hole (in true alt-shot only one does); the
                    handicap allotment uses the configured combined
                    formula (default 50%L + 50%H).
      - Singles:    the lone player's net.

    winning_team_number is 1, 2, or null on a halve.
    holes_up_after tracks the running match margin
    (positive = team1 leading).
    """
    match               = models.ForeignKey(
                            TripleCupMatch, on_delete=models.CASCADE,
                            related_name='hole_results',
                        )
    hole_number         = models.PositiveSmallIntegerField(
                            validators=[MinValueValidator(1), MaxValueValidator(18)]
                        )
    team1_net           = models.SmallIntegerField(null=True, blank=True)
    team2_net           = models.SmallIntegerField(null=True, blank=True)
    winning_team_number = models.PositiveSmallIntegerField(
                            null=True, blank=True,
                            help_text="1, 2, or null on halve.",
                        )
    holes_up_after      = models.SmallIntegerField(
                            default=0,
                            help_text="Running margin after this hole: +ve = team1 leading.",
                        )

    class Meta:
        unique_together = ('match', 'hole_number')
        ordering        = ['hole_number']

    def __str__(self):
        return f"Hole {self.hole_number} — {self.match}"


# ---------------------------------------------------------------------------
# LAS VEGAS (2v2 — team "number" per hole; lower number wins by the difference)
# ---------------------------------------------------------------------------

VEGAS_BIRDIE_MODE_CHOICES = (
    ('flip',       'Flip opponents on birdie'),
    ('multiplier', 'Multiply points on birdie'),
)
VEGAS_WINNER_CHOICES = (
    ('team1',  'Team 1'),
    ('team2',  'Team 2'),
    ('halved', 'Halved'),
)


class VegasGame(models.Model):
    """
    The Las Vegas game for one Foursome — 2v2, teams fixed at setup.

    Each hole, a team's "number" is its two NET scores with the low score as
    the tens digit and the high as the ones (each digit capped at 9). The lower
    number wins the hole and scores the *difference* of the two numbers.

    birdie_mode (gross birdie or better, per the round's gross scores):
      * flip       — any team's birdie reverses the OPPONENTS' digits (high→tens)
                     before the hole is decided, so even a trailing team's birdie
                     can swing it; both birdie → both flip.
      * multiplier — the WINNING team's best ball multiplies the points:
                     birdie ×2, eagle ×3, … (1 + under-par of its best ball),
                     no stacking; the loser's birdie does nothing.

    carryover (default off): a tied hole carries; the next decided hole scores
    difference × (carried_holes + 1), times any birdie multiplier.

    Settlement is 1-to-1 per player: each player's money = the running point
    differential × bet_unit (winners +, losers −), clipped by the optional
    per-side loss_cap (see services.wager.settle()). handicap_mode / net_percent
    / net_max_double_bogey are stored per-game so the match owns its policy.
    """
    foursome            = models.OneToOneField(
                            Foursome, on_delete=models.CASCADE,
                            related_name='vegas_game',
                        )
    status              = models.CharField(
                            max_length=20, choices=MatchStatus.choices,
                            default=MatchStatus.PENDING,
                        )
    handicap_mode       = models.CharField(
                            max_length=20, choices=HandicapMode.choices,
                            default=HandicapMode.NET,
                            help_text="How net scores (the digits) are derived.",
                        )
    net_percent         = models.PositiveSmallIntegerField(
                            default=100,
                            validators=[MinValueValidator(0), MaxValueValidator(200)],
                            help_text="Percent of playing handicap applied when handicap_mode='net'.",
                        )
    net_max_double_bogey = models.BooleanField(
                            default=True,
                            help_text="Cap each net hole score at net double bogey (par + 2).",
                        )
    birdie_mode         = models.CharField(
                            max_length=12, choices=VEGAS_BIRDIE_MODE_CHOICES,
                            default='flip',
                        )
    carryover           = models.BooleanField(
                            default=False,
                            help_text="Tied holes carry; next win × (carried + 1).",
                        )
    loss_cap            = models.DecimalField(
                            max_digits=8, decimal_places=2, null=True, blank=True,
                            help_text="Optional per-side max loss (in points × bet_unit); null = uncapped.",
                        )
    created_at          = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"Las Vegas — Group {self.foursome.group_number}"


class VegasTeam(models.Model):
    """One of the two Vegas teams. team_number is 1 or 2; players are fixed."""
    game                = models.ForeignKey(
                            VegasGame, on_delete=models.CASCADE, related_name='teams')
    players             = models.ManyToManyField(Player, related_name='vegas_teams')
    team_number         = models.PositiveSmallIntegerField()   # 1 or 2

    def __str__(self):
        return f"Team {self.team_number} — {self.game}"


class VegasHoleResult(models.Model):
    """
    Per-hole Vegas result. team{1,2}_number are the EFFECTIVE numbers used to
    decide the hole (i.e. after any flip). points/multiplier/carry_count record
    how the winner's points were built.
    """
    game                = models.ForeignKey(
                            VegasGame, on_delete=models.CASCADE, related_name='hole_results')
    hole_number         = models.PositiveSmallIntegerField()
    team1_number        = models.PositiveSmallIntegerField(null=True, blank=True)
    team2_number        = models.PositiveSmallIntegerField(null=True, blank=True)
    winner              = models.CharField(
                            max_length=6, choices=VEGAS_WINNER_CHOICES,
                            null=True, blank=True)
    points              = models.PositiveSmallIntegerField(default=0)
    multiplier          = models.PositiveSmallIntegerField(default=1)
    carry_count         = models.PositiveSmallIntegerField(default=0)
    # How the effective number came to be what it is — recorded here because
    # this is where the inputs are. `team1_number` is post-flip and the flip is
    # its own inverse, so the ORIGINAL is recoverable from the stored number
    # and this flag; without the flag it is not recoverable at all, and a
    # surface that re-derived it from gross scores would be a second copy of
    # the birdie rule waiting to disagree with this one.
    team1_flipped       = models.BooleanField(default=False)
    team2_flipped       = models.BooleanField(default=False)
    # A net score of 10 or worse, capped to a 9 digit so the number stays two
    # digits. The card names the cap on the hole it held, which is the only
    # place `49` reads as a 10 and a 4 rather than as a typo.
    team1_capped        = models.BooleanField(default=False)
    team2_capped        = models.BooleanField(default=False)

    class Meta:
        unique_together = ('game', 'hole_number')
        ordering        = ['hole_number']

    def __str__(self):
        return f"Hole {self.hole_number} — {self.game}"


# ---------------------------------------------------------------------------
# FOURBALL (2v2 best-ball match play, single 18-hole match within a foursome)
# ---------------------------------------------------------------------------

class FourballGame(models.Model):
    """
    The Fourball game for one Foursome — a single 18-hole 2v2 best-ball
    match between two fixed teams of two.

    Each hole, every player plays their own ball; the team's score for the
    hole is the BETTER (lower) of its two partners' scores (net / gross /
    strokes-off depending on handicap_mode).  Lower team score wins the hole
    (+1 up); a tie halves it.  The match closes out early once one team leads
    by more holes than remain (dormie / "3&2"), exactly like Match Play.

    Settlement is a single match bet: the winning team collects bet_amount
    per player (each winner +bet_amount, each loser −bet_amount, zero-sum);
    a halved match is a push.  bet_amount / handicap_mode / net_percent are
    stored per-game so the match owns its own policy.
    """
    foursome      = models.OneToOneField(
                        Foursome, on_delete=models.CASCADE,
                        related_name='fourball_game',
                    )
    status        = models.CharField(
                        max_length=20, choices=MatchStatus.choices,
                        default=MatchStatus.PENDING,
                    )
    handicap_mode = models.CharField(
                        max_length=20, choices=HandicapMode.choices,
                        default=HandicapMode.NET,
                        help_text="How each player's per-hole score is derived.",
                    )
    net_percent   = models.PositiveSmallIntegerField(
                        default=100,
                        validators=[MinValueValidator(0), MaxValueValidator(200)],
                        help_text="Percent of handicap applied for net / strokes-off modes.",
                    )
    bet_amount    = models.DecimalField(
                        max_digits=8, decimal_places=2, default=0,
                        help_text="Match stake per player; winners +, losers −, halve = push.",
                    )
    ball_format   = models.CharField(
                        max_length=20, default='best_ball',
                        choices=[('best_ball', 'Best ball'),
                                 ('scramble', 'Scramble'),
                                 ('alternate_shot', 'Alternate shot')],
                        help_text="best_ball = each plays his own ball (Fourball). "
                                  "scramble / alternate_shot = ONE score a side, "
                                  "kept on the side's first golfer in card order.",
                    )
    team1_first_tee = models.ForeignKey(
                        Player, null=True, blank=True, on_delete=models.SET_NULL,
                        related_name='+',
                        help_text="Alternate shot: who tees off the first hole "
                                  "played for team 1 (fixed for the round).",
                    )
    team2_first_tee = models.ForeignKey(
                        Player, null=True, blank=True, on_delete=models.SET_NULL,
                        related_name='+',
                        help_text="Alternate shot: who tees off the first hole "
                                  "played for team 2 (fixed for the round).",
                    )
    drive_rule    = models.CharField(
                        max_length=12, default='none',
                        choices=[('none', 'No requirement'),
                                 ('per_nine', 'Per nine'),
                                 ('per_eighteen', 'Per eighteen')],
                        help_text="Scramble match only: a quota of each "
                                  "golfer's drives the pair must use. Recorded "
                                  "(TeamDrivePick, slot = team number); falling "
                                  "short costs nothing.",
                    )
    drives_required = models.PositiveSmallIntegerField(
                        default=1,
                        help_text="Drives owed per golfer per window.",
                    )
    allowance_pct = models.PositiveSmallIntegerField(
                        null=True, blank=True,
                        help_text="One flat percentage for every golfer in a "
                                  "scramble / alternate-shot match, replacing the "
                                  "table (the group's own tradition). Null = table.",
                    )
    result        = models.CharField(
                        max_length=6, null=True, blank=True,
                        choices=[('team1', 'Team 1'), ('team2', 'Team 2'),
                                 ('halved', 'Halved')],
                    )
    holes_up_after_final = models.IntegerField(
                        default=0,
                        help_text="Final running margin (positive = Team 1 up).",
                    )
    finished_on_hole = models.PositiveSmallIntegerField(
                        null=True, blank=True,
                        help_text="Hole the match closed out on (null = went to 18).",
                    )
    created_at    = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"Fourball — Group {self.foursome.group_number}"


class FourballTeam(models.Model):
    """One of the two Fourball teams. team_number is 1 or 2; players fixed."""
    game        = models.ForeignKey(
                    FourballGame, on_delete=models.CASCADE, related_name='teams')
    players     = models.ManyToManyField(Player, related_name='fourball_teams')
    team_number = models.PositiveSmallIntegerField()   # 1 or 2
    is_winner   = models.BooleanField(default=False)

    class Meta:
        unique_together = ('game', 'team_number')

    def __str__(self):
        return f"Team {self.team_number} — {self.game}"


class FourballHoleResult(models.Model):
    """
    Per-hole Fourball result.  team{1,2}_net are the team best-balls used to
    decide the hole; winning_team_number is 1, 2, or null on a halve.
    holes_up_after is the running match margin after this hole (positive =
    Team 1 up).
    """
    game                = models.ForeignKey(
                            FourballGame, on_delete=models.CASCADE,
                            related_name='hole_results')
    hole_number         = models.PositiveSmallIntegerField()
    team1_net           = models.IntegerField(null=True, blank=True)
    team2_net           = models.IntegerField(null=True, blank=True)
    winning_team_number = models.PositiveSmallIntegerField(null=True, blank=True)
    holes_up_after      = models.IntegerField(default=0)

    class Meta:
        unique_together = ('game', 'hole_number')
        ordering        = ['hole_number']

    def __str__(self):
        return f"Hole {self.hole_number} — {self.game}"


# ---------------------------------------------------------------------------
# SURVIVOR (3-player horse race — eliminate the worst, then head-to-head)
# ---------------------------------------------------------------------------

class SurvivorGame(models.Model):
    """
    The Survivor game for one Foursome (exactly 3 real players; phantoms
    ignored).  See docs/survivor.md for the full design.

    A Survivor runs in two phases:

      * ELIMINATION — all three play; the strictly worst score is knocked
        out.  If the two WORST scores tie, nobody goes and the elimination
        repeats on the next hole with all three still in.
      * DECIDER — the surviving two play head-to-head; the strictly lower
        score wins the Survivor.  A tie carries the same two to the next
        hole.

    The moment a Survivor is decided a fresh one starts on the very next
    hole with all three back in, so an 18-hole round yields at most nine
    (each takes a minimum of two holes).

    The round's LAST hole in play order can host neither an elimination nor
    a carry, so it settles whatever is standing:

      * three alive — the strictly low score wins outright; ANY tie for low
        is no blood and nobody pays;
      * two alive   — the strictly low score wins; a tie splits the
        eliminated player's entry.

    Settlement: every player antes Round.bet_unit per Survivor, so the pot
    is 3 × bet_unit and the winner nets +2 while the others are −1 each.
    A split is +½ / +½ / −1.  Zero-sum in every case.

    Handicaps are full-round only — a Survivor's length isn't known until it
    ends, so there is nothing stable to spread a per-segment allocation
    across (see docs/survivor.md).
    """
    foursome      = models.OneToOneField(
                        Foursome, on_delete=models.CASCADE,
                        related_name='survivor_game',
                    )
    status        = models.CharField(
                        max_length=20,
                        choices=MatchStatus.choices,
                        default=MatchStatus.PENDING,
                    )
    handicap_mode = models.CharField(
                        max_length=20,
                        choices=HandicapMode.choices,
                        default=HandicapMode.NET,
                        help_text="How per-hole scores are adjusted for ranking.",
                    )
    net_percent   = models.PositiveSmallIntegerField(
                        default=100,
                        validators=[MinValueValidator(0), MaxValueValidator(200)],
                        help_text="Percentage of playing handicap applied when "
                                  "handicap_mode='net' or 'strokes_off'.",
                    )
    # Zombie Option (docs/design-review/handoff-survivor-zombie/SPEC.md).
    zombie_option = models.BooleanField(
                        default=True,
                        help_text="When on, the eliminated player (the Zombie) "
                                  "keeps playing; going strictly low on a decider "
                                  "hole brings them back in and sends a decider "
                                  "out instead, so a Survivor can run long.",
                    )

    def __str__(self):
        return f"Survivor — foursome {self.foursome_id}"


class SurvivorHoleResult(models.Model):
    """
    Calculated per-hole state for a SurvivorGame.  One row per hole that has
    a gross score for all three real players.

    survivor_index: 1-based; which Survivor this hole belonged to.
    role:           what the hole was being played AS.
    eliminated:     the player knocked out on this hole, if any — including the
                    decider sent to Zombieville by a resurrection.
    resurrected:    the Zombie who came back in on this hole, if any.
    winner:         the player who DECIDED the Survivor on this hole, if any.
                    On a 'killed' hole that's the Zombie who killed it — they're
                    credited the trophy even though nothing pays.
    event:          what happened —
                      'eliminated'     — the worst score went out
                      'no_elimination' — the two worst tied, all three carry
                      'won'            — the Survivor was decided
                      'carried'        — the final two tied, they carry
                      'split'          — final two tied on the LAST hole
                      'no_blood'       — three alive tied for low on the LAST hole
                      'resurrected'    — the Zombie went low outright and is back
                                         in; a decider goes out in their place
                                         (or all three are back if they tied)
                      'killed'         — the Zombie went low outright on the LAST
                                         hole: the Survivor dies and pays nothing
    """
    ELIMINATION = 'elimination'
    DECIDER     = 'decider'
    FINAL       = 'final'
    # **The stored values are history; the labels are the name.** The group
    # calls these The Island and The Duel (31 Oct 2026). Renaming the VALUES
    # would orphan every row already written and the client branches that
    # read them, so only the labels move — the same call the Hot Spot → Hot
    # Seat rename made.
    ROLE_CHOICES = [
        (ELIMINATION, 'The Island'), (DECIDER, 'The Duel'), (FINAL, 'Final hole'),
    ]

    ELIMINATED     = 'eliminated'
    NO_ELIMINATION = 'no_elimination'
    WON            = 'won'
    CARRIED        = 'carried'
    SPLIT          = 'split'
    NO_BLOOD       = 'no_blood'
    RESURRECTED    = 'resurrected'
    KILLED         = 'killed'
    EVENT_CHOICES = [
        (ELIMINATED, 'Eliminated'), (NO_ELIMINATION, 'No elimination'),
        (WON, 'Won'), (CARRIED, 'Carried'), (SPLIT, 'Split'),
        (NO_BLOOD, 'No blood'), (RESURRECTED, 'Resurrected'),
        (KILLED, 'Killed by the Zombie'),
    ]

    game           = models.ForeignKey(
                        SurvivorGame, on_delete=models.CASCADE,
                        related_name='hole_results',
                     )
    hole_number    = models.PositiveSmallIntegerField(
                        validators=[MinValueValidator(1), MaxValueValidator(18)]
                     )
    survivor_index = models.PositiveSmallIntegerField(default=1)
    role           = models.CharField(
                        max_length=12, choices=ROLE_CHOICES, default=ELIMINATION,
                     )
    eliminated     = models.ForeignKey(
                        Player, on_delete=models.SET_NULL, null=True, blank=True,
                        related_name='survivor_holes_eliminated',
                     )
    resurrected    = models.ForeignKey(
                        Player, on_delete=models.SET_NULL, null=True, blank=True,
                        related_name='survivor_holes_resurrected',
                     )
    winner         = models.ForeignKey(
                        Player, on_delete=models.SET_NULL, null=True, blank=True,
                        related_name='survivor_holes_won',
                     )
    event          = models.CharField(
                        max_length=16, choices=EVENT_CHOICES, default=NO_ELIMINATION,
                     )

    class Meta:
        unique_together = ('game', 'hole_number')
        ordering        = ['hole_number']

    def __str__(self):
        return (f"Hole {self.hole_number} — Survivor {self.survivor_index} "
                f"({self.event})")


class SequoyaThreesGame(models.Model):
    """Sequoya 3s — six three-hole 2v2 best-ball matches over one round.

    **Only match 1's pairing is stored.** Four golfers split 2v2 in exactly
    three ways; matches 2 and 3 are the other two, and 4-6 repeat 1-3 in order.
    Storing six pairings would let them disagree with each other, and the
    repeat is the point of the format — it is what makes every golfer partner
    every other exactly twice.

    **Nothing about a bet's RESULT is stored.** A press over holes 5-6 and the
    match over 4-6 are decided by the same three holes, so both are computed
    from one net-score table every time. A stored result could contradict the
    match it sits inside.
    """

    PRESS_NONE        = 'none'
    PRESS_AUTO        = 'auto'
    PRESS_MANUAL_AUTO = 'manual_auto'
    PRESS_CHOICES = [
        (PRESS_NONE,        'No presses'),
        (PRESS_AUTO,        'Auto after the first hole won'),
        (PRESS_MANUAL_AUTO, 'Auto, plus one press called by hand'),
    ]

    foursome      = models.OneToOneField(
                        'tournament.Foursome', on_delete=models.CASCADE,
                        related_name='sequoya_threes_game')
    status        = models.CharField(max_length=20, default='in_progress')
    # Strokes-off-low by default: six 2v2 matches are a MATCH game, and a
    # match is played off the low ball. Full net would hand the high golfer
    # his whole allowance in a three-hole match.
    handicap_mode = models.CharField(
                        max_length=20, choices=HandicapMode.choices,
                        default=HandicapMode.STROKES_OFF)
    net_percent   = models.PositiveSmallIntegerField(default=100)
    # Per MAN, per bet — not per pair. Lose a $5 match and you are down $5 and
    # so is your partner; the two winners each collect $5.
    bet_amount    = models.DecimalField(max_digits=8, decimal_places=2,
                                        default=5)
    press_mode    = models.CharField(max_length=20, choices=PRESS_CHOICES,
                                     default=PRESS_AUTO)
    # The two player ids on side 1 of MATCH 1. The other two are side 2, and
    # every later pairing derives from this.
    match1_side1  = models.JSONField(default=list)
    created_at    = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f'Sequoya 3s — foursome {self.foursome_id}'


class SequoyaThreesPress(models.Model):
    """A press called BY HAND.

    Auto presses are not stored: they fire deterministically off the scores,
    so recording them would be a second copy of something already derivable.
    A hand-called press cannot be derived — it has an author, a moment, and a
    side that chose it, and those are exactly what settlement has to name.

    It opens on the hole AFTER the call: two bets over the same holes with the
    same label are unreadable on a settlement sheet.
    """

    game        = models.ForeignKey(SequoyaThreesGame, on_delete=models.CASCADE,
                                    related_name='presses')
    match_index = models.PositiveSmallIntegerField(help_text='1-6.')
    # Which side of THAT match called it (1 or 2), as the pairing had them.
    side        = models.PositiveSmallIntegerField()
    called_by   = models.ForeignKey('core.Player', null=True, blank=True,
                                    on_delete=models.SET_NULL,
                                    related_name='sequoya_threes_presses')
    start_hole  = models.PositiveSmallIntegerField(
                    help_text='First hole the press covers — after the call.')
    created_at  = models.DateTimeField(auto_now_add=True)

    class Meta:
        # The cap is one hand-called press per match, on top of the auto.
        constraints = [
            models.UniqueConstraint(fields=['game', 'match_index'],
                                    name='sequoya_one_manual_press_per_match'),
        ]
        ordering = ['match_index', 'start_hole']

    def __str__(self):
        return f'press m{self.match_index} from hole {self.start_hole}'


class BankerGame(models.Model):
    """Banker — one golfer against three, every hole, each bet on its own.

    The only game in the app where **the money is fixed before anybody
    swings**, and the order in which it is fixed IS the game: the banker names
    a maximum, each opponent picks his own number inside it, the bets lock, and
    only then does the banker tee off. A banker who can still see bets moving
    after his tee shot is playing something else, which is why the lock is a
    stored moment rather than a screen state.

    **Handicap comes off inside each one-on-one, which is why strokes-off is
    the default.** A match is played off the difference between two
    handicaps, and a Banker hole is three matches at once — so the banker
    holds three different stroke relationships on the same hole while each
    opponent holds exactly one. There is no single "the banker's net";
    there are three, and they live on the three bet lines. Full net is
    offered for a group that plays it that way, gross for a scratch group.

    `hole_cap_amount` is one ceiling on what a single hole can cost the banker,
    all bets and multipliers included. It is NOT a traditional rule, which is
    why it is off by default: a safety rail switched on without being asked
    reads as the app setting the stakes.
    """

    ROTATION_ASK   = 'ask'
    ROTATION_DRAW  = 'draw'
    ROTATION_KEEP  = 'keep'
    ROTATION_CHOICES = [
        (ROTATION_ASK,  'The group says who holed out first'),
        (ROTATION_DRAW, 'Tied low scores are drawn'),
        (ROTATION_KEEP, 'The current banker keeps it'),
    ]

    foursome      = models.OneToOneField(
                        'tournament.Foursome', on_delete=models.CASCADE,
                        related_name='banker_game')
    status        = models.CharField(max_length=20, default='in_progress')
    handicap_mode = models.CharField(
                        max_length=20, choices=HandicapMode.choices,
                        default=HandicapMode.STROKES_OFF)
    net_percent   = models.PositiveSmallIntegerField(default=100)
    # The band. `min_bet` is the floor every opponent must have on the hole;
    # `max_bet` is the ceiling the banker cannot raise his hole maximum past.
    # The WIDTH of the band is the decision the group is really making.
    min_bet       = models.DecimalField(max_digits=8, decimal_places=2,
                                        default=5)
    max_bet       = models.DecimalField(max_digits=8, decimal_places=2,
                                        default=50)
    rotation_rule = models.CharField(max_length=10, choices=ROTATION_CHOICES,
                                     default=ROTATION_ASK)
    # The four action rules, all on. Turn any off and the game still works —
    # it just gets quieter. They are stored rather than assumed because a
    # group that plays without the counter is playing Banker, not a variant.
    allow_player_double = models.BooleanField(default=True)
    allow_counter       = models.BooleanField(default=True)
    par3_triples        = models.BooleanField(default=True)
    birdie_bonus        = models.BooleanField(default=True)
    # **Per golfer, because it is his own risk tolerance and not a house
    # rule.** `{player_id: amount}`, and a golfer with no entry has no cap.
    # The hole cap above is one number for everybody — a ceiling on what any
    # single hole can reach — but how much a man is willing to lose over a
    # round is his to name, and four golfers will name four numbers.
    #
    # **A threshold, not a ceiling.** Once a golfer's SETTLED losses reach his
    # own, he is cut off — floor bets, no doubles, the counter skips him, and
    # he cannot take the bank — but nothing he already owes is forgiven and he
    # can still drift past the number at the minimum. That is what keeps the
    # itemised receipt honest: every debt stands exactly as agreed on the tee,
    # and the cap changes only what happens NEXT.
    #
    # Irreversible for the round. Winning back above the line does not restore
    # his doubles — he has been cut off by the house until next time.
    loss_caps        = models.JSONField(default=dict, blank=True)
    hole_cap_enabled = models.BooleanField(default=False)
    hole_cap_amount  = models.DecimalField(max_digits=9, decimal_places=2,
                                           null=True, blank=True)
    first_banker  = models.ForeignKey('core.Player', null=True, blank=True,
                                      on_delete=models.SET_NULL,
                                      related_name='banker_games_opened')
    created_at    = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f'Banker — foursome {self.foursome_id}'


class BankerHole(models.Model):
    """One hole's declared state: who banks it, his maximum, and the lock.

    **Who banked a hole is STORED, not derived from the previous hole's low
    net.** Every bet on this hole was agreed against a named man, so a later
    score correction must not be able to hand the role to somebody else and
    silently re-point three wagers. The rotation computes the SUGGESTION for
    the next hole; this row records what the group actually played.

    `tie_reason` answers the question a phone cannot: the traditional tiebreak
    for the bank is low score, holed out FIRST, and nothing on the device saw
    the balls drop. So the reason travels with the outcome all the way to the
    receipt — a role that changed hands unexplained means two golfers both
    think they are banking the 8th.
    """

    TIE_HOLED_FIRST = 'holed_first'
    TIE_DRAWN       = 'drawn'
    TIE_KEPT        = 'kept'
    TIE_CHOICES = [
        (TIE_HOLED_FIRST, 'The group said who holed out first'),
        (TIE_DRAWN,       'Drawn at random'),
        (TIE_KEPT,        'The banker kept it'),
    ]

    game        = models.ForeignKey(BankerGame, on_delete=models.CASCADE,
                                    related_name='holes')
    hole_number = models.PositiveSmallIntegerField()
    banker      = models.ForeignKey('core.Player', on_delete=models.CASCADE,
                                    related_name='banker_holes_banked')
    # The maximum HE named for this hole, at or under the round ceiling. Null
    # until he announces it — an opponent cannot pick a bet without it.
    max_bet     = models.DecimalField(max_digits=8, decimal_places=2,
                                      null=True, blank=True)
    # The moment nothing above it is editable without a visible correction.
    locked_at   = models.DateTimeField(null=True, blank=True)
    # One decision landing on all three bets, never a per-opponent choice.
    countered   = models.BooleanField(default=False)
    # How the bank passed OUT of this hole, when low net was tied.
    tie_reason  = models.CharField(max_length=20, choices=TIE_CHOICES,
                                   blank=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=['game', 'hole_number'],
                                    name='banker_one_row_per_hole'),
        ]
        ordering = ['hole_number']

    def __str__(self):
        return f'banker hole {self.hole_number}'


class BankerBet(models.Model):
    """One opponent's wager against the banker on one hole.

    `own_multiplier` is 1, 2 (doubled on his own shot) or 3 (tripled — par 3s
    only, where the triple REPLACES the double rather than joining it). The
    banker's counter is not here: it lands on every standing bet at once and
    lives on the hole.
    """

    hole      = models.ForeignKey(BankerHole, on_delete=models.CASCADE,
                                  related_name='bets')
    player    = models.ForeignKey('core.Player', on_delete=models.CASCADE,
                                  related_name='banker_bets')
    amount    = models.DecimalField(max_digits=8, decimal_places=2)
    own_multiplier = models.PositiveSmallIntegerField(default=1)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=['hole', 'player'],
                                    name='banker_one_bet_per_opponent'),
        ]
        ordering = ['id']

    def __str__(self):
        return f'{self.player_id} ${self.amount} x{self.own_multiplier}'


class DreamRoundConfig(models.Model):
    """
    Dream Round — the one side game that spans the whole event.

    Each golfer keeps his best score on each hole NUMBER across every round,
    and those eighteen bests are his card. Lowest total wins.

    Three rulings shape the model, all settled 26 Sep 2026:

    **Matched by hole number, compared TO PAR.** Hole 7 on Friday against hole
    7 on Saturday, whatever course each was played on. A gross total means
    nothing across two courses with different pars, so the kept value is the
    score against THAT round's par for THAT hole — a 4 on the Ridge's par-5 5th
    is a birdie and beats a par 4 on North Links' 5th.

    **Two pools, not one game with a handicap setting.** Gross and Net are
    separate competitions with separate entries and separate money, because a
    golfer may be in one, the other or both. Both are on by default and the
    last one on cannot be turned off — a Dream Round with no pool is not a game.

    **Net strokes are per round, before selection.** That round's handicap at
    full allowance, allocated on that course's stroke index. There is no
    tournament handicap and no blended stroke index: the strokes a golfer got
    on Friday are the strokes that made Friday's score, and the selection then
    picks among scores that are already net.

    The net double-bogey cap is deliberately NOT applied. Only the best score
    on a hole counts, so a ceiling on the worst one changes nothing.

    Entry is a flat fee per pool taken at signup, like every other side game.
    ``*_payouts`` is the usual place table::

        [{'place': 1, 'amount': 160.00}, {'place': 2, 'amount': 80.00}]

    See docs/design-review/handoff-dream-round/HANDOFF.md.
    """
    tournament        = models.OneToOneField(
                            'tournament.Tournament',
                            on_delete=models.CASCADE,
                            related_name='dream_round_config',
                        )

    # ── The two pools ────────────────────────────────────────────────────
    gross_on          = models.BooleanField(default=True)
    net_on            = models.BooleanField(default=True)

    gross_entry_fee   = models.DecimalField(
                            max_digits=8, decimal_places=2, default=0.00,
                            help_text='Per-golfer entry for the GROSS pool.')
    gross_payouts     = models.JSONField(
                            default=list,
                            help_text="[{'place': 1, 'amount': 160.00}, …]")

    net_entry_fee     = models.DecimalField(
                            max_digits=8, decimal_places=2, default=0.00,
                            help_text='Per-golfer entry for the NET pool.')
    net_payouts       = models.JSONField(
                            default=list,
                            help_text="[{'place': 1, 'amount': 160.00}, …]")

    # Ranked but not paid — a guest, or a golfer whose index nobody knows.
    # Same field and the same meaning as every other config that has one.
    excluded_player_ids = models.JSONField(default=list, blank=True)

    class Meta:
        verbose_name = 'Dream Round Config'

    def __str__(self):
        pools = '/'.join(
            p for p, on in (('gross', self.gross_on), ('net', self.net_on)) if on)
        return f'Dream Round ({pools or "no pools"})'

    @property
    def pools(self) -> list:
        """The pools actually being played, in display order."""
        return [p for p, on in (('gross', self.gross_on), ('net', self.net_on)) if on]


class FortyBallsConfig(models.Model):
    """
    40 Balls — the Irish Rumble family's one game where the GROUP decides.

    A foursome gets **40 balls** for the round and a threesome **30**; on each
    hole it spends 0 to k of them, and the best n nets count against n × par.
    Two 3s on a par 4 with two balls spent is −2. Nothing is chosen at setup:
    the count is picked hole by hole, AFTER the scores are in, which is the
    whole game — the group sees its nets and then decides what they are worth.

    So this model holds no ball plan. What the TD sets is how a score is
    measured (`handicap_mode`, `net_percent`, `net_max_double_bogey`) and what
    the round is worth (`entry_fee`, `payouts`); the counts live per hole on
    `FortyBallsHoleCount`.

    **The budget is derived, never stored.** 10 × the group's real-player count,
    read off the roster at scoring time, so a group that loses a player does not
    keep spending a departed man's ten balls. There is no borrowed 4th: a
    phantom cannot choose, and a ball it never hit is not one the group may
    count.

    Re-run each round with its own entry and pool, like Irish Rumble — hence
    round-scoped rather than tournament-scoped, and a multi-round tab reading
    `40 Balls · R2`.

    See docs/design-review/handoff-forty-balls/HANDOFF.md.
    """
    round             = models.OneToOneField(
                            Round, on_delete=models.CASCADE,
                            related_name='forty_balls_config')
    handicap_mode     = models.CharField(
                            max_length=20, choices=HandicapMode.choices,
                            default=HandicapMode.NET)
    #: 50–130 in steps of 5, Net only — the range the app's shared handicap
    #: control offers. Gross ignores it.
    net_percent       = models.PositiveSmallIntegerField(default=100)
    #: The damage limiter, ON by default — net double bogey in Net, gross in
    #: Gross. Applied BEFORE the pick, so a capped score is what the group is
    #: choosing between.
    net_max_double_bogey = models.BooleanField(default=True)

    entry_fee         = models.DecimalField(
                            max_digits=8, decimal_places=2, default=0.00,
                            help_text='Per-golfer entry; the pool is a group prize.')
    payouts           = models.JSONField(
                            default=list,
                            help_text="[{'place': 1, 'amount': 150.00}, …]")

    #: **Which groups are playing — empty means EVERY group in the round.**
    #:
    #: A sixty-player event run on paper in another system can still have a
    #: 40 Balls side game between four of its fifteen groups, and the draw it
    #: is played on is the tournament's own. So participation narrows the
    #: FIELD, not the golfers: 40 Balls ranks groups, so a subset of the
    #: groups is what sparse means here, where the skins pool's subset is of
    #: the golfers.
    #:
    #: Empty = all, for the reason `ANDROID_BOARD_PHONES` is: every round
    #: played before this is the whole field, and a narrowing that defaulted
    #: to nobody would make an existing round's board go blank the moment the
    #: column arrived. It also means the unflighted case is the same code
    #: path, which is what stops the two drifting apart.
    groups            = models.ManyToManyField(
                            'tournament.Foursome', blank=True,
                            related_name='forty_balls_pools',
                            help_text='Empty = every group in the round.')

    class Meta:
        verbose_name = '40 Balls Config'

    def __str__(self):
        return f'40 Balls (round {self.round_id})'


class FortyBallsHoleCount(models.Model):
    """How many balls one group spent on one hole.

    `count` is what the group picked, 0..k. `app_set` marks the ones it had no
    say in — once the remaining budget forces every later hole (`slack 0`) or
    forbids them all (`budget spent`), the app fills them in, and the
    leaderboard draws those amber so a run of 4s reads as arithmetic rather
    than as a choice.
    """
    foursome    = models.ForeignKey(Foursome, on_delete=models.CASCADE,
                                    related_name='forty_balls_counts')
    hole_number = models.PositiveSmallIntegerField()
    count       = models.PositiveSmallIntegerField()
    app_set     = models.BooleanField(default=False)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=['foursome', 'hole_number'],
                                    name='forty_balls_one_count_per_hole'),
        ]
        ordering = ['hole_number']
        verbose_name = '40 Balls Hole Count'

    def __str__(self):
        return f'hole {self.hole_number}: {self.count} balls'


class RoadTripConfig(models.Model):
    """Road Trip — **best m of n rounds, scored to par, with two titles.**

    A trip plays n rounds (2–14), usually at a different course each day, and
    each golfer's best m of them count. Everything else in the app that counts
    rounds does it for ONE championship; a trip runs two side by side, Net and
    Gross, and **each picks its own best rounds** — a golfer's counted set can
    differ between the titles, which is the whole reason they are separate
    competitions rather than two views of one.

    **To par, never to strokes.** Ten courses with ten pars cannot be compared
    on raw totals, so every round is scored against that round's course par.
    That is also what makes a dropped round meaningful: it is dropped on its
    own merit, not because the course was hard.

    **The double bogey cap is set per title**, net on and gross off by default.
    They are different competitions and a ceiling is a rule about one of them;
    forcing a single switch would make the gross title a function of the net
    one's damage limiter.

    The handicap MODE — locked for the trip, or updated before each round —
    decides what index a round is scored on. Either way a round already played
    keeps the handicap it was scored with; see `RoadTripIndexAdjustment`.

    Marked on the tournament by `road_trip` in `active_games`, the same way
    `team_cup` and `team_play` mark their shapes: the trip sits ON TOP of
    ordinary rounds, which keep their own side games and settle among
    themselves.

    See docs/design-review/handoff-road-trip/HANDOFF.md.
    """
    tournament        = models.OneToOneField(
                            'tournament.Tournament',
                            on_delete=models.CASCADE,
                            related_name='road_trip_config')

    # ── The two titles ───────────────────────────────────────────────────
    #: Both on by default, and the last one on cannot be turned off — a trip
    #: with no title is not a championship.
    net_on            = models.BooleanField(default=True)
    gross_on          = models.BooleanField(default=True)

    # ── Handicaps ────────────────────────────────────────────────────────
    LOCKED  = 'locked'
    UPDATED = 'updated'
    HANDICAP_MODES = [
        (LOCKED,  'Locked for the trip'),
        (UPDATED, 'Updated before each round'),
    ]
    #: `updated` is the default: a ten-day trip is long enough for an index to
    #: move, and a golfer playing off a stale number is the complaint this
    #: setting exists to answer.
    handicap_mode     = models.CharField(
                            max_length=10, choices=HANDICAP_MODES,
                            default=UPDATED)

    #: **The index each golfer started the trip on**, `{player_id: '12.3'}`,
    #: captured when the trip is set up.
    #:
    #: Only `locked` mode reads it, and without it that mode would be a label
    #: on nothing: `index_for` would fall through to the golfer's CURRENT
    #: index, which is exactly the number locking is meant to hold still. A
    #: ten-day trip is long enough for a roster index to move — and on a trip
    #: whose own rounds feed the index, it moves BECAUSE of the trip.
    starting_indexes = models.JSONField(default=dict, blank=True)

    #: Net double bogey — par + 2 + the strokes received on the hole.
    net_max_double_bogey   = models.BooleanField(default=True)
    #: Gross double bogey — par + 2, no strokes. Off by default: the gross
    #: title is the scratch competition and a ceiling on it is unusual.
    gross_max_double_bogey = models.BooleanField(default=False)

    class Meta:
        verbose_name = 'Road Trip Config'

    @property
    def titles(self) -> list:
        """The titles actually being played, in display order."""
        return [t for t, on in (('net', self.net_on), ('gross', self.gross_on))
                if on]

    def caps(self, title: str) -> bool:
        return (self.net_max_double_bogey if title == 'net'
                else self.gross_max_double_bogey)

    def __str__(self):
        return f'Road Trip (tournament {self.tournament_id})'


class RoadTripIndexAdjustment(models.Model):
    """One organiser-set index change, from one round onward.

    **A round already played keeps the handicap it was scored with.** That is
    the rule the `from_round_number` exists to keep: an adjustment applies from
    the next UNPLAYED round, never retroactively, so nothing a golfer has
    already signed for moves under him.

    **The reason is required and is shown to the group.** An index cut mid-trip
    is the organiser taking strokes off somebody in a competition he is losing
    money in; stating why on the golfer's own row is what keeps that a ruling
    rather than a rumour.

    Kept as a LOG rather than a field on the membership: a trip can adjust the
    same golfer twice, and the second adjustment has to be able to say what it
    changed from.
    """
    tournament        = models.ForeignKey(
                            'tournament.Tournament', on_delete=models.CASCADE,
                            related_name='road_trip_index_adjustments')
    player            = models.ForeignKey(Player, on_delete=models.CASCADE,
                                          related_name='road_trip_adjustments')
    #: The first round this index applies to — always a round not yet played.
    from_round_number = models.PositiveSmallIntegerField()
    handicap_index    = models.DecimalField(max_digits=4, decimal_places=1)
    reason            = models.CharField(max_length=200)
    created_at        = models.DateTimeField(auto_now_add=True)

    class Meta:
        verbose_name = 'Road Trip Index Adjustment'
        ordering = ['from_round_number', 'created_at']
        indexes = [models.Index(fields=['tournament', 'player'])]

    def __str__(self):
        return (f'{self.player_id} → {self.handicap_index} '
                f'from round {self.from_round_number}')


class SoloGame(models.Model):
    """A round played by ONE golfer, against par.

    Three variants, chosen on the create-round screen rather than here,
    because `handoff-solo-games` puts them on the primary-game chips: stroke
    play (net total against par), a Nassau (front, back and all 18, each a
    match against par) and an 18-hole match.

    **Par is not a player.** No phantom is created and nothing is stored for
    the opponent — every hole is compared with `hole.par` directly. A phantom
    would have to be given a card, which would then need a handicap, a tee and
    a place in every grouping rule in the app, all to represent a number that
    is already on the scorecard.

    **Always Net, and always for fun.** There is no handicap_mode: a solo game
    against par in gross is just stroke play with extra words, and the whole
    point of the allowance is to make par a fair opponent. `net_percent` is
    the only setting and it may go ABOVE 100 — a golfer who wants par to be
    beatable gives himself more, which no other game in the app allows and is
    harmless when nobody is paying.

    There is no entry fee, no payout table and no settlement row. Solo rounds
    are excluded from `round_settlement` by having nothing to contribute.
    """
    class Variant(models.TextChoices):
        STROKE = 'stroke', 'Stroke Play'
        NASSAU = 'nassau', 'Nassau'
        MATCH  = 'match',  'Match Play'

    round        = models.OneToOneField(
                     'tournament.Round', on_delete=models.CASCADE,
                     related_name='solo_game')
    variant      = models.CharField(max_length=10, choices=Variant.choices,
                                    default=Variant.STROKE)
    # Slider on the setup screen. Above 100 is deliberate — see the docstring.
    net_percent  = models.PositiveSmallIntegerField(
                     default=100,
                     validators=[MinValueValidator(50),
                                 MaxValueValidator(130)],
                     help_text='Handicap allowance, 50–130%. May exceed 100%.')
    # Nassau only, and an extra MATCH rather than an extra bet — there is no
    # stake to double. Stored for every variant so switching between them
    # does not lose the switch. Off by default, as `press_mode` is in a real
    # Nassau: a press is something a group opts into.
    auto_press   = models.BooleanField(
                     default=False,
                     help_text='Nassau: a press fires at 2, 4, 6 and 8 down '
                               'to par, running to the end of that nine.')
    created_at   = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f'Solo {self.get_variant_display()} — round {self.round_id}'


class SwatConfig(models.Model):
    """
    Oakmont SWAT — a field-wide team game for 12 or more golfers.

    The field is split into teams of four (snake order by Handicap Index); each
    team is one group, scores its best GROSS ball on a hole, and plays every
    other team a match-play Nassau on those balls. A three-man team's fourth
    ball is a PHANTOM: on each hole, the gross of one "bottom golfer" from a
    team of four, in an order drawn at random when the round starts and never
    shown until the round is over.

    Round-scoped, like 40 Balls. The teams themselves are the round's
    foursomes; this row holds only what is not derivable from them: the stake,
    the fivesome switch, the frozen bands (the snake order, which does not
    follow the TD's later moves) and the phantom's hole-by-hole donor list.

    See docs/design-review/handoff-oakmont-swat/HANDOFF.md.
    """
    round           = models.OneToOneField(
                        Round, on_delete=models.CASCADE,
                        related_name='swat_config')
    #: A FOURSOME golfer's stake per bet. The team stake is 4 x this.
    stake           = models.DecimalField(
                        max_digits=8, decimal_places=2, default=6.00)
    allow_fivesomes = models.BooleanField(default=False)
    #: {player_id: 'A'..'E'} — a golfer's row in the snake order. Frozen when
    #: the teams are dealt, so a TD's later move does not re-band anybody.
    bands           = models.JSONField(default=dict, blank=True)
    #: The phantom's donor for each hole, hole 1 first: 18 player ids, the
    #: bottom golfers shuffled and reshuffled each time the list runs out.
    #: SERVER-SIDE ONLY until the round is complete — a name, or a pattern,
    #: would let a threesome look the score up before it plays the hole.
    phantom_order   = models.JSONField(default=list, blank=True)
    #: True once the TD has moved anybody away from the snake order.
    edited          = models.BooleanField(default=False)
    #: Teams whose turn push has gone out (foursome ids). NULL until the first
    #: score is pushed, which records a baseline WITHOUT announcing it — the
    #: Annandale mechanism, so a round under way never rings for its history.
    announced       = models.JSONField(null=True, blank=True, default=None)

    def __str__(self):
        return f'SWAT · round {self.round_id}'


# ---------------------------------------------------------------------------
# Poker Golf — a version of Spots where the spots deal playing cards
# ---------------------------------------------------------------------------

class PokerGolfGame(models.Model):
    """Poker Golf for one foursome.

    The same spots as Spots, but each one deals a PLAYING CARD from one
    52-card deck instead of paying a stake; the best poker hand at the end
    takes the pot.  Side game only, one foursome, and never beside Spots.

    **Nothing dealt is stored.**  The deck is shuffled once from `seed`, and
    the deal is re-derived from the scores and ticks on every read, so a
    correction quietly changes the hands (design: no "redealt" message).
    Only the SEED, the setup and the hand-ticked facts are rows.
    """
    foursome     = models.OneToOneField(
                    Foursome, on_delete=models.CASCADE,
                    related_name='poker_golf_game')
    status       = models.CharField(
                    max_length=20, choices=MatchStatus.choices,
                    default=MatchStatus.PENDING)
    ante         = models.DecimalField(max_digits=6, decimal_places=2, default=10)
    penalty      = models.DecimalField(max_digits=6, decimal_places=2, default=2)
    #: Which events deal a card / cost a penalty — slugs from
    #: `services.poker_golf.EVENTS`.  Stored so the group's agreement is on
    #: the record, exactly like Spots' `types`.
    types        = models.JSONField(default=list)
    birdie_basis = models.CharField(
                    max_length=8, default='gross',
                    choices=[('gross', 'Gross'), ('net_so', 'Net (strokes off)')])
    net_percent  = models.SmallIntegerField(default=100)
    seed         = models.PositiveIntegerField(default=0)

    def __str__(self):
        return f"Poker Golf — {self.foursome}"


class PokerGolfTick(models.Model):
    """A hand-ticked event: one of each kind per golfer per hole."""
    game        = models.ForeignKey(
                    PokerGolfGame, on_delete=models.CASCADE,
                    related_name='ticks')
    player      = models.ForeignKey(
                    Player, on_delete=models.CASCADE,
                    related_name='poker_golf_ticks')
    hole_number = models.PositiveSmallIntegerField(
                    validators=[MinValueValidator(1), MaxValueValidator(18)])
    kind        = models.CharField(max_length=12)

    class Meta:
        unique_together = ('game', 'player', 'hole_number', 'kind')
        ordering        = ['hole_number', 'player_id', 'kind']


class PokerGolfGreenie(models.Model):
    """Who took the greenie on one par 3, or nobody.  No carry-over."""
    game        = models.ForeignKey(
                    PokerGolfGame, on_delete=models.CASCADE,
                    related_name='greenies')
    hole_number = models.PositiveSmallIntegerField(
                    validators=[MinValueValidator(1), MaxValueValidator(18)])
    player      = models.ForeignKey(
                    Player, on_delete=models.CASCADE, null=True, blank=True,
                    related_name='poker_golf_greenies')

    class Meta:
        unique_together = ('game', 'hole_number')
        ordering        = ['hole_number']


class WolfHammerGame(models.Model):
    """
    Wolf Hammer (No Laying Up) for one foursome.

    A fixed Wolf order for holes 1-15, the golfer furthest down in money as
    Wolf from the 16th (who also sets the dot at x1/x2/x3), a call that
    multiplies the hole, a hammer either side may throw, and junk dots. Every
    dot is zero-sum; the money is dots x the dot value x the hole's multiplier.

    Only setup, the call, the late dot, the hammer log and the junk ticked by
    hand are stored. Dots, money and the running tab are derived on every
    read from the scores, so a corrected score re-derives them.
    """
    foursome      = models.OneToOneField(
                        Foursome, on_delete=models.CASCADE,
                        related_name='wolf_hammer_game')
    #: Player ids in Wolf order (card ids), Wolf on holes 1-15 by this order.
    order         = models.JSONField(default=list)
    dot_value     = models.DecimalField(max_digits=8, decimal_places=2,
                                        default=1)
    #: The Hole dot's basis — strokes off the low man, or gross. No full net.
    handicap_mode = models.CharField(
                        max_length=20, choices=HandicapMode.choices,
                        default=HandicapMode.STROKES_OFF)
    net_percent   = models.PositiveSmallIntegerField(default=100)
    #: Slugs of the junk items this group plays (the Hole dot is always on).
    junk          = models.JSONField(default=list)

    def __str__(self):
        return f"Wolf Hammer - {self.foursome}"


class WolfHammerHole(models.Model):
    """One hole's call, late dot and hammer log."""
    game          = models.ForeignKey(
                        WolfHammerGame, on_delete=models.CASCADE,
                        related_name='holes')
    hole_number   = models.PositiveSmallIntegerField()
    CALLS = [('blind', 'Blind'), ('drive', 'Wolf drive'),
             ('partner', 'Partner'), ('lone', 'Lone')]
    call          = models.CharField(max_length=8, choices=CALLS, blank=True,
                                     default='')
    partner       = models.ForeignKey(
                        'core.Player', null=True, blank=True,
                        on_delete=models.SET_NULL, related_name='+')
    #: The dot's multiplier from the 16th (set by the Wolf), 1-3.
    late_mult     = models.PositiveSmallIntegerField(default=1)
    #: Which side threw first: 1 = the Wolf's side, 2 = the others.
    first_thrower = models.PositiveSmallIntegerField(null=True, blank=True)
    #: [{'answer': 'take'|'reject'|'boomerang_take'|'boomerang_reject'}] one
    #: per throw; who threw is derived from the first thrower and the holder.
    hammer        = models.JSONField(default=list)

    class Meta:
        unique_together = [('game', 'hole_number')]


class WolfHammerJunk(models.Model):
    """A junk item ticked by hand for one golfer on one hole."""
    game          = models.ForeignKey(
                        WolfHammerGame, on_delete=models.CASCADE,
                        related_name='junk_ticks')
    hole_number   = models.PositiveSmallIntegerField()
    player        = models.ForeignKey(
                        'core.Player', on_delete=models.CASCADE,
                        related_name='+')
    kind          = models.CharField(max_length=20)

    class Meta:
        unique_together = [('game', 'hole_number', 'player', 'kind')]
