/// game_catalog.dart
/// -----------------
/// Single source of truth for every game type in the app:
/// display names, availability rules (casual vs tournament),
/// player-count requirements, and mutual-exclusion constraints.
///
/// All pickers — CasualRoundScreen, NewRoundWizard, _GameSelectionSheet —
/// should read from here instead of duplicating rules inline.

// ── Backend game-type identifiers ────────────────────────────────────────────
// These must match the string values of core.GameType on the Django side.

class GameIds {
  // Casual-only
  static const String sixes      = 'sixes';
  static const String points531  = 'points_531';
  static const String nassau     = 'nassau';
  static const String nassauNine = 'nassau_nine';
  /// Claremont — a game of its own in the PICKER, but stored as a Nassau with
  /// `variant='claremont'` (a round never holds this id: createCasualRound
  /// translates it to `nassau`, and the setup screen posts the variant).
  static const String claremont  = 'claremont';
  /// Triple Nassau — three players, three simultaneous 1v1 Nassaus (a
  /// round-robin) from one setup.  Each pair is handicapped on its own two
  /// players; settlement nets each player's two matches.
  static const String tripleNassau = 'triple_nassau';
  /// Annandale Friday — one group of 5 or 6 on one card, split into teams
  /// that make three better-ball Nassaus. The only game a group that size
  /// can play, and the only one that seats more than four on a card.
  static const String annandaleFriday = 'annandale_friday';
  /// Las Vegas — 2v2 team game; each team's two net scores form a number
  /// (low=tens, high=ones), lower number wins by the difference.  Owns the
  /// 2-digit scoring model, so it's mutually exclusive with the other games.
  static const String vegas      = 'vegas';
  /// Fourball — a 4-player 2v2 best-ball match-play game over 18 holes.
  /// Two fixed teams of two; the better of each team's two net/gross balls
  /// wins the hole; the match is decided by holes up/down (dormie, "3&2")
  /// and a single match bet.  Owns the foursome's match structure, so it's
  /// mutually exclusive with the other casual games.
  static const String fourball   = 'fourball';
  /// Two-man Scramble — a 2v2 MATCH in one group: two pairs, ONE score a
  /// side a hole, lower net pair score wins the hole, closes out like any
  /// match. Rides the Fourball engine (`ball_format`).
  static const String scrambleMatch = 'scramble_match';
  /// Alternate Shot — the same match with one ball a pair hit in turn; the
  /// score is kept by whoever tees the hole.
  static const String alternateShotMatch = 'alternate_shot_match';
  /// UI-only shortcut: an "18-Hole Match" — a Nassau with only the Overall bet.
  /// Translated to `nassau` (Overall-only) when the round is created.
  static const String match18    = 'match_18';
  static const String skins      = 'skins';
  static const String spots      = 'spots';
  /// Poker Golf — Spots that deal playing cards; the best hand takes the pot.
  /// A side game for one foursome, and never beside Spots.
  static const String pokerGolf  = 'poker_golf';
  /// Honors — a leaderboard-only overlay side game derived from the entered
  /// scores.  Win a hole outright (net) and you hold "the honor"; you keep it
  /// (and score 1 point) every hole until someone else wins a hole outright.
  /// Always an add-on, never a primary.
  static const String honors     = 'honors';
  static const String multiSkins = 'multi_skins';
  static const String tripleCup  = 'triple_cup';
  /// Wolf — 3- or 4-player rotating-wolf game.  Each hole one player is the
  /// Wolf (a rotation the group sets), tees last, then takes a partner
  /// (4-player only), goes Lone Wolf, or Blind Wolf.  Owns its own
  /// per-hole decision + score-entry screen, so it's mutually exclusive
  /// with the other casual games.
  static const String wolf       = 'wolf';
  /// Rabbit — 3-player "catch the rabbit" game.  First to win a hole
  /// outright catches it and runs ahead; held until beaten.  Owns its own
  /// per-hole score-entry screen, so mutually exclusive with other games.
  static const String rabbit     = 'rabbit';
  /// Survivor — 3-player horse race.  On an elimination hole the worst score
  /// is knocked out (the two worst tying eliminates nobody); the surviving
  /// two then play a decider head-to-head, and a fresh Survivor starts on the
  /// next hole.  Owns its own per-hole score-entry screen, so mutually
  /// exclusive with the other entry-owning games.
  static const String survivor   = 'survivor';
  static const String sequoyaThrees = 'sequoya_threes';
  static const String banker        = 'banker';
  /// Match Play single-elimination bracket — 4-person foursome plays
  /// two 9-hole semi-finals on holes 1–9, then Final + 3rd-place
  /// consolation on holes 10–18.  Casual + tournament side game.
  static const String matchPlay  = 'match_play';
  /// 3-player tournament foursome.  Phase 1 (holes 1–9) = Points 5-3-1
  /// to seed.  Phase 2 (holes 10–18) = 1v1 match play between the top
  /// two finishers, with documented tie-break rules.
  static const String threePersonMatch = 'three_person_match';

  // Casual + Tournament (can accumulate across days)
  static const String strokePlay  = 'low_net_round'; // display: "Stroke Play"
  static const String stableford  = 'stableford';
  static const String tilt        = 'tilt';
  static const String sixPointScotch = 'six_point_scotch';
  static const String wolfHammer  = 'wolf_hammer';

  // Tournament-only, multi-foursome
  static const String irishRumble    = 'irish_rumble';
  /// 40 Balls — the Irish Rumble family's one game where the GROUP decides. A
  /// foursome gets 40 balls for the round and spends 0..4 a hole, picked AFTER
  /// the scores are in; the best n nets count against n × par.
  static const String fortyBalls     = 'forty_balls';
  /// Oakmont SWAT — a MAIN tournament game (field of 12+, teams of four),
  /// chosen on the Team format step. Never offered as a side game.
  static const String swat           = 'oakmont_swat';
  // Better Ball — the same competition as Irish Rumble with the ball
  // count FIXED for all eighteen. Rumble's count moves and the movement
  // is the game; a count that never moves is a different game a golfer
  // plays differently. Mutually exclusive with Rumble: they rank the same
  // groups the same way into the same kind of pool.
  static const String betterBall     = 'better_ball';
  /// Hot Spot — the Irish Rumble family's game where WHICH ball counts is
  /// fixed in advance. One golfer anchors each hole and his score counts
  /// whatever it is; the team adds the best net of the other three.
  static const String hotSpot       = 'hot_spot';
  // Solo — one golfer, and the opponent is par. Three variants, three chips,
  // one engine and one config behind them (`services/solo.py`). They are
  // separate ids rather than one `solo` with a setting because the handoff
  // puts the choice on the create-round chips, where the golfer picks the
  // GAME, not a mode inside a setup screen he has not reached yet.
  static const String soloStroke   = 'solo_stroke';
  static const String soloNassau   = 'solo_nassau';
  static const String soloMatch    = 'solo_match';
  // Cup singles formats — two 1v1 matches per foursome.
  // singlesNassau: each match has F9/B9/Overall (pv × 6/foursome).
  // singles18:     each match is 18-hole overall only  (pv × 2/foursome).
  static const String singlesNassau  = 'singles_nassau';
  static const String singles18      = 'singles_18';
  static const String pinkBall    = 'pink_ball';
  /// Dream Round — the one side game that spans the EVENT rather than a round:
  /// each golfer's best score on each hole number across every round. Offered
  /// only on individual events with 2+ rounds, all of them 18 holes.
  static const String dreamRound  = 'dream_round';
  static const String scramble    = 'scramble';

  // Tournament-level championship game IDs (sent to createTournament).
  // These accumulate totals across rounds rather than being per-round games.
  // Match Play is NOT here — it runs per-round like Irish Rumble, not as a
  // cross-day accumulator.
  static const String championshipStrokePlay  = 'low_net';
  static const String championshipStableford  = 'stableford_championship';
  /// Tilt as the tournament's scoring method (a Stableford with a multiplier).
  static const String championshipTilt        = 'tilt_championship';
  /// Road Trip — best m of n rounds to par, with a Net and a Gross title.
  /// A tournament SHAPE marker like `team_cup` and `team_play`: the trip sits
  /// on top of ordinary rounds, which keep their own side games.
  static const String roadTrip                = 'road_trip';

  // Team Cup (Ryder Cup style).  Stored in tournament.active_games so the
  // tournament list screen can detect it and show cup-specific buttons.
  // Not a per-round game — the cup layer sits on top of regular games.
  static const String teamCup = 'team_cup';

