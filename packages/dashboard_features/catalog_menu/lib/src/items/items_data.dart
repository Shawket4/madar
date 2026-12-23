/// What the items page computes in the browser, as pure functions: the
/// search fold (`lib/normalize.ts`), the tax-rate words (`formatRate`), the
/// paste rows' validation and payload, and the bulk runner
/// (`lib/bulk-runner.ts`).
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart'
    show Category, DashboardApi, UpdateMenuItemRequest;
import 'package:dashboard_kit/dashboard_kit.dart' show dashParseNumber;

import '../shared/menu_text.dart';

/// The page's tabs (`?tab=`).
enum MenuTab { items, categories }

/// The recipe filter (`all` / `missing` / `has`).
enum RecipeFilter { all, missing, has }

/// `has_recipe` for a filter: omitted, false or true.
bool? hasRecipeParam(RecipeFilter f) => switch (f) {
  RecipeFilter.all => null,
  RecipeFilter.missing => false,
  RecipeFilter.has => true,
};

// ponytail: a hand table for the Latin letters a café menu uses, not full
// NFKD (Dart has no Unicode normaliser without a package); widen it if a
// name with another precomposed letter fails to match.
const Map<String, String> _latinFold = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', //
  'ç': 'c', 'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', //
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ñ': 'n', //
  'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', //
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ý': 'y', 'ÿ': 'y',
};

final RegExp _marks = RegExp('[̀-ًͯ-ْ]');

/// `normalize`: lower case, Latin accents and Arabic tashkeel dropped,
/// trimmed (accent-insensitive search).
String normalizeSearch(String s) {
  final lower = s.toLowerCase().replaceAll(_marks, '');
  final b = StringBuffer();
  for (final ch in lower.split('')) {
    b.write(_latinFold[ch] ?? ch);
  }
  return b.toString().trim();
}

/// The rows whose [text] contains [query] (folded); all when it is blank.
List<T> searchRows<T>(List<T> rows, String query, String Function(T) text) {
  final q = normalizeSearch(query);
  if (q.isEmpty) return rows;
  return [
    for (final r in rows)
      if (normalizeSearch(text(r)).contains(q)) r,
  ];
}

/// `formatRate`: a fraction as a percent, 4 decimals at most (`0.14` →
/// `14%`).
String formatRate(num fraction) =>
    '${jsNumberText(jsRound(fraction * 100 * 10000) / 10000)}%';

// ── paste rows ─────────────────────────────────────────────────────────────

/// The paste columns, in default order.
const List<String> pasteKeys = [
  'name',
  'base_price',
  'category',
  'description',
];

/// Why a pasted row cannot be created, as an i18n key, or null when it can
/// (`pasteValidate`): name, then price ([pastePricePiastres]), then the
/// category (an existing category's English name, trimmed, any case).
String? pasteRowError(Map<String, String> row, List<Category> categories) {
  if ((row['name'] ?? '').trim().isEmpty) return 'menu.grid.nameRequired';
  if (pastePricePiastres(row) == null) return 'menu.grid.priceInvalid';
  final cat = (row['category'] ?? '').trim().toLowerCase();
  if (!categories.any((c) => c.name.trim().toLowerCase() == cat)) {
    return 'menu.grid.categoryUnknown';
  }
  return null;
}

/// The category id a pasted row names (by English name), or null.
String? pasteCategoryId(Map<String, String> row, List<Category> categories) {
  final cat = (row['category'] ?? '').trim().toLowerCase();
  for (final c in categories) {
    if (c.name.trim().toLowerCase() == cat) return c.id;
  }
  return null;
}

/// A pasted price in piastres, or null when it is not one (the web's
/// `pastedPricePiastres`): read as a typed number field reads it
/// ([dashParseNumber]), so grouping commas ("1,250.00", as Excel copies what
/// it displays) and Arabic digits are fine; `parseFloat` read "1,250.00" as
/// EGP 1.00 (FDASH-W2-5, the web's WEB-20).
int? pastePricePiastres(Map<String, String> row) {
  final egp = dashParseNumber(row['base_price'] ?? '');
  return egp == null || egp < 0 ? null : jsRound(egp * 100);
}

/// What a bulk run came to (`runBulk`).
typedef BulkResult<T> = ({List<T> ok, List<T> failed});

/// Runs [op] over [rows], [concurrency] at a time; one failure never stops
/// the rest.
Future<BulkResult<T>> runBulk<T>(
  List<T> rows,
  Future<void> Function(T row) op, {
  int concurrency = 4,
}) async {
  final ok = <T>[];
  final failed = <T>[];
  var next = 0;
  Future<void> worker() async {
    while (next < rows.length) {
      final row = rows[next++];
      try {
        await op(row);
        ok.add(row);
      } on Object {
        failed.add(row);
      }
    }
  }

  final n = rows.isEmpty
      ? 1
      : (rows.length < concurrency ? rows.length : concurrency);
  await Future.wait([for (var i = 0; i < n; i++) worker()]);
  return (ok: ok, failed: failed);
}

/// Copies an item, switched off: sizes, recipe, choices and branch prices in
/// one call on the server. A copy is for changing, so it never goes on sale by
/// itself, wherever it was made from. Returns the copy's id.
Future<String> duplicateSwitchedOff(DashboardApi api, String itemId) async {
  final copy = await api.menu.duplicateItem(id: itemId);
  await api.menu.updateMenuItem(
    id: copy.id,
    body: const UpdateMenuItemRequest(isActive: false),
  );
  return copy.id;
}
