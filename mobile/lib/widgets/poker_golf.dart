/// widgets/poker_golf.dart
/// -----------------------
/// Everything Poker Golf draws outside its setup screen: the `+ Spot` button
/// and tick sheet, the greenie pick, the after-hole tray, the deck meter, and
/// the leaderboard board. **None of it ranks a hand or works out money** —
/// the server deals, ranks and settles (`services/poker_golf.py`), and a
/// second copy of those rules here is how the tray and the board would
/// disagree.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/poker_golf_models.dart';
import '../providers/auth_provider.dart';
import '../providers/round_provider.dart';
import '../theme/halved_brand.dart';
import 'error_view.dart';
import 'playing_card.dart';

const Color _kPenalty = Color(0xFFD9822B);
const Color _kDealGreen = Color(0xFF1D9E75);

String pokerMoney(double v, {bool sign = false}) {
  final s = v.abs() % 1 == 0 ? v.abs().toStringAsFixed(0) : v.abs().toStringAsFixed(2);
  if (!sign) return '\$$s';
  if (v > 0) return '+\$$s';
  if (v < 0) return '−\$$s';
  return '\$0';
}

String _cards(int n) => '$n card${n == 1 ? '' : 's'}';

/// What a golfer's button reads: `+ Spot`, or green / orange count badges.
class PokerAddButton extends StatelessWidget {
  final int cards;
  final List<String> ticked;      // hand-ticked cards-dealing labels
  final List<String> penalties;   // penalty labels
  final VoidCallback onTap;
  final bool focused;

  const PokerAddButton({
    super.key,
    required this.cards,
    required this.ticked,
    required this.penalties,
    required this.onTap,
    this.focused = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final empty = ticked.isEmpty && penalties.isEmpty;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Ink(
          decoration: BoxDecoration(
            color: theme.colorScheme.primary.withValues(alpha: empty ? .07 : .12),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
                color: theme.colorScheme.primary
                    .withValues(alpha: focused ? 1 : .5),
                width: focused ? 2 : 1),
          ),
          child: Container(
            constraints: const BoxConstraints(minHeight: 36),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (empty) ...[
                Icon(Icons.add_circle_outline,
                    size: 17, color: theme.colorScheme.primary),
                const SizedBox(width: 5),
                Text('Spot',
                    style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w600)),
              ] else ...[
                for (final t in ticked) _Badge('1 $t', _kDealGreen),
                for (final p in penalties) _Badge('1 Penalty: $p', _kPenalty),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final String text;
  final Color colour;
  const _Badge(this.text, this.colour);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(right: 4),
        child: Text(text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 12, fontWeight: FontWeight.w700, color: colour)),
      );
}

/// The tick sheet: `<Name> · hole N`. Cards go to him; penalties go in the pot.
class PokerTickSheet extends StatefulWidget {
  final String title;
  final String firstName;
  final List<PokerCatalogEntry> offered;   // tick-entry kinds only
  final Set<String> initial;
  final double penalty;
  final bool greenieOnThisHole;

  /// Why Sandy cannot be ticked (the golfer did not make par), or null.
  final String? sandyBlocked;

  /// Shown under Sandy while his score is not in yet.
  final String? sandyNote;

  /// Why a kind cannot be ticked (slug -> reason): a one-putt beside a
  /// greenie and a 3, a 3-putt on a par 3 with a par or a greenie.
  final Map<String, String> blocked;

  const PokerTickSheet({
    super.key,
    required this.title,
    required this.firstName,
    required this.offered,
    required this.initial,
    required this.penalty,
    this.greenieOnThisHole = false,
    this.sandyBlocked,
    this.sandyNote,
    this.blocked = const {},
  });

