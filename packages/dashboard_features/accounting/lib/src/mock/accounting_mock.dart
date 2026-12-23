/// The accounting area's mock backend: every `/accounting/*` route on the
/// shared [MockServer], over a small in-memory set of books worked out the
/// way the server does: a café's chart (template `eg_fnb_v1`, the accounts it
/// uses), the opening balance, a few posted days of sales and stock on two
/// branches, a posted and a reversed manual entry, one manual draft and one
/// document the poster could not book.
///
/// The reports are computed from the entries, so every figure agrees with
/// every other: the trial balance balances, the P&L net profit is the
/// balance sheet's earnings, the ledger runs to the account's balance.
/// Capabilities are checked as the contract says; errors carry its codes.
library;

import 'package:dashboard_api/mock.dart';

/// Stable ids of the seed.
abstract final class AccountingIds {
  static final String org = SeedIds.sabahOrg;
  static final String heliopolis = SeedIds.heliopolis;
  static final String maadi = SeedIds.maadi;
  static String account(String code) => mockUuid('acc:account:$code');
  static String entry(int n) => mockUuid('acc:entry:$n');
}

/// The chart: (code, template key, English, Arabic, subtype).
const List<(String, String, String, String, String)> _chart = [
  ('1110', 'till_cash', 'Cash in tills', 'النقدية بالأدراج', 'cash'),
  ('1120', 'safe_cash', 'Cash in safe', 'النقدية بالخزنة', 'cash'),
  ('1130', 'bank', 'Bank', 'البنك', 'bank'),
  (
    '1140',
    'card_clearing',
    'Card payments clearing',
    'حساب وسيط مدفوعات البطاقات',
    'clearing',
  ),
  ('1310', 'inventory', 'Inventory', 'المخزون', 'inventory'),
  (
    '1410',
    'vat_input',
    'VAT input',
    'ضريبة القيمة المضافة على المشتريات',
    'vat_input',
  ),
  (
    '2110',
    'ap',
    'Accounts payable (suppliers)',
    'الموردون (ذمم دائنة)',
    'payable',
  ),
  (
    '2210',
    'vat_output',
    'VAT output',
    'ضريبة القيمة المضافة على المبيعات',
    'vat_output',
  ),
  ('3110', 'capital', "Owner's capital", 'رأس المال', 'equity'),
  (
    '3310',
    'opening_balance',
    'Opening balance equity',
    'حقوق ملكية الأرصدة الافتتاحية',
    'opening_balance',
  ),
  (
    '3210',
    'retained_earnings',
    'Retained earnings',
    'الأرباح المحتجزة',
    'retained_earnings',
  ),
  ('4110', 'sales', 'Sales', 'المبيعات', 'sales'),
  ('4120', 'discounts', 'Discounts given', 'الخصومات الممنوحة', 'contra_sales'),
  ('4910', 'other_income', 'Other income', 'إيرادات أخرى', 'other_income'),
  (
    '5110',
    'cogs',
    'Cost of goods sold',
    'تكلفة البضاعة المباعة',
    'cost_of_sales',
  ),
  ('5210', 'waste', 'Waste', 'الهالك', 'cost_of_sales'),
  (
    '6110',
    'salaries',
    'Salaries and wages',
    'الرواتب والأجور',
    'operating_expense',
  ),
  ('6210', 'rent', 'Rent', 'الإيجار', 'operating_expense'),
  ('6310', 'utilities', 'Utilities', 'المرافق', 'operating_expense'),
  ('6410', 'marketing', 'Marketing', 'التسويق', 'operating_expense'),
  (
    '7110',
    'cash_over_short',
    'Cash over and short',
    'عجز وزيادة النقدية',
    'other_expense',
  ),
];

String _typeOf(String subtype) => switch (subtype) {
  'cash' ||
  'bank' ||
  'clearing' ||
  'receivable' ||
  'inventory' ||
  'vat_input' ||
  'current_asset' ||
  'fixed_asset' => 'asset',
  'payable' ||
  'grni' ||
  'vat_output' ||
  'current_liability' ||
  'long_term_liability' => 'liability',
  'equity' || 'retained_earnings' || 'opening_balance' => 'equity',
  'sales' || 'contra_sales' || 'other_income' => 'income',
  _ => 'expense',
};

bool _debitNormal(String type) => type == 'asset' || type == 'expense';

class _Acc {
  _Acc(
    this.id,
    this.code,
    this.templateKey,
    this.nameEn,
    this.nameAr,
    this.subtype,
  );

  final String id;
  String code;
  final String? templateKey;
  String nameEn;
  String nameAr;
  String subtype;
  bool active = true;
  String get type => _typeOf(subtype);
}

class _Line {
  _Line(this.code, this.debit, this.credit, {this.branch, this.label});

  final String code;
  final int debit;
  final int credit;
  final String? branch;
  final String? label;
}

class _Entry {
  _Entry({
    required this.id,
    required this.date,
    required this.kind,
    required this.status,
    required this.lines,
    this.sourceType,
    this.sourceRef,
    this.branch,
    this.memo,
    this.eventDate,
  });

  final String id;
  int? number;
  String date;
  String? eventDate;
  String kind;
  String status;
  String? sourceType;
  String? sourceRef;
  String? branch;
  String? memo;
  String? reversesId;
  String? reversedById;
  List<_Line> lines;
  String createdAt = '';
  String? postedAt;

