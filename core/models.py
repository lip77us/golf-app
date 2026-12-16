from django.conf import settings
from django.db import models
from django.core.validators import MinValueValidator, MaxValueValidator

from accounts.scoping import AccountScopedManager
from core.handicap_math import round_half_up


# ---------------------------------------------------------------------------
# ENUMS / CHOICES
# ---------------------------------------------------------------------------

class GameType(models.TextChoices):
    IRISH_RUMBLE    = 'irish_rumble',    'Irish Rumble'
    # Better Ball: the same competition as Irish Rumble — every group's best N
    # nets ranked against the whole field — with the count FIXED for all
    # eighteen holes instead of moving as the round goes on.
    #
    # **Not a variant of Rumble, and the difference is not a setting.** Rumble's
    # moving count IS the game; a count that never moves is a different game a
    # golfer plays differently, so it is its own entry in the list with its own
    # setup (`handoff-foursome-formats/HANDOFF.md` §1). It shares Rumble's
    # engine — one flat segment through the same best-N-per-hole walk — and
    # Rumble's money model unchanged: a field pool paid to the winning GROUP
    # and split among its REAL golfers, since a borrowed 4th cannot be paid.
    BETTER_BALL     = 'better_ball',     'Better Ball'
    # Hot Spot: one golfer ANCHORS each hole — his score counts whatever it is —
    # and the team adds the best net of the other three.  Same family as Irish
    # Rumble (a field of foursomes, one pool, paid to the winning GROUP) and it
    # shares Rumble's engine for handicap, the net-double-bogey cap and the
    # borrowed 4th.  What is its own is the per-hole SELECTION: Rumble takes the
    # best N of four, Hot Spot takes one FIXED golfer plus the best of the rest,
    # so a bad hole from the anchor cannot be hidden.  The anchor rotates on an
    # order each group sets on the first tee, which is why it is not a Rumble
    # variant: the count is not a setting, the identity of the counted ball is.
    # **Renamed Hot Seat on 15 Oct 2026; the stored value stays
    # ``hot_spot``.**  Renaming the value would orphan every round that
    # has one, so the slug is history and the label is the name.  Code,
    # routes and comments below still read hot_spot/Hot Spot for the same
    # reason — only strings a golfer reads changed.
    HOT_SPOT        = 'hot_spot',        'Hot Seat'
    NASSAU          = 'nassau',          'Nassau'
    # Nassau over the holes actually played, as ONE match (no F9/B9 split) with
    # presses — the Nassau to reach for on a 9-hole / partial round.
    NASSAU_NINE     = 'nassau_nine',     'Nassau Nine'
    # Singles Match: a 1-v-1, 18-hole Overall-only Nassau.  Rides on the same
    # NassauGame model as NASSAU (distinguished by NassauGame.game_type), so a
    # foursome can run a Singles Match AND a team Nassau at once with different
    # teams — see NassauGame.
    MATCH_18        = 'match_18',        'Singles Match'
    # Triple Nassau: three players, three simultaneous 1-v-1 Nassaus (a
    # round-robin) driven by one setup.  Implemented as a TripleNassauGame
    # container over three child NassauGame rows (game_type triple_1/2/3),
    # each handicapped on its own PAIR (not the field), settled per-player
    # across their two matches.  See games.TripleNassauGame / services.triple_nassau.
    TRIPLE_NASSAU   = 'triple_nassau',   'Triple Nassau'
    # Annandale Friday: one group of FIVE or SIX on one card. The group splits
    # into teams and the teams make three better-ball Nassaus — three pairs,
    # each playing the other two (6), or a pair against each pair of a three
    # (5). Implemented like Triple Nassau: an AnnandaleFridayGame container
    # over three child NassauGame rows (game_type af_1/2/3), handicapped off
    # the FIELD low so a golfer gets the same strokes in every match. See
    # games.AnnandaleFridayGame / services.annandale_friday.
    ANNANDALE_FRIDAY = 'annandale_friday', 'Annandale Friday'
    SIXES           = 'sixes',           'Sixes'
    PINK_BALL       = 'pink_ball',       'Pink Ball'
    # Dream Round: a MULTI-ROUND field-wide side game. Each golfer keeps his best
    # score on each hole NUMBER across every round of the event, and those
    # eighteen bests are his card. Matched by hole number across courses and
    # compared TO PAR, so a 4 on one course's par-5 5th beats a 4 on another's
    # par-4 5th. Two separate pools, gross and net. Individual events only,
    # 2+ rounds, every round 18 holes.
    DREAM_ROUND     = 'dream_round',     'Dream Round'
    # 40 Balls: a tournament GROUP game in the Irish Rumble family, and the one
    # where the group chooses how many balls count — AFTER seeing the hole's
    # nets. A foursome gets 40 balls for the round (a threesome 30) and spends
    # 0..k of them a hole; the best n nets count against n × par. A round runs
    # one of 40 Balls, Irish Rumble or Better Ball, never two.
    FORTY_BALLS     = 'forty_balls',     '40 Balls'
    SWAT            = 'oakmont_swat',    'Oakmont SWAT'
    SCRAMBLE        = 'scramble',        'Scramble'
    # Team-ball cup formats — one ball a side, entered as a single team score
    # per hole (no per-golfer score).  All route through TeamHoleScore + the
    # team score-entry screen; the app records only the team score and does not
    # track drives / turn order.  Scramble (above) is the 4-a-side one-group
    # form (blue group vs red group, stroke-play net total); these two are the
    # 2-a-side pair forms played 2v2 inside one group (match play):
    #   FOURSOMES       — alternate shot (partners alternate on one ball).
    #   TWO_MAN_CHAPMAN — both drive, swap, pick one ball, alternate in.
    FOURSOMES       = 'foursomes',       'Foursomes'
    TWO_MAN_CHAPMAN = 'two_man_chapman', 'Two-man Chapman'
    STABLEFORD      = 'stableford',      'Stableford'
    # Tilt: a Stableford with a multiplier (No Laying Up) — its own game.
    TILT            = 'tilt',            'Tilt'
    # Six Point Scotch: a Fourball worth six points a hole (Umby = 12).
    SIX_POINT_SCOTCH = 'six_point_scotch', 'Six Point Scotch'
    # Wolf Hammer (No Laying Up): Wolf with a hammer and junk dots.
    WOLF_HAMMER     = 'wolf_hammer',     'Wolf Hammer'
    SKINS           = 'skins',           'Skins'
    # Multi-Foursome Skins: round-level skins pool across every participating
    # foursome.  Players opt in individually (roster is explicit, not the
    # union of foursome rosters).  Lowest score on a hole wins 1 skin;
    # ties kill the skin (no carryover, no junk).  Mutually exclusive with
    # any other multi-foursome game, but compatible with per-foursome side
    # games (sixes, points-531, single-foursome skins, etc.) running
    # simultaneously inside each group.
    MULTI_SKINS     = 'multi_skins',     'Multi-Group Skins'
    LOW_NET_ROUND   = 'low_net_round',   'Low Net (Round)'
    LOW_NET         = 'low_net',         'Low Net Championship'
    # Points 5-3-1: a 3-player, per-hole points game.  Per-hole rank awards
    # 5/3/1 points with tie-splitting (so each hole always pays out 9
    # points total).  Settles against a "par" of 3 points per hole: a
    # 55-point player over 18 holes wins 1 bet_unit.  Because the sum of
    # points on every hole is 3 × 3 = 9, the money sums to zero across
    # the three players.  The casual-round UI restricts this game to
    # foursomes with exactly three real players and is mutually
    # exclusive with Sixes.
    POINTS_531      = 'points_531',      'Points 5-3-1'
    # Three-Person Match: tournament game for a 3-player group.  Phase 1
    # (holes 1–9) uses Points 5-3-1 to seed the players; phase 2 (holes
    # 10–18) is 1v1 match play between the top two finishers.  Tie-breaking
    # rules handle 3-way ties (continue 5-3-1) and 2nd/3rd-place ties
    # (concurrent sub-match + 1st plays best ball simultaneously).
    THREE_PERSON_MATCH = 'three_person_match', 'Three-Person Match'
    # Match Play: single-elimination bracket for a 4-player foursome.
    # Holes 1–9 host two semi-finals (player1 vs player2, player3 vs
    # player4).  Holes 10–18 host the Final (winners) plus a 3rd-place
    # consolation match (losers).  Bracket structure + per-hole match-up
    # net comparison live in services/match_play.py and
    # games/models.py MatchPlayBracket/Match/HoleResult.  Used as a
    # casual single-foursome game and as a tournament per-foursome side
    # game alongside Stroke Play.
    MATCH_PLAY      = 'match_play',      'Mini Singles Bracket'
    # Quota Nassau: two-player Stableford-vs-quota comparison, Nassau style.
    # Quota = 36 − course_handicap_index. Compare score-vs-quota at F9/B9/18.
    # Used as the per-foursome game type in Ryder Cup rounds.
    QUOTA_NASSAU    = 'quota_nassau',    'Quota Nassau'
    # Singles Nassau: two 1v1 Nassau matches per foursome (F9/B9/Overall each).
    # Uses MatchPlayBracket for score tracking.
    # Cup multiplier: pv × 6 per foursome (2 matches × 3 segments).
    SINGLES_NASSAU  = 'singles_nassau',  'Singles Nassau'
    # 18-Hole Singles: two 1v1 stroke/match-play singles per foursome,
    # 18-hole overall result only — no F9/B9 breakdown.
    # Cup multiplier: pv × 2 per foursome (2 matches × 1 point each).
    SINGLES_18      = 'singles_18',      '18-Hole Singles'
    # One-Round Ryder Cup ("Triple Cup"): a foursome plays one 18-hole
    # match split into three 6-hole segments — Fourball (best-ball),
    # Foursomes (alt-shot), and Singles.  In the canonical 2v2 the
    # singles segment is two simultaneous 1v1 matches, yielding 4
    # matches per foursome.  Works as both a cup game (slots into
    # RyderCupFoursomeConfig) and a casual game for 2-4 players.
    # Cup multiplier: pv × 4 per foursome (2v2 case).
    TRIPLE_CUP      = 'triple_cup',      'One-Round Triple Cup'
    # Wolf: a 3- or 4-player casual game.  On each hole one player is the
    # "Wolf" (a rotation the group sets, like Pink Ball's carrier order),
    # who tees last and then either takes a partner (4-player only → 2v2),
    # goes Lone Wolf (1-vs-rest, higher stake), or Blind Wolf (declared
    # pre-tee, highest stake).  Best ball per side decides the hole.  Points
    # are a zero-based system: the winning side splits a per-hole pot and
    # the losing side splits its negative, so every scored hole nets to
    # zero.  Point values (lone / blind / team-win) and a couple of options
    # (wolf-loses-ties, non-wolf clean-win bonus) are configurable.  In a
    # 4-player game, holes 17–18 hand the Wolf to whoever is in last place.
    WOLF            = 'wolf',            'Wolf'
    # Rabbit: a 3-player game.  The first to win a hole outright "catches"
    # the rabbit and runs ahead; they hold it until an opponent beats them
    # on a hole, which frees it (up for grabs again).  In accumulate mode
    # the holder builds a lead (+1 per hole won, −1 per hole lost) and only
    # loses the rabbit when the lead hits 0; in stop mode the first loss
    # frees it.  Played as 1×18, 2×9, or 3×6 segments — whoever holds the
    # rabbit at the end of a segment wins that share of the pot.
    RABBIT          = 'rabbit',          'Rabbit'
    # Las Vegas: a 2v2 game.  Each team forms a 2-digit number from its two
    # net scores (low = tens, high = ones, each digit capped at 9); the lower
    # number wins the hole and scores the difference.  A gross birdie either
    # flips the opponents' digits or multiplies the points (per setup), and
    # tied holes can carry.
    VEGAS           = 'vegas',           'Las Vegas'
    # Fourball: a 4-player casual game.  Two fixed teams of two play a
    # single 18-hole 2v2 best-ball match — each player plays their own
    # ball and the better (lower) of the two partners' scores is the
    # team's score for the hole.  The match is decided by holes won /
    # lost / halved (up/down, dormie/early-finish like Match Play).
    # Handicap: Net (with %), Gross, or Strokes-Off-Low (with %).
    # Settlement: a single match bet — the winning team collects, a
    # halved match is a push.  Engine in services/fourball.py and
    # games/models.py FourballGame/Team/HoleResult.
    FOURBALL        = 'fourball',        'Fourball'
    # Two-man scramble and alternate shot as a 2v2 MATCH in one group: two
    # fixed pairs, ONE score a side a hole, the lower (net) pair score wins
    # the hole, closing out like any match.  They ride the FourballGame
    # tables (`ball_format`), so the match, money, board and receipt are
    # Fourball's; only the score a side makes differs.
    SCRAMBLE_MATCH  = 'scramble_match',  'Two-man Scramble'
    ALTERNATE_SHOT_MATCH = 'alternate_shot_match', 'Alternate Shot'
    # Capture add-on: user-defined per-hole achievements tallied by hand
    # (greenie, sandy, barky, …), settled on their own pot.  Engine in
    # services/spots.py and games/models.py SpotsGame/SpotsPlayerHoleResult.
    SPOTS           = 'spots',           'Spots'
    POKER_GOLF      = 'poker_golf',      'Poker Golf'
    # Honors: a side-game-only carry-token points game.  Win a hole outright
    # net and you take "the honor"; you keep it (and score 1 point) every hole
    # until someone else wins a hole outright.  A tied hole never beats the
    # holder.  Derived from entered scores (no manual capture); Net/Gross/
    # Strokes-Off-Low; settled via the shared wager engine (vs-average /
    # pay-above / pay-leader / pool).  Engine in services/honors.py and
    # games/models.py HonorsGame/HonorsHoleResult.
    HONORS          = 'honors',          'Honors'
    # Survivor: a 3-player horse race.  On an ELIMINATION hole the worst
    # score is knocked out (the two worst tying eliminates nobody and the
    # hole repeats); the surviving two then play a DECIDER hole head-to-head
    # for the pot, a tie carrying them to the next hole.  The moment a
    # Survivor is decided a fresh one starts on the very next hole with all
    # three back in — so an 18-hole round yields up to nine.  The round's
    # LAST hole settles whatever is standing: with three alive the low ball
    # wins outright (any tie for low is no blood), with two alive a tie
    # splits the eliminated player's entry.  Every player antes the stake per
    # Survivor, so the winner is +2 and the others −1 each.  Net (with %) /
    # Gross / Strokes-Off-Low, full-round allocation only (a Survivor's
    # length isn't known until it ends).  Engine in services/survivor.py and
    # games/models.py SurvivorGame/SurvivorHoleResult.  See docs/survivor.md.
    SURVIVOR        = 'survivor',        'Survivor'
    # Sequoya 3s: four golfers, SIX three-hole matches, 2v2 best ball net.
    # Four golfers split 2v2 in exactly three ways and there is no fourth, so
    # only match 1's pairing is chosen — 2 and 3 are the rotation and 4-6
    # repeat them, which is what makes every golfer partner every other twice.
    # Presses are separate BETS at the same amount, never a doubling.
    # Engine in services/sequoya_threes.py.
    SEQUOYA_THREES  = 'sequoya_threes',  'Sequoya 3s'
    BANKER          = 'banker',          'Banker'


