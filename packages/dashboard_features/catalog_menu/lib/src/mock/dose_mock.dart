/// Mock handlers of the dose editor, the backend's way
/// (`MadarRust/src/menu/dose.rs`): a choice group whose option is sold in an
/// amount the teller dials, and where that amount starts for each size of an
/// item.
///
/// The rule lives on the group row as `amount` (`GroupAmount`, real numbers),
/// so the shared `GET /modifier-groups` lists it; a size's starting amount
/// lives on the item↔group attachment as `dose_by_size` (`{label: number}`),
/// and a size's own ceiling beside it as `dose_max_by_size`.
///
/// Endpoints (`menu.items.read` / `menu.items.edit`, the org guard, 404s):
/// - `PUT /modifier-groups/{gid}/amount`: 400 `DOSE_RULE_INVALID` for a rule
///   that does not hold together, 409 `DOSE_GROUP_SWAPS` for a swap group;
///   the group becomes additive, and per-size amounts and ceilings that no
///   longer fit (outside the range, or any when the precision changes) are
///   dropped.
/// - `DELETE /modifier-groups/{gid}/amount`: 204; the per-size amounts and
///   ceilings go too.
/// - `GET /menu-items/{id}/doses`: the item's attached, active dose groups.
/// - `PUT /menu-items/{id}/doses/{gid}`: replaces the per-size amounts, and
///   the per-size ceilings when `max_by_size` is sent (left out, the stored
///   ones stay); 400 for a size the item does not have, an amount or a
///   ceiling outside the rule, or a size that starts above its ceiling.
///
/// Named stops (Sada at 0, Mazboot at 1 tsp) at three levels, the most
/// specific winning with its whole list: the organisation's on the rule
/// (`optional` and `stops` ride on `GroupAmount`: left out of a save, kept;
/// always answered), a branch's ([MenuTables.branchDoseStops]) and a drink's
/// ([MenuTables.itemDoseStops]). Every list is checked as madar-shared's
/// `stops_problem` checks it: 400 `DOSE_STOP_INVALID`.
/// - `PUT|DELETE /menu-items/{id}/doses/{gid}/stops`: a drink's own list
///   (`[]` names none) or back to the next level's; both answer the item's
///   doses, which say `stops` and `stops_source` (`drink`, `organisation`,
///   `none`).
/// - `GET /branch-dose-stops?branch_id=`, `PUT|DELETE
///   /branch-dose-stops/{bid}/{gid}`: every dose group of the org as that
///   branch shows it (`stops_source` `branch`, `organisation`, `none`;
///   `drinks_with_own`).
/// - `GET /dose-presets`: the standard Egyptian sugar levels.
/// The unit's Arabic word (`unit_ar`, "معلقة") rides on `GroupAmount` too:
/// left out of a save, kept; sent, trimmed and `""` clears it; answered only
/// when set.
/// A new range or step drops the stops it no longer allows at every level
/// (a branch's or drink's list left with none goes); switching the dose off
/// drops them all.
///
/// Seeded with no dose group: a test (or a person in mock mode) makes one.
///
/// [registerDoseServerBeforeStops] turns the unit into today's production
/// server, from before named stops (review S1: a dashboard may ship before
/// its backend): no `optional`, `stops` or `unit_ar` on a rule (a save's copy
/// is dropped, as serde drops a field it does not know), no `stops` or
/// `stops_source` on an item's doses, and no named-stop route (404).
library;

import 'package:dashboard_api/mock.dart';

import '../area_seed.dart';

const String _read = 'menu.items.read';
const String _edit = 'menu.items.edit';

/// The backend's refusal codes.
const String doseRuleInvalid = 'DOSE_RULE_INVALID';
const String doseGroupSwaps = 'DOSE_GROUP_SWAPS';
const String doseNotOnItem = 'DOSE_GROUP_NOT_ON_ITEM';
const String doseStopInvalid = 'DOSE_STOP_INVALID';

const int _maxTicks = 100000;