  String? get ref => number == null ? null : 'JE-$number';
  int get total => lines.fold(0, (n, l) => n + l.debit);
  bool get counts => status == 'posted' || status == 'reversed';
}

class _Books {
  _Books(this.db) {
    final now = db.clock.now;
    String day(int back) =>
        _ymd(DateTime.utc(now.year, now.month, now.day - back));
    today = day(0);
    postedThrough = day(1);
    for (final c in _chart) {
      accounts.add(
        _Acc(AccountingIds.account(c.$1), c.$1, c.$2, c.$3, c.$4, c.$5),
      );
    }
    final h = AccountingIds.heliopolis;
    final m = AccountingIds.maadi;
    _add(
      '2025-11-30',
      'opening',
      'posted',
      [
        _Line('1130', 80000_00, 0),
        _Line('1310', 20000_00, 0),
        _Line('3110', 0, 100000_00),
      ],
      memo: 'Opening balances',
      sourceType: 'manual',
    );
    _day('2025-12-15', 60000_00, h, 'Dec');
    for (var i = 0; i < 5; i++) {
      _day(day(5 - i), 4560_00 + i * 500_00, h, null);
    }
    _day(day(1), 2100_00, m, null);
    _add(
      day(4),
      'manual',
      'posted',
      [_Line('6210', 12000_00, 0, branch: h), _Line('1130', 0, 12000_00)],
      memo: 'October rent',
      sourceType: 'manual',
    );
    final marketing = _add(
      day(3),
      'manual',
      'posted',
      [_Line('6410', 800_00, 0), _Line('1130', 0, 800_00)],
      memo: 'Flyers',
      sourceType: 'manual',
    );
    final back = _add(
      day(2),
      'reversal',
      'posted',
      [_Line('1130', 800_00, 0), _Line('6410', 0, 800_00)],
      memo: 'Wrong month',
      sourceType: 'manual',
    );
    back.reversesId = marketing.id;
    marketing
      ..reversedById = back.id
      ..status = 'reversed';
    _add(
      day(1),
      'manual',
      'draft',
      [_Line('6310', 1500_00, 0), _Line('1130', 0, 1500_00)],
      memo: 'Electricity',
      sourceType: 'manual',
    );
  }

  final MockDb db;
  final List<_Acc> accounts = [];
  final List<_Entry> entries = [];
  late final String today;
  late final String postedThrough;
  String? startDate = '2025-12-01';
  String? lockDate;
  int fiscalMonth = 1;
  int _nextNumber = 1;
  int _seq = 100;
  // (role, ref) -> account code
  final Map<(String, String), String?> mapping = {
    ('tender', 'cash'): '1110',
    ('tender', 'card'): '1140',
    ('till_cash', ''): '1110',
    ('inventory', ''): '1310',
    ('vat_output', ''): '2210',
    ('sales', ''): '4110',
    ('cogs', ''): '5110',
    ('ap', ''): '2110',
    ('expense', 'Packaging'): null,
  };
  List<Map<String, Object?>> unposted = [];

  static String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String branchName(String id) =>
      id == AccountingIds.maadi ? 'Maadi' : 'Heliopolis';

  _Acc byCode(String code) => accounts.firstWhere((a) => a.code == code);
  _Acc? byId(String id) => accounts.where((a) => a.id == id).firstOrNull;

  _Entry _add(
    String date,
    String kind,
    String status,
    List<_Line> lines, {
    String? memo,
    String? sourceType,
    String? sourceRef,
    String? branch,
  }) {
    final e = _Entry(
      id: AccountingIds.entry(entries.length + 1),
      date: date,
      kind: kind,
      status: status,
      lines: lines,
      memo: memo,
      sourceType: sourceType,
      sourceRef: sourceRef,
      branch: branch,
      eventDate: date,
    )..createdAt = db.nowIso;
    if (status == 'posted') {
      e.number = _nextNumber++;
      e.postedAt = db.nowIso;
    }
    entries.add(e);
    return e;
  }

  /// A sales day and its stock day at [branch]: [total] takes 60% cash and
  /// 40% card, VAT is 14% inside it, the cost is 30% of the sales.
  void _day(String date, int total, String branch, String? tag) {
    final vat = (total * 14 / 114).round();
    final sales = total - vat;
    final cash = (total * 0.6).round();
    final cogs = (sales * 0.3).round();
    final name = branchName(branch);
    _add(
      date,
      'original',
      'posted',
      [
        _Line('1110', cash, 0, branch: branch),
        _Line('1140', total - cash, 0, branch: branch),
        _Line('2210', 0, vat, branch: branch),
        _Line('4110', 0, sales, branch: branch),
      ],
      memo: 'Sales · $name · $date',
      sourceType: 'pos_day',
      sourceRef: 'SALES-$name-$date',
      branch: branch,
    );
    _add(
      date,
      'original',
      'posted',
      [
        _Line('5110', cogs, 0, branch: branch),
        _Line('1310', 0, cogs, branch: branch),
      ],
      memo: 'Stock · $name · $date',
      sourceType: 'stock_day',
      sourceRef: 'STOCK-$name-$date',
      branch: branch,
    );
  }

  String newId() => mockUuid('acc:new:${++_seq}');

  // ── Figures ─────────────────────────────────────────────────────────────

