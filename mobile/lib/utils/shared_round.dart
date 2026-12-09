import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/models.dart';
import 'stop_watching.dart';
import '../providers/auth_provider.dart';
import '../screens/tournament_leaderboard_screen.dart';
import 'round_leaderboard_route.dart';

/// Open a round shared with me (a tournament / multi-group skins game a friend
/// or TD added me to). First calls `join` — which idempotently mirrors the TD
/// into my "My Golfers" roster and copies the course into my account — then
/// opens the round so I can score my own group and see the leaderboard.
/// Join failures are non-fatal: we open the round regardless.
Future<void> openSharedRound(BuildContext context, int roundId) async {
  final auth = context.read<AuthProvider>();
  final nav  = Navigator.of(context);
  try {
    await auth.client.joinRound(roundId);
  } catch (_) {
    // Non-fatal — the round still opens; the mirror will retry next open.
  }
  await nav.pushNamed('/round', arguments: roundId);
}

/// Open a round/tournament I was invited to WATCH (read-only). Joins
/// best-effort (mirrors the inviter into My Golfers), then opens the read-only
/// LEADERBOARD — not the score-entry round screen, because a watcher observes
/// rather than plays. Mirrors the behaviour of the old "Shared with me" screen.
Future<void> openWatchedRound(
    BuildContext context, SharedRoundSummary r) async {
  final client = context.read<AuthProvider>().client;
  final nav    = Navigator.of(context);
  // **`isTournament`, deliberately — NOT `belongsUnderTournaments`.** That
  // one answers which LIST a row belongs on; this answers what `id` is. A
  // watched round of an event is filed under Tournaments and still opens the
  // ROUND's own board, which is the board that exists for it. Reading the
  // other flag here would send a round id to `joinTournament`.
  try {
    if (r.isTournament) {
      await client.joinTournament(r.id);
    } else {
      await client.joinRound(r.id);
    }
  } catch (_) {/* non-fatal — open the leaderboard anyway */}
  if (!context.mounted) return;
  if (r.isTournament) {
    nav.push(MaterialPageRoute(
      builder: (_) => TournamentLeaderboardScreen(
        tournamentId: r.id,
        tournamentName: r.groupLabel,
        // He is only watching: the ⋯ menu offers Stop watching.
        watching: WatchingInfo(
            name: r.groupLabel,
            viaFollow: r.viaFollow,
            followedName: r.followedName),
      ),
    ));
  } else {
    // **Through the shared helper, not `/leaderboard` by hand.** A Foursome
    // Play round carries no round-level games, so the generic board finds no
    // tabs and draws "No championship games configured" over an event that is
    // configured fine. That was fixed on 30 Oct 2026 for the round hub and
    // this third caller slipped past, because the guard written with it only
    // read `round_screen.dart` — the same "reachable from one screen and not
    // the other" shape this repo keeps hitting.
    final dest = roundLeaderboardRoute(
      roundId         : r.id,
      isTeamPlayRound : r.isTeamPlayRound,
      tournamentId    : r.tournamentId,
    );
    // The plain round board gets the watching facts, so its ⋯ menu can offer
    // Stop watching; the team board's route is unchanged.
    final args = dest.route == '/leaderboard'
        ? <String, dynamic>{
            'roundId': r.id,
            'watchingName': r.courseName,
            'watchingViaFollow': r.viaFollow,
            'watchingFollowed': r.followedName,
          }
        : dest.arguments;
    nav.pushNamed(dest.route, arguments: args);
  }
}
