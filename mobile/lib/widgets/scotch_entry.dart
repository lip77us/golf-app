/// widgets/scotch_entry.dart
/// -------------------------
/// Six Point Scotch score entry (`~/Downloads/handoff-for-code 26/
/// six-point-scotch`): the closest-to-the-pin card at the top of the hole card,
/// and the dark tray.
///
/// **Built on Fourball's rows, keypad and tray frame.** A side is named by
/// BOTH golfers' initials (`PL/LS`), never by its colour — most golfers will
/// not read a colour as a name.
///
/// **Nothing here works out a point.** The four categories, the Umby, the
/// difference, the match and the money all arrive decided on
/// [ScotchHoleCard]; the client draws and posts the two things the app cannot
/// see — who was closest, and a press called by hand.
library;

import 'package:flutter/material.dart';

import '../api/models.dart';
import '../theme/halved_brand.dart';
import 'side_colour.dart';
import 'tray_edit_header.dart';

const Color _dim = Color(0x8CFFFFFF);
const Color _panel = Color(0xFF14312A);

/// Gold — the Umby bar and a closest that has not been answered. Appears
/// nowhere else on the tray, so it cannot be read as a result.
const Color _gold = Color(0xFFE9C46A);

// ── the closest-to-the-pin card ──────────────────────────────────────────────

/// `Closest to the pin in regulation · 1 pt` with a chip a golfer and Nobody.
/// A picked golfer's chip wears his side's colour. Tapping the answer again
/// unpicks it.
class ScotchClosestCard extends StatelessWidget {
  final ScotchHoleCard card;

  /// A golfer (`nobody: false`) or Nobody. Null while a request is in flight.
  final void Function(int? playerId, {required bool nobody})? onPick;
  final VoidCallback? onClear;

  /// Set the hole's twist: 0 none, 1 twist, 2 re-twist. Null hides the chips.
  final void Function(int level)? onTwist;

  const ScotchClosestCard({
    super.key,
    required this.card,
    this.onPick,
    this.onClear,
    this.onTwist,
  });

  @override
  Widget build(BuildContext context) {
    final answer = card.closest;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: const BoxDecoration(
        color: Color(0xFFFBF6E6),
        border: Border(bottom: BorderSide(color: Color(0xFFEEF3EE))),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Flexible(
            child: Text('Closest to the pin in regulation',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: Halved.deepPine,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700)),
          ),
          const SizedBox(width: 6),
          const Text('· 1 pt · needs par',
              style: TextStyle(color: Halved.muted, fontSize: 12.5)),
        ]),
        const SizedBox(height: 7),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final p in card.players)
            _chip(
              label: p.first,
              picked: answer.answered && answer.playerId == p.playerId,
              colour: sideColour(p.side),
              onTap: onPick == null
                  ? null
                  : () => answer.playerId == p.playerId && answer.answered
                      ? onClear?.call()
                      : onPick!(p.playerId, nobody: false),
            ),
          _chip(
            label: 'Nobody',
            picked: answer.answered && answer.nobody,
            colour: Halved.muted,
            onTap: onPick == null
                ? null
                : () => answer.answered && answer.nobody
                    ? onClear?.call()
                    : onPick!(null, nobody: true),
          ),
        ]),
        if (card.twist.on && onTwist != null) _twistSection(),
      ]),
    );
  }

  /// Twist / re-twist, chosen like Wolf's call: three chips, one picked.
  Widget _twistSection() {
    final t = card.twist;
    final enabled = t.canSet;
    Widget chip(String label, int level) => _chip(
          label: label,
          picked: t.level == level,
          colour: level == 0 ? Halved.muted : Halved.deepPine,
          onTap: enabled ? () => onTwist!(level) : null,
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 10),
      Row(children: [
        const Flexible(
          child: Text('Twist',
              style: TextStyle(
                  color: Halved.deepPine,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700)),
        ),
        const SizedBox(width: 6),
        Text(t.level > 0 ? '· hole is ×${t.mult}' : '· ×2, then ×4',
            style: const TextStyle(color: Halved.muted, fontSize: 12.5)),
      ]),
      const SizedBox(height: 7),
      Opacity(
        opacity: enabled || t.level > 0 ? 1 : 0.5,
        child: Wrap(spacing: 6, runSpacing: 6, children: [
          chip('No twist', 0),
          chip('Twist ×2', 1),
          chip('Re-twist ×4', 2),
        ]),
      ),
      if (t.text.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text(t.text,
            style: const TextStyle(
                color: Halved.muted, fontSize: 11.5, height: 1.35)),
      ],
    ]);
  }

  Widget _chip({
    required String label,
    required bool picked,
    required Color colour,
    required VoidCallback? onTap,
  }) =>
      Material(
        color: picked ? colour : Colors.white,
        shape: StadiumBorder(
            side: BorderSide(color: picked ? colour : Halved.cardBorder)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
            child: Text(label,
                style: TextStyle(
                    color: picked ? Colors.white : Halved.deepPine,
                    fontSize: 13,
                    fontWeight: FontWeight.w700)),
          ),
        ),
      );
}

