// Renders the Customers tab to PNG so it can be LOOKED at.
//
// `MADAR_RENDER=true` writes `build/render/customers-*.png`: the iPad table
// with a regular's profile beside it (their usual, the favourites coloured by
// how strong the habit is, the insights), the same in the dark, the phone in
// Arabic (the table, then the profile pushed), and a customer with no orders
// yet. Without the flag it still builds every board and fails on any layout
// exception, and it pins what the screen does: the rows come from the core's
// `customersPage` in the order it answers, the search asks it again, and
// Add / Start an order hand the shell the customer and the lines.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_customers/feature_customers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _render = bool.fromEnvironment('MADAR_RENDER');

const Size _ipad = Size(1194, 834);
const Size _phone = Size(390, 844);

// ── Fixture data ───────────────────────────────────────────────────────

CustomerView _customer(
  String id,
  String name, {
  String? phone,
  bool member = false,
  bool pending = false,
}) => CustomerView(
  id: id,
  name: name,
  phone: phone,
  phoneHint: phone == null ? null : '•••• ${phone.substring(phone.length - 4)}',
  pending: pending,
  isMember: member,
  balanceLabel: member ? '120 points' : null,
  loyaltyCustomerId: member ? id : null,
);

CustomerRowView _row(
  CustomerView c, {
  int visits = 0,
  int spent = 0,
  String last = '',
  String tier = '',
  String tierLabel = '',
  String? favorite,
  bool pending = false,
}) => CustomerRowView(
  customer: c,
  visits: visits,
  spentMinor: spent,
  lastVisitAt: last.isEmpty ? null : '2026-12-12T08:00:00Z',
  lastVisitLabel: last,
  addedAt: '2026-01-01T08:00:00Z',
  favorite: favorite,
  tier: tier,
  tierLabel: tierLabel,
  visitsLabel: pending ? (visits == 0 ? '…' : '$visits+') : '$visits',
  historyPending: pending,
);

final CustomerView _mona = _customer(
  'c-mona',
  'Mona Adel',
  phone: '01001234567',
  member: true,
);
final CustomerView _omar = _customer(
  'c-omar',
  'Omar Khaled',
  phone: '01112223333',
);
final CustomerView _hana = _customer('c-hana', 'Hana Sayed', pending: true);
final CustomerView _ali = _customer(
  'c-ali',
  'Ali Hassan',
  phone: '01223334444',
);

List<CustomerRowView> _rows(bool arabic) => [
  _row(
    _mona,
    visits: 23,
    spent: 456000,
    last: arabic ? 'اليوم' : 'Today',
    tier: 'loyal',
    tierLabel: arabic ? 'وفيّ' : 'Loyal',
    favorite: 'Iced Latte',
  ),
  _row(_hana, tier: 'new', tierLabel: arabic ? 'جديد' : 'New'),
  _row(
    _omar,
    visits: 6,
    spent: 91000,
    last: arabic ? 'منذ 3 أيام' : '3 days ago',
    tier: 'regular',
    tierLabel: arabic ? 'معتاد' : 'Regular',
    favorite: 'Flat White',
  ),
  _row(
    _ali,
    visits: 5,
    spent: 64000,
    last: arabic ? 'منذ 5 أسابيع' : '5 weeks ago',
    tier: 'lapsed',
    tierLabel: arabic ? 'غائب منذ فترة' : 'Due back',
    favorite: 'Espresso',
  ),
];

const _oat = AddonSelection(addonItemId: 'a-oat', qty: 1);
const _shot = AddonSelection(addonItemId: 'a-shot', qty: 1);

ProfileLineView _line(
  String name,
  String words, {
  String? size,
  List<AddonSelection> addons = const [],
  int qty = 1,
  bool available = true,
}) => ProfileLineView(
  itemId: 'i-${name.toLowerCase().replaceAll(' ', '-')}',
  name: name,
  sizeLabel: size,
  addons: addons,
  optionalFieldIds: const [],
  qty: qty,
  words: words,
  available: available,
);