  @override
  State<PokerTickSheet> createState() => _PokerTickSheetState();
}

class _PokerTickSheetState extends State<PokerTickSheet> {
  late final Set<String> _picked = {
    for (final k in widget.initial)
      if (!(k == 'sandy' && widget.sandyBlocked != null) &&
          !widget.blocked.containsKey(k))
        k
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final deals = widget.offered.where((e) => !e.penalty).toList();
    final pens = widget.offered.where((e) => e.penalty).toList();
    final nCards = deals
        .where((e) => _picked.contains(e.slug))
        .fold<int>(0, (a, e) => a + e.cards);
    final nPen = pens.where((e) => _picked.contains(e.slug)).length;
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 0, 20, MediaQuery.of(context).viewInsets.bottom + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.title,
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 2),
          Text(
              'Cards go to ${widget.firstName}, and penalties go into the pot.',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 8),
          if (deals.isNotEmpty) ...[
            _label('DEALS A CARD', _kDealGreen),
            for (final e in deals)
              CheckboxListTile(
                value: _picked.contains(e.slug),
                onChanged: _blocked(e.slug)
                    ? null
                    : (on) => setState(() {
                          if (on == true) {
                            _picked.add(e.slug);
                            // A chip-in has no putts, so it and a one-putt
                            // clear each other (12 Dec design).
                            if (e.slug == 'chipin') _picked.remove('oneputt');
                            if (e.slug == 'oneputt') _picked.remove('chipin');
                          } else {
                            _picked.remove(e.slug);
                          }
                        }),
                title: Text(e.label),
                subtitle: Text(
                    widget.blocked.containsKey(e.slug)
                        ? widget.blocked[e.slug]!
                    : e.slug == 'sandy' && widget.sandyBlocked != null
                        ? widget.sandyBlocked!
                        : e.slug == 'sandy' && widget.sandyNote != null
                            ? '${_cards(e.cards)} · ${widget.sandyNote}'
                            : _cards(e.cards)),
                controlAffinity: ListTileControlAffinity.trailing,
                dense: true,
              ),
          ],
          if (pens.isNotEmpty) ...[
            _label('PENALTY · ${pokerMoney(widget.penalty)} INTO THE POT',
                _kPenalty),
            for (final e in pens)
              CheckboxListTile(
                value: _picked.contains(e.slug),
                onChanged: _blocked(e.slug)
                    ? null
                    : (on) => setState(() => on == true
                        ? _picked.add(e.slug)
                        : _picked.remove(e.slug)),
                title: Text(e.label),
                subtitle: widget.blocked.containsKey(e.slug)
                    ? Text(widget.blocked[e.slug]!)
                    : null,
                controlAffinity: ListTileControlAffinity.trailing,
                dense: true,
              ),
          ],
          if (widget.greenieOnThisHole)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                  'The greenie is picked below this sheet, on the hole.',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => Navigator.of(context).pop(_picked.toList()),
              child: Text(nPen == 0
                  ? 'Done · ${_cards(nCards)}'
                  : 'Done · ${_cards(nCards)} · $nPen penalty'),
            ),
          ),
        ],
      ),
    );
  }

  bool _blocked(String slug) =>
      (slug == 'sandy' && widget.sandyBlocked != null) ||
      widget.blocked.containsKey(slug);

  Widget _label(String t, Color c) => Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 2),
        child: Text(t,
            style: TextStyle(
                fontSize: 11,
                letterSpacing: .6,
                fontWeight: FontWeight.w800,
                color: c)),
      );
}

/// Greenie pick at the foot of a par 3: `Greenie · 1 card`, single select
/// plus Nobody. **No carry** — each greenie is one card.
class PokerGreenieCard extends StatelessWidget {
  final PokerGreenieHole hole;
  final List<({int id, String short})> players;
  final ValueChanged<int?> onPick;
  final VoidCallback? onClear;
  const PokerGreenieCard({
    super.key,
    required this.hole,
    required this.players,
    required this.onPick,
    this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: .45),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Greenie · 1 card',
            style: theme.textTheme.labelLarge
                ?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 2),
        Text(
            hole.missed
                ? '${hole.winnerShort ?? 'Closest'} was closest but did not '
                    'par it — no card.'
                : 'On the green in one, and a par to keep it.',
            style: theme.textTheme.bodySmall?.copyWith(
                color: hole.missed
                    ? theme.colorScheme.error
                    : theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final p in players)
            ChoiceChip(
              label: Text(p.short),
              selected: hole.winnerId == p.id,
              onSelected: (on) =>
                  on ? onPick(p.id) : (onClear == null ? onPick(p.id) : onClear!()),
            ),
          ChoiceChip(
            label: const Text('Nobody'),
            selected: hole.decided && hole.winnerId == null,
            onSelected: (on) =>
                on ? onPick(null) : (onClear == null ? onPick(null) : onClear!()),
          ),
        ]),
      ]),
    );
  }
}

/// `Deck ▬▬▬ 27 left`.
class DeckMeter extends StatelessWidget {
  final int left;
  final int total;
  final bool dark;
  const DeckMeter(
      {super.key, required this.left, this.total = 52, this.dark = false});

