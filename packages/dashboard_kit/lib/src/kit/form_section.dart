import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';

import '../data_text.dart';
import '../foundation/tokens.dart';

/// A card of fields. It has no Save of its own: the page has one
/// [DashSaveBar].
class DashFormSection extends StatelessWidget {
  const DashFormSection({
    required this.title,
    required this.children,
    this.hint,
    this.trailing,
    this.footer,
    super.key,
  });

  final String title;
  final String? hint;

  /// At the end of the title's line (a list's small add button).
  final Widget? trailing;
  final Widget? footer;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final pad = MediaQuery.sizeOf(context).width >= DashBreakpoints.sm
        ? Space.xl
        : Space.lg;
    return Align(
      alignment: AlignmentDirectional.topStart,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: DashMetrics.pageReading),
        child: Semantics(
          container: true,
          explicitChildNodes: true,
          child: Container(
            decoration: BoxDecoration(
              color: c.card,
              borderRadius: BorderRadius.circular(Radii.card),
              border: Border.all(color: c.hairline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: EdgeInsets.all(pad),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    spacing: Space.card,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: Space.md,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              spacing: Space.xs,
                              children: [
                                Semantics(
                                  header: true,
                                  child: DashDataText(
                                    title,
                                    style: DashType.sectionTitle.copyWith(
                                      color: c.textPrimary,
                                    ),
                                  ),
                                ),
                                if (hint != null)
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: DashMetrics.proseWide,
                                    ),
                                    child: Text(
                                      hint!,
                                      style: DashType.body.copyWith(
                                        color: c.textSecondary,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          ?trailing,
                        ],
                      ),
                      ...children,
                    ],
                  ),
                ),
                if (footer != null)
                  Container(
                    decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: c.hairline)),
                    ),
                    padding: EdgeInsets.symmetric(
                      horizontal: pad,
                      vertical: Space.md,
                    ),
                    child: DefaultTextStyle.merge(
                      style: DashType.body.copyWith(color: c.textPrimary),
                      child: footer!,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