class RoundStatus(models.TextChoices):
    PENDING     = 'pending',    'Pending'
    IN_PROGRESS = 'in_progress','In Progress'
    COMPLETE    = 'complete',   'Complete'


class MatchStatus(models.TextChoices):
    PENDING     = 'pending',    'Pending'
    IN_PROGRESS = 'in_progress','In Progress'
    COMPLETE    = 'complete',   'Complete'
    HALVED      = 'halved',     'Halved'


class TeamSelectMethod(models.TextChoices):
    LONG_DRIVE    = 'long_drive',    'Long Drive'
    RANDOM        = 'random',        'Random'
    REMAINDER     = 'remainder',     'Remainder'
    LOSER_CHOICE  = 'loser_choice',  "Loser's Choice"


class PlayerSex(models.TextChoices):
    """
    Designation used to pick the appropriate tee (most courses have
    separate men's and women's tees: e.g. 'White' for men, 'Red W' for
    women).  We're matching the course's own tee designations, not
    making any claim about the player beyond which tee they play.
    """
    MALE   = 'M', 'Male'
    FEMALE = 'W', 'Female'


class HandicapMode(models.TextChoices):
    """
    How per-hole scores are adjusted for handicap in a game.

    NET    — each player's playing handicap (optionally scaled by net_percent)
             is allocated by hole stroke index; net_score = gross - strokes.
    GROSS  — no strokes given; raw gross scores are used.
    STROKES_OFF — reserved for a future mode where the low-handicap player
                  plays to 0 and everyone else gets (own HCP - low HCP)
                  strokes allocated by hole index.
    """
    NET          = 'net',          'Net'
    GROSS        = 'gross',        'Gross'
    STROKES_OFF  = 'strokes_off',  'Strokes Off Low'


