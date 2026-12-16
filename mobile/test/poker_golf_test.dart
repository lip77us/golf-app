// Poker Golf widgets, drawn from REAL engine output
// (`REGEN_POKER_FIXTURES=1 manage.py test scoring.tests.test_poker_golf`).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:golf_mobile/api/poker_golf_models.dart';
import 'package:golf_mobile/game_catalog.dart';
import 'package:golf_mobile/utils/side_game_routes.dart';
import 'package:golf_mobile/widgets/playing_card.dart';
import 'package:golf_mobile/widgets/poker_golf.dart';

PokerGolfSummary _load(String name) => PokerGolfSummary.fromJson(
    jsonDecode(File('test/fixtures/$name').readAsStringSync())
        as Map<String, dynamic>);

Widget _wrap(Widget w) => MaterialApp(
    home: Scaffold(body: SingleChildScrollView(child: w)));

void main() {
  sandyTests();
  basisTests();
  hubTests();
  dealLogTests();
  onePuttTests();
  group('parsing the server\'s summary', () {
    test('mid round', () {
      final s = _load('poker_golf_mid.json');
      expect(s.configured, isTrue);
      expect(s.settled, isFalse);
      expect(s.players, hasLength(4));
      expect(s.dealt + s.left, 52);
      expect(s.pot, greaterThan(0));
    });

    test('the deck ran out and the game settled', () {
      final s = _load('poker_golf_settled.json');
      expect(s.deckEmpty, isTrue);
      expect(s.left, 0);
      expect(s.settledOn, isNotNull);
      expect(s.winners, hasLength(1));
      expect(s.lastCard!.hole, s.settledOn);
      // the figures the server settled are taken as they are, and sum to zero
      expect(s.players.fold<double>(0, (a, p) => a + p.net), closeTo(0, .001));
    });

    test('the best five of a long hand are lit and the rest are not', () {
      final s = _load('poker_golf_settled.json');
      final p = s.players.first;
      expect(p.cards.length, greaterThan(5));
      expect(p.cards.where((c) => c.best).length, 5);
    });
  });

  group('the card', () {
    testWidgets('draws rank above suit, red for hearts and diamonds',
        (t) async {
      await t.pumpWidget(_wrap(const Row(children: [
        PlayingCard(card: PokerCard(rank: 14, suit: 'h', label: 'A♥')),
        PlayingCard(card: PokerCard(rank: 10, suit: 's', label: '10♠')),
      ])));
      expect(find.text('A'), findsOneWidget);
      expect(find.text('♥'), findsOneWidget);
      expect(find.text('10'), findsOneWidget);
      final red = t.widget<Text>(find.text('A'));
      expect(red.style!.color, kCardRed);
      final ink = t.widget<Text>(find.text('10'));
      expect(ink.style!.color, kCardInk);
    });

    testWidgets('sizes are the design\'s', (t) async {
      await t.pumpWidget(_wrap(const Column(children: [
        PlayingCard(card: PokerCard(rank: 2, suit: 'c', label: '2♣')),
        PlayingCard(
            card: PokerCard(rank: 2, suit: 'c', label: '2♣'),
            size: PlayingCardSize.large),
      ])));
      final boxes = t
          .widgetList<Container>(find.byType(Container))
          .where((c) => c.constraints?.maxWidth == 24 ||
              c.constraints?.maxWidth == 34)
          .toList();
      expect(boxes, hasLength(2));
    });
  });

  group('the tray and the board', () {
    testWidgets('the settled card says the deck is empty and names the winner',
        (t) async {
      final s = _load('poker_golf_settled.json');
      await t.pumpWidget(_wrap(PokerSettledCard(summary: s)));
      expect(find.text('DECK EMPTY · POKER IS SETTLED'), findsOneWidget);
      final w = s.player(s.winners.first)!;
      expect(find.textContaining('${w.shortName} wins'), findsOneWidget);
      expect(find.text(w.best!.name), findsOneWidget);
    });

    testWidgets('on the hole the deck ran out, the tray is the settled card',
        (t) async {
      final s = _load('poker_golf_settled.json');
      await t.pumpWidget(
          _wrap(PokerHoleTray(summary: s, hole: s.settledOn!)));
      expect(find.text('DECK EMPTY · POKER IS SETTLED'), findsOneWidget);
    });

    testWidgets('mid round the tray lists what was dealt and the pot',
        (t) async {
      final s = _load('poker_golf_mid.json');
      await t.pumpWidget(_wrap(PokerHoleTray(summary: s, hole: 1)));
      expect(find.text('HOLE 1 · POKER GOLF'), findsOneWidget);
      expect(find.textContaining('Pot \$'), findsOneWidget);
      expect(find.textContaining('left'), findsWidgets);
    });

    testWidgets('the board shows nets once settled', (t) async {
      final s = _load('poker_golf_settled.json');
      await t.pumpWidget(_wrap(PokerBoard(summary: s)));
      expect(find.text('+\$30'), findsOneWidget);
      expect(find.text('−\$10'), findsNWidgets(3));
    });

    testWidgets('an unconfigured game says so instead of drawing nothing',
        (t) async {
      const s = PokerGolfSummary(
        configured: false, status: 'pending', ante: 10, penalty: 2,
        types: [], catalogue: [], birdieBasis: 'gross', netPercent: 100,
        dealt: 0, left: 52, settled: false, deckEmpty: false, settledOn: null,
        antes: 0, anteCount: 0, penalties: 0, penaltyCount: 0, pot: 0,
        winners: [], refunded: false, players: [], holes: [], lost: [],
        lastCard: null, ticks: [], greenie: [],
      );
      await t.pumpWidget(_wrap(const PokerBoard(summary: s)));
      expect(find.textContaining('not set up'), findsOneWidget);
    });
  });

  group('the button', () {
    testWidgets('reads Add when empty and badges when ticked', (t) async {
      await t.pumpWidget(_wrap(PokerAddButton(
          cards: 0, ticked: const [], penalties: const [], onTap: () {})));
      expect(find.text('Spot'), findsOneWidget);
      await t.pumpWidget(_wrap(PokerAddButton(
          cards: 1,
          ticked: const ['One-putt'],
          penalties: const ['3-putt'],
          onTap: () {})));
      expect(find.text('1 One-putt'), findsOneWidget);
      expect(find.text('1 Penalty: 3-putt'), findsOneWidget);
    });
  });

  group('the catalog', () {
    test('Poker Golf is a side game that excludes Spots, and the reverse', () {
      final m = gameMeta(GameIds.pokerGolf)!;
      expect(m.sideGameOnly, isTrue);
      expect(m.excludes, contains(GameIds.spots));
      expect(gameMeta(GameIds.spots)!.excludes, contains(GameIds.pokerGolf));
      expect(gamesCompatible(GameIds.pokerGolf, GameIds.spots), isFalse);
    });

    test('it has a setup route from the hub', () {
      final r = sideGameSetupRoute(GameIds.pokerGolf, 7, 3);
      expect(r!.$1, '/poker-golf-setup');
    });
  });

  group('the screens carry it', () {
    test('the + Spot button is on the golfer\'s row, not in a panel below', () {
      final src = File('lib/screens/score_entry_screen.dart').readAsStringSync();
      expect(src, contains('pokerButton: pokerButtonFor?.call(m.player.id)'));
      expect(src, contains('if (pokerButton != null)'));
      final w = File('lib/widgets/poker_golf.dart').readAsStringSync();
      expect(w, isNot(contains("'POKER GOLF',")),
          reason: 'the per-golfer panel under the hole card is gone');
    });

    test('score entry draws the footer and loads the summary', () {
      final src = File('lib/screens/score_entry_screen.dart').readAsStringSync();
      expect(src, contains('PokerGolfCaptureMixin'));
      expect(src, contains('pokerFooter(rp, widget.foursomeId'));
      expect(src, contains('loadPokerGolf(widget.foursomeId)'));
    });

    test('the leaderboard has a Poker tab', () {
      final src = File('lib/screens/leaderboard_screen.dart').readAsStringSync();
      expect(src, contains("case 'poker_golf'"));
    });
  });
}

