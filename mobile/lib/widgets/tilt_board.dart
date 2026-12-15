/// widgets/tilt_board.dart
/// -----------------------
/// The Tilt leaderboard tab (`~/Downloads/handoff-for-code 26/tilt`, screen 6):
/// the ranked table, a points-by-hole card, and the pot.
///
/// Renders the server's `games['tilt']` block and works nothing out: ranks,
/// multipliers and money all arrive decided. A hole played on a multiplier is
/// tinted — ×2 pine, ×3 clay, ×4 and up dark clay — below zero is sand, zero is
/// grey, and it carries a tiny `×N`.
library;

import 'package:flutter/material.dart';

import '../theme/halved_brand.dart';
import 'tilt_widgets.dart';

String _money(num v) {
  final a = v.abs();
  final t = a == a.roundToDouble() ? a.toStringAsFixed(0) : a.toStringAsFixed(2);
  return '${v < 0 ? '−' : ''}\$$t';
}

String _signed(num n) => n < 0 ? '−${-n}' : '$n';

class TiltBoard extends StatelessWidget {
  final Map<String, dynamic> data;
  const TiltBoard({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final results =
        ((data['results'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final sc = data['scorecard'] as Map<String, dynamic>?;
    final holesInPlay =
        (((sc?['holes_in_play']) as List?) ?? const []).length;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TiltStandings(
          results: results,
          holesInRound: holesInPlay == 0 ? 18 : holesInPlay,
          prizesFinal: data['final'] == true,
        ),
        if (sc != null && results.isNotEmpty) ...[
          const SizedBox(height: 14),
          TiltPointsByHole(scorecard: sc, results: results),
        ],
        if (((data['entry_fee'] as num?) ?? 0) > 0) ...[
          const SizedBox(height: 14),
          TiltPot(data: data, results: results),
        ],
        const SizedBox(height: 8),
        Text(
            'Pace is 2 points a hole (par on every hole). A total is green '
            'ahead of pace, white on it, grey behind. The Tilt chip is a '
            'golfer’s multiplier for his next hole; off it, his best run '
            'shows — the most points in a row of Tilt holes.',
            style: const TextStyle(
                color: Halved.muted, fontSize: 12, height: 1.4)),
      ],
    );
  }
}

/// Pos · Player · Thru · Prize · Pts.
class TiltStandings extends StatelessWidget {
  final List<Map<String, dynamic>> results;
  final int holesInRound;

  /// Prizes are italic until the round is over.
  final bool prizesFinal;

  const TiltStandings({
    super.key,
    required this.results,
    this.holesInRound = 18,
    this.prizesFinal = false,
  });

  @override
  Widget build(BuildContext context) {
    if (results.isEmpty) return const SizedBox.shrink();
    final counts = <int, int>{};
    for (final r in results) {
      final rank = r['rank'] as int?;
      if (rank != null && (r['holes_played'] as int? ?? 0) > 0) {
        counts[rank] = (counts[rank] ?? 0) + 1;
      }
    }
    final anyMoney = results.any((r) => ((r['payout'] as num?) ?? 0) != 0);
    return Container(
      decoration: BoxDecoration(
        color: Halved.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Halved.cardBorder),
      ),
      child: Column(children: [
        for (var i = 0; i < results.length; i++) ...[
          if (i > 0) const Divider(height: 1, color: Halved.cardBorder),
          _row(results[i], counts, anyMoney),
        ],
      ]),
    );
  }

  Widget _row(Map<String, dynamic> r, Map<int, int> counts, bool anyMoney) {
    final played = r['holes_played'] as int? ?? 0;
    final rank = r['rank'] as int?;
    final started = played > 0 && rank != null;
    final place =
        !started ? '—' : '${(counts[rank] ?? 0) > 1 ? 'T' : ''}$rank';
    final pts = (r['total_points'] as num?) ?? 0;
    final next = (r['next_mult'] as num?)?.toInt() ?? 1;
    final run = r['best_run'] as Map<String, dynamic>?;
    final payout = r['payout'] as num?;
    final thru = !started
        ? '–'
        : played >= holesInRound ? 'F' : '$played';
    final done = played >= holesInRound;

    Widget sub;
    if (started && next >= 2 && !done) {
      sub = FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          TiltChip(multiplier: next),
          const SizedBox(width: 6),
          Text('for ${played + 1}',
              style: const TextStyle(color: Halved.muted, fontSize: 11.5)),
        ]),
      );
    } else if (run != null) {
      final from = run['from'], to = run['to'];
      sub = Text(
          'best run +${run['points']} on ${from == to ? '$from' : '$from–$to'}',
          style: const TextStyle(color: Halved.muted, fontSize: 11.5));
    } else {
      sub = const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
      child: Row(children: [
        SizedBox(
          width: 34,
          child: Text(place,
              style: const TextStyle(
                  color: Halved.deepPine,
                  fontSize: 15,
                  fontWeight: FontWeight.w800)),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Flexible(
                  child: Text('${r['player_name'] ?? ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Halved.deepPine,
                          fontSize: 15,
                          fontWeight: FontWeight.w600)),
                ),
                if (r['excluded'] == true) ...[
                  const SizedBox(width: 6),
                  const Text('NOT PAID',
                      style: TextStyle(
                          color: Halved.muted,
                          fontSize: 10,
                          letterSpacing: 0.5,
                          fontWeight: FontWeight.w700)),
                ],
              ]),
              if (started) Padding(
                  padding: const EdgeInsets.only(top: 2), child: sub),
            ],
          ),
        ),
        SizedBox(
          width: 34,
          child: Text(thru,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: Halved.muted,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600)),
        ),
        if (anyMoney)
          SizedBox(
            width: 56,
            child: Text(
                payout != null && payout != 0 ? _money(payout) : '–',
                textAlign: TextAlign.right,
                maxLines: 1,
                style: TextStyle(
                    color: (payout ?? 0) > 0 ? Halved.pine : Halved.muted,
                    fontSize: 13,
                    fontStyle:
                        prizesFinal ? FontStyle.normal : FontStyle.italic,
                    fontWeight: FontWeight.w700)),
          ),
        SizedBox(
          width: 44,
          child: Text(started ? _signed(pts) : '',
              textAlign: TextAlign.right,
              style: TextStyle(
                  color: pts < 0 ? const Color(0xFF8A4A1C) : Halved.deepPine,
                  fontSize: 15,
                  fontWeight: FontWeight.w800)),
        ),
      ]),
    );
  }
}

