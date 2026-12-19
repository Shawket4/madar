/// Transfers: the mock backend for the INV-TRF rows (af50aa63: a transfer is
/// a document with lines that is requested, drafted, sent, received or
/// cancelled). Routes this unit owns (the only file that registers them):
///
/// - GET /inventory/branches/{branch_id}/transfers (listTransfers)
/// - GET /inventory/orgs/{org_id}/transfer-locations (transferLocations)
/// - GET /inventory/orgs/{org_id}/transfer-differences (transferDifferences)
/// - GET /inventory/warehouses/{warehouse_id}/replenishment (replenishment)
/// - POST /inventory/transfers (createTransfer)
/// - PATCH /inventory/transfers/{id} (updateTransfer)
/// - POST /inventory/transfers/{id}/accept | decline | dispatch | receive |
///   cancel | close
/// - POST /inventory/transfer-lines/{line_id}/resolve
///   (resolveTransferDifference)
/// - GET /inventory/orgs/{org_id}/in-transit | transfer-difference-reviews |
///   internal-charges (Release D)
///
/// As the backend (`MadarRust/src/inventory/transfers.rs` @ 87340e2): every
/// step reads the transfer (404 / same org), looks it up in the step table
/// (409 `TRANSFER_STEP_NOT_OPEN`) and requires the step's capability AT its
/// side (403 when the persona does not work there). Dispatch takes the stock
/// off the source (`transfer_out`, 409 `TRANSFER_INSUFFICIENT_STOCK` when
/// short) and freezes each line's cost; receive lands what arrived at the
/// destination (`transfer_in`); cancelling in transit lands it back.
///
/// Data: the area seed's five one-line transfers become received documents
/// (TR-1…TR-5, their stock already moved); TR-6 (requested), TR-7 (draft)
/// and TR-8 (cancelled) move nothing. A transfer in transit or received
/// short is made through [transferDispatch] / [transferReceive], which move
/// stock like the handlers.
library;

import 'package:dashboard_api/mock.dart';
import 'package:rust_bridge_dashboard/rules.dart' as rules;

import '../area_seed.dart';
import '../transfers/transfers_rules.dart' show stepFor;
import 'inventory_views.dart';

const String _allBranches = '00000000-0000-0000-0000-000000000000';

String _past(String action) =>
    action.endsWith('e') ? '${action}d' : '${action}ed';

/// A quantity in whole thousandths (`madar_inventory::milli`).
int _milli(num q) => rules.milli(q: q.toDouble());

double _round3(num q) => _milli(q) / 1000;

/// `Decimal::round()`: half to even.
int _roundEven(double v) {
  final f = v.floorToDouble();
  final d = v - f;
  if (d != 0.5) return v.round();
  return f.toInt().isEven ? f.toInt() : f.toInt() + 1;
}

String? _trimmed(Object? v) {
  final s = v is String ? v.trim() : null;
  return s == null || s.isEmpty ? null : s;
}

Map<String, Object?> _stamp(String at, String by, String name) => {
  'at': at,
  'by': by,
  'by_name': name,
};

/// A seed transfer of [lines] (ingredient key, quantity).
class _Doc {
  const _Doc(
    this.key,
    this.status,
    this.from,
    this.to,
    this.by,
    this.at,
    this.lines, {
    this.note,
    this.closedAt,
  });

  final String key;
  final String status;
  final String from;
  final String to;
  final String by;
  final String at;
  final List<(String, double)> lines;
  final String? note;
  final String? closedAt;
}

const List<_Doc> _docs = [
  _Doc('t6', 'requested', 'maadi', 'zamalek', 'karim', '2026-10-07T09:10:00Z', [
    ('oat', 1500),
    ('house-blend', 1000),
  ], note: 'Weekend rush: please send before Friday'),
  _Doc('t7', 'draft', 'maadi', 'heliopolis', 'tarek', '2026-10-07T15:30:00Z', [
    ('croissant', 10),
    ('vanilla-syrup', 300),
  ]),
  _Doc(
    't8',
    'cancelled',
    'new-cairo',
    'zamalek',
    'dina',
    '2026-10-02T11:00:00Z',
    [('caramel-syrup', 500)],
    note: 'Zamalek got its own delivery instead',
    closedAt: '2026-10-02T13:20:00Z',
  ),
];

String _branchId(String key) => switch (key) {
  'heliopolis' => SeedIds.heliopolis,
  'maadi' => SeedIds.maadi,
  'new-cairo' => SeedIds.newCairo,
  _ => SeedIds.zamalek,
};

MockRow? _branch(MockDb db, String id) => db['branches'].find(id);

String _kind(MockRow? b) => b?['kind'] as String? ?? 'branch';

/// The cost a line carries out of [branchId] (the branch's, else the
/// catalog's), in piastres per unit.
double? _cost(MockDb db, String branchId, MockRow ing) =>
    (InvViews.stockRecord(db, branchId, ing['id']! as String)?['cost_per_unit']
            as num?)
        ?.toDouble() ??
    (ing['cost_per_unit'] as num?)?.toDouble();

MockRow _line(
  String transferId,
  int n,
  MockRow ing, {
  required double qty,
  double? received,
  double? cost,
  String? note,
}) => {
  'id': mockUuid('transfer-line:$transferId:$n'),
  'org_ingredient_id': ing['id'],
  'ingredient_name': ing['name'],
  'unit': ing['unit'],
  'qty_sent': qty,
  'qty_received': received,
  'unit_cost': cost,
  'note': note,
};

List<MockRow> _linesOf(MockRow t) =>
    (t['lines']! as List).cast<MockRow>().toList();

void _sortLines(MockRow t) => t['lines'] = _linesOf(t)
  ..sort(
    (a, b) => (a['ingredient_name']! as String).compareTo(
      b['ingredient_name']! as String,
    ),
  );