void sandyTests() {
  group('a sandy needs par', () {
    PokerGolfSummary withOk(List<Map<String, Object>> ok) =>
        PokerGolfSummary.fromJson({
          ...jsonDecode(File('test/fixtures/poker_golf_mid.json').readAsStringSync())
              as Map<String, dynamic>,
          'sandy_ok': ok,
        });

    test('madeParOn is null until his score is in, then the server\'s answer',
        () {
      final s = withOk([
        {'player_id': 1, 'hole': 1, 'ok': true},
        {'player_id': 2, 'hole': 1, 'ok': false},
      ]);
      expect(s.madeParOn(1, 1), isTrue);
      expect(s.madeParOn(2, 1), isFalse);
      expect(s.madeParOn(3, 1), isNull);
    });

    testWidgets('the sandy row is disabled and says why', (t) async {
      await t.pumpWidget(_wrap(const SizedBox(
        height: 600,
        child: PokerTickSheet(
          title: 'Paul L · hole 5',
          firstName: 'Paul',
          offered: [
            PokerCatalogEntry(
                slug: 'sandy', label: 'Sandy', cards: 1, penalty: false, entry: 'tick'),
            PokerCatalogEntry(
                slug: 'oneputt', label: 'One-putt', cards: 1, penalty: false, entry: 'tick'),
          ],
          initial: {'sandy'},
          penalty: 2,
          sandyBlocked: 'Needs net par or better',
        ),
      )));
      expect(find.text('Needs net par or better'), findsOneWidget);
      final sandy = t.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, 'Sandy'));
      expect(sandy.onChanged, isNull);
      expect(sandy.value, isFalse);        // the blocked tick is not offered
      final one = t.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, 'One-putt'));
      expect(one.onChanged, isNotNull);
    });

    testWidgets('while the score is not in it is ticked but says it waits',
        (t) async {
      await t.pumpWidget(_wrap(const SizedBox(
        height: 600,
        child: PokerTickSheet(
          title: 'x',
          firstName: 'Paul',
          offered: [
            PokerCatalogEntry(
                slug: 'sandy', label: 'Sandy', cards: 1, penalty: false, entry: 'tick'),
          ],
          initial: {},
          penalty: 2,
          sandyNote: 'counts once his score is in, at par or better',
        ),
      )));
      expect(find.textContaining('counts once his score is in'), findsOneWidget);
      final sandy = t.widget<CheckboxListTile>(find.byType(CheckboxListTile));
      expect(sandy.onChanged, isNotNull);
    });
  });
}