/// Each golfer's points per hole, multiplier applied. A hole played on a
/// multiplier is tinted and carries a tiny `×N`.
class TiltPointsByHole extends StatefulWidget {
  final Map<String, dynamic> scorecard;
  final List<Map<String, dynamic>> results;

  const TiltPointsByHole({
    super.key,
    required this.scorecard,
    required this.results,
  });

  static const double _cell = 34;
  static const double _nameW = 62;

  @override
  State<TiltPointsByHole> createState() => _TiltPointsByHoleState();
}

class _TiltPointsByHoleState extends State<TiltPointsByHole> {
  static const double _cell = TiltPointsByHole._cell;
  static const double _nameW = TiltPointsByHole._nameW;
  Map<String, dynamic> get scorecard => widget.scorecard;
  List<Map<String, dynamic>> get results => widget.results;

  final _scroll = ScrollController();
  bool _placed = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Open with the last PLAYED hole against the right edge — the round so far
  /// to the left, the way a paper card reads.
  void _place(int lastPlayedIndex) {
    if (_placed) return;
    _placed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final want = (lastPlayedIndex + 1) * _cell - _scroll.position.viewportDimension;
      _scroll.jumpTo(want.clamp(0.0, _scroll.position.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) {
    final holes = ((scorecard['holes'] as List?) ?? const [])
        .cast<Map<String, dynamic>>();
    if (holes.isEmpty) return const SizedBox.shrink();
    // The golfers in the table's order.
    final byId = {
      for (final p in ((scorecard['players'] as List?) ?? const [])
          .cast<Map<String, dynamic>>())
        p['player_id']: p
    };
    final order = [
      for (final r in results)
        if (byId.containsKey(r['player_id'])) r['player_id']
    ];
    final thru = holes
        .where((h) => ((h['scores'] as List?) ?? const []).any(
            (s) => (s as Map)['points'] != null))
        .length;

    Widget header(String t) => SizedBox(
        width: _cell,
        height: 24,
        child: Center(
            child: Text(t,
                style: const TextStyle(
                    color: Halved.muted,
                    fontSize: 11,
                    fontWeight: FontWeight.w700))));

    Map<String, dynamic>? scoreOf(Map<String, dynamic> h, Object pid) {
      for (final s in (h['scores'] as List).cast<Map<String, dynamic>>()) {
        if (s['player_id'] == pid) return s;
      }
      return null;
    }

    Widget cell(Map<String, dynamic>? s) {
      final pts = (s?['points'] as num?)?.toInt();
      final mult = (s?['mult'] as num?)?.toInt() ?? 1;
      if (pts == null) {
        return const SizedBox(width: _cell, height: 30);
      }
      final tilted = mult >= 2;
      Color? fill;
      Color ink = Halved.deepPine;
      if (tilted) {
        fill = tiltFill(mult);
        ink = Colors.white;
      } else if (pts < 0) {
        fill = const Color(0xFFF6E6D3);
        ink = const Color(0xFF8A4A1C);
      } else if (pts == 0) {
        fill = const Color(0xFFE6ECE7);
        ink = Halved.muted;
      }
      return SizedBox(
        width: _cell,
        height: 30,
        child: Padding(
          padding: const EdgeInsets.all(1.5),
          child: Container(
            decoration: BoxDecoration(
                color: fill, borderRadius: BorderRadius.circular(5)),
            alignment: Alignment.center,
            child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(_signed(pts),
                      style: TextStyle(
                          color: ink,
                          fontSize: 12,
                          fontWeight: FontWeight.w700)),
                  if (tilted)
                    Text('×$mult',
                        style: TextStyle(
                            color: ink.withValues(alpha: .85),
                            fontSize: 7.5,
                            fontWeight: FontWeight.w800)),
                ]),
          ),
        ),
      );
    }

    var last = -1;
    for (var i = 0; i < holes.length; i++) {
      if (((holes[i]['scores'] as List?) ?? const [])
          .any((x) => (x as Map)['points'] != null)) {
        last = i;
      }
    }
    _place(last < 0 ? 0 : last);
    final total = {
      for (final r in results) r['player_id']: r['total_points'] as num? ?? 0
    };
    return Container(
      decoration: BoxDecoration(
        color: Halved.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Halved.cardBorder),
      ),
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Flexible(
            child: Text('Points by hole',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: Halved.deepPine,
                    fontSize: 14,
                    fontWeight: FontWeight.w800)),
          ),
          const Spacer(),
          Text('thru $thru',
              style: const TextStyle(color: Halved.muted, fontSize: 12)),
        ]),
        const SizedBox(height: 6),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // The pinned names + the total on the right stay put.
          Column(children: [
            const SizedBox(width: _nameW, height: 24),
            for (final pid in order)
              SizedBox(
                width: _nameW,
                height: 30,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                      '${byId[pid]!['short_name'] ?? byId[pid]!['name']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Halved.deepPine,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600)),
                ),
              ),
          ]),
          Expanded(
            child: SingleChildScrollView(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              child: Column(children: [
                Row(children: [
                  for (final h in holes) header('${h['hole']}'),
                ]),
                for (final pid in order)
                  Row(children: [
                    for (final h in holes) cell(scoreOf(h, pid)),
                  ]),
              ]),
            ),
          ),
          Column(children: [
            const SizedBox(
                width: 40,
                height: 24,
                child: Center(
                    child: Text('Pts',
                        style: TextStyle(
                            color: Halved.muted,
                            fontSize: 11,
                            fontWeight: FontWeight.w700)))),
            for (final pid in order)
              SizedBox(
                width: 40,
                height: 30,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(_signed(total[pid] ?? 0),
                      style: const TextStyle(
                          color: Halved.deepPine,
                          fontSize: 13,
                          fontWeight: FontWeight.w800)),
                ),
              ),
          ]),
        ]),
        const SizedBox(height: 6),
        Wrap(spacing: 10, runSpacing: 4, children: [
          _key(tiltFill(2), 'played on ×2'),
          _key(tiltFill(3), '×3'),
          _key(const Color(0xFFF6E6D3), 'below zero'),
        ]),
      ]),
    );
  }

  Widget _key(Color c, String t) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
                color: c, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 4),
        Text(t, style: const TextStyle(color: Halved.muted, fontSize: 11)),
      ]);
}

