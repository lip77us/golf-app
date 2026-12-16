/// widgets/wolf_hammer_entry.dart
/// ------------------------------
/// Wolf Hammer on the shared score-entry screen
/// (`~/Downloads/handoff-for-code 27/wolf-hammer`, screens 3–7):
///
///  * [WolfHammerCallCard] — who is Wolf and the call, as buttons (one choice
///    at a time; tapping the chosen one clears it), and from the 16th the
///    furthest-down Wolf's dot picker;
///  * [WolfHammerHammerCard] — the hammer, one press per throw, with Undo;
///  * [WolfHammerJunkPanel] — the checklist that replaces the keypad when the
///    last score is in, and the dark bar with the signed dots;
///  * [WolfHammerSettledTray] — the hole settled: each side's dots and the
///    money.
///
/// **Nothing here counts a dot or a dollar.** The card the server sends says
/// which buttons exist, what each adds and what the hole came to.
library;

import 'package:flutter/material.dart';

import '../api/wolf_hammer_models.dart';
import '../theme/halved_brand.dart';
import 'side_colour.dart';
import 'tray_frame.dart';

const Color _hammer = Color(0xFFB4600A); // orange for the hammer and its dots

String whMoney(double v, {bool sign = true}) {
  final r = (v * 100).round() / 100;
  final abs = r.abs();
  final t = abs == abs.roundToDouble()
      ? abs.toStringAsFixed(0)
      : abs.toStringAsFixed(2);
  if (r == 0) return '\$0';
  return sign ? (r > 0 ? '+\$$t' : '−\$$t') : '\$$t';
}

String whSigned(int n) =>
    n > 0 ? '+$n' : (n < 0 ? '−${n.abs()}' : '0');

// ---------------------------------------------------------------------------
// The call
// ---------------------------------------------------------------------------

class WolfHammerCallCard extends StatefulWidget {
  final WolfHammerCard card;
  final bool busy;

  /// A call, or '' to clear it. [partnerId] only for `partner`.
  final void Function(String call, {int? partnerId}) onCall;
  final void Function(int mult) onLateDot;

  const WolfHammerCallCard({
    super.key,
    required this.card,
    required this.onCall,
    required this.onLateDot,
    this.busy = false,
  });

  @override
  State<WolfHammerCallCard> createState() => _WolfHammerCallCardState();
}

class _WolfHammerCallCardState extends State<WolfHammerCallCard> {
  bool _open = false;

  WolfHammerCard get c => widget.card;