// ── the tray ─────────────────────────────────────────────────────────────────

class ScotchHoleTray extends StatelessWidget {
  final ScotchHoleCard card;
  final VoidCallback onEdit;
  final VoidCallback? onPrev;
  final VoidCallback? onNext;
  final int? nextHole;

  final bool gettingResult;
  final bool notSynced;
  final bool picking;

  final void Function(int? playerId, {required bool nobody})? onPickClosest;

  /// Press by hand for a side, or take it back.
  final void Function(int side)? onPress;
  final void Function(int side)? onTakeBack;

  const ScotchHoleTray({
    super.key,
    required this.card,
    required this.onEdit,
    this.onPrev,
    this.onNext,
    this.nextHole,
    this.gettingResult = false,
    this.notSynced = false,
    this.picking = false,
    this.onPickClosest,
    this.onPress,
    this.onTakeBack,
  });

  bool get _hold => gettingResult || notSynced;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Halved.deepPine,
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TrayEditHeader(
              label: 'HOLE ${card.hole} · SIX POINT SCOTCH',
              labelTrailing: card.stake > 0 ? _stake(card.stake) : 'for fun',
              status: gettingResult ? 'Getting result…' : null,
              onEdit: onEdit,
              picking: picking,
            ),
            if (!_hold) ...[
              const SizedBox(height: 10),
              for (final c in card.categories) _category(c),
              const SizedBox(height: 8),
              _holeLine(),
              if (card.press.isNotEmpty) ...[
                const SizedBox(height: 8),
                for (final e in card.press.entries) _pressRow(e.key, e.value),
              ],
              const SizedBox(height: 8),
              _match(),
              if (card.money.isNotEmpty && card.stake > 0) ...[
                const SizedBox(height: 6),
                _money(),
              ],
            ],
            const SizedBox(height: 12),
            _buttons(),
          ],
        ),
      ),
    );
  }

  static String _stake(double s) =>
      '\$${s == s.roundToDouble() ? s.toStringAsFixed(0) : s.toStringAsFixed(2)} a point';

  Color _sideInk(int? side) =>
      side == null ? _dim : sideColour(side, onDark: true);

  // One category: name and points, the reason under it, and the tag.
  Widget _category(ScotchCategory c) {
    final isClosest = c.key == 'closest';
    // Closest not answered: the line reads `Not picked`, gold, with the chips
    // inline so the hole can be finished where the tray is.
    if (isClosest && c.pending && card.needsClosest) {
      return Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
        decoration: BoxDecoration(
          color: _panel,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: _gold.withValues(alpha: .7)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text('${c.label} · ${c.points}',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700)),
            ),
            const Text('Not picked',
                style: TextStyle(
                    color: _gold, fontSize: 12.5, fontWeight: FontWeight.w800)),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final p in card.players)
              _miniChip(p.first, sideColour(p.side, onDark: true),
                  () => onPickClosest?.call(p.playerId, nobody: false)),
            _miniChip('Nobody', _dim,
                () => onPickClosest?.call(null, nobody: true)),
          ]),
        ]),
      );
    }
    final ink = c.cancelled || c.pending ? _dim : _sideInk(c.winner);
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${c.label} · ${c.points}',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700)),
              if (c.reason.isNotEmpty)
                Text(c.reason,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: _dim, fontSize: 11.5)),
            ],
          ),
        ),
        const SizedBox(width: 8),
        if (c.pending)
          const Text('–', style: TextStyle(color: _dim))
        else if (c.cancelled)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0x4DFFFFFF)),
            ),
            child: const Text('cancelled',
                style: TextStyle(
                    color: _dim, fontSize: 11.5, fontStyle: FontStyle.italic)),
          )
        else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(
              color: ink.withValues(alpha: .18),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(c.tag,
                style: TextStyle(
                    color: ink, fontSize: 12, fontWeight: FontWeight.w800)),
          ),
      ]),
    );
  }

  Widget _miniChip(String label, Color ink, VoidCallback onTap) => InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: ink.withValues(alpha: .7)),
          ),
          child: Text(label,
              style: TextStyle(
                  color: ink, fontSize: 12.5, fontWeight: FontWeight.w700)),
        ),
      );

  Widget _holeLine() {
    final h = card.holeLine;
    if (h == null) {
      return const Text('The hole settles once closest is answered.',
          style: TextStyle(color: _dim, fontSize: 12));
    }
    if (h.umby) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: _gold,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(h.umbyText,
            textAlign: TextAlign.center,
            style: const TextStyle(
                color: Halved.deepPine,
                fontSize: 13,
                fontWeight: FontWeight.w900,
                letterSpacing: .3)),
      );
    }
    return Text(h.text,
        style: const TextStyle(
            color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700));
  }

  Widget _pressRow(int side, ScotchPressOffer o) => Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: const Color(0x4DFFFFFF)),
        ),
        child: Row(children: [
          Expanded(
            child: Text(o.text,
                style: const TextStyle(
                    color: Colors.white, fontSize: 12, height: 1.35)),
          ),
          const SizedBox(width: 8),
          if (o.called && onTakeBack != null)
            TextButton(
                onPressed: () => onTakeBack!(side),
                child: const Text('Undo'))
          else if (!o.called && onPress != null)
            FilledButton(
              onPressed: () => onPress!(side),
              style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Halved.deepPine,
                  minimumSize: const Size(64, 40)),
              child: const Text('Press',
                  style: TextStyle(fontWeight: FontWeight.w800)),
            ),
        ]),
      );

  Widget _match() {
    return Row(children: [
      Expanded(
        child: Text(
            'Match after ${card.matchAfter} · ${card.matchText}',
            style: TextStyle(
                color: card.matchLeader == null
                    ? Colors.white
                    : _sideInk(card.matchLeader),
                fontSize: 13,
                fontWeight: FontWeight.w700)),
      ),
    ]);
  }

  Widget _money() => Wrap(spacing: 12, runSpacing: 2, children: [
        for (final m in card.money)
          Text('${m.first} ${m.text}',
              style: TextStyle(
                  color: _sideInk(m.side),
                  fontSize: 12,
                  fontWeight: FontWeight.w600)),
      ]);

  Widget _buttons() {
    final blocked = card.needsClosest;
    final label = blocked
        ? 'Pick closest to the pin'
        : (nextHole == null ? 'Complete Round' : 'Hole $nextHole ›');
    return Row(children: [
      SizedBox(
        width: 48,
        height: 48,
        child: OutlinedButton(
          onPressed: onPrev,
          style: OutlinedButton.styleFrom(
            padding: EdgeInsets.zero,
            shape: const CircleBorder(),
            side: const BorderSide(color: Color(0x4DFFFFFF)),
            foregroundColor: Colors.white,
          ),
          child: const Text('‹', style: TextStyle(fontSize: 20)),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: SizedBox(
          height: 48,
          child: FilledButton(
            // The hole waits for an answer: forward is held until closest is
            // picked, which is what makes the tray's `Not picked` line real.
            onPressed: blocked ? null : onNext,
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: Halved.deepPine,
              disabledBackgroundColor: const Color(0x33FFFFFF),
              disabledForegroundColor: const Color(0x99FFFFFF),
              shape:
                  RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(label,
                  maxLines: 1,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 16)),
            ),
          ),
        ),
      ),
    ]);
  }
}
