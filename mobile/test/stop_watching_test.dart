// Stop watching (handoff-stop-watching).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:golf_mobile/api/models.dart';
import 'package:golf_mobile/utils/stop_watching.dart';

String _src(String p) => File(p).readAsStringSync();

void main() {
  group('the list row knows why it is there', () {
    test('a follow carries who, a direct invite does not', () {
      final f = SharedRoundSummary.fromJson({
        'id': 1, 'course_name': 'Bandon Trails', 'status': 'in_progress',
        'via_follow': true, 'followed_name': 'Richard Mayers',
      });
      expect(f.viaFollow, isTrue);
      expect(f.followedName, 'Richard Mayers');
      final d = SharedRoundSummary.fromJson(
          {'id': 2, 'course_name': 'Tilden', 'status': 'in_progress'});
      expect(d.viaFollow, isFalse);
      expect(d.followedName, isNull);   // an older server says nothing
    });
  });

  group('the follow sheet asks one question', () {
    Future<StopChoice?> open(WidgetTester t, {required String tap}) async {
      StopChoice? got;
      var done = false;
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  got = await askStopChoice(ctx,
                      title: 'Bandon Trails', followedName: 'Richard');
                  done = true;
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.text('Stop watching Bandon Trails?'), findsOneWidget);
      expect(find.textContaining('you follow Richard'), findsOneWidget);
      expect(find.text('His next round still comes to you.'), findsOneWidget);
      expect(find.text('Stops this round and all his future ones.'),
          findsOneWidget);
      await t.tap(find.text(tap));
      await t.pumpAndSettle();
      expect(done, isTrue);
      return got;
    }

    testWidgets('this round only', (t) async {
      expect(await open(t, tap: 'Stop watching this round'),
          StopChoice.thisRound);
    });

    testWidgets('unfollow names him', (t) async {
      expect(await open(t, tap: 'Unfollow Richard'), StopChoice.unfollow);
    });

    testWidgets('cancel stops nothing', (t) async {
      expect(await open(t, tap: 'Cancel'), isNull);
    });
  });

  group('it is wired everywhere a watcher looks', () {
    test('the client has both verbs for rounds and tournaments', () {
      final c = _src('lib/api/client.dart');
      expect(c, contains('Future<void> stopWatching('));
      expect(c, contains('Future<void> undoStopWatching('));
      expect(c, contains("'tournaments' : 'rounds'"));
      expect(c, contains('/stop-watching/'));
    });

    test('Rounds: a watched round gets Stop watching INSTEAD of Remove', () {
      final s = _src('lib/screens/casual_rounds_list_screen.dart');
      final at = s.indexOf('_RoundItem _watchedItem(');
      final watched = s.substring(at, s.indexOf('\n}\n', at));
      expect(watched, contains('onStopWatching'));
      expect(watched, isNot(contains('onRemove')),
          reason: 'it replaces Remove from my list on watched rounds');
      // rounds you play in keep Remove from my list
      final shared = s.substring(
          s.indexOf('_RoundItem _sharedItem('), at);
      expect(shared, contains('onRemove'));
      expect(s, contains('Icons.visibility_off,'));
      expect(s, contains("'following \${item.followedName}'"));
    });

    test('Tournaments: the Observing card can stop too', () {
      final s = _src('lib/screens/tournament_list_screen.dart');
      expect(s, contains('stopWatching('));
      expect(s, contains("'Stop watching'"));
    });

    test('a watched round\'s ⋯ menu ends with Stop watching', () {
      final s = _src('lib/screens/leaderboard_screen.dart');
      expect(s, contains("value: 'stop_watching'"));
      expect(s, contains('if (widget.watching != null)'));
      // and it leaves the screen once it has stopped
      expect(s, contains('if (stopped && mounted) nav.pop();'));
    });

    test('the tournament board has the same menu item and passes it on', () {
      final t = _src('lib/screens/tournament_leaderboard_screen.dart');
      expect(t, contains("value: 'stop_watching'"));
      expect(t, contains('if (widget.watching != null)'));
      expect(t, contains('tournament: true,'));
      expect(t, contains('if (stopped && mounted) nav.pop();'));
      final o = _src('lib/utils/shared_round.dart');
      expect(o, contains('watching: WatchingInfo('));
    });

    test('there is ONE WatchingInfo, in the util', () {
      expect(_src('lib/utils/stop_watching.dart'), contains('class WatchingInfo'));
      expect(_src('lib/screens/leaderboard_screen.dart'),
          isNot(contains('class WatchingInfo')));
    });

    test('the watcher\'s open passes the facts the menu needs', () {
      final s = _src('lib/utils/shared_round.dart');
      expect(s, contains("'watchingName': r.courseName"));
      expect(s, contains("'watchingViaFollow': r.viaFollow"));
      final m = _src('lib/main.dart');
      expect(m, contains("args['watchingName']"));
    });
  });

  group('the behaviour the design specifies', () {
    test('no confirmation, a six second Undo', () {
      final s = _src('lib/utils/stop_watching.dart');
      expect(s, contains('Duration(seconds: 6)'));
      expect(s, contains("label: 'Undo'"));
      expect(s, contains("'Stopped watching \$name'"));
      expect(s, isNot(contains('AlertDialog')));
    });

    test('the follow question is asked only for a follow', () {
      final s = _src('lib/utils/stop_watching.dart');
      expect(s, contains('if (viaFollow && followedName != null)'));
    });

    test('the button is pine, not danger red', () {
      final s = _src('lib/screens/casual_rounds_list_screen.dart');
      final at = s.indexOf("key: const ValueKey('stop-watching')");
      final btn = s.substring(at, at + 400);
      expect(btn, contains('Halved.pine'));
      expect(btn, isNot(contains('_danger')));
    });
  });
}
