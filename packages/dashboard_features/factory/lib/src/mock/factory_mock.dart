/// The factory's mock backend: every `/production/*` route on the shared
/// [MockServer], over a small in-memory store seeded with the visuals' cast:
/// the Factory location (kind factory); Chocolate cake (recipe v2: 20 pcs,
/// flour 5 kg, sugar 3 kg, eggs 60, butter 2 kg, cocoa 0.5 kg, extra 50.00,
/// shelf life 3 days) and Carrot cake (v1: 12 pcs, extra 40.00); PR-13 done
/// (12 planned, 11 good, 1 rejected), PR-14 a draft of 20 due today; butter
/// 0.8 kg on hand (short 1.2).
///
/// The rules are the server's (madar-shared `production`): the scale rule,
/// the cost formula, short stock warns and never blocks, a void inside 24 h.
/// Capabilities are checked as the contract says; errors carry its codes.
library;

import 'package:dashboard_api/mock.dart';

import '../shared/factory_lib.dart';

/// Stable ids of the seed.
abstract final class FactoryIds {
  static final String org = SeedIds.sabahOrg;
  static final String factory = mockUuid('fac:branch:factory');
  static final String chocolate = mockUuid('fac:item:chocolate');
  static final String carrot = mockUuid('fac:item:carrot');
  static final String flour = mockUuid('fac:item:flour');
  static final String sugar = mockUuid('fac:item:sugar');
  static final String eggs = mockUuid('fac:item:eggs');
  static final String butter = mockUuid('fac:item:butter');
  static final String cocoa = mockUuid('fac:item:cocoa');
  static final String bomChoc1 = mockUuid('fac:bom:choc1');
  static final String bomChoc2 = mockUuid('fac:bom:choc2');
  static final String bomCarrot1 = mockUuid('fac:bom:carrot1');
  static final String pr13 = mockUuid('fac:order:13');
  static final String pr14 = mockUuid('fac:order:14');
}

class _Item {
  _Item(this.id, this.name, this.unit, this.cost, this.onHand, {this.shelf});

  final String id;
  final String name;
  final String unit;

  /// Piastres per base unit; null = unknown.
  double? cost;
  double onHand;
  int? shelf;
  bool producible = false;
}

class _Bom {
  _Bom(
    this.id,
    this.item,
    this.version,
    this.out,
    this.extra,
    this.lines, {
    this.active = true,
  });

  final String id;
  final String item;
  final int version;
  final double out;
  final int extra;
  final List<(String, double)> lines;
  bool active;
}

class _Order {
  _Order(this.id, this.number, this.bom, this.planned, this.due);

  final String id;
  final int number;
  final _Bom bom;
  double planned;
  String? due;
  String? note;
  String status = 'draft';
  double? good;
  double? scrap;
  int? consumed;
  int? extra;
  int? total;
  double? unitCost;
  bool costMissing = false;
  String? voidNote;
  String? shortfallOf;
  String createdAt = '';
  String? startedAt, completedAt, cancelledAt, voidedAt;
  // id -> (expected, actual, fromBom, frozen unit cost)
  final Map<String, (double, double, bool, double?)> inputs = {};
}

class _Store {
  _Store(this.db) {
    _seedOrgAndFactory();
    final now = db.clock.now;
    String ago(Duration d) => now.subtract(d).toIso8601String();
    items = {
      for (final i in [
        _Item(FactoryIds.flour, 'Flour', 'kg', 3000, 200),
        _Item(FactoryIds.sugar, 'Sugar', 'kg', 4000, 80),
        _Item(FactoryIds.eggs, 'Eggs', 'pcs', 300, 300),
        _Item(FactoryIds.butter, 'Butter', 'kg', 25000, 0.8),
        _Item(FactoryIds.cocoa, 'Cocoa', 'kg', 40000, 10),
        _Item(FactoryIds.chocolate, 'Chocolate cake', 'pcs', null, 0, shelf: 3)
          ..producible = true,
        _Item(FactoryIds.carrot, 'Carrot cake', 'pcs', null, 2, shelf: 3)
          ..producible = true,
      ])
        i.id: i,
    };
    boms = [
      _Bom(FactoryIds.bomChoc1, FactoryIds.chocolate, 1, 20, 4500, [
        (FactoryIds.flour, 5),
        (FactoryIds.sugar, 3),
        (FactoryIds.eggs, 60),
        (FactoryIds.butter, 2),
      ], active: false),
      _Bom(FactoryIds.bomChoc2, FactoryIds.chocolate, 2, 20, 5000, [
        (FactoryIds.flour, 5),
        (FactoryIds.sugar, 3),
        (FactoryIds.eggs, 60),
        (FactoryIds.butter, 2),
        (FactoryIds.cocoa, 0.5),
      ]),
      _Bom(FactoryIds.bomCarrot1, FactoryIds.carrot, 1, 12, 4000, [
        (FactoryIds.flour, 3),
        (FactoryIds.sugar, 2),
        (FactoryIds.eggs, 36),
        (FactoryIds.butter, 1.2),
      ]),
    ];
    final carrotBom = boms.last;
    final p13 = _Order(
      FactoryIds.pr13,
      13,
      carrotBom,
      12,
      _ymd(now.subtract(const Duration(days: 1))),
    );
    _fill(p13, 12);
    p13
      ..status = 'done'
      ..good = 11
      ..scrap = 1
      ..createdAt = ago(const Duration(days: 1, hours: 4))
      ..startedAt = ago(const Duration(hours: 22))
      // Within the 24-hour void window, so the done drawer offers Void.
      ..completedAt = ago(const Duration(hours: 20));
    final p14 = _Order(FactoryIds.pr14, 14, boms[1], 20, _ymd(now))
      ..createdAt = ago(const Duration(hours: 2));
    _fill(p14, 20);
    orders = [p13, p14];
    final cost = _costOf(p13);
    p13
      ..consumed = cost.$1
      ..extra = scaleExtra(carrotBom.extra, 12, 12)
      ..total = cost.$1 + scaleExtra(carrotBom.extra, 12, 12)
      ..unitCost = (cost.$1 + scaleExtra(carrotBom.extra, 12, 12)) / 11;
  }

