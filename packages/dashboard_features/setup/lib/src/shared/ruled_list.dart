/// Rows in one bordered box with a line between them (the web's `<ul
/// className="divide-y rounded-xl border">`): a value per branch, a list of
/// people. Not a table: a row holds fields.
library;

import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';

class RuledList extends StatelessWidget {
  const RuledList({
    required this.children,
    this.padding = const EdgeInsets.all(Space.lg),
    super.key,
  });

  final List<Widget> children;

  /// Around each row.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final line = BorderSide(color: context.madarColors.hairline);
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.control),
        border: Border.fromBorderSide(line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, child) in children.indexed)
            Container(
              padding: padding,
              decoration: i == 0
                  ? null
                  : BoxDecoration(border: Border(top: line)),
              child: child,
            ),
        ],
      ),
    );
  }
}

/// A quiet line under a field; [warning] when it says something is not what
/// it looks like.
class RuleNote extends StatelessWidget {
  const RuleNote(this.text, {this.warning = false, super.key});

  final String text;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Text(
      text,
      style: DashType.small.copyWith(
        color: warning ? c.warning : c.textSecondary,
      ),
    );
  }
}
