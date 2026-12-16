/// utils/wolf_hammer_standing.dart
/// -------------------------------
/// The leaderboard line on Wolf Hammer's score entry: who is up and who is
/// down on the tab, `Paul +\$249 · Dave −\$105` (screen 4 of the design).
/// The tab is the server's, through this hole.
library;

import '../api/wolf_hammer_models.dart';
import '../widgets/wolf_hammer_entry.dart' show whMoney;

String? wolfHammerStanding(WolfHammerCard? card) {
  if (card == null || card.tab.isEmpty) return null;
  final best = card.tab.first;
  final worst = card.tab.last;
  if (best.running == 0 && worst.running == 0) return 'All square';
  return '${best.first} ${whMoney(best.running)} · '
      '${worst.first} ${whMoney(worst.running)}';
}
