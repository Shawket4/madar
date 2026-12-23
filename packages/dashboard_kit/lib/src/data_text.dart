/// Text that comes from data: a name, an address, a note.
library;

import 'package:design_system/design_system.dart'
    show MadarClippedText, MadarFormat;
import 'package:flutter/widgets.dart';

import 'foundation/l10n.dart';

/// Reads in its own direction, from its first letter ("26 July St, Zamalek"
/// keeps its 26 in front in an Arabic page), apart from what is around it, and
/// still sits at the page's own edge. A line of several ("Barista · Zamalek")
/// runs the page's way, each part in its own direction. The kit's titles, table cells, cards,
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

  static const String _dot = ' · ';

  /// Each part that reads the other way, kept whole.
  String _parts(bool rtl) {
    final page = rtl ? TextDirection.rtl : TextDirection.ltr;
    return [
      for (final p in _split(data))
        (dashTextDirectionOf(p) ?? page) == page ? p : MadarFormat.isolate(p),
    ].join(_dot);
  }

  /// [s] at its dots, but not at one inside a part isolated already
  /// (`MadarFormat.isolate('1000 · Cash')`): cutting that in two leaves marks
  /// without their pair, and the brackets around it fly to the wrong end.
  static List<String> _split(String s) {
    final parts = <String>[];
    var depth = 0;
    var from = 0;
    for (var i = 0; i < s.length; i++) {
      final u = s.codeUnitAt(i);
      if (u >= 0x2066 && u <= 0x2068) depth++;
      if (u == 0x2069 && depth > 0) depth--;
      if (depth == 0 && s.startsWith(_dot, i)) {
        parts.add(s.substring(from, i));
        from = i + _dot.length;
        i = from - 1;
      }
    }
    return parts..add(s.substring(from));
  }

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final line = data.contains(_dot);
    final direction = line ? null : dashTextDirectionOf(data);
    final shown = line ? _parts(rtl) : data;
    final textAlign = align.start == 0
        ? TextAlign.center
        : (align.start < 0) == rtl
        ? TextAlign.right
        : TextAlign.left;
    return maxLines == null
        ? Text(
            shown,
            semanticsLabel: line ? data : null,
            textDirection: direction,
            textAlign: textAlign,
            style: style,
          )
        : MadarClippedText(
            shown,
            semanticsLabel: line ? data : null,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            textDirection: direction,
            textAlign: textAlign,
            style: style,
          );
  }
}
