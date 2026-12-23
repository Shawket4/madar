/// Text that comes from data: a name, an address, a note.
library;

import 'package:design_system/design_system.dart' show MadarClippedText;
import 'package:flutter/widgets.dart';

import 'foundation/l10n.dart';

/// Reads in its own direction, from its first letter ("26 July St, Zamalek"
/// keeps its 26 in front in an Arabic page), apart from what is around it, and
/// still sits at the page's own edge. The kit's titles, table cells, cards,
/// rows and options draw with it; a page's own cell does the same for a name.
class DashDataText extends StatelessWidget {
  const DashDataText(
    this.data, {
    this.style,
    this.maxLines,
    this.align = AlignmentDirectional.centerStart,
    super.key,
  });

  final String data;
  final TextStyle? style;

  /// Cut with "…" past these lines (the whole text shows on a hold or a hover);
  /// null wraps.
  final int? maxLines;

  /// Start, centre or end of the page's direction, not of the text's.
  final AlignmentDirectional align;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final direction = dashTextDirectionOf(data);
    final textAlign = align.start == 0
        ? TextAlign.center
        : (align.start < 0) == rtl
        ? TextAlign.right
        : TextAlign.left;
    return maxLines == null
        ? Text(
            data,
            textDirection: direction,
            textAlign: textAlign,
            style: style,
          )
        : MadarClippedText(
            data,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            textDirection: direction,
            textAlign: textAlign,
            style: style,
          );
  }
}
