/// utils/stop_watching.dart
/// ------------------------
/// **Stop watching** (design: handoff-stop-watching, 8 Dec 2026), shared by
/// the Rounds list, the Tournaments list and a watched round's ⋯ menu so the
/// three cannot drift — the day bet and the leaderboard route both taught that
/// a rule reachable from one screen and not another is the usual way this app
/// breaks.
///
/// Unlike "Remove from my list" (`setRoundHidden`), which only HID the round
/// and left the watcher row — so the lock-screen card and notifications kept
/// coming — this really stops: the row goes, the Live Activity ends, nobody is
/// told. No confirmation, an Undo (six seconds) instead, because it is
/// reversible and changes nothing about their round.
///
/// If he watches only because he FOLLOWS the golfer, one question first:
/// stop this round (his next round still comes), or unfollow him too.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/auth_provider.dart';
import '../theme/halved_brand.dart';
import '../widgets/error_view.dart';

/// What a watched board needs to offer Stop watching for what it shows — the
/// round or tournament leaderboard's ⋯ menu.
class WatchingInfo {
  final String name;
  final bool viaFollow;
  final String? followedName;
  const WatchingInfo(
      {required this.name, this.viaFollow = false, this.followedName});
}

/// The two answers the follow sheet can give.
enum StopChoice { thisRound, unfollow }

/// Ask the follow question. Null when he cancels.
Future<StopChoice?> askStopChoice(
  BuildContext context, {
  required String title,
  required String followedName,
}) {
  return showModalBottomSheet<StopChoice>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Text('Stop watching $title?',
                style: Theme.of(ctx).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold)),
          ),
          const SizedBox(height: 2),
          Align(
            alignment: Alignment.centerLeft,
            child: Text('You’re watching because you follow $followedName.',
                style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                    color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
          ),
          const SizedBox(height: 12),
          _Choice(
            key: const ValueKey('stop-this-round'),
            title: 'Stop watching this round',
            sub: 'His next round still comes to you.',
            primary: true,
            onTap: () => Navigator.of(ctx).pop(StopChoice.thisRound),
          ),
          const SizedBox(height: 8),
          _Choice(
            key: const ValueKey('unfollow'),
            title: 'Unfollow $followedName',
            sub: 'Stops this round and all his future ones.',
            onTap: () => Navigator.of(ctx).pop(StopChoice.unfollow),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
        ]),
      ),
    ),
  );
}

class _Choice extends StatelessWidget {
  final String title, sub;
  final bool primary;
  final VoidCallback onTap;
  const _Choice(
      {super.key,
      required this.title,
      required this.sub,
      required this.onTap,
      this.primary = false});

  @override
  Widget build(BuildContext context) => Material(
        color: primary ? Halved.mint.withValues(alpha: .08) : Colors.white,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: primary ? Halved.mint : Colors.black12,
                  width: primary ? 1.5 : 1),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 15)),
              const SizedBox(height: 2),
              Text(sub,
                  style: TextStyle(
                      fontSize: 13,
                      color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ]),
          ),
        ),
      );
}

/// Stop watching [id], asking the follow question first when [viaFollow].
/// Shows `Stopped watching <name>` with Undo. Returns true when it stopped,
/// so the caller can refresh or leave the screen.
Future<bool> stopWatching(
  BuildContext context, {
  required int id,
  required bool tournament,
  required String name,
  bool viaFollow = false,
  String? followedName,
  VoidCallback? onUndone,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final client = context.read<AuthProvider>().client;

  var unfollow = false;
  if (viaFollow && followedName != null) {
    final choice =
        await askStopChoice(context, title: name, followedName: followedName);
    if (choice == null) return false;
    unfollow = choice == StopChoice.unfollow;
  }
  try {
    await client.stopWatching(id, tournament: tournament, unfollow: unfollow);
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(friendlyError(e))));
    return false;
  }
  messenger.showSnackBar(SnackBar(
    duration: const Duration(seconds: 6),
    content: Text('Stopped watching $name'),
    action: SnackBarAction(
      label: 'Undo',
      onPressed: () async {
        try {
          await client.undoStopWatching(id, tournament: tournament);
        } catch (_) {/* it simply stays stopped */}
        onUndone?.call();
      },
    ),
  ));
  return true;
}
