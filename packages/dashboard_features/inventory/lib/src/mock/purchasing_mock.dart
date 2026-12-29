/// Purchasing: the mock backend for the INV-PUR rows. Routes this unit owns
/// (the only file that registers them):
///
/// - POST /purchasing/orgs/{org_id}/suppliers (createSupplier)
/// - PATCH /purchasing/suppliers/{id} (updateSupplier)
/// - DELETE /purchasing/suppliers/{id} (deleteSupplier)
/// - POST /purchasing/branches/{branch_id}/orders (createPurchaseOrder) — also used by Today
/// - POST /purchasing/orders/{id}/submit (submitPurchaseOrder)
/// - POST /purchasing/orders/{id}/cancel (cancelPurchaseOrder)
/// - POST /purchasing/orders/{id}/receive (receivePurchaseOrder) — also used by Today
/// - GET /purchasing/orders/{id}/receipts (listPoReceipts) — also used by Today
/// - GET /purchasing/branches/{branch_id}/reorder-suggestions (reorderSuggestions)
/// - GET /purchasing/orgs/{org_id}/last-prices (listPurchaseLastPrices)
///
/// The suppliers list, the order lists and `GET /purchasing/orders/{id}`
/// are shared reads.
///
/// Each handler follows `MadarRust/src/purchasing/handlers.rs`: the
/// capability first (inventory §11), then the 404, then the org / branch
/// check, then the backend's own refusals in its words. Writes persist: a
/// created order is listed next, a receipt moves the branch's stock (a
/// `purchase_in` movement, the weighted-average cost, a goods receipt), so
/// Today, Ingredients and the reports read the same story.
library;

import 'package:dashboard_api/mock.dart';
import 'package:rust_bridge_dashboard/rules.dart' as rules;

import '../area_seed.dart';
import 'inventory_views.dart';

/// Rust's `f64` Display (`5`, `2.5`), for the backend's sentences.
String _rustNumber(num v) {
  final d = v.toDouble();
  if (d.isFinite && d == d.truncateToDouble() && d.abs() < 1e16) {
    return d.toInt().toString();
  }
  return d.toString();
}

/// A whole number of piastres from a decimal (`round_piastres`: half away
/// from zero).
int _roundPiastres(num v) => v < 0 ? -((-v) + 0.5).floor() : (v + 0.5).floor();

/// Six decimals, as the backend's `round_dp(6)` keeps costs.
double _dp6(num v) => (v * 1e6).roundToDouble() / 1e6;

const Map<String, num> _unitScale = {
  'g': 1,
  'kg': 1000,
  'ml': 1,
  'l': 1000,
  'pcs': 1,
};

String _family(String unit) => switch (unit) {
  'g' || 'kg' => 'weight',
  'ml' || 'l' => 'volume',
  _ => 'count',
};

