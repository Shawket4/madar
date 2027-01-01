/// The mock backend for Pay-outs (owner, 2026-12-12), behaving like MadarRust
/// `branch_payouts` / `branch_payout_rows`:
///
/// - `GET /reports/branches/{branch_id}/payouts?from&to&granularity`: both
///   ends required (400), and refused past [maxTillSessions] tills with the
///   Tills report's words; `payout_rows` counts what `/rows` holds; the
///   previous period is [payoutPreviousWindow];
/// - `GET /reports/branches/{branch_id}/payouts/rows?from&to[&limit&offset]`
///   (newest first, a stable order): without `limit`, every row and 400 past
///   [maxPayoutRows]; with it, one page of at most [maxPayoutRowsPage],
///   never refused for its size (exports walk it).
///
/// The Tills report's rules, so the two agree to the piastre: the movements
/// of the tills OPENED in the range (the same branch narrowing and the same
/// visibility: `till.read`, colleagues' tills with `till.read.branch`),
/// dated by the till's business date; a correction nets into the pay-out it
/// corrects (its type, item and teller); a corrected pay-out counts in no
/// total. The cash flow is the sessions' own figures (`tillSessionRow`).
/// Weeks start on Saturday. The item's name is read at read time from the
/// org's inventory items when the db has them, else the name the movement
/// was stored with.
library;

import 'package:dashboard_api/mock.dart';

import '../area_seed.dart' show bindReportDb, reportBranchIds;
import 'tills_report_mock.dart'
    show maxTillSessions, tillMovementsTable, tillSessionRow;

/// MadarRust's cap on the rows read: past this the range is refused.
const int maxPayoutRows = 5000;

/// The largest page `/rows` answers with `limit` (`MAX_PAYOUT_ROWS_PAGE`).
const int maxPayoutRowsPage = 2000;

const List<String> _granularities = ['day', 'week', 'month'];

void registerPayoutsMocks(MockServer server, MockDb db) {
  bindReportDb(server, db);

  server.on('GET', '/reports/branches/{branch_id}/payouts', (req) {
    final range = _range(req);
    final granularity = req.q('granularity') ?? 'day';
    if (!_granularities.contains(granularity)) {
      req.badRequest('granularity must be day, week or month');
    }
    final from = range.from;
    final to = range.to;
    if (from == null || to == null) {
      req.badRequest('`from` and `to` are required');
    }
    if (_tills(req, db, from, to).length > maxTillSessions) {
      req.badRequest(
        'More than $maxTillSessions till sessions in this range; narrow '
        '`from`/`to`',
      );
    }
    final current = _payouts(req, db, from, to);
    final window = payoutPreviousWindow(from, to, req.now);
    final previous = _payouts(req, db, window.from, window.to);

    int sum(Iterable<_Payout> ps) => ps.fold<int>(0, (s, p) => s + p.net);
    int count(Iterable<_Payout> ps) => ps.where((p) => !p.corrected).length;

    List<Map<String, Object?>> grouped<K>(
      Iterable<_Payout> ps,
      K Function(_Payout p) keyOf,
      Map<String, Object?> Function(K key, List<_Payout> ps) row,
    ) {
      final groups = <K, List<_Payout>>{};
      for (final p in ps) {
        (groups[keyOf(p)] ??= []).add(p);
      }
      return [for (final e in groups.entries) row(e.key, e.value)];
    }

    int largestFirst(Map<String, Object?> a, Map<String, Object?> b) =>
        (b['amount']! as int).compareTo(a['amount']! as int);

    Map<String, Object?> totalRow(String? type, List<_Payout> ps) => {
      'payout_type': type,
      'amount': sum(ps),
      'count': count(ps),
    };

    final sessions = current.sessions;
    int flow(String field) =>
        sessions.fold<int>(0, (s, r) => s + ((r[field] as int?) ?? 0));
    final net = flow('net_cash_payment');
    final payIns = flow('pay_ins');
    final payOuts = flow('pay_outs');
    final drops = flow('cash_drops');
    final adjustments = flow('cash_adjustments');

    return MockResponse.ok({
      'granularity': granularity,
      'previous_from': window.from.toUtc().toIso8601String(),
      'previous_to': window.to.toUtc().toIso8601String(),
      'payout_rows': current.payouts.length,
      'totals': grouped(current.payouts, (p) => p.type, totalRow)
        ..sort(largestFirst),
      'previous_totals': grouped(previous.payouts, (p) => p.type, totalRow)
        ..sort(largestFirst),
      'trend':
          grouped(
            current.payouts,
            (p) => (_periodStart(p.businessDate, granularity), p.type),
            (k, ps) => {
              'period_start': k.$1,
              'payout_type': k.$2,
              'amount': sum(ps),
              'count': count(ps),
            },
          )..sort(
            (a, b) => '${a['period_start']}'.compareTo('${b['period_start']}'),
          ),
      'by_branch': grouped(
        current.payouts,
        (p) => (p.branchId, p.branchName, p.type),
        (k, ps) => {
          'branch_id': k.$1,
          'branch_name': k.$2,
          'payout_type': k.$3,
          'amount': sum(ps),
          'count': count(ps),
        },
      ),
      'by_teller': grouped(
        current.payouts,
        (p) => (p.tellerId, p.tellerName, p.type),
        (k, ps) => {
          'teller_id': k.$1,
          'teller_name': k.$2,
          'payout_type': k.$3,
          'amount': sum(ps),
          'count': count(ps),
        },
      ),
      'stock_items': grouped(
        current.payouts.where((p) => p.type == 'stock_purchase'),
        (p) => (p.itemId, p.itemName),
        (k, ps) => {
          'item_id': k.$1,
          'item_name': k.$2,
          'amount': sum(ps),
          'count': count(ps),
        },
      )..sort(largestFirst),
      'cash_flow': {
        'tills': sessions.length,
        'net_cash_payment': net,
        'pay_ins': payIns,
        'pay_outs': payOuts,
        'safe_drops': drops,
        'cash_adjustments': adjustments,
        'left_in_drawers': net + payIns - payOuts - drops + adjustments,
      },
    });
  });

  server.on('GET', '/reports/branches/{branch_id}/payouts/rows', (req) {
    final range = _range(req);
    final all = _payouts(req, db, range.from, range.to).payouts;
    final limit = int.tryParse(req.q('limit') ?? '');
    if (limit == null && all.length > maxPayoutRows) {
      req.badRequest(
        'More than $maxPayoutRows pay-outs in this range; narrow `from`/`to`',
      );
    }
    all.sort((a, b) {
      final d = b.createdAt.compareTo(a.createdAt);
      return d != 0 ? d : a.id.compareTo(b.id);
    });
    final offset = limit == null
        ? 0
        : (int.tryParse(req.q('offset') ?? '') ?? 0).clamp(0, all.length);
    final ps = limit == null
        ? all
        : all.sublist(
            offset,
            (offset + limit.clamp(1, maxPayoutRowsPage)).clamp(0, all.length),
          );
    return MockResponse.ok([
      for (final p in ps)
        {
          'id': p.id,
          'till_id': p.tillId,
          'business_date': p.businessDate,
          'created_at': p.createdAt,
          'branch_id': p.branchId,
          'branch_name': p.branchName,
          'branch_code': p.branchCode,
          'teller_id': p.tellerId,
          'teller_name': p.tellerName,
          'amount': p.amount,
          'method': p.method,
          'is_cash': p.method == 'cash',
          'payout_type': p.type,
          'payout_item_id': p.itemId,
          'payout_item_name': p.itemName,
          'note': p.note,
          'corrected': p.corrected,
          'expense_advance': p.expenseAdvance,
        },
    ]);
  });
}