ProfilePickView _pick(
  String name,
  int count,
  int share,
  String strength, {
  ProfileLineView? line,
  bool arabic = false,
}) => ProfilePickView(
  id: 'p-$name',
  name: name,
  count: count,
  sharePct: share,
  strength: strength,
  strengthLabel: coreWord('customers.strength_$strength', arabic: arabic),
  detail: '$count of 23 visits',
  line: line,
);

final ProfileLineView _usual = _line(
  'Iced Latte',
  'Large · Oat milk',
  size: 'Large',
  addons: const [_oat],
);

CustomerProfileView _profile(
  CustomerRowView row, {
  required bool arabic,
  bool spendVisible = true,
}) {
  String w(String k) => coreWord(k, arabic: arabic);
  if (row.visits == 0) {
    return CustomerProfileView(
      row: row,
      hasHistory: false,
      avgTicketMinor: 0,
      sinceLabel: w('customers.since').replaceAll('{date}', 'Dec 12, 2026'),
      historyPending: false,
      historyNote: '',
      spendVisible: true,
      usualDetail: '',
      usualSharePct: 0,
      lastOrder: const [],
      lastOrderLabel: '',
      topItems: const [],
      topAddons: const [],
      insights: const [],
      mayEdit: true,
      includesLocal: false,
    );
  }
  return CustomerProfileView(
    row: row,
    hasHistory: true,
    avgTicketMinor: spendVisible ? 19800 : 0,
    sinceLabel: w('customers.since').replaceAll('{date}', 'Mar 3, 2025'),
    historyPending: false,
    historyNote: '',
    spendVisible: spendVisible,
    usual: _usual,
    usualDetail: coreWordCount(
      'customers.of_visits',
      23,
      arabic: arabic,
    ).replaceAll('{n}', '17').replaceAll('{of}', '23'),
    usualSharePct: 74,
    lastOrder: [
      _line(
        'Iced Latte',
        'Large · Oat milk · Extra shot',
        size: 'Large',
        addons: const [_oat, _shot],
      ),
      _line('Almond Croissant', '', qty: 2),
      _line('Seasonal Tart', '', available: false),
    ],
    lastOrderLabel: w('customers.last_order_on').replaceAll('{when}', 'Today'),
    topItems: [
      _pick('Iced Latte', 19, 83, 'always', line: _usual, arabic: arabic),
      _pick(
        'Almond Croissant',
        9,
        39,
        'often',
        line: _line('Almond Croissant', ''),
        arabic: arabic,
      ),
      _pick(
        'Sparkling Water',
        3,
        13,
        'sometimes',
        line: _line('Sparkling Water', ''),
        arabic: arabic,
      ),
    ],
    topAddons: [
      _pick('Oat milk', 18, 72, 'always', arabic: arabic),
      _pick('Extra shot', 8, 32, 'often', arabic: arabic),
    ],
    insights: [
      ProfileInsightView(
        key: 'cadence',
        text: w('customers.insight_every').replaceAll(
          '{every}',
          coreWordCount(
            'customers.every_n_days',
            3,
            arabic: arabic,
          ).replaceAll('{n}', '3'),
        ),
        tone: 'accent',
      ),
      ProfileInsightView(
        key: 'daypart',
        text: w('customers.insight_morning'),
        tone: 'info',
      ),
      ProfileInsightView(
        key: 'pay',
        text: w('customers.insight_pays').replaceAll('{method}', 'Card'),
        tone: 'neutral',
      ),
    ],
    mayEdit: true,
    includesLocal: true,
  );
}

// ── The fake core ──────────────────────────────────────────────────────

class _FakeBridge implements MadarBridge {
  _FakeBridge({this.arabic = false, this.spendVisible = true});

  final bool arabic;

  /// The person may see what customers spend (`customers.view`).
  final bool spendVisible;

  /// Every `customersPage` call: (query, offset, limit).
  final List<(String, int, int)> pages = [];

  /// More rows than one page, for paging.
  List<CustomerRowView>? many;

  /// Every `customersPage` query, in order.
  final List<String> queries = [];

