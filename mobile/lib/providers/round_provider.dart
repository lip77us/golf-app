/// providers/round_provider.dart
///
/// Manages the active round, scorecard, and leaderboard.
///
/// Offline-first changes (vs. original):
///   • submitHole   — writes to [LocalDatabase] first (never fails for the
///                    user), then asks [SyncService] to deliver it in the
///                    background. Returns true immediately.
///   • loadRound    — tries the API; on [NetworkException] falls back to the
///                    local cache.
///   • loadScorecard— same fallback; also merges any unsynced local scores on
///                    top of the server/cached state so the user always sees
///                    what they entered.
///   • [localPendingByHole] — exposed so the scorecard UI can overlay unsynced
///                    scores without an extra async call.

import 'dart:async';
import '../utils/result_hold.dart';

import 'package:flutter/foundation.dart';
import '../api/client.dart';
import '../api/models.dart';
import '../api/poker_golf_models.dart';
import '../api/wolf_hammer_models.dart';
import '../game_catalog.dart' show resolvePrimary, gameHasLiveActivity;
import '../local/local_database.dart';
import '../services/sixes_live_activity.dart';
import '../sync/sync_service.dart';
import '../widgets/error_view.dart';

class RoundProvider extends ChangeNotifier {
  ApiClient         _client;
  final LocalDatabase _localDb;
  final SyncService   _sync;

  /// The Sixes lock screen (docs/design-review/handoff-sixes-lock/SPEC.md).
  /// A no-op on Android and on iOS below 16.2.
  // The shared instance — it owns the platform channel, and the token
  // lifecycle is tied to the session rather than to a round. Registration
  // happens in PushService.attach, which main() calls eagerly; this
  // provider is lazy and does not exist until a round is opened.
  final SixesLiveActivity _liveActivity = SixesLiveActivity.instance;

  RoundProvider(this._client, this._localDb, this._sync) {
    _sync.addListener(_onSyncChanged);
    _sync.onScorePosted = _onScorePosted;
  }

  /// Called by ProxyProvider when the auth token changes.
  void updateClient(ApiClient client) {
    _client = client;
    _sync.updateClient(client);
    _liveActivity.updateClient(client);
  }

  /// True when this group is playing a game that HAS a lock-screen board — the
  /// union of round-level and foursome-level games, the same resolution the
  /// server uses to decide which calculators run.
  ///
  /// Was Sixes-only, which quietly meant Rabbit / Nassau / Skins rounds never
  /// raised a card even though the server has built their boards all along.
  /// The flag lives on the catalog entry now, so a new game is one line there
  /// plus a builder in `live_activity_registry.BUILDERS`.
  bool _runsLiveActivityGame(int foursomeId) {
    final rnd = _round;
    if (rnd == null) return false;
    if (rnd.activeGames.any(gameHasLiveActivity)) return true;
    for (final fs in rnd.foursomes) {
      if (fs.id == foursomeId) {
        return fs.activeGames.any(gameHasLiveActivity);
      }
    }
    return false;
  }

  /// A lock-screen game anywhere in the round.  Used on sign, where we no longer
  /// care which group the golfer was in — only whether there is a board to take
  /// down.
  bool _roundRunsLiveActivityGame(int roundId) {
    final rnd = _round;
    if (rnd == null || rnd.id != roundId) return false;
    return rnd.activeGames.any(gameHasLiveActivity)
        || rnd.foursomes.any((fs) => fs.activeGames.any(gameHasLiveActivity));
  }

  @override
  void dispose() {
    _sync.removeListener(_onSyncChanged);
    _sync.onScorePosted = null;
    _annandaleResults.clear();
    super.dispose();
  }

  // Track pending count so we only react when items are actually cleared.
  int _lastPendingCount = 0;

  void _onSyncChanged() {
    final id = _activeFoursomeId;
    if (id == null) return;

    final current = _sync.pendingCount;
    if (current < _lastPendingCount) {
      // Items were just synced — refresh the overlay from DB so cloud icons clear.
      _refreshPendingOverlay(id);
    }
    _lastPendingCount = current;
  }

  /// Public: called on screen re-entry to re-sync the pending overlay from DB.
  Future<void> refreshPendingOverlay() async {
    if (_activeFoursomeId == null) return;
    await _refreshPendingOverlay(_activeFoursomeId!);
  }

  /// Re-read pending-score overlay from the DB without a full scorecard reload.
  Future<void> _refreshPendingOverlay(int foursomeId) async {
    _localPendingByHole = await _localDb.pendingForFoursome(foursomeId);
    if (_sync.pendingCount == 0 && _sync.isOnline) {
      // Queue is drained and we're online — the offline error is no longer
      // valid. Clear it and notify immediately so the banner drops right away,
      // regardless of whether the follow-up scorecard fetch succeeds or fails.
      _error = null;
      notifyListeners();
      _refreshScorecardQuietly(foursomeId); // fire-and-forget, updates net scores
    } else {
      notifyListeners();
    }
  }

  // ── State ──────────────────────────────────────────────────────────────────

  Round?           _round;
  Scorecard?       _scorecard;
  Leaderboard?     _leaderboard;
  SixesSummary?    _sixesSummary;
  /// One entry per hole — the Sixes score-entry card. Keyed by hole because
  /// the card IS one hole, unlike every other summary here.
  final Map<int, SixesHoleCard> _sixesHoles = {};
  /// The same, per hole, for Rabbit.
  final Map<int, RabbitHoleCard> _rabbitHoles = {};
  final Map<int, TripleNassauHoleCard> _tripleNassauHoles = {};
  final Map<int, PointsHoleCard> _pointsHoles = {};
  final Map<int, WolfHoleCard> _wolfHoles = {};
  final Map<int, SequoyaHoleCard> _sequoyaHoles = {};
  final Map<int, VegasHoleCard> _vegasHoles = {};
  final Map<int, FourballHoleCard> _fourballHoles = {};
  final Map<int, FourballHoleCard> _singlesHoles = {};
  final Map<int, TripleCupHoleCard> _tripleCupHoles = {};
  final Map<int, MiniSinglesHoleCard> _miniSinglesHoles = {};
  final Map<int, MiniSinglesThreeCard> _miniSinglesThreeHoles = {};
  final Map<int, SoloHoleCard> _soloHoles = {};
  final Map<int, NassauHoleCard>   _nassauHoles   = {};
  final Map<int, SkinsHoleCard>    _skinsHoles    = {};
  final Map<int, ScotchHoleCard>   _scotchHoles   = {};
  final Map<int, WolfHammerCard>   _whHoles       = {};
  /// The sides of the Six Point Scotch match, from any card we hold — the
  /// golfers are drawn under them from the first hole, before a card exists
  /// for the hole on screen.
  List<ScotchSide> _scotchSides = const [];

  /// The Six Point Scotch game's own handicap (mode, allowance %), for the
  /// stroke dots and the "where we get strokes" table, which would otherwise
  /// fall back to the round's setting and ignore a strokes-off choice.
  (String, int)? _scotchHandicap;
  (String, int)? get scotchHandicap => _scotchHandicap;

  /// Wolf Hammer's Hole-dot mode (strokes off the low man, or gross) and
  /// allowance, for the same reason.
  (String, int)? _wolfHammerHandicap;
  (String, int)? get wolfHammerHandicap => _wolfHammerHandicap;
  final Map<int, SkinsHoleCard>    _poolHoles     = {};
  final Map<int, SurvivorHoleCard> _survivorHoles = {};
  final Map<int, StrokePlayHoleCard> _strokePlayHoles = {};
  final Map<int, StrokePlayHoleCard> _stablefordHoles = {};
  /// Oakmont SWAT's tray card, by hole (the server's `swat_hole`, raw).
  final Map<int, Map<String, dynamic>> _swatHoles = {};
  Points531Summary? _points531Summary;
  VegasSummary?    _vegasSummary;
  FourballSummary? _fourballSummary;
  SkinsSummary?    _skinsSummary;
  SpotsSummary?    _spotsSummary;
  PokerGolfSummary? _pokerGolfSummary;
  HonorsSummary?   _honorsSummary;
  WolfSummary?     _wolfSummary;
  RabbitSummary?   _rabbitSummary;
  SurvivorSummary? _survivorSummary;
  bool             _loadingSurvivor = false;
  SequoyaThreesSummary? _sequoyaThreesSummary;
  BankerSummary?        _bankerSummary;
  bool                  _loadingBanker = false;
  bool                  _loadingSequoyaThrees = false;
  TripleCupSummary? _tripleCupSummary;
  MultiSkinsSummary? _multiSkinsSummary;
  NassauSummary?         _nassauSummary;
  // A foursome can hold more than one Nassau-family match (team Nassau +
  // Singles Match); cache each by game_type.  `_nassauSummary` stays the
  // PRIMARY match for existing single-Nassau consumers.
  final Map<String, NassauSummary> _nassauByType = {};
  QuotaNassauSummary?    _quotaNassauSummary;
  TripleNassauSummary?   _tripleNassauSummary;
  AnnandaleFridaySummary? _annandaleFridaySummary;
  bool                   _loadingTripleNassau = false;
  Map<String, dynamic>? _matchPlayData;
  ThreePersonMatchSummary? _threePersonMatchSummary;
  Map<String, dynamic>? _lowNetConfig;   // { handicap_mode, net_percent, ... }
  /// Keyed by foursomeId.  Populated by initPhantom() on first entry.
  final Map<int, PhantomInitResult> _phantomInit = {};
  int?             _activeFoursomeId;

  /// Foursomes whose Sixes match has been set up (segments + teams exist).
  /// Used by RoundScreen to label the entry button "Start Match" vs "Enter Scores".
  final Set<int> _sixesStartedFoursomes = {};

  bool    _loadingRound       = false;
  bool    _loadingScorecard   = false;
  bool    _loadingLeaderboard = false;
  bool    _loadingSixes       = false;
  bool    _loadingPoints531   = false;
  bool    _loadingVegas       = false;
  bool    _loadingFourball    = false;
  bool    _loadingSkins       = false;
  bool    _loadingWolf        = false;
  bool    _loadingRabbit      = false;
  bool    _loadingTripleCup   = false;
  bool    _loadingMultiSkins  = false;
  bool    _loadingNassau      = false;
  bool    _loadingQuotaNassau = false;
  bool    _loadingMatchPlay          = false;
  bool    _loadingThreePersonMatch   = false;
  bool    _loadingLowNet             = false;
  bool    _submitting         = false;
  String? _error;

  /// Scores saved locally but not yet confirmed by the server.
  /// Structure: { holeNumber: { playerId: grossScore } }
  /// The scorecard UI overlays these on top of the server data.
  Map<int, Map<int, int>> _localPendingByHole = {};

  // ── Getters ────────────────────────────────────────────────────────────────