  /// The seeded org runs the factory module, and its Factory is a location
  /// of kind factory (copied from one of its branches), so the module gate,
  /// the branch list and the scope bar see what the real server would.
  void _seedOrgAndFactory() {
    final org = db['orgs'].find(FactoryIds.org);
    if (org != null) {
      final modules = [
        for (final m in (org['modules'] as List? ?? const [])) m as String,
      ];
      if (!modules.contains('factory')) {
        db['orgs'].update(FactoryIds.org, {
          'modules': [...modules, 'factory'],
        });
      }
    }
    if (db['branches'].find(FactoryIds.factory) == null) {
      final template = db['branches'].firstWhere(
        (b) => b['org_id'] == FactoryIds.org,
      );
      if (template != null) {
        db['branches'].insert({
          ...template,
          'id': FactoryIds.factory,
          'name': 'Factory',
          'kind': 'factory',
          'code': 'FAC',
          'printer_ip': null,
          'printer_port': null,
          'printer_brand': null,
        });
      }
    }
  }

  final MockDb db;
  late final Map<String, _Item> items;
  late final List<_Bom> boms;
  late final List<_Order> orders;
  int _nextNumber = 15;
  int _seq = 0;
  final Set<String> factories = {FactoryIds.factory};

  static String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String get today => _ymd(db.clock.now);

  String newId() => mockUuid('fac:new:${++_seq}');

  void _fill(_Order o, double planned) {
    o.inputs.clear();
    for (final (id, q) in o.bom.lines) {
      final e = scaleQty(q, planned, o.bom.out);
      o.inputs[id] = (e, e, true, null);
    }
  }

  (int, bool) _costOf(_Order o) {
    var sum = 0.0;
    var missing = false;
    for (final e in o.inputs.entries) {
      final c = items[e.key]!.cost;
      if (c == null) {
        missing = true;
      } else {
        sum += e.value.$2 * c;
      }
    }
    return (sum.round(), missing);
  }

  _Bom activeBom(String item) =>
      boms.firstWhere((b) => b.item == item && b.active);

  Map<String, Object?> stamp(String? at, MockRequest req) => {
    'at': at ?? db.nowIso,
    'by': req.persona.userId,
    'by_name': req.persona.displayName,
  };

  // ── JSON views ────────────────────────────────────────────────────────────

  Map<String, Object?> bomJson(_Bom b) {
    final item = items[b.item]!;
    int? ing = 0;
    final lines = <Map<String, Object?>>[];
    for (final (i, (id, q)) in b.lines.indexed) {
      final it = items[id]!;
      final lc = it.cost == null ? null : (q * it.cost!).round();
      ing = (ing == null || lc == null) ? null : ing + lc;
      lines.add({
        'id': mockUuid('fac:line:${b.id}:$id'),
        'org_ingredient_id': id,
        'name': it.name,
        'unit': it.unit,
        'quantity': q,
        'usable_quantity': q,
        'position': i,
        'is_producible': it.producible,
        'unit_cost': it.cost,
        'line_cost': lc,
      });
    }
    return {
      'id': b.id,
      'org_id': FactoryIds.org,
      'output_item_id': b.item,
      'output_name': item.name,
      'unit': item.unit,
      'version': b.version,
      'is_active': b.active,
      'output_qty': b.out,
      'extra_cost_per_batch': b.extra,
      'shelf_life_days': item.shelf,
      'lines': lines,
      'ingredients_cost': ing,
      'batch_cost': ing == null ? null : ing + b.extra,
      'cost_missing': ing == null,
      'created': {'at': db.nowIso, 'by': 'mock', 'by_name': 'Omar Said'},
    };
  }

