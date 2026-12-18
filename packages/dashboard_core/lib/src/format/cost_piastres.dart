/// An ingredient's cost per unit between the EGP a person types and the
/// piastres the server keeps (the web's `egpTextToCostPiastres` /
/// `costPiastresToEgpText`, `src/lib/format.ts`; sweep WEB-17 / FDASH-W2-2).
///
/// The server keeps cost per unit to six decimals of a piastre
/// (`numeric(20,6)`): 0.40 piastres per gram is a real cost, and rounding it
/// to whole piastres priced salt at 0. These move the decimal point of the
/// text instead of multiplying a float.
library;

import 'package:dashboard_kit/dashboard_kit.dart' show dashNumberText;

/// [text] (EGP per unit, Latin or Arabic digits) as piastres with their
/// fraction, to six decimals; null for anything but a non-negative number.
double? egpTextToCostPiastres(String text) {
  // A decimal comma ("0,004") is a decimal point; "1,250" alone could be
  // 1.25 or 1250 per unit and is refused (review N1, `dashNumberText`).
  final s = dashNumberText(text, refuseAmbiguousComma: true);
  if (s == null || !RegExp(r'^(\d+(\.\d*)?|\.\d+)$').hasMatch(s)) return null;
  final piastres = double.tryParse(_shiftDecimal(s, 2));
  if (piastres == null || !piastres.isFinite) return null;
  return double.parse(piastres.toStringAsFixed(6));
}

/// A stored cost per unit (piastres, with a fraction) as the EGP text to
/// edit: exact, no float noise.
String costPiastresToEgpText(num piastres) {
  final raw = piastres.abs().toString();
  final s = raw.contains(RegExp('[eE]'))
      ? piastres.abs().toStringAsFixed(6)
      : raw;
  // A stored negative cost shows its sign (review N5); saving it is refused.
  return '${piastres < 0 ? '-' : ''}${_shiftDecimal(s, -2)}';
}

/// Moves a plain decimal string's point [places] to the right (left when
/// negative). Exact.
String _shiftDecimal(String text, int places) {
  final dot = text.indexOf('.');
  final int0 = dot < 0 ? text : text.substring(0, dot);
  final frac = dot < 0 ? '' : text.substring(dot + 1);
  final intPart = int0.isEmpty ? '0' : int0;
  var digits = intPart + frac;
  var point = intPart.length + places;
  if (point < 0) {
    digits = '${'0' * -point}$digits';
    point = 0;
  }
  if (point > digits.length) digits += '0' * (point - digits.length);
  final whole = digits
      .substring(0, point)
      .replaceFirst(RegExp(r'^0+(?=\d)'), '');
  final rest = digits.substring(point).replaceFirst(RegExp(r'0+$'), '');
  final w = whole.isEmpty ? '0' : whole;
  return rest.isEmpty ? w : '$w.$rest';
}