void registerPurchasingMocks(MockServer server, MockDb db) {
  final suppliers = db[InvTables.suppliers];
  final orders = db[InvTables.purchaseOrders];
  final lines = db[InvTables.poLines];
  final receipts = db[InvTables.receipts];

  bool payablesOn(MockRow po) =>
      ((db['orgs'].find(po['org_id']! as String)?['modules'] as List?) ??
              const [])
          .contains('payables');

  int totalOf(MockRow po) => lines
      .where((l) => l['purchase_order_id'] == po['id'])
      .fold<int>(0, (s, l) => s + (l['line_cost']! as num).toInt());

  /// `require_org` for an org in the path.
  String org(MockRequest req) {
    final id = req.param('org_id');
    req.requireSameOrg(id);
    return id;
  }

  /// `require_branch_access`: the branch exists, is in the persona's org and
  /// the persona works there.
  MockRow branch(MockRequest req, String branchId) {
    final b = db['branches'].find(branchId);
    if (b == null) req.notFound('Branch not found');
    req.requireSameOrg(b['org_id'] as String?);
    req.requireBranch(branchId);
    return b;
  }

  /// `fetch_order_or_404` + the branch check.
  MockRow order(MockRequest req) {
    final po = orders.get(req.param('id'), what: 'Purchase order not found');
    req.requireSameOrg(po['org_id'] as String?);
    req.requireBranch(po['branch_id']! as String);
    return po;
  }

  MockRow supplier(MockRequest req) {
    final s = suppliers.get(req.param('id'), what: 'Supplier not found');
    req.requireSameOrg(s['org_id'] as String?);
    return s;
  }

  // ── Suppliers ───────────────────────────────────────────────────────────

  server.on('POST', '/purchasing/orgs/{org_id}/suppliers', (req) {
    req.requireCap('purchasing.suppliers.create');
    final orgId = org(req);
    final body = req.json;
    final name = (body['name'] as String?)?.trim() ?? '';
    if (name.isEmpty) req.badRequest('name cannot be empty');
    final row = suppliers.insert({
      'org_id': orgId,
      'name': name,
      'contact_name': body['contact_name'],
      'phone': body['phone'],
      'email': body['email'],
      'is_active': true,
    });
    return MockResponse.created(row);
  });

  server.on('PATCH', '/purchasing/suppliers/{id}', (req) {
    req.requireCap('purchasing.suppliers.edit');
    final s = supplier(req);
    final body = req.json;
    // Name and active: `COALESCE`, a field left out (or null) keeps its
    // value. Contact fields (B1): left out keeps; null or blank clears; a
    // value is stored trimmed.
    final patch = <String, Object?>{
      for (final k in ['name', 'is_active'])
        if (body[k] != null) k: body[k],
      for (final k in ['contact_name', 'phone', 'email'])
        if (body.containsKey(k))
          k: switch ((body[k] as String?)?.trim()) {
            null || '' => null,
            final v => v,
          },
    };
    return MockResponse.ok(suppliers.update(s['id']! as String, patch));
  });

  server.on('DELETE', '/purchasing/suppliers/{id}', (req) {
    req.requireCap('purchasing.suppliers.delete');
    final s = supplier(req);
    // Soft-deleted on the server: gone from the list, while its orders and
    // receipts still read its last name (the server's name subquery does not
    // skip deleted rows).
    for (final r in [
      ...orders.where((o) => o['supplier_id'] == s['id']),
      ...receipts.where((o) => o['supplier_id'] == s['id']),
    ]) {
      r['supplier_name'] = s['name'];
    }
    // Its ingredients are left without one.
    for (final i in db[InvTables.ingredients].where(
      (i) => i['supplier_id'] == s['id'],
    )) {
      i['supplier_id'] = null;
    }
    suppliers.delete(s['id']! as String);
    return MockResponse.empty();
  });

  // ── Purchase orders ─────────────────────────────────────────────────────

  server.on('POST', '/purchasing/branches/{branch_id}/orders', (req) {
    req.requireCap('purchasing.orders.create');
    final b = branch(req, req.param('branch_id'));
    final body = req.json;
    final input = (body['lines'] as List?) ?? const [];
    if (input.isEmpty) {
      req.badRequest('a purchase order needs at least one line');
    }
    final orgId = b['org_id']! as String;
    final supplierId = body['supplier_id'] as String?;
    MockRow? sup;
    if (supplierId != null) {
      sup = suppliers.find(supplierId);
      if (sup == null || sup['org_id'] != orgId) {
        req.badRequest('Supplier does not belong to this organization');
      }
    }

    // Every line is checked before anything is written (the backend's
    // transaction rolls back on the first refusal).
    final newLines = <MockRow>[];
    for (final raw in input) {
      final l = raw is Map
          ? raw.cast<String, Object?>()
          : const <String, Object?>{};
      final qty = (l['quantity_ordered'] as num?)?.toDouble() ?? 0;
      if (qty <= 0) req.badRequest('quantity_ordered must be greater than 0');
      // The server's `line_costs` (madar-inventory, through the core).
      final costs = rules.lineCosts(
        quantityOrdered: qty,
        lineCost: (l['line_cost'] as num?)?.toInt(),
        unitCost: (l['unit_cost'] as num?)?.toInt(),
      );
      final refused = costs.refused;
      if (refused != null) req.badRequest(refused);
      final ing = db[InvTables.ingredients].find(
        (l['org_ingredient_id'] as String?) ?? '',
      );
      if (ing == null || ing['org_id'] != orgId) {
        req.badRequest('Ingredient not found in this organization');
      }
      final base = ing['unit']! as String;
      final pu = (l['purchase_unit'] as String?) ?? '';
      final packUnit = ing['pack_unit'] as String?;
      final double factor;
      if (packUnit != null &&
          packUnit.isNotEmpty &&
          pu.toLowerCase() == packUnit.toLowerCase()) {
        final size = (ing['pack_size'] as num?)?.toDouble();
        if (size == null || size <= 0) {
          req.badRequest(
            "This ingredient's pack size is not configured (set pack_size on the catalog item).",
          );
        }
        factor = size;
      } else {
        if (!_unitScale.containsKey(pu)) {
          final pack = packUnit != null && packUnit.isNotEmpty
              ? ' or the configured pack "$packUnit"'
              : '';
          req.badRequest(
            'Purchase unit must be one of g, kg, ml, l, pcs$pack.',
          );
        }
        if (_family(pu) != _family(base)) {
          req.badRequest(
            "Purchase unit must match the ingredient's measure (g/kg for weight, ml/l for volume, pcs for count).",
          );
        }
        factor = (_unitScale[pu]! / _unitScale[base]!).toDouble();
      }
      newLines.add({
        'org_ingredient_id': ing['id'],
        'ingredient_name': ing['name'],
        'unit': base,
        'purchase_unit': pu,
        'units_per_purchase_unit': factor,
        'quantity_ordered': qty,
        'quantity_received': 0.0,
        'unit_cost': costs.unitCost,
        'unit_cost_exact': costs.unitCostExact,
        'line_cost': costs.lineCost,
      });
    }

    final po = orders.insert({
      'org_id': orgId,
      'branch_id': b['id'],
      'branch_name': b['name'],
      'supplier_id': supplierId,
      'supplier_name': sup?['name'],
      'status': 'draft',
      'reference': body['reference'],
      'note': body['note'],
      'expected_at': body['expected_at'],
      'received_at': null,
      'received_by': null,
      'created_by': req.persona.userId,
    });
    for (final l in newLines) {
      lines.insert({...l, 'purchase_order_id': po['id']}, timestamps: false);
    }
    return MockResponse.created(InvViews.purchaseOrderFull(db, po));
  });

  server.on('POST', '/purchasing/orders/{id}/submit', (req) {
    req.requireCap('purchasing.orders.edit');
    final po = order(req);
    if (po['status'] != 'draft') {
      req.conflict('Only a draft purchase order can be placed (submitted).');
    }
    // Payables on and the total over the org's line: a person who cannot
    // approve sends it up instead.
    final line =
        (db['orgs'].find(po['org_id']! as String)?['po_approve_over'] as num?)
            ?.toInt();
    final up =
        payablesOn(po) &&
        line != null &&
        totalOf(po) > line &&
        !req.persona.can('purchasing.orders.approve');
    orders.update(po['id']! as String, {
      'status': up ? 'to_approve' : 'ordered',
      'submitted_at': db.nowIso,
      'submitted_by': req.persona.userId,
    });
    return MockResponse.ok(InvViews.purchaseOrder(db, po));
  });

  server.on('POST', '/purchasing/orders/{id}/cancel', (req) {
    req.requireCap('purchasing.orders.edit');
    final po = order(req);
    final status = po['status'];
    if (status == 'received' || status == 'partially_received') {
      req.conflict(
        'Cannot cancel a purchase order that has already received stock. '
        'Reverse the received goods (return to supplier / stock adjustment) first.',
      );
    }
    orders.update(po['id']! as String, {
      'status': 'cancelled',
      if (req.json['note'] != null) 'cancel_note': req.json['note'],
    });
    return MockResponse.ok(InvViews.purchaseOrder(db, po));
  });

  server.on('POST', '/purchasing/orders/{id}/receive', (req) {
    req.requireCap('purchasing.orders.edit');
    final po = order(req);
    if (po['status'] == 'received' || po['status'] == 'cancelled') {
      req.conflict('Purchase order is already received or cancelled');
    }
    final input = (req.json['lines'] as List?) ?? const [];
    if (input.isEmpty) req.badRequest('no lines to receive');
    final seen = <String>{};
    for (final raw in input) {
      final id = raw is Map ? raw['line_id'] as String? : null;
      if (id != null && !seen.add(id)) {
        req.badRequest('Duplicate line_id in receive request');
      }
    }

    // Check every line first (the transaction would roll back).
    final work = <(MockRow line, double qty, double cost)>[];
    for (final raw in input) {
      final r = raw is Map
          ? raw.cast<String, Object?>()
          : const <String, Object?>{};
      final qty = (r['quantity_received'] as num?)?.toDouble() ?? 0;
      if (qty <= 0) continue;
      final line = lines.firstWhere(
        (l) => l['id'] == r['line_id'] && l['purchase_order_id'] == po['id'],
      );
      if (line == null) {
        req.badRequest('Line does not belong to this purchase order');
      }
      final ordered = (line['quantity_ordered']! as num).toDouble();
      final already = (line['quantity_received']! as num).toDouble();
      final acceptOver =
          r['accept_over'] == true &&
          ((req.json['over_note'] as String?)?.trim().isNotEmpty ?? false);
      if (!acceptOver && already + qty > ordered + 1e-6) {
        final left = ordered - already;
        req.badRequest(
          'Cannot receive ${_rustNumber(qty)} — only '
          '${_rustNumber(left < 0 ? 0 : left)} of ${_rustNumber(ordered)} '
          'ordered remain on this line.',
        );
      }
      final lineCost = (r['line_cost'] as num?)?.toInt();
      final unitCost = (r['unit_cost'] as num?)?.toInt();
      final double cost;
      if (lineCost != null) {
        if (lineCost < 0) req.badRequest('line_cost cannot be negative');
        cost = lineCost.toDouble();
      } else if (unitCost != null) {
        if (unitCost < 0) req.badRequest('unit_cost cannot be negative');
        cost = unitCost * qty;
      } else {
        cost = ordered > 0 ? (line['line_cost']! as num) * qty / ordered : 0.0;
      }
      work.add((line, qty, cost));
    }

    final now = db.nowIso;
    final branchId = po['branch_id']! as String;
    final receiptLines = <MockRow>[];
    for (final (line, qty, cost) in work) {
      final factor = (line['units_per_purchase_unit']! as num).toDouble();
      final stockQty = qty * factor;
      final costPerStock = stockQty > 0 ? _dp6(cost / stockQty) : 0.0;
      final ingId = line['org_ingredient_id']! as String;
      final ing = db[InvTables.ingredients].find(ingId);

      // Weighted-average cost from this branch's prior on hand and cost
      // (the catalog's cost when the branch has none yet).
      var bs = InvViews.stockRecord(db, branchId, ingId);
      final prior = (bs?['on_hand'] as num?)?.toDouble() ?? 0;
      final priorCost =
          (bs?['cost_per_unit'] as num?)?.toDouble() ??
          (ing?['cost_per_unit'] as num?)?.toDouble();
      final newCost = prior <= 0 || priorCost == null
          ? costPerStock
          : _dp6(
              (prior * priorCost + stockQty * costPerStock) /
                  (prior + stockQty),
            );
      final onHand = prior + stockQty;
      if (bs == null) {
        bs = db[InvTables.branchStock].insert({
          'branch_id': branchId,
          'org_ingredient_id': ingId,
          'on_hand': onHand,
          'par_min': null,
          'par_max': null,
          'cost_per_unit': newCost,
          'last_counted_at': null,
          'last_movement_at': now,
        }, timestamps: false);
      } else {
        bs
          ..['on_hand'] = onHand
          ..['cost_per_unit'] = newCost
          ..['last_movement_at'] = now;
      }
      db[InvTables.movements].insert({
        'branch_id': branchId,
        'branch_name': InvScope.branchName(db, branchId),
        'branch_stock_id': bs['id'],
        'org_ingredient_id': ingId,
        'ingredient_name': line['ingredient_name'],
        'unit': line['unit'],
        'movement_type': 'purchase_in',
        'quantity': stockQty,
        'balance_after': onHand,
        'below_zero': onHand < 0,
        'unit_cost': _roundPiastres(costPerStock),
        'reason': null,
        'note': 'Purchase received',
        'source_type': 'purchase',
        'source_id': po['id'],
        'created_at': now,
        'created_by': req.persona.userId,
        'created_by_name': req.persona.displayName,
      }, timestamps: false);
      line['quantity_received'] =
          (line['quantity_received']! as num).toDouble() + qty;
      receiptLines.add({
        'id': db.newId('goods_receipt_lines'),
        'purchase_order_line_id': line['id'],
        'org_ingredient_id': ingId,
        'ingredient_name': line['ingredient_name'],
        'quantity': stockQty,
        'line_cost': _roundPiastres(cost),
        'unit_cost': _roundPiastres(costPerStock),
        'unit_cost_exact': costPerStock,
      });
    }

    final poLines = lines.where((l) => l['purchase_order_id'] == po['id']);
    final full = poLines.every(
      (l) =>
          (l['quantity_received']! as num) >= (l['quantity_ordered']! as num),
    );
    final any = poLines.any((l) => (l['quantity_received']! as num) > 0);
    orders.update(po['id']! as String, {
      'status': full
          ? 'received'
          : any
          ? 'partially_received'
          : po['status'],
      'received_at': now,
      'received_by': req.persona.userId,
    });
    if (receiptLines.isNotEmpty) {
      receipts.insert({
        'branch_id': branchId,
        'purchase_order_id': po['id'],
        'supplier_id': po['supplier_id'],
        'supplier_name': po['supplier_name'],
        'reference': po['reference'],
        'note': null,
        'delivery_note_ref': req.json['delivery_note_ref'],
        'is_return': false,
        'received_at': now,
        'received_by': req.persona.userId,
        'received_by_name': req.persona.displayName,
        'lines': receiptLines,
      }, timestamps: false);
    }
    return MockResponse.ok(InvViews.purchaseOrderFull(db, po));
  });

  server.on('GET', '/purchasing/orders/{id}/receipts', (req) {
    req.requireCap('purchasing.orders.read');
    final po = order(req);
    final rows = receipts.query(
      filters: {'purchase_order_id': po['id']},
      sort: '-received_at',
    );
    return MockResponse.ok([
      for (final r in rows)
        {
          ...r,
          'supplier_name':
              suppliers.find((r['supplier_id'] as String?) ?? '')?['name'] ??
              r['supplier_name'],
          'lines': [
            for (final l in queryRows(
              ((r['lines'] as List?) ?? const []).cast<MockRow>(),
              sort: 'ingredient_name',
            ))
              {'returned_qty': 0.0, ...l},
          ],
        },
    ]);
  });

  server.on('GET', '/purchasing/branches/{branch_id}/reorder-suggestions', (
    req,
  ) {
    req.requireCap('purchasing.orders.read');
    // The nil UUID = every place the caller may read (Release D).
    final asked = req.param('branch_id');
    final places = asked == '00000000-0000-0000-0000-000000000000'
        ? InvScope.branches(req, db, req.orgId!)
        : [branch(req, asked)];
    final includeCovered = req.query['include_covered'] == 'true';
    final groups = <MockRow>[];
    for (final b in places) {
      final rows = <MockRow>[];
      for (final ing in db[InvTables.ingredients].query(
        filters: {'org_id': b['org_id']},
      )) {
        final bs = InvViews.stockRecord(
          db,
          b['id']! as String,
          ing['id']! as String,
        );
        // An archived ingredient is never suggested.
        if (bs == null || ing['archived_at'] != null) continue;
        final parMin = (bs['par_min'] as num?)?.toDouble() ?? 0;
        final onHand = (bs['on_hand'] as num?)?.toDouble() ?? 0;
        if (parMin <= 0 || onHand > parMin) continue;
        final parMax = (bs['par_max'] as num?)?.toDouble();
        final target = parMax ?? parMin;
        final suggested = target - onHand > 0 ? target - onHand : 0.0;
        // The seed has no open orders or transfers feeding a place, so
        // nothing is on order: a row is covered only when it needs nothing.
        final covered = suggested == 0;
        if (covered && !includeCovered) continue;
        final packSize = (ing['pack_size'] as num?)?.toDouble();
        final packUnit = ing['pack_unit'] as String?;
        final hasPack = packSize != null && packSize > 0 && packUnit != null;
        final supId = ing['supplier_id'] as String?;
        rows.add({
          'supplier_id': supId,
          'supplier_name': supId == null
              ? null
              : suppliers.find(supId)?['name'],
          'org_ingredient_id': ing['id'],
          'ingredient_name': ing['name'],
          'unit': ing['unit'],
          'on_hand': onHand,
          'par_min': parMin,
          'par_max': parMax,
          'suggested_qty': suggested,
          'on_order': 0.0,
          'on_order_draft': 0.0,
          'in_transit': 0.0,
          'covered': covered,
          'pack_unit': hasPack ? packUnit : null,
          'pack_size': hasPack ? packSize : null,
          'suggested_packs': hasPack ? suggested / packSize : null,
          'open_orders': <Object?>[],
        });
      }
      // `ORDER BY oi.supplier_id NULLS LAST, oi.name`, then consecutive
      // rows of one supplier form a group, per place.
      rows.sort((a, c) {
        final k = compareJson(a['supplier_id'], c['supplier_id']);
        return k != 0
            ? k
            : compareJson(a['ingredient_name'], c['ingredient_name']);
      });
      for (final r in rows) {
        final last = groups.isEmpty ? null : groups.last;
        final line = {
          for (final e in r.entries)
            if (e.key != 'supplier_id' && e.key != 'supplier_name')
              e.key: e.value,
          'branch_id': b['id'],
          'branch_name': b['name'],
        };
        if (last != null &&
            last['branch_id'] == b['id'] &&
            last['supplier_id'] == r['supplier_id']) {
          (last['lines']! as List).add(line);
        } else {
          groups.add({
            'branch_id': b['id'],
            'branch_name': b['name'],
            'branch_kind': b['kind'] ?? 'branch',
            'supplier_id': r['supplier_id'],
            'supplier_name': r['supplier_name'],
            'lines': [line],
          });
        }
      }
    }
    return MockResponse.ok(groups);
  });
  // ── Release D2 (payables on): approval, send, close short, quotes ───────

  MockRow stamp(MockRow po, Map<String, Object?> patch) {
    orders.update(po['id']! as String, patch);
    return po;
  }

  server.on('PATCH', '/purchasing/orders/{id}', (req) {
    req.requireCap('purchasing.orders.edit');
    final po = order(req);
    if (po['status'] != 'draft' && po['status'] != 'to_approve') {
      req.conflict(
        'Only a draft or an order waiting for approval can be edited.',
      );
    }
    final body = req.json;
    final patch = <String, Object?>{
      for (final k in [
        'supplier_id',
        'reference',
        'supplier_ref',
        'note',
        'expected_at',
      ])
        if (body.containsKey(k)) k: body[k],
      // Saving sends a waiting order back to draft.
      'status': 'draft',
      'submitted_at': null,
      'submitted_by': null,
    };
    orders.update(po['id']! as String, patch);
    final input = body['lines'];
    if (input is List) {
      for (final l
          in lines.where((l) => l['purchase_order_id'] == po['id']).toList()) {
        lines.delete(l['id']! as String);
      }
      for (final raw in input) {
        final l = (raw as Map).cast<String, Object?>();
        final ing = db[InvTables.ingredients].find(
          l['org_ingredient_id']! as String,
        );
        final qty = (l['quantity_ordered']! as num).toDouble();
        final cost = (l['line_cost'] as num?)?.toInt() ?? 0;
        lines.insert({
          'purchase_order_id': po['id'],
          'org_ingredient_id': l['org_ingredient_id'],
          'ingredient_name': ing?['name'],
          'unit': ing?['unit'],
          'purchase_unit': l['purchase_unit'],
          'units_per_purchase_unit': 1.0,
          'quantity_ordered': qty,
          'quantity_received': 0.0,
          'unit_cost': qty > 0 ? (cost / qty).round() : 0,
          'unit_cost_exact': qty > 0 ? cost / qty : 0.0,
          'line_cost': cost,
          'price_source': l['price_source'] ?? 'typed',
          'price_line_id': l['price_line_id'],
        }, timestamps: false);
      }
    }
    return MockResponse.ok(InvViews.purchaseOrderFull(db, po));
  });

  server.on('POST', '/purchasing/orders/{id}/approve', (req) {
    req.requireCap('purchasing.orders.approve');
    final po = order(req);
    if (po['status'] != 'to_approve') {
      req.conflict('This order is not waiting for approval.');
    }
    stamp(po, {
      'status': 'ordered',
      'approved_at': db.nowIso,
      'approved_by': req.persona.userId,
    });
    return MockResponse.ok(InvViews.purchaseOrderFull(db, po));
  });

  server.on('POST', '/purchasing/orders/{id}/reject', (req) {
    req.requireCap('purchasing.orders.approve');
    final po = order(req);
    final note = (req.json['note'] as String?)?.trim() ?? '';
    if (note.isEmpty) req.badRequest('A note is required');
    if (po['status'] != 'to_approve') {
      req.conflict('This order is not waiting for approval.');
    }
    stamp(po, {
      'status': 'draft',
      'rejected_at': db.nowIso,
      'rejected_by': req.persona.userId,
      'reject_note': note,
    });
    return MockResponse.ok(InvViews.purchaseOrderFull(db, po));
  });

  server.on('POST', '/purchasing/orders/{id}/send', (req) {
    req.requireCap('purchasing.orders.edit');
    final po = order(req);
    if (po['status'] == 'received' || po['status'] == 'cancelled') {
      req.conflict('A received or cancelled order cannot be sent.');
    }
    stamp(po, {'sent_at': db.nowIso, 'sent_by': req.persona.userId});
    return MockResponse.ok(InvViews.purchaseOrderFull(db, po));
  });

  server.on('POST', '/purchasing/orders/{id}/close-short', (req) {
    req.requireCap('purchasing.orders.edit');
    final po = order(req);
    final reason = (req.json['reason'] as String?)?.trim() ?? '';
    if (reason.isEmpty) req.badRequest('A reason is required');
    if (po['status'] != 'partially_received') {
      req.conflict('Only a partly received order can be closed short.');
    }
    stamp(po, {
      'status': 'received',
      'closed_short': true,
      'closed_short_reason': reason,
      'closed_short_at': db.nowIso,
      'closed_short_by': req.persona.userId,
    });
    return MockResponse.ok(InvViews.purchaseOrderFull(db, po));
  });

  server.on('GET', '/purchasing/orders/{id}/alternatives', (req) {
    req.requireCap('purchasing.orders.read');
    final po = order(req);
    final g = po['alternative_group_id'];
    return MockResponse.ok([
      for (final o in orders.where(
        (o) => g != null ? o['alternative_group_id'] == g : o['id'] == po['id'],
      ))
        InvViews.purchaseOrder(db, o),
    ]);
  });

  /// A price list is not seeded: the quote is "none" unless a test stores
  /// `price_quotes` rows (`org_ingredient_id`, `price_exact`, ...).
  server.on('GET', '/purchasing/orgs/{org_id}/price', (req) {
    req.requireCap('purchasing.prices.read');
    org(req);
    final quotes = db.hasTable('price_quotes')
        ? db['price_quotes'].where(
            (q) => q['org_ingredient_id'] == req.query['org_ingredient_id'],
          )
        : const <MockRow>[];
    if (quotes.isEmpty) return MockResponse.ok({'source': 'none'});
    return MockResponse.ok({'source': 'price_list', ...quotes.first});
  });

  // The last price paid per ingredient (`list_last_prices`): per ingredient
  // the asked supplier's lines first, then received (at the delivery's
  // invoiced price) before ordered before cancelled, then the newest; else
  // the same pick over every supplier (`source: any`). The price comes in
  // every unit a line can use: the measure's units and the named pack.
  server.on('GET', '/purchasing/orgs/{org_id}/last-prices', (req) {
    req.requireCap('purchasing.orders.read');
    final orgId = org(req);
    final supplierId = req.query['supplier_id'];
    final only = req.query['ingredient_ids']
        ?.split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet();
    final best = <String, (List<int>, MockRow)>{};
    for (final po in orders.query(filters: {'org_id': orgId})) {
      for (final l in lines.query(filters: {'purchase_order_id': po['id']})) {
        final ingId = l['org_ingredient_id']! as String;
        if (only != null && !only.contains(ingId)) continue;
        final ing = db[InvTables.ingredients].find(ingId);
        if (ing == null) continue;
        // The line's latest delivery (not a return) with a cost.
        MockRow? receipt;
        MockRow? receiptLine;
        for (final r in receipts.query(
          filters: {'purchase_order_id': po['id']},
          sort: '-received_at',
        )) {
          if (r['is_return'] == true) continue;
          for (final rl
              in ((r['lines'] as List?) ?? const []).cast<MockRow>()) {
            if (rl['purchase_order_line_id'] == l['id'] &&
                ((rl['quantity'] as num?) ?? 0) > 0 &&
                rl['unit_cost_exact'] != null) {
              receipt = r;
              receiptLine = rl;
              break;
            }
          }
          if (receipt != null) break;
        }
        final factor = (l['units_per_purchase_unit'] as num).toDouble();
        final unitPrice = receiptLine != null
            ? (receiptLine['unit_cost_exact']! as num).toDouble() * factor
            : (l['unit_cost_exact'] as num).toDouble();
        final fromSupplier =
            supplierId != null && po['supplier_id'] == supplierId;
        final tier = receipt != null
            ? 0
            : po['status'] == 'cancelled'
            ? 2
            : 1;
        final at = (receipt?['received_at'] ?? po['created_at']) as String;
        final rank = <int>[
          fromSupplier ? 0 : 1,
          tier,
          -DateTime.parse(at).millisecondsSinceEpoch,
        ];
        final prev = best[ingId];
        if (prev != null && !_ranksBefore(rank, prev.$1)) continue;
        best[ingId] = (
          rank,
          {
            'org_ingredient_id': ingId,
            'source': fromSupplier ? 'supplier' : 'any',
            'supplier_id': po['supplier_id'],
            'supplier_name': po['supplier_id'] == null
                ? null
                : suppliers.find(po['supplier_id']! as String)?['name'],
            'po_id': po['id'],
            'po_status': po['status'],
            'received': receipt != null,
            'ordered_at': po['created_at'],
            'received_at': receipt?['received_at'],
            'unit': l['purchase_unit'],
            'unit_price': _dp6(unitPrice),
            'prices': _lastPriceUnits(
              ing,
              l['purchase_unit']! as String,
              factor,
              unitPrice,
            ),
          },
        );
      }
    }
    final out = best.values.map((e) => e.$2).toList()
      ..sort(
        (a, b) => compareJson(a['org_ingredient_id'], b['org_ingredient_id']),
      );
    return MockResponse.ok(out);
  });

  // ── D2: price lists, returns, payment terms ─────────────────────────────

  final priceLines = db['supplier_price_lines'];

  /// A price line as the API reads it: the supplier's and the item's names
  /// and the item's stock unit joined on.
  MockRow priceLineView(MockRow l) {
    final ing = db[InvTables.ingredients].find(
      l['org_ingredient_id']! as String,
    );
    return {
      ...l,
      'supplier_name': suppliers.find(l['supplier_id']! as String)?['name'],
      'ingredient_name': ing?['name'],
      'unit': ing?['unit'],
    };
  }

  server.on('GET', '/purchasing/orgs/{org_id}/price-lines', (req) {
    req.requireCap('purchasing.prices.read');
    final orgId = org(req);
    final supplierId = req.query['supplier_id'];
    final ingredientId = req.query['org_ingredient_id'];
    final inactive = req.query['include_inactive'] == 'true';
    return MockResponse.ok([
      for (final l in priceLines.query(filters: {'org_id': orgId}))
        if ((supplierId == null || l['supplier_id'] == supplierId) &&
            (ingredientId == null || l['org_ingredient_id'] == ingredientId) &&
            (inactive || l['is_active'] == true))
          priceLineView(l),
    ]);
  });

  server.on('POST', '/purchasing/orgs/{org_id}/price-lines', (req) {
    req.requireCap('purchasing.prices.edit');
    final orgId = org(req);
    final b = req.json;
    final price = (b['price_exact'] as num?)?.toDouble();
    if (price == null || price < 0) {
      req.badRequest('price must be 0 or more', code: 'PRICE_LINE_INVALID');
    }
    final unit = (b['purchase_unit'] as String?)?.trim() ?? '';
    final ing = db[InvTables.ingredients].find(
      b['org_ingredient_id']! as String,
    );
    final known = ing == null ? null : _basePer(ing, unit);
    final per = (b['units_per_purchase_unit'] as num?)?.toDouble() ?? known;
    if (unit.isEmpty || per == null || per <= 0) {
      req.badRequest('units per purchase unit', code: 'PRICE_LINE_INVALID');
    }
    final row = priceLines.insert({
      'org_id': orgId,
      'supplier_id': b['supplier_id'],
      'org_ingredient_id': b['org_ingredient_id'],
      'purchase_unit': unit,
      'units_per_purchase_unit': per,
      'min_qty': (b['min_qty'] as num?)?.toDouble() ?? 0.0,
      'price_exact': price,
      'valid_from': b['valid_from'],
      'valid_to': b['valid_to'],
      'lead_days': b['lead_days'],
      'priority': b['priority'] ?? 1,
      'supplier_code': b['supplier_code'],
      'is_active': true,
    });
    return MockResponse.created(priceLineView(row));
  });

  MockRow priceLine(MockRequest req) {
    final l = priceLines.get(req.param('id'), what: 'Price line not found');
    req.requireSameOrg(l['org_id'] as String?);
    return l;
  }

  server.on('PATCH', '/purchasing/price-lines/{id}', (req) {
    req.requireCap('purchasing.prices.edit');
    final l = priceLine(req);
    final b = req.json;
    // A field left out keeps; a nullable one sent null clears.
    final patch = <String, Object?>{
      for (final k in [
        'purchase_unit',
        'units_per_purchase_unit',
        'min_qty',
        'price_exact',
        'priority',
        'is_active',
      ])
        if (b[k] != null) k: b[k],
      for (final k in ['valid_from', 'valid_to', 'lead_days', 'supplier_code'])
        if (b.containsKey(k)) k: b[k],
    };
    return MockResponse.ok(
      priceLineView(priceLines.update(l['id']! as String, patch)),
    );
  });

  server.on('DELETE', '/purchasing/price-lines/{id}', (req) {
    req.requireCap('purchasing.prices.edit');
    priceLines.delete(priceLine(req)['id']! as String);
    return MockResponse.empty();
  });

  server.on('GET', '/purchasing/branches/{branch_id}/returns', (req) {
    req.requireCap('purchasing.orders.read');
    final ids = InvScope.branchIds(req, db, req.param('branch_id'));
    final supplierId = req.query['supplier_id'];
    return MockResponse.ok([
      for (final r in receipts.query(sort: '-received_at'))
        if (r['is_return'] == true &&
            ids.contains(r['branch_id']) &&
            (supplierId == null || r['supplier_id'] == supplierId))
          {
            ...r,
            'lines': [
              for (final l
                  in ((r['lines'] as List?) ?? const []).cast<MockRow>())
                {'returned_qty': 0.0, ...l},
            ],
          },
    ]);
  });

  server.on('POST', '/purchasing/branches/{branch_id}/returns', (req) {
    req.requireCap('purchasing.orders.edit');
    final branchId = req.param('branch_id');
    branch(req, branchId);
    final b = req.json;
    final given = ((b['lines'] as List?) ?? const []).cast<MockRow>();
    if (given.isEmpty) req.badRequest('a return needs at least one line');
    final poId = b['purchase_order_id'] as String?;
    final po = poId == null ? null : orders.find(poId);
    // Every line against its receipt line: capped at received - returned.
    final lineRows = <MockRow>[];
    for (final g in given) {
      final qty = (g['quantity'] as num).toDouble();
      final rl = g['receipt_line_id'] as String?;
      MockRow? source;
      if (rl != null) {
        for (final r in receipts.rows) {
          for (final l in ((r['lines'] as List?) ?? const []).cast<MockRow>()) {
            if (l['id'] == rl) source = l;
          }
        }
        if (source == null) req.notFound('Receipt line not found');
        final max =
            (source['quantity']! as num).toDouble() -
            ((source['returned_qty'] as num?) ?? 0).toDouble();
        if (qty > max + 1e-9) {
          throw MockHttpError(
            MockResponse.error(
              400,
              'Only ${_rustNumber(max)} can be returned from that delivery.',
              code: 'RETURN_OVER_RECEIVED',
              vars: {'max': _rustNumber(max)},
            ),
          );
        }
        source['returned_qty'] =
            ((source['returned_qty'] as num?) ?? 0).toDouble() + qty;
      }
      final unitCost = (source?['unit_cost_exact'] as num?)?.toDouble();
      lineRows.add({
        'id': db.newId('goods_receipt_lines'),
        'org_ingredient_id': g['org_ingredient_id'],
        'ingredient_name': source?['ingredient_name'] ?? '',
        'quantity': -qty,
        'unit_cost_exact': unitCost,
        'unit_cost': unitCost == null ? null : _roundPiastres(unitCost),
        'line_cost': unitCost == null ? null : -_roundPiastres(unitCost * qty),
        'returns_line_id': rl,
      });
    }
    final n = receipts.where((r) => r['is_return'] == true).length + 1;
    final row = receipts.insert({
      'branch_id': branchId,
      'purchase_order_id': poId,
      'supplier_id': b['supplier_id'] ?? po?['supplier_id'],
      'supplier_name': po?['supplier_name'],
      'is_return': true,
      'reference': 'RT-$n',
      'note': b['note'],
      'for_credit': b['for_credit'] ?? (rlGiven(given) ? true : null),
      'reason': b['reason'],
      'received_by': req.persona.userId,
      'received_by_name': req.persona.displayName,
      'received_at': db.nowIso,
      'lines': lineRows,
    }, timestamps: false);
    return MockResponse.created(row);
  });

  server.on('GET', '/purchasing/orgs/{org_id}/payment-terms', (req) {
    req.requireCap('purchasing.orders.read');
    org(req);
    return MockResponse.ok(
      db['payment_terms'].query(filters: {'org_id': req.param('org_id')}),
    );
  });
}