  @override
  Widget build(BuildContext context) {
    final fg = dark ? Colors.white70 : Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Text('Deck', style: TextStyle(fontSize: 12, color: fg)),
      const SizedBox(width: 6),
      SizedBox(
        width: 80,
        height: 6,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            value: total == 0 ? 0 : left / total,
            backgroundColor: fg.withValues(alpha: .25),
            valueColor: AlwaysStoppedAnimation(
                left <= 6 ? _kPenalty : _kDealGreen),
          ),
        ),
      ),
      const SizedBox(width: 6),
      Text('$left left',
          style: TextStyle(
              fontSize: 12, fontWeight: FontWeight.w700, color: fg)),
    ]);
  }
}

/// The hands, best first: name, hand name, every card face up with the best
/// five lit, and penalties in orange. Used by the tray and the board.
class PokerHands extends StatelessWidget {
  final PokerGolfSummary summary;
  final Set<String> ringed;       // card labels dealt this hole
  final bool dark;
  const PokerHands(
      {super.key, required this.summary, this.ringed = const {}, this.dark = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = dark ? Colors.white : Halved.deepPine;
    final sub = dark ? Colors.white60 : theme.colorScheme.onSurfaceVariant;
    return Column(children: [
      for (final p in summary.players)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text(p.shortName.isNotEmpty ? p.shortName : p.name,
                    style: TextStyle(
                        fontWeight: FontWeight.w800, fontSize: 14, color: fg)),
              ),
              Text(
                  p.best?.name ?? 'No cards',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: dark ? const Color(0xFF3BD89A) : Halved.mint)),
            ]),
            const SizedBox(height: 4),
            if (p.cards.isEmpty)
              Text('No cards yet',
                  style: TextStyle(fontSize: 12, color: sub))
            else
              CardRow(cards: p.cards, ringed: ringed),
            if (p.penalties > 0)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                    '${p.penalties} penalty · ${pokerMoney(p.penaltyAmount)}',
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: _kPenalty)),
              ),
          ]),
        ),
    ]);
  }
}

/// The dark tray after a hole is in: what was dealt, the pot, the deck, and
/// the hands. When the deck ran out ON this hole it becomes the settled card.
class PokerHoleTray extends StatelessWidget {
  final PokerGolfSummary summary;
  final int hole;
  const PokerHoleTray({super.key, required this.summary, required this.hole});

  @override
  Widget build(BuildContext context) {
    final log = summary.holeLog(hole);
    final dealt = <String>{
      for (final e in log?.events ?? const <PokerEvent>[])
        for (final c in e.cards) c.label
    };
    final emptyHere = summary.deckEmpty && summary.settledOn == hole;
    return Container(
      color: Halved.deepPine,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: emptyHere
          ? PokerSettledCard(summary: summary)
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text('HOLE $hole · POKER GOLF',
                    style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                        letterSpacing: .6,
                        fontWeight: FontWeight.w800)),
                const Spacer(),
                Text('Pot ${pokerMoney(summary.pot)}',
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 13)),
              ]),
              const SizedBox(height: 8),
              if (log == null || log.events.isEmpty)
                const Text('Nothing dealt on this hole.',
                    style: TextStyle(color: Colors.white60, fontSize: 13))
              else
                for (final e in log.events) _EventLine(e),
              const SizedBox(height: 8),
              DeckMeter(left: summary.left, dark: true),
              const Divider(color: Colors.white24, height: 20),
              PokerHands(summary: summary, ringed: dealt, dark: true),
            ]),
    );
  }
}

/// The cards dealt on THIS hole, and nothing else: a slim dark strip at the
/// foot of the hole card that appears only once a card has been dealt there
/// (Paul, 9 Dec 2026). The pot, deck and hands stay on the Poker tab.
bool pokerHasDeal(PokerGolfSummary s, int hole) =>
    s.holeLog(hole)?.events.isNotEmpty ?? false;

class PokerNewCards extends StatelessWidget {
  final PokerGolfSummary summary;
  final int hole;
  const PokerNewCards({super.key, required this.summary, required this.hole});

  @override
  Widget build(BuildContext context) {
    final events = summary.holeLog(hole)?.events ?? const <PokerEvent>[];
    if (events.isEmpty) return const SizedBox.shrink();
    return Container(
      color: Halved.deepPine,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('DEALT THIS HOLE',
            style: TextStyle(
                color: Colors.white70,
                fontSize: 11,
                letterSpacing: .6,
                fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        for (final e in events) _EventLine(e),
      ]),
    );
  }
}

