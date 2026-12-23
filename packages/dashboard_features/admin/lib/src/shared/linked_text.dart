import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';

import 'url_params.dart';

/// A sentence with one link in it, the words between `<0>` and `</0>` (the
/// web's `Trans`). A screen reader and a keyboard find the link by its words.
class LinkedText extends StatelessWidget {
  const LinkedText(this.text, {required this.to, super.key});
  final String text;

  /// The page it opens; the branch and the dates are kept.
  final String to;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final style = DashType.body.copyWith(color: c.textSecondary);
    final m = RegExp('<0>(.*?)</0>').firstMatch(text);
    if (m == null) return Text(text, style: style);
    return Text.rich(
      TextSpan(
        style: style,
        children: [
          TextSpan(text: text.substring(0, m.start)),
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: DashPressable(
              to: to,
              onTap: () => DashKitHost.open(
                context,
                scopedLocation(to, context.pageUri),
              ),
              semanticLabel: m[1],
              excludeChildSemantics: true,
              pressScale: false,
              builder: (context, s) => Text(
                m[1]!,
                style: DashType.bodyMedium.copyWith(
                  color: c.textPrimary,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ),
          TextSpan(text: text.substring(m.end)),
        ],
      ),
    );
  }
}