class SpotType(models.TextChoices):
    """The named spots a group can agree to play for.

    **A fixed vocabulary with a catch-all, not a taxonomy the user grows.**
    The group ticks which of these are in play at setup, which is the
    agreement that stops the 18th-green argument about whether pollies
    counted; `OTHER` carries whatever they play that is not on the list.

    Three kinds, and the difference decides where each is captured:

    * **GREENIE** is the one the app can PLACE. It knows the pars, so it
      knows the par 3s, and a greenie is one winner or nobody — a pick, not a
      tally. That is also what makes the carry possible.
    * **BIRDIE** and **EAGLE** are READ FROM THE SCORES and never appear on
      the hole card at all.
    * everything else is a tick on the spots sheet.

    **One of each per golfer per hole** — two bunkers on a par 5 is one
    sandy — so every one of them is on or off, never a count.

    All of them pay the same stake. `EAGLE` pays 2 and a carried greenie pays
    what it is worth; those are counts, not prices. `SNAKE` is the only one
    that pays the other way: see `services.spots.SPOT_META`.
    """
    GREENIE = 'greenie', 'Greenie'
    SANDY   = 'sandy',   'Sandy'
    POLEY   = 'poley',   'Poley'
    BIRDIE  = 'birdie',  'Birdie'
    EAGLE   = 'eagle',   'Eagle or better'
    CHIPPY  = 'chippy',  'Chippy'
    BARKY   = 'barky',   'Barky'
    HOGAN   = 'hogan',   'Hogan'
    SNAKE   = 'snake',   'Snake'
    OTHER   = 'other',   'Other'


