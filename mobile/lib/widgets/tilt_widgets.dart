/// widgets/tilt_widgets.dart
/// -------------------------
/// The marks Tilt adds to Stableford's score entry
/// (`~/Downloads/handoff-for-code 26/tilt`): the `TILT ×N` chip after a
/// golfer's name, and the pill that shows what the hole scored WITH the
/// multiplier applied.
///
/// "Triple Tilt" is No Laying Up's phrase and appears only in sentences — the
/// lock-screen line, the guide — never on the chip, which reads `TILT ×N` at
/// every level.
library;

import 'package:flutter/material.dart';

import '../theme/halved_brand.dart';

/// ×2 deep pine, ×3 clay, ×4 and up dark clay — shared by the chip, the
/// points-by-hole card's tint and the tray, so one level is one colour.
Color tiltFill(int multiplier) => multiplier <= 2
    ? Halved.deepPine
    : multiplier == 3
        ? const Color(0xFFB4562A)
        : const Color(0xFF7A3A06);

class TiltChip extends StatelessWidget {
  final int multiplier;
  const TiltChip({super.key, required this.multiplier});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: tiltFill(multiplier),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text('TILT ×$multiplier',
            style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                height: 1,
                fontWeight: FontWeight.w800,
                letterSpacing: .4)),
      );
}

/// The hole's points with the multiplier applied — `+8`, `−12`. Sand when zero
/// or negative; mint-on-pine when positive.
class TiltPointsPill extends StatelessWidget {
  final String text;
  final int? multiplier;
  const TiltPointsPill({super.key, required this.text, this.multiplier});

  @override
  Widget build(BuildContext context) {
    final low = text.isEmpty || text == '0' || text.startsWith('−');
    return Text(text.isEmpty ? '–' : text,
        style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: low ? const Color(0xFF8A4A1C) : Halved.deepPine));
  }
}
