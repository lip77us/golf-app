/// widgets/playing_card.dart
/// -------------------------
/// A playing card, drawn from text — no images. White, 5px radius, 1px
/// `#CAD6CD` border, rank above the suit in 700 weight; hearts and diamonds
/// `#C62828`. Three sizes from the Poker Golf design: 24×33 in lists, 34×46
/// on the settled card, 20×27 on the lock screen.
library;

import 'package:flutter/material.dart';

import '../api/poker_golf_models.dart';

const Color kCardRed = Color(0xFFC62828);
const Color kCardInk = Color(0xFF0B1F1A);
const Color kCardBorder = Color(0xFFCAD6CD);

enum PlayingCardSize {
  list(24, 33, 11),
  large(34, 46, 15),
  small(20, 27, 9);

  final double w, h, font;
  const PlayingCardSize(this.w, this.h, this.font);
}

class PlayingCard extends StatelessWidget {
  final PokerCard card;
  final PlayingCardSize size;

  /// Dim to 35% — a card that is held but not in the best five.
  final bool dim;

  /// A mint ring on a card dealt this hole.
  final bool ring;

  const PlayingCard({
    super.key,
    required this.card,
    this.size = PlayingCardSize.list,
    this.dim = false,
    this.ring = false,
  });

  @override
  Widget build(BuildContext context) {
    final colour = card.isRed ? kCardRed : kCardInk;
    final face = Container(
      width: size.w,
      height: size.h,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
            color: ring ? const Color(0xFF1D9E75) : kCardBorder,
            width: ring ? 2 : 1),
      ),
      // FittedBox so a glyph taller than the card (large type, a different
      // font) shrinks instead of overflowing it.
      child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(card.face,
                  style: TextStyle(
                      fontSize: size.font,
                      height: 1,
                      fontWeight: FontWeight.w700,
                      color: colour)),
              Text(card.symbol,
                  style: TextStyle(
                      fontSize: size.font,
                      height: 1.05,
                      fontWeight: FontWeight.w700,
                      color: colour)),
            ],
          )),
    );
    return Semantics(
      label: card.label,
      child: Opacity(opacity: dim ? .35 : 1, child: face),
    );
  }
}

/// A row of cards. The golfer's best five are lit and the rest sit at 35%,
/// which is the design's way of saying "these are the ones that count".
/// Fifteen cards wrap rather than scroll, so every one is visible at once.
class CardRow extends StatelessWidget {
  final List<PokerCard> cards;
  final PlayingCardSize size;

  /// Labels of cards to ring (dealt this hole).
  final Set<String> ringed;

  /// Dim cards outside the best five. Off on a hand of five or fewer.
  final bool dimRest;

  const CardRow({
    super.key,
    required this.cards,
    this.size = PlayingCardSize.list,
    this.ringed = const {},
    this.dimRest = true,
  });

  @override
  Widget build(BuildContext context) {
    final anyDim = dimRest && cards.length > 5;
    return Wrap(spacing: 3, runSpacing: 3, children: [
      for (final c in cards)
        PlayingCard(
          card: c,
          size: size,
          dim: anyDim && !c.best,
          ring: ringed.contains(c.label),
        ),
    ]);
  }
}