# ---------------------------------------------------------------------------
# CORE MODELS
# ---------------------------------------------------------------------------

class Player(models.Model):
    """
    A real golfer. handicap_index is the WHS index (e.g. 14.2).
    Course handicap is calculated per-round per-tee using:
        CH = round( handicap_index × (slope / 113) + (course_rating - par) )
    is_phantom flags ghost players created to pad 3-somes to 4.

    `account` is the tenant boundary — every Player lives inside exactly
    one Account.  The phantom (is_phantom=True) singleton is shared
    across accounts via a per-account row; we keep one phantom per
    account so scoring code that filters by `account` continues to
    find a phantom player without leaking across tenants.
    """
    account         = models.ForeignKey(
                        'accounts.Account',
                        on_delete=models.CASCADE,
                        related_name='players',
                        help_text="Tenant this player belongs to.",
                    )
    user            = models.OneToOneField(
                        settings.AUTH_USER_MODEL,
                        on_delete=models.SET_NULL,
                        null=True, blank=True,
                        related_name='player_profile',
                        help_text="Linked Django user account for API token auth."
                    )
    name            = models.CharField(max_length=100)
    # Short, compact label used wherever the UI would otherwise compute
    # initials (e.g. Sixes team abbreviations).  Up to 5 characters.
    # When left blank on save() we auto-fill from the player's name using
    # the initials-of-first-two-words convention so existing screens keep
    # their current look with zero extra data entry.  Callers may override
    # at any time via the admin or the player form.
    short_name      = models.CharField(
                        max_length=5, blank=True,
                        help_text="Short display label (max 5 chars). "
                                  "Auto-defaults to initials of first two "
                                  "name words when left blank.",
                    )
    email           = models.EmailField(blank=True)
    phone           = models.CharField(max_length=20, blank=True)
    # True when `phone` was copied from a Halved member the owner found by NAME
    # search rather than typed in themselves.  The number still has to live
    # here — it is the join key for "on the app", for the authoritative
    # handicap, and for keeping that member out of future search results — but
    # the owner was never shown it, so PlayerSerializer blanks it on the way out
    # and refuses to let an empty write clear it.  False for every golfer whose
    # number the owner actually knows.
    phone_from_directory = models.BooleanField(
                        default=False,
                        help_text="Phone came from a name-search match rather "
                                  "than from the owner; never expose it.",
                    )
    # GHIN (Golf Handicap and Information Network) number — the golfer's
    # national handicap id.  Blank for golfers without one.  Populated by the
    # Golf Genius roster import (services/genius_import.py) and a natural key
    # for future handicap-service sync / re-import matching.
    ghin            = models.CharField(
                        max_length=10, blank=True, db_index=True,
                        help_text="GHIN number; blank if the golfer has none.",
                    )
    handicap_index  = models.DecimalField(
                        max_digits=4, decimal_places=1,
                        validators=[MinValueValidator(-10), MaxValueValidator(54)]
                    )
    # Drives which tee the player gets by default during round setup.
    # Tees are filtered by this (plus any unisex tees) and then sorted
    # by Tee.sort_priority, so a course with multiple matching tees
    # (e.g. Black-M / Blue-M / White-M) can still surface the right
    # default rather than sorting alphabetically.  Nullable would be
    # nice for privacy but the tee picker needs a value, so default M.
    sex             = models.CharField(
                        max_length=1,
                        choices=PlayerSex.choices,
                        default=PlayerSex.MALE,
                        help_text="Determines the default tee during round setup.",
                    )
    is_phantom      = models.BooleanField(default=False)
    # This golfer's home course.  Personal preference of a logged-in golfer —
    # pinned to the top of the course picker's default (pre-search) list so a
    # regular player picks their usual course in one tap.  SET_NULL so deleting
    # a course never blocks; related_name='+' since we never reverse-query it.
    home_course     = models.ForeignKey(
                        'core.Course',
                        on_delete=models.SET_NULL,
                        null=True, blank=True,
                        related_name='+',
                        help_text="Golfer's home course; pinned atop the course "
                                  "picker's default list.",
                    )
    created_at      = models.DateTimeField(auto_now_add=True)

    objects         = AccountScopedManager()

    def effective_handicap_index(self):
        """The handicap index to use for this golfer's scoring.

        Simply the locally-stored value: every account keeps its OWN editable
        copy of a golfer's index.  A registered golfer's own index is kept in
        sync across their friends' copies by PROPAGATION on edit (a push when
        they change their own profile), not by a read-time override — see
        api.views.propagate_canonical_index.
        """
        return self.handicap_index

    def course_handicap(self, tee):
        """
        Calculate course handicap for a given Tee.
        Returns an integer per WHS rules, using this golfer's locally-stored
        index (kept current for connected golfers via index propagation).
        """
        from core.handicap_math import course_handicap_exact, tee_hole_count
        ch = course_handicap_exact(
            self.effective_handicap_index(), tee.slope, tee.course_rating,
            tee.par, tee_hole_count(tee))
        return round_half_up(ch)

    @staticmethod
    def default_short_name_for(name: str) -> str:
        """
        Compute the default short_name for a player with the given full name.
        Takes the first letter of each of the first two whitespace-separated
        words, uppercased.  Clamped to 5 characters to match the field
        max_length.  Exposed as a staticmethod so the mobile form can
        pre-compute the same default before the row is saved.
        """
        parts = (name or '').strip().split()
        initials = ''.join(p[0].upper() for p in parts[:2] if p)
        return initials[:5]

    def save(self, *args, **kwargs):
        # Auto-fill short_name from initials when left blank so existing
        # callers and fixtures don't need updating and existing UI that
        # shows initials keeps working seamlessly.
        if not self.short_name:
            self.short_name = self.default_short_name_for(self.name)
        super().save(*args, **kwargs)

    def __str__(self):
        suffix = ' (phantom)' if self.is_phantom else ''
        return f"{self.name}{suffix}"