  // Team Play — the third tournament shape: many four-man teams, ONE round,
  // one leaderboard (docs/design-review/handoff-team-play/SPEC.md).  Stored in
  // tournament.active_games the same way teamCup is: a marker for the shape,
  // not a per-round game.  The backend reads it in Tournament.is_team_play and
  // — importantly — excludes it from is_individual_play, so a team event does
  // not pick up the individual-play rules (always-on cap, field-wide
  // allowance, best-N counting).
  static const String teamPlay = 'team_play';
}

// ── Per-game metadata ─────────────────────────────────────────────────────────

class GameMeta {
  final String id;
  final String displayName;

  /// Appears in the casual-round (no tournament) picker.
  final bool casual;

  /// Appears in the tournament-round picker.
  final bool tournament;

  /// One line on the picker card saying what the game IS.
  ///
  /// **It lives here so one list can drive every picker.** The tournament
  /// wizard used to hardcode seven cards with their own copy while round 2's
  /// screen drew bare chips from the catalog — so the two drifted, in both
  /// directions: the wizard never offered Stroke Play or Hot Spot, and the
  /// chips never carried the blurb. A new game now appears in both, with the
  /// same words, by being in the catalog.
  final String? blurb;

  /// One short line for the All games sheet on New Round — what the game IS,
  /// in a phrase. Separate from [blurb], which is a sentence or two for the
  /// picker cards and says more than a list row has room for.
  final String? summary;

  /// Where this game's entry and payouts are actually set, when they are not
  /// set on the picker. Irish Rumble, Better Ball and Hot Spot each own a
  /// setup screen that asks for rules AND money, and the payout table there
  /// needs the pool — so asking for a fee on the picker collected a number
  /// and threw it away.
  final String? moneyNote;

  /// Accumulates totals across multiple rounds; required as primary game
  /// when a tournament spans more than one day.
  final bool canBePrimary;

  /// Cannot be selected unless the round has ≥ 2 foursomes.
  final bool requiresMultiFoursome;

  /// False = greyed out / not yet implemented.
  final bool enabled;

  /// Minimum number of real players required (null = no lower limit).
  final int? minPlayers;

  /// Maximum number of real players allowed (null = no upper limit).
  final int? maxPlayers;

  /// Exact player count required; overrides min/max when non-null.
  final int? exactPlayers;

  /// Explicit set of supported player counts (e.g. Nassau = {2, 4}, which
  /// min/max can't express). Overrides exact/min/max when non-null.
  final Set<int>? sizes;

  /// A game played ACROSS multiple foursomes/groups (e.g. Multi-Group Skins).
  /// Surfaced under the "Across foursomes" group-size filter rather than 2/3/4.
  final bool acrossGroups;

  /// IDs of games that cannot be active simultaneously with this one.
  /// Exclusion is enforced symmetrically — if A excludes B, B also excludes A.
  /// (Used by the TOURNAMENT picker. Casual rounds use the primary/side-game
  /// model below instead — see [canBeSideGame] / [allowsSideGames].)
  final Set<String> excludes;

  /// CASUAL model: this game can be added as a SECONDARY "side game" — a pure
  /// leaderboard overlay computed from the entered scores, with no effect on
  /// the score-entry screen. Side games only appear as leaderboard tabs.
  final bool canBeSideGame;

  /// CASUAL model: when this game is the PRIMARY, the user may add side games
  /// alongside it. False for games that own the whole round structure
  /// (Sixes / Vegas / Nassau / Triple Cup / Multi-Group Skins).
  final bool allowsSideGames;

  /// CASUAL model: a "capture add-on" side game that needs a per-hole manual
  /// input in score entry (it can't be derived from gross scores). Unlike a
  /// pure overlay (Skins/Stableford), its capture widget renders in score
  /// entry even though it isn't the primary. (Spots; later Snake.)
  final bool capturesInScoreEntry;

  /// CASUAL model: this game is ONLY ever an add-on — never offered as the
  /// primary. (Spots/Snake: a pure side bet with no main game of its own.)
  /// Skins/Stableford/Low Net are NOT side-game-only — they can be a primary too.
  final bool sideGameOnly;

  /// TOURNAMENT model: a Cup-only match format (the two 1v1 cup-singles formats).
  /// These are configured through the cup-design step, not as generic per-round
  /// side games, so they're excluded from [tournamentRoundGames].
  final bool cupOnly;

  /// This game's bets are tied to fixed hole ranges — front-9 / back-9 / overall
  /// (Nassau, Match brackets) or 6-hole thirds (Sixes, Triple Cup) — so it only
  /// makes sense over a full 18 holes. It's hidden from the CASUAL picker on a
  /// partial round (num_holes < 18). A shotgun is still a full 18, so it stays
  /// available there. Per-hole games (Skins, Stroke Play, Vegas, Points, …) and
  /// single whole-round matches (Fourball, Singles Match) run on any hole count.
  final bool requiresFullRound;

  /// True if this game can be added as a SUBSET side game — an independent bet
  /// over a chosen subset (e.g. 2 of 4) of the foursome, with its OWN handicap
  /// (gross included) and its own leaderboard tab. Unlike [canBeSideGame] (a
  /// full-foursome overlay that inherits the primary's handicap), a subset side
  /// game shares nothing with the primary's scoring, so it can ride alongside a
  /// structure-owning primary (e.g. Sixes) and deliberately ignores the
  /// primary's `excludes`. Participants come from the game's own team structure.
  /// See docs/parallel-games.md.
  final bool canBeSubsetSideGame;

  /// True if this game, when the PRIMARY, may host leaderboard-only OVERLAY side
  /// games (Skins / Stroke Play / Stableford) even though it owns the entry flow
  /// (`allowsSideGames:false`). Overlays only re-read individual gross, so this
  /// is set on individual-ball structure-owners (Sixes, Nassau, Vegas) but NOT
  /// on alt-shot games (Triple Cup) or the cross-group Multi-Skins pool, where a
  /// per-player gross overlay is meaningless. See docs/parallel-games.md.
  final bool hostsOverlaySideGames;

  /// This game has a Live Activity board — the iOS lock-screen card the server
  /// composes and pushes (`services/live_activity_registry.py` BUILDERS). Set
  /// it here and the client will raise a card for the game; the SERVER stays
  /// authoritative (it answers with nothing for a round it can't build, and the
  /// app treats that as "do not start"), so this flag only saves a pointless
  /// round trip on a round that was never going to get one.
  ///
  /// Deliberately NOT set on nassau_nine / match_18 / triple_nassau: they ride
  /// the same NassauGame model but are one match, not three, and the two-row
  /// composition doesn't fit them.
  final bool hasLiveActivity;

  /// True for ALT-SHOT primaries (Triple Cup's foursomes segment, Scramble)
  /// where partners share ONE ball — there's no per-player gross, so individual
  /// side games (subset matches, overlays) are physically impossible, not just
  /// unlikely. Blocks the subset branch of [sideGamesFor].
  final bool isAltShot;

  /// The most golfers one CARD may hold while this game is in the round. A
  /// group is a foursome; Annandale Friday is the one game played by five or
  /// six on one card. Read through [maxGroupSizeFor], never directly, and
  /// mirrored by `services.round_setup.max_group_size` on the server — which
  /// is what actually refuses a fifth golfer.
  final int maxGroupSize;

  const GameMeta({
    required this.id,
    required this.displayName,
    this.casual               = false,
    this.blurb,
    this.summary,
    this.moneyNote,
    this.tournament           = false,
    this.canBePrimary         = false,
    this.requiresMultiFoursome = false,
    this.enabled              = true,
    this.minPlayers,
    this.maxPlayers,
    this.exactPlayers,
    this.sizes,
    this.acrossGroups         = false,
    this.excludes             = const {},
    this.canBeSideGame        = false,
    this.canBeSubsetSideGame  = false,
    this.hostsOverlaySideGames = false,
    this.isAltShot            = false,
    this.allowsSideGames      = true,
    this.capturesInScoreEntry = false,
    this.sideGameOnly         = false,
    this.cupOnly              = false,
    this.requiresFullRound    = false,
    this.hasLiveActivity      = false,
    this.maxGroupSize         = 4,
  });

  /// True if this game can be played with exactly [n] real players.
  bool supportsSize(int n) {
    if (sizes != null)        return sizes!.contains(n);
    if (exactPlayers != null) return n == exactPlayers;
    if (minPlayers != null && n < minPlayers!) return false;
    if (maxPlayers != null && n > maxPlayers!) return false;
    return true;
  }
}

// ── Full catalogue ────────────────────────────────────────────────────────────

