import 'package:flutter/material.dart';

import '../theme/halved_brand.dart';

/// The dark tile a ⋯ menu opens as (`handoff-stop-watching`, chosen 10 Dec):
/// deepPine, radius 16, cream text at 15/500, icons cream at 75%, hairline
/// dividers in cream at 10%. Wrap the `PopupMenuButton` in this; the popup
/// captures the theme, so the items need no styling of their own except the
/// one that is a different colour (Stop watching, in brightMint).
class DarkMenu extends StatelessWidget {
  final Widget child;
  const DarkMenu({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Theme(
      data: t.copyWith(
        popupMenuTheme: PopupMenuThemeData(
          color: Halved.deepPine,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          textStyle: const TextStyle(
              color: Halved.cream, fontSize: 15, fontWeight: FontWeight.w500),
        ),
        listTileTheme: ListTileThemeData(
          textColor: Halved.cream,
          iconColor: Halved.cream.withValues(alpha: .75),
        ),
        dividerTheme: DividerThemeData(
            color: Halved.cream.withValues(alpha: .10), thickness: 1),
      ),
      child: child,
    );
  }
}
