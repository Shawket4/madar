/// Combined categories, as madar-shared rules them (madar-catalog
/// `combined`, run by the dashboard bridge): which ones a manager lists and
/// in what order, which a branch hides, what a till shows for each (its
/// name, its headed sections, its picture) and when a till shows none of it.
/// The page asks; it never sorts, filters or names a combined category
/// itself. Web: `features/menu/combined/rule.ts`.
library;

import 'dart:convert';

import 'package:dashboard_api/dashboard_api.dart'
    show Category, CombinedCategory, MenuItem;
import 'package:flutter/foundation.dart' show immutable;
import 'package:rust_bridge_dashboard/rules.dart' as rules;

import '../shared/category_picture.dart';

/// One member category as a till lays it out: its heading and its items.
typedef TillSection = ({String categoryId, String name, List<String> itemIds});

/// The picture a till draws for a combined category: [source] is
/// `override_catalog`, `matched` (both name [catalogKey]), `category` (the
/// member [categoryId]'s own picture) or `none`.
typedef TillPicture = ({String source, String? catalogKey, String? categoryId});

/// A combined category as a till shows it: never without something to sell.
@immutable
class TillCombined {
  const TillCombined({
    required this.id,
    required this.name,
    required this.sections,
    required this.picture,
  });

  factory TillCombined.fromJson(Map<String, Object?> j) {
    final p = (j['picture'] as Map?)?.cast<String, Object?>() ?? const {};
    return TillCombined(
      id: j['id']! as String,
      name: j['name']! as String,
      sections: [
        for (final s in (j['sections']! as List).cast<Map<String, Object?>>())
          (
            categoryId: s['category_id']! as String,
            name: s['name']! as String,
            itemIds: (s['item_ids']! as List).cast<String>(),
          ),
      ],
      picture: (
        source: p['source'] as String? ?? 'none',
        catalogKey: p['catalog_key'] as String?,
        categoryId: p['category_id'] as String?,
      ),
    );
  }

  final String id;

  /// Its name as the reader sees it.
  final String name;
  final List<TillSection> sections;
  final TillPicture picture;

  /// The items the till opens, counted from the rule's sections.
  int get itemCount => sections.fold(0, (n, s) => n + s.itemIds.length);
}

/// One row of a manager's list: [hidden] when the branch asked about hides
/// it (an organisation's one only).
typedef ListedCombined = ({CombinedCategory combined, bool hidden});

String _combinedJson(List<CombinedCategory> all) =>
    jsonEncode([for (final c in all) c.toJson()]);

List<ListedCombined> _listed(
  List<CombinedCategory> all,
  String json,
  String? branchId,
  String lang,
) => [
  for (final l
      in (jsonDecode(
                rules.combinedListed(
                  combinedJson: json,
                  branch: branchId,
                  locale: lang,
                ),
              )
              as List)
          .cast<Map<String, Object?>>())
    (combined: all[l['index']! as int], hidden: l['hidden'] == true),
];

/// The combined categories a manager lists, in order. No branch: the
/// organisation's. A branch: the organisation's (each flagged when that
/// branch hides it), then that branch's own.
List<ListedCombined> listedCombined(
  List<CombinedCategory> all,
  String? branchId,
  String lang,
) => _listed(all, _combinedJson(all), branchId, lang);

/// A branch's list in its two parts. The rule answers the organisation's
/// first and then the branch's own, so the organisation's are as many rows
/// as the organisation's own list holds.
({List<ListedCombined> fromOrganisation, List<ListedCombined> own})
branchListedCombined(List<CombinedCategory> all, String branchId, String lang) {
  final json = _combinedJson(all);
  final listed = _listed(all, json, branchId, lang);
  final organisations = _listed(all, json, null, lang).length;
  return (
    fromOrganisation: listed.sublist(0, organisations),
    own: listed.sublist(organisations),
  );
}

/// What the rule reads of a combined category: the API's row
/// (`CombinedCategory.toJson()`), or a draft of one (`id`, `name`,
/// `name_translations`, `category_ids`, `image_catalog_key`).
typedef CombinedInput = Map<String, Object?>;

/// What the tills of [branchId] (none: a branch with no setup of its own)
/// show for these combined categories, in order. One with nothing to sell
/// (no member, members that are off or deleted, no item on sale) is not in
/// the answer.
List<TillCombined> tillCombined(
  List<CombinedInput> all,
  String? branchId,
  List<Category> categories,
  List<MenuItem> items,
  String lang,
) {
  final shown = rules.combinedShown(
    combinedJson: jsonEncode(all),
    branch: branchId,
    categoriesJson: jsonEncode([
      for (final c in categories)
        {
          'id': c.id,
          'name': c.name,
          'name_translations': c.nameTranslations,
          'is_active': c.isActive,
          'deleted_at': c.deletedAt?.toIso8601String(),
          // The rule borrows a member's picture only where the reader has
          // one for it.
          'has_picture':
              categoryPictureKind(c.resolvedImage) != CategoryPictureKind.none,
        },
    ]),
    itemsJson: jsonEncode([
      for (final m in items)
        {
          'id': m.id,
          'category_id': m.categoryId,
          'is_active': m.isActive,
          'deleted_at': m.deletedAt?.toIso8601String(),
        },
    ]),
    locale: lang,
  );
  return [
    for (final s in (jsonDecode(shown) as List).cast<Map<String, Object?>>())
      TillCombined.fromJson(s),
  ];
}
