/// A table cell with a name and what goes under it.
library;

import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';

/// A name with a muted second line (the supplier and where it was
/// delivered).
class TwoLineCell extends StatelessWidget {
  const TwoLineCell(this.title, this.sub, {super.key});

  final String title;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        MadarClippedText(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textDirection: dashTextDirectionOf(title),
          style: DashType.bodyMedium.copyWith(color: c.textPrimary),
        ),
        if (sub != null && sub!.isNotEmpty)
          MadarClippedText(
            sub!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
      ],
    );
  }
}
