import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../api/models.dart';
import '../ui_labels.dart';
import '../game_catalog.dart';
import '../utils/round_leaderboard_route.dart';
import '../utils/side_game_routes.dart';
import '../providers/auth_provider.dart';
import '../providers/round_provider.dart';
import 'tee_times_screen.dart';
import '../widgets/round_start.dart';
import '../widgets/director_bar.dart';
import 'director_screens.dart';
import 'setup_round_players_screen.dart';
import '../widgets/solo_board.dart';
import '../widgets/cup_tally.dart';
import '../widgets/error_view.dart';
import '../widgets/game_chip.dart';
import '../widgets/round_chat_button.dart';
import '../utils/match_handicap.dart';
import '../utils/round_complete.dart';
import '../utils/primary_handicap.dart';
import '../utils/skins_pool_link.dart';
import '../theme/halved_brand.dart';

/// Handicap label for the hub. Shows the Course Handicap and, when it differs,
/// the **Playing Handicap the player actually plays to** — the strokes received
/// after the primary game's handicap allowance (e.g. Nassau at 90%) and/or a
/// mixed-par tee. e.g. "CH 20" (no adjustment) or "CH 20 · PH 18" (90% net).
///
/// [primaryHcap] is the primary game's (mode, net%) for this foursome, loaded
/// async on the hub; when null (not yet loaded, or a non-casual round) it falls
/// back to the stored WHS playing handicap (par-adjusted, no allowance). For
/// strokes-off, [groupLow] is the foursome's lowest playing handicap.
String hubHandicapLabel(Membership m,
    {(String mode, int netPercent)? primaryHcap, int? groupLow}) {
  final ch = m.courseHandicap;
  final ph = primaryHcap == null
      ? m.playingHandicap
      : effectiveMatchHandicap(
          mode:                  primaryHcap.$1,
          netPercent:            primaryHcap.$2,
          playingHandicap:       m.playingHandicap,
          lowestPlayingHandicap: groupLow,
        );
  return ch == ph ? 'CH $ch' : 'CH $ch · PH $ph';
}

class RoundScreen extends StatefulWidget {
  final int roundId;

  /// Open straight into score entry for your group (the home screen's
  /// "Back to hole N"), and come back to where you were when it closes. The
  /// round view is still one tap away: it is what the screen shows if you back
  /// out before the entry opens.
  final bool enterScores;
  const RoundScreen({super.key, required this.roundId, this.enterScores = false});

  @override
  State<RoundScreen> createState() => _RoundScreenState();
}

class _RoundScreenState extends State<RoundScreen> {
  /// Per-foursome primary-game handicap (mode, net%), loaded async so the hub
  /// can show each player's plays-to Playing Handicap (strokes after the
  /// allowance). Casual rounds only (bounded to a couple of calls); tournament
  /// rounds fall back to the WHS playing handicap.
  final Map<int, (String, int)> _fsHcap = {};
  bool _hcapLoadStarted = false;

