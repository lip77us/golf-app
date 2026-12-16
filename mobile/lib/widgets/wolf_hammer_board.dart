/// widgets/wolf_hammer_board.dart
/// ------------------------------
/// The Wolf Hammer leaderboard (`handoff-for-code 27`, screen 8): the tab
/// (money, sums to $0) and **Dots by hole** — a row a golfer, a column a hole,
/// each cell that golfer's dots as paid (the side's signed dots × the hole's
/// multiplier, and × 3 for a lone Wolf). TOT × the dot value is the tab, and
/// every column sums to zero. Tap a hole for the sheet that says how.
///
/// **Nothing here adds a dot.** The cells, the totals and the money are the
/// server's.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/wolf_hammer_models.dart';
import '../providers/auth_provider.dart';
import '../theme/halved_brand.dart';
import 'wolf_hammer_entry.dart' show whMoney, whSigned;

class WolfHammerBoard extends StatefulWidget {
  final int foursomeId;
  final WolfHammerSummary summary;
  const WolfHammerBoard(
      {super.key, required this.foursomeId, required this.summary});

  @override
  State<WolfHammerBoard> createState() => _WolfHammerBoardState();
}

class _WolfHammerBoardState extends State<WolfHammerBoard> {
  int? _open;

  WolfHammerSummary get s => widget.summary;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _tab(),
      const SizedBox(height: 12),
      _grid(),
    ]);
  }

  // ── The tab ───────────────────────────────────────────────────────────

  Widget _tab() {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFDCE5DD))),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        Container(
          color: Halved.pine,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(children: [
            const Expanded(
                child: Text('THE TAB',
                    style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                        letterSpacing: .6))),
            Text('sums to \$0',
                style: TextStyle(
                    color: Colors.white.withValues(alpha: .8), fontSize: 12)),
          ]),
        ),
        for (final p in s.players)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: const BoxDecoration(
                border:
                    Border(top: BorderSide(color: Color(0xFFEEF3EE)))),
            child: Row(children: [
              Expanded(
                  child: Text(p.name,
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 14.5))),
              Text(whMoney(p.net),
                  style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                      color: p.net > 0
                          ? Halved.pine
                          : p.net < 0
                              ? Halved.clayInk
                              : Halved.muted)),
            ]),
          ),
      ]),
    );
  }

  // ── Dots by hole ──────────────────────────────────────────────────────

  static const double _nameW = 96;
  static const double _cellW = 44;
  static const double _rowH = 36;

  Widget _grid() {
    final holes = [...s.holes]..sort((a, b) => a.hole.compareTo(b.hole));
    final shown = holes.where((h) => h.settled || h.hole <= s.thru + 1).toList();
    final cols = <_Col>[];
    for (final h in holes) {
      cols.add(_Col.hole(h));
      if (h.hole == 9 && holes.length > 9) {
        cols.add(_Col.sum('OUT', [for (final x in holes.where((x) => x.hole <= 9)) x]));
      }
    }
    if (holes.length > 9) {
      cols.add(_Col.sum('IN', [for (final x in holes.where((x) => x.hole > 9)) x]));
    }
    cols.add(_Col.sum('TOT', holes));
    final perDot = s.dotValue;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFDCE5DD))),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
          child: Row(children: [
            const Expanded(
                child: Text('DOTS BY HOLE',
                    style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 11.5,
                        letterSpacing: .6,
                        color: Halved.muted))),
            Text('thru ${s.thru} · tap a hole',
                style: const TextStyle(fontSize: 11.5, color: Halved.muted)),
          ]),
        ),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: _nameW,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                  height: 44,
                  alignment: Alignment.bottomLeft,
                  padding: const EdgeInsets.only(left: 14, bottom: 4),
                  child: const Text('HOLE · Wolf',
                      style: TextStyle(fontSize: 10, color: Halved.muted))),
              for (final p in s.players)
                Container(
                    height: _rowH,
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.only(left: 14),
                    decoration: const BoxDecoration(
                        border: Border(
                            top: BorderSide(color: Color(0xFFEEF3EE)))),
                    child: Text(p.first,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13))),
            ]),
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [for (final c in cols) _column(c, shown)]),
            ),
          ),
          SizedBox(
            width: 58,
            child: Column(children: [
              Container(
                  height: 44,
                  alignment: Alignment.bottomRight,
                  padding: const EdgeInsets.only(right: 14, bottom: 4),
                  child: const Text('\$',
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Halved.muted))),
              for (final p in s.players)
                Container(
                    height: _rowH,
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 14),
                    decoration: const BoxDecoration(
                        border: Border(
                            top: BorderSide(color: Color(0xFFEEF3EE)))),
                    child: Text(whMoney(p.net),
                        style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: p.net > 0
                                ? Halved.pine
                                : p.net < 0
                                    ? Halved.clayInk
                                    : Halved.muted))),
            ]),
          ),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
          child: Text(
              'TOT × ${whMoney(perDot, sign: false)} a dot = the tab. '
              'Every column sums to 0.',
              style: const TextStyle(fontSize: 11, color: Halved.muted)),
        ),
      ]),
    );
  }

  Widget _column(_Col c, List<WhBoardHole> shown) {
    final h = c.hole;
    final open = h != null && _open == h.hole;
    return GestureDetector(
      onTap: h == null || !h.settled ? null : () => _sheet(h.hole),
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: _cellW,
        color: open ? const Color(0xFFEAF6EF) : null,
        child: Column(children: [
          SizedBox(
            height: 44,
            child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
              Text(c.title,
                  style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: h == null ? 11 : 13)),
              Text(c.sub,
                  maxLines: 1,
                  style: const TextStyle(fontSize: 9.5, color: Halved.muted)),
              const SizedBox(height: 2),
            ]),
          ),
          for (final p in s.players)
            Container(
              height: _rowH,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: Color(0xFFEEF3EE)))),
              child: _cell(c, p),
            ),
        ]),
      ),
    );
  }

  Widget _cell(_Col c, WhBoardPlayer p) {
    final h = c.hole;
    if (h != null && !h.settled) {
      return const Text('·', style: TextStyle(color: Halved.muted));
    }
    final v = c.value(p.playerId);
    final isWolf = h != null && h.wolfId == p.playerId;
    return Text(
        v == 0 ? '0' : whSigned(v.round()),
        style: TextStyle(
            fontSize: 12.5,
            fontWeight: c.hole == null ? FontWeight.w800 : FontWeight.w700,
            decoration: isWolf ? TextDecoration.underline : null,
            color: v > 0
                ? Halved.pine
                : v < 0
                    ? Halved.clayInk
                    : Halved.muted));
  }

  Future<void> _sheet(int hole) async {
    setState(() => _open = hole);
    final client = context.read<AuthProvider>().client;
    WolfHammerCard? card;
    try {
      card = await client.getWolfHammerHoleCard(widget.foursomeId, hole);
    } catch (_) {}
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _HoleSheet(card: card, hole: hole),
    );
    if (mounted) setState(() => _open = null);
  }
}

