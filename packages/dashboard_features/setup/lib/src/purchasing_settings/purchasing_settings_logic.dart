/// Settings > Purchasing: the price tolerance is typed in percent and travels
/// as basis points (bp, 100 = 1%). Exact: no float noise.
library;

import 'package:dashboard_kit/dashboard_kit.dart' show dashParseNumber;

/// The percent a person typed ("2.5", Arabic digits too) as bp, or null
/// when it is not a percent from 0 to 100.
int? percentTextToBp(String text) {
  final n = dashParseNumber(text.trim());
  if (n == null || !n.isFinite) return null;
  final bp = (n * 100).round();
  return bp >= 0 && bp <= 10000 ? bp : null;
}

/// bp as the percent text to edit (250 -> "2.5", 200 -> "2").
String bpToPercentText(int bp) {
  final whole = bp ~/ 100;
  final frac = (bp.abs() % 100)
      .toString()
      .padLeft(2, '0')
      .replaceFirst(RegExp(r'0+$'), '');
  return frac.isEmpty ? '$whole' : '$whole.$frac';
}