  Map<String, Object?> summaryJson(_Bom b) {
    final j = bomJson(b);
    return {
      'id': b.id,
      'version': b.version,
      'output_qty': b.out,
      'extra_cost_per_batch': b.extra,
      'ingredients_cost': j['ingredients_cost'],
      'batch_cost': j['batch_cost'],
      'cost_missing': j['cost_missing'],
    };
  }

  Map<String, Object?> productJson(_Item i) {
    final versions = boms.where((b) => b.item == i.id).toList();
    final active = versions.where((b) => b.active).firstOrNull;
    return {
      'org_ingredient_id': i.id,
      'name': i.name,
      'unit': i.unit,
      'is_producible': i.producible,
      'shelf_life_days': i.shelf,
      'active_bom': active == null ? null : summaryJson(active),
      'versions': versions.length,
    };
  }

  Map<String, Object?> orderJson(_Order o, {bool inputs = true}) {
    final open = o.status == 'draft' || o.status == 'in_progress';
    final item = items[o.bom.item]!;
    final lines = <Map<String, Object?>>[];
    var ing = 0.0;
    var unknown = false;
    for (final (pos, e) in o.inputs.entries.indexed) {
      final it = items[e.key]!;
      final (expected, actual, fromBom, frozen) = e.value;
      final cost = open ? it.cost : frozen;
      final value = cost == null ? null : (actual * cost).round();
      if (value == null) {
        unknown = true;
      } else {
        ing += value;
      }
      final short = milli(actual) > milli(it.onHand)
          ? fromMilli(milli(actual) - milli(it.onHand))
          : 0.0;
      lines.add({
        'id': mockUuid('fac:in:${o.id}:${e.key}'),
        'org_ingredient_id': e.key,
        'name': it.name,
        'unit': it.unit,
        'bom_qty': fromBom
            ? o.bom.lines.firstWhere((l) => l.$1 == e.key).$2
            : null,
        'expected_qty': expected,
        'actual_qty': actual,
        'from_bom': fromBom,
        if (open) 'on_hand': it.onHand,
        if (open) 'short': short,
        'unit_cost': cost,
        'value': value,
        'position': pos,
      });
    }
    final planned = o.status == 'done' || o.status == 'voided'
        ? o.total
        : (unknown
              ? null
              : ing.round() + scaleExtra(o.bom.extra, o.planned, o.bom.out));
    final done = o.completedAt != null;
    return {
      'id': o.id,
      'org_id': FactoryIds.org,
      'branch_id': FactoryIds.factory,
      'branch_name': 'Factory',
      'number': o.number,
      'reference': 'PR-${o.number}',
      'status': o.status,
      'output_item_id': o.bom.item,
      'output_name': item.name,
      'unit': item.unit,
      'bom_id': o.bom.id,
      'bom_version': o.bom.version,
      'bom_output_qty': o.bom.out,
      'extra_cost_per_batch': o.bom.extra,
      'planned_qty': o.planned,
      'good_qty': o.good,
      'scrap_qty': o.scrap,
      'due_date': o.due,
      'note': o.note,
      'consumed_cost': o.consumed,
      'extra_cost': o.extra,
      'total_cost': o.total,
      'unit_cost': o.unitCost,
      'cost_missing': o.costMissing,
      'yield_ratio': o.good == null ? null : o.good! / o.planned,
      'scrap_rate': o.good == null || (o.good! + (o.scrap ?? 0)) == 0
          ? null
          : (o.scrap ?? 0) / (o.good! + (o.scrap ?? 0)),
      'planned_batch_cost': planned,
      'inputs': inputs ? lines : <Object>[],
      'created': _stampAt(o.createdAt),
      'started': o.startedAt == null ? null : _stampAt(o.startedAt!),
      'completed': o.completedAt == null ? null : _stampAt(o.completedAt!),
      'cancelled': o.cancelledAt == null ? null : _stampAt(o.cancelledAt!),
      'voided': o.voidedAt == null ? null : _stampAt(o.voidedAt!),
      'void_note': o.voidNote,
      if (o.status == 'done' && done)
        'void_until': DateTime.parse(
          o.completedAt!,
        ).add(const Duration(hours: 24)).toIso8601String(),
      if (done) 'made_on': o.completedAt!.substring(0, 10),
      if (done && item.shelf != null)
        'expires_on': _ymd(
          DateTime.parse(o.completedAt!).add(Duration(days: item.shelf!)),
        ),
      'shortfall_of': o.shortfallOf,
    };
  }

  Map<String, Object?> _stampAt(String at) => {
    'at': at,
    'by': 'mock',
    'by_name': 'Omar Said',
  };

  _Order order(MockRequest req) {
    final id = req.param('id');
    final o = orders.where((x) => x.id == id).firstOrNull;
    if (o == null) req.notFound('Production order not found');
    return o;
  }