  Round?            get round              => _round;
  Scorecard?        get scorecard          => _scorecard;
  Leaderboard?      get leaderboard        => _leaderboard;
  SixesSummary?     get sixesSummary       => _sixesSummary;
  SixesHoleCard?    sixesHole(int hole)    => _sixesHoles[hole];
  RabbitHoleCard?   rabbitHole(int hole)   => _rabbitHoles[hole];
  TripleNassauHoleCard? tripleNassauHole(int hole) => _tripleNassauHoles[hole];
  PointsHoleCard?   pointsHole(int hole)   => _pointsHoles[hole];
  WolfHoleCard?     wolfHole(int hole)     => _wolfHoles[hole];
  SequoyaHoleCard?  sequoyaHole(int hole)  => _sequoyaHoles[hole];
  VegasHoleCard?    vegasHole(int hole)    => _vegasHoles[hole];
  FourballHoleCard? fourballHole(int hole) => _fourballHoles[hole];
  FourballHoleCard? singlesHole(int hole)  => _singlesHoles[hole];
  TripleCupHoleCard? tripleCupHole(int hole) => _tripleCupHoles[hole];
  MiniSinglesHoleCard? miniSinglesHole(int hole) =>
      _miniSinglesHoles[hole];
  MiniSinglesThreeCard? miniSinglesThreeHole(int hole) =>
      _miniSinglesThreeHoles[hole];
  SoloHoleCard? soloHoleCard(int hole) => _soloHoles[hole];
  NassauHoleCard?   nassauHole(int hole)   => _nassauHoles[hole];
  SkinsHoleCard?    skinsHole(int hole)    => _skinsHoles[hole];
  ScotchHoleCard?   scotchHole(int hole)   => _scotchHoles[hole];
  WolfHammerCard?   wolfHammerHole(int hole) => _whHoles[hole];
  List<ScotchSide>  get scotchSides        => _scotchSides;
  /// The skins POOL's card for a hole — the same model as round skins'.
  SkinsHoleCard?    poolHole(int hole)     => _poolHoles[hole];
  SurvivorHoleCard? survivorHole(int hole)  => _survivorHoles[hole];
  StrokePlayHoleCard? strokePlayHole(int hole) => _strokePlayHoles[hole];
  StrokePlayHoleCard? stablefordHole(int hole) => _stablefordHoles[hole];
  Map<String, dynamic>? swatHole(int hole) => _swatHoles[hole];
  Points531Summary? get points531Summary   => _points531Summary;
  VegasSummary?     get vegasSummary        => _vegasSummary;
  FourballSummary?  get fourballSummary     => _fourballSummary;
  SkinsSummary?     get skinsSummary       => _skinsSummary;
  SpotsSummary?     get spotsSummary       => _spotsSummary;
  PokerGolfSummary? get pokerGolfSummary   => _pokerGolfSummary;
  HonorsSummary?    get honorsSummary      => _honorsSummary;
  WolfSummary?      get wolfSummary        => _wolfSummary;
  RabbitSummary?    get rabbitSummary      => _rabbitSummary;
  SurvivorSummary?  get survivorSummary    => _survivorSummary;
  bool              get loadingSurvivor    => _loadingSurvivor;
  SequoyaThreesSummary? get sequoyaThreesSummary => _sequoyaThreesSummary;
  BankerSummary? get bankerSummary => _bankerSummary;
  bool get loadingBanker => _loadingBanker;
  bool              get loadingSequoyaThrees => _loadingSequoyaThrees;
  TripleCupSummary? get tripleCupSummary   => _tripleCupSummary;
  MultiSkinsSummary? get multiSkinsSummary  => _multiSkinsSummary;
  NassauSummary?        get nassauSummary      => _nassauSummary;
  /// The cached summary for a specific Nassau-family match (e.g. the Singles
  /// Match side game), or null if not loaded.
  NassauSummary? nassauFor(String gameType) => _nassauByType[gameType];

  /// The round's PRIMARY Nassau-family game type ('nassau' / 'nassau_nine' /
  /// 'match_18'), or null when the primary isn't a Nassau game — in which case
  /// the server resolves a (side) Nassau on its own.
  String? _primaryNassauType() {
    final r = _round;
    if (r == null) return null;
    final p = resolvePrimary(r.primaryGame, r.activeGames.toSet());
    return (p == 'nassau' || p == 'nassau_nine' || p == 'match_18') ? p : null;
  }
  QuotaNassauSummary?   get quotaNassauSummary => _quotaNassauSummary;
  TripleNassauSummary?  get tripleNassauSummary => _tripleNassauSummary;
  AnnandaleFridaySummary? get annandaleFridaySummary => _annandaleFridaySummary;
  bool                  get loadingTripleNassau => _loadingTripleNassau;
  bool                  get loadingQuotaNassau => _loadingQuotaNassau;
  Map<String, dynamic>?       get matchPlayData            => _matchPlayData;
  ThreePersonMatchSummary?    get threePersonMatchSummary  => _threePersonMatchSummary;
  Map<String, dynamic>?       get lowNetConfig             => _lowNetConfig;
  PhantomInitResult?    phantomInitFor(int foursomeId) => _phantomInit[foursomeId];
  int?                  get activeFoursomeId  => _activeFoursomeId;

  /// True once sixes segments with players have been saved for [foursomeId].
  bool sixesIsStarted(int foursomeId) =>
      _sixesStartedFoursomes.contains(foursomeId);
  bool              get loadingRound       => _loadingRound;
  bool              get loadingScorecard   => _loadingScorecard;
  bool              get loadingLeaderboard => _loadingLeaderboard;
  bool              get loadingSixes       => _loadingSixes;
  bool              get loadingPoints531   => _loadingPoints531;
  bool              get loadingVegas       => _loadingVegas;
  bool              get loadingFourball    => _loadingFourball;
  bool              get loadingSkins       => _loadingSkins;
  bool              get loadingWolf        => _loadingWolf;
  bool              get loadingRabbit      => _loadingRabbit;
  bool              get loadingTripleCup   => _loadingTripleCup;
  bool              get loadingMultiSkins  => _loadingMultiSkins;
  bool              get loadingNassau      => _loadingNassau;
  bool              get loadingMatchPlay          => _loadingMatchPlay;
  bool              get loadingThreePersonMatch   => _loadingThreePersonMatch;
  bool              get loadingLowNet             => _loadingLowNet;
  bool              get submitting         => _submitting;
  String?           get error              => _error;
  Map<int, Map<int, int>> get localPendingByHole => _localPendingByHole;

  void _clearError() { _error = null; }

  /// Reset all cached round/scorecard/game state on sign-out, so the next user
  /// on this device never sees the previous user's round (e.g. a TD's group).
  /// Does NOT notifyListeners — the app navigates to /login right after.
  void clearForLogout() {
    _round                   = null;
    _scorecard               = null;
    _sixesSummary            = null;
    _sixesHoles.clear();
    _strokePlayHoles.clear();
    _stablefordHoles.clear();
    _swatHoles.clear();
    _rabbitHoles.clear();
    _tripleNassauHoles.clear();
    _pointsHoles.clear();
    _wolfHoles.clear();
    _sequoyaHoles.clear();
    _vegasHoles.clear();
    _fourballHoles.clear();
    _tripleCupHoles.clear();
    _miniSinglesHoles.clear();
    _miniSinglesThreeHoles.clear();
    _soloHoles.clear();
    _nassauHoles.clear();
    _skinsHoles.clear();
    _scotchHoles.clear();
    _whHoles.clear();
    _scotchSides = const [];
    _scotchHandicap = null;
    _wolfHammerHandicap = null;
    _poolHoles.clear();
    _singlesHoles.clear();
    _survivorHoles.clear();
    _points531Summary        = null;
    _skinsSummary            = null;
    _spotsSummary            = null;
    _pokerGolfSummary        = null;
    _honorsSummary           = null;
    _wolfSummary             = null;
    _rabbitSummary           = null;
    _survivorSummary         = null;
    _sequoyaThreesSummary    = null;
    _bankerSummary           = null;
    _tripleCupSummary        = null;
    _multiSkinsSummary       = null;
    _nassauSummary           = null;
    _tripleNassauSummary     = null;
    _annandaleFridaySummary  = null;
    _quotaNassauSummary      = null;
    _matchPlayData           = null;
    _threePersonMatchSummary = null;
    _activeFoursomeId        = null;
    _sixesStartedFoursomes.clear();
    _localPendingByHole      = {};
    _error                   = null;
  }

  // ── Round ──────────────────────────────────────────────────────────────────

  Future<void> loadRound(int roundId) async {
    _loadingRound = true;
    _clearError();
    notifyListeners();

    try {
      _round = await _client.getRound(roundId);
      // Cache for offline use — fire-and-forget
      _cacheRound(roundId, _round!);
      // Pre-load sixes status for each foursome so the round screen can show
      // "Start Match" vs "Enter Scores" without an extra tap.
      if (_round!.activeGames.contains('sixes')) {
        for (final fs in _round!.foursomes) {
          loadSixes(fs.id); // intentionally unawaited — non-fatal
        }
      }
      // Pre-load the round-level Multi-Skins summary so the round screen
      // can show payout/skins running totals alongside per-foursome cards.
      if (_round!.activeGames.contains('multi_skins')) {
        loadMultiSkins(roundId); // unawaited
      } else {
        _multiSkinsSummary = null;
      }
      // Raise the board for a golfer who is NOT the one scoring.
      //
      // Push-to-start covers this without anyone opening anything, but only on
      // iOS 17.2+. Below that a remote start does not exist, so opening the
      // round is the moment we can start one locally — and on 17.2+ this is
      // simply a no-op, because the card is already there and both the Dart
      // guard and the native side treat a second start as nothing.
      //
      // Costs nothing on a round with no board: the server answers with
      // nothing and no activity starts.
      if (_round!.status == 'in_progress'
          && _round!.activeGames.any(gameHasLiveActivity)) {
        unawaited(_liveActivity.start(roundId: roundId));
      }
    } on NetworkException {
      final cached = await _localDb.getCachedRound(roundId);
      if (cached != null) {
        _round = Round.fromJson(cached);
        // Cache loaded fine — no error banner needed.
      } else {
        _error = 'No connection and no cached data for this round.';
      }
    } catch (e) {
      _error = friendlyError(e);
    } finally {
      _loadingRound = false;
      notifyListeners();
    }
  }

  void _cacheRound(int roundId, Round round) {
    // Serialize via the existing fromJson-compatible map.
    final json = {
      'id':           round.id,
      'round_number': round.roundNumber,
      'date':         round.date,
      'course':       {
        'id':            round.course.id,
        'name':          round.course.name,
      },
      'status':       round.status,
      'active_games': round.activeGames,
      'bet_unit':     round.betUnit,
      'foursomes':    round.foursomes.map((f) => {
        'id':           f.id,
        'group_number': f.groupNumber,
        'has_phantom':  f.hasPhantom,
        'pink_ball_order': f.pinkBallOrder,
        'memberships':  f.memberships.map((m) => {
          'id': m.id,
          'player': {
            'id':              m.player.id,
            'name':            m.player.name,
            'short_name':      m.player.shortName,
            'handicap_index':  m.player.handicapIndex,
            'is_phantom':      m.player.isPhantom,
            'email':           m.player.email,
            'phone':           m.player.phone,
          },
          'course_handicap':  m.courseHandicap,
          'playing_handicap': m.playingHandicap,
        }).toList(),
      }).toList(),
    };
    _localDb.cacheRound(roundId, json);  // intentionally unawaited
  }

  // ── Scorecard ──────────────────────────────────────────────────────────────

