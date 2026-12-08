import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../api/client.dart';
import '../api/models.dart';
import '../game_catalog.dart';
import '../providers/auth_provider.dart';
import '../providers/round_provider.dart';
import '../theme/halved_brand.dart';
import '../utils/create_casual_round.dart';
import '../utils/discard_draft.dart';
import '../utils/skins_cards.dart';
import '../widgets/scorecard_groups.dart';
import '../widgets/error_view.dart';
import '../widgets/game_chip.dart';
import '../utils/golfer_invite.dart';
import '../widgets/inline_message.dart';
import '../widgets/tee_assignment.dart';
import '../widgets/course_bar.dart';
import '../utils/game_suggestions.dart';
import '../widgets/all_games_sheet.dart';
import '../widgets/side_games_sheet.dart';
import '../utils/add_players.dart';
import '../utils/golfer_index.dart';
import '../widgets/index_sheet.dart';
import '../widgets/add_players_body.dart';
import '../widgets/all_golfers_sheet.dart';
import '../widgets/new_golfer_sheet.dart';
import '../widgets/dashed_border.dart';
import '../widgets/follow_widgets.dart';

class CasualRoundScreen extends StatefulWidget {
  /// "Play it again" from the home: the golfers of a recent round and the game
  /// they played. Both are preselected; nothing else is, and the golfer can
  /// still change either.
  final List<int> playAgainPlayerIds;
  final String? playAgainGame;

  const CasualRoundScreen(
      {super.key, this.playAgainPlayerIds = const [], this.playAgainGame});

  @override
  State<CasualRoundScreen> createState() => _CasualRoundScreenState();
}

class _CasualRoundScreenState extends State<CasualRoundScreen> {
  bool _loading = true;
  Object? _error;
  bool _creating = false;
  /// Followers I have, and whether this round is hidden from them.
  int _followerCount = 0;
  bool _privateRound = false;

  /// The selection the screen made for ITSELF on load — the logged-in golfer.
  /// Backing out with only that picked loses nothing, so it is not "work" and
  /// earns no confirmation.
  Set<int> _seeded = {};

  /// Somebody was created inline during this visit. They are written to the
  /// roster as they are created, which is the one thing the discard prompt can
  /// honestly reassure about.
  bool _addedGolfers = false;

  List<CourseInfo> _courses = [];
  List<TeeInfo> _tees = [];
  List<PlayerProfile> _players = [];
  /// Wizard step: 0 = course + game, 1 = players + tees.
  int _step = 0;
  CourseInfo? _selectedCourse;
  // Map of Player ID to Tee ID
  final Map<int, int> _playerTees = {};
  // Map of Player ID to Group # (only consulted when multi_skins is active;
  // single-foursome casual rounds ignore this entirely).  Defaults to 1.
  final Map<int, int> _playerGroups = {};

  // Casual game selection: exactly one PRIMARY game (owns score entry) plus
  // zero or more SECONDARY "side games" (leaderboard-only overlays). The
  // catalog drives which games are primaries and which can be side games.
  String? _primaryGame;
  final Set<String> _sideGames = {};

  /// The primary of each finished round this golfer played, newest first.
  /// Loaded once, best effort: with none the chips come from the defaults.
  List<String> _historyGames = const [];

  /// The game the golfer chose himself — a chip tap or a sheet pick. Kept
  /// across a group-size change for as long as it still fits; the guess never
  /// overrides it.
  String? _tapped;

  /// The four (three across groups) primary chips, worked out by
  /// [suggestGames] and re-worked whenever the group size, the round length or
  /// the history changes.
  List<String> _chips = const [];

  /// Finished rounds shared with each golfer, for the regulars and the
  /// *played once* line. Empty until it loads — and for a new account.
  RoundCounts _regularCounts = const {};

  // Advanced: how many holes and which hole to start on (docs/hole-flexibility).
  // Defaults reproduce a normal full round from hole 1.
  int _numHoles = 18;
  int _startingHole = 1;

  /// The selected course's hole count (18, or 9 for a short course), derived
  /// from its loaded tees; 18 until tees are known. Bounds the Advanced steppers
  /// (the backend also clamps, so this is just UX).
  int get _courseHoleCount {
    final c = _selectedCourse;
    if (c == null) return 18;
    final counts = _tees
        .where((t) => t.course.id == c.id && t.holes.isNotEmpty)
        .map((t) => t.holes.length);
    return counts.isEmpty ? 18 : counts.reduce((a, b) => a > b ? a : b);
  }

  /// Everything sent to the backend = primary + side games. A side game counts
  /// only when it's valid for the primary: an overlay needs `allowsSideGames`,
  /// a capture add-on (Spots) rides any primary that hosts it, and a SUBSET side
  /// game (e.g. a 2-man Nassau — docs/parallel-games.md) rides ANY primary since
  /// it's an independent bet over a player subset. This keeps a live-alone
  /// primary (e.g. Multi-Group Skins) from carrying stale picks.
  Set<String> get _activeGames {
    final p = _primaryGame;
    if (p == null) return {};
    return {
      p,
      ..._sideGames.where((g) =>
          allowsSideGames(p) ||
          hostsOverlaySideGames(p) ||
          (gameMeta(g)?.capturesInScoreEntry ?? false) ||
          canBeSubsetSideGame(g)),
    };
  }

  /// Group-size filter for the game picker: '2' | '3' | '4' | 'groups'.
  /// Defaults to a foursome (the common case — sees the most games); smaller
  /// groups tap their size to get the curated list of games that fit.
  String _sizeFilter = '4';

  /// True if [m] is offered for the current group-size filter. "Across groups"
  /// shows only multi-foursome games; a numeric size shows single-foursome
  /// games that support that player count.
  /// Solo is the one-golfer round, where the opponent is par.
  bool get _isSolo => _sizeFilter == 'solo';

  bool _fitsSizeFilter(GameMeta m) {
    if (_sizeFilter == 'groups') return m.acrossGroups;
    // `sizes: {1}` is only ever matched here, which is what keeps the three
    // solo games off every other picker — and keeps the multi-player Stroke
    // Play and Nassau, which share their names, out of this one.
    if (_isSolo) return !m.acrossGroups && m.supportsSize(1);
    // Five or six is one segment: a game fits if it plays at either size
    // AND seats that many on one card. Stroke Play and Stableford take any
    // count, but on a foursome's card — six of them is two groups, which is
    // not what "5–6" offers. So Annandale Friday is the one primary here.
    if (_sizeFilter == kFiveOrSix) {
      return fitsFiveOrSix(m);
    }
    return !m.acrossGroups && m.supportsSize(int.parse(_sizeFilter));
  }

