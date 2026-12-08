import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Your stats count every round you played, and tournaments are an option.
/// The arithmetic is the server's; what the phone owes is the control, the
/// request, and not assuming a scoring block exists (a round ended before nine
/// holes counts for money only).
void main() {
  final screen = File('lib/screens/stats_screen.dart').readAsStringSync();
  final client = File('lib/api/client.dart').readAsStringSync();

  test('the screen offers Rounds / Tournaments / Both and starts on Rounds', () {
    expect(screen, contains("String _include = 'casual';"));
    expect(screen, contains("'tournament': 'Tournaments'"));
    expect(screen, contains("'all': 'Rounds + tournaments'"));
  });

  test('the choice reaches the request', () {
    expect(screen, contains('include: _include'));
    expect(client, contains("'include=\$include'"));
    expect(client, contains("String include = 'casual'"));
  });

  test('a missing scoring block does not crash the screen', () {
    expect(screen, isNot(contains("(d['scoring'] as Map).cast")));
    expect(screen, contains('hasScoring'));
  });

  test('tournament money is listed by event, and alone is enough for a card', () {
    expect(screen, contains("money['tournaments']"));
    expect(screen, contains("'TOURNAMENTS'"));
    expect(screen, contains('series.isEmpty && tours.isEmpty'));
  });
}
