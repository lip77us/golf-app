import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:golf_mobile/api/models.dart';
import 'package:golf_mobile/utils/scotch_standing.dart';
import 'package:golf_mobile/widgets/scotch_board.dart';
import 'package:golf_mobile/widgets/scotch_entry.dart';

/// Six Point Scotch — `~/Downloads/handoff-for-code 26/six-point-scotch`.
/// Fixtures are real engine output (`REGEN_SCOTCH_FIXTURES=1`).

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('test/fixtures/$name').readAsStringSync())
        as Map<String, dynamic>;

ScotchHoleCard _card(String name) =>
    ScotchHoleCard.fromJson(_json('scotch_$name.json'));

Future<void> _pump(WidgetTester t, Widget w, {double width = 390}) async {
  await t.binding.setSurfaceSize(Size(width, 900));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MaterialApp(home: Scaffold(body: w)));
}

Widget _tray(ScotchHoleCard c,
        {void Function(int?, {required bool nobody})? onPick,
        void Function(int)? onPress,
        VoidCallback? onNext}) =>
    Align(
      alignment: Alignment.bottomCenter,
      child: ScotchHoleTray(
        card: c,
        nextHole: 5,
        onEdit: () {},
        onPrev: () {},
        onNext: onNext ?? () {},
        onPickClosest: onPick,
        onPress: onPress,
      ),
    );

ScotchHoleCard _twistCard({int level = 0, bool canSet = true}) {
  final j = jsonDecode(
          File('test/fixtures/scotch_hole4_tray.json').readAsStringSync())
      as Map<String, dynamic>;
  j['twist'] = {
    'on': true,
    'level': level,
    'mult': level == 2 ? 4 : level == 1 ? 2 : 1,
    'can_set': canSet,
    'leader_label': 'PL/LS',
    'trailing_label': 'JM/RH',
    'text': 'PL/LS tees off first. After seeing those shots, JM/RH can twist '
        'the hole to ×2.',
  };
  return ScotchHoleCard.fromJson(j);
}

