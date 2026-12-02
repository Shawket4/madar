/// Mock handlers of the dose editor, the backend's way
/// (`MadarRust/src/menu/dose.rs`): a choice group whose option is sold in an
/// amount the teller dials, and where that amount starts for each size of an
/// item.
///
/// The rule lives on the group row as `amount` (`GroupAmount`, real numbers),
/// so the shared `GET /modifier-groups` lists it; a size's starting amount
/// lives on the item↔group attachment as `dose_by_size` (`{label: number}`).
///
/// Endpoints (`menu.items.read` / `menu.items.edit`, the org guard, 404s):
/// - `PUT /modifier-groups/{gid}/amount`: 400 `DOSE_RULE_INVALID` for a rule
///   that does not hold together, 409 `DOSE_GROUP_SWAPS` for a swap group;
///   the group becomes additive, and per-size amounts that no longer fit
///   (outside the range, or any when the precision changes) are dropped.
/// - `DELETE /modifier-groups/{gid}/amount`: 204; the per-size amounts go too.
/// - `GET /menu-items/{id}/doses`: the item's attached, active dose groups.
/// - `PUT /menu-items/{id}/doses/{gid}`: replaces the per-size amounts; 400
///   for a size the item does not have or an amount outside the rule.
///
/// Seeded with no dose group: a test (or a person in mock mode) makes one.
library;

import 'package:dashboard_api/mock.dart';

import '../area_seed.dart';

const String _read = 'menu.items.read';
const String _edit = 'menu.items.edit';

/// The backend's refusal codes.
const String doseRuleInvalid = 'DOSE_RULE_INVALID';
const String doseGroupSwaps = 'DOSE_GROUP_SWAPS';
const String doseNotOnItem = 'DOSE_GROUP_NOT_ON_ITEM';

const int _maxTicks = 100000;

void registerDoseMocks(MockServer server, MockDb db) {
  final b = DoseBackend(db);

  server.on('PUT', '/modifier-groups/{gid}/amount', (req) {
    req.requireCap(_edit);
    final g = b.group(req.param('gid'));
    req.requireSameOrg(g['org_id'] as String?);
    return MockResponse.ok(b.putAmount(req, g));
  });

  server.on('DELETE', '/modifier-groups/{gid}/amount', (req) {
    req.requireCap(_edit);
    final g = b.group(req.param('gid'));
    req.requireSameOrg(g['org_id'] as String?);
    b.deleteAmount(g);
    return MockResponse.empty();
  });

  server.on('GET', '/menu-items/{id}/doses', (req) {
    req.requireCap(_read);
    final item = b.item(req.param('id'));
    req.requireSameOrg(item['org_id'] as String?);
    return MockResponse.ok(b.doses(item));
  });

  server.on('PUT', '/menu-items/{id}/doses/{gid}', (req) {
    req.requireCap(_edit);
    final item = b.item(req.param('id'));
    req.requireSameOrg(item['org_id'] as String?);
    b.putBySize(req, item, req.param('gid'));
    return MockResponse.ok(b.doses(item));
  });
}

/// The dose endpoints' rules over the mock tables.
class DoseBackend {
  DoseBackend(this.db);

  final MockDb db;

  MockTable get _groups => db[MenuTables.groups];
  MockTable get _links => db[MenuTables.groupLinks];

  MockRow group(String gid) =>
      _groups.find(gid) ??
      (throw MockHttpError(MockResponse.notFound('Modifier group not found')));

  MockRow item(String id) {
    final row = db[MenuTables.menuItems].find(id);
    if (row == null || row['deleted_at'] != null) {
      throw MockHttpError(MockResponse.notFound('Menu item not found'));
    }
    return row;
  }

  static int _scale(int decimals) => decimals == 1 ? 10 : 1;

  /// `exact_ticks`: [amount] in ticks, when it has no more decimal places
  /// than [decimals].
  static int? _ticks(int decimals, Object? amount) {
    if (amount is! num || !amount.isFinite) return null;
    final scaled = amount * _scale(decimals);
    final ticks = scaled.round();
    return (scaled - ticks).abs() < 1e-7 ? ticks : null;
  }