const List<GameMeta> kGameCatalog = [
  // ── Casual-only ───────────────────────────────────────────────────────────

  GameMeta(
    id           : GameIds.sixes,
    displayName  : 'Sixes',
    summary      : "Three six-hole matches, partners rotate",
    casual       : true,
    exactPlayers : 4,
    hasLiveActivity: true,
    // Three 6-hole segments — needs a full 18.
    requiresFullRound: true,
    // Sixes owns the foursome's rotating-team entry structure, so it can't
    // co-host an ENTRY-owning game — but it CAN host leaderboard-only overlays
    // (Skins / Stroke Play / Stableford) and subset side bets (docs/parallel-games.md).
    allowsSideGames: false,
    hostsOverlaySideGames: true,
    // Sixes owns its own handicap allocation (per-segment SO spreading) and
    // cannot be combined with any other game — the stroke colors and
    // calculations would conflict.
    excludes     : {GameIds.nassau, GameIds.points531,
                    GameIds.skins, GameIds.strokePlay, GameIds.stableford},
  ),
  GameMeta(
    id           : GameIds.vegas,
    displayName  : 'Las Vegas',
    summary      : "Team scores read as a two-digit number",
    casual       : true,
    exactPlayers : 4,
    allowsSideGames: false,
    // Two fixed pairs and a two-digit number a golfer cannot work out between
    // shots — the card carries arithmetic rather than news.
    hasLiveActivity: true,
    // Individual-ball → can host leaderboard-only overlays (docs/parallel-games.md).
    hostsOverlaySideGames: true,
    // Vegas owns the 2-digit team-number scoring model for the whole
    // foursome, so it can't share the entry flow with another game.
    excludes     : {GameIds.sixes, GameIds.nassau, GameIds.points531,
                    GameIds.skins, GameIds.strokePlay, GameIds.stableford,
                    GameIds.match18},
  ),
  GameMeta(
    id           : GameIds.fourball,
    displayName  : 'Fourball',
    summary      : "Better ball match, two v two",
    casual       : true,
    exactPlayers : 4,
    // Shares the match-play card with Singles Match — one match between two
    // sides, differing only in how many names sit on a side.
    hasLiveActivity: true,
    // Individual-ball (each player posts their own gross) → can host
    // leaderboard-only overlays (Skins / Stroke Play / Stableford). This is the
    // documented "Fourball + Skins + Stableford" combo (docs/parallel-games.md).
    hostsOverlaySideGames: true,
    // A single 18-hole 2v2 best-ball match owns the foursome's match
    // structure, so — like Sixes / Vegas / Triple Cup — it can't share the
    // entry flow with another game.  Exclusion is symmetric (gamesCompatible
    // checks both sides), so listing the peers here is sufficient.
    excludes     : {GameIds.sixes, GameIds.vegas, GameIds.nassau,
                    GameIds.points531, GameIds.skins, GameIds.match18,
                    GameIds.strokePlay, GameIds.stableford, GameIds.tripleCup,
                    GameIds.matchPlay, GameIds.threePersonMatch,
                    GameIds.wolf, GameIds.rabbit, GameIds.survivor},
  ),
  // The two pair formats share Fourball's match structure and its mutual
  // exclusions — one match between two sides owns the foursome.
  GameMeta(
    id           : GameIds.scrambleMatch,
    hasLiveActivity: true,
    displayName  : 'Two-man Scramble',
    summary      : 'Scramble match, two pairs, one ball a side',
    casual       : true,
    exactPlayers : 4,
    hostsOverlaySideGames: false,
    excludes     : {GameIds.sixes, GameIds.vegas, GameIds.nassau,
                    GameIds.points531, GameIds.skins, GameIds.match18,
                    GameIds.strokePlay, GameIds.stableford, GameIds.tripleCup,
                    GameIds.matchPlay, GameIds.threePersonMatch,
                    GameIds.wolf, GameIds.rabbit, GameIds.survivor,
                    GameIds.fourball, GameIds.alternateShotMatch},
  ),
  GameMeta(
    id           : GameIds.alternateShotMatch,
    hasLiveActivity: true,
    displayName  : 'Alternate Shot',
    summary      : 'Alternate shot match, two pairs, one ball a side',
    casual       : true,
    exactPlayers : 4,
    hostsOverlaySideGames: false,
    excludes     : {GameIds.sixes, GameIds.vegas, GameIds.nassau,
                    GameIds.points531, GameIds.skins, GameIds.match18,
                    GameIds.strokePlay, GameIds.stableford, GameIds.tripleCup,
                    GameIds.matchPlay, GameIds.threePersonMatch,
                    GameIds.wolf, GameIds.rabbit, GameIds.survivor,
                    GameIds.fourball, GameIds.scrambleMatch},
  ),
  GameMeta(
    id           : GameIds.points531,
    displayName  : 'Points (5-3-1)',
    summary      : "Nine points a hole for three",
    casual       : true,
    exactPlayers : 3,
    // Owns the hole-by-hole ENTRY screen (can't co-host an entry-owning game),
    // but individual-ball → can host leaderboard-only overlays over the 3
    // players' gross (docs/parallel-games.md).
    hostsOverlaySideGames: true,
    excludes     : {GameIds.sixes, GameIds.nassau, GameIds.skins,
                    GameIds.strokePlay, GameIds.stableford},
    // The card is built and gated server-side; this flag is what the client
    // reads before calling Activity.request.
    hasLiveActivity: true,
  ),
  GameMeta(
    id          : GameIds.nassau,
    displayName : 'Nassau',
    summary      : "Front, back and overall match",
    casual      : true,
    hasLiveActivity: true,
    // F9 / B9 / Overall bets + presses — needs a full 18.
    requiresFullRound: true,
    // Owns the F9/B9/Overall team-bet ENTRY structure, but individual-ball, so
    // it can host leaderboard-only overlays (docs/parallel-games.md).
    allowsSideGames: false,
    hostsOverlaySideGames: true,
    // Heads-up (2) or 2-v-2 best-ball (4) — three players doesn't form sides.
    minPlayers  : 2,
    maxPlayers  : 4,
    sizes       : {2, 4},
    // Nassau and Sixes are mutually exclusive AS CO-PRIMARIES (both own the
    // front-9 / back-9 team-bet structure).  Skins can run alongside Nassau.
    excludes    : {GameIds.sixes, GameIds.points531, GameIds.claremont},
    // …but a 2-man Nassau can ride as a SUBSET side bet over 2 of the foursome
    // alongside any primary (e.g. low-stakes Sixes for four + a bigger Nassau
    // between two gamblers).  It owns its own handicap (gross included) and
    // leaderboard tab; see docs/parallel-games.md.
    canBeSubsetSideGame: true,
  ),
  GameMeta(
    id          : GameIds.tripleNassau,
    displayName : 'Triple Nassau',
    summary      : "Three Nassaus for a threesome",
    casual      : true,
    // Three simultaneous F9/B9/Overall 1v1 Nassaus — needs a full 18.
    requiresFullRound: true,
    // Owns the score-entry screen; individual-ball, so it can host overlays.
    allowsSideGames: false,
    hostsOverlaySideGames: true,
    // Exactly three players — the round-robin is the whole point.
    exactPlayers: 3,
    // Three matches across, one bet at a time. The card exists for one
    // confusion: a golfer knows he is two up and cannot remember on whom.
    hasLiveActivity: true,
    excludes    : {GameIds.sixes, GameIds.nassau, GameIds.points531},
  ),
  GameMeta(
    id          : GameIds.annandaleFriday,
    displayName : 'Annandale Friday',
    summary      : "Three better-ball Nassaus for five or six",
    casual      : true,
    canBePrimary: true,
    blurb       : 'The only game for a group of 5 or 6: pairs Nassaus between '
                  'the teams. Teams are set on the next screen.',
    // Three F9/B9/Overall Nassaus — needs a full 18.
    requiresFullRound: true,
    sizes       : {5, 6},
    maxGroupSize: 6,
    // Owns score entry; every golfer plays his own ball, so the overlays
    // that work at this size (Skins, Spots, Stroke Play) can ride on it.
    allowsSideGames: false,
    hostsOverlaySideGames: true,
    // Scores through the shared score-entry screen, on the 40 Balls keypad,
    // with its own tray once the hole is in.
    //
    // The lock screen is Triple Nassau's card with two-line team labels. The
    // server holds the kind in UNSHIPPED_KINDS until the build carrying the
    // layout goes out, and answers {} meanwhile, so the app does not start
    // a card it cannot have.
    hasLiveActivity: true,
  ),
  GameMeta(
    id          : GameIds.match18,
    displayName : 'Singles Match',
    summary      : "One v one match play",
    casual      : true,
    hasLiveActivity: true,
    // A heads-up 18-hole match (Overall-only Nassau).  Always 1-v-1: in a 3-4
    // player foursome the setup picks which two duel, so it's offerable across
    // sizes and can coexist with a team Nassau (the "Larry case").
    minPlayers  : 2,
    maxPlayers  : 4,
    sizes       : {2, 3, 4},
    // NOT mutually exclusive with Nassau — a Singles Match and a team Nassau
    // are separate matches (different game_type) that can run together.
    excludes    : {GameIds.nassauNine, GameIds.sixes, GameIds.points531},
    // A Singles Match can also ride as a subset side bet (e.g. alongside a Sixes
    // or Nassau primary) — a subset overall-only match (docs/parallel-games.md).
    canBeSubsetSideGame: true,
  ),
  GameMeta(
    id          : GameIds.claremont,
    displayName : 'Claremont',
    summary      : "Two Nassaus at once: low ball on top, both balls for points underneath",
    casual      : true,
    hasLiveActivity: true,
    // Exactly the Nassau engine with variant='claremont': four golfers, two
    // sides of two, automatic presses, no cap. Needs a full 18 for its
    // front / back bets.
    requiresFullRound: true,
    allowsSideGames: false,
    hostsOverlaySideGames: true,
    exactPlayers: 4,
    sizes       : {4},
    // The same match on the same four scores as Nassau and Nassau Nine, so
    // only one of them can be the game. A Singles Match alongside is fine.
    excludes    : {GameIds.nassau, GameIds.nassauNine,
                   GameIds.sixes, GameIds.points531},
  ),
  GameMeta(
    id          : GameIds.nassauNine,
    displayName : 'Nassau Nine',
    summary      : "One match over nine holes, with presses",
    casual      : true,
    // One match over the holes actually played (no F9/B9 split), with presses —
    // the Nassau to use on a 9-hole / back-9 round. Runs on partial rounds
    // (unlike full Nassau, which needs 18 for its front/back bets).
    allowsSideGames: false,
    hostsOverlaySideGames: true,   // individual-ball → can host overlays
    minPlayers  : 2,
    maxPlayers  : 4,
    sizes       : {2, 4},
    excludes    : {GameIds.nassau, GameIds.match18, GameIds.claremont,
                   GameIds.sixes, GameIds.points531},
    hasLiveActivity: true,
  ),
  GameMeta(
    id          : GameIds.skins,
    displayName : 'Skins',
    summary      : "Low score wins the hole, ties carry",
    casual      : true,
    minPlayers  : 2,
    maxPlayers  : 4,
    hasLiveActivity: true,
    // Skins is a pure scoring overlay — usable as a leaderboard-only side game
    // (no junk in that mode, since junk is entered hole-by-hole).
    canBeSideGame: true,
    // Skins CAN combine with Nassau or Sixes.  Only Points 5-3-1 is excluded
    // because it completely owns the three-player entry model.  Spots MAY run
    // alongside Skins — a SIDE Skins has junk suppressed, so there's no
    // junk-vs-spots overlap (docs/parallel-games.md).
    excludes    : {GameIds.points531},
  ),
  GameMeta(
    id          : GameIds.spots,
    displayName : 'Spots',
    summary      : "Birdies, sandies, greenies",
    casual      : true,
    minPlayers  : 2,
    maxPlayers  : 4,
    // A capture add-on: a separate-payout side game whose per-hole tallies are
    // entered by hand in score entry (greenie, sandy, barky, …).
    canBeSideGame       : true,
    capturesInScoreEntry: true,
    sideGameOnly        : true,   // never a primary — always an add-on
    // Spots may run alongside Skins now (a side Skins has junk off → no
    // overlap). Still excluded from the team/round-wide games we don't host
    // Spots on (Vegas, Triple Cup, Multi-Skins).
    excludes    : {GameIds.vegas, GameIds.tripleCup, GameIds.multiSkins,
                   GameIds.pokerGolf},
  ),
  GameMeta(
    id          : GameIds.pokerGolf,
    displayName : 'Poker Golf',
    summary     : 'Spots deal cards; best hand wins',
    casual      : true,
    minPlayers  : 2,
    maxPlayers  : 4,
    // Another version of Spots: the same events, captured the same way, but
    // each deals a playing card and the best poker hand takes the pot.
    canBeSideGame       : true,
    capturesInScoreEntry: true,
    sideGameOnly        : true,
    excludes    : {GameIds.spots, GameIds.vegas, GameIds.tripleCup,
                   GameIds.multiSkins},
  ),
  GameMeta(
    id          : GameIds.honors,
    displayName : 'Honors',
    summary      : "Hold the honor, earn the point",
    casual      : true,
    minPlayers  : 2,
    maxPlayers  : 4,
    // A leaderboard-only overlay derived from the entered scores (win a hole
    // outright net → hold "the honor"; 1 pt per hole held).  Like Skins as a
    // side game, but sideGameOnly — never offered as a primary.  No manual
    // capture (unlike Spots), so no capturesInScoreEntry.  Offered wherever an
    // individual-ball primary hosts overlays (Skins / Stableford / Stroke Play
    // / Nassau / Points 5-3-1 / Fourball / Wolf / Rabbit).
    canBeSideGame : true,
    sideGameOnly  : true,
  ),
  GameMeta(
    id          : GameIds.wolf,
    displayName : 'Wolf',
    summary      : "Wolf picks a partner or goes alone",
    casual      : true,
    minPlayers  : 3,
    maxPlayers  : 4,
    // Wolf owns its own per-hole decision + score-entry screen (who's the
    // Wolf, partner/lone/blind), so — like Points 5-3-1 — it can't share a
    // foursome's entry flow. But individual-ball → can host leaderboard-only
    // overlays over each player's gross (docs/parallel-games.md).
    hostsOverlaySideGames: true,
    excludes    : {GameIds.sixes, GameIds.points531, GameIds.nassau,
                   GameIds.skins, GameIds.strokePlay, GameIds.stableford,
                   GameIds.tripleCup, GameIds.matchPlay,
                   GameIds.threePersonMatch},
    // The card is built and gated server-side; this flag is what the client
    // reads before calling Activity.request.
    hasLiveActivity: true,
  ),
  GameMeta(
    id          : GameIds.rabbit,
    displayName : 'Rabbit',
    summary      : "Hold the rabbit at the end of each stretch",
    casual      : true,
    exactPlayers: 3,
    hasLiveActivity: true,
    // Rabbit owns its own per-hole score-entry screen, so — like Points 5-3-1 —
    // it can't share a foursome's entry flow. But individual-ball → can host
    // leaderboard-only overlays over each player's gross (docs/parallel-games.md).
    hostsOverlaySideGames: true,
    excludes    : {GameIds.sixes, GameIds.points531, GameIds.nassau,
                   GameIds.skins, GameIds.wolf, GameIds.strokePlay,
                   GameIds.stableford, GameIds.tripleCup, GameIds.matchPlay,
                   GameIds.threePersonMatch},
  ),
  GameMeta(
    id           : GameIds.banker,
    displayName  : 'Banker',
    summary      : "One golfer banks each hole against the rest",
    casual       : true,
    // One golfer banks and the rest bet against him individually, so the
    // format works from three golfers up. Four is the usual table.
    minPlayers   : 3,
    maxPlayers   : 4,
    // Every hole is declared before it is played — a maximum, three bets, a
    // lock, then whatever is shouted at a ball in the air. None of that fits
    // the shared entry screen, so Banker owns its own.
    hostsOverlaySideGames: true,
    // **This flag is what starts the activity.** The server built Banker's
    // card, took it off the gate and shipped the build that draws it, and the
    // phone still raised nothing — because this is the switch the CLIENT
    // reads before it calls `Activity.request`, and the card being ready on
    // the server says nothing about it.
    hasLiveActivity      : true,
    excludes    : {GameIds.sixes, GameIds.points531, GameIds.nassau,
                   GameIds.wolf, GameIds.rabbit, GameIds.survivor,
                   GameIds.sequoyaThrees, GameIds.tripleCup,
                   GameIds.matchPlay, GameIds.threePersonMatch},
  ),
  GameMeta(
    id           : GameIds.sequoyaThrees,
    displayName  : 'Sequoya 3s',
    summary      : "Six three-hole matches with presses",
    casual       : true,
    // Six 2v2 matches have no other shape — four golfers split 2v2 in exactly
    // three ways, and the format's whole point is that those three repeat.
    exactPlayers : 4,
    // Six three-hole matches on fixed 1-3 / 4-6 / … boundaries need all 18.
    requiresFullRound: true,
    hasLiveActivity: true,
    // Owns the round's team structure and its own score entry.
    allowsSideGames: false,
  ),
  GameMeta(
    id          : GameIds.survivor,
    displayName : 'Survivor',
    summary      : "Lose a hole and you're out",
    casual      : true,
    exactPlayers: 3,
    hasLiveActivity: true,
    // Owns its own per-hole entry screen (who's alive changes hole to hole),
    // so it can't share a foursome's entry flow. Individual-ball, so it can
    // still host leaderboard-only overlays over each player's gross.
    hostsOverlaySideGames: true,
    excludes    : {GameIds.sixes, GameIds.points531, GameIds.nassau,
                   GameIds.skins, GameIds.wolf, GameIds.rabbit,
                   GameIds.strokePlay, GameIds.stableford, GameIds.tripleCup,
                   GameIds.matchPlay, GameIds.threePersonMatch},
  ),
  GameMeta(
    id           : GameIds.tripleCup,
    displayName  : 'One-Round Triple Cup',
    summary      : "Four matches make one cup, four golfers",
    casual       : true,
    // Three segments (fourball / foursomes / singles) — needs a full 18.
    requiresFullRound: true,
    // Owns the foursome's 3-segment match structure — no side games. Its
    // foursomes segment is ALT-SHOT (shared ball), so individual side games
    // (subset matches / overlays) can't be scored over the full round.
    allowsSideGames: false,
    isAltShot      : true,
    // Casual requires exactly 4 — 2v1 needs cross-foursome donors (cup
    // only) and 1v1 lacks the fourball/foursomes-match structure that
    // makes Triple Cup interesting.  Cup-mode 3-player foursomes go
    // through the cup wizard, which doesn't consult this rule.
    exactPlayers : 4,
    // Triple Cup owns the foursome's match structure (3 segments × match
    // play), so it can't combine with Nassau / Sixes / Points / Skins.
    excludes     : {GameIds.nassau, GameIds.sixes, GameIds.points531,
                    GameIds.skins,  GameIds.strokePlay, GameIds.stableford,
                    GameIds.matchPlay, GameIds.threePersonMatch},
    // The card is built and gated server-side; this flag is what the client
    // reads before calling Activity.request.
    hasLiveActivity: true,
  ),
  GameMeta(
    id           : GameIds.matchPlay,
    blurb     : "A four-man knockout inside every group on day 1; the group winners play day 2 as one foursome.",
    moneyNote : "Funded by a carve-out from the championship pot, set on the bracket screen.",
    displayName  : 'Mini Singles Bracket',
    summary      : "Singles knockout inside the group",
    // Single user-facing pick that auto-dispatches per foursome:
    //   4-player groups → single-elimination bracket (two semis on
    //                     holes 1–9, Final + 3rd-place on holes 10–18).
    //   3-player groups → Three-Person Match (Points 5-3-1 phase 1 on
    //                     holes 1–9, 1v1 match play between top two on
    //                     holes 10–18, tie-break rules per service).
    // Available as both a casual single-foursome game (3 or 4 players)
    // and a per-foursome tournament side game alongside Stroke Play.
    casual       : true,
    tournament   : true,
    minPlayers   : 3,
    maxPlayers   : 4,
    // Bracket splits on holes 1-9 vs 10-18 — needs a full 18.
    requiresFullRound: true,
    // Match Play owns the foursome's 9-hole match structure so it can't
    // combine with games that own the same hole ranges.  Skins and
    // Nassau read the same per-hole gross scores independently and so
    // can coexist; gross/stroke-play accumulators do too.
    excludes     : {GameIds.sixes, GameIds.points531, GameIds.tripleCup},
    hasLiveActivity: true,
  ),
  GameMeta(
    id           : GameIds.threePersonMatch,
    displayName  : 'Three-Person Match',
    // Not directly selectable — the system reaches the 3-person variant
    // via Match Play when a foursome has 3 real players.  Kept in the
    // catalog so gameDisplayName() resolves the slug (for leaderboards,
    // breadcrumbs, etc.) and so excludes references resolve.
    enabled      : false,
    tournament   : true,
    exactPlayers : 3,
    // Points 5-3-1 on holes 1-9, then a 1v1 match on 10-18 — needs a full 18.
    requiresFullRound: true,
    excludes     : {GameIds.sixes, GameIds.points531, GameIds.nassau,
                    GameIds.skins, GameIds.tripleCup, GameIds.matchPlay,
                    GameIds.strokePlay, GameIds.stableford},
  ),
  GameMeta(
    id          : GameIds.multiSkins,
    // NOT renamed to "Skins pool", tempting as that is inside a tournament:
    // the server's leaderboard label, the hub card and the screen title all
    // say this, and a rename has to move all of them at once.
    displayName : 'Multi-Group Skins',
    summary      : "One skins pool across the groups",
    blurb     : "One skins pool across the groups, played by whoever is in "
                "it — tick the names and their scores come off the cards "
                "their groups are already keeping. Low score on a hole takes "
                "the skin; any tie kills it.",
    moneyNote : "Everyone in pays the same ante and the pool splits by skins "
                "won. The ante and the roster are set on the Skins pool "
                "screen.",
    casual      : true,
    // **A tournament round is where this makes the most sense**, and it took
    // until Nov 2026 to be offered there. The model has always been a
    // round-level pool with an EXPLICIT roster whose golfers "may belong to
    // any foursome in this round" — which is a SPARSE side game, twenty of
    // sixty, described exactly. The watch-link machinery below is only for a
    // CASUAL pool, whose participants play in separate rounds that have to be
    // linked in; a tournament round already holds the whole field, so there
    // is nothing to link and no re-grouping to do.
    tournament  : true,
    // A round-wide pool is its own thing — no per-foursome side games.
    // (Using it AS a side game on another primary needs cross-group score
    // linkage, which is deferred.)
    allowsSideGames: false,
    // Round-level pool that crosses foursomes.  Needs at least 2 participants;
    // there's no upper limit — the round may have any number of groups.
    minPlayers  : 2,
    acrossGroups: true,
    // Multi-Group Skins is the only multi-foursome game in the casual flow;
    // mutually exclusive with other multi-foursome games as they're added.
    // It CAN combine with per-foursome side games (sixes / nassau / points
    // / single-foursome skins) which run independently inside each group.
    excludes    : const {},
    hasLiveActivity: true,
  ),

  // ── Casual + Tournament ───────────────────────────────────────────────────

  GameMeta(
    id           : GameIds.strokePlay,
    blurb     : "Every golfer ranked on net to par, against the whole field.",
    moneyNote : "Entry and payouts are set on the Stroke Play screen.",
    displayName  : 'Stroke Play',
    summary      : "Total strokes, gross or net",
    casual       : true,
    tournament   : true,
    canBePrimary : true,
    minPlayers   : 2,
    // Pure scoring overlay (low net / low gross) — also usable as a
    // leaderboard-only side game alongside another primary.
    canBeSideGame: true,
    // The card is built and gated server-side. This flag is what the client
    // reads before calling Activity.request — the third side of a gate a
    // previous session found at two, after a Banker round played all the way
    // through hole one with a card that was ready and never started.
    hasLiveActivity: true,
    // Stroke Play can combine with any per-foursome side game.
    excludes     : {GameIds.points531},
  ),
  GameMeta(
    id           : GameIds.stableford,
    displayName  : 'Stableford',
    summary      : "Points for each hole against par",
    // Casual Stableford is live (editable points table + Low-Net-style money).
    // Tournament-side use is the separate `stableford_championship` entry in
    // kChampionshipGames (still deferred — casual first).
    casual       : true,
    tournament   : false,
    // TRUE, and it always behaved that way. This said `false` while the
    // casual picker offered Stableford as a primary anyway — the picker
    // filters on `sideGameOnly`, not on this — so the flag was describing a
    // rule nothing enforced. It is the one game in the catalog where the two
    // disagreed.
    canBePrimary : true,
    enabled      : true,
    minPlayers   : 2,
    // Pure scoring overlay — also usable as a leaderboard-only side game.
    canBeSideGame: true,
    // The card is built and gated server-side. Declared here because the flag
    // is what the client reads before calling Activity.request, and the three
    // sides of that gate are easy to leave at two.
    hasLiveActivity: true,
    excludes     : {GameIds.points531},
  ),

  GameMeta(
    id           : GameIds.tilt,
    displayName  : 'Tilt',
    summary      : "Stableford where a net birdie multiplies the next hole",
    blurb        : "A Stableford with a multiplier, from No Laying Up. A net "
                   "birdie puts you on Tilt: your next hole counts double, "
                   "good or bad. Anything but a birdie takes you off.",
    casual       : true,
    tournament   : false,
    canBePrimary : true,
    enabled      : true,
    minPlayers   : 2,
    // Its own game and its own points table — not a leaderboard overlay.
    canBeSideGame: false,
    // The Stableford card, with the multiplier (services/live_activity_tilt.py).
    hasLiveActivity: true,
    excludes     : {GameIds.points531, GameIds.stableford},
  ),

  GameMeta(
    id           : GameIds.sixPointScotch,
    displayName  : 'Six Point Scotch',
    summary      : "A Fourball worth six points a hole; the Umby pays 12",
    blurb        : "Two sides of two for 18. Low ball and low total are worth "
                   "two each; closest to the pin in regulation (with a par or "
                   "better) and a natural birdie one each. Take all six and the hole is worth 12.",
    casual       : true,
    tournament   : false,
    canBePrimary : true,
    enabled      : true,
    exactPlayers : 4,
    canBeSideGame: false,
    requiresFullRound: true,
    hasLiveActivity: true,
    excludes     : {GameIds.points531},
  ),

  GameMeta(
    id           : GameIds.wolfHammer,
    displayName  : 'Wolf Hammer',
    summary      : "Wolf with a hammer, a call that multiplies the hole and junk dots",
    blurb        : "Four golfers. The Wolf calls blind, drive, a partner or "
                   "lone and the call multiplies everything on the hole; "
                   "either side can throw the hammer. Every item of junk is "
                   "a dot for a side, and the dots settle at a value a dot.",
    casual       : true,
    tournament   : false,
    canBePrimary : true,
    enabled      : true,
    exactPlayers : 4,
    canBeSideGame: false,
    requiresFullRound: true,
    hasLiveActivity: true,
    excludes     : {GameIds.wolf, GameIds.points531},
  ),

  // ── Tournament-only ───────────────────────────────────────────────────────

  GameMeta(
    id          : GameIds.singlesNassau,
    displayName : 'Singles Nassau',
    tournament  : true,
    cupOnly     : true,   // configured via the cup-design step, not a side game
    exactPlayers: 4,
  ),
  GameMeta(
    id          : GameIds.singles18,
    displayName : '18-Hole Singles',
    tournament  : true,
    cupOnly     : true,   // configured via the cup-design step, not a side game
    exactPlayers: 4,
  ),
  GameMeta(
    id                   : GameIds.irishRumble,
    blurb     : "Every group's best nets are added up and ranked against the whole field. Re-drawn every round.",
    moneyNote : "Entry and payouts are set on the Irish Rumble screen, right after you create the tournament.",
    displayName          : 'Irish Rumble',
    tournament           : true,
    requiresMultiFoursome: true,
    minPlayers           : 2,
    excludes             : {GameIds.betterBall, GameIds.fortyBalls,
                            GameIds.hotSpot},
    // The group-vs-field card: the team's net to par, your place, and the
    // leader with the gap. The header's yardage becomes the ball count, which
    // is the one number that changes what the group does on the tee.
    hasLiveActivity      : true,
  ),
  GameMeta(
    id                   : GameIds.betterBall,
    blurb     : "The same board as Irish Rumble with the count held still — you pick how many of a group's four nets count, and it is that many on every hole.",
    moneyNote : "Entry, payouts and how many balls count are set on the Better Ball screen, right after you create the tournament.",
    // The catalog name is the GAME, not what a given round calls it. The app
    // titles each round's game from its ball count (`Best 2 of 4`) and the TD
    // can rename it, but that is a property of the config — the picker is
    // choosing the format, and at that point no count has been set.
    displayName          : 'Better Ball',
    tournament           : true,
    requiresMultiFoursome: true,
    minPlayers           : 2,
    // One round runs one of them. Enforced on the server in both services
    // too — this is the half that stops the TD reaching a form he cannot save.
    excludes             : {GameIds.irishRumble, GameIds.fortyBalls,
                            GameIds.hotSpot},
    // The same card as Irish Rumble's, with the count in the title instead of
    // the header — it cannot change mid-round, so a corner repeating it would
    // be the same three words eighteen times.
    hasLiveActivity      : true,
  ),
  GameMeta(
    id                   : GameIds.hotSpot,
    blurb     : "One golfer anchors each hole and his score counts whatever it is; the team adds the best net of the other three. Each group sets its own anchor order on the first tee.",
    moneyNote : "Entry, payouts and the rules are set on the Hot Seat screen, right after you create the tournament.",
    // **Renamed from Hot Spot on 15 Oct 2026.** `GameIds.hotSpot` is still
    // `hot_spot` — the server stores that and rounds already played hold
    // it, so the slug is history and this line is the name.
    displayName          : 'Hot Seat',
    tournament           : true,
    requiresMultiFoursome: true,
    minPlayers           : 2,
    // One of the family per round, same as the other three: they rank the
    // same groups into the same pool and a round cannot pay two of them.
    excludes             : {GameIds.irishRumble, GameIds.betterBall,
                            GameIds.fortyBalls},
    // The card is NOT wired yet — the builder and the Swift slot are the
    // remaining piece of this packet. A true here would put a lock screen in
    // the catalog with nothing behind it, which is how Banker played a round
    // with a card that was ready and never started.
    hasLiveActivity      : false,
  ),
  GameMeta(
    id                   : GameIds.swat,
    blurb     : "Teams of four play every other team a best-ball Nassau on gross. Three-man teams borrow a phantom ball.",
    moneyNote : "The stake is set on the Team format step.",
    displayName          : 'Oakmont SWAT',
    // Nassau's card, a row per opposing team (services/live_activity_swat.py).
    hasLiveActivity      : true,
    // A main game on the Team format step: in no side-game or casual picker.
    minPlayers           : 12,
  ),
  GameMeta(
    id                   : GameIds.fortyBalls,
    blurb     : "A group gets 40 balls for the round and spends 0 to 4 a hole, picked AFTER the scores are in. The best n nets count against n times par.",
    moneyNote : "Entry and payouts are set on the 40 Balls screen, and it is re-run with its own pool every round.",
    displayName          : '40 Balls',
    tournament           : true,
    requiresMultiFoursome: true,
    minPlayers           : 2,
    // The third of the exclusive three, and the exclusion is stated in all
    // three directions rather than relied on from one: the wizard removes what
    // the game being turned ON excludes, so a one-way edge would let the pair
    // through from the other side.
    excludes             : {GameIds.irishRumble, GameIds.betterBall,
                            GameIds.hotSpot},
    // **No live activity yet.** The Irish Rumble card's header carries the
    // ball count, which is the one number that changes what the group does on
    // the tee — and in 40 Balls that number does not exist until the hole is
    // over and the group has chosen it. A card for this game is a different
    // card, and the packet does not draw one.
  ),
  GameMeta(
    id                   : GameIds.pinkBall,
    blurb     : "One ball per group, carried by each golfer in turn. The last group still holding it wins.",
    moneyNote : "Entry and payouts are set on the Pink Ball screen, right after you create the tournament.",
    // Pink Ball is what the game is CALLED when you are picking it — the
    // recognisable name, and the one the TD's own name defaults to. What the
    // app never asks is the COLOUR: the name typed on the setup screen is
    // what every later surface reads (tab, carrier badge, lost-ball switch,
    // chat line, settlement row), so a group running Beer Ball sees Beer Ball
    // everywhere from that point on.
    displayName          : 'Pink Ball',
    tournament           : true,
    requiresMultiFoursome: true,
    minPlayers           : 2,
  ),
  GameMeta(
    id                   : GameIds.scramble,
    displayName          : 'Scramble',
    tournament           : true,
    requiresMultiFoursome: true,
    enabled              : false,   // not yet implemented
    isAltShot            : true,    // one team ball → no individual side games
    // The card is written and the engine behind it (services/scramble.py) is
    // complete, so this is true the day the picker entry is enabled — and
    // inert until then, because a game nobody can start starts no activity.
    // It is set now rather than later so the three-sided gate stays honest:
    // a slug with a builder and no flag is a card the phone never asks for.
    hasLiveActivity      : true,
  ),
  // ── Solo ────────────────────────────────────────────────────────────────
  //
  // `sizes: {1}` is what keeps these off every other picker: the casual
  // screen filters on the size segment, so they appear under Solo and
  // nowhere else. Their display names deliberately match the multi-player
  // games — a golfer on his own is still playing Stroke Play — and the two
  // can never be shown together because no size filter matches both.
  //
  // No `moneyNote`: solo games are always for fun, and a money line would be
  // the first thing to argue with.
  GameMeta(
    id          : GameIds.soloStroke,
    displayName : 'Stroke Play',
    summary      : "Your net total against par",
    casual      : true,
    blurb       : 'Count every shot. Your score is your net total against par '
                  'for the round.',
    minPlayers  : 1,
    maxPlayers  : 1,
    sizes       : {1},
    hasLiveActivity: true,
  ),
  GameMeta(
    id          : GameIds.soloNassau,
    displayName : 'Nassau',
    summary      : "Front, back and overall, each against par",
    casual      : true,
    blurb       : 'A simple Nassau against par: the front nine, the back nine '
                  'and all 18 are three matches. Beat par to win a hole, make '
                  'par to halve it, go over to lose it.',
    minPlayers  : 1,
    maxPlayers  : 1,
    sizes       : {1},
    hasLiveActivity: true,
  ),
  GameMeta(
    id          : GameIds.soloMatch,
    displayName : 'Match Play',
    summary      : "An 18-hole match against par",
    casual      : true,
    blurb       : 'An 18-hole match against par. Beat par to win the hole, '
                  'make par to halve it, make bogey or worse to lose it. The '
                  'match can be decided early; you can still finish the round.',
    minPlayers  : 1,
    maxPlayers  : 1,
    sizes       : {1},
    hasLiveActivity: true,
  ),

];