void main() {
  _setupGuards();
  group('twist', () {
    test('the card parses it, and an older server means off', () {
      expect(_twistCard(level: 2).twist.mult, 4);
      expect(_card('hole4_tray').twist.on, isFalse);
    });

    testWidgets('three chips, like Wolf; picking one sends its level',
        (t) async {
      final got = <int>[];
      await _pump(
          t,
          ScotchClosestCard(
              card: _twistCard(), onPick: (p, {required nobody}) {},
              onTwist: got.add));
      expect(find.text('No twist'), findsOneWidget);
      expect(find.text('Twist ×2'), findsOneWidget);
      expect(find.text('Re-twist ×4'), findsOneWidget);
      await t.tap(find.text('Twist ×2'));
      await t.tap(find.text('Re-twist ×4'));
      expect(got, [1, 2]);
    });

    testWidgets('nobody is trailing, or the scores are in: the chips are inert',
        (t) async {
      final got = <int>[];
      await _pump(
          t,
          ScotchClosestCard(
              card: _twistCard(canSet: false),
              onPick: (p, {required nobody}) {},
              onTwist: got.add));
      await t.tap(find.text('Twist ×2'));
      expect(got, isEmpty);
    });

    testWidgets('a game without twists draws no chips', (t) async {
      await _pump(
          t,
          ScotchClosestCard(
              card: _card('hole4_tray'),
              onPick: (p, {required nobody}) {},
              onTwist: (_) {}));
      expect(find.text('Twist ×2'), findsNothing);
    });

    testWidgets('the section fits at 320pt', (t) async {
      await _pump(
          t,
          ScotchClosestCard(
              card: _twistCard(level: 1),
              onPick: (p, {required nobody}) {},
              onTwist: (_) {}),
          width: 320);
      expect(t.takeException(), isNull);
    });
  });

  group('the card', () {
    test('sides are named by both golfers’ initials', () {
      final c = _card('hole4_tray');
      expect(c.sides.map((s) => s.label), ['PL/LS', 'JM/RH']);
    });

    test('four categories in order, with the server’s reasons and tags', () {
      final c = _card('hole4_tray');
      expect(c.categories.map((e) => e.key),
          ['low_ball', 'low_total', 'closest', 'birdie']);
      expect(c.categories[0].tag, 'PL/LS 2');
      expect(c.categories[3].cancelled, isTrue);
      expect(c.categories[3].reason, 'no birdie');
    });

    test('a hole waiting for closest is not settled', () {
      final c = _card('hole5_pending');
      expect(c.needsClosest, isTrue);
      expect(c.settled, isFalse);
      expect(c.categories.firstWhere((e) => e.key == 'closest').pending, isTrue);
    });

    test('an Umby carries its bar text', () {
      final c = _card('hole1_umby');
      expect(c.holeLine!.umby, isTrue);
      expect(c.holeLine!.umbyText, 'UMBY · PL/LS TOOK ALL SIX 12');
    });

    test('handicap mode rides on the card for the keypad’s strokes', () {
      expect(_card('hole4_tray').handicapMode, 'gross');
    });
  });

  group('the tray', () {
    testWidgets('lists the four with reasons and tags', (t) async {
      await _pump(t, _tray(_card('hole4_tray')));
      expect(find.text('Low ball · 2'), findsOneWidget);
      expect(find.text('Low total · 2'), findsOneWidget);
      expect(find.text('Closest to the pin · 1'), findsOneWidget);
      expect(find.text('Birdie · 1'), findsOneWidget);
      expect(find.text('PL/LS 2'), findsNWidgets(2));
      expect(find.text('cancelled'), findsOneWidget);
      expect(find.text('no birdie'), findsOneWidget);
    });

    testWidgets('the hole line names the difference', (t) async {
      await _pump(t, _tray(_card('hole4_tray')));
      expect(find.text('PL/LS 5 – 0 JM/RH · PL/LS +5'), findsOneWidget);
    });

    testWidgets('an Umby is the gold bar', (t) async {
      await _pump(t, _tray(_card('hole1_umby')));
      expect(find.text('UMBY · PL/LS TOOK ALL SIX 12'), findsOneWidget);
    });

    testWidgets('the forward button is held until closest is answered',
        (t) async {
      var advanced = false;
      await _pump(
          t, _tray(_card('hole5_pending'), onNext: () => advanced = true));
      expect(find.text('Not picked'), findsOneWidget);
      expect(find.text('Pick closest to the pin'), findsOneWidget);
      await t.tap(find.text('Pick closest to the pin'), warnIfMissed: false);
      expect(advanced, isFalse);
    });

    testWidgets('a chip in the tray answers closest', (t) async {
      int? pid;
      bool? none;
      await _pump(
          t,
          _tray(_card('hole5_pending'), onPick: (p, {required nobody}) {
            pid = p;
            none = nobody;
          }));
      await t.tap(find.text('Nobody'));
      expect((pid, none), (null, true));
    });

    testWidgets('a press by hand is offered to the side behind', (t) async {
      int? side;
      await _pump(t, _tray(_card('hole4_tray'), onPress: (s) => side = s));
      expect(find.textContaining('JM/RH is 20 down'), findsOneWidget);
      await t.tap(find.text('Press'));
      expect(side, 2);
    });

    testWidgets('does not overflow at 320pt', (t) async {
      await _pump(t, _tray(_card('hole4_tray')), width: 320);
      expect(t.takeException(), isNull);
    });
  });

  group('the closest card', () {
    testWidgets('a chip a golfer and Nobody; tapping the answer clears it',
        (t) async {
      int? pid;
      var cleared = false;
      await _pump(
          t,
          ScotchClosestCard(
            card: _card('hole4_tray'),
            onPick: (p, {required nobody}) => pid = p,
            onClear: () => cleared = true,
          ));
      expect(find.text('Closest to the pin in regulation'), findsOneWidget);
      expect(find.text('Nobody'), findsOneWidget);
      await t.tap(find.text('Jim'));
      expect(pid, isNotNull);
      // hole 4's answer was Larry: tapping him again unpicks.
      await t.tap(find.text('Larry'));
      expect(cleared, isTrue);
    });
  });

  group('the board', () {
    testWidgets('the match, the presses, the grid and the money', (t) async {
      await _pump(t, ListView(children: [
        Padding(
            padding: const EdgeInsets.all(16),
            child: ScotchBoard(summary: _json('scotch_summary.json'))),
      ]));
      expect(find.text('Hole by hole'), findsOneWidget);
      expect(find.textContaining('JM/RH press'), findsOneWidget);
      expect(find.text('Each golfer · now'), findsOneWidget);
      expect(find.text('Match'), findsOneWidget);
    });

    testWidgets('does not overflow at 320pt', (t) async {
      await _pump(
          t,
          ListView(children: [
            Padding(
                padding: const EdgeInsets.all(16),
                child: ScotchBoard(summary: _json('scotch_summary.json'))),
          ]),
          width: 320);
      expect(t.takeException(), isNull);
    });
  });
}