class FavoriteGolfer(models.Model):
    """
    One golfer's shortlist of the people they actually play with.

    The roster is every golfer you have ever played with, which by the second
    season is a scroll; a favorite is the mark that cuts it back to the nine
    names that turn up most weeks.  Owned by the USER, not the account: two
    members of the same account keep separate shortlists, and being favorited
    is never visible to the golfer favorited — it appears on no leaderboard,
    receipt or share card.

    The player still lives in the owner's account, so a favorite is only ever
    a pointer inside the tenant boundary; there is nothing cross-account here.
    """
    owner       = models.ForeignKey(
                    settings.AUTH_USER_MODEL,
                    on_delete=models.CASCADE,
                    related_name='favorite_golfers',
                    help_text="The user whose shortlist this is.",
                  )
    player      = models.ForeignKey(
                    'core.Player',
                    on_delete=models.CASCADE,
                    related_name='favorited_by',
                    help_text="The golfer on the shortlist.",
                  )
    created_at  = models.DateTimeField(auto_now_add=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=['owner', 'player'],
                name='core_favoritegolfer_owner_player_unique',
            ),
        ]
        ordering = ['id']

    def __str__(self):
        return f"{self.owner} ★ {self.player}"


class Course(models.Model):
    """
    A golf course that has multiple tees.

    `account` is the tenant boundary — courses are per-account so each
    group maintains its own catalog (their actual home courses, plus
    any custom layouts).  Two accounts may both have a "Pebble Beach"
    row with independent edits and tee configurations.
    """
    account         = models.ForeignKey(
                        'accounts.Account',
                        on_delete=models.CASCADE,
                        related_name='courses',
                        help_text="Tenant this course belongs to.",
                    )
    name            = models.CharField(max_length=150)
    # Provenance: the GolfCourseAPI course id this row was imported from, if
    # any (NULL for manually pasted / created courses).  Courses are still
    # OWNED per-account, so this is intentionally NOT unique — the same
    # real-world course imported into N accounts yields N rows sharing this
    # id.  Persisted from the first self-signup onward so we can recognize
    # "the same course" across accounts later (e.g. to dedupe imports or
    # migrate to a shared course catalog) without a costly backfill.
    golf_api_id     = models.CharField(
                        max_length=64, null=True, blank=True, db_index=True,
                        help_text="Source GolfCourseAPI course id when imported "
                                  "from there; NULL for manual courses.",
                    )
    # Catalog propagation watermark.  The CatalogCourse.data_version this clone
    # last absorbed (see services/catalog.py sync_course_from_catalog).  0 means
    # "never synced from the catalog"; the lazy tee-picker sync compares this to
    # the catalog's current data_version and refreshes uncurated tees when it's
    # behind.  Local to the account, like the rest of the clone.
    catalog_synced_version = models.PositiveIntegerField(
                        default=0,
                        help_text="Last CatalogCourse.data_version this account "
                                  "copy synced from; 0 = never.",
                    )
    # Location (from the course database) — used to display and disambiguate
    # courses (e.g. "Lincoln Park — Chicago, IL") and to power name/city search.
    # Carried onto the account copy when cloned from the shared catalog.
    city            = models.CharField(max_length=80, blank=True)
    state           = models.CharField(max_length=80, blank=True)
    country         = models.CharField(max_length=80, blank=True)
    #: The tee this course's handicaps are measured from, by default.
    #: At Tilden that is men's White. Kept on the COURSE rather than copied
    #: into each event because that is what makes it stable: a TD who plays
    #: two courses should not inherit the wrong basis from whichever event
    #: ran last, and a new tournament here picks this up with nobody setting
    #: it. A round or a tournament may still override.
    #: Null = the shipped per-group rule. See scoring.handicap.basis_rating_for.
    default_basis_tee = models.ForeignKey(
                        'core.Tee', on_delete=models.SET_NULL,
                        null=True, blank=True, related_name='+',
                        help_text='Measure handicaps here from this tee. '
                                  'Blank = lowest par in each group.',
                    )

    latitude        = models.DecimalField(max_digits=9, decimal_places=6,
                                          null=True, blank=True)
    longitude       = models.DecimalField(max_digits=9, decimal_places=6,
                                          null=True, blank=True)
    #: Set on the 18-hole course derived from a NINE-hole one so it can be
    #: played twice (services/doubled_course.py). Null for every real course.
    #: It is a separate Course rather than extra tees on the nine because the
    #: hole universe is read off a course's tees (`course_hole_count`), so an
    #: 18-hole tee beside the nine-hole ones would turn every ordinary nine-hole
    #: round there into a partial round of an 18-hole course.
    doubled_of      = models.ForeignKey(
                        'self', null=True, blank=True,
                        on_delete=models.SET_NULL, related_name='doubled',
                        help_text='The nine-hole course this one plays twice.',
                    )
    created_at      = models.DateTimeField(auto_now_add=True)

    objects         = AccountScopedManager()

    def __str__(self):
        return self.name


