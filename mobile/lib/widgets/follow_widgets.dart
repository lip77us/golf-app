/// widgets/follow_widgets.dart
/// The pieces of "Follow a golfer" that appear on other screens
/// (handoff-follow-a-golfer): the Follow card on the golfer sheet, the
/// request card (dark on My Golfers, white on Home), and the Private line
/// above Start round.
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../api/models.dart';
import '../theme/halved_brand.dart';
import 'golfer_avatar.dart';

/// Where I stand with one golfer.
enum FollowState { follow, requested, following }

/// Follow card at the top of the golfer sheet.  Four states in the design:
/// Follow, Requested (grey), Following ✓, and nothing for a golfer who is not
/// on Halved (the caller simply does not draw it).
class FollowCard extends StatelessWidget {
  final String firstName;
  final FollowState state;
  final bool busy;
  final VoidCallback? onFollow;
  const FollowCard({
    super.key,
    required this.firstName,
    required this.state,
    this.busy = false,
    this.onFollow,
  });

  @override
  Widget build(BuildContext context) {
    final String title;
    final String sub;
    switch (state) {
      case FollowState.follow:
        title = 'Follow $firstName’s rounds';
        sub = 'When $firstName tees it up, his round comes to your lock screen.';
        break;
      case FollowState.requested:
        title = 'Request sent';
        sub = '$firstName approves it once. You’ll get a notice when he does.';
        break;
      case FollowState.following:
        title = 'Following';
        sub = 'You’ll see $firstName’s rounds from his first score.';
        break;
    }
    Widget trailing;
    switch (state) {
      case FollowState.follow:
        trailing = FilledButton(
          onPressed: busy ? null : onFollow,
          style: FilledButton.styleFrom(
              backgroundColor: Halved.pine,
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 20)),
          child: const Text('Follow'),
        );
        break;
      case FollowState.requested:
        trailing = _pill('Requested', Halved.muted, const Color(0xFFEDEFEA));
        break;
      case FollowState.following:
        trailing = _pill('Following ✓', Halved.pine, const Color(0xFFDCEBE1));
        break;
    }
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Halved.cardBorder)),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                style: Halved.body(color: Halved.deepPine, weight: FontWeight.w800)),
            const SizedBox(height: 2),
            Text(sub, style: Halved.body(color: Halved.muted)),
          ]),
        ),
        const SizedBox(width: 12),
        trailing,
      ]),
    );
  }

  static Widget _pill(String t, Color fg, Color bg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration:
            BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
        child: Text(t, style: Halved.body(color: fg, weight: FontWeight.w800)),
      );
}

/// "Jim Hart wants to follow your rounds" — one request, or several.
///
/// [dark] is the My Golfers treatment; the default is Home's white card with
/// a pale-mint border.  One request answers right here (Not now / Approve);
/// two or more collapse to a single **Review ›** that opens Settings >
/// Following, because answering several at once from a card is how a wrong tap
/// approves the wrong person.
class FollowRequestCard extends StatelessWidget {
  final List<FollowRow> requests;
  final bool dark;
  final VoidCallback onApprove;
  final VoidCallback onDecline;
  final VoidCallback onReview;
  const FollowRequestCard({
    super.key,
    required this.requests,
    required this.onApprove,
    required this.onDecline,
    required this.onReview,
    this.dark = false,
  });

  /// "Jim Hart", "Jim Hart and Kim Lu", "Jim Hart, Kim Lu and Al Brandt".
  static String names(List<FollowRow> r) {
    final n = [for (final x in r) x.name];
    if (n.length == 1) return n.first;
    if (n.length == 2) return '${n[0]} and ${n[1]}';
    return '${n.sublist(0, n.length - 1).join(', ')} and ${n.last}';
  }

  @override
  Widget build(BuildContext context) {
    if (requests.isEmpty) return const SizedBox.shrink();
    final one = requests.length == 1;
    final fg = dark ? Colors.white : Halved.deepPine;
    final sub = dark ? const Color(0xFFB9CFC4) : Halved.muted;
    final title = '${names(requests)} ${one ? 'wants' : 'want'} '
        'to follow your rounds';
    final body = one
        ? (dark
            ? 'He’d watch every round you play from your first score, money '
                'included, with it on his lock screen. You can make any round '
                'private, and remove him any time.'
            : 'They’d watch from your first score, money included.')
        : '${requests.length} requests waiting';

    Widget btn(String label, VoidCallback f, {required bool primary}) =>
        Expanded(
          child: SizedBox(
            height: 44,
            child: FilledButton(
              onPressed: f,
              style: FilledButton.styleFrom(
                  elevation: 0,
                  backgroundColor: primary
                      ? (dark ? Halved.brightMint : Halved.pine)
                      : (dark ? const Color(0xFF28463B) : const Color(0xFFEDEFEA)),
                  foregroundColor: primary
                      ? (dark ? Halved.deepPine : Colors.white)
                      : (dark ? Colors.white : Halved.muted),
                  shape: const StadiumBorder()),
              child: Text(label,
                  style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
        );

    return Container(
      margin: EdgeInsets.only(bottom: dark ? 14 : 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: dark ? Halved.deepPine : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: dark ? null : Border.all(color: const Color(0xFFBFE5D0), width: 1.5),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (!dark) ...[
            SizedBox(
              width: one ? 36 : 36.0 + 14 * (requests.length.clamp(1, 3) - 1),
              height: 36,
              child: Stack(children: [
                for (var i = 0; i < requests.length.clamp(1, 3); i++)
                  Positioned(
                      left: i * 14.0,
                      child: GolferAvatar(
                          name: requests[i].name, onHalved: false, size: 36)),
              ]),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: GoogleFonts.schibstedGrotesk(
                      fontSize: 16, fontWeight: FontWeight.w700, color: fg)),
              const SizedBox(height: 3),
              Text(body, style: Halved.body(color: sub)),
            ]),
          ),
        ]),
        const SizedBox(height: 12),
        if (one)
          Row(children: [
            btn('Not now', onDecline, primary: false),
            const SizedBox(width: 10),
            btn('Approve', onApprove, primary: true),
          ])
        else
          Row(children: [
            btn('Review ›', onReview, primary: true),
          ]),
      ]),
    );
  }
}

/// The one quiet line above Start round: `Your 4 followers will see this
/// round · Private [switch]`.  Drawn only when the golfer has followers.
class PrivateFromFollowersLine extends StatelessWidget {
  final int followers;
  final bool isPrivate;
  final ValueChanged<bool> onChanged;
  const PrivateFromFollowersLine({
    super.key,
    required this.followers,
    required this.isPrivate,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final text = isPrivate
        ? 'Private: only your group will see it'
        : 'Your $followers follower${followers == 1 ? '' : 's'} '
            '${followers == 1 ? 'will' : 'will'} see this round';
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        Flexible(
            child: Text(text,
                textAlign: TextAlign.end,
                style: Halved.body(color: Halved.muted))),
        if (!isPrivate) ...[
          const SizedBox(width: 8),
          Text('Private', style: Halved.body(color: Halved.muted)),
        ],
        Switch(
            value: isPrivate,
            activeThumbColor: Colors.white,
            activeTrackColor: Halved.pine,
            onChanged: onChanged),
      ]),
    );
  }
}