void registerDoseMocks(MockServer server, MockDb db) {
  _registerDoseRoutes(server, DoseBackend(db));
}

/// The dose unit as a server from before named stops answers it (see the
/// library note): registered over [registerDoseMocks]' routes, so a test
/// calls it on a server already built. `GET /modifier-groups` answers each
/// rule without the new fields too.
void registerDoseServerBeforeStops(MockServer server, MockDb db) {
  final b = DoseBackend(db, beforeStops: true);
  _registerDoseRoutes(server, b);
  for (final (method, path) in const [
    ('GET', '/dose-presets'),
    ('GET', '/branch-dose-stops'),
    ('PUT', '/branch-dose-stops/{bid}/{gid}'),
    ('DELETE', '/branch-dose-stops/{bid}/{gid}'),
    ('PUT', '/menu-items/{id}/doses/{gid}/stops'),
    ('DELETE', '/menu-items/{id}/doses/{gid}/stops'),
  ]) {
    // No such route: actix's 404.
    server.on(method, path, (req) => req.notFound());
  }
  server.on('GET', '/modifier-groups', (req) {
    final rows = listedGroups(req, db);
    return MockResponse.ok([
      for (final g in rows)
        if (g['amount'] case final Map<Object?, Object?> rule)
          {...g, 'amount': b.answeredRule(rule)}
        else
          g,
    ]);
  });
}

/// `GET /modifier-groups?org_id[&include_inactive]` (require_same_org): the
/// org's groups by sort, then name, as stored (the shared read answers each
/// dose rule with [answeredRuleOf]).
List<MockRow> listedGroups(MockRequest req, MockDb db) {
  final org = req.q('org_id');
  req.requireSameOrg(org);
  final all = req.qBool('include_inactive') ?? false;
  return db[MenuTables.groups].query(
    filters: {'org_id': org},
    where: (g) => all || g['is_active'] == true,
  )..sort((a, b) {
    final c = ((a['sort'] as int?) ?? 0) - ((b['sort'] as int?) ?? 0);
    return c != 0 ? c : compareJson(a['name'], b['name']);
  });
}

/// A stored rule as the API answers it (`amounts_of`): `optional` and
/// `stops` always, `unit_ar` when set.
Map<String, Object?> answeredRuleOf(Map<Object?, Object?> stored) => {
  ...stored.cast<String, Object?>(),
  'optional': stored['optional'] as bool? ?? false,
  'stops': stored['stops'] as List? ?? const [],
};

void _registerDoseRoutes(MockServer server, DoseBackend b) {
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

  server.on('PUT', '/menu-items/{id}/doses/{gid}/stops', (req) {
    req.requireCap(_edit);
    final item = b.item(req.param('id'));
    req.requireSameOrg(item['org_id'] as String?);
    b.putItemStops(req, item, req.param('gid'));
    return MockResponse.ok(b.doses(item));
  });

  server.on('DELETE', '/menu-items/{id}/doses/{gid}/stops', (req) {
    req.requireCap(_edit);
    final item = b.item(req.param('id'));
    req.requireSameOrg(item['org_id'] as String?);
    b._itemStops.removeWhere(
      (r) =>
          r['menu_item_id'] == item['id'] && r['group_id'] == req.param('gid'),
    );
    return MockResponse.ok(b.doses(item));
  });

  server.on('GET', '/branch-dose-stops', (req) {
    req.requireCap(_read);
    final branchId = req.q('branch_id');
    if (branchId == null) {
      req.badRequest('Query deserialize error: missing field `branch_id`');
    }
    final org = b.branchOrg(req, branchId);
    return MockResponse.ok(b.branchStops(org, branchId));
  });

  server.on('PUT', '/branch-dose-stops/{bid}/{gid}', (req) {
    req.requireCap(_edit);
    final branchId = req.param('bid');
    final org = b.branchOrg(req, branchId);
    b.putBranchStops(req, org, branchId, req.param('gid'));
    return MockResponse.ok(b.branchStops(org, branchId));
  });

  server.on('DELETE', '/branch-dose-stops/{bid}/{gid}', (req) {
    req.requireCap(_edit);
    final branchId = req.param('bid');
    final org = b.branchOrg(req, branchId);
    b._branchStops.removeWhere(
      (r) => r['branch_id'] == branchId && r['group_id'] == req.param('gid'),
    );
    return MockResponse.ok(b.branchStops(org, branchId));
  });

  server.on('GET', '/dose-presets', (req) {
    req.requireCap(_read);
    return MockResponse.ok([
      {'key': 'sugar', 'rule': sugarPresetRule},
    ]);
  });
}