class Tee(models.Model):
    """
    One tee set at one course. holes is a list of 18 dicts:
        [{ "number": 1, "par": 4, "stroke_index": 7, "yards": 412 }, ...]
    stroke_index (1–18) is used to allocate handicap strokes per hole.
    """
    course          = models.ForeignKey(Course, on_delete=models.CASCADE, related_name='tees')
    tee_name        = models.CharField(max_length=50)   # e.g. "White", "Blue"
    slope           = models.PositiveSmallIntegerField(
                        validators=[MinValueValidator(55), MaxValueValidator(155)]
                    )
    course_rating   = models.DecimalField(max_digits=4, decimal_places=1)
    par             = models.PositiveSmallIntegerField(default=72)
    holes           = models.JSONField()                # list of 18 hole dicts (see above)
    # Which sex this tee is intended for.  Null = unisex (e.g. Black /
    # Championship tees played from by low-handicap players of either
    # sex).  Used alongside Player.sex to narrow the tee picker default.
    sex             = models.CharField(
                        max_length=1,
                        choices=PlayerSex.choices,
                        null=True, blank=True,
                        help_text="Tee designation. Null for unisex.",
                    )
    # Lower number = more commonly-used tee.  When multiple tees match
    # the player's sex, the lowest sort_priority is the default.
    # Example ordering for a men's side: Black=10, Blue=20, White=30.
    # Women's side: Red W=30.  Unisex Black could be 10 for both.
    sort_priority   = models.PositiveSmallIntegerField(
                        default=100,
                        help_text="Lower = more default. Used to pick the "
                                  "default tee for a player of a given sex.",
                    )
    # Copy-on-write revisioning.  A Tee row is IMMUTABLE once a round
    # references it (FoursomeMembership.tee is PROTECT): when its hole geometry
    # is re-rated / re-imported, the old row is RETIRED — this FK points at its
    # replacement — and a new current row is created.  So completed rounds keep
    # the exact par + stroke-index data they were scored against (every scoring
    # service reads those LIVE from tee.holes), while new rounds pick up the
    # re-rate.  null == current revision.  See services/tee_revisions.py.
    superseded_by   = models.ForeignKey(
                        'self', null=True, blank=True,
                        on_delete=models.SET_NULL,
                        related_name='supersedes',
                        help_text="Replacement row when this tee was re-rated; "
                                  "null means this is the current revision.",
                    )
    # Provenance / curation — mirrors CatalogTee (see docs/catalog-curation-and-
    # updates.md).  `origin` records where this account tee came from; `curated`
    # means "a human made this a deliberate local variant — a catalog re-sync
    # must NOT overwrite or delete it".  clone_catalog_to_account() stamps cloned
    # tees origin='api'/curated=False so USGA re-rates flow into them; a
    # hand-added local tee (e.g. a re-rated "White-Sixes" extra, a combo tee) is
    # curated=True and is skipped by sync_course_from_catalog() forever.
    ORIGIN_API    = 'api'
    ORIGIN_MANUAL = 'manual'
    ORIGIN_CHOICES = [(ORIGIN_API, 'GolfCourseAPI'), (ORIGIN_MANUAL, 'Manual')]
    origin  = models.CharField(max_length=8, choices=ORIGIN_CHOICES,
                               default=ORIGIN_API)
    curated = models.BooleanField(
        default=False,
        help_text='Deliberate local variant — protected from catalog re-sync '
                  'overwrite/delete.')

    # A TD-built re-index of another tee: same par, yards, rating and slope —
    # only the stroke index differs.  Non-null means "this is a custom set, and
    # THAT is the tee it was built from".
    #
    # It is a real Tee row on purpose: the picker, round setup and every scoring
    # service then work with no change at all.  What the FK adds is (a) the
    # marker the app needs to label it in the picker, so a golfer who notices
    # their stroke landed somewhere new gets an answer, and (b) the source row
    # the editor draws above the editable one.
    #
    # Custom sets are created curated=True + origin='manual', which is what
    # keeps a catalog re-sync away from them (services/catalog.py never visits
    # a curated local-only tee, and never deletes anything).
    custom_index_of = models.ForeignKey(
                        'self', null=True, blank=True,
                        on_delete=models.SET_NULL,
                        related_name='custom_index_sets',
                        help_text="Source tee when this is a TD re-index; "
                                  "null for a normal tee.",
                    )

    @property
    def is_current(self):
        """True when this is the live revision (nothing has superseded it)."""
        return self.superseded_by_id is None

    @property
    def is_custom_index(self):
        """True for a TD-built re-index of another tee."""
        return self.custom_index_of_id is not None

    def hole(self, number):
        """Return the hole dict for a given hole number (1-based).

        A nine-hole tee has no hole 10..18, and plenty of callers walk
        range(1, 19); they get an empty dict (so .get('par') is None, which
        they already handle) instead of a StopIteration that 500s the request.
        """
        return next((h for h in self.holes if h['number'] == number), {})

    def __str__(self):
        return f"{self.course.name} — {self.tee_name}"