// ── Lookup helpers ────────────────────────────────────────────────────────────

/// Look up metadata by game ID.  Returns null for unknown IDs.
GameMeta? gameMeta(String id) => _kGameById[id];

/// The "Who's playing?" value for a group of five or six — one segment, not
/// two, because one game is played at either size and the teams step is
/// where the difference shows.
const String kFiveOrSix = '5-6';

/// Whether [m] is offered under "5–6": it plays at five or six AND seats
/// that many on one card. A game with no player cap still plays on a
/// foursome's card, so it does not qualify.
bool fitsFiveOrSix(GameMeta m) =>
    !m.acrossGroups && m.maxGroupSize > 4 &&
    (m.supportsSize(5) || m.supportsSize(6));

/// The most golfers one card may hold in a round playing [active].
///
/// Four, unless a game in the round seats more. The largest wins, because a
/// side game riding on an Annandale Friday must not shrink its card back to
/// four. Disabled games count too: the answer is about the round that exists,
/// not about what the picker offers today.
int maxGroupSizeFor(Iterable<String> active) {
  var cap = 4;
  for (final id in active) {
    final m = _kGameById[id];
    if (m != null && m.maxGroupSize > cap) cap = m.maxGroupSize;
  }
  return cap;
}

final Map<String, GameMeta> _kGameById = {
  for (final g in kGameCatalog) g.id: g,
};