void basisTests() {
  group('the strokes-off checkbox', () {
    test('the setup screen has one checkbox for birdie, eagle and sandy', () {
      final src =
          File('lib/screens/poker_golf_setup_screen.dart').readAsStringSync();
      expect(src, contains('Poker Golf uses strokes off'));
      expect(src, isNot(contains('Sandy needs par or better')));
      expect(src, isNot(contains('sandyNeedsPar')));
      // it maps to the server's own basis names
      expect(src, contains("'net_so'"));
      expect(src, contains("'gross'"));
    });
  });
}

void hubTests() {
  group('the hub does not offer a conflicting side game', () {
    test('Add side game filters against the side games already on', () {
      final src = File('lib/screens/round_screen.dart').readAsStringSync();
      final at = src.indexOf("final eligible = sideGamesFor(primary,");
      expect(at, greaterThan(0));
      final window = src.substring(at, src.indexOf('.toList();', at));
      expect(window, contains('gamesCompatible(m.id, g)'));
    });

    test('so Spots is not offered once Poker Golf is on, and the reverse', () {
      for (final primary in [GameIds.skins, GameIds.strokePlay, GameIds.nassau]) {
        final offered = sideGamesFor(primary, size: 4)
            .where((m) => gamesCompatible(m.id, GameIds.pokerGolf))
            .map((m) => m.id);
        expect(offered, isNot(contains(GameIds.spots)));
        final offered2 = sideGamesFor(primary, size: 4)
            .where((m) => gamesCompatible(m.id, GameIds.spots))
            .map((m) => m.id);
        expect(offered2, isNot(contains(GameIds.pokerGolf)));
      }
    });
  });
}

void dealLogTests() {
  group('the Poker tab says what each card was for', () {
    testWidgets('a line per spot with the hole, golfer and event', (t) async {
      final s = _load('poker_golf_mid.json');
      await t.pumpWidget(_wrap(PokerBoard(summary: s)));
      expect(find.text('HOW THE CARDS WERE DEALT'), findsOneWidget);
      // every event the server logged is named on the tab
      for (final h in s.holes) {
        for (final e in h.events) {
          expect(find.text(e.label), findsWidgets);
        }
        expect(find.text('Hole ${h.hole}'), findsWidgets);
      }
    });

    testWidgets('penalties are in the log too, with their price', (t) async {
      final s = _load('poker_golf_mid.json');
      final withPen = s.holes.expand((h) => h.events).any((e) => e.penalty);
      await t.pumpWidget(_wrap(PokerBoard(summary: s)));
      if (withPen) expect(find.textContaining('\u2212\$'), findsWidgets);
    });
  });
}