  /// PRIMARY game choices for the current group-size filter. A primary that no
  /// longer fits the chosen size is dropped here AND deselected on size change
  /// (see the size SegmentedButton handler), so it can't stay selected-but-
  /// invisible (e.g. an 18-Hole Match after switching off "2").
  List<GameMeta> get _filteredCasualGames =>
      // Side-game-only add-ons (Spots) are never primary candidates — they
      // appear only in the side-games list. Segment games (Nassau / Sixes /
      // Triple Cup / brackets) are hidden on a partial round — their F9/B9 or
      // 6-hole-third bets need a full 18.
      casualGames
          .where((m) =>
              !m.sideGameOnly &&
              !(_isPartial && m.requiresFullRound) &&
              _fitsSizeFilter(m))
          .toList();

  /// A partial round (fewer than 18 holes) — a back-9, wine-and-9, etc.
  /// Segment games are hidden here (a shotgun is still num_holes 18, so it keeps
  /// them). Casual 9-hole courses are also < 18, which is the intended behavior.
  bool get _isPartial => _numHoles < 18;

  /// True when the user picked Multi-Group Skins — turns on the per-player
  /// Group dropdown and lets the foursome count exceed one.
  bool get _multiGroup => _activeGames.contains(GameIds.multiSkins);

  /// The group a newly-added player should land in by default — the lowest
  /// existing group that still has room, or a brand-new group when every
  /// current group is full.  Keeps the user from having to manually reassign
  /// every fifth player to group 2. Room is four, or six when the round plays
  /// Annandale Friday ([maxGroupSizeFor]).
  int _nextAvailableGroup() {
    final cap = maxGroupSizeFor(_activeGames);
    final counts = <int, int>{};
    for (final g in _playerGroups.values) {
      counts[g] = (counts[g] ?? 0) + 1;
    }
    if (counts.isEmpty) return 1;
    final sortedGroups = counts.keys.toList()..sort();
    for (final g in sortedGroups) {
      if (counts[g]! < cap) return g;
    }
    return sortedGroups.last + 1;
  }

  @override
  void initState() {
    super.initState();
    _recomputeGames();
    _loadData();
    _loadGameHistory();
    _loadRegulars();
    _loadFollowers();
  }

  Future<void> _loadFollowers() async {
    try {
      final f = await context.read<AuthProvider>().client.getFollowing();
      if (mounted) setState(() => _followerCount = f.followerCount);
    } catch (_) {/* no line rather than an error */}
  }

  /// Fetch the golfer's game history for the guess. Failing is fine — the
  /// chips are already showing the defaults for this group size.
  Future<void> _loadGameHistory() async {
    try {
      final h = await context.read<AuthProvider>().client.getGameHistory();
      if (!mounted) return;
      setState(() {
        _historyGames = [for (final e in h) e.game];
        _recomputeGames();
      });
    } catch (_) {
      // No history is the same answer as a new golfer.
    }
  }

  /// Best effort: without it there are simply no regulars yet.
  Future<void> _loadRegulars() async {
    try {
      final c = await context.read<AuthProvider>().client.getRegulars();
      if (!mounted) return;
      setState(() => _regularCounts = c);
    } catch (_) {}
  }

  /// Seats in the round, you included — or null across groups, where a
  /// Multi-Group Skins pool is as many golfers as turn up and the screen draws
  /// no empty seats. Five or six plays at either size and draws six.
  int? get _seatCount => _sizeFilter == 'groups'
      ? null
      : (_sizeFilter == kFiveOrSix ? 6 : (int.tryParse(_sizeFilter) ?? 4));

  /// Golfers needed before Next: the seat count, except five or six, which
  /// plays with five, and a pool, which needs two.
  int get _seatsNeeded =>
      _sizeFilter == kFiveOrSix ? 5 : (_seatCount ?? 2);

  /// Everyone seated, you first, then in the order they were added.
  List<PlayerProfile> get _seatedProfiles {
    final myId = context.read<AuthProvider>().player?.id;
    final byId = {for (final p in _players) p.id: p};
    final ids = [
      if (myId != null && _playerTees.containsKey(myId)) myId,
      for (final id in _playerTees.keys)
        if (id != myId) id,
    ];
    return [for (final id in ids) if (byId[id] != null) byId[id]!];
  }

  /// The slope of the tee YOU would play, for the strokes line. 113 when no
  /// tee is known, which makes it the plain difference in index.
  int get _myTeeSlope {
    final me = context.read<AuthProvider>().player;
    if (me == null || _selectedCourse == null) return 113;
    final id = _defaultTeeIdForPlayer(
        _players.firstWhere((p) => p.id == me.id, orElse: () => me));
    for (final t in _tees) {
      if (t.id == id) return t.slope;
    }
    return 113;
  }

  Future<void> _openNewGolfer(String query) async {
    final me = context.read<AuthProvider>().player;
    final result = await showNewGolferSheet(
      context,
      seed: query,
      myIndex: me == null ? null : double.tryParse(me.handicapIndex),
      slope: _myTeeSlope,
      roster: _players,
      counts: _regularCounts,
    );
    if (result == null || !mounted) return;
    _addCreatedGolfer(result.player);
    final first = result.player.name.split(' ').first;
    if (result.existing) {
      // He was already in your list: nothing was created, he is just seated.
      _toast(_playerTees.containsKey(result.player.id)
          ? '$first added from your golfers.'
          : '$first is in your golfers. Take someone out to seat them.');
      return;
    }
    // Every seat taken: the golfer is saved to your golfers for next time but
    // there is nowhere to put him in this round.
    _toast(_playerTees.containsKey(result.player.id)
        ? addedToast(
            firstName: first,
            hasNumber: result.hasNumber,
            viaAccount: result.viaAccount)
        : '$first saved to your golfers. Take someone out to seat them.');
  }

  void _onHalvedAdded(PlayerProfile added) {
    _addCreatedGolfer(added);
    _toast(addedToast(
      firstName: added.name.split(' ').first,
      hasNumber: true,
      viaAccount: true,
    ));
  }

  IndexOwner _ownerOf(PlayerProfile p) => p.id == context.read<AuthProvider>().player?.id
      ? IndexOwner.you
      : (p.isOnApp ? IndexOwner.halved : (p.isGuest ? IndexOwner.guest : IndexOwner.saved));