  @override
  Widget build(BuildContext context) {
    final isSet = c.call.isSet;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFDCE5DD)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (c.late != null) _latePicker(),
        if (isSet && !_open) _collapsed() else _expanded(),
      ]),
    );
  }

  Widget _collapsed() {
    final sides = c.sides;
    return InkWell(
      onTap: () => setState(() => _open = true),
      child: Row(children: [
        const Text('🐺 ', style: TextStyle(fontSize: 16)),
        Expanded(
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(c.call.text,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 14)),
              ]),
        ),
        if (sides.length == 2)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
                color: Halved.deepPine,
                borderRadius: BorderRadius.circular(8)),
            child: Text('${c.sideLabel(1)} v ${c.sideLabel(2)}',
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w800)),
          ),
      ]),
    );
  }

  Widget _latePicker() {
    final late = c.late!;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${late.wolfFirst.toUpperCase()} IS WOLF · FURTHEST DOWN',
            style: Halved.label(color: Halved.muted)),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
              color: const Color(0xFFEFF6F1),
              borderRadius: BorderRadius.circular(10)),
          child: Text(
              '${late.wolfFirst} is ${whMoney(late.down)}. From the 16th the '
              'golfer furthest down is Wolf and sets the dot for the hole. '
              'It’s checked again before 17 and 18.',
              style: const TextStyle(fontSize: 12.5)),
        ),
        const SizedBox(height: 10),
        Text('${late.wolfFirst.toUpperCase()} SETS THE DOT',
            style: Halved.label(color: Halved.muted)),
        const SizedBox(height: 6),
        Row(children: [
          for (final o in late.options) ...[
            Expanded(
              child: _Chip(
                title: '×${o.mult}',
                sub: whMoney(o.value, sign: false),
                selected: late.lateMult == o.mult,
                dark: true,
                onTap: widget.busy ? null : () => widget.onLateDot(o.mult),
              ),
            ),
            if (o != late.options.last) const SizedBox(width: 8),
          ],
        ]),
      ]),
    );
  }

  Widget _expanded() {
    final wolf = c.wolfFirst;
    final others = [for (final t in c.teeOrder) if (t.playerId != c.wolfId) t];
    final price = c.call.prices;
    final lateTitle = c.late != null;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Text('🐺 ', style: TextStyle(fontSize: 16)),
        Expanded(
          child: Text(
              c.call.isSet
                  ? c.call.text
                  : '$wolf is Wolf · tees first · then '
                      '${others.map((t) => t.first).join(', ')}',
              style:
                  const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
        ),
        if (c.call.isSet)
          GestureDetector(
            onTap: () => setState(() => _open = false),
            child: const Padding(
                padding: EdgeInsets.all(4),
                child: Text('Done',
                    style: TextStyle(
                        decoration: TextDecoration.underline,
                        fontWeight: FontWeight.w700,
                        fontSize: 12.5))),
          ),
      ]),
      const SizedBox(height: 10),
      if (lateTitle)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
              'ALONE · A DOT IS ${whMoney(c.effectiveDot, sign: false)}',
              style: Halved.label(color: Halved.muted)),
        ),
      Row(children: [
        for (final e in const [
          ('blind', 'Blind ×4'),
          ('drive', 'Wolf drive ×3'),
          ('lone', 'Lone ×2'),
        ]) ...[
          Expanded(
            child: _Chip(
              title: e.$2,
              sub: lateTitle ? whMoney(price[e.$1] ?? 0, sign: false) : null,
              selected: c.call.value == e.$1,
              accent: true,
              onTap: widget.busy
                  ? null
                  : () => widget.onCall(c.call.value == e.$1 ? '' : e.$1),
            ),
          ),
          if (e.$1 != 'lone') const SizedBox(width: 8),
        ],
      ]),
      const SizedBox(height: 8),
      if (lateTitle)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text('PARTNER · ×1', style: Halved.label(color: Halved.muted)),
        ),
      Row(children: [
        for (final t in others) ...[
          Expanded(
            child: _Chip(
              title: t.first,
              selected: c.call.value == 'partner' &&
                  c.call.partnerId == t.playerId,
              onTap: widget.busy
                  ? null
                  : () => (c.call.value == 'partner' &&
                          c.call.partnerId == t.playerId)
                      ? widget.onCall('')
                      : widget.onCall('partner', partnerId: t.playerId),
            ),
          ),
          if (t != others.last) const SizedBox(width: 8),
        ],
      ]),
    ]);
  }
}

class _Chip extends StatelessWidget {
  final String title;
  final String? sub;
  final bool selected;
  final bool dark;
  final bool accent;
  final VoidCallback? onTap;
  const _Chip({
    required this.title,
    required this.selected,
    required this.onTap,
    this.sub,
    this.dark = false,
    this.accent = false,
  });

  @override
  Widget build(BuildContext context) {
    final on = selected;
    final bg = on
        ? (dark ? Halved.deepPine : const Color(0xFFFFF3E6))
        : Colors.white;
    final border = on
        ? (dark ? Halved.deepPine : _hammer)
        : const Color(0xFFCBD7CE);
    final ink = on && dark ? Colors.white : Halved.deepPine;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: border, width: on ? 1.6 : 1),
        ),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text(title,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: ink, fontWeight: FontWeight.w800, fontSize: 13)),
          if (sub != null)
            Text(sub!,
                style: TextStyle(
                    color: ink.withValues(alpha: .7), fontSize: 11.5)),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// The hammer
// ---------------------------------------------------------------------------

class WolfHammerHammerCard extends StatefulWidget {
  final WolfHammerCard card;
  final bool busy;

  /// One press: the answer, and which side threw first (the first press only).
  final void Function(String answer, {int? firstThrower}) onAnswer;
  final VoidCallback onUndo;

  const WolfHammerHammerCard({
    super.key,
    required this.card,
    required this.onAnswer,
    required this.onUndo,
    this.busy = false,
  });

  @override
  State<WolfHammerHammerCard> createState() => _WolfHammerHammerCardState();
}

class _WolfHammerHammerCardState extends State<WolfHammerHammerCard> {
  int? _first;