class _EventLine extends StatelessWidget {
  final PokerEvent e;
  const _EventLine(this.e);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          SizedBox(
            width: 64,
            child: Text(e.shortName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 13)),
          ),
          Expanded(
            child: Text(e.label,
                style: const TextStyle(color: Colors.white70, fontSize: 13)),
          ),
          if (e.penalty)
            const Text('penalty',
                style: TextStyle(
                    color: _kPenalty,
                    fontWeight: FontWeight.w700,
                    fontSize: 12))
          else
            for (final c in e.cards)
              Padding(
                padding: const EdgeInsets.only(left: 3),
                child: PlayingCard(card: c, ring: true),
              ),
        ]),
      );
}

/// DECK EMPTY · POKER IS SETTLED — the winner and the pot, his five cards
/// large, the hand beaten, which card was last and what came too late.
class PokerSettledCard extends StatelessWidget {
  final PokerGolfSummary summary;
  final bool dark;
  const PokerSettledCard({super.key, required this.summary, this.dark = true});

  @override
  Widget build(BuildContext context) {
    final winner = summary.winners.isEmpty
        ? null
        : summary.player(summary.winners.first);
    final beaten = summary.players
        .where((p) => !summary.winners.contains(p.playerId) && p.best != null)
        .firstOrNull;
    final fg = dark ? Colors.white : Halved.deepPine;
    final sub = dark ? Colors.white70 : Colors.black54;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (summary.deckEmpty)
        const Text('DECK EMPTY · POKER IS SETTLED',
            style: TextStyle(
                color: Color(0xFF3BD89A),
                fontSize: 11,
                letterSpacing: .6,
                fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      if (summary.refunded || winner == null)
        Text('Nobody held a card — everyone gets their money back.',
            style: TextStyle(color: fg, fontSize: 14))
      else ...[
        Text(
            '${summary.winners.length > 1 ? 'Split' : winner.shortName} '
            '${summary.winners.length > 1 ? 'between ${summary.winners.length}' : 'wins'}'
            ' · ${pokerMoney(summary.pot)}',
            style: TextStyle(
                color: fg, fontWeight: FontWeight.w800, fontSize: 18)),
        const SizedBox(height: 8),
        Wrap(spacing: 4, children: [
          for (final c in winner.best!.five)
            PlayingCard(card: c, size: PlayingCardSize.large),
        ]),
        const SizedBox(height: 6),
        Text(winner.best!.name,
            style: TextStyle(color: fg, fontWeight: FontWeight.w700)),
        if (beaten != null)
          Text('Beat ${beaten.shortName}: ${beaten.best!.name}',
              style: TextStyle(color: sub, fontSize: 13)),
      ],
      if (summary.lastCard != null) ...[
        const SizedBox(height: 8),
        Row(children: [
          Text('Last card: ',
              style: TextStyle(color: sub, fontSize: 13)),
          PlayingCard(card: summary.lastCard!.card),
          Text('  to ${summary.lastCard!.shortName} on '
              '${summary.lastCard!.hole}',
              style: TextStyle(color: sub, fontSize: 13)),
        ]),
      ],
      if (summary.lost.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text(
            'Too late: ${summary.lost.map((x) => '${x.shortName} ${x.label} (${x.hole})').join(', ')}',
            style: TextStyle(color: sub, fontSize: 12)),
      ],
    ]);
  }
}

/// **What each card was for**: a line per spot, in the order it was dealt —
/// `Hole 3 · Jim · Greenie  [card]`, penalties in orange. The hands show what
/// a golfer holds and this says how he came to hold it; without it the tab was
/// a pile of cards with no way to check them against the round.
class PokerDealLog extends StatelessWidget {
  final PokerGolfSummary summary;
  const PokerDealLog({super.key, required this.summary});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (summary.holes.isEmpty) {
      return Text('Nothing has been dealt yet.',
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final h in summary.holes)
        for (final e in h.events)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              SizedBox(
                width: 54,
                child: Text('Hole ${h.hole}',
                    style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant)),
              ),
              SizedBox(
                width: 64,
                child: Text(e.shortName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 13)),
              ),
              Expanded(
                child: Text(e.label,
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: e.penalty ? _kPenalty : null)),
              ),
              if (e.penalty)
                Text('\u2212${pokerMoney(summary.penalty)}',
                    style: const TextStyle(
                        color: _kPenalty,
                        fontWeight: FontWeight.w700,
                        fontSize: 12))
              else
                for (final c in e.cards)
                  Padding(
                    padding: const EdgeInsets.only(left: 3),
                    child: PlayingCard(card: c),
                  ),
            ]),
          ),
      if (summary.lost.isNotEmpty) ...[
        const Divider(height: 18),
        Text('Too late — the deck was empty',
            style: theme.textTheme.labelSmall
                ?.copyWith(fontWeight: FontWeight.w800)),
        for (final x in summary.lost)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text('Hole ${x.hole} · ${x.shortName} · ${x.label}',
                style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant)),
          ),
      ],
    ]);
  }
}