/// Rewrites the area seed's one-line rows as received documents and adds
/// the documents in [_docs]; a second call changes nothing.
void _seed(MockDb db) {
  final table = db[InvTables.transfers];
  if (table.rows.any((r) => r.containsKey('lines'))) return;
  final old = table.rows.toList()
    ..sort(
      (a, b) => (a['initiated_at']! as String).compareTo(
        b['initiated_at']! as String,
      ),
    );
  var n = 0;
  for (final r in old) {
    final id = r['id']! as String;
    final src = r['source_branch_id']! as String;
    final dst = r['destination_branch_id']! as String;
    final ing = db[InvTables.ingredients].find(
      r['org_ingredient_id']! as String,
    );
    // An app whose ingredient seed differs (another area seeded first) skips
    // the transfer rather than crashing every mock registration.
    if (ing == null) continue;
    final qty = (r['quantity']! as num).toDouble();
    final at = r['initiated_at']! as String;
    final stamp = _stamp(
      at,
      r['initiated_by']! as String,
      r['initiated_by_name']! as String,
    );
    table.put({
      'id': id,
      'org_id': r['org_id'],
      'number': ++n,
      'reference': 'TR-$n',
      'status': 'received',
      'source_branch_id': src,
      'source_branch_name': r['source_branch_name'],
      'source_kind': _kind(_branch(db, src)),
      'destination_branch_id': dst,
      'destination_branch_name': r['destination_branch_name'],
      'destination_kind': _kind(_branch(db, dst)),
      'note': r['note'],
      'created': stamp,
      'requested': null,
      'dispatched': stamp,
      'received': stamp,
      'cancelled': null,
      'lines': [
        _line(id, 1, ing, qty: qty, received: qty, cost: _cost(db, src, ing)),
      ],
    });
  }
  for (final d in _docs) {
    if (d.lines.any(
      (l) => db[InvTables.ingredients].find(InvIds.ingredient(l.$1)) == null,
    )) {
      continue;
    }
    final id = InvIds.transfer(d.key);
    final src = _branchId(d.from), dst = _branchId(d.to);
    final stamp = _stamp(
      d.at,
      SeedIds.user(d.by),
      InventorySeed.personName(d.by),
    );
    var i = 0;
    final doc = table.insert({
      'id': id,
      'org_id': SeedIds.sabahOrg,
      'number': ++n,
      'reference': 'TR-$n',
      'status': d.status,
      'source_branch_id': src,
      'source_branch_name': InvScope.branchName(db, src),
      'source_kind': _kind(_branch(db, src)),
      'destination_branch_id': dst,
      'destination_branch_name': InvScope.branchName(db, dst),
      'destination_kind': _kind(_branch(db, dst)),
      'note': d.note,
      'created': stamp,
      'requested': d.status == 'requested' ? stamp : null,
      'dispatched': null,
      'received': null,
      'cancelled': d.closedAt == null
          ? null
          : _stamp(
              d.closedAt!,
              SeedIds.user(d.by),
              InventorySeed.personName(d.by),
            ),
      'lines': [
        for (final (key, qty) in d.lines)
          _line(
            id,
            ++i,
            db[InvTables.ingredients].find(InvIds.ingredient(key))!,
            qty: qty,
          ),
      ],
    }, timestamps: false);
    _sortLines(doc);
  }
}

/// The transfers touching [ids] (null = every location of [orgId]) in
/// [direction] and [status], newest first.
List<MockRow> transfersOf(
  MockDb db, {
  required String orgId,
  Set<String>? ids,
  String? direction,
  String? status,
}) {
  bool at(Object? b) => ids == null || ids.contains(b);
  bool hit(MockRow t) {
    if (t['org_id'] != orgId) return false;
    if (status != null && t['status'] != status) return false;
    return switch (direction) {
      'incoming' => at(t['destination_branch_id']),
      'outgoing' => at(t['source_branch_id']),
      _ => at(t['source_branch_id']) || at(t['destination_branch_id']),
    };
  }

  String created(MockRow t) => (t['created']! as Map)['at']! as String;
  return db[InvTables.transfers].where(hit)..sort((a, b) {
    final c = DateTime.parse(created(b)).compareTo(DateTime.parse(created(a)));
    return c != 0 ? c : (b['number']! as int).compareTo(a['number']! as int);
  });
}

/// Moves [qty] (signed) of [ing] at [branchId], with its movement; stock
/// landing at [cost] blends into the branch's average cost (`land`).
void _move(
  MockDb db,
  Persona who, {
  required String branchId,
  required MockRow ing,
  required String type,
  required double qty,
  required double? cost,
  required String transferId,
  required String note,
}) {
  final now = db.nowIso;
  final ingId = ing['id']! as String;
  final rec =
      InvViews.stockRecord(db, branchId, ingId) ??
      db[InvTables.branchStock].insert({
        'id': db.newId(InvTables.branchStock),
        'branch_id': branchId,
        'org_ingredient_id': ingId,
        'on_hand': 0.0,
        'par_min': null,
        'par_max': null,
        'cost_per_unit': null,
        'last_counted_at': null,
        'last_movement_at': null,
      }, timestamps: false);
  final prior = (rec['on_hand']! as num).toDouble();
  final balance = _round3(prior + qty);
  if (qty > 0 && cost != null) {
    final priorCost = (rec['cost_per_unit'] as num?)?.toDouble();
    rec['cost_per_unit'] = prior <= 0 || priorCost == null
        ? cost
        : (prior * priorCost + qty * cost) / balance;
  }
  rec
    ..['on_hand'] = balance
    ..['last_movement_at'] = now;
  db[InvTables.movements].insert({
    'branch_id': branchId,
    'branch_name': InvScope.branchName(db, branchId),
    'branch_stock_id': rec['id'],
    'org_ingredient_id': ingId,
    'ingredient_name': ing['name'],
    'unit': ing['unit'],
    'movement_type': type,
    'quantity': qty,
    'balance_after': balance,
    'below_zero': balance < 0,
    'unit_cost': cost,
    'reason': null,
    'note': note,
    'source_type': 'transfer',
    'source_id': transferId,
    'created_at': now,
    'created_by': who.userId,
    'created_by_name': who.displayName,
  }, timestamps: false);
}

void _setStatus(MockDb db, MockRow t, String to, Persona who) {
  t['status'] = to;
  final col = switch (to) {
    'dispatched' => 'dispatched',
    'received' => 'received',
    'cancelled' => 'cancelled',
    _ => null,
  };
  if (col != null) t[col] = _stamp(db.nowIso, who.userId, who.displayName);
}

/// Adds [note] (trimmed) as a new line of the transfer's note.
void _appendNote(MockRow t, String? note) {
  if (note == null) return;
  final was = t['note'] as String?;
  t['note'] = was == null || was.isEmpty ? note : '$was\n$note';
}

/// The dispatch step's effect (no gate): checks the source holds every
/// line (409 `TRANSFER_INSUFFICIENT_STOCK`), freezes each line's cost and
/// takes the stock off the source. [req] carries the refusal; without one a
/// short source throws [StateError].
void transferDispatch(MockDb db, MockRow t, Persona who, {MockRequest? req}) {
  final src = t['source_branch_id']! as String;
  final lines = _linesOf(t);
  final short = [
    for (final l in lines)
      if (_milli(_onHand(db, src, l['org_ingredient_id']! as String)) <
          _milli(l['qty_sent']! as num))
        '${l['ingredient_name']} '
            '(${_onHand(db, src, l['org_ingredient_id']! as String).toStringAsFixed(3)} on hand)',
  ];
  if (short.isNotEmpty) {
    final reason = 'Not enough stock to send: ${short.join(', ')}.';
    if (req == null) throw StateError(reason);
    req.conflict(reason, code: 'TRANSFER_INSUFFICIENT_STOCK');
  }
  for (final l in lines) {
    final ing = db[InvTables.ingredients].find(
      l['org_ingredient_id']! as String,
    )!;
    final cost = _cost(db, src, ing);
    l['unit_cost'] = cost;
    _move(
      db,
      who,
      branchId: src,
      ing: ing,
      type: 'transfer_out',
      qty: -(l['qty_sent']! as num).toDouble(),
      cost: cost,
      transferId: t['id']! as String,
      note: 'Transfer out',
    );
  }
  _setStatus(db, t, 'dispatched', who);
}