  /// Each group's "Start / Continue" action, kept so the screen can press it
  /// for you when it was opened with [RoundScreen.enterScores].
  final Map<int, VoidCallback> _enterFor = {};
  bool _autoDone = false;
  bool _autoExit = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<RoundProvider>().loadRound(widget.roundId);
    });
  }

  /// Reload the round AND allow the per-foursome handicap params to re-fetch,
  /// so editing a game's handicap allowance (e.g. Stroke Play net %) updates the
  /// hub's plays-to PH. Used by pull-to-refresh and the config-edit return path.
  Future<void> _reloadRound() {
    _hcapLoadStarted = false;   // let _maybeLoadHcap re-fetch the fresh %
    return context.read<RoundProvider>().loadRound(widget.roundId);
  }

  /// Kick off the per-foursome primary handicap loads once, when the round
  /// first arrives. Each result updates just its foursome's chip.
  void _maybeLoadHcap(Round round) {
    if (_hcapLoadStarted || !round.isCasual) return;
    _hcapLoadStarted = true;
    final client = context.read<AuthProvider>().client;
    for (final fs in round.foursomes) {
      primaryHandicapFor(client, round, fs.id).then((hp) {
        if (mounted) setState(() => _fsHcap[fs.id] = hp);
      }).catchError((_) {/* leave the WHS fallback in place */});
    }
  }

  /// The board this round actually has.
  ///
  /// A Foursome Play round carries no round-level games, so the generic board
  /// draws empty tabs over "No championship games configured" — its own
  /// leaderboard is the one with the six team rows on it.
  ///
  /// The decision itself is `utils/round_leaderboard_route.dart`, NOT this
  /// method: the third entry point is `_CompleteRoundButton`, a separate
  /// widget that holds a round id and never had the round, so a helper
  /// private to this State could not be the one place.
  void _openLeaderboard(BuildContext context, dynamic round) {
    final r = roundLeaderboardRoute(
      roundId        : round.id,
      isTeamPlayRound: round.isTeamPlayRound == true,
      tournamentId   : round.tournamentId,
    );
    Navigator.of(context).pushNamed(r.route, arguments: r.arguments);
  }

  @override
  Widget build(BuildContext context) {
    final rp      = context.watch<RoundProvider>();
    final auth    = context.read<AuthProvider>();
    final myId    = auth.player?.id;

    final round        = rp.round;
    final isComplete   = round?.status == 'complete';
    final isInProgress = round?.status == 'in_progress';
    // Casual rounds are labelled by their game ("Round N" is a tournament
    // concept) and get an explicit Exit-to-home action instead of plain back.
    final isCasual     = (round?.isCasual ?? false) && !(round?.isCupRound ?? false);

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !isCasual,
        leading: isCasual
            ? IconButton(
                icon: const Icon(Icons.close),
                tooltip: 'Exit round',
                // Pop back to whatever launched the round (the casual list,
                // onboarding, etc.).  The hub sits directly above its
                // originating screen, so a single pop returns there — not the
                // app root (whose default view is the Tournament list).
                onPressed: () => Navigator.of(context).maybePop(),
              )
            : null,
        centerTitle: true,
        title: round == null
            ? const Text('Round')
            : _appBarTitle(round, isCasual),
        actions: [
          if (round != null)
            RoundChatButton(roundId: round.id, title: round.course.name),
          IconButton(
            icon: const Icon(Icons.bar_chart),
            tooltip: 'Leaderboard',
            onPressed: round == null
                ? null : () => _openLeaderboard(context, round),
          ),
        ],
      ),
      // The tournament director's bar; a golfer never sees it.
      // Persistent bottom bar — always visible regardless of scroll position
      bottomNavigationBar: round != null &&
              round.canManage &&
              round.tournamentId != null &&
              !round.isCupRound
          ? DirectorBar(
              active: DirectorTab.round,
              inRound: true,
              onTap: (tab) => directorGo(context, tab,
                  tournamentId: round.tournamentId!,
                  tournamentName: round.tournamentName ?? 'Tournament',
                  roundId: round.id,
                  fromDirector: false),
            )
          : round == null ? null : SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: isInProgress &&
                  !round.isCupRound &&
                  !(round.allHolesScored ||
                      (round.tournamentId != null && round.canManage))
              // Complete round only appears once 18 holes are in; before that
              // it is the director's alone.
              ? const SizedBox.shrink()
              : isInProgress
              // Closing a cup round ends it for the whole field — the TD's
              // power alone.  A player or group scorer enters their own card
              // but doesn't complete the round; casual rounds are unchanged.
              ? ((round.isCupRound && !round.canManage)
                  ? _WaitingForTdNote()
                  : _CompleteRoundButton(
                      roundId: round.id,
                      isTeamPlayRound: round.isTeamPlayRound == true,
                      tournamentId: round.tournamentId,
                      submitting: rp.submitting,
                      allScored: round.allHolesScored,
                      unscoredHoles: round.holesUnscored,
                      awaitingHoles: round.holesAwaiting,
                    ))
              : isComplete
                  ? FilledButton.icon(
                      onPressed: () => _openLeaderboard(context, round),
                      icon: const Icon(Icons.emoji_events),
                      label: const Text('Final Results'),
                    )
                  : const SizedBox.shrink(),
        ),
      ),
      body: _buildBody(context, rp, myId),
    );
  }

  /// The course (casual) or `Event · R1` (tournament), with a one-line sub:
  /// `Tue Nov 17 · Sixes · for fun`.
  Widget _appBarTitle(Round round, bool isCasual) {
    if (round.isCupRound) {
      return Text('Round ${round.roundNumber}');
    }
    final games = round.activeGames
        .map((g) => roundGameName(g, claremont: round.isClaremont))
        .take(2)
        .join(' + ');
    final stake =
        round.betUnit > 0 ? '\$${round.betUnit.formatBet()}' : 'for fun';
    final title = isCasual
        ? round.course.name
        : '${round.tournamentName ?? 'Round'} · R${round.roundNumber}';
    final sub = isCasual
        ? [dayLong(round.date), if (games.isNotEmpty) games, stake].join(' · ')
        : [round.course.name, dayLong(round.date), if (games.isNotEmpty) games]
            .join(' · ');
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Text(title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(fontWeight: FontWeight.w800)),
      Text(sub,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: Halved.muted)),
    ]);
  }

  /// One line of truth under the app bar: tees off, live, or final. Never
  /// "in progress" before a score exists.
  Widget _statusStrip(Round round, int? myId) {
    final anyScore = round.foursomes.any((f) => f.hasAnyScore);
    final golfers =
        round.foursomes.fold<int>(0, (n, f) => n + f.realPlayers.length);
    final times = [
      for (final f in round.foursomes)
        if (teeShort(f.teeTime) != null) f.teeTime!
    ]..sort();
    final multi = round.foursomes.length > 1;
    String text;
    bool live = false;
    if (round.status == 'complete') {
      text = 'Final';
    } else if (round.foursomes.isEmpty) {
      text = 'Not set up yet';
    } else if (!anyScore) {
      final first = times.isEmpty ? null : teeShort(times.first);
      text = [
        if (first != null) 'Tees off $first',
        multi ? '${round.foursomes.length} groups' : '$golfers golfers',
      ].join(' · ');
    } else {
      live = true;
      final out = round.foursomes.where((f) => f.hasAnyScore).length;
      text = multi
          ? 'Live · $out of ${round.foursomes.length} groups on the course'
          : 'Live';
    }
    final mine = round.foursomes
        .any((f) => f.isMine(myId));
    return RoundStatusStrip(
        text: text,
        live: live,
        chip: mine && round.status != 'complete' ? 'You score' : null);
  }

  /// Title for a casual round: the single game's name (e.g. "Skins"), or a
  /// generic label for multi-game combos / unknown games.
  String _casualTitle(List<String> games) {
    if (games.length == 1) {
      return gameMeta(games.first)?.displayName ?? kCasualRoundLabel;
    }
    return kCasualRoundLabel;
  }

  Widget _buildBody(BuildContext context, RoundProvider rp, int? myId) {
    if (rp.loadingRound) {
      return const Center(child: CircularProgressIndicator());
    }
    // A golfer in somebody else's event who is not in any group yet gets the
    // server's "No such round" — which means "nothing for you here yet", not
    // a fault.
    if (rp.error != null && rp.error!.toLowerCase().contains('no such round')) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.schedule, size: 40, color: Halved.muted),
            const SizedBox(height: 12),
            Text('This round isn’t set up yet',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text('The director hasn’t drawn the groups. Try again later.',
                textAlign: TextAlign.center,
                style: Halved.body(color: Halved.muted)),
            const SizedBox(height: 16),
            OutlinedButton(
                onPressed: () => rp.loadRound(widget.roundId),
                child: const Text('Check again')),
          ]),
        ),
      );
    }
    if (rp.error != null) {
      return ErrorView(
        message: rp.error!,
        onRetry: () => rp.loadRound(widget.roundId),
      );
    }
    final round = rp.round;
    if (round == null) return const SizedBox.shrink();

    _maybeLoadHcap(round);

    final isComplete = round.status == 'complete';

    // Anyone with admin privileges in this app — Django staff OR
    // account admins — gets full edit access on the round screen,
    // regardless of whether they're a member of any foursome.
    // "Can manage" = TD/organizer of THIS round (own account + admin). A
    // cross-account designated scorer gets false, so TD config is hidden.
    final canManage = round.canManage;

    final hasIrishRumble = round.activeGames.contains('irish_rumble');
    final hasBetterBall  = round.activeGames.contains('better_ball');
    final hasHotSpot     = round.activeGames.contains('hot_spot');
    final hasPinkBall    = round.activeGames.contains('pink_ball');
    final hasFortyBalls  = round.activeGames.contains('forty_balls');
    // Oakmont SWAT's teams and stake — only until the first score, because
    // saving rewrites the groups and redraws the phantom order.
    final hasSwat = round.activeGames.contains('oakmont_swat') &&
        !round.foursomes.any((f) => f.hasAnyScore);
    final hasMatchPlay   = round.activeGames.contains('match_play');
    final hasMultiSkins  = round.activeGames.contains('multi_skins');
    // The round-level Mini Singles Bracket list is only useful for a
    // multi-foursome round (set up each group's bracket from one place).  On a
    // single-foursome round it duplicates the foursome card's own "Set Up
    // Bracket" / "Edit Configuration" actions and just pushes them off-screen,
    // so hide it there.
    final showMatchPlaySetup = hasMatchPlay && round.foursomes.length > 1;
    // Stroke Play (low net) and Stableford are round-level games whose scoring
    // config (handicap mode, points table, payout) is retroactive, so they're
    // only editable BEFORE the first score is posted anywhere in the round.
    // On a single-foursome (casual) round they show as bottom buttons on the
    // foursome card instead; the "Game Setup" card is reserved for
    // multi-foursome rounds.
    final roundHasAnyScore = round.foursomes.any((f) => f.hasAnyScore);
    final multiFoursome    = round.foursomes.length > 1;
    final showLowNet = round.activeGames.contains('low_net_round') &&
        !roundHasAnyScore && multiFoursome;
    final showStableford = round.activeGames.contains('stableford') &&
        !roundHasAnyScore && multiFoursome;
    // **Every game with a Configure button has to be in this list**, or the
    // card is hidden and the button it holds is unreachable. A round playing
    // only 40 Balls is exactly that case, and it is the third time this shape
    // has bitten (the casual receipt, the edit-window button).
    // A tournament round ALWAYS has the Side games button, so the card must
    // open even when nothing is selected yet — which is the exact case it is
    // needed for: a round created with the wrong games, or none. Without
    // this the button lives inside a card its own emptiness hides, the
    // failure the comment above describes.
    final isTournamentRound = round.tournamentId != null;
    // The day bet is the FINAL round of a multi-round event and nowhere
    // else. The server answers that (RoundSerializer.is_final_round)
    // rather than the hub counting rounds, which would be a second copy
    // of the rule and would need the tournament the hub does not load.
    // And it has to be SET UP. `is_final_round` says one could live here;
    // `has_day_bet` says one does. The button is a route into an existing
    // bet's fee and prizes, so a day bet turned off on the side games screen
    // takes its button with it — a configure button for a bet nobody is
    // playing is the kind of dead entry point that gets tapped and then
    // asked about. Turning one ON is the switch's job, not this button's.
    final showDayBetSetup = round.isFinalRound && round.hasDayBet;
    final hasSetupGames  = isTournamentRound ||
        hasIrishRumble || hasBetterBall || hasHotSpot ||
        showLowNet || hasPinkBall || hasFortyBalls || hasSwat ||
        showMatchPlaySetup || showStableford;

    final hub = RefreshIndicator(
      onRefresh: _reloadRound,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        children: [
          if (round.isCupRound)
            _RoundInfoCard(round: round)
          else
            _statusStrip(round, myId),
          // A round with no groups yet (round 2 of an event, before the draw):
          // the way to set it up is right here, not two screens away.
          if (!round.isCupRound && round.foursomes.isEmpty && !isComplete) ...[
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: Halved.cardBorder)),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('This round isn’t set up yet',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text(
                        canManage
                            ? 'Choose who is playing and draw the groups.'
                            : 'The director hasn’t drawn the groups yet.',
                        style: Halved.body(color: Halved.muted)),
                    if (canManage) ...[
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        height: 50,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                              backgroundColor: Halved.brightMint,
                              foregroundColor: Halved.deepPine,
                              shape: const StadiumBorder()),
                          onPressed: () => Navigator.of(context)
                              .push(MaterialPageRoute(
                                  builder: (_) => SetupRoundPlayersScreen(
                                      roundId: widget.roundId)))
                              .then((_) => _reloadRound()),
                          child: const Text('Set up the round'),
                        ),
                      ),
                    ],
                  ]),
            ),
            const SizedBox(height: 12),
          ],
          if (hasMultiSkins && canManage) ...[
            const SizedBox(height: 12),
            Card(
              child: Column(children: [
                ListTile(
                  leading: const Icon(Icons.attach_money),
                  title: const Text('Multi-Group Skins'),
                  // Not "across all groups": in a tournament it is played by
                  // whoever is in it, which is the whole point of it there.
                  subtitle: Text(round.hasSkinsPool
                      ? 'One pool across the groups'
                      : 'Tick who is in to set it up'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).pushNamed(
                    '/multi-skins', arguments: widget.roundId,
                  ),
                ),
                // Edit the pool config + roster (add/remove players). Stays
                // available mid-round so a late golfer can be added
                // (docs/multi-skins-cross-round.md, multi-skins-mid-round-roster).
                if (!isComplete)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () => Navigator.of(context).pushNamed(
                          '/multi-skins-setup',
                          arguments: {'id': widget.roundId, 'returnToHub': true},
                        ).then((_) => _reloadRound()),
                        icon: const Icon(Icons.tune, size: 18),
                        // *Set up* before it is configured and *Edit*
                        // after. The switch and the roster are two separate
                        // moves — a TD can turn the pool on in the create
                        // wizard, before there is a field to tick.
                        label: Text(round.hasSkinsPool
                            ? 'Edit configuration'
                            : 'Set up the pool'),
                      ),
                    ),
                  ),
                // Who shares a scorecard, and the latecomer. The create flow
                // was the only place a casual round's field could be set, so
                // a pool drawn wrong could only be fixed by starting again —
                // and a golfer turning up on the first tee could not be taken
                // at all unless he was already on Halved (the pool roster
                // above seats an on-app golfer; it cannot seat a guest).
                //
                // **Casual only.** That screen re-grouping half goes through
                // `setup_round`, which deletes every foursome in the round
                // and rebuilds it — on a tournament round that is the TD's
                // DRAW, with his pairings and his tee times in it, and the
                // way to change it is Edit Groups. The pool does not need it
                // either: a tournament round already holds the whole field,
                // which is the whole reason it is only a roster here.
                if (!isComplete && !isTournamentRound)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () => Navigator.of(context).pushNamed(
                          '/round-groups', arguments: widget.roundId,
                        ).then((_) => _reloadRound()),
                        icon: const Icon(Icons.groups_outlined, size: 18),
                        label: const Text('Groups & golfers'),
                      ),
                    ),
                  ),
              ]),
            ),
          ],
          if (hasSetupGames && !isComplete && canManage && !round.isCupRound) ...[
            const SizedBox(height: 16),
            Text('Game Setup',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            _GameSetupCard(
              roundId:        widget.roundId,
              hasIrishRumble: hasIrishRumble,
              hasBetterBall : hasBetterBall,
              hasHotSpot    : hasHotSpot,
              isTournamentRound: isTournamentRound,
              showDayBetSetup: showDayBetSetup,
              onGamesChanged: _reloadRound,
              showLowNet:     showLowNet,
              hasPinkBall:    hasPinkBall,
              hasFortyBalls:  hasFortyBalls,
              hasSwat:        hasSwat,
              hasMatchPlay:   showMatchPlaySetup,
              showStableford: showStableford,
              foursomes:      round.foursomes,
            ),
          ],
          // **The tee sheet, from the Hub.** It already existed — fill
          // forward from the first group, collision warning, sorted into play
          // order — and was reachable only from the tournament card, which is
          // not where a TD stands when he is looking at the groups. Its own
          // docstring said "reached from the round hub", which was the
          // intention and never the wiring.
          //
          // Above Foursomes on purpose: it is the schedule those cards are
          // ordered by, so it reads as the heading to the list rather than an
          // afterthought under it.
          if (canManage && !isComplete && round.foursomes.length > 1) ...[
            const SizedBox(height: 12),
            Card(
              child: ListTile(
                leading: const Icon(Icons.schedule),
                title: const Text('Tee times'),
                subtitle: const Text(
                    'Set the first group and fill the rest forward'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context)
                    .push(MaterialPageRoute(
                      builder: (_) => TeeTimesScreen(
                        roundId: widget.roundId,
                        tournamentName: round.course.name,
                      ),
                    ))
                    .then((_) => _reloadRound()),
              ),
            ),
          ],
          if (round.isCupRound) ...[
            const SizedBox(height: 16),
            Text('Foursomes',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
          ],
          ...(() {
            // Your group first, then the rest in draw order.
            if (round.isCupRound || myId == null) return round.foursomes;
            final mine = [for (final f in round.foursomes) if (f.isMine(myId)) f];
            final rest = [for (final f in round.foursomes) if (!f.isMine(myId)) f];
            return [...mine, ...rest];
          })().indexed.map((e) {
                final fs = e.$2;
                final isHero = !round.isCupRound &&
                    (round.foursomes.length == 1 ||
                        fs.isMine(myId));
                // The label that opens the compact rows.
                final firstOther = !round.isCupRound &&
                    !isHero &&
                    (e.$1 == 0 ||
                        (round.foursomes
                                .where((f) =>
                                    f.isMine(myId))
                                .length ==
                            e.$1));
                // Effective game list for this foursome: union of round-level
                // games (irish_rumble, pink_ball, stableford, stroke_play —
                // shared by all foursomes) and per-foursome games (match_play,
                // nassau, skins — specific to this foursome).
                final fsGames = {
                  ...round.activeGames,
                  ...fs.activeGames,
                }.toList();
                return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  if (firstOther)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
                      child: Row(children: [
                        Expanded(
                            child: Text('OTHER GROUPS',
                                style: Halved.body(
                                    color: Halved.pine,
                                    weight: FontWeight.w800))),
                        InkWell(
                          onTap: () => _openLeaderboard(context, round),
                          child: Text('Leaderboard ›',
                              style: Halved.body(
                                  color: Halved.pine,
                                  weight: FontWeight.w700)),
                        ),
                      ]),
                    ),
                  _FoursomeCard(
                  tournamentId:    round.tournamentId,
                  foursome:        fs,
                  myPlayerId:      myId,
                  primaryGame:     round.primaryGame,
                  primaryHcap:     _fsHcap[fs.id],
                  canManage:       canManage,
                  isComplete:      isComplete,
                  isCupRound:      round.isCupRound,
                  isTeamPlayRound: round.isTeamPlayRound,
                  teamPlaySize:    round.teamPlaySize,
                  sixesActive:     fsGames.contains('sixes'),
                  // configuredGames comes from the SERVER (sixes_segments
                  // exist), so it is true for everyone.  rp.sixesIsStarted is
                  // in-memory and only ever set by THIS device running setup or
                  // loading the summary — the hub never loads it, so on its own
                  // it reads false for a second golfer, or after a restart.
                  sixesStarted:    fs.configuredGames.contains('sixes') ||
                                   rp.sixesIsStarted(fs.id),
                  roundActiveGames: round.activeGames,
                  isClaremont:     round.isClaremont,
                  allFoursomes:    round.foursomes,
                  roundId:         widget.roundId,
                  onGamesChanged:  _reloadRound,
                  onEnterScores:   _enterFor[fs.id] = () {
                    context.read<RoundProvider>().loadScorecard(fs.id);
                    // Route priority: setup screens for games that need initial
                    // configuration; otherwise go straight to universal score entry.
                    // Cup rounds are fully configured via CupRoundSetupScreen —
                    // skip all setup routing and go directly to score entry.
                    String route;
                    // Set by the ONE branch whose screen takes a map instead
                    // of a bare foursome id.
                    Map<String, Object?>? teamPlayArgs;
                    if (round.isTeamPlayRound) {
                      // Foursome Play owns its own card: one huge number for a
                      // format that ends in one ball, a row a man with the
                      // counting scores tinted for one that does not. The
                      // drive control sits on whichever formats choose a tee
                      // shot.
                      //
                      // **It sets the route like every other branch instead of
                      // pushing and returning.** It used to return early, which
                      // skipped the shared tail below — and that tail is where
                      // the round is reloaded on the way back. So the hub kept
                      // whatever it had loaded before scoring started:
                      // `hasAnyScore` stayed false and the button read
                      // `Start Match` on the 2nd hole and every hole after it.
                      // Reported from a two-man scramble, 23 Sep 2026.
                      //
                      // The server was right throughout — `has_any_score`
                      // already counts `TeamHoleScore`, because a one-ball
                      // format writes no per-golfer row at all. The hub was
                      // simply never asking it again.
                      route = '/team-play-score';
                      teamPlayArgs = {
                        'foursomeId'  : fs.id,
                        'teamName'    : fs.name.isEmpty
                            ? 'Group ${fs.groupNumber}' : fs.name,
                        'colour'      : '',
                        'roundId'     : round.id,
                        'tournamentId': round.tournamentId,
                      };
                    } else if (round.isCupRound &&
                        fs.configuredGames.contains('quota_nassau')) {
                      // Quota Nassau cup foursomes use the dedicated gross-only
                      // entry screen — not the universal score entry.
                      route = '/quota-nassau';
                    } else if (round.isCupRound &&
                        fs.configuredGames.contains('nassau')) {
                      // Four Ball (Nassau) cup foursomes use the Nassau screen
                      // so phantom donor info, HC, and donor-score row are shown.
                      route = '/nassau';
                    } else if (round.isCupRound) {
                      route = '/score-entry';
                    } else if (fsGames.contains('three_person_match') &&
                        !fs.configuredGames.contains('three_person_match')) {
                      // Legacy: rounds created with the old standalone
                      // three_person_match slug.  New rounds use match_play
                      // and auto-dispatch via the branch below.
                      route = '/three-person-match-setup';
                    } else if (fsGames.contains('match_play') &&
                        !fs.configuredGames.contains('match_play') &&
                        !fs.configuredGames.contains('three_person_match')) {
                      // Match Play is a single tournament-wide pick that
                      // auto-dispatches by foursome size: 3-player groups
                      // play Three-Person Match (Points 5-3-1 → 1v1 final);
                      // 4-player groups play the single-elimination bracket
                      // (semis 1–9, Final + 3rd-place 10–18).
                      final realCount = fs.realPlayers.length;
                      route = realCount == 3
                          ? '/three-person-match-setup'
                          : '/match-play-setup';
                    } else if (fsGames.contains('pink_ball') &&
                        round.scoringGame == null &&
                        !fsGames.contains('low_net_round') &&
                        !fsGames.contains('stableford')) {
                      // Pink ball gets its own dedicated screen — unless the
                      // round is scored on Stroke Play or Stableford, which
                      // enter on the shared screen with the ball's badge and
                      // lost-ball switch on their tray, and the rotation
                      // sheet opened from there.
                      // The pink ball screen loads and displays match play
                      // status when match play is also active.
                      route = '/pink-ball';
                    } else if (fsGames.contains('sixes') &&
                        !fs.configuredGames.contains('sixes') &&
                        !rp.sixesIsStarted(fs.id)) {
                      // Sixes needs team / segment setup first.
                      //
                      // Asked of the SERVER first, like every other game on
                      // this screen.  `rp.sixesIsStarted` is a per-device
                      // in-memory set written only by running setup or by
                      // loadSixes — and the hub calls neither, so relying on it
                      // alone sent a second golfer (or anyone who had restarted
                      // the app) into the team picker on a match already being
                      // played.  It stays as an OR so the moment right after
                      // setup still routes correctly, before the hub reloads.
                      route = '/sixes-setup';
                    } else if (fsGames.contains('points_531') &&
                        !fs.configuredGames.contains('points_531')) {
                      // Points 531 needs handicap config.
                      route = '/points-531-setup';
                    } else if (fsGames.contains('triple_nassau')) {
                      // Triple Nassau: setup first, then its dedicated play
                      // screen (per-match dots + outcomes + 3×3 + Call Press).
                      route = fs.configuredGames.contains('triple_nassau')
                          ? '/triple-nassau'
                          : '/triple-nassau-setup';
                    } else if (fsGames.contains('nassau') &&
                        resolvePrimary(round.primaryGame, fsGames) == 'nassau' &&
                        !fs.configuredGames.contains('nassau')) {
                      // Nassau AS PRIMARY needs team + handicap config before
                      // scoring. As a subset SIDE game it's configured from the
                      // hub ("Set up Nassau") and never gates Enter Scores
                      // (docs/parallel-games.md).
                      route = '/nassau-setup';
                    } else if (fsGames.contains('match_18') &&
                        resolvePrimary(round.primaryGame, fsGames) == 'match_18' &&
                        !fs.configuredGames.contains('match_18')) {
                      // Singles Match AS PRIMARY needs its 1-v-1 + handicap
                      // config before scoring; as a side game it's set up from
                      // the hub and never gates Enter Scores.
                      route = '/nassau-setup-18';
                    } else if (fsGames.contains('nassau_nine') &&
                        !fs.configuredGames.contains('nassau_nine')) {
                      // Nassau Nine: same team + handicap setup as Nassau.
                      route = '/nassau-nine-setup';
                    } else if (fsGames.contains('vegas') &&
                        !fs.configuredGames.contains('vegas')) {
                      // Vegas needs team assignment + options.
                      route = '/vegas-setup';
                    } else if (fsGames.contains('annandale_friday') &&
                        !fs.configuredGames.contains('annandale_friday')) {
                      // Annandale Friday needs its teams before a score can
                      // mean anything; once set it scores on the shared screen.
                      route = '/annandale-friday-setup';
                    } else if ((fsGames.contains('scramble_match') &&
                            !fs.configuredGames.contains('scramble_match')) ||
                        (fsGames.contains('alternate_shot_match') &&
                            !fs.configuredGames
                                .contains('alternate_shot_match'))) {
                      route = '/fourball-setup';
                    } else if (fsGames.contains('wolf_hammer') &&
                        !fs.configuredGames.contains('wolf_hammer')) {
                      // Needs the Wolf order, the dot value and the junk.
                      route = '/wolf-hammer-setup';
                    } else if (fsGames.contains('six_point_scotch') &&
                        !fs.configuredGames.contains('six_point_scotch')) {
                      // Needs the two sides, the handicap and the stake.
                      route = '/six-point-scotch-setup';
                    } else if (fsGames.contains('fourball') &&
                        !fs.configuredGames.contains('fourball')) {
                      // Fourball needs team assignment + handicap + stake.
                      route = '/fourball-setup';
                    } else if (fsGames.contains('skins') &&
                        resolvePrimary(round.primaryGame, fsGames) == 'skins' &&
                        !fs.configuredGames.contains('skins')) {
                      // Skins as the PRIMARY needs handicap + carryover config
                      // before scoring. As a side game it's configured from the
                      // hub and never gates Enter Scores.
                      route = '/skins-setup';
                    } else if (fsGames.contains('wolf') &&
                        !fs.configuredGames.contains('wolf')) {
                      // Wolf needs handicap + rotation + point config.
                      route = '/wolf-setup';
                    } else if (fsGames.contains('wolf')) {
                      // Configured Wolf owns its own per-hole decision +
                      // score-entry screen.
                      route = '/wolf';
                    } else if (fsGames.contains('rabbit') &&
                        !fs.configuredGames.contains('rabbit')) {
                      // Rabbit needs handicap + mode + segment config.
                      route = '/rabbit-setup';
                    } else if (fsGames.contains('rabbit')) {
                      // Configured Rabbit owns its own score-entry screen.
                      route = '/rabbit';
                    } else if (fsGames.contains('survivor') &&
                        !fs.configuredGames.contains('survivor')) {
                      // Survivor needs its handicap picked before play.
                      route = '/survivor-setup';
                    } else if (fsGames.contains('survivor')) {
                      // Configured Survivor owns its own score-entry screen.
                      route = '/survivor';
                    } else if (fsGames.contains('banker') &&
                        !fs.configuredGames.contains('banker')) {
                      // Banker needs the band, the first banker and the
                      // action rules before a hole can be declared.
                      route = '/banker-setup';
                    } else if (fsGames.contains('banker')) {
                      // **Score entry, like the hole after it.** The bets
                      // are a card above the golfers there now, and the
                      // tray's forward button stays on that screen — so a
                      // hub that opened the old `/banker` board put a group
                      // on one screen for the first hole and another for
                      // the rest (Paul, 10 Nov 2026: "you get to 2
                      // different screens").
                      route = '/score-entry';
                    } else if (fsGames.contains('sequoya_threes') &&
                        !fs.configuredGames.contains('sequoya_threes')) {
                      // Sequoya 3s needs match 1's pairing before play — the
                      // other five matches derive from it.
                      route = '/sequoya-threes-setup';
                    } else if (fsGames.contains('sequoya_threes')) {
                      // The pairing rotates every third hole, so it owns its
                      // own entry screen.
                      route = '/sequoya-threes';
                    } else if (fsGames.contains('triple_cup') &&
                        !fs.configuredGames.contains('triple_cup')) {
                      // Triple Cup needs team assignment + handicap config.
                      route = '/triple-cup-setup';
                    } else if (fsGames.contains('triple_cup')) {
                      // Configured Triple Cup → straight to score entry (same as
                      // every other game).  (The standalone cup-standings screen
                      // /triple-cup is no longer linked — the leaderboard's Cup
                      // Detail tab shows per-group standings inline.)
                      route = '/score-entry';
                    } else {
                      // Everything configured (or no setup required) →
                      // universal score entry.
                      route = '/score-entry';
                    }
                    // **A finished round never opens a setup screen.**
                    //
                    // Reported from a completed Sixes match: "View Scorecard"
                    // landed on the team-picker slot machine. Fourteen branches
                    // above can choose a `*-setup` route, and not one of them
                    // knows the round is over — they all ask only whether the
                    // game is configured. On a live round that is right: an
                    // unconfigured game has to be set up before it can be
                    // scored. On a finished one there is nothing to set up, the
                    // button says View Scorecard, and drawing teams for a match
                    // that has already been played and settled is the one thing
                    // it must not offer.
                    //
                    // Guarded HERE rather than in each branch on purpose: the
                    // next game added will get a branch of its own, and it will
                    // be written the same way as the other fourteen.
                    // `contains`, not `endsWith`: `/nassau-setup-18` ends in
                    // its hole count, and a suffix test let the Singles Match
                    // picker through on a finished round. No play route
                    // contains `-setup`, so this cannot over-match.
                    if (isComplete && route.contains('-setup')) {
                      // The gross card, which is what the button promises. Not
                      // the game's own screen: the only way to reach a setup
                      // route is for the game to be unconfigured, and an
                      // unconfigured game has nothing of its own to show.
                      route = '/score-entry';
                    }

                    // Build richer arguments for match-play-setup so it can
                    // offer "copy to all" and "copy to peers" actions.
                    final Object routeArgs;
                    if (teamPlayArgs != null) {
                      routeArgs = teamPlayArgs;
                    } else if (route == '/match-play-setup') {
                      final allIds = round.foursomes
                          .map((f) => f.id)
                          .toList();
                      final peerIds = round.foursomes
                          .where((f) =>
                              f.id != fs.id &&
                              f.realPlayers.length == fs.realPlayers.length)
                          .map((f) => f.id)
                          .toList();
                      routeArgs = {
                        'foursomeId'     : fs.id,
                        'allMatchPlayIds': allIds,
                        'peerIds'        : peerIds,
                      };
                    } else {
                      routeArgs = fs.id;
                    }
                    Navigator.of(context)
                        .pushNamed(route, arguments: routeArgs)
                        // Refresh the round on return so the foursome's
                        // hasAnyScore (and any other server-computed
                        // flag) reflects whatever happened during
                        // scoring — keeps "Edit Tee Boxes" from
                        // lingering on stale state.
                        .then((_) {
                      if (mounted) rp.loadRound(widget.roundId);
                      // Opened from the home screen: back goes home, not to a
                      // settings page nobody asked for.
                      if (mounted && _autoExit) {
                        _autoExit = false;
                        Navigator.of(context).maybePop();
                      }
                    });
                  },
                )]);
              }),
          if (round.canManage &&
              round.tournamentId != null &&
              !round.isCupRound &&
              round.status == 'in_progress') ...[
            const SizedBox(height: 12),
            _CompleteRoundButton(
              roundId: round.id,
              isTeamPlayRound: round.isTeamPlayRound == true,
              tournamentId: round.tournamentId,
              submitting: rp.submitting,
              allScored: round.allHolesScored,
              unscoredHoles: round.holesUnscored,
              awaitingHoles: round.holesAwaiting,
            ),
          ],
        ],
      ),
    );

    // Straight into score entry: press the group's button once the hub has
    // built (so the action exists), with the hub hidden meanwhile.
    if (widget.enterScores && !_autoDone) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _autoDone) return;
        _autoDone = true;
        final mine = round.foursomes.firstWhere(
            (f) => f.isMine(myId),
            orElse: () => round.foursomes.first);
        final go = _enterFor[mine.id];
        if (go == null) {
          setState(() {});
          return;
        }
        _autoExit = true;
        go();
        setState(() {});
      });
      return Opacity(opacity: 0, child: hub);
    }
    return hub;
  }
}

