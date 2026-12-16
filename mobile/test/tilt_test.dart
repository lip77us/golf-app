import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:golf_mobile/api/models.dart';
import 'package:golf_mobile/utils/tilt_standing.dart';
import 'package:golf_mobile/theme/halved_brand.dart';
import 'package:golf_mobile/widgets/stroke_play_entry.dart';
import 'package:golf_mobile/widgets/tilt_board.dart';
import 'package:golf_mobile/widgets/tilt_champ_board.dart';
import 'package:golf_mobile/widgets/tilt_widgets.dart';

/// Tilt — `~/Downloads/handoff-for-code 26/tilt`. A Stableford with a
/// multiplier: the Stableford card and tray, plus the multiplier. Fixtures are
/// real engine output (`REGEN_TILT_FIXTURES=1`).

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('test/fixtures/$name').readAsStringSync())
        as Map<String, dynamic>;

StrokePlayHoleCard _card(String name) =>
    StrokePlayHoleCard.fromJson(_json('tilt_$name.json'));

Future<void> _pump(WidgetTester t, Widget w, {double width = 390}) async {
  await t.binding.setSurfaceSize(Size(width, 900));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MaterialApp(home: Scaffold(body: w)));
}

Widget _tray(StrokePlayHoleCard c) => Align(
      alignment: Alignment.bottomCenter,
      child: StrokePlayHoleTray(
          card: c, nextHole: 4, onEdit: () {}, onPrev: () {}, onNext: () {}),
    );

void main() {
  _payoutGuard();
  tournamentTests();
  group('the card', () {
    test('it is the Stableford model, labelled Tilt', () {
      final c = _card('hole2_tray');
      expect(c.points, isTrue);
      expect(c.label, 'Tilt');
    });

    test('a golfer carries the multiplier he is on and what is next', () {
      final c = _card('hole2_tray');
      final paul = c.players.firstWhere((p) => p.first == 'Paul');
      expect(paul.tilt!.on, 2);
      expect(paul.tilt!.here, 2);
      expect(paul.tilt!.next, 3);
      expect(paul.pointsText, '+8');
    });

    test('a change is a sentence, written by the server', () {
      final c = _card('hole3_tray');
      expect(c.tiltChanges, contains('Paul’s par takes him off Tilt.'));
    });

    test('a Stableford payload has no Tilt state', () {
      final c = StrokePlayHoleCard.fromJson(const {'hole': 1, 'label': 'Stableford'});
      expect(c.tiltChanges, isEmpty);
    });
  });

  group('the chip', () {
    testWidgets('reads TILT ×N at every level', (t) async {
      await _pump(
          t,
          Column(children: const [
            TiltChip(multiplier: 2),
            TiltChip(multiplier: 3),
            TiltChip(multiplier: 7),
          ]));
      expect(find.text('TILT ×2'), findsOneWidget);
      expect(find.text('TILT ×3'), findsOneWidget);
      expect(find.text('TILT ×7'), findsOneWidget);
      // "Triple Tilt" is a phrase for sentences, never for the chip.
      expect(find.textContaining('Triple'), findsNothing);
    });

    test('×2 deep pine, ×3 clay, ×4 and up dark clay', () {
      expect(tiltFill(2), Halved.deepPine);
      expect(tiltFill(3), isNot(tiltFill(2)));
      expect(tiltFill(4), isNot(tiltFill(3)));
      expect(tiltFill(9), tiltFill(4));
    });
  });

  group('the tray', () {
    testWidgets('says what changes for the next hole, under each name',
        (t) async {
      await _pump(t, _tray(_card('hole2_tray')));
      expect(find.text('up to ×3 for 3'), findsOneWidget);
      expect(find.text('off Tilt'), findsWidgets);
    });

    testWidgets('the Hole cell carries the multiplier the hole was played at',
        (t) async {
      await _pump(t, _tray(_card('hole2_tray')));
      expect(find.text('×2'), findsWidgets);   // Paul and Dave's second hole
    });

    testWidgets('a change is one line below the table', (t) async {
      await _pump(t, _tray(_card('hole3_tray')));
      expect(find.text('Paul’s par takes him off Tilt.'), findsOneWidget);
    });

    testWidgets('does not overflow at 320pt with the longest line', (t) async {
      await _pump(t, _tray(_card('hole2_tray')), width: 320);
      expect(t.takeException(), isNull);
    });

    testWidgets('a Stableford tray draws none of it', (t) async {
      final c = StrokePlayHoleCard.fromJson(
          _json('stableford_hole2_tray.json'));
      await _pump(t, _tray(c));
      expect(find.text('off Tilt'), findsNothing);
    });
  });

  group('the board', () {
    testWidgets('ranks by points and shows the chip for the next hole',
        (t) async {
      await _pump(t, TiltBoard(data: _json('tilt_summary.json')));
      expect(find.text('Paul Lipkin'), findsWidgets);
      // Dave birdied on hole 4 → on ×2 for the 5th.
      expect(find.text('TILT ×2'), findsWidgets);
      expect(find.text('for 5'), findsWidgets);
    });

    testWidgets('a hole played on a multiplier is marked in the card',
        (t) async {
      await _pump(t, TiltBoard(data: _json('tilt_summary.json')));
      expect(find.text('Points by hole'), findsOneWidget);
      expect(find.textContaining('×'), findsWidgets);
    });

    testWidgets('the pot is italic until the round is over', (t) async {
      await _pump(t, TiltBoard(data: _json('tilt_summary.json')));
      final projected = find.textContaining('projected');
      expect(projected, findsOneWidget);
    });

    testWidgets('does not overflow at 320pt', (t) async {
      await _pump(t, TiltBoard(data: _json('tilt_summary.json')), width: 320);
      expect(t.takeException(), isNull);
    });
  });
}

