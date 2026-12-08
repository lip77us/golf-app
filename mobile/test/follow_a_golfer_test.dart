import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:golf_mobile/api/models.dart';
import 'package:golf_mobile/widgets/follow_widgets.dart';

FollowRow _r(int id, String name) =>
    FollowRow(id: id, userId: id, name: name, status: 'requested');

Widget _wrap(Widget w) => MaterialApp(home: Scaffold(body: SingleChildScrollView(child: w)));

void main() {
  group('request card', () {
    testWidgets('one request answers right there', (t) async {
      var approved = 0, declined = 0;
      await t.pumpWidget(_wrap(FollowRequestCard(
        requests: [_r(1, 'Jim Hart')],
        onApprove: () => approved++,
        onDecline: () => declined++,
        onReview: () {},
      )));
      expect(find.text('Jim Hart wants to follow your rounds'), findsOneWidget);
      await t.tap(find.text('Approve'));
      await t.tap(find.text('Not now'));
      expect([approved, declined], [1, 1]);
    });

    testWidgets('two or more collapse to one Review button', (t) async {
      var review = 0;
      await t.pumpWidget(_wrap(FollowRequestCard(
        requests: [_r(1, 'Jim Hart'), _r(2, 'Kim Lu')],
        onApprove: () => fail('must not approve from the card'),
        onDecline: () => fail('must not decline from the card'),
        onReview: () => review++,
      )));
      expect(find.text('Jim Hart and Kim Lu want to follow your rounds'),
          findsOneWidget);
      expect(find.text('2 requests waiting'), findsOneWidget);
      expect(find.text('Approve'), findsNothing);
      await t.tap(find.text('Review ›'));
      expect(review, 1);
    });

    testWidgets('draws nothing when nothing is waiting', (t) async {
      await t.pumpWidget(_wrap(FollowRequestCard(
          requests: const [],
          onApprove: () {}, onDecline: () {}, onReview: () {})));
      expect(find.byType(Container), findsNothing);
    });

    test('names reads as a sentence', () {
      expect(FollowRequestCard.names([_r(1, 'A'), _r(2, 'B'), _r(3, 'C')]),
          'A, B and C');
    });
  });

  group('follow card', () {
    testWidgets('the four states', (t) async {
      for (final (s, text) in [
        (FollowState.follow, 'Follow Dave’s rounds'),
        (FollowState.requested, 'Request sent'),
        (FollowState.following, 'Following'),
      ]) {
        await t.pumpWidget(_wrap(
            FollowCard(firstName: 'Dave', state: s, onFollow: () {})));
        expect(find.text(text), findsWidgets);
      }
    });

    testWidgets('only the Follow state has a button', (t) async {
      var taps = 0;
      await t.pumpWidget(_wrap(FollowCard(
          firstName: 'Dave', state: FollowState.requested, onFollow: () => taps++)));
      expect(find.byType(FilledButton), findsNothing);
      await t.pumpWidget(_wrap(FollowCard(
          firstName: 'Dave', state: FollowState.follow, onFollow: () => taps++)));
      await t.tap(find.byType(FilledButton));
      expect(taps, 1);
    });
  });

  group('private line', () {
    testWidgets('says what the switch does', (t) async {
      await t.pumpWidget(_wrap(PrivateFromFollowersLine(
          followers: 4, isPrivate: false, onChanged: (_) {})));
      expect(find.text('Your 4 followers will see this round'), findsOneWidget);
      await t.pumpWidget(_wrap(PrivateFromFollowersLine(
          followers: 4, isPrivate: true, onChanged: (_) {})));
      expect(find.text('Private: only your group will see it'), findsOneWidget);
    });

    testWidgets('one follower is singular', (t) async {
      await t.pumpWidget(_wrap(PrivateFromFollowersLine(
          followers: 1, isPrivate: false, onChanged: (_) {})));
      expect(find.text('Your 1 follower will see this round'), findsOneWidget);
    });
  });

  group('model', () {
    test('followOf matches a roster number however it is written', () {
      final d = FollowingData(following: [
        const FollowRow(id: 1, userId: 2, name: 'Dave', status: 'approved',
            phone: '+13105550102'),
      ]);
      expect(d.followOf('(310) 555-0102')?.id, 1);
      expect(d.followOf('310-555-0102')?.id, 1);
      expect(d.followOf('+1 310 555 0199'), isNull);
      expect(d.followOf(''), isNull);
    });

    test('playing-now subline', () {
      final r = FollowRow.fromJson({
        'id': 1, 'user_id': 2, 'name': 'Dave', 'status': 'approved',
        'phone': '+13105550102',
        'playing_now': {'course': 'Claremont', 'thru': 7},
      });
      expect(r.playingNow, 'Playing now · Claremont, thru 7');
    });
  });

  test('Following is one tap from Profile, not buried in Settings', () {
    final src = File('lib/screens/profile_screen.dart').readAsStringSync();
    expect(src, contains("'Following'"));
    expect(src, contains("pushNamed('/following')"));
  });
}