/// The leaderboard's Poker tab: a row a golfer, best hand first, then the
/// pot and the deck; settled, each golfer's net.
class PokerBoard extends StatelessWidget {
  final PokerGolfSummary summary;
  const PokerBoard({super.key, required this.summary});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (!summary.configured) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Text('Poker Golf is not set up yet — open Game Setup on the '
            'round hub.'),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (summary.settled)
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
              color: Halved.deepPine, borderRadius: BorderRadius.circular(12)),
          child: PokerSettledCard(summary: summary),
        ),
      Card(
        elevation: 0,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: theme.colorScheme.outlineVariant)),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Pot ${pokerMoney(summary.pot)}',
                style: const TextStyle(
                    fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 4),
            Text(
                'Antes ${summary.anteCount} × ${pokerMoney(summary.ante)}'
                '${summary.penaltyCount > 0 ? '   Penalties ${summary.penaltyCount} × ${pokerMoney(summary.penalty)}' : ''}',
                style: theme.textTheme.bodySmall),
            const SizedBox(height: 6),
            DeckMeter(left: summary.left),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      Card(
        elevation: 0,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: theme.colorScheme.outlineVariant)),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(children: [
            PokerHands(summary: summary),
            if (summary.settled) ...[
              const Divider(height: 20),
              for (final p in summary.players)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(children: [
                    Expanded(child: Text(p.shortName)),
                    Text(pokerMoney(p.net, sign: true),
                        style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: p.net > 0
                                ? Halved.mint
                                : p.net < 0
                                    ? theme.colorScheme.error
                                    : null)),
                  ]),
                ),
            ],
          ]),
        ),
      ),
      const SizedBox(height: 12),
      Card(
        elevation: 0,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: theme.colorScheme.outlineVariant)),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('HOW THE CARDS WERE DEALT',
                style: TextStyle(
                    fontSize: 11,
                    letterSpacing: .6,
                    fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            PokerDealLog(summary: summary),
          ]),
        ),
      ),
    ]);
  }
}

