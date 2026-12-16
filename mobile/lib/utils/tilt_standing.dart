/// utils/tilt_standing.dart
/// ------------------------
/// The standing ribbon on a Tilt round: `2nd of 12 · 31 pts`, the same shape
/// Stableford's row has.
///
/// It reads the hole card the screen already holds (Tilt's card is the
/// Stableford card's shape), so there is no second request and nothing is
/// re-ranked here: the place and the running total are the server's, and the
/// field is the whole ROUND, not the foursome.
library;

import '../api/models.dart';
import 'match_notation.dart';
import 'points_race_standing.dart';
import 'stroke_play_standing.dart' show placeLabel;

PointsRaceStanding? tiltStanding(StrokePlayHoleCard? card, int? playerId) {
  if (card == null || playerId == null) return null;
  final me = card.standing.where((r) => r.playerId == playerId).firstOrNull;
  if (me == null) return null;
  final place = me.place;
  if (place == null || me.thru == 0) return const PointsRaceStanding(kTeeOff, '');
  final tied = me.placeText.startsWith('T');
  final of = card.field > 0 ? ' of ${card.field}' : '';
  final total = me.totalText.isEmpty ? '' : ' · ${me.totalText} pts';
  return PointsRaceStanding('${placeLabel(place, tied)}$of$total', '');
}