/// Whether any line of a return names its receipt line.
bool rlGiven(List<MockRow> lines) =>
    lines.any((l) => l['receipt_line_id'] != null);

/// True when [a] sorts strictly before [b], element by element.
bool _ranksBefore(List<int> a, List<int> b) {
  for (var i = 0; i < a.length && i < b.length; i++) {
    if (a[i] != b[i]) return a[i] < b[i];
  }
  return false;
}

/// Base stock units in one [unit] of [ing]: its named pack's size, else the
/// unit conversion within its measure; null when it does not convert.
double? _basePer(MockRow ing, String unit) {
  final base = ing['unit']! as String;
  final pack = ing['pack_unit'] as String?;
  final size = (ing['pack_size'] as num?)?.toDouble();
  if (pack != null &&
      pack.isNotEmpty &&
      size != null &&
      size > 0 &&
      unit.toLowerCase() == pack.toLowerCase()) {
    return size;
  }
  // Scaled up so the conversion's 3 dp rounding costs nothing.
  final v = rules.unitConvert(qty: 1e6, fromUnit: unit, toUnit: base);
  return v == null || v <= 0 ? null : v / 1e6;
}

/// The remembered price in every unit a new line for [ing] may use
/// (`last_price_in_units`): the remembered unit keeps its price exactly,
/// another goes through the price per base unit.
List<MockRow> _lastPriceUnits(
  MockRow ing,
  String unit,
  double storedFactor,
  double unitPrice,
) {
  final pack = ing['pack_unit'] as String?;
  // A pack held what the line says it held when it was bought.
  final now = _basePer(ing, unit);
  final isPack = pack != null && unit.toLowerCase() == pack.toLowerCase();
  final oldBasePer = storedFactor > 0 && (isPack || now == null)
      ? storedFactor
      : now;
  final targets = [...rules.unitsOf(base: ing['unit']! as String)];
  final size = (ing['pack_size'] as num?)?.toDouble();
  if (pack != null &&
      pack.isNotEmpty &&
      size != null &&
      size > 0 &&
      !targets.any((t) => t.toLowerCase() == pack.toLowerCase())) {
    targets.add(pack);
  }
  final out = <MockRow>[];
  for (final target in targets) {
    double? price;
    if (target.toLowerCase() == unit.toLowerCase() && oldBasePer == now) {
      price = unitPrice;
    } else {
      final newBasePer = _basePer(ing, target);
      if (oldBasePer != null && newBasePer != null) {
        price = unitPrice / oldBasePer * newBasePer;
      }
    }
    if (price != null) out.add({'unit': target, 'unit_price': _dp6(price)});
  }
  return out;
}