  /// `PUT …/amount` (`GroupAmount::validated`, then the write).
  Map<String, Object?> putAmount(MockRequest req, MockRow g) {
    final body = req.json;
    Never bad(String why) => req.badRequest(why, code: doseRuleInvalid);
    final decimals = (body['decimals'] as num?)?.toInt() ?? 0;
    if (decimals < 0 || decimals > 1) bad('An amount has no decimals, or one');
    int t(Object? n) =>
        _ticks(decimals, n) ??
        bad('Each number may have no more decimal places than the rule allows');
    if (body['max'] == null || body['default'] == null) {
      req.badRequest('Json deserialize error: missing field `max`');
    }
    final min = t(body['min'] ?? 0);
    final max = t(body['max']);
    final step = t(body['step'] ?? 1);
    final start = t(body['default']);
    if (min < 0) bad('The least a dose may be is 0 or more');
    if (max < min || max > _maxTicks) {
      bad('The most a dose may be must be at least its least');
    }
    if (step < 1) bad('The step must be more than 0');
    if (start < min || start > max) {
      bad('The starting amount must be inside the range');
    }
    final unit = (body['unit'] as String?)?.trim();
    if (unit != null && unit.runes.length > 12) {
      bad('The unit is at most 12 characters');
    }
    if (g['effect'] == 'swaps') {
      req.conflict(
        'A group that swaps an ingredient cannot be a dose',
        code: doseGroupSwaps,
      );
    }
    final was = (g['amount'] as Map?)?['decimals'] as num?;
    final precisionChanged = was != null && was.toInt() != decimals;
    double n(int ticks) => ticks / _scale(decimals);
    final rule = <String, Object?>{
      'min': n(min),
      'max': n(max),
      'step': n(step),
      'default': n(start),
      'decimals': decimals,
      if (unit != null && unit.isNotEmpty) 'unit': unit,
    };
    _groups.update(g['id'] as String, {'amount': rule, 'effect': 'adds'});
    // A size's starting amount the new rule no longer holds is dropped.
    for (final l in _links.where((l) => l['group_id'] == g['id'])) {
      final sizes = _bySize(l);
      if (sizes.isEmpty) continue;
      _links.update(l['id'] as String, {
        'dose_by_size': {
          if (!precisionChanged)
            for (final e in sizes.entries)
              if (e.value >= n(min) && e.value <= n(max)) e.key: e.value,
        },
      });
    }
    return rule;
  }

  /// `DELETE …/amount`: an ordinary group again; its per-size amounts go.
  void deleteAmount(MockRow g) {
    _groups.update(g['id'] as String, {'amount': null});
    for (final l in _links.where((l) => l['group_id'] == g['id'])) {
      _links.update(l['id'] as String, {'dose_by_size': null});
    }
  }

  static Map<String, double> _bySize(MockRow link) => {
    for (final e in (link['dose_by_size'] as Map? ?? const {}).entries)
      e.key as String: (e.value as num).toDouble(),
  };

  /// The categories of these ingredients (the ones that have one).
  Set<Object> _categories(Iterable<Object?> ingredientIds) => {
    for (final id in ingredientIds.whereType<String>())
      ?db[MenuTables.ingredients].find(id)?['category_id'],
  };

  /// `load_item_doses`: the item's attached, active dose groups, in the
  /// attachment's order.
  List<Map<String, Object?>> doses(MockRow item) {
    final links = _links.where((l) => l['menu_item_id'] == item['id']).toList()
      ..sort(
        (a, b) =>
            ((a['sort'] as int?) ?? 0).compareTo((b['sort'] as int?) ?? 0),
      );
    final recipe = _categories([
      for (final l in db[MenuTables.recipeLines].where(
        (l) => l['menu_item_id'] == item['id'],
      ))
        l['ingredient_id'],
    ]);
    return [
      for (final link in links)
        if (_groups.find(link['group_id'] as String) case final g?)
          if (g['amount'] != null && g['is_active'] == true)
            () {
              // `option_of`: the first live option the item includes.
              final included = (link['included_option_ids'] as List?)
                  ?.cast<String>();
              final option = (g['options'] as List)
                  .cast<Map<String, Object?>>()
                  .where(
                    (o) =>
                        o['is_active'] == true &&
                        (included == null || included.contains(o['id'])),
                  )
                  .firstOrNull;
              final deducts = _categories([
                for (final l
                    in (option?['recipe'] as List? ?? const [])
                        .cast<Map<String, Object?>>())
                  l['ingredient_id'],
              ]);
              return <String, Object?>{
                'group_id': g['id'],
                'group_name': g['name'],
                'option_id': ?option?['id'],
                'option_name': ?option?['name'],
                'rule': g['amount'],
                'by_size': _bySize(link),
                'doubles_up': deducts.any(recipe.contains),
              };
            }(),
    ];
  }

  /// `PUT /menu-items/{id}/doses/{gid}`: replaces the per-size amounts.
  void putBySize(MockRequest req, MockRow item, String gid) {
    final dose = doses(item).where((d) => d['group_id'] == gid).firstOrNull;
    if (dose == null) {
      req.badRequest(
        'That group is not a dose of this item',
        code: doseNotOnItem,
      );
    }
    final bySize = req.json['by_size'];
    if (bySize is! Map) {
      req.badRequest('Json deserialize error: missing field `by_size`');
    }
    final rule = (dose['rule']! as Map).cast<String, Object?>();
    final decimals = (rule['decimals'] as num?)?.toInt() ?? 0;
    final min = (rule['min'] as num?) ?? 0;
    final max = rule['max']! as num;
    final labels = {
      for (final s in db[MenuTables.sizes].where(
        (s) => s['menu_item_id'] == item['id'] && s['is_active'] == true,
      ))
        s['label'],
    };
    final next = <String, double>{};
    for (final e in bySize.entries) {
      final label = e.key as String;
      if (!labels.contains(label)) {
        req.badRequest('"$label" is not a size of this item');
      }
      final amount = e.value;
      if (amount is! num ||
          _ticks(decimals, amount) == null ||
          amount < min ||
          amount > max) {
        req.badRequest(
          'The amount for "$label" must be between $min and $max',
          code: doseRuleInvalid,
        );
      }
      next[label] = amount.toDouble();
    }
    final link = _links
        .where((l) => l['menu_item_id'] == item['id'] && l['group_id'] == gid)
        .first;
    _links.update(link['id'] as String, {'dose_by_size': next});
  }
}