class _RoundInfoCard extends StatelessWidget {
  final Round round;
  const _RoundInfoCard({required this.round});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(round.course.name,
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text(round.date, style: theme.textTheme.bodySmall),
          const SizedBox(height: 8),
          Row(children: [
            GameChip(
                label: round.status.replaceAll('_', ' ').toUpperCase(),
                filled: true),
            if (!round.isCupRound) ...[
              const SizedBox(width: 8),
              Text('\$${round.betUnit.formatBet()} / unit',
                  style: theme.textTheme.bodySmall),
            ],
          ]),
          if (round.activeGames.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: round.activeGames
                  .map((g) => GameChip(gameId: g))
                  .toList(),
            ),
          ],
          // Live cup tally + clinch bar on the header the player is already on.
          if (round.isCupRound && round.tournamentId != null)
            CupTallyLoader(
              tournamentId: round.tournamentId!,
              padding: const EdgeInsets.only(top: 12),
            ),
        ]),
      ),
    );
  }

  String _gameLabel(String g) => gameDisplayName(g);
}

// ---------------------------------------------------------------------------
// Game Setup card — surfaces Irish Rumble / Stroke Play config buttons
// ---------------------------------------------------------------------------

class _GameSetupCard extends StatelessWidget {
  final int            roundId;
  final bool           hasIrishRumble;
  final bool           hasBetterBall;
  final bool           hasHotSpot;
  /// Side games are per ROUND, but only a tournament round picks them
  /// here — a casual round's are chosen when it is created.
  final bool           isTournamentRound;
  final bool           showDayBetSetup;
  final VoidCallback?  onGamesChanged;
  final bool           showLowNet;
  final bool           hasPinkBall;
  final bool           hasFortyBalls;
  final bool           hasSwat;
  final bool           hasMatchPlay;
  final bool           showStableford;
  final List<Foursome> foursomes;

  const _GameSetupCard({
    required this.roundId,
    required this.hasIrishRumble,
    required this.hasBetterBall,
    required this.hasHotSpot,
    required this.isTournamentRound,
    required this.showDayBetSetup,
    this.onGamesChanged,
    required this.showLowNet,
    required this.hasPinkBall,
    required this.hasFortyBalls,
    required this.hasSwat,
    required this.hasMatchPlay,
    required this.showStableford,
    required this.foursomes,
  });