class _Col {
  final String title;
  final String sub;
  final WhBoardHole? hole;
  final List<WhBoardHole> span;
  _Col.hole(WhBoardHole h)
      : title = '${h.hole}',
        sub = h.settled
            ? '${h.wolfShort}${h.mult > 1 ? ' ×${h.mult}' : ''}'
                '${h.hammer ? ' 🔨' : ''}'
            : h.wolfShort,
        hole = h,
        span = const [];
  _Col.sum(this.title, this.span)
      : sub = '',
        hole = null;

  double value(int pid) {
    if (hole != null) return hole!.cells[pid] ?? 0;
    return span.fold<double>(0, (a, h) => a + (h.cells[pid] ?? 0));
  }
}

class _HoleSheet extends StatelessWidget {
  final WolfHammerCard? card;
  final int hole;
  const _HoleSheet({required this.card, required this.hole});

  @override
  Widget build(BuildContext context) {
    final c = card;
    if (c == null) {
      return const SafeArea(
          child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('Could not load this hole.')));
    }
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * .8),
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text('Hole $hole',
              style:
                  const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
          const SizedBox(height: 4),
          Text(c.call.text, style: const TextStyle(fontSize: 13.5)),
          if (c.hammer.log.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text('🔨 Hammer',
                style: TextStyle(fontWeight: FontWeight.w800)),
            for (final l in c.hammer.log)
              Text(l.text, style: const TextStyle(fontSize: 13)),
          ],
          const SizedBox(height: 12),
          for (final n in const [1, 2])
            if (c.sides.containsKey(n)) ...[
              Text(
                  '${c.sideLabel(n)} · ${n == 1 ? c.dots1 : c.dots2} dots  '
                  '${whSigned(n == 1 ? c.signed : -c.signed)}',
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              for (final i in c.counted.where((i) => i.side == n))
                Padding(
                  padding: const EdgeInsets.only(left: 10, top: 2),
                  child: Text(
                      '${i.label}${i.who != null ? ' · ${c.player(i.who!)?.first ?? ''}' : ''}'
                      '  ${i.dots}',
                      style: const TextStyle(fontSize: 13)),
                ),
              const SizedBox(height: 8),
            ],
          Text(c.resultText,
              style: const TextStyle(
                  fontWeight: FontWeight.w700, fontSize: 13)),
          const SizedBox(height: 6),
          Wrap(spacing: 16, children: [
            for (final m in c.money)
              Text('${m.first} ${whMoney(m.amount)}',
                  style: const TextStyle(fontSize: 13)),
          ]),
        ]),
      ),
    );
  }
}