  Future<void> loadScorecard(int foursomeId) async {
    // If we're switching to a different foursome, clear stale scorecard data
    // immediately so any in-flight build() calls don't fire _jumpToFirstUnplayed
    // with the wrong foursome's holes.  Also drop the per-game summaries
    // from the previous foursome — they're foursome-scoped, and the
    // score-entry sync-drain refresher uses "summary != null" as a
    // "keep this summary fresh" signal, which would otherwise trigger
    // 404s when the new foursome isn't configured for the same games.
    if (_activeFoursomeId != foursomeId) {
      _annandaleResults.clear();
      _scorecard        = null;
      _nassauSummary    = null;
      _tripleNassauSummary = null;
      _annandaleFridaySummary = null;
      _skinsSummary     = null;
      _spotsSummary     = null;
      _pokerGolfSummary = null;
      _stablefordResult = null;
      _tripleCupSummary = null;
      _sixesSummary     = null;
      _sixesHoles.clear();
      _strokePlayHoles.clear();
      _stablefordHoles.clear();
      _swatHoles.clear();
      _rabbitHoles.clear();
      _tripleNassauHoles.clear();
      _pointsHoles.clear();
      _wolfHoles.clear();
      _sequoyaHoles.clear();
      _vegasHoles.clear();
      _fourballHoles.clear();
      _tripleCupHoles.clear();
      _miniSinglesHoles.clear();
      _miniSinglesThreeHoles.clear();
      _soloHoles.clear();
    _nassauHoles.clear();
    _skinsHoles.clear();
    _scotchHoles.clear();
    _whHoles.clear();
    _poolHoles.clear();
      _singlesHoles.clear();
      _survivorHoles.clear();
      _points531Summary = null;
      _honorsSummary    = null;
      _wolfSummary      = null;
      _rabbitSummary    = null;
      _survivorSummary  = null;
      // Was previously left set — stale single-elim match-play data leaked
      // team colours onto the next foursome's (e.g. stroke-play) rows.
      _matchPlayData    = null;
    }
    _activeFoursomeId = foursomeId;
    _loadingScorecard = true;
    _clearError();
    notifyListeners();

    try {
      _scorecard = await _client.getScorecard(foursomeId);
      _cacheScorecardQuietly(foursomeId, _scorecard!);
    } on NetworkException {
      final cached = await _localDb.getCachedScorecard(foursomeId);
      if (cached != null) {
        _scorecard = Scorecard.fromJson(cached);
        // Cache loaded fine — no error banner needed. The sync badge shows
        // any pending scores; we don't need a second "offline" message.
      } else {
        _error = 'No connection and no cached data for this scorecard.';
      }
    } catch (e) {
      _error = friendlyError(e);
    }

    // Always load local pending overlay (even if server call succeeded,
    // items may still be in the queue if the sync hasn't completed yet).
    _localPendingByHole =
        await _localDb.pendingForFoursome(foursomeId);

    _loadingScorecard = false;
    notifyListeners();
  }

  // ── Score submission (offline-first) ──────────────────────────────────────

  /// Save scores for one hole.
  ///
  /// Writes to the local database immediately — this call is the user's
  /// commit point and effectively never fails.  The [SyncService] delivers
  /// the score to the server in the background whenever connectivity allows.
  Future<bool> submitHole({
    required int foursomeId,
    required int holeNumber,
    required List<Map<String, int?>> scores,  // gross_score null = clear
    bool pinkBallLost = false,
  }) async {
    _submitting = true;
    _clearError();
    notifyListeners();

    try {
      // Before the enqueue, because the enqueue starts the drain and a fast
      // connection could answer before the next line runs.
      // Every game whose TRAY reports the server's result for the hole —
      // Annandale Friday, Sixes, Rabbit, Survivor and Stroke Play. A hold
      // that only knew about Annandale left the Sixes tray free to draw the
      // card from before this score.
      if (foursomeId == _activeFoursomeId &&
          (_annandaleFridaySummary != null
           || _sixesHoles.isNotEmpty || _rabbitHoles.isNotEmpty
           || _tripleNassauHoles.isNotEmpty
           || _pointsHoles.isNotEmpty || _wolfHoles.isNotEmpty
           || _sequoyaHoles.isNotEmpty
           || _vegasHoles.isNotEmpty || _fourballHoles.isNotEmpty
           || _nassauHoles.isNotEmpty || _skinsHoles.isNotEmpty
           || _poolHoles.isNotEmpty || _scotchHoles.isNotEmpty
           || _whHoles.isNotEmpty
           || _singlesHoles.isNotEmpty
           || _tripleCupHoles.isNotEmpty
           || _miniSinglesHoles.isNotEmpty
           || _miniSinglesThreeHoles.isNotEmpty || _soloHoles.isNotEmpty
           || _survivorHoles.isNotEmpty || _strokePlayHoles.isNotEmpty
           || _stablefordHoles.isNotEmpty)) {
        _annandaleResults.hold(holeNumber);
      }

      // 1. Write to local DB and queue for sync.
      await _sync.enqueue(
        foursomeId:   foursomeId,
        holeNumber:   holeNumber,
        scores:       scores,
        pinkBallLost: pinkBallLost,
      );

      // 2. Re-read the full pending overlay from DB — more reliable than
      //    patching the in-memory map, and guarantees all holes are present.
      _localPendingByHole =
          await _localDb.pendingForFoursome(foursomeId);

      // 3. Refresh the scorecard once the queue has DRAINED. The server
      //    recomputes net scores, totals and — on a tournament round — the
      //    field standing on the way in, and none of it reaches the screen
      //    any other way.
      //
      //    This used to ask whether the queue was already empty, one line
      //    after enqueueing into it, so it was almost never true: the
      //    standing ribbon sat on whatever hole the screen had been opened
      //    at. Reported from a 40 Balls round reading `E thru 2` on the 7th.
      //    Unawaited, because the commit point is the local write above.
      if (_sync.isOnline) {
        unawaited(_sync.waitUntilIdle()
            .then((_) => _refreshScorecardQuietly(foursomeId)));
      }

      // 4. Raise the lock screen on the FIRST score of the round, not at the
      //    tee time — that buys back the half hour in the car park against the
      //    eight-hour iOS cap, and an abandoned round never leaves a ghost.
      //    Unawaited: the commit point is the local write above, and a lock
      //    screen must never sit between the golfer and their next hole.
      if (_round != null && _runsLiveActivityGame(foursomeId)) {
        unawaited(_liveActivity.start(roundId: _round!.id));
      }

      return true;
    } catch (e) {
      // Should almost never happen — means local DB itself failed.
      _error = friendlyError(e);
      return false;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  /// Reload the scorecard silently (no loading spinner) after a sync.
  Future<void> _refreshScorecardQuietly(int foursomeId) async {
    try {
      final fresh = await _client.getScorecard(foursomeId);
      _scorecard = fresh;
      _cacheScorecardQuietly(foursomeId, fresh);
      // Clear overlay holes that the server now confirms.
      _localPendingByHole = await _localDb.pendingForFoursome(foursomeId);
      notifyListeners();
    } catch (_) {
      // Ignore — cached / pending state stays consistent.
    }
  }

  void _cacheScorecardQuietly(int foursomeId, Scorecard sc) {
    // Build a JSON-serialisable map matching Scorecard.fromJson's shape.
    final json = {
      'foursome_id':   sc.foursomeId,
      'group_number':  sc.groupNumber,
      'holes': sc.holes.map((h) => {
        'hole_number':   h.holeNumber,
        'par':           h.par,
        'stroke_index':  h.strokeIndex,
        'yards':         h.yards,
        'scores': h.scores.map((s) => {
          'player_id':         s.playerId,
          'player_name':       s.playerName,
          'hole_number':       s.holeNumber,
          'gross_score':       s.grossScore,
          'handicap_strokes':  s.handicapStrokes,
          'net_score':         s.netScore,
          'stableford_points': s.stablefordPoints,
        }).toList(),
      }).toList(),
      'totals': sc.totals.map((t) => {
        'player_id':        t.playerId,
        'name':             t.name,
        'front_gross':      t.frontGross,
        'back_gross':       t.backGross,
        'total_gross':      t.totalGross,
        'front_net':        t.frontNet,
        'back_net':         t.backNet,
        'total_net':        t.totalNet,
        'total_stableford': t.totalStableford,
      }).toList(),
    };
    _localDb.cacheScorecard(foursomeId, json);  // intentionally unawaited
  }

  // ── Sixes ──────────────────────────────────────────────────────────────────

  /// POST the sixes team setup for a foursome.
  ///
  /// Persist a new round-level bet_unit.  Called from the Sixes setup
  /// screen when the user edits the bet unit inline while starting a
  /// match.  Updates the cached [round] in place on success so any other
  /// UI watching the provider sees the new value without a full reload.
  ///
  /// Returns true on success.  On failure, [error] is set and false
  /// returned (and [round] is left unchanged).
  Future<bool> updateRoundBetUnit(double betUnit) async {
    if (_round == null) {
      _error = 'No round loaded — cannot update stake.';
      notifyListeners();
      return false;
    }
    try {
      final updated = await _client.updateRound(_round!.id, betUnit: betUnit);
      _round = updated.foursomes.isNotEmpty ? updated : _round;
      _cacheRound(_round!.id, _round!);
      notifyListeners();
      return true;
    } on NetworkException {
      _error = 'No connection — cannot update stake while offline.';
      notifyListeners();
      return false;
    } catch (e) {
      _error = friendlyError(e);
      notifyListeners();
      return false;
    }
  }

  /// Persist the round-level net-double-bogey cap flag.  Fire-and-
  /// listenable from any setup screen so the SwitchListTile change
  /// reaches the server immediately and the local Round mirrors the
  /// updated value for other screens that watch the provider.
  Future<bool> updateRoundNetMaxDoubleBogey(bool value) async {
    if (_round == null) {
      _error = 'No round loaded — cannot update cap.';
      notifyListeners();
      return false;
    }
    try {
      final updated = await _client.updateRound(
        _round!.id,
        netMaxDoubleBogey: value,
      );
      _round = updated.foursomes.isNotEmpty ? updated : _round;
      _cacheRound(_round!.id, _round!);
      notifyListeners();
      return true;
    } on NetworkException {
      _error = 'No connection — cannot update cap while offline.';
      notifyListeners();
      return false;
    } catch (e) {
      _error = friendlyError(e);
      notifyListeners();
      return false;
    }
  }

  /// [segments] follows the services/sixes.py team_data format:
  ///   [ { 'start_hole', 'end_hole', 'team_select_method',
  ///       'team1_player_ids', 'team2_player_ids' }, ... ]
  ///
  /// Returns true on success.  On failure, [error] is set and false returned.
  ///
  /// [handicapMode] is 'net' (default) or 'gross'.  [netPercent] is only
  /// meaningful when handicapMode == 'net' (100 = full handicap).
  Future<bool> setupSixes(
    int foursomeId,
    List<Map<String, dynamic>> segments, {
    String handicapMode       = 'net',
    int    netPercent         = 100,
    String scoringFormat      = 'classic',
    // Straight up (round-wide SI) — the Sixes default since
    // 17 Sep 2026. Rabbit keeps per-segment; the two games share the
    // mechanic but not the default.
    String handicapAllocation = 'full_round',
  }) async {
    _submitting = true;
    _clearError();
    notifyListeners();
    try {
      await _client.postSixesSetup(
        foursomeId,
        segments,
        handicapMode:        handicapMode,
        netPercent:          netPercent,
        scoringFormat:       scoringFormat,
        handicapAllocation:  handicapAllocation,
      );
      _sixesStartedFoursomes.add(foursomeId); // mark as started
      return true;
    } on NetworkException {
      _error = 'No connection — cannot save match setup while offline.';
      return false;
    } catch (e) {
      _error = friendlyError(e);
      return false;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  /// Set teams on an existing extra (is_extra=True) segment without
  /// deleting standard segments or hole results.
  ///
  /// Returns true on success.  On failure [error] is set and false returned.
  /// The group's pick for one Sixes match (match 2 when match 1 is decided).
  /// The forced last match comes back in the same summary.
  Future<bool> setSixesSegmentTeams(
    int foursomeId, {
    required int segmentNumber,
    required List<int> team1Ids,
    required List<int> team2Ids,
    String teamSelectMethod = 'loser_choice',
  }) async {
    _submitting = true;
    _clearError();
    notifyListeners();
    try {
      _sixesSummary = await _client.postSixesSegmentTeams(
        foursomeId,
        segmentNumber: segmentNumber,
        team1Ids: team1Ids,
        team2Ids: team2Ids,
        teamSelectMethod: teamSelectMethod,
      );
      // **Every hole card is stale now.** Setting the sides changes who is on
      // them AND can reposition the matches, so a card held for any hole can
      // be describing a match that no longer exists. Reported after a spin:
      // the group came back to hole 7 and the teams-not-set band was still
      // over it, because that hole's card had been fetched while the sides
      // were unset (Paul, 30 Oct 2026).
      _sixesHoles.clear();
      return true;
    } on NetworkException {
      _error = 'No connection — cannot set the teams while offline.';
      return false;
    } catch (e) {
      _error = friendlyError(e);
      return false;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  Future<bool> setExtraTeams(
    int foursomeId,
    List<int> team1Ids,
    List<int> team2Ids,
  ) async {
    _submitting = true;
    _clearError();
    notifyListeners();
    try {
      _sixesSummary =
          await _client.postSixesExtraTeams(foursomeId, team1Ids, team2Ids);
      _sixesHoles.clear();          // same staleness as a standard match
      return true;
    } on NetworkException {
      _error = 'No connection — cannot save extra match teams while offline.';
      return false;
    } catch (e) {
      _error = friendlyError(e);
      return false;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  /// Load the Sixes segment summary for the active foursome.
  /// Non-fatal — a failure just leaves [sixesSummary] null; the screen
  /// still works for score entry using the cached scorecard.
  Future<void> loadVegas(int foursomeId) async {
    _loadingVegas = true;
    notifyListeners();
    try {
      _vegasSummary = await _client.getVegasSummary(foursomeId);
    } on NetworkException {
      // Offline — keep whatever we had.
    } catch (e) {
      debugPrint('loadVegas error: $e');
    } finally {
      _loadingVegas = false;
      notifyListeners();
    }
  }

  /// Load the Fourball match summary for [foursomeId].  Non-fatal — a failure
  /// just leaves [fourballSummary] null; the screen still works for score
  /// entry using the cached scorecard.
  Future<void> loadFourball(int foursomeId) async {
    _loadingFourball = true;
    notifyListeners();
    try {
      _fourballSummary = await _client.getFourballSummary(foursomeId);
    } on NetworkException {
      // Offline — keep whatever we had.
    } catch (e) {
      debugPrint('loadFourball error: $e');
    } finally {
      _loadingFourball = false;
      notifyListeners();
    }
  }

  /// Fetch one hole's Sixes card.
  ///
  /// A save already brings the card back with it, so this is for a hole the
  /// screen opens without posting. Silent on failure: the screen falls back
  /// to drawing what it has, and a card that cannot be fetched must not stop
  /// a group entering scores.
  Future<void> loadSixesHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getSixesHoleCard(foursomeId, hole);
      if (card != null) {
        _sixesHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadSixesHole error: $e');
    }
  }

  /// Fetch one hole's SWAT card. Silent on failure, like the others.
  Future<void> loadSwatHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getSwatHoleCard(foursomeId, hole);
      if (card.isNotEmpty) {
        _swatHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadSwatHole error: $e');
    }
  }

  /// Fetch one hole's Stableford card. Silent on failure, like the others.
  Future<void> loadStablefordHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getStablefordHoleCard(foursomeId, hole);
      if (card != null) {
        _stablefordHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadStablefordHole error: $e');
    }
  }

  /// Fetch one hole's Tilt card. It is the Stableford card's shape, so it
  /// lives in the same slot: a round plays one of the two, and everything that
  /// draws the points tray reads it from there.
  Future<void> loadTiltHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getTiltHoleCard(foursomeId, hole);
      if (card != null) {
        _stablefordHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadTiltHole error: $e');
    }
  }

  /// Fetch one hole's Stroke Play card. Silent on failure, for the reason
  /// the Sixes one is: a card that cannot be fetched must not stop a group
  /// entering scores.
  Future<void> loadStrokePlayHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getStrokePlayHoleCard(foursomeId, hole);
      if (card != null) {
        _strokePlayHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadStrokePlayHole error: $e');
    }
  }

  /// The ball game's state on one hole, after the lost-ball switch was
  /// flipped. Patched from the server's own answer — see
  /// `StrokePlayHoleCard.withBall`. A no-op when that hole is not held, which
  /// is the case where the card is already on its way.
  void setStrokePlayBall(int hole, BallOnHole? ball) {
    final card = _strokePlayHoles[hole];
    if (card == null) return;
    _strokePlayHoles[hole] = card.withBall(ball);
    notifyListeners();
  }

  /// Fetch one hole's Rabbit card. Silent on failure: a card that cannot be
  /// fetched must not stop a group entering scores.
  Future<void> loadRabbitHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getRabbitHoleCard(foursomeId, hole);
      if (card != null) {
        _rabbitHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadRabbitHole error: $e');
    }
  }

  /// Fetch one hole's Points 5-3-1 card. Silent on failure, like Rabbit's:
  /// a card that cannot be fetched must not stop a group entering scores.
  Future<void> loadPointsHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getPointsHoleCard(foursomeId, hole);
      if (card != null) {
        _pointsHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadPointsHole error: $e');
    }
  }

  /// Fetch one hole's Survivor card. Silent on failure, like Rabbit's: a
  /// card that cannot be fetched must not stop a group entering scores.
  Future<void> loadSurvivorHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getSurvivorHoleCard(foursomeId, hole);
      if (card != null) {
        _survivorHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadSurvivorHole error: $e');
    }
  }