/// `dose::sugar_preset()`, as `GET /dose-presets` answers it.
const Map<String, Object?> sugarPresetRule = {
  'min': 0.0,
  'max': 4.0,
  'step': 0.5,
  'default': 0.0,
  'decimals': 1,
  'unit': 'tsp',
  'unit_ar': 'معلقة',
  'optional': true,
  'stops': [
    {'label': 'Sada', 'label_ar': 'سادة', 'amount': 0.0},
    {'label': 'Ala el-riha', 'label_ar': 'ع الريحة', 'amount': 0.5},
    {'label': 'Mazboot', 'label_ar': 'مظبوط', 'amount': 1.0},
    {'label': 'Ziyada', 'label_ar': 'زيادة', 'amount': 2.0},
  ],
};

/// The dose endpoints' rules over the mock tables.
class DoseBackend {
  DoseBackend(this.db, {this.beforeStops = false});

  final MockDb db;

  /// A server from before named stops: a rule knows no `optional`, `stops`
  /// or `unit_ar`, and an item's doses say nothing of stops.
  final bool beforeStops;

  MockTable get _groups => db[MenuTables.groups];
  MockTable get _links => db[MenuTables.groupLinks];
  MockTable get _itemStops => db[MenuTables.itemDoseStops];
  MockTable get _branchStops => db[MenuTables.branchDoseStops];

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
    // Sent: trimmed, and an empty word is none (cleared); left out (or
    // null, as serde reads it): kept. An older server drops it unread.
    final unitAr = beforeStops ? null : (body['unit_ar'] as String?)?.trim();
    if (unitAr != null && unitAr.runes.length > 12) {
      bad('The unit is at most 12 characters');
    }
    final dial = (decimals: decimals, min: min, max: max, step: step);
    // The organisation's stops, when this save names them, checked against
    // the rule being saved; left out, what is stored stays.
    final sent = beforeStops ? null : body['stops'];
    final orgStops = sent == null ? null : tidyStops(req, dial, sent);
    if (g['effect'] == 'swaps') {
      req.conflict(
        'A group that swaps an ingredient cannot be a dose',
        code: doseGroupSwaps,
      );
    }
    final was = (g['amount'] as Map?)?['decimals'] as num?;
    final precisionChanged = was != null && was.toInt() != decimals;
    double n(int ticks) => ticks / _scale(decimals);
    final stored = (g['amount'] as Map?)?.cast<String, Object?>();
    final arabic = unitAr ?? stored?['unit_ar'] as String?;
    final rule = <String, Object?>{
      'min': n(min),
      'max': n(max),
      'step': n(step),
      'default': n(start),
      'decimals': decimals,
      if (unit != null && unit.isNotEmpty) 'unit': unit,
      if (!beforeStops) ...{
        if (arabic != null && arabic.isNotEmpty) 'unit_ar': arabic,
        'optional':
            body['optional'] as bool? ?? stored?['optional'] as bool? ?? false,
        // A stored stop the new dial cannot rest on is dropped.
        'stops': orgStops ?? fitting(dial, stored?['stops']),
      },
    };
    _groups.update(g['id'] as String, {'amount': rule, 'effect': 'adds'});
    _refit(g['id']! as String, dial);
    // A size's starting amount, or its ceiling, the new rule no longer
    // holds is dropped.
    Map<String, double> kept(Map<String, double> sizes) => {
      if (!precisionChanged)
        for (final e in sizes.entries)
          if (e.value >= n(min) && e.value <= n(max)) e.key: e.value,
    };
    for (final l in _links.where((l) => l['group_id'] == g['id'])) {
      final sizes = _bySize(l);
      final most = _maxBySize(l);
      if (sizes.isEmpty && most.isEmpty) continue;
      _links.update(l['id'] as String, {
        'dose_by_size': kept(sizes),
        'dose_max_by_size': kept(most),
      });
    }
    return rule;
  }

  /// `DELETE …/amount`: an ordinary group again; its per-size amounts and
  /// its named stops at every level go.
  void deleteAmount(MockRow g) {
    _groups.update(g['id'] as String, {'amount': null});
    _itemStops.removeWhere((r) => r['group_id'] == g['id']);
    _branchStops.removeWhere((r) => r['group_id'] == g['id']);
    for (final l in _links.where((l) => l['group_id'] == g['id'])) {
      _links.update(l['id'] as String, {
        'dose_by_size': null,
        'dose_max_by_size': null,
      });
    }
  }

  static Map<String, double> _numbers(Object? cell) => {
    for (final e in (cell as Map? ?? const {}).entries)
      e.key as String: (e.value as num).toDouble(),
  };

  static Map<String, double> _bySize(MockRow link) =>
      _numbers(link['dose_by_size']);

  /// The most each size may be dialled to, where it has a ceiling of its own.
  static Map<String, double> _maxBySize(MockRow link) =>
      _numbers(link['dose_max_by_size']);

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
              final rule = answeredRule(g['amount']! as Map);
              final dial = dialOf(rule);
              final own = _itemStops.firstWhere(
                (r) =>
                    r['menu_item_id'] == item['id'] && r['group_id'] == g['id'],
              );
              final org = rule['stops'] as List? ?? const [];
              return <String, Object?>{
                'group_id': g['id'],
                'group_name': g['name'],
                'option_id': ?option?['id'],
                'option_name': ?option?['name'],
                'rule': rule,
                'by_size': _bySize(link),
                'max_by_size': _maxBySize(link),
                'doubles_up': deducts.any(recipe.contains),
                // What the dial shows outside a branch's own list: the
                // drink's own, else the organisation's (only what fits).
                // An older server says nothing of stops.
                if (!beforeStops) ...{
                  'stops': fitting(dial, own?['stops'] ?? org),
                  'stops_source': own != null
                      ? 'drink'
                      : org.isEmpty
                      ? 'none'
                      : 'organisation',
                },
              };
            }(),
    ];
  }

  /// `PUT /menu-items/{id}/doses/{gid}`: replaces the per-size amounts, and
  /// the per-size ceilings when `max_by_size` is sent.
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
    // Left out (an editor that predates it), the stored ceilings stay.
    final sent = req.json['max_by_size'];
    final Map<Object?, Object?> most = sent is Map
        ? sent
        : dose['max_by_size']! as Map;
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
    Map<String, double> checked(String what, Map<Object?, Object?> given) {
      final next = <String, double>{};
      for (final e in given.entries) {
        final label = e.key! as String;
        if (!labels.contains(label)) {
          req.badRequest('"$label" is not a size of this item');
        }
        final amount = e.value;
        if (amount is! num ||
            _ticks(decimals, amount) == null ||
            amount < min ||
            amount > max) {
          req.badRequest(
            'The $what for "$label" must be between $min and $max',
            code: doseRuleInvalid,
          );
        }
        next[label] = amount.toDouble();
      }
      return next;
    }

    final next = checked('amount', bySize);
    final nextMost = checked('most', most);
    // A size starts at its own amount, else the group's default: never above
    // its own ceiling.
    final start = (rule['default']! as num).toDouble();
    for (final e in nextMost.entries) {
      if ((next[e.key] ?? start) > e.value) {
        req.badRequest(
          '"${e.key}" starts above the most it may be',
          code: doseRuleInvalid,
        );
      }
    }
    final link = _links
        .where((l) => l['menu_item_id'] == item['id'] && l['group_id'] == gid)
        .first;
    _links.update(link['id'] as String, {
      'dose_by_size': next,
      'dose_max_by_size': nextMost,
    });
  }
}