  _Order create(
    MockRequest req,
    String item,
    double qty,
    String? due,
    String? note,
  ) {
    final bom = boms.where((b) => b.item == item && b.active).firstOrNull;
    if (bom == null) {
      req.conflict(
        'This product has no active recipe.',
        code: 'PRODUCTION_NO_ACTIVE_BOM',
      );
    }
    if (qty <= 0) {
      req.badRequest(
        'Quantity must be greater than 0',
        code: 'PRODUCTION_BAD_QTY',
      );
    }
    final o = _Order(newId(), _nextNumber++, bom, qty, due)
      ..note = note
      ..createdAt = db.nowIso;
    _fill(o, qty);
    orders.insert(0, o);
    return o;
  }

  /// The inputs as edited by [edits] (an unknown id adds; 0 on an added one
  /// removes).
  void applyInputs(_Order o, List<Object?> edits) {
    for (final e in edits.cast<Map<String, Object?>>()) {
      final id = e['org_ingredient_id']! as String;
      final qty = (e['actual_qty']! as num).toDouble();
      final cur = o.inputs[id];
      if (cur == null) {
        if (qty > 0) o.inputs[id] = (0, qty, false, null);
      } else if (!cur.$3 && qty == 0) {
        o.inputs.remove(id);
      } else {
        o.inputs[id] = (cur.$1, qty, cur.$3, cur.$4);
      }
    }
  }

  Map<String, Object?> preview(_Order o, Map<String, Object?> body) {
    final good = (body['good_qty']! as num).toDouble();
    final scrap = (body['scrap_qty'] as num?)?.toDouble() ?? 0;
    final typed = {
      for (final e
          in (body['inputs'] as List? ?? const []).cast<Map<String, Object?>>())
        e['org_ingredient_id']! as String: (e['actual_qty']! as num).toDouble(),
    };
    final rows = <Map<String, Object?>>[];
    final warnings = <Map<String, Object?>>[];
    var sum = 0.0;
    var missing = false;
    for (final e in o.inputs.entries) {
      final it = items[e.key]!;
      final bomQty = o.bom.lines.where((l) => l.$1 == e.key).firstOrNull?.$2;
      final expected = bomQty == null
          ? 0.0
          : scaleQty(bomQty, good + scrap, o.bom.out);
      final actual = typed[e.key] ?? e.value.$2;
      final variance = differenceOf(expected, actual);
      final short = milli(actual) > milli(it.onHand)
          ? fromMilli(milli(actual) - milli(it.onHand))
          : 0.0;
      if (it.cost == null) {
        missing = true;
        warnings.add({
          'code': 'COST_MISSING',
          'org_ingredient_id': e.key,
          'name': it.name,
        });
      } else {
        sum += actual * it.cost!;
      }
      if (short > 0) {
        warnings.add({
          'code': 'INPUT_SHORT',
          'org_ingredient_id': e.key,
          'name': it.name,
          'qty': short,
        });
      }
      if (variance > 0) {
        warnings.add({
          'code': 'OVERUSE',
          'org_ingredient_id': e.key,
          'name': it.name,
          'qty': variance,
        });
      } else if (variance < 0) {
        warnings.add({
          'code': 'UNDERUSE',
          'org_ingredient_id': e.key,
          'name': it.name,
          'qty': -variance,
        });
      }
      rows.add({
        'org_ingredient_id': e.key,
        'name': it.name,
        'unit': it.unit,
        'expected_qty': expected,
        'actual_qty': actual,
        'variance': variance,
        'variance_value': it.cost == null
            ? null
            : (variance * it.cost!).round(),
        'on_hand': it.onHand,
        'short': short,
        'unit_cost': it.cost,
      });
    }
    final extra = scaleExtra(o.bom.extra, o.planned, o.bom.out);
    final consumed = missing ? null : sum.round();
    final total = consumed == null ? null : consumed + extra;
    final plannedTotal = _plannedTotal(o);
    return {
      'planned_qty': o.planned,
      'good_qty': good,
      'scrap_qty': scrap,
      'consumed_cost': consumed,
      'extra_cost': extra,
      'total_cost': total,
      'unit_cost': total == null || good == 0 ? null : total / good,
      'cost_missing': missing,
      'planned_unit_cost': plannedTotal == null
          ? null
          : plannedTotal / o.planned,
      'yield_ratio': good / o.planned,
      'scrap_rate': good + scrap == 0 ? 0.0 : scrap / (good + scrap),
      'inputs': rows,
      'warnings': warnings,
      'shortfall_qty': (o.planned - good - scrap) > 0
          ? o.planned - good - scrap
          : 0.0,
    };
  }

  int? _plannedTotal(_Order o) {
    var sum = 0.0;
    for (final (id, q) in o.bom.lines) {
      final c = items[id]!.cost;
      if (c == null) return null;
      sum += scaleQty(q, o.planned, o.bom.out) * c;
    }
    return sum.round() + scaleExtra(o.bom.extra, o.planned, o.bom.out);
  }
}