void onePuttTests() {
  group('an impossible one-putt', () {
    test('the summary reports where, and why', () {
      final s = PokerGolfSummary.fromJson({
        ...jsonDecode(File('test/fixtures/poker_golf_mid.json').readAsStringSync())
            as Map<String, dynamic>,
        'tick_blocked': [
          {'player_id': 7, 'hole': 3, 'kind': 'oneputt',
           'reason': 'A greenie is on in one, so a 3 is 2 putts'},
          {'player_id': 7, 'hole': 3, 'kind': 'threeputt',
           'reason': 'A 3-putt on a par 3 cannot be a 3'},
        ],
      });
      expect(s.blockedReason(7, 3, 'oneputt'), contains('2 putts'));
      expect(s.blockedReason(7, 3, 'threeputt'), contains('par 3'));
      expect(s.blockedReason(7, 4, 'oneputt'), isNull);
      expect(s.blockedReason(8, 3, 'oneputt'), isNull);
    });

    testWidgets('the sheet disables One-putt and says why', (t) async {
      await t.pumpWidget(_wrap(const SizedBox(
        height: 600,
        child: PokerTickSheet(
          title: 'Jim · hole 3',
          firstName: 'Jim',
          offered: [
            PokerCatalogEntry(
                slug: 'oneputt', label: 'One-putt', cards: 1, penalty: false, entry: 'tick'),
            PokerCatalogEntry(
                slug: 'chipin', label: 'Chip-in', cards: 2, penalty: false, entry: 'tick'),
          ],
          initial: {'oneputt'},
          penalty: 2,
          blocked: {'oneputt': 'A greenie is on in one, so a 3 is 2 putts'},
        ),
      )));
      expect(find.textContaining('2 putts'), findsOneWidget);
      final one = t.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, 'One-putt'));
      expect(one.onChanged, isNull);
      expect(one.value, isFalse);
      final chip = t.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, 'Chip-in'));
      expect(chip.onChanged, isNotNull);
    });

    testWidgets('a 3-putt is disabled the same way, penalty rows included',
        (t) async {
      await t.pumpWidget(_wrap(const SizedBox(
        height: 600,
        child: PokerTickSheet(
          title: 'Jim · hole 3',
          firstName: 'Jim',
          offered: [
            PokerCatalogEntry(
                slug: 'threeputt', label: '3-putt', cards: 0, penalty: true, entry: 'tick'),
          ],
          initial: {'threeputt'},
          penalty: 2,
          blocked: {'threeputt': 'A 3-putt on a par 3 cannot be a 3'},
        ),
      )));
      expect(find.textContaining('par 3 cannot'), findsOneWidget);
      final w = t.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, '3-putt'));
      expect(w.onChanged, isNull);
      expect(w.value, isFalse);
    });

    testWidgets('a sandy and a chip-in are disabled beside a greenie',
        (t) async {
      const why = 'A greenie is on the green from the tee';
      await t.pumpWidget(_wrap(const SizedBox(
        height: 600,
        child: PokerTickSheet(
          title: 'Jim · hole 3',
          firstName: 'Jim',
          offered: [
            PokerCatalogEntry(
                slug: 'sandy', label: 'Sandy', cards: 1, penalty: false, entry: 'tick'),
            PokerCatalogEntry(
                slug: 'chipin', label: 'Chip-in', cards: 2, penalty: false, entry: 'tick'),
            PokerCatalogEntry(
                slug: 'oneputt', label: 'One-putt', cards: 1, penalty: false, entry: 'tick'),
          ],
          initial: {'sandy', 'chipin'},
          penalty: 2,
          blocked: {'sandy': why, 'chipin': why},
        ),
      )));
      for (final label in ['Sandy', 'Chip-in']) {
        final w = t.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, label));
        expect(w.onChanged, isNull, reason: label);
        expect(w.value, isFalse, reason: label);
      }
      final one = t.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, 'One-putt'));
      expect(one.onChanged, isNotNull);
    });

    test('a refusal from the server is shown, not a generic message', () {
      final w = File('lib/widgets/poker_golf.dart').readAsStringSync();
      expect(w, contains('_pokerMoan(friendlyError(e))'));
    });
  });

  group('answering the greenie brings the golfer back into view', () {
    final mixin = File('lib/widgets/poker_golf.dart').readAsStringSync();
    final screen = File('lib/screens/score_entry_screen.dart').readAsStringSync();

    test('a pick and a clear both announce the answer', () {
      final pick = mixin.indexOf('Future<void> _pokerGreenie(');
      final clear = mixin.indexOf('Future<void> _pokerClearGreenie(');
      final end = mixin.indexOf('Future<void> openPokerSheet(');
      expect(mixin.substring(pick, clear), contains('pokerGreenieAnswered();'));
      expect(mixin.substring(clear, end), contains('pokerGreenieAnswered();'));
    });

    test('score entry turns it into the scroll', () {
      expect(screen, contains('void pokerGreenieAnswered() => _revealActiveRow();'));
    });
  });
}
