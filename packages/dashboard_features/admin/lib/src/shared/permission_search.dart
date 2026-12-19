/// Typing to find a permission (the same rules as the web's
/// `features/access/permission-search.ts`): case-insensitive, Arabic
/// spellings folded together, every word must match somewhere in the
/// permission's English or Arabic label, either hint, its group name or its
/// key (`customers.edit`).
library;

import 'package:dashboard_core/dashboard_core.dart';

const _arabicIndic = '٠١٢٣٤٥٦٧٨٩';
const _easternArabicIndic = '۰۱۲۳۴۵۶۷۸۹';

/// [s] lower-cased with Arabic written one way: tashkeel and tatweel gone,
/// أ إ آ as ا, ة as ه, ى as ي, Arabic-Indic digits as Latin.
String normalizeSearchText(String s) {
  final out = StringBuffer();
  for (final r in s.toLowerCase().runes) {
    if ((r >= 0x064B && r <= 0x065F) || r == 0x0670 || r == 0x0640) continue;
    final ch = String.fromCharCode(r);
    switch (ch) {
      case 'أ' || 'إ' || 'آ' || 'ٱ':
        out.write('ا');
      case 'ة':
        out.write('ه');
      case 'ى':
        out.write('ي');
      default:
        final a = _arabicIndic.indexOf(ch);
        final b = _easternArabicIndic.indexOf(ch);
        out.write(a >= 0 ? '$a' : (b >= 0 ? '$b' : ch));
    }
  }
  return out.toString();
}

/// The words of a query, normalised (none when it is blank).
List<String> searchWords(String query) =>
    normalizeSearchText(query)
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();

/// Whether every word of [words] (from [searchWords]) is in [haystacks].
bool matchesAllWords(List<String> words, Iterable<String?> haystacks) {
  if (words.isEmpty) return true;
  final text = normalizeSearchText(haystacks.whereType<String>().join('\n'));
  return words.every(text.contains);
}

/// Whether [meta] matches [words]; [groupEn] / [groupAr] are its group's names.
bool capabilityMatches(
  CapabilityMeta meta,
  List<String> words, {
  required String groupEn,
  required String groupAr,
}) => matchesAllWords(words, [
  meta.en,
  meta.ar,
  meta.hintEn,
  meta.hintAr,
  groupEn,
  groupAr,
  meta.key,
]);

/// [capabilityMatches] finding the group by the capability's own `group`.
bool capabilityMatchesQuery(CapabilityMeta meta, List<String> words) {
  CapabilityGroup? g;
  for (final x in capabilityGroups) {
    if (x.key == meta.group) g = x;
  }
  return capabilityMatches(
    meta,
    words,
    groupEn: g?.en ?? '',
    groupAr: g?.ar ?? '',
  );
}