/// A dial in ticks: what a stop is checked against.
typedef MockDial = ({int decimals, int min, int max, int step});

extension _DoseStops on DoseBackend {
  /// A stored rule as the API answers it: `optional` and `stops` always
  /// ([answeredRuleOf]); a server from before named stops answers none of
  /// `optional`, `stops` and `unit_ar`.
  Map<String, Object?> answeredRule(Map<Object?, Object?> stored) => beforeStops
      ? {
          for (final e in stored.cast<String, Object?>().entries)
            if (!const {'optional', 'stops', 'unit_ar'}.contains(e.key))
              e.key: e.value,
        }
      : answeredRuleOf(stored);

  MockDial dialOf(Map<String, Object?> rule) {
    final decimals = (rule['decimals'] as num?)?.toInt() ?? 0;
    int t(Object? n) => ((n as num) * DoseBackend._scale(decimals)).round();
    return (
      decimals: decimals,
      min: t(rule['min'] ?? 0),
      max: t(rule['max']),
      step: t(rule['step'] ?? 1),
    );
  }

  /// `dose::fits`.
  static bool _fits(MockDial d, int ticks) =>
      ticks >= d.min &&
      ticks <= d.max &&
      (ticks - d.min) % (d.step < 1 ? 1 : d.step) == 0;