  Future<void> loadSixes(int foursomeId) async {
    _loadingSixes = true;
    notifyListeners();
    try {
      _sixesSummary = await _client.getSixesSummary(foursomeId);
      // Mark as started if the server says segments with players exist.
      final started = _sixesSummary!.segments.any(
        (s) => s.team1.hasPlayers && s.team2.hasPlayers,
      );
      if (started) _sixesStartedFoursomes.add(foursomeId);
    } on NetworkException {
      // Offline — silently keep whatever we had before.
    } catch (e) {
      debugPrint('loadSixes error: $e');
    } finally {
      _loadingSixes = false;
      notifyListeners();
    }
  }

  /// Load the Points 5-3-1 summary for the active foursome.
  /// Same failure semantics as [loadSixes] — non-fatal, silently keeps
  /// the last known good snapshot on network errors so the entry screen
  /// keeps working offline.
  Future<void> loadPoints531(int foursomeId) async {
    _loadingPoints531 = true;
    notifyListeners();
    try {
      _points531Summary = await _client.getPoints531Summary(foursomeId);
    } on NetworkException {
      // Offline — keep the previous summary around if we had one.
    } catch (e) {
      debugPrint('loadPoints531 error: $e');
    } finally {
      _loadingPoints531 = false;
      notifyListeners();
    }
  }

  /// Load the low-net (Stroke Play) config for the active round.
  /// Needed so the score-entry screen knows the handicap mode (net / gross /
  /// strokes_off) chosen during Stroke Play setup — that value lives in the
  /// low-net config, NOT on the top-level round object.
  Future<void> loadLowNetConfig(int roundId) async {
    _loadingLowNet = true;
    notifyListeners();
    try {
      _lowNetConfig = await _client.getLowNetConfig(roundId);
    } on NetworkException {
      // Offline — keep the previous config around if we had one.
    } catch (e) {
      debugPrint('loadLowNetConfig error: $e');
    } finally {
      _loadingLowNet = false;
      notifyListeners();
    }
  }

  /// Initialise the phantom player for a foursome.
  ///
  /// Idempotent — calling repeatedly is safe; the server only randomises the
  /// rotation once (subsequent calls return the same config).  Cached locally
  /// so repeated `_loadGameSummaries` calls avoid redundant network trips if
  /// we already have a result for this foursome.
  Future<void> initPhantom(int foursomeId) async {
    if (_phantomInit.containsKey(foursomeId)) return; // already done
    try {
      final result = await _client.initPhantom(foursomeId);
      _phantomInit[foursomeId] = result;
      notifyListeners();
    } on NetworkException {
      // Offline — phantom row will show without source label.
    } catch (e) {
      debugPrint('initPhantom error: $e');
    }
  }

  /// Load the Skins summary for the active foursome.
  /// Same failure semantics as [loadPoints531] — non-fatal on network
  /// errors so the entry screen keeps working offline.
  Future<void> loadSkins(int foursomeId) async {
    _loadingSkins = true;
    notifyListeners();
    try {
      final generation = _afSummaryGeneration;
      final fresh = await _client.getSkinsSummary(foursomeId);
      if (generation == _afSummaryGeneration) _skinsSummary = fresh;
    } on NetworkException {
      // Offline — keep the previous summary around if we had one.
    } catch (e) {
      debugPrint('loadSkins error: $e');
    } finally {
      _loadingSkins = false;
      notifyListeners();
    }
  }

  /// Poker Golf for the active foursome. Non-fatal offline, like Spots.
  Future<void> loadPokerGolf(int foursomeId) async {
    try {
      _pokerGolfSummary = await _client.getPokerGolf(foursomeId);
    } on NetworkException {
      // keep what we had
    } catch (e) {
      debugPrint('loadPokerGolf error: $e');
    } finally {
      notifyListeners();
    }
  }

  void setPokerGolfSummary(PokerGolfSummary s) {
    _pokerGolfSummary = s;
    notifyListeners();
  }

  /// Load the Spots summary for the active foursome. Non-fatal on network
  /// errors so the entry screen keeps working offline.
  Future<void> loadSpots(int foursomeId) async {
    try {
      _spotsSummary = await _client.getSpotsSummary(foursomeId);
    } on NetworkException {
      // Offline — keep the previous summary around if we had one.
    } catch (e) {
      debugPrint('loadSpots error: $e');
    } finally {
      notifyListeners();
    }
  }

  /// Replace the cached Spots summary directly (e.g. after a tally POST returns
  /// a fresh one) so the capture strip repaints without a round-trip.
  void setSpotsSummary(SpotsSummary summary) {
    _spotsSummary = summary;
    notifyListeners();
  }

  /// Replace the Skins summary after a junk tick or a greenie pick, which
  /// both return the recomputed one. Same reason `setSpotsSummary` exists:
  /// the POST already did the work, so re-fetching would be a second answer.
  void setSkinsSummary(SkinsSummary s) {
    _skinsSummary = s;
    notifyListeners();
  }

  /// Load the Honors summary for the active foursome. Non-fatal on network
  /// errors so the entry screen keeps working offline.
  Future<void> loadHonors(int foursomeId) async {
    try {
      _honorsSummary = await _client.getHonorsSummary(foursomeId);
    } on NetworkException {
      // Offline — keep the previous summary around if we had one.
    } catch (e) {
      debugPrint('loadHonors error: $e');
    } finally {
      notifyListeners();
    }
  }