  @override
  Widget build(BuildContext context) {
    final h = widget.card.hammer;
    final isSet = widget.card.call.isSet;
    final tint = const Color(0xFFFFF8EE);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFDCE5DD)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Text('🔨 ', style: TextStyle(fontSize: 16)),
          const Expanded(
              child: Text('Hammer',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14))),
          if (h.riding > 0)
            Text('${h.riding} dot${h.riding == 1 ? '' : 's'} riding',
                style: const TextStyle(
                    color: _hammer, fontWeight: FontWeight.w800, fontSize: 12.5)),
        ]),
        if (!isSet)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('Make the Wolf’s call first — the hammer is thrown '
                'between the two sides.',
                style: TextStyle(fontSize: 12.5, color: Halved.muted)),
          )
        else ...[
          for (final l in h.log)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Row(children: [
                Expanded(
                    child: Text(l.text, style: const TextStyle(fontSize: 12.5))),
              ]),
            ),
          if (h.over)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                  '${h.winnerLabel} win every dot riding, whoever wins the '
                  'hole.',
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 12.5)),
            )
          else
            ..._question(h, tint),
          if (h.log.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: GestureDetector(
                onTap: widget.busy ? null : widget.onUndo,
                child: const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('Undo',
                      style: TextStyle(
                          decoration: TextDecoration.underline,
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5)),
                ),
              ),
            ),
        ],
      ]),
    );
  }

  List<Widget> _question(WhHammer h, Color tint) {
    final card = widget.card;
    // Before the first press nobody has thrown: pick the side, then answer.
    if (h.needsFirst) {
      final f = _first;
      final other = f == null ? null : 3 - f;
      return [
        const SizedBox(height: 8),
        Text('THROW 1 BY', style: Halved.label(color: _hammer)),
        const SizedBox(height: 6),
        Row(children: [
          for (final o in h.firstOptions) ...[
            Expanded(
              child: _Chip(
                title: o.label,
                selected: _first == o.side,
                dark: true,
                onTap: () => setState(() => _first = o.side),
              ),
            ),
            if (o != h.firstOptions.last) const SizedBox(width: 8),
          ],
        ]),
        if (f != null) ...[
          const SizedBox(height: 8),
          Text('${card.sideLabel(f)} throw. How did ${card.sideLabel(other!)} '
              'answer?', style: const TextStyle(fontSize: 12.5)),
          const SizedBox(height: 8),
          _grid([
            WhButton(
                answer: 'take',
                label: '${card.sideLabel(other)} take',
                dots: 2),
            WhButton(
                answer: 'reject',
                label: '${card.sideLabel(other)} reject',
                dots: 1),
            WhButton(
                answer: 'boomerang_take',
                label: 'Boomerang, ${card.sideLabel(f)} take',
                dots: 4),
            WhButton(
                answer: 'boomerang_reject',
                label: 'Boomerang, ${card.sideLabel(f)} reject',
                dots: 3),
          ], first: f),
        ],
      ];
    }
    return [
      const SizedBox(height: 8),
      Text('THROW ${h.log.length + 1}',
          style: Halved.label(color: _hammer)),
      const SizedBox(height: 2),
      Text(h.question, style: const TextStyle(fontSize: 12.5)),
      const SizedBox(height: 8),
      _grid(h.buttons),
      const SizedBox(height: 2),
      const Text('One press per throw',
          style: TextStyle(fontSize: 11.5, color: Halved.muted)),
    ];
  }

  Widget _grid(List<WhButton> bs, {int? first}) {
    Widget b(WhButton x) => Expanded(
          child: _Chip(
            title: x.label,
            sub: '+${x.dots}',
            selected: false,
            onTap: widget.busy
                ? null
                : () {
                    widget.onAnswer(x.answer, firstThrower: first);
                    setState(() => _first = null);
                  },
          ),
        );
    return Column(children: [
      Row(children: [b(bs[0]), const SizedBox(width: 8), b(bs[1])]),
      const SizedBox(height: 8),
      Row(children: [b(bs[2]), const SizedBox(width: 8), b(bs[3])]),
    ]);
  }
}

// ---------------------------------------------------------------------------
// The junk checklist
// ---------------------------------------------------------------------------

class WolfHammerJunkPanel extends StatefulWidget {
  final WolfHammerCard card;
  final bool busy;

  /// The whole truth of one golfer's ticked junk on the hole.
  final void Function(int playerId, List<String> kinds) onChange;
  final VoidCallback onDone;

  const WolfHammerJunkPanel({
    super.key,
    required this.card,
    required this.onChange,
    required this.onDone,
    this.busy = false,
  });

  @override
  State<WolfHammerJunkPanel> createState() => _WolfHammerJunkPanelState();
}

class _WolfHammerJunkPanelState extends State<WolfHammerJunkPanel> {
  final Set<int> _open = {};

  WolfHammerCard get c => widget.card;