/// Display labels for slugs that aren't in [kGameCatalog] (catalog is for
/// picker-eligible games only).  Sourced from the Django GameType enum where
/// available; cup-specific aliases (cup_singles, cup_singles_18) live here.
const Map<String, String> _kExtraGameLabels = {
  'oakmont_swat_gross'     : 'SWAT Detail',
  'quota_nassau'           : 'Quota Nassau',
  'cup_singles'            : 'Singles-Nassau',
  'cup_singles_18'         : 'Singles-18',
  // Hidden from the picker (see kChampionshipGames) but kept here so existing
  // tournaments using it still display a friendly name rather than the slug.
  'stableford_championship': 'Stableford Championship',
  'tilt_championship'      : 'Tilt',
  // A tournament SHAPE, never offered in the casual picker — so without an
  // entry here `gameDisplayName` would fall through to the slug and a board
  // would read `road_trip`. Same gap Dream Round had.
  'road_trip'              : 'Road Trip',
  // **Dream Round is set on the TOURNAMENT, so it never reaches the casual
  // picker** — and with no catalog entry `gameDisplayName` fell through to
  // the slug, which is how a leaderboard tab came up reading `dream_round`.
  // This map exists for exactly that: a name for a game the picker does not
  // offer. Reported from testing.
  'dream_round'            : 'Dream Round',
};