  @override
  Widget build(BuildContext context) {
    // For match play, only list foursomes that haven't been configured yet.
    // Exclude 3-player foursomes that play Three-Person Match (5-3-1) instead —
    // their three_person_match config satisfies setup even without a bracket.
    final pendingMatchPlay = hasMatchPlay
        ? foursomes.where((fs) =>
            !fs.configuredGames.contains('match_play') &&
            !fs.configuredGames.contains('three_person_match')
          ).toList()
        : <Foursome>[];

    final theme = Theme.of(context);
    // Spacer helpers: only add gaps between sections that are actually present
    // Better Ball and Irish Rumble occupy one slot — a round runs one of
    // them — so they share every spacer below rather than each adding one.
    final hasGroupBoard   = hasIrishRumble || hasBetterBall || hasHotSpot;
    final beforeLowNet    = hasGroupBoard;
    final beforeStableford = hasGroupBoard || showLowNet;
    final beforeFortyBalls = hasGroupBoard || showLowNet || showStableford;
    final beforePinkBall  = hasGroupBoard || showLowNet || showStableford
                            || hasFortyBalls;
    final beforeMatchPlay = hasGroupBoard || showLowNet || showStableford ||
        hasPinkBall;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // **Which side games this round plays.** They belong to the
            // ROUND and a tournament's rounds often play different ones;
            // round 1's were set once inside the create wizard and then
            // unreachable. First in the card because it decides what the
            // rest of the card contains.
            if (isTournamentRound) ...[
              OutlinedButton.icon(
                onPressed: () async {
                  final changed = await Navigator.of(context).pushNamed(
                      '/round-side-games', arguments: roundId);
                  if (changed == true) onGamesChanged?.call();
                },
                icon: const Icon(Icons.tune, size: 18),
                label: const Text('Side games'),
              ),
              const SizedBox(height: 8),
            ],
            if (hasIrishRumble)
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context)
                    .pushNamed('/irish-rumble-setup', arguments: roundId),
                icon: const Icon(Icons.tune, size: 18),
                label: const Text('Configure Irish Rumble'),
              ),
            if (hasBetterBall)
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context)
                    .pushNamed('/better-ball-setup', arguments: roundId),
                icon: const Icon(Icons.tune, size: 18),
                label: const Text('Configure Better Ball'),
              ),
            if (hasHotSpot)
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context)
                    .pushNamed('/hot-spot-setup', arguments: roundId),
                icon: const Icon(Icons.tune, size: 18),
                label: const Text('Configure Hot Seat'),
              ),
            // The day bet's SWITCH is on the side games screen, with the
            // other side games, because that is where a TD looks for one.
            // This is the route to its fee and prizes, so it appears only
            // when there is a day bet to configure — and reads like the
            // other configure buttons rather than naming the game alone,
            // which gave no clue what tapping it would do.
            if (showDayBetSetup) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context)
                    .pushNamed('/day-bet-setup', arguments: roundId),
                icon: const Icon(Icons.payments_outlined, size: 18),
                label: const Text('Configure Day bet'),
              ),
            ],
            if (showLowNet) ...[
              if (beforeLowNet) const SizedBox(height: 8),
              OutlinedButton.icon(
                // returnToHub: pops back to this launch page on save.
                onPressed: () => Navigator.of(context).pushNamed(
                    '/low-net-setup',
                    arguments: {'id': roundId, 'returnToHub': true}),
                icon: const Icon(Icons.tune, size: 18),
                label: const Text('Edit Stroke Play'),
              ),
            ],
            if (showStableford) ...[
              if (beforeStableford) const SizedBox(height: 8),
              OutlinedButton.icon(
                // returnToHub: pops back to this launch page on save.
                onPressed: () => Navigator.of(context).pushNamed(
                    '/stableford-setup',
                    arguments: {'id': roundId, 'returnToHub': true}),
                icon: const Icon(Icons.tune, size: 18),
                label: const Text('Edit Stableford'),
              ),
            ],
            if (hasSwat) ...[
              if (beforeFortyBalls) const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  final saved = await Navigator.of(context)
                      .pushNamed('/swat-teams', arguments: roundId);
                  if (saved == true) onGamesChanged?.call();
                },
                icon: const Icon(Icons.groups_outlined, size: 18),
                label: const Text('Edit SWAT teams'),
              ),
            ],
            if (hasFortyBalls) ...[
              if (beforeFortyBalls) const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context)
                    .pushNamed('/forty-balls-setup', arguments: roundId),
                icon: const Icon(Icons.tune, size: 18),
                label: const Text('Configure 40 Balls'),
              ),
            ],
            if (hasPinkBall) ...[
              if (beforePinkBall) const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context)
                    .pushNamed('/pink-ball-setup', arguments: roundId),
                icon: const Icon(Icons.tune, size: 18),
                label: const Text('Configure Pink Ball'),
              ),
            ],
            if (hasMatchPlay) ...[
              if (beforeMatchPlay) const SizedBox(height: 8),
              // Section header
              Row(children: [
                const Icon(Icons.sports_golf, size: 16),
                const SizedBox(width: 6),
                Text('Mini Singles Brackets',
                    style: theme.textTheme.labelLarge
                        ?.copyWith(fontWeight: FontWeight.bold)),
              ]),
              const SizedBox(height: 4),
              if (pendingMatchPlay.isEmpty)
                // All foursomes configured
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    Icon(Icons.check_circle_outline,
                        size: 16, color: theme.colorScheme.primary),
                    const SizedBox(width: 6),
                    Text('All brackets set up',
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: theme.colorScheme.primary)),
                  ]),
                )
              else ...[
                Text(
                  'Set up one bracket per group:',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 6),
                // One button per unconfigured foursome
                ...pendingMatchPlay.map((fs) {
                  // Match Play auto-dispatches by group size: 3-player
                  // foursomes get Three-Person Match (Points 5-3-1 →
                  // 1v1 final); 4-player foursomes get the single-elim
                  // bracket.  Route the Set Up button to whichever setup
                  // screen owns this group's variant.
                  final realCount = fs.realPlayers.length;
                  final isThreesome = realCount == 3;
                  final allIds = foursomes.map((f) => f.id).toList();
                  final peerIds = foursomes
                      .where((f) =>
                          f.id != fs.id &&
                          f.realPlayers.length == fs.realPlayers.length)
                      .map((f) => f.id)
                      .toList();
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).pushNamed(
                        isThreesome
                            ? '/three-person-match-setup'
                            : '/match-play-setup',
                        arguments: isThreesome
                            ? fs.id
                            : {
                                'foursomeId'     : fs.id,
                                'allMatchPlayIds': allIds,
                                'peerIds'        : peerIds,
                              },
                      ),
                      icon:  const Icon(Icons.tune, size: 18),
                      label: Text('Set Up ${fs.label}'),
                    ),
                  );
                }),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Complete Round button with confirmation dialog
// ---------------------------------------------------------------------------

/// Shown in place of the Complete-Round button to a cup player / scorer — the
/// round is closed by the tournament director, not by whoever enters a card.
class _WaitingForTdNote extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      Icon(Icons.lock_clock_outlined, size: 16,
          color: theme.colorScheme.onSurfaceVariant),
      const SizedBox(width: 8),
      Flexible(
        child: Text('The tournament director completes this round.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ),
    ]);
  }
}

class _CompleteRoundButton extends StatelessWidget {
  final int roundId;
  /// Where this round's board lives, for the push after it closes. Carried
  /// rather than looked up because this widget never holds the round — which
  /// is exactly why it used to push `/leaderboard` by hand and land a
  /// finished Foursome Play round on "No championship games configured."
  final bool isTeamPlayRound;
  final int? tournamentId;
  final bool submitting;
  /// True when every expected hole has a score — drives prominence + the
  /// "not all holes scored" warning in the confirm dialog.
  final bool allScored;
  /// Holes with no score at all — named in the warning, not counted, so a
  /// golfer can check it rather than take it on trust.
  final List<int> unscoredHoles;
  /// Holes waiting on one golfer. The server completes a round on hole
  /// coverage, so these block nothing — but the group wants to know before
  /// locking, and score entry has always warned about them. The hub did
  /// not, which is how the two screens came to give opposite answers about
  /// one round.
  final List<int> awaitingHoles;

  const _CompleteRoundButton({
    required this.roundId,
    required this.isTeamPlayRound,
    required this.tournamentId,
    required this.submitting,
    this.allScored = true,
    this.unscoredHoles = const [],
    this.awaitingHoles = const [],
  });

  Future<void> _confirm(BuildContext context) async {
    // **The SHARED dialog**, not a second copy of it. The hub had its own,
    // which is how one round came to be described two ways: score entry
    // warned about holes missing a golfer and the hub said nothing, because
    // it read the server's hole-COVERAGE flag and that flag is deliberately
    // lenient (an alt-shot hole only ever has one partner posting).
    //
    final ok = await confirmCompleteRound(
      context,
      unscoredHoles: unscoredHoles,
      awaitingHoles: awaitingHoles,
    );
    if (!ok || !context.mounted) return;

    // **The SHARED completion**, which is what offers the TD the force when
    // groups have not finished. This button used to post a plain complete and
    // then navigate on any non-null response — so on a fourteen-group
    // scramble the tap looked like it worked while the round stayed open.
    // The force had been built in `score_entry_screen`, which a Foursome Play
    // round never opens.
    final lb = await completeRoundOrOfferForce(context, roundId: roundId);
    if (lb == null || !context.mounted) return;

    final r = roundLeaderboardRoute(
      roundId        : roundId,
      isTeamPlayRound: isTeamPlayRound,
      tournamentId   : tournamentId,
    );
    Navigator.of(context).pushNamed(r.route, arguments: r.arguments);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final icon = submitting
        ? SizedBox(
            width: 16, height: 16,
            child: CircularProgressIndicator(
                strokeWidth: 2,
                color: allScored
                    ? theme.colorScheme.onTertiary
                    : theme.colorScheme.primary))
        : const Icon(Icons.flag_rounded);
    final label = Text(submitting ? 'Completing…' : 'Complete Round');

    // Fully scored → prominent filled button.  Otherwise keep it understated
    // (outlined) so it doesn't read as the expected next step mid-round.
    return SizedBox(
      width: double.infinity,
      child: allScored
          ? FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: theme.colorScheme.tertiary,
                foregroundColor: theme.colorScheme.onTertiary,
              ),
              onPressed: submitting ? null : () => _confirm(context),
              icon: icon,
              label: label,
            )
          : OutlinedButton.icon(
              onPressed: submitting ? null : () => _confirm(context),
              icon: icon,
              label: label,
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// Foursome card
// ---------------------------------------------------------------------------

/// Maps a foursome's configured game to its setup screen for the launch
/// page's "Edit Configuration" action (opened in returnToHub edit mode, so it
/// pre-fills the saved settings and returns here on save).  Returns
/// (null, null) when no editable game is configured yet — extended per game
/// as each setup screen gains edit-mode support.
/// Round-level casual games (Stroke Play, Stableford) that support edit mode,
/// as (route, label) pairs.  On a single-foursome casual round these render as
/// bottom buttons on the foursome card so the hub matches the per-foursome
/// games (no separate "Game Setup" section).  Their setup screens take the
/// round id.
List<(String, String)> _roundLevelEditTargets(
    List<String> roundActiveGames, Set<String> configuredGames) {
  final out = <(String, String)>[];
  String label(String key, String name) =>
      configuredGames.contains(key) ? 'Edit $name' : 'Set up $name';
  if (roundActiveGames.contains('low_net_round')) {
    out.add(('/low-net-setup', label('low_net_round', 'Stroke Play')));
  }
  if (roundActiveGames.contains('stableford')) {
    out.add(('/stableford-setup', label('stableford', 'Stableford')));
  }
  if (roundActiveGames.contains('tilt')) {
    out.add(('/tilt-setup', label('tilt', 'Tilt')));
  }
  // **Not Multi-Group Skins.** It has its own card at the top of the hub,
  // and this list only renders on a single-foursome round — a pool never is
  // one, so an entry here would have been a button nobody could reach.
  // Solo is round-level too, and it needed saying: without this the hub had
  // no way back into the one setting a solo round has, so an allowance typed
  // on the 1st tee was the allowance for the round.
  //
  // The variant is NOT passed in the args — the screen reads the stored one,
  // because a route that defaulted it would open a Nassau round titled Stroke
  // Play and SAVE that, silently changing the game.
  final soloVariant = soloVariantOf(roundActiveGames);
  if (soloVariant != null) {
    final key = 'solo_$soloVariant';
    out.add(('/solo-setup', label(key, soloGameName(soloVariant))));
  }
  return out;
}

/// Hub "Add side game" flow: pick an eligible side game, append it to the
/// round's active_games, then open its setup (returnToHub) to configure it.
Future<void> _showAddSideGameSheet(
  BuildContext context,
  List<GameMeta> eligible,
  int foursomeId,
  int roundId,
  VoidCallback onGamesChanged,
) async {
  final pick = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (_) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('Add a side game',
                style: Theme.of(context).textTheme.titleMedium),
          ),
        ),
        // Scrollable so a long eligible list never overflows the capped sheet
        // height on a small screen.
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 8),
            children: [
              for (final m in eligible)
                ListTile(
                  leading: const Icon(Icons.flag_outlined),
                  title: Text(m.displayName),
                  onTap: () => Navigator.of(context).pop(m.id),
                ),
            ],
          ),
        ),
      ]),
    ),
  );
  if (pick == null) return;
  // match_18 (Singles Match) now persists as its own slug so it can ride
  // alongside a team Nassau.
  try {
    await context.read<AuthProvider>().client.addSideGame(roundId, pick);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not add game: $e')));
    }
    return;
  }
  onGamesChanged();
  if (!context.mounted) return;
  final target = sideGameSetupRoute(pick, foursomeId, roundId);
  if (target != null) {
    Navigator.of(context)
        .pushNamed(target.$1, arguments: target.$2)
        .then((_) => onGamesChanged());
  }
}

