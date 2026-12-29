/// Typing to find a permission (the same rules as the web's
/// `features/access/permission-search.ts`): case-insensitive, Arabic
/// spellings folded together, every word must match somewhere in the
/// permission's English or Arabic label, either hint, its group name or its
/// key (`customers.edit`).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:design_system/design_system.dart' show foldForSearch;

/// The words of a query, normalised (none when it is blank).
List<String> searchWords(String query) =>
    foldForSearch(query).split(' ').where((w) => w.isNotEmpty).toList();

/// Whether every word of [words] (from [searchWords]) is in [haystacks].
bool matchesAllWords(List<String> words, Iterable<String?> haystacks) {
  if (words.isEmpty) return true;
  final text = foldForSearch(haystacks.whereType<String>().join('\n'));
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
