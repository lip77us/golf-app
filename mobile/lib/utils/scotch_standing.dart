/// utils/scotch_standing.dart
/// --------------------------
/// What the standing ribbon says on a Six Point Scotch round: the running
/// MATCH, in points, from the reader's own side.
///
///   * `RL/TT −28 · thru 9` — the reader's team is 28 behind
///   * `PL/JU +28 · thru 9` — a watcher sees the leader, signed
///   * `RL/TT AS · thru 4`  — level
///
/// The match is the engine's (`card.matchValue`, side 1 minus side 2), never
/// re-added here. A golfer who is on neither side (a watcher, the TD scoring
/// for the group) is shown the leader.
library;

import '../api/models.dart';

class ScotchStanding {
  /// `RL/TT −28`, `AS` when level.
  final String standing;

  /// `thru 9`.
  final String figure;

  /// The side the colour names: the reader's own, or the leader for a watcher.
  final int? side;

  const ScotchStanding(this.standing, this.figure, this.side);
}

ScotchStanding? scotchStanding(ScotchHoleCard? card, int? playerId) {
  if (card == null || card.sides.isEmpty) return null;
  final value = card.matchValue; // side 1 minus side 2
  final thru = card.matchAfter > 0 ? 'thru ${card.matchAfter}' : 'Tee off';

  ScotchSide? mine;
  for (final s in card.sides) {
    if (playerId != null && s.playerIds.contains(playerId)) mine = s;
  }

  String signed(int n) => n > 0 ? '+$n' : '−${n.abs()}';

  if (mine != null) {
    final v = mine.side == 1 ? value : -value;
    return ScotchStanding(
        v == 0 ? '${mine.label} AS' : '${mine.label} ${signed(v)}',
        thru,
        mine.side);
  }
  if (value == 0) return ScotchStanding('All square', thru, null);
  final lead = card.sides.firstWhere((s) => s.side == (value > 0 ? 1 : 2));
  return ScotchStanding('${lead.label} +${value.abs()}', thru, lead.side);
}