  /// The stops of a stored list the dial can rest on, as stored.
  List<Map<String, Object?>> fitting(MockDial d, Object? stored) => [
    for (final s in (stored as List? ?? const []).whereType<Map>())
      if (DoseBackend._ticks(d.decimals, s['amount']) case final t?
          when _fits(d, t))
        s.cast<String, Object?>(),
  ];

  /// `tidy_stops`: a sent list trimmed, checked (`stops_problem`) and least
  /// first; 400 `DOSE_STOP_INVALID` when it cannot be saved.
  List<Map<String, Object?>> tidyStops(
    MockRequest req,
    MockDial d,
    Object? sent,
  ) {
    if (sent is! List) {
      req.badRequest('Json deserialize error: invalid type: expected a list');
    }
    Never bad(String why) => req.badRequest(why, code: doseStopInvalid);
    final tidy = <Map<String, Object?>>[];
    for (final s in sent) {
      if (s is! Map || s['label'] is! String || s['amount'] is! num) {
        req.badRequest('Json deserialize error: missing field `label`');
      }
      final ar = (s['label_ar'] as String?)?.trim() ?? '';
      tidy.add({
        'label': (s['label']! as String).trim(),
        if (ar.isNotEmpty) 'label_ar': ar,
        'amount': (s['amount']! as num).toDouble(),
      });
    }
    if (tidy.length > 12) bad('A dial has at most 12 named stops');
    final seen = <int>{};
    for (final s in tidy) {
      final t =
          DoseBackend._ticks(d.decimals, s['amount']) ??
          bad("A stop's amount may have no more decimal places than the dial");
      if (!_fits(d, t)) {
        bad("Each stop must be inside the dial's range and on its step");
      }
      final label = s['label']! as String;
      if (label.isEmpty) bad('Each stop needs a name');
      if (label.runes.length > 40 ||
          ((s['label_ar'] as String?)?.runes.length ?? 0) > 40) {
        bad("A stop's name is at most 40 characters");
      }
      if (!seen.add(t)) bad('Two stops cannot sit on the same amount');
    }
    tidy.sort(
      (a, b) => (a['amount']! as double).compareTo(b['amount']! as double),
    );
    return tidy;
  }

  /// `refit_stops`: a branch's or drink's stops the new dial no longer
  /// allows are dropped; a list left with none goes.
  void _refit(String gid, MockDial d) {
    for (final table in [_itemStops, _branchStops]) {
      for (final r in table.where((r) => r['group_id'] == gid)) {
        final all = r['stops'] as List? ?? const [];
        final kept = fitting(d, all);
        if (kept.length == all.length) continue;
        if (kept.isEmpty) {
          table.delete(r['id']! as String);
        } else {
          table.update(r['id']! as String, {'stops': kept});
        }
      }
    }
  }