/// The receive step's effect (no gate, no checks): [got] maps a line id to
/// what arrived NOW (and its note); missing lines arrive as what is still
/// open. Every receive writes one receipt; `qty_received` is the running
/// sum. With [close] false the transfer stays in transit until every line is
/// complete; closing opens the difference rows when the review is on.
void transferReceive(
  MockDb db,
  MockRow t,
  Persona who, {
  Map<String, (double, String?)> got = const {},
  bool close = true,
}) {
  final receiptLines = <MockRow>[];
  for (final l in _linesOf(t)) {
    final (qty, note) = got[l['id']] ?? (_openQty(l), null);
    l['qty_received'] = _round3(((l['qty_received'] as num?) ?? 0) + qty);
    receiptLines.add({'line_id': l['id'], 'qty': _round3(qty)});
    if (note != null) {
      final was = l['note'] as String?;
      l['note'] = was == null ? note : '$was\n$note';
    }
    if (_milli(qty) > 0) {
      _move(
        db,
        who,
        branchId: t['destination_branch_id']! as String,
        ing: db[InvTables.ingredients].find(l['org_ingredient_id']! as String)!,
        type: 'transfer_in',
        qty: _round3(qty),
        cost: (l['unit_cost'] as num?)?.toDouble(),
        transferId: t['id']! as String,
        note: 'Transfer in',
      );
    }
  }
  final receipts = [
    ...((t['receipts'] as List?) ?? const []).cast<MockRow>(),
    {
      'id': db.newId('receipt'),
      'at': db.nowIso,
      'by': who.userId,
      'by_name': who.displayName,
      'note': null,
      'lines': receiptLines,
    },
  ];
  t['receipts'] = receipts;
  final complete = _linesOf(t).every((l) => _openQty(l) == 0);
  if (close || complete) {
    _setStatus(db, t, 'received', who);
    final sw = transferSwitchesOf(db, t['org_id']! as String);
    // A Closed stamp only where partial receipts exist (today's drawer has
    // none).
    if (sw.partial) {
      t['closed'] = _stamp(db.nowIso, who.userId, who.displayName);
    }
    if (sw.review) _openDifferences(db, t);
  }
}

// ── Release D: switches, derived facts, the v2 seed ─────────────────────

/// The org's transfer switches from the settings row (today's defaults).
({
  String rule,
  int? approveOver,
  bool partial,
  bool review,
  String pricing,
  int markupBp,
  int overdueHours,
})
transferSwitchesOf(MockDb db, String orgId) {
  final r = db[InvTables.settings].find(orgId);
  return (
    rule: (r?['transfer_rule'] as String?) ?? 'open',
    approveOver: (r?['transfer_approve_over'] as num?)?.toInt(),
    partial: r?['transfer_partial_receive'] == true,
    review: r?['transfer_difference_review'] == true,
    pricing: (r?['transfer_pricing'] as String?) ?? 'cost',
    markupBp: (r?['transfer_markup_bp'] as num?)?.toInt() ?? 0,
    overdueHours: (r?['transfer_overdue_hours'] as num?)?.toInt() ?? 24,
  );
}