/// Display name for [gameId], falling back to the raw ID if unknown.
/// Single source of truth for every chip, badge, page title, and leaderboard
/// tab — picker games come from [kGameCatalog], other slugs from
/// [_kExtraGameLabels].
String gameDisplayName(String gameId) =>
    _kGameById[gameId]?.displayName
    ?? _kExtraGameLabels[gameId]
    ?? gameId;

/// A game's name on a round: a Nassau whose saved game is Claremont reads
/// Claremont (the server stores it as a Nassau with a variant).
String roundGameName(String g, {bool claremont = false}) =>
    (g == GameIds.nassau && claremont)
        ? gameDisplayName(GameIds.claremont)
        : gameDisplayName(g);

/// Joined display label for a round's [activeGames]. An Overall-only Nassau is
/// stored as `nassau` but is really the "18-Hole Match" shortcut, so when
/// [isEighteenHoleMatch] is set we show that name instead of the generic
/// "Nassau".
String gamesDisplayLabel(Iterable<String> activeGames,
    {bool isEighteenHoleMatch = false, bool isClaremont = false}) {
  final label = activeGames
      .map((g) => (g == GameIds.nassau && isClaremont)
          ? gameDisplayName(GameIds.claremont)
          : (g == GameIds.nassau && isEighteenHoleMatch)
              ? gameDisplayName(GameIds.match18)
              : gameDisplayName(g))
      .join(' • ');
  // A round with no explicit gambling game is still scored as Stroke Play
  // (the backend always adds a "Stroke Play" low-net tab for every
  // individual-ball round), so label it that way rather than leaving it blank.
  return label.isEmpty ? gameDisplayName(GameIds.strokePlay) : label;
}