(String?, Object?) _editConfigTarget(
    Set<String> fsGames, Foursome fs, String? primaryGame) {
  // Match play (Mini Singles Bracket) auto-dispatches by group size; route to
  // whichever variant is configured so the seeds/bracket can be re-edited
  // before scoring starts.
  if (fsGames.contains('match_play') ||
      fsGames.contains('three_person_match')) {
    if (fs.configuredGames.contains('three_person_match')) {
      return ('/three-person-match-setup', {'id': fs.id, 'returnToHub': true});
    }
    if (fs.configuredGames.contains('match_play')) {
      return ('/match-play-setup', {'id': fs.id, 'returnToHub': true});
    }
  }
  // Per-foursome casual games whose setup screen supports edit mode.  Keyed on
  // configured_games so the button only shows once a game actually exists.
  // (Round-level games — low net, stableford, multi-skins — and bracket games
  // — match play — are configured elsewhere and excluded here.)
  const routes = {
    'skins':      '/skins-setup',
    'nassau':     '/nassau-setup',
    'match_18':   '/nassau-setup-18',
    'nassau_nine':'/nassau-nine-setup',
    'points_531': '/points-531-setup',
    'vegas':      '/vegas-setup',
    'fourball':   '/fourball-setup',
    'scramble_match':       '/fourball-setup',
    'alternate_shot_match': '/fourball-setup',
    'annandale_friday': '/annandale-friday-setup',
    'six_point_scotch': '/six-point-scotch-setup',
    'wolf_hammer': '/wolf-hammer-setup',
    'wolf':       '/wolf-setup',
    'rabbit':     '/rabbit-setup',
    'survivor':   '/survivor-setup',
    'banker':     '/banker-setup',
    'sequoya_threes': '/sequoya-threes-setup',
    'triple_cup': '/triple-cup-setup',
    'sixes':      '/sixes-setup',
  };
  // "Edit Configuration" targets the PRIMARY game only; side games get their
  // own buttons (see _sideGamePerFoursomeTargets).  Shown even before the game
  // is configured — the setup screen creates it on first save — so a game that
  // needs team assignment (e.g. 4-player Nassau / Vegas / Fourball, which isn't
  // auto-configured like a 1-v-1 Nassau) still gets a config affordance at the
  // hub instead of it being reachable only through "Enter Scores".
  final primary = resolvePrimary(primaryGame, fsGames);
  if (primary != null && routes.containsKey(primary)) {
    return (routes[primary]!, {'id': fs.id, 'returnToHub': true});
  }
  return (null, null);
}

/// Per-foursome SIDE games that need their own setup button on the foursome
/// card (the primary uses "Edit Configuration"; round-level side games like
/// Stableford use _roundLevelEditTargets). Skins is the only per-foursome side
/// game today. Shown whether or not it's been configured yet, since side-game
/// Skins no longer gets configured via Enter Scores.
List<(String, String)> _sideGamePerFoursomeTargets(
    Set<String> fsGames, String? primaryGame, Set<String> configuredGames) {
  final out = <(String, String)>[];
  // "Set up X" until the game has actually been configured, then "Edit X".
  String label(String key, String name) =>
      configuredGames.contains(key) ? 'Edit $name' : 'Set up $name';
  if (fsGames.contains('skins') &&
      resolvePrimary(primaryGame, fsGames) != 'skins') {
    out.add(('/skins-setup', label('skins', 'Skins')));
  }
  // A subset Nassau riding as a side game (docs/parallel-games.md) is configured
  // from the hub so Enter Scores stays on the primary.
  if (fsGames.contains('nassau') &&
      resolvePrimary(primaryGame, fsGames) != 'nassau') {
    out.add(('/nassau-setup', label('nassau', 'Nassau')));
  }
  // A Singles Match riding alongside a team Nassau (the "Larry case") — its own
  // setup so both matches coexist.
  if (fsGames.contains('match_18') &&
      resolvePrimary(primaryGame, fsGames) != 'match_18') {
    out.add(('/nassau-setup-18', label('match_18', 'Singles Match')));
  }
  // Spots is always a side game (capture add-on) — gets its own setup button.
  if (fsGames.contains('spots')) {
    out.add(('/spots-setup', label('spots', 'Spots')));
  }
  // Poker Golf is always a side game (a version of Spots).
  if (fsGames.contains('poker_golf')) {
    out.add(('/poker-golf-setup', label('poker_golf', 'Poker Golf')));
  }
  // Honors is always a side game (derived overlay) — gets its own setup button.
  if (fsGames.contains('honors')) {
    out.add(('/honors-setup', label('honors', 'Honors')));
  }
  return out;
}

class _FoursomeCard extends StatelessWidget {
  final Foursome     foursome;
  final int?         myPlayerId;
  /// True when the logged-in user is admin/staff (no linked player).
  /// Admins can enter scores for any foursome and see game-setup controls.
  final bool         canManage;
  final bool         isComplete;
  final bool         isCupRound;
  /// Team Play: the group IS the team, so it can carry a team name. The
  /// wizard deliberately does not ask for one — teams name themselves here,
  /// once the men who are actually playing have turned up.
  final bool         isTeamPlayRound;
  /// Four or two, when this is a Team Play round. A pair is renamed with
  /// different words, and clearing its name gives back the two surnames.
  final int?         teamPlaySize;
  final bool         sixesActive;
  final bool         sixesStarted;
  final List<String> roundActiveGames;

  /// The round's Nassau is Claremont — named so on the card.
  final bool isClaremont;
  /// The round's stored PRIMARY game (null = derive). Makes the config buttons
  /// target the user's actual pick rather than the derived one.
  final String? primaryGame;
  /// This foursome's primary-game handicap (mode, net%), loaded async. Null
  /// until loaded (or non-casual) → the player rows show the WHS playing
  /// handicap; once present they show the plays-to Playing Handicap.
  final (String, int)? primaryHcap;
  /// Round-wide foursome list so the TD move/swap actions can list
  /// other groups as targets.  Includes the current foursome — the
  /// menu filters it out at render time.
  final List<Foursome> allFoursomes;
  final int            roundId;
  final int?           tournamentId;
  final VoidCallback onEnterScores;
  final VoidCallback onGamesChanged;

  const _FoursomeCard({
    required this.foursome,
    required this.myPlayerId,
    required this.canManage,
    required this.isComplete,
    required this.isCupRound,
    required this.isTeamPlayRound,
    this.teamPlaySize,
    required this.sixesActive,
    required this.sixesStarted,
    required this.roundActiveGames,
    this.isClaremont = false,
    this.primaryGame,
    this.primaryHcap,
    required this.allFoursomes,
    required this.roundId,
    this.tournamentId,
    required this.onEnterScores,
    required this.onGamesChanged,
  });

  // Games that make sense to toggle per-foursome (excludes round-level-only games)
  static const _perFoursomeGames = {
    'skins', 'sixes', 'nassau', 'match_play', 'points_531', 'wolf', 'rabbit',
    'survivor', 'sequoya_threes', 'banker',
    'irish_rumble', 'better_ball', 'pink_ball',
  };

  /// Team chip: the side's colour + its initial, so team membership survives
  /// greyscale and print (the signal a name-tint loses for a colour-blind
  /// reader).  Initial from the team name, falling back to the colour name.
  Widget _teamChip(ThemeData theme, String? teamName, Color colour) {
    final src = (teamName != null && teamName.isNotEmpty) ? teamName : '?';
    final initial = src[0].toUpperCase();
    return Container(
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colour,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(initial,
          style: theme.textTheme.labelSmall?.copyWith(
              color: Colors.white, fontWeight: FontWeight.bold)),
    );
  }

  /// Normalise a tee name to one casing so a column of "White" and "RED" reads
  /// as "White" / "Red" instead of shouting.  Empty when the golfer has no tee.
  String _titleCaseTee(String? name) {
    if (name == null || name.trim().isEmpty) return '';
    return name.trim().split(RegExp(r'\s+')).map((w) =>
        w.isEmpty ? w : w[0].toUpperCase() + w.substring(1).toLowerCase()
    ).join(' ');
  }