/// Poker Golf capture for a score-entry screen: owns the tick sheet, the
/// greenie pick and the writes behind both (the Spots mixin's twin).
mixin PokerGolfCaptureMixin<T extends StatefulWidget> on State<T> {
  int? _pokerOpenFor;

  bool pokerActive(RoundProvider rp) {
    final games = rp.round?.activeGames ?? const <String>[];
    return games.contains('poker_golf') &&
        (rp.pokerGolfSummary?.players.isNotEmpty ?? false);
  }

  bool pokerSheetOpenFor(int pid) => _pokerOpenFor == pid;

  /// Called once a greenie answer (a golfer, Nobody or a clear) has saved. The
  /// pick sits at the top of the hole card and the keypad covers the rows
  /// below, so the screen uses this to scroll the golfer being scored back
  /// into view. Does nothing by default.
  void pokerGreenieAnswered() {}

  /// The button on one golfer's line.
  Widget pokerButtonFor(
      RoundProvider rp, int foursomeId, int pid, int hole) {
    final s = rp.pokerGolfSummary!;
    final b = s.badgesFor(pid, hole);
    final byEvent = <String>[];
    final h = s.holeLog(hole);
    for (final e in h?.events ?? const <PokerEvent>[]) {
      if (e.playerId == pid && !e.penalty && e.cards.isNotEmpty &&
          s.catalogue.any((c) => c.slug == e.event && c.entry == 'tick')) {
        byEvent.add(e.label);
      }
    }
    return PokerAddButton(
      cards: b.cards,
      ticked: byEvent,
      penalties: b.penaltyLabels,
      focused: _pokerOpenFor == pid,
      onTap: () => openPokerSheet(foursomeId, pid, hole),
    );
  }

  /// What Poker Golf adds at the foot of a hole card: the greenie pick on a
  /// par 3 and — once cards are out — the after-hole tray (what was dealt,
  /// the pot, the deck, hands). The `+ Spot` button is NOT here: it is on each
  /// golfer's own scoring line (`pokerButtonFor`).
  Widget? pokerFooter(RoundProvider rp, int foursomeId, int hole) {
    final s = rp.pokerGolfSummary;
    if (s == null || !pokerActive(rp)) return null;
    final fs = rp.round?.foursomes.where((f) => f.id == foursomeId).firstOrNull;
    if (fs == null) return null;
    final members =
        fs.memberships.where((m) => !m.player.isPhantom).toList();

    final g = s.plays('greenie') ? s.greenieFor(hole) : null;
    final greenie = g == null
        ? null
        : PokerGreenieCard(
            hole: g,
            players: [
              for (final m in members)
                (
                  id: m.player.id,
                  short: m.player.shortName.isNotEmpty
                      ? m.player.shortName
                      : m.player.name
                ),
            ],
            onPick: (pid) => _pokerGreenie(foursomeId, hole, pid),
            onClear:
                g.decided ? () => _pokerClearGreenie(foursomeId, hole) : null,
          );

    // The cards dealt on this hole ride at the foot of the tray that rises
    // when the hole is complete (see score_entry_screen), not here.
    return greenie;
  }

  Future<void> _pokerGreenie(int foursomeId, int hole, int? pid) async {
    final rp = context.read<RoundProvider>();
    final client = context.read<AuthProvider>().client;
    try {
      rp.setPokerGolfSummary(await client.postPokerGolfGreenie(foursomeId,
          holeNumber: hole, playerId: pid));
      pokerGreenieAnswered();
    } catch (e) {
      _pokerMoan(friendlyError(e));
    }
  }

  Future<void> _pokerClearGreenie(int foursomeId, int hole) async {
    final rp = context.read<RoundProvider>();
    final client = context.read<AuthProvider>().client;
    try {
      rp.setPokerGolfSummary(
          await client.deletePokerGolfGreenie(foursomeId, holeNumber: hole));
      pokerGreenieAnswered();
    } catch (_) {
      _pokerMoan('Could not clear the greenie. Tap again to retry.');
    }
  }

  Future<void> openPokerSheet(int foursomeId, int pid, int hole) async {
    final rp = context.read<RoundProvider>();
    final s = rp.pokerGolfSummary;
    if (s == null) return;
    final fs = rp.round?.foursomes.where((f) => f.id == foursomeId).firstOrNull;
    final player = fs?.memberships
        .where((m) => m.player.id == pid)
        .map((m) => m.player)
        .firstOrNull;
    final name = player?.name ?? 'Poker Golf';
    final first = name.split(' ').first;
    final offered = [
      for (final c in s.catalogue)
        if (c.entry == 'tick' && s.plays(c.slug)) c
    ];
    // A penalty that comes off the score is shown on the row, not offered.
    if (offered.isEmpty) {
      _pokerMoan('Nothing is ticked by hand in this round.');
      return;
    }
    // A sandy is a par or better after the bunker: greyed out when his score
    // is in and does not make it, with a note while the score is not in yet.
    final basis = s.birdieBasis == 'net_so' ? 'net par' : 'par';
    final made = s.madeParOn(pid, hole);
    final blocked = (made == false)
        ? 'Needs $basis or better'
        : null;
    final note = (made == null)
        ? 'counts once his score is in, at $basis or better'
        : null;
    setState(() => _pokerOpenFor = pid);
    final picked = await showModalBottomSheet<List<String>>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => PokerTickSheet(
        sandyBlocked: blocked,
        sandyNote: note,
        blocked: {
          for (final c in offered)
            if (s.blockedReason(pid, hole, c.slug) != null)
              c.slug: s.blockedReason(pid, hole, c.slug)!,
        },
        title: '$name · hole $hole',
        firstName: first,
        offered: offered,
        initial: s.ticksFor(pid, hole),
        penalty: s.penalty,
        greenieOnThisHole: s.plays('greenie') && s.greenieFor(hole) != null,
      ),
    );
    if (mounted) setState(() => _pokerOpenFor = null);
    if (picked == null || !mounted) return;
    try {
      rp.setPokerGolfSummary(await context
          .read<AuthProvider>()
          .client
          .postPokerGolfTick(foursomeId, holeNumber: hole, entries: [
        {'player_id': pid, 'kinds': picked}
      ]));
    } catch (e) {
      _pokerMoan(friendlyError(e));
    }
  }

  void _pokerMoan(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }
}
