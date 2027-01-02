import 'package:design_system/src/format.dart';
import 'package:flutter/widgets.dart';

/// A sentence for the person at the till. One nothing words in their language
/// comes with the server's own English on a line under it, in a left-to-right
/// isolate: that line is smaller and lighter, so the first is what is read and
/// the second is there to be read out to whoever helps.
class MadarSaid extends StatelessWidget {
  /// Creates the sentence, [text], in [style].
  const MadarSaid(this.text, {required this.style, super.key});

  /// What to say, with or without the server's line.
  final String text;

  /// How the sentence looks; the line under it follows from it.
  final TextStyle style;

  static const String _under = '\n${MadarFormat.lri}';

  @override
  Widget build(BuildContext context) {
    final at = text.indexOf(_under);
    if (at < 0) return Text(text, style: style);
    final color = style.color ?? DefaultTextStyle.of(context).style.color;
    return Text.rich(
      TextSpan(
        text: text.substring(0, at),
        children: [
          TextSpan(
            text: text.substring(at),
            style: TextStyle(
              fontSize: (style.fontSize ?? 14) * .86,
              fontWeight: FontWeight.w400,
              color: color?.withValues(alpha: color.a * .72),
            ),
          ),
        ],
      ),
      style: style,
    );
  }
}