void _setupGuards() {
  test('the setup uses the shared stake control and needs a choice', () {
    final src = File('lib/screens/scotch_setup_screen.dart').readAsStringSync();
    expect(src, contains('StakeField('));
    expect(src, contains('_stakeOk || _wasConfigured'));
  });

  group('answering closest or twist brings the golfer back into view', () {
    final src = File('lib/screens/score_entry_screen.dart').readAsStringSync();

    test('both answers reveal the active row', () {
      final pick = src.indexOf('Future<void> _scotchPick(');
      final pickEnd = src.indexOf('Future<void> _scotchPress(');
      expect(src.substring(pick, pickEnd), contains('_revealActiveRow();'));
      final twist = src.indexOf('onTwist: (level) async');
      expect(src.substring(twist, twist + 700), contains('_revealActiveRow();'));
    });

    test('the active row carries the key the reveal looks up', () {
      expect(src, contains('activeRowKey: _activeRowKey,'));
      expect(src, contains('key: activeRowKey,'));
    });
  });

  group('where we get strokes follows the game\'s own handicap', () {
    final grid = File('lib/widgets/scorecard_grid.dart').readAsStringSync();
    final prov = File('lib/providers/round_provider.dart').readAsStringSync();

    test('the grid reads the Scotch mode ahead of the round default', () {
      final at = grid.indexOf('_handicapParams(RoundProvider rp)');
      final end = grid.indexOf('Effective handicap for a player', at);
      final body = grid.substring(at, end);
      expect(body, contains('primary == GameIds.sixPointScotch'));
      expect(body.indexOf('scotchHandicap'),
          lessThan(body.indexOf("return (rp.round?.handicapMode")));
    });

    test('the grid loads it on direct entry, and the provider reads the summary',
        () {
      expect(grid, contains('rp.loadScotchHandicap(widget.foursomeId);'));
      expect(prov, contains("r['handicap_mode'] as String?"));
      expect(prov, contains("r['net_percent']"));
    });
  });

  group('the standing ribbon says the match from the reader\'s team', () {
    // hole4_tray: PL/LS (301, 302) lead JM/RH (303, 304) by 20, thru 4.
    test('the leading team reads positive', () {
      final st = scotchStanding(_card('hole4_tray'), 301)!;
      expect(st.standing, 'PL/LS +20');
      expect(st.figure, 'thru 4');
      expect(st.side, 1);
    });

    test('the trailing team reads negative, in its own colour', () {
      final st = scotchStanding(_card('hole4_tray'), 304)!;
      expect(st.standing, 'JM/RH \u221220');
      expect(st.side, 2);
    });

    test('a watcher sees the leader, signed', () {
      final st = scotchStanding(_card('hole4_tray'), 999)!;
      expect(st.standing, 'PL/LS +20');
      expect(st.side, 1);
    });

    test('score entry draws it for a Scotch primary', () {
      final src =
          File('lib/screens/score_entry_screen.dart').readAsStringSync();
      expect(src, contains('case GameIds.sixPointScotch:'));
      expect(src, contains('return _scotchRibbon(rp, me, leaderboard);'));
    });
  });
}