  String _counted() {
    if (c.counted.isEmpty) return 'Nothing counted yet.';
    final parts = <String>[];
    for (final i in c.counted) {
      if (i.kind == 'hammer') {
        parts.add('the hammer (${i.dots}) goes with ${i.sideLabel}');
      } else if (i.who != null) {
        parts.add('${c.player(i.who!)?.first ?? ''}’s ${i.label.toLowerCase()}');
      } else {
        parts.add('${i.label} to ${i.sideLabel}');
      }
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height;
    return Container(
      color: Halved.surface,
      constraints: BoxConstraints(maxHeight: h * .62),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Flexible(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            shrinkWrap: true,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFDCE5DD))),
                child: Text.rich(TextSpan(children: [
                  const TextSpan(
                      text: 'Counted: ',
                      style: TextStyle(
                          color: Halved.deepPine, fontWeight: FontWeight.w800)),
                  TextSpan(text: _counted()),
                ]), style: const TextStyle(fontSize: 12.5)),
              ),
              const SizedBox(height: 8),
              for (final p in c.players) _golfer(p),
            ],
          ),
        ),
        _bar(),
      ]),
    );
  }

  Widget _golfer(WhPlayer p) {
    final cl = c.checklistFor(p.playerId);
    final ticked = cl?.ticked ?? const <String>[];
    final open = _open.contains(p.playerId);
    final side = p.side;
    final tickedItems = [
      for (final i in cl?.items ?? const <WhJunkItem>[])
        if (i.ticked) i
    ];
    final labels = tickedItems.map((i) => i.label).join(', ');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFDCE5DD)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InkWell(
          onTap: () => setState(
              () => open ? _open.remove(p.playerId) : _open.add(p.playerId)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 10, 10, 10),
            child: Row(children: [
              Container(
                  width: 4,
                  height: 36,
                  margin: const EdgeInsets.only(right: 10),
                  color: side == null ? Halved.muted : sideColour(side)),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Text(p.first,
                            style: const TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 14)),
                        const SizedBox(width: 8),
                        Text(
                            '${p.gross ?? '–'} · net ${p.net ?? '–'}'
                            '${p.parOrBetter && p.net != null ? '' : ''}',
                            style: const TextStyle(
                                fontSize: 12, color: Halved.muted)),
                      ]),
                      Text(ticked.isEmpty ? 'Nothing yet' : labels,
                          style: TextStyle(
                              fontSize: 12.5,
                              color: ticked.isEmpty
                                  ? Halved.muted
                                  : Halved.deepPine,
                              fontWeight: ticked.isEmpty
                                  ? FontWeight.w400
                                  : FontWeight.w700)),
                    ]),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                    color: const Color(0xFFEAF6EF),
                    borderRadius: BorderRadius.circular(16)),
                child: Text(ticked.isEmpty ? 'Add junk ›' : 'Edit ›',
                    style: const TextStyle(
                        color: Halved.pine,
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5)),
              ),
            ]),
          ),
        ),
        if (open && cl != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final i in cl.items)
                  FilterChip(
                    label: Text('${i.costsADot ? '− ' : ''}${i.label}'),
                    selected: i.ticked,
                    showCheckmark: false,
                    selectedColor: i.costsADot
                        ? const Color(0xFFF5DFC8)
                        : const Color(0xFFCDE9D9),
                    onSelected: widget.busy
                        ? null
                        : (v) => widget.onChange(p.playerId, [
                              for (final x in cl.items)
                                if (x.slug == i.slug ? v : x.ticked) x.slug
                            ]),
                  ),
              ]),
              const SizedBox(height: 6),
              GestureDetector(
                onTap: () => _rules(cl),
                child: const Text('ⓘ The rules',
                    style: TextStyle(
                        fontSize: 12,
                        color: Halved.muted,
                        decoration: TextDecoration.underline)),
              ),
            ]),
          ),
      ]),
    );
  }

  void _rules(WhChecklist cl) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * .7),
          child: ListView(padding: const EdgeInsets.all(16), children: [
            for (final i in cl.items)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(i.label,
                          style: const TextStyle(fontWeight: FontWeight.w800)),
                      Text(i.rule,
                          style: const TextStyle(
                              fontSize: 13, color: Halved.muted)),
                    ]),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _bar() => SafeArea(
        top: false,
        child: Container(
          margin: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          decoration: BoxDecoration(
              color: Halved.deepPine, borderRadius: BorderRadius.circular(16)),
          child: Row(children: [
            Expanded(child: _signedLine(c, dark: true)),
            FilledButton(
              onPressed: widget.busy ? null : widget.onDone,
              style: FilledButton.styleFrom(
                  backgroundColor: Halved.brightMint,
                  foregroundColor: Halved.deepPine),
              child: const Text('Done',
                  style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ]),
        ),
      );
}

/// `SR/LP +4 · DK/PL −4`, each in its own side's colour.
Widget _signedLine(WolfHammerCard c, {bool dark = false}) {
  if (c.sides.length != 2) {
    return Text('Make the call to count the dots',
        style: TextStyle(color: dark ? Colors.white70 : Halved.muted));
  }
  TextSpan side(int n, int v) => TextSpan(
      text: '${c.sideLabel(n)} ${whSigned(v)}',
      style: TextStyle(
          color: sideColour(n, onDark: dark),
          fontWeight: FontWeight.w800,
          fontSize: 14));
  return Text.rich(TextSpan(children: [
    side(1, c.signed),
    TextSpan(
        text: '  ·  ',
        style: TextStyle(color: dark ? Colors.white54 : Halved.muted)),
    side(2, -c.signed),
  ]));
}

// ---------------------------------------------------------------------------
// The hole, settled
// ---------------------------------------------------------------------------

class WolfHammerSettledTray extends StatelessWidget {
  final WolfHammerCard card;
  final VoidCallback onEditJunk;
  final VoidCallback? onPrev;
  final VoidCallback? onNext;
  final String nextLabel;
  final bool hold;

  const WolfHammerSettledTray({
    super.key,
    required this.card,
    required this.onEditJunk,
    required this.nextLabel,
    this.onPrev,
    this.onNext,
    this.hold = false,
  });

  @override
  Widget build(BuildContext context) {
    final blocks = <Widget>[];
    if (!card.call.isSet) {
      blocks.add(const TrayBlock(
          child: Text('Pick the Wolf’s call to settle the hole.',
              style: TextStyle(color: Colors.white, fontSize: 13.5))));
    } else if (hold) {
      blocks.add(const TrayBlock(
          child: Text('Getting result…',
              style: TextStyle(color: Colors.white70, fontSize: 13.5))));
    } else {
      blocks.add(_dots());
      blocks.add(_result());
    }
    return TrayFrame(
      label: 'Hole ${card.hole} · Wolf Hammer',
      editLabel: 'Edit junk',
      picking: false,
      onEdit: onEditJunk,
      blocks: blocks,
      nextLabel: nextLabel,
      onPrev: onPrev,
      onNext: (!card.call.isSet || hold) ? null : onNext,
    );
  }

  Widget _dots() {
    Widget side(int n) {
      final items = [for (final i in card.counted) if (i.side == n) i];
      final total = n == 1 ? card.dots1 : card.dots2;
      final signed = n == 1 ? card.signed : -card.signed;
      final colour = sideColour(n, onDark: true);
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
              width: 10,
              height: 10,
              margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(
                  color: colour, borderRadius: BorderRadius.circular(3))),
          Expanded(
              child: Text(
                  '${card.sideLabel(n)} · $total dot${total == 1 ? '' : 's'}',
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 14))),
          Text(whSigned(signed),
              style: TextStyle(
                  color: colour, fontWeight: FontWeight.w800, fontSize: 16)),
        ]),
        for (final i in items)
          Padding(
            padding: const EdgeInsets.only(left: 18, top: 4),
            child: Row(children: [
              Text(i.label,
                  style: const TextStyle(color: Colors.white, fontSize: 12.5)),
              if (i.who != null) ...[
                const SizedBox(width: 6),
                Text(card.player(i.who!)?.first ?? '',
                    style: const TextStyle(
                        color: Colors.white54, fontSize: 11.5)),
              ],
              const Spacer(),
              Text('${i.dots}',
                  style: const TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w700)),
            ]),
          ),
      ]);
    }

    return TrayBlock(
        child: Column(children: [
      side(1),
      const SizedBox(height: 10),
      side(2),
      if (card.hammer.cancelled)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text('The hole was tied, so the taken hammer dots cancel.',
              style: TextStyle(color: Colors.white54, fontSize: 11.5)),
        ),
    ]));
  }

  Widget _result() {
    return TrayBlock(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(card.resultText,
          style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
      const SizedBox(height: 8),
      Wrap(spacing: 18, runSpacing: 4, children: [
        for (final m in card.money)
          SizedBox(
            width: 120,
            child: Text.rich(TextSpan(children: [
              TextSpan(
                  text: '${m.first} ',
                  style: const TextStyle(color: Colors.white70)),
              TextSpan(
                  text: whMoney(m.amount),
                  style: TextStyle(
                      color: m.amount >= 0
                          ? Halved.brightMint
                          : const Color(0xFFF2A86E),
                      fontWeight: FontWeight.w800)),
            ]), style: const TextStyle(fontSize: 13)),
          ),
      ]),
    ]));
  }
}