/// Games shown in the casual-round picker (enabled only).
List<GameMeta> get casualGames =>
    kGameCatalog.where((g) => g.casual && g.enabled).toList();

/// Games shown in the per-round side-game picker inside the tournament wizard
/// (enabled only).  Cup-only match formats (Singles Nassau / 18-Hole Singles)
/// are excluded — they're configured through the cup-design step, not as generic
/// side games, so they only make sense in a Cup tournament.
List<GameMeta> get tournamentRoundGames =>
    kGameCatalog.where((g) => g.tournament && g.enabled && !g.cupOnly).toList();

/// Games eligible as the primary accumulator for multi-day tournaments.
///
/// **Nothing calls this.** The casual picker builds its own list from
/// `sideGameOnly` + the size and partial-round filters
/// (`casual_round_screen._filteredCasualGames`), and the tournament wizard has
/// its own. Kept because `canBePrimary` is still the honest statement of which
/// games CAN own a round — but be aware that it is documentation, not a gate:
/// a wrong value here is invisible until somebody reads it and believes it.
/// One did, and concluded the Stableford lock screen could never appear.
List<GameMeta> get primaryGames =>
    kGameCatalog.where((g) => g.canBePrimary && g.enabled).toList();

/// Championship (tournament-level) game options shown in Step 0 of the
/// wizard.  These accumulate totals across all rounds.
/// Match Play is intentionally excluded — it is a per-round side game
/// (like Irish Rumble) rather than a cross-day accumulator.
const List<(String, String)> kChampionshipGames = [
  (GameIds.championshipStrokePlay, 'Stroke Play Championship'),
  (GameIds.championshipStableford, 'Stableford Championship'),
  (GameIds.teamCup,                'Team (Cup) Play'),
  (GameIds.roadTrip,               'Road Trip'),
];

// ── Combination logic ─────────────────────────────────────────────────────────

/// Returns true if [gameA] and [gameB] can be active simultaneously.
bool gamesCompatible(String gameA, String gameB) {
  if (gameA == gameB) return true;
  final a = _kGameById[gameA];
  final b = _kGameById[gameB];
  if (a == null || b == null) return true;
  return !a.excludes.contains(gameB) && !b.excludes.contains(gameA);
}

// ── Casual primary / side-game model ──────────────────────────────────────────

/// True if [gameId] can be added as a secondary "side game" (leaderboard-only
/// overlay) in a casual round.
bool canBeSideGame(String gameId) => _kGameById[gameId]?.canBeSideGame ?? false;

/// True if [gameId] has a Live Activity lock-screen board.
///
/// Mirrors the server's `live_activity_registry.BUILDERS`. The server is still
/// the authority — it answers a round it cannot build with nothing, and the app
/// treats that as "do not start" — so this only avoids a pointless round trip.
/// Adding a game to the lock screen is this flag plus a builder server-side.
bool gameHasLiveActivity(String gameId) =>
    _kGameById[gameId]?.hasLiveActivity ?? false;

/// True if [gameId] can be added as a SUBSET side game (an independent bet over
/// a chosen subset of the foursome, with its own handicap + tab).  See
/// docs/parallel-games.md.
bool canBeSubsetSideGame(String gameId) =>
    _kGameById[gameId]?.canBeSubsetSideGame ?? false;

/// True if, when [gameId] is the PRIMARY casual game, the user may add side
/// games alongside it.
bool allowsSideGames(String gameId) =>
    _kGameById[gameId]?.allowsSideGames ?? true;

/// True if [gameId] as PRIMARY may host leaderboard-only OVERLAY side games even
/// though it owns the entry flow (individual-ball structure-owners like Sixes /
/// Nassau / Vegas). See docs/parallel-games.md.
bool hostsOverlaySideGames(String gameId) =>
    _kGameById[gameId]?.hostsOverlaySideGames ?? false;

/// True for an ALT-SHOT primary (shared ball → no per-player gross), so
/// individual side games can't be scored. See docs/parallel-games.md.
bool isAltShot(String gameId) => _kGameById[gameId]?.isAltShot ?? false;

