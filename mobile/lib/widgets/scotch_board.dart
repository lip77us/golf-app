/// widgets/scotch_board.dart
/// -------------------------
/// The Six Point Scotch leaderboard card (`~/Downloads/handoff-for-code 26/
/// six-point-scotch`, screen 7): the match, each press under it, the
/// hole-by-hole grid, and the per-golfer money.
///
/// Renders the server's `scotch_summary` and works nothing out. The grid's
/// Match row is the running difference, coloured by the side ahead; an Umby
/// hole shows its 12 in bold; a hole that is waiting for closest shows a dash.
library;

import 'package:flutter/material.dart';

import '../theme/halved_brand.dart';
import 'side_colour.dart';

String _money(num v) {
  final a = v.abs();
  final t = a == a.roundToDouble() ? a.toStringAsFixed(0) : a.toStringAsFixed(2);
  return v > 0 ? '+\$$t' : v < 0 ? '−\$$t' : '\$0';
}

class ScotchBoard extends StatelessWidget {
  final Map<String, dynamic> summary;
  const ScotchBoard({super.key, required this.summary});

  List<Map<String, dynamic>> _list(String k) =>
      ((summary[k] as List?) ?? const []).cast<Map<String, dynamic>>();

  @override
  Widget build(BuildContext context) {
    final sides = _list('sides');
    if (sides.length < 2) return const SizedBox.shrink();
    final labels = {
      1: sides[0]['label'] as String? ?? '',
      2: sides[1]['label'] as String? ?? '',
    };
    final match = (summary['match'] as num?)?.toInt() ?? 0;
    final leader = (summary['leader'] as num?)?.toInt();
    final thru = (summary['thru'] as num?)?.toInt() ?? 0;
    final pts = (summary['points'] as Map?)?.cast<String, dynamic>() ?? const {};
    final umbys = ((summary['umbys'] as List?) ?? const []).cast<num>();
    final stake = (summary['stake'] as num?)?.toDouble() ?? 0;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _matchCard(labels, match, leader, thru, pts, umbys),
      for (final p in _list('presses')) ...[
        const SizedBox(height: 8),
        _pressCard(labels, p),
      ],
      const SizedBox(height: 12),
      _grid(labels),
      if (stake > 0 || _list('players').isNotEmpty) ...[
        const SizedBox(height: 12),
        _ledger(labels, stake),
      ],
    ]);
  }

  Widget _matchCard(Map<int, String> labels, int match, int? leader, int thru,
      Map<String, dynamic> pts, List<num> umbys) {
    final ink = leader == null ? Colors.white : sideColour(leader, onDark: true);
    final a = pts['1'] ?? 0, b = pts['2'] ?? 0;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
          color: Halved.deepPine, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(match == 0 ? 'AS' : '${match > 0 ? '+' : '−'}${match.abs()}',
              style: TextStyle(
                  color: ink, fontSize: 38, fontWeight: FontWeight.w800)),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                  '${leader == null ? 'All square' : '${labels[leader]} leads'}'
                  ' · thru $thru',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w700)),
            ),
          ),
        ]),
        const SizedBox(height: 4),
        Text(
            '$a points to $b'
            '${umbys.isEmpty ? '' : ' · ${umbys.length == 1 ? 'one Umby' : '${umbys.length} Umbys'} (hole ${umbys.join(', ')})'}',
            style: const TextStyle(color: Color(0xB3FFFFFF), fontSize: 12.5)),
      ]),
    );
  }

  Widget _pressCard(Map<int, String> labels, Map<String, dynamic> p) {
    final side = (p['side'] as num).toInt();
    final d = (p['diff'] as num?)?.toInt() ?? 0;
    final from = p['from_hole'];
    final s1 = p['s1'], s2 = p['s2'];
    final started = p['started'] == true;
    final left = (p['holes_played'] as num?)?.toInt() ?? 0;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: Halved.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Halved.cardBorder),
      ),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
                '${labels[side]} press · from hole $from'
                '${p['auto'] == true ? ' · auto' : ''}',
                style: const TextStyle(
                    color: Halved.deepPine,
                    fontSize: 13,
                    fontWeight: FontWeight.w700)),
            Text(
                started
                    ? '${d == 0 ? 'All square' : '${labels[d > 0 ? 1 : 2]} +${d.abs()}'}'
                      ', $s1 to $s2, $left ${left == 1 ? 'hole' : 'holes'}'
                    : 'Starts on hole $from',
                style: const TextStyle(color: Halved.muted, fontSize: 12)),
          ]),
        ),
      ]),
    );
  }

  Widget _grid(Map<int, String> labels) {
    final holes = _list('holes');
    if (holes.isEmpty) return const SizedBox.shrink();
    const cell = 34.0;
    const nameW = 64.0;
    Widget c(String t,
            {Color? ink, bool bold = false, Color? fill, double w = cell}) =>
        SizedBox(
          width: w,
          height: 28,
          child: Container(
            margin: const EdgeInsets.all(1.5),
            decoration: BoxDecoration(
                color: fill, borderRadius: BorderRadius.circular(5)),
            alignment: Alignment.center,
            child: Text(t,
                style: TextStyle(
                    color: ink ?? Halved.deepPine,
                    fontSize: 12,
                    fontWeight: bold ? FontWeight.w900 : FontWeight.w600)),
          ),
        );
    String pts(Object? v) => v == null ? '–' : '$v';
    return Container(
      decoration: BoxDecoration(
        color: Halved.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Halved.cardBorder),
      ),
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Hole by hole',
            style: TextStyle(
                color: Halved.deepPine,
                fontSize: 14,
                fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Column(children: [
            const SizedBox(width: nameW, height: 28),
            for (final n in [1, 2])
              SizedBox(
                  width: nameW,
                  height: 28,
                  child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(labels[n]!,
                          style: TextStyle(
                              color: sideColour(n),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800)))),
            const SizedBox(
                width: nameW,
                height: 28,
                child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Match',
                        style: TextStyle(
                            color: Halved.muted,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700)))),
          ]),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Column(children: [
                Row(children: [
                  for (final h in holes)
                    c('${h['hole']}', ink: Halved.muted, bold: true),
                ]),
                for (final n in [1, 2])
                  Row(children: [
                    for (final h in holes)
                      c(pts(h['s$n']),
                          bold: h['umby'] == true && (h['s$n'] as num?) == 12,
                          ink: (h['s$n'] as num?) == null
                              ? Halved.muted
                              : Halved.deepPine),
                  ]),
                Row(children: [
                  for (final h in holes)
                    () {
                      final m = (h['match'] as num?)?.toInt();
                      if (m == null) return c('–', ink: Halved.muted);
                      final side = m > 0 ? 1 : m < 0 ? 2 : null;
                      return c(
                          m == 0 ? 'AS' : '${m > 0 ? '+' : '−'}${m.abs()}',
                          ink: side == null
                              ? Halved.muted
                              : sideColour(side),
                          bold: true,
                          fill: side == null
                              ? null
                              : sideColour(side).withValues(alpha: .10));
                    }(),
                ]),
              ]),
            ),
          ),
        ]),
        const SizedBox(height: 6),
        const Text(
            'The Match row is the running difference, coloured by the side '
            'ahead. An Umby hole shows 12 in bold. Each hole’s points add to '
            'six or fewer: a cancelled category leaves points on the table.',
            style: TextStyle(color: Halved.muted, fontSize: 11.5, height: 1.4)),
      ]),
    );
  }

  Widget _ledger(Map<int, String> labels, double stake) {
    final players = _list('players');
    return Container(
      decoration: BoxDecoration(
        color: Halved.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Halved.cardBorder),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      child: Column(children: [
        Row(children: [
          const Flexible(
            child: Text('Each golfer · now',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: Halved.deepPine,
                    fontSize: 14,
                    fontWeight: FontWeight.w800)),
          ),
          const Spacer(),
          if (stake > 0)
            Text(
                '\$${stake == stake.roundToDouble() ? stake.toStringAsFixed(0) : stake.toStringAsFixed(2)} a point',
                style: const TextStyle(color: Halved.muted, fontSize: 12)),
        ]),
        const SizedBox(height: 4),
        for (final p in players)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${p['name']}',
                          style: const TextStyle(
                              color: Halved.deepPine,
                              fontSize: 14,
                              fontWeight: FontWeight.w600)),
                      Text(
                          '${labels[(p['side'] as num).toInt()]} · match '
                          '${_signed(p['match'])}, press ${_signed(p['press'])}',
                          style: const TextStyle(
                              color: Halved.muted, fontSize: 11.5)),
                    ]),
              ),
              if (stake > 0)
                Text(_money((p['net'] as num?) ?? 0),
                    style: TextStyle(
                        color: ((p['net'] as num?) ?? 0) > 0
                            ? Halved.pine
                            : ((p['net'] as num?) ?? 0) < 0
                                ? Halved.warning
                                : Halved.muted,
                        fontSize: 15,
                        fontWeight: FontWeight.w800))
              else
                Text(_signed(p['match']),
                    style: const TextStyle(
                        color: Halved.deepPine,
                        fontSize: 15,
                        fontWeight: FontWeight.w800)),
            ]),
          ),
      ]),
    );
  }

  static String _signed(Object? v) {
    final n = (v as num?)?.toInt() ?? 0;
    return n > 0 ? '+$n' : n < 0 ? '−${n.abs()}' : '0';
  }
}