  /// Opens the index sheet for [p] and saves. Returns true when it saved and
  /// the caller asked to step on to the next golfer.
  Future<bool> _editIndex(PlayerProfile p,
      {String? nextFirst, String? stepLabel}) async {
    final auth = context.read<AuthProvider>();
    final me = auth.player;
    final r = await showIndexSheet(
      context,
      name: p.id == me?.id ? 'You' : p.name,
      currentStored: p.handicapIndex,
      owner: _ownerOf(p),
      myIndex: me == null ? null : double.tryParse(me.handicapIndex),
      slope: _myTeeSlope,
      nextFirstName: nextFirst,
      stepLabel: stepLabel,
    );
    if (r == null || !mounted) return false;
    try {
      final updated =
          await auth.client.updatePlayer(p.id, handicapIndex: r.stored);
      if (p.id == me?.id) auth.applyPlayer(updated);
      setState(() {
        _players = [for (final x in _players) x.id == updated.id ? updated : x];
      });
      final first = p.name.split(' ').first;
      final lbl = indexLabel(updated.handicapIndex);
      _toast(p.isOnApp && p.id != me?.id
          ? '$first · index $lbl, kept until $first updates it'
          : '${p.id == me?.id ? 'Your' : '$first ·'} index $lbl, '
              '${p.isGuest ? 'for this round' : 'saved'}');
      return r.advance;
    } on ApiException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast('Could not save that index.');
    }
    return false;
  }

  Future<void> _checkIndexes() async {
    final queue = [..._seatedProfiles];
    for (var i = 0; i < queue.length; i++) {
      // Look the golfer up again: the last save changed the roster.
      final p = _players.firstWhere((x) => x.id == queue[i].id,
          orElse: () => queue[i]);
      final next = i + 1 < queue.length
          ? (queue[i + 1].id == context.read<AuthProvider>().player?.id
              ? 'You'
              : queue[i + 1].name.split(' ').first)
          : null;
      final more = await _editIndex(p,
          nextFirst: next, stepLabel: 'Player ${i + 1} of ${queue.length}');
      if (!more || !mounted) return;
    }
  }

  void _toast(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
          content: Text(text), duration: const Duration(seconds: 3)));
  }

  void _openAllGolfers() {
    final myId = context.read<AuthProvider>().player?.id;
    showAllGolfersSheet(
      context,
      golfers: allGolfersOf(_players, _regularCounts, meId: myId),
      counts: _regularCounts,
      seatedIds: () => _playerTees.keys.toSet(),
      onToggle: (p) {
        if (_playerTees.containsKey(p.id)) {
          _onPlayerToggle(p.id, false);
        } else if (_seatCount == null || _playerTees.length < _seatCount!) {
          _onPlayerToggle(p.id, true);
        }
      },
    );
  }

  /// Whether [id] is offered as a primary for this group and this round.
  bool _fitsGame(String id) {
    final m = gameMeta(id);
    if (m == null || !m.enabled || m.sideGameOnly) return false;
    if (_isPartial && m.requiresFullRound) return false;
    return _fitsSizeFilter(m);
  }

  /// Work out the chips and the selected game. **Mutates only; callers wrap
  /// it in `setState`.** The golfer's own pick survives while it still fits.
  void _recomputeGames() {
    final s = suggestGames(
        sizeKey: _sizeFilter, history: _historyGames, fits: _fitsGame);
    var chips = s.chips;
    var selected = s.selected;
    final t = _tapped;
    if (t != null && _fitsGame(t)) {
      selected = t;
      chips = chipsWithPick(chips, t, chipCountFor(_sizeFilter));
    } else {
      _tapped = null;
    }
    _chips = chips;
    _primaryGame = selected;
    if (selected == null) {
      _sideGames.clear();
    } else {
      final eligible = _eligibleSideGames.map((m) => m.id).toSet();
      _sideGames.removeWhere((g) => !eligible.contains(g));
    }
  }

  /// The side-game row: Skins and Spots, any other side game that is already
  /// ticked (so it can be unticked from here), then **More side games** when
  /// there is anything behind it.
  List<Widget> _sideChips() {
    final split = splitSideGames(_eligibleSideGames, _primaryGame);
    return [
      for (final m in split.pinned) _buildSideChip(m),
      for (final m in split.other)
        if (_sideGames.contains(m.id)) _buildSideChip(m),
      if (split.other.isNotEmpty)
        _MoreGamesChip(
          // Short enough to share the row with the two pinned chips; the
          // heading above already says these are side games.
          label: 'More',
          onTap: () => _openMoreSideGames(split.other),
        ),
    ];
  }

  /// How many primary games fit this group and round.
  int get _allGamesFit =>
      casualGames.where((m) => _fitsGame(m.id)).length;

  /// **More games** — the whole list, with what does not fit greyed under its
  /// own label. A pick that is not already a chip takes the fourth slot.
  Future<void> _openAllGames() async {
    final rows = buildAllGamesRows(
      sizeKey: _sizeFilter,
      fitsSize: _fitsSizeFilter,
      fitsRound: (m) => !(_isPartial && m.requiresFullRound),
    );
    final picked = await showAllGamesSheet(context,
        rows: rows, current: _primaryGame, sizeKey: _sizeFilter);
    if (picked == null || !mounted) return;
    setState(() {
      _tapped = picked;
      // A game that was a side game stops being one the moment it is primary.
      _sideGames.remove(picked);
      _recomputeGames();
    });
  }

  @override
  void dispose() {
    super.dispose();
  }



  Future<void> _loadData() async {
    setState(() { _loading = true; _error = null; });
    try {
      final client = context.read<AuthProvider>().client;
      final authPlayer = context.read<AuthProvider>().player;

      final results = await Future.wait([
        client.getCourses(),
        client.getTees(),
        client.getPlayers(),
      ]);

      if (!mounted) return;

      setState(() {
        _courses = results[0] as List<CourseInfo>;
        _tees = results[1] as List<TeeInfo>;
        _players = (results[2] as List<PlayerProfile>)
            .where((p) => !p.isPhantom)
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));

        // Automatically select the logged-in user if available.
        if (authPlayer != null) {
          // If the auth player exists in the players list, add them to the selection map.
          // We will assign a default tee later when a course is chosen.
          if (_players.any((p) => p.id == authPlayer.id)) {
            _playerTees[authPlayer.id]   = 0; // 0 means unassigned tee
            _playerGroups[authPlayer.id] = 1;
          }

          // **The course is no longer left blank** (Paul, 13 Nov 2026,
          // reversing design 9a's "never pre-select"). `CourseBar` fills in
          // the home course, or the one the phone says you are standing at,
          // without ever waiting on the phone — see
          // `utils/default_course.dart`. With no home course it stays blank
          // and Next stays disabled until a course is picked.
        }

        // Play it again: seat the golfers of that round and take its game as
        // the golfer's own pick (it survives a size change while it fits).
        final again = widget.playAgainPlayerIds
            .where((id) => _players.any((p) => p.id == id))
            .toList();
        if (again.isNotEmpty) {
          for (final id in again) {
            _playerTees.putIfAbsent(id, () => 0);
            _playerGroups.putIfAbsent(id, () => 1);
          }
          final n = _playerTees.length;
          _sizeFilter = n <= 1
              ? 'solo'
              : (n >= 5 ? kFiveOrSix : '${n.clamp(2, 4)}');
          if (widget.playAgainGame != null) _tapped = widget.playAgainGame;
          _recomputeGames();
        }

        // What the screen picked by itself, so a back-out from an untouched
        // wizard is silent while one with real work in it is not.
        _seeded = _playerTees.keys.toSet();

        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() { _error = e; _loading = false; });
    }
  }

  /// Called by the [CourseBar] once a course is chosen (an
  /// existing account course, or a catalog/API one it just cloned in). Refresh
  /// courses+tees (a freshly cloned course brings new tees), select it, and
  /// assign default tees to any already-selected players.
  Future<void> _onCourseSelected(CourseInfo course) async {
    final client = context.read<AuthProvider>().client;
    final results = await Future.wait([client.getCourses(), client.getTees()]);
    if (!mounted) return;
    setState(() {
      _courses = results[0] as List<CourseInfo>;
      _tees    = results[1] as List<TeeInfo>;
      _selectedCourse =
          _courses.firstWhere((c) => c.id == course.id, orElse: () => course);
      // Changing course invalidates any prior tee choice — reset to unassigned
      // (0).  Suggestions are re-applied on the tee step, not silently here.
      for (final pid in _playerTees.keys.toList()) {
        final cur = _playerTees[pid];
        final valid = cur != 0 && _availableTees.any((t) => t.id == cur);
        if (!valid) _playerTees[pid] = 0;
      }
    });
  }

  List<TeeInfo> get _availableTees {
    if (_selectedCourse == null) return [];
    return _tees.where((t) => t.course.id == _selectedCourse!.id).toList();
  }

  /// Tees at the currently-selected course that this player can play:
  /// matches the player's sex OR is unisex (tee.sex == null).  Sorted
  /// by (sort_priority ASC, tee_name ASC) so the "default" tee at this
  /// course for this sex comes out first.  Returns [] if no course is
  /// selected yet.
  List<TeeInfo> _teesForPlayer(PlayerProfile p) =>
      teesForPlayer(_availableTees, p);

  /// Tee id to pre-select for this player: the lowest-priority tee in
  /// [_teesForPlayer].  Returns 0 if no course is selected or no tee
  /// matches (shouldn't happen on a well-seeded course).
  int _defaultTeeIdForPlayer(PlayerProfile p) {
    final tees = _teesForPlayer(p);
    if (tees.isEmpty) return 0;
    // A recent course comes with the tees it was last played from; take that
    // set when it is one this golfer can play, else the usual suggestion.
    final hint = _teeHint?.trim().toLowerCase();
    if (hint != null && hint.isNotEmpty) {
      for (final t in tees) {
        if (t.teeName.trim().toLowerCase() == hint) return t.id;
      }
    }
    return tees.first.id;
  }

  /// The course `CourseBar` chose by itself, so backing out of an untouched
  /// wizard is silent.
  int? _defaultedCourseId;

  /// The tees the chosen course was last played from, when it was picked from
  /// Recents. Null otherwise.
  String? _teeHint;

  /// Side games eligible alongside the current primary + size filter.
  List<GameMeta> get _eligibleSideGames =>
      sideGamesForFilter(_primaryGame, _sizeFilter);

  /// Pick (or re-pick) the PRIMARY game and prune any side games that are no
  /// longer valid for it.
  void _setPrimary(String id) {
    setState(() {
      _primaryGame = id;
      final eligible = _eligibleSideGames.map((m) => m.id).toSet();
      _sideGames.removeWhere((g) => !eligible.contains(g));
    });
  }

  /// One PRIMARY chip — single-select. Visual styling lives in
  /// [GameSelectableChip] (green fill, white bold text).
  Widget _buildPrimaryChip(GameMeta meta) => GameSelectableChip(
        gameId:   meta.id,
        label:    gameChipLabel(meta.id),
        selected: _primaryGame == meta.id,
        onSelected: (_) {
          _tapped = meta.id;
          _setPrimary(meta.id);
        },
      );

  /// One SIDE-GAME chip — toggle add/remove.
  Widget _buildSideChip(GameMeta meta) => GameSelectableChip(
        gameId:   meta.id,
        selected: _sideGames.contains(meta.id),
        onSelected: (picked) => setState(() => _setSide(meta.id, picked)),
      );

  /// Turn a side game on or off. **Mutates only; callers wrap it in
  /// `setState`.** Shared by the chips and the More side games sheet so a game
  /// cannot behave differently depending on which one ticked it.
  void _setSide(String id, bool picked) {
    if (picked) {
      _sideGames.add(id);
      // Drop any already-selected side game that conflicts with this one
      // (e.g. a game that cannot run beside it).
      _sideGames.removeWhere((g) => g != id && !gamesCompatible(id, g));
    } else {
      _sideGames.remove(id);
    }
  }

  /// **More side games** — the eligible ones that have no chip. Toggles stay
  /// live under the sheet, so the chips behind it already show the result.
  Future<void> _openMoreSideGames(List<GameMeta> other) async {
    await showSideGamesSheet(
      context,
      games: other,
      selected: _sideGames,
      onToggle: (id, picked) {
        setState(() => _setSide(id, picked));
        return {..._sideGames};
      },
    );
  }


  void _addCreatedGolfer(PlayerProfile? created) {
    if (created == null || !mounted) return;
    setState(() {
      if (!_players.any((p) => p.id == created.id)) {
        _players = [..._players, created]
          ..sort((a, b) => a.name.compareTo(b.name));
      }
      _addedGolfers = true;
    });
    // With seats there is nowhere to put a golfer once they are all taken; he
    // is still saved to your golfers.
    final cap = _seatCount;
    final full = cap != null && _playerTees.length >= cap;
    if (_selectedCourse != null && !full) {
      _onPlayerToggle(created.id, true);
    }
  }



  void _onPlayerToggle(int playerId, bool selected) {
    setState(() {
      if (selected) {
        // The search field owns the query and clears itself after a pick, so
        // the checked golfers (floated to the top) come back into view.
        // Tees are chosen on the dedicated tee step (after selection), so a
        // player is added with NO tee yet (0 = unassigned) — no silent
        // default that's easy to miss.  Suggestions are filled in on the tee
        // step via _applyTeeSuggestions().
        _playerTees[playerId] = 0;
        // Multi-Group Skins seats every player in their OWN group of one
        // (Halved-only pool — each self-scores), so there's no group picker.
        // Other multi-group play spills over into groups of up to 4.
        // A skins golfer lands on his OWN card — most of a pool is spread
        // across the field — and the Groups step is where the few who play
        // together are put on one. Other multi-group play spills over into
        // groups of four.
        _playerGroups[playerId] = _multiGroup
            ? nextFreeCard(_playerGroups.values)
            : _nextAvailableGroup();
      } else {
        _playerTees.remove(playerId);
        _playerGroups.remove(playerId);
      }
    });
  }

  /// Fill a sex-based suggested tee for every selected player who still has
  /// none (0) or whose current tee isn't valid at the selected course.  Called
  /// when advancing to the tee step, so the guesses are shown for confirmation
  /// on a deliberate screen — never silently applied during selection.
  void _applyTeeSuggestions() {
    for (final pid in _playerTees.keys.toList()) {
      final player = _players.firstWhere((p) => p.id == pid,
          orElse: () => _players.first);
      final valid = _teesForPlayer(player).any((t) => t.id == _playerTees[pid]);
      if (!valid) _playerTees[pid] = _defaultTeeIdForPlayer(player);
    }
  }

  Future<void> _createRound() async {
    if (_selectedCourse == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a course.')),
      );
      return;
    }
    if (_primaryGame == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please pick a game.')),
      );
      return;
    }
    // **Solo is one golfer, so the floor is one.** Everywhere else two is
    // right — a game needs somebody to play against — and a solo round's
    // opponent is par, which needs no seat. The server already allows a
    // one-player foursome (`setup_round`'s explicit-group path takes sizes
    // 1 to 4); this gate was the only thing in the way.
    final floor = _isSolo ? 1 : 2;
    if (_playerTees.length < floor) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(_isSolo
            ? 'Pick the golfer who is playing.'
            : 'Please select at least 2 players.'),
      ));
      return;
    }
    if (_isSolo && _playerTees.length > 1) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('A solo round is one golfer. Pick a group size above '
            'to play with somebody.'),
      ));
      return;
    }
    // The same rule the Groups step enforces, asked again at the gate: the
    // step blocks Next, but a golfer can be deselected on the way back
    // through, and this is the last place before the round-setup POST.
    if (_multiGroup) {
      final problem = _groupsProblem;
      if (problem != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(problem)));
        return;
      }
    }
    // Validate each active game's player-count requirement from the catalog.
    // A side game riding on a game that seats more than a foursome is played
    // by the whole card, so the PRIMARY's size is the one that counts —
    // otherwise Skins' foursome range refuses a sixth man in Annandale
    // Friday's own group.
    final primaryCard = gameMeta(_primaryGame ?? '')?.maxGroupSize ?? 4;
    for (final gameId in _activeGames) {
      final meta = gameMeta(gameId);
      if (meta == null) continue;
      if (gameId != _primaryGame && primaryCard > 4) continue;
      final n = _playerTees.length;
      if (meta.exactPlayers != null && n != meta.exactPlayers) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${meta.displayName} requires exactly '
              '${meta.exactPlayers} players.'),
        ));
        return;
      }
      if (meta.minPlayers != null && n < meta.minPlayers!) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${meta.displayName} requires at least '
              '${meta.minPlayers} players.'),
        ));
        return;
      }
      if (meta.maxPlayers != null && n > meta.maxPlayers!) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${meta.displayName} supports at most '
              '${meta.maxPlayers} players.'),
        ));
        return;
      }
    }
    if (_playerTees.values.any((teeId) => teeId == 0)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please assign a tee for all selected players.')),
      );
      return;
    }

    setState(() { _creating = true; _error = null; });

    try {
      // Create the round + foursome and work out where to route via the shared
      // helper (also used by the onboarding wizard, so the dispatch can't
      // drift).  For a single-game casual round it drops the user straight on
      // the game's setup screen; multi-game combos fall back to the /round hub.
      final launch = await createCasualRound(
        client: context.read<AuthProvider>().client,
        roundProvider: context.read<RoundProvider>(),
        courseId: _selectedCourse!.id,
        playerTees: _playerTees,
        activeGames: _activeGames,
        primaryGame: _primaryGame,
        playerGroups: _multiGroup ? _playerGroups : null,
        numHoles: _numHoles,
        startingHole: _startingHole,
      );

      if (!mounted) return;
      if (_privateRound && _followerCount > 0) {
        // Best effort: a failure here must not stop the round being made.
        try {
          final me = context.read<AuthProvider>().player?.id;
          final fs = launch.firstFoursome;
          if (me != null && fs != null) {
            await context.read<AuthProvider>().client
                .setPrivateFromFollowers(fs.id, me, true);
          }
        } catch (_) {}
        if (!mounted) return;
      }
      // The game is texted at Start round, not when a golfer is added: one
      // Messages draft to every guest with a number, sent from his own phone.
      {
        final me = context.read<AuthProvider>().player?.id;
        await textTheGame(
          context.read<AuthProvider>(),
          ScaffoldMessenger.of(context),
          guests: [
            for (final p in _seatedProfiles)
              if (p.id != me) p
          ],
          courseName: _selectedCourse?.name ?? '',
          watchToken: launch.round.watchToken,
        );
        if (!mounted) return;
      }
      // Land on the /round launch page (Enter Scores / Edit Tee Boxes / Edit
      // Configuration).  For a single game that still needs configuring, push
      // its setup screen ON TOP of the hub (returnToHub mode) so saving setup
      // pops back to this same hub — one launch page, no duplicate on the stack.
      final nav = Navigator.of(context);
      nav.pushReplacementNamed('/round', arguments: launch.round.id);
      if (launch.route != null) {
        nav.pushNamed(launch.route!, arguments: launch.effectiveArgs);
      }
    } catch (e) {
      if (mounted) setState(() { _error = e; _creating = false; });
    }
  }

  /// Multi-Group Skins gets a step of its own between Players and Tees.
  ///
  /// It is a step rather than a block on the players step because the thing
  /// it fixes is that the control could not be FOUND: the per-golfer `G1/G2`
  /// dropdown it replaces was dropped in July precisely for being easy to
  /// miss, and a block under a roster list that scrolls is the same trap one
  /// layer down. Everything else keeps the three steps it has always had.
  /// Solo skips the player step entirely.
  ///
  /// It was already a no-op there: the logged-in golfer is auto-selected and
  /// LOCKED on that screen, and `_createRound` refuses a second golfer — so
  /// the only correct action was to press Next. Paul (Oct 2026) confirmed a
  /// solo round is always your own, which is what the lock has always said.
  ///
  /// Gated on him actually being in the roster. When he is not — a login with
  /// no `Player` row — nobody is auto-selected, and skipping would walk into
  /// Create with an empty field.
  bool get _skipPlayerStep =>
      _isSolo && _playerTees.length == 1 &&
      context.read<AuthProvider>().player != null &&
      _playerTees.containsKey(context.read<AuthProvider>().player!.id);

  /// Is there anything in this wizard worth asking about before it closes?
  ///
  /// The logged-in golfer is ticked on load by the screen itself, so that
  /// alone is not work — otherwise opening the wizard and immediately
  /// changing your mind would be challenged.
  bool get _hasWork =>
      // A course the form filled in itself (home / nearby) is not work.
      (_selectedCourse != null &&
          _selectedCourse!.id != _defaultedCourseId) ||
      _tapped != null ||
      !_setEq(_playerTees.keys.toSet(), _seeded);

  static bool _setEq(Set<int> a, Set<int> b) =>
      a.length == b.length && a.containsAll(b);

  /// Every way out of this wizard, in one place.
  ///
  /// The app bar's arrow used to pop the ROUTE, so a golfer looking for a way
  /// out of the move sheet closed the whole wizard and lost his draft
  /// (reported 3 Nov 2026). It steps BACK through the wizard now, which is
  /// what `new_round_wizard.dart` and `setup_round_players_screen.dart` have
  /// always done — this screen was the one with two back affordances that
  /// meant different things.
  Future<void> _back() async {
    if (_creating) return;
    if (_step > 0) {
      setState(() {
        // Back has to undo the jump, or a solo round lands on the step Next
        // skipped.
        _step = (_skipPlayerStep && _step == _teeStep) ? 0 : _step - 1;
      });
      return;
    }
    if (_hasWork &&
        !await confirmDiscardDraft(context, addedGolfers: _addedGolfers)) {
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  bool get _hasGroupsStep => _multiGroup;
  int get _groupsStep => _hasGroupsStep ? 2 : -1;
  int get _teeStep => _hasGroupsStep ? 3 : 2;

  @override
  Widget build(BuildContext context) {
    final title = _step == 0
        ? 'New Round'
        : _step == 1
            ? 'Players'
            : (_step == _groupsStep ? 'Groups' : 'Tees');
    return PopScope(
      // Catches the system/swipe back as well as the arrow, so neither can
      // drop the draft on the floor.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) { if (!didPop) _back(); },
      child: Scaffold(
      backgroundColor: Halved.surface,
      appBar: AppBar(
        leading: BackButton(onPressed: _back),
        backgroundColor: Halved.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        iconTheme: const IconThemeData(color: Halved.deepPine),
        title: Text(title, style: Halved.appBarTitle()),
      ),
      body: Column(children: [
        Expanded(child: _buildBody()),
        // Persistent nav — in-body so it stays above the soft keyboard when
        // the golfer search or an inline add-a-golfer field is open.
        if (!_loading && _error == null) _buildNav(),
      ]),
      ),
    );
  }

  /// Enough golfers to go on: every seat — except five or six, which plays
  /// with five. Across groups, which has no seats, needs two.
  bool get _playersReady {
    if (_isSolo) return _playerTees.length >= 1;
    return _playerTees.length >= _seatsNeeded;
  }

  /// The disabled Next says how many are missing.
  String get _playersNextLabel {
    if (_isSolo) return 'Next';
    final missing = _seatsNeeded - _playerTees.length;
    return missing > 0 ? 'Add $missing more' : 'Next';
  }

  Widget _buildNav() {
    final canNext = _selectedCourse != null && _primaryGame != null;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          // One quiet line, only for a golfer who has followers, on the last
          // step: nothing to tap if you do not care.
          if (_step == _teeStep && _followerCount > 0)
            PrivateFromFollowersLine(
              followers: _followerCount,
              isPrivate: _privateRound,
              onChanged: (v) => setState(() => _privateRound = v),
            ),
          Row(
          children: [
            if (_step > 0)
              OutlinedButton(
                onPressed: _creating ? null : _back,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Halved.pine,
                  side: const BorderSide(color: Halved.pine, width: 1.5),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(Halved.rCta)),
                  textStyle: Halved.button(color: Halved.pine),
                ),
                child: const Text('Back'),
              ),
            const Spacer(),
            if (_step == 0)
              HalvedCtaButton(
                label: 'Next',
                icon: Icons.arrow_forward,
                trailingIcon: true,
                expand: false,
                onPressed: canNext
                    ? () => setState(() {
                          if (_skipPlayerStep) {
                            _applyTeeSuggestions();
                            _step = _teeStep;
                          } else {
                            _step = 1;
                          }
                        })
                    : null,
              )
            else if (_step == 1)
              HalvedCtaButton(
                label: _playersReady ? 'Next' : _playersNextLabel,
                icon: Icons.arrow_forward,
                trailingIcon: true,
                expand: false,
                // Players chosen → move to the dedicated tee step, filling in
                // sex-based suggestions for review.
                onPressed: _playersReady
                    ? () => setState(() {
                          if (!_hasGroupsStep) _applyTeeSuggestions();
                          _step = 2;
                        })
                    : null,
              )
            else if (_step == _groupsStep)
              HalvedCtaButton(
                label: 'Next',
                icon: Icons.arrow_forward,
                trailingIcon: true,
                expand: false,
                // Never a silently greyed button: the reason sits on the step
                // above it, naming the golfer who cannot be scored.
                onPressed: _groupsProblem != null
                    ? null
                    : () => setState(() {
                          _applyTeeSuggestions();
                          _step = _teeStep;
                        }),
              )
            else
              HalvedCtaButton(
                label: _creating ? 'Configuring…' : 'Configure Round',
                icon: Icons.tune,
                expand: false,
                loading: _creating,
                onPressed: _creating ? null : _createRound,
              ),
          ],
        ),
        ]),
      ),
    );
  }

  /// Advanced round options — hole count + starting hole (back 9, wine-and-9,
  /// or a short course). Defaults (full round from hole 1) stay collapsed and
  /// change nothing. See docs/hole-flexibility.md.
  Widget _buildAdvanced() {
    final size = _courseHoleCount;
    // Keep selections in range if the course turns out to be short.
    if (_numHoles > size) _numHoles = size;
    if (_startingHole > size) _startingHole = 1;
    final isDefault = _numHoles == size && _startingHole == 1;
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 8),
        title: const Text('Advanced'),
        subtitle: Text(
          isDefault
              ? 'Full round from hole 1'
              : '$_numHoles holes from hole $_startingHole',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        children: [
          // A nine-hole course can be played twice and look like an 18-hole
          // one (the server hands back a derived 18-hole course, so every game
          // that needs eighteen holes works). The same row takes you back.
          if (_isNineHoleCourse || _selectedCourse?.doubledOf != null) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: Wrap(spacing: 8, children: [
                ChoiceChip(
                  key: const ValueKey('play-nine-once'),
                  label: const Text('Play the nine once'),
                  selected: _selectedCourse?.doubledOf == null,
                  onSelected: (_) => _playNine(twice: false),
                ),
                ChoiceChip(
                  key: const ValueKey('play-nine-twice'),
                  label: const Text('Play it twice (18 holes)'),
                  selected: _selectedCourse?.doubledOf != null,
                  onSelected: (_) => _playNine(twice: true),
                ),
              ]),
            ),
            const SizedBox(height: 12),
          ],
          if (size >= 18) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: Wrap(spacing: 8, children: [
                _presetChip('Full 18', 18, 1),
                _presetChip('Front 9', 9, 1),
                _presetChip('Back 9', 9, 10),
              ]),
            ),
            const SizedBox(height: 12),
          ],
          _stepperRow('Holes', _numHoles, 1, size,
              (v) => _setHoles(v)),
          const SizedBox(height: 4),
          _stepperRow('Starting hole', _startingHole, 1, size,
              (v) => setState(() => _startingHole = v)),
          const SizedBox(height: 8),
          Text(
            'For a shotgun, set each group\'s starting hole per group in '
            'tournament setup.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _presetChip(String label, int holes, int start) {
    final selected = _numHoles == holes && _startingHole == start;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => _setHoles(holes, start: start),
    );
  }

  /// True for a real nine-hole course (not the doubled copy of one).
  bool get _isNineHoleCourse =>
      _selectedCourse != null &&
      _selectedCourse!.doubledOf == null &&
      _courseHoleCount <= 9;

  /// Switch between the nine played once and played twice. Twice swaps the
  /// selected course for the derived 18-hole one; once swaps back.
  Future<void> _playNine({required bool twice}) async {
    final course = _selectedCourse;
    if (course == null) return;
    if (twice == (course.doubledOf != null)) return;
    final client = context.read<AuthProvider>().client;
    try {
      final target = twice
          ? await client.doubleCourse(course.id)
          : _courses.firstWhere((c) => c.id == course.doubledOf,
              orElse: () => course);
      if (target.id == course.id) return;
      await _onCourseSelected(target);
      if (!mounted) return;
      setState(() {
        _numHoles = twice ? 18 : 9;
        _startingHole = 1;
        // The segment games (Nassau, Sixes, …) come and go with the hole count.
        _recomputeGames();
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  /// Set the hole count (and optionally the starting hole), pruning a segment
  /// primary (Nassau / Sixes / Triple Cup / bracket) that no longer fits once
  /// the round drops below 18 holes — and any side games tied to it.
  void _setHoles(int holes, {int? start}) {
    setState(() {
      _numHoles = holes;
      if (start != null) _startingHole = start;
      // A segment game no longer fits a short round: the chips are worked
      // out again, which drops it and picks the next best.
      _recomputeGames();
    });
  }

  Widget _stepperRow(
      String label, int value, int min, int max, ValueChanged<int> onChanged) {
    return Row(
      children: [
        Expanded(child: Text(label)),
        IconButton(
          icon: const Icon(Icons.remove_circle_outline),
          onPressed: value > min ? () => onChanged(value - 1) : null,
        ),
        SizedBox(
          width: 28,
          child: Text('$value',
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.bold)),
        ),
        IconButton(
          icon: const Icon(Icons.add_circle_outline),
          onPressed: value < max ? () => onChanged(value + 1) : null,
        ),
      ],
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return ErrorView(
        message: friendlyError(_error!),
        isNetwork: isNetworkError(_error!),
        onRetry: _loadData,
      );
    }

    // Tap anywhere off a field, or drag the list, to dismiss the keyboard —
    // it otherwise sits over the Next button with no way to close it.
    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      behavior: HitTestBehavior.opaque,
      child: SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Step 1: course + game ──
          if (_step == 0) ...[
          Text('Select Course', style: Halved.sectionHead()),
          const SizedBox(height: 12),
          Text('COURSE',
              style: Halved.label(color: Halved.muted, weight: FontWeight.w700)),
          const SizedBox(height: 6),
          // Inline combined search: type to see matches from your courses + the
          // shared catalog right here, with a full-database/API fallback.
          CourseBar(
            selected: _selectedCourse,
            onSelected: _onCourseSelected,
            // The home course, or the course the phone says you are at —
            // never waiting on the phone (`utils/default_course.dart`).
            preselectDefault: true,
            // A recent also returns the tees it was played from.
            onTeeHint: (t) => setState(() => _teeHint = t),
            onDefaulted: (c) => _defaultedCourseId = c.id,
          ),
          const SizedBox(height: 10),

          // **Directly under the course, above Games.** It sat at the bottom
          // of the step, below Games and below Side games — so a group
          // playing no side game had no reason to scroll past the games they
          // had just chosen, and found the starting hole only after the round
          // was created. Reported after a shotgun from 13 (17 Sep 2026).
          //
          // Above Games is also the right ORDER, not just the visible one:
          // the hole count is what hides Nassau, Sixes, Triple Cup and the
          // match brackets, so choosing the shape of the round before the
          // games means the list is already filtered rather than quietly
          // losing a chip the golfer had picked.
          _buildAdvanced(),
          const SizedBox(height: 22),

          Text('Games', style: Halved.sectionHead()),
          const SizedBox(height: 8),
          // Group-size filter — surfaces the games that fit your group so a
          // twosome/threesome isn't hunting through foursome-only options.
          Text("Who's playing?", style: Halved.body(color: Halved.muted)),
          const SizedBox(height: 10),
          HalvedSegmented<String>(
            selected: _sizeFilter,
            segments: const [
              // Solo first, and it flexes: it is a word among numbers, and
              // the golfer choosing it is choosing a different KIND of round
              // rather than a size.
              (value: 'solo',   label: 'Solo',          icon: null),
              (value: '2',      label: '2',             icon: null),
              (value: '3',      label: '3',             icon: null),
              (value: '4',      label: '4',             icon: null),
              (value: kFiveOrSix, label: '5–6',         icon: null),
              (value: 'groups', label: 'Across groups', icon: null),
            ],
            // The handoff's widths: the digits pinned narrow, the two words
            // sharing what is left, with "Across groups" at 1.6x so it stays
            // on ONE line. Five equal segments wrapped it onto two.
            segmentWidth: (v) =>
                (v == '2' || v == '3' || v == '4') ? 46.0
                    : v == kFiveOrSix ? 58.0 : null,
            segmentFlex: (v) => v == 'groups' ? 16 : 10,
            onChanged: (v) => setState(() {
              _sizeFilter = v;
              // **Switching TO solo prunes the field to you.** The player step
              // is skipped from here on, so four golfers picked a moment ago
              // would otherwise reach Create as "a solo round is one golfer"
              // with no screen left to fix it on.
              if (v == 'solo' && _playerTees.length > 1) {
                final me = context.read<AuthProvider>().player?.id;
                final keep = (me != null && _playerTees.containsKey(me))
                    ? me
                    : _playerTees.keys.first;
                _playerTees.removeWhere((id, _) => id != keep);
                _playerGroups.removeWhere((id, _) => id != keep);
              }
              // The chips are worked out again for the new size, and a game the
              // golfer tapped stays selected if it still fits. (Dropping side
              // games that no longer fit happens in the same call.)
              _recomputeGames();
            }),
          ),
          const SizedBox(height: 16),
          // Primary game — pick exactly one. It drives the score-entry screen.
          // Wrapped in the brand chip scope so the shared FilterChip renders
          // pine-selected / white-bordered per the Halved guidelines.
          Theme(
            data: Halved.chipScope(context),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final id in _chips)
                  if (gameMeta(id) != null) _buildPrimaryChip(gameMeta(id)!),
                // When every game that fits is already a chip there is nothing
                // MORE to find, but the sheet still carries each game's
                // description — so it stays, under the honest name.
                _MoreGamesChip(
                  label: _allGamesFit <= _chips.length
                      ? 'All games'
                      : 'More',
                  onTap: _openAllGames,
                ),
              ],
            ),
          ),
          // The one line a solo golfer needs: who he is playing. Sits under
          // the chips because it explains all three of them at once.
          if (_isSolo) ...[
            const SizedBox(height: 6),
            Text(
              'Solo games are played against par.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ],
          // The 5–6 segment offers one game, so the line says why rather
          // than leaving a single chip to look like a filter gone wrong.
          if (_sizeFilter == kFiveOrSix &&
              _filteredCasualGames.length == 1 &&
              _filteredCasualGames.first.blurb != null) ...[
            const SizedBox(height: 6),
            Text(
              _filteredCasualGames.first.blurb!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ],
          if (_isPartial) ...[
            const SizedBox(height: 6),
            Text(
              'Nassau, Sixes, Triple Cup and match brackets are hidden — their '
              'front-9 / back-9 bets need a full 18 holes.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ],
          // Side games — overlays when the primary allows them, plus capture
          // add-ons (Spots) that ride structure-owning primaries too.
          // sideGamesFor() encodes that, so just gate on the eligible list.
          //
          // **Hidden entirely for Solo.** Every side game is a wager between
          // golfers, and a solo round has one golfer and no stake. The
          // eligible list would come back empty anyway; saying so here means
          // the section never flickers in while a primary is being chosen.
          if (!_isSolo &&
              _primaryGame != null && _eligibleSideGames.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text('Side games',
                style: Halved.body(weight: FontWeight.w700, color: Halved.deepPine)
                    .copyWith(fontSize: 17)),
            const SizedBox(height: 3),
            Text('Each settles separately and does not change how your main '
                'game is scored.',
                style: Halved.body(color: Halved.muted).copyWith(fontSize: 13)),
            const SizedBox(height: 10),
            Theme(
              data: Halved.chipScope(context),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _sideChips(),
              ),
            ),
          ],
          ], // ── end step 1

          // ── Step 2: players ──
          if (_step == 1) ...[
          if (_selectedCourse == null)
            const InlineMessage(
              text: 'Please select a course first to assign tees.',
              kind: InlineMessageKind.info,
            )
          else
            AddPlayersBody(
              me: context.read<AuthProvider>().player,
              seated: _seatedProfiles,
              seats: _seatCount,
              minSeated: _seatsNeeded,
              gameLabel:
                  _primaryGame == null ? '' : gameDisplayName(_primaryGame!),
              roster: _players,
              counts: _regularCounts,
              onAdd: (p) => _onPlayerToggle(p.id, true),
              onRemove: (p) => _onPlayerToggle(p.id, false),
              onHalvedAdded: _onHalvedAdded,
              onNewGolfer: _openNewGolfer,
              onAllGolfers: _openAllGolfers,
              onEditIndex: (p) => _editIndex(p),
              onCheckIndexes: _checkIndexes,
            ),
            const SizedBox(height: 80),
          ], // ── end step 2

          // ── Groups (Multi-Group Skins only): who shares a scorecard ──
          if (_step == _groupsStep) ...[
            ..._buildGroupsStep(),
            const SizedBox(height: 80),
          ],

          // ── Step 3: set tees (grouped by sex, with per-group bulk picker) ──
          if (_step == _teeStep) ...[
            ..._buildTeeStep(),
            const SizedBox(height: 80),
          ], // ── end step 3
        ],
      ),
      ),
    );
  }

  /// Why the groups cannot be saved yet, or null. See `utils/skins_cards.dart`.
  String? get _groupsProblem {
    final byId = {for (final p in _players) p.id: p};
    return cardsProblem(
      {
        for (final e in _playerGroups.entries)
          if (_playerTees.containsKey(e.key)) e.key: e.value,
      },
      isOnApp: (id) => byId[id]?.isOnApp ?? false,
      nameOf: (id) => byId[id]?.name ?? 'That golfer',
    );
  }

  /// Who shares a scorecard — Multi-Group Skins only.
  ///
  /// The list is `widgets/scorecard_groups.dart`: it is the one part of this
  /// screen with rules in it, and the second case Paul named — skins attached
  /// to groups that already exist — will want the same control.
  List<Widget> _buildGroupsStep() {
    final theme = Theme.of(context);
    final problem = _groupsProblem;
    return [
      Text('Who shares a scorecard?', style: theme.textTheme.titleLarge),
      const SizedBox(height: 4),
      Text(
        'Golfers in the same group play on one card, so one of them keeps the '
        'score. Everyone else scores their own. The skins pool runs across '
        'all of them either way.',
        style: theme.textTheme.bodyMedium
            ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      ),
      const SizedBox(height: 16),
      ScorecardGroups(
        players: _players.where((p) => _playerTees.containsKey(p.id)).toList(),
        groups: _playerGroups,
        onChanged: (next) => setState(() {
          _playerGroups
            ..clear()
            ..addAll(next);
        }),
      ),
      if (problem != null) ...[
        const SizedBox(height: 4),
        InlineMessage(kind: InlineMessageKind.error, text: problem),
      ],
    ];
  }

  /// The dedicated tee step: selected golfers grouped by sex, each group with a
  /// bulk "set all" picker and per-player overrides.  Suggested tees are
  /// pre-filled (by sex) when entering this step, so the guess is visible and
  /// confirmed here rather than defaulted silently during selection.
  List<Widget> _buildTeeStep() {
    final theme = Theme.of(context);
    final selected =
        _players.where((p) => _playerTees.containsKey(p.id)).toList();
    return [
      Text('Set tees', style: theme.textTheme.titleLarge),
      const SizedBox(height: 4),
      Text(
        'Confirm each golfer’s tee. We suggested one by sex — change any that '
        'don’t fit, or set a whole group at once.',
        style: theme.textTheme.bodyMedium
            ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      ),
      const SizedBox(height: 16),
      TeeAssignmentList(
        players:   selected,
        tees:      _availableTees,
        picks:     _playerTees,
        onChanged: (pid, id) => setState(() => _playerTees[pid] = id),
        subtitle:  (p) => 'Index ${p.handicapIndex}',
      ),
    ];
  }


}

/// The dashed chip at the end of the primary games: it opens the sheet and is
/// never itself selected.
class _MoreGamesChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _MoreGamesChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: CustomPaint(
          painter: const DashedRRect(
              color: Halved.cardBorder, width: 1, radius: 12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.search, size: 16, color: Halved.pine),
              const SizedBox(width: 5),
              Text(label,
                  style: Halved.body(color: Halved.pine, weight: FontWeight.w600)
                      .copyWith(fontSize: 13)),
            ]),
          ),
        ),
      );
}
