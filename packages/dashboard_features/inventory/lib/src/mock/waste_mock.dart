/// Waste log: the mock backend for the INV-WST rows. Routes this unit owns
/// (the only file that registers them):
///
/// - POST /inventory/waste (recordWaste) — what the dialog sends, from here,
///   Today and an ingredient's page
/// - POST /inventory/branches/{branch_id}/waste (createWaste) — older clients
/// - GET /reports/branches/{branch_id}/waste-report (branchWasteReport)
///
/// The log (`GET /inventory/branches/{branch_id}/waste`) and the branch
/// stock are shared reads. A recorded waste is a `waste` movement in
/// `InvTables.movements` and lowers `InvTables.branchStock`.
///
/// As the backend (`MadarRust/src/inventory/handlers.rs` `create_waste`,
/// `src/reports/handlers.rs` `branch_waste_report`):
/// - create: `inventory.waste.record` first, then the branch (404 / 403),
///   the reason, the quantity, the ingredient, then the on-hand check
///   ("Only `<x>` on hand — cannot waste `<y>`."). The cap's `max_value` limit
///   is not modelled (no persona carries one).
/// - record (`src/inventory/waste.rs` `record_waste`): an ingredient or a menu
///   item, the caller's id once (a repeat answers what it recorded), and stock
///   may go below zero.
/// - report: `inventory.read`; a branch or the all-branches sentinel (403
///   "No organization in scope" without an org); waste movements whose
///   `created_at` falls in [from, to], per reason and ingredient.
library;

import 'package:dashboard_api/mock.dart';

import '../area_seed.dart';
import 'inventory_views.dart';

const String _allBranches = '00000000-0000-0000-0000-000000000000';

/// The reasons a person may send (`validate_waste_reason`).
const List<String> _reasons = [
  'expired',
  'spoiled',
  'damaged',
  'overproduction',
  'order_cancelled',
  'theft',
  'other',
];

/// `{:.3}`, as the backend's refusal prints a figure.
String _fixed3(num v) => v.toStringAsFixed(3);

/// What this much of an ingredient cost, exact; refuses what is not an amount
/// (madar-money `waste::value_of`: a negative cost, or a value past i64).
double? _costOf(MockRequest req, MockRow ing, MockRow? rec, double qty) {
  final cost =
      (rec?['cost_per_unit'] as num?)?.toDouble() ??
      (ing['cost_per_unit'] as num?)?.toDouble();
  if (cost != null &&
      (cost < 0 || (qty * cost).roundToDouble() > 9223372036854775807.0)) {
    req.badRequest(
      "This waste does not come to a real amount. Check the quantity and "
      "the ingredient's cost.",
    );
  }
  return cost;
}

/// Takes [qty] off the shelf and writes its `waste` movement.
MockRow _writeOff(
  MockRequest req,
  MockDb db, {
  required MockRow branch,
  required MockRow ing,
  required double qty,
  required double? cost,
  required String reason,
  required Object? note,
  String? wasteId,
}) {
  final now = db.nowIso;
  final branchId = branch['id']! as String;
  final id = ing['id']! as String;
  final rec = InvViews.stockRecord(db, branchId, id);
  final balance = ((rec?['on_hand'] as num?)?.toDouble() ?? 0) - qty;
  rec
    ?..['on_hand'] = balance
    ..['last_movement_at'] = now;
  return db[InvTables.movements].insert({
    'branch_id': branchId,
    'branch_name': branch['name'],
    'branch_stock_id': rec?['id'],
    'org_ingredient_id': id,
    'ingredient_name': ing['name'],
    'unit': ing['unit'],
    'movement_type': 'waste',
    'quantity': -qty,
    'balance_after': balance,
    'below_zero': balance < 0,
    'unit_cost': cost == null ? null : (cost + 0.5).floor(),
    'unit_cost_exact': cost,
    'reason': reason,
    'note': note is String && note.trim().isNotEmpty ? note : null,
    'source_type': 'waste',
    'source_id': wasteId,
    'created_at': now,
    'created_by': req.persona.userId,
    'created_by_name': req.persona.displayName,
    // What the log's SQL answers for a waste typed here (no till event).
    'waste_source': 'dashboard',
    'occurred_at': now,
    'received_at': now,
  }, timestamps: false);
}