  /// Counted lines (posted or reversed entries) of [filter] in the period
  /// (null bounds are open), restricted to [branch] when given.
  Iterable<(_Entry, _Line)> lines({
    String? from,
    String? to,
    String? branch,
    String? code,
  }) sync* {
    for (final e in entries) {
      if (!e.counts) continue;
      if (from != null && e.date.compareTo(from) < 0) continue;
      if (to != null && e.date.compareTo(to) > 0) continue;
      for (final l in e.lines) {
        if (branch != null && l.branch != branch) continue;
        if (code != null && l.code != code) continue;
        yield (e, l);
      }
    }
  }

  /// Debit minus credit of an account over a period.
  int net(String code, {String? from, String? to, String? branch}) => lines(
    from: from,
    to: to,
    branch: branch,
    code: code,
  ).fold(0, (n, x) => n + x.$2.debit - x.$2.credit);

  /// Signed by the account's normal side.
  int signed(_Acc a, int debitMinusCredit) =>
      _debitNormal(a.type) ? debitMinusCredit : -debitMinusCredit;

  String dayBefore(String d) {
    final p = DateTime.utc(
      int.parse(d.substring(0, 4)),
      int.parse(d.substring(5, 7)),
      int.parse(d.substring(8, 10)),
    );
    return _ymd(p.subtract(const Duration(days: 1)));
  }

  /// Profit of the P&L accounts over a period.
  ({int netSales, int cos, int opex, int otherIncome, int otherExpense}) pl({
    String? from,
    String? to,
    String? branch,
  }) {
    var sales = 0, cos = 0, opex = 0, oi = 0, oe = 0;
    for (final a in accounts) {
      final n = net(a.code, from: from, to: to, branch: branch);
      switch (a.subtype) {
        case 'sales' || 'contra_sales':
          sales += -n;
        case 'cost_of_sales':
          cos += n;
        case 'operating_expense':
          opex += n;
        case 'other_income':
          oi += -n;
        case 'other_expense':
          oe += n;
      }
    }
    return (
      netSales: sales,
      cos: cos,
      opex: opex,
      otherIncome: oi,
      otherExpense: oe,
    );
  }

  int profit(
    ({int netSales, int cos, int opex, int otherIncome, int otherExpense}) p,
  ) => p.netSales - p.cos - p.opex + p.otherIncome - p.otherExpense;

  // ── JSON views ──────────────────────────────────────────────────────────

  Map<String, Object?> settingsJson() => {
    'org_id': AccountingIds.org,
    'set_up': startDate != null,
    'start_date': startDate,
    'lock_date': lockDate,
    'fiscal_year_start_month': fiscalMonth,
    'template': 'eg_fnb_v1',
    'posted_through': startDate == null ? null : postedThrough,
    'last_run_at': db.nowIso,
    'unposted_count': unposted.length,
    'entries_count': entries.where((e) => e.counts).length,
    'last_error': null,
  };

  Map<String, Object?> accountJson(_Acc a) {
    final used = lines(code: a.code).isNotEmpty;
    return {
      'id': a.id,
      'org_id': AccountingIds.org,
      'code': a.code,
      'name_en': a.nameEn,
      'name_ar': a.nameAr,
      'name': a.nameEn,
      'type': a.type,
      'subtype': a.subtype,
      'parent_id': null,
      'template_key': a.templateKey,
      'is_active': a.active,
      'used': used,
      'mapped_roles': [
        for (final e in mapping.entries)
          if (e.value == a.code) e.key.$1,
      ],
      'balance': signed(a, net(a.code)),
    };
  }

  Map<String, Object?> lineJson(_Entry e, int i) {
    final l = e.lines[i];
    final a = byCode(l.code);
    return {
      'id': mockUuid('acc:line:${e.id}:$i'),
      'position': i,
      'account_id': a.id,
      'account_code': a.code,
      'account_name': a.nameEn,
      'debit': l.debit,
      'credit': l.credit,
      'branch_id': l.branch,
      'branch_name': l.branch == null ? null : branchName(l.branch!),
      'label': l.label,
    };
  }

  Map<String, Object?> entryJson(_Entry e, {bool withLines = true}) {
    String? refOf(String? id) {
      if (id == null) return null;
      return entries.firstWhere((x) => x.id == id).ref;
    }

    return {
      'id': e.id,
      'org_id': AccountingIds.org,
      'number': e.number,
      'ref': e.ref,
      'date': e.date,
      'event_date': e.eventDate,
      'kind': e.kind,
      'status': e.status,
      'source_type': e.sourceType,
      'source_id': null,
      'source_version': null,
      'source_ref': e.sourceRef,
      'branch_id': e.branch,
      'branch_name': e.branch == null ? null : branchName(e.branch!),
      'memo': e.memo,
      'reverses_id': e.reversesId,
      'reverses_ref': refOf(e.reversesId),
      'reversed_by_id': e.reversedById,
      'reversed_by_ref': refOf(e.reversedById),
      'total': e.total,
      'lines': withLines
          ? [for (var i = 0; i < e.lines.length; i++) lineJson(e, i)]
          : <Object?>[],
      'created_at': e.createdAt,
      'created_by': 'mock',
      'created_by_name': 'Omar Said',
      'posted_at': e.postedAt,
      'posted_by': e.postedAt == null ? null : 'mock',
      'posted_by_name': e.postedAt == null ? null : 'Omar Said',
    };
  }

