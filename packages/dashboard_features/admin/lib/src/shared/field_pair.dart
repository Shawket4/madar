import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';

/// Short fields side by side where there is room, one under the other on a
/// phone (the web's `grid gap-5 sm:grid-cols-n`).
class FieldPair extends StatelessWidget {
  const FieldPair(this.children, {super.key});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) =>
      MediaQuery.sizeOf(context).width < DashBreakpoints.sm
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: Space.card,
          children: children,
        )
      : Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.card,
          children: [for (final c in children) Expanded(child: c)],
        );
}