/// Priority order used to pick the primary when a casual round contains only
/// side-game-eligible games (e.g. a Skins-only or Stableford-only round).
const List<String> _kSidePrimaryPriority = [
  GameIds.skins,
  GameIds.stableford,
  GameIds.strokePlay,
  GameIds.multiSkins,
];

/// The PRIMARY game in a casual round's active-games set — the one that owns
/// the score-entry experience. It's the first active game that is NOT a
/// side-game type; if every active game is side-game-eligible (e.g. a
/// Skins-only round), it's the highest-priority one. Returns null for an
/// empty set.
/// The primary game for a round, preferring the user's EXPLICIT stored pick
/// ([storedPrimary], from `round.primaryGame`) when it's present and still in
/// the active set; otherwise derives it from [active]. Use this everywhere the
/// primary matters — a two-overlay set like {low_net_round, skins} can't be
/// disambiguated from the flat set, so the stored pick is authoritative.
String? resolvePrimary(String? storedPrimary, Iterable<String> active) {
  if (storedPrimary != null && active.contains(storedPrimary)) {
    return storedPrimary;
  }
  return primaryGameOf(active);
}

String? primaryGameOf(Iterable<String> active) {
  final list = active.toList();
  if (list.isEmpty) return null;
  bool sideOnly(String g) => _kGameById[g]?.sideGameOnly ?? false;
  // **A round-wide pool never owns score entry.** Multi-Group Skins reads
  // the scores each group's OWN game produced, so it cannot be the game that
  // produces them — and `_kSidePrimaryPriority` below has listed it last
  // since it was written, which only makes sense if this loop skips it. The
  // loop was never taught, so a tournament round running stroke play with a
  // pool resolved to the POOL: the skins standings card in score entry, no
  // keypad, no tray. A pool-only round still lands on it, from the priority
  // list, which is the one case where it really is all there is.
  bool acrossGroups(String g) => _kGameById[g]?.acrossGroups ?? false;
  // Prefer an entry-owning game (not side-game-eligible). A side-game-only
  // add-on (Spots) is never a primary.
  //
  // **The ball game rides on another game's entry** when there is one: a
  // tournament group playing Stroke Play (or Stableford, or Skins) with Pink
  // Ball beside it is scored on THAT game's keypad and tray, which carry the
  // carrier badge and the lost-ball switch. Pink Ball is not side-game
  // eligible, so the loop below used to hand it the primary and the group
  // got the old entry. It is still the primary when nothing else is playing
  // — the last line below returns it from the list.
  for (final g in list) {
    if (!canBeSideGame(g) && !sideOnly(g) && !acrossGroups(g) &&
        g != GameIds.pinkBall) {
      return g;
    }
  }
  // All side-game types — pick by priority, else the first non-add-on.
  for (final p in _kSidePrimaryPriority) {
    if (list.contains(p)) return p;
  }
  return list.firstWhere((g) => !sideOnly(g), orElse: () => list.first);
}

/// Side games for a "Who's playing?" filter value — `solo`, `2`, `3`, `4` or
/// `groups`.
///
/// **It exists because `int.parse('solo')` throws**, and the throw landed
/// inside a `setState`: the assignment above it had already happened, so the
/// widget was never marked dirty and the tap did nothing at all. Every game
/// chip on the solo filter was dead, reported from the picker. One function
/// now owns the whole vocabulary of that control, so there is one place that
/// has to know `solo` is not a number.
///
/// Solo offers NOTHING: one golfer against par has no side bet to carry, and
/// the picker hides the section for him — this agrees with that rather than
/// leaving two answers.
List<GameMeta> sideGamesForFilter(String? primaryId, String sizeFilter,
    {String? handicapMode}) {
  if (primaryId == null || sizeFilter == 'solo') return const [];
  final multiGroup = sizeFilter == 'groups';
  final size = multiGroup ? 4
      : sizeFilter == kFiveOrSix ? 6
      : (int.tryParse(sizeFilter) ?? 4);
  return sideGamesFor(primaryId,
      size: size, multiGroup: multiGroup, handicapMode: handicapMode);
}

/// The side games selectable alongside [primaryId] for a [size]-player round.
///
/// Overlay accumulators (Skins/Stableford/Low Net) are offered only when the
/// primary `allowsSideGames`. A CAPTURE add-on (Spots — `capturesInScoreEntry`)
/// is orthogonal to the main game's scoring, so it's offered even on a
/// structure-owning primary that disallows overlays (Sixes/Nassau) — gated only
/// by the per-game `excludes` (e.g. Spots excludes Vegas / Triple Cup).
List<GameMeta> sideGamesFor(String primaryId,
    {required int size, bool multiGroup = false, String? handicapMode}) {
  // A round-wide pool (Multi-Group Skins, `acrossGroups`) owns no per-foursome
  // entry structure, so it hosts NO side games — not subset matches (a 2-man
  // Nassau / Singles inside it is meaningless) and no overlays. Its own scores
  // come from the linked rounds, each of which runs its own games separately.
  if (_kGameById[primaryId]?.acrossGroups ?? false) return const [];
  // Overlays ride a primary that either allows side games OR is an
  // individual-ball structure-owner that hosts overlays (Sixes/Nassau/Vegas).
  final allowOverlays =
      allowsSideGames(primaryId) || hostsOverlaySideGames(primaryId);
  return kGameCatalog.where((g) {
    if (!g.enabled) return false;
    if (g.id == primaryId) return false;

    // Triple Nassau (a strokes-off round-robin of three 1v1 Nassaus) narrows its
    // side games: no subset Nassau / Singles Match (it already IS three 1v1
    // Nassaus), no Spots, and no Honors when played Strokes-Off (its default;
    // `handicapMode` null is treated as SO). A net/gross Triple Nassau still
    // offers Honors.
    if (primaryId == GameIds.tripleNassau) {
      if (g.id == GameIds.nassau || g.id == GameIds.match18 ||
          g.id == GameIds.spots) {
        return false;
      }
      if (g.id == GameIds.honors &&
          (handicapMode == null || handicapMode == 'strokes_off')) {
        return false;
      }
    }

    // Annandale Friday is a group of 5 or 6, and only three side games work
    // at that size for the whole group: Skins, Spots and Stroke Play. Their
    // catalog sizes say 2–4 because that is a FOURSOME's range; under this
    // primary the card is the game's, so the size check is the game's too.
    // Subset matches are off — the three Nassaus already pair everybody up.
    if (primaryId == GameIds.annandaleFriday) {
      return const {GameIds.skins, GameIds.spots, GameIds.strokePlay}
          .contains(g.id);
    }

    // SUBSET side games (docs/parallel-games.md): an independent bet over a
    // chosen subset of the foursome, with its own handicap + leaderboard tab.
    // It shares nothing with the primary's scoring, so it rides alongside ANY
    // primary (even a structure-owning one like Sixes) and deliberately ignores
    // the primary's `excludes`.  Gate only on the round having enough players to
    // form the subset — the actual participants are picked in the game's own
    // setup screen.
    if (g.canBeSubsetSideGame) {
      // Alt-shot primary (shared ball) has no per-player gross → no individual
      // subset match (docs/parallel-games.md).
      return !isAltShot(primaryId) && size >= (g.minPlayers ?? 2);
    }

    // OVERLAY side games (Skins/Stableford/Low Net) + capture add-ons (Spots).
    if (!g.canBeSideGame) return false;
    // Honor mutual exclusion vs the primary (e.g. Spots ⊥ Skins / Vegas) —
    // EXCEPT for a structure-owner that hosts overlays: it lists these overlays
    // in `excludes` as CO-PRIMARY conflicts, but as leaderboard-only side games
    // they're fine, so bypass the excludes check there (docs/parallel-games.md).
    if (!hostsOverlaySideGames(primaryId) &&
        !gamesCompatible(primaryId, g.id)) return false;
    // Structure-owning primaries still accept capture add-ons, but not overlays.
    if (!allowOverlays && !g.capturesInScoreEntry) return false;
    if (g.acrossGroups) return multiGroup;     // round-wide pools only in multi-group
    return g.supportsSize(size);
  }).toList();
}

/// Returns the updated active-games set after toggling [gameId].
///
/// When [on] is true: adds [gameId] then removes every incompatible peer.
/// When [on] is false: removes [gameId] (the caller is responsible for the
/// "refuse to deselect the last game" guard).
Set<String> applyGameToggle(Set<String> current, String gameId, bool on) {
  final result = Set<String>.from(current);
  if (on) {
    result.add(gameId);
    result.removeWhere((g) => g != gameId && !gamesCompatible(gameId, g));
  } else {
    result.remove(gameId);
  }
  return result;
}