/// Sets the org's transfer switches (a test's set-up); null = unchanged.
void setTransferSwitches(
  MockDb db, {
  String? rule,
  Object? approveOver = #keep,
  bool? partial,
  bool? review,
  String? pricing,
  int? markupBp,
  int? overdueHours,
}) {
  final org = SeedIds.sabahOrg;
  final was = db[InvTables.settings].find(org);
  db[InvTables.settings].put({
    ...?was,
    'id': org,
    'org_id': org,
    'stocktake_variance_threshold_pct':
        was?['stocktake_variance_threshold_pct'] ?? 10.0,
    'transfer_rule': ?rule,
    if (approveOver != #keep) 'transfer_approve_over': approveOver,
    'transfer_partial_receive': ?partial,
    'transfer_difference_review': ?review,
    'transfer_pricing': ?pricing,
    'transfer_markup_bp': ?markupBp,
    'transfer_overdue_hours': ?overdueHours,
  });
}

/// Fills the Release D facts a transfer answers with (idempotent): who
/// started it, the value, whether accepting needs an approver, each line's
/// frozen request and what the source holds while it is open.
void _refresh(MockDb db, MockRow t) {
  final org = t['org_id']! as String;
  final sw = transferSwitchesOf(db, org);
  final status = t['status']! as String;
  t.putIfAbsent(
    'initiated_by',
    () =>
        status == 'draft' && t['requested'] == null ? 'source' : 'destination',
  );
  for (final k in const [
    'accepted',
    'closed',
    'close_note',
    'expected_at',
    'backorder_of',
    'backorder_of_reference',
    'pricing',
    'markup_bp',
  ]) {
    t.putIfAbsent(k, () => null);
  }
  t.putIfAbsent('receipts', () => <MockRow>[]);
  t.putIfAbsent('differences', () => <MockRow>[]);
  final src = t['source_branch_id']! as String;
  final open = status == 'requested' || status == 'draft';
  var sum = 0.0;
  var any = false;
  for (final l in _linesOf(t)) {
    l.putIfAbsent('qty_requested', () => null);
    l.putIfAbsent('transfer_price', () => null);
    final ing = db[InvTables.ingredients].find(
      l['org_ingredient_id']! as String,
    );
    l['source_on_hand'] = open && ing != null
        ? _onHand(db, src, ing['id']! as String)
        : null;
    final cost =
        (l['unit_cost'] as num?)?.toDouble() ??
        (open && ing != null ? _cost(db, src, ing) : null);
    if (cost != null) {
      any = true;
      sum += (l['qty_sent']! as num).toDouble() * cost;
    }
  }
  final value = any ? _roundEven(sum) : null;
  t['value'] = value;
  t['approval_needed'] =
      status == 'requested' &&
      sw.approveOver != null &&
      value != null &&
      value >= sw.approveOver!;
}

double _openQty(MockRow l) {
  final open =
      _milli(l['qty_sent']! as num) - _milli((l['qty_received'] as num?) ?? 0);
  return open <= 0 ? 0 : open / 1000;
}

/// The difference rows of every transfer of [org], as the review lists them.
List<MockRow> _differencesOf(MockDb db, String org) => [
  for (final t in db[InvTables.transfers].rows)
    if (t['org_id'] == org)
      for (final d in ((t['differences'] as List?) ?? const []).cast<MockRow>())
        d,
];

/// Opens one difference row per line where received != sent (the review).
void _openDifferences(MockDb db, MockRow t) {
  final diffs = <MockRow>[];
  for (final l in _linesOf(t)) {
    final sent = (l['qty_sent']! as num).toDouble();
    final got = ((l['qty_received'] as num?) ?? 0).toDouble();
    if (_milli(got) == _milli(sent)) continue;
    final cost = (l['unit_cost'] as num?)?.toDouble();
    final diff = (_milli(got) - _milli(sent)) / 1000;
    diffs.add({
      'id': mockUuid('difference:${l['id']}'),
      'transfer_id': t['id'],
      'reference': t['reference'],
      'line_id': l['id'],
      'org_ingredient_id': l['org_ingredient_id'],
      'ingredient_name': l['ingredient_name'],
      'unit': l['unit'],
      'source_branch_id': t['source_branch_id'],
      'source_branch_name': t['source_branch_name'],
      'destination_branch_id': t['destination_branch_id'],
      'destination_branch_name': t['destination_branch_name'],
      'closed_at': (t['closed'] as Map?)?['at'] ?? db.nowIso,
      // As the server: the early close's person, else the final receive's.
      'closed_by_name':
          (t['closed'] as Map?)?['by_name'] ??
          (t['received'] as Map?)?['by_name'],
      'qty_sent': sent,
      'qty_received': got,
      'difference': diff,
      'unit_cost': cost,
      'value': cost == null ? null : _roundEven(diff * cost),
      'state': 'open',
      'resolution': null,
      'charged_to': null,
      'resolved': null,
      'note': null,
      'follow_up_transfer_id': null,
      'follow_up_reference': null,
    });
  }
  t['differences'] = diffs;
}

/// Adds the Release D documents (opt-in: the base seed's TR-1…TR-8 stay as
/// they are for the existing tests):
///
/// - TR-9 a proposal, Maadi offers Zamalek oat milk (source-initiated)
/// - TR-10 an accepted draft, Maadi to Heliopolis, quantities fixed
/// - TR-11 in transit, Maadi to Zamalek, part received (6 of 10 L oat milk)
/// - TR-12 received, Maadi to Zamalek, closed 1 short with an OPEN difference
void seedTransfersV2(MockDb db) {
  final table = db[InvTables.transfers];
  if (table.rows.any((r) => r['reference'] == 'TR-9')) return;
  final org = SeedIds.sabahOrg;
  final maadi = SeedIds.maadi, zamalek = SeedIds.zamalek;
  final heliopolis = SeedIds.heliopolis;
  final oat = db[InvTables.ingredients].find(InvIds.ingredient('oat'));
  final blend = db[InvTables.ingredients].find(
    InvIds.ingredient('house-blend'),
  );
  if (oat == null || blend == null) return;
  final karim = _stamp(
    '2026-10-08T09:00:00Z',
    SeedIds.user('karim'),
    InventorySeed.personName('karim'),
  );
  final tarek = _stamp(
    '2026-10-08T10:00:00Z',
    SeedIds.user('tarek'),
    InventorySeed.personName('tarek'),
  );
  var n = table.rows.fold<int>(
    0,
    (m, t) => (t['number']! as int) > m ? t['number']! as int : m,
  );
  MockRow make(
    String key,
    String status,
    String from,
    String to,
    MockRow stamp,
    List<MockRow> Function(String id) lines, {
    String initiated = 'destination',
    MockRow? requested,
    MockRow? accepted,
    MockRow? dispatched,
    MockRow? received,
    MockRow? closed,
    List<MockRow> receipts = const [],
  }) {
    final id = InvIds.transfer(key);
    final doc = table.insert({
      'id': id,
      'org_id': org,
      'number': ++n,
      'reference': 'TR-$n',
      'status': status,
      'source_branch_id': from,
      'source_branch_name': InvScope.branchName(db, from),
      'source_kind': _kind(_branch(db, from)),
      'destination_branch_id': to,
      'destination_branch_name': InvScope.branchName(db, to),
      'destination_kind': _kind(_branch(db, to)),
      'note': null,
      'created': stamp,
      'requested': requested,
      'dispatched': dispatched,
      'received': received,
      'cancelled': null,
      'initiated_by': initiated,
      'accepted': accepted,
      'closed': closed,
      'receipts': receipts,
      'lines': lines(id),
    }, timestamps: false);
    _sortLines(doc);
    return doc;
  }

  make(
    't9',
    'requested',
    maadi,
    zamalek,
    karim,
    (id) => [_line(id, 1, oat, qty: 4)..['qty_requested'] = 4.0],
    initiated: 'source',
    requested: karim,
  );
  make(
    't10',
    'draft',
    maadi,
    heliopolis,
    karim,
    (id) => [_line(id, 1, blend, qty: 2)..['qty_requested'] = 2.0],
    requested: karim,
    accepted: tarek,
  );
  final sentAt = _stamp(
    '2026-10-08T11:00:00Z',
    SeedIds.user('tarek'),
    InventorySeed.personName('tarek'),
  );
  make(
    't11',
    'dispatched',
    maadi,
    zamalek,
    karim,
    (id) => [
      _line(id, 1, oat, qty: 10, received: 6, cost: 12.5)
        ..['qty_requested'] = 10.0,
    ],
    requested: karim,
    accepted: tarek,
    dispatched: sentAt,
    receipts: [
      {
        'id': mockUuid('receipt:t11:1'),
        'at': '2026-10-08T13:00:00Z',
        'by': SeedIds.user('karim'),
        'by_name': InventorySeed.personName('karim'),
        'note': null,
        'lines': [
          {
            'line_id': mockUuid('transfer-line:${InvIds.transfer('t11')}:1'),
            'qty': 6.0,
          },
        ],
      },
    ],
  );
  final t12 = make(
    't12',
    'received',
    maadi,
    zamalek,
    karim,
    (id) => [_line(id, 1, blend, qty: 5, received: 4, cost: 30)],
    dispatched: sentAt,
    received: _stamp(
      '2026-10-08T15:00:00Z',
      SeedIds.user('karim'),
      InventorySeed.personName('karim'),
    ),
    closed: _stamp(
      '2026-10-08T15:00:00Z',
      SeedIds.user('karim'),
      InventorySeed.personName('karim'),
    ),
  );
  _openDifferences(db, t12);
}

double _onHand(MockDb db, String branchId, String ingId) =>
    (InvViews.stockRecord(db, branchId, ingId)?['on_hand'] as num?)
        ?.toDouble() ??
    0;

void registerTransfersMocks(MockServer server, MockDb db) {
  _seed(db);

  /// `authorize`: the gate, the transfer (404, same org), the step table
  /// (409) and the step's capability at its side; returns (transfer, next).
  (MockRow, String) authorize(MockRequest req, String action) {
    req.requireCap(
      action == 'receive' || action == 'close'
          ? 'inventory.transfers.edit'
          : 'inventory.transfers.create',
    );
    final t = db[InvTables.transfers].find(req.param('id'));
    if (t == null) req.notFound('Transfer not found');
    req.requireSameOrg(t['org_id'] as String?);
    final status = t['status']! as String;
    _refresh(db, t);
    // The step table is madar-inventory's (`transfer::step`), through the
    // core, with the side swap for a proposal (`step_for`).
    final step = stepFor(
      (t['initiated_by'] as String?) ?? 'destination',
      status,
      action,
      (st, a) => switch (rules.transferStep(status: st, action: a)) {
        final x? => (side: x.side, cap: x.cap, next: x.next),
        _ => null,
      },
    );
    if (step == null) {
      req.conflict(
        "A $status transfer can't be ${_past(action)}.",
        code: 'TRANSFER_STEP_NOT_OPEN',
      );
    }
    final at = step.side == 'source'
        ? t['source_branch_id']! as String
        : t['destination_branch_id']! as String;
    req.requireCap(
      action == 'accept' && t['approval_needed'] == true
          ? 'inventory.transfers.approve'
          : step.cap,
      branchId: at,
    );
    return (t, step.next);
  }

  /// `validate_lines` then the lines as stored (cost unset).
  List<MockRow> lines(MockRequest req, String orgId, String id, Object? raw) {
    final list = raw is List ? raw : const [];
    if (list.isEmpty) req.badRequest('A transfer needs at least one item.');
    if (list.length > 500) {
      req.badRequest('A transfer can carry at most 500 items.');
    }
    final seen = <String>{};
    for (final l in list) {
      final q = l is Map ? l['quantity'] : null;
      if (q is! num || !q.isFinite || _milli(q) <= 0) {
        req.badRequest('Every quantity must be greater than 0.');
      }
      if (!seen.add('${(l as Map)['org_ingredient_id']}')) {
        req.badRequest('Each item can appear only once on a transfer.');
      }
    }
    final out = <MockRow>[];
    var n = 0;
    for (final l in list.cast<Map>()) {
      final ing = db[InvTables.ingredients].find('${l['org_ingredient_id']}');
      if (ing == null || ing['org_id'] != orgId) {
        req.badRequest("An item is not in this organization's catalog.");
      }
      out.add(
        _line(
          id,
          ++n,
          ing,
          qty: _round3(l['quantity']! as num),
          note: _trimmed(l['note']),
        ),
      );
    }
    return out;
  }

  void setLines(MockRow t, List<MockRow> next) {
    // Fresh line ids on every replace, as the backend's delete + insert.
    t['lines'] = [
      for (final (i, l) in next.indexed)
        {...l, 'id': mockUuid('transfer-line:${t['id']}:${db.newId('tl')}:$i')},
    ];
    _sortLines(t);
  }

  server.on('GET', '/inventory/branches/{branch_id}/transfers', (req) {
    final id = req.param('branch_id');
    final String orgId;
    Set<String>? ids;
    if (id == _allBranches) {
      req.requireCap('inventory.transfers.read');
      final org = req.orgId;
      if (org == null) {
        req.fail(MockResponse.forbidden('No organization in scope'));
      }
      orgId = org;
      final mine = req.persona.branchIds;
      ids = mine?.toSet();
    } else {
      req.requireCap('inventory.transfers.read', branchId: id);
      final b = db['branches'].find(id);
      if (b == null) req.notFound('Branch not found');
      req.requireSameOrg(b['org_id'] as String?);
      orgId = b['org_id']! as String;
      ids = {id};
    }
    final status = req.q('status');
    const known = {'requested', 'draft', 'dispatched', 'received', 'cancelled'};
    if (status != null && status.isNotEmpty && !known.contains(status)) {
      req.badRequest('Unknown transfer status.');
    }
    final listed = transfersOf(
      db,
      orgId: orgId,
      ids: ids,
      direction: req.q('direction'),
      status: status == null || status.isEmpty ? null : status,
    );
    for (final t in listed) {
      _refresh(db, t);
    }
    return MockResponse.ok(
      sliceOf(listed, req, defaultLimit: 100, maxLimit: 500),
    );
  });

  server.on('GET', '/inventory/transfers/{id}', (req) {
    req.requireCap('inventory.transfers.read');
    final t = db[InvTables.transfers].find(req.param('id'));
    if (t == null) req.notFound('Transfer not found');
    req.requireSameOrg(t['org_id'] as String?);
    final mine = req.persona.branchIds;
    if (mine != null &&
        !mine.contains(t['source_branch_id']) &&
        !mine.contains(t['destination_branch_id'])) {
      req.notFound('Transfer not found');
    }
    _refresh(db, t);
    return MockResponse.ok(t);
  });

  server.on('GET', '/inventory/orgs/{org_id}/transfer-locations', (req) {
    final org = req.param('org_id');
    req.requireSameOrg(org);
    req.requireCap('inventory.transfers.create');
    // As the server: factories only with include_factories=true.
    final withFactories = req.q('include_factories') == 'true';
    final rows =
        db['branches'].where(
          (b) =>
              b['org_id'] == org &&
              b['is_active'] != false &&
              (withFactories || _kind(b) != 'factory'),
        )..sort((a, b) {
          final k = _kind(a).compareTo(_kind(b));
          return k != 0
              ? k
              : (a['name']! as String).compareTo(b['name']! as String);
        });
    return MockResponse.ok([
      for (final b in rows)
        {'id': b['id'], 'name': b['name'], 'kind': _kind(b)},
    ]);
  });

  server.on('GET', '/inventory/orgs/{org_id}/transfer-differences', (req) {
    final org = req.param('org_id');
    req.requireSameOrg(org);
    req.requireCap('inventory.transfers.read');
    final from = req.qDateTime('from'), to = req.qDateTime('to');
    final mine = req.persona.branchIds;
    final out = <MockRow>[];
    for (final t in db[InvTables.transfers].rows) {
      if (t['org_id'] != org || t['status'] != 'received') continue;
      if (mine != null &&
          !mine.contains(t['source_branch_id']) &&
          !mine.contains(t['destination_branch_id'])) {
        continue;
      }
      final at = DateTime.parse((t['received']! as Map)['at']! as String);
      if (from != null && at.isBefore(from)) continue;
      if (to != null && !at.isBefore(to)) continue;
      for (final l in _linesOf(t)) {
        final sent = (l['qty_sent']! as num).toDouble();
        final got = (l['qty_received']! as num).toDouble();
        if (_milli(got) == _milli(sent)) continue;
        final diff = (_milli(got) - _milli(sent)) / 1000;
        final cost = (l['unit_cost'] as num?)?.toDouble();
        out.add({
          'transfer_id': t['id'],
          'reference': t['reference'],
          'received_at': at.toUtc().toIso8601String(),
          'source_branch_name': t['source_branch_name'],
          'destination_branch_name': t['destination_branch_name'],
          'org_ingredient_id': l['org_ingredient_id'],
          'ingredient_name': l['ingredient_name'],
          'unit': l['unit'],
          'qty_sent': sent,
          'qty_received': got,
          'difference': diff,
          'unit_cost': cost,
          'value_difference': cost == null ? null : _roundEven(diff * cost),
          'note': l['note'],
        });
      }
    }
    out.sort((a, b) {
      final c = (b['received_at']! as String).compareTo(
        a['received_at']! as String,
      );
      return c != 0
          ? c
          : (a['ingredient_name']! as String).compareTo(
              b['ingredient_name']! as String,
            );
    });
    return MockResponse.ok(out.take(2000).toList());
  });

  server.on('GET', '/inventory/warehouses/{warehouse_id}/replenishment', (req) {
    final wh = req.param('warehouse_id');
    final branch = req.q('branch_id');
    if (branch == null) {
      req.badRequest('Query deserialize error: missing field `branch_id`');
    }
    req.requireCap('inventory.transfers.read', branchId: wh);
    final w = _branch(db, wh), b = _branch(db, branch);
    if (w == null || b == null || w['org_id'] != b['org_id'] || wh == branch) {
      req.notFound('Warehouse or branch not found');
    }
    if (_kind(w) != 'warehouse') {
      req.badRequest('Replenishment comes from a warehouse.');
    }
    req.requireSameOrg(w['org_id'] as String?);
    double sum(bool Function(MockRow t) hit, String ingId) {
      var s = 0.0;
      for (final t in db[InvTables.transfers].where(hit)) {
        for (final l in _linesOf(t)) {
          if (l['org_ingredient_id'] == ingId) {
            s += (l['qty_sent']! as num).toDouble();
          }
        }
      }
      return s;
    }

    final rows =
        [
          for (final r in InvViews.branchStock(db, branch))
            if (((r['par_min'] as num?) ?? 0) > 0 &&
                (r['on_hand']! as num) <= (r['par_min']! as num))
              r,
        ]..sort((a, b) {
          final c = (a['category_name']! as String).compareTo(
            b['category_name']! as String,
          );
          return c != 0
              ? c
              : (a['ingredient_name']! as String).compareTo(
                  b['ingredient_name']! as String,
                );
        });
    return MockResponse.ok([
      for (final r in rows)
        () {
          final ing = r['org_ingredient_id']! as String;
          final inTransit = sum(
            (t) =>
                t['destination_branch_id'] == branch &&
                t['status'] == 'dispatched',
            ing,
          );
          final inbound = sum(
            (t) =>
                t['destination_branch_id'] == branch &&
                (t['status'] == 'requested' || t['status'] == 'draft'),
            ing,
          );
          final whHand = _onHand(db, wh, ing);
          final s = rules.replenishSuggest(
            onHand: (r['on_hand']! as num).toDouble(),
            parMin: (r['par_min']! as num).toDouble(),
            parMax: (r['par_max'] as num?)?.toDouble(),
            inTransit: inTransit,
            openInbound: inbound,
            warehouseOnHand: whHand,
            warehouseDraftedOut: sum(
              (t) => t['source_branch_id'] == wh && t['status'] == 'draft',
              ing,
            ),
          );
          return {
            'org_ingredient_id': ing,
            'ingredient_name': r['ingredient_name'],
            'unit': r['unit'],
            'category_name': r['category_name'],
            'on_hand': r['on_hand'],
            'par_min': r['par_min'],
            'par_max': r['par_max'],
            'in_transit': inTransit,
            'open_inbound': inbound,
            'warehouse_on_hand': whHand,
            'need': s.need,
            'available': s.available,
            'suggested': s.suggested,
          };
        }(),
    ]);
  });

  server.on('POST', '/inventory/transfers', (req) {
    final body = req.json;
    final src = body['source_branch_id'], dst = body['destination_branch_id'];
    if (src is! String || dst is! String) {
      req.badRequest(
        'Json deserialize error: missing field `source_branch_id`',
      );
    }
    if (src == dst) req.badRequest('Pick two different locations.');
    final request = body['request'] == true;
    final propose = body['propose'] == true;
    if (request && propose) {
      req.badRequest('A transfer is either a request or a proposal, not both.');
    }
    req.requireCap('inventory.transfers.create', branchId: request ? dst : src);
    final s = _branch(db, src), d = _branch(db, dst);
    if (s == null || d == null || s['org_id'] != d['org_id']) {
      req.badRequest(
        'Both locations must exist and belong to the same organization.',
      );
    }
    final org = s['org_id']! as String;
    req.requireSameOrg(org);
    if (transferSwitchesOf(db, org).rule == 'request_accept' &&
        !request &&
        !propose) {
      req.conflict(
        'This organization needs the other side to accept every transfer.',
        code: 'TRANSFER_NEEDS_ACCEPTANCE',
      );
    }
    final id = db.newId(InvTables.transfers);
    final next = lines(req, org, id, body['lines']);
    // A request or a proposal freezes what was asked.
    if (request || propose) {
      for (final l in next) {
        l['qty_requested'] = l['qty_sent'];
      }
    }
    final number =
        db[InvTables.transfers].rows
            .where((t) => t['org_id'] == org)
            .fold(
              0,
              (m, t) => (t['number']! as int) > m ? t['number']! as int : m,
            ) +
        1;
    final who = req.persona;
    final stamp = _stamp(db.nowIso, who.userId, who.displayName);
    final t = db[InvTables.transfers].insert({
      'id': id,
      'org_id': org,
      'number': number,
      'reference': 'TR-$number',
      'status': request || propose ? 'requested' : 'draft',
      'initiated_by': request ? 'destination' : 'source',
      'source_branch_id': src,
      'source_branch_name': s['name'],
      'source_kind': _kind(s),
      'destination_branch_id': dst,
      'destination_branch_name': d['name'],
      'destination_kind': _kind(d),
      'note': _trimmed(body['note']),
      'created': stamp,
      'requested': request || propose ? stamp : null,
      'dispatched': null,
      'received': null,
      'cancelled': null,
      'lines': next,
    }, timestamps: false);
    _sortLines(t);
    _refresh(db, t);
    return MockResponse.created(t);
  });

  server.on('PATCH', '/inventory/transfers/{id}', (req) {
    final (t, _) = authorize(req, 'edit');
    final body = req.json;
    if (body['lines'] != null &&
        t['status'] == 'draft' &&
        transferSwitchesOf(db, t['org_id']! as String).rule ==
            'request_accept') {
      req.conflict(
        'Quantities are fixed once accepted.',
        code: 'TRANSFER_LINES_FIXED',
      );
    }
    if (body['lines'] != null) {
      setLines(
        t,
        lines(req, t['org_id']! as String, t['id']! as String, body['lines']),
      );
    }
    if (body.containsKey('note') && body['note'] != null) {
      t['note'] = _trimmed(body['note']);
    }
    return MockResponse.ok(t);
  });

  server.on('POST', '/inventory/transfers/{id}/accept', (req) {
    final (t, next) = authorize(req, 'accept');
    final body = req.json;
    if (body['lines'] != null) {
      final asked = {
        for (final l in _linesOf(t))
          l['org_ingredient_id']: l['qty_requested'] ?? l['qty_sent'],
      };
      setLines(
        t,
        lines(req, t['org_id']! as String, t['id']! as String, body['lines']),
      );
      for (final l in _linesOf(t)) {
        l['qty_requested'] = asked[l['org_ingredient_id']];
      }
    }
    _setStatus(db, t, next, req.persona);
    t['accepted'] = _stamp(
      db.nowIso,
      req.persona.userId,
      req.persona.displayName,
    );
    _refresh(db, t);
    return MockResponse.ok(t);
  });

  server.on('POST', '/inventory/transfers/{id}/decline', (req) {
    req.requireCap('inventory.transfers.create');
    final note = _trimmed(req.json['note']);
    if (note == null) req.badRequest("Say why you're declining the request.");
    final (t, next) = authorize(req, 'decline');
    _appendNote(t, 'Declined: $note');
    _setStatus(db, t, next, req.persona);
    return MockResponse.ok(t);
  });

  server.on('POST', '/inventory/transfers/{id}/dispatch', (req) {
    final (t, _) = authorize(req, 'dispatch');
    final body = req.json;
    if (body['lines'] is List) {
      final own = _linesOf(t);
      for (final g in (body['lines']! as List).cast<Map>()) {
        final l = own.firstWhere(
          (x) => x['id'] == g['line_id'],
          orElse: () => req.badRequest('Unknown line.'),
        );
        final q = g['qty'];
        if (q is! num || q < 0) req.badRequest("Quantities can't be negative.");
        final planned = l['qty_sent']! as num;
        if (_milli(q) > _milli(planned)) {
          req.conflict(
            "You can't send more than was accepted.",
            code: 'DISPATCH_MORE_THAN_ACCEPTED',
          );
        }
        if (_milli(q) < _milli(planned)) {
          if (_trimmed(g['note']) == null) {
            req.conflict(
              "Say why you're sending less.",
              code: 'DISPATCH_LESS_NEEDS_NOTE',
            );
          }
          l['qty_requested'] ??= planned;
          l['note'] = _trimmed(g['note']);
        }
        l['qty_sent'] = _round3(q);
      }
      if (own.every((l) => _milli(l['qty_sent']! as num) == 0)) {
        req.badRequest('There is nothing left to send.');
      }
    }
    transferDispatch(db, t, req.persona, req: req);
    if (body['expected_at'] is String) t['expected_at'] = body['expected_at'];
    _refresh(db, t);
    return MockResponse.ok(t);
  });

  server.on('POST', '/inventory/transfers/{id}/receive', (req) {
    final (t, _) = authorize(req, 'receive');
    final sw = transferSwitchesOf(db, t['org_id']! as String);
    final close = req.json['close'] != false;
    if (!close && !sw.partial) {
      req.conflict(
        'Partial receipts are off for this organization.',
        code: 'PARTIAL_RECEIPTS_OFF',
      );
    }
    final given = <String, (double, String?)>{};
    final raw = req.json['lines'];
    final list = raw is List ? raw.cast<Map>() : const <Map>[];
    for (final l in list) {
      final q = l['qty_received'];
      given['${l['line_id']}'] = (
        q is num ? q.toDouble() : double.nan,
        _trimmed(l['note']),
      );
    }
    final own = _linesOf(t);
    if (given.length != list.length ||
        (!sw.partial &&
            (given.length != own.length ||
                own.any((l) => !given.containsKey(l['id']))))) {
      req.badRequest(
        'Say what arrived for every line on the transfer, once each.',
      );
    }
    for (final l in own) {
      final g = given[l['id']];
      if (g == null) continue;
      final (q, note) = g;
      if (!q.isFinite) req.badRequest('qty_received must be a number.');
      final refused = rules
          .checkReceiveLine(sent: _openQty(l), got: q, note: note)
          .refused;
      if (refused == 'negative') {
        req.badRequest("A received quantity can't be negative.");
      }
      if (refused == 'over_needs_note') {
        req.fail(
          MockResponse.error(
            409, // B6: a conflict with what was sent (it was 400).
            'More ${l['ingredient_name']} arrived than was sent. Add a '
            'note saying why.',
            code: 'OVER_RECEIVE_NEEDS_NOTE',
          ),
        );
      }
    }
    if (!close && given.values.every((g) => _milli(g.$1) == 0)) {
      req.badRequest('Nothing arrived.');
    }
    transferReceive(db, t, req.persona, got: given, close: close);
    _refresh(db, t);
    return MockResponse.ok(t);
  });

  server.on('POST', '/inventory/transfers/{id}/close', (req) {
    final t0 = db[InvTables.transfers].find(req.param('id'));
    if (t0 != null &&
        !transferSwitchesOf(db, t0['org_id']! as String).partial) {
      req.conflict(
        'Partial receipts are off for this organization.',
        code: 'PARTIAL_RECEIPTS_OFF',
      );
    }
    final (t, _) = authorize(req, 'close');
    _setStatus(db, t, 'received', req.persona);
    t['closed'] = _stamp(
      db.nowIso,
      req.persona.userId,
      req.persona.displayName,
    );
    t['close_note'] = _trimmed(req.json['note']);
    if (transferSwitchesOf(db, t['org_id']! as String).review) {
      _openDifferences(db, t);
    }
    _refresh(db, t);
    return MockResponse.ok(t);
  });

  server.on('POST', '/inventory/transfers/{id}/cancel', (req) {
    final (t, next) = authorize(req, 'cancel');
    if (t['status'] == 'dispatched') {
      for (final l in _linesOf(t)) {
        _move(
          db,
          req.persona,
          branchId: t['source_branch_id']! as String,
          ing: db[InvTables.ingredients].find(
            l['org_ingredient_id']! as String,
          )!,
          type: 'transfer_in',
          qty: _openQty(l),
          cost: (l['unit_cost'] as num?)?.toDouble(),
          transferId: t['id']! as String,
          note: 'Transfer cancelled',
        );
      }
    }
    _appendNote(t, _trimmed(req.json['note']));
    _setStatus(db, t, next, req.persona);
    return MockResponse.ok(t);
  });

  /// Differences visible to the persona (the locations they work at).
  bool seen(MockRequest req, MockRow d) {
    final mine = req.persona.branchIds;
    return mine == null ||
        mine.contains(d['source_branch_id']) ||
        mine.contains(d['destination_branch_id']);
  }

  server.on('GET', '/inventory/orgs/{org_id}/transfer-difference-reviews', (
    req,
  ) {
    final org = req.param('org_id');
    req.requireSameOrg(org);
    req.requireCap('inventory.transfers.read');
    final state = req.q('state');
    final rows = [
      for (final d in _differencesOf(db, org))
        if (seen(req, d) &&
            (state == null || state == 'all' || d['state'] == state))
          d,
    ]..sort((a, b) => '${b['closed_at']}'.compareTo('${a['closed_at']}'));
    return MockResponse.ok(rows);
  });

  server.on('POST', '/inventory/transfer-lines/{line_id}/resolve', (req) {
    MockRow? found;
    MockRow? owner;
    for (final t in db[InvTables.transfers].rows) {
      for (final d
          in ((t['differences'] as List?) ?? const []).cast<MockRow>()) {
        if (d['line_id'] == req.param('line_id')) {
          found = d;
          owner = t;
        }
      }
    }
    if (found == null || owner == null) {
      req.notFound('No difference on this line');
    }
    req.requireSameOrg(owner['org_id'] as String?);
    req.requireCap(
      'inventory.transfers.approve',
      branchId: owner['source_branch_id']! as String,
    );
    if (found['state'] == 'resolved') {
      req.conflict(
        'This difference was already settled.',
        code: 'DIFFERENCE_RESOLVED',
      );
    }
    final b = req.json;
    final res = b['resolution'] as String?;
    final short = (found['difference']! as num) < 0;
    final fits = short
        ? const ['loss', 'resend', 'not_sent'].contains(res)
        : const ['sender_correction', 'keep'].contains(res);
    if (!fits) {
      req.conflict(
        "That way of settling doesn't fit this difference.",
        code: 'RESOLUTION_DOESNT_FIT',
      );
    }
    final charged = b['charged_to'] as String?;
    if (res == 'loss' && charged == null) {
      req.badRequest('Say who is charged for the loss.');
    }
    if (res != 'loss' && charged != null) {
      req.badRequest('Only a loss is charged.');
    }
    final ing = db[InvTables.ingredients].find(
      found['org_ingredient_id']! as String,
    )!;
    final diff = (found['difference']! as num).toDouble();
    if (res == 'not_sent' || res == 'sender_correction') {
      _move(
        db,
        req.persona,
        branchId: owner['source_branch_id']! as String,
        ing: ing,
        type: res == 'not_sent' ? 'transfer_in' : 'transfer_out',
        qty: res == 'not_sent' ? diff.abs() : -diff.abs(),
        cost: (found['unit_cost'] as num?)?.toDouble(),
        transferId: owner['id']! as String,
        note: 'Dispatch correction',
      );
    }
    found
      ..['state'] = 'resolved'
      ..['resolution'] = res
      ..['charged_to'] = charged
      ..['note'] = _trimmed(b['note'])
      ..['resolved'] = _stamp(
        db.nowIso,
        req.persona.userId,
        req.persona.displayName,
      );
    return MockResponse.ok(found);
  });

  server.on('GET', '/inventory/orgs/{org_id}/in-transit', (req) {
    final org = req.param('org_id');
    req.requireSameOrg(org);
    req.requireCap('inventory.transfers.read');
    final sw = transferSwitchesOf(db, org);
    final now = DateTime.parse(db.nowIso);
    final rows = <MockRow>[];
    var value = 0, missing = 0;
    final transfers = <Object?>{};
    for (final t in db[InvTables.transfers].rows) {
      if (t['org_id'] != org || t['status'] != 'dispatched') continue;
      if (!seen(req, t)) continue;
      final at = (t['dispatched']! as Map)['at']! as String;
      final age = now.difference(DateTime.parse(at)).inMinutes;
      for (final l in _linesOf(t)) {
        final open = _openQty(l);
        if (open <= 0) continue;
        final cost = (l['unit_cost'] as num?)?.toDouble();
        final v = cost == null ? null : _roundEven(open * cost);
        if (v == null) missing++;
        value += v ?? 0;
        transfers.add(t['id']);
        rows.add({
          'transfer_id': t['id'],
          'reference': t['reference'],
          'source_branch_id': t['source_branch_id'],
          'source_branch_name': t['source_branch_name'],
          'destination_branch_id': t['destination_branch_id'],
          'destination_branch_name': t['destination_branch_name'],
          'line_id': l['id'],
          'org_ingredient_id': l['org_ingredient_id'],
          'ingredient_name': l['ingredient_name'],
          'unit': l['unit'],
          'qty_sent': l['qty_sent'],
          'qty_received': l['qty_received'] ?? 0,
          'qty_open': open,
          'unit_cost': cost,
          'value': v,
          'dispatched_at': at,
          'expected_at': t['expected_at'],
          'age_minutes': age,
          'overdue': age >= sw.overdueHours * 60,
        });
      }
    }
    return MockResponse.ok({
      'overdue_hours': sw.overdueHours,
      'rows': rows,
      'total_value': value,
      'transfers': transfers.length,
      'lines': rows.length,
      'missing_cost_lines': missing,
    });
  });

  server.on('GET', '/inventory/orgs/{org_id}/internal-charges', (req) {
    final org = req.param('org_id');
    req.requireSameOrg(org);
    req.requireCap('inventory.transfers.read');
    final sw = transferSwitchesOf(db, org);
    final groups = <String, MockRow>{};
    for (final t in db[InvTables.transfers].rows) {
      if (t['org_id'] != org || t['status'] != 'received') continue;
      if (!seen(req, t)) continue;
      var cost = 0.0;
      for (final l in _linesOf(t)) {
        cost +=
            ((l['qty_received'] as num?) ?? 0).toDouble() *
            ((l['unit_cost'] as num?)?.toDouble() ?? 0);
      }
      final key = '${t['source_branch_id']}>${t['destination_branch_id']}';
      final g = groups.putIfAbsent(
        key,
        () => {
          'source_branch_id': t['source_branch_id'],
          'source_branch_name': t['source_branch_name'],
          'destination_branch_id': t['destination_branch_id'],
          'destination_branch_name': t['destination_branch_name'],
          'lines': 0,
          'value_at_cost': 0,
          'charge': 0,
          'margin': 0,
        },
      );
      final c = _roundEven(cost);
      final price = _roundEven(cost * (10000 + sw.markupBp) / 10000);
      g['lines'] = (g['lines']! as int) + _linesOf(t).length;
      g['value_at_cost'] = (g['value_at_cost']! as int) + c;
      g['charge'] = (g['charge']! as int) + price;
      g['margin'] = (g['margin']! as int) + (price - c);
    }
    return MockResponse.ok(groups.values.toList());
  });
}