class CatalogCourse(models.Model):
    """
    A course in the shared, deduped catalog — the canonical source that any
    account can pull from.  Populated automatically whenever someone imports a
    course from the GolfCourseAPI (keyed by golf_api_id, so the same real-world
    course is stored once network-wide).  NOT tenant-scoped (no `account`).

    Accounts don't reference catalog rows directly: "adding" a catalog course
    CLONES it into the account's own Course/Tee rows (see services/catalog.py /
    CourseImportView), so each account keeps local edits — above all
    Tee.sort_priority.  Hand-typed (pasted) courses never enter the catalog.
    """
    golf_api_id     = models.CharField(max_length=64, unique=True, db_index=True)
    name            = models.CharField(max_length=150)
    city            = models.CharField(max_length=80, blank=True)
    state           = models.CharField(max_length=80, blank=True)
    country         = models.CharField(max_length=80, blank=True)
    latitude        = models.DecimalField(max_digits=9, decimal_places=6,
                                          null=True, blank=True)
    longitude       = models.DecimalField(max_digits=9, decimal_places=6,
                                          null=True, blank=True)
    created_at      = models.DateTimeField(auto_now_add=True)
    updated_at      = models.DateTimeField(auto_now=True)
    # Monotonic geometry version, bumped by upsert_catalog_course() whenever a
    # re-import actually changes an uncurated tee's slope / course_rating / par /
    # holes (or adds/removes a tee).  Account clones store the version they last
    # absorbed in Course.catalog_synced_version; the lazy sync fires only when
    # this is ahead.  Starts at 1; clone_catalog_to_account() stamps a fresh
    # clone's Course.catalog_synced_version to this value so it's born current.
    data_version    = models.PositiveIntegerField(default=1)

    class Meta:
        ordering = ['name']

    def __str__(self):
        loc = ', '.join(p for p in (self.city, self.state) if p)
        return f"{self.name}{f' — {loc}' if loc else ''}"