void registerWasteMocks(MockServer server, MockDb db) {
  server.on('POST', '/inventory/branches/{branch_id}/waste', (req) {
    req.requireCap('inventory.waste.record');
    final branchId = req.param('branch_id');
    final branch = db['branches'].find(branchId);
    if (branch == null) req.notFound('Branch not found');
    req.requireSameOrg(branch['org_id'] as String?);
    req.requireBranch(branchId);

    final body = req.json;
    final reason = body['reason'];
    if (reason is! String || !_reasons.contains(reason)) {
      req.badRequest('reason must be one of: ${_reasons.join(', ')}');
    }
    final qty = (body['quantity'] as num?)?.toDouble();
    if (qty == null || qty <= 0) {
      req.badRequest('quantity must be greater than 0');
    }
    final ingId = body['org_ingredient_id'];
    final ing = ingId is String ? db[InvTables.ingredients].find(ingId) : null;
    if (ing == null || ing['org_id'] != branch['org_id']) {
      req.badRequest("Ingredient not found in this organization's catalog");
    }
    final id = ingId as String;

    final rec = InvViews.stockRecord(db, branchId, id);
    final cost = _costOf(req, ing, rec, qty);
    final onHand = (rec?['on_hand'] as num?)?.toDouble() ?? 0;
    if (rec == null || onHand < qty) {
      req.badRequest(
        'Only ${_fixed3(onHand)} on hand — cannot waste ${_fixed3(qty)}.',
      );
    }

    final row = _writeOff(
      req,
      db,
      branch: branch,
      ing: ing,
      qty: qty,
      cost: cost,
      reason: reason,
      note: body['note'],
    );
    return MockResponse.created(row);
  });

  // One answer per id, however often it is sent (`waste_events`).
  final recorded = <String, Map<String, Object?>>{};
  server.on('POST', '/inventory/waste', (req) {
    req.requireCap('inventory.waste.record');
    final body = req.json;
    final wasteId = body['id']! as String;
    if (recorded[wasteId] case final was?) {
      return MockResponse.ok({...was, 'created': false});
    }
    final branchId = body['branch_id']! as String;
    final branch = db['branches'].find(branchId);
    if (branch == null) req.notFound('Branch not found');
    req.requireSameOrg(branch['org_id'] as String?);
    req.requireBranch(branchId);
    final reason = body['reason'];
    if (reason is! String || !_reasons.contains(reason)) {
      req.badRequest('reason must be one of: ${_reasons.join(', ')}');
    }
    final qty = (body['quantity'] as num?)?.toDouble() ?? 0;
    if (qty <= 0) req.badRequest('quantity must be greater than 0');
    final menuItem = body['subject_kind'] == 'menu_item';
    final subject = body['subject_id']! as String;
    final lines = <Map<String, Object?>>[];
    final String name;
    final String unit;
    int? value;
    if (menuItem) {
      final item = db['menu_items'].find(subject);
      if (item == null) req.notFound('Menu item not found');
      name = item['name']! as String;
      unit = 'pcs';
    } else {
      final ing = db[InvTables.ingredients].find(subject);
      if (ing == null || ing['org_id'] != branch['org_id']) {
        req.badRequest("Ingredient not found in this organization's catalog");
      }
      final cost = _costOf(
        req,
        ing,
        InvViews.stockRecord(db, branchId, subject),
        qty,
      );
      final m = _writeOff(
        req,
        db,
        branch: branch,
        ing: ing,
        qty: qty,
        cost: cost,
        reason: reason,
        note: body['note'],
        wasteId: wasteId,
      );
      name = ing['name']! as String;
      unit = ing['unit']! as String;
      value = cost == null ? null : (qty * cost).round();
      lines.add({
        'balance_after': m['balance_after'],
        'below_zero': m['below_zero'],
        'ingredient_name': name,
        'movement_id': m['id'],
        'org_ingredient_id': subject,
        'quantity': qty,
        'unit': unit,
        'unit_cost': m['unit_cost'],
      });
    }
    final out = recorded[wasteId] = {
      'id': wasteId,
      'branch_id': branchId,
      'created': true,
      'lines': lines,
      'note': body['note'],
      'occurred_at': db.nowIso,
      'quantity': qty,
      'reason': reason,
      'recorded_by': req.persona.displayName,
      'size_label': body['size_label'],
      'source': 'dashboard',
      'subject_kind': body['subject_kind'],
      'subject_name': name,
      'unit': unit,
      'value_minor': value,
      'value_partial': false,
    };
    return MockResponse.created(out);
  });


  server.on('GET', '/reports/branches/{branch_id}/waste-report', (req) {
    req.requireCap('inventory.read');
    final id = req.param('branch_id');
    if (id == _allBranches && req.orgId == null) {
      req.fail(MockResponse.forbidden('No organization in scope'));
    }
    return MockResponse.ok(
      wasteReport(
        db,
        InvScope.branchIds(req, db, id),
        from: req.qDateTime('from'),
        to: req.qDateTime('to'),
      ),
    );
  });
}

/// `WasteReportRow`s over [branchIds]: waste movements received in [from,
/// to] (inclusive), per reason (null → `other`) and ingredient; the value is
/// unknown (null) when any line has no cost, else the rounded Σ |qty| ×
/// exact cost. Largest quantity first.
List<MockRow> wasteReport(
  MockDb db,
  Iterable<String> branchIds, {
  DateTime? from,
  DateTime? to,
}) {
  final ids = branchIds.toSet();
  final groups = <String, MockRow>{};
  final values = <String, double?>{};
  for (final m in db[InvTables.movements].rows) {
    if (m['movement_type'] != 'waste' || !ids.contains(m['branch_id'])) {
      continue;
    }
    final at = DateTime.parse(m['created_at']! as String);
    if (from != null && at.isBefore(from)) continue;
    if (to != null && at.isAfter(to)) continue;
    final reason = (m['reason'] as String?) ?? 'other';
    final key = '$reason|${m['org_ingredient_id']}';
    final q = -(m['quantity']! as num).toDouble();
    final cost = (m['unit_cost_exact'] ?? m['unit_cost']) as num?;
    final g = groups[key] ??= {
      'reason': reason,
      'org_ingredient_id': m['org_ingredient_id'],
      'ingredient_name': m['ingredient_name'],
      'unit': m['unit'],
      'waste_qty': 0.0,
    };
    g['waste_qty'] = (g['waste_qty']! as double) + q;
    final had = values.containsKey(key) ? values[key] : 0.0;
    values[key] = had == null || cost == null ? null : had + q * cost;
  }
  final rows = [
    for (final e in groups.entries)
      {
        ...e.value,
        'waste_value': values[e.key] == null
            ? null
            : (values[e.key]! + 0.5).floor(),
      },
  ];
  rows.sort(
    (a, b) => (b['waste_qty']! as double).compareTo(a['waste_qty']! as double),
  );
  return rows;
}