({DateTime? from, DateTime? to}) _range(MockRequest req) {
  req.requireCap('till.read');
  final from = req.qDateTime('from');
  final to = req.qDateTime('to');
  if (from != null && to != null && to.isBefore(from)) {
    req.badRequest('`to` is before `from`');
  }
  return (from: from, to: to);
}

/// One pay-out with the corrections that point at it netted in.
class _Payout {
  _Payout({
    required this.id,
    required this.tillId,
    required this.businessDate,
    required this.createdAt,
    required this.branchId,
    required this.branchName,
    required this.branchCode,
    required this.tellerId,
    required this.tellerName,
    required this.amount,
    required this.net,
    required this.method,
    required this.type,
    required this.itemId,
    required this.itemName,
    required this.note,
    required this.corrected,
    required this.expenseAdvance,
  });

  final String id;
  final String tillId;
  final String businessDate;
  final String createdAt;
  final String branchId;
  final String branchName;
  final String branchCode;
  final String tellerId;
  final String tellerName;

  /// Positive: what left the drawer.
  final int amount;

  /// Positive, net of its corrections (0 once fully reversed).
  final int net;

  /// The way it was paid.
  final String method;
  final String? type;
  final String? itemId;
  final String? itemName;
  final String note;
  final bool corrected;
  final bool expenseAdvance;
}

int _int(Object? v) => v is num ? v.toInt() : 0;