  /// Authoritative per-hole + total Stableford points (config-aware) for the
  /// round, matching the leaderboard/watch page. Round-scoped.
  Map<String, dynamic>? _stablefordResult;
  Map<String, dynamic>? get stablefordResult => _stablefordResult;

  Future<void> loadStableford(int roundId) async {
    try {
      _stablefordResult = await _client.getStablefordResult(roundId);
    } on NetworkException {
      // Offline — keep the previous result around.
    } catch (e) {
      debugPrint('loadStableford error: $e');
    } finally {
      notifyListeners();
    }
  }

  /// Load the Wolf summary for the active foursome.
  /// Same failure semantics as [loadSkins] — non-fatal on network errors so
  /// the entry screen keeps working offline.
  Future<void> loadWolf(int foursomeId) async {
    _loadingWolf = true;
    notifyListeners();
    try {
      _wolfSummary = await _client.getWolfSummary(foursomeId);
    } on NetworkException {
      // Offline — keep the previous summary around if we had one.
    } catch (e) {
      debugPrint('loadWolf error: $e');
    } finally {
      _loadingWolf = false;
      notifyListeners();
    }
  }

  /// Replace the cached Wolf summary directly (e.g. after a setup/decision
  /// POST returns a fresh one) so the screen repaints without a round-trip.
  void setWolfSummary(WolfSummary summary) {
    // A new rotation changes who is Wolf on every hole not yet played, so
    // every held hole card (whose Wolf, whose pick, the sides) is stale.
    if (!_sameOrder(_wolfSummary?.wolfOrder, summary.wolfOrder)) {
      _wolfHoles.clear();
    }
    _wolfSummary = summary;
    notifyListeners();
  }

  static bool _sameOrder(List<int>? a, List<int> b) {
    if (a == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Apply the card the decision POST returned.
  ///
  /// **Every other hole's card is dropped**, the same staleness rule the save
  /// follows: setting a call settles that hole, which moves the standing on
  /// every card we hold rather than only on this one.
  void setWolfHole(WolfHoleCard card) {
    _wolfHoles
      ..clear()
      ..[card.hole] = card;
    notifyListeners();
  }

  /// Fetch one hole's Singles Match card. Silent on failure, like Rabbit's:
  /// a card that cannot be fetched must not stop a group entering scores.
  Future<void> loadSinglesHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getSinglesHoleCard(foursomeId, hole);
      if (card != null) {
        _singlesHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadSinglesHole error: $e');
    }
  }

  /// Fetch one hole's Mini Singles card. Silent on failure, like Rabbit's.
  Future<void> loadMiniSinglesHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getMiniSinglesHoleCard(foursomeId, hole);
      if (card != null) {
        _miniSinglesHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadMiniSinglesHole error: $e');
    }
  }