  List<CustomerRowView> get rows => many ?? _rows(arabic);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final can = fakeCanInvocation(invocation, () => 'teller');
    if (can != null) return can;
    final name = invocation.memberName;
    final a = invocation.namedArguments;
    if (name == #tr || name == #trChecked) {
      final key =
          (a[#key] ?? invocation.positionalArguments.firstOrNull) as String? ??
          '';
      return coreWord(key, arabic: arabic);
    }
    if (name == #trCount) {
      return coreWordCount(
        a[#key] as String,
        a[#n] as int,
        arabic: arabic,
      );
    }
    if (name == #customersPage) {
      final q = (a[#query] as String).toLowerCase();
      queries.add(q);
      final offset = a[#offset] as int;
      final limit = a[#limit] as int;
      pages.add((q, offset, limit));
      final hits = rows
          .where((r) => q.isEmpty || r.customer.name.toLowerCase().contains(q))
          .toList();
      return Future.value(
        CustomerPageView(
          rows: hits.skip(offset).take(limit).toList(),
          total: hits.length,
          hasMore: hits.length > offset + limit,
          spendVisible: spendVisible,
        ),
      );
    }
    if (name == #customerProfile) {
      final id = a[#customerId] as String;
      final row = rows.where((r) => r.customer.id == id).firstOrNull;
      return Future<CustomerProfileView?>.value(
        row == null
            ? null
            : _profile(row, arabic: arabic, spendVisible: spendVisible),
      );
    }
    if (name == #customerById) {
      final id = a[#id] as String;
      return rows.where((r) => r.customer.id == id).firstOrNull?.customer;
    }
    if (name == #locale) return arabic ? 'ar' : 'en';
    if (name == #isRtl) return arabic;
    if (name == #formatMoney) {
      return MadarFormat.money(
        a[#minor] as int,
        currency: a[#currency] as String,
        signed: a[#signed] as bool,
        locale: arabic ? 'ar' : 'en',
      );
    }
    if (name == #appRoute) return AppRoute.order;
    if (name == #currentSession) {
      return const SessionSnapshot(
        userId: 'u-1',
        displayName: 'Sara',
        role: 'teller',
        currencyCode: 'EGP',
        taxRate: 0.14,
        taxInclusive: true,
        serviceChargeRate: 0,
        serviceChargeTaxable: false,
        requireTableForOrders: false,
        online: false,
        permissionsLoaded: true,
      );
    }
    if (name == #humanMessage) return 'Something went wrong';
    return null;
  }
}

// ── Harness ────────────────────────────────────────────────────────────

Future<void> _shoot(
  WidgetTester tester, {
  required Widget screen,
  required _FakeBridge bridge,
  required Size size,
  required ThemeData theme,
  required String name,
  Future<void> Function(WidgetTester tester)? then,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey('shot'),
      child: ProviderScope(
        overrides: [bridgeProvider.overrideWithValue(bridge)],
        child: MaterialApp(
          theme: theme,
          locale: Locale(bridge.arabic ? 'ar' : 'en'),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Directionality(
            textDirection: bridge.arabic
                ? TextDirection.rtl
                : TextDirection.ltr,
            child: screen,
          ),
        ),
      ),
    ),
  );
  await _frames(tester);
  if (then != null) await then(tester);
  expect(tester.takeException(), isNull, reason: '$name laid out cleanly');
  await _capture(tester, name);
}

Future<void> _frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 400));
  // The reads run off the UI thread: one frame more for their answers.
  await tester.pump();
  await tester.pump();
}

Future<void> _capture(WidgetTester tester, String name) async {
  if (!_render) return;
  final boundary =
      tester.renderObject(find.byKey(const ValueKey('shot')))
          as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory('build/render')..createSync(recursive: true);
    File(
      '${dir.path}/customers-$name.png',
    ).writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<void> _loadFonts() async {
  const cuts = ['Regular', 'Medium', 'SemiBold', 'Bold'];
  for (final family in [MadarType.fontFamily, MadarType.monoFamily]) {
    final loader = FontLoader('packages/${MadarType.fontPackage}/$family');
    for (final cut in cuts) {
      final file = File('../../design_system/assets/fonts/$family-$cut.ttf');
      loader.addFont(file.readAsBytes().then<ByteData>(ByteData.sublistView));
    }
    await loader.load();
  }
}

/// A text with or without its LTR isolates (a figure inside words).
Finder _plain(String text) => find.byWidgetPredicate(
  (w) =>
      w is Text &&
      (w.data ?? '').replaceAll('\u2066', '').replaceAll('\u2069', '') == text,
);

Future<void> _openRow(WidgetTester tester, String name) async {
  await tester.tap(find.text(name).first);
  await _frames(tester);
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('the iPad: most recent first, the regular beside the table', (
    tester,
  ) async {
    final bridge = _FakeBridge();
    final started = <(String, List<String>)>[];
    await _shoot(
      tester,
      screen: CustomersScreen(
        onStartOrder: (c, lines) async =>
            started.add((c.id, [for (final l in lines) l.name])),
      ),
      bridge: bridge,
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad',
      then: (t) => _openRow(t, 'Mona Adel'),
    );
    // The rows are the core's, in the order it answers (most recent first).
    final names = [
      for (final r in bridge.rows) r.customer.name,
    ].where((n) => find.text(n).evaluate().isNotEmpty).toList();
    expect(names, ['Mona Adel', 'Hana Sayed', 'Omar Khaled', 'Ali Hassan']);
    expect(_plain('4 customers'), findsOneWidget);
    // The profile beside it: the usual with its Add, the colour-coded habits.
    expect(find.byKey(const ValueKey('profile.usual')), findsOneWidget);
    expect(find.text('Their usual'.toUpperCase()), findsOneWidget);
    expect(find.textContaining('ALWAYS'), findsWidgets);
    expect(find.text('No longer on the menu'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('profile.add_usual')));
    await _frames(tester);
    expect(started.single.$1, 'c-mona');
    expect(started.single.$2, ['Iced Latte']);

    await tester.tap(find.byKey(const ValueKey('customers.start_order')));
    await _frames(tester);
    expect(started.last.$1, 'c-mona');
    expect(started.last.$2, isEmpty);

    // A favourite is one tap too: the way they have it.
    await tester.tap(find.text('Almond Croissant').first);
    await _frames(tester);
    expect(started.last.$2, ['Almond Croissant']);

    // The search asks the core again.
    await tester.enterText(
      find.byKey(const ValueKey('customers.search')),
      'om',
    );
    await _frames(tester);
    expect(bridge.queries.last, 'om');
    expect(find.text('Omar Khaled'), findsWidgets);
    expect(find.text('Ali Hassan'), findsNothing);
    expect(_plain('1 found'), findsOneWidget);
  });

  testWidgets('the iPad in the dark, and someone with no orders yet', (
    tester,
  ) async {
    await _shoot(
      tester,
      screen: const CustomersScreen(),
      bridge: _FakeBridge(),
      size: _ipad,
      theme: MadarTheme.dark(),
      name: 'ipad-dark-new',
      then: (t) => _openRow(t, 'Hana Sayed'),
    );
    expect(find.text('No orders yet'), findsOneWidget);
    // A waiter's shell starts no counter order: nothing offers one.
    expect(find.byKey(const ValueKey('customers.start_order')), findsNothing);
  });

  testWidgets('without customers.view: what they like, never what they spend', (
    tester,
  ) async {
    await _shoot(
      tester,
      screen: CustomersScreen(onStartOrder: (_, _) async {}),
      bridge: _FakeBridge(spendVisible: false),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-no-spend',
      then: (t) => _openRow(t, 'Mona Adel'),
    );
    expect(find.text('Spent'), findsNothing);
    expect(find.text('Spent'.toUpperCase()), findsNothing);
    expect(find.byKey(const ValueKey('profile.usual')), findsOneWidget);
  });

  testWidgets('the phone in Arabic: the table, then the profile pushed', (
    tester,
  ) async {
    await _shoot(
      tester,
      screen: CustomersScreen(onStartOrder: (_, _) async {}),
      bridge: _FakeBridge(arabic: true),
      size: _phone,
      theme: MadarTheme.light(),
      name: 'phone-ar',
    );
    expect(find.text('العملاء'), findsWidgets);
    await _openRow(tester, 'Mona Adel');
    expect(tester.takeException(), isNull);
    expect(find.text('ملف العميل'), findsOneWidget, reason: 'pushed');
    expect(find.text('طلبه المعتاد'), findsOneWidget);
    await _capture(tester, 'phone-ar-profile');
  });
}