/// The pay-outs of the tills opened in [from]…[to] the caller may see, and
/// those tills' session rows (the cash flow).
({List<_Payout> payouts, List<MockRow> sessions}) _payouts(
  MockRequest req,
  MockDb db,
  DateTime? from,
  DateTime? to,
) {
  final tills = _tills(req, db, from, to);
  final movesByTill = <Object?, List<MockRow>>{};
  for (final m in db[tillMovementsTable].rows) {
    (movesByTill[m['till_id']] ??= []).add(m);
  }
  final ordersByTill = <Object?, List<MockRow>>{};
  for (final o in db['orders'].rows) {
    (ordersByTill[o['till_id']] ??= []).add(o);
  }

  final payouts = <_Payout>[];
  final sessions = <MockRow>[];
  for (final t in tills) {
    final moves = movesByTill[t['id']] ?? const <MockRow>[];
    final session = tillSessionRow(
      db,
      t,
      orders: ordersByTill[t['id']] ?? const [],
      moves: moves,
    );
    sessions.add(session);
    final corrections = <Object?, int>{};
    for (final m in moves) {
      if (m['kind'] == 'correction' && m['corrects_id'] != null) {
        corrections[m['corrects_id']] =
            (corrections[m['corrects_id']] ?? 0) + _int(m['amount']);
      }
    }
    for (final m in moves) {
      if (m['kind'] != 'pay_out') continue;
      final amount = -_int(m['amount']);
      final fix = corrections[m['id']];
      final itemId = m['payout_item_id'] as String?;
      payouts.add(
        _Payout(
          id: '${m['id']}',
          tillId: '${t['id']}',
          businessDate: '${session['business_date']}',
          createdAt: '${m['created_at']}',
          branchId: '${session['branch_id']}',
          branchName: '${session['branch_name']}',
          branchCode: '${session['branch_code']}',
          tellerId: '${m['moved_by'] ?? t['teller_id']}',
          tellerName: '${m['moved_by_name'] ?? t['teller_name'] ?? ''}',
          amount: amount,
          net: amount - (fix ?? 0),
          method: '${m['method'] ?? 'cash'}',
          type: m['payout_type'] as String?,
          itemId: itemId,
          itemName: itemId == null
              ? null
              : _itemName(db, itemId) ?? m['payout_item_name'] as String?,
          note: '${m['note'] ?? ''}',
          corrected: fix != null,
          expenseAdvance:
              m['expense_advance_to'] != null || m['expense_advance'] == true,
        ),
      );
    }
  }
  return (payouts: payouts, sessions: sessions);
}

/// The tills of the scope the caller may see, opened in [from]…[to] (both
/// inclusive, as MadarRust's `TILLS_CTE`).
List<MockRow> _tills(MockRequest req, MockDb db, DateTime? from, DateTime? to) {
  final branches = reportBranchIds(req, req.param('branch_id')).toSet();
  final seesAll = req.persona.can('till.read.branch');
  bool opened(MockRow t) {
    final at = DateTime.tryParse('${t['opened_at']}');
    if (at == null) return false;
    if (from != null && at.isBefore(from)) return false;
    if (to != null && at.isAfter(to)) return false;
    return true;
  }

  return [
    for (final t in db['tills'].rows)
      if (branches.contains(t['branch_id']) &&
          (seesAll || t['teller_id'] == req.persona.userId) &&
          opened(t))
        t,
  ];
}

/// MadarRust `previous_window`, in Cairo (the mock's zone): the same span of
/// the calendar just before [from]…[to]. A run of whole calendar months
/// moves back as many months, anything else as many days. While the period
/// runs ([now] inside it) only its elapsed part is compared: [now]'s wall
/// date and time moved back the same way, never past the previous period's
/// end. Both ends inclusive (the last instant is a microsecond before).
({DateTime from, DateTime to}) payoutPreviousWindow(
  DateTime from,
  DateTime to,
  DateTime now,
) {
  final f = MockClock.wall(from);
  final l = MockClock.wall(to);
  final first = DateTime.utc(f.year, f.month, f.day);
  final last = DateTime.utc(l.year, l.month, l.day);
  final wholeMonths =
      first.day == 1 && last.add(const Duration(days: 1)).day == 1;
  final months =
      (last.year * 12 + last.month) - (first.year * 12 + first.month) + 1;
  final days = last.difference(first).inDays + 1;
  DateTime back(DateTime d) {
    if (!wholeMonths) return d.subtract(Duration(days: days));
    // `add_months`: the same day, or the month's last when it has fewer.
    final month = DateTime.utc(d.year, d.month - months);
    final lastDay = DateTime.utc(month.year, month.month + 1, 0).day;
    return DateTime.utc(
      month.year,
      month.month,
      d.day > lastDay ? lastDay : d.day,
      d.hour,
      d.minute,
      d.second,
    );
  }

  DateTime instant(DateTime wall) => MockClock.fromCairo(
    wall.year,
    wall.month,
    wall.day,
    wall.hour,
    wall.minute,
    wall.second,
  );
  final start = instant(back(first));
  final fullEnd = instant(first);
  var end = fullEnd;
  if (!now.isBefore(from) && now.isBefore(to)) {
    final moved = instant(back(MockClock.wall(now)));
    if (moved.isBefore(fullEnd)) end = moved;
  }
  return (from: start, to: end.subtract(const Duration(microseconds: 1)));
}

/// The org's inventory item's current name, when the db holds the items.
String? _itemName(MockDb db, String id) {
  if (!db.hasTable('org_ingredients')) return null;
  return db['org_ingredients'].find(id)?['name'] as String?;
}

final RegExp _ymd = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

/// The period [ymd] falls in: itself, its week's Saturday, or the 1st.
String _periodStart(String ymd, String granularity) {
  final m = _ymd.firstMatch(ymd);
  if (m == null) return ymd;
  var d = DateTime.utc(
    int.parse(m.group(1)!),
    int.parse(m.group(2)!),
    int.parse(m.group(3)!),
  );
  d = switch (granularity) {
    'week' => d.subtract(Duration(days: (d.weekday - DateTime.saturday) % 7)),
    'month' => DateTime.utc(d.year, d.month),
    _ => d,
  };
  return '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}
