/// widgets/tilt_champ_board.dart
/// -----------------------------
/// The Tilt championship board (`~/Downloads/handoff-for-code 26/tilt`, phones
/// 10–12): a column per round, dropped rounds struck through, a sat-out round a
/// dash, a live round amber, the total, the prize (italic until the last round
/// closes). A row opens to that golfer's points by hole for ONE round, round
/// chips switching between them, tinted like the casual card.
///
/// Renders the server's `tilt_championship_summary` and works nothing out.
library;

import 'package:flutter/material.dart';

import '../theme/halved_brand.dart';
import 'flight_header.dart';
import 'tilt_widgets.dart';

class TiltChampBoard extends StatefulWidget {
  final Map<String, dynamic> data;
  const TiltChampBoard({super.key, required this.data});

  @override
  State<TiltChampBoard> createState() => _TiltChampBoardState();
}

class _TiltChampBoardState extends State<TiltChampBoard> {
  int? _open;        // player_id of the open row
  int _round = 0;    // index into round_labels of the open row

  static const _roundW = 46.0;
  static const _visible = 4;

  List<Map<String, dynamic>> get _results =>
      ((widget.data['results'] as List?) ?? const []).cast<Map<String, dynamic>>();

  bool get _final {
    if (widget.data['final'] is bool) return widget.data['final'] as bool;
    final total = (widget.data['total_rounds'] as num?)?.toInt() ?? 0;
    final rows = _results;
    if (rows.isEmpty || total == 0) return false;
    return rows.every((r) {
      final done = ((r['round_complete'] as List?) ?? const []).cast<bool>();
      return done.length >= total && done.every((d) => d);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rows = _results;
    if (rows.isEmpty) {
      return const Center(child: Text('No Tilt scores yet.'));
    }
    final total = (widget.data['total_rounds'] as num?)?.toInt() ?? 1;
    final settings =
        ((widget.data['settings'] as List?) ?? const []).cast<String>();
    final blocks = {
      for (final b in (widget.data['flights'] as List? ?? const []))
        (b as Map)['flight'] as int: b,
    };
    final flighted = blocks.isNotEmpty;
    final isFinal = _final;
    // Round columns shown: all of them up to four, then the newest four.
    final cols = total <= _visible ? total : _visible;
    final firstCol = total - cols;

    return ListView(padding: const EdgeInsets.all(16), children: [
      if (settings.isNotEmpty)
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final s in settings)
            Chip(
                label: Text(s, style: const TextStyle(fontSize: 11)),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero),
        ]),
      const SizedBox(height: 8),
      _header(theme, firstCol, cols),
      for (var i = 0; i < rows.length; i++) ...[
        if (flighted &&
            rows[i]['flight'] != null &&
            (i == 0 || rows[i - 1]['flight'] != rows[i]['flight']))
          FlightHeader(
            label: blocks[rows[i]['flight']]?['label']?.toString() ?? '',
            size: (blocks[rows[i]['flight']]?['size'] as int?) ?? 0,
            purse: (blocks[rows[i]['flight']]?['purse'] as num?)?.toDouble(),
          ),
        _row(theme, rows[i], firstCol, cols, isFinal),
      ],
      const SizedBox(height: 10),
      Text(
          'Every round starts at ×1. A dropped round is struck through; a live '
          'round is amber and only fills an empty slot. The prize is italic '
          'until the last round closes.',
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
    ]);
  }