  /// TD-only "no-show" tool — pick a player from this foursome to
  /// remove.  Backend reconfigures any TC game on the foursome and
  /// rebalances the donor pool; the round is refreshed afterwards via
  /// the parent's onGamesChanged callback (it's a "refresh round"
  /// hook in practice).
  Future<void> _showRemovePlayerSheet(BuildContext context) async {
    final realPlayers = foursome.realPlayers;
    if (realPlayers.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Cannot remove — foursome already at 1 player.'),
      ));
      return;
    }

    final picked = await showModalBottomSheet<Membership>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Remove from ${foursome.label}',
                        style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      'Tap a player to remove them from this foursome. '
                      'After removal the group plays as a '
                      '${realPlayers.length - 1}-player group; any Triple '
                      'Cup game adjusts automatically (phantom partner '
                      'for 2v1, F9 / B9 / Overall Nassau for 1v1).',
                      style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'If this group tees off first, there may be no earlier '
                      'group to feed the phantom — swap it to a later tee '
                      'position first, then remove.',
                      style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontStyle: FontStyle.italic),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              ...realPlayers.map((m) => ListTile(
                    leading: CircleAvatar(
                      backgroundColor:
                          theme.colorScheme.surfaceContainerHighest,
                      child: Text(
                        m.player.name.isNotEmpty
                            ? m.player.name[0].toUpperCase()
                            : '?',
                      ),
                    ),
                    title: Text(m.player.name),
                    subtitle: Text(hubHandicapLabel(m)),
                    onTap: () => Navigator.of(ctx).pop(m),
                  )),
              const SizedBox(height: 8),
            ],
          )),
        );
      },
    );

    if (picked == null || !context.mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: Text('Remove ${picked.player.name}?'),
        content: Text(
          '${picked.player.name} will be removed from ${foursome.label} '
          '(no-show). The group continues with '
          '${realPlayers.length - 1} players. Already-entered scores '
          'are not affected; this is intended for the tee box, before '
          'play starts.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dctx).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final client = context.read<AuthProvider>().client;
    try {
      await client.removeFoursomePlayer(foursome.id, picked.player.id);
      // Refresh round — reuses the same callback game-config changes use.
      onGamesChanged();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '${picked.player.name} removed from ${foursome.label}.'),
        ));
      }
    } catch (e) {
      if (!context.mounted) return;
      // Backend sends {detail, errors[]} for the donor-pool violation
      // case.  Surface either the structured errors or the raw message.
      final raw = e.toString();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: const Duration(seconds: 6),
        content: Text('Could not remove: $raw'),
        backgroundColor: Theme.of(context).colorScheme.error,
      ));
    }
  }

  /// TD-only "rebalance" tool — pick a player from this foursome,
  /// then pick a target foursome to move them to.  Backend reconfigs
  /// both sides' TC games and revalidates the donor pool; pre-play
  /// only.  Surfaces the backend's error detail verbatim on failure.
  Future<void> _showMovePlayerSheet(BuildContext context) async {
    final realPlayers = foursome.realPlayers;
    if (realPlayers.isEmpty) return;

    final picked = await showModalBottomSheet<Membership>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Move player from ${foursome.label}',
                        style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      'Pick the golfer to move — a late arrival goes to a '
                      'later tee time and the other three play on. You\'ll '
                      'choose the group next. Only possible while NEITHER '
                      'group has started: once a group tees off, somebody '
                      'leaving it is a withdrawal.',
                      style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              ...realPlayers.map((m) => ListTile(
                    leading: CircleAvatar(
                      backgroundColor:
                          theme.colorScheme.surfaceContainerHighest,
                      child: Text(
                        m.player.name.isNotEmpty
                            ? m.player.name[0].toUpperCase()
                            : '?',
                      ),
                    ),
                    title: Text(m.player.name),
                    subtitle: Text(hubHandicapLabel(m)),
                    onTap: () => Navigator.of(ctx).pop(m),
                  )),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );

    if (picked == null || !context.mounted) return;

    // Step 2: pick a target foursome (excluding the current one).
    final targets = allFoursomes
        .where((f) => f.id != foursome.id)
        .toList();
    if (targets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('No other groups to move to.'),
      ));
      return;
    }

    final targetFs = await showModalBottomSheet<Foursome>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text(
                  'Move ${picked.player.name} to which group?',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              const Divider(height: 1),
              ...targets.map((f) {
                final size = f.realPlayers.length;
                final full = size >= 4;
                // **The tee time leads**, because it is usually the reason
                // for the move: a golfer stuck in traffic goes to a later
                // group and the other three play on. A list that says only
                // how full each group is makes the TD work out which one is
                // later from the group numbers.
                final time = (f.teeTime ?? '').trim();
                return ListTile(
                  leading: const Icon(Icons.groups_outlined),
                  title: Text(f.label),
                  subtitle: Text([
                    if (time.isNotEmpty) time,
                    full
                        // Says what tapping it will do, now that a full
                        // group is tappable: it can trade a golfer, not
                        // take one.
                        ? '$size players · full, swap only'
                        : '$size player${size == 1 ? "" : "s"}',
                  ].join(' · ')),
                  // **Not disabled when full.** A full group cannot take a
                  // fifth golfer, but it can SWAP one — and swapping is the
                  // common case, so greying it out hid the only option that
                  // works for a late arrival.
                  onTap: () => Navigator.of(ctx).pop(f),
                );
              }),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );

    if (targetFs == null || !context.mounted) return;

    // Step 3: move, or SWAP with somebody from the target group.
    //
    // **The swap is first, and on a late arrival it is the only one that
    // works.** A group playing short takes its phantom's scores from a full
    // group teeing off AHEAD of it, so the first group cannot go short — and
    // the first group is where the golfer stuck in traffic is. The server
    // refuses the plain move with a donor-pool error that reads as a fault
    // rather than as "trade him with somebody". A swap changes nobody's
    // size, so the first group tees off on time with four.
    final swapWith = await showModalBottomSheet<Membership>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Swap with somebody in ${targetFs.label}?',
                          style: theme.textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(
                        'A swap keeps both groups the same size, so '
                        '${foursome.label} still tees off with '
                        '${foursome.realPlayers.length}. Moving '
                        '${picked.player.name} on his own leaves them a '
                        'golfer short, which the first group off cannot be.',
                        style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                ...targetFs.realPlayers.map((m) => ListTile(
                      leading: const Icon(Icons.swap_horiz),
                      title: Text(m.player.name),
                      subtitle: Text('swap with ${picked.player.name}'),
                      onTap: () => Navigator.of(ctx).pop(m),
                    )),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.east),
                  title: Text('Just move ${picked.player.name}'),
                  subtitle: Text(
                      '${foursome.label} plays with '
                      '${foursome.realPlayers.length - 1}'),
                  // Popping null is "no swap", which the move path below
                  // already means — so this needs no separate signal.
                  onTap: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
    if (!context.mounted) return;

    final client = context.read<AuthProvider>().client;
    try {
      await client.moveRoundPlayer(
        roundId,
        playerId         : picked.player.id,
        fromFoursomeId   : foursome.id,
        toFoursomeId     : targetFs.id,
        swapWithPlayerId : swapWith?.player.id,
      );
      onGamesChanged();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(swapWith == null
              ? '${picked.player.name} moved to ${targetFs.label}.'
              : '${picked.player.name} and ${swapWith.player.name} '
                  'swapped groups.'),
        ));
      }
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: const Duration(seconds: 6),
        // The server's own sentence: it names which rule stopped it, and on
        // a refused move that sentence is what tells the TD to swap instead.
        content: Text(friendlyError(e)),
        backgroundColor: Theme.of(context).colorScheme.error,
      ));
    }
  }

  /// TD-only "shift the schedule" tool — swap this foursome's tee
  /// position (group_number + tee_time) with another's.  Useful when
  /// a group is late or a 3-some wants more donor variety.
  Future<void> _showSwapPositionSheet(BuildContext context) async {
    final others = allFoursomes
        .where((f) => f.id != foursome.id)
        .toList();
    if (others.isEmpty) return;

    final targetFs = await showModalBottomSheet<Foursome>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Swap ${foursome.label} with…',
                        style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      'Pick the group to swap tee positions with.  '
                      'Useful when one group is running late or when '
                      'a short-rostered group needs more donor variety.',
                      style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              ...others.map((f) => ListTile(
                    leading: const Icon(Icons.schedule_outlined),
                    title: Text(f.label),
                    subtitle: Text(
                      f.teeTime != null
                          ? 'Tee time: ${f.teeTime}'
                          : 'No tee time set',
                    ),
                    onTap: () => Navigator.of(ctx).pop(f),
                  )),
              const SizedBox(height: 8),
            ],
          )),
        );
      },
    );

    if (targetFs == null || !context.mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: Text('Swap with ${targetFs.label}?'),
        content: Text(
          '${foursome.label} and ${targetFs.label} will trade tee '
          'positions (and tee times if assigned).  Rosters stay the '
          'same in each group.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dctx).pop(true),
            child: const Text('Swap'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final client = context.read<AuthProvider>().client;
    try {
      await client.swapFoursomePosition(
        foursome.id,
        targetGroupNumber: targetFs.groupNumber,
      );
      onGamesChanged();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Swapped tee positions with ${targetFs.label}.'),
        ));
      }
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: const Duration(seconds: 6),
        content: Text('Could not swap: ${e.toString()}'),
        backgroundColor: Theme.of(context).colorScheme.error,
      ));
    }
  }

  /// TD-only "rename group" tool — give this foursome a custom name (e.g. a
  /// team name) shown everywhere in place of "Group N".  Clearing the field
  /// resets it back to the default label.
  /// Rename a group — or, on a Team Play round, a TEAM.
  ///
  /// Same action either way, because in that shape the group IS the team; only
  /// the words and the cap change. Foursome Play teams arrive as Group 1…N and
  /// name themselves here, which is why the wizard never asks: a TD inventing
  /// six names for men who have not turned up yet is work nobody wanted.
  ///
  /// **A pair arrives already named** — `Maiolini & Yau`. Two surnames fit on
  /// a leaderboard row where four do not, and it is the only thing anybody
  /// calls a pair, so it is a default rather than an invention. Clearing the
  /// field puts it back.
  ///
  /// Sixteen characters for a team, the same cap as the ball game, because the
  /// name has to fit a leaderboard row next to a colour block.
  Future<void> _renameGroup(BuildContext context, Foursome fs) async {
    final team = isTeamPlayRound;
    final pair = teamPlaySize == 2;
    final noun = team ? (pair ? 'pair' : 'team') : 'group';
    final ctrl = TextEditingController(text: fs.name);
    final newName = await showDialog<String>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: Text('Rename $noun'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: team ? 16 : 50,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(
            labelText: team
                ? (pair ? 'Pair name' : 'Team name')
                : 'Group name',
            hintText: pair ? fs.name : 'Group ${fs.groupNumber}',
            helperText: pair
                ? 'Leave blank to reset to the two surnames.'
                : 'Leave blank to reset to "Group ${fs.groupNumber}".',
          ),
          onSubmitted: (v) => Navigator.pop(dctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dctx, ctrl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (newName == null || !context.mounted) return;
    try {
      final client = context.read<AuthProvider>().client;
      if (isTeamPlayRound) {
        // Goes through the Foursome Play endpoint so the team keeps its colour
        // — the board and the card identify by it, and it is never the TD's to
        // set.
        await client.postTeamPlayTeamName(fs.id, newName);
      } else {
        await client.setFoursomeName(fs.id, newName);
      }
      onGamesChanged();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not rename group: $e')),
        );
      }
    }
  }

  /// Shotgun start: pick this group's starting hole (1..18, or inherit the
  /// round default) + an optional tee-slot label. The scoring engines read
  /// foursome.starting_hole via play order, so the group immediately plays its
  /// wrapped sequence.
  /// Mark this group as scoring on PAPER, or unmark it.
  ///
  /// No confirmation: it is a label, it is reversible from the same menu, and
  /// it changes nothing that has been scored.
  /// My own membership in this group, or null when I am not playing in it.
  Membership? _myMembership(BuildContext context) {
    final me = context.read<AuthProvider>().player?.id;
    if (me == null) return null;
    for (final m in foursome.memberships) {
      if (m.player.id == me) return m;
    }
    return null;
  }

  Future<void> _togglePrivate(BuildContext context) async {
    final m = _myMembership(context);
    if (m == null) return;
    final want = !m.privateFromFollowers;
    try {
      await context.read<AuthProvider>().client
          .setPrivateFromFollowers(foursome.id, m.player.id, want);
      onGamesChanged();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(want
            ? 'Private: only your group can see this round.'
            : 'Your followers can see this round again.'),
      ));
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyError(e))));
    }
  }

  Future<void> _togglePaperCard(BuildContext context) async {
    final want = !foursome.paperCard;
    try {
      await context.read<AuthProvider>().client
          .setPaperCard(foursome.id, want);
      onGamesChanged();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(want
            ? '${foursome.label} is on paper — enter the card when it '
                'comes in.'
            : '${foursome.label} is no longer marked as paper.'),
      ));
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyError(e))));
    }
  }

  Future<void> _setStartingHole(BuildContext context, Foursome fs) async {
    int? hole = fs.startingHole;
    final slotCtrl = TextEditingController(text: fs.shotgunSlot);
    final save = await showDialog<bool>(
      context: context,
      builder: (dctx) => StatefulBuilder(
        builder: (dctx, setLocal) => AlertDialog(
          title: Text('Starting hole — ${fs.label}'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<int?>(
              initialValue: hole,
              decoration: const InputDecoration(labelText: 'Starts on hole'),
              items: [
                const DropdownMenuItem<int?>(
                    value: null, child: Text('Inherit (round default)')),
                for (int h = 1; h <= 18; h++)
                  DropdownMenuItem<int?>(value: h, child: Text('Hole $h')),
              ],
              onChanged: (v) => setLocal(() => hole = v),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: slotCtrl,
              maxLength: 2,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'Tee slot (optional)',
                hintText: 'A / B',
                helperText: 'Shown as "7A" when two groups share a hole.',
              ),
            ),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dctx, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(dctx, true),
                child: const Text('Save')),
          ],
        ),
      ),
    );
    if (save != true || !context.mounted) return;
    try {
      final client = context.read<AuthProvider>().client;
      await client.setFoursomeShotgun(
        fs.id, startingHole: hole, shotgunSlot: slotCtrl.text.trim());
      onGamesChanged();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not set starting hole: $e')),
        );
      }
    }
  }

  Future<void> _showGameSheet(BuildContext context) async {
    // Only offer games that are active at the round level and can be per-foursome
    final eligible = roundActiveGames
        .where((g) => _perFoursomeGames.contains(g))
        .toList();
    if (eligible.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No per-group games to configure.')),
      );
      return;
    }

    // Current selection: foursome override if set, otherwise all round games
    final current = foursome.activeGames.isNotEmpty
        ? Set<String>.from(foursome.activeGames)
        : Set<String>.from(eligible);

    final selected = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _GameSelectionSheet(
        foursomeLabel: foursome.label,
        eligibleGames: eligible,
        selected:      current,
      ),
    );

    if (selected == null || !context.mounted) return;

    // Empty list means "inherit round defaults" (all round games selected)
    final toSave = selected.length == eligible.length
        ? <String>[]   // identical to round — clear override
        : selected.toList();

    final client = context.read<AuthProvider>().client;
    try {
      await client.patchFoursomeActiveGames(foursome.id, activeGames: toSave);
      onGamesChanged();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (isCupRound) return _classic(context);
    final mine = foursome.isMine(myPlayerId);
    final canEdit = canManage || mine || foursome.youScore;
    return (mine || allFoursomes.length == 1)
        ? _hero(context, mine, canEdit)
        : _otherRow(context, canEdit);
  }

  bool get _needsBracketSetup {
    final fsGames = {...roundActiveGames, ...foursome.activeGames};
    final has = foursome.configuredGames.contains('match_play') ||
        foursome.configuredGames.contains('three_person_match');
    return !isCupRound &&
        ((fsGames.contains('match_play') && !has) ||
            (fsGames.contains('three_person_match') &&
                !foursome.configuredGames.contains('three_person_match')));
  }

  /// Your group: the dark card, one big button, the card-typing link.
  Widget _hero(BuildContext context, bool mine, bool canEdit) {
    final games = {...roundActiveGames, ...foursome.activeGames}
        .map((g) => roundGameName(g, claremont: isClaremont))
        .take(3)
        .join(' + ');
    final tees = <String>{
      for (final m in foursome.realPlayers)
        if ((m.tee?.teeName ?? '').isNotEmpty) _titleCaseTee(m.tee!.teeName)
    };
    final golfers = [
      for (final m in foursome.realPlayers)
        HeroGolfer(
          name: m.player.name,
          initials: PlayerProfile.computeInitials(m.player.name),
          ch: hubHandicapLabel(m,
              primaryHcap: primaryHcap,
              groupLow: primaryHcap?.$1 == 'strokes_off'
                  ? foursome.realPlayers
                      .map((x) => x.playingHandicap)
                      .fold<int?>(null, (a, b) => a == null || b < a ? b : a)
                  : null),
          teeName: m.tee?.teeName == null ? null : _titleCaseTee(m.tee!.teeName),
          me: myPlayerId != null && m.player.id == myPlayerId,
        )
    ];
    final started = foursome.hasAnyScore;
    final label = isComplete
        ? 'View scorecard'
        : _needsBracketSetup
            ? 'Set up bracket →'
            : started
                ? 'Continue round ›'
                : 'Start round';
    final multi = allFoursomes.length > 1;
    final summaryParts = [
      if (games.isNotEmpty) games,
      if (tees.isNotEmpty) '${tees.join(' and ')} tees',
      if (tournamentId != null && !canManage) '🔒 CH set by the director',
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      RoundHero(
        title: foursome.label.startsWith('Group') && !multi
            ? 'Your group'
            : foursome.label,
        yourGroupTag: multi && mine,
        teeTime: teeShort(foursome.teeTime),
        gameLine: [if (games.isNotEmpty) games, if (tees.length == 1) '${tees.first} tees']
            .join(' · '),
        golfers: golfers,
        startLabel: (canEdit || isComplete) ? label : null,
        onStart: onEnterScores,
        onTypeCard: (canManage && !isComplete)
            ? () => Navigator.of(context)
                .pushNamed('/enter-card', arguments: foursome.id)
                .then((_) => onGamesChanged())
            : null,
      ),
      if (!isComplete && (canEdit || canManage))
        RoundSettingsRow(
            summary: summaryParts.join(' · '),
            onTap: () => _showSettings(context)),
    ]);
  }

  /// Another group in a tournament round: one compact row.
  Widget _otherRow(BuildContext context, bool canEdit) {
    final names = foursome.realPlayers
        .map((m) => m.player.name.split(' ').first)
        .join(', ');
    final chs = [for (final m in foursome.realPlayers) m.courseHandicap]..sort();
    final range = chs.isEmpty
        ? ''
        : (chs.first == chs.last
            ? 'CH ${chs.first}'
            : 'CH ${chs.first}–${chs.last}');
    final live = foursome.hasAnyScore && !isComplete;
    return OtherGroupRow(
      teeTime: teeShort(foursome.teeTime) ?? '—',
      groupTag: 'G${foursome.groupNumber}',
      names: names,
      sub: [range, live ? 'on the course' : (isComplete ? 'final' : 'not started')]
          .where((x) => x.isNotEmpty)
          .join(' · '),
      // The tee time is already the tile on the left; only a live group
      // gets a pill.
      trailing: live ? 'Watch' : null,
      live: live,
      onTap: () {
        if (canEdit) {
          onEnterScores();
        } else {
          final r = roundLeaderboardRoute(
              roundId: roundId,
              isTeamPlayRound: isTeamPlayRound,
              tournamentId: tournamentId);
          Navigator.of(context).pushNamed(r.route, arguments: r.arguments);
        }
      },
    );
  }

  /// Round settings: every action the group card used to carry as a button
  /// or a menu item, in one sheet, each once.
  Future<void> _showSettings(BuildContext context) async {
    final canEdit = canManage ||
        foursome.isMine(myPlayerId);
    final merged = {...roundActiveGames, ...foursome.activeGames};
    final (cfgRoute, cfgArgs) = _editConfigTarget(merged, foursome, primaryGame);
    final primary = resolvePrimary(primaryGame, merged);
    final configured =
        primary != null && foursome.configuredGames.contains(primary);
    final editable = !isComplete && foursome.setupEditable;

    void go(String route, Object? args) => Navigator.of(context)
        .pushNamed(route, arguments: args)
        .then((_) => onGamesChanged());

    final games = <_SettingsItem>[
      if (canManage && editable && cfgRoute != null)
        _SettingsItem(Icons.tune,
            primary == null
                ? 'Game'
                : roundGameName(primary, claremont: isClaremont),
            configured ? 'Edit configuration' : 'Set up configuration',
            () => go(cfgRoute, cfgArgs)),
      if (canManage && editable)
        for (final t in _sideGamePerFoursomeTargets(merged, primaryGame,
            foursome.configuredGames.toSet()))
          _SettingsItem(Icons.tune, t.$2, '',
              () => go(t.$1, {'id': foursome.id, 'returnToHub': true})),
      if (canManage && editable && allFoursomes.length == 1)
        for (final t in _roundLevelEditTargets(
            roundActiveGames, foursome.configuredGames.toSet()))
          _SettingsItem(Icons.tune, t.$2, '',
              () => go(t.$1, {'id': roundId, 'returnToHub': true})),
      if (canManage && editable && primary != null)
        ...(() {
          // Not offered when it conflicts with a side game already on —
          // Poker Golf and Spots are two versions of one idea, and the list
          // used to check only the MAIN game, so Spots could be added to a
          // Poker Golf round.
          final eligible = sideGamesFor(primary,
                  size: foursome.realPlayers.length)
              .where((m) => !merged.contains(m.id))
              .where((m) => merged
                  .where((g) => g != primary)
                  .every((g) => gamesCompatible(m.id, g)))
              .toList();
          if (eligible.isEmpty) return <_SettingsItem>[];
          return [
            _SettingsItem(Icons.add, 'Add side game', '',
                () => _showAddSideGameSheet(context, eligible, foursome.id,
                    roundId, onGamesChanged))
          ];
        })(),
      if (canManage && !isTeamPlayRound && foursome.groupNumber == 1 &&
          !roundActiveGames.contains('multi_skins'))
        _SettingsItem(Icons.link, 'Link to a Skins pool', '',
            () => linkRoundToPoolFlow(context, roundId: roundId)),
      if (canManage && !isComplete && allFoursomes.length > 1)
        _SettingsItem(Icons.sports_golf, 'Group games',
            'Configure the games this group plays', () => _showGameSheet(context)),
    ];
    final people = <_SettingsItem>[
      if (canEdit && editable)
        _SettingsItem(
            Icons.golf_course_outlined,
            'Tees & handicaps',
            tournamentId != null && !canManage
                ? 'Pick your tees · CH set by the director'
                : (foursome.setupEditNote.isEmpty
                    ? 'Tees and playing handicaps'
                    : foursome.setupEditNote),
            () => go('/confirm-tees', foursome.id)),
      if (canManage && allFoursomes.length > 1)
        _SettingsItem(Icons.swap_horiz, 'Move a golfer',
            'Another group, or swap', () => _showMovePlayerSheet(context)),
    ];
    final round = <_SettingsItem>[
      if (canManage)
        _SettingsItem(
            Icons.description_outlined,
            foursome.paperCard ? 'Not on paper after all' : 'Scoring on paper',
            foursome.paperCard ? 'On' : 'Off',
            () => _togglePaperCard(context)),
      if (canManage || (isTeamPlayRound))
        _SettingsItem(Icons.edit_outlined,
            isTeamPlayRound ? 'Rename team' : 'Rename group', '',
            () => _renameGroup(context, foursome)),
      if (_myMembership(context) != null)
        _SettingsItem(
            _myMembership(context)!.privateFromFollowers
                ? Icons.visibility_outlined
                : Icons.visibility_off_outlined,
            _myMembership(context)!.privateFromFollowers
                ? 'Show this round to my followers'
                : 'Hide this round from my followers',
            '',
            () => _togglePrivate(context)),
      if (canManage && allFoursomes.length > 1)
        _SettingsItem(Icons.flag_outlined, 'Set starting hole',
            foursome.startingHole == null
                ? ''
                : 'Starts ${foursome.startingHole}${foursome.shotgunSlot}',
            () => _setStartingHole(context, foursome)),
    ];

    Widget section(String title, List<_SettingsItem> items) => items.isEmpty
        ? const SizedBox.shrink()
        : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
              child: Text(title.toUpperCase(),
                  style: Halved.body(
                      color: Halved.muted, weight: FontWeight.w800)),
            ),
            for (final it in items)
              ListTile(
                leading: Icon(it.icon, color: Halved.pine),
                title: Text(it.title,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: it.sub.isEmpty ? null : Text(it.sub),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.of(context).pop();
                  it.onTap();
                },
              ),
          ]);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetCtx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheetCtx).size.height * 0.85),
          child: ListView(shrinkWrap: true, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
              child: Text('Round settings',
                  style: Theme.of(sheetCtx).textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w800)),
            ),
            section('Games', games),
            section('Golfers', people),
            if (tournamentId != null && !canManage)
              const ListTile(
                leading: Icon(Icons.lock_outline, color: Halved.muted),
                title: Text('Course handicaps'),
                subtitle: Text('Set by the director'),
              ),
            section('Round', round),
            const SizedBox(height: 12),
          ]),
        ),
      ),
    );
  }

  Widget _classic(BuildContext context) {
    final isMyGroup = myPlayerId != null &&
        foursome.containsPlayer(myPlayerId!);
    // Players can only edit scores for their own group.
    // Admins can edit any group. Everyone can view completed scorecards.
    final canEdit = canManage || isMyGroup || foursome.youScore;
    final theme = Theme.of(context);

    // Effective games shown for this foursome
    final effectiveGames = foursome.activeGames.isNotEmpty
        ? foursome.activeGames
        : roundActiveGames;
    final hasOverride = foursome.activeGames.isNotEmpty;

    // True when this foursome needs a bracket/setup step before score entry.
    // Cup rounds are fully configured via CupRoundSetupScreen — skip all
    // bracket-setup gates for cup foursomes.
    //
    // Match Play auto-dispatches: 3-player groups satisfy the match_play
    // requirement by configuring three_person_match instead, so treat
    // either model as "set up" when match_play is the round-wide pick.
    final fsGames = {...roundActiveGames, ...foursome.activeGames};
    final hasMatchPlayConfig =
        foursome.configuredGames.contains('match_play') ||
        foursome.configuredGames.contains('three_person_match');
    final needsBracketSetup = !isCupRound && (
        (fsGames.contains('match_play') && !hasMatchPlayConfig) ||
        (fsGames.contains('three_person_match') &&
            !foursome.configuredGames.contains('three_person_match')));

    // For cup rounds, show the game each foursome is playing (its activeGames).
    // For regular rounds, only show chips when there's a per-foursome override.
    final showGameChips = isCupRound
        ? effectiveGames.isNotEmpty
        : (hasOverride && effectiveGames.isNotEmpty);

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      color: isMyGroup
          ? theme.colorScheme.primaryContainer.withOpacity(0.3)
          : null,
      // The mint border + YOUR GROUP badge mark where you're playing — a TD who
      // is also in the field needs that even while he can act on every group.
      shape: isMyGroup
          ? RoundedRectangleBorder(
              side: BorderSide(color: theme.colorScheme.primary, width: 1.5),
              borderRadius: BorderRadius.circular(12),
            )
          : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text(foursome.label,
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.bold)),
            if (isMyGroup) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text('YOUR GROUP',
                    style: TextStyle(color: Colors.white, fontSize: 10,
                        fontWeight: FontWeight.bold, letterSpacing: 0.5)),
              ),
            ],
            if (foursome.teeTime != null) ...[
              const SizedBox(width: 8),
              Icon(Icons.schedule,
                  size: 14, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 2),
              Text(foursome.teeTime!,
                  style: theme.textTheme.bodySmall),
            ],
            // Scoring on paper — the TD's own label, so he can see at a
            // glance which cards are his to type in. `caution` rather than
            // the error red: a paper group is a legitimate state, not a
            // mistake.
            if (foursome.paperCard) ...[
              const SizedBox(width: 8),
              Icon(Icons.description_outlined,
                  size: 14, color: Halved.caution),
              const SizedBox(width: 2),
              Text('On paper',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: Halved.caution)),
            ],
            // Shotgun start assignment — "Starts 7A".
            if (foursome.startingHole != null) ...[
              const SizedBox(width: 8),
              Icon(Icons.flag_outlined,
                  size: 14, color: theme.colorScheme.primary),
              const SizedBox(width: 2),
              Text('Starts ${foursome.startingHole}${foursome.shotgunSlot}',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.primary)),
            ],
            // TD action menu — consolidates the per-foursome admin
            // TD action menu — only "Configure group games" is exposed
            // today.  Roster-change actions (remove no-show, move player,
            // swap tee position) all leave stale state behind — game
            // chips, payouts, brackets, and phantom-membership
            // accounting don't recompute, and the corruption isn't
            // recoverable in place.  Until those flows re-derive every
            // dependent piece (round.active_games per foursome, payout
            // configs, bracket re-seedings) the TD's only path on a
            // roster change is to delete the round and create a fresh
            // one.  Cup rounds also hide "configure games" since games
            // are fixed at tournament setup — for them the menu is
            // empty and we hide the more-vert icon entirely.
            // **A team names itself.** The rest of this menu is the TD's, but
            // on a Foursome Play round the group IS the team, and asking the
            // organiser to type six names for men standing on the tee with
            // their own phones is work nobody wanted. The server already
            // allowed it — `foursome_for_scorer` takes any phone-matched
            // MEMBER of the foursome, not only a designated scorer — so this
            // menu was the whole of the restriction.
            //
            // Your own group only: `isMyGroup`. A golfer renaming the group
            // behind him is not a thing to leave open, and the TD keeps the
            // reach to rename any of them.
            if ((canManage || (isTeamPlayRound && isMyGroup))
                && !isComplete && !isCupRound) ...[
              const Spacer(),
              PopupMenuButton<String>(
                icon: Icon(
                  Icons.more_vert,
                  size: 20,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                tooltip: canManage
                    ? 'Tournament director actions'
                    : 'Name your team',
                padding: EdgeInsets.zero,
                onSelected: (action) {
                  switch (action) {
                    case 'configure_games':
                      _showGameSheet(context);
                      break;
                    case 'rename_group':
                      _renameGroup(context, foursome);
                      break;
                    case 'set_start':
                      _setStartingHole(context, foursome);
                      break;
                    case 'move_player':
                      _showMovePlayerSheet(context);
                      break;
                    case 'paper_card':
                      _togglePaperCard(context);
                      break;
                  }
                },
                itemBuilder: (_) => [
                  // Configuring games and moving a start hole change what the
                  // whole round is playing, so they stay with the organiser
                  // even though a team member can now open this menu.
                  if (canManage) PopupMenuItem(
                    value: 'configure_games',
                    child: Row(children: [
                      Icon(Icons.sports_golf, size: 18,
                          color: hasOverride
                              ? theme.colorScheme.primary
                              : theme.colorScheme.onSurfaceVariant),
                      const SizedBox(width: 12),
                      const Flexible(child: Text('Configure group games')),
                    ]),
                  ),
                  PopupMenuItem(
                    value: 'rename_group',
                    child: Row(children: [
                      Icon(Icons.edit_outlined, size: 18,
                          color: theme.colorScheme.onSurfaceVariant),
                      const SizedBox(width: 12),
                      Flexible(child: Text(
                          isTeamPlayRound ? 'Rename team' : 'Rename group')),
                    ]),
                  ),
                  // **The golfer stuck in traffic.** He goes to a later tee
                  // time and the other three play on. Needs somewhere to send
                  // him, so it is hidden on a one-group round.
                  //
                  // Both groups have to be unplayed, which is the line
                  // between this and a withdrawal rather than a technicality:
                  // once a group has teed off, a golfer leaving it is
                  // `withdrew_after_hole` — that settles the money and keeps
                  // the holes they played as four.
                  if (canManage && allFoursomes.length > 1)
                    PopupMenuItem(
                      value: 'move_player',
                      child: Row(children: [
                        Icon(Icons.swap_horiz, size: 18,
                            color: theme.colorScheme.onSurfaceVariant),
                        const SizedBox(width: 12),
                        const Flexible(
                            child: Text('Move a golfer to another group')),
                      ]),
                    ),
                  // Shotgun start — per-group starting hole. Only meaningful
                  // with more than one group (casual single-foursome rounds set
                  // the start on the round's Advanced tab instead).
                  if (canManage && allFoursomes.length > 1)
                    PopupMenuItem(
                      value: 'set_start',
                      child: Row(children: [
                        Icon(Icons.flag_outlined, size: 18,
                            color: foursome.startingHole != null
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurfaceVariant),
                        const SizedBox(width: 12),
                        const Flexible(child: Text('Set starting hole')),
                      ]),
                    ),
                  // **A group that is not using the app at all.** The real
                  // shape of a big event: 60 golfers run in Golf Genius on
                  // paper, some groups with Halved and some without. Nobody
                  // in a paper group will ever enter a score, so marking it
                  // says on the leaderboard what the board is missing — and
                  // tells a reader WHY that group is behind, which "no scores
                  // yet" cannot.
                  if (canManage)
                    PopupMenuItem(
                      value: 'paper_card',
                      child: Row(children: [
                        Icon(Icons.description_outlined, size: 18,
                            color: foursome.paperCard
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurfaceVariant),
                        const SizedBox(width: 12),
                        Flexible(
                            child: Text(foursome.paperCard
                                ? 'Not on paper after all'
                                : 'Scoring on paper')),
                      ]),
                    ),
                ],
              ),
            ],
            // Cup rounds hide the menu above (games are wizard-fixed), but the
            // TD still needs tee-box roster tools for a Triple Cup event: pull
            // a no-show (→ 3-handed with a phantom standing in on their team)
            // and, when an early group has no full group teeing off ahead of it
            // to donate phantom scores, swap it to a later tee position first.
            if (canManage && !isComplete && isCupRound) ...[
              const Spacer(),
              PopupMenuButton<String>(
                icon: Icon(
                  Icons.more_vert,
                  size: 20,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                tooltip: 'Tournament director actions',
                padding: EdgeInsets.zero,
                onSelected: (action) {
                  switch (action) {
                    case 'remove_noshow':
                      _showRemovePlayerSheet(context);
                      break;
                    case 'swap_position':
                      _showSwapPositionSheet(context);
                      break;
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'remove_noshow',
                    child: Row(children: [
                      Icon(Icons.person_remove_outlined, size: 18,
                          color: theme.colorScheme.onSurfaceVariant),
                      const SizedBox(width: 12),
                      const Flexible(child: Text('Remove no-show')),
                    ]),
                  ),
                  // Tee-position swap — the recovery when an early short group
                  // has no full group ahead of it to feed phantom scores.
                  // Only meaningful with more than one group.
                  if (allFoursomes.length > 1)
                    PopupMenuItem(
                      value: 'swap_position',
                      child: Row(children: [
                        Icon(Icons.swap_horiz, size: 18,
                            color: theme.colorScheme.onSurfaceVariant),
                        const SizedBox(width: 12),
                        const Flexible(child: Text('Swap tee position')),
                      ]),
                    ),
                ],
              ),
            ],
          ]),
          // Game chips: always shown for cup rounds; only when override active
          // for regular rounds.  Match Play auto-dispatches to Three-Person
          // Match for 3-player foursomes; drop the redundant 'match_play'
          // chip when 'three_person_match' is already present so the
          // 3-some card shows just "Three-Person Match".
          if (showGameChips) ...[
            const SizedBox(height: 6),
            Builder(builder: (_) {
              final chips = effectiveGames.toList();
              if (chips.contains('three_person_match') &&
                  chips.contains('match_play')) {
                chips.remove('match_play');
              }
              return Wrap(
                spacing: 4,
                runSpacing: 2,
                children: chips
                    .map((g) => GameChip(gameId: g, dense: true, filled: true))
                    .toList(),
              );
            }),
          ],
          const SizedBox(height: 8),
          ...foursome.realPlayers.map((m) {
            // A cup golfer's team rides in a CHIP (colour + initial), not in the
            // colour of the name — red-on-white / blue-on-white is exactly the
            // pair a colour-blind reader can't separate, and tinting the name
            // blocks every other use of ink on the row.  Names stay normal ink;
            // casual rounds keep a plain person icon.
            final chipColour = m.cupTeamColour != null
                ? resolveTripleCupTeamColor(
                    m.cupTeamColour, theme.colorScheme.primary)
                : null;
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                if (chipColour != null)
                  _teamChip(theme, m.cupTeamName, chipColour)
                else
                  Icon(Icons.person_outline, size: 18,
                      color: theme.colorScheme.onSurfaceVariant),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(m.player.name, overflow: TextOverflow.ellipsis),
                ),
                // Aligned Tee column (fixed width, normalised casing) so the
                // handicaps line up instead of chasing a ragged right edge.
                SizedBox(
                  width: 58,
                  child: Text(
                    _titleCaseTee(m.tee?.teeName),
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                    hubHandicapLabel(m,
                        primaryHcap: primaryHcap,
                        groupLow: primaryHcap?.$1 == 'strokes_off'
                            ? foursome.realPlayers
                                .map((x) => x.playingHandicap)
                                .fold<int?>(
                                    null,
                                    (a, b) => a == null || b < a ? b : a)
                            : null),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ]),
            );
          }),
          // Players who are not in this group and the round is still in
          // progress see no button at all — they have nothing to do here.
          if (canEdit || isComplete) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              // Primary action on the group card → filled (dark-green / white):
              // clear hierarchy over the outlined "Edit …" buttons and high
              // contrast on the tinted card. (D-05)
              child: FilledButton.icon(
                onPressed: onEnterScores,
                icon: Icon(
                  isComplete
                      ? Icons.table_chart_outlined
                      : needsBracketSetup
                          ? Icons.tune
                          : Icons.edit_note,
                  size: 18,
                ),
                // **One rule for every game: Start Match, then Continue
                // Match.** "Enter Scores" described what the button did in
                // Skins and lied everywhere the round begins with something
                // else — Sixes needed a draw, Banker needs a maximum and
                // three bets before a ball is struck, and a group tapping it
                // for scores went looking for a screen they had walked past.
                // Where you are in the round is a fact every game shares, so
                // it is the one thing the button says.
                label: Text(
                  isComplete
                      ? 'View Scorecard'
                      : needsBracketSetup
                          ? 'Set Up Bracket →'
                          : foursome.hasAnyScore
                              ? 'Continue Match'
                              : 'Start Match',
                ),
              ),
            ),
            // **Typing in a paper card.** A whole card on one screen rather
            // than eighteen passes through the hole-by-hole flow, which is
            // what made transcribing eight paper groups impractical.
            //
            // The TD could always enter another group's scores — the server
            // has always authorised him and the button above has always been
            // drawn for him. What he could not do is do it quickly.
            //
            // Offered on EVERY group, not only the ones marked paper: a card
            // handed to him mid-round is the commonest case and nobody has
            // marked anything. On a complete round it is the way to correct a
            // card that went in wrong.
            if (canManage) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => Navigator.of(context)
                      .pushNamed('/enter-card', arguments: foursome.id)
                      .then((_) => onGamesChanged()),
                  icon: const Icon(Icons.description_outlined, size: 18),
                  label: const Text('Type in the card'),
                ),
              ),
            ],
            // Tees & Handicaps — the tee each golfer plays, and a forced
            // playing handicap for a card someone else manages (Golf Genius,
            // a club sheet).
            //
            // **Gated on `setupEditable`, NOT on `hasAnyScore`.** It used to be
            // the latter, which matched the old server rule exactly: refuse the
            // moment a real score lands. The rule is now a 3-hole window, and a
            // button still hidden at the first score would have made the whole
            // window unreachable from the app — the feature would have shipped
            // and nobody could have opened it. The server sends the answer
            // because it also knows a Banker round has no window at all.
            if (canEdit && !isComplete && foursome.setupEditable) ...[
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).pushNamed(
                    '/confirm-tees',
                    arguments: foursome.id,
                  ),
                  icon: const Icon(Icons.golf_course_outlined, size: 18),
                  // The subtitle only appears once the window is being spent —
                  // a group that has not teed off does not need telling that
                  // setup is editable.
                  label: Text(foursome.setupEditNote.isEmpty
                      ? 'Tees & Handicaps'
                      : 'Tees & Handicaps · ${foursome.setupEditNote}'),
                ),
              ),
            ],
            // Edit Configuration — change game settings (handicap mode,
            // carryover, stake, …).  Hidden on cup rounds (configured via the
            // cup wizard) and for games whose setup screen lacks an edit mode.
            //
            // Same gate as Tees & Handicaps and for the same reason: Sixes and
            // Sequoya now accept a team or pairing redraw inside the window and
            // rescore the holes already played, so hiding this at the first
            // score would put that behind a button nobody can reach. The games
            // whose settings were ALWAYS editable mid-round — handicap mode,
            // allowance, stake — were behind it too, and equally unreachable.
            if (canManage && !isComplete && !isCupRound &&
                foursome.setupEditable) ...[
              Builder(builder: (context) {
                final merged = {...roundActiveGames, ...foursome.activeGames};
                final (route, editArgs) = _editConfigTarget(
                  merged,
                  foursome,
                  primaryGame,
                );
                if (route == null) return const SizedBox.shrink();
                // "Set up Configuration" until the primary is actually set up,
                // then "Edit Configuration".
                final primary = resolvePrimary(primaryGame, merged);
                final configured = primary != null &&
                    foursome.configuredGames.contains(primary);
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () => Navigator.of(context)
                          .pushNamed(route, arguments: editArgs)
                          .then((_) {
                        onGamesChanged();
                      }),
                      icon: const Icon(Icons.tune, size: 18),
                      label: Text(configured
                          ? 'Edit Configuration'
                          : 'Set up Configuration'),
                    ),
                  ),
                );
              }),
              // Per-foursome SIDE games (e.g. Skins running alongside a
              // primary): their own setup button, since they no longer get
              // configured through Enter Scores.  Setup takes the foursome id.
              for (final t in _sideGamePerFoursomeTargets(
                  {...roundActiveGames, ...foursome.activeGames}, primaryGame,
                  foursome.configuredGames.toSet()))
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).pushNamed(
                        t.$1,
                        arguments: {'id': foursome.id, 'returnToHub': true},
                      ).then((_) => onGamesChanged()),
                      icon: const Icon(Icons.tune, size: 18),
                      label: Text(t.$2),
                    ),
                  ),
                ),
              // Round-level casual games (Stroke Play, Stableford): on a
              // single-foursome casual round they appear here as bottom buttons
              // instead of a separate "Game Setup" section (that card is only
              // used for multi-foursome rounds).  Setup takes the round id.
              if (allFoursomes.length == 1)
                for (final t in _roundLevelEditTargets(
                    roundActiveGames, foursome.configuredGames.toSet()))
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () => Navigator.of(context).pushNamed(
                          t.$1,
                          arguments: {'id': roundId, 'returnToHub': true},
                        ).then((_) => onGamesChanged()),
                        icon: const Icon(Icons.tune, size: 18),
                        label: Text(t.$2),
                      ),
                    ),
                  ),
              // "Add side game" — side bets are often agreed at the tee box, and
              // on a small screen the create-time picker scrolls off, so add one
              // here too (casual rounds only).
              if (!isCupRound)
                Builder(builder: (ctx) {
                  final active = {...roundActiveGames, ...foursome.activeGames};
                  final primary = resolvePrimary(primaryGame, active);
                  if (primary == null) return const SizedBox.shrink();
                  final eligible = sideGamesFor(primary,
                          size: foursome.realPlayers.length)
                      .where((m) => !active.contains(m.id))
                      .toList();
                  if (eligible.isEmpty) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () => _showAddSideGameSheet(
                            ctx, eligible, foursome.id, roundId, onGamesChanged),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Add side game'),
                      ),
                    ),
                  );
                }),
              // "Link to a Skins pool" — feed THIS round's scores into a
              // cross-round Multi-Group Skins pool by pasting its share link
              // (docs/multi-skins-cross-round.md). Round-level, so shown once
              // (group 1) and hidden on a round that already hosts a pool.
              //
              // Never on Foursome Play. The team IS the foursome, so there is
              // no field of individual balls to run a skins pool against — a
              // scramble has one score a hole and no per-golfer ball at all.
              // Same reasoning the packet gives for that shape having no side
              // games (docs/design-review/handoff-team-play/SPEC.md §1).
              if (!isCupRound &&
                  !isTeamPlayRound &&
                  canManage &&
                  foursome.groupNumber == 1 &&
                  !roundActiveGames.contains('multi_skins'))
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () =>
                          linkRoundToPoolFlow(context, roundId: roundId),
                      icon: const Icon(Icons.link, size: 18),
                      label: const Text('Link to a Skins pool'),
                    ),
                  ),
                ),
            ],
          ],
        ]),
      ),
    );
  }
}