  /// Fetch one hole's solo card. Silent on failure.
  Future<void> loadSoloHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getSoloHoleCard(foursomeId, hole);
      if (card != null) {
        _soloHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadSoloHole error: $e');
    }
  }

  /// Fetch one hole's three-man Mini Singles card. Silent on failure.
  Future<void> loadMiniSinglesThreeHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getMiniSinglesThreeCard(foursomeId, hole);
      if (card != null) {
        _miniSinglesThreeHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadMiniSinglesThreeHole error: $e');
    }
  }

  /// Fetch one hole's Triple Cup card. Silent on failure, like Rabbit's: a
  /// card that cannot be fetched must not stop a group entering scores.
  Future<void> loadTripleCupHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getTripleCupHoleCard(foursomeId, hole);
      if (card != null) {
        _tripleCupHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadTripleCupHole error: $e');
    }
  }

  /// Record whose drive a side took on [hole]. The server answers with the
  /// hole's card, so the tracker line is the server's. Returns an error text
  /// on failure, null on success.
  Future<String?> setFourballDrive(int foursomeId, int team, int hole,
      int? playerId) async {
    try {
      final card = await _client.postFourballDrive(
          foursomeId, team: team, hole: hole, playerId: playerId);
      if (card != null) {
        _fourballHoles[hole] = card;
        notifyListeners();
      }
      return null;
    } catch (e) {
      debugPrint('setFourballDrive error: $e');
      return friendlyError(e);
    }
  }

  /// Fetch one hole's Fourball card. Silent on failure, like Rabbit's: a
  /// card that cannot be fetched must not stop a group entering scores.
  Future<void> loadFourballHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getFourballHoleCard(foursomeId, hole);
      if (card != null) {
        _fourballHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadFourballHole error: $e');
    }
  }

  /// Fetch one hole's Skins card. Silent on failure, like Rabbit's: a
  /// card that cannot be fetched must not stop a group entering scores.
  Future<void> loadSkinsHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getSkinsHoleCard(foursomeId, hole);
      if (card != null) {
        _skinsHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadSkinsHole error: $e');
    }
  }

  /// Fetch one hole's Six Point Scotch card. Silent on failure, like the
  /// others: a card that cannot be fetched must not stop a group scoring.
  Future<void> loadScotchHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getScotchHoleCard(foursomeId, hole);
      if (card != null) {
        _storeScotch(hole, card);
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadScotchHole error: $e');
    }
  }

  Future<void> loadWolfHammerHandicap(int foursomeId) async {
    try {
      final r = await _client.getWolfHammerSetup(foursomeId);
      final mode = r['handicap_mode'] as String?;
      if (mode == null || r['configured'] != true) return;
      _wolfHammerHandicap = (mode, (r['net_percent'] as num?)?.toInt() ?? 100);
      notifyListeners();
    } on NetworkException {
      // Offline — the dots fall back to the round's setting.
    } catch (e) {
      debugPrint('loadWolfHammerHandicap error: $e');
    }
  }

  Future<void> loadScotchHandicap(int foursomeId) async {
    try {
      final r = await _client.getScotchSummary(foursomeId);
      final mode = r['handicap_mode'] as String?;
      if (mode == null) return;
      _scotchHandicap = (mode, (r['net_percent'] as num?)?.toInt() ?? 100);
      notifyListeners();
    } on NetworkException {
      // Offline — the dots fall back to the round's setting.
    } catch (e) {
      debugPrint('loadScotchHandicap error: $e');
    }
  }

  void _storeScotch(int hole, ScotchHoleCard card) {
    _scotchHoles[hole] = card;
    if (card.sides.isNotEmpty) _scotchSides = card.sides;
  }

  /// Answer closest to the pin (a golfer, or Nobody), or take the answer back
  /// with [clear]. The server hands back the card for the hole, so the tray
  /// settles without a second request. Returns an error message, or null.
  Future<String?> pickScotchClosest(int foursomeId, int hole,
      {int? playerId, bool nobody = false, bool clear = false}) async {
    try {
      final r = clear
          ? await _client.clearScotchClosest(foursomeId, hole)
          : await _client.postScotchClosest(foursomeId, hole,
              playerId: playerId, nobody: nobody);
      _takeScotchAnswer(hole, r);
      return null;
    } on NetworkException {
      return 'No connection — try again.';
    } catch (e) {
      debugPrint('pickScotchClosest error: $e');
      return friendlyError(e);
    }
  }

  /// Press by hand (or take it back with [takeBack]). Returns an error
  /// message, or null.
  Future<String?> scotchPress(int foursomeId, int hole, int side,
      {bool takeBack = false}) async {
    try {
      final r = await _client.scotchPress(foursomeId, hole, side,
          takeBack: takeBack);
      _takeScotchAnswer(hole, r);
      return null;
    } on NetworkException {
      return 'No connection — try again.';
    } catch (e) {
      debugPrint('scotchPress error: $e');
      return friendlyError(e);
    }
  }

  /// Set a hole's twist (0 none, 1 twist, 2 re-twist). Error message or null.
  Future<String?> scotchTwist(int foursomeId, int hole, int level) async {
    try {
      final r = await _client.scotchTwist(foursomeId, hole, level);
      _takeScotchAnswer(hole, r);
      return null;
    } on NetworkException {
      return 'No connection — try again.';
    } catch (e) {
      debugPrint('scotchTwist error: $e');
      return friendlyError(e);
    }
  }

  void _takeScotchAnswer(int hole, Map<String, dynamic> r) {
    final c = r['six_point_scotch_hole'];
    if (c is Map<String, dynamic> && c.isNotEmpty) {
      // A closest answer or a press can change what every LATER card says
      // (the match, an auto press), so the others are dropped.
      _scotchHoles.clear();
      _storeScotch(hole, ScotchHoleCard.fromJson(c));
    }
    notifyListeners();
  }

  /// Fetch one hole's Wolf Hammer card. Silent on failure, like the others.
  Future<void> loadWolfHammerHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getWolfHammerHoleCard(foursomeId, hole);
      if (card != null) {
        _whHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadWolfHammerHole error: $e');
    }
  }

  /// Take the card a Wolf Hammer write hands back. The call, the hammer and
  /// the junk can each change what every LATER hole says (a late Wolf is the
  /// golfer furthest down), so the other cards are dropped.
  void _takeWolfHammerAnswer(int hole, Map<String, dynamic> r) {
    final c = r['wolf_hammer_hole'];
    if (c is Map<String, dynamic> && c.isNotEmpty) {
      _whHoles.clear();
      _whHoles[hole] = WolfHammerCard.fromJson(c);
    }
    notifyListeners();
  }

  /// One write against the game; returns an error message, or null.
  Future<String?> _wolfHammerWrite(
      int hole, Future<Map<String, dynamic>> Function() call) async {
    try {
      _takeWolfHammerAnswer(hole, await call());
      return null;
    } on NetworkException {
      return 'No connection — try again.';
    } catch (e) {
      debugPrint('wolfHammer write error: $e');
      return friendlyError(e);
    }
  }

  Future<String?> wolfHammerCall(int foursomeId, int hole, String call,
          {int? partnerId}) =>
      _wolfHammerWrite(hole, () => _client.postWolfHammerCall(
          foursomeId, hole, call, partnerId: partnerId));

  Future<String?> wolfHammerDot(int foursomeId, int hole, int mult) =>
      _wolfHammerWrite(
          hole, () => _client.postWolfHammerDot(foursomeId, hole, mult));

  Future<String?> wolfHammerThrow(int foursomeId, int hole, String answer,
          {int? firstThrower}) =>
      _wolfHammerWrite(hole, () => _client.postWolfHammerHammer(
          foursomeId, hole, answer, firstThrower: firstThrower));

  Future<String?> wolfHammerUndo(int foursomeId, int hole) =>
      _wolfHammerWrite(
          hole, () => _client.undoWolfHammerHammer(foursomeId, hole));

  Future<String?> wolfHammerJunk(
          int foursomeId, int hole, int playerId, List<String> kinds) =>
      _wolfHammerWrite(hole, () =>
          _client.postWolfHammerJunk(foursomeId, hole, playerId, kinds));

  /// Fetch one hole's skins-POOL card. Silent on failure, like Skins'.
  Future<void> loadPoolHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getMultiSkinsHoleCard(foursomeId, hole);
      if (card != null) {
        _poolHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadPoolHole error: $e');
    }
  }

  /// Fetch one hole's Nassau card. Silent on failure, like Rabbit's: a
  /// card that cannot be fetched must not stop a group entering scores.
  Future<void> loadNassauHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getNassauHoleCard(foursomeId, hole);
      if (card != null) {
        _nassauHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadNassauHole error: $e');
    }
  }

  /// Fetch one hole's Las Vegas card. Silent on failure, like Rabbit's: a
  /// card that cannot be fetched must not stop a group entering scores.
  Future<void> loadVegasHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getVegasHoleCard(foursomeId, hole);
      if (card != null) {
        _vegasHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadVegasHole error: $e');
    }
  }

  /// Apply the card a press POST returned. Every other hole's card is
  /// dropped, the staleness rule the save follows: a press changes what is
  /// riding on every later hole of the match.
  void setSequoyaHole(SequoyaHoleCard card) {
    _sequoyaHoles
      ..clear()
      ..[card.hole] = card;
    notifyListeners();
  }

  /// Fetch one hole's Sequoya 3s card. Silent on failure, like Rabbit's: a
  /// card that cannot be fetched must not stop a group entering scores.
  Future<void> loadSequoyaHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getSequoyaHoleCard(foursomeId, hole);
      if (card != null) {
        _sequoyaHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadSequoyaHole error: $e');
    }
  }

  /// Fetch one hole's Wolf card. Silent on failure, like Rabbit's: a card
  /// that cannot be fetched must not stop a group entering scores.
  Future<void> loadWolfHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getWolfHoleCard(foursomeId, hole);
      if (card != null) {
        _wolfHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadWolfHole error: $e');
    }
  }

  /// Load the Rabbit summary for the active foursome.  Non-fatal on network
  /// errors so the entry screen keeps working offline.
  Future<void> loadRabbit(int foursomeId) async {
    _loadingRabbit = true;
    notifyListeners();
    try {
      _rabbitSummary = await _client.getRabbitSummary(foursomeId);
    } on NetworkException {
      // Offline — keep the previous summary around if we had one.
    } catch (e) {
      debugPrint('loadRabbit error: $e');
    } finally {
      _loadingRabbit = false;
      notifyListeners();
    }
  }

  /// Replace the cached Rabbit summary directly (e.g. after a setup POST
  /// returns a fresh one) so the screen repaints without a round-trip.
  void setRabbitSummary(RabbitSummary summary) {
    _rabbitSummary = summary;
    notifyListeners();
  }

  /// Load the Survivor summary for the active foursome.  Non-fatal on network
  /// errors so the entry screen keeps working offline.
  Future<void> loadSurvivor(int foursomeId) async {
    _loadingSurvivor = true;
    notifyListeners();
    try {
      _survivorSummary = await _client.getSurvivorSummary(foursomeId);
    } on NetworkException {
      // Offline — keep the previous summary around if we had one.
    } catch (e) {
      debugPrint('loadSurvivor error: $e');
    } finally {
      _loadingSurvivor = false;
      notifyListeners();
    }
  }

  // ── Hot Spot ────────────────────────────────────────────────────────────
  // Round-level, not per-foursome: the board ranks every group against the
  // field, and each group's card rides in the same payload.

  Map<String, dynamic>? _hotSpot;
  Map<String, dynamic>? get hotSpotSummary => _hotSpot;

  /// This group's block of the summary, or null when it is not in it.
  Map<String, dynamic>? hotSpotGroup(int foursomeId) {
    final groups = _hotSpot?['groups'] as List?;
    if (groups == null) return null;
    for (final g in groups) {
      if ((g as Map)['foursome_id'] == foursomeId) {
        return Map<String, dynamic>.from(g);
      }
    }
    return null;
  }

  /// The plan for one hole of one group: `{anchor_id, anchor_short, count}`.
  /// Keyed by hole NUMBER, which is what the entry screen has in hand — the
  /// server already resolved the play-order rotation behind it.
  Map<String, dynamic>? hotSpotHole(int foursomeId, int hole) {
    final holes = hotSpotGroup(foursomeId)?['holes'] as List?;
    if (holes == null) return null;
    for (final h in holes) {
      if ((h as Map)['hole'] == hole) return Map<String, dynamic>.from(h);
    }
    return null;
  }

  /// Non-fatal on network errors, so the entry screen keeps working offline.
  Future<void> loadHotSpot(int roundId) async {
    try {
      _hotSpot = await _client.getHotSpotResult(roundId);
      notifyListeners();
    } on NetworkException {
      // Offline — keep whatever we had.
    } catch (e) {
      debugPrint('loadHotSpot error: $e');
    }
  }

  // ── Solo ────────────────────────────────────────────────────────────────
  // Round-level, like Hot Spot: a solo round has one golfer and one group, so
  // there is nothing to key by foursome. Held as the raw map — the three
  // variants are one payload with one of three readings on it, and a model
  // class per reading would be three classes for one engine.

  Map<String, dynamic>? _solo;
  Map<String, dynamic>? get soloSummary => _solo;

  /// The row for one hole of the solo card, keyed by hole NUMBER.
  Map<String, dynamic>? soloHole(int hole) {
    for (final h in (_solo?['holes'] as List? ?? const [])) {
      if ((h as Map)['hole'] == hole) return Map<String, dynamic>.from(h);
    }
    return null;
  }

  /// Non-fatal on network errors, so the entry screen keeps working offline.
  Future<void> loadSolo(int roundId) async {
    try {
      _solo = await _client.getSoloResult(roundId);
      notifyListeners();
    } on NetworkException {
      // Offline — keep whatever we had.
    } catch (e) {
      debugPrint('loadSolo error: $e');
    }
  }

  /// Replace the cached Survivor summary directly (e.g. after a setup POST
  /// returns a fresh one) so the screen repaints without a round-trip.
  void setSurvivorSummary(SurvivorSummary summary) {
    _survivorSummary = summary;
    notifyListeners();
  }

  Future<void> loadBanker(int foursomeId) async {
    _loadingBanker = true;
    notifyListeners();
    try {
      _bankerSummary = await _client.getBanker(foursomeId);
    } on NetworkException {
      // Offline — keep the previous summary around if we had one.
    } catch (e) {
      debugPrint('loadBanker error: $e');
    } finally {
      _loadingBanker = false;
      notifyListeners();
    }
  }

  /// Replace the cached Banker summary directly. Every declaration on the hole
  /// POSTs and returns a fresh summary, and a double has to show on the banner
  /// the instant it is tapped — a control that lags at a ball in flight is a
  /// control nobody trusts.
  void setBankerSummary(BankerSummary summary) {
    _bankerSummary = summary;
    notifyListeners();
  }

  Future<void> loadSequoyaThrees(int foursomeId) async {
    _loadingSequoyaThrees = true;
    notifyListeners();
    try {
      _sequoyaThreesSummary = await _client.getSequoyaThrees(foursomeId);
    } on NetworkException {
      // Offline — keep the previous summary around if we had one.
    } catch (e) {
      debugPrint('loadSequoyaThrees error: $e');
    } finally {
      _loadingSequoyaThrees = false;
      notifyListeners();
    }
  }

  /// Replace the cached Sequoya 3s summary directly — a setup or press POST
  /// returns a fresh one, and a press has to show on the banner immediately.
  void setSequoyaThreesSummary(SequoyaThreesSummary summary) {
    _sequoyaThreesSummary = summary;
    notifyListeners();
  }

  /// Load the Triple Cup summary for the active foursome.  Non-fatal
  /// on network or 404 errors so the entry screen keeps working
  /// offline / before the game has been set up.
  Future<void> loadTripleCup(int foursomeId) async {
    _loadingTripleCup = true;
    notifyListeners();
    try {
      _tripleCupSummary = await _client.getTripleCupSummary(foursomeId);
    } on NetworkException {
      // Offline — keep last known summary.
    } catch (e) {
      // 404 (no game set up yet) is normal during setup; log others.
      debugPrint('loadTripleCup error: $e');
      _tripleCupSummary = null;
    } finally {
      _loadingTripleCup = false;
      notifyListeners();
    }
  }

  /// Set (or clear) the foursomes alt-shot first-tee-off player on
  /// each side.  Pass null to clear that team's pick.  Returns true
  /// on success and refreshes [tripleCupSummary].  Surfaces server
  /// errors via [error].
  Future<bool> setTripleCupFoursomesTeeOff(
    int foursomeId, {
    int? team1FirstTee,
    int? team2FirstTee,
  }) async {
    _submitting = true;
    _clearError();
    notifyListeners();
    try {
      _tripleCupSummary = await _client.postTripleCupFoursomesTeeOff(
        foursomeId,
        team1FirstTee: team1FirstTee,
        team2FirstTee: team2FirstTee,
      );
      return true;
    } on NetworkException {
      _error = 'No connection — cannot save tee-off while offline.';
      return false;
    } catch (e) {
      _error = friendlyError(e);
      return false;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  /// Create (or replace) the Triple Cup game for a foursome.  Returns
  /// true on success and stashes the resulting summary; on failure
  /// [error] is set and false returned.
  Future<bool> setupTripleCup(
    int foursomeId, {
    required List<int> team1Ids,
    required List<int> team2Ids,
    String handicapMode             = 'net',
    int    netPercent               = 100,
    int? fourballPercent,
    int? singlesPercent,
    int    altShotLowPct            = 50,
    int    altShotHighPct           = 50,
    bool   foursomesFirst           = false,
    int?   foursomesTeam1FirstTee,
    int?   foursomesTeam2FirstTee,
  }) async {
    _submitting = true;
    _clearError();
    notifyListeners();
    try {
      _tripleCupSummary = await _client.postTripleCupSetup(
        foursomeId,
        team1Ids:                  team1Ids,
        team2Ids:                  team2Ids,
        handicapMode:              handicapMode,
        netPercent:                netPercent,
      fourballPercent: fourballPercent,
      singlesPercent: singlesPercent,
        altShotLowPct:             altShotLowPct,
        altShotHighPct:            altShotHighPct,
        foursomesFirst:            foursomesFirst,
        foursomesTeam1FirstTee:    foursomesTeam1FirstTee,
        foursomesTeam2FirstTee:    foursomesTeam2FirstTee,
      );
      return true;
    } on NetworkException {
      _error = 'No connection — cannot save Triple Cup setup while offline.';
      return false;
    } catch (e) {
      _error = friendlyError(e);
      return false;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  /// Load the round-level Multi-Foursome Skins summary.
  /// Non-fatal on network errors.
  Future<void> loadMultiSkins(int roundId) async {
    _loadingMultiSkins = true;
    notifyListeners();
    try {
      _multiSkinsSummary = await _client.getMultiSkinsSummary(roundId);
    } on NetworkException {
      // Offline — keep the previous summary around if we had one.
    } catch (e) {
      debugPrint('loadMultiSkins error: $e');
    } finally {
      _loadingMultiSkins = false;
      notifyListeners();
    }
  }

  // ── Nassau ─────────────────────────────────────────────────────────────────

  /// Load a Nassau-family summary for the active foursome.
  ///
  /// [gameType] picks which match ('nassau' / 'match_18' / 'nassau_nine');
  /// null → the server's primary match, which also updates `nassauSummary`.
  /// Every load is cached by the returned summary's game_type.
  /// Non-fatal on network errors — keeps the last known state.
  Future<void> loadNassau(int foursomeId, {String? gameType}) async {
    _loadingNassau = true;
    notifyListeners();
    try {
      // A bare load resolves to the ROUND's primary Nassau-family match, so a
      // match_18 primary isn't shadowed by the server's fixed resolve order
      // (which prefers a team Nassau side game).
      final resolved = gameType ?? _primaryNassauType();
      final s = await _client.getNassauSummary(foursomeId, gameType: resolved);
      _nassauByType[s.gameType] = s;
      if (gameType == null) _nassauSummary = s;
    } on NetworkException {
      // Offline — keep the previous summary around.
    } catch (e, st) {
      debugPrint('loadNassau($foursomeId) ERROR: $e\n$st');
    } finally {
      _loadingNassau = false;
      notifyListeners();
    }
  }

  // ── Triple Nassau ──────────────────────────────────────────────────────────

  Future<void> loadTripleNassau(int foursomeId) async {
    _loadingTripleNassau = true;
    notifyListeners();
    try {
      _tripleNassauSummary = await _client.getTripleNassauSummary(foursomeId);
    } on NetworkException {
      // Offline — keep the previous summary around.
    } on ApiException catch (e) {
      // 404 = this foursome has no Triple Nassau (the round lists it but this
      // group never set it up). That is an answer, not a fault: no summary,
      // and nothing worth logging on every visit.
      if (e.statusCode == 404) {
        _tripleNassauSummary = null;
      } else {
        debugPrint('loadTripleNassau($foursomeId) ERROR: $e');
      }
    } catch (e, st) {
      debugPrint('loadTripleNassau($foursomeId) ERROR: $e\n$st');
    } finally {
      _loadingTripleNassau = false;
      notifyListeners();
    }
  }

  void setTripleNassauSummary(TripleNassauSummary s) {
    _tripleNassauSummary = s;
    notifyListeners();
  }

  /// Fetch one hole's Triple Nassau card. Silent on failure: a card that
  /// cannot be fetched must not stop a group entering scores.
  Future<void> loadTripleNassauHole(int foursomeId, int hole) async {
    try {
      final card = await _client.getTripleNassauHoleCard(foursomeId, hole);
      if (card != null) {
        _tripleNassauHoles[hole] = card;
        notifyListeners();
      }
    } on NetworkException {
      // Offline — keep whatever is on screen.
    } catch (e) {
      debugPrint('loadTripleNassauHole error: $e');
    }
  }

  /// A press came back with its card: every other hole's is stale.
  void setTripleNassauHole(TripleNassauHoleCard card) {
    _tripleNassauHoles
      ..clear()
      ..[card.hole] = card;
    notifyListeners();
  }

  // ── Annandale Friday ───────────────────────────────────────────────────────

  late final ResultHold _annandaleResults = ResultHold(
      wait: const Duration(seconds: 5), onChanged: notifyListeners);
  int _afSummaryGeneration = 0;

  /// The tray is owed this hole's result, and there is a connection to answer
  /// on. The screen holds the next-hole button on it.
  bool annandaleResultPending(int hole) =>
      _annandaleResults.pending(hole) && _sync.isOnline;

  /// The same two questions for any tray game. `annandaleResultPending` and
  /// `annandaleHoleUnsynced` are kept as the names the Annandale tray calls.
  bool trayResultPending(int hole) => annandaleResultPending(hole);
  bool trayHoleUnsynced(int hole) => annandaleHoleUnsynced(hole);

  /// Saved on the phone and not yet on the server, so what the summary holds
  /// for this hole predates it. An answered hole is excluded because the queue
  /// clears a moment after the answer lands.
  bool annandaleHoleUnsynced(int hole) =>
      (_localPendingByHole[hole]?.isNotEmpty ?? false) &&
      !_annandaleResults.answered(hole);

  void _onScorePosted(
      int foursomeId, int holeNumber, Map<String, dynamic> response) {
    if (foursomeId != _activeFoursomeId) return;

    // Sixes' card comes back WITH the save, so the tray does not cost a
    // second request. Read before the Annandale gate below, which returns
    // early for every round that is not playing Annandale Friday.
    final six = response['sixes_hole'];
    if (six is Map<String, dynamic>) {
      // **Every OTHER hole's card is stale now.** A posted hole moves the
      // standing, and with an early close-out it moves the match RANGES, so
      // a card held for a later hole can be describing the wrong match
      // entirely. Reported on Rabbit (30 Oct 2026): the banner said one
      // golfer had it and the header chip beside it said Loose, because that
      // hole's card had been fetched before the hole before it was scored.
      _sixesHoles.clear();
      _sixesHoles[holeNumber] = SixesHoleCard.fromJson(six);
      // The card IS the answer, so the hold ends here rather than running
      // its full wait — which is what made the result look slow.
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    final tn = response['triple_nassau_hole'];
    if (tn is Map<String, dynamic>) {
      _tripleNassauHoles.clear();    // same staleness — see `sixes_hole`
      _tripleNassauHoles[holeNumber] = TripleNassauHoleCard.fromJson(tn);
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    final rab = response['rabbit_hole'];
    if (rab is Map<String, dynamic>) {
      _rabbitHoles.clear();          // same staleness — see `sixes_hole`
      _rabbitHoles[holeNumber] = RabbitHoleCard.fromJson(rab);
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    final singles = response['singles_hole'];
    if (singles is Map<String, dynamic>) {
      // Same staleness as the others, and the same reason as Fourball's:
      // editing a hole can undo a close-out, which changes whether the
      // LATER holes count at all.
      _singlesHoles.clear();
      _singlesHoles[holeNumber] = FourballHoleCard.fromJson(singles);
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    final msHole = response['mini_singles_hole'];
    if (msHole is Map<String, dynamic>) {
      // Same staleness as the others, and sharper: editing a back-nine hole
      // can change who won a semi that played on, and with it the finals
      // and 3rd-place pairings on every card we hold.
      _miniSinglesHoles.clear();
      _miniSinglesHoles[holeNumber] = MiniSinglesHoleCard.fromJson(msHole);
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    final solo = response['solo_hole'];
    if (solo is Map<String, dynamic>) {
      // A posted hole moves every running figure, so other cards are stale.
      _soloHoles.clear();
      _soloHoles[holeNumber] = SoloHoleCard.fromJson(solo);
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    final m3 = response['three_person_hole'];
    if (m3 is Map<String, dynamic>) {
      // A posted hole can move the finalists and read the finals back, so
      // every other card held is stale.
      _miniSinglesThreeHoles.clear();
      _miniSinglesThreeHoles[holeNumber] = MiniSinglesThreeCard.fromJson(m3);
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    final tcHole = response['triple_cup_hole'];
    if (tcHole is Map<String, dynamic>) {
      // Same staleness as the others: a posted hole moves the match and the
      // cup on every card we hold, and editing one can undo a close-out.
      _tripleCupHoles.clear();
      _tripleCupHoles[holeNumber] = TripleCupHoleCard.fromJson(tcHole);
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    final fourball = response['fourball_hole'];
    if (fourball is Map<String, dynamic>) {
      // Same staleness as the others, and sharper here: a posted hole moves
      // the match on every card we hold, and editing one can undo a
      // close-out, which changes whether the LATER holes count at all.
      _fourballHoles.clear();
      _fourballHoles[holeNumber] = FourballHoleCard.fromJson(fourball);
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    final scotch = response['six_point_scotch_hole'];
    if (scotch is Map<String, dynamic>) {
      // A posted score moves the match and any auto press on every card.
      _scotchHoles.clear();
      _storeScotch(holeNumber, ScotchHoleCard.fromJson(scotch));
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    final wh = response['wolf_hammer_hole'];
    if (wh is Map<String, dynamic>) {
      // A posted score moves the late Wolf and every later hole.
      _whHoles.clear();
      _whHoles[holeNumber] = WolfHammerCard.fromJson(wh);
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    final sk = response['skins_hole'];
    if (sk is Map<String, dynamic>) {
      // Same staleness as the others, and sharper: a posted hole decides
      // what CARRIES, so every later card's riding count moves with it.
      _skinsHoles.clear();
      _skinsHoles[holeNumber] = SkinsHoleCard.fromJson(sk);
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    final pool = response['multi_skins_hole'];
    if (pool is Map<String, dynamic>) {
      // Every other hole's card is stale the moment a score lands: the
      // ledger on each of them is the pool's standing as of that fetch.
      _poolHoles.clear();
      _poolHoles[holeNumber] = SkinsHoleCard.fromJson(pool);
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    } else if (_poolHoles.isNotEmpty) {
      // **A save that brought no pool card still made every one we hold
      // stale.** The server sends the card only where it can tell the pool
      // owns the entry screen; where it cannot, dropping them is what makes
      // the screen ask again rather than draw the hole as it stood before
      // the score went in.
      _poolHoles.clear();
      notifyListeners();
    }

    final nas = response['nassau_hole'];
    if (nas is Map<String, dynamic>) {
      // Same staleness as the others, and sharper: a posted hole moves every
      // bet in the nine AND can close one out, so a card held for another
      // hole can be describing a bet that is over.
      _nassauHoles.clear();
      _nassauHoles[holeNumber] = NassauHoleCard.fromJson(nas);
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    final vegas = response['vegas_hole'];
    if (vegas is Map<String, dynamic>) {
      // Same staleness as the others: a posted hole moves the margin on
      // every card we hold, so the rest are dropped rather than redrawn with
      // a total that is one hole behind.
      _vegasHoles.clear();
      _vegasHoles[holeNumber] = VegasHoleCard.fromJson(vegas);
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    final wolf = response['wolf_hole'];
    if (wolf is Map<String, dynamic>) {
      // Same staleness as the others: a posted hole moves the standing on
      // every card we hold, so the rest are dropped rather than redrawn with
      // a total that is one hole behind.
      _wolfHoles.clear();
      _wolfHoles[holeNumber] = WolfHoleCard.fromJson(wolf);
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    final seq = response['sequoya_hole'];
    if (seq is Map<String, dynamic>) {
      // Same staleness as the others: a posted hole moves every bet in its
      // match and every golfer's money on each later card we hold.
      _sequoyaHoles.clear();
      _sequoyaHoles[holeNumber] = SequoyaHoleCard.fromJson(seq);
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    final pts = response['points_531_hole'];
    if (pts is Map<String, dynamic>) {
      // Same staleness as the others: a posted hole moves the standing on
      // every card we hold, so the rest are dropped rather than redrawn with
      // a total that is one hole behind.
      _pointsHoles.clear();
      _pointsHoles[holeNumber] = PointsHoleCard.fromJson(pts);
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    final swt = response['swat_hole'];
    if (swt is Map<String, dynamic>) {
      // Other teams' scores move this team's hole result and money, so every
      // held card is stale once one posts.
      _swatHoles.clear();
      _swatHoles[holeNumber] = swt;
      notifyListeners();
    }

    final stb = response['stableford_hole'];
    if (stb is Map<String, dynamic>) {
      // Same staleness as Stroke Play's: a posted hole moves the places of
      // golfers in other groups too.
      _stablefordHoles.clear();
      _stablefordHoles[holeNumber] = StrokePlayHoleCard.fromJson(stb);
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    // Tilt's card is Stableford's shape and takes its slot.
    final tilt = response['tilt_hole'];
    if (tilt is Map<String, dynamic>) {
      _stablefordHoles.clear();
      _stablefordHoles[holeNumber] = StrokePlayHoleCard.fromJson(tilt);
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    final sp = response['stroke_play_hole'];
    if (sp is Map<String, dynamic>) {
      // Same staleness as the others, and sharper here: a posted hole moves
      // the PLACES of golfers in other groups too, so every held card is
      // describing a board that has changed.
      _strokePlayHoles.clear();
      _strokePlayHoles[holeNumber] = StrokePlayHoleCard.fromJson(sp);
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    final sur = response['survivor_hole'];
    if (sur is Map<String, dynamic>) {
      // Same staleness as Rabbit's: a posted hole moves the STANDING, so a
      // card held for a later hole can be describing a Survivor that no
      // longer exists — who is alive, who is the Zombie, even which Survivor
      // it belongs to.
      _survivorHoles.clear();
      _survivorHoles[holeNumber] = SurvivorHoleCard.fromJson(sur);
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }

    if (!_annandaleResults.pending(holeNumber)) return;
    final af = response['annandale_friday'];
    final skins = response['skins'];
    if (af is Map<String, dynamic>) {
      _afSummaryGeneration++;
      _annandaleFridaySummary = AnnandaleFridaySummary.fromJson(af);
      if (skins is Map<String, dynamic>) {
        _skinsSummary = SkinsSummary.fromJson(skins);
      }
      _annandaleResults.answer(holeNumber);
      notifyListeners();
      return;
    }
    // A server that does not return it yet: fetch, and hold until that lands.
    unawaited(loadAnnandaleFriday(foursomeId).whenComplete(() {
      _annandaleResults.answer(holeNumber);
      notifyListeners();
    }));
  }

  Future<void> loadAnnandaleFriday(int foursomeId) async {
    // A fetch begun before a save can finish after it. Its figures predate the
    // hole, so it must not replace the result the save returned.
    final generation = _afSummaryGeneration;
    try {
      final fresh = await _client.getAnnandaleFridaySummary(foursomeId);
      if (generation != _afSummaryGeneration) return;
      _annandaleFridaySummary = fresh;
      notifyListeners();
    } on NetworkException {
      // Offline — keep the previous summary around.
    } catch (e, st) {
      debugPrint('loadAnnandaleFriday($foursomeId) ERROR: $e\n$st');
    }
  }

  void setAnnandaleFridaySummary(AnnandaleFridaySummary s) {
    _annandaleFridaySummary = s;
    notifyListeners();
  }

  // ── Quota Nassau ───────────────────────────────────────────────────────────

  Future<void> loadQuotaNassau(int foursomeId) async {
    _loadingQuotaNassau = true;
    notifyListeners();
    try {
      _quotaNassauSummary = await _client.getQuotaNassauSummary(foursomeId);
    } on NetworkException {
      // Offline — keep the previous summary around.
    } catch (e) {
      debugPrint('loadQuotaNassau error: $e');
    } finally {
      _loadingQuotaNassau = false;
      notifyListeners();
    }
  }

  // ── Match Play ─────────────────────────────────────────────────────────────

  /// Load the Match Play summary for the active foursome.
  /// Non-fatal on network errors — keeps the last known state.
  Future<void> loadMatchPlay(int foursomeId) async {
    _loadingMatchPlay = true;
    notifyListeners();
    try {
      _matchPlayData = await _client.getMatchPlay(foursomeId);
    } on NetworkException {
      // Offline — keep the previous data around.
    } on ApiException catch (e) {
      if (e.statusCode == 404) {
        // Cup singles foursomes return 404 when the bracket isn't set up yet.
        // Keep _matchPlayData null; the UI handles null gracefully.
      } else {
        debugPrint('loadMatchPlay error: $e');
      }
    } catch (e, st) {
      debugPrint('loadMatchPlay error: $e\n$st');
    } finally {
      _loadingMatchPlay = false;
      notifyListeners();
    }
  }

  // ── Three-Person Match ──────────────────────────────────────────────────────

  /// Load the Three-Person Match summary for the active foursome.
  /// Non-fatal on network errors — keeps the last known state.
  Future<void> loadThreePersonMatch(int foursomeId) async {
    _loadingThreePersonMatch = true;
    notifyListeners();
    try {
      _threePersonMatchSummary = await _client.getThreePersonMatch(foursomeId);
    } on NetworkException {
      // Offline — keep the previous summary around.
    } on ApiException catch (e) {
      // 404 = no TPM bracket yet for this foursome.  Expected for new
      // rounds before setup completes; don't spam the console.
      if (e.statusCode != 404) {
        debugPrint('loadThreePersonMatch error: $e');
      }
      _threePersonMatchSummary = null;
    } catch (e) {
      debugPrint('loadThreePersonMatch error: $e');
    } finally {
      _loadingThreePersonMatch = false;
      notifyListeners();
    }
  }

  /// POST /three-person-match/setup/ — set up or replace the Three-Person Match.
  Future<bool> setupThreePersonMatch(
    int foursomeId, {
    String              handicapMode = 'net',
    int                 netPercent   = 100,
    double              entryFee     = 0.0,
    Map<String, double> payoutConfig = const {},
  }) async {
    try {
      _threePersonMatchSummary = await _client.postThreePersonMatchSetup(
        foursomeId,
        handicapMode: handicapMode,
        netPercent:   netPercent,
        entryFee:     entryFee,
        payoutConfig: payoutConfig,
      );
      notifyListeners();
      return true;
    } catch (e) {
      _error = e is ApiException ? e.message : e.toString();
      notifyListeners();
      return false;
    }
  }

  /// POST /nassau/setup/ — create or replace the Nassau game configuration.
  ///
  /// Returns true on success.  On failure, [error] is set and false returned.
  Future<bool> setupNassau(
    int foursomeId, {
    required List<int> team1Ids,
    required List<int> team2Ids,
    String handicapMode = 'net',
    int    netPercent   = 100,
    String pressMode    = 'none',
    double pressUnit    = 0.0,
    String variant      = 'none',
    bool   playFront    = true,
    bool   playBack     = true,
    bool   playOverall  = true,
    bool   singleMatch  = false,
    double? lossCap,
    String? gameType,
  }) async {
    _submitting = true;
    _clearError();
    notifyListeners();
    try {
      final s = await _client.postNassauSetup(
        foursomeId,
        team1Ids:     team1Ids,
        team2Ids:     team2Ids,
        handicapMode: handicapMode,
        netPercent:   netPercent,
        pressMode:    pressMode,
        pressUnit:    pressUnit,
        variant:      variant,
        playFront:    playFront,
        playBack:     playBack,
        playOverall:  playOverall,
        singleMatch:  singleMatch,
        lossCap:      lossCap,
        gameType:     gameType,
      );
      _nassauByType[s.gameType] = s;
      // Keep the primary-match cache fresh for single-Nassau consumers.
      if (gameType == null || gameType == 'nassau' || gameType == 'nassau_nine') {
        _nassauSummary = s;
      }
      return true;
    } on NetworkException {
      _error = 'No connection — cannot save Nassau setup while offline.';
      return false;
    } catch (e) {
      _error = friendlyError(e);
      return false;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  /// POST /nassau/press/ — losing team calls a manual press at [startHole].
  ///
  /// Returns true on success.  On failure (bad state, network, etc.),
  /// [error] is set and false returned.
  Future<bool> callNassauPress(int foursomeId,
      {required int startHole, String? gameType, String side = 'top'}) async {
    _submitting = true;
    _clearError();
    notifyListeners();
    try {
      final r = await _client.postNassauPress(
        foursomeId,
        startHole: startHole,
        gameType:  gameType,
        side:      side,
      );
      final s = r.summary;
      _nassauByType[s.gameType] = s;
      if (gameType == null || gameType == 'nassau' || gameType == 'nassau_nine') {
        _nassauSummary = s;
      }
      if (r.hole != null) {
        // A press changes every later bet in that nine, so the rest go.
        _nassauHoles
          ..clear()
          ..[r.hole!.hole] = r.hole!;
      }
      return true;
    } on NetworkException {
      _error = 'No connection — cannot call press while offline.';
      return false;
    } catch (e) {
      _error = friendlyError(e);
      return false;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  // ── Leaderboard ────────────────────────────────────────────────────────────

  /// [silent] re-fetches WITHOUT flipping the full-screen loading flag (so the
  /// current standings stay on screen instead of flashing a spinner) and keeps
  /// the last-good leaderboard on a transient error. Used when returning to the
  /// leaderboard screen or on app resume.
  Future<void> loadLeaderboard(int roundId, {bool silent = false}) async {
    if (!silent) {
      _loadingLeaderboard = true;
      _clearError();
      notifyListeners();
    }
    try {
      _leaderboard = await _client.getLeaderboard(roundId);
    } on NetworkException {
      if (!silent) _error = 'No connection — leaderboard unavailable offline.';
    } catch (e) {
      if (!silent) _error = friendlyError(e);
    } finally {
      _loadingLeaderboard = false;
      notifyListeners();
    }
  }

  // ── Complete round ─────────────────────────────────────────────────────────

  Future<Leaderboard?> completeRound(int roundId, {bool force = false}) async {
    _submitting = true;
    _clearError();
    notifyListeners();
    try {
      final lb = await _client.completeRound(roundId, force: force);
      _leaderboard = lb;
      // Signed — swap the board for the one personal state (what you won and
      // who to see) and let iOS dismiss it a few minutes later.
      if (_roundRunsLiveActivityGame(roundId)) {
        unawaited(_liveActivity.end(roundId: roundId));
      }
      if (_round != null) {
        _round = Round(
          id:          _round!.id,
          roundNumber: _round!.roundNumber,
          date:        _round!.date,
          course:      _round!.course,
          // **The SERVER's status, not 'complete'.** A multi-group round
          // stays `in_progress` until every group is in, and writing
          // 'complete' here made the hub swap to Final Results over a round
          // that was still open — which is half of why a fourteen-group
          // scramble read as closed and stayed in the Active tab.
          status:      lb.status,
          activeGames: _round!.activeGames,
          betUnit:     _round!.betUnit,
          foursomes:   _round!.foursomes,
        );
      }
      return lb;
    } on NetworkException {
      _error = 'No connection — cannot complete round while offline.';
      return null;
    } catch (e) {
      _error = friendlyError(e);
      return null;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  // ── Reopen round ───────────────────────────────────────────────────────────

  Future<bool> reopenRound(int roundId) async {
    _submitting = true;
    _clearError();
    notifyListeners();
    try {
      await _client.reopenRound(roundId);
      if (_round != null && _round!.id == roundId) {
        _round = Round(
          id:          _round!.id,
          roundNumber: _round!.roundNumber,
          date:        _round!.date,
          course:      _round!.course,
          status:      'in_progress',
          activeGames: _round!.activeGames,
          betUnit:     _round!.betUnit,
          foursomes:   _round!.foursomes,
        );
      }
      if (_leaderboard != null && _leaderboard!.roundId == roundId) {
        _leaderboard = Leaderboard(
          roundId:               _leaderboard!.roundId,
          roundDate:             _leaderboard!.roundDate,
          course:                _leaderboard!.course,
          status:                'in_progress',
          isCupRound:            _leaderboard!.isCupRound,
          activeGames:           _leaderboard!.activeGames,
          games:                 _leaderboard!.games,
          tournamentId:          _leaderboard!.tournamentId,
          tournamentName:        _leaderboard!.tournamentName,
          tournamentActiveGames: _leaderboard!.tournamentActiveGames,
        );
      }
      return true;
    } on NetworkException {
      _error = 'No connection — cannot reopen round while offline.';
      return false;
    } catch (e) {
      _error = friendlyError(e);
      return false;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  void clearError() {
    _error = null;
    notifyListeners();
  }
}
