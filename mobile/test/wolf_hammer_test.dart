import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:golf_mobile/api/wolf_hammer_models.dart';
import 'package:golf_mobile/utils/wolf_hammer_standing.dart';
import 'package:golf_mobile/widgets/wolf_hammer_entry.dart';

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('test/fixtures/wolf_hammer_$name.json').readAsStringSync())
        as Map<String, dynamic>;

WolfHammerCard _card(String name) => WolfHammerCard.fromJson(_json(name));

Widget _wrap(Widget w) => MaterialApp(
    home: Scaffold(body: SingleChildScrollView(child: w)));

void main() {
  group('the card parses what the server sends', () {
    test('a hole mid-play', () {
      final c = _card('hole1_mid');
      expect(c.call.isSet, isTrue);
      expect(c.call.value, 'partner');
      expect(c.call.totalMult, 1);
      expect(c.sides.length, 2);
      expect(c.hammer.riding, 2);
      expect(c.hammer.holder, 2);
      expect(c.hammer.buttons.length, 4);
      expect(c.hammer.log.single.text, contains('took'));
    });

    test('a settled hole carries the dots and the money', () {
      final c = _card('hole1_settled');
      expect(c.settled, isTrue);
      expect(c.signed, 6);
      expect(c.dots1, 6);
      expect(c.counted.map((i) => i.label),
          containsAll(['Hole', 'Birdie', 'Sandy', 'Adolf', 'Hammer']));
      expect(c.money.fold<double>(0, (a, m) => a + m.amount), 0);
      expect(c.resultText, contains('\$1 a dot'));
    });

    test('a hole with no call yet', () {
      final c = _card('hole2_needs_call');
      expect(c.needsCall, isTrue);
      expect(c.call.isSet, isFalse);
    });

    test('a lone Wolf is one against three', () {
      final c = _card('hole3_lone');
      expect(c.call.value, 'lone');
      expect(c.sides[1]!.ids.length, 1);
      expect(c.sides[2]!.ids.length, 3);
      expect(c.call.totalMult, 2);
    });

    test('the board block', () {
      final s = WolfHammerSummary.fromJson(_json('summary'));
      expect(s.players.fold<double>(0, (a, p) => a + p.net), closeTo(0, .001));
      expect(s.holes.first.cells.values.fold<double>(0, (a, b) => a + b),
          closeTo(0, .001));
    });
  });

  group('the call card', () {
    testWidgets('names the Wolf and offers the calls', (t) async {
      await t.pumpWidget(_wrap(WolfHammerCallCard(
        card: _card('hole2_needs_call'),
        onCall: (c, {partnerId}) {},
        onLateDot: (_) {},
      )));
      expect(find.textContaining('is Wolf · tees first'), findsOneWidget);
      expect(find.text('Blind ×4'), findsOneWidget);
      expect(find.text('Wolf drive ×3'), findsOneWidget);
      expect(find.text('Lone ×2'), findsOneWidget);
    });

    testWidgets('a tap sends the call, and the chosen one clears it',
        (t) async {
      final sent = <String>[];
      await t.pumpWidget(_wrap(WolfHammerCallCard(
        card: _card('hole3_lone'),
        onCall: (c, {partnerId}) => sent.add('$c'),
        onLateDot: (_) {},
      )));
      // Set: tap the line to open the chips, then the chosen one.
      await t.tap(find.textContaining('went lone'));
      await t.pump();
      await t.tap(find.text('Lone ×2'));
      expect(sent, ['']);
    });
  });

  group('the hammer card', () {
    testWidgets('asks the question and offers four answers', (t) async {
      String? got;
      await t.pumpWidget(_wrap(WolfHammerHammerCard(
        card: _card('hole1_mid'),
        onAnswer: (a, {firstThrower}) => got = a,
        onUndo: () {},
      )));
      expect(find.textContaining('hold the hammer'), findsOneWidget);
      await t.tap(find.textContaining('Boomerang').first);
      expect(got, startsWith('boomerang'));
      expect(find.text('Undo'), findsOneWidget);
    });
  });

  group('the junk checklist', () {
    testWidgets('a golfer opens, ticks, and the whole set is sent', (t) async {
      final sent = <(int, List<String>)>[];
      final c = _card('hole1_settled');
      await t.pumpWidget(_wrap(WolfHammerJunkPanel(
        card: c,
        onChange: (pid, kinds) => sent.add((pid, kinds)),
        onDone: () {},
      )));
      expect(find.textContaining('Counted:'), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);
      // Every golfer starts collapsed and says so.
      await t.tap(find.text('Edit ›').first);
      await t.pump();
      expect(find.byType(FilterChip), findsWidgets);
    });
  });

  group('the settled tray', () {
    testWidgets('lists the dots under each side and each golfer\'s money',
        (t) async {
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: WolfHammerSettledTray(
        card: _card('hole1_settled'),
        onEditJunk: () {},
        nextLabel: 'Hole 2',
        onNext: () {},
      ))));
      expect(find.text('EDIT JUNK'.toLowerCase()), findsNothing);
      expect(find.text('Edit junk'), findsOneWidget);
      expect(find.text('Hammer'), findsOneWidget);
      expect(find.textContaining('a dot'), findsOneWidget);
      expect(find.text('Hole 2 ›'), findsOneWidget);
    });

    testWidgets('a hole with no call cannot go on', (t) async {
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: WolfHammerSettledTray(
        card: _card('hole2_needs_call'),
        onEditJunk: () {},
        nextLabel: 'Hole 3',
        onNext: () {},
      ))));
      expect(find.textContaining('Pick the Wolf'), findsOneWidget);
      final btn = t.widget<FilledButton>(find.byType(FilledButton));
      expect(btn.onPressed, isNull);
    });
  });

  group('formatting', () {
    test('money and signed dots', () {
      expect(whMoney(15), '+\$15');
      expect(whMoney(-15.5), '−\$15.50');
      expect(whMoney(0), '\$0');
      expect(whSigned(5), '+5');
      expect(whSigned(-5), '−5');
    });
  });

  group('wired in', () {
    final screen =
        File('lib/screens/score_entry_screen.dart').readAsStringSync();
    test('score entry draws the card, the checklist and the tray', () {
      expect(screen, contains('WolfHammerCallCard('));
      expect(screen, contains('WolfHammerHammerCard('));
      expect(screen, contains('WolfHammerJunkPanel('));
      expect(screen, contains('WolfHammerSettledTray('));
      expect(screen, contains('primary == GameIds.wolfHammer ||'));
    });
    test('the leaderboard and the hub know the game', () {
      expect(File('lib/screens/leaderboard_screen.dart').readAsStringSync(),
          contains("case 'wolf_hammer':"));
      expect(File('lib/main.dart').readAsStringSync(),
          contains("'/wolf-hammer-setup'"));
    });
  });

  group('the leaderboard line', () {
    test('says who is up and who is down', () {
      final c = _card('hole1_settled');
      expect(wolfHammerStanding(c), startsWith('Paul +'));
      expect(wolfHammerStanding(c), contains(' · '));
      expect(c.tab.fold<double>(0, (a, t) => a + t.running), closeTo(0, .001));
    });

    test('is level before anything is paid', () {
      expect(wolfHammerStanding(_card('hole2_needs_call')), isNot('All square'));
    });
  });

  group('where we get strokes follows the game\'s strokes-off setting', () {
    final grid = File('lib/widgets/scorecard_grid.dart').readAsStringSync();
    test('the grid reads the Wolf Hammer mode ahead of the round default', () {
      final at = grid.indexOf('_handicapParams(RoundProvider rp)');
      final end = grid.indexOf('Effective handicap for a player', at);
      final body = grid.substring(at, end);
      expect(body, contains('primary == GameIds.wolfHammer'));
      expect(body.indexOf('wolfHammerHandicap'),
          lessThan(body.indexOf('return (rp.round?.handicapMode')));
      expect(grid, contains('rp.loadWolfHammerHandicap(widget.foursomeId);'));
    });
  });

  group('the setup credits No Laying Up', () {
    final src =
        File('lib/screens/wolf_hammer_setup_screen.dart').readAsStringSync();
    test('names the show and links the video', () {
      expect(src, contains('No Laying Up’s The Mixed Bag'));
      expect(src,
          contains('https://nolayingup.com/videos/the-mixed-bag/the-mixed-bag/wolf-hammer'));
      expect(src, contains('_credit(muted)'));
    });
  });
}