/// A float as the contract's `f64` (a whole number stays a number).
void registerFactoryRoutes(MockServer server, MockDb db) {
  final s = _Store(db);
  const orders = '/production/orders/{id}';

  void gate(MockRequest req, String cap) => req.requireCap(cap);

  server.on('GET', '/production/orgs/{org_id}/locations', (req) {
    gate(req, 'production.orders.read');
    return MockResponse.ok([
      for (final id in s.factories)
        {
          'branch_id': id,
          'name': 'Factory',
          'kind': 'factory',
          'open_orders': s.orders
              .where((o) => o.status == 'draft' || o.status == 'in_progress')
              .length,
        },
    ]);
  });

  server.on('GET', '/production/orgs/{org_id}/products', (req) {
    gate(req, 'production.boms.read');
    return MockResponse.ok([
      for (final i in s.items.values)
        if (i.producible) s.productJson(i),
    ]);
  });

  server.on('PATCH', '/production/items/{org_ingredient_id}', (req) {
    gate(req, 'production.boms.edit');
    final item = s.items[req.param('org_ingredient_id')];
    if (item == null) req.notFound('Item not found');
    final b = req.json;
    if (b['is_producible'] == false &&
        s.orders.any(
          (o) =>
              o.bom.item == item.id &&
              (o.status == 'draft' || o.status == 'in_progress'),
        )) {
      req.conflict('Open orders', code: 'PRODUCTION_OPEN_ORDERS');
    }
    if (b.containsKey('is_producible')) {
      item.producible = b['is_producible']! as bool;
    }
    if (b.containsKey('shelf_life_days')) {
      item.shelf = (b['shelf_life_days'] as num?)?.toInt();
    }
    return MockResponse.ok(s.productJson(item));
  });

  server.on('GET', '/production/orgs/{org_id}/boms', (req) {
    gate(req, 'production.boms.read');
    final item = req.q('output_item_id');
    final all = req.qBool('include_inactive') ?? false;
    return MockResponse.ok([
      for (final b in s.boms)
        if ((item == null || b.item == item) && (all || b.active)) s.bomJson(b),
    ]);
  });

  server.on('GET', '/production/boms/{id}', (req) {
    gate(req, 'production.boms.read');
    final b = s.boms.where((x) => x.id == req.param('id')).firstOrNull;
    if (b == null) req.notFound('Recipe not found');
    return MockResponse.ok(s.bomJson(b));
  });

  _Bom make(MockRequest req, String item, Map<String, Object?> b, int version) {
    final lines = (b['lines'] as List? ?? const [])
        .cast<Map<String, Object?>>();
    if (lines.isEmpty) {
      req.badRequest('A recipe needs ingredients', code: 'BOM_EMPTY');
    }
    if (lines.any((l) => l['org_ingredient_id'] == item)) {
      req.badRequest('A product cannot use itself', code: 'BOM_SELF');
    }
    return _Bom(
      s.newId(),
      item,
      version,
      (b['output_qty']! as num).toDouble(),
      (b['extra_cost_per_batch'] as num?)?.toInt() ?? 0,
      [
        for (final l in lines)
          (
            l['org_ingredient_id']! as String,
            (l['quantity']! as num).toDouble(),
          ),
      ],
    );
  }

  server.on('POST', '/production/orgs/{org_id}/boms', (req) {
    gate(req, 'production.boms.edit');
    final b = req.json;
    final item = s.items[b['output_item_id']];
    if (item == null) req.notFound('Item not found');
    if (s.boms.any((x) => x.item == item.id)) {
      req.conflict('This product already has a recipe', code: 'BOM_EXISTS');
    }
    final bom = make(req, item.id, b, 1);
    s.boms.add(bom);
    item.producible = true;
    if (b.containsKey('shelf_life_days')) {
      item.shelf = (b['shelf_life_days'] as num?)?.toInt();
    }
    return MockResponse.created(s.bomJson(bom));
  });

  server.on('POST', '/production/boms/{id}/versions', (req) {
    gate(req, 'production.boms.edit');
    final from = s.boms.where((x) => x.id == req.param('id')).firstOrNull;
    if (from == null) req.notFound('Recipe not found');
    final all = s.boms.where((x) => x.item == from.item);
    final version =
        all.map((x) => x.version).reduce((a, b) => a > b ? a : b) + 1;
    final bom = make(req, from.item, req.json, version);
    for (final x in all) {
      x.active = false;
    }
    s.boms.add(bom);
    return MockResponse.created(s.bomJson(bom));
  });

  server.on('PATCH', '/production/boms/{id}', (req) {
    gate(req, 'production.boms.edit');
    final b = s.boms.where((x) => x.id == req.param('id')).firstOrNull;
    if (b == null) req.notFound('Recipe not found');
    if (req.json['is_active'] == true) {
      for (final x in s.boms.where((x) => x.item == b.item)) {
        x.active = x.id == b.id;
      }
    }
    return MockResponse.ok(s.bomJson(b));
  });

  server.on('GET', '/production/branches/{branch_id}/orders', (req) {
    gate(req, 'production.orders.read');
    final status = req.q('status');
    final limit = req.qInt('limit') ?? 100;
    return MockResponse.ok([
      for (final o
          in s.orders
              .where((o) => status == null || o.status == status)
              .skip(req.qInt('offset') ?? 0)
              .take(limit))
        s.orderJson(o, inputs: false),
    ]);
  });

  server.on('POST', '/production/branches/{branch_id}/orders', (req) {
    gate(req, 'production.orders.create');
    if (!s.factories.contains(req.param('branch_id'))) {
      req.conflict('Not a factory', code: 'PRODUCTION_NOT_A_FACTORY');
    }
    final b = req.json;
    final o = s.create(
      req,
      b['output_item_id']! as String,
      (b['planned_qty']! as num).toDouble(),
      b['due_date'] as String?,
      b['note'] as String?,
    );
    return MockResponse.created(s.orderJson(o));
  });

  server.on('GET', orders, (req) {
    gate(req, 'production.orders.read');
    return MockResponse.ok(s.orderJson(s.order(req)));
  });

  server.on('PATCH', orders, (req) {
    gate(req, 'production.orders.edit');
    final o = s.order(req);
    final b = req.json;
    if (o.status != 'draft' && o.status != 'in_progress') {
      req.conflict('Wrong status', code: 'PRODUCTION_WRONG_STATUS');
    }
    if (b.containsKey('planned_qty') && o.status == 'draft') {
      o.planned = (b['planned_qty']! as num).toDouble();
      s._fill(o, o.planned);
    }
    if (b.containsKey('due_date')) o.due = b['due_date'] as String?;
    if (b.containsKey('note')) o.note = b['note'] as String?;
    if (b['inputs'] != null && o.status == 'in_progress') {
      s.applyInputs(o, b['inputs']! as List);
    }
    return MockResponse.ok(s.orderJson(o));
  });

  server.on('POST', '$orders/start', (req) {
    gate(req, 'production.orders.edit');
    final o = s.order(req);
    if (o.status != 'draft') {
      req.conflict('Wrong status', code: 'PRODUCTION_WRONG_STATUS');
    }
    o
      ..status = 'in_progress'
      ..startedAt = db.nowIso;
    return MockResponse.ok(s.orderJson(o));
  });

  server.on('POST', '$orders/preview', (req) {
    gate(req, 'production.orders.read');
    final o = s.order(req);
    if (o.status != 'in_progress') {
      req.conflict('Wrong status', code: 'PRODUCTION_WRONG_STATUS');
    }
    return MockResponse.ok(s.preview(o, req.json));
  });

  server.on('POST', '$orders/complete', (req) {
    gate(req, 'production.orders.complete');
    final o = s.order(req);
    if (o.status != 'in_progress') {
      req.conflict('Wrong status', code: 'PRODUCTION_WRONG_STATUS');
    }
    final b = req.json;
    final good = (b['good_qty']! as num).toDouble();
    final scrap = (b['scrap_qty'] as num?)?.toDouble() ?? 0;
    if (good <= 0) {
      req.badRequest('No good output', code: 'PRODUCTION_ZERO_OUTPUT');
    }
    final pv = s.preview(o, b);
    if (b['inputs'] != null) s.applyInputs(o, b['inputs']! as List);
    final cost = s._costOf(o);
    for (final e in o.inputs.entries.toList()) {
      final it = s.items[e.key]!;
      it.onHand = fromMilli(milli(it.onHand) - milli(e.value.$2));
      o.inputs[e.key] = (e.value.$1, e.value.$2, e.value.$3, it.cost);
    }
    final extra = scaleExtra(o.bom.extra, o.planned, o.bom.out);
    o
      ..status = 'done'
      ..good = good
      ..scrap = scrap
      ..completedAt = db.nowIso
      ..consumed = cost.$2 ? null : cost.$1
      ..extra = extra
      ..costMissing = cost.$2
      ..total = cost.$2 ? null : cost.$1 + extra
      ..unitCost = cost.$2 ? null : (cost.$1 + extra) / good;
    final out = s.items[o.bom.item]!;
    out.onHand = fromMilli(milli(out.onHand) + milli(good));
    _Order? shortfall;
    if (b['plan_shortfall'] == true && (pv['shortfall_qty']! as num) > 0) {
      shortfall = s.create(
        req,
        o.bom.item,
        (pv['shortfall_qty']! as num).toDouble(),
        s.today,
        null,
      )..shortfallOf = o.id;
    }
    return MockResponse.ok({
      'order': s.orderJson(o),
      'warnings': [
        for (final w in (pv['warnings']! as List).cast<Map<String, Object?>>())
          if (w['code'] == 'INPUT_SHORT' || w['code'] == 'COST_MISSING') w,
      ],
      if (shortfall != null) 'shortfall_order': s.orderJson(shortfall),
    });
  });

  server.on('POST', '$orders/cancel', (req) {
    gate(req, 'production.orders.edit');
    final o = s.order(req);
    if (o.status != 'draft' && o.status != 'in_progress') {
      req.conflict('Wrong status', code: 'PRODUCTION_WRONG_STATUS');
    }
    o
      ..status = 'cancelled'
      ..cancelledAt = db.nowIso;
    return MockResponse.ok(s.orderJson(o));
  });

  server.on('POST', '$orders/void', (req) {
    gate(req, 'production.orders.void');
    final o = s.order(req);
    if (o.status != 'done') {
      req.conflict('Wrong status', code: 'PRODUCTION_WRONG_STATUS');
    }
    final note = (req.json['note'] as String?)?.trim() ?? '';
    if (note.isEmpty) {
      req.badRequest('A note is required', code: 'PRODUCTION_NOTE_REQUIRED');
    }
    final until = DateTime.parse(o.completedAt!).add(const Duration(hours: 24));
    if (!until.isAfter(db.clock.now)) {
      req.conflict('Too late', code: 'PRODUCTION_VOID_WINDOW');
    }
    final out = s.items[o.bom.item]!;
    if (milli(out.onHand) < milli(o.good!)) {
      req.conflict('Gone', code: 'PRODUCTION_OUTPUT_GONE');
    }
    out.onHand = fromMilli(milli(out.onHand) - milli(o.good!));
    for (final e in o.inputs.entries) {
      final it = s.items[e.key]!;
      it.onHand = fromMilli(milli(it.onHand) + milli(e.value.$2));
    }
    o
      ..status = 'voided'
      ..voidNote = note
      ..voidedAt = db.nowIso;
    return MockResponse.ok(s.orderJson(o));
  });

  server.on('GET', '$orders/labels', (req) {
    gate(req, 'production.orders.read');
    final o = s.order(req);
    if (o.status != 'done') {
      req.conflict('Not done', code: 'PRODUCTION_WRONG_STATUS');
    }
    return MockResponse.bytes(const [
      0x25,
      0x50,
      0x44,
      0x46,
      0x2d,
      0x31,
      0x2e,
      0x34,
    ], contentType: 'application/pdf');
  });

  server.on('GET', '/production/branches/{branch_id}/today', (req) {
    gate(req, 'production.orders.read');
    if (!s.factories.contains(req.param('branch_id'))) {
      req.conflict('Not a factory', code: 'PRODUCTION_NOT_A_FACTORY');
    }
    final open = s.orders.where(
      (o) => o.status == 'draft' || o.status == 'in_progress',
    );
    final due = [
      for (final o in open)
        if (o.due == null || o.due!.compareTo(s.today) <= 0) o,
    ];
    final madeToday = [
      for (final o in s.orders)
        if (o.status == 'done' && o.completedAt!.substring(0, 10) == s.today) o,
    ];
    final goods = [
      for (final i in s.items.values)
        if (i.producible)
          {
            'org_ingredient_id': i.id,
            'name': i.name,
            'unit': i.unit,
            'on_hand': i.onHand,
            'par_min': 5.0,
            'low': i.onHand < 5,
            'unit_cost': null,
            'shelf_life_days': i.shelf,
            if (i.onHand > 0) 'age_state': 'fresh',
          },
    ];
    final shortages = <Map<String, Object?>>[];
    for (final i in s.items.values.where((i) => i.producible && i.onHand < 5)) {
      final bom = s.boms.where((b) => b.item == i.id && b.active).firstOrNull;
      if (bom == null) continue;
      for (final (id, q) in bom.lines) {
        final it = s.items[id]!;
        if (milli(q) > milli(it.onHand)) {
          shortages.add({
            'output_item_id': i.id,
            'output_name': i.name,
            'org_ingredient_id': id,
            'name': it.name,
            'unit': it.unit,
            'need': q,
            'on_hand': it.onHand,
            'short': fromMilli(milli(q) - milli(it.onHand)),
          });
        }
      }
    }
    return MockResponse.ok({
      'branch_id': FactoryIds.factory,
      'date': s.today,
      'due': [for (final o in due) s.orderJson(o, inputs: false)],
      'in_progress': open.where((o) => o.status == 'in_progress').length,
      'made_today': [
        for (final o in madeToday)
          {
            'output_item_id': o.bom.item,
            'name': s.items[o.bom.item]!.name,
            'unit': s.items[o.bom.item]!.unit,
            'good_qty': o.good,
          },
      ],
      'made_today_total': madeToday.fold<double>(0, (a, o) => a + o.good!),
      'finished_goods': goods,
      'shortages': shortages,
      'requests_waiting': 0,
      'dispatch_queue': 0,
      'expiring': <Object>[],
    });
  });

  server.on('GET', '/production/branches/{branch_id}/plan', (req) {
    gate(req, 'production.orders.read');
    return MockResponse.ok([
      for (final i in s.items.values)
        if (i.producible && s.boms.any((b) => b.item == i.id && b.active))
          () {
            final bom = s.activeBom(i.id);
            final planned = s.orders
                .where(
                  (o) =>
                      o.bom.item == i.id &&
                      (o.status == 'draft' || o.status == 'in_progress'),
                )
                .fold<double>(0, (a, o) => a + o.planned);
            final need = 20 - i.onHand - planned;
            final batches = need <= 0 ? 0 : (need / bom.out).ceil();
            return {
              'output_item_id': i.id,
              'name': i.name,
              'unit': i.unit,
              'bom_id': bom.id,
              'bom_version': bom.version,
              'batch_qty': bom.out,
              'on_hand': i.onHand,
              'par_min': 5.0,
              'par_max': 20.0,
              'open_requests': 0.0,
              'planned': planned,
              'need': need <= 0 ? 0.0 : need,
              'batches': batches,
              'suggested': batches * bom.out,
              'shortages': <Object>[],
            };
          }(),
    ]);
  });

  List<_Order> doneOrders() => [
    for (final o in s.orders)
      if (o.status == 'done') o,
  ];

  server.on('GET', '/production/orgs/{org_id}/reports/yield', (req) {
    gate(req, 'production.orders.read');
    final by = <String, List<_Order>>{};
    for (final o in doneOrders()) {
      by.putIfAbsent(o.bom.item, () => []).add(o);
    }
    return MockResponse.ok([
      for (final e in by.entries)
        () {
          final planned = e.value.fold<double>(0, (a, o) => a + o.planned);
          final good = e.value.fold<double>(0, (a, o) => a + o.good!);
          final scrap = e.value.fold<double>(0, (a, o) => a + (o.scrap ?? 0));
          final total = e.value.every((o) => o.total != null)
              ? e.value.fold<int>(0, (a, o) => a + o.total!)
              : null;
          final it = s.items[e.key]!;
          return {
            'output_item_id': e.key,
            'name': it.name,
            'unit': it.unit,
            'orders': e.value.length,
            'planned': planned,
            'good': good,
            'scrap': scrap,
            'yield_ratio': planned == 0 ? 0.0 : good / planned,
            'scrap_rate': good + scrap == 0 ? 0.0 : scrap / (good + scrap),
            'total_cost': total,
            'avg_unit_cost': total == null || good == 0 ? null : total / good,
          };
        }(),
    ]);
  });

  server.on('GET', '/production/orgs/{org_id}/reports/variance', (req) {
    gate(req, 'production.orders.read');
    return MockResponse.ok([
      for (final o in doneOrders())
        for (final e in o.inputs.entries)
          () {
            final it = s.items[e.key]!;
            return {
              'output_item_id': o.bom.item,
              'output_name': s.items[o.bom.item]!.name,
              'org_ingredient_id': e.key,
              'name': it.name,
              'unit': it.unit,
              'orders': 1,
              'expected': e.value.$1,
              'actual': e.value.$2,
              'variance': differenceOf(e.value.$1, e.value.$2),
              'variance_value': 0,
            };
          }(),
    ]);
  });

  server.on('GET', '/production/orgs/{org_id}/reports/cost-trend', (req) {
    gate(req, 'production.orders.read');
    return MockResponse.ok([
      for (final o in doneOrders())
        {
          'order_id': o.id,
          'reference': 'PR-${o.number}',
          'completed_on': o.completedAt!.substring(0, 10),
          'output_item_id': o.bom.item,
          'name': s.items[o.bom.item]!.name,
          'unit': s.items[o.bom.item]!.unit,
          'good_qty': o.good,
          'unit_cost': o.unitCost,
          'cost_missing': o.costMissing,
        },
    ]);
  });

  server.on('GET', '/production/orgs/{org_id}/reports/consumption', (req) {
    gate(req, 'production.orders.read');
    final sums = <String, double>{};
    for (final o in doneOrders()) {
      for (final e in o.inputs.entries) {
        sums[e.key] = (sums[e.key] ?? 0) + e.value.$2;
      }
    }
    return MockResponse.ok([
      for (final e in sums.entries)
        {
          'org_ingredient_id': e.key,
          'name': s.items[e.key]!.name,
          'unit': s.items[e.key]!.unit,
          'qty': e.value,
          'value': s.items[e.key]!.cost == null
              ? null
              : (e.value * s.items[e.key]!.cost!).round(),
        },
    ]);
  });

  server.on('GET', '/production/orgs/{org_id}/reports/output', (req) {
    gate(req, 'production.orders.read');
    return MockResponse.ok([
      for (final o in doneOrders())
        {
          'day': o.completedAt!.substring(0, 10),
          'output_item_id': o.bom.item,
          'name': s.items[o.bom.item]!.name,
          'unit': s.items[o.bom.item]!.unit,
          'good_qty': o.good,
          'value': o.total,
        },
    ]);
  });
}