  /// The side-by-side figures of a debit-minus-credit net.
  (int, int) sides(int n) => n >= 0 ? (n, 0) : (0, -n);
}

void registerAccountingRoutes(MockServer server, MockDb db) {
  final b = _Books(db);
  const org = '/accounting/orgs/{org_id}';

  void read(MockRequest req) => req.requireCap('accounting.read');
  void reports(MockRequest req) => req.requireCap('accounting.reports.read');
  void settingsEdit(MockRequest req) =>
      req.requireCap('accounting.settings.edit');

  Never coded(int status, String words, String code, [Object? vars]) =>
      throw MockHttpError(
        MockResponse.error(status, words, code: code, vars: vars),
      );

  server.on('GET', '$org/settings', (req) {
    read(req);
    return MockResponse.ok(b.settingsJson());
  });

  server.on('PUT', '$org/settings', (req) {
    settingsEdit(req);
    final j = req.json;
    if (j.containsKey('start_date')) b.startDate = j['start_date'] as String?;
    if (j.containsKey('lock_date')) {
      final lock = j['lock_date'] as String?;
      if (lock != null && lock.compareTo(b.today) >= 0) {
        coded(400, 'Lock date in the future', 'ACC_LOCK_IN_FUTURE');
      }
      b.lockDate = lock;
    }
    if (j['fiscal_year_start_month'] != null) {
      b.fiscalMonth = (j['fiscal_year_start_month']! as num).toInt();
    }
    return MockResponse.ok(b.settingsJson());
  });

  server.on('GET', '$org/accounts', (req) {
    read(req);
    final archived = req.qBool('include_archived') ?? false;
    return MockResponse.ok([
      for (final a in b.accounts)
        if (archived || a.active) b.accountJson(a),
    ]);
  });

  server.on('POST', '$org/accounts', (req) {
    settingsEdit(req);
    final j = req.json;
    final code = j['code']! as String;
    if (b.accounts.any((a) => a.code == code)) {
      coded(409, 'Code taken', 'ACC_CODE_TAKEN');
    }
    final a = _Acc(
      b.newId(),
      code,
      null,
      j['name_en']! as String,
      j['name_ar']! as String,
      j['subtype']! as String,
    );
    b.accounts.add(a);
    return MockResponse.created(b.accountJson(a));
  });

  server.on('PATCH', '/accounting/accounts/{id}', (req) {
    settingsEdit(req);
    final a = b.byId(req.param('id'));
    if (a == null) req.notFound('Account not found');
    final j = req.json;
    final used = b.lines(code: a.code).isNotEmpty;
    if (j['code'] != null && j['code'] != a.code) {
      if (b.accounts.any((x) => x.code == j['code'])) {
        coded(409, 'Code taken', 'ACC_CODE_TAKEN');
      }
      if (used) coded(409, 'Account used', 'ACC_ACCOUNT_USED');
      a.code = j['code']! as String;
    }
    if (j['name_en'] != null) a.nameEn = j['name_en']! as String;
    if (j['name_ar'] != null) a.nameAr = j['name_ar']! as String;
    if (j['subtype'] != null && j['subtype'] != a.subtype) {
      if (used) coded(409, 'Account used', 'ACC_ACCOUNT_USED');
      a.subtype = j['subtype']! as String;
    }
    if (j['is_active'] != null) {
      final on = j['is_active']! as bool;
      if (!on && b.mapping.values.contains(a.code)) {
        coded(409, 'Account mapped', 'ACC_ACCOUNT_MAPPED');
      }
      a.active = on;
    }
    return MockResponse.ok(b.accountJson(a));
  });

  server.on('DELETE', '/accounting/accounts/{id}', (req) {
    settingsEdit(req);
    final a = b.byId(req.param('id'));
    if (a == null) req.notFound('Account not found');
    if (b.lines(code: a.code).isNotEmpty) {
      coded(409, 'Account used', 'ACC_ACCOUNT_USED');
    }
    b.accounts.remove(a);
    return MockResponse.empty();
  });

  // ── Mapping ───────────────────────────────────────────────────────────────

  const allowedBy = <String, List<String>>{
    'tender': ['cash', 'bank', 'clearing', 'receivable'],
    'till_cash': ['cash'],
    'inventory': ['inventory'],
    'vat_output': ['vat_output'],
    'sales': ['sales'],
    'cogs': ['cost_of_sales'],
    'ap': ['payable'],
    'expense': ['operating_expense', 'cost_of_sales'],
  };

  Map<String, Object?> mappingJson() => {
    'rows': [
      for (final e in b.mapping.entries)
        {
          'role': e.key.$1,
          'ref': e.key.$2,
          'ref_label': e.key.$2.isEmpty ? e.key.$1 : e.key.$2,
          'account_id': e.value == null ? null : b.byCode(e.value!).id,
          'default_account_id': null,
          'allowed': allowedBy[e.key.$1] ?? <String>[],
          'required': e.value == null || e.key.$1 == 'tender',
        },
    ],
  };

  server.on('GET', '$org/mapping', (req) {
    read(req);
    return MockResponse.ok(mappingJson());
  });

  server.on('PUT', '$org/mapping', (req) {
    settingsEdit(req);
    for (final r
        in (req.json['rows'] as List? ?? const [])
            .cast<Map<String, Object?>>()) {
      final key = (r['role']! as String, r['ref']! as String);
      final id = r['account_id'] as String?;
      if (id == null) {
        b.mapping[key] = null;
        continue;
      }
      final a = b.byId(id);
      if (a == null) req.notFound('Account not found');
      if (!(allowedBy[key.$1] ?? const <String>[]).contains(a.subtype)) {
        coded(400, 'Account kind does not fit', 'ACC_MAPPING_TYPE', {
          'role': key.$1,
          'ref': key.$2,
        });
      }
      if (!a.active) coded(409, 'Archived', 'ACC_ACCOUNT_ARCHIVED');
      b.mapping[key] = a.code;
    }
    return MockResponse.ok(mappingJson());
  });

  // ── Entries ───────────────────────────────────────────────────────────────

  server.on('GET', '$org/entries', (req) {
    read(req);
    final from = req.q('from'), to = req.q('to');
    final q = req.q('q')?.toLowerCase();
    final account = req.q('account_id');
    final rows =
        [
          for (final e in b.entries)
            if ((from == null || e.date.compareTo(from) >= 0) &&
                (to == null || e.date.compareTo(to) <= 0) &&
                (req.q('source_type') == null ||
                    e.sourceType == req.q('source_type')) &&
                (req.q('kind') == null || e.kind == req.q('kind')) &&
                (req.q('status') == null || e.status == req.q('status')) &&
                (req.q('branch_id') == null ||
                    e.branch == req.q('branch_id') ||
                    e.lines.any((l) => l.branch == req.q('branch_id'))) &&
                (account == null ||
                    e.lines.any((l) => b.byCode(l.code).id == account)) &&
                (q == null ||
                    '${e.ref ?? ''} ${e.memo ?? ''} ${e.sourceRef ?? ''}'
                        .toLowerCase()
                        .contains(q)))
              e,
        ]..sort((x, y) {
          final c = y.date.compareTo(x.date);
          return c != 0
              ? c
              : (y.number ?? 1 << 30).compareTo(x.number ?? 1 << 30);
        });
    final limit = (req.qInt('limit') ?? 50).clamp(1, 500);
    final offset = req.qInt('offset') ?? 0;
    return MockResponse.ok({
      'items': [
        for (final e in rows.skip(offset).take(limit))
          b.entryJson(e, withLines: false),
      ],
      'total': rows.length,
    });
  });

  List<_Line> parseLines(
    MockRequest req,
    List<Object?> raw, {
    required bool posting,
  }) {
    final lines = <_Line>[];
    for (final r in raw.cast<Map<String, Object?>>()) {
      final d = (r['debit'] as num?)?.toInt() ?? 0;
      final c = (r['credit'] as num?)?.toInt() ?? 0;
      if (d > 0 && c > 0) coded(400, 'Both sides', 'ACC_LINE_BOTH_SIDES');
      if (d == 0 && c == 0) coded(400, 'Empty line', 'ACC_LINE_EMPTY');
      final a = b.byId(r['account_id']! as String);
      if (a == null) req.notFound('Account not found');
      if (!a.active) coded(409, 'Archived', 'ACC_ACCOUNT_ARCHIVED');
      lines.add(
        _Line(
          a.code,
          d,
          c,
          branch: r['branch_id'] as String?,
          label: r['label'] as String?,
        ),
      );
    }
    if (lines.length < 2) coded(400, 'Needs two lines', 'ACC_ENTRY_EMPTY');
    final debit = lines.fold(0, (n, l) => n + l.debit);
    final credit = lines.fold(0, (n, l) => n + l.credit);
    if (posting && debit != credit) {
      coded(400, 'Unbalanced', 'ACC_UNBALANCED', {
        'debit': debit,
        'credit': credit,
      });
    }
    return lines;
  }

  void checkDate(String date) {
    if (b.startDate != null &&
        date.compareTo(b.startDate!) < 0 &&
        date.compareTo(b.dayBefore(b.startDate!)) < 0) {
      coded(400, 'Before start', 'ACC_BEFORE_START');
    }
    final lock = b.lockDate;
    if (lock != null && date.compareTo(lock) <= 0) {
      coded(409, 'Locked', 'ACC_DATE_LOCKED', {'lock_date': lock});
    }
  }

  void post(_Entry e) {
    final debit = e.lines.fold(0, (n, l) => n + l.debit);
    final credit = e.lines.fold(0, (n, l) => n + l.credit);
    if (debit != credit) {
      coded(400, 'Unbalanced', 'ACC_UNBALANCED', {
        'debit': debit,
        'credit': credit,
      });
    }
    checkDate(e.date);
    e
      ..status = 'posted'
      ..number = b._nextNumber++
      ..postedAt = db.nowIso;
  }

  server.on('POST', '$org/entries', (req) {
    req.requireCap('accounting.entries.create');
    final j = req.json;
    final wantsPost = j['post'] == true;
    if (wantsPost) req.requireCap('accounting.entries.post');
    if (b.startDate == null) coded(409, 'Not set up', 'ACC_NOT_SET_UP');
    final date = j['date']! as String;
    checkDate(date);
    final lines = parseLines(
      req,
      (j['lines'] as List?) ?? const [],
      posting: wantsPost,
    );
    final e = _Entry(
      id: b.newId(),
      date: date,
      kind: (j['kind'] as String?) ?? 'manual',
      status: 'draft',
      lines: lines,
      memo: j['memo'] as String?,
      sourceType: 'manual',
      eventDate: date,
    )..createdAt = db.nowIso;
    b.entries.add(e);
    if (wantsPost) post(e);
    return MockResponse.created(b.entryJson(e));
  });

  _Entry entryOf(MockRequest req) {
    final e = b.entries.where((x) => x.id == req.param('id')).firstOrNull;
    if (e == null) req.notFound('Entry not found');
    return e;
  }

  server.on('GET', '/accounting/entries/{id}', (req) {
    read(req);
    return MockResponse.ok(b.entryJson(entryOf(req)));
  });

  server.on('PATCH', '/accounting/entries/{id}', (req) {
    req.requireCap('accounting.entries.create');
    final e = entryOf(req);
    if (e.status != 'draft') coded(409, 'Not a draft', 'ACC_ENTRY_NOT_DRAFT');
    final j = req.json;
    if (j['date'] != null) {
      checkDate(j['date']! as String);
      e
        ..date = j['date']! as String
        ..eventDate = j['date']! as String;
    }
    if (j.containsKey('memo')) e.memo = j['memo'] as String?;
    if (j['lines'] != null) {
      e.lines = parseLines(req, j['lines']! as List, posting: false);
    }
    return MockResponse.ok(b.entryJson(e));
  });

  server.on('DELETE', '/accounting/entries/{id}', (req) {
    req.requireCap('accounting.entries.create');
    final e = entryOf(req);
    if (e.status != 'draft') coded(409, 'Not a draft', 'ACC_ENTRY_NOT_DRAFT');
    b.entries.remove(e);
    return MockResponse.empty();
  });

  server.on('POST', '/accounting/entries/{id}/post', (req) {
    req.requireCap('accounting.entries.post');
    final e = entryOf(req);
    if (e.status != 'draft') coded(409, 'Not a draft', 'ACC_ENTRY_NOT_DRAFT');
    post(e);
    return MockResponse.ok(b.entryJson(e));
  });

  server.on('POST', '/accounting/entries/{id}/reverse', (req) {
    req.requireCap('accounting.entries.post');
    final e = entryOf(req);
    if (e.sourceType != null && e.sourceType != 'manual') {
      coded(409, 'From a document', 'ACC_ENTRY_AUTOMATIC');
    }
    if (e.status == 'reversed' || e.reversedById != null) {
      coded(409, 'Already reversed', 'ACC_ALREADY_REVERSED');
    }
    final date = (req.json['date'] as String?) ?? b.today;
    checkDate(date);
    final back =
        _Entry(
            id: b.newId(),
            date: date,
            kind: 'reversal',
            status: 'posted',
            lines: [
              for (final l in e.lines)
                _Line(
                  l.code,
                  l.credit,
                  l.debit,
                  branch: l.branch,
                  label: l.label,
                ),
            ],
            memo: req.json['reason'] as String?,
            sourceType: 'manual',
            eventDate: date,
          )
          ..createdAt = db.nowIso
          ..number = b._nextNumber++
          ..postedAt = db.nowIso
          ..reversesId = e.id;
    b.entries.add(back);
    e
      ..status = 'reversed'
      ..reversedById = back.id;
    return MockResponse.ok(b.entryJson(back));
  });

  server.on('GET', '$org/unposted', (req) {
    read(req);
    return MockResponse.ok(b.unposted);
  });

  server.on('POST', '$org/post-now', (req) {
    settingsEdit(req);
    if (b.startDate == null) coded(409, 'Not set up', 'ACC_NOT_SET_UP');
    final left = b.unposted.length;
    return MockResponse.ok({
      'entries_posted': 0,
      'unposted': left,
      'through': b.postedThrough,
      'took_ms': 42,
    });
  });

  b.unposted = [
    {
      'source_type': 'supplier_doc',
      'source_id': mockUuid('acc:unposted:1'),
      'source_ref': 'BILL-7',
      'branch_id': AccountingIds.heliopolis,
      'branch_name': 'Heliopolis',
      'business_date': b.postedThrough,
      'reason_code': 'ACC_MAPPING_MISSING',
      'reason_vars': {'role': 'expense', 'ref': 'Packaging'},
      'first_seen_at': db.nowIso,
      'last_checked_at': db.nowIso,
      'attempts': 3,
    },
  ];

  // ── Reports ───────────────────────────────────────────────────────────────

  server.on('GET', '$org/reports/trial-balance', (req) {
    reports(req);
    final from = req.q('from')!, to = req.q('to')!, br = req.q('branch_id');
    final rows = <Map<String, Object?>>[];
    final t = List<int>.filled(6, 0);
    for (final a in b.accounts) {
      final opening = b.net(a.code, to: b.dayBefore(from), branch: br);
      final pd = b
          .lines(from: from, to: to, branch: br, code: a.code)
          .fold(0, (n, x) => n + x.$2.debit);
      final pc = b
          .lines(from: from, to: to, branch: br, code: a.code)
          .fold(0, (n, x) => n + x.$2.credit);
      final (od, oc) = b.sides(opening);
      final (cd, cc) = b.sides(opening + pd - pc);
      if (od + oc + pd + pc + cd + cc == 0) continue;
      for (final (i, v) in [od, oc, pd, pc, cd, cc].indexed) {
        t[i] += v;
      }
      rows.add({
        'account_id': a.id,
        'code': a.code,
        'name': a.nameEn,
        'type': a.type,
        'subtype': a.subtype,
        'opening_debit': od,
        'opening_credit': oc,
        'period_debit': pd,
        'period_credit': pc,
        'closing_debit': cd,
        'closing_credit': cc,
      });
    }
    return MockResponse.ok({
      'from': from,
      'to': to,
      'branch_id': br,
      'rows': rows,
      'totals': {
        'opening_debit': t[0],
        'opening_credit': t[1],
        'period_debit': t[2],
        'period_credit': t[3],
        'closing_debit': t[4],
        'closing_credit': t[5],
      },
      'posted_through': b.postedThrough,
    });
  });

  server.on('GET', '$org/reports/profit-loss', (req) {
    reports(req);
    final from = req.q('from')!, to = req.q('to')!, br = req.q('branch_id');
    final cf = req.q('compare_from'), ct = req.q('compare_to');
    final split = req.qBool('by_branch') ?? false;
    final comparing = cf != null && ct != null;
    final branchIds = [
      if (split)
        for (final id in {
          for (final x in b.lines(from: from, to: to)) x.$2.branch,
        }.whereType<String>())
          id,
    ]..sort();

    Map<String, Object?> section(
      String key,
      List<String> subtypes,
      bool creditNormal,
    ) {
      final rows = <Map<String, Object?>>[];
      var total = 0, ctotal = 0;
      for (final a in b.accounts.where((a) => subtypes.contains(a.subtype))) {
        int amt(String? f, String? t2, [String? branch]) {
          final n = b.net(a.code, from: f, to: t2, branch: branch ?? br);
          return creditNormal ? -n : n;
        }

        final v = amt(from, to);
        final cv = comparing ? amt(cf, ct) : 0;
        if (v == 0 && cv == 0) continue;
        total += v;
        ctotal += cv;
        rows.add({
          'account_id': a.id,
          'code': a.code,
          'name': a.nameEn,
          'amount': v,
          if (comparing) 'compare_amount': cv,
          if (split)
            'by_branch': [
              for (final id in branchIds)
                {
                  'branch_id': id,
                  'branch_name': b.branchName(id),
                  'amount': amt(from, to, id),
                },
            ],
        });
      }
      return {
        'key': key,
        'rows': rows,
        'total': total,
        if (comparing) 'compare_total': ctotal,
      };
    }

    final p = b.pl(from: from, to: to, branch: br);
    final cp = comparing ? b.pl(from: cf, to: ct, branch: br) : null;
    int gross(
      ({int netSales, int cos, int opex, int otherIncome, int otherExpense}) x,
    ) => x.netSales - x.cos;
    int oper(
      ({int netSales, int cos, int opex, int otherIncome, int otherExpense}) x,
    ) => x.netSales - x.cos - x.opex;
    return MockResponse.ok({
      'from': from,
      'to': to,
      'compare_from': cf,
      'compare_to': ct,
      'branch_id': br,
      'sections': [
        section('revenue', ['sales', 'contra_sales'], true),
        section('cost_of_sales', ['cost_of_sales'], false),
        section('operating_expenses', ['operating_expense'], false),
        section('other_income', ['other_income'], true),
        section('other_expenses', ['other_expense'], false),
      ],
      'net_sales': p.netSales,
      'gross_profit': gross(p),
      'operating_profit': oper(p),
      'net_profit': b.profit(p),
      if (cp != null) ...{
        'compare_net_sales': cp.netSales,
        'compare_gross_profit': gross(cp),
        'compare_operating_profit': oper(cp),
        'compare_net_profit': b.profit(cp),
      },
      if (split)
        'branches': [
          for (final id in branchIds)
            {'branch_id': id, 'branch_name': b.branchName(id)},
        ],
      'posted_through': b.postedThrough,
    });
  });

  server.on('GET', '$org/reports/balance-sheet', (req) {
    reports(req);
    final asOf = req.q('as_of')!, br = req.q('branch_id');
    final yearStart = '${asOf.substring(0, 4)}-01-01';
    final current = b.profit(b.pl(from: yearStart, to: asOf, branch: br));
    final prior = b.profit(b.pl(to: b.dayBefore(yearStart), branch: br));
    List<Map<String, Object?>> rowsOf(String type) => [
      for (final a in b.accounts.where((a) => a.type == type))
        if (b.net(a.code, to: asOf, branch: br) != 0)
          {
            'account_id': a.id,
            'code': a.code,
            'name': a.nameEn,
            'amount': b.signed(a, b.net(a.code, to: asOf, branch: br)),
          },
    ];
    int sum(List<Map<String, Object?>> r) =>
        r.fold(0, (n, x) => n + (x['amount']! as int));
    final assets = rowsOf('asset');
    final liabilities = rowsOf('liability');
    final equity = rowsOf('equity');
    final totalEquity = sum(equity) + current + prior;
    return MockResponse.ok({
      'as_of': asOf,
      'branch_id': br,
      'assets': assets,
      'total_assets': sum(assets),
      'liabilities': liabilities,
      'total_liabilities': sum(liabilities),
      // The server lists its two earnings lines inside `equity` (no account).
      'equity': [
        ...equity,
        {'name': 'Current year earnings', 'amount': current},
        {'name': 'Prior years earnings', 'amount': prior},
      ],
      'current_year_earnings': current,
      'prior_years_earnings': prior,
      'total_equity': totalEquity,
      'total_liabilities_and_equity': sum(liabilities) + totalEquity,
      'balanced': sum(assets) == sum(liabilities) + totalEquity,
      'posted_through': b.postedThrough,
    });
  });

  server.on('GET', '$org/reports/vat', (req) {
    reports(req);
    final from = req.q('from')!, to = req.q('to')!, br = req.q('branch_id');
    final months = <String, (int, int)>{};
    for (final (e, l) in b.lines(from: from, to: to, branch: br)) {
      final m = e.date.substring(0, 7);
      final (o, i) = months[m] ?? (0, 0);
      if (l.code == '2210') months[m] = (o + l.credit - l.debit, i);
      if (l.code == '1410') months[m] = (o, i + l.debit - l.credit);
    }
    final keys = months.keys.toList()..sort();
    var out = 0, inp = 0;
    final rows = <Map<String, Object?>>[];
    for (final m in keys) {
      final (o, i) = months[m]!;
      out += o;
      inp += i;
      rows.add({'month': m, 'output_vat': o, 'input_vat': i, 'net_due': o - i});
    }
    return MockResponse.ok({
      'from': from,
      'to': to,
      'branch_id': br,
      'months': rows,
      'output_vat': out,
      'input_vat': inp,
      'net_due': out - inp,
    });
  });

  List<Map<String, Object?>> ledgerLines(
    _Acc a,
    String from,
    String to,
    String? br,
    int opening,
  ) {
    var run = opening;
    final rows = <Map<String, Object?>>[];
    final all = b.lines(from: from, to: to, branch: br, code: a.code).toList()
      ..sort((x, y) => x.$1.date.compareTo(y.$1.date));
    for (final (e, l) in all) {
      run += b.signed(a, l.debit - l.credit);
      rows.add({
        'entry_id': e.id,
        'entry_ref': e.ref,
        'date': e.date,
        'kind': e.kind,
        'source_type': e.sourceType,
        'source_ref': e.sourceRef,
        'memo': e.memo,
        'label': l.label,
        'branch_name': l.branch == null ? null : b.branchName(l.branch!),
        'supplier_name': null,
        'debit': l.debit,
        'credit': l.credit,
        'balance': run,
      });
    }
    return rows;
  }

  server.on('GET', '$org/reports/general-ledger', (req) {
    reports(req);
    final a = b.byId(req.q('account_id') ?? '');
    if (a == null) req.notFound('Account not found');
    final from = req.q('from')!, to = req.q('to')!, br = req.q('branch_id');
    final opening = b.signed(
      a,
      b.net(a.code, to: b.dayBefore(from), branch: br),
    );
    final rows = ledgerLines(a, from, to, br, opening);
    final td = rows.fold(0, (n, r) => n + (r['debit']! as int));
    final tc = rows.fold(0, (n, r) => n + (r['credit']! as int));
    return MockResponse.ok({
      'account': b.accountJson(a),
      'from': from,
      'to': to,
      'opening_balance': opening,
      'lines': rows,
      'total_debit': td,
      'total_credit': tc,
      'closing_balance': rows.isEmpty ? opening : rows.last['balance'],
    });
  });

  server.on('GET', '$org/export/journal', (req) {
    reports(req);
    final from = req.q('from')!, to = req.q('to')!, br = req.q('branch_id');
    final rows = <Map<String, Object?>>[];
    for (final e in b.entries.where(
      (e) =>
          e.counts && e.date.compareTo(from) >= 0 && e.date.compareTo(to) <= 0,
    )) {
      for (final l in e.lines) {
        if (br != null && l.branch != br) continue;
        final a = b.byCode(l.code);
        rows.add({
          'date': e.date,
          'entry_ref': e.ref,
          'kind': e.kind,
          'source_type': e.sourceType,
          'source_ref': e.sourceRef,
          'memo': e.memo,
          'account_code': a.code,
          'account_name': a.nameEn,
          'branch_name': l.branch == null ? null : b.branchName(l.branch!),
          'supplier_name': null,
          'label': l.label,
          'debit': l.debit,
          'credit': l.credit,
        });
      }
    }
    return MockResponse.ok(rows);
  });

  server.on('GET', '$org/export/general-ledger', (req) {
    reports(req);
    final from = req.q('from')!, to = req.q('to')!, br = req.q('branch_id');
    final only = req.q('account_id');
    final rows = <Map<String, Object?>>[];
    for (final a in b.accounts.where((a) => only == null || a.id == only)) {
      final opening = b.signed(
        a,
        b.net(a.code, to: b.dayBefore(from), branch: br),
      );
      for (final r in ledgerLines(a, from, to, br, opening)) {
        rows.add({
          'account_code': a.code,
          'account_name': a.nameEn,
          'date': r['date'],
          'entry_ref': r['entry_ref'],
          'source_ref': r['source_ref'],
          'label': r['label'],
          'branch_name': r['branch_name'],
          'supplier_name': null,
          'debit': r['debit'],
          'credit': r['credit'],
          'balance': r['balance'],
        });
      }
    }
    return MockResponse.ok(rows);
  });
}
