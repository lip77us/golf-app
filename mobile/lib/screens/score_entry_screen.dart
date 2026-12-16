/// screens/score_entry_screen.dart
/// --------------------------------
/// Universal score-entry screen that handles all casual-game combinations.
///
/// Replaces the individual game play screens (nassau_screen.dart,
/// skins_screen.dart, sixes_screen.dart, points_531_screen.dart).
///
/// Layout (top → bottom):
///   • Nassau team banner   (Nassau only)
///   • Nassau presses strip (Nassau only)
///   • Scrollable body:
///       – Active hole card (player rows + inline picker + skins junk)
///       – Game status section (Nassau grid, Skins standings, etc.)
///   • Bottom bar:
///       – Nassau F9/B9/ALL status + optional Call Press
///       – Skins per-hole winner strip
///       – Hole ← Prev | Next → navigation / Done button

import '../utils/skip_cursor.dart' show tapSkips;
import '../utils/effective_scores.dart';
import '../utils/handicap_rounding.dart';
import 'dart:async';
import 'dart:math' show Random;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/models.dart';
import '../game_catalog.dart';
import '../utils/match_notation.dart';
import '../utils/nassau_standing.dart';
import '../utils/sixes_standing.dart';
import '../utils/stroke_play_standing.dart';
import '../utils/points_531_standing.dart';
import '../utils/fourball_standing.dart';
import '../utils/scotch_standing.dart';
import '../utils/wolf_hammer_standing.dart';
import '../utils/tilt_standing.dart';
import '../utils/match_play_standing.dart';
import '../utils/skins_standing.dart';
import '../utils/stableford_standing.dart';
import '../utils/vegas_standing.dart';
import '../utils/auto_post.dart';
import '../widgets/generic_entry.dart';
import '../widgets/swat_entry.dart';
import '../utils/generic_tray.dart';
import '../widgets/score_box.dart';
import '../widgets/score_entry_title.dart';
import '../widgets/vegas_entry.dart';
import '../widgets/fourball_entry.dart';
import '../widgets/pair_drive_card.dart';
import '../widgets/nassau_entry.dart';
import '../widgets/skins_entry.dart';
import '../utils/banker_strokes.dart';
import '../widgets/banker_entry.dart';
import '../widgets/banker_entry_strip.dart';
import '../widgets/mini_singles_entry.dart';
import '../widgets/mini_singles_three_entry.dart';
import '../widgets/points_entry.dart';
import '../widgets/solo_entry.dart';
import '../widgets/triple_cup_entry.dart';
import '../widgets/triple_cup_pairings.dart';
import '../widgets/standing_ribbon.dart';
import '../widgets/stroke_play_progress_grid.dart';
import '../widgets/side_game_marks.dart';
import '../utils/play_order.dart';
import '../api/client.dart' show NetworkException;
import '../widgets/annandale_friday.dart';
import '../widgets/sixes_entry.dart';
import '../widgets/stroke_play_entry.dart';
import '../widgets/reveal_on_mount.dart';
import '../widgets/error_view.dart' show friendlyError;
import '../widgets/forty_balls_keypad.dart';
import '../widgets/forty_balls_picker.dart';
import '../widgets/hole_header.dart';
import '../game_colors.dart';
import '../providers/auth_provider.dart';
import '../providers/round_provider.dart';
import '../providers/settings_provider.dart';
import '../theme/halved_brand.dart';
import '../widgets/hot_spot_order_sheet.dart';
import '../widgets/pink_ball_order_sheet.dart';
import '../sync/sync_service.dart';
import '../utils/match_handicap.dart';
import '../utils/nassau_team_style.dart';
import '../utils/sixes_handicap.dart';
import 'sixes_segment_draw_screen.dart';
import '../utils/sixes_draw.dart';
import '../utils/round_complete.dart';
import '../utils/golf_colors.dart';
import '../widgets/score_mark.dart';
import '../widgets/borrowed_fourth.dart';
import '../widgets/halved_mark.dart';
import '../widgets/hole_grid_scorecard.dart';
import '../widgets/junk_capture.dart';
import '../widgets/spots_capture.dart';
import '../widgets/poker_golf.dart';
import '../widgets/icon_help_sheet.dart';
import '../widgets/inline_message.dart';
import '../widgets/inline_score_picker.dart';
import '../widgets/net_score_button.dart';
import '../widgets/round_chat_button.dart';
import '../widgets/team_splitter_4.dart';
import '../widgets/stroke_dots.dart';
import '../widgets/pinned_hole_grid.dart';
import '../widgets/combo_tee_chip.dart';
import '../widgets/solo_board.dart';
import '../widgets/tilt_widgets.dart';
import '../widgets/scotch_entry.dart';
import '../widgets/wolf_hammer_entry.dart';
import '../api/wolf_hammer_models.dart';
import '../widgets/side_colour.dart';
import '../widgets/side_header_band.dart';
import 'share_watch_link_screen.dart';

// `_effectiveHandicap` was here — the round-total allocation, which had
// exactly one reader in the end: the `gets N` chip. It went with it on
// 22 Sep 2026. Per-hole strokes come from `_strokesForHole`, which is what
// the dots have always used.

/// Per-player, per-hole strokes for a Sixes Strokes-Off match.
///
/// Mirrors the backend algorithm in scoring/handicap.py (_sixes_so_plan).
/// Uses the current SixesSummary segment boundaries (which the backend updates
/// after each hole) so dying strokes and early-finish repositioning are handled
/// identically to the calculation.
///
/// Standard matches: the player receives
///     floor(SO/3) + (1 if match_idx < SO%3 else 0)
/// strokes, allocated to the hardest holes (lowest SI) in that segment's own
/// potential range.  If the segment ended early (next segment starts before
/// seg.endHole+1), any stroke planned on an unreached hole dies.
/// Extras: one stroke on any hole in the segment whose SI <= player's SO.
// Delegates to the shared, play-order-aware allocator in utils/sixes_handicap.dart
// (a shotgun's wrapped segment needs position-based membership). Kept as a thin
// wrapper so the many call sites don't all change their argument shape.
int _sixesSoStrokesOnHole({
  required int playerSo,
  required int holeNumber,
  required int strokeIndex,
  required SixesSummary summary,
  required Scorecard scorecard,
  List<int> holesInPlay = const [],
  int? playerId,
}) =>
    sixesSoStrokesOnHole(
      playerSo:     playerSo,
      holeNumber:   holeNumber,
      strokeIndex:  strokeIndex,
      summary:      summary,
      scorecard:    scorecard,
      holesInPlay:  holesInPlay,
      playerId:     playerId,
    );

/// True when the round runs a Nassau-family game — full Nassau or Nassau Nine
/// (both drive the same score-entry team tinting, ordering, and press strip).
bool _nassauActive(Iterable<String> games) =>
    games.contains('nassau') ||
    games.contains('nassau_nine') ||
    games.contains('match_18');

/// True for any Nassau-family game slug (team Nassau, Nassau Nine, or the
/// 1-v-1 Singles Match — all backed by the Nassau engine).
bool _isNassauFamily(String? g) =>
    g == 'nassau' || g == 'nassau_nine' || g == 'match_18';

/// `resolvePrimary`, with the two pair-match games read as the Fourball match
/// they are — every gate on this screen asks about Fourball.
String? _resolvePrimaryFamily(String? stored, Iterable<String> active) {
  final p = resolvePrimary(stored, active.toSet());
  return (p == GameIds.scrambleMatch || p == GameIds.alternateShotMatch)
      ? GameIds.fourball
      : p;
}

String _fmtPoints(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

// ---------------------------------------------------------------------------
// Screen
// ---------------------------------------------------------------------------

class ScoreEntryScreen extends StatefulWidget {
  final int foursomeId;
  const ScoreEntryScreen({super.key, required this.foursomeId});

  @override
  State<ScoreEntryScreen> createState() => _ScoreEntryScreenState();
}

class _ScoreEntryScreenState extends State<ScoreEntryScreen>
    with SpotsCaptureMixin, JunkCaptureMixin, PokerGolfCaptureMixin {
  /// Unsubmitted score edits: hole → playerId → gross.
  final Map<int, Map<int, int>> _pending = {};

  /// Unsubmitted skins-junk edits: hole → playerId → count.

  int  _selectedHole    = 1;
  bool _initialJumpDone = false;

  /// When the user taps an already-scored player to edit, we make THAT player
  /// the active/hot one (so they get the normal inline picker) instead of
  /// popping a separate edit sheet. Null = follow the natural next-scorer.
  /// Cleared whenever the hole changes.
  int? _editHotPid;

  /// Strokes this golfer gets on the hole, for the keypad's `1 stroke · par 3`
  /// line. A thin read of the scorecard rather than a call into
  /// `_HoleScoreCard._strokesForHole`, which is that widget's own and takes
  /// its handicap mode from fields the screen does not hold.
  int _keypadStrokes(Membership m, Scorecard sc) {
    // SWAT is gross: no strokes on the keypad either.
    if (_swatRound(context.read<RoundProvider>())) return 0;
    final entry = sc.holeData(_selectedHole)?.scoreFor(m.player.id);
    final rp = context.read<RoundProvider>();

    // **Sixes states the strokes for THIS hole outright**, from the game's
    // own allocator — which spreads a strokes-off allowance across the three
    // matches, so it is not a function of the stroke index alone and cannot
    // be re-derived here. The fallback at the bottom is the ROUND's full-net
    // allocation, which is why a strokes-off match read as full net on the
    // keypad while the rows beside it were right (Paul, 30 Oct 2026).
    final six = _sixesCard(rp);
    if (six != null) {
      final s = six.players
          .where((p) => p.playerId == m.player.id)
          .map((p) => p.strokes)
          .firstOrNull;
      if (s != null) return s;
    }

    // **Six Point Scotch states them for the hole**, off its own mode.
    final sc6 = _scotchCard(rp);
    if (sc6 != null) {
      final s = sc6.player(m.player.id)?.strokes;
      if (s != null) return s;
    }

    // **Wolf Hammer states them for the hole**, off the Hole dot's own mode.
    final whs = _whCard(rp);
    if (whs != null) {
      final s = whs.player(m.player.id)?.strokes;
      if (s != null) return s;
    }

    // **Stroke Play states them for the hole as well**, and it has to: the
    // game carries its OWN handicap mode and allowance, so a gross Stroke
    // Play round inside a net round would otherwise show the round's dots.
    final sp = _strokePlayCard(rp);
    if (sp != null) {
      final s = sp.player(m.player.id)?.strokes;
      if (s != null) return s;
    }

    // **Mini Singles: the strokes of the match he is IN on this hole.**
    // Strokes come off the low man of each PAIR, and a golfer's opponent
    // changes at the turn — so his dots do too, and a semi that plays on
    // keeps its own.
    final ms = _miniSinglesCard(rp);
    if (ms != null) {
      final s = ms.strokesFor(m.player.id);
      if (s != null) return s;
    }

    // **Solo: the strokes of the hole against par**, at the golfer's own
    // allowance (50–130%), which is not the round's stored full-net number.
    final solo = _soloCard(rp);
    if (solo != null) return solo.strokes;

    // **Points 5-3-1: the strokes POINTS issues, off the low man** — not the
    // round's stored full-net allocation, which is a different number
    // whenever the game is strokes-off.
    final pts = _pointsCard(rp);
    if (pts != null) {
      final s = pts.playerById(m.player.id)?.strokes;
      if (s != null) return s;
    }

    // **Mini Singles, a group of three: the strokes of the phase being
    // played** — off the low man of the three in the points, off the lower
    // of the two finalists in the finals, and none for the man who is out.
    final m3 = _threeCard(rp);
    if (m3 != null) {
      final s = m3.strokesFor(m.player.id);
      if (s != null) return s;
    }

    // **Triple Cup states them per SEGMENT** — 90% each in the Fourball,
    // the side's combined allowance in the Foursomes, off the low man in
    // each Single — so the round's stored allocation is the wrong number on
    // most holes. In the Foursomes it is the SIDE's strokes: one ball.
    final tc = _tripleCupCard(rp);
    if (tc != null) {
      final s = tc.strokesFor(m.player.id);
      if (s != null) return s;
    }

    // **Banker's strokes are pairwise**, and the keypad had no branch for
    // it — so it fell to the round's full-handicap allocation at the bottom
    // and told a banker he had `1 stroke` over a row showing none. The same
    // function the row reads, so the two cannot disagree again.
    if (_bankerRound(rp)) {
      final b = bankerStrokesOnHole(
          rp.bankerSummary, m.player.id, _selectedHole);
      if (b != null) return b;
    }

    // **And Skins**, which carries its own handicap mode and allowance —
    // a strokes-off Skins inside a net round showed the low man dots he
    // does not get.
    final sk = _skinsCard(rp);
    if (sk != null) {
      final n = sk.players
          .where((p) => p.playerId == m.player.id)
          .map((p) => p.strokes)
          .firstOrNull;
      if (n != null) return n;
    }

    // **And Nassau, for the same reason Sixes needs it**: the game carries
    // its own handicap mode and allowance, so a strokes-off Nassau inside a
    // net round showed the low man dots he does not get — reported from the
    // course on a Sixes match, and the same fallback is underneath here.
    final nas = _nassauCard(rp);
    if (nas != null) {
      final s = nas.players
          .where((p) => p.playerId == m.player.id)
          .map((p) => p.strokes)
          .firstOrNull;
      if (s != null) return s;
    }

    // Annandale Friday plays off the group's low man, not full handicap, so
    // the stored full-net strokes would say "1 stroke" to the low man himself
    // while his row shows none. The server states each golfer's strokes in
    // play; allocate that by stroke index, as its own engine does.
    final af = rp.annandaleFridaySummary;
    final n = af?.players
        .where((p) => p.playerId == m.player.id)
        .map((p) => p.strokesInPlay).firstOrNull;
    if (n != null) {
      final si = entry?.strokeIndex
          ?? sc.holeData(_selectedHole)?.strokeIndex ?? 18;
      return strokesOnHole(n, si);
    }
    return entry?.handicapStrokes ?? 0;
  }

  /// The Hot Spot order sheet is offered ONCE per visit to this screen.
  /// Dismissing it leaves the amber banner and its Set order button, so this
  /// never has to come back by itself — and must not, or the screen could not
  /// be read.
  bool _hotSpotOrderPrompted = false;

  /// startHole of every Sixes extras segment we've already auto-opened the
  /// team picker for.  Prevents an infinite modal loop when the user cancels.
  final Set<int> _autoOpenedExtraStart = {};

  /// Triple Cup match IDs we've already shown the foursomes tee-off
  /// prompt for — keeps the modal from re-opening every rebuild when
  /// the user dismisses without picking.  Cleared when teams update.
  final Set<int> _teeOffPromptShown = {};

  // Sync-drain watcher — detects when the pending queue empties so we can
  // reload game summaries immediately.  Uses a direct ChangeNotifier listener
  // rather than build()-time tracking because on localhost the entire
  // enqueue→drain cycle completes in <1 frame, causing the build-time
  // _prevHadPending check to miss the 0→1→0 transition.
  SyncService?   _syncRef;
  VoidCallback?  _syncWatcher;
  bool           _wasPending = false;

  // Periodic refresh for match play and three-person match — polls every 3 s.
  // Event-driven approaches (syncWatcher, waitUntilIdle) are unreliable because
  // the drain can complete before the listener fires or before the provider
  // notifies.  A 3-second poll is imperceptible to the user during scoring.
  Timer?         _matchPlayTimer;

  @override
  void initState() {
    super.initState();
    // Start the refresh timer immediately — timer callbacks fire on the main
    // isolate and context/mounted are safe to use inside them (guarded below).
    // Keeping this outside addPostFrameCallback avoids a class of bugs where
    // exceptions earlier in the callback silently prevent timer creation.
    _matchPlayTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted) return;
      final rp         = context.read<RoundProvider>();
      final games      = _activeGames(rp.round);
      final configured = _configuredGames(rp.round);
      final hasData    = rp.matchPlayData != null;
      final hasCupSinglesGames = games.contains('singles_18') ||
          games.contains('singles_nassau') ||
          configured.contains('singles_18') ||
          configured.contains('singles_nassau');
      // Match Play auto-dispatches by foursome size — 3-player groups
      // run Three-Person Match instead of a bracket, so /match-play/
      // would 404 in a loop here.  Skip the match-play poll when this
      // foursome has 3 real players; the TPM poll below handles them.
      final fs = rp.round?.foursomes
          .where((f) => f.id == widget.foursomeId)
          .firstOrNull;
      final isThreesome = fs?.realPlayers.length == 3;
      if (!isThreesome &&
          (games.contains('match_play') ||
              configured.contains('match_play') ||
              hasData ||
              hasCupSinglesGames)) {
        rp.loadMatchPlay(widget.foursomeId);
      }
      // Three-person match also needs live updates during tiebreak / phase 2.
      // Match Play on a 3-player foursome means this group is a TPM, so
      // poll TPM for them too.
      if (games.contains('three_person_match') ||
          configured.contains('three_person_match') ||
          rp.threePersonMatchSummary != null ||
          (isThreesome && games.contains('match_play'))) {
        rp.loadThreePersonMatch(widget.foursomeId);
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final rp   = context.read<RoundProvider>();
      final sync = context.read<SyncService>();

      if (rp.scorecard == null || rp.activeFoursomeId != widget.foursomeId) {
        // loadScorecard clears the per-game summaries for the previous
        // foursome, so the game-summary loads must run AFTER it resolves —
        // otherwise on first entry they race the clear and the screen paints
        // with no summary (wrong handicap mode, no status strip), only
        // correcting on the second entry once the scorecard is cached.
        rp.loadScorecard(widget.foursomeId).whenComplete(() {
          if (mounted) _loadGameSummaries(context.read<RoundProvider>());
        });
      } else {
        rp.refreshPendingOverlay();
        _loadGameSummaries(rp);
      }

      // Register a direct listener so we catch the pending→idle transition
      // even when it completes within a single frame.
      _syncRef    = sync;
      _wasPending = sync.hasPending;
      _syncWatcher = () {
        if (!mounted) return;
        final nowPending = sync.hasPending;
        if (_wasPending && !nowPending) {
          _loadGameSummaries(context.read<RoundProvider>());
        }
        _wasPending = nowPending;
      };
      sync.addListener(_syncWatcher!);

      // First time on this screen: explain the Leaderboard / Scorecard icons.
      maybeShowScoreEntryHelp(context);
    });
  }

  @override
  void dispose() {
    _syncRef?.removeListener(_syncWatcher!);
    _matchPlayTimer?.cancel();
    disposeSpots();
    super.dispose();
  }

  // ── Active games ────────────────────────────────────────────────────────────

  /// Returns the union of round-level and foursome-level active games.
  ///
  /// Round-level games (irish_rumble, pink_ball, stableford, stroke_play)
  /// apply to every foursome in the round.  Per-foursome games (match_play,
  /// nassau, skins, sixes) are additions stored on the foursome itself.
  /// Merging both lists ensures all games are visible in the score entry
  /// screen regardless of which level they were configured at.
  List<String> _activeGames(Round? round) {
    if (round == null) return [];
    final fs = round.foursomes
        .where((f) => f.id == widget.foursomeId)
        .firstOrNull;
    final fsGames = fs?.activeGames ?? [];
    final rdGames = round.activeGames;
    // Cup rounds: each foursome plays only its assigned game(s).
    // Use the foursome's own game list exclusively when it has one,
    // rather than unioning with the round-level list (which would mix
    // Irish Rumble + Match Play when only one applies to this group).
    if (round.isCupRound && fsGames.isNotEmpty) {
      return fsGames.toList();
    }
    // Regular rounds: union of round-level and foursome-level games, PLUS
    // what the round is scored on when its games do not say.
    //
    // **An individual-play tournament sets its scoring method once, on the
    // tournament**, so a stroke-play round carrying a Multi-Group Skins pool
    // stores `['multi_skins']` alone — and every gate on this screen reads
    // this list. That round got the pool's standings card, the pool as its
    // primary game, and no stroke-play entry at all: no keypad, no hole
    // tray, no ribbon. Added HERE rather than to `Round.activeGames` so it
    // reaches every gate on this screen and nothing else in the app — the
    // hub's Configure buttons and the pickers are about games somebody
    // CHOSE, which is a different question.
    final scored = round.scoringGame;
    final all = {...rdGames, ...fsGames, if (scored != null) scored};
    // The two-man Scramble and Alternate Shot matches ARE a Fourball match
    // (same engine, same tray, same board) with one score a side, so every
    // Fourball gate on this screen answers for them too.
    if (all.contains(GameIds.scrambleMatch) ||
        all.contains(GameIds.alternateShotMatch)) {
      all.add(GameIds.fourball);
    }
    return all.toList();
  }

  /// Games already configured for this foursome (bracket / game-model row exists).
  List<String> _configuredGames(Round? round) {
    if (round == null) return [];
    final fs = round.foursomes
        .where((f) => f.id == widget.foursomeId)
        .firstOrNull;
    return fs?.configuredGames ?? [];
  }

  void _loadGameSummaries(RoundProvider rp) {
    final games      = _activeGames(rp.round);
    final configured = _configuredGames(rp.round);
    // Collected so we can rebuild once they resolve — see the whenComplete at
    // the end of this method.
    final futures = <Future<void>>[];
    // Per-foursome summary loads gate on active_games (set at round
    // creation) OR configured_games (set after the per-game setup row
    // exists) OR a previously-loaded summary.  The active_games branch
    // is the key one for first paint after a fresh setup: loadScorecard
    // clears the summary when the foursome ID changes, and the mobile's
    // cached round object doesn't pick up configured_games until the
    // round is re-fetched, so without active_games as a fallback the
    // handicap chip falls back to round-level 'net' for the rest of the
    // session.
    if (_nassauActive(games) ||
        _nassauActive(configured) ||
        rp.nassauSummary != null) {
      futures.add(rp.loadNassau(widget.foursomeId));
    }
    // Sixes' card is per HOLE, so it is fetched for the hole on screen. A
    // save brings the next one back with it; this covers the hole somebody
    // opens without posting.
    if (games.contains(GameIds.sixes) || configured.contains(GameIds.sixes)) {
      futures.add(rp.loadSixesHole(widget.foursomeId, _selectedHole));
    }
    // Stroke Play's card is per hole too, for the same reason.
    if (games.contains(GameIds.strokePlay) ||
        configured.contains(GameIds.strokePlay)) {
      futures.add(rp.loadStrokePlayHole(widget.foursomeId, _selectedHole));
    }
    // Banker's strip sits under the entry card and has to be there on first
    // paint — the hole's three bets were agreed on the tee, and a screen that
    // shows the scores without them is the one place the money is invisible.
    if (games.contains(GameIds.banker) ||
        configured.contains(GameIds.banker) ||
        rp.bankerSummary != null) {
      futures.add(rp.loadBanker(widget.foursomeId));
    }
    if (games.contains('skins') ||
        configured.contains('skins') ||
        rp.skinsSummary != null) {
      futures.add(rp.loadSkins(widget.foursomeId));
    }
    // Solo is round-level too — one golfer, one group, one payload. Loaded
    // whenever any of the three variants is on, because they are one engine
    // and the summary names which reading it carries.
    if (soloVariantOf(games) != null) {
      final rid = rp.round?.id;
      if (rid != null) futures.add(rp.loadSolo(rid));
    }
    // Hot Spot is round-level — the anchor plan for every group rides in one
    // payload, and the banner needs it on first paint: a golfer standing on
    // the tee is asking whose hole it is.
    if (games.contains(GameIds.hotSpot) ||
        configured.contains(GameIds.hotSpot)) {
      final rid = rp.round?.id;
      if (rid != null) futures.add(rp.loadHotSpot(rid));
    }
    if (games.contains('spots') ||
        configured.contains('spots') ||
        rp.spotsSummary != null) {
      futures.add(rp.loadSpots(widget.foursomeId));
    }
    if (games.contains('poker_golf') || configured.contains('poker_golf')) {
      futures.add(rp.loadPokerGolf(widget.foursomeId));
    }
    // Multi-Group Skins is round-scoped (no foursome configured_games
    // entry), so gate purely on the round's active_games list.
    if (games.contains('multi_skins') && rp.round != null) {
      futures.add(rp.loadMultiSkins(rp.round!.id));
    }
    if (games.contains('sixes') ||
        configured.contains('sixes') ||
        rp.sixesSummary != null) {
      futures.add(rp.loadSixes(widget.foursomeId));
    }
    if (games.contains('triple_cup') ||
        configured.contains('triple_cup') ||
        rp.tripleCupSummary != null) {
      futures.add(rp.loadTripleCup(widget.foursomeId));
    }
    if (games.contains('points_531') ||
        configured.contains('points_531') ||
        rp.points531Summary != null) {
      futures.add(rp.loadPoints531(widget.foursomeId));
    }
    if (games.contains('vegas') ||
        configured.contains('vegas') ||
        rp.vegasSummary != null) {
      futures.add(rp.loadVegas(widget.foursomeId));
    }
    if (games.contains('fourball') ||
        configured.contains('fourball') ||
        rp.fourballSummary != null) {
      futures.add(rp.loadFourball(widget.foursomeId));
    }
    if (games.contains('triple_nassau') ||
        configured.contains('triple_nassau') ||
        rp.tripleNassauSummary != null) {
      futures.add(rp.loadTripleNassau(widget.foursomeId));
    }
    if (games.contains('annandale_friday') ||
        configured.contains('annandale_friday')) {
      futures.add(rp.loadAnnandaleFriday(widget.foursomeId));
    }
    // Stableford is round-scoped; refresh the authoritative per-hole points.
    if (games.contains('stableford') && rp.round != null) {
      futures.add(rp.loadStableford(rp.round!.id));
    }
    // Stroke Play stores handicap mode in its own config (not the round object).
    // Both casual ('low_net_round') and championship ('low_net') use the same endpoint.
    if ((games.contains('low_net_round') || games.contains('low_net')) &&
        rp.round != null)
      futures.add(rp.loadLowNetConfig(rp.round!.id));
    // Load match play if it's in the active game list OR if a bracket has
    // already been configured (handles cases where match_play is set at the
    // foursome level but the games list resolution missed it).
    // Load match play if configured, or if we already have data (refresh it).
    // Cup singles rounds use 'singles_18' / 'singles_nassau' instead of
    // 'match_play', so treat those as equivalent triggers.
    final _hasCupSingles = games.contains('singles_18') ||
        games.contains('singles_nassau') ||
        configured.contains('singles_18') ||
        configured.contains('singles_nassau');
    // Same auto-dispatch as the polling timer above: 3-player groups
    // play Three-Person Match, not a bracket, so /match-play/ 404s for
    // them.  Skip the load and route to TPM instead.
    final _fsHere = rp.round?.foursomes
        .where((f) => f.id == widget.foursomeId)
        .firstOrNull;
    final _isThreesome = _fsHere?.realPlayers.length == 3;
    if (!_isThreesome &&
        (games.contains('match_play') ||
            configured.contains('match_play') ||
            rp.matchPlayData != null ||
            _hasCupSingles))
      futures.add(rp.loadMatchPlay(widget.foursomeId));
    if (games.contains('three_person_match') ||
        configured.contains('three_person_match') ||
        (_isThreesome && games.contains('match_play')))
      futures.add(rp.loadThreePersonMatch(widget.foursomeId));
    // Initialise phantom player if this foursome has one.  Idempotent —
    // the provider skips the network call if already done.
    final fs = rp.round?.foursomes
        .where((f) => f.id == widget.foursomeId)
        .firstOrNull;
    if (fs?.hasPhantom == true) rp.initPhantom(widget.foursomeId);

    // This screen reads game summaries via context.read (it doesn't watch the
    // provider), so it won't repaint when these async loads finish notifying.
    // Rebuild once they resolve — otherwise the first entry after a restart
    // shows the wrong handicap mode (full vs SO) and no per-game status strip,
    // and it's only correct on the second entry (when the summary is cached).
    if (futures.isNotEmpty) {
      Future.wait(futures).whenComplete(() {
        if (mounted) setState(() {});
        _maybeOpenHotSpotOrder();
        _maybeOpenPinkBallOrder();
      });
    } else {
      _maybeOpenHotSpotOrder();
      _maybeOpenPinkBallOrder();
    }
  }

  /// Opened once, on the first tee, when the group has not chosen an order.
  ///
  /// **Card order is not a choice the group made.** The server falls back to
  /// it so an unset order cannot make a round unscoreable, but that fallback
  /// decides who anchors hole 1 — and a group that never opened the sheet
  /// would find out what it had agreed to only by reading the banner. So the
  /// sheet comes up by itself and the first act of the round is saying the
  /// order out loud.
  ///
  /// `order_is_set` is the server's own signal for this, and its docstring
  /// says so: card order is a fallback, not a setting.
  ///
  /// Once per visit, and dismissible. The amber banner stays behind it with
  /// its own Set order button, so dismissing loses nothing — and a sheet that
  /// came back every time the screen rebuilt would be a screen you cannot
  /// read.
  void _maybeOpenHotSpotOrder() {
    if (!mounted || _hotSpotOrderPrompted) return;
    final rp = context.read<RoundProvider>();
    if (!_activeGames(rp.round).contains(GameIds.hotSpot) &&
        !_configuredGames(rp.round).contains(GameIds.hotSpot)) {
      return;
    }
    final group = rp.hotSpotGroup(widget.foursomeId);
    // No summary yet: say nothing rather than prompting on a guess. The next
    // load calls back in.
    if (group == null) return;
    // **These two ARE "on the first tee, order unchosen".** `order_locked` is
    // the server's `has_any_real_score`, so nothing is scored; `order_is_set`
    // says the group has not chosen. There is no third condition to add.
    //
    // My first version also required `_selectedHole == playOrder.first`,
    // which is wrong twice: it is redundant (if any hole were scored the
    // order would be locked, so there is nothing to be reviewing), and
    // `_selectedHole` defaults to 1 while a shotgun group off the 7th has
    // `playOrder.first == 7` — so the sheet would never have opened for
    // exactly the rounds a Hot Spot gets played on.
    if (group['order_locked'] == true || group['order_is_set'] == true) return;
    _hotSpotOrderPrompted = true;
    // After the frame: this runs inside a load's whenComplete, and showing a
    // route during a build or a notification is what throws.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _openHotSpotOrder(context, rp);
    });
  }

  // ── Handicap mode for stroke-dot display ────────────────────────────────────

  /// Pick the handicap mode + net% from the most relevant active game summary.
  /// Priority: Stroke Play > Nassau > Skins > Sixes > Points 5-3-1 > Round defaults.
  ///
  /// Stroke Play (low_net_round) is checked first because it is mutually
  /// exclusive with the casual gambling games and stores its handicap mode in a
  /// separate config endpoint — NOT on the top-level round object.
  (String mode, int netPercent) _handicapParams(
    RoundProvider rp,
    List<String> games,
  ) {
    // The stroke-dot display follows the PRIMARY game's handicap. Side games
    // (skins / stableford / stroke play) only drive it when they ARE the
    // primary; otherwise they compute their own net server-side.
    final primary = _resolvePrimaryFamily(rp.round?.primaryGame, games);
    // **Solo first**, because it is always Net at its own allowance and that
    // allowance may be ABOVE 100% — the only game in the app where it can.
    // Falling through to the round default (net 100%) drew a stroke a 90%
    // solo round does not give, and withheld one at 110%.
    if (soloVariantOf(games) != null && rp.soloSummary != null) {
      return ('net',
          (rp.soloSummary!['net_percent'] as num?)?.toInt() ?? 100);
    }
    if ((primary == 'low_net_round' || primary == 'low_net') &&
        rp.lowNetConfig != null) {
      final mode = rp.lowNetConfig!['handicap_mode'] as String? ?? 'net';
      final pct  = rp.lowNetConfig!['net_percent']  as int?    ?? 100;
      return (mode, pct);
    }
    // Stableford (primary) carries its own handicap mode/% in its config —
    // read it so the per-hole stroke dots reflect the Stableford game, not the
    // round default (which for a casual Stableford round is often gross → no
    // dots at all).
    if (primary == 'wolf_hammer') {
      final c = _whCard(rp);
      if (c != null) return (c.handicapMode, c.netPercent);
    }
    // Six Point Scotch carries its own mode on its card.
    if (primary == 'six_point_scotch') {
      final c = _scotchCard(rp);
      if (c != null) return (c.handicapMode, c.netPercent);
    }
    // Tilt carries its mode on its card, which is the Stableford card's slot.
    if (primary == 'tilt') {
      final c = rp.stablefordHole(_selectedHole) ??
          null;
      if (c != null) return (c.handicapMode, c.netPercent);
    }
    if (primary == 'stableford' && rp.stablefordResult != null) {
      final mode = rp.stablefordResult!['handicap_mode'] as String? ?? 'net';
      final pct  = rp.stablefordResult!['net_percent']  as int?    ?? 100;
      return (mode, pct);
    }
    // PRIMARY-gated like the others: a subset SIDE Nassau has its own (often
    // gross) handicap that must NOT override the primary's stroke dots
    // (docs/parallel-games.md).
    if (_isNassauFamily(primary) && rp.nassauSummary != null) {
      return (rp.nassauSummary!.handicapMode, rp.nassauSummary!.netPercent);
    }
    if (primary == 'skins' && rp.skinsSummary != null) {
      return (rp.skinsSummary!.handicapMode, rp.skinsSummary!.netPercent);
    }
    // A skins POOL carries its own mode and allowance too. This is the
    // fallback for a hole whose card has not arrived; with the card in hand
    // the row reads the pool's own strokes outright (`_strokesForHole`).
    if (primary == GameIds.multiSkins && rp.multiSkinsSummary != null) {
      return (rp.multiSkinsSummary!.handicapMode,
              rp.multiSkinsSummary!.netPercent);
    }
    // Banker settles strokes-off INSIDE each one-on-one, so the screen must
    // not fall through to the round's full-net default — that is what made a
    // scratch golfer show "gets 6" and a stroke he never receives. The
    // per-row figures are overridden below; this stops the generic net path
    // from claiming the row first.
    if (primary == GameIds.banker && rp.bankerSummary != null) {
      return ('strokes_off', 100);
    }
    if (games.contains('sixes') && rp.sixesSummary != null) {
      return (rp.sixesSummary!.handicapMode, rp.sixesSummary!.netPercent);
    }
    if (games.contains('triple_cup') && rp.tripleCupSummary != null) {
      return (rp.tripleCupSummary!.handicapMode,
              rp.tripleCupSummary!.netPercent);
    }
    if (games.contains('points_531') && rp.points531Summary != null) {
      return (rp.points531Summary!.handicapMode, rp.points531Summary!.netPercent);
    }
    if (games.contains('vegas') && rp.vegasSummary != null) {
      return (rp.vegasSummary!.handicapMode, rp.vegasSummary!.netPercent);
    }
    if (games.contains('fourball') && rp.fourballSummary != null) {
      return (rp.fourballSummary!.handicapMode, rp.fourballSummary!.netPercent);
    }
    // Annandale Friday allocates off the FIELD's low man, one allocation for
    // every match — so the single-allocation stroke dots are exactly right.
    if (games.contains('annandale_friday') &&
        rp.annandaleFridaySummary != null) {
      return (rp.annandaleFridaySummary!.handicapMode,
              rp.annandaleFridaySummary!.netPercent);
    }
    // Triple Nassau's true allocation is PAIRWISE (a different low per match),
    // which the single-allocation stroke dots can't express.  Until the
    // dedicated play screen draws per-match dots, follow the game's own mode so
    // a strokes-off game shows strokes-off-LOW dots (off the best player) rather
    // than full net.
    if (games.contains('triple_nassau') && rp.tripleNassauSummary != null) {
      return (rp.tripleNassauSummary!.handicapMode,
              rp.tripleNassauSummary!.netPercent);
    }
    // Three-Person Match has its own per-game handicap mode (the user
    // picks it on the TPM setup screen).  Take precedence over Match
    // Play's read below: a 3-some with match_play in active_games auto-
    // dispatches to TPM, and the TPM summary is the authoritative mode
    // for that foursome.
    if (rp.threePersonMatchSummary != null) {
      return (
        rp.threePersonMatchSummary!.handicapMode,
        rp.threePersonMatchSummary!.netPercent,
      );
    }
    // Match Play stores its handicap mode on the bracket (per-foursome),
    // not on the round.  Read it off the loaded matchPlayData so the
    // score-entry display reflects the bracket's mode — e.g. a casual
    // round defaults to round-level Net but a Match-Play bracket set to
    // Strokes-Off Low should drive the per-player bubble + stroke calc
    // for that foursome.
    if (games.contains('match_play') && rp.matchPlayData != null) {
      final h = rp.matchPlayData!['handicap'] as Map?;
      if (h != null) {
        return (
          h['mode']        as String? ?? 'net',
          h['net_percent'] as int?    ?? 100,
        );
      }
    }
    return (rp.round?.handicapMode ?? 'net', rp.round?.netPercent ?? 100);
  }

  // ── Sixes extra-match team helpers ──────────────────────────────────────────

  /// Returns the extras segment covering [hole] that still has no teams
  /// assigned, or null if teams are set / not an extras hole.
  /// The segment covering [hole] whose teams are not set — extra OR standard.
  ///
  /// It was extra-only, because a standard match's teams were all decided at
  /// setup. Match 2 is the group's pick now, so the same gate has to cover it
  /// — otherwise a group could post scores into a match with no sides, which
  /// is the one thing this prompt exists to stop.
  SixesSegment? _segmentNeedingTeams(int hole, SixesSummary? summary) {
    if (summary == null) return null;
    for (final s in summary.segments.reversed) {
      if (hole < s.startHole || hole > s.endHole) continue;
      if (s.team1.hasPlayers && s.team2.hasPlayers) return null;
      return s;
    }
    return null;
  }

  /// Opens the extra-match team picker sheet, then persists the result.
  Future<void> _showExtraTeamPicker(
    SixesSegment extraSeg,
    List<Membership> players,
  ) async {
    final result = await showModalBottomSheet<List<List<int>>>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (_) => _ExtraTeamPickerSheet(members: players),
    );
    if (result == null || !mounted) return;
    final rp = context.read<RoundProvider>();
    final ok = await rp.setExtraTeams(widget.foursomeId, result[0], result[1]);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(rp.error ?? 'Failed to save extra match teams.'),
        backgroundColor: Theme.of(context).colorScheme.error,
      ));
    }
  }

  // ── Player ordering ─────────────────────────────────────────────────────────

  /// Real (non-phantom) players.  Nassau-ordered (T2/red then T1/blue) when available.
  /// Who banks the hole currently on screen — not necessarily the hole in
  /// play, since the entry screen can be scrolled back over posted holes.
  int? _bankerForSelectedHole(RoundProvider rp) {
    final s = rp.bankerSummary;
    if (s == null) return null;
    for (final h in s.holes) {
      if (h.hole == _selectedHole) return h.bankerId;
    }
    return null;
  }

  List<Membership> _orderedPlayers(
    Scorecard sc,
    Round? round,
    NassauSummary? nas, {
    TripleCupSummary? tripleCup,
    FourballSummary? fourball,
    VegasSummary? vegas,
    int? bankerId,
  }) {
    final foursome = round?.foursomes
        .where((f) => f.id == widget.foursomeId)
        .firstOrNull;

    List<Membership> members;
    if (foursome != null) {
      members = foursome.memberships
          .where((m) => !m.player.isPhantom)
          .toList();
    } else if (sc.holes.isEmpty) {
      return const [];
    } else {
      members = sc.holes.first.scores
          .map((s) => Membership(
                id: s.playerId,
                player: PlayerProfile(
                  id: s.playerId,
                  name: s.playerName,
                  handicapIndex: '0',
                  isPhantom: false,
                  email: '',
                ),
                courseHandicap: 0,
                playingHandicap: s.handicapStrokes,
              ))
          .toList();
    }

    // Banker: the banker on top, then the rest by handicap index.
    //
    // The whole card is read against him — his is the number the other three
    // are compared to — and leaving him in roster order makes every reader
    // hunt for it. Ordering the opponents by index then puts the strokes in a
    // gradient rather than scattering them: everyone who GIVES the banker a
    // shot sits together above everyone who TAKES one, and the flip happens at
    // his own index. In a game where each opponent's handicap only ever
    // matters as a difference from the banker's, that is the order the strokes
    // are actually in.
    if (bankerId != null && members.any((m) => m.player.id == bankerId)) {
      final banker = members.firstWhere((m) => m.player.id == bankerId);
      final rest = members.where((m) => m.player.id != bankerId).toList()
        ..sort((a, b) => (double.tryParse(a.player.handicapIndex) ?? 0)
            .compareTo(double.tryParse(b.player.handicapIndex) ?? 0));
      return [banker, ...rest];
    }

    // Triple Cup: Red (team_number 1) on top, Blue on the bottom.
    if (tripleCup != null && tripleCup.matches.isNotEmpty) {
      // Build a stable player_id → team_number map from any match
      // (every match in the game uses the same team assignment).
      final teamOf = <int, int>{};
      for (final m in tripleCup.matches) {
        for (final p in m.players) {
          if (p.isPhantom) continue;
          teamOf.putIfAbsent(p.playerId, () => p.teamNumber);
        }
      }
      final ordered = <Membership>[];
      for (final t in [1, 2]) {
        for (final m in members) {
          if (teamOf[m.player.id] == t) ordered.add(m);
        }
      }
      for (final m in members) {
        if (!ordered.any((o) => o.player.id == m.player.id)) ordered.add(m);
      }
      return ordered;
    }

    // Annandale Friday: golfers under their team, teams in order — the card
    // reads as the teams that make the matches.
    final af = context.read<RoundProvider>().annandaleFridaySummary;
    if (af != null && af.teams.isNotEmpty &&
        _activeGames(round).contains('annandale_friday')) {
      final ordered = <Membership>[];
      for (final id in af.orderedIds) {
        final m = members.where((m) => m.player.id == id).firstOrNull;
        if (m != null) ordered.add(m);
      }
      for (final m in members) {
        if (!ordered.any((o) => o.player.id == m.player.id)) ordered.add(m);
      }
      return ordered;
    }

    // Wolf Hammer: each side together (the Wolf's on top) once the call is
    // made; before it, the tee order — the Wolf first, then reverse honors.
    final whCard = context.read<RoundProvider>().wolfHammerHole(_selectedHole);
    if (whCard != null && _activeGames(round).contains('wolf_hammer')) {
      final ids = whCard.sides.isNotEmpty
          ? [for (final n in const [1, 2]) ...?whCard.sides[n]?.ids]
          : [for (final t in whCard.teeOrder) t.playerId];
      final ordered = <Membership>[];
      for (final id in ids) {
        final m = members.where((m) => m.player.id == id).firstOrNull;
        if (m != null) ordered.add(m);
      }
      for (final m in members) {
        if (!ordered.any((o) => o.player.id == m.player.id)) ordered.add(m);
      }
      return ordered;
    }

    // Six Point Scotch: each side together, side 1 on top.
    final scSides = context.read<RoundProvider>().scotchSides;
    if (scSides.isNotEmpty &&
        _activeGames(round).contains('six_point_scotch')) {
      final ordered = <Membership>[];
      for (final id in [for (final s in scSides) ...s.playerIds]) {
        final m = members.where((m) => m.player.id == id).firstOrNull;
        if (m != null) ordered.add(m);
      }
      for (final m in members) {
        if (!ordered.any((o) => o.player.id == m.player.id)) ordered.add(m);
      }
      return ordered;
    }

    // Fourball: group teammates together — Team 1 on top, Team 2 below.
    if (fourball != null &&
        (fourball.team1.hasPlayers || fourball.team2.hasPlayers)) {
      final ordered = <Membership>[];
      for (final id in [
        ...fourball.team1.playerIds,
        ...fourball.team2.playerIds,
      ]) {
        final m = members.where((m) => m.player.id == id).firstOrNull;
        if (m != null) ordered.add(m);
      }
      for (final m in members) {
        if (!ordered.any((o) => o.player.id == m.player.id)) ordered.add(m);
      }
      return ordered;
    }

    // Vegas: group teammates together — team 1 first, team 2 below.
    if (vegas != null && vegas.teams.length == 2) {
      final ordered = <Membership>[];
      for (final tn in [1, 2]) {
        for (final m in members) {
          if (vegas.teamOf(m.player.id) == tn) ordered.add(m);
        }
      }
      for (final m in members) {
        if (!ordered.any((o) => o.player.id == m.player.id)) ordered.add(m);
      }
      return ordered;
    }

    if (nas == null) return members;

    final ordered = <Membership>[];
    // T1 first, T2 second — stable team order (the orange/blue row colors show
    // the teams, not the order).  Was T2/"most red" first, a leftover from
    // before cup teams had pickable colors.
    for (final id in [
      ...nas.team1.map((p) => p.playerId),
      ...nas.team2.map((p) => p.playerId),
    ]) {
      final m = members.where((m) => m.player.id == id).firstOrNull;
      if (m != null) ordered.add(m);
    }
    for (final m in members) {
      if (!ordered.any((o) => o.player.id == m.player.id)) ordered.add(m);
    }
    return ordered;
  }

  /// If the user is on a foursomes hole AND the team hasn't picked
  /// who tees off first yet, open the picker modal.  No-op when the
  /// pick already exists (casual flow sets it at setup) or when we've
  /// already prompted for this match this session.
  void _maybePromptTripleCupTeeOff(RoundProvider rp, List<String> games) {
    if (!games.contains('triple_cup')) return;
    final tc = rp.tripleCupSummary;
    if (tc == null) return;
    for (final m in tc.matches) {
      if (m.segment != 'foursomes') continue;
      if (_selectedHole < m.startHole || _selectedHole > m.endHole) continue;
      // Need a pick for each side that actually has 2 real players
      // (skip the solo side of 2v1).
      bool needsT1 = m.players
              .where((p) => p.teamNumber == 1 && !p.isPhantom)
              .length >= 2 && m.team1FirstTeeId == null;
      bool needsT2 = m.players
              .where((p) => p.teamNumber == 2 && !p.isPhantom)
              .length >= 2 && m.team2FirstTeeId == null;
      if (!needsT1 && !needsT2) return;
      if (_teeOffPromptShown.contains(m.matchNumber)) return;
      _teeOffPromptShown.add(m.matchNumber);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _showTripleCupTeeOffPicker(m);
      });
      return;
    }
  }

  Future<void> _showTripleCupTeeOffPicker(TripleCupMatch match) async {
    List<TripleCupMatchPlayer> teamPlayers(int t) => match.players
        .where((p) => p.teamNumber == t && !p.isPhantom)
        .toList();
    int? pickT1 = match.team1FirstTeeId;
    int? pickT2 = match.team2FirstTeeId;
    // Cup team names + colours pulled from the live TC summary so
    // the modal reads as "Tilden Green tees off?" instead of the
    // generic "Red".  Falls back to Red/Blue for casual rounds.
    final tcSummary = context.read<RoundProvider>().tripleCupSummary;
    final t1Label   = tcSummary?.team1Name ?? 'Pine';
    final t2Label   = tcSummary?.team2Name ?? 'Clay';
    final t1Color   = tcSummary?.team1Color ?? kTripleCupTeam1Color;
    final t2Color   = tcSummary?.team2Color ?? kTripleCupTeam2Color;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setStateDlg) {
        final theme = Theme.of(ctx);
        final t1 = teamPlayers(1);
        final t2 = teamPlayers(2);
        final ready =
            (t1.length < 2 || pickT1 != null) &&
            (t2.length < 2 || pickT2 != null);

        Widget pickerRow(String label, Color color,
            List<TripleCupMatchPlayer> team, int? selected,
            void Function(int) onPick) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Cup team names ("Tilden Green") can be longer than
                // "Red" / "Blue"; put the label on its own line so
                // wider names don't squeeze the picker.
                Text(label,
                    style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.bold,
                        fontSize: 13)),
                const SizedBox(height: 4),
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: team
                      .map((p) => ButtonSegment<int>(
                            value: p.playerId,
                            label: Text(p.shortName.isEmpty
                                ? p.name
                                : p.shortName),
                          ))
                      .toList(),
                  selected: selected == null ? <int>{} : {selected},
                  emptySelectionAllowed: true,
                  onSelectionChanged: (s) =>
                      s.isEmpty ? null : onPick(s.first),
                  style: SegmentedButton.styleFrom(
                      visualDensity: VisualDensity.compact),
                ),
              ],
            ),
          );
        }

        return AlertDialog(
          title: const Text('Foursomes tee-off'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Who tees off hole ${match.startHole} for each team?  '
                'Partners alternate through the 6 alt-shot holes.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              if (t1.length >= 2)
                pickerRow(t1Label, t1Color, t1, pickT1,
                    (id) => setStateDlg(() => pickT1 = id)),
              if (t2.length >= 2)
                pickerRow(t2Label, t2Color, t2, pickT2,
                    (id) => setStateDlg(() => pickT2 = id)),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Later'),
            ),
            FilledButton(
              onPressed: ready
                  ? () async {
                      final rp = context.read<RoundProvider>();
                      await rp.setTripleCupFoursomesTeeOff(
                        widget.foursomeId,
                        team1FirstTee: pickT1,
                        team2FirstTee: pickT2,
                      );
                      if (ctx.mounted) Navigator.of(ctx).pop();
                    }
                  : null,
              child: const Text('Save'),
            ),
          ],
        );
      }),
    );
  }

  // ── Score helpers ────────────────────────────────────────────────────────────

  /// Pull the latest scorecard + game summaries from the server and re-land on
  /// the first unplayed hole. Lets a cross-account scorer who fell behind the
  /// owner see the just-entered holes and jump to the hole actually in play.
  /// Used by the app-bar refresh button and pull-to-refresh.
  Future<void> _refresh() async {
    final rp = context.read<RoundProvider>();
    await rp.loadScorecard(widget.foursomeId);
    if (!mounted) return;
    final fresh = context.read<RoundProvider>();
    _loadGameSummaries(fresh);
    _jumpToFirstUnplayed(fresh);
  }

  /// The holes this foursome plays, IN PLAY ORDER — starting at the round's
  /// starting hole and wrapping around the course size. Reduces to 1..18 for a
  /// normal round. Mirrors services/hole_plan.play_order. (Per-group shotgun
  /// starts override on the FOURSOME; casual rounds fall back to the round.)
  /// Holes this group plays, in order (back-9 / 9-hole / shotgun aware).
  ///
  /// **Delegates to `utils/play_order.dart`.** This was a hand-rolled copy of
  /// it, identical apart from not clamping a starting hole above the course's
  /// hole count. The `foursome:` argument is the part that earns its place: on
  /// a tournament shotgun each group starts on its OWN hole, not the round's.
  List<int> _playOrderFor(RoundProvider rp) => roundPlayOrder(
        rp.round,
        rp.scorecard,
        foursome: rp.round?.foursomes
            .where((f) => f.id == widget.foursomeId)
            .firstOrNull,
      );

  /// The hole after [_selectedHole] in play order, or null if it's the last one.
  int? _nextHoleInOrder(RoundProvider rp) {
    final order = _playOrderFor(rp);
    final i = order.indexOf(_selectedHole);
    return (i < 0 || i + 1 >= order.length) ? null : order[i + 1];
  }

  /// The hole before [_selectedHole] in play order, or null if it's the first.
  int? _prevHoleInOrder(RoundProvider rp) {
    final order = _playOrderFor(rp);
    final i = order.indexOf(_selectedHole);
    return (i <= 0) ? null : order[i - 1];
  }

  /// True when [hole] is at the frontier of play — no LATER hole in play order
  /// has any score. Only the trailing hole may be cleared, so clearing can
  /// never punch a gap into the middle of the round (no-gaps model). Earlier
  /// holes are corrected by overwriting the value instead.
  bool _isTrailingHole(int hole) {
    final rp = context.read<RoundProvider>();
    final sc = rp.scorecard;
    if (sc == null) return true;
    final order = _playOrderFor(rp);
    final idx = order.indexOf(hole);
    if (idx < 0) return true;
    for (int i = idx + 1; i < order.length; i++) {
      if (_effectiveScores(sc, order[i]).isNotEmpty) return false;
    }
    return true;
  }

  void _jumpToFirstUnplayed(RoundProvider rp) {
    final sc = rp.scorecard;
    if (sc == null) return;
    // **A Banker round lands on the hole the BANK is on**, which is not
    // always the first hole without scores. A hole whose four scores are in
    // is still the hole in play until the bank has passed — its tray is
    // where a tie for the bank is answered and the next hole is opened — and
    // the hole after it has no banker, no maximum and no bets yet. Landing
    // there would offer a keypad for a hole nobody can bet on.
    if (_bankerRound(rp)) {
      final hole = rp.bankerSummary?.currentHole;
      if (hole != null) {
        setState(() => _selectedHole = hole);
        return;
      }
    }
    final realIds = _orderedPlayers(sc, rp.round, rp.nassauSummary)
        .map((m) => m.player.id)
        .toSet();
    final order = _playOrderFor(rp);
    for (final h in order) {
      final hd = sc.holeData(h);
      if (hd == null) continue;
      final allScored = hd.scores
          .where((s) => realIds.contains(s.playerId))
          .where((s) => !_isInactiveAltShotPlayerAt(s.playerId, h))
          .every((s) => s.grossScore != null);
      if (!allScored && !rp.localPendingByHole.containsKey(h)) {
        setState(() => _selectedHole = h);
        return;
      }
    }
    setState(() => _selectedHole = order.isNotEmpty ? order.last : 18);
  }

  /// True iff *playerId* is the dimmed alt-shot partner on *hole*
  /// in a Triple Cup foursomes match.  Used by both the in-flight
  /// hot-spot check and the initial "jump to first unplayed" so the
  /// inactive partner never blocks a hole from counting as complete.
  bool _isInactiveAltShotPlayerAt(int playerId, int hole) {
    // A pair-match (scramble / alternate shot): the partner who does not hold
    // the side's one score on this hole is dimmed and never waited for.
    final fb = context.read<RoundProvider>().fourballSummary;
    if (fb != null && fb.isPartnerOnHole(playerId, hole)) return true;
    final tc = context.read<RoundProvider>().tripleCupSummary;
    if (tc == null) return false;
    for (final m in tc.matches) {
      if (m.segment != 'foursomes') continue;
      if (hole < m.startHole || hole > m.endHole) continue;
      final entry = m.players.firstWhere(
        (p) => p.playerId == playerId && !p.isPhantom,
        orElse: () => const TripleCupMatchPlayer(
            playerId: -1, name: '', shortName: '', teamNumber: 0),
      );
      if (entry.teamNumber == 0) return false;
      final active = m.activePlayerId(entry.teamNumber, hole);
      if (active == null) return false;
      return active != playerId;
    }
    return false;
  }

  /// Sentinel stored in [_pending] for a CLEARED score (the trailing-only Clear
  /// via the edit sheet). Dropped from effective scores so the cell reads blank,
  /// and mapped to a null gross on save so the server deletes the row.
  static const int _kClearedScore = -1;

  /// See `utils/effective_scores.dart`. The SYNC QUEUE is the third place a
  /// score lives, and this merge used to skip it — so on a course with poor
  /// signal every hole already finished and advanced past read as empty to
  /// anything asking whether the round was complete, while the grid drew
  /// them and the hole gate let you on.
  Map<int, int> _effectiveScores(Scorecard sc, int hole) => effectiveScores(
        sc,
        hole,
        queued: context.read<RoundProvider>().localPendingByHole,
        pending: _pending,
        clearedSentinel: _kClearedScore,
      );

  /// **Skip** (`handoff-score-entry-skip`): the keypad's cursor remembers
  /// where it is. [_cursorAfterPid] is the golfer last scored or skipped on
  /// [_cursorHole]; the next golfer owed a score is the first one DOWN the card
  /// from him, wrapping to the top. Both are ignored on any other hole, which
  /// is what resets them when the hole changes. Device-only, never saved.
  int? _cursorHole;
  int? _cursorAfterPid;
  int? _skipHole;
  final Set<int> _skipPids = <int>{};

  Set<int> get _skippedNow =>
      _skipHole == _selectedHole ? _skipPids : const <int>{};

  bool _owesScore(Membership m, Map<int, int> scores) {
    if (_isInactiveAltShotPlayer(m.player.id)) return false;
    if (m.isWithdrawnOnHole(_selectedHole)) return false;
    // Picked up on a Fourball hole past the close-out — see `_noScore`.
    if (_isNoScore(_selectedHole, m.player.id)) return false;
    return !scores.containsKey(m.player.id);
  }

  /// The next golfer owed a score, walking DOWN the card from [fromIdx]
  /// (exclusive) and wrapping. -1 when nobody else is owed one.
  int _nextOwedIdx(List<Membership> players, Map<int, int> scores,
      int fromIdx) {
    for (int k = 1; k <= players.length; k++) {
      final i = (fromIdx + k) % players.length;
      if (i == fromIdx) continue;
      if (_owesScore(players[i], scores)) return i;
    }
    return -1;
  }

  int _hotSpotIdx(List<Membership> players, Map<int, int> scores) {
    var from = -1;
    if (_cursorHole == _selectedHole && _cursorAfterPid != null) {
      from = players.indexWhere((p) => p.player.id == _cursorAfterPid);
    }
    for (int k = 1; k <= players.length; k++) {
      final i = (from + k) % players.length;
      if (_owesScore(players[i], scores)) return i;
    }
    return -1;
  }

  void _markSkipped(int playerId) {
    if (_skipHole != _selectedHole) {
      _skipHole = _selectedHole;
      _skipPids.clear();
    }
    _skipPids.add(playerId);
  }

  void _moveCursorFrom(int playerId) {
    _cursorHole = _selectedHole;
    _cursorAfterPid = playerId;
  }

  /// Holes the group abandoned at a mid-round withdrawal — voided for
  /// everyone, so no score is expected on them.
  Set<int> _killedHoles(List<Membership> players) {
    final out = <int>{};
    for (final m in players) {
      if (m.withdrewAfterHole != null &&
          m.withdrewKilledNextHole &&
          m.withdrewAfterHole! + 1 <= 18) {
        out.add(m.withdrewAfterHole! + 1);
      }
    }
    return out;
  }

  /// True iff every "real" player has a score at *hole*, treating the
  /// dimmed alt-shot partner on that hole as not-required.  *hole* is
  /// the hole being validated — must NOT be assumed to be _selectedHole
  /// because _allHolesScored iterates 1–18.
  ///
  /// Mid-round withdrawals relax this: a player who withdrew before *hole*
  /// isn't required, and a hole abandoned at a withdrawal needs no score.
  /// The line under a disabled next-hole button, naming who the group is
  /// still waiting on. Same rule the whole spec runs on: nothing is disabled
  /// without saying why.
  ///
  /// Names up to two golfers, then falls back to a count — four names would
  /// wrap onto three lines on the narrowest screen, and at that point the
  /// group has not started the hole anyway.
  ///
  /// **The count names the hole, because a bare number reads as holes.**
  /// `4 scores to go` was read as *four holes left to enter* on a shotgun
  /// round sitting on the 16th hole of the group's order — the golfer had
  /// three holes to play and the line looked off by one (Ranch Solano,
  /// 17 Sep 2026). It was right; it just dropped the only word that said what
  /// it was counting. The named form never had that problem, which is why
  /// only the fallback needed fixing.
  Widget _missingScoresNote(
      BuildContext ctx, List<Membership> players, Map<int, int> scores) {
    final waiting = players
        .where((m) =>
            !m.isWithdrawnOnHole(_selectedHole) &&
            !_isInactiveAltShotPlayerAt(m.player.id, _selectedHole) &&
            !scores.containsKey(m.player.id))
        .map((m) => m.player.shortName.isNotEmpty
            ? m.player.shortName
            : m.player.name)
        .toList();
    if (waiting.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(ctx);
    // At Banker's betting stage the thing being waited for is the bets, and
    // `4 scores to go` over a screen with no way to enter one reads as a
    // fault.
    final text = _bankerBetsOpen(ctx.read<RoundProvider>(), scores)
        ? 'Lock the bets on hole $_selectedHole to enter scores'
        : waiting.length <= 2
            ? 'Waiting on ${waiting.join(" and ")}'
            : '${waiting.length} scores to go on hole $_selectedHole';
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        text,
        style: theme.textTheme.bodySmall
            ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      ),
    );
  }

  bool _allScored(List<Membership> players, Map<int, int> scores, int hole) {
    if (_killedHoles(players).contains(hole)) return true;
    return players.every((m) =>
        m.isWithdrawnOnHole(hole) ||
        _isInactiveAltShotPlayerAt(m.player.id, hole) ||
        scores.containsKey(m.player.id));
  }

  /// True iff the given player is the dimmed partner on the current
  /// hole of a Triple Cup foursomes (alt-shot) match.  Used to skip
  /// them in hot-spot and all-scored computations.
  bool _isInactiveAltShotPlayer(int playerId) {
    final fb = context.read<RoundProvider>().fourballSummary;
    if (fb != null && fb.isPartnerOnHole(playerId, _selectedHole)) return true;
    final tc = context.read<RoundProvider>().tripleCupSummary;
    if (tc == null) return false;
    final hole = _selectedHole;
    for (final m in tc.matches) {
      if (m.segment != 'foursomes') continue;
      if (hole < m.startHole || hole > m.endHole) continue;
      final onTeam = m.players.firstWhere(
        (p) => p.playerId == playerId && !p.isPhantom,
        orElse: () => const TripleCupMatchPlayer(
            playerId: -1, name: '', shortName: '', teamNumber: 0),
      );
      if (onTeam.teamNumber == 0) return false;
      final active = m.activePlayerId(onTeam.teamNumber, hole);
      if (active == null) return false;
      return active != playerId;
    }
    return false;
  }

  /// The two kinds of gap, kept APART — holes nobody has played, and holes
  /// waiting on one golfer.
  ///
  /// They used to be one count, and the dialog called both "no score".
  /// Reported from the course (26 Oct 2026): a Sixes round warned `1 hole
  /// still has no score` about a hole with three of four. That is how a
  /// golfer learns to disbelieve the warning, and he did — he completed
  /// anyway, which was the right call and should not have needed guessing.
  ({List<int> blank, List<int> awaiting}) _holeGaps(
      Scorecard sc, List<Membership> players) {
    final rp = context.read<RoundProvider>();
    final blank = <int>[], awaiting = <int>[];
    for (final h in _playOrderFor(rp)) {
      final scores = _effectiveScores(sc, h);
      if (_allScored(players, scores, h)) continue;
      // Nobody at all, or somebody missing: the server completes a round on
      // hole COVERAGE, so only the first kind actually blocks anything —
      // but a group still wants to know about the second before locking.
      (scores.isEmpty ? blank : awaiting).add(h);
    }
    return (blank: blank, awaiting: awaiting);
  }

  /// True once any score has been entered (saved or pending) — gates the
  /// app-bar Exit (✕) on casual rounds: before any score, the back arrow
  /// returns to the launch page (to edit config/tees); after, ✕ exits.
  bool get _hasAnyScore {
    if (_pending.keys.any(_hasRealPending)) return true;
    final rp = context.read<RoundProvider>();
    // Saved scores in the loaded scorecard — reflects a just-saved hole even
    // before the round detail (foursome.hasAnyScore) reloads.
    final sc = rp.scorecard;
    if (sc != null) {
      for (final h in _playOrderFor(rp)) {
        if (_effectiveScores(sc, h).isNotEmpty) return true;
      }
    }
    final fs = rp.round?.foursomes
        .where((f) => f.id == widget.foursomeId)
        .firstOrNull;
    return fs?.hasAnyScore ?? false;
  }

  static Map<int, Map<int, int>> _mergePending(
    Map<int, Map<int, int>> dbPending,
    Map<int, Map<int, int>> uiEdits,
  ) {
    final result = <int, Map<int, int>>{};
    for (final e in dbPending.entries) result[e.key] = Map.from(e.value);
    for (final e in uiEdits.entries) {
      result[e.key] = {...(result[e.key] ?? {}), ...e.value};
    }
    return result;
  }

  /// A clear STORES [_kClearedScore] rather than removing the entry.
  ///
  /// Removing it clears a score the phone has not sent yet and does nothing
  /// at all to one the server already holds — the merge still carries the
  /// saved value, so the box never changes. Reported on Rabbit as "clear does
  /// not appear to do anything" (Paul, 31 Oct 2026); this screen's Clear had
  /// the identical no-op. Everything else for it was already here — the
  /// sentinel, its merge filter, both payload mappings and the Banker strip's
  /// — and only the writer was missing.
  void _selectScore(Membership player, int score, int hole) {
    setState(() {
      _pending.putIfAbsent(hole, () => <int, int>{})[player.player.id] = score;
    });
  }

  /// Pending entries for [hole] that are real scores — a map holding only
  /// clears is not "something typed".
  bool _hasRealPending(int hole) =>
      (_pending[hole] ?? const {}).values.any((v) => v != _kClearedScore);



  // ── Navigation ───────────────────────────────────────────────────────────────

  void _advance() {
    final n = _nextHoleInOrder(context.read<RoundProvider>());
    if (n != null) setState(() { _selectedHole = n; _editHotPid = null; });
  }

  void _retreat() {
    final p = _prevHoleInOrder(context.read<RoundProvider>());
    if (p != null) setState(() { _selectedHole = p; _editHotPid = null; });
  }

  /// Whether [h] may be navigated to from the hole strip. You can tap BACK to any
  /// hole already reached, or the CURRENT hole (the first unplayed in play order),
  /// but NOT jump ahead to a future unplayed hole — scores are always entered in
  /// play order, so the round stays gapless.
  bool _canSelectHole(int h) {
    final rp = context.read<RoundProvider>();
    final sc = rp.scorecard;
    if (sc == null) return true;
    for (final ph in _playOrderFor(rp)) {
      if (ph == h) return true;                       // reached it at/before frontier
      if (_effectiveScores(sc, ph).isEmpty) return false;  // an earlier hole is unplayed
    }
    return false;
  }

  /// Guarded hole selection used by the hole-number strip. Jumping ahead to an
  /// unplayed hole is refused (with a hint) so entry stays in play order.
  void _selectHole(int h) {
    if (_canSelectHole(h)) {
      setState(() { _selectedHole = h; _editHotPid = null; });
    } else {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Enter holes in order — finish the current hole first.'),
        duration: Duration(seconds: 2),
      ));
    }
  }

  // ── Save & advance ───────────────────────────────────────────────────────────

  Future<void> _saveAndAdvance(
    BuildContext ctx,
    List<Membership> players,
    int par,
  ) async {
    final scoreEdits = _pending[_selectedHole];

    if ((scoreEdits == null || scoreEdits.isEmpty) &&
        true) {
      // **Nothing to SAVE is not nothing to SEND.** Auto-advance posts the
      // hole the instant the last score lands, so by the time the group picks
      // its count there are no score edits left — and this return used to walk
      // straight on, leaving the pick held. The next hole's first score then
      // settled this one, and the count the group chose was never recorded:
      // 4 balls read as 0 on the board. Found on the course, hole 2.
      await _flushFortyBalls();
      if (!mounted) return;
      _advance();
      return;
    }

    final rp = context.read<RoundProvider>();

    // Submit scores if any.
    if (scoreEdits != null && scoreEdits.isNotEmpty) {
      final scores = scoreEdits.entries
          .map((e) => <String, int?>{
                'player_id': e.key,
                // Cleared sentinel → null gross so the server deletes the row.
                'gross_score': e.value == _kClearedScore ? null : e.value,
              })
          .toList();
      final ok = await rp.submitHole(
        foursomeId: widget.foursomeId,
        holeNumber: _selectedHole,
        scores:     scores,
      );
      if (!mounted) return;
      if (!ok) {
        ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
          content: Text(rp.error ?? 'Failed to save hole.'),
          backgroundColor: Theme.of(ctx).colorScheme.error,
          action: SnackBarAction(
            label: 'Retry',
            textColor: Theme.of(ctx).colorScheme.onError,
            onPressed: () => _saveAndAdvance(ctx, players, par),
          ),
        ));
        return;
      }
      setState(() { _pending.remove(_selectedHole); });
    }

    // Submit skins junk if any.

    // Immediate reload (may be before sync drains — that's fine, gives quick
    // feedback for other games like Nassau/Skins that recalculate server-side).
    // **The count goes with the hole it belongs to**, and before `_advance()`
    // moves `_selectedHole` out from under it. `waitUntilIdle` first because
    // the scores have to be ON the server: that is exactly what the server
    // checks a count against.
    await _flushFortyBalls();
    if (!mounted) return;

    _loadGameSummaries(rp);

    // Definitive reload after sync drain — guarantees match play and other
    // tournament-level summaries reflect the just-submitted score.  Uses
    // waitUntilIdle() so it fires correctly whether the drain is instant
    // (localhost) or delayed (real network).
    context.read<SyncService>().waitUntilIdle().then((_) {
      if (mounted) _loadGameSummaries(context.read<RoundProvider>());
    });

    if (_bankerRound(rp)) {
      // **It stays here now.** This used to pop back to `banker_screen` to
      // resolve the hole and settle the bank, which is the two-screen loop
      // `~/Downloads/handoff-banker-score-entry` folds into one: the tray
      // reports the three one-on-ones and its forward button opens the next
      // hole. The summary still has to be refreshed, because the resolution
      // is the server's.
      await context.read<SyncService>().waitUntilIdle();
      if (!mounted) return;
      await context.read<RoundProvider>().loadBanker(widget.foursomeId);
      if (!mounted) return;
      // A changed score re-decides the hole, so a tie pick made against the
      // old one is no longer an answer to anything.
      setState(() => _bankerTiePick = null);
      return;
    }
    _advance();
  }

  /// True when Banker owns this round, in which case the hole is not finished
  /// when the scores are — the three bets still have to resolve and the bank
  /// still has to pass.
  /// 40 Balls does not finish with its scores either: the group still has to
  /// say how many of the nets count, and the pager holds it there until it
  /// does.
  ///
  /// **And that THIS group is in the pool.** 40 Balls can be played by four
  /// of a sixty-player event's fifteen groups, and a group that is not in it
  /// has no balls to count — so it enters on the ordinary inline picker and
  /// is never shown the ball control. The server answers it
  /// (`Foursome.plays_forty_balls`); a client deriving it would need a row in
  /// a join table it does not hold.
  ///
  /// This is the ONE place the question is asked. It was five, and four of
  /// them read `active_games` alone — which is the shape that leaves a
  /// control reachable from one screen and not another.
  bool _fortyBallsRound(RoundProvider rp) {
    if (!_activeGames(rp.round).contains('forty_balls')) return false;
    final round = rp.round;
    if (round == null || round.foursomes.isEmpty) return true;
    return round.foursomes
        .firstWhere((f) => f.id == widget.foursomeId,
            orElse: () => round.foursomes.first)
        .playsFortyBalls;
  }

  /// Rounds that enter scores on the keypad rather than the inline picker:
  /// 40 Balls, where it began, and Annandale Friday, whose packet asks for
  /// the same entry (E2+3) because five or six golfers is a lot of inline
  /// pickers. The keypad is the same widget in both, so a `4` means the same
  /// thing on either card.
  /// **Every round enters on the keypad** (`handoff-score-entry-template`): a
  /// game with a tray of its own uses it, and every other game gets the generic
  /// one. The old inline picker is no longer drawn for any round on this screen.
  bool _keypadRound(RoundProvider rp) =>
      _hasSpecificTray(rp) || _genericTrayRound(rp);

  /// A game with NO tray of its own — Irish Rumble, Better Ball, Hot Seat, a
  /// cup match, a tournament group game — which takes the generic tray: this
  /// hole's scores and each golfer's gross against par.
  bool _genericTrayRound(RoundProvider rp) =>
      !_hasSpecificTray(rp) && rp.round != null && rp.scorecard != null;

  /// This round's game owns a keypad and a tray of its own (the old
  /// `_keypadRound`).
  bool _hasSpecificTray(RoundProvider rp) {
    final games = _activeGames(rp.round);
    final primary = _resolvePrimaryFamily(rp.round?.primaryGame, games);
    return _fortyBallsRound(rp) ||
        primary == GameIds.annandaleFriday ||
        // Sixes enters on the keypad as of `handoff-sixes-score-entry`. It
        // is the primary test rather than membership of `games`, because a
        // round can carry Sixes as a side game without its screen.
        primary == GameIds.sixes ||
        // Stroke Play, per `~/Downloads/handoff-stroke-play`. The primary
        // test again: Stroke Play is also the overlay the server emits for
        // every individual-ball round, and a Nassau round must not have its
        // entry changed by it.
        primary == GameIds.strokePlay ||
        // Stableford is Stroke Play score entry with points
        // (`handoff-stableford-score-entry`, 11 Nov 2026).
        primary == GameIds.stableford ||
        // Tilt is Stableford's card and tray with a multiplier.
        primary == GameIds.tilt ||
        // Six Point Scotch is Fourball's rows and keypad with its own tray.
        primary == GameIds.sixPointScotch ||
        // Wolf Hammer: the call and the hammer above, the junk checklist and a
        // dot tray below.
        primary == GameIds.wolfHammer ||
        // Las Vegas, per `~/Downloads/handoff-vegas-score-entry`.
        primary == GameIds.vegas ||
        // Fourball, per `~/Downloads/handoff-fourball-score-entry`.
        primary == GameIds.fourball ||
        // Singles Match — the same card and tray with one golfer a side
        // (`~/Downloads/handoff-singles-match-score-entry`).
        primary == GameIds.match18 ||
        // Nassau, per `~/Downloads/handoff-nassau-score-entry`. The primary
        // test again: Nassau also rides as a subset SIDE bet
        // (`docs/parallel-games.md`), and a side bet must not change how the
        // round's own game is entered.
        primary == GameIds.nassau ||
        // Nassau Nine — the Nassau card and tray over one match.
        primary == GameIds.nassauNine ||
        // Skins, per `~/Downloads/handoff-skins-score-entry`. Primary again,
        // and it matters most here: Skins is the commonest SIDE game in the
        // app, and a side game must not take over the entry of the round's
        // own one.
        primary == GameIds.skins ||
        // Multi-Group Skins — the Skins card and tray over the whole field
        // (Paul, 10 Nov 2026). Only where the pool is the round's primary:
        // on a tournament it rides beside Stroke Play, which owns the entry.
        primary == GameIds.multiSkins ||
        // Banker, per `~/Downloads/handoff-banker-score-entry`, which folds
        // the betting into this screen: the max and the three bets on the
        // tee, the calls in the air, then the keypad and the tray.
        primary == GameIds.banker ||
        // Triple Cup, per `handoff-triple-cup-score-entry` (11 Nov 2026):
        // the same keypad and tray over a round cut in thirds.
        primary == GameIds.tripleCup ||
        // The Mini Singles bracket, per `handoff-mini-singles-score-entry`.
        _miniSinglesRound(rp) ||
        // …and its group of three, per
        // `handoff-mini-singles-three-score-entry`.
        _threeRound(rp) ||
        // Points 5-3-1, per `handoff-points-score-entry`.
        _pointsRound(rp) ||
        // …and the solo games, per `handoff-solo-score-entry`.
        _soloRound(rp);
  }

  /// **This group is playing a Mini Singles bracket on this screen** — a
  /// casual Match Play foursome, or a tournament group whose round carries
  /// the bracket as one of its games.
  ///
  /// Not a primary test, on purpose: in a tournament the bracket is a game
  /// the TD switched on beside the stroke play the round is scored on, and
  /// the packet gives THIS tray to that screen. What it must not do is take
  /// the tray from a game that has one of its own, so those primaries are
  /// named. Stroke Play is not among them — its tray reports a place in the
  /// field, which the leaderboard still does, and two trays cannot both rise.
  ///
  /// Four golfers: a threesome plays a different game under the same slug.
  bool _miniSinglesRound(RoundProvider rp) {
    final games = _activeGames(rp.round);
    if (!games.contains(GameIds.matchPlay)) return false;
    final fs = rp.round?.foursomes
        .where((f) => f.id == widget.foursomeId)
        .firstOrNull;
    if (fs == null || fs.realPlayers.length != 4) return false;
    const owners = {
      GameIds.annandaleFriday, GameIds.sixes, GameIds.vegas,
      GameIds.fourball, GameIds.match18, GameIds.nassau, GameIds.nassauNine,
      GameIds.skins, GameIds.multiSkins, GameIds.banker, GameIds.tripleCup,
    };
    final primary = _resolvePrimaryFamily(rp.round?.primaryGame, games);
    return primary == null || !owners.contains(primary);
  }

  /// **A group of THREE playing Match Play** — points over the front (and
  /// while 2nd is level), then the finals. Same slug as the four-man
  /// bracket, a different game, so the golfer count is what tells them
  /// apart; and the same tray-owner exclusions apply.
  bool _threeRound(RoundProvider rp) {
    final games = _activeGames(rp.round);
    if (!games.contains(GameIds.matchPlay) &&
        !games.contains('three_person_match')) {
      return false;
    }
    final fs = rp.round?.foursomes
        .where((f) => f.id == widget.foursomeId)
        .firstOrNull;
    if (fs == null || fs.realPlayers.length != 3) return false;
    const owners = {
      GameIds.sixes, GameIds.vegas, GameIds.nassau, GameIds.nassauNine,
      GameIds.skins, GameIds.multiSkins, GameIds.banker, GameIds.tripleCup,
      GameIds.points531, GameIds.wolf, GameIds.rabbit, GameIds.survivor,
    };
    final primary = _resolvePrimaryFamily(rp.round?.primaryGame, games);
    return primary == null || !owners.contains(primary);
  }

  /// **Points 5-3-1 is the round's game** — three golfers, the keypad and the
  /// dark tray. Points plays HERE: setup sends the group to `/score-entry`
  /// and nothing pushes `/points-531`, so the tray built on that screen was
  /// never seen (Paul, 11 Nov 2026: "my sim shows old entry style").
  bool _pointsRound(RoundProvider rp) {
    final games = _activeGames(rp.round);
    if (!games.contains(GameIds.points531)) return false;
    if (_resolvePrimaryFamily(rp.round?.primaryGame, games) != GameIds.points531) {
      return false;
    }
    final fs = rp.round?.foursomes
        .where((f) => f.id == widget.foursomeId)
        .firstOrNull;
    return fs != null && fs.realPlayers.length == 3;
  }

  /// **A solo round** — one golfer against par, and the card is the
  /// server's. `soloSummary` says it is configured; until then the screen
  /// keeps its old layout so a golfer is never looking at nothing.
  bool _soloRound(RoundProvider rp) =>
      soloVariantOf(_activeGames(rp.round)) != null &&
      rp.soloSummary?['configured'] == true;

  int? _soloCardAsked;

  void _ensureSoloCard(RoundProvider rp) {
    if (!_soloRound(rp)) return;
    if (rp.soloHoleCard(_selectedHole) != null) {
      _soloCardAsked = null;
      return;
    }
    if (_soloCardAsked == _selectedHole) return;
    _soloCardAsked = _selectedHole;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<RoundProvider>()
          .loadSoloHole(widget.foursomeId, _selectedHole);
    });
  }

  SoloHoleCard? _soloCard(RoundProvider rp) =>
      _soloRound(rp) ? rp.soloHoleCard(_selectedHole) : null;

  int? _pointsCardAsked;

  /// Make sure the hole on screen has a Points card (a save drops every
  /// other hole's — a posted hole moves the standing on all of them).
  void _ensurePointsCard(RoundProvider rp) {
    if (!_pointsRound(rp)) return;
    if (rp.pointsHole(_selectedHole) != null) {
      _pointsCardAsked = null;
      return;
    }
    if (_pointsCardAsked == _selectedHole) return;
    _pointsCardAsked = _selectedHole;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<RoundProvider>()
          .loadPointsHole(widget.foursomeId, _selectedHole);
    });
  }

  PointsHoleCard? _pointsCard(RoundProvider rp) =>
      _pointsRound(rp) ? rp.pointsHole(_selectedHole) : null;

  int? _threeCardAsked;

  /// Make sure the hole on screen has a three-man card (see
  /// `_ensureMiniSinglesCard`: a save drops every other hole's, because a
  /// posted hole can move the finalists).
  void _ensureThreeCard(RoundProvider rp) {
    if (!_threeRound(rp)) return;
    if (rp.miniSinglesThreeHole(_selectedHole) != null) {
      _threeCardAsked = null;
      return;
    }
    if (_threeCardAsked == _selectedHole) return;
    _threeCardAsked = _selectedHole;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<RoundProvider>()
          .loadMiniSinglesThreeHole(widget.foursomeId, _selectedHole);
    });
  }

  MiniSinglesThreeCard? _threeCard(RoundProvider rp) =>
      _threeRound(rp) ? rp.miniSinglesThreeHole(_selectedHole) : null;

  /// The hole we have asked the server for; see `_ensureFourballCard`.
  int? _miniSinglesCardAsked;

  /// **Make sure the hole on screen has a Mini Singles card.** A save drops
  /// every other hole's card — editing a back-nine hole can change who won a
  /// semi that played on, and with it both back-nine pairings.
  void _ensureMiniSinglesCard(RoundProvider rp) {
    if (!_miniSinglesRound(rp)) return;
    if (rp.miniSinglesHole(_selectedHole) != null) {
      _miniSinglesCardAsked = null;
      return;
    }
    if (_miniSinglesCardAsked == _selectedHole) return;
    _miniSinglesCardAsked = _selectedHole;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<RoundProvider>()
          .loadMiniSinglesHole(widget.foursomeId, _selectedHole);
    });
  }

  /// The Mini Singles card for the hole on screen.
  MiniSinglesHoleCard? _miniSinglesCard(RoundProvider rp) =>
      _miniSinglesRound(rp) ? rp.miniSinglesHole(_selectedHole) : null;

  /// This hole ends in a TRAY — Annandale Friday's, Sixes' or Stroke Play's.
  /// Those read the server's result for the hole, so the scorer stays on it
  /// to see one.
  bool _raisesTray(RoundProvider rp) =>
      rp.annandaleFridaySummary != null ||
      _sixesCard(rp) != null ||
      _vegasCard(rp) != null ||
      _fourballCard(rp) != null ||
      _tripleCupCard(rp) != null ||
      _miniSinglesCard(rp) != null ||
      _threeCard(rp) != null ||
      _pointsCard(rp) != null ||
      _soloCard(rp) != null ||
      _singlesCard(rp) != null ||
      _nassauCard(rp) != null ||
      _skinsCard(rp) != null ||
      _scotchCard(rp) != null ||
      _whCard(rp) != null ||
      _bankerHoleOpen(rp) ||
      _strokePlayCard(rp) != null ||
      _genericTrayRound(rp);

  /// Oakmont SWAT is this round's game — gross rows, the phantom card and its
  /// own tray.
  bool _swatRound(RoundProvider rp) =>
      _activeGames(rp.round).contains(GameIds.swat);

  int? _swatCardAsked;

  /// The SWAT card for the hole on screen, fetched when the save did not
  /// bring one (a hole opened without posting, or a card a save dropped).
  SwatHoleCard? _swatCard(RoundProvider rp) {
    if (!_swatRound(rp)) return null;
    final raw = rp.swatHole(_selectedHole);
    if (raw == null) {
      if (_swatCardAsked != _selectedHole) {
        _swatCardAsked = _selectedHole;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          context.read<RoundProvider>()
              .loadSwatHole(widget.foursomeId, _selectedHole);
        });
      }
      return null;
    }
    _swatCardAsked = null;
    return SwatHoleCard.fromJson(raw);
  }

  /// The hole we have asked the server for; see `_ensureSixesCard`.
  int? _sixesCardAsked;

  /// **Make sure the hole on screen has a Sixes card.** Without one the
  /// keypad is not drawn. A save drops every other hole's card because they
  /// can be stale, and that races the fetch the forward button started — the
  /// next hole's card can arrive first and then be thrown away by the
  /// response to an earlier save. Same hole Rabbit showed on a phone.
  void _ensureSixesCard(RoundProvider rp) {
    if (_activeGames(rp.round).contains(GameIds.sixes) != true) return;
    if (rp.sixesHole(_selectedHole) != null) {
      _sixesCardAsked = null;
      return;
    }
    if (_sixesCardAsked == _selectedHole) return;
    _sixesCardAsked = _selectedHole;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<RoundProvider>()
          .loadSixesHole(widget.foursomeId, _selectedHole);
    });
  }

  /// The Sixes card for the hole on screen, when this round is playing it.
  SixesHoleCard? _sixesCard(RoundProvider rp) {
    final games = _activeGames(rp.round);
    if (_resolvePrimaryFamily(rp.round?.primaryGame, games) != GameIds.sixes) {
      return null;
    }
    return rp.sixesHole(_selectedHole);
  }

  /// The hole we have asked the server for; see `_ensureStrokePlayCard`.
  int? _strokePlayCardAsked;

  /// **Make sure the hole on screen has a Stroke Play card.** Same gap Sixes
  /// and Rabbit both showed on a phone: a save drops every other hole's card
  /// because they can be stale, and that races the fetch the forward button
  /// started — so without this the keypad is simply not drawn.
  void _ensureStrokePlayCard(RoundProvider rp) {
    // Stableford's card is the same shape from its own endpoint, and it is
    // fetched only where Stableford owns the entry.
    if (_stablefordPrimary(rp)) {
      if (rp.stablefordHole(_selectedHole) != null) {
        _strokePlayCardAsked = null;
        return;
      }
      if (_strokePlayCardAsked == _selectedHole) return;
      _strokePlayCardAsked = _selectedHole;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final rp2 = context.read<RoundProvider>();
        if (_tiltPrimary(rp2)) {
          rp2.loadTiltHole(widget.foursomeId, _selectedHole);
        } else {
          rp2.loadStablefordHole(widget.foursomeId, _selectedHole);
        }
      });
      return;
    }
    if (!_activeGames(rp.round).contains(GameIds.strokePlay)) return;
    if (rp.strokePlayHole(_selectedHole) != null) {
      _strokePlayCardAsked = null;
      return;
    }
    if (_strokePlayCardAsked == _selectedHole) return;
    _strokePlayCardAsked = _selectedHole;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<RoundProvider>()
          .loadStrokePlayHole(widget.foursomeId, _selectedHole);
    });
  }

  /// The round's entry is the POINTS tray — Stableford's, or Tilt's, which is
  /// the same card with a multiplier and takes the same slot.
  bool _stablefordPrimary(RoundProvider rp) {
    final p =
        _resolvePrimaryFamily(rp.round?.primaryGame, _activeGames(rp.round));
    return p == GameIds.stableford || p == GameIds.tilt;
  }

  bool _tiltPrimary(RoundProvider rp) =>
      _resolvePrimaryFamily(rp.round?.primaryGame, _activeGames(rp.round)) ==
      GameIds.tilt;

  /// The Stroke Play card for the hole on screen, when it is the primary —
  /// **or the Stableford card**, which is the same model and the same tray
  /// with points. Everything that reads this (the tray, the keypad's
  /// strokes, the auto-post) therefore serves both without a second branch.
  StrokePlayHoleCard? _strokePlayCard(RoundProvider rp) {
    if (_stablefordPrimary(rp)) {
      if (_miniSinglesRound(rp) || _threeRound(rp)) return null;
      return rp.stablefordHole(_selectedHole);
    }
    final games = _activeGames(rp.round);
    if (_resolvePrimaryFamily(rp.round?.primaryGame, games) != GameIds.strokePlay) {
      return null;
    }
    // A group playing a Mini Singles bracket gets THAT tray: two cannot
    // both rise, and the place in the field is still on the leaderboard.
    if (_miniSinglesRound(rp) || _threeRound(rp)) return null;
    return rp.strokePlayHole(_selectedHole);
  }

  /// The hole we have asked the server for; see `_ensureVegasCard`.
  int? _vegasCardAsked;

  /// **Make sure the hole on screen has a Las Vegas card.** Same gap Sixes,
  /// Rabbit and Wolf each showed on a phone: a save drops every other hole's
  /// card because they can be stale, and that races the fetch the forward
  /// button started — so without this the keypad is simply not drawn.
  void _ensureVegasCard(RoundProvider rp) {
    if (!_activeGames(rp.round).contains(GameIds.vegas)) return;
    if (rp.vegasHole(_selectedHole) != null) {
      _vegasCardAsked = null;
      return;
    }
    if (_vegasCardAsked == _selectedHole) return;
    _vegasCardAsked = _selectedHole;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<RoundProvider>()
          .loadVegasHole(widget.foursomeId, _selectedHole);
    });
  }

  /// The Las Vegas card for the hole on screen, when it is the primary.
  VegasHoleCard? _vegasCard(RoundProvider rp) {
    final games = _activeGames(rp.round);
    if (_resolvePrimaryFamily(rp.round?.primaryGame, games) != GameIds.vegas) {
      return null;
    }
    return rp.vegasHole(_selectedHole);
  }

  /// The hole we have asked the server for; see `_ensureFourballCard`.
  int? _fourballCardAsked;

  /// **Make sure the hole on screen has a Fourball card.** Same gap Sixes,
  /// Rabbit, Wolf and Las Vegas each showed: a save drops every other hole's
  /// card because they can be stale — and here they genuinely can, since
  /// editing one hole can undo a close-out and change whether the LATER
  /// holes count at all.
  void _ensureFourballCard(RoundProvider rp) {
    if (!_activeGames(rp.round).contains(GameIds.fourball)) return;
    if (rp.fourballHole(_selectedHole) != null) {
      _fourballCardAsked = null;
      return;
    }
    if (_fourballCardAsked == _selectedHole) return;
    _fourballCardAsked = _selectedHole;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<RoundProvider>()
          .loadFourballHole(widget.foursomeId, _selectedHole);
    });
  }

  /// The hole we have asked the server for; see `_ensureFourballCard`.
  int? _tripleCupCardAsked;

  /// **Make sure the hole on screen has a Triple Cup card.** No card means
  /// no tray, and a save drops every other hole's card because they can be
  /// stale — a posted hole moves the match and the cup on all of them.
  void _ensureTripleCupCard(RoundProvider rp) {
    if (!_activeGames(rp.round).contains(GameIds.tripleCup)) return;
    if (rp.tripleCupHole(_selectedHole) != null) {
      _tripleCupCardAsked = null;
      return;
    }
    if (_tripleCupCardAsked == _selectedHole) return;
    _tripleCupCardAsked = _selectedHole;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<RoundProvider>()
          .loadTripleCupHole(widget.foursomeId, _selectedHole);
    });
  }

  /// The Triple Cup card for the hole on screen, when it is the primary.
  TripleCupHoleCard? _tripleCupCard(RoundProvider rp) {
    final games = _activeGames(rp.round);
    if (_resolvePrimaryFamily(rp.round?.primaryGame, games) != GameIds.tripleCup) {
      return null;
    }
    return rp.tripleCupHole(_selectedHole);
  }

  /// The Fourball card for the hole on screen, when it is the primary.
  /// The scramble match's drive picker for the hole on screen, or null when
  /// this round plays no drive quota.
  FourballHoleCard? _pairDriveCard(RoundProvider rp) {
    final c = rp.fourballHole(_selectedHole);
    return (c != null && c.ballFormat == 'scramble' && c.drive != null)
        ? c : null;
  }

  /// A scramble match with a drive quota is not finished with a hole until
  /// each side has said whose drive it took — the tournament holds its
  /// next-hole button the same way ("Pick whose drive").
  String? _driveHold(RoundProvider rp) {
    final c = _pairDriveCard(rp);
    if (c == null) return null;
    return c.drive!.sides.any((s) => s.picked == null)
        ? 'Pick whose drive' : null;
  }

  FourballHoleCard? _fourballCard(RoundProvider rp) {
    final games = _activeGames(rp.round);
    if (_resolvePrimaryFamily(rp.round?.primaryGame, games) != GameIds.fourball) {
      return null;
    }
    return rp.fourballHole(_selectedHole);
  }

  /// The hole we have asked the server for; see `_ensureFourballCard`.
  int? _singlesCardAsked;

  /// **Make sure the hole on screen has a Singles Match card**, for the
  /// reason every other one of these exists: without a card the keypad is
  /// not drawn at all.
  void _ensureSinglesCard(RoundProvider rp) {
    if (!_activeGames(rp.round).contains(GameIds.match18)) return;
    if (rp.singlesHole(_selectedHole) != null) {
      _singlesCardAsked = null;
      return;
    }
    if (_singlesCardAsked == _selectedHole) return;
    _singlesCardAsked = _selectedHole;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<RoundProvider>()
          .loadSinglesHole(widget.foursomeId, _selectedHole);
    });
  }

  /// The Singles Match card for the hole on screen, when it is the primary.
  ///
  /// **The primary test matters more here than anywhere else**: a Singles
  /// Match can ride as a subset SIDE bet alongside a Sixes or Nassau
  /// primary (`docs/parallel-games.md`), and a side bet must not take over
  /// the screen's entry.
  FourballHoleCard? _singlesCard(RoundProvider rp) {
    final games = _activeGames(rp.round);
    if (_resolvePrimaryFamily(rp.round?.primaryGame, games) != GameIds.match18) {
      return null;
    }
    return rp.singlesHole(_selectedHole);
  }

  /// **The bets on this hole are still being made.**
  ///
  /// A Banker hole is bought before it is played: the banker sets the max,
  /// the three bet, the bets are LOCKED, and only then is there anything to
  /// score. The keypad used to be up from the moment the hole opened, with
  /// the bets card under the golfers and behind it — so the first thing a
  /// group saw on the tee was a score pad for a hole nobody had bet on
  /// (Paul, 10 Nov 2026: "the score entry screen appears before setting the
  /// bets"). While this is true the keypad is not drawn at all.
  ///
  /// **A score already on the hole ends it**, whatever the lock says: a
  /// round under way from a build that let scores in first must not be left
  /// with a keypad that never comes.
  bool _bankerBetsOpen(RoundProvider rp, Map<int, int> scores) {
    if (!_bankerRound(rp)) return false;
    final h = rp.bankerSummary?.current;
    if (h == null || h.hole != _selectedHole) return false;
    if (h.bankerId == null || h.locked || h.resolved) return false;
    return scores.isEmpty;
  }

  /// This hole ends in Banker's tray.
  ///
  /// **Deliberately NOT `_bankerTrayState`**, which requires the hole to be
  /// RESOLVED — and a hole resolves only once its scores are posted. Asking
  /// the strict question here would have meant the hole never posted
  /// itself, so the tray never rose, so the hole never resolved: the
  /// shipped-and-unreachable shape, with the two halves holding each other
  /// shut.
  bool _bankerHoleOpen(RoundProvider rp) {
    if (!_bankerRound(rp)) return false;
    final h = rp.bankerSummary?.current;
    return h != null && h.hole == _selectedHole && h.lines.isNotEmpty;
  }

  /// Banker's hole, when Banker is the primary and the hole is RESOLVED.
  ///
  /// **No fetch, and no `*_hole_card` endpoint.** Every other game's summary
  /// reports the ROUND, so its tray needed a per-hole card; `banker_summary`
  /// already answers for the hole in play (`current`) because that is the
  /// whole subject of this game. Adding one would have been a second place
  /// the chain and the next banker are composed.
  BankerHoleState? _bankerTrayState(RoundProvider rp) {
    if (!_bankerRound(rp)) return null;
    final h = rp.bankerSummary?.current;
    if (h == null || h.hole != _selectedHole || !h.resolved) return null;
    return h;
  }

  /// Who the group picked on a tie for the bank, and why. Cleared whenever a
  /// score changes — the pick belongs to a result that no longer stands.
  int? _bankerTiePick;
  String _bankerTieReason = kBankerTieHoledFirst;

  /// The card's golfers as `(id, first)`, for the bets card and the tray.
  List<({int id, String first})> _bankerRoster(List<Membership> players) => [
        for (final m in players)
          if (!m.player.isPhantom)
            (id: m.player.id, first: m.player.name.split(' ').first),
      ];

  /// One declaration on the hole — a max, a bet, the lock, a call. **The
  /// server owns the sequence**, so a late call comes back 409 rather than
  /// quietly moving money after the banker teed off; this only sends it.
  Future<void> _bankerDeclare(RoundProvider rp, {
    double? maxBet,
    List<Map<String, dynamic>>? bets,
    bool? lock,
    int? double_,
    int? undouble,
    bool? counter,
  }) async {
    setState(() => _bankerBusy = true);
    try {
      final s = await context.read<AuthProvider>().client.postBankerHole(
          widget.foursomeId,
          holeNumber: _selectedHole,
          maxBet: maxBet, bets: bets, lock: lock,
          double_: double_, undouble: undouble, counter: counter);
      rp.setBankerSummary(s);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyError(e))));
    } finally {
      if (mounted) setState(() => _bankerBusy = false);
    }
  }

  bool _bankerBusy = false;

  /// Open the next hole, answering a tie when there is one.
  Future<void> _bankerAdvance(RoundProvider rp) async {
    setState(() => _bankerBusy = true);
    try {
      final s = await context.read<AuthProvider>().client.postBankerAdvance(
          widget.foursomeId,
          afterHole: _selectedHole,
          bankerId: _bankerTiePick,
          tieReason: _bankerTiePick == null ? null : _bankerTieReason);
      rp.setBankerSummary(s);
      if (!mounted) return;
      setState(() => _bankerTiePick = null);
      _advance();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyError(e))));
    } finally {
      if (mounted) setState(() => _bankerBusy = false);
    }
  }

  /// The hole we have asked the server for; see `_ensureScotchCard`.
  int? _scotchCardAsked;

  // ── Wolf Hammer ──────────────────────────────────────────────────────────
  int? _whCardAsked;
  bool _whBusy = false;

  /// Holes whose junk checklist has been closed with Done — the settled tray
  /// shows from then on. The checklist comes up again with Edit junk.
  final Set<int> _whJunkDone = {};

  bool _whPrimary(RoundProvider rp) =>
      _resolvePrimaryFamily(rp.round?.primaryGame, _activeGames(rp.round)) ==
      GameIds.wolfHammer;

  WolfHammerCard? _whCard(RoundProvider rp) =>
      _whPrimary(rp) ? rp.wolfHammerHole(_selectedHole) : null;

  /// Without a card for the hole the keypad is not drawn at all, so ask for
  /// it whenever the hole on screen has none (once per hole).
  void _ensureWhCard(RoundProvider rp) {
    if (!_whPrimary(rp)) return;
    if (rp.wolfHammerHole(_selectedHole) != null) {
      _whCardAsked = null;
      return;
    }
    if (_whCardAsked == _selectedHole) return;
    _whCardAsked = _selectedHole;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context
          .read<RoundProvider>()
          .loadWolfHammerHole(widget.foursomeId, _selectedHole);
    });
  }

  Future<void> _whWrite(Future<String?> Function() call) async {
    if (_whBusy) return;
    setState(() => _whBusy = true);
    final err = await call();
    if (!mounted) return;
    setState(() => _whBusy = false);
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    } else {
      _revealActiveRow();
    }
  }

  /// **Make sure the hole on screen has a Six Point Scotch card** — without it
  /// the keypad is not drawn, and a save drops every other hole's card.
  void _ensureScotchCard(RoundProvider rp) {
    if (!_scotchPrimary(rp)) return;
    if (rp.scotchHole(_selectedHole) != null) {
      _scotchCardAsked = null;
      return;
    }
    if (_scotchCardAsked == _selectedHole) return;
    _scotchCardAsked = _selectedHole;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<RoundProvider>()
          .loadScotchHole(widget.foursomeId, _selectedHole);
    });
  }

  bool _scotchPrimary(RoundProvider rp) =>
      _resolvePrimaryFamily(rp.round?.primaryGame, _activeGames(rp.round)) ==
      GameIds.sixPointScotch;

  /// The Six Point Scotch card for the hole on screen, when it is the primary.
  ScotchHoleCard? _scotchCard(RoundProvider rp) =>
      _scotchPrimary(rp) ? rp.scotchHole(_selectedHole) : null;

  final GlobalKey _activeRowKey = GlobalKey();

  @override
  void pokerGreenieAnswered() => _revealActiveRow();

  /// Scotch's closest and twist answers sit at the top of the hole card, and
  /// the keypad covers the golfer rows below them. Once one is answered, bring
  /// the golfer being scored back into view (only as far as it has to move).
  void _revealActiveRow() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _activeRowKey.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(ctx,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    });
  }

  Future<void> _scotchPick(RoundProvider rp, int? pid, bool nobody,
      {bool clear = false}) async {
    final err = await rp.pickScotchClosest(widget.foursomeId, _selectedHole,
        playerId: pid, nobody: nobody, clear: clear);
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    } else {
      _revealActiveRow();
    }
  }

  Future<void> _scotchPress(RoundProvider rp, int side,
      {bool takeBack = false}) async {
    final err = await rp.scotchPress(widget.foursomeId, _selectedHole, side,
        takeBack: takeBack);
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }

  /// The hole we have asked the server for; see `_ensureSkinsCard`.
  int? _skinsCardAsked;

  /// **Make sure the hole on screen has a Skins card**, for the reason
  /// every other one of these exists: without a card the keypad is not
  /// drawn at all. A save drops every other hole's card — a posted hole
  /// decides what CARRIES — and that races the fetch the forward button
  /// started.
  void _ensureSkinsCard(RoundProvider rp) {
    // **A skins POOL travels in the same slot**: one card model, one tray,
    // and which of the two a round plays is decided once, here and in
    // `_skinsCard`.
    final pool = _poolIsPrimary(rp);
    if (!pool && !_activeGames(rp.round).contains(GameIds.skins)) return;
    final held = pool
        ? rp.poolHole(_selectedHole)
        : rp.skinsHole(_selectedHole);
    if (held != null) {
      _skinsCardAsked = null;
      return;
    }
    if (_skinsCardAsked == _selectedHole) return;
    _skinsCardAsked = _selectedHole;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final p = context.read<RoundProvider>();
      if (pool) {
        p.loadPoolHole(widget.foursomeId, _selectedHole);
      } else {
        p.loadSkinsHole(widget.foursomeId, _selectedHole);
      }
    });
  }

  /// Multi-Group Skins is the round's PRIMARY — the one case where the pool
  /// owns this screen. On a tournament it rides beside the round's own game
  /// and stays a leaderboard tab.
  bool _poolIsPrimary(RoundProvider rp) =>
      _resolvePrimaryFamily(rp.round?.primaryGame, _activeGames(rp.round)) ==
      GameIds.multiSkins;

  /// The Skins card for the hole on screen, when Skins is the PRIMARY.
  ///
  /// **The primary test matters more here than anywhere else**: Skins is
  /// the app's commonest side game, and as one it keeps its leaderboard tab
  /// and its junk sheet while the round's own game owns the entry.
  ///
  /// A skins POOL as the primary answers with its own card, which is the
  /// same model over the whole field — so the keypad, the worth header and
  /// the tray below all follow without knowing which they were handed.
  SkinsHoleCard? _skinsCard(RoundProvider rp) {
    final games = _activeGames(rp.round);
    final primary = _resolvePrimaryFamily(rp.round?.primaryGame, games);
    if (primary == GameIds.multiSkins) return rp.poolHole(_selectedHole);
    if (primary != GameIds.skins) return null;
    return rp.skinsHole(_selectedHole);
  }

  /// The hole we have asked the server for; see `_ensureNassauCard`.
  int? _nassauCardAsked;

  /// **Make sure the hole on screen has a Nassau card**, for the reason
  /// every other one of these exists: without a card the keypad is not
  /// drawn at all, and a save drops every other hole's card (a posted hole
  /// moves every bet in the nine), which races the fetch the forward button
  /// started.
  void _ensureNassauCard(RoundProvider rp) {
    final games = _activeGames(rp.round);
    if (!games.contains(GameIds.nassau) &&
        !games.contains(GameIds.nassauNine)) {
      return;
    }
    if (rp.nassauHole(_selectedHole) != null) {
      _nassauCardAsked = null;
      return;
    }
    if (_nassauCardAsked == _selectedHole) return;
    _nassauCardAsked = _selectedHole;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<RoundProvider>()
          .loadNassauHole(widget.foursomeId, _selectedHole);
    });
  }

  /// The Nassau card for the hole on screen, when Nassau is the primary.
  ///
  /// **Primary-gated, like the Singles Match card and for the same reason:**
  /// Nassau can ride as a subset side bet alongside another primary, and a
  /// side bet must not take over the screen's entry.
  NassauHoleCard? _nassauCard(RoundProvider rp) {
    final games = _activeGames(rp.round);
    // **Nassau Nine is the same card over one match**
    // (`~/Downloads/handoff-nassau-nine-score-entry`), so it is the same
    // gate. It had been asked for `nassau` by name and got the old inline
    // picker with no tray at all.
    final primary = _resolvePrimaryFamily(rp.round?.primaryGame, games);
    if (primary != GameIds.nassau && primary != GameIds.nassauNine) {
      return null;
    }
    return rp.nassauHole(_selectedHole);
  }

  /// Golfers the scorer has marked as not scoring a hole, by hole.
  ///
  /// **Fourball after a close-out, and client-side on purpose.** A hole past
  /// the close-out does not count for the match, so a golfer picking up is a
  /// thing the group does rather than a fact the server stores — and there
  /// is no row on `HoleScore` that can express "deliberately no score" (a
  /// null gross DELETES the row). It lets the keypad skip him and the tray
  /// rise on what was actually played; reopening the hole asks again, and
  /// Complete Round still reports the missing score, which is true.
  final Map<int, Set<int>> _noScore = {};

  bool _isNoScore(int hole, int playerId) =>
      _noScore[hole]?.contains(playerId) ?? false;

  /// Every golfer who is GOING to score this hole has.
  ///
  /// Normally that is every golfer, which is what `_allScored` answers. The
  /// one carve-out is a Fourball hole past the close-out, where a golfer may
  /// pick up — so the tray rises, and the hole posts, on what the group
  /// actually played.
  bool _holeReady(List<Membership> players, Map<int, int> scores, int hole,
                  FourballHoleCard? four) {
    if (_allScored(players, scores, hole)) return true;
    if (four == null || !four.countsForCard) return false;
    return players.every((m) =>
        scores.containsKey(m.player.id) ||
        _isNoScore(hole, m.player.id) ||
        m.isWithdrawnOnHole(hole));
  }

  void _markNoScore(int hole, int playerId) {
    setState(() {
      _noScore.putIfAbsent(hole, () => <int>{}).add(playerId);
      _editHotPid = null;
    });
  }

  /// The signature of the pending scores last posted without being asked.
  /// See `utils/auto_post.dart` for why this exists.
  String? _autoPosted;

  /// **A tray game's hole posts itself**, because the tray reports the
  /// SERVER's result. Asked on every build rather than fired by the last
  /// keystroke, which was a race against the hole card's own fetch.
  void _ensureHolePosted(RoundProvider rp, List<Membership> players,
                         Scorecard sc, int par, FourballHoleCard? four) {
    final sig = pendingSignature(_selectedHole, _pending[_selectedHole]);
    if (sig.isEmpty) {
      _autoPosted = null;
      return;
    }
    if (!shouldAutoPost(
      traysHere : _raisesTray(rp),
      fortyBalls: _fortyBallsRound(rp),
      submitting: rp.submitting,
      holeReady : _holeReady(
          players, _effectiveScores(sc, _selectedHole), _selectedHole, four),
      pendingSig: sig,
      lastPosted: _autoPosted,
    )) {
      return;
    }
    _autoPosted = sig;
    final hole = _selectedHole;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _selectedHole != hole) return;
      final r = context.read<RoundProvider>();
      if (r.submitting) return;
      if (pendingSignature(hole, _pending[hole]) != sig) return;
      _saveCurrentHole(context, players, par);
    });
  }

  /// The field-wide side games on the hole on screen: the ball game's carrier
  /// and Irish Rumble's count.
  ///
  /// **Read off the Stroke Play card but NOT gated on it being the primary**,
  /// the same reading Hot Seat's anchor gets: who has the ball changes every
  /// hole and the group needs to know whose it is whatever the round's
  /// headline game is. `_strokePlayCard` is primary-gated on purpose — that
  /// governs the TRAY, which must not take over a Skins round — and these two
  /// blocks are facts about the hole rather than a result.
  ///
  /// The card is fetched whenever Stroke Play is active at all (see
  /// `_ensureStrokePlayCard`), which is every individual-ball round. A round
  /// with no Stroke Play has no transport for these blocks yet; no other
  /// game's hole card carries them.
  StrokePlayHoleCard? _sideGameMarks(RoundProvider rp) =>
      _activeGames(rp.round).contains(GameIds.strokePlay)
          ? rp.strokePlayHole(_selectedHole)
          // A Stableford round carries the same marks: its card is the Stroke
          // Play card with points, and the ball block rides on both.
          : (_stablefordPrimary(rp) ? rp.stablefordHole(_selectedHole) : null);

  // ── The ball rotation (Pink Ball / Red Ball) ───────────────────────────

  bool _pinkOrderPrompted = false;

  Foursome? _thisFoursome(RoundProvider rp) => rp.round?.foursomes
      .where((f) => f.id == widget.foursomeId)
      .firstOrNull;

  /// The group owes a rotation: it plays a ball game and has not said who
  /// carries it. An EMPTY order means nobody carries the ball and the lost-ball
  /// switch files nothing, so this is not optional the way card order is for
  /// Hot Seat.
  bool _pinkOrderOwed(RoundProvider rp) {
    final fs = _thisFoursome(rp);
    return fs != null &&
        _sideGameMarks(rp)?.ball != null &&
        fs.pinkBallOrder.isEmpty;
  }

  /// Open the rotation sheet by itself on the first tee, once per visit.
  /// Dismissible, with the banner and its Set order button left behind.
  void _maybeOpenPinkBallOrder() {
    if (!mounted || _pinkOrderPrompted) return;
    final rp = context.read<RoundProvider>();
    final fs = _thisFoursome(rp);
    if (fs == null || fs.hasAnyScore || !_pinkOrderOwed(rp)) return;
    _pinkOrderPrompted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _openPinkBallOrder(rp);
    });
  }

  Future<void> _openPinkBallOrder(RoundProvider rp) async {
    final fs = _thisFoursome(rp);
    final rid = rp.round?.id;
    final ball = _sideGameMarks(rp)?.ball;
    if (fs == null || rid == null || ball == null) return;
    final saved = await openPinkBallOrder(context,
        foursome: fs, scorecard: rp.scorecard, gameName: ball.gameName);
    if (!saved || !mounted) return;
    // The round holds the order, and the card holds who carries THIS hole.
    await rp.loadRound(rid);
    if (!mounted) return;
    await rp.loadStrokePlayHole(widget.foursomeId, _selectedHole);
    if (mounted) setState(() {});
  }

  Widget _pinkBallBanner(BuildContext ctx, RoundProvider rp) {
    final fs = _thisFoursome(rp);
    final ball = _sideGameMarks(rp)?.ball;
    if (fs == null || ball == null) return const SizedBox.shrink();
    final theme = Theme.of(ctx);
    final owed = fs.pinkBallOrder.isEmpty;
    final members =
        fs.memberships.where((m) => !m.player.isPhantom).toList();
    final locked =
        pinkBallLockedCount(members, rp.scorecard) >= members.length;
    if (!owed && locked) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: owed
            ? Halved.cautionGround
            : theme.colorScheme.secondaryContainer.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(8),
        border: owed
            ? Border.all(color: Halved.caution.withValues(alpha: 0.4))
            : null,
      ),
      child: Row(children: [
        Icon(Icons.sports_golf, size: 16,
            color: owed ? Halved.caution
                        : theme.colorScheme.onSecondaryContainer),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            owed
                ? 'Set who carries the ${ball.gameName} before the first score.'
                : '${ball.gameName} rotation',
            style: theme.textTheme.bodySmall?.copyWith(
                color: owed ? Halved.caution
                            : theme.colorScheme.onSecondaryContainer),
          ),
        ),
        TextButton(
          onPressed: () => _openPinkBallOrder(rp),
          child: Text(owed ? 'Set order' : 'Change'),
        ),
      ]),
    );
  }

  /// A hole tray stays down while the scorer has asked to edit — "Edit
  /// scores" reopens the keypad on the hole's first golfer.
  ///
  /// One flag for Annandale Friday's tray and Sixes', because it is one
  /// fact: two would be two names for the same state, and the second would
  /// eventually be the one somebody forgot to clear.
  bool _trayEditing = false;

  /// The lost-ball switch has been flipped and the server has not answered.
  ///
  /// It carries the HOLE as well as the value: the scorer can move on while
  /// the request is in flight, and a bare bool would then show the next
  /// hole's switch a loss that belongs to the one behind it.
  ({int hole, bool lost})? _ballLostPending;

  /// Lose the ball — or put it back. The undo is the point: it stands until
  /// the group leaves the hole, which is why this has its own route rather
  /// than riding the score POST (that flag can only ever SET, because every
  /// shipped build sends `false` on every ordinary hole).
  Future<void> _setBallLost(RoundProvider rp, bool lost) async {
    final hole = _selectedHole;
    setState(() => _ballLostPending = (hole: hole, lost: lost));
    try {
      final ball = await context.read<AuthProvider>().client
          .setPinkBallLost(widget.foursomeId, hole: hole, lost: lost);
      rp.setStrokePlayBall(hole, ball);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyError(e))));
    } finally {
      // Back to reading the card, whichever way it went: on success the card
      // now holds the server's answer, and on failure the switch has to
      // return to what the server actually believes rather than keep showing
      // a loss that was never filed.
      if (mounted) setState(() => _ballLostPending = null);
    }
  }

  Future<void> _afPress(RoundProvider rp, AnnandaleFridayMatch m,
      int startHole) async {
    try {
      final s = await context.read<AuthProvider>().client
          .postAnnandaleFridayPress(widget.foursomeId,
              match: m.number, startHole: startHole);
      rp.setAnnandaleFridaySummary(s);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyError(e))));
    }
  }

  /// Call a manual Nassau press, starting on the NEXT hole.
  ///
  /// **The nine is the engine's, and so is whether one is allowed at all** —
  /// the card's `can_press` / `can_press_bottom` is what draws the button,
  /// and `add_manual_press` re-checks on the way in. [side] names which of
  /// Claremont's two games is being pressed; `'top'` on a plain Nassau,
  /// which has only one. The start hole is the next in the GROUP's play
  /// order, not `hole + 1`, which off a shotgun is a hole the group has
  /// already played.
  Future<void> _nassauPress(RoundProvider rp, String side) async {
    final next = _nextHoleInOrder(rp);
    if (next == null) return;
    final ok = await rp.callNassauPress(widget.foursomeId, startHole: next,
                                        side: side);
    if (!mounted) return;
    if (!ok && rp.error != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(rp.error!)));
    }
  }

  /// The current hole's picker state, reported up by the card. Null until it
  /// loads, or when the round does not play 40 Balls.
  FortyBallsPickerState? _fbState;

  /// Counts the group has chosen but not yet sent, by hole. **The count rides
  /// with the hole's scores in one save**, so the group can pick while it is
  /// still entering rather than posting first and picking after.
  final Map<int, int> _fbPending = {};

  /// The hole's nets as ENTERED — pending scores included — so the picker can
  /// light the counted golfers before anything has landed. The same three
  /// settings the server applies, read off the state it sent.
  Map<int, int> _fbLocalNets(Scorecard sc, List<Membership> players, int hole) {
    final st = _fbState;
    if (st == null) return const {};
    final gross = _effectiveScores(sc, hole);
    final hd = sc.holeData(hole);
    final out = <int, int>{};
    for (final m in players) {
      final g = gross[m.player.id];
      if (g == null || g <= 0) continue;
      final e = hd?.scoreFor(m.player.id);
      final par = e?.par ?? st.par;
      var v = st.handicapMode == 'gross'
          ? g
          : g - (e?.handicapStrokes ?? 0);
      if (st.cap && par != null && v > par + 2) v = par + 2;
      out[m.player.id] = v;
    }
    return out;
  }

  bool _fbFlushing = false;

  /// Send any held counts once their holes' scores have landed.
  ///
  /// **Every held hole, not just the one on screen.** A count that did not
  /// land has a short life: the moment the NEXT hole gets a score this one is
  /// settled and the server will refuse it for good. So every path that
  /// leaves a hole flushes the lot, and a refusal is said out loud rather
  /// than swallowed — a pick that quietly became a 0 is the worst outcome of
  /// the three.
  Future<void> _flushFortyBalls([int? only]) async {
    if (_fbFlushing) return;
    final due = (only == null ? _fbPending.keys.toList() : <int>[only])
        .where(_fbPending.containsKey)
        .toList();
    if (due.isEmpty) return;
    _fbFlushing = true;
    try {
      // The scores have to be ON the server first: that is exactly what the
      // server checks a count against.
      await context.read<SyncService>().waitUntilIdle();
      if (!mounted) return;
      final client = context.read<AuthProvider>().client;
      for (final hole in due) {
        final n = _fbPending[hole];
        if (n == null) continue;
        try {
          final r = await client.postFortyBallsCount(
              widget.foursomeId, hole, n);
          if (!mounted) return;
          setState(() {
            _fbPending.remove(hole);
            if (_selectedHole == hole) _fbState = r.state;
          });
        } on NetworkException {
          // Kept: the hole is still open and the next attempt may land it.
          return;
        } catch (e) {
          if (!mounted) return;
          // The server refused it, and its answer will not change — drop the
          // hold rather than re-asking on every hole, and NAME it.
          setState(() => _fbPending.remove(hole));
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Hole $hole balls: ${friendlyError(e)}'),
            backgroundColor: Theme.of(context).colorScheme.error,
            duration: const Duration(seconds: 6),
          ));
        }
      }
    } finally {
      _fbFlushing = false;
    }
  }

  bool _bankerRound(RoundProvider rp) =>
      _resolvePrimaryFamily(rp.round?.primaryGame, rp.round?.activeGames.toSet() ?? {})
          == GameIds.banker;


  /// Save pending scores/junk for the current hole without navigating.
  /// Used by the auto-advance trigger on hole 18 (where there's no next
  /// hole to jump to) and by the "Save scores" button on hole 18.
  Future<bool> _saveCurrentHole(
    BuildContext ctx,
    List<Membership> players,
    int par,
  ) async {
    final rp = context.read<RoundProvider>();

    final scoreEdits = _pending[_selectedHole];

    if ((scoreEdits == null || scoreEdits.isEmpty) &&
        true) {
      return true;
    }

    if (scoreEdits != null && scoreEdits.isNotEmpty) {
      final scores = scoreEdits.entries
          .map((e) => <String, int?>{
                'player_id': e.key,
                // Cleared sentinel → null gross so the server deletes the row.
                'gross_score': e.value == _kClearedScore ? null : e.value,
              })
          .toList();
      final ok = await rp.submitHole(
        foursomeId: widget.foursomeId,
        holeNumber: _selectedHole,
        scores:     scores,
      );
      if (!mounted) return false;
      if (!ok) {
        ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
          content: Text(rp.error ?? 'Failed to save hole.'),
          backgroundColor: Theme.of(ctx).colorScheme.error,
          action: SnackBarAction(
            label: 'Retry',
            textColor: Theme.of(ctx).colorScheme.onError,
            onPressed: () => _saveCurrentHole(ctx, players, par),
          ),
        ));
        return false;
      }
      setState(() { _pending.remove(_selectedHole); });
    }


    await _flushFortyBalls();
    if (!mounted) return false;

    _loadGameSummaries(rp);
    context.read<SyncService>().waitUntilIdle().then((_) {
      if (mounted) _loadGameSummaries(context.read<RoundProvider>());
    });
    return true;
  }

  /// Explicit "Complete Round" action: confirm, save any pending edits,
  /// mark the round complete via the API, then navigate to the leaderboard.
  Future<void> _completeRound(
    BuildContext ctx,
    List<Membership> players,
    int par,
  ) async {
    final rp      = context.read<RoundProvider>();
    final roundId = rp.round?.id;
    if (roundId == null) return;

    // Multi-foursome cup rounds: a single group's "Complete Round" no
    // longer locks the whole round — the backend only flips status
    // when EVERY foursome has 18 holes scored.  The confirm dialog
    // copy reflects that so the user doesn't fear locking out their
    // playing partners.
    final foursomeCount = rp.round?.foursomes.length ?? 1;
    final isMultiGroup = foursomeCount > 1;

    // Soft gate: if holes are still blank (finishing early — e.g. a match
    // decided before the 18th), warn but allow.  0 unscored → normal copy.
    final sc = rp.scorecard;
    final gaps = sc == null
        ? (blank: <int>[], awaiting: <int>[])
        : _holeGaps(sc, players);

    if (!await confirmCompleteRound(
      ctx,
      isMultiGroup: isMultiGroup,
      unscoredHoles: gaps.blank,
      awaitingHoles: gaps.awaiting,
    )) return;
    if (!mounted) return;

    // Save any still-pending current-hole edits first.
    final saved = await _saveCurrentHole(ctx, players, par);
    if (!mounted || !saved) return;

    await context.read<SyncService>().waitUntilIdle();
    if (!mounted) return;

    // The force flow lives in `utils/round_complete.dart`, because this
    // screen was the only place that had it — and a Foursome Play round never
    // opens this screen, so a fourteen-group scramble could not be closed
    // from anywhere (30 Oct 2026).
    final lb = await completeRoundOrOfferForce(ctx, roundId: roundId);
    if (lb == null || !mounted) return;

    Navigator.of(ctx).pushNamed('/leaderboard', arguments: roundId);
  }

  // ── Nassau press ─────────────────────────────────────────────────────────────

  Future<void> _callPress(RoundProvider rp, int startHole) async {
    final ok = await rp.callNassauPress(
      widget.foursomeId,
      startHole: startHole,
    );
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(rp.error ?? 'Could not call press.'),
        backgroundColor: Theme.of(context).colorScheme.error,
      ));
    }
  }

  int _pressStartHole(NassauSummary nas) {
    final lastPlayed = nas.holes.isEmpty ? 0 : nas.holes.last.hole;
    return lastPlayed + 1;
  }

  // ── Mid-round withdrawal ──────────────────────────────────────────────

  /// Highest hole this player has a posted gross score on (0 if none).
  int _lastScoredHole(int playerId) {
    final sc = context.read<RoundProvider>().scorecard;
    if (sc == null) return 0;
    for (int h = 18; h >= 1; h--) {
      if ((sc.holeData(h)?.scoreFor(playerId)?.grossScore) != null) return h;
    }
    return 0;
  }

  /// Long-press a player row → manage their mid-round withdrawal.
  Future<void> _showWithdrawSheet(
      RoundProvider rp, Membership m, List<String> games) async {
    if (m.player.isPhantom) return;
    final theme = Theme.of(context);

    // Already out → offer to reinstate (undo a mistaken WD).
    if (m.withdrewAfterHole != null) {
      final undo = await showModalBottomSheet<bool>(
        context: context,
        builder: (ctx) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              leading: const Icon(Icons.undo),
              title: Text('Reinstate ${m.player.name}'),
              subtitle: Text(
                  'They withdrew after hole ${m.withdrewAfterHole}. '
                  'Bring them back into the round.'),
              onTap: () => Navigator.pop(ctx, true),
            ),
          ]),
        ),
      );
      if (undo == true) await _doReinstate(rp, m);
      return;
    }

    final isSixes = games.contains('sixes');
    int afterHole = _lastScoredHole(m.player.id).clamp(0, 17);
    bool killNext = false;
    String sixesAction = 'void';

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
        final nextHole = afterHole + 1;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Withdraw ${m.player.name}',
                    style: theme.textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(
                  "Their scores stand and the rest of the group keeps playing. "
                  "They won't be scored on the remaining holes.",
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                // Last hole completed stepper.
                Row(children: [
                  Expanded(
                    child: Text('Last hole completed',
                        style: theme.textTheme.bodyLarge),
                  ),
                  IconButton(
                    icon: const Icon(Icons.remove_circle_outline),
                    onPressed: afterHole > 0
                        ? () => setSheet(() => afterHole--)
                        : null,
                  ),
                  Text(afterHole == 0 ? 'None' : '$afterHole',
                      style: theme.textTheme.titleMedium),
                  IconButton(
                    icon: const Icon(Icons.add_circle_outline),
                    onPressed: afterHole < 17
                        ? () => setSheet(() => afterHole++)
                        : null,
                  ),
                ]),
                if (nextHole <= 18)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('Group abandoned hole $nextHole'),
                    subtitle: const Text(
                        'Void that hole for everyone (nobody scores it).'),
                    value: killNext,
                    onChanged: (v) => setSheet(() => killNext = v),
                  ),
                if (isSixes) ...[
                  const Divider(height: 24),
                  Text('Sixes matches', style: theme.textTheme.titleSmall),
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Void the affected matches'),
                    subtitle: const Text('0 points, excluded from the result.'),
                    value: 'void',
                    groupValue: sixesAction,
                    onChanged: (v) => setSheet(() => sixesAction = v!),
                  ),
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Partner plays solo'),
                    subtitle: const Text('Their teammate plays on alone.'),
                    value: 'solo',
                    groupValue: sixesAction,
                    onChanged: (v) => setSheet(() => sixesAction = v!),
                  ),
                ],
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Withdraw'),
                    ),
                  ),
                ]),
              ],
            ),
          ),
        );
      }),
    );

    if (confirmed == true) {
      await _doWithdraw(rp, m, afterHole, killNext,
          isSixes ? sixesAction : null);
    }
  }

  Future<void> _doWithdraw(RoundProvider rp, Membership m, int afterHole,
      bool killNext, String? sixesAction) async {
    final client = context.read<AuthProvider>().client;
    try {
      await client.withdrawPlayer(
        widget.foursomeId, m.player.id, afterHole,
        killNextHole: killNext, sixesAction: sixesAction,
      );
      final roundId = rp.round?.id;
      if (roundId != null) await rp.loadRound(roundId);
      if (!mounted) return;
      _loadGameSummaries(context.read<RoundProvider>());
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${m.player.name} withdrew after hole $afterHole.'),
      ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Could not withdraw player: $e'),
        backgroundColor: Theme.of(context).colorScheme.error,
      ));
    }
  }

  Future<void> _doReinstate(RoundProvider rp, Membership m) async {
    final client = context.read<AuthProvider>().client;
    try {
      await client.reinstatePlayer(widget.foursomeId, m.player.id);
      final roundId = rp.round?.id;
      if (roundId != null) await rp.loadRound(roundId);
      if (!mounted) return;
      _loadGameSummaries(context.read<RoundProvider>());
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${m.player.name} is back in the round.'),
      ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Could not reinstate player: $e'),
        backgroundColor: Theme.of(context).colorScheme.error,
      ));
    }
  }

  // ── App bar title ────────────────────────────────────────────────────────────

  /// `Nassau — Net 95%` on a solo round.
  ///
  /// The allowance is in the title because it is the ONLY setting a solo
  /// round has, and the one thing a golfer who gave himself 110% should be
  /// reminded of while he is beating par.
  String? _soloTitle(List<String> games, RoundProvider rp) {
    final variant = soloVariantOf(games);
    if (variant == null) return null;
    final name = gameDisplayName(games.firstWhere(
        (g) => g.startsWith('solo_'),
        orElse: () => GameIds.soloStroke));
    final pct = (rp.soloSummary?['net_percent'] as num?)?.toInt();
    return pct == null ? name : '$name — Net $pct%';
  }

  /// Holes this group has finished — every real golfer has a score — counted
  /// along its own play order, for `Thru 6` in the app bar's subtitle.
  ///
  /// A hole with a score still waiting in the sync queue counts as played: the
  /// golfer typed it, and the bar should not say otherwise because the phone is
  /// offline.
  int _holesThru(RoundProvider rp) {
    final sc = rp.scorecard;
    if (sc == null) return 0;
    final realIds = _orderedPlayers(sc, rp.round, rp.nassauSummary)
        .map((m) => m.player.id)
        .toSet();
    var n = 0;
    for (final h in _playOrderFor(rp)) {
      final hd = sc.holeData(h);
      if (hd == null) continue;
      final scored = hd.scores
          .where((s) => realIds.contains(s.playerId))
          .where((s) => !_isInactiveAltShotPlayerAt(s.playerId, h))
          .every((s) => s.grossScore != null);
      if (scored || rp.localPendingByHole.containsKey(h)) n++;
    }
    return n;
  }

  String _appBarTitle(List<String> games, NassauSummary? nas, SkinsSummary? sk) {
    final parts = <String>[];
    final pairMatch = games.contains(GameIds.scrambleMatch) ||
        games.contains(GameIds.alternateShotMatch);
    for (final g in games) {
      // The Fourball gates are answered for a pair match too; it is not a
      // second game, so it is not named twice.
      if (g == GameIds.fourball && pairMatch) continue;
      String label = gameDisplayName(g);
      if (_isNassauFamily(g) && nas != null) {
        final modeStr = _modeLabel(nas.handicapMode, nas.netPercent);
        final base = nas.isClaremont
            ? 'Claremont'
            : nas.isEighteenHoleMatch ? 'Singles Match' : label;
        label = '$base ($modeStr)';
      } else if (g == 'skins' && sk != null) {
        final modeStr = _modeLabel(sk.handicapMode, sk.netPercent);
        label = '$label ($modeStr)';
      }
      parts.add(label);
    }
    return parts.isEmpty ? 'Score Entry' : parts.join(' + ');
  }

  static String _modeLabel(String mode, int netPercent) {
    if (mode == 'gross')       return 'Gross';
    if (mode == 'strokes_off') return 'SO';
    return netPercent == 100 ? 'Net' : 'Net $netPercent%';
  }

  // ── Build ─────────────────────────────────────────────────────────────────────

  @override
  // ── Sixes Segment-2 slot draw ────────────────────────────────────────────
  // Fires ONCE, when Segment 1 completes (which may be an early close-out on
  // hole 4/5).  The pairing is already assigned at setup; the sheet just reveals
  // it.  Guarded per instance + persisted per round so it never re-fires.

  // Compact pairing label — first names only, so the Segment-1 status row can't
  // overflow with long full names.
  String _firstNames(List<String> names) =>
      names.map((n) => n.trim().split(RegExp(r'\s+')).first).join(' / ');

  /// **D2 — the standing folded into the app bar's second line.**
  ///
  /// Scoped to a CASUAL SIXES round to start. The design says the strip
  /// appears in every round carrying whatever that round's standing is, and
  /// that is where this goes — but each game has to be asked its own question
  /// (a place, a cup score, a money figure), and getting one right is how the
  /// shape gets proved before it is repeated eleven times.
  ///
  /// Sixes is a good first one because it is the awkward case: the pairings
  /// rotate every six holes, so "your side" is not a fixed thing and a
  /// standing read off team 1 would be wrong two segments in three.

  StandingRibbon? _standingRibbon(RoundProvider rp, List<String> games) {
    final round = rp.round;
    if (round == null) return null;
    // **Casual only, EXCEPT Triple Cup.** Every row below was written against
    // a casual round and says what a casual round means: a place `of 4` is a
    // place in the foursome, and on a tournament field it would be a place
    // among four golfers wearing the words of a place in the field. Turning
    // them all on at once would ship nine untested rows.
    //
    // Triple Cup is the exception because a cup round is the case it was
    // written for: the row reports the TOURNAMENT's cup and the reader's own
    // match, both of which mean the same thing in either context. Reported
    // 23 Sep 2026 — on a cup round the row did not draw at all, so there was
    // no leaderboard link, the icon stayed, and neither score showed.
    final isTripleCup =
        _resolvePrimaryFamily(round.primaryGame, games) == GameIds.tripleCup;
    final me = context.read<AuthProvider>().player?.id;
    final leaderboard = () => Navigator.of(context)
        .pushNamed('/leaderboard', arguments: round.id);

    // **An individual-play STROKE tournament, announced by the server.**
    //
    // A tournament round carries no `active_games` of its own — the game
    // lives on the tournament — so there is nothing here to switch on, and a
    // client re-deriving the tournament's shape would be a second copy of a
    // rule it does not own. The presence of `field_standing` on the scorecard
    // IS the answer: the server sends it for exactly this case, ranked by the
    // board this row's pill opens.
    final fieldStanding = rp.scorecard?.fieldStanding ?? const {};
    if (fieldStanding.isNotEmpty) {
      // The card's own golfers, in the order the rows are drawn — what the
      // row falls back to naming when the reader is not in the field, which
      // in a tournament is the ordinary case rather than the exception.
      final card = [
        for (final m in round.foursomes
            .firstWhere((f) => f.id == widget.foursomeId,
                orElse: () => round.foursomes.first)
            .memberships)
          if (!m.player.isPhantom)
            (id: m.player.id, shortName: m.player.shortName),
      ];
      // The whole ROUND's golfers, so the reader can be named while he is
      // looking at a group he is not in — which is when the name matters.
      String nameOf(int id) {
        for (final f in round.foursomes) {
          for (final m in f.memberships) {
            if (m.player.id == id) return m.player.shortName;
          }
        }
        return '';
      }
      final standing = tournamentFieldStanding(fieldStanding, me,
          card: card, nameOf: nameOf);
      return StandingRibbon(
        kind: StandingKind.result,
        // Before his first score there is still a way to the board, which is
        // the whole reason the row draws on an unplayed hole.
        standing: standing == null
            ? 'Tee off'
            : (standing.place.isNotEmpty ? standing.place : standing.score),
        figure: (standing?.place.isNotEmpty ?? false) ? standing!.score : '',
        onOpenLeaderboard: leaderboard,
      );
    }

    if (!round.isCasual && !isTripleCup) return null;

    switch (_resolvePrimaryFamily(round.primaryGame, games)) {
      case GameIds.sixes:
        return _sixesRibbon(rp, me, leaderboard);
      case GameIds.nassau:
      case GameIds.match18:
      case GameIds.nassauNine:
        return _nassauRibbon(rp, me, leaderboard);
      case GameIds.strokePlay:
        return _strokePlayRibbon(rp, me, leaderboard);
      case GameIds.vegas:
        return _vegasRibbon(rp, me, leaderboard);
      case GameIds.points531:
        return _points531Ribbon(rp, me, leaderboard);
      case GameIds.skins:
        return _skinsRibbon(rp, me, leaderboard);
      case GameIds.fourball:
        return _fourballRibbon(rp, me, leaderboard);
      case GameIds.sixPointScotch:
        return _scotchRibbon(rp, me, leaderboard);
      case GameIds.wolfHammer:
        return _wolfHammerRibbon(rp, leaderboard);
      case GameIds.tripleCup:
        // **The cup left this screen** (handoff-triple-cup-score-entry, 11
        // Nov 2026): it is on the tray once the hole is in and on the
        // leaderboard's `TripleCupBoard` the rest of the time, one tap away
        // on the app bar. The pairings strip under the bar still names each
        // match and where it stands.
        return null;
      case GameIds.matchPlay:
        return _matchPlayRibbon(rp, me, leaderboard);
      case GameIds.stableford:
        return _stablefordRibbon(rp, me, leaderboard);
      case GameIds.tilt:
        return _tiltRibbon(rp, me, leaderboard);
      default:
        return null;
    }
  }

  /// Tilt: place in the field and running points, off the hole card.
  StandingRibbon? _tiltRibbon(
      RoundProvider rp, int? me, VoidCallback onOpen) {
    final standing = tiltStanding(_strokePlayCard(rp), me);
    if (standing == null) return null;
    return StandingRibbon(
      kind: StandingKind.result,
      standing: standing.standing,
      figure: standing.figure,
      onOpenLeaderboard: onOpen,
    );
  }

  /// **The shared points race**, with Wolf and Points 5-3-1 as the other
  /// callers — `2nd of 12 · 27 pts`.
  ///
  /// **The place is honest here where Stroke Play's is not.** That row
  /// withholds its place on a multi-group round, because score entry holds one
  /// foursome's card and a rank off it would be a place among four wearing the
  /// words of a place in the field. Stableford's summary is ROUND-level and
  /// arrives already ranked, so `2nd of 12` means second of twelve however
  /// many groups are out.
  ///
  /// The money waits for the round to finish: `payout` is a prize projection
  /// off standings that can turn on the last hole, and settled-or-silent is
  /// the rule this strip has held since Sixes.
  StandingRibbon? _stablefordRibbon(
      RoundProvider rp, int? me, VoidCallback onOpen) {
    final standing = stablefordStanding(
      rp.stablefordResult, me,
      roundComplete: rp.round?.status == 'complete',
    );
    if (standing == null) return null;
    return StandingRibbon(
      kind: StandingKind.result,
      standing: standing.standing,
      figure: standing.figure,
      onOpenLeaderboard: onOpen,
    );
  }

  /// **It renders the ENGINE's line and writes nothing of its own.**
  /// `_match_line` already produces the one-line state the board and the
  /// bracket card both show, and produces it NEUTRALLY — naming the golfer who
  /// is up rather than saying UP or DOWN at anybody. It also handles three
  /// things a client-side margin could not: a halved semi that played on, a
  /// back-nine match against an unresolved semi, and the close-out's `&M`
  /// counted along the match's own nine.
  ///
  /// The phase takes the quiet slot, because `Semi 1` and `Final` is which of
  /// the bracket's matches this is rather than news about it.
  StandingRibbon? _matchPlayRibbon(
      RoundProvider rp, int? me, VoidCallback onOpen) {
    final standing = matchPlayStanding(rp.matchPlayData, me);
    if (standing == null) return null;
    return StandingRibbon(
      kind: StandingKind.result,
      standingLabel: standing.label,
      standing: standing.standing,
      // Grey. A bracket match is two golfers with no side to be on, so there
      // is nothing here a colour could name — and the line already says who
      // is up.
      figure: '',
      onOpenLeaderboard: onOpen,
    );
  }

  /// **No names, because the rows below are already the two sides.** The
  /// status card this replaces led with the leading pair's short names, which
  /// was right on a card that also had to say who the sides WERE and is not
  /// right on a row sitting above four rows tinted team 1 blue and team 2
  /// orange. Nassau's banner got the same ruling.
  ///
  /// Fourball can take it for the reason Vegas can: the two sides are fixed at
  /// setup and never change, so the colour means one thing for eighteen holes.
  /// The margin stays NEUTRAL and wears the leader's colour — unlike Vegas,
  /// where the figure had to agree with a money column beside it. Here the
  /// number IS the match, and `2 UP` is what a golfer says out loud.
  /// Wolf Hammer: who is up and who is down on the tab.
  StandingRibbon? _wolfHammerRibbon(RoundProvider rp, VoidCallback onOpen) {
    final line = wolfHammerStanding(_whCard(rp));
    if (line == null) return null;
    return StandingRibbon(
      kind: StandingKind.result,
      standing: line,
      figure: '',
      onOpenLeaderboard: onOpen,
    );
  }

  /// Six Point Scotch: the match in points from the reader's own team, in that
  /// team's colour — `RL/TT −28 · thru 9`. The engine's figure, not re-added.
  StandingRibbon? _scotchRibbon(
      RoundProvider rp, int? me, VoidCallback onOpen) {
    final standing = scotchStanding(_scotchCard(rp), me);
    if (standing == null) return null;
    return StandingRibbon(
      kind: StandingKind.result,
      standing: standing.standing,
      standingColor: standing.side == null ? null : sideColour(standing.side!),
      figure: standing.figure,
      onOpenLeaderboard: onOpen,
    );
  }

  StandingRibbon? _fourballRibbon(
      RoundProvider rp, int? me, VoidCallback onOpen) {
    final standing = fourballStanding(rp.fourballSummary, me);
    if (standing == null) return null;
    return StandingRibbon(
      kind: StandingKind.result,
      standing: standing.standing,
      standingColor: switch (standing.leader) {
        'team1' => GameColors.team1,
        'team2' => GameColors.team2,
        _       => null,
      },
      figure: standing.figure,
      onOpenLeaderboard: onOpen,
    );
  }

  /// **A skin count is not a place.** Every other ranked game on this row
  /// leads with one, because a place is the answer — but Skins does not rank:
  /// the pot is divided by skins won, so two men on three each take the same
  /// share and neither is ahead. The count leads instead, which is also the
  /// number a golfer actually tracks.
  ///
  /// Grey: there is nothing here that means a side.
  StandingRibbon? _skinsRibbon(
      RoundProvider rp, int? me, VoidCallback onOpen) {
    final standing = skinsStanding(rp.skinsSummary, me);
    if (standing == null) return null;
    return StandingRibbon(
      kind: StandingKind.result,
      standing: standing.standing,
      figure: standing.figure,
      onOpenLeaderboard: onOpen,
    );
  }

  /// **The shared points race** — Wolf is the other caller. Grey, because
  /// three men playing for themselves have no side to colour; and no hole
  /// argument, because a hole adds points and never re-opens one.
  ///
  /// The nine points on a hole are DIVIDED, which is why the lock card keeps
  /// three ranked rows: a single margin cannot describe a three-way split. The
  /// row has one slot, so it reports the reader's own place and total and
  /// leaves the division to the card below.
  ///
  /// **It lives here, not on `Points531Screen`.** That screen is not the one a
  /// Points round reaches — setup sends the group to `/score-entry` both ways
  /// and nothing in the app pushes `/points-531`.
  StandingRibbon? _points531Ribbon(
      RoundProvider rp, int? me, VoidCallback onOpen) {
    final standing = points531Standing(rp.points531Summary, me);
    if (standing == null) return null;
    return StandingRibbon(
      kind: StandingKind.result,
      standing: standing.standing,
      figure: standing.figure,
      onOpenLeaderboard: onOpen,
    );
  }

  /// **Vegas is the only game on this row whose margin can be SIGNED.** The
  /// two sides are fixed at setup and never change, so there is no perspective
  /// problem to solve and a figure that agrees with the money beside it beats
  /// a neutral one that does not. The lock-screen card made the same call.
  ///
  /// The COLOUR is the leading side's, not the reader's — the player rows
  /// below are tinted team 1 blue and team 2 orange, fixed, and a blue up here
  /// meaning something else would be the Sixes defect by another door. So the
  /// sign is the reader's and the colour is the leader's, and neither can
  /// contradict the screen under it.
  StandingRibbon? _vegasRibbon(
      RoundProvider rp, int? me, VoidCallback onOpen) {
    final standing = vegasStanding(rp.vegasSummary, me);
    if (standing == null) return null;
    return StandingRibbon(
      kind: StandingKind.result,
      standing: standing.standing,
      standingColor: switch (standing.leader) {
        1 => GameColors.team1,
        2 => GameColors.team2,
        _ => null,
      },
      figure: standing.figure,
      onOpenLeaderboard: onOpen,
    );
  }

  /// **Stroke Play has no sides**, so the row stays grey throughout and both
  /// slots are plain facts: where you are, and what put you there.
  ///
  /// The place is withheld on a multi-group round. Score entry holds ONE
  /// foursome's scorecard, so a rank computed here would be a place among four
  /// golfers wearing the words of a place in the field — and there is no
  /// round-level Stroke Play result to ask instead, because the standings come
  /// through the leaderboard.
  StandingRibbon? _strokePlayRibbon(
      RoundProvider rp, int? me, VoidCallback onOpen) {
    final round = rp.round!;
    final sc = rp.scorecard;
    if (sc == null) return null;
    final (mode, pct) = _handicapParams(rp, round.activeGames);
    final standing = strokePlayStanding(
      scorecard:        sc,
      players:          _orderedPlayers(sc, round, rp.nassauSummary),
      playerId:         me,
      handicapMode:     mode,
      netPercent:       pct,
      holesInPlay:      _playOrderFor(rp),
      fieldIsThisGroup: round.foursomes.length == 1,
    );
    // The place leads when there is one; otherwise the score does, rather than
    // the row leading with an empty slot.
    final hasPlace = standing != null && standing.place.isNotEmpty;
    return StandingRibbon(
      kind: StandingKind.result,
      standing: hasPlace ? standing.place : (standing?.score ?? kTeeOff),
      figure: hasPlace ? standing.score : '',
      onOpenLeaderboard: onOpen,
    );
  }

  /// **Nassau's teams are FIXED**, which is the whole difference from Sixes:
  /// a pairing is chosen once and never re-drawn, so blue means the same two
  /// golfers on the first tee and the eighteenth green. The colour carries
  /// identity and the row never spends width on names.
  ///
  /// Two slots for the two bets that are always live — the nine being played
  /// and the eighteen. That is the lock-screen card's own ruling: there is no
  /// honest way to nominate one of them as the headline.
  StandingRibbon? _nassauRibbon(
      RoundProvider rp, int? me, VoidCallback onOpen) {
    final summary = rp.nassauSummary;
    if (summary == null) return null;
    final standing = nassauStanding(summary, hole: _selectedHole);
    Color? tint(int? team) => team == null
        ? null
        : (team == 1 ? GameColors.team1 : GameColors.team2);
    return StandingRibbon(
      kind: StandingKind.result,
      // The bet's name stays grey and the margin carries the colour: which
      // nine this is never changes, and the row's loudest element should not
      // be the one thing that cannot move.
      standingLabel: standing?.main.label ?? '',
      standing: standing?.main.value ?? kTeeOff,
      standingColor: tint(standing?.main.team),
      // **The eighteen gets its own colour**, not the nine's. A golfer can be
      // 1 UP on the back nine and 1 DOWN overall, and one tint for both would
      // be wrong half the time.
      figureLabel: standing?.second?.label ?? '',
      figure: standing?.second?.value ?? '',
      figureColor: tint(standing?.second?.team),
      onOpenLeaderboard: onOpen,
    );
  }

  StandingRibbon? _sixesRibbon(
      RoundProvider rp, int? me, VoidCallback onOpen) {
    final summary = rp.sixesSummary;
    if (summary == null) return null;

    // The match the hole on screen belongs to. It is what the row REPORTS —
    // back up to a hole in match 1 and you get match 1 — and what decides
    // whether the row may wear a colour: on the hole after a match concludes
    // the rows below have re-drawn and the row has not, so blue would name
    // two different pairs at once.
    final onScreen = segmentForHole(summary, _selectedHole, _playOrderFor(rp));
    final standing = sixesStanding(summary, me, onScreen: onScreen);

    // **The pill is the point, so it never depends on identifying a reader.**
    // When the phone's golfer is not in this group — a watcher, or a friend's
    // copy of a roster — the row falls back to a fact that is true for
    // everybody and keeps the way in. Losing the target because we cannot
    // personalise the line would give up the whole reason D2 was chosen.
    final real = summary.segments.where((x) => !x.isExtra).toList();
    // Which match the row is about — the one on screen, so backing up to an
    // earlier hole reports that hole's match rather than the live one.
    final shown = standingSegment(summary, onScreen);
    // Before the first score there is no match to report — and the fallback
    // has to be MATCH 1 rather than the game's name, which is already centred
    // in the line above. A row that repeats the title says nothing twice.
    final n = shown == null ? 1 : real.indexOf(shown) + 1;
    return StandingRibbon(
      // **A trophy, not a money bag.** Sixes is a casual money game, but the
      // standing it reports is a MATCH STATUS — the glyph follows what the
      // number is, not what the round is.
      kind: StandingKind.result,
      standing: standing?.standing ??
          'Match $n of ${real.isEmpty ? 3 : real.length}',
      figure: standing?.figure ?? '',
      // Grey unless the row and the rows below are about the same match.
      standingColor: standing?.team == null
          ? null
          : (standing!.team == 1 ? GameColors.team1 : GameColors.team2),
      onOpenLeaderboard: onOpen,
    );
  }

  /// Open the team picker for the match that still needs one.
  ///
  /// Once per match per screen instance — backing out is an answer, and a
  /// picker that re-popped on every rebuild would be a trap. The way back in
  /// is the banner on the entry card, which stands until the teams are set.
  final Set<int> _sixesPickerOpened = {};

  Future<void> _maybeOpenSixesTeamPicker(
      RoundProvider rp, List<String> games) async {
    if (!games.contains('sixes')) return;
    // **The Sixes entry mode ASKS instead of popping.** Reported from a phone
    // (Paul, 30 Oct 2026): the reel appeared by itself the moment match 1 was
    // decided on the 6th, over the tray that was reporting the hole. The
    // group gets the choice now — two buttons on the tray's next-match card,
    // and the band on the first hole of the undrawn match — so spinning is
    // something they do rather than something that happens to them.
    //
    // Keyed on the PRIMARY rather than on the card, which is fetched: a gate
    // that waited for a load would pop before it landed.
    if (_resolvePrimaryFamily(rp.round?.primaryGame, games) == GameIds.sixes) return;
    if (!shouldOpenSixesTeamPicker(rp.sixesSummary)) return;
    final number = sixesMatchNeedingTeams(rp.sixesSummary);
    if (number == null || _sixesPickerOpened.contains(number)) return;
    _sixesPickerOpened.add(number);
    await _openSixesTeamPicker(rp, number);
  }

  /// The group picks match 2's partners — spin for it, or set them by hand.
  ///
  /// The two options come from the SERVER (`remaining_pairings`): which two
  /// are legal is the format's rule, and the last match is forced to the one
  /// left over, which the server also does. This screen chooses between two
  /// pairings and nothing else.
  Future<void> _openSixesTeamPicker(RoundProvider rp, int number) async {
    final s = rp.sixesSummary;
    final options = s?.remainingPairings ?? const <SixesPairingOption>[];
    final segs = (s?.segments ?? const <SixesSegment>[])
        .where((x) => !x.isExtra)
        .toList();
    if (options.length < 2 || segs.length < number || number < 2) return;
    final prev = segs[number - 2];
    final seg  = segs[number - 1];

    final prevLine = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
          color: Colors.white, borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFD3DED6))),
      child: Row(children: [
        Text('MATCH ${number - 1}',
            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700,
                color: Color(0xFF5C6B62), letterSpacing: 0.3)),
        const SizedBox(width: 8),
        // First names + ellipsis so a long pairing can't overflow the row.
        Expanded(child: RichText(overflow: TextOverflow.ellipsis, text: TextSpan(
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
          children: [
            TextSpan(text: _firstNames(prev.team1.players),
                style: const TextStyle(color: GameColors.team1)),
            const TextSpan(text: ' v. ',
                style: TextStyle(color: Color(0xFF5C6B62), fontSize: 11)),
            TextSpan(text: _firstNames(prev.team2.players),
                style: const TextStyle(color: GameColors.team2)),
          ]))),
        const SizedBox(width: 8),
        Text(prev.statusDisplay, style: const TextStyle(
            fontWeight: FontWeight.w700, fontSize: 12, color: Color(0xFF0F6E56))),
      ]),
    );

    // The reel reveals a pairing chosen HERE, before it animates — it is
    // still never the randomness. What changed is that the answer is no
    // longer already stored on the server.
    final spun = Random().nextInt(options.length);
    final picked = await Navigator.of(context).push<(int, bool)>(
      MaterialPageRoute(fullscreenDialog: true, builder: (_) =>
        SixesSegmentDrawScreen(
          courseName: rp.round?.course.name ?? 'Sixes',
          eyebrow: 'Match ${number - 1} complete · '
              'holes ${prev.startHole}–${prev.endHole}',
          title: 'Who plays together next?',
          lede: 'Two pairings are left. Spin for match $number, or set the '
              'teams yourself.',
          contextLine: prevLine,
          machineTitle: 'MATCH $number DRAW',
          candidates: [
            for (final o in options)
              SixesDrawPair(blue: o.team1Names, orange: o.team2Names),
          ],
          winnerIndex: spun,
          ctaLabel: 'Start hole ${seg.startHole}',
          landedFootnote: 'Match ${number + 1} is the last pairing',
          // The options are LISTED with the lede, not kept back: the group is
          // choosing between them, and a choice you cannot see is not one.
          hideCandidatesUntilDrawn: false,
          allowManualPick: true,
        )));
    if (picked == null || !mounted) return;

    final chosen = options[picked.$1];
    final ok = await rp.setSixesSegmentTeams(
      widget.foursomeId,
      segmentNumber: number,
      team1Ids: chosen.team1PlayerIds,
      team2Ids: chosen.team2PlayerIds,
      teamSelectMethod: picked.$2 ? 'loser_choice' : 'random',
    );
    if (!mounted) return;
    if (!ok) {
      // The pick is not lost — the banner on the card opens this again.
      _sixesPickerOpened.remove(number);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(rp.error ?? 'Failed to set the teams.'),
        backgroundColor: Theme.of(context).colorScheme.error,
      ));
      return;
    }
    // Start the group on the match they have just drawn, and fetch that
    // hole's card before they get there — the provider has just dropped every
    // card as stale, and without this the band comes back for a frame on a
    // match that now has its sides.
    setState(() => _selectedHole = seg.startHole);
    await rp.loadSixesHole(widget.foursomeId, seg.startHole);
  }

  Widget build(BuildContext context) {
    final rp         = context.watch<RoundProvider>();
    final sync       = context.watch<SyncService>();
    final sc         = rp.scorecard;
    final isComplete = rp.round?.status == 'complete';
    final games      = _activeGames(rp.round);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _maybeOpenSixesTeamPicker(rp, games);
    });
    // Gate summaries on the active game list so stale summaries from a prior
    // game in the same session never bleed into unrelated games.
    // Nassau's inline entry-screen elements (team banner, presses strip, hole
    // outcome, progress grid) show ONLY when Nassau is the PRIMARY. As a subset
    // SIDE game it's leaderboard-tab-only (docs/parallel-games.md) — same rule
    // as the Stableford strip.
    final nassauIsPrimary = () {
      final p = _resolvePrimaryFamily(rp.round?.primaryGame, games);
      return _isNassauFamily(p);
    }();
    final nas        = nassauIsPrimary ? rp.nassauSummary : null;
    final skins      = games.contains('skins')  ? rp.skinsSummary  : null;

    // Jump to first unplayed hole once scorecard is loaded.  When
    // Triple Cup is active, also wait for the TC summary — the jump
    // needs to know who the dimmed alt-shot partner is on each
    // foursomes hole, and without that info every 7–12 hole looks
    // "incomplete" and the jump misfires to hole 7.
    final waitForTc = games.contains('triple_cup') &&
        rp.tripleCupSummary == null;
    // Also wait for the ROUND to load — the jump reads its starting hole /
    // hole count to build the play order. On a cold restart the scorecard can
    // arrive first; without this the play order defaults to 1-18 and a back-9 /
    // shotgun round opens on hole 1 instead of the first unplayed hole.
    // And for Banker's summary, which says which hole the bank is on — see
    // `_jumpToFirstUnplayed`. The hub opens this screen directly now, so
    // nothing has loaded it beforehand.
    final waitForBanker = _bankerRound(rp) && rp.bankerSummary == null;
    // A scramble / alternate-shot match holds ONE score a side, so the
    // partner has none on any hole. Until the match summary says who the
    // partner is, every hole looks unfinished and the jump lands on the wrong
    // one (it opened on hole 2 and then, once the summary was cached, hole 5).
    final waitForPair = (games.contains(GameIds.scrambleMatch) ||
            games.contains(GameIds.alternateShotMatch)) &&
        rp.fourballSummary == null;
    if (!_initialJumpDone &&
        sc != null &&
        rp.round != null &&
        rp.activeFoursomeId == widget.foursomeId &&
        !waitForTc &&
        !waitForBanker &&
        !waitForPair) {
      _initialJumpDone = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _jumpToFirstUnplayed(context.read<RoundProvider>());
      });
    }

    // On a single-foursome casual round, once any score is entered the launch
    // page (hub) is no longer reachable and the app-bar arrow is easily
    // mistaken for "previous hole" (which is the bottom-left button).  Swap it
    // for an explicit ✕ Exit that returns to the casual rounds list.  Before
    // any score, keep the back arrow so the hub (config/tee edits) stays one
    // tap away.
    final isCasualSingle = (rp.round?.isCasual ?? false) &&
        (rp.round?.foursomes.length ?? 1) == 1;
    final showExit = isCasualSingle && _hasAnyScore;

    // D2: the standing becomes the bar's second line, and the pill in it
    // replaces the leaderboard ICON below — a bare glyph was the weak
    // target the whole proposal exists to fix, and keeping both would put
    // two ways in at the same corner.
    // **The leaderboard line is on every game** (`handoff-score-entry-template`):
    // golfers missed the icon and the menu, so a game with no standing of its
    // own still draws the trophy and the spelled-out Leaderboard › link, with
    // nothing between them.
    final StandingRibbon? ribbon = _standingRibbon(rp, games) ??
        (rp.round == null
            ? null
            : StandingRibbon(
                kind: StandingKind.result,
                standing: '',
                figure: '',
                onOpenLeaderboard: () => Navigator.of(context)
                    .pushNamed('/leaderboard', arguments: rp.round!.id),
              ));

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        // The template's bar sits on the sage surface with dark ink — the
        // course name, not a green band.
        backgroundColor: Halved.surface,
        foregroundColor: Halved.deepPine,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        bottom: ribbon,
        leading: IconButton(
          icon: const Icon(Icons.close),
          tooltip: showExit ? 'Exit to rounds' : 'Close',
          onPressed: showExit
              ? () => Navigator.of(context).popUntil(
                  (r) => r.settings.name == '/casual-rounds' || r.isFirst)
              : () => Navigator.of(context).maybePop(),
        ),
        // The course is the title; the game and `Thru 6` sit under it.
        title: ScoreEntryTitle(
          course: rp.round?.course.name ?? '',
          subtitle: ScoreEntryTitle.subtitleFor(
              _soloTitle(games, rp) ?? _appBarTitle(games, nas, skins),
              _holesThru(rp)),
        ),
        centerTitle: true,
        actions: [
          if (sync.hasPending)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Badge(
                label: Text('${sync.pendingCount}'),
                child: IconButton(
                  icon: sync.state == SyncState.syncing
                      ? const SizedBox(
                          width: 20, height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.cloud_upload_outlined),
                  tooltip: sync.state == SyncState.syncing
                      ? 'Syncing…'
                      : 'Tap to sync ${sync.pendingCount} score(s)',
                  onPressed: sync.state == SyncState.syncing
                      ? null
                      : () => sync.recheck(),
                ),
              ),
            ),
          // Pull the latest scores (e.g. when another scorer is ahead of you)
          // and re-land on the current hole.  (Refresh is a fallback — scores
          // auto-sync — so it lives in the ⋯ overflow, not the toolbar.)
          // Chat lives here because the scorer lives on this screen; the badge
          // is the (push-less) notification that a message arrived.
          if (rp.round != null)
            RoundChatButton(roundId: rp.round!.id),
          // Overflow: low-frequency actions — finishing the round early (soft
          // gate) and the icon-legend help sheet.
          PopupMenuButton<String>(
            tooltip: 'More',
            icon: const Icon(Icons.more_vert),
            onSelected: (v) {
              switch (v) {
                case 'leaderboard':
                  if (rp.round != null) {
                    Navigator.of(context)
                        .pushNamed('/leaderboard', arguments: rp.round!.id);
                  }
                  break;
                case 'refresh':
                  if (rp.round != null) _refresh();
                  break;
                case 'share_link':
                  if (rp.round != null) {
                    Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) =>
                          ShareWatchLinkScreen(roundId: rp.round!.id),
                    ));
                  }
                  break;
                case 'finish':
                  if (sc == null) return;
                  final players = _orderedPlayers(
                    sc, rp.round, nas,
                    tripleCup: games.contains('triple_cup')
                        ? rp.tripleCupSummary
                        : null,
                    fourball: games.contains('fourball')
                        ? rp.fourballSummary
                        : null,
                    vegas: games.contains('vegas') ? rp.vegasSummary : null,
                    bankerId: _bankerForSelectedHole(rp),
                  );
                  final par = sc.holeData(_selectedHole)?.par ?? 4;
                  _completeRound(context, players, par);
                  break;
                case 'help':
                  showScoreEntryHelp(context);
                  break;
              }
            },
            itemBuilder: (_) => [
              // **A second way in, and it costs nothing.** The pill is the
              // target the wayfinding work exists to provide — a named one,
              // where a bare glyph was not — but the overflow is a menu rather
              // than a competing visible control, so duplicating the
              // destination here spends no screen and no attention. A golfer
              // who has learned to look under ⋮ for everything else finds it
              // where he looked.
              //
              // Listed first: it is the highest-frequency destination in this
              // menu by a distance, whatever the rest of it is for.
              const PopupMenuItem(
                value: 'leaderboard',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.leaderboard_outlined),
                  title: Text('Leaderboard'),
                ),
              ),
              const PopupMenuItem(
                value: 'refresh',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.refresh),
                  title: Text('Refresh scores'),
                ),
              ),
              // **The same wording and the same glyph as the leaderboard's.**
              // It is one action reachable from two screens, so a golfer who
              // learned it on one must not have to recognise it again on the
              // other. Here because the scorer lives on this screen: the
              // watcher is invited on the first tee, and going to the board
              // and back to do it is a detour from the only screen he is
              // going to be on all day.
              if (rp.round != null)
                const PopupMenuItem(
                  value: 'share_link',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.ios_share),
                    title: Text('Share this round'),
                  ),
                ),
              if (!isComplete && sc != null)
                const PopupMenuItem(
                  value: 'finish',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.flag_outlined),
                    title: Text('Finish round'),
                  ),
                ),
              const PopupMenuItem(
                value: 'help',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.help_outline),
                  title: Text('What do these buttons do?'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: () {
        // Triple Cup: when the user lands on a foursomes hole and the
        // team hasn't decided who tees off yet (cup convention —
        // matches set in advance, tee-off picked at hole 7), pop the
        // prompt.  Casual rounds already pick at setup so this is a
        // no-op there.  Guarded by [_teeOffPromptShown] to avoid
        // reopening every rebuild after the user dismisses.
        _maybePromptTripleCupTeeOff(rp, games);
        return _buildBody(context, rp, sync, sc, nas, skins, games, isComplete);
      }(),
      bottomNavigationBar:
          sc == null ? null : _buildBottomBar(context, rp, sc, nas, games),
    );
  }

  /// Irish Rumble "best N of M count this hole" banner, shown at the top of the
  /// entry body (matching the Pink Ball carrier banner).
  Widget _irBallsBanner(BuildContext ctx, RoundProvider rp) {
    final irN = rp.round?.irBallsForHole(_selectedHole);
    if (irN == null) return const SizedBox.shrink();
    final theme = Theme.of(ctx);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer.withOpacity(0.6),
        borderRadius: BorderRadius.circular(8),
      ),
      // Matches the Pink Ball carrier banner's wording + icon.
      child: Row(children: [
        Icon(Icons.filter_none, size: 16,
            color: theme.colorScheme.onSecondaryContainer),
        const SizedBox(width: 8),
        Text(
          '$irN ${irN == 1 ? 'ball counts' : 'balls count'} for Irish Rumble',
          style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSecondaryContainer),
        ),
      ]),
    );
  }

  /// Whose hole it is, and who is counting with him.
  ///
  /// A banner rather than a pill on the row: `_PlayerRow.teamLabel` is a
  /// 28px badge built for `T1`/`T2` and "Anchor" does not fit in it. The row
  /// treatment the handoff draws needs its own parameter — see the note in
  /// the Hot Spot commit — and this carries the same two facts meanwhile.
  Widget _hotSpotBanner(BuildContext ctx, RoundProvider rp) {
    final theme = Theme.of(ctx);
    final group = rp.hotSpotGroup(widget.foursomeId);
    if (group == null) return const SizedBox.shrink();

    // **`order_fully_locked`, not `order_locked`.** The latter is "any score
    // posted", which is the old all-or-nothing rule — gating Change on it
    // would hide the way in at the first score and leave the three positions
    // that had decided nothing frozen, which is the bug being fixed. Falls
    // back to it for a server that does not send the new field yet.
    final locked = group['order_fully_locked'] as bool? ??
        (group['order_locked'] == true);
    final isSet = group['order_is_set'] == true;
    final hole = rp.hotSpotHole(widget.foursomeId, _selectedHole);

    // Before the first score the group still owes an order, and that is the
    // only moment it can be set — so the prompt outranks the anchor line.
    if (!locked && !isSet) {
      return Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Halved.cautionGround,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Halved.caution.withValues(alpha: 0.4)),
        ),
        child: Row(children: [
          const Icon(Icons.swap_vert, size: 16, color: Halved.caution),
          const SizedBox(width: 8),
          Expanded(
            child: Text('Set your Hot Seat order before the first score.',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: Halved.caution)),
          ),
          TextButton(
            onPressed: () => _openHotSpotOrder(ctx, rp),
            child: const Text('Set order'),
          ),
        ]),
      );
    }

    final anchorShort = hole?['anchor_short'] as String?;
    final count = (hole?['count'] as num?)?.toInt() ?? 2;
    final label = anchorShort != null
        ? 'Anchor · $anchorShort'
        : 'No anchor · best $count count';

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer.withOpacity(0.6),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(children: [
        Icon(Icons.center_focus_strong, size: 16,
            color: theme.colorScheme.onSecondaryContainer),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            anchorShort != null
                ? '$label — his score counts, plus the best net of the others'
                : label,
            style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSecondaryContainer),
          ),
        ),
        // The way back, until the first score spends it.
        if (!locked)
          TextButton(
            onPressed: () => _openHotSpotOrder(ctx, rp),
            child: const Text('Change'),
          ),
      ]),
    );
  }

  Future<void> _openHotSpotOrder(BuildContext ctx, RoundProvider rp) async {
    final fs = rp.round?.foursomes
        .where((f) => f.id == widget.foursomeId)
        .firstOrNull;
    final rid = rp.round?.id;
    if (fs == null || rid == null) return;
    final group = rp.hotSpotGroup(widget.foursomeId);
    // Real golfers only — the borrowed 4th can be the best net of the others
    // and never anchors, so it is not in the order.
    // **This list's order IS the server's**, and it has to stay that way:
    // `lockedPositions` below is a set of INDEXES into it, so sorting these
    // rows (alphabetically, by handicap, anything) would draw the locks on
    // the wrong golfers and make the save refuse for a reason nobody could
    // see. `group['order']` is `anchor_order()`, already resolved — it holds
    // every real golfer even when the group has not chosen, so the append
    // below is belt and braces rather than the usual case.
    final stored = ((group?['order'] as List?) ?? const []).cast<int>();
    // **Full names here, not short ones.** Everywhere else in score entry the
    // short name is right — it sits over a 40pt score box and the reader
    // knows the group. This sheet is the one place a golfer is being asked to
    // say which of four men he is, before anybody has hit a shot, and `P Lip`
    // over `P Lee` is a coin toss. The sheet is a full-width list with room
    // for them.
    final byId = {
      for (final m in fs.memberships)
        if (!m.player.isPhantom) m.player.id: m.player.name,
    };
    final ordered = <({int id, String name})>[
      for (final pid in stored)
        if (byId.containsKey(pid)) (id: pid, name: byId[pid]!),
      for (final e in byId.entries)
        if (!stored.contains(e.key)) (id: e.key, name: e.value),
    ];
    if (ordered.isEmpty) return;
    final holes = ((group?['holes'] as List?) ?? const [])
        .map((h) => (h as Map)['hole'] as int)
        .toList();
    await showModalBottomSheet<bool>(
      context: ctx,
      isScrollControlled: true,
      builder: (_) => HotSpotOrderSheet(
        foursomeId: widget.foursomeId,
        roundId: rid,
        golfers: ordered,
        playOrder: holes,
        lockedPositions: {
          for (final p in ((group?['order_positions_locked'] as List?) ??
                  const []))
            (p as num).toInt(),
        },
      ),
    );
  }

  // ── Bottom bar ────────────────────────────────────────────────────────────────

  Widget _buildBottomBar(
    BuildContext ctx,
    RoundProvider rp,
    Scorecard sc,
    NassauSummary? nas,
    List<String> games,
  ) {
    final players    = _orderedPlayers(sc, rp.round, nas,
        tripleCup: games.contains('triple_cup') ? rp.tripleCupSummary : null,
        fourball: games.contains('fourball') ? rp.fourballSummary : null,
        vegas: games.contains('vegas') ? rp.vegasSummary : null,
        bankerId: _bankerForSelectedHole(rp));
    final scores     = _effectiveScores(sc, _selectedHole);
    final allDone    = _allScored(players, scores, _selectedHole);
    final isComplete = rp.round?.status == 'complete';
    final par        = sc.holeData(_selectedHole)?.par ?? 4;
    final mpData     = rp.matchPlayData;

    // Don't show the Match Play status bar for THIS foursome when:
    //   • the current foursome has 3 real players (they play TPM, not a
    //     bracket — rendering the strip would show some other foursome's
    //     players from the round-shared rp.matchPlayData), OR
    //   • the loaded mpData is for a different foursome (foursome_id
    //     mismatch — also leftover state from a previous tap-through).
    final fsHere = rp.round?.foursomes
        .where((f) => f.id == widget.foursomeId)
        .firstOrNull;
    final isThreesome = fsHere?.realPlayers.length == 3;
    final mpFoursomeId = (mpData?['foursome_id'] as int?);
    final mpForThisFoursome = mpData != null &&
        !isThreesome &&
        (mpFoursomeId == null || mpFoursomeId == widget.foursomeId);

    // **40 Balls enters its scores on a keypad** (`handoff-forty-balls 2`).
    // The cursor is `_hotSpotIdx` — the first golfer with no score — which
    // recomputes every build, so entering one advances to the next without
    // any focus state of its own. `_editHotPid` — the SAME override the
    // inline picker uses — takes over when a scorer taps back to fix a
    // number, and clears the moment that score lands.
    //
    // It sits at the HEAD of the status bars rather than over the screen:
    // the pager below it is how this screen changes hole, and a sheet that
    // covered it would need its own Next — which is the second pager the
    // tray deliberately does not grow either.
    final fbActive = _keypadRound(rp) &&
                     rp.round?.status != 'complete';
    final af = games.contains('annandale_friday')
        ? rp.annandaleFridaySummary : null;
    // The tray rises after the last score — and only then. Editing (the
    // button, or tapping a golfer) puts the keypad back over it.
    // **The cursor decides; `_trayEditing` only says the tray is PICKING.**
    // It used to suppress the tray, which was redundant (a session always has
    // a golfer under the keypad) until Edit stopped choosing one — then the
    // flag with no cursor was a state nothing drew. Rabbit hit exactly that.
    final afTray = af != null && fbActive && allDone && _editHotPid == null;
    // **No keypad while a Banker hole's bets are open** — see
    // `_bankerBetsOpen`. The pager stays, so the group can still go back.
    final betting = _bankerBetsOpen(rp, scores);
    var fbIdx = fbActive && !betting ? _hotSpotIdx(players, scores) : -1;
    if (fbActive && !betting && _editHotPid != null) {
      // The same override the inline picker uses when a scorer taps back to
      // a golfer already scored — reused rather than reinvented, so the two
      // controls cannot disagree about whose row is live.
      final i = players.indexWhere((p) =>
          p.player.id == _editHotPid &&
          !p.isWithdrawnOnHole(_selectedHole));
      if (i != -1) fbIdx = i;
    }
    final fbMember = (fbIdx >= 0 && fbIdx < players.length)
        ? players[fbIdx] : null;

    // **Sixes.** The band replaces the keypad when the live match has no
    // sides — nothing can be entered yet, and a keypad under an explanation
    // of why you cannot use it is an invitation to try. The tray rises after
    // the last score, exactly as Annandale's does.
    _ensureSixesCard(rp);
    final six = _sixesCard(rp);
    final sixBand = six != null && fbActive && !six.match.teamsSet;
    final sixTray =
        six != null && fbActive && allDone && !sixBand && _editHotPid == null;

    // **Stroke Play.** Same tray, and the thing it reports is a PLACE —
    // which is the one fact this card cannot work out for itself.
    _ensureStrokePlayCard(rp);
    final spCard = _strokePlayCard(rp);
    final spTray =
        spCard != null && fbActive && allDone && _editHotPid == null;

    // **Las Vegas.** Same tray again, reporting the two numbers and the
    // rules that moved them — the flip especially, which only the server
    // can attribute because only it knows whose birdie caused it.
    _ensureVegasCard(rp);
    final vgCard = _vegasCard(rp);
    final vgTray =
        vgCard != null && fbActive && allDone && _editHotPid == null;

    // **Fourball.** Same tray, and the one game on this screen whose tray
    // can rise with three of four: past the close-out a golfer may pick up,
    // so the gate is every golfer still PLAYING rather than every golfer.
    _ensureFourballCard(rp);
    _ensureSinglesCard(rp);
    // One tray, one card shape — a Singles Match IS the Fourball card with
    // one golfer a side, and they can never both be the primary.
    final fourCard = _fourballCard(rp) ?? _singlesCard(rp);
    final fourTray = fourCard != null && fbActive && _editHotPid == null &&
        _holeReady(players, scores, _selectedHole, fourCard);

    // **Triple Cup.** Same tray, reporting the hole, the match it belongs
    // to and the cup as of it. `allDone` already knows a Foursomes hole is
    // one ball a side: the partner who is not hitting is not waited for.
    _ensureTripleCupCard(rp);
    final tcCard = _tripleCupCard(rp);
    final tcTray =
        tcCard != null && fbActive && allDone && _editHotPid == null;

    // **Mini Singles.** Same tray, one block per match live on the hole.
    _ensureMiniSinglesCard(rp);
    final msCard = _miniSinglesCard(rp);
    final msTray =
        msCard != null && fbActive && allDone && _editHotPid == null;

    // **Solo.** One golfer against par; the tray rises after his one score.
    _ensureSoloCard(rp);
    final soloCard = _soloCard(rp);
    final soloTray =
        soloCard != null && fbActive && allDone && _editHotPid == null;

    // **Points 5-3-1.** Same tray, the nets turned into points and the
    // standing against the target.
    _ensurePointsCard(rp);
    final ptsCard = _pointsCard(rp);
    final ptsTray =
        ptsCard != null && fbActive && allDone && _editHotPid == null;

    // **Mini Singles, a group of three.** Points, then the finals.
    _ensureThreeCard(rp);
    final m3Card = _threeCard(rp);
    final m3Tray =
        m3Card != null && fbActive && allDone && _editHotPid == null;

    // **Banker.** The tray rises on a RESOLVED hole rather than on four
    // scores: three of the four numbers mean nothing until the banker's is
    // among them, which is the strip's own long-standing rule.
    final bkHole = _bankerTrayState(rp);
    final bkTray = bkHole != null && fbActive && _editHotPid == null;

    // **Skins.** Same tray, reporting the nets that decided the hole and
    // what happened to the skin — which is the one thing a group cannot
    // work out from four numbers without knowing the carry.
    _ensureSkinsCard(rp);
    final skCard = _skinsCard(rp);
    final skTray =
        skCard != null && fbActive && allDone && _editHotPid == null;

    // **Six Point Scotch.** The four categories, the hole's difference and
    // the match. It rises on four scores — and holds the forward button until
    // closest to the pin has been answered.
    _ensureScotchCard(rp);
    final scCard = _scotchCard(rp);
    final scTray =
        scCard != null && fbActive && allDone && _editHotPid == null;

    // **Wolf Hammer.** With the last score in, the junk checklist replaces
    // the keypad; Done settles the hole into the dark tray.
    _ensureWhCard(rp);
    final whCard = _whCard(rp);
    final whAll =
        whCard != null && fbActive && allDone && _editHotPid == null;
    final whJunk = whAll && !_whJunkDone.contains(_selectedHole);
    final whSettled = whAll && _whJunkDone.contains(_selectedHole);

    // **Nassau.** Same tray, and the one whose chips are the whole point:
    // the presses are the sharpest rules in the app, so every bet in play
    // arrives composed by the engine rather than derived here.
    _ensureNassauCard(rp);
    final nasCard = _nassauCard(rp);
    final nasTray =
        nasCard != null && fbActive && allDone && _editHotPid == null;

    // **Every other game.** The generic tray: this hole's scores and each
    // golfer's gross against par. It needs no server card, so it rises the
    // moment the scores are in.
    final swatCard = _swatCard(rp);
    final swatTray =
        swatCard != null && fbActive && allDone && _editHotPid == null;
    final genTray = _genericTrayRound(rp) && !_swatRound(rp) &&
        fbActive && allDone && _editHotPid == null;

    // Every hole that ends in a tray saves itself once it is complete.
    _ensureHolePosted(rp, players, sc, par, fourCard);

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (sixBand)
            SixesTeamsBand(
              card: six,
              backHole: _prevHoleInOrder(rp),
              onBack: _prevHoleInOrder(rp) == null ? null : _retreat,
              // Both open the same sheet: it carries the reel AND the two
              // legal pairings, so the buttons differ in what they promise
              // rather than in where they land.
              onPick: () => _openSixesTeamPicker(rp, six.match.number),
              onSpin: () => _openSixesTeamPicker(rp, six.match.number),
            )
          else if (sixTray)
            SixesHoleTray(
              card: six,
              // While this tray is up it IS the bottom bar — the pager below
              // is hidden, so these are the only arrows on screen.
              nextHole: _nextHoleInOrder(rp),
              onPrev: _prevHoleInOrder(rp) == null ? null : _retreat,
              // **On the last hole the tray IS the way out.** It covers the
              // pager, so a disabled forward button there left the round
              // with no Complete Round at all. Reported on Rabbit, whose
              // tray has the identical shape (Paul, 31 Oct 2026).
              onNext: rp.submitting
                  ? null
                  : (_nextHoleInOrder(rp) == null
                      ? () => _completeRound(ctx, players, par)
                      : _advance),
              // Both open the same sheet — it carries the reel AND the two
              // legal pairings, so the buttons differ in what they promise
              // rather than in where they land.
              onSetTeams: six.nextMatch == null || six.nextMatch!.teamsSet
                  ? null
                  : () => _openSixesTeamPicker(rp, six.nextMatch!.number),
              gettingResult: rp.trayResultPending(_selectedHole) ||
                  _hasRealPending(_selectedHole),
              notSynced: rp.trayHoleUnsynced(_selectedHole),
              // **It picks nobody**, the same as Rabbit's: opening on
              // `players.first` put the keypad on a golfer you did not ask
              // for, and a quick tap changed the wrong man's score. The tray
              // stays up saying to tap one, which the card above already
              // supported.
              picking: _trayEditing,
              onEdit: () => setState(() {
                _trayEditing = !_trayEditing;
                _editHotPid = null;
              }),
            )
          else if (spTray)
            StrokePlayHoleTray(
              card: spCard,
              // While this tray is up it IS the bottom bar — the pager below
              // is hidden, so these are the only arrows on screen, and on
              // the last hole the forward button is Complete Round.
              nextHole: _nextHoleInOrder(rp),
              onPrev: _prevHoleInOrder(rp) == null ? null : _retreat,
              onNext: rp.submitting
                  ? null
                  : (_nextHoleInOrder(rp) == null
                      ? () => _completeRound(ctx, players, par)
                      : _advance),
              gettingResult: rp.trayResultPending(_selectedHole) ||
                  _hasRealPending(_selectedHole),
              notSynced: rp.trayHoleUnsynced(_selectedHole),
              // Picks nobody — see the Sixes tray above.
              picking: _trayEditing,
              onEdit: () => setState(() {
                _trayEditing = !_trayEditing;
                _editHotPid = null;
              }),
              onBallLost: (lost) => _setBallLost(rp, lost),
              ballLostPending: _ballLostPending?.hole == _selectedHole
                  ? _ballLostPending!.lost
                  : null,
            )
          else if (vgTray)
            VegasHoleTray(
              card: vgCard,
              // While this tray is up it IS the bottom bar — the pager below
              // is hidden, so these are the only arrows on screen, and on
              // the last hole the forward button is Complete Round.
              onPrev: _prevHoleInOrder(rp) == null ? null : _retreat,
              onNext: rp.submitting
                  ? null
                  : (_nextHoleInOrder(rp) == null
                      ? () => _completeRound(ctx, players, par)
                      : _advance),
              gettingResult: rp.trayResultPending(_selectedHole) ||
                  _hasRealPending(_selectedHole),
              notSynced: rp.trayHoleUnsynced(_selectedHole),
              // Picks nobody — see the Sixes tray above.
              picking: _trayEditing,
              onEdit: () => setState(() {
                _trayEditing = !_trayEditing;
                _editHotPid = null;
              }),
            )
          else if (soloTray)
            SoloHoleTray(
              card: soloCard,
              // While this tray is up it IS the bottom bar — the pager below
              // is hidden, so these are the only arrows on screen, and on
              // the last hole the forward button finishes the round.
              onPrev: _prevHoleInOrder(rp) == null ? null : _retreat,
              onNext: rp.submitting
                  ? null
                  : (_nextHoleInOrder(rp) == null
                      ? () => _completeRound(ctx, players, par)
                      : _advance),
              gettingResult: rp.trayResultPending(_selectedHole) ||
                  _hasRealPending(_selectedHole),
              notSynced: rp.trayHoleUnsynced(_selectedHole),
              picking: _trayEditing,
              onEdit: () => setState(() {
                _trayEditing = !_trayEditing;
                _editHotPid = null;
              }),
            )
          else if (ptsTray)
            PointsHoleTray(
              card: ptsCard,
              // Each golfer's colour on the dark tray, by seat.
              colours: {
                for (var i = 0; i < players.length; i++)
                  players[i].player.id: Halved.onDarkFor(i),
              },
              // While this tray is up it IS the bottom bar — the pager below
              // is hidden, so these are the only arrows on screen, and on
              // the last hole the forward button finishes the round.
              onPrev: _prevHoleInOrder(rp) == null ? null : _retreat,
              onNext: rp.submitting
                  ? null
                  : (_nextHoleInOrder(rp) == null
                      ? () => _completeRound(ctx, players, par)
                      : _advance),
              nextHole: _nextHoleInOrder(rp),
              gettingResult: rp.trayResultPending(_selectedHole) ||
                  _hasRealPending(_selectedHole),
              notSynced: rp.trayHoleUnsynced(_selectedHole),
              // Picks nobody — see the Sixes tray above.
              picking: _trayEditing,
              onEdit: () => setState(() {
                _trayEditing = !_trayEditing;
                _editHotPid = null;
              }),
            )
          else if (m3Tray)
            MiniSinglesThreeTray(
              card: m3Card,
              // While this tray is up it IS the bottom bar — the pager below
              // is hidden, so these are the only arrows on screen, and on
              // the last hole the forward button finishes the round.
              onPrev: _prevHoleInOrder(rp) == null ? null : _retreat,
              onNext: rp.submitting
                  ? null
                  : (_nextHoleInOrder(rp) == null
                      ? () => _completeRound(ctx, players, par)
                      : _advance),
              gettingResult: rp.trayResultPending(_selectedHole) ||
                  _hasRealPending(_selectedHole),
              notSynced: rp.trayHoleUnsynced(_selectedHole),
              // Picks nobody — see the Sixes tray above.
              picking: _trayEditing,
              onEdit: () => setState(() {
                _trayEditing = !_trayEditing;
                _editHotPid = null;
              }),
            )
          else if (msTray)
            MiniSinglesHoleTray(
              card: msCard,
              // While this tray is up it IS the bottom bar — the pager below
              // is hidden, so these are the only arrows on screen, and on
              // the last hole the forward button finishes the round.
              onPrev: _prevHoleInOrder(rp) == null ? null : _retreat,
              onNext: rp.submitting
                  ? null
                  : (_nextHoleInOrder(rp) == null
                      ? () => _completeRound(ctx, players, par)
                      : _advance),
              nextHole: _nextHoleInOrder(rp),
              gettingResult: rp.trayResultPending(_selectedHole) ||
                  _hasRealPending(_selectedHole),
              notSynced: rp.trayHoleUnsynced(_selectedHole),
              // Picks nobody — see the Sixes tray above.
              picking: _trayEditing,
              onEdit: () => setState(() {
                _trayEditing = !_trayEditing;
                _editHotPid = null;
              }),
            )
          else if (tcTray)
            TripleCupHoleTray(
              card: tcCard,
              // While this tray is up it IS the bottom bar — the pager below
              // is hidden, so these are the only arrows on screen, and on
              // the last hole the forward button finishes the round.
              onPrev: _prevHoleInOrder(rp) == null ? null : _retreat,
              onNext: rp.submitting
                  ? null
                  : (_nextHoleInOrder(rp) == null
                      ? () => _completeRound(ctx, players, par)
                      : _advance),
              nextHole: _nextHoleInOrder(rp),
              gettingResult: rp.trayResultPending(_selectedHole) ||
                  _hasRealPending(_selectedHole),
              notSynced: rp.trayHoleUnsynced(_selectedHole),
              // Picks nobody — see the Sixes tray above.
              picking: _trayEditing,
              onEdit: () => setState(() {
                _trayEditing = !_trayEditing;
                _editHotPid = null;
              }),
            )
          else if (fourTray)
            FourballHoleTray(
              card: fourCard,
              // While this tray is up it IS the bottom bar — the pager below
              // is hidden, so these are the only arrows on screen, and on
              // the last hole the forward button is Complete Round.
              onPrev: _prevHoleInOrder(rp) == null ? null : _retreat,
              holdReason: _driveHold(rp),
              holdBody: _driveHold(rp) == null
                  ? null
                  : PairDriveCard(
                      card: _pairDriveCard(rp)!,
                      onPick: (side, pid) =>
                          rp.setFourballDrive(
                              widget.foursomeId, side, _selectedHole, pid)),
              onNext: rp.submitting
                  ? null
                  : (_nextHoleInOrder(rp) == null
                      ? () => _completeRound(ctx, players, par)
                      : _advance),
              // **The way out of a decided match**, without walking the rest
              // of the card hole by hole.
              onFinishNow: rp.submitting
                  ? null
                  : () => _completeRound(ctx, players, par),
              gettingResult: rp.trayResultPending(_selectedHole) ||
                  _hasRealPending(_selectedHole),
              notSynced: rp.trayHoleUnsynced(_selectedHole),
              // Picks nobody — see the Sixes tray above.
              picking: _trayEditing,
              onEdit: () => setState(() {
                _trayEditing = !_trayEditing;
                _editHotPid = null;
              }),
            )
          else if (bkTray)
            BankerHoleTray(
              summary: rp.bankerSummary!,
              roster: _bankerRoster(players),
              onPrev: _prevHoleInOrder(rp) == null ? null : _retreat,
              // **A tie must be answered before the next hole opens** —
              // `open_next_hole` refuses otherwise, so the button must not
              // offer it. That is the engine's rule, read rather than
              // re-derived.
              onNext: (rp.submitting || _bankerBusy)
                  ? null
                  : (_nextHoleInOrder(rp) == null
                      ? () => _completeRound(ctx, players, par)
                      : (rp.bankerSummary!.awaitingTie != null &&
                              _bankerTiePick == null)
                          ? null
                          : () => _bankerAdvance(rp)),
              tiePick: _bankerTiePick,
              onPickTie: (id, reason) => setState(() {
                _bankerTiePick = id;
                _bankerTieReason = reason;
              }),
              roundOver: _nextHoleInOrder(rp) == null,
              nextHole: _nextHoleInOrder(rp),
              gettingResult: rp.trayResultPending(_selectedHole) ||
                  _hasRealPending(_selectedHole),
              notSynced: rp.trayHoleUnsynced(_selectedHole),
              picking: _trayEditing,
              onEdit: () => setState(() {
                _trayEditing = !_trayEditing;
                _editHotPid = null;
                // The pick belongs to a result that is about to change.
                _bankerTiePick = null;
              }),
            )
          else if (whJunk)
            WolfHammerJunkPanel(
              card: whCard,
              busy: _whBusy,
              onChange: (pid, kinds) => _whWrite(() => rp.wolfHammerJunk(
                  widget.foursomeId, _selectedHole, pid, kinds)),
              onDone: () => setState(() => _whJunkDone.add(_selectedHole)),
            )
          else if (whSettled)
            WolfHammerSettledTray(
              card: whCard,
              hold: rp.trayResultPending(_selectedHole) ||
                  _hasRealPending(_selectedHole),
              onEditJunk: () =>
                  setState(() => _whJunkDone.remove(_selectedHole)),
              onPrev: _prevHoleInOrder(rp) == null ? null : _retreat,
              nextLabel: _nextHoleInOrder(rp) == null
                  ? 'Finish round'
                  : 'Hole ${_nextHoleInOrder(rp)}',
              onNext: rp.submitting
                  ? null
                  : (_nextHoleInOrder(rp) == null
                      ? () => _completeRound(ctx, players, par)
                      : _advance),
            )
          else if (scTray)
            ScotchHoleTray(
              card: scCard,
              nextHole: _nextHoleInOrder(rp),
              onPrev: _prevHoleInOrder(rp) == null ? null : _retreat,
              onNext: rp.submitting
                  ? null
                  : (_nextHoleInOrder(rp) == null
                      ? () => _completeRound(ctx, players, par)
                      : _advance),
              gettingResult: rp.trayResultPending(_selectedHole) ||
                  _hasRealPending(_selectedHole),
              notSynced: rp.trayHoleUnsynced(_selectedHole),
              picking: _trayEditing,
              onEdit: () => setState(() {
                _trayEditing = !_trayEditing;
                _editHotPid = null;
              }),
              onPickClosest: (pid, {required nobody}) =>
                  _scotchPick(rp, pid, nobody),
              onPress: (side) => _scotchPress(rp, side),
              onTakeBack: (side) => _scotchPress(rp, side, takeBack: true),
            )
          else if (skTray)
            SkinsHoleTray(
              card: skCard,
              // While this tray is up it IS the bottom bar — the pager below
              // is hidden, so these are the only arrows on screen, and on
              // the last hole the forward button is Complete Round.
              onPrev: _prevHoleInOrder(rp) == null ? null : _retreat,
              onNext: rp.submitting
                  ? null
                  : (_nextHoleInOrder(rp) == null
                      ? () => _completeRound(ctx, players, par)
                      : _advance),
              gettingResult: rp.trayResultPending(_selectedHole) ||
                  _hasRealPending(_selectedHole),
              notSynced: rp.trayHoleUnsynced(_selectedHole),
              // Picks nobody — see the Sixes tray above.
              picking: _trayEditing,
              onEdit: () => setState(() {
                _trayEditing = !_trayEditing;
                _editHotPid = null;
              }),
            )
          else if (nasTray)
            NassauHoleTray(
              card: nasCard,
              // While this tray is up it IS the bottom bar — the pager below
              // is hidden, so these are the only arrows on screen, and on
              // the last hole the forward button is Complete Round.
              onPrev: _prevHoleInOrder(rp) == null ? null : _retreat,
              onNext: rp.submitting
                  ? null
                  : (_nextHoleInOrder(rp) == null
                      ? () => _completeRound(ctx, players, par)
                      : _advance),
              // **The engine decides whether a press is on offer**, which
              // game it is on and which nine it belongs to; this only
              // sends it. Offering a button the server will refuse is how
              // the day bet's off switch went missing.
              onPress: rp.submitting
                  ? null
                  : (side) => _nassauPress(rp, side),
              pressing: rp.submitting,
              gettingResult: rp.trayResultPending(_selectedHole) ||
                  _hasRealPending(_selectedHole),
              notSynced: rp.trayHoleUnsynced(_selectedHole),
              // Picks nobody — see the Sixes tray above.
              picking: _trayEditing,
              onEdit: () => setState(() {
                _trayEditing = !_trayEditing;
                _editHotPid = null;
              }),
            )
          else if (afTray)
            AnnandaleHoleTray(
              summary  : af,
              hole     : _selectedHole,
              nextHole : _nextHoleInOrder(rp),
              skins    : games.contains('skins') ? rp.skinsSummary : null,
              playerCount: players.length,
              gettingResult: rp.annandaleResultPending(_selectedHole) ||
                  _hasRealPending(_selectedHole),
              notSynced: rp.annandaleHoleUnsynced(_selectedHole),
              // Picks nobody — see the Sixes tray above.
              picking  : _trayEditing,
              onEdit   : () => setState(() {
                _trayEditing = !_trayEditing;
                _editHotPid = null;
              }),
              onPress  : (m, start) => _afPress(rp, m, start),
            )
          else if (swatTray)
            SwatHoleTray(
              card: swatCard,
              hole: _selectedHole,
              picking: _trayEditing,
              onEdit: () => setState(() {
                _trayEditing = !_trayEditing;
                _editHotPid = null;
              }),
              onPrev: _prevHoleInOrder(rp) == null ? null : _retreat,
              nextLabel: _nextHoleInOrder(rp) == null
                  ? 'Finish round'
                  : 'Hole ${_nextHoleInOrder(rp)}',
              onNext: rp.submitting
                  ? null
                  : (_nextHoleInOrder(rp) == null
                      ? () => _completeRound(ctx, players, par)
                      : _advance),
              onLeaderboard: () => Navigator.of(context)
                  .pushNamed('/leaderboard', arguments: rp.round!.id),
            )
          else if (genTray)
            GenericHoleTray(
              label: 'Hole $_selectedHole · ${gameDisplayName(
                  _resolvePrimaryFamily(rp.round?.primaryGame, games) ?? 'Score entry')}',
              rows: genericTrayRows(
                players: players,
                scorecard: sc,
                hole: _selectedHole,
                scores: scores,
                // A cup singles match: each golfer's swatch is his side, in
                // the dark-tray colours (mint / clay). The row bars above use
                // the cup's own configured colours, which are too dark to read
                // on the tray, so the two agree on WHICH side, not the shade.
                sideOf: (m) {
                  final mp = rp.matchPlayData;
                  if (mp == null || mp['bracket_type'] != 'cup_singles') {
                    return null;
                  }
                  for (final raw in (mp['matches'] as List? ?? [])) {
                    final mm = Map<String, dynamic>.from(raw as Map);
                    if (mm['player1_id'] == m.player.id) return Halved.onDark1;
                    if (mm['player2_id'] == m.player.id) return Halved.onDark2;
                  }
                  return null;
                },
              ),
              picking: _trayEditing,
              onEdit: () => setState(() {
                _trayEditing = !_trayEditing;
                _editHotPid = null;
              }),
              onPrev: _prevHoleInOrder(rp) == null ? null : _retreat,
              nextLabel: _nextHoleInOrder(rp) == null
                  ? 'Finish round'
                  : 'Hole ${_nextHoleInOrder(rp)}',
              onNext: rp.submitting
                  ? null
                  : (_nextHoleInOrder(rp) == null
                      ? () => _completeRound(ctx, players, par)
                      : _advance),
            )
          else if (fbMember != null)
            FortyBallsKeypad(
              playerName: fbMember.player.name,
              // One dot per golfer on the card — pine once entered, a deep
              // pill for the one being entered (`handoff-score-entry-template`).
              progress  : [
                for (final p in players) scores[p.player.id] != null,
              ],
              activeIndex: fbIdx,
              skippedIndexes: {
                for (var i = 0; i < players.length; i++)
                  if (_skippedNow.contains(players[i].player.id) &&
                      scores[players[i].player.id] == null)
                    i,
              },
              skippedNow: _skippedNow.contains(fbMember.player.id) &&
                  scores[fbMember.player.id] == null,
              // Skip sits where Clear does while this golfer has no score.
              skipLabel : scores[fbMember.player.id] == null
                  ? (_nextOwedIdx(players, scores, fbIdx) < 0
                      ? 'Skip'
                      : 'Skip to ${players[_nextOwedIdx(players, scores, fbIdx)].player.name.split(' ').first} ›')
                  : null,
              onSkip    : scores[fbMember.player.id] == null &&
                      _nextOwedIdx(players, scores, fbIdx) >= 0
                  ? () => setState(() {
                        _markSkipped(fbMember.player.id);
                        _editHotPid = null;
                        _moveCursorFrom(fbMember.player.id);
                      })
                  : null,
              // The keys are coded against par PLUS his strokes when Net
              // Style Entry is on — the setting the inline picker and the
              // score box have always honoured, which the keypad did not.
              netStyle  : context.watch<SettingsProvider>().netStyleEntry,
              // HIS par, not the hole's: on mixed tees the hole is a 4 for
              // one man and a 5 for the next, and the keys are coded against
              // it — a par shaded as a bogey is a wrong number on the key.
              par       : sc.holeData(_selectedHole)
                      ?.scoreFor(fbMember.player.id)?.par ?? par,
              strokes   : _keypadStrokes(fbMember, sc),
              // The net double bogey ceiling, when Stroke Play is in force.
              // Null everywhere else, so no other game grows a maximum.
              capMax    : spCard?.player(fbMember.player.id)?.capMax,
              floorText : spCard?.player(fbMember.player.id)?.floorText,
              tiltOn    : _tiltPrimary(rp)
                  ? spCard?.player(fbMember.player.id)?.tilt?.on
                  : null,
              // **Only past a Fourball close-out.** Null everywhere else, so
              // no other game grows a way to skip a golfer.
              onNoScore : (fourCard?.countsForCard ?? false)
                  ? () => _markNoScore(_selectedHole, fbMember.player.id)
                  : null,
              onDone    : _trayEditing
                  ? () => setState(() {
                        _trayEditing = false;
                        _editHotPid = null;
                      })
                  : null,
              onScore   : (n) {
                // A digit replaces a pick-up mark — the handoff's own rule,
                // and the only way back for a golfer marked by mistake who
                // then holes out.
                _noScore[_selectedHole]?.remove(fbMember.player.id);
                _moveCursorFrom(fbMember.player.id);
                _selectScore(fbMember, n, _selectedHole);
                // **`Edit scores` is a SESSION, not one score** (Paul, 30 Oct
                // 2026). While `_trayEditing` the keypad stays on the golfer
                // just edited — a mis-tap is corrected in place — and another
                // row is one tap away; `Done` hands the bar back to the tray.
                // Tapping a golfer from the inline picker (`_editHotPid`
                // alone) stays the one-shot it has always been: there the
                // natural next scorer resumes.
                if (!_trayEditing && _editHotPid != null) {
                  setState(() => _editHotPid = null);
                }
                // **A tray game posts the hole on its last score and
                // stays**, the same as the inline picker does. The tray
                // reports the SERVER's result, so a hole left unsent raises a
                // tray with nothing in it — which is exactly what Annandale's
                // first run on a phone showed, and what Sixes did again the
                // day it joined the keypad: the gate read `af != null`, so a
                // Sixes hole was never posted and the result arrived only
                // when something else flushed the queue.
                //
                // 40 Balls is still left alone: it posts when the group picks
                // its count. An edit to a complete hole posts too, or the
                // tray would describe the number that was just replaced.
                //
                // **The post is NOT fired from here.** It used to be — the
                // last score triggered the save — and that is a race, because
                // the gate depends on a hole card this screen fetches
                // asynchronously: a group that typed four scores before the
                // card arrived passed the gate while it was still false and
                // nothing came back to try again (reported from a Las Vegas
                // round, 8 Nov 2026, sitting on `Getting result…`). It is
                // asked on every build now — see `_ensureHolePosted`.
              },
              // `-1` is this screen's clear, not a score of minus one. It
              // also takes a pick-up mark off, because `Clear` is how a
              // golfer who picked up by mistake gets his row back.
              onClear   : () {
                _noScore[_selectedHole]?.remove(fbMember.player.id);
                _selectScore(fbMember, -1, _selectedHole);
              },
            ),
          // Nassau match status bar
          if (nas != null)
            _MatchStatusBar(
              summary:    nas,
              onPress:    nas.canPress
                  ? () => _callPress(rp, _pressStartHole(nas))
                  : null,
              submitting: rp.submitting,
            ),
          // Match Play running totals bar (bracket) OR cup singles status.
          // Skipped for 3-player foursomes (they play TPM via the auto-
          // dispatch, not a bracket) and for foursomes whose loaded mpData
          // belongs to another group — otherwise the bar shows another
          // foursome's players, which is what produced the "3-some bottom
          // shows the 4-some's players" bug.
          // **The bracket's footer bar came off 22 Sep 2026.** It restated
          // the match scores the bracket card already carries, one screen up
          // — and the card states them with the pairings attached, which the
          // bar could not. Cup singles keeps its bar: that is a different
          // game with a different card and no such repetition.
          if (mpForThisFoursome &&
              mpData!['bracket_type'] == 'cup_singles' &&
              (games.contains('match_play') ||
               games.contains('singles_18') ||
               games.contains('singles_nassau')))
            _CupSinglesStatusBar(data: mpData),
          // **Solo's status bar is the tray's** (`handoff-solo-score-entry`):
          // the match, or the net total, is what the tray reports. The old
          // bar stays only for the moment before the hole's card arrives.
          if (soloVariantOf(games) != null &&
              rp.soloSummary?['configured'] == true &&
              rp.soloHoleCard(_selectedHole) == null)
            SoloStatusBar(solo: rp.soloSummary!),
          // (Irish Rumble balls-counted banner + borrowed-4th row moved to the
          // TOP of the entry body — see _buildBody — to match the Pink Ball
          // screen; they no longer live in this footer.)
          // Hole navigation / completion.  (Finishing the round early lives in
          // the app-bar overflow menu — it's a rare action and doesn't earn a
          // permanent slot down here.)
          //
          // **Hidden under the Sixes tray**, which carries its own ‹ and a
          // forward button that can name the next MATCH as well as the next
          // hole. Two pagers at the bottom is what a phone showed; the design
          // has the tray overlaying this row, so this is the half that goes
          // (Paul, 30 Oct 2026).
          // Poker Golf: the cards just dealt on this hole, at the foot of
          // the dark tray that overlays the score buttons (Paul, 9 Dec 2026).
          // Only once the hole is complete and a card was dealt on it.
          if (pokerActive(rp) &&
              fbActive && allDone && _editHotPid == null && !_trayEditing &&
              rp.pokerGolfSummary != null &&
              pokerHasDeal(rp.pokerGolfSummary!, _selectedHole))
            PokerNewCards(
                summary: rp.pokerGolfSummary!, hole: _selectedHole),
          if (!sixTray && !spTray && !vgTray && !fourTray && !nasTray
              && !skTray && !scTray && !whJunk && !whSettled && !bkTray && !tcTray && !msTray && !m3Tray && !ptsTray && !soloTray && !swatTray
              && !genTray)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Column(children: [
              Row(children: [
                Expanded(
                  child: Builder(builder: (_) {
                    final prev = _prevHoleInOrder(rp);
                    return OutlinedButton.icon(
                      onPressed: prev != null ? _retreat : null,
                      icon: const Icon(Icons.chevron_left, size: 20),
                      label: Text(prev != null ? 'Hole $prev' : 'Previous'),
                    );
                  }),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildPrimaryActionButton(
                    ctx, rp, sc, players, par, allDone, isComplete,
                  ),
                ),
              ]),
              // Nothing is disabled without saying why. The next-hole button
              // used to go grey and silent on a screen where three of four
              // scores were already in; this names exactly who is missing,
              // and it disappears the moment the last score lands.
              if (!allDone && !isComplete)
                _missingScoresNote(ctx, players, scores),
            ]),
          ),
        ],
      ),
    );
  }

  /// The right-hand primary action button.  Behavior depends on hole and
  /// round status:
  ///   • Round complete            → "View Leaderboard"
  ///   • Hole 1–17, current hole done → "Hole N+1" (manual advance)
  ///   • Hole 1–17, not done        → "Hole N+1" disabled
  ///   • Hole 18, current hole pending → "Save scores" (saves, stays)
  ///   • Hole 18, all 18 holes done   → "Complete Round" (confirm + complete)
  ///   • Hole 18, missing earlier holes → "Complete Round" disabled
  Widget _buildPrimaryActionButton(
    BuildContext ctx,
    RoundProvider rp,
    Scorecard sc,
    List<Membership> players,
    int par,
    bool allDone,
    bool isComplete,
  ) {
    if (isComplete) {
      final roundId = rp.round?.id;
      return FilledButton.icon(
        onPressed: roundId == null
            ? null
            : () => Navigator.of(ctx)
                .pushNamed('/leaderboard', arguments: roundId),
        icon: const Icon(Icons.emoji_events, size: 20),
        label: const Text('View Leaderboard'),
      );
    }

    // **Annandale Friday holds the button while the hole's result is coming**,
    // so the group sees who won it. Only while it is coming: the provider lets
    // go after a few seconds or when the phone is offline, because the scores
    // are already saved and a bad signal must never strand a group on a hole.
    if (_activeGames(rp.round).contains('annandale_friday') &&
        rp.annandaleResultPending(_selectedHole)) {
      return FilledButton.icon(
        onPressed: null,
        icon: const SizedBox(
            width: 16, height: 16,
            child: CircularProgressIndicator(strokeWidth: 2)),
        label: const Text('Getting result…'),
        iconAlignment: IconAlignment.end,
      );
    }

    final nextHole = _nextHoleInOrder(rp);
    if (nextHole != null) {
      // **A Banker hole does not walk on to the next one.** The next hole
      // cannot be played until the bank has passed — it has no banker, no
      // maximum and no bets — so posting the scores hands the round back to
      // the Banker screen, which resolves the three bets and settles who
      // banks next. Walking straight into hole N+1 leaves the game with
      // nowhere to put a wager and the role silently stuck on whoever held it.
      final banker = _bankerRound(rp);

      // **The button always names the next hole.** It used to relabel itself
      // `Pick how many balls count` while the pick was outstanding — two
      // lines of wrapped text where a destination belongs, and a button whose
      // words change under the thumb. The pager says where you are going; the
      // picker card above it, which is the thing you have to act on, says
      // what is missing. So this one just goes grey, like a hole waiting on
      // its last score.
      var needsPick = _driveHold(rp) != null;

      // **40 Balls does not walk on either, and for the same reason Banker
      // does not.** The hole is not finished when its scores are: the group
      // still has to say how many of the nets count, and leaving without that
      // loses the pick — the next hole's first score settles this one for
      // good. So the button waits, and the card above it holds the choice.
      if (_fortyBallsRound(rp)) {
        final st = _fbState;
        // **No `Post the hole` step any more.** The group picks while it is
        // still entering and the count rides along in the same save — which is
        // what testing asked for after watching the buttons flash up on a post
        // and then vanish.
        //
        // A group that is OUT, or one the app has already filled in because
        // the budget left it no choice, has nothing to pick and walks on like
        // any other round.
        final chosen = _fbPending[_selectedHole] ?? st?.count;
        // **And it only blocks once there IS a pick to make.** Walking onto
        // a fresh hole, what is missing is four scores, not a count — the
        // button is already disabled for that, with the missing-scores note
        // underneath, and the picker holds its own line until the last net
        // lands.
        final ready = st != null &&
            fortyBallsReady(st, _fbLocalNets(sc, players, _selectedHole));
        needsPick =
            st != null && ready && !st.dq && st.canPick && chosen == null;
      }

      return FilledButton.icon(
        onPressed: (allDone && !needsPick && !rp.submitting)
            ? () => _saveAndAdvance(ctx, players, par)
            : null,
        icon: rp.submitting
            ? const SizedBox(
                width: 16, height: 16,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.white))
            : Icon(banker ? Icons.check : Icons.chevron_right, size: 20),
        label: Text(rp.submitting
            ? 'Saving…'
            : banker ? 'Post the hole' : 'Hole $nextHole'),
        iconAlignment: IconAlignment.end,
      );
    }

    // Last hole in play order.
    // **Raw, not `_hasRealPending`.** This asks whether there is something to
    // SAVE, and a clear is something to save — it has to reach the server as
    // a null gross. The other three readers ask whether something was typed,
    // which a clear is not.
    final pendingHere = _pending[_selectedHole]?.isNotEmpty ?? false;

    if (pendingHere) {
      return FilledButton.icon(
        onPressed: (allDone && !rp.submitting)
            ? () => _saveCurrentHole(ctx, players, par)
            : null,
        icon: rp.submitting
            ? const SizedBox(
                width: 16, height: 16,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.white))
            : const Icon(Icons.save_outlined, size: 20),
        label: Text(rp.submitting ? 'Saving…' : 'Save scores'),
      );
    }

    // Complete Round is a primary terminal action — use the default
    // brand-green FilledButton style, not the tertiary teal override that
    // made this button look one-off (D-01 in the May 2026 design audit).
    // Soft gate: always enabled (when not submitting); _completeRound warns
    // via the "Finish early?" dialog if any holes are still blank.
    return FilledButton.icon(
      onPressed: rp.submitting ? null : () => _completeRound(ctx, players, par),
      icon: rp.submitting
          ? const SizedBox(
              width: 16, height: 16,
              child: CircularProgressIndicator(
                  strokeWidth: 2, color: Colors.white))
          : const Icon(Icons.flag_rounded, size: 20),
      label: Text(rp.submitting ? 'Completing…' : 'Complete Round'),
    );
  }

  // ── Body ──────────────────────────────────────────────────────────────────────

  Widget _buildBody(
    BuildContext ctx,
    RoundProvider rp,
    SyncService sync,
    Scorecard? sc,
    NassauSummary? nas,
    SkinsSummary? skins,
    List<String> games,
    bool isComplete,
  ) {
    if (rp.loadingScorecard && sc == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (rp.error != null && sc == null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          InlineMessage(kind: InlineMessageKind.error, text: rp.error!),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () {
              rp.loadScorecard(widget.foursomeId);
              _loadGameSummaries(rp);
            },
            child: const Text('Retry'),
          ),
        ]),
      );
    }
    if (sc == null) return const SizedBox.shrink();

    final players  = _orderedPlayers(sc, rp.round, nas,
        tripleCup: games.contains('triple_cup') ? rp.tripleCupSummary : null,
        fourball: games.contains('fourball') ? rp.fourballSummary : null,
        vegas: games.contains('vegas') ? rp.vegasSummary : null,
        bankerId: _bankerForSelectedHole(rp));
    final merged   = _mergePending(rp.localPendingByHole, _pending);
    final holeData = sc.holeData(_selectedHole);
    final scores   = _effectiveScores(sc, _selectedHole);
    // Natural hot spot = the first player without a score. When the user has
    // tapped an already-scored player to edit, override it to that player so
    // they get the same inline picker (not a separate edit sheet).
    int hotSpot = isComplete ? -1 : _hotSpotIdx(players, scores);
    if (!isComplete && _editHotPid != null) {
      final idx = players.indexWhere((p) =>
          p.player.id == _editHotPid &&
          !p.isWithdrawnOnHole(_selectedHole));
      if (idx != -1) hotSpot = idx;
    }
    final par      = holeData?.par ?? 4;
    final (hMode, hPct) = _handicapParams(rp, games);
    // Junk is a score-entry modifier, so it's only available when Skins is the
    // PRIMARY. As a side game, Skins computes from gross/net only (no junk).
    final allowJunk = _resolvePrimaryFamily(rp.round?.primaryGame, games) == 'skins' &&
        (skins?.allowJunk ?? false);

    // Sixes extra-match team gating: auto-open the picker the first time the
    // user navigates into an extras hole that has no teams assigned yet.
    final needsTeamsSeg = games.contains('sixes')
        ? _segmentNeedingTeams(_selectedHole, rp.sixesSummary)
        : null;
    // Only the EXTRA opens itself from here. A standard match has its own
    // moment — when the match before it is decided — and popping a second
    // picker because the scorer scrolled onto its first hole would ask the
    // same question twice.
    if (needsTeamsSeg != null &&
        needsTeamsSeg.isExtra &&
        !_autoOpenedExtraStart.contains(needsTeamsSeg.startHole)) {
      _autoOpenedExtraStart.add(needsTeamsSeg.startHole);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _showExtraTeamPicker(needsTeamsSeg, players);
      });
    }

    final nasCard = _nassauCard(rp);

    return Column(children: [
      // Nassau presses strip (top + bottom combined).
      //
      // **Off once the Nassau tray is in play.** That tray carries every
      // bet and every press in full, with the nine it belongs to and
      // whether it has started — so this compact strip is the same facts a
      // second time, higher up and shorter. Same call Rabbit's by-hole grid
      // and Survivor's outcome line got.
      if (nasCard == null &&
          nas != null &&
          (nas.presses.isNotEmpty || nas.bottomPresses.isNotEmpty))
        _PressesStrip(
          presses:       nas.presses,
          bottomPresses: nas.bottomPresses,
          currentHole:   _selectedHole,
          singleMatch:   nas.singleMatch,
        ),

      Expanded(
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Irish Rumble balls-counted banner — at the top, matching the
              // Pink Ball screen (was previously a footer strip).
              if (games.contains('irish_rumble')) _irBallsBanner(ctx, rp),
              if (games.contains(GameIds.hotSpot))
                _hotSpotBanner(ctx, rp),
              _pinkBallBanner(ctx, rp),
              // **Who is playing whom on this hole.**
              //
              // Four rows tinted blue and orange say which SIDE a golfer is
              // on; on a singles hole they do not say which blue plays which
              // orange, and there are two matches running.
              //
              // **This duplicates the match grid's pairings, on purpose.** The
              // grid is under the scorecard, which is below the fold — a
              // golfer who does not already know it is there will not scroll
              // to find out who he is playing, and he needs that BEFORE he
              // enters a number rather than after. So the pairing is stated
              // twice: once where it is unmissable, once where the scores
              // that go with it live.
              //
              // The two are not the same statement. This is names and colours
              // only — no margin, no cup — so nothing here can contradict the
              // standing row above it or the grid below.
              if (games.contains('triple_cup') && rp.tripleCupSummary != null)
                TripleCupPairings(
                    summary: rp.tripleCupSummary!, hole: _selectedHole),
              // Active hole score card
              _HoleScoreCard(
                activeRowKey: _activeRowKey,
                useKeypad: _keypadRound(rp) &&
                           rp.round?.status != 'complete',
                vegasHole: _vegasCard(rp),
                // Hidden past the close-out — see the field's own comment.
                // **Fourball's alone.** A Singles Match has one golfer a
                // side, so a header over each row would be a label saying
                // the name directly under it — which is why its handoff
                // takes them out.
                fourballHole: (_fourballCard(rp)?.countsForCard ?? true)
                    ? null
                    : _fourballCard(rp),
                // 2 v 2 only: a 1 v 1 header would name the golfer in the
                // row under it.
                nassauCard: (_nassauCard(rp)?.singles ?? true)
                    ? null
                    : _nassauCard(rp),
                skinsCard: _skinsCard(rp),
                bankerCardId:
                    _bankerRound(rp) ? _bankerForSelectedHole(rp) : null,
                pickedUpIds: _noScore[_selectedHole] ?? const {},
                skippedIds: _skippedNow,
                annandaleSummary:
                    _activeGames(rp.round).contains('annandale_friday')
                        ? rp.annandaleFridaySummary : null,
                fortyBallsNet: _fortyBallsRound(rp)
                               && _fbState?.hole == _selectedHole
                    ? _fbState?.net
                    : null,
                solo: soloVariantOf(games) != null,
                bankerSummary: _resolvePrimaryFamily(
                        rp.round?.primaryGame, games) == GameIds.banker
                    ? rp.bankerSummary
                    : null,
                // Hot Spot's anchor for the hole on screen. Not gated on the
                // primary game: Hot Spot rotates the anchor every hole and
                // the group needs to know whose it is whether or not it is
                // the round's headline game.
                anchorId: games.contains(GameIds.hotSpot)
                    ? (rp.hotSpotHole(widget.foursomeId, _selectedHole)
                        ?['anchor_id'] as int?)
                    : null,
                ball:   _sideGameMarks(rp)?.ball,
                rumble: _sideGameMarks(rp)?.rumble,
                tiltCard: _tiltPrimary(rp)
                    ? rp.stablefordHole(_selectedHole)
                    : null,
                scotchCard: _scotchCard(rp),
                // **Banker's bets, above the golfers** — the max and the
                // three bets on the tee, then the doubles and the counter
                // once they are locked. Above, because the hole is bought
                // before it is played and a card under four rows and a
                // keypad is a card nobody finds.
                // **Mini Singles: who is playing whom, under the hole.**
                // The rows are in card order and the opponents change at the
                // turn, so without this the only way to find your match was
                // the leaderboard (Paul, 11 Nov 2026). Banker can never be
                // on the same round — it is one of the tray owners.
                grossOnly: _swatRound(rp),
                // Poker Golf's greenie pick rides at the TOP of the card, where
                // it is in reach (Paul, 12 Dec 2026).
                pokerGreenie: pokerFooter(rp, widget.foursomeId, _selectedHole),
                aboveRows: _swatCard(rp) != null && _swatCard(rp)!.three
                    ? SwatPhantomCard(card: _swatCard(rp)!)
                    : _whCard(rp) != null
                    ? Column(children: [
                        WolfHammerCallCard(
                          card: _whCard(rp)!,
                          busy: _whBusy,
                          onCall: (call, {int? partnerId}) => _whWrite(() =>
                              rp.wolfHammerCall(widget.foursomeId,
                                  _selectedHole, call,
                                  partnerId: partnerId)),
                          onLateDot: (m) => _whWrite(() => rp.wolfHammerDot(
                              widget.foursomeId, _selectedHole, m)),
                        ),
                        WolfHammerHammerCard(
                          card: _whCard(rp)!,
                          busy: _whBusy,
                          onAnswer: (a, {int? firstThrower}) => _whWrite(() =>
                              rp.wolfHammerThrow(widget.foursomeId,
                                  _selectedHole, a,
                                  firstThrower: firstThrower)),
                          onUndo: () => _whWrite(() => rp.wolfHammerUndo(
                              widget.foursomeId, _selectedHole)),
                        ),
                      ])
                    : _scotchCard(rp) != null
                    ? ScotchClosestCard(
                        card: _scotchCard(rp)!,
                        onPick: (pid, {required nobody}) =>
                            _scotchPick(rp, pid, nobody),
                        onClear: () => _scotchPick(rp, null, false,
                            clear: true),
                        onTwist: (level) async {
                          final err = await rp.scotchTwist(
                              widget.foursomeId, _selectedHole, level);
                          if (err != null && mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(err)));
                          } else {
                            _revealActiveRow();
                          }
                        })
                    : _soloCard(rp) != null
                    ? SoloHeader(card: _soloCard(rp)!)
                    : _pairDriveCard(rp) != null
                    ? PairDriveCard(
                        card: _pairDriveCard(rp)!,
                        onPick: (side, pid) async {
                          final err = await rp.setFourballDrive(
                              widget.foursomeId, side, _selectedHole, pid);
                          if (err != null && mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(err)));
                          }
                        })
                    : _miniSinglesCard(rp) != null
                    ? MiniSinglesMatches(card: _miniSinglesCard(rp)!)
                    : _threeCard(rp) != null
                    ? MiniSinglesThreeHeader(card: _threeCard(rp)!)
                    : (_bankerRound(rp) &&
                        rp.bankerSummary?.current?.hole == _selectedHole)
                    ? BankerBetsCard(
                        summary: rp.bankerSummary!,
                        roster: _bankerRoster(players),
                        // The engine closes the calls at the first gross;
                        // this asks the same question of what is on screen
                        // so the toggles dim the moment a key lands rather
                        // than after a round trip.
                        scoreIn: scores.isNotEmpty,
                        busy: _bankerBusy,
                        onMax: (v) => _bankerDeclare(rp, maxBet: v),
                        onBet: (pid, amt) => _bankerDeclare(rp, bets: [
                          {'player_id': pid, 'amount': amt}
                        ]),
                        onLock: () => _bankerDeclare(rp, lock: true),
                        onDouble: (pid, on) => _bankerDeclare(rp,
                            double_: on ? pid : null,
                            undouble: on ? null : pid),
                        onCounter: (on) => _bankerDeclare(rp, counter: on),
                      )
                    : null,
                holeData:        holeData,
                holeNumber:      _selectedHole,
                courseName:      rp.round?.course.name ?? '',
                players:         players,
                scorecard:       sc,
                holesInPlay:     _playOrderFor(rp),
                merged:          merged,
                scores:          scores,
                hotSpotIdx:      hotSpot,
                par:             par,
                nassau:          nas,
                // Team colours ride the side game too: pass the Nassau summary
                // for colouring whenever a Nassau-family game is present (even
                // as a side game), while [nassau]=nas keeps the in-card Nassau
                // UI primary-only.
                teamColorNassau: _nassauActive(games) ? rp.nassauSummary : null,
                skins:           skins,
                // Only pass sixesSummary when Sixes is actually active — a
                // stale summary from a prior Sixes game must not bleed into
                // P531 or other games and trigger the wrong SO algorithm.
                sixesSummary:    games.contains('sixes')      ? rp.sixesSummary    : null,
                vegasSummary:    games.contains('vegas')      ? rp.vegasSummary    : null,
                fourballSummary: games.contains('fourball')   ? rp.fourballSummary : null,
                tripleCupSummary: games.contains('triple_cup') ? rp.tripleCupSummary : null,
                points531Summary: games.contains('points_531') ? rp.points531Summary : null,
                // Gate on match play / cup singles being active so stale
                // bracket data can't tint a non-match-play (e.g. stroke-play)
                // round's player rows.
                matchPlayData:   (games.contains('match_play') ||
                        games.contains('singles_nassau') ||
                        games.contains('singles_18'))
                    ? rp.matchPlayData : null,
                isCupSingles:    games.contains('singles_nassau') || games.contains('singles_18'),
                hasThreePersonMatch:
                    games.contains('match_play') && rp.threePersonMatchSummary != null,
                handicapMode:    hMode,
                netPercent:      hPct,
                allowJunk:       allowJunk,
                blockedExtraSeg: needsTeamsSeg,
                // Two pickers, because they ask different questions: an
                // extra match is a free drag of all four golfers, while a
                // standard match is a choice between the two pairings the
                // rotation has left.
                onOpenExtraTeamsPicker: needsTeamsSeg == null
                    ? null
                    : () {
                        if (needsTeamsSeg.isExtra) {
                          _showExtraTeamPicker(needsTeamsSeg, players);
                          return;
                        }
                        final n = sixesMatchNeedingTeams(rp.sixesSummary);
                        if (n != null) {
                          _sixesPickerOpened.add(n);
                          _openSixesTeamPicker(rp, n);
                        }
                      },
                onScoreSelected: (m, score) {
                  final hole = _selectedHole;
                  final wasAllScored = _allScored(
                    players, _effectiveScores(sc, hole), hole);
                  _selectScore(m, score, hole);
                  // Editing a tapped player is a one-shot: once they pick a
                  // value, drop the override so the natural next-scorer resumes.
                  if (_editHotPid != null) {
                    setState(() => _editHotPid = null);
                  }
                  // Auto-save+advance the moment the last player on the hole
                  // gets a positive score.  Skip when clearing (score == -1)
                  // and when the hole was already complete (user is editing).
                  // Gated by the Auto-advance setting — when off, the user
                  // stays on the hole to verify and presses next manually.
                  final autoAdvance =
                      context.read<SettingsProvider>().autoAdvanceHole;
                  if (autoAdvance && score > 0 && !wasAllScored) {
                    final nowAllScored = _allScored(
                      players, _effectiveScores(sc, hole), hole);
                    if (nowAllScored) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (!mounted) return;
                        if (_selectedHole != hole) return;
                        final rp = context.read<RoundProvider>();
                        if (rp.submitting) return;
                        // **40 Balls posts and STAYS.** Auto-advance would
                        // carry the scorer past the one thing this game asks
                        // him for; the pager then says what is missing.
                        // **A tray game posts and STAYS**, like 40 Balls.
                        // The tray reports what the hole did and what takes
                        // over; advancing past it is advancing past the
                        // answer. Its own forward button is the advance.
                        if (hole < 18 &&
                            !_fortyBallsRound(rp) &&
                            !_raisesTray(rp)) {
                          _saveAndAdvance(ctx, players, par);
                        } else {
                          _saveCurrentHole(ctx, players, par);
                        }
                      });
                    }
                  }
                },
                // Tapping any golfer puts him at the keypad, scored or not
                // (`handoff-score-entry-tap`) — and tapping past one who is
                // owed a score, to another who is, skips him.
                onEditTap: (m) {
                  // No keypad while a Banker hole's bets are open, so there
                  // is nobody to put at it.
                  if (_bankerBetsOpen(rp, scores)) return;
                  final from = (hotSpot >= 0 && hotSpot < players.length)
                      ? players[hotSpot]
                      : null;
                  setState(() {
                    if (from != null &&
                        tapSkips(
                          from: from.player.id,
                          to: m.player.id,
                          owes: (id) => _owesScore(
                              players.firstWhere((p) => p.player.id == id),
                              scores),
                        )) {
                      _markSkipped(from.player.id);
                    }
                    _editHotPid = m.player.id;
                  });
                },
                // Junk, set up like Spots: a + Junk button per golfer
                // opening a tick sheet of the types in play, and on a par 3
                // the greenie pick at the foot of the card.
                junkTypesFor: (pid) =>
                    junkTypesFor(pid, _selectedHole, skins),
                onJunkTap: (pid) =>
                    openJunkSheet(widget.foursomeId, pid, _selectedHole),
                junkSheetOpen: junkSheetOpenFor,
                // Spots add-on (the capturesInScoreEntry carve-out): a + Spots
                // button per golfer, opening a tick sheet of the
                // types in play. Shown once Spots is on.
                spotsActive: spotsActive(rp),
                spotsTypesFor: (pid) =>
                    spotsTypesFor(pid, _selectedHole, rp.spotsSummary),
                onSpotsTap: (pid) =>
                    openSpotsSheet(widget.foursomeId, pid, _selectedHole),
                spotsSheetOpen: spotsSheetOpenFor,
                // Poker Golf's `+ Add`, on the golfer's own scoring line.
                pokerButtonFor: pokerActive(rp)
                    ? (pid) => pokerButtonFor(
                        rp, widget.foursomeId, pid, _selectedHole)
                    : null,
                // Long-press a player to record / undo a mid-round withdrawal.
                // Disabled once the round is final.
                onWithdrawTap: isComplete
                    ? null
                    : (m) => _showWithdrawSheet(rp, m, games),
                // Phantom player data (null when foursome has no phantom).
                phantomMembership: rp.round?.foursomes
                    .where((f) => f.id == widget.foursomeId)
                    .firstOrNull
                    ?.memberships
                    .where((m) => m.player.isPhantom)
                    .firstOrNull,
                phantomInit: rp.phantomInitFor(widget.foursomeId),
                // Borrowed-4th (leveled threesome) rendered INSIDE the card as
                // a 4th player row, when this foursome carries a phantom.
                // The greenie pick, on par 3s only. The SERVER decides
                // which holes those are — it has the pars and it is the one
                // walking the carry, so a client deriving par 3s would be a
                // second answer to the same question.
                // Spots or junk, never both — Spots excludes Skins in the
                // catalogue and always has. On a par 3 this is the greenie
                // pick; on any hole with something on it, the hole's own line.
                cardFooter:
                    spotsFooter(rp, widget.foursomeId, _selectedHole) ??
                    junkFooter(rp, widget.foursomeId, _selectedHole),
                bottomRow: (() {
                  if (!games.contains('irish_rumble')) return null;
                  final fs = rp.round?.foursomes
                      .where((f) => f.id == widget.foursomeId).firstOrNull;
                  final rid = rp.round?.id;
                  if (fs == null || rid == null || fs.hasPhantom != true) {
                    return null;
                  }
                  return BorrowedFourthRow(
                    roundId:     rid,
                    foursomeId:  fs.id,
                    currentHole: _selectedHole,
                  );
                })(),
              ),

              // **Solo: what the hole did, then the card.** The handoff's
              // order, and the reason for it is that the sentence is about
              // the hole just entered while the card is about the round — a
              // golfer reads down from the hole he is standing on.
              // **With the hole's card the scorecard leaves score entry** — it
              // stays on the leaderboard and the round view; the tray says
              // what the hole did. The old line and card remain as the
              // fallback until the card arrives.
              if (soloVariantOf(games) != null &&
                  rp.soloSummary?['configured'] == true &&
                  rp.soloHoleCard(_selectedHole) == null) ...[
                const SizedBox(height: 6),
                SoloHoleLine(
                  hole: rp.soloHole(_selectedHole),
                  variant: soloVariantOf(games)!,
                ),
                SoloScorecard(solo: rp.soloSummary!),
              ],

              // Stableford running-points band — only when Stableford is the
              // primary (as a side game it shows on the leaderboard, not here).
              if (_resolvePrimaryFamily(rp.round?.primaryGame, games) == 'stableford' &&
                  rp.stablefordResult != null)
                _StablefordStrip(
                  result:      rp.stablefordResult!,
                  currentHole: _selectedHole,
                ),
              const SizedBox(height: 12),

              // **Banker's strip, once the bets are locked.** The three
              // stakes, held with the word UNRESOLVED until all four scores
              // are in. The bets card itself is ABOVE the golfers now (the
              // hole card's `aboveRows`), and at the betting stage nothing
              // sits under them at all.
              //
              // **No scorecard here.** There were two — the round's grid
              // above the bets and a second inside the strip — and both are
              // the leaderboard's (`widgets/banker_board.dart`). Paul,
              // 10 Nov 2026: "I don't want the scorecard showing underneath
              // when we get to the bet entry stage."
              if (_resolvePrimaryFamily(rp.round?.primaryGame, games) ==
                      GameIds.banker &&
                  rp.bankerSummary != null &&
                  !_bankerBetsOpen(rp, scores)) ...[
                BankerEntryStrip(
                  summary: rp.bankerSummary!,
                  hole: _selectedHole,
                  // Counts what is on the card OR just typed, so "N to go"
                  // ticks down as the group enters rather than only after a
                  // save.
                  scoredCount: players.where((m) {
                    final typed = _pending[_selectedHole]?[m.player.id];
                    if (typed == _kClearedScore) return false;  // cleared
                    return (typed ??
                            sc.holeData(_selectedHole)
                                ?.scoreFor(m.player.id)
                                ?.grossScore) !=
                        null;
                  }).length,
                  fieldSize: players.length,
                ),
                const SizedBox(height: 4),
              ],

              // Game status cards
              _GameStatusSection(
                games:                   games,
                primaryGame:             _resolvePrimaryFamily(rp.round?.primaryGame, games),
                nassau:                  nas,
                skins:                   skins,
                sixesSummary:            games.contains('sixes')             ? rp.sixesSummary              : null,
                vegasSummary:            games.contains('vegas')             ? rp.vegasSummary              : null,
                fourballSummary:         games.contains('fourball')          ? rp.fourballSummary           : null,
                tripleCupSummary:        games.contains('triple_cup')        ? rp.tripleCupSummary          : null,
                points531Summary:        games.contains('points_531')        ? rp.points531Summary           : null,
                // Gate on match play / cup singles being active so stale
                // bracket data can't tint a non-match-play round's rows.
                // **The bracket card leaves this screen for a Mini Singles
                // group** (handoff-mini-singles-score-entry, 11 Nov 2026):
                // both semis and a dimmed final from the first tee. The tray
                // reports the matches live on the hole, and the bracket is
                // the leaderboard's.
                matchPlayData:           ((games.contains('match_play') ||
                        games.contains('singles_nassau') ||
                        games.contains('singles_18')) &&
                        !_miniSinglesRound(rp) && !_threeRound(rp))
                    ? rp.matchPlayData : null,
                threePersonMatchSummary: games.contains('three_person_match')
                        && !_threeRound(rp)
                    ? rp.threePersonMatchSummary : null,
                foursomeId:              widget.foursomeId,
                roundId:                 rp.round?.id,
                players:                 players,
                scorecard:               sc,
                currentHole:             _selectedHole,
                loadingNassau:           rp.loadingNassau,
                loadingSkins:            rp.loadingSkins,
                loadingSixes:            rp.loadingSixes,
                loadingTripleCup:        rp.loadingTripleCup,
                loadingPoints531:        rp.loadingPoints531,
                loadingVegas:            rp.loadingVegas,
                loadingMatchPlay:        rp.loadingMatchPlay &&
                                         !_miniSinglesRound(rp) &&
                                         !_threeRound(rp),
                loadingThreePersonMatch: rp.loadingThreePersonMatch,
                onTapHole:               _selectHole,
                irBallsConfig:           games.contains('irish_rumble')
                    ? (rp.round?.irBallsConfig ?? const [])
                    : const [],
                irHandicapMode:          rp.round?.handicapMode ?? 'net',
                // The TOURNAMENT's handicap wins on a tournament round: the
                // round-level Stroke Play config is a casual thing and is
                // absent there, and the round's own fields are defaults the
                // tournament never wrote to.
                strokePlayHandicapMode:
                    (rp.scorecard?.scoringMode.isNotEmpty ?? false)
                        ? rp.scorecard!.scoringMode
                        : rp.lowNetConfig?['handicap_mode'] as String? ?? 'net',
                strokePlayNetPercent:
                    (rp.scorecard?.scoringMode.isNotEmpty ?? false)
                        ? rp.scorecard!.scoringNetPercent
                        : rp.lowNetConfig?['net_percent'] as int? ?? 100,
                // **A tournament round has no game-specific grid**, because
                // the game lives on the tournament and the round carries no
                // `active_games` of its own — so the screen ended below the
                // hole card with room to spare. The standard card goes there.
                // 40 Balls: the picker reloads whenever a score on this
                // hole might have changed — a save bumps the scorecard's
                // identity, and moving hole changes the hole.
                fortyBallsFoursomeId:
                    _fortyBallsRound(rp) ? widget.foursomeId : null,
                fortyBallsToken: '${_selectedHole}:'
                    '${rp.scorecard?.holeData(_selectedHole)?.scores.length}',
                onFortyBallsState: (st) {
                  if (!mounted) return;
                  setState(() => _fbState = st);
                  // The hole's scores have reached the server and we are
                  // still holding the pick — send it now, on the hole, rather
                  // than waiting for the scorer to leave it.
                  if (st != null && st.scoresIn &&
                      _fbPending.containsKey(st.hole)) {
                    _flushFortyBalls(st.hole);
                  }
                },
                fortyBallsLocalNets: _fortyBallsRound(rp)
                    ? _fbLocalNets(sc, players, _selectedHole)
                    : const {},
                fortyBallsPending: _fbPending[_selectedHole],
                onFortyBallsPending: (n) =>
                    setState(() => _fbPending[_selectedHole] = n),
                // **Not on a ball round**: the card is the leaderboard's there
                // (the ball game's board draws it with the carrier in gold),
                // and under the keypad and tray it only crowds the entry.
                tournamentCard:
                    (rp.scorecard?.fieldStanding.isNotEmpty ?? false) &&
                        !games.contains('pink_ball'),
                stablefordResult:
                    games.contains('stableford') ? rp.stablefordResult : null,
                holesInPlay:             _playOrderFor(rp),
              ),

              const SizedBox(height: 16),
            ],
          ),
        ),
        ),
      ),
    ]);
  }

}

// ===========================================================================
// Active-hole score card
// ===========================================================================

// Const-default callbacks for the optional Spots controls.
List<SpotTypeInfo> _zeroSpots(int _) => const [];
bool _zeroSpotsClosed(int _) => false;
void _noopPid(int _) {}

class _HoleScoreCard extends StatelessWidget {
  final ScorecardHole?          holeData;
  final int                     holeNumber;
  final String                  courseName;
  final List<Membership>        players;
  final Scorecard               scorecard;
  /// The round's holes in play order — lets the net<100% stroke dots do the
  /// partial-round scale + re-rank. Empty = treat as a full round.
  final List<int>               holesInPlay;
  final Map<int, Map<int, int>> merged;
  final Map<int, int>           scores;
  final int                     hotSpotIdx;
  /// Hot Spot's anchor for THIS hole — null when the game is not on, or on a
  /// hole the finish rule gives no anchor (17 and 18 under "best 2").
  /// `hotSpotIdx` above is unrelated: it is which row the entry cursor sits
  /// on, and the collision of names is historical.
  final int?                    anchorId;
  final int                     par;
  final NassauSummary?          nassau;
  /// Nassau summary used ONLY for team COLOURING (name tint + left bar) — it's
  /// populated even when Nassau/Singles Match is a SIDE game, so the teams still
  /// colour the rows. The primary-gated [nassau] above still governs the
  /// Nassau-only in-card UI (banner / presses / outcome) per parallel-games.
  final NassauSummary?          teamColorNassau;
  final SkinsSummary?           skins;
  final SixesSummary?           sixesSummary;
  final VegasSummary?           vegasSummary;
  final FourballSummary?        fourballSummary;
  /// Annandale Friday: colours each golfer by his TEAM and heads each team.
  final AnnandaleFridaySummary? annandaleSummary;
  final TripleCupSummary?       tripleCupSummary;
  final Points531Summary?       points531Summary;
  /// Banker's strokes are PAIRWISE — each opponent has one relationship, with
  /// the banker, and the banker has three. A row can draw one dot, so the
  /// summary comes down and `_strokesForHole` picks the right one per row.
  final BankerSummary?          bankerSummary;
  final String                  handicapMode;
  final int                     netPercent;
  final bool                    allowJunk;

  /// Non-null when the current hole is inside a Sixes extras segment that
  /// has no teams assigned yet.  Score entry is disabled until teams are set.
  final SixesSegment?           blockedExtraSeg;

  /// Callback that re-opens the extra-match team picker (for users who
  /// dismissed the auto-open modal without selecting teams).
  final VoidCallback?           onOpenExtraTeamsPicker;

  /// Phantom player membership — null when the foursome has no phantom.
  final Membership?         phantomMembership;
  /// Result of PhantomInitView — contains per-hole source player mapping.
  final PhantomInitResult?  phantomInit;

  /// Cup singles bracket data — used to color player names by team.
  final Map<String, dynamic>?   matchPlayData;

  /// True when this foursome is playing cup singles (singles_nassau or
  /// singles_18).  Set from the active-games list so match-play handicap
  /// activates immediately, even before matchPlayData has loaded.
  final bool                    isCupSingles;

  /// True when this foursome is playing the 3-player variant of Mini Singles
  /// Bracket (Three-Person Match) — drives the legend's bracket help text.
  final bool                    hasThreePersonMatch;

  final void Function(Membership, int) onScoreSelected;
  final void Function(Membership)      onEditTap;
  final List<SpotTypeInfo> Function(int pid) junkTypesFor;
  final void Function(int pid) onJunkTap;
  final bool Function(int pid) junkSheetOpen;

  /// Spots capture add-on: an inline ⊖ N spots ⊕ control under each player
  /// name (like junk, but always shows the minus — spots can go negative).
  final bool                    spotsActive;
  final List<SpotTypeInfo> Function(int pid) spotsTypesFor;
  final void Function(int pid) onSpotsTap;
  final bool Function(int pid) spotsSheetOpen;
  /// Poker Golf's `+ Add` for a golfer, drawn on his row. Null when off.
  final Widget Function(int pid)? pokerButtonFor;

  /// Long-press a player row to manage a mid-round withdrawal.  Null when
  /// the viewer can't manage the foursome (not TD / not the scorer).
  final void Function(Membership)?     onWithdrawTap;

  /// A solo round — one golfer, and the opponent is par.
  ///
  /// Only the name's colour depends on it: blue against par's red, which is
  /// the pairing the Won row on the card below reads by. See
  /// `widgets/solo_board.dart` for why red is a side here and not a loss.
  final bool solo;

  /// The group's net to par, drawn as the hole header's badge. Null on every
  /// other game, and on 40 Balls until the first load lands.
  final int? fortyBallsNet;

  /// 40 Balls enters on a keypad at the foot of the screen, so the active
  /// row must NOT also carry an inline picker — two controls for one number,
  /// inches apart, is worse than either.
  final bool useKeypad;

  /// The field's ball game on this hole, and Irish Rumble's count — the two
  /// things a field-wide side game adds to the card
  /// (`handoff_stroke_play_side_games`). Both null when the round does not
  /// play them, which is what makes the badge and the strip absent rather
  /// than empty.
  final BallOnHole?   ball;
  final RumbleOnHole? rumble;

  /// **Tilt's card** for the hole on screen — each golfer's multiplier and the
  /// points the hole scored at it. Null on every other game.
  final StrokePlayHoleCard? tiltCard;

  /// **Six Point Scotch's card** — each golfer sits under his side's band.
  final ScotchHoleCard? scotchCard;

  /// A card between the hole's header and the golfers' rows. Banker's bets:
  /// the one thing on this screen that has to be done BEFORE a score.
  final Widget? aboveRows;

  /// Marks the active golfer's row so the screen can scroll it back into view
  /// after something above it (Scotch's closest / twist) is answered.
  final GlobalKey? activeRowKey;
  final Widget? pokerGreenie;

  /// Oakmont SWAT: rows show gross and the index, no net.
  final bool grossOnly;

  /// Las Vegas' hole card, for the side headers — the live half of that
  /// game, because what a golfer watches is the number forming. Null on
  /// every other round, which is what keeps the headers absent rather than
  /// empty.
  final VegasHoleCard? vegasHole;

  /// Fourball's hole card, for the side headers and their best-ball tags.
  /// **Null once the match has closed out** — past that hole there is no
  /// team score for a ball to be the best of, so the caller stops passing it
  /// rather than the header pretending there is.
  final FourballHoleCard? fourballHole;

  /// Who banks this hole, for the gold `BANK` tag on his row. Null on
  /// every round but a Banker one.
  final int? bankerCardId;

  /// Skins' hole card, for the worth header over the golfer card — what
  /// this hole is actually worth, which four nets cannot say without the
  /// carry. Null when Skins is not the primary.
  final SkinsHoleCard? skinsCard;

  /// Nassau's hole card, for the side headers and their best-ball tags.
  ///
  /// **The same header Fourball draws**, because a Nassau side IS the same
  /// object with the same best ball — two headers meaning one thing is how
  /// they come to look different. Null on a 1 v 1, where a header over each
  /// row would be a label saying the name directly under it.
  final NassauHoleCard? nassauCard;

  /// Golfers the scorer has marked as picked up on this hole. Empty on every
  /// round but a Fourball past its close-out.
  final Set<int> pickedUpIds;

  /// Skipped at the keypad on this hole and still owed a score.
  final Set<int> skippedIds;

  const _HoleScoreCard({
    this.fortyBallsNet,
    this.ball,
    this.tiltCard,
    this.scotchCard,
    this.rumble,
    this.aboveRows,
    this.activeRowKey,
    this.pokerGreenie,
    this.grossOnly = false,
    this.vegasHole,
    this.fourballHole,
    this.nassauCard,
    this.skinsCard,
    this.bankerCardId,
    this.pickedUpIds = const {},
    this.skippedIds = const {},
    this.useKeypad = false,
    this.solo = false,
    this.anchorId,
    required this.holeData,
    required this.holeNumber,
    this.courseName = '',
    required this.players,
    required this.scorecard,
    this.holesInPlay = const [],
    required this.merged,
    required this.scores,
    required this.hotSpotIdx,
    required this.par,
    required this.nassau,
    this.teamColorNassau,
    required this.skins,
    this.sixesSummary,
    this.vegasSummary,
    this.fourballSummary,
    this.annandaleSummary,
    this.tripleCupSummary,
    this.points531Summary,
    this.matchPlayData,
    this.isCupSingles = false,
    this.hasThreePersonMatch = false,
    this.bankerSummary,
    required this.handicapMode,
    required this.netPercent,
    required this.allowJunk,
    this.blockedExtraSeg,
    this.onOpenExtraTeamsPicker,
    required this.onScoreSelected,
    required this.onEditTap,
    required this.junkTypesFor,
    required this.onJunkTap,
    required this.junkSheetOpen,
    this.spotsActive   = false,
    this.spotsTypesFor = _zeroSpots,
    this.onSpotsTap    = _noopPid,
    this.spotsSheetOpen = _zeroSpotsClosed,
    this.pokerButtonFor,
    this.onWithdrawTap,
    this.phantomMembership,
    this.phantomInit,
    this.bottomRow,
    this.cardFooter,
  });

  /// Optional widget rendered as the last row INSIDE the card (e.g. the Irish
  /// Rumble borrowed-4th row).
  final Widget? bottomRow;
  /// Drawn at the foot of the card, below every player. Spots' greenie pick
  /// on a par 3; null on every other hole.
  final Widget? cardFooter;

  int? get _lowPlayingHandicap {
    if (handicapMode != 'strokes_off' || players.isEmpty) return null;
    return players.map((m) => m.playingHandicap).reduce((a, b) => a < b ? a : b);
  }

  /// True when the phantom row should render on *hole*.
  ///
  ///   • Triple Cup 2v1 → only on the fourball segment, where the
  ///     phantom partners the solo.  Foursomes (alt-shot) and singles
  ///     don't use the phantom, so hiding the row prevents "Waiting
  ///     for Glenn…" from misleading users on holes 7-18.
  ///   • Non-TC phantoms (e.g. Points 5-3-1 intra-foursome rotation)
  ///     run on every hole, so we default to true when there's no TC
  ///     summary attached.
  bool _phantomBelongsOnHole(int hole) {
    final tc = tripleCupSummary;
    if (tc != null) {
      // Triple Cup 2v1: the phantom is the solo's fourball partner only;
      // hide the row on foursomes / singles segments.
      for (final m in tc.matches) {
        if (m.segment != 'fourball') continue;
        return hole >= m.startHole && hole <= m.endHole;
      }
      return false; // TC has no fourball match → no phantom anywhere
    }
    // Non-TC: the phantom membership exists structurally (every foursome
    // has 4 memberships) but only Points 5-3-1 actually rotates/displays
    // a phantom row.  For other active games (Match Play, Stroke Play,
    // Nassau, Skins, Sixes, etc.) the phantom is dead weight and the
    // "Copies X this hole" row just confuses the score entry.
    return points531Summary != null;
  }

  /// Per-hole name colour for [m] when a match-play single-elim bracket
  /// is active — returns the same green/blue convention the
  /// MatchPlayDetailView uses for player1 / player2 of the relevant
  /// match (semi on holes 1–9, final / 3rd on holes 10–18).  Falls back
  /// to the cup-singles / Triple Cup map (or null) so the legacy paths
  /// keep working untouched.
  // Calmed team red / slate (matches GolfTokens.teamRed / teamBlue and the
  // MatchPlayDetailView swatches).  Per the May 2026 design audit (D-04),
  // team identity uses the calmer palette so loud reds stay reserved for
  // errors and destructive actions.
  static final _kMatchPlayP1Color = GameColors.team1; // blue
  static final _kMatchPlayP2Color = GameColors.team2; // orange

  Color? _nameColorFor(Membership m, int hole) {
    // Solo first, and it can be: a solo round has one golfer and none of the
    // games below it.
    if (solo) return soloGolfer;
    // Match Play single-elim: per-match green/blue based on player1
    // vs player2 slot in the match covering [hole].
    final mp = matchPlayData;
    if (mp != null && mp['bracket_type'] == 'single_elim') {
      final matches = (mp['matches'] as List?) ?? [];
      final targetRound = hole <= 9 ? 1 : 2;
      for (final raw in matches) {
        final match = Map<String, dynamic>.from(raw as Map);
        if ((match['round'] as int? ?? 0) != targetRound) continue;
        if (targetRound == 2 && match['players_tbd'] == true) continue;
        if (match['player1_id'] == m.player.id) return _kMatchPlayP1Color;
        if (match['player2_id'] == m.player.id) return _kMatchPlayP2Color;
      }
    }
    // Casual Nassau (1-v-1 match or 2-v-2 best-ball): tint each side blue
    // (team 1) / red (team 2) so the names, the T1/T2 badges, AND the header
    // banner all share the same two team colours. Cup colours win when present.
    final cup = _cupSinglesColors[m.player.id];
    if (cup != null) return cup;
    // Team colouring uses the colour-only summary (present even when Nassau /
    // Singles Match is a SIDE game), falling back to the primary [nassau].
    final n = teamColorNassau ?? nassau;
    if (n != null) {
      if (n.team1.any((p) => p.playerId == m.player.id)) return GameColors.team1;
      if (n.team2.any((p) => p.playerId == m.player.id)) return GameColors.team2;
    }
    // Sixes: tint by the current segment's team (partners rotate every 6 holes),
    // so it's clear who's paired this segment — matching the Match grid colours.
    final sx = sixesSummary;
    if (sx != null) {
      final seg = _sixesSegmentForHole(sx, hole);
      if (seg != null) {
        if (seg.team1.playerIds.contains(m.player.id)) return GameColors.team1;
        if (seg.team2.playerIds.contains(m.player.id)) return GameColors.team2;
      }
    }
    // Las Vegas: fixed 2v2 teams → blue (team 1) / orange (team 2).
    final vg = vegasSummary;
    if (vg != null) {
      final t = vg.teamOf(m.player.id);
      if (t == 1) return GameColors.team1;
      if (t == 2) return GameColors.team2;
    }
    // Annandale Friday: three teams (or a pair and a three), each its own
    // colour — the same colours the setup screen and the board use.
    final af = annandaleSummary;
    if (af != null) {
      final t = af.teamOf(m.player.id);
      if (t != null) return annandaleTeamColour(t);
    }
    // Fourball: fixed 2v2 teams → blue (team 1) / orange (team 2).
    final fb = fourballSummary;
    if (fb != null) {
      final t = fb.teamOf(m.player.id);
      if (t == 1) return GameColors.team1;
      if (t == 2) return GameColors.team2;
    }
    return null;
  }

  /// The Sixes segment that owns [hole] — extras own overlapping holes, and a
  /// later (shifted) standard segment wins, mirroring the strokes logic.
  /// Delegates to `utils/sixes_standing.segmentForHole`. It used to be a copy
  /// living here; the standing row needs the same answer to know whether its
  /// colour still means what these rows mean, and two implementations of
  /// "which match is this hole in" would eventually disagree about exactly
  /// that.
  SixesSegment? _sixesSegmentForHole(SixesSummary sx, int hole) =>
      segmentForHole(sx, hole, holesInPlay);

  /// Returns a playerId → team color map for the active games that
  /// pin players to a side: cup singles brackets and Triple Cup.  Cup
  /// singles wins when both are active (legacy precedence).
  Map<int, Color> get _cupSinglesColors {
    final result = <int, Color>{};

    // Triple Cup: map every player to their team's accent colour.
    // In cup mode the summary carries the configured TournamentTeam
    // colour; in casual mode it falls back to red/blue.  Players
    // appear on every match they're in, but team assignment is
    // stable across matches so we take the first occurrence.
    if (tripleCupSummary != null) {
      final t1 = tripleCupSummary!.team1Color;
      final t2 = tripleCupSummary!.team2Color;
      for (final m in tripleCupSummary!.matches) {
        for (final p in m.players) {
          if (p.isPhantom) continue;
          result.putIfAbsent(
            p.playerId,
            () => p.teamNumber == 1 ? t1 : t2,
          );
        }
      }
    }

    // Cup singles brackets (existing behavior) — overrides Triple Cup
    // when both happen to apply, which they shouldn't in practice.
    final mp = matchPlayData;
    if (mp != null && mp['bracket_type'] == 'cup_singles') {
      Color tc(String? raw) {
        switch ((raw ?? '').toLowerCase().trim()) {
          case 'red':    return const Color(0xFFB71C1C);
          case 'blue':   return const Color(0xFF0D47A1);
          case 'green':  return const Color(0xFF1B5E20);
          case 'gold':
          case 'yellow': return const Color(0xFFF57F17);
          case 'orange': return const Color(0xFFE65100);
          case 'purple': return const Color(0xFF4A148C);
          default:       return const Color(0xFF455A64);
        }
      }
      final t1Color = tc(mp['team1_colour'] as String?);
      final t2Color = tc(mp['team2_colour'] as String?);
      for (final m in (mp['matches'] as List? ?? [])) {
        final mm  = Map<String, dynamic>.from(m as Map);
        final p1  = mm['player1_id'] as int?;
        final p2  = mm['player2_id'] as int?;
        if (p1 != null) result[p1] = t1Color;
        if (p2 != null) result[p2] = t2Color;
      }
    }

    return result;
  }

  // `_cupSinglesHandicapFor` was here — it fed the `gets N` chip and nothing else.
  // Removed with it on 22 Sep 2026.

  /// Cup singles match-play handicap: lower of the two paired players gets 0
  /// strokes; higher gets (own_hcp - opponent_hcp) strokes allocated by SI.
  int _cupSinglesStrokesFor(Membership m, int si) {
    final matches = (matchPlayData?['matches'] as List?) ?? [];
    for (final raw in matches) {
      final match = Map<String, dynamic>.from(raw as Map);
      final p1Id  = match['player1_id'] as int?;
      final p2Id  = match['player2_id'] as int?;
      int? opponentId;
      if (p1Id == m.player.id)      opponentId = p2Id;
      else if (p2Id == m.player.id) opponentId = p1Id;
      else continue;
      final opp = players.where((x) => x.player.id == opponentId).firstOrNull;
      if (opp == null) return 0;
      final so = m.playingHandicap - opp.playingHandicap;
      if (so <= 0) return 0;
      return strokesOnHole(so, si);
    }
    return 0;
  }

  // `_bankerGets` was here — it fed the `gets N` chip and nothing else.
  // Removed with it on 22 Sep 2026.

  /// Banker's per-row stroke for a hole, or null when this is not a Banker
  /// round (or the hole has no banker yet).
  /// The pairwise rule lives in `utils/banker_strokes.dart`, which the
  /// keypad reads too — two copies of it is how the keypad came to say
  /// `1 stroke` over a row showing none.
  int? _bankerStrokes(Membership m, ScorecardHole? h) => h == null
      ? null
      : bankerStrokesOnHole(bankerSummary, m.player.id, h.holeNumber);

  int _strokesForHole(Membership m, ScorecardHole? h) {
    // SWAT is gross: nobody gets a stroke, whatever the round's handicap says.
    if (grossOnly) return 0;
    // **A skins POOL states the strokes for this hole outright.** Strokes-
    // off there is off the low man in the POOL, who is usually in another
    // group, so the allocation below — which anchors on this foursome's
    // low — would show dots the pool does not give. The keypad already
    // reads the card (`_keypadStrokes`); a row that disagreed with the
    // keypad under it is the Sixes report again.
    final pool = skinsCard;
    if (pool != null && pool.acrossGroups && h != null &&
        h.holeNumber == pool.hole) {
      for (final p in pool.players) {
        if (p.playerId == m.player.id) return p.strokes;
      }
    }
    if (h == null || handicapMode == 'gross') return 0;
    final entry = h.scoreFor(m.player.id);
    final mySi  = entry?.strokeIndex ?? h.strokeIndex;

    // Triple Cup: pull the exact segment-specific stroke count from
    // the summary the backend already computed (team-vs-team SO on
    // foursomes, per-pair SO on certain singles, Sixes-spread on
    // fourball, etc.).  Falls through to the legacy paths when the
    // current hole isn't in any TC match — keeps things safe before
    // the summary loads.
    if (tripleCupSummary != null) {
      final tcStrokes = _tripleCupExpectedStrokes(m.player.id, h.holeNumber);
      if (tcStrokes != null) return tcStrokes;
    }

    // **Banker: the dot follows the MATCH, not the man.**
    //
    // Every other game allocates once across the foursome. Banker cannot: an
    // opponent's only stroke relationship is with the banker, and the banker
    // holds three at once. A row has one dot, so an opponent gets the stroke
    // he receives IN HIS MATCH — which is why a golfer who GIVES the banker
    // shots shows no dot at all, however high his own handicap — and the
    // banker gets his stroke off the LOW golfer, the one absolute figure he
    // has. If he is the low golfer he never strokes, which is right: nobody
    // gives the low man anything.
    final bk = _bankerStrokes(m, h);
    if (bk != null) return bk;

    // Cup singles: match-play handicap (lower of the pair = 0, higher = diff).
    // isCupSingles is set from the games list so this fires even before
    // matchPlayData has loaded.  When matchPlayData is available we can compute
    // the exact per-match differential; otherwise fall back to strokes-off-low
    // across all four players (better than full net).
    if (isCupSingles) {
      if (matchPlayData?['bracket_type'] == 'cup_singles') {
        return _cupSinglesStrokesFor(m, mySi);
      }
      // Fallback: strokes off the lowest handicap in the foursome.
      final low = players.map((x) => x.playingHandicap).reduce((a, b) => a < b ? a : b);
      final so  = m.playingHandicap - low;
      return so > 0 ? strokesOnHole(so, mySi) : 0;
    }

    if (handicapMode == 'net') {
      // @100% the backend already stored/predicted the (partial-aware) strokes.
      if (netPercent == 100 && entry != null) return entry.handicapStrokes;
      // Custom % → derive locally, partial-round aware (scale + re-rank).
      final effective = roundHalfUp(m.playingHandicap * netPercent / 100.0);
      final universe = scorecard.holes.isEmpty
          ? 18
          : scorecard.holes.map((x) => x.holeNumber).reduce((a, b) => a > b ? a : b);
      return partialStrokesOnHole(
        effective, h.holeNumber, holesInPlay, universe,
        (hh) => scorecard.holeData(hh)?.scoreFor(m.player.id)?.strokeIndex
            ?? scorecard.holeData(hh)?.strokeIndex ?? 18,
      );
    }
    if (handicapMode == 'strokes_off') {
      // Match Play single-elim brackets compute SO vs the per-match
      // opponent rather than the foursome-wide low.  Returns null when
      // no opponent is known (back-9 tentative, etc.) — fall through to
      // the foursome-low fallback in that case.
      if (matchPlayData?['bracket_type'] == 'single_elim') {
        final mpStrokes =
            _matchPlayStrokesOnHole(m.player.id, h.holeNumber, mySi);
        if (mpStrokes != null) return mpStrokes;
      }
      final low = _lowPlayingHandicap;
      if (low == null) return 0;
      final rawSo = m.playingHandicap - low;
      if (rawSo <= 0) return 0;
      // Apply the same net_percent scaling the backend uses.
      final so = roundHalfUp(rawSo * netPercent / 100.0);
      if (so <= 0) return 0;
      // Sixes: use the exact per-segment allocation so colors match the
      // backend calculation exactly (segment boundaries, dying strokes, etc).
      if (sixesSummary != null) {
        return _sixesSoStrokesOnHole(
          playerSo:    so,
          holeNumber:  holeNumber,
          strokeIndex: mySi,
          summary:     sixesSummary!,
          scorecard:   scorecard,
          holesInPlay: holesInPlay,
          playerId:    m.player.id,
        );
      }
      // Non-Sixes SO: 18-hole SI threshold.
      return strokesOnHole(so, mySi);
    }
    return 0;
  }

  // `_effectiveHcap` went with `_effectiveHcapForRound` — the round-total
  // handicap had exactly one reader, and it was the chip.

  // `_effectiveHcapForRound` was here — it fed the `gets N` chip and nothing else.
  // Removed with it on 22 Sep 2026.

  // ── Match Play (single_elim) per-opponent SO helpers ────────────────────
  // For regular match-play brackets in Strokes-Off-Low mode we show each
  // player's strokes relative to their actual head-to-head opponent — not
  // the foursome-wide low.  Round 1 (holes 1–9) uses the semi opponent;
  // round 2 (holes 10–18) uses the final / 3rd-place opponent once it's
  // confirmed.  Returns null when no opponent is known yet (back-9 still
  // tentative, no bracket, etc.) so callers can fall back to the previous
  // behaviour.

  int? _matchPlayOpponentHcap(int playerId, int hole) {
    final mpData = matchPlayData;
    if (mpData == null) return null;
    if (mpData['bracket_type'] != 'single_elim') return null;
    final matches     = (mpData['matches'] as List?) ?? [];
    final targetRound = hole <= 9 ? 1 : 2;
    for (final raw in matches) {
      final match = Map<String, dynamic>.from(raw as Map);
      if ((match['round'] as int? ?? 0) != targetRound) continue;
      // Skip back-9 matches whose players aren't confirmed yet — the
      // bubble would otherwise jump around as the semis play out.
      if (targetRound == 2 && match['players_tbd'] == true) continue;
      final p1Id = match['player1_id'] as int?;
      final p2Id = match['player2_id'] as int?;
      int? oppId;
      if (p1Id == playerId)      oppId = p2Id;
      else if (p2Id == playerId) oppId = p1Id;
      else continue;
      if (oppId == null) return null;
      final opp = players.where((x) => x.player.id == oppId).firstOrNull;
      return opp?.playingHandicap;
    }
    return null;
  }

  int? _matchPlaySo(int playerId, int hole) {
    final p = players.where((x) => x.player.id == playerId).firstOrNull;
    if (p == null) return null;
    final oppHcap = _matchPlayOpponentHcap(playerId, hole);
    if (oppHcap == null) return null;
    final diff = p.playingHandicap - oppHcap;
    return diff > 0 ? diff : 0;
  }

  int? _matchPlayStrokesOnHole(int playerId, int hole, int si) {
    final so = _matchPlaySo(playerId, hole);
    if (so == null) return null;
    if (so == 0) return 0;
    final scaled = roundHalfUp(so * netPercent / 100.0);
    if (scaled <= 0) return 0;
    return strokesOnHole(scaled, si);
  }

  /// Expected handicap strokes for *playerId* on *hole* per the
  /// Triple Cup match that contains that hole.  Returns null when
  /// the hole is outside every match (caller falls back to the
  /// generic NET/SO calculation), or when the player isn't on a
  /// team for that match.  Bypasses local recomputation by reading
  /// the value the backend already produced in `match.players[*]
  /// .strokes_by_hole` — so the entry-screen dots agree with the
  /// leaderboard detail grid hole-for-hole.
  int? _tripleCupExpectedStrokes(int playerId, int hole) {
    final tc = tripleCupSummary;
    if (tc == null) return null;
    for (final m in tc.matches) {
      if (hole < m.startHole || hole > m.endHole) continue;
      final entry = m.players.firstWhere(
        (p) => p.playerId == playerId,
        orElse: () => const TripleCupMatchPlayer(
            playerId: -1, name: '', shortName: '', teamNumber: 0),
      );
      if (entry.playerId == -1) continue;
      return entry.strokesByHole[hole] ?? 0;
    }
    return null;
  }

  /// SO ("strokes off") value the BACKEND computed for *playerId* in
  /// the Triple Cup match containing *hole*.  Mirrors the per-match
  /// SO badge on the leaderboard — which already honors the 2v1
  /// fourball "phantom is scratch" rule (baseline 0) and the per-pair
  /// singles reset.  Returns null when the hole isn't inside any TC
  /// match (e.g. before the summary loads).  Callers use this to drive
  /// the player-row hcap badge so it matches the dots and the
  /// leaderboard hole-for-hole.
  int? _tripleCupSoForHole(int playerId, int hole) {
    final tc = tripleCupSummary;
    if (tc == null) return null;
    for (final m in tc.matches) {
      if (hole < m.startHole || hole > m.endHole) continue;
      final entry = m.players.firstWhere(
        (p) => p.playerId == playerId,
        orElse: () => const TripleCupMatchPlayer(
            playerId: -1, name: '', shortName: '', teamNumber: 0),
      );
      if (entry.playerId == -1) continue;
      return entry.soForHole(hole);   // per-hole SO (fourball donor), else per-match
    }
    return null;
  }

  // `_tripleCupEntriesForHole` was here — it fed the `gets N` chip and nothing else.
  // Removed with it on 22 Sep 2026.

  /// True when this player is on a Triple Cup foursomes (alt-shot)
  /// team for the current hole but it's the PARTNER's turn to play.
  /// False for the active player, for non-foursomes holes, for non-TC
  /// games, and when no first-tee player is set yet.
  bool _isInactiveAltShot(int playerId) {
    if (tripleCupSummary == null) return false;
    final hole = holeNumber;
    for (final m in tripleCupSummary!.matches) {
      if (m.segment != 'foursomes') continue;
      if (hole < m.startHole || hole > m.endHole) continue;
      final onTeam = m.players.firstWhere(
        (p) => p.playerId == playerId && !p.isPhantom,
        orElse: () => const TripleCupMatchPlayer(
            playerId: -1, name: '', shortName: '', teamNumber: 0),
      );
      if (onTeam.teamNumber == 0) return false;
      final active = m.activePlayerId(onTeam.teamNumber, hole);
      if (active == null) return false;
      return active != playerId;
    }
    return false;
  }

  String? _teamLabelFor(int playerId) {
    // Triple Cup: team_number 1 → Red (T1), 2 → Blue (T2).
    if (tripleCupSummary != null) {
      for (final m in tripleCupSummary!.matches) {
        for (final p in m.players) {
          if (p.playerId == playerId && !p.isPhantom) {
            return p.teamNumber == 1 ? 'T1' : 'T2';
          }
        }
      }
    }
    if (nassau == null) return null;
    // Nassau: no "T1"/"T2" text badge — team identity is the colour (the name
    // is tinted Blue/Orange via _nameColorFor and the row carries a matching
    // coloured left edge), so a letter badge would be redundant.
    return null;
  }

  SkinsHole? _skinsHoleData(int hole) {
    if (skins == null) return null;
    return skins!.holes.where((h) => h.hole == hole).firstOrNull;
  }

  /// How many skins are on the line entering [hole].
  /// Walks backward through resolved holes: each consecutive trailing tie
  /// (isCarry = true, no winner) adds 1 to the pot.  Resets to 1 after a
  /// winner or a killed skin (no carryover).
  static int _currentCarryPot(SkinsSummary skins, int hole) {
    int pot = 1;
    // Walk holes 1..(hole-1) in order, reset/accumulate.
    for (int h = 1; h < hole; h++) {
      final hd = skins.holes.where((x) => x.hole == h).firstOrNull;
      if (hd == null) break; // not yet scored, pot stays
      if (hd.winnerId != null || hd.isDead) {
        pot = 1; // winner claimed or skin killed — reset
      } else if (hd.isCarry) {
        pot++; // tie with carryover — accumulate
      }
    }
    return pot;
  }

  /// Points awarded to each player on `holeNumber`, or empty map if not yet scored.
  Map<int, double> _p531HolePoints() {
    final s = points531Summary;
    if (s == null) return const {};
    final h = s.holes.where((h) => h.hole == holeNumber).firstOrNull;
    if (h == null) return const {};
    return { for (final e in h.entries) e.playerId: e.points };
  }

  /// Cumulative Points 5-3-1 total for a player (from server summary).
  double _p531CumulativeFor(int playerId) {
    final s = points531Summary;
    if (s == null) return 0.0;
    return s.players
        .where((p) => p.playerId == playerId)
        .firstOrNull
        ?.points ?? 0.0;
  }

  // `_buildHoleHeader` was here — the par / yardage / index line, collapsed
  // across the tees in play. **Moved to `widgets/hole_header.dart` as
  // `holeHeaderLine` 25 Sep 2026**, with the header that draws it.

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // Nassau hole result
    final nassauHole = nassau?.holes
        .where((h) => h.hole == holeNumber)
        .firstOrNull;

    // Skins hole outcome
    final skinsHole = _skinsHoleData(holeNumber);

    // Carry pot: how many skins are on the line for this hole.
    // Only meaningful when the hole hasn't been decided yet.
    final carryPot = (skins != null && skinsHole?.winnerId == null)
        ? _currentCarryPot(skins!, holeNumber)
        : 1;

    // `handoff-score-entry-template`: the hole is its OWN card above the
    // golfers', not the top of the same one.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The shared header — `widgets/hole_header.dart`. It was written
        // inline here and every game with its own play screen drew a
        // different one; the `?` legend is score entry's own and rides in
        // as `trailing`, which is the only part of it that is.
        HoleHeader(
          holeData:    holeData,
          holeNumber:  holeNumber,
          players:     players,
          // The course is the app bar's title now, so the hole card does not
          // repeat it.
          courseName:  '',
          holesInPlay: holesInPlay,
          // 40 Balls only: the group's net, which the reworked packet moves
          // out of the picker and onto the header.
          badge: fortyBallsNet == null
              ? null
              : FortyBallsNetBadge(net: fortyBallsNet!),
          // "?" legend — explains the row meta (handicap chip, dots, tee,
          // totals, game-specific badges). Adaptive to the active game(s)
          // so we don't show irrelevant rows.
          trailing: IconButton(
            tooltip: 'What do these mean?',
            icon: Icon(
              Icons.help_outline,
              size: 22,
              color: theme.colorScheme.primary,
            ),
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              showDragHandle: true,
              builder: (_) => _ScoreEntryLegendSheet(
                hasSkins:        skins != null,
                hasNassau:       nassau != null,
                hasSixes:        sixesSummary != null,
                hasTripleCup:    tripleCupSummary != null,
                hasPoints531:    points531Summary != null,
                hasVegas:        vegasSummary != null,
                // The 4-player bracket also feeds matchPlayData for cup
                // singles; isCupSingles tells those apart.
                hasMatchPlay:    matchPlayData != null && !isCupSingles,
                hasThreePersonMatch: hasThreePersonMatch,
                isEighteenHoleMatch: nassau?.isEighteenHoleMatch ?? false,
                isCupSingles:    isCupSingles,
                handicapMode:    handicapMode,
              ),
            ),
          ),
        ),

        const SizedBox(height: 10),
        Card(
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Halved.cardBorder, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Irish Rumble: how many of the group's balls count here. Nothing
          // is entered for it — this strip is the whole of what the game
          // needs on score entry, and it is drawn only when the server sends
          // a count (see `RumbleCountStrip`).
          if (rumble != null)
            RumbleCountStrip(
                count: rumble!.count, allCount: rumble!.allCount),

          if (aboveRows != null) aboveRows!,
          if (pokerGreenie != null)
            Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: pokerGreenie!),

          // Skins hole outcome + carry chip — off once the tray says it,
          // with the nets that decided it and what rides on. Rabbit's grid
          // and Survivor's outcome line came off for the same reason.
          // Nassau hole outcome banner — off once the tray says it, which
          // it does in more words and with the reason beside it.
          if (nassauCard == null &&
              nassauHole != null && nassauHole.winner != null)
            _NassauHoleOutcome(hole: nassauHole, nassau: nassau!),

          // Skins hole outcome banner
          if (skinsCard == null &&
              skinsHole != null && skinsHole.winnerShort != null)
            _SkinsHoleOutcome(skinsHole: skinsHole),

          // Carry pot chip — shown when >1 skin is on the line and hole
          // is not yet decided.
          if (skinsCard == null &&
              skins != null && skinsHole?.winnerId == null && carryPot > 1)
            _SkinsCarryChip(pot: carryPot),

          // Player rows + inline picker
          ...players.asMap().entries.expand((entry) {
            final idx        = entry.key;
            final m          = entry.value;
            // A team header over the first golfer of each team.
            final teamHead = <Widget>[
              if (annandaleSummary != null &&
                  (idx == 0 ||
                   annandaleSummary!.teamOf(players[idx - 1].player.id) !=
                       annandaleSummary!.teamOf(m.player.id)))
                AnnandaleTeamHeader(
                    summary: annandaleSummary!, playerId: m.player.id),
              // Las Vegas: the same slot, carrying the side's NUMBER as it
              // builds — `45` once both of its scores are in, an em dash
              // before that.
              if (vegasHole?.sideOf(m.player.id) != null &&
                  (idx == 0 ||
                   vegasHole!.sideOf(players[idx - 1].player.id)?.side !=
                       vegasHole!.sideOf(m.player.id)?.side))
                VegasSideHeader(side: vegasHole!.sideOf(m.player.id)!),
              // Fourball: the same slot. A NAME for the side — the tray
              // reports the best balls once the hole is complete.
              if (fourballHole?.sideOf(m.player.id) != null &&
                  (idx == 0 ||
                   fourballHole!.sideOf(players[idx - 1].player.id)?.side !=
                       fourballHole!.sideOf(m.player.id)?.side))
                FourballSideHeader(
                    side: fourballHole!.sideOf(m.player.id)!),
              // Nassau and Nassau Nine: the same slot and the same header.
              if (nassauCard?.sideOf(m.player.id) != null &&
                  (idx == 0 ||
                   nassauCard!.sideOf(players[idx - 1].player.id)?.side !=
                       nassauCard!.sideOf(m.player.id)?.side))
                FourballSideHeader(
                    side: nassauCard!.sideOf(m.player.id)!),
              // Six Point Scotch: the same band, naming the side by both
              // golfers' initials.
              if (scotchCard?.sideOf(m.player.id) != null &&
                  (idx == 0 ||
                   scotchCard!.sideOf(players[idx - 1].player.id)?.side !=
                       scotchCard!.sideOf(m.player.id)?.side))
                SideHeaderBand(
                    label: scotchCard!.sideOf(m.player.id)!.label,
                    colour: sideColour(
                        scotchCard!.sideOf(m.player.id)!.side)),
              // Skins has no sides, so this is ONE header over the card
              // rather than one a side: what the hole is worth.
              if (skinsCard != null && idx == 0)
                SkinsHoleWorth(card: skinsCard!),
            ];
            final gross      = scores[m.player.id];
            final isHot      = idx == hotSpotIdx;
            final matchStrok = _strokesForHole(m, holeData);



            // Points 5-3-1: per-hole award and cumulative total.
            final p531Hole       = points531Summary != null
                ? _p531HolePoints()[m.player.id]
                : null;
            final p531Cumulative = points531Summary != null
                ? _p531CumulativeFor(m.player.id)
                : null;

            // Foursomes alt-shot: dim the partner whose turn it isn't.
            // Active is determined by hole parity from the team's
            // first-tee-off pick (server-supplied).
            final dimmed = _isInactiveAltShot(m.player.id);
            final withdrawn = m.isWithdrawnOnHole(holeNumber);
            final pickedUp  = pickedUpIds.contains(m.player.id);
            // Anywhere on the row, scored or not. Blocked while extra-match
            // teams are unassigned, for a golfer withdrawn on the hole and
            // for alternate shot's resting partner.
            final VoidCallback? rowTap = (pickedUp ||
                    !withdrawn && !dimmed && !isHot &&
                    blockedExtraSeg == null)
                ? () => onEditTap(m)
                : null;
            final rowWidget = GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: rowTap,
              onLongPress: onWithdrawTap != null
                  ? () => onWithdrawTap!(m)
                  : null,
              child: _PlayerRow(
                member:              m,
                gross:               gross,
                isHot:               isHot,
                par:                 par,
                comboTee:            m.comboTeeOnHole(holeNumber),
                isAnchor:            anchorId != null &&
                                     anchorId == m.player.id,
                isBank:              bankerCardId != null &&
                                     bankerCardId == m.player.id,
                // `liveHere`, not `alive`: on the hole the ball was lost on
                // the switch is still there to be undone, so the row has to
                // still say whose ball it was.
                ballGame:            (ball != null &&
                                      ball!.liveHere &&
                                      ball!.carrierId == m.player.id)
                    ? ball!.gameName
                    : null,
                strokesOnThisHole:   matchStrok,
                teamLabel:           _teamLabelFor(m.player.id),
                nameColor:           _nameColorFor(m, holeNumber),
                allowJunk:           allowJunk,
                junkTypes:           allowJunk
                    ? junkTypesFor(m.player.id) : const [],
                dimmed:              dimmed,
                deemphasized:        hotSpotIdx != -1 && !isHot,
                withdrawn:           withdrawn,
                pickedUp:            pickedUp,
                skipped:             skippedIds.contains(m.player.id),
                grossOnly:           grossOnly,
                // Under a team header, or first on the card, the band is the
                // rule and the row adds none.
                flushTop:            idx == 0 || teamHead.isNotEmpty,
                p531HolePoints:      p531Hole,
                p531CumulativePoints: p531Cumulative,
                onTap: rowTap,
                onJunkTap:    allowJunk ? () => onJunkTap(m.player.id) : null,
                junkSheetOpen: allowJunk && junkSheetOpen(m.player.id),
                spotsActive:  spotsActive,
                spotsTypes:   spotsActive ? spotsTypesFor(m.player.id) : const [],
                onSpotsTap:   spotsActive ? () => onSpotsTap(m.player.id) : null,
                spotsSheetOpen: spotsActive && spotsSheetOpen(m.player.id),
                pokerButton: pokerButtonFor?.call(m.player.id),
                tilt:        tiltCard?.player(m.player.id)?.tilt,
                tiltPoints:  tiltCard == null
                    ? null
                    : (tiltCard!.player(m.player.id)?.pointsText ?? ''),
              ),
            );
            if (!isHot) return [...teamHead, rowWidget];

            // Active player: wrap the name row AND the entry control in ONE
            // "entry section" box.  Border + wash take the player's TEAM colour
            // (Blue/Orange) when on a team, else neutral grey (skins / the other
            // side-game golfer in the Larry solution).  The wash is a very light
            // tint of that same colour, shared with the nested picker.
            final teamColor  = _nameColorFor(m, holeNumber);
            // No team colour (e.g. Points 5-3-1): frame the active golfer in
            // PINE with a stronger wash so the highlighted row clearly outranks
            // the sage "completed" band — a neutral grey box read too light.
            final boxColor   = teamColor ?? Halved.pine;
            // The keypad owns entry for 40 Balls; the row keeps its box and
            // its `isHot` outline, which is the whole of what the design
            // asks the row to show.
            final entryControl = useKeypad
                ? const SizedBox.shrink()
                : blockedExtraSeg == null
                ? InlineScorePicker(
                    par:             par,
                    strokes:         matchStrok,
                    currentScore:    gross,
                    boxBorderColor:  boxColor,
                    boxFillColor:    Colors.white,
                    onScoreSelected: (score) => onScoreSelected(m, score),
                  )
                : _SetTeamsPrompt(
                    matchNumber: (sixesSummary?.segments
                            .indexOf(blockedExtraSeg!) ?? -1) + 1,
                    onTap: onOpenExtraTeamsPicker,
                  );
            return [
              ...teamHead,
              // Keyed on hole and golfer so each new entry reveals its row:
              // the keypad covers the last rows of a big card.
              //
              // **No frame round the active golfer any more.** The old
              // "entry section" box held the row AND the inline picker; the
              // template marks the active row with a mint wash and a ring on
              // its box, and the keypad is a sheet at the bottom. A game still
              // on the inline picker draws it directly under the row.
              RevealOnMount(
                key: ValueKey('entry-$holeNumber-${m.player.id}'),
                child: Column(
                  key: activeRowKey,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [rowWidget, entryControl],
                ),
              ),
            ];
          }).toList(),

          // Phantom player row — read-only, shown at the bottom when
          // the foursome has a phantom player.  In 2v1 TC the phantom
          // is the solo's FOURBALL partner only; the foursomes (alt-
          // shot) and singles (ghost-singles) segments don't use it,
          // so hide the row on those holes — otherwise the user sees
          // "Waiting for Glenn…" on holes 7-18 where Glenn isn't
          // actually contributing.  For non-TC phantoms (Points 5-3-1
          // intra-foursome rotation), always show the row.
          if (phantomMembership != null
              && _phantomBelongsOnHole(holeNumber))
            Builder(builder: (_) {
              Color? phantomTeamColor;
              int?   phantomTeamNumber;
              if (tripleCupSummary != null) {
                final phantomPid = phantomMembership!.player.id;
                for (final m in tripleCupSummary!.matches) {
                  final onT1 = m.players.any(
                    (p) => p.playerId == phantomPid && p.teamNumber == 1,
                  );
                  final onT2 = m.players.any(
                    (p) => p.playerId == phantomPid && p.teamNumber == 2,
                  );
                  if (onT1) {
                    phantomTeamColor = tripleCupSummary!.team1Color;
                    phantomTeamNumber = 1;
                    break;
                  }
                  if (onT2) {
                    phantomTeamColor = tripleCupSummary!.team2Color;
                    phantomTeamNumber = 2;
                    break;
                  }
                }
              }
              return _PhantomPlayerRow(
                phantom:           phantomMembership!,
                holeNumber:        holeNumber,
                scores:            scores,
                phantomInit:       phantomInit,
                players:           players,
                tcPhantom:         tripleCupSummary?.phantom,
                phantomTeamColor:  phantomTeamColor,
                phantomTeamNumber: phantomTeamNumber,
                par:               par,
                donorStrokesThisHole:
                    _tripleCupExpectedStrokes(
                        phantomMembership!.player.id, holeNumber) ?? 0,
              );
            }),
          // Optional extra row inside the card (e.g. the Irish Rumble
          // borrowed-4th), so it reads as a 4th player, not a footer.
          if (bottomRow != null) bottomRow!,
          // A real FOOTER, below the last player: Spots' greenie pick on a
          // par 3. `bottomRow` could not carry it — that slot exists to read
          // as another player's row, and a greenie belongs to the HOLE.
          if (cardFooter != null) cardFooter!,
        ],
      ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Legend bottom sheet — opened by the "?" on the hole-card header.
// Adapts to the active games on this foursome so we only show rows that
// match what the user actually sees on screen.
// ---------------------------------------------------------------------------

class _ScoreEntryLegendSheet extends StatelessWidget {
  final bool   hasSkins;
  final bool   hasNassau;
  final bool   hasSixes;
  final bool   hasTripleCup;
  final bool   hasPoints531;
  final bool   hasVegas;
  /// 4-player single-elimination bracket (Mini Singles Bracket / match_play).
  final bool   hasMatchPlay;
  /// 3-player variant reached via the same pick (Three-Person Match).
  final bool   hasThreePersonMatch;
  /// True for the heads-up 18-Hole Match (Nassau Overall-only): the hole
  /// banner reads "Match: … wins hole" with no front/back/total split.
  final bool   isEighteenHoleMatch;
  final bool   isCupSingles;
  final String handicapMode; // 'net' | 'gross' | 'strokes_off'

  const _ScoreEntryLegendSheet({
    required this.hasSkins,
    required this.hasNassau,
    required this.hasSixes,
    required this.hasTripleCup,
    required this.hasPoints531,
    required this.hasVegas,
    required this.hasMatchPlay,
    required this.hasThreePersonMatch,
    required this.isEighteenHoleMatch,
    required this.isCupSingles,
    required this.handicapMode,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    Widget row(Widget badge, String title, String body) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 56, child: Center(child: badge)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: theme.textTheme.titleSmall),
            const SizedBox(height: 2),
            Text(body, style: theme.textTheme.bodySmall),
          ]),
        ),
      ]),
    );

    Widget pill(String text, {Color? bg, Color? fg}) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg ?? scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(text,
          style: theme.textTheme.labelSmall
              ?.copyWith(color: fg, fontWeight: FontWeight.w600)),
    );

    final showHcapChip = handicapMode != 'gross' || isCupSingles;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Score row guide', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            const Divider(height: 1),

            if (showHcapChip)
              row(
                const Text('• •', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                'Stroke dots',
                'Strokes received on THIS hole (one dot per stroke).',
              ),

            if (hasTripleCup)
              row(
                pill('White'),
                'Tee box',
                'Tee the player is using — drives par and stroke index.',
              ),

            row(
              const NetScoreButton(
                score: 3, par: 4, strokes: 0,
                selected: false, width: 30, height: 30,
              ),
              'Score notation guide',
              'Standard scorecard notation, net to par (or gross if Net-style '
                  'entry is off).  Under par is red — a circle for birdie, a '
                  'double circle for eagle or better.  Par is plain black.  Over '
                  'par is a square — bogey, or a double square for double bogey '
                  'or worse.',
            ),

            if (hasSkins) ...[
              const SizedBox(height: 4),
              const Divider(height: 1),
              const SizedBox(height: 4),
              Text('Skins', style: theme.textTheme.labelLarge),
              row(
                Icon(Icons.emoji_events, size: 22, color: scheme.primary),
                'Hole winner',
                'Trophy marks the player who took the skin.  Ties → carry over (when carryover is on).',
              ),
              row(
                pill('3', bg: scheme.primaryContainer, fg: scheme.onPrimaryContainer),
                'Skin total',
                'Cumulative skins won (regular + junk) — your running tally toward the payout.',
              ),
            ],

            if (hasNassau) ...[
              const SizedBox(height: 4),
              const Divider(height: 1),
              const SizedBox(height: 4),
              // The 18-Hole Match runs on Nassau (Overall bet only), so the
              // front/back/total framing doesn't apply — describe it as a match.
              Text(isEighteenHoleMatch ? 'Singles Match' : 'Nassau',
                  style: theme.textTheme.labelLarge),
              row(
                Icon(Icons.emoji_events, size: 22, color: scheme.primary),
                'Hole outcome banner',
                isEighteenHoleMatch
                    ? 'Colored strip under the hole names who won it (trophy) or '
                        'shows a halve.  A single 18-hole match — no front / back '
                        '/ total split.'
                    : 'Colored strip under the hole names the team that won it '
                        '(trophy) or shows a halve.  Front 9, back 9 and total '
                        'are tracked as separate bets.',
              ),
            ],

            if (hasSixes) ...[
              const SizedBox(height: 4),
              const Divider(height: 1),
              const SizedBox(height: 4),
              Text('Sixes', style: theme.textTheme.labelLarge),
              row(
                pill('M1', bg: scheme.primaryContainer, fg: scheme.onPrimaryContainer),
                'Match segment',
                'Six holes per segment.  Teams switch each segment (1-6, 7-12, 13-18).',
              ),
            ],

            if (hasPoints531) ...[
              const SizedBox(height: 4),
              const Divider(height: 1),
              const SizedBox(height: 4),
              Text('Points 5-3-1', style: theme.textTheme.labelLarge),
              row(
                pill('+5', bg: Colors.green.shade100, fg: Colors.green.shade900),
                'Hole points',
                'Best net = 5, second = 3, third = 1.  Ties split evenly.',
              ),
            ],

            if (hasTripleCup) ...[
              const SizedBox(height: 4),
              const Divider(height: 1),
              const SizedBox(height: 4),
              Text('Triple Cup', style: theme.textTheme.labelLarge),
              row(
                Icon(Icons.layers, size: 22, color: scheme.primary),
                'Segment format',
                'Fixed teams (T1 vs T2).  The format changes every 6 holes — '
                    'Fourball (best ball) 1–6, Foursomes (alt-shot) 7–12, '
                    'Singles 13–18.  Partners stay the same throughout.',
              ),
            ],

            if (hasVegas) ...[
              const SizedBox(height: 4),
              const Divider(height: 1),
              const SizedBox(height: 4),
              Text('Las Vegas', style: theme.textTheme.labelLarge),
              row(
                Icon(Icons.casino, size: 22, color: scheme.primary),
                'Team number',
                'Each team’s two net scores combine into a two-digit number '
                    '(low ball first — e.g. a 4 and a 5 make 45).  The gap '
                    'between the teams’ numbers is the points swing on the hole.',
              ),
            ],

            if (hasMatchPlay || hasThreePersonMatch) ...[
              const SizedBox(height: 4),
              const Divider(height: 1),
              const SizedBox(height: 4),
              Text('Mini Singles Bracket', style: theme.textTheme.labelLarge),
              // A 3-player group plays the Three-Person variant; only a true
              // 4-player group sees the front/back bracket text.
              if (hasMatchPlay && !hasThreePersonMatch)
                row(
                  Icon(Icons.account_tree, size: 22, color: scheme.primary),
                  'Bracket format',
                  'Two 9-hole semifinals on the front 9; the winners meet in the '
                      'final on the back 9, while the two losers play a 3rd–4th '
                      'place consolation match.',
                ),
              if (hasThreePersonMatch)
                row(
                  Icon(Icons.account_tree, size: 22, color: scheme.primary),
                  '3-player format',
                  'Three-Person Match — Points 5-3-1 over the front 9 seeds the '
                      'bracket, then the top two play a 1v1 match on the back 9.',
                ),
            ],
          ]),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Phantom player row — read-only, always at the bottom of the hole card
// ---------------------------------------------------------------------------

class _PhantomPlayerRow extends StatelessWidget {
  final Membership        phantom;
  final int               holeNumber;
  final Map<int, int>     scores;        // real-player gross scores this hole
  final PhantomInitResult? phantomInit;
  final List<Membership>  players;       // real players (for name lookup)
  /// Cross-foursome phantom donor info from the TC summary.  Non-null
  /// in 2v1 TC fourball; null in 4-player TC and intra-foursome phantom
  /// modes (e.g. Points 5-3-1).
  final NassauPhantomInfo? tcPhantom;
  /// Solo's team color when the phantom is in a 2v1 TC foursome.  Used
  /// dimmed so the phantom reads as part of its team but still clearly
  /// "auto-scored, don't touch."  Null falls back to neutral ghost.
  final Color?            phantomTeamColor;
  /// The phantom's strokes on this hole (backend-computed, per-hole donor).
  /// Drives the "•" dots in the mirrored hcap bubble.
  final int               donorStrokesThisHole;
  /// Phantom's cup team number (1/2) — drives the "T1"/"T2" badge that
  /// replaces the person icon so the row matches the real players. Null
  /// for non-TC phantoms (keeps the neutral icon).
  final int?              phantomTeamNumber;
  /// Hole par — colors the score box by net-to-par (golf convention).
  final int?              par;

  const _PhantomPlayerRow({
    required this.phantom,
    required this.holeNumber,
    required this.scores,
    required this.players,
    this.phantomInit,
    this.tcPhantom,
    this.phantomTeamColor,
    this.donorStrokesThisHole = 0,
    this.phantomTeamNumber,
    this.par,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Dimmed team color when available (2v1 TC) — falls back to the
    // neutral ghost grey for intra-foursome phantoms / pre-config states.
    final neutralGhost = theme.colorScheme.onSurface.withValues(alpha: 0.38);
    final tint         = phantomTeamColor != null
        ? Color.alphaBlend(
            phantomTeamColor!.withValues(alpha: 0.65),
            theme.colorScheme.surface,
          )
        : neutralGhost;

    // ── Cross-foursome (TC 2v1) phantom path ──────────────────────
    // Use donor info from the TC summary: the donor's name appears in
    // parens on the row title, and the per-hole score chip shows the
    // donor's NET (= phantom's stored gross after D1) or a "Waiting…"
    // placeholder when the donor hasn't yet posted that hole.
    if (tcPhantom != null) {
      final donor       = tcPhantom!.donorForHole(holeNumber);
      final donorName   = donor?.playerName ?? 'donor';   // full name in subtitle
      final donorSo     = tcPhantom!.soForHole(holeNumber);
      final hasScore    = donor?.hasScore ?? false;
      // Phantom's HoleScore.gross_score now carries the donor's raw GROSS
      // (the per-hole donor strokes-off is applied by the scoring layer), so
      // it displays like the other 3 players — gross digit + an SO badge.
      final phantomGross = scores[phantom.player.id];
      const title        = 'Phantom';
      final subtitle     = hasScore
          ? 'Gross from $donorName'
          : 'Waiting for $donorName…';

      return Container(
        decoration: BoxDecoration(
          // Team-color tint to match the real player rows (faint fill + a
          // 4px left edge in the team color).
          color: phantomTeamColor != null
              ? phantomTeamColor!.withValues(alpha: 0.07)
              : null,
          border: Border(
            top: BorderSide(color: theme.colorScheme.outlineVariant),
            left: phantomTeamColor != null
                ? BorderSide(color: phantomTeamColor!, width: 4)
                : BorderSide.none,
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            // Team badge (T1/T2) — matches the real player rows; falls back
            // to the neutral person icon for non-TC phantoms.
            if (phantomTeamNumber != null && phantomTeamColor != null) ...[
              Container(
                width: 28,
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                decoration: BoxDecoration(
                  color: phantomTeamColor!.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  'T$phantomTeamNumber',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: phantomTeamColor,
                  ),
                ),
              ),
              const SizedBox(width: 6),
            ] else ...[
              Icon(Icons.person_outline, size: 18, color: tint),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Text(
                      title,   // "Phantom" — bold to match the player rows
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: tint,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 6),
                    // The "-N •" hcap bubble sits next to "Phantom", mirroring
                    // the players' badge beside their short name.
                    Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.secondaryContainer
                            .withOpacity(0.6),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                            color: theme.colorScheme.outlineVariant),
                      ),
                      child: Text(
                        '-$donorSo'
                        '${donorStrokesThisHole > 0 ? ' ${'•' * donorStrokesThisHole}' : ''}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.onSecondaryContainer,
                        ),
                      ),
                    ),
                  ]),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(color: tint),
                  ),
                ],
              ),
            ),
            if (phantomGross != null && hasScore)
              // Identical NetScoreButton to the real players so the phantom's
              // box matches its partner exactly — same size, golf colors
              // (red net-under-par), circle/square, no red fill.
              Stack(
                clipBehavior: Clip.none,
                children: [
                  NetScoreButton(
                    score:    phantomGross,
                    par:      par ?? 4,
                    strokes:  donorStrokesThisHole,
                    selected: false,
                    width:    40,
                    height:   36,
                  ),
                  // The 40x36 score box, not a grid cell — three dots cost
                  // 15px of 40 here and clear the digit, so this keeps the
                  // horizontal run it has always had.
                  StrokeDotRow(
                      strokes: donorStrokesThisHole,
                      color: theme.colorScheme.primary),
                ],
              )
            else
              SizedBox(
                width: 40,
                height: 36,
                child: Center(
                  child: Text(
                    '…',
                    style: theme.textTheme.bodySmall?.copyWith(color: tint),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    // ── Intra-foursome (Points 5-3-1 etc.) phantom path — unchanged ──
    final sourcePid   = phantomInit?.sourceByHole[holeNumber];
    final sourceScore = sourcePid != null ? scores[sourcePid] : null;
    final sourceName  = sourcePid != null
        ? players
            .where((m) => m.player.id == sourcePid)
            .firstOrNull
            ?.player
            .displayShort
        : null;

    final String subtitle;
    if (sourceName != null) {
      subtitle = 'Copies $sourceName this hole';
    } else if (phantomInit != null) {
      subtitle = 'Phantom player';
    } else {
      subtitle = 'Phantom (initialising…)';
    }

    return Container(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Icon(Icons.person_outline, size: 18, color: neutralGhost),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  phantom.player.displayShort,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: neutralGhost,
                    fontStyle: FontStyle.italic,
                  ),
                ),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(color: neutralGhost),
                ),
              ],
            ),
          ),
          if (sourceScore != null)
            Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: neutralGhost.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: neutralGhost.withValues(alpha: 0.3)),
              ),
              child: Text(
                '$sourceScore',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: neutralGhost,
                  fontStyle: FontStyle.italic,
                ),
              ),
            )
          else
            SizedBox(
              width: 32,
              height: 32,
              child: Center(
                child: Text('—', style: theme.textTheme.bodySmall?.copyWith(color: neutralGhost)),
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Nassau hole outcome banner
// ---------------------------------------------------------------------------

class _NassauHoleOutcome extends StatelessWidget {
  final NassauHoleData hole;
  final NassauSummary  nassau;
  const _NassauHoleOutcome({required this.hole, required this.nassau});

  @override
  Widget build(BuildContext context) {
    final theme  = Theme.of(context);
    final winner  = hole.winner!;
    final isMatch = nassau.isEighteenHoleMatch;
    final prefix  = isMatch ? 'Match' : 'Nassau';
    final Color bg;
    final Color fg;
    final String label;
    if (winner == 'halved') {
      bg    = Colors.grey.shade100;
      fg    = Colors.grey.shade700;
      // It's the HOLE that's halved, not the match/Nassau — say so plainly
      // (the win labels already read "… wins hole", so they stay clear).
      label = 'Hole: Halved';
    } else if (winner == 'team1') {
      bg    = GameColors.team1Bg;
      fg    = GameColors.team1;
      label = '$prefix: ${nassauWonByLabel(1, nassau.team1)} wins hole';
    } else {
      bg    = GameColors.team2Bg;
      fg    = GameColors.team2;
      label = '$prefix: ${nassauWonByLabel(2, nassau.team2)} wins hole';
    }
    return Container(
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Row(children: [
        // A halved hole is the term the app is named after — mark it with the
        // brand mark; a won hole keeps the trophy.
        if (winner == 'halved')
          const HalvedMark(size: 18, tooltip: 'Halved')
        else
          Icon(Icons.emoji_events, size: 14, color: fg),
        const SizedBox(width: 6),
        Text(label,
            style: theme.textTheme.bodySmall
                ?.copyWith(fontWeight: FontWeight.w600, color: fg)),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Skins hole outcome banner
// ---------------------------------------------------------------------------

class _SkinsHoleOutcome extends StatelessWidget {
  final SkinsHole skinsHole;
  const _SkinsHoleOutcome({required this.skinsHole});

  @override
  Widget build(BuildContext context) {
    final theme   = Theme.of(context);
    final winner  = skinsHole.winnerShort!;
    final carry   = skinsHole.isCarry;
    final val     = skinsHole.skinsValue;
    final label   = carry
        ? 'Skins: $winner wins ($val skin${val > 1 ? 's' : ''} incl. carry)'
        : 'Skins: $winner wins hole';
    return Container(
      color: Colors.green.shade50,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Row(children: [
        Icon(Icons.sports_golf, size: 14, color: Colors.green.shade700),
        const SizedBox(width: 6),
        Text(label,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: Colors.green.shade700,
            )),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Skins carry-pot chip
// ---------------------------------------------------------------------------

/// Amber banner shown on the active hole when >1 skin is on the line.
class _SkinsCarryChip extends StatelessWidget {
  final int pot;
  const _SkinsCarryChip({required this.pot});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      color: Colors.amber.shade50,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Row(children: [
        Icon(Icons.local_fire_department, size: 14, color: Colors.amber.shade800),
        const SizedBox(width: 6),
        Text(
          '$pot skins on the line',
          style: theme.textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w600,
            color: Colors.amber.shade900,
          ),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Player row
// ---------------------------------------------------------------------------

class _PlayerRow extends StatelessWidget {
  final Membership    member;
  final int?          gross;
  final bool          isHot;
  final int           par;
  /// Which tee this golfer plays on THIS hole — combo sets only, and only on
  /// his own row. Null for an ordinary tee and for a combo the course data
  /// cannot resolve, which draw the same thing: nothing.
  final String?       comboTee;
  /// This golfer is Hot Spot's ANCHOR on this hole — his score counts
  /// whatever it is, plus the best net of the others.
  ///
  /// **On the row, not only in a banner above the card.** The anchor IS the
  /// game, and it changes every hole; a strip over the top of a card full of
  /// names is not where anybody looks for which of four men it is. Reported
  /// from the course on the 2nd tee: "I don't know who is in the hot spot".
  final bool          isAnchor;

  /// He banks this hole. **The same gold as the Hot Seat anchor and for the
  /// same reason** — it is a ROLE and not a result, so it must not borrow
  /// the win green; and the two never appear on one row, because a round
  /// plays one of those games.
  final bool          isBank;
  /// This golfer carries the field's ball game on THIS hole — the pill reads
  /// the organiser's own name for it. Null on every other row, and on every
  /// row once the ball is gone.
  ///
  /// **On the row, for the reason Hot Seat's anchor is**: the carrier changes
  /// every hole, and a banner over a card full of names is not where anybody
  /// looks for which of four men it is.
  final String?       ballGame;
  final VoidCallback? onTap;
  final int           strokesOnThisHole;
  final String?       teamLabel;
  /// Override name color (e.g. cup singles team color). Ignored when isHot.
  final Color?        nameColor;
  final bool          allowJunk;
  final List<SpotTypeInfo> junkTypes;
  final VoidCallback?      onJunkTap;
  final bool               junkSheetOpen;
  final bool          spotsActive;
  final List<SpotTypeInfo> spotsTypes;
  final VoidCallback?      onSpotsTap;
  final bool               spotsSheetOpen;
  /// Poker Golf's button, under the name like Spots'.
  final Widget?            pokerButton;

  /// **Tilt only.** The golfer's state on this hole (`on` is the multiplier he
  /// stands on) and the hole's points with the multiplier applied, as the
  /// server writes them (`+8`, `−12`). Null on every other game, which leaves
  /// the row exactly as it was.
  final TiltOnHole?        tilt;
  final String?            tiltPoints;

  /// True for the dimmed partner in a Triple Cup foursomes (alt-shot)
  /// hole — only the active player tees off this hole, so their
  /// partner shouldn't be the score target.  Score selection disabled.
  final bool          dimmed;

  /// True when a different row is the active score target — this row is
  /// de-emphasised (dimmed, still tappable) so the active player stands out.
  final bool          deemphasized;

  /// True when this player has withdrawn ("can't continue") and is out
  /// for the hole being shown — render a WD badge and no score box.
  final bool          withdrawn;

  /// Picked up on a Fourball hole past the close-out.
  ///
  /// Dimmed with a dash where the score box is, and still TAPPABLE: a digit
  /// or `Clear` takes the mark off, which is the only way back for a golfer
  /// marked by mistake. Distinct from [withdrawn], which is the round-level
  /// "can't continue" and is the server's.
  final bool          pickedUp;

  /// Skipped at the keypad on this hole and still owed a score: dashed box and
  /// a SKIPPED tag (`handoff-score-entry-skip`). On this device only.
  final bool          skipped;

  /// The first row under a team header (or the first row at all): no rule
  /// above it, because the band is already the divider.
  final bool          flushTop;

  /// Points 5-3-1: points this player earned on the active hole (null = not yet scored).
  final double?       p531HolePoints;

  /// Points 5-3-1: cumulative points total for this player (null = not a P531 round).
  final double?       p531CumulativePoints;

  /// Oakmont SWAT: gross only — no net pill, and `Index 3.2` where the
  /// course handicap goes (the index is what sets the teams).
  final bool          grossOnly;

  const _PlayerRow({
    required this.member,
    required this.gross,
    required this.isHot,
    required this.par,
    this.comboTee,
    this.isAnchor = false,
    this.isBank = false,
    this.ballGame,
    this.onTap,
    this.strokesOnThisHole = 0,
    this.teamLabel,
    this.nameColor,
    this.allowJunk = false,
    this.junkTypes = const [],
    this.onJunkTap,
    this.junkSheetOpen = false,
    this.spotsActive = false,
    this.spotsTypes = const [],
    this.onSpotsTap,
    this.spotsSheetOpen = false,
    this.pokerButton,
    this.tilt,
    this.tiltPoints,
    this.dimmed = false,
    this.deemphasized = false,
    this.withdrawn = false,
    this.pickedUp = false,
    this.skipped = false,
    this.grossOnly = false,
    this.flushTop = false,
    this.p531HolePoints,
    this.p531CumulativePoints,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // Team-coloured row (matches Wolf): a faint team tint + a 4px coloured
    // left edge whenever this player has a team colour (Sixes / Nassau / cup /
    // match play), so partners are obvious at a glance. The team tint stays on
    // even for the active row — the highlighted score box marks the input.
    // `handoff-score-entry-template`: a 50pt row, a 4pt bar in the side's colour
    // down the left edge (no bar for a golfer on no side), and a mint wash
    // while this golfer's score is being entered. Nothing frames the active
    // row any more — the wash and the ring on the box are the whole of it.
    final teamTint = nameColor;
    final body = Container(
      constraints: const BoxConstraints(minHeight: 50),
      decoration: BoxDecoration(
        color: isHot ? const Color(0x1F3BD89A) : null,
        border: Border(
          top: flushTop
              ? BorderSide.none
              : const BorderSide(color: Color(0xFFEEF3EE)),
          left: teamTint != null
              ? BorderSide(color: teamTint, width: 4)
              : BorderSide.none,
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: Row(children: [
        // Team badge.  Uses [nameColor] (set from the active cup
        // colour map) when available so cup teams display in their
        // configured colour; falls back to the historic red/blue when
        // the row has no cup colour (casual games, etc.).
        if (teamLabel != null) ...[
          Builder(builder: (_) {
            final badgeFg = nameColor ??
                (teamLabel == 'T1' ? GameColors.team1 : GameColors.team2);
            // Pale version of the same colour for the chip background.
            final badgeBg = badgeFg.withValues(alpha: 0.15);
            return Container(
              width: 28,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              decoration: BoxDecoration(
                color: badgeBg,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                teamLabel!,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: badgeFg,
                ),
              ),
            );
          }),
          const SizedBox(width: 6),
        ],

        // Name + hcap chip
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [
                Flexible(
                  child: Text(
                    member.player.name,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      // Bolder name on the active row so whose-score-is-up reads
                      // instantly; team colour is kept for identity.
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: Halved.deepPine,
                    ),
                  ),
                ),
                // `CH 12` — the course handicap, muted, right after the name.
                const SizedBox(width: 6),
                Text(grossOnly
                        ? 'Index ${member.player.handicapIndex}'
                        : 'CH ${member.courseHandicap}',
                    style: Halved.body(
                            color: Halved.muted, weight: FontWeight.w600)
                        .copyWith(fontSize: 11.5)),
                if (skipped && gross == null) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 5, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFDF0E4),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text('SKIPPED',
                        style: TextStyle(
                            fontSize: 10,
                            height: 1,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.4,
                            color: Color(0xFF8A4A1C))),
                  ),
                ],
                // The `gets N` chip was here. **Removed 22 Sep 2026.**
                //
                // It carried the ROUND's allocation while the dots above the
                // score box carry THIS hole's, and the two are read together:
                // a golfer who sees `gets 16` and one dot has been handed the
                // arithmetic for subtracting a stroke he has already been
                // given. The dots are the fact he can act on.
                //
                // Lost with it, deliberately: the 2v1 Triple Cup solo's second
                // badge (`gets 6 / gets 4`, one per simultaneous match). That
                // is a round total for an edge case, and the dots still show
                // the hole.
                // Which tee he plays on this hole, on a COMBO set only.
                //
                // **A neutral outline, not a filled status chip.** Tee names
                // ARE colours, so a coloured chip reading "White" asks the eye
                // to reconcile two at once, and a white chip on a white row is
                // invisible. The filled treatment beside it is the app's voice
                // for something happening TO you — strokes, bets, doubles —
                // and a tee box is a fact about the hole.
                //
                // Name only: no colour swatch and no yardage, which is on the
                // card already. It takes the slot `gets N` is vacating, so
                // nothing new competes for width on the row, and the other
                // golfers' rows are untouched.
                ComboTeeChip(tee: comboTee),
                // **Gold, because it is a ROLE and not a result** — the same
                // reading the shared scorecard gives Banker's cell. The
                // anchor is whose score the hole is built from, which is a
                // different fact from whether it was any good, so it must not
                // borrow the win green.
                if (isAnchor || isBank) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: Halved.roleFill,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Halved.roleLine),
                    ),
                    child: Text(
                      isBank ? 'BANK' : 'HOT SEAT',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: Halved.role,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ),
                ],
                if (ballGame != null) ...[
                  const SizedBox(width: 6),
                  BallBadge(gameName: ballGame!),
                ],
                if (tilt != null && tilt!.on >= 2) ...[
                  const SizedBox(width: 6),
                  TiltChip(multiplier: tilt!.on),
                ],
                if (withdrawn) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'WD',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                ],
              ]),
              // Skins junk controls below name
              if (allowJunk) ...[
                const SizedBox(height: 2),
                SpotsButton(
                  types:   junkTypes,
                  onTap:   onJunkTap ?? () {},
                  focused: junkSheetOpen,
                  noun:    'Junk',
                ),
              ],
              // Spots: inline ⊖ N spots ⊕ (always shows the minus — negatives
              // allowed). Mutually exclusive with junk, so they never stack.
              if (spotsActive) ...[
                const SizedBox(height: 2),
                SpotsButton(
                  types:   spotsTypes,
                  onTap:   onSpotsTap ?? () {},
                  focused: spotsSheetOpen,
                ),
              ],
              // Poker Golf: the same slot, the same gesture — a `+ Add` that
              // opens the tick sheet. On the golfer's own line because a
              // panel below the list was not found by anybody.
              if (pokerButton != null) ...[
                const SizedBox(height: 2),
                pokerButton!,
              ],
            ],
          ),
        ),

        // Optional Points 5-3-1 pills
        if (p531CumulativePoints != null)
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                if (p531HolePoints != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '+${_fmtPoints(p531HolePoints!)}',
                      style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.bold),
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                  ),
                  child: Text(
                    '${_fmtPoints(p531CumulativePoints!)} pts',
                    style: theme.textTheme.labelSmall
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ]),
            ],
          ),
        const SizedBox(width: 8),

        // The net pill: `net 4`, the figure in the display face. A dash until
        // there is a score to be net of. **Hidden in SWAT**, which is gross.
        if (!grossOnly) Container(
          width: 52,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Halved.surface,
            borderRadius: BorderRadius.circular(8),
          ),
          child: tiltPoints != null
              ? TiltPointsPill(
                  text: tiltPoints!, multiplier: tilt?.here)
              : Text.rich(TextSpan(
            style: Halved.body(color: Halved.muted, weight: FontWeight.w600)
                .copyWith(fontSize: 12),
            children: [
              const TextSpan(text: 'net '),
              TextSpan(
                text: gross == null ? '–' : '${gross! - strokesOnThisHole}',
                style: Halved.sectionHead().copyWith(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Halved.deepPine),
              ),
            ],
          )),
        ),
        if (!grossOnly) const SizedBox(width: 10),

        // Withdrawn players have no score box on holes they're out for —
        // just a muted "Out" marker.  Earlier holes still render normally
        // (they keep the gross they posted before withdrawing).
        if (withdrawn)
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            child: Text('Out',
                style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontStyle: FontStyle.italic)),
          )
        else if (pickedUp)
          GestureDetector(
            onTap: onTap,
            child: Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              child: Text('–',
                  style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant)),
            ),
          )
        else
        // The score box, drawn as the score it holds and coded to NET par.
        GestureDetector(
          onTap: onTap,
          child: ScoreBox(
            score:        gross,
            par:          par,
            strokes:      strokesOnThisHole,
            // A golfer who has Net Style Entry off keeps his dots and gets
            // shapes coded against bare par.
            shapeStrokes: context.watch<SettingsProvider>().netStyleEntry
                ? strokesOnThisHole
                : 0,
            active:       isHot,
            skipped:      skipped && gross == null,
          ),
        ),
      ]),
    );
    // Dim + disable interaction for the alt-shot partner whose turn it isn't.
    if (dimmed) {
      return Opacity(
        opacity: 0.40,
        child: IgnorePointer(ignoring: true, child: body),
      );
    }
    // Lightly de-emphasise the non-active rows — the active player already
    // stands out via its team-coloured bounding box, so this only needs to be
    // subtle. (Too dim made an interactive spots/junk count on another row hard
    // to read while entering it.)
    // Picked up: dimmed, but NOT ignored — tapping the row is how the mark
    // comes off.
    if (pickedUp) return Opacity(opacity: 0.5, child: body);
    // The template does not dim the other rows: the wash and the ring on the
    // box say whose score is up.
    return body;
  }
}




// ===========================================================================
// Game status section — summary cards for each active game
// ===========================================================================

/// Every match in the bracket, both rounds.
///
/// The CARD above is phase-scoped, because a match nine holes away is one
/// nobody can affect. The SCORECARD is not: the round is eighteen holes and
/// all four golfers played them.
List<Map<String, dynamic>> _bracketAllMatches(Map<String, dynamic> data) =>
    (data['matches'] as List? ?? const []).cast<Map<String, dynamic>>();

/// The four golfers' scores over the WHOLE round, merged from every match's
/// own card.
///
/// **All eighteen holes, not the phase's nine.** The matches are phase-scoped
/// — the semis on the front, the final and the 3rd-place match on the back —
/// but the SCORECARD is the round's: all four golfers play all eighteen, the
/// two semi losers in the 3rd-place match. Scoping it to the live phase
/// started the card over at the 10th and threw the front nine away, which is
/// the half a golfer wants to scroll back to. Reported 22 Sep 2026.
///
/// Both matches of a phase share their holes, so a hole's four cells arrive
/// from two matches and merge into one row; `par`, `stroke_index` and the
/// per-player `strokes` come from whichever supplied it, and they agree
/// because they come off the same tee.
///
/// `winner_id` is dropped: it is the winner of ONE of the two matches on that
/// hole, and a green cell on a four-row card would claim he beat the other
/// three.
List<Map<String, dynamic>> _bracketCardHoles(Map<String, dynamic> data) {
  final byHole = <int, Map<String, dynamic>>{};
  for (final m in _bracketAllMatches(data)) {
    final card = m['scorecard'] as Map<String, dynamic>?;
    for (final h in (card?['holes'] as List? ?? const [])) {
      final row = Map<String, dynamic>.from(h as Map);
      final hole = (row['hole'] as num?)?.toInt();
      if (hole == null) continue;
      final into = byHole.putIfAbsent(hole, () => {
            'hole'        : hole,
            'par'         : row['par'],
            'stroke_index': row['stroke_index'],
            'winner_id'   : null,
            'scores'      : <Map<String, dynamic>>[],
          });
      for (final c in (row['scores'] as List? ?? const [])) {
        final cell = Map<String, dynamic>.from(c as Map);
        // A TBD side has no golfer to put on a row, so it contributes no cell.
        if (cell['player_id'] == null) continue;
        // In the three-player layout the top seed plays BOTH semis, so his
        // cell for a front-nine hole arrives twice. One cell per golfer per
        // hole.
        final already = (into['scores'] as List).any(
            (e) => (e as Map)['player_id'] == cell['player_id']);
        if (already) continue;
        (into['scores'] as List).add(cell);
      }
    }
  }
  final out = byHole.values.toList()
    ..sort((a, b) => (a['hole'] as int).compareTo(b['hole'] as int));
  return out;
}

/// Everybody in the bracket, in bracket order — the card's rows for the whole
/// round, not just this phase's two matches.
List<Map<String, dynamic>> _bracketCardPlayers(Map<String, dynamic> data) {
  final seen = <int>{};
  final out = <Map<String, dynamic>>[];
  for (final m in _bracketAllMatches(data)) {
    final card = m['scorecard'] as Map<String, dynamic>?;
    for (final p in (card?['players'] as List? ?? const [])) {
      final row = Map<String, dynamic>.from(p as Map);
      final id = row['player_id'];
      if (id is! int || !seen.add(id)) continue;
      out.add(row);
    }
  }
  return out;
}

/// Every hole the bracket plays, in play order — both nines.
List<int> _bracketHolesInPlay(Map<String, dynamic> data) {
  final out = <int>[];
  for (final m in _bracketAllMatches(data)) {
    final card = m['scorecard'] as Map<String, dynamic>?;
    for (final h in (card?['holes_in_play'] as List? ?? const [])) {
      final n = (h as num).toInt();
      if (!out.contains(n)) out.add(n);
    }
  }
  return out;
}

class _GameStatusSection extends StatelessWidget {
  final List<String>          games;
  final NassauSummary?        nassau;
  final SkinsSummary?         skins;
  final SixesSummary?         sixesSummary;
  final VegasSummary?         vegasSummary;
  final FourballSummary?      fourballSummary;
  final TripleCupSummary?     tripleCupSummary;
  final Points531Summary?     points531Summary;
  final Map<String, dynamic>?       matchPlayData;
  final ThreePersonMatchSummary?    threePersonMatchSummary;
  final int                         foursomeId;
  /// Needed for the per-game card chevrons that navigate to the
  /// leaderboard once the match is in progress.  Nullable so the section
  /// can render even before the round is loaded into RoundProvider.
  final int?                        roundId;
  final List<Membership>            players;
  final Scorecard                   scorecard;
  final int                         currentHole;
  final bool                        loadingNassau;
  final bool                        loadingSkins;
  final bool                        loadingSixes;
  final bool                        loadingTripleCup;
  final bool                        loadingPoints531;
  final bool                        loadingVegas;
  final bool                        loadingMatchPlay;
  final bool                        loadingThreePersonMatch;
  final void Function(int hole)?    onTapHole;
  // Irish Rumble
  final List<Map<String, dynamic>>  irBallsConfig;
  final String                      irHandicapMode;
  // Stroke Play (low_net_round) — handicap settings from the game config
  // (not the round-level handicap_mode, which casual stroke play overrides).
  /// Draw the app's standard scorecard for a round whose game is the
  /// TOURNAMENT's — there is no per-round primary to hang one off, so none of
  /// the branches below fire and the screen would otherwise end at the hole
  /// card.
  /// 40 Balls: the foursome whose picker this is, and a token that changes
  /// when the hole's scores might have. Null `fortyBallsFoursomeId` means the
  /// round does not play it.
  final int?                        fortyBallsFoursomeId;
  final Object?                     fortyBallsToken;
  final ValueChanged<FortyBallsPickerState?>? onFortyBallsState;

  /// The hole's nets as entered, and the count held for it.
  final Map<int, int>               fortyBallsLocalNets;
  final int?                        fortyBallsPending;
  final ValueChanged<int>?          onFortyBallsPending;

  final bool                        tournamentCard;
  final String                      strokePlayHandicapMode;
  final int                         strokePlayNetPercent;
  // Stableford — authoritative per-hole + total points (config-aware).
  final Map<String, dynamic>?       stablefordResult;
  // The PRIMARY game. Side-game sections (skins/multi-skins/stroke-play/
  // stableford) render in entry ONLY when they are the primary; as side games
  // they live on the leaderboard, not here.
  final String?                     primaryGame;
  // Ordered holes actually in play (play order, wraparound). Empty = full 1-18.
  final List<int>                   holesInPlay;

  const _GameStatusSection({
    required this.games,
    required this.nassau,
    required this.skins,
    required this.sixesSummary,
    this.vegasSummary,
    this.fourballSummary,
    this.tripleCupSummary,
    this.points531Summary,
    required this.matchPlayData,
    this.threePersonMatchSummary,
    required this.foursomeId,
    this.roundId,
    required this.players,
    required this.scorecard,
    required this.currentHole,
    required this.loadingNassau,
    required this.loadingSkins,
    this.loadingSixes      = false,
    this.loadingTripleCup  = false,
    required this.loadingPoints531,
    this.loadingVegas      = false,
    required this.loadingMatchPlay,
    this.loadingThreePersonMatch = false,
    required this.onTapHole,
    this.irBallsConfig   = const [],
    this.irHandicapMode  = 'net',
    this.fortyBallsFoursomeId,
    this.fortyBallsToken,
    this.onFortyBallsState,
    this.fortyBallsLocalNets = const {},
    this.fortyBallsPending,
    this.onFortyBallsPending,
    this.tournamentCard = false,
    this.strokePlayHandicapMode = 'net',
    this.strokePlayNetPercent   = 100,
    this.stablefordResult,
    this.primaryGame,
    this.holesInPlay = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // **Nassau draws no grid here — it is the leaderboard's.**
        //
        // The progress grid sat half-visible behind the hole tray on Nassau,
        // Nassau Nine and the Singles Match (Paul, 10 Nov 2026). It is
        // `NassauProgressCard` on the Nassau board now, where it replaced
        // that card's scorecard and strokes table — the move Stroke Play's
        // grid, Rabbit's, Survivor's rail and Sixes' card each made.

        // **Skins draws no scorecard here — it is the leaderboard's.**
        //
        // The round's card sat under the hole, behind the tray, and the
        // Skins board draws the same one with the skin-winner cells (Paul,
        // 10 Nov 2026) — the move Stroke Play's, Nassau's, Las Vegas' and
        // Fourball's made the same day. The hole in play still says what it
        // is worth, in `SkinsHoleWorth` above the rows.

        // **Multi-Group Skins draws no standings table here** (Paul, 10 Nov
        // 2026). It sat under the hole — pool, thru, skins and payout per
        // golfer plus a per-hole winner strip — which is the leaderboard's
        // board, drawn a second time behind the tray. The tray's own ledger
        // says where this card's golfers stand after each hole.

        // The match strip is gone — the app-bar standing row replaced it.
        // **Sixes' scorecard is the BOARD's** (Paul, 31 Oct 2026). It drew
        // here too — the same widget and the same payload the leaderboard
        // uses — which is two drawings of one thing, and under the tray it
        // is the one nobody can read. Rabbit's grid and Survivor's rail came
        // off their screens for the same reason; the tray says what the hole
        // did, and the board says what the round looks like.

        // **Triple Cup draws nothing here** (handoff-triple-cup-score-
        // entry, 11 Nov 2026). The scorecard, the four matches and the
        // cup are the leaderboard's `TripleCupBoard`; the tray says what
        // the hole did.


        // **Points 5-3-1 draws no scorecard here — it is the leaderboard's**
        // (Paul, 11 Nov 2026). It sat under the hole behind the keypad and
        // the tray, and the board draws the same card — gross over the points
        // it earned — right under the points, with the money last. The tray
        // says what the hole did.

        // **Las Vegas draws nothing here — it is the leaderboard's.**
        //
        // This held the round's scorecard and a band reading `Las Vegas ·
        // Flip` over a wrap of per-hole chips (`H3 45-57 +12`), both under
        // the hole tray (Paul, 10 Nov 2026). The board already draws the
        // card and the hole-by-hole grid, and the rule in force is a chip at
        // the top of it now (`Gross birdies flip`) — the move Stroke Play's
        // grid and Nassau's made the same day.

        // **Fourball draws no scorecard here — it is the leaderboard's.**
        //
        // The round's card sat under the hole, behind the tray, and the board
        // draws the same one (Paul, 10 Nov 2026) — the move Stroke Play's,
        // Nassau's and Las Vegas' made the same day. The status card that
        // used to sit beside it came off on 22 Sep.

        // **40 Balls — the picker, under the player rows.** It is the game:
        // the group chooses having seen its nets, so the card sits directly
        // under the scores it is choosing between, and the scorecard goes
        // under IT rather than between the two.
        // `fortyBallsFoursomeId` is the whole question: the screen sets it
        // only when the round is playing 40 Balls AND this group is in the
        // pool. Re-reading `active_games` here was a second answer to one
        // question, which is how the two come to disagree.
        if (fortyBallsFoursomeId != null) ...[
          FortyBallsPickerCard(
            foursomeId  : fortyBallsFoursomeId!,
            hole        : currentHole,
            names       : {
              for (final m in players) m.player.id: m.player.displayShort,
            },
            refreshToken: fortyBallsToken,
            onState     : onFortyBallsState,
            localNets   : fortyBallsLocalNets,
            pendingCount: fortyBallsPending,
            onPending   : onFortyBallsPending,
          ),
          const SizedBox(height: 12),
        ],

        // A tournament round — stroke or Stableford. The same standard card
        // the Stroke Play primary draws, because what a golfer wants under
        // the hole he is entering is his group's card, and that does not
        // change with what the field is being scored on. Stableford's POINTS
        // are the leaderboard's tab; this is the gross round.
        if (tournamentCard) ...[
          StrokePlayProgressGrid(
            players:      players,
            scorecard:    scorecard,
            currentHole:  currentHole,
            onTapHole:    onTapHole,
            handicapMode: strokePlayHandicapMode,
            netPercent:   strokePlayNetPercent,
            holesInPlay:  holesInPlay,
          ),
          const SizedBox(height: 12),
        ],

        // **Stroke Play draws no grid here — it is the leaderboard's.**
        //
        // When Stroke Play is the primary this card already carries the hole
        // tray, and the grid sat half-visible behind it (Paul, 10 Nov 2026:
        // *"I do not like the look of the stroke play progress table peaking
        // out from behind the new stroke entry design"*). The group's card
        // moved to the bottom of `StrokePlayBoard`, which is the move
        // Rabbit's grid, Survivor's rail and Sixes' card each made for the
        // same reason: a board read after the hole has room for it and a
        // screen under a keypad does not.
        //
        // It also removed a DUPLICATE. On an individual-play stroke
        // tournament `scoring_game` makes Stroke Play the primary AND the
        // field standing makes `tournamentCard` true, so both blocks drew
        // the same table one under the other.
        //
        // The `tournamentCard` block above stays, because a tournament
        // STABLEFORD round has no stroke-play tray to hide behind and its
        // own grid is points: the gross card under the hole is the only one
        // it has.

        // **The Stableford points grid left this screen**
        // (handoff-stableford-score-entry, 11 Nov 2026): empty rows from
        // hole one. The points are on the strip under the hole and in the
        // tray; the table is the setup screen's and the board's.


        // Match Play bracket status — only show when match_play or cup singles
        // is an active game for this foursome to prevent stale data bleeding
        // into other game types (e.g. Nassau / Four Ball foursomes).  Also
        // gated against:
        //   • 3-real-player foursomes (they play TPM, not a bracket — the
        //     card would show the bracket from a sibling 4-some via the
        //     round-shared matchPlayData).
        //   • cross-foursome payload (matchPlayData.foursome_id mismatch —
        //     leftover state from a previous tap-through).
        if ((games.contains('match_play') ||
             games.contains('singles_18') ||
             games.contains('singles_nassau')) &&
            players.where((m) => !m.player.isPhantom).length != 3 &&
            ((matchPlayData?['foursome_id'] == null) ||
             (matchPlayData?['foursome_id'] == foursomeId)) &&
            (matchPlayData != null || loadingMatchPlay)) ...[
          if (matchPlayData != null)
            matchPlayData!['bracket_type'] == 'cup_singles'
                ? _CupSinglesProgressGrid(
                    data:        matchPlayData!,
                    scorecard:   scorecard,
                    currentHole: currentHole,
                    onTapHole:   onTapHole,
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _MatchPlayStatusCard(
                        data:       matchPlayData!,
                        foursomeId: foursomeId,
                        roundId:    roundId,
                      ),
                      // **The card, under the bracket.** The bracket says who
                      // is playing whom and where each match stands; this says
                      // what they actually shot, with the stroke dots. Room
                      // for it came from the footer bar and the half of the
                      // bracket card that was showing matches nine holes away.
                      //
                      // Both semis play the same nine, as do the final and the
                      // 3rd-place match, so the four golfers share one set of
                      // hole columns — which is why the two matches' cards
                      // merge into one rather than stacking.
                      if (_bracketCardHoles(matchPlayData!).isNotEmpty) ...[
                        const SizedBox(height: 12),
                        HoleGridScorecard(
                          // A progress read-out under a keypad: a second table here would push
                          // the entry card off the screen. See `HoleGridScorecard.showStrokes`.
                          showStrokes: false,
                          holes:        _bracketCardHoles(matchPlayData!),
                          participants: _bracketCardPlayers(matchPlayData!),
                          legend:       null,
                          holesInPlay:  _bracketHolesInPlay(matchPlayData!),
                        ),
                      ],
                    ],
                  )
          else if (loadingMatchPlay)
            const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          const SizedBox(height: 12),
        ],

        // Three-Person Match status card
        if (games.contains('three_person_match') ||
            threePersonMatchSummary != null ||
            loadingThreePersonMatch) ...[
          if (threePersonMatchSummary != null)
            _ThreePersonMatchStatusCard(
              summary:    threePersonMatchSummary!,
              foursomeId: foursomeId,
              roundId:    roundId,
            )
          else if (loadingThreePersonMatch)
            const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          const SizedBox(height: 12),
        ],

        // Irish Rumble scorecard grid
        if (games.contains('irish_rumble') && irBallsConfig.isNotEmpty) ...[
          _IrishRumbleScorecardGrid(
            players:       players,
            scorecard:     scorecard,
            irBallsConfig: irBallsConfig,
            handicapMode:  irHandicapMode,
            currentHole:   currentHole,
            onTapHole:     onTapHole,
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Irish Rumble scorecard grid
// ---------------------------------------------------------------------------
//
// Full 18-hole grid: one row per player (net-to-par per hole) + a running
// team total row.  Cells that "count" toward the team score (i.e. the player
// is one of the best-N scorers on that hole) are filled with a tinted
// background.  N varies by hole segment per irBallsConfig.
//
// Holes 1-6:   1 counting row   (best 1)
// Holes 7-12:  2 counting rows  (best 2)
// Holes 13-17: 3 counting rows  (best 3)
// Hole 18:     4 counting rows  (all)

class _IrishRumbleScorecardGrid extends StatefulWidget {
  final List<Membership>            players;
  final Scorecard                   scorecard;
  final List<Map<String, dynamic>>  irBallsConfig;
  final String                      handicapMode;
  final int                         currentHole;
  final void Function(int)?         onTapHole;

  const _IrishRumbleScorecardGrid({
    required this.players,
    required this.scorecard,
    required this.irBallsConfig,
    required this.handicapMode,
    required this.currentHole,
    this.onTapHole,
  });

  @override
  State<_IrishRumbleScorecardGrid> createState() =>
      _IrishRumbleScorecardGridState();
}

class _IrishRumbleScorecardGridState
    extends State<_IrishRumbleScorecardGrid> {
  static const double _labelColW = 60.0;
  static const double _cellW     = 34.0;
  static const double _rowH      = 28.0;
  static const double _totalRowH = 30.0;

  // The controller, the pin and the scroll target live in PinnedHoleGrid.
  // This one also scrolled by HOLE NUMBER rather than by position in play
  // order, so a back-nine round aimed at a column that does not exist.

  /// Returns balls-to-count for a given hole number.
  int _ballsForHole(int hole) {
    for (final seg in widget.irBallsConfig) {
      final start = seg['start_hole'] as int? ?? 0;
      final end   = seg['end_hole']   as int? ?? 0;
      if (hole >= start && hole <= end) {
        return seg['balls_to_count'] as int? ?? 1;
      }
    }
    return 1;
  }

  /// Net-to-par score for a player on a hole.
  /// Uses netScore for 'net' mode, grossScore otherwise, capped at +2.
  int? _netToPar(Membership m, int hole) {
    final entry = widget.scorecard.holeData(hole)?.scoreFor(m.player.id);
    if (entry == null) return null;
    final par = entry.par;
    final raw = widget.handicapMode == 'net'
        ? entry.netScore
        : entry.grossScore;
    if (raw == null) return null;
    final capped = raw.clamp(par - 10, par + 2); // double-bogey cap
    return capped - par;
  }

  /// Returns the set of player IDs whose scores count on a given hole.
  Set<int> _countingPlayerIds(int hole) {
    final n = _ballsForHole(hole);
    final scored = <({int playerId, int ntp})>[];
    for (final m in widget.players) {
      final ntp = _netToPar(m, hole);
      if (ntp != null) scored.add((playerId: m.player.id, ntp: ntp));
    }
    scored.sort((a, b) => a.ntp.compareTo(b.ntp)); // ascending = best first
    return scored.take(n).map((e) => e.playerId).toSet();
  }

  /// Running team total through all scored holes up to and including [maxHole].
  /// Returns null if no holes have been scored.
  int? _runningTotal(int maxHole) {
    int total = 0;
    bool any  = false;
    for (int h = 1; h <= maxHole; h++) {
      final n = _ballsForHole(h);
      final scored = <int>[];
      for (final m in widget.players) {
        final ntp = _netToPar(m, h);
        if (ntp != null) scored.add(ntp);
      }
      if (scored.isEmpty) continue;
      scored.sort();
      total += scored.take(n).fold(0, (s, v) => s + v);
      any    = true;
    }
    return any ? total : null;
  }

  String _fmtNtp(int ntp) {
    if (ntp == 0) return 'E';
    return ntp > 0 ? '+$ntp' : '$ntp';
  }

  @override
  Widget build(BuildContext context) {
    final theme      = Theme.of(context);
    final players    = widget.players;
    final holeRange  = List.generate(18, (i) => i + 1);
    final accentBg   = theme.colorScheme.primaryContainer.withOpacity(0.35);
    final countBg    = theme.colorScheme.secondaryContainer.withOpacity(0.55);
    final currentBg  = theme.colorScheme.primaryContainer.withOpacity(0.35);

    Widget cell(int h, {required Widget child, Color? bg, bool isCurrent = false}) {
      return GestureDetector(
        onTap: widget.onTapHole == null ? null : () => widget.onTapHole!(h),
        behavior: HitTestBehavior.opaque,
        child: Container(
          width: _cellW, height: _rowH,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg ?? (isCurrent ? accentBg : null),
            border: isCurrent
                ? Border.all(
                    color: theme.colorScheme.primary.withOpacity(0.6),
                    width: 1.2)
                : null,
          ),
          child: child,
        ),
      );
    }

    Widget totalCell(int h, {required Widget child, Color? bg}) {
      final isCurrent = h == widget.currentHole;
      return GestureDetector(
        onTap: widget.onTapHole == null ? null : () => widget.onTapHole!(h),
        behavior: HitTestBehavior.opaque,
        child: Container(
          width: _cellW, height: _totalRowH,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg ?? (isCurrent ? accentBg : null),
          ),
          child: child,
        ),
      );
    }

    // Pre-compute which player IDs count per hole (only if hole is scored).
    final countingIds = <int, Set<int>>{
      for (final h in holeRange) h: _countingPlayerIds(h),
    };

    // Pre-compute running team total per hole (cumulative through each hole).
    final runningTotals = <int, int?>{};
    int runAcc = 0;
    bool anyScored = false;
    for (final h in holeRange) {
      final n = _ballsForHole(h);
      final scored = <int>[];
      for (final m in players) {
        final ntp = _netToPar(m, h);
        if (ntp != null) scored.add(ntp);
      }
      if (scored.isEmpty) {
        runningTotals[h] = anyScored ? null : null;
        continue;
      }
      scored.sort();
      runAcc += scored.take(n).fold(0, (s, v) => s + v);
      anyScored = true;
      runningTotals[h] = runAcc;
    }

    // Segment boundary columns (first hole of each segment after the first).
    final segBoundaries = <int>{};
    for (int i = 1; i < widget.irBallsConfig.length; i++) {
      final start = widget.irBallsConfig[i]['start_hole'] as int? ?? 0;
      if (start > 1) segBoundaries.add(start);
    }

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: theme.colorScheme.outline),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Irish Rumble',
                style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.primary)),
            const SizedBox(height: 4),
            Builder(builder: (ctx) {
              Widget lbl(String text, TextStyle? style,
                      {double h = _rowH}) =>
                  SizedBox(
                    width: _labelColW, height: h,
                    child: Align(alignment: Alignment.centerLeft,
                        child: Text(text, style: style)),
                  );
              return PinnedHoleGrid(
                labelWidth  : _labelColW,
                cellWidth   : _cellW,
                holeCount   : holeRange.length,
                currentIndex: holeRange.indexOf(widget.currentHole),
                bands: [
                  // Hole numbers row
                  HoleGridBand(
                    lbl('Hole', const TextStyle(
                        fontSize: 11, fontWeight: FontWeight.bold)),
                    [
                    for (final h in holeRange)
                      cell(h,
                          isCurrent: h == widget.currentHole,
                          child: Text('$h',
                              style: const TextStyle(
                                  fontSize: 11, fontWeight: FontWeight.bold))),
                  ]),
                  // Par row
                  HoleGridBand(
                    lbl('Par', theme.textTheme.bodySmall
                        ?.copyWith(fontStyle: FontStyle.italic)),
                    [
                    for (final h in holeRange)
                      cell(h,
                          isCurrent: h == widget.currentHole,
                          child: Text(
                            '${widget.scorecard.holeData(h)?.par ?? "–"}',
                            style: theme.textTheme.bodySmall,
                          )),
                  ]),
                  // Balls-to-count row (shows "1" / "2" / "3" / "4" per segment)
                  HoleGridBand(
                    lbl('Count', theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant)),
                    [
                    for (final h in holeRange) () {
                      final n = _ballsForHole(h);
                      final isFirst = segBoundaries.contains(h);
                      return Container(
                        width: _cellW, height: _rowH,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          border: isFirst
                              ? Border(
                                  left: BorderSide(
                                      color: theme.colorScheme.outlineVariant,
                                      width: 1.5))
                              : null,
                        ),
                        child: Text('$n',
                            style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                                fontWeight: FontWeight.bold)),
                      );
                    }(),
                  ]),
                  const HoleGridBand.rule(),
                  // Player rows
                  for (final m in players) () {
                    final name = m.player.displayShort.isNotEmpty
                        ? m.player.displayShort
                        : m.player.name;
                    return HoleGridBand(
                      lbl(name, TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.onSurface)),
                      [
                      for (final h in holeRange) () {
                        final ntp      = _netToPar(m, h);
                        final counts   = countingIds[h]!.contains(m.player.id);
                        final isCurrent = h == widget.currentHole;
                        Color? bg;
                        if (ntp != null && counts) {
                          bg = countBg;
                        } else if (isCurrent) {
                          bg = currentBg;
                        }
                        Color textColor;
                        if (ntp == null) {
                          textColor = theme.colorScheme.onSurfaceVariant.withOpacity(0.4);
                        } else if (!counts) {
                          textColor = theme.colorScheme.onSurfaceVariant;
                        } else if (ntp < 0) {
                          textColor = underParColor; // golf: under par red
                        } else {
                          textColor = theme.colorScheme.onSurface;
                        }
                        return cell(h,
                            bg: bg,
                            isCurrent: isCurrent && ntp == null,
                            child: Text(
                              ntp != null ? _fmtNtp(ntp) : '·',
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: counts
                                      ? FontWeight.bold
                                      : FontWeight.normal,
                                  color: textColor),
                            ));
                      }(),
                    ]);
                  }(),
                  const HoleGridBand.rule(),
                  // Running team total row
                  HoleGridBand(
                    lbl('Total', TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.primary), h: _totalRowH),
                    [
                    for (final h in holeRange) () {
                      final tot = runningTotals[h];
                      final isCurrent = h == widget.currentHole;
                      Color textColor;
                      if (tot == null) {
                        textColor = theme.colorScheme.onSurfaceVariant.withOpacity(0.4);
                      } else if (tot < 0) {
                        textColor = underParColor; // golf: under par red
                      } else {
                        textColor = theme.colorScheme.onSurface;
                      }
                      return totalCell(h,
                          bg: isCurrent
                              ? theme.colorScheme.primaryContainer.withOpacity(0.4)
                              : null,
                          child: Text(
                            tot != null ? _fmtNtp(tot) : '·',
                            style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: textColor),
                          ));
                    }(),
                  ]),
                ],
              );
            }),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Fourball per-hole progress grid — modelled on _NassauProgressGrid.  Shows
// hole #, par, the four players (grouped + tinted by team), and a "Won by"
// row.  Unlike Nassau, the score that WON each hole — the winning team's
// best ball — is highlighted in that player's cell.
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// `_FourballProgressGrid` and its state were here — hole, par, the four
// players grouped and tinted by team, and a `Won by` row underneath.
// **Removed 22 Sep 2026**, replaced by the app's standard scorecard.
//
// The shared card tints the WINNING side's two scores on every hole from
// the server's `winner_team`, which is the `Won by` row's fact stated where
// the scores are rather than one line below them. What else it brings is
// what every other game's card has: the Index row, the same shading, and
// the stroke dots.

// `_StrokePlayProgressGrid` and `_GridPlayerRow` were here.
// **Moved to `widgets/stroke_play_progress_grid.dart` 25 Sep 2026**, because
// Pink Ball needs the same card and a stroke-play tournament's gross card must
// not exist twice — two copies reading one scorecard eventually disagree about
// a stroke. Nassau's grid above draws `GridPlayerRow` from there too.


// ---------------------------------------------------------------------------
// `_SkinsStandingsCard` was here — a `Skins standings` header with the pool,
// an 18-hole strip of winners and pots, and a row per golfer with his skins
// and payout. **Removed 22 Sep 2026.**
//
// The per-golfer rows are the leaderboard's, which already lists them, and
// the reader's own now rides in the standing row at the top of the screen.
// What replaced it here is the scorecard, which is the thing score entry had
// no other way to show: which holes were won, by whom, on what score, with
// the stroke dots that say where the next skin is cheapest.
//
// The hole strip's one actionable number — what THIS hole is worth after a
// carry — was already drawn beside the hole itself and stays there.
// ---------------------------------------------------------------------------

// ===========================================================================
// Nassau-specific status widgets (reused from nassau_screen.dart)
// ===========================================================================

// `_TeamBanner` lived here — `Paul Lipkin  vs  Jim Diederich` across the
// top, each side in its team's colour. **Removed 22 Sep 2026**, for the
// same reason the Sixes match strip went: the player rows below are
// already colour-coded by side, so the banner was the colours again in
// words, and the standing row in the app bar now names the match state it
// was standing in for.
//
// `nassau_screen.dart` keeps its own copy — that screen is cup-only and has
// no standing row yet.

/// Compact running-points band shown between the score-entry box and the
/// points table: each player's running total with the current hole's points
/// as a (+N) delta. Appears once a hole has been saved.
class _StablefordStrip extends StatelessWidget {
  final Map<String, dynamic> result;
  final int currentHole;
  const _StablefordStrip({required this.result, required this.currentHole});

  @override
  Widget build(BuildContext context) {
    final theme   = Theme.of(context);
    final results = (result['results'] as List? ?? []);
    final key     = '$currentHole';
    final chips    = <Widget>[];
    for (final e in results) {
      final r       = e as Map<String, dynamic>;
      if ((r['holes_played'] as int? ?? 0) == 0) continue; // not started
      final total   = r['total_points'] ?? 0;               // running total
      final holes   = r['holes'] as Map<String, dynamic>?;
      final holePts = holes?[key];                           // this hole's pts
      final name    = (r['player_name']?.toString() ?? '').split(' ').first;
      final delta   = holePts == null
          ? ''
          : ' (${(holePts as num) >= 0 ? '+' : ''}$holePts)';
      chips.add(Padding(
        padding: const EdgeInsets.only(right: 14),
        child: Text.rich(TextSpan(children: [
          TextSpan(text: '$name ',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          TextSpan(text: '$total',
              style: theme.textTheme.bodySmall
                  ?.copyWith(fontWeight: FontWeight.bold)),
          TextSpan(text: delta, style: theme.textTheme.bodySmall),
        ])),
      ));
    }
    if (chips.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      color: theme.colorScheme.surfaceVariant.withValues(alpha: 0.4),
      child: Row(children: [
        Text('Stableford:',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(width: 10),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: chips),
          ),
        ),
      ]),
    );
  }
}

class _PressesStrip extends StatelessWidget {
  final List<NassauPressResult> presses;
  final List<NassauPressResult> bottomPresses;
  final int currentHole;
  final bool singleMatch;
  const _PressesStrip({
    required this.presses,
    this.bottomPresses = const [],
    required this.currentHole,
    this.singleMatch = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme       = Theme.of(context);
    // Nassau Nine is a single match riding the 'front' bet, so its presses are
    // always tagged 'front' regardless of which physical nine is being played.
    final currentNine = singleMatch ? 'front' : (currentHole <= 9 ? 'front' : 'back');

    // Combine top + bottom, tag each with isBottom flag.
    final allTagged = [
      for (final p in presses)       (press: p, isBottom: false),
      for (final p in bottomPresses) (press: p, isBottom: true),
    ];
    final visible = allTagged
        .where((t) => t.press.nine == currentNine)
        .toList();
    if (visible.isEmpty) return const SizedBox.shrink();

    return Container(
      height: 32,
      color: theme.colorScheme.surface,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        itemCount: visible.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (_, i) {
          final p        = visible[i].press;
          final isBottom = visible[i].isBottom;
          // Sequential press number within this nine (and top/bottom group),
          // labelled by nine — e.g. "F9 Press 1"; Claremont bottom presses get
          // a "Bot" tag: "F9 Bot Press 1".
          int pressNo = 1;
          for (int k = 0; k < i; k++) {
            if (visible[k].isBottom == isBottom) pressNo++;
          }
          final ninePrefix = singleMatch ? 'Match' : (currentNine == 'front' ? 'F9' : 'B9');
          final label      = '$ninePrefix ${isBottom ? 'Bot ' : ''}Press $pressNo';
          final result   = p.result;
          final m        = p.margin ?? 0;
          final mAbs     = m.abs();
          Color  chipColor;
          String scoreText;

          if (result == 'team1') {
            chipColor = GameColors.team1Bg;
            scoreText = isBottom
                ? '+$mAbs pts'
                : (p.holesRemaining > 0 ? '$mAbs&${p.holesRemaining}' : '${mAbs}UP');
          } else if (result == 'team2') {
            chipColor = GameColors.team2Bg;
            scoreText = isBottom
                ? '+$mAbs pts'
                : (p.holesRemaining > 0 ? '$mAbs&${p.holesRemaining}' : '${mAbs}UP');
          } else if (result == 'halved') {
            chipColor = Colors.grey.shade200;
            scoreText = 'AS';
          } else {
            // Active / in-progress — show range only.
            chipColor = theme.colorScheme.secondaryContainer;
            scoreText = '';
          }

          final chipText = scoreText.isEmpty ? label : '$label $scoreText';
          return Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: chipColor,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: theme.colorScheme.outline.withOpacity(0.3)),
              ),
              child: Text(chipText, style: theme.textTheme.labelSmall),
            ),
          );
        },
      ),
    );
  }
}

class _MatchStatusBar extends StatelessWidget {
  final NassauSummary summary;
  final VoidCallback? onPress;
  final bool          submitting;

  const _MatchStatusBar({
    required this.summary,
    this.onPress,
    required this.submitting,
  });

  @override
  Widget build(BuildContext context) {
    final theme       = Theme.of(context);
    final isClaremont = summary.isClaremont;
    final hasBottom   = isClaremont &&
        summary.bottomFront9  != null &&
        summary.bottomBack9   != null &&
        summary.bottomOverall != null;

    // Label style for the "Top" / "Bot" row prefixes.
    final rowLabelStyle = theme.textTheme.labelSmall?.copyWith(
      fontWeight: FontWeight.bold,
      color: theme.colorScheme.onSurfaceVariant,
    );

    Widget betRow(String? rowLabel, List<Widget> chips) => Row(children: [
      if (rowLabel != null)
        SizedBox(
          width: 32,
          child: Text(rowLabel, style: rowLabelStyle),
        ),
      Expanded(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: chips,
        ),
      ),
    ]);

    // Nothing left to draw: no Claremont second series, and no press to call.
    // The bar used to always have the bet chips in it, so it always had a
    // reason to exist; now it has to earn one.
    if (!hasBottom && onPress == null) return const SizedBox.shrink();

    return Container(
      color: theme.colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        // **The top bet row came off (22 Sep 2026).** `F9 1 UP · B9 — · ALL
        // 1 UP` was the same three bets the standing row in the app bar now
        // reports, one of them twice over — and it was the tallest thing
        // between the hole header and the scores.
        //
        // Claremont's BOTTOM row stays. It is a second bet series the standing
        // row does not carry, so removing it would lose the only statement of
        // it on the screen rather than a duplicate one.
        if (hasBottom) ...[
          betRow(
            'Bot',
            summary.singleMatch
                ? [_bottomChip(context, 'Match', summary.bottomFront9!)]
                : [
                    _bottomChip(context, 'F9',  summary.bottomFront9!),
                    _bottomChip(context, 'B9',  summary.bottomBack9!),
                    _bottomChip(context, 'ALL', summary.bottomOverall!),
                  ],
          ),
        ],
        if (onPress != null) ...[
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonalIcon(
              onPressed: submitting ? null : onPress,
              icon: const Icon(Icons.add_circle_outline, size: 18),
              label: const Text('Call Press'),
            ),
          ),
        ],
      ]),
    );
  }

  // `_betChip` was here — the F9 / B9 / ALL chip. It went with the top bet
  // row; `_bottomChip` below is Claremont's and is still drawn.

  /// Compact chip for Claremont bottom bets (points margin, +N / AS / —).
  Widget _bottomChip(
    BuildContext context,
    String label,
    NassauBottomBetResult bet,
  ) {
    final theme  = Theme.of(context);
    final result = bet.result;
    final t1Color = GameColors.team1;
    final t2Color = GameColors.team2;
    Color  bg;
    String subtitle;
    Color? subtitleColor;

    if (result != null) {
      if (result == 'halved') {
        bg       = Colors.grey.shade200;
        subtitle = 'AS';
      } else {
        final winsT1 = result == 'team1';
        bg            = winsT1 ? GameColors.team1Bg : GameColors.team2Bg;
        subtitleColor = winsT1 ? t1Color : t2Color;
        subtitle      = 'wins';
      }
    } else if (bet.holesPlayed == 0) {
      bg       = theme.colorScheme.surfaceContainer;
      subtitle = '—';
    } else if (bet.margin == 0) {
      bg       = theme.colorScheme.surfaceContainer;
      subtitle = 'AS';
    } else {
      final t1Leads = bet.margin > 0;
      bg            = t1Leads ? GameColors.team1Bg : GameColors.team2Bg;
      subtitleColor = t1Leads ? t1Color : t2Color;
      subtitle      = t1Leads ? '+${bet.margin}' : '${bet.margin}';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(label,
            style: theme.textTheme.labelSmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 2),
        Text(subtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: subtitleColor,
            )),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Match Play running-total bottom bar
// ---------------------------------------------------------------------------
//
// Shows one compact chip per match (Semi 1, Semi 2, Final, 3rd Place) in
// a strip identical in feel to the Nassau F9/B9/ALL chip row.
//
// Data shape mirrors match_play_screen.dart / _MatchPlayStatusCard:
//   data['matches'] → List of match maps with keys:
//     round, player1, player2, label, status, result,
//     winner_name, finished_hole, tie_break, holes, players_tbd

// `_MatchPlayStatusBar` was here — a footer strip repeating the bracket's
// match scores. **Removed 22 Sep 2026.** The bracket card one screen up
// carries them WITH the pairings attached, which the bar could not, and
// the room it gave back is where the scorecard went.
//
// `_CupSinglesStatusBar` stays: a different game, a different card, and no
// such repetition.

// ---------------------------------------------------------------------------
// Sixes match grid (ported from sixes_screen.dart _MatchGrid / _SegmentCard)
// ---------------------------------------------------------------------------

String _sixesInitials(String name) {
  final parts = name.trim().split(RegExp(r'\s+'));
  return parts.take(2).map((p) => p.isEmpty ? '' : p[0].toUpperCase()).join();
}

// `_SixesMatchGrid` and `_SixesSegmentCard` lived here — the strip of
// per-segment match cards under the player rows. **Removed 22 Sep 2026**
// when the standing moved into the app bar: that row answers the same
// question in one line, and the pairings this also carried are already on
// the player rows as the blue/orange team bars. Two statements of one
// fact, and the taller one was costing the hole its screen.
//
// The leaderboard's Sixes tab still shows all three segments, which is
// where somebody who wants every match at once should be looking.

// ---------------------------------------------------------------------------
// Match Play status card (compact bracket snapshot for score entry screen)
// ---------------------------------------------------------------------------

class _MatchPlayStatusCard extends StatelessWidget {
  final Map<String, dynamic> data;
  final int                  foursomeId;
  final int?                 roundId;

  const _MatchPlayStatusCard({
    required this.data,
    required this.foursomeId,
    this.roundId,
  });

  // `_matchesForRound` went with the round-by-round layout — the card
  // shows one phase now, and `bracketLiveMatches` picks it.

/// Human-readable one-liner for a single match (mirrors match_play_screen.dart).
  /// Uses short names so the status column fits inside the compact bottom
  /// cards on the score-entry screen ("Paul L wins 3&2" vs "Paul Lipkin
  /// wins 3&2" — the latter truncates).
  String _matchSummary(Map<String, dynamic> match) {
    // The engine owns this sentence — "Gunst 4&2", "All square thru 11",
    // "1 UP thru 11" — because the rules behind it (a halved semi playing on,
    // a back-9 match scored against an opponent not yet named) live there. It
    // also uses SURNAMES, so a full name never has to be truncated mid-word.
    final line = (match['line'] as String?)?.trim();
    if (line != null && line.isNotEmpty) return line;

    final status           = match['status']           as String;
    final result           = match['result']           as String?;
    final holes            = (match['holes']           as List? ?? []);
    final p1Short          = (match['player1_short'] ?? match['player1']) as String;
    final p2Short          = (match['player2_short'] ?? match['player2']) as String;
    final winnerShort      = (match['winner_short'] ?? match['winner_name']) as String?;
    final finishedOn       = match['finished_hole']    as int?;
    final tieBreak         = match['tie_break']        as String?;
    final round            = match['round']            as int;
    final playersTbd       = match['players_tbd']       as bool? ?? false;
    final playersTentative = match['players_tentative'] as bool? ?? false;

    // Back-9 match: no semi winner confirmed yet (e.g. both tied after F9).
    if (playersTbd) return 'Awaiting semi results';
    // Back-9 match: one semi confirmed, the other still level and playing on.
    if (playersTentative && status != 'complete') return 'Tracking live — SD';

    if (status == 'pending' && holes.isEmpty) return 'Waiting for scores';

    if (status == 'complete') {
      if (result == 'halved') return 'Halved';
      if (winnerShort == null) return 'Complete';
      if (tieBreak == 'played_on') return '$winnerShort (played on)';
      if (tieBreak == 'last_hole_won') return '$winnerShort wins (last hole)';
      if (finishedOn != null) {
        final scheduledEnd = round == 1 ? 9 : 18;
        final remaining    = scheduledEnd - finishedOn;
        final h = holes.cast<Map<String, dynamic>>().firstWhere(
              (h) => h['hole'] == finishedOn,
              orElse: () => <String, dynamic>{});
        final margin = ((h['margin'] as int?) ?? 0).abs();
        if (remaining > 0) return '$winnerShort ${margin}&$remaining';
        if (margin > 0)    return '$winnerShort wins $margin Up';
      }
      return '$winnerShort wins';
    }

    // in_progress
    if (holes.isEmpty) return 'In progress';
    final last        = holes.last as Map<String, dynamic>;
    final lastHoleNum = last['hole']   as int? ?? 0;
    final margin      = last['margin'] as int? ?? 0;
    // SD in progress for a round-1 semi
    if (round == 1 && lastHoleNum > 9) {
      if (margin == 0) return 'All Square — SD thru $lastHoleNum';
      final leader = margin > 0 ? p1Short : p2Short;
      return '$leader leads — SD thru $lastHoleNum';
    }
    if (margin == 0) return 'All Square thru $lastHoleNum';
    final leader = margin > 0 ? p1Short : p2Short;
    return '$leader ${margin.abs()} Up thru $lastHoleNum';
  }

  @override
  Widget build(BuildContext context) {
    final theme  = Theme.of(context);
    final status = data['status'] as String? ?? 'pending';
    final winner = data['winner'] as String?;
    // The phase being played. The back nine's matches take over once every
    // semi has finished — not when the FIRST one does, because the other is
    // still the live match for two of the four golfers.
    //
    // One definition, shared with the scorecard under this card and with the
    // standing row above it, so the three are never about different nines.
    final live   = bracketLiveMatches(data);
    final showR2 = live.isNotEmpty && live.first['round'] == 2;

    // Pending → bracket setup; in-progress or complete → leaderboard so
    // the user lands on the rich bracket view (MatchPlayDetailView).
    // Same routing convention as the Three-Person Match card below for
    // consistency.
    final isPending = status == 'pending';
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          if (isPending) {
            Navigator.of(context).pushNamed(
              '/match-play-setup',
              arguments: foursomeId,
            );
          } else if (roundId != null) {
            Navigator.of(context).pushNamed(
              '/leaderboard',
              arguments: {
                'roundId':       roundId,
                'initialTabKey': 'match_play',
              },
            );
          }
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // **One phase at a time.** The semis and the final are nine
              // holes apart, so a card carrying both spends half its height on
              // matches nobody can affect — either four names with no scores
              // yet, or two results already settled. The semis show until they
              // are all done and the back nine's matches replace them.
              //
              // **The game is not restated here.** The app bar says it, and a
              // `Mini Singles Bracket` title on a card sitting under the score
              // entry for that bracket was a line spent on something the
              // reader cannot be in any doubt about. The status chip and the
              // chevron stay: one is news, the other is the way through to the
              // full bracket.
              Row(children: [
                Text(showR2 ? 'Final & 3rd (B9)' : 'Semis (F9)',
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                const Spacer(),
                _StatusChip(status: status, winner: winner, theme: theme),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant),
              ]),
              const SizedBox(height: 4),
              for (final m in live)
                _MatchRow(match: m, summary: _matchSummary(m), theme: theme),
            ],
          ),
        ),
      ),
    );
  }
}

class _MatchRow extends StatelessWidget {
  final Map<String, dynamic> match;
  final String               summary;
  final ThemeData            theme;

  const _MatchRow({
    required this.match,
    required this.summary,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    // The engine's SURNAME pairing — "Detomasi vs Gunst". short_name defaults
    // to initials, so this row read "AB vs AD", which identifies nobody; a
    // surname fits the same width, disambiguates better, and reads the way
    // golfers actually say a match. Falls back to short names, then full
    // names, for a payload from before the engine sent `pairing`.
    final pairing = (match['pairing'] as String?)?.trim();
    final p1     = (match['player1_short'] ?? match['player1']) as String? ?? '?';
    final p2     = (match['player2_short'] ?? match['player2']) as String? ?? '?';
    final label  = match['label']   as String? ?? 'Match';
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(children: [
        // Match label badge
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: theme.colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(label,
              style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSecondaryContainer)),
        ),
        const SizedBox(width: 8),
        // Players
        Expanded(
          child: Text(
            (pairing != null && pairing.isNotEmpty) ? pairing : '$p1 vs $p2',
            style: theme.textTheme.bodySmall,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 8),
        // Score summary
        Text(summary,
            style: theme.textTheme.bodySmall
                ?.copyWith(fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Three-Person Match status card
// ---------------------------------------------------------------------------

class _ThreePersonMatchStatusCard extends StatelessWidget {
  final ThreePersonMatchSummary summary;
  final int                     foursomeId;
  final int?                    roundId;

  const _ThreePersonMatchStatusCard({
    required this.summary,
    required this.foursomeId,
    this.roundId,
  });

  /// Builds the hole-by-hole SD results for display during a tiebreak.
  ///
  /// The tiebreak block stores scores in three columns:
  ///   leader_net  → standings[0] if no leader yet; phase1_leader once found
  ///   tb_a_net    → standings[1] if no leader yet; phase1_tied_a once found
  ///   tb_b_net    → standings[2] if no leader yet; phase1_tied_b once found
  ///
  /// Column headers come from [summary.players] (standings order) when no
  /// leader is found, or from the tiebreak name fields once the leader is set.
  List<Widget> _buildTiebreakHoles(ThemeData theme) {
    final tb = summary.tiebreak;
    if (tb == null) return [];

    final holes       = tb['holes']       as List? ?? [];
    final leaderFound = tb['leader_found'] == true;
    final leaderName  = tb['leader_name'] as String?;
    final tiedAName   = tb['tied_a_name'] as String?;
    final tiedBName   = tb['tied_b_name'] as String?;

    // Column header names.
    // Before leader is found: use standings order from summary.players.
    // After leader is found: use tiebreak name fields.
    final col0 = leaderFound ? (leaderName ?? '?')
        : (summary.players.isNotEmpty ? summary.players[0].shortName : '?');
    final col1 = leaderFound ? (tiedAName  ?? '?')
        : (summary.players.length > 1 ? summary.players[1].shortName : '?');
    final col2 = leaderFound ? (tiedBName  ?? '?')
        : (summary.players.length > 2 ? summary.players[2].shortName : '?');

    // Helper: a score cell that bolds the winner (lowest score on that hole).
    Widget scoreCell(int? score, int? minScore) {
      final isWinner = score != null && minScore != null && score == minScore;
      return Expanded(
        child: Text(
          score?.toString() ?? '—',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            fontWeight: isWinner ? FontWeight.bold : FontWeight.normal,
            color: isWinner
                ? theme.colorScheme.primary
                : theme.colorScheme.onSurface,
          ),
        ),
      );
    }

    final labelStyle = theme.textTheme.labelSmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    final widgets = <Widget>[const SizedBox(height: 8)];

    // If no holes played yet, show a prompt.
    if (holes.isEmpty) {
      widgets.add(
        Text(
          'Keep scoring — SD starts on hole 10.',
          style: theme.textTheme.bodySmall?.copyWith(
              color: Colors.red.shade700, fontStyle: FontStyle.italic),
        ),
      );
      return widgets;
    }

    // Column header row.
    widgets.add(Row(children: [
      SizedBox(width: 52, child: Text('SD Hole', style: labelStyle)),
      Expanded(child: Text(col0, textAlign: TextAlign.center, style: labelStyle)),
      Expanded(child: Text(col1, textAlign: TextAlign.center, style: labelStyle)),
      Expanded(child: Text(col2, textAlign: TextAlign.center, style: labelStyle)),
      const SizedBox(width: 4),
    ]));

    // One row per SD hole played.
    for (final h in holes) {
      final holeNum   = h['hole']       as int?  ?? 0;
      final col0Score = h['leader_net'] as int?;
      final col1Score = h['tb_a_net']   as int?;
      final col2Score = h['tb_b_net']   as int?;

      final allScores = [col0Score, col1Score, col2Score].whereType<int>();
      final minScore  = allScores.isNotEmpty
          ? allScores.reduce((a, b) => a < b ? a : b)
          : null;

      // Show "(tie)" if all three scores are equal.
      final allTied = col0Score != null && col0Score == col1Score && col0Score == col2Score;
      final twoWayTie = minScore != null && [col0Score, col1Score, col2Score]
          .where((s) => s == minScore).length > 1;
      final holeSuffix = allTied ? ' (all tied)' : twoWayTie ? ' (tied)' : '';

      widgets.add(Row(children: [
        SizedBox(
          width: 52,
          child: Text(
            'H$holeNum$holeSuffix',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
        scoreCell(col0Score, minScore),
        scoreCell(col1Score, minScore),
        scoreCell(col2Score, minScore),
        const SizedBox(width: 4),
      ]));
    }

    // Footer line.
    final footerText = leaderFound
        ? '$leaderName leads — $tiedAName vs $tiedBName in SD'
        : 'SD continues — keep scoring hole by hole';
    widgets.add(Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        footerText,
        style: theme.textTheme.bodySmall?.copyWith(
            color: Colors.orange.shade700, fontStyle: FontStyle.italic),
      ),
    ));

    return widgets;
  }

  /// One-line status description for the current game state.
  String get _statusLine {
    switch (summary.status) {
      case 'pending':
        return 'Waiting for scores';
      case 'in_progress':
        final scored = summary.holesScored;
        return '$scored/9 holes scored';
      case 'tiebreak':
        final tb = summary.tiebreak;
        if (tb != null && tb['leader_found'] == true) {
          final leaderName = tb['leader_name'] as String? ?? 'Player';
          final aName = tb['tied_a_name'] as String? ?? '?';
          final bName = tb['tied_b_name'] as String? ?? '?';
          return '$leaderName leads — $aName and $bName level for 2nd, '
              'points play on';
        }
        return 'All level — points play on';
      case 'phase2':
        return 'Back 9 — match play';
      case 'complete':
        return 'Final standings';
      default:
        return summary.status;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme    = Theme.of(context);
    final status   = summary.status;
    final complete = status == 'complete';

    // Routing convention matches the Match Play card directly above:
    //   pending  → TPM setup screen
    //   running  → leaderboard (Three-Person Match tab) so the user
    //              lands on the rich detail view rather than the
    //              setup-screen-redirect dance.
    final isPending = status == 'pending';
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          if (isPending) {
            Navigator.of(context).pushNamed(
              '/three-person-match-setup',
              arguments: foursomeId,
            );
          } else if (roundId != null) {
            Navigator.of(context).pushNamed(
              '/leaderboard',
              arguments: {
                'roundId':       roundId,
                'initialTabKey': 'three_person_match',
              },
            );
          }
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Header ──────────────────────────────────────────────────
              Row(children: [
                Icon(Icons.people_alt_outlined,
                    size: 16, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                Text('Three-Person Match',
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.bold)),
                const Spacer(),
                _StatusChip(
                    status: status,
                    winner: null,
                    theme:  theme),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant),
              ]),

              const SizedBox(height: 8),

              // ── Section label ────────────────────────────────────────────
              Text(
                complete
                    ? 'Final Standings'
                    : (status == 'phase2' || status == 'tiebreak')
                        ? '5-3-1 Phase 1 (holes 1–9)'
                        : '5-3-1 Points',
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 4),

              // ── Player standings ─────────────────────────────────────────
              if (summary.players.isNotEmpty)
                for (final p in summary.players) ...[
                  Row(children: [
                    _PlaceBadge(place: p.phase1Place, theme: theme),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(p.name,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(fontWeight: FontWeight.w500)),
                    ),
                    Text(
                      '${p.phase1Points.toStringAsFixed(1)} pts',
                      style: theme.textTheme.bodySmall,
                    ),
                    if (complete && p.money > 0) ...[
                      const SizedBox(width: 8),
                      Text(
                        '\$${p.money.toStringAsFixed(0)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color:      theme.colorScheme.primary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ]),
                  const SizedBox(height: 2),
                ]
              else ...[
                Text(
                  _statusLine,
                  style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant),
                ),
              ],

              // ── Progress footer (while in progress) ─────────────────────
              if (!complete && summary.players.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  _statusLine,
                  style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant),
                ),
              ],

              // ── Tiebreak SD holes ─────────────────────────────────────────
              if (status == 'tiebreak') ..._buildTiebreakHoles(theme),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlaceBadge extends StatelessWidget {
  final int       place;
  final ThemeData theme;
  const _PlaceBadge({required this.place, required this.theme});

  @override
  Widget build(BuildContext context) {
    final labels = {1: '1st', 2: '2nd', 3: '3rd'};
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: place == 1
            ? theme.colorScheme.primaryContainer
            : theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        labels[place] ?? '$place',
        style: theme.textTheme.labelSmall?.copyWith(
            fontWeight: FontWeight.bold,
            color: place == 1
                ? theme.colorScheme.onPrimaryContainer
                : theme.colorScheme.onSecondaryContainer),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Sixes extra-match team picker (ported from sixes_screen.dart)
// ---------------------------------------------------------------------------

/// Inline banner that replaces the score picker when a Sixes extras hole
/// has no teams assigned yet.  Shows a "Set teams" button to reopen the
/// modal for users who dismissed the auto-open.
class _SetTeamsPrompt extends StatelessWidget {
  final int          matchNumber;
  final VoidCallback? onTap;

  const _SetTeamsPrompt({required this.matchNumber, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      decoration: BoxDecoration(
        color: theme.colorScheme.tertiaryContainer.withOpacity(0.35),
        border: Border(
          top: BorderSide(color: theme.colorScheme.tertiary.withOpacity(0.4)),
        ),
      ),
      child: Row(children: [
        Icon(Icons.lock_outline, size: 18, color: theme.colorScheme.tertiary),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'Set teams for Match $matchNumber before entering scores.',
            style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurface,
                fontWeight: FontWeight.w500),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton.tonalIcon(
          onPressed: onTap,
          icon: const Icon(Icons.groups, size: 18),
          label: const Text('Set teams'),
        ),
      ]),
    );
  }
}

/// Modal bottom sheet for assigning two teams for a Sixes extra match.
/// Tap two players → Team A; the other two become Team B automatically.
class _ExtraTeamPickerSheet extends StatefulWidget {
  final List<Membership> members;
  const _ExtraTeamPickerSheet({required this.members});

  @override
  State<_ExtraTeamPickerSheet> createState() => _ExtraTeamPickerSheetState();
}

class _ExtraTeamPickerSheetState extends State<_ExtraTeamPickerSheet> {
  late List<Membership> _ordered = List.of(widget.members);
  /// Bumped on a slot-machine draw so the TeamSplitter4 re-seeds its internal
  /// order (it ignores a same-players reorder otherwise).
  int _teamGen = 0;

  /// Draw the extra-match teams with the slot machine.  The top row is the
  /// anchor; the three pairings are the anchor with row 2, 3, or 4.  The
  /// winner is picked up front (the reel is a pure reveal); on return the
  /// players reorder so the drawn pairing becomes Team A.  Drag still works,
  /// and re-tapping respins.
  Future<void> _randomize() async {
    if (_ordered.length < 4) return;
    final p = _ordered;
    final candidates = [
      SixesDrawPair(blue: [p[0].player.name, p[1].player.name],
                    orange: [p[2].player.name, p[3].player.name]),
      SixesDrawPair(blue: [p[0].player.name, p[2].player.name],
                    orange: [p[1].player.name, p[3].player.name]),
      SixesDrawPair(blue: [p[0].player.name, p[3].player.name],
                    orange: [p[1].player.name, p[2].player.name]),
    ];
    final winner = Random().nextInt(candidates.length);
    final courseName =
        context.read<RoundProvider>().round?.course.name ?? 'Sixes';

    final picked = await Navigator.of(context, rootNavigator: true).push<(int, bool)>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => SixesSegmentDrawScreen(
          courseName: courseName,
          eyebrow: 'Extra match',
          title: 'Who partners up?',
          lede: 'Spin to draw the teams for the extra match.',
          machineTitle: 'EXTRA MATCH DRAW',
          candidates: candidates,
          winnerIndex: winner,
          ctaLabel: 'Use these teams',
          landedFootnote: 'You can still drag to change the teams — or spin again.',
          hideCandidatesUntilDrawn: true,
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final anchor = p[0];
    final others = [p[1], p[2], p[3]];
    final partner = others.removeAt(picked.$1);
    setState(() {
      _ordered = [anchor, partner, ...others];
      _teamGen++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Handle
            Container(
              width: 40, height: 4,
              decoration: BoxDecoration(
                color: theme.colorScheme.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 14),

            Text(
              'Extra Match Teams',
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              'Drag rows to set Pine vs Clay — or let the machine spin.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),

            TeamSplitter4(
              key: ValueKey('extra-split-$_teamGen'),
              players: _ordered,
              onChanged: (ordered) => setState(() => _ordered = ordered),
            ),

            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _randomize,
              icon: const Icon(Icons.casino_outlined, size: 18),
              label: const Text('Randomly assign teams'),
              style: OutlinedButton.styleFrom(
                foregroundColor: theme.colorScheme.primary,
                side: BorderSide(color: theme.colorScheme.outlineVariant),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
            ),

            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed: () => Navigator.of(context).pop([
                  _ordered.take(2).map((m) => m.player.id).toList(),
                  _ordered.skip(2).take(2).map((m) => m.player.id).toList(),
                ]),
                child: const Text(
                  'Confirm Teams',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// `_P531SummaryGrid` and `_P531PlayerGridRows` were here — a bespoke card
// that stacked a score row and a points row per golfer, alternating down the
// grid. **Removed 22 Sep 2026**, on both screens that carried a copy.
//
// It asked the reader to hold which of two adjacent numbers meant what, and
// the two do not compare: a gross is strokes and a points total is a share
// of nine per hole. `HoleGridScorecard(showPoints: true)` draws them as two
// BLOCKS instead — every golfer's gross, then every golfer's award — over
// one set of hole columns, in the shading and with the Index row every
// other game's card uses.
// ---------------------------------------------------------------------------
// ---------------------------------------------------------------------------

class _StatusChip extends StatelessWidget {
  final String    status;
  final String?   winner;
  final ThemeData theme;

  const _StatusChip({
    required this.status,
    required this.winner,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    final Color  bg;
    final Color  fg;
    final String label;

    switch (status) {
      case 'complete':
        bg    = Colors.green.shade100;
        fg    = Colors.green.shade800;
        label = winner != null ? '$winner wins' : 'Final';
      case 'in_progress':
        bg    = theme.colorScheme.primaryContainer;
        fg    = theme.colorScheme.onPrimaryContainer;
        label = 'In progress';
      case 'tiebreak':
        bg    = Colors.red.shade100;
        fg    = Colors.red.shade700;
        label = 'Tiebreak';
      case 'phase2':
        bg    = theme.colorScheme.tertiaryContainer;
        fg    = theme.colorScheme.onTertiaryContainer;
        label = 'Back 9';
      default:
        bg    = theme.colorScheme.surfaceContainerHighest;
        fg    = theme.colorScheme.onSurfaceVariant;
        label = 'Pending';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(label,
          style: theme.textTheme.labelSmall?.copyWith(color: fg)),
    );
  }
}

// ---------------------------------------------------------------------------
// Cup Singles — shared helpers
// ---------------------------------------------------------------------------

Color _cupSinglesTeamColor(String? raw) {
  switch ((raw ?? '').toLowerCase().trim()) {
    case 'red':    return const Color(0xFFB71C1C);
    case 'blue':   return const Color(0xFF0D47A1);
    case 'green':  return const Color(0xFF1B5E20);
    case 'gold':
    case 'yellow': return const Color(0xFFF57F17);
    case 'orange': return const Color(0xFFE65100);
    case 'purple': return const Color(0xFF4A148C);
    case 'black':  return Colors.black87;
    default:       return const Color(0xFF455A64);
  }
}

String _cupSinglesWonByText(Map<String, dynamic> m) {
  final status      = m['status']           as String? ?? 'pending';
  final result      = m['result']           as String?;
  final holesPlayed = m['holes_played']     as int?    ?? 0;
  final overallUp   = m['overall_holes_up'] as int?    ?? 0;
  final finishedOn  = m['finished_on_hole'] as int?;
  final p1          = m['player1']          as String? ?? '?';
  final p2          = m['player2']          as String? ?? '?';

  if (holesPlayed == 0) return 'Not started';
  if (status == 'complete') {
    if (result == 'halved') return 'Halved';
    final winner = result == 'player1' ? p1 : p2;
    if (finishedOn != null) {
      // The SERVER's count when it sends one: only it knows the group's play
      // order, and `18 - finishedOn` is right on a round from the 1st and
      // wrong on every shotgun. The subtraction stays as the fallback for a
      // payload from before the engine sent it.
      final rem = (m['holes_to_play'] as int?) ?? (18 - finishedOn);
      final mag = overallUp.abs();
      return rem > 0 ? '$winner $mag&$rem' : '$winner wins $mag Up';
    }
    return '$winner wins';
  }
  if (overallUp == 0) return 'All Square thru $holesPlayed';
  final leader = overallUp > 0 ? p1 : p2;
  return '$leader ${overallUp.abs()} Up thru $holesPlayed';
}

Widget _cupSinglesSegBox(
  String label,
  int?   holesUp,
  bool   notStarted,
  Color  p1Color,
  Color  p2Color,
  ThemeData theme,
) {
  Color  color;
  String text = label;

  if (notStarted || holesUp == null) {
    color = theme.colorScheme.outlineVariant;
  } else if (holesUp == 0) {
    color = theme.colorScheme.onSurfaceVariant;
    text  = '$label=';
  } else {
    color = holesUp > 0 ? p1Color : p2Color;
  }

  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
    decoration: BoxDecoration(
      color: color.withOpacity(0.12),
      borderRadius: BorderRadius.circular(5),
      border: Border.all(color: color.withOpacity(0.45)),
    ),
    child: Text(text,
        style: TextStyle(
            fontSize: 11, fontWeight: FontWeight.bold, color: color)),
  );
}

// ---------------------------------------------------------------------------
// Cup Singles — compact status bar (above hole navigator)
// ---------------------------------------------------------------------------

class _CupSinglesStatusBar extends StatelessWidget {
  final Map<String, dynamic> data;
  const _CupSinglesStatusBar({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final theme   = Theme.of(context);
    final matches = (data['matches'] as List? ?? [])
        .map((m) => Map<String, dynamic>.from(m as Map))
        .toList();
    final t1Color  = _cupSinglesTeamColor(data['team1_colour'] as String?);
    final t2Color  = _cupSinglesTeamColor(data['team2_colour'] as String?);
    final muted    = theme.colorScheme.onSurfaceVariant.withOpacity(0.45);
    final neutral  = theme.colorScheme.onSurfaceVariant;

    // Builds a single "Label  value" chip from per-segment fields.
    //
    // status:     'pending' | 'in_progress' | 'complete'
    // holesUp:    margin (positive = p1 leads); null when pending
    // finishedOn: hole number where this sub-match closed (null if not complete)
    // toPlay:     holes of the segment left at close-out, counted by the SERVER
    //             along the play order. This replaced an `endHole` argument
    //             used only for `endHole - finishedOn`, which is right on a
    //             round from the 1st and wrong on every shotgun.
    //
    // Display rules:
    //   pending                          → "Pend"   (dim)
    //   in_progress, AS                  → "AS"     (neutral)
    //   in_progress, leading             → "Xup"    (leader color)
    //   complete, halved / margin==0     → "AS"     (neutral)
    //   complete, holes left             → "X&Y"    (leader color)
    //   complete, went the distance      → "Xup"    (leader color)
    Widget segChip(String label, String status, int? holesUp,
        int? finishedOn, int? toPlay) {
      String txt;
      Color  color;

      if (status == 'pending' || holesUp == null) {
        txt   = 'Pend';
        color = muted;
      } else if (holesUp == 0) {
        txt   = 'AS';
        color = neutral;
      } else {
        color = holesUp > 0 ? t1Color : t2Color;
        final remaining = toPlay ?? 0;
        if (status == 'complete' && finishedOn != null && remaining > 0) {
          txt = '${holesUp.abs()}&$remaining';
        } else {
          txt = '${holesUp.abs()}up';
        }
      }

      return RichText(
        text: TextSpan(children: [
          TextSpan(
              text: '$label ',
              style: TextStyle(
                  fontSize: 10,
                  color: neutral.withOpacity(0.6),
                  fontWeight: FontWeight.w500)),
          TextSpan(
              text: txt,
              style: TextStyle(
                  fontSize: 11,
                  color: color,
                  fontWeight: FontWeight.bold)),
        ]),
      );
    }

    // Determine which team is red (for "red first" display order).
    final t1IsRed  = (data['team1_colour'] as String? ?? '').toLowerCase() == 'red';
    final redColor  = t1IsRed ? t1Color : t2Color;
    final blueColor = t1IsRed ? t2Color : t1Color;

    final matchCols = <Widget>[];
    for (var i = 0; i < matches.length; i++) {
      final m           = matches[i];
      final p1Name = m['player1'] as String? ?? '?';
      final p2Name = m['player2'] as String? ?? '?';

      // Per-segment status from backend Nassau sub-match computation.
      final f9Status  = m['f9_status']  as String? ?? 'pending';
      final f9Up      = m['f9_holes_up']         as int?;
      final f9FinOn   = m['f9_finished_on_hole']  as int?;
      final f9ToPlay  = m['f9_holes_to_play']    as int?;

      final b9Status  = m['b9_status']  as String? ?? 'pending';
      final b9Up      = m['b9_holes_up']         as int?;
      final b9FinOn   = m['b9_finished_on_hole']  as int?;
      final b9ToPlay  = m['b9_holes_to_play']    as int?;

      final allStatus = m['status']     as String? ?? 'pending';
      final allUp     = m['overall_holes_up']    as int?;
      final allFinOn  = m['finished_on_hole']    as int?;
      final allToPlay = m['holes_to_play']       as int?;

      // Red player first, then blue — always show both names in their colors.
      final redName  = t1IsRed ? p1Name : p2Name;
      final blueName = t1IsRed ? p2Name : p1Name;

      if (i > 0) {
        matchCols.add(const SizedBox(width: 8));
        matchCols.add(VerticalDivider(
            width: 1, color: theme.colorScheme.outlineVariant));
        matchCols.add(const SizedBox(width: 8));
      }
      matchCols.add(Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Always show "RedPlayer v. BluePlayer" in team colors, centered
            RichText(
              textAlign: TextAlign.center,
              text: TextSpan(children: [
                TextSpan(
                    text: redName,
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: redColor)),
                TextSpan(
                    text: ' v. ',
                    style: TextStyle(
                        fontSize: 12,
                        color: neutral.withOpacity(0.55))),
                TextSpan(
                    text: blueName,
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: blueColor)),
              ]),
            ),
            const SizedBox(height: 5),
            // F9 · B9 · All — each uses its own sub-match status
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              segChip('F9',  f9Status,  f9Up,  f9FinOn,  f9ToPlay),
              const SizedBox(width: 10),
              segChip('B9',  b9Status,  b9Up,  b9FinOn,  b9ToPlay),
              const SizedBox(width: 10),
              segChip('All', allStatus, allUp, allFinOn, allToPlay),
            ]),
          ],
        ),
      ));
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color        : theme.colorScheme.surfaceContainerLow,
        borderRadius : BorderRadius.circular(8),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: matchCols,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Cup Singles — per-hole progress grid (mirrors _NassauProgressGrid layout)
// ---------------------------------------------------------------------------

class _CupSinglesProgressGrid extends StatefulWidget {
  final Map<String, dynamic>     data;        // cup_singles_summary
  final Scorecard                scorecard;
  final int                      currentHole;
  final void Function(int hole)? onTapHole;

  const _CupSinglesProgressGrid({
    required this.data,
    required this.scorecard,
    required this.currentHole,
    this.onTapHole,
  });

  @override
  State<_CupSinglesProgressGrid> createState() =>
      _CupSinglesProgressGridState();
}

class _CupSinglesProgressGridState extends State<_CupSinglesProgressGrid> {
  final List<ScrollController> _scrollCtrl = [];

  static const double _labelColW = 58.0;
  static const double _cellW     = 34.0;
  static const double _rowH      = 28.0;

  static Color _tc(String? raw) {
    switch ((raw ?? '').toLowerCase().trim()) {
      case 'red':    return const Color(0xFFB71C1C);
      case 'blue':   return const Color(0xFF0D47A1);
      case 'green':  return const Color(0xFF1B5E20);
      case 'gold':
      case 'yellow': return const Color(0xFFF57F17);
      case 'orange': return const Color(0xFFE65100);
      case 'purple': return const Color(0xFF4A148C);
      case 'black':  return Colors.black87;
      default:       return const Color(0xFF455A64);
    }
  }

  List<Map<String, dynamic>> get _matches =>
      (widget.data['matches'] as List? ?? [])
          .map((m) => Map<String, dynamic>.from(m as Map))
          .toList();

  @override
  void initState() {
    super.initState();
    _scrollCtrl.add(ScrollController());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.isNotEmpty) _scrollToHole(_scrollCtrl[0], widget.currentHole);
    });
  }

  @override
  void didUpdateWidget(_CupSinglesProgressGrid old) {
    super.didUpdateWidget(old);
    if (_scrollCtrl.isEmpty) _scrollCtrl.add(ScrollController());
    if (old.currentHole != widget.currentHole) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollCtrl.isNotEmpty) _scrollToHole(_scrollCtrl[0], widget.currentHole);
      });
    }
  }

  @override
  void dispose() {
    for (final sc in _scrollCtrl) sc.dispose();
    super.dispose();
  }

  void _scrollToHole(ScrollController sc, int hole) {
    if (!sc.hasClients) return;
    final target = (_labelColW + (hole - 7) * _cellW)
        .clamp(0.0, sc.position.maxScrollExtent);
    sc.animateTo(target,
        duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    final theme     = Theme.of(context);
    final matches   = _matches;
    final scorecard = widget.scorecard;
    final cur       = widget.currentHole;
    final onTap     = widget.onTapHole;
    final holeRange = List.generate(18, (i) => i + 1);

    // Team colours: cup mode carries configured colours; casual (null) uses the
    // standard blue (team 1) / orange (team 2) constants.
    final t1ColourStr = widget.data['team1_colour'] as String?;
    final t2ColourStr = widget.data['team2_colour'] as String?;
    final t1Color = t1ColourStr == null ? kTripleCupTeam1Color : _tc(t1ColourStr);
    final t2Color = t2ColourStr == null ? kTripleCupTeam2Color : _tc(t2ColourStr);

    // Orange (team 2) on top, Blue (team 1) below — blue renders second, per
    // the app convention. Casual (null colour) = team 1 blue.
    final t1IsBlue = (t1ColourStr ?? 'blue').toLowerCase() == 'blue';
    final blueColor = t1IsBlue ? t1Color : t2Color;
    final redColor  = t1IsBlue ? t2Color : t1Color;

    if (_scrollCtrl.isEmpty) _scrollCtrl.add(ScrollController());
    final sc = _scrollCtrl[0];

    // Label column cell (left side)
    Widget labelCell(String text, {Color? color, bool italic = false}) =>
        SizedBox(
          width: _labelColW, height: _rowH,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(text,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: color != null ? FontWeight.w600 : FontWeight.normal,
                    fontStyle: italic ? FontStyle.italic : FontStyle.normal,
                    color: color ?? theme.colorScheme.onSurfaceVariant)),
          ),
        );

    // Score/header cell for a given hole column
    Widget holeCell(int h, {required Widget child, Color? bg}) {
      final isCurrent = h == cur;
      return GestureDetector(
        onTap: onTap == null ? null : () => onTap(h),
        behavior: HitTestBehavior.opaque,
        child: Container(
          width: _cellW, height: _rowH,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg ?? (isCurrent
                ? theme.colorScheme.primaryContainer.withOpacity(0.35)
                : null),
            border: isCurrent
                ? Border.all(
                    color: theme.colorScheme.primary.withOpacity(0.6),
                    width: 1.2)
                : null,
          ),
          child: child,
        ),
      );
    }

    // Build all rows into one list — single scrollable keeps everything aligned
    final rows = <Widget>[];
    final totalW = _labelColW + _cellW * holeRange.length;

    // ── Hole numbers (once) ──────────────────────────────────────────────────
    rows.add(Row(children: [
      labelCell('Hole'),
      for (final h in holeRange)
        holeCell(h,
            child: Text('$h',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
    ]));

    // ── Par row (once) ───────────────────────────────────────────────────────
    rows.add(Row(children: [
      labelCell('Par', italic: true),
      for (final h in holeRange)
        holeCell(h,
            child: Text(
              '${scorecard.holeData(h)?.par ?? "-"}',
              style: theme.textTheme.bodySmall,
            )),
    ]));

    // ── Stroke-index (hole handicap) row ─────────────────────────────────────
    rows.add(Row(children: [
      labelCell('Index'),
      for (final h in holeRange)
        holeCell(h,
            child: Text(
              '${scorecard.holeData(h)?.strokeIndex ?? "-"}',
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            )),
    ]));

    rows.add(Container(
      height: 1, width: totalW,
      color: theme.colorScheme.outlineVariant,
      margin: const EdgeInsets.symmetric(vertical: 2),
    ));

    // ── Per-match rows ───────────────────────────────────────────────────────
    for (var mi = 0; mi < matches.length; mi++) {
      final m = matches[mi];

      final holeMap = <int, Map<String, dynamic>>{};
      for (final h in (m['holes'] as List? ?? [])) {
        final hm = Map<String, dynamic>.from(h as Map);
        holeMap[hm['hole_number'] as int] = hm;
      }

      // Player abbreviation + strokes issued in parens ("AB (2)").
      String withStrokes(String nameKey, String strokesKey) {
        final n  = m[nameKey] as String? ?? '?';
        final st = m[strokesKey] as int? ?? 0;
        return st > 0 ? '$n ($st)' : n;
      }
      final blueP = t1IsBlue
          ? withStrokes('player1', 'player1_strokes')
          : withStrokes('player2', 'player2_strokes');
      final redP  = t1IsBlue
          ? withStrokes('player2', 'player2_strokes')
          : withStrokes('player1', 'player1_strokes');

      Widget scoreCell(int h, String? scoreStr, Color nameColor,
          {int strokes = 0}) {
        final isCur = h == cur;
        return GestureDetector(
          onTap: onTap == null ? null : () => onTap(h),
          behavior: HitTestBehavior.opaque,
          child: Container(
            width: _cellW, height: _rowH,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isCur
                  ? theme.colorScheme.primaryContainer.withOpacity(0.35)
                  : null,
              border: isCur
                  ? Border.all(
                      color: theme.colorScheme.primary.withOpacity(0.6),
                      width: 1.2)
                  : null,
            ),
            child: Stack(children: [
              Center(
                child: Text(scoreStr ?? '·',
                    style: TextStyle(
                        fontSize: 11,
                        color: scoreStr != null
                            ? nameColor
                            : theme.colorScheme.onSurfaceVariant.withOpacity(0.3),
                        fontWeight: scoreStr != null
                            ? FontWeight.w600
                            : FontWeight.normal)),
              ),
              // Handicap-stroke dots (match-play differential) — a column down
              // the cell's right edge, clear of the centred digit.
              StrokeDotColumn(
                  strokes: strokes, color: theme.colorScheme.primary),
            ]),
          ),
        );
      }

      int strokesFor(int h, bool wantP1) {
        final hd = holeMap[h];
        if (hd == null) return 0;
        return (hd[wantP1 ? 'p1_strokes' : 'p2_strokes'] as int?) ?? 0;
      }

      // Orange player (team 2) on top
      rows.add(Row(children: [
        labelCell(redP, color: redColor),
        for (final h in holeRange)
          scoreCell(
            h,
            holeMap.containsKey(h)
                ? '${t1IsBlue ? holeMap[h]!['p2_net'] : holeMap[h]!['p1_net']}'
                : null,
            redColor,
            strokes: strokesFor(h, !t1IsBlue),
          ),
      ]));

      // Blue player (team 1) below — blue renders second, per convention
      rows.add(Row(children: [
        labelCell(blueP, color: blueColor),
        for (final h in holeRange)
          scoreCell(
            h,
            holeMap.containsKey(h)
                ? '${t1IsBlue ? holeMap[h]!['p1_net'] : holeMap[h]!['p2_net']}'
                : null,
            blueColor,
            strokes: strokesFor(h, t1IsBlue),
          ),
      ]));

      // Won by row
      rows.add(Row(children: [
        labelCell('Won by', italic: true),
        for (final h in holeRange)
          Builder(builder: (_) {
            if (!holeMap.containsKey(h)) {
              return holeCell(h,
                  child: Text('·',
                      style: TextStyle(
                          fontSize: 11,
                          color: theme.colorScheme.onSurfaceVariant
                              .withOpacity(0.3))));
            }
            final hd    = holeMap[h]!;
            final p1Net = hd['p1_net'] as int? ?? 0;
            final p2Net = hd['p2_net'] as int? ?? 0;
            final p1Won = p1Net < p2Net;
            final p2Won = p2Net < p1Net;
            final blueWon = t1IsBlue ? p1Won : p2Won;
            final redWon  = t1IsBlue ? p2Won : p1Won;

            Color? bg;
            Color? fg;
            String label;
            if (blueWon) {
              bg = blueColor.withOpacity(0.15);
              fg = blueColor;
              label = 'B';
            } else if (redWon) {
              bg = redColor.withOpacity(0.15);
              fg = redColor;
              label = 'R';
            } else {
              bg = theme.colorScheme.surfaceContainerHighest;
              fg = theme.colorScheme.onSurfaceVariant;
              label = '=';
            }
            return holeCell(h,
                bg: bg,
                child: Text(label,
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: fg)));
          }),
      ]));

      // Thin divider between matches (not after last)
      if (mi < matches.length - 1) {
        rows.add(Container(
          height: 1, width: totalW,
          color: theme.colorScheme.outlineVariant,
          margin: const EdgeInsets.symmetric(vertical: 3),
        ));
      }
    }

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: theme.colorScheme.outline),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          controller: sc,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: rows,
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Cup Singles — full status card (in the game summary panel)
// ---------------------------------------------------------------------------

class _CupSinglesStatusCard extends StatelessWidget {
  final Map<String, dynamic> data;
  const _CupSinglesStatusCard({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final theme   = Theme.of(context);
    final matches = (data['matches'] as List? ?? [])
        .map((m) => Map<String, dynamic>.from(m as Map))
        .toList();
    final t1Color = _cupSinglesTeamColor(data['team1_colour'] as String?);
    final t2Color = _cupSinglesTeamColor(data['team2_colour'] as String?);

    // ── Status bar: Match 1 [F9][B9][All]  |  Match 2 [F9][B9][All] ─────────
    final matchCols = <Widget>[];
    for (var i = 0; i < matches.length; i++) {
      final m          = matches[i];
      final notStarted = (m['holes_played'] as int? ?? 0) == 0;
      final f9Up       = m['f9_holes_up']      as int?;
      final b9Up       = m['b9_holes_up']      as int?;
      final allUp      = m['overall_holes_up'] as int?;

      if (i > 0) {
        matchCols.add(const SizedBox(width: 8));
        matchCols.add(VerticalDivider(
            width: 1, color: theme.colorScheme.outlineVariant));
        matchCols.add(const SizedBox(width: 8));
      }
      matchCols.add(Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Match ${i + 1}',
                style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: 5),
            Row(children: [
              _cupSinglesSegBox('F9',  f9Up,  notStarted, t1Color, t2Color, theme),
              const SizedBox(width: 3),
              _cupSinglesSegBox('B9',  b9Up,  notStarted, t1Color, t2Color, theme),
              const SizedBox(width: 3),
              _cupSinglesSegBox('All', allUp, notStarted, t1Color, t2Color, theme),
            ]),
          ],
        ),
      ));
    }

    // ── Per-match player + won-by rows ────────────────────────────────────────
    final matchSections = <Widget>[];
    for (var i = 0; i < matches.length; i++) {
      final m          = matches[i];
      final p1         = m['player1'] as String? ?? '?';
      final p2         = m['player2'] as String? ?? '?';
      final wonBy      = _cupSinglesWonByText(m);
      final notStarted = (m['holes_played'] as int? ?? 0) == 0;
      final result     = m['result'] as String?;
      final overallUp  = m['overall_holes_up'] as int? ?? 0;
      final isHalved   = result == 'halved' || overallUp == 0;
      final p1Leads    = !notStarted &&
          (result == 'player1' || (result == null && overallUp > 0));

      Color wonByColor  = theme.colorScheme.onSurfaceVariant;
      bool  wonByItalic = notStarted || isHalved;
      if (!notStarted && !isHalved) {
        wonByColor = p1Leads ? t1Color : t2Color;
      }

      matchSections.add(Padding(
        padding: EdgeInsets.only(bottom: i == matches.length - 1 ? 0 : 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Match ${i + 1}',
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            // Team 1 / player 1 row
            Row(children: [
              Container(
                width: 9, height: 9,
                decoration: BoxDecoration(shape: BoxShape.circle, color: t1Color),
              ),
              const SizedBox(width: 7),
              Text(p1,
                  style: TextStyle(
                      color: t1Color,
                      fontWeight: FontWeight.w600,
                      fontSize: 13)),
            ]),
            const SizedBox(height: 3),
            // Team 2 / player 2 row
            Row(children: [
              Container(
                width: 9, height: 9,
                decoration: BoxDecoration(shape: BoxShape.circle, color: t2Color),
              ),
              const SizedBox(width: 7),
              Text(p2,
                  style: TextStyle(
                      color: t2Color,
                      fontWeight: FontWeight.w600,
                      fontSize: 13)),
            ]),
            const SizedBox(height: 5),
            // Won by row
            Row(children: [
              Text('Won by:  ',
                  style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant)),
              Expanded(
                child: Text(wonBy,
                    style: theme.textTheme.bodySmall?.copyWith(
                        color: wonByColor,
                        fontWeight: FontWeight.w600,
                        fontStyle: wonByItalic
                            ? FontStyle.italic
                            : FontStyle.normal)),
              ),
            ]),
          ],
        ),
      ));
    }

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 0, vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Singles',
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 10),
          // Status bar
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: matchCols,
            ),
          ),
          const Divider(height: 22),
          // Per-match sections
          ...matchSections,
        ]),
      ),
    );
  }
}


// ---------------------------------------------------------------------------
// Las Vegas status card — team totals + per-hole numbers (shown in score entry)
// ---------------------------------------------------------------------------

// `_FourballStatusCard` was here — both teams on one line with `vs.`
// between them, and the running result led by the leading pair's short
// names. **Removed 22 Sep 2026.**
//
// The result is the standing row in the app bar now, and the two sides are
// the four player rows above, already tinted with their fixed colours.
// Nassau's team banner came off for the identical reason, and Fourball can
// afford it for the reason Vegas can: the sides are set at setup and never
// change, so the colour means one thing for eighteen holes.