/// The pot: projected (italic) until the round is over.
class TiltPot extends StatelessWidget {
  final Map<String, dynamic> data;
  final List<Map<String, dynamic>> results;
  const TiltPot({super.key, required this.data, required this.results});

  @override
  Widget build(BuildContext context) {
    final entry = ((data['entry_fee'] as num?) ?? 0).toDouble();
    final pool = ((data['pool'] as num?) ?? 0).toDouble();
    final isFinal = data['final'] == true;
    final italic = isFinal ? FontStyle.normal : FontStyle.italic;
    return Container(
      decoration: BoxDecoration(
        color: Halved.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Halved.cardBorder),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      child: Column(children: [
        Row(children: [
          const Text('Pot',
              style: TextStyle(
                  color: Halved.deepPine,
                  fontSize: 14,
                  fontWeight: FontWeight.w800)),
          const SizedBox(width: 8),
          Expanded(
            child: Text('${_money(pool)} · ${isFinal ? 'final' : 'projected'}',
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Halved.muted, fontSize: 12)),
          ),
        ]),
        const SizedBox(height: 4),
        for (final r in results)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              Expanded(
                child: Text('${r['player_name'] ?? ''}',
                    style: const TextStyle(
                        color: Halved.deepPine,
                        fontSize: 14,
                        fontWeight: FontWeight.w600)),
              ),
              Builder(builder: (_) {
                final excluded = r['excluded'] == true;
                final net = excluded
                    ? 0.0
                    : (((r['payout'] as num?) ?? 0).toDouble() - entry);
                return Text(excluded ? 'not paid' : _money(net),
                    style: TextStyle(
                        fontStyle: italic,
                        color: net > 0
                            ? Halved.pine
                            : net < 0
                                ? Halved.warning
                                : Halved.muted,
                        fontSize: 14,
                        fontWeight: FontWeight.w700));
              }),
            ]),
          ),
      ]),
    );
  }
}