  Widget _header(ThemeData theme, int firstCol, int cols) {
    final labels = [
      for (var i = 0; i < cols; i++) 'R${firstCol + i + 1}',
    ];
    TextStyle s() => theme.textTheme.labelSmall!
        .copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      child: Row(children: [
        const SizedBox(width: 30),
        Expanded(child: Text('PLAYER', style: s())),
        for (final l in labels)
          SizedBox(width: _roundW, child: Text(l, textAlign: TextAlign.center, style: s())),
        SizedBox(width: 48, child: Text('TOT', textAlign: TextAlign.right, style: s())),
        SizedBox(width: 56, child: Text('PRIZE', textAlign: TextAlign.right, style: s())),
      ]),
    );
  }

  Widget _row(ThemeData theme, Map<String, dynamic> r, int firstCol, int cols,
      bool isFinal) {
    final pid = r['player_id'] as int;
    final open = _open == pid;
    final totals = ((r['round_totals'] as List?) ?? const []).cast<num>();
    final numbers = ((r['round_numbers'] as List?) ?? const []).cast<num>();
    final counts = ((r['round_counts'] as List?) ?? const []).cast<bool>();
    final complete = ((r['round_complete'] as List?) ?? const []).cast<bool>();
    final payout = (r['payout'] as num?)?.toDouble();
    final mult = (r['next_mult'] as num?)?.toInt() ?? 1;
    final thru = (r['current_thru'] as num?)?.toInt() ?? 0;

    // Index of the golfer's own entry for each tournament round number.
    int? entryFor(int roundNo) {
      for (var i = 0; i < numbers.length; i++) {
        if (numbers[i].toInt() == roundNo) return i;
      }
      return null;
    }

    Widget cell(int roundNo) {
      final i = entryFor(roundNo);
      if (i == null) {
        return SizedBox(
            width: _roundW,
            child: Center(
                child: Text('–',
                    style: TextStyle(color: theme.colorScheme.onSurfaceVariant))));
      }
      final live = !complete[i];
      final counted = counts[i];
      return SizedBox(
        width: _roundW,
        child: Center(
          child: Text('${totals[i]}',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: live ? const Color(0xFFB4781C) : Halved.deepPine,
                decoration: counted ? null : TextDecoration.lineThrough,
              )),
        ),
      );
    }

    final card = Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() {
          _open = open ? null : pid;
          _round = numbers.isEmpty ? 0 : numbers.length - 1;
        }),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
          child: Column(children: [
            Row(children: [
              SizedBox(
                  width: 30,
                  child: Text('${r['rank'] ?? ''}',
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 15))),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${r['player_name']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 14)),
                      if (mult >= 2 || r['excluded'] == true)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Row(children: [
                            if (mult >= 2) TiltChip(multiplier: mult),
                            if (mult >= 2 && r['excluded'] == true)
                              const SizedBox(width: 6),
                            if (r['excluded'] == true)
                              Text('NOT PAID',
                                  style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: .4,
                                      color: theme.colorScheme.onSurfaceVariant)),
                          ]),
                        ),
                    ]),
              ),
              for (var i = 0; i < cols; i++) cell(firstCol + i + 1),
              SizedBox(
                  width: 48,
                  child: Text('${r['total_points'] ?? 0}',
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 16))),
              SizedBox(
                  width: 56,
                  child: Text(
                      payout != null && payout > 0
                          ? '\$${payout.toStringAsFixed(payout == payout.roundToDouble() ? 0 : 2)}'
                          : '–',
                      textAlign: TextAlign.right,
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          fontStyle: isFinal ? null : FontStyle.italic,
                          color: payout != null && payout > 0
                              ? Colors.green.shade700
                              : theme.colorScheme.onSurfaceVariant))),
            ]),
            if (open) _detail(theme, r, totals, numbers, thru),
          ]),
        ),
      ),
    );
    return card;
  }

  Widget _detail(ThemeData theme, Map<String, dynamic> r, List<num> totals,
      List<num> numbers, int thru) {
    final holesByRound = ((r['round_holes'] as List?) ?? const []);
    if (holesByRound.isEmpty) return const SizedBox.shrink();
    final idx = _round.clamp(0, holesByRound.length - 1);
    final holes =
        ((holesByRound[idx] as List?) ?? const []).cast<Map<String, dynamic>>();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          for (var i = 0; i < numbers.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                label: Text('R${numbers[i].toInt()}',
                    style: const TextStyle(fontSize: 12)),
                selected: i == idx,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _round = i),
              ),
            ),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 4, runSpacing: 4, children: [
          for (final h in holes) _holeCell(h),
        ]),
      ]),
    );
  }

  Widget _holeCell(Map<String, dynamic> h) {
    final pts = (h['points'] as num?)?.toInt();
    final mult = (h['mult'] as num?)?.toInt() ?? 1;
    final on = mult >= 2;
    final neg = (pts ?? 0) < 0;
    return Container(
      width: 34,
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: on
            ? tiltFill(mult)
            : neg
                ? const Color(0xFFF7E4D3)
                : const Color(0xFFF0F4F1),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(children: [
        Text('${h['hole']}',
            style: TextStyle(
                fontSize: 9, color: on ? Colors.white70 : Halved.muted)),
        Text(pts == null ? '–' : (neg ? '−${-pts}' : '$pts'),
            style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: on
                    ? Colors.white
                    : neg
                        ? const Color(0xFF8A4A1C)
                        : Halved.deepPine)),
      ]),
    );
  }
}