class CatalogTee(models.Model):
    """One tee set on a CatalogCourse — mirrors Tee so a clone is a
    field-for-field copy.  `default_sort_priority` seeds the cloned
    Tee.sort_priority, which the owning account may then change locally."""
    catalog_course        = models.ForeignKey(
                                CatalogCourse, on_delete=models.CASCADE,
                                related_name='tees',
                            )
    tee_name              = models.CharField(max_length=50)
    slope                 = models.PositiveSmallIntegerField(
                                validators=[MinValueValidator(55), MaxValueValidator(155)]
                            )
    course_rating         = models.DecimalField(max_digits=4, decimal_places=1)
    par                   = models.PositiveSmallIntegerField(default=72)
    holes                 = models.JSONField()
    sex                   = models.CharField(
                                max_length=1, choices=PlayerSex.choices,
                                null=True, blank=True,
                            )
    default_sort_priority = models.PositiveSmallIntegerField(default=100)

    # Provenance / curation (see docs/catalog-curation-and-updates.md).
    # `origin` records where the row came from; `curated` means "a human vetted
    # or edited this — a GolfCourseAPI re-import must NOT overwrite or delete
    # it".  upsert_catalog_course() creates API rows as origin='api'/curated=
    # False and PROTECTS any curated row; every other creation path (manual
    # paste, seed-from-account, hand edits) marks curated=True.
    ORIGIN_API    = 'api'
    ORIGIN_MANUAL = 'manual'
    ORIGIN_CHOICES = [(ORIGIN_API, 'GolfCourseAPI'), (ORIGIN_MANUAL, 'Manual')]
    origin  = models.CharField(max_length=8, choices=ORIGIN_CHOICES,
                               default=ORIGIN_API)
    curated = models.BooleanField(
        default=False,
        help_text='Human-vetted — protected from API re-import overwrite.')

    def __str__(self):
        return f"{self.catalog_course.name} — {self.tee_name}"


# ---------------------------------------------------------------------------
# Product feedback
# ---------------------------------------------------------------------------

class GameSuggestion(models.Model):
    """A user's request to add a new game to Halved.

    Free-form, with prompts for the details we need to evaluate it (players,
    rounds, per-hole scoring, betting). Stored for review in the Django admin;
    forwarding to info@halved.golf is a deferred enhancement (no server email
    backend is configured yet)."""

    # Who sent it. Nullable + SET_NULL so deleting an account/user never drops
    # the suggestion — the denormalized name/email below survive regardless.
    account        = models.ForeignKey(
                        'accounts.Account', on_delete=models.SET_NULL,
                        null=True, blank=True, related_name='game_suggestions')
    submitted_by   = models.ForeignKey(
                        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL,
                        null=True, blank=True, related_name='game_suggestions')
    submitter_name = models.CharField(max_length=120, blank=True)
    contact_email  = models.EmailField(blank=True)

    # The suggestion itself — each field optional; the API requires the request
    # to carry *something* descriptive.
    game_name      = models.CharField(max_length=120, blank=True)
    num_players    = models.CharField(max_length=120, blank=True)
    num_rounds     = models.CharField(max_length=120, blank=True)
    hole_scoring   = models.TextField(blank=True)
    betting        = models.TextField(blank=True)
    notes          = models.TextField(blank=True)

    created_at     = models.DateTimeField(auto_now_add=True)
    handled        = models.BooleanField(
                        default=False,
                        help_text='Tick once reviewed / actioned.')

    class Meta:
        ordering = ['-created_at']

    def __str__(self):
        who = self.submitter_name or 'someone'
        return f"{self.game_name or 'Game suggestion'} — {who}"