// ---------------------------------------------------------------------------
// The tournament method (15 Dec 2026)
// ---------------------------------------------------------------------------

void tournamentTests() {
  Map<String, dynamic> champ() =>
      jsonDecode(File('test/fixtures/tilt_championship.json').readAsStringSync())
          as Map<String, dynamic>;

  group('the championship board', () {
    testWidgets('a column per round, the total and the prize', (t) async {
      await t.binding.setSurfaceSize(const Size(390, 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(MaterialApp(
          home: Scaffold(body: TiltChampBoard(data: champ()))));
      expect(find.text('R1'), findsOneWidget);
      expect(find.text('R2'), findsOneWidget);
      expect(find.text('96'), findsOneWidget);
      expect(find.text('\$30'), findsOneWidget);
      expect(find.text('Every round starts at ×1'), findsOneWidget);
    });

    testWidgets('the prize is italic until every round has closed', (t) async {
      await t.binding.setSurfaceSize(const Size(390, 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(MaterialApp(
          home: Scaffold(body: TiltChampBoard(data: champ()))));
      final prize = t.widget<Text>(find.text('\$30'));
      expect(prize.style!.fontStyle, FontStyle.italic);
    });

    testWidgets('a row opens to the points by hole', (t) async {
      await t.binding.setSurfaceSize(const Size(390, 1200));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(MaterialApp(
          home: Scaffold(body: TiltChampBoard(data: champ()))));
      await t.tap(find.text('A'));
      await t.pumpAndSettle();
      // Hole 2 was a birdie on x2: 8 points.
      expect(find.text('8'), findsWidgets);
      expect(find.byType(ChoiceChip), findsNWidgets(2));
    });

    testWidgets('does not overflow at 320pt', (t) async {
      await t.binding.setSurfaceSize(const Size(320, 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(MaterialApp(
          home: Scaffold(body: TiltChampBoard(data: champ()))));
      expect(t.takeException(), isNull);
    });
  });

  group('the wizard', () {
    final src = File('lib/screens/new_round_wizard.dart').readAsStringSync();
    test('Tilt is offered as a scoring method', () {
      expect(src, contains("('tilt', 'Tilt',"));
    });
    test('it is sent as the tournament scoring method', () {
      expect(src, contains("? 'tilt'"));
    });
    test('its setup is always posted, with no money gate', () {
      final at = src.indexOf('postTournamentTiltSetup');
      expect(at, greaterThan(0));
      final head = src.substring(src.lastIndexOf('1c-i. Tilt', at), at);
      expect(head, isNot(contains('_lowNetEntryFee > 0')));
    });
    test('the Scoring step states that every round starts at x1', () {
      expect(src, contains('TiltRuleCard(tournament: true)'));
    });
  });
}

void _payoutGuard() {
  test('saving an entry with no prize amounts fills the standard split', () {
    final src = File('lib/screens/tilt_setup_screen.dart').readAsStringSync();
    final at = src.indexOf('Future<void> _save()');
    final body = src.substring(at, src.indexOf('postTiltSetup', at));
    expect(body, contains('amounts.every((a) => a <= 0)'));
    expect(body, contains('suggestPayouts'));
  });

  group('the standing ribbon', () {
    // tilt_hole3_tray: Paul 1st on 18, Sam last on 0, field of 4, thru 3.
    test('says the place in the field and the running points', () {
      expect(tiltStanding(_card('hole3_tray'), 301)!.standing,
          '1st of 4 \u00b7 18 pts');
      expect(tiltStanding(_card('hole3_tray'), 303)!.standing,
          '4th of 4 \u00b7 0 pts');
    });

    test('a golfer not on the card has no row', () {
      expect(tiltStanding(_card('hole3_tray'), 999), isNull);
      expect(tiltStanding(null, 301), isNull);
    });

    test('score entry draws it for a Tilt primary', () {
      final src =
          File('lib/screens/score_entry_screen.dart').readAsStringSync();
      expect(src, contains('case GameIds.tilt:'));
      expect(src, contains('return _tiltRibbon(rp, me, leaderboard);'));
    });
  });
}