// ── Bottom sheet for per-foursome game selection ──────────────────────────────

class _GameSelectionSheet extends StatefulWidget {
  final String       foursomeLabel;
  final List<String> eligibleGames;
  final Set<String>  selected;

  const _GameSelectionSheet({
    required this.foursomeLabel,
    required this.eligibleGames,
    required this.selected,
  });

  @override
  State<_GameSelectionSheet> createState() => _GameSelectionSheetState();
}

class _GameSelectionSheetState extends State<_GameSelectionSheet> {
  late final Set<String> _selected;

  @override
  void initState() {
    super.initState();
    _selected = Set<String>.from(widget.selected);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
          16, 16, 16, MediaQuery.of(context).viewInsets.bottom + 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Text('${widget.foursomeLabel} — Games',
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold)),
            const Spacer(),
            IconButton(
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.of(context).pop(null),
            ),
          ]),
          const SizedBox(height: 4),
          Text(
            'Toggle which games this group is playing. '
            'Deselecting all reverts to the round defaults.',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          ...widget.eligibleGames.map((g) => CheckboxListTile(
                title: Text(gameDisplayName(g)),
                value: _selected.contains(g),
                dense: true,
                contentPadding: EdgeInsets.zero,
                onChanged: (v) => setState(() {
                  if (v == true) _selected.add(g); else _selected.remove(g);
                }),
              )),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => Navigator.of(context).pop(Set<String>.from(_selected)),
              child: const Text('Save'),
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsItem {
  final IconData icon;
  final String title, sub;
  final VoidCallback onTap;
  const _SettingsItem(this.icon, this.title, this.sub, this.onTap);
}