  /// The group [gid] of [org] as a dose: 404 when it is not the org's, 400
  /// `DOSE_GROUP_NOT_ON_ITEM` when it is not a dose (`dose_rule`).
  Map<String, Object?> _doseRule(MockRequest req, String gid, String org) {
    final g = _groups.find(gid);
    if (g == null || g['org_id'] != org) {
      req.notFound('Modifier group not found');
    }
    final amount = g['amount'] as Map?;
    if (amount == null) {
      req.badRequest('That group is not a dose', code: doseNotOnItem);
    }
    return answeredRule(amount);
  }

  /// `PUT /menu-items/{id}/doses/{gid}/stops`.
  void putItemStops(MockRequest req, MockRow item, String gid) {
    if (!doses(item).any((d) => d['group_id'] == gid)) {
      req.badRequest(
        'That group is not a dose of this item',
        code: doseNotOnItem,
      );
    }
    final rule = _doseRule(req, gid, item['org_id']! as String);
    final stops = tidyStops(req, dialOf(rule), req.json['stops']);
    final row = _itemStops.firstWhere(
      (r) => r['menu_item_id'] == item['id'] && r['group_id'] == gid,
    );
    if (row != null) {
      _itemStops.update(row['id']! as String, {'stops': stops});
    } else {
      _itemStops.insert({
        'org_id': item['org_id'],
        'menu_item_id': item['id'],
        'group_id': gid,
        'stops': stops,
      });
    }
  }

  /// The branch's org, after `require_branch_access` and the org guard.
  String branchOrg(MockRequest req, String branchId) {
    final branch = db['branches'].find(branchId);
    if (branch == null || branch['deleted_at'] != null) {
      req.notFound('Branch not found');
    }
    if (!req.persona.isPlatform) {
      if (branch['org_id'] != req.orgId) {
        req.fail(MockResponse.forbidden('Branch belongs to a different org'));
      }
      req.requireBranch(branchId);
    }
    return branch['org_id']! as String;
  }

  /// `load_branch_stops`: every dose group of [org], by name, as [branchId]
  /// shows it.
  List<Map<String, Object?>> branchStops(String org, String branchId) {
    final groups =
        _groups.where((g) => g['org_id'] == org && g['amount'] != null)
          ..sort((a, b) {
            final c = '${a['name']}'.compareTo('${b['name']}');
            return c != 0 ? c : '${a['id']}'.compareTo('${b['id']}');
          });
    return [
      for (final g in groups)
        () {
          final rule = answeredRule(g['amount']! as Map);
          final own = _branchStops.firstWhere(
            (r) => r['branch_id'] == branchId && r['group_id'] == g['id'],
          );
          final org = rule['stops']! as List;
          return <String, Object?>{
            'group_id': g['id'],
            'group_name': g['name'],
            'rule': rule,
            'stops': own?['stops'] ?? org,
            'stops_source': own != null
                ? 'branch'
                : org.isEmpty
                ? 'none'
                : 'organisation',
            'drinks_with_own': _itemStops
                .where((r) => r['group_id'] == g['id'])
                .length,
          };
        }(),
    ];
  }

  /// `PUT /branch-dose-stops/{bid}/{gid}`.
  void putBranchStops(
    MockRequest req,
    String org,
    String branchId,
    String gid,
  ) {
    final rule = _doseRule(req, gid, org);
    final stops = tidyStops(req, dialOf(rule), req.json['stops']);
    final row = _branchStops.firstWhere(
      (r) => r['branch_id'] == branchId && r['group_id'] == gid,
    );
    if (row != null) {
      _branchStops.update(row['id']! as String, {'stops': stops});
    } else {
      _branchStops.insert({
        'org_id': org,
        'branch_id': branchId,
        'group_id': gid,
        'stops': stops,
      });
    }
  }
}
