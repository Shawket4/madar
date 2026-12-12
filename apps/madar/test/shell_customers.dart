part of 'shell_render_test.dart';

// ── The Customers tab over the real shell ────────────────────────────────────
//
// A shop's customers as the core would answer them: most recent first, a
// regular's profile with their usual and favourites coloured by how strong
// the habit is, someone due back, someone added a minute ago and not synced
// yet. Always run: the tab mounts in the teller shell at the iPad and the
// Windows till sizes, in English and Arabic, and lays out cleanly.
//
// `--dart-define=MADAR_SHOTS=<dir>` also writes the owner's screenshot set
// (the table, a search by name and by phone, a profile, a tap at the stand,
// adding and editing, the queued state) into <dir>, at the Windows till size
// and the iPad, in both languages.

const _shotsDir = String.fromEnvironment('MADAR_SHOTS');

/// A Windows till: a 1366 x 768 screen, the app maximised.
const Size _winTill = Size(1366, 768);

/// One customer of the fixture shop.
class _Fx {
  const _Fx(
    this.id,
    this.name, {
    this.phone,
    this.member = false,
    this.pending = false,
    this.visits = 0,
    this.spent = 0,
    this.days,
    this.tier = '',
    this.favorite,
  });

  final String id;
  final String name;
  final String? phone;
  final bool member;
  final bool pending;
  final int visits;
  final int spent;

  /// Days since their last visit; null before their first.
  final int? days;
  final String tier;
  final String? favorite;
}

/// Most recent first, the way the core sorts them.
const _shop = <_Fx>[
  _Fx('c-hana', 'Hana Sayed', phone: '01223450981', pending: true, tier: 'new'),
  _Fx(
    'c-mona',
    'Mona Adel',
    phone: '01001234567',
    member: true,
    visits: 23,
    spent: 456000,
    days: 0,
    tier: 'loyal',
    favorite: 'Iced Spanish Latte',
  ),
  _Fx(
    'c-karim',
    'كريم منصور',
    phone: '01114567321',
    visits: 11,
    spent: 198500,
    days: 1,
    tier: 'loyal',
    favorite: 'Flat White',
  ),
  _Fx(
    'c-omar',
    'Omar Khaled',
    phone: '01009876543',
    visits: 6,
    spent: 91000,
    days: 3,
    tier: 'regular',
    favorite: 'Cortado',
  ),
  _Fx(
    'c-salma',
    'سلمى حسن',
    phone: '01556677120',
    member: true,
    visits: 4,
    spent: 52500,
    days: 5,
    tier: 'regular',
    favorite: 'Matcha Latte',
  ),
  _Fx(
    'c-mohamed',
    'Mohamed Tarek',
    phone: '01007788990',
    visits: 2,
    spent: 23000,
    days: 9,
    tier: 'new',
    favorite: 'Americano',
  ),
  _Fx(
    'c-nour',
    'Nour El-Din',
    phone: '01273344556',
    visits: 3,
    spent: 41000,
    days: 16,
    tier: 'regular',
    favorite: 'Chai Latte',
  ),
  _Fx(
    'c-youssef',
    'Youssef Ali',
    phone: '01092233445',
    visits: 8,
    spent: 121000,
    days: 36,
    tier: 'lapsed',
    favorite: 'Espresso',
  ),
  _Fx('c-laila', 'ليلى إبراهيم', phone: '01145566778'),
];

String _w(String key, bool ar) => coreWord(key, arabic: ar);

String _dayLabel(int? days, bool ar) => switch (days) {
  null => '',
  0 => _w('customers.day_today', ar),
  1 => _w('customers.day_yesterday', ar),
  final d when d < 14 => coreWordCount(
    'customers.days_ago',
    d,
    arabic: ar,
  ).replaceAll('{n}', '$d'),
  final d => coreWordCount(
    'customers.weeks_ago',
    d ~/ 7,
    arabic: ar,
  ).replaceAll('{n}', '${d ~/ 7}'),
};

CustomerView _customerOf(_Fx f, {bool ar = false}) => CustomerView(
  id: f.id,
  name: f.name,
  phone: f.phone,
  phoneHint: f.phone == null
      ? null
      : '•••• ${f.phone!.substring(f.phone!.length - 4)}',
  pending: f.pending,
  isMember: f.member,
  loyaltyCustomerId: f.member ? f.id : null,
  // As the core words a visits programme's balance.
  balanceLabel: f.member
      ? '${f.id == 'c-mona' ? 6 : 2} ${ar ? 'طلبات' : 'orders'}'
      : null,
  source: f.pending ? 'pos' : 'online',
);

CustomerRowView _rowOf(_Fx f, bool ar) => CustomerRowView(
  customer: _customerOf(f, ar: ar),
  visits: f.visits,
  spentMinor: f.spent,
  lastVisitAt: f.days == null ? null : '2026-12-12T08:00:00Z',
  lastVisitLabel: _dayLabel(f.days, ar),
  addedAt: '2026-03-01T08:00:00Z',
  favorite: f.favorite,
  tier: f.tier,
  tierLabel: f.tier.isEmpty ? '' : _w('customers.tier_${f.tier}', ar),
  // Added at the till a minute ago: the server has not worked their
  // history out yet.
  visitsLabel: f.pending ? '…' : '${f.visits}',
  historyPending: f.pending,
);

const _oat = AddonSelection(addonItemId: 'a-oat', qty: 1);
const _shotAddon = AddonSelection(addonItemId: 'a-shot', qty: 1);

ProfileLineView _pl(
  String id,
  String name, {
  String words = '',
  String? size,
  List<AddonSelection> addons = const [],
  int qty = 1,
  bool available = true,
}) => ProfileLineView(
  itemId: id,
  name: name,
  sizeLabel: size,
  addons: addons,
  optionalFieldIds: const [],
  qty: qty,
  words: words,
  available: available,
);

ProfilePickView _pp(
  String id,
  String name,
  int n,
  int of,
  bool ar, {
  bool addon = false,
  ProfileLineView? line,
}) {
  final pct = (n * 100 / of).round();
  final strength = n >= 2 && pct >= 60
      ? 'always'
      : n >= 2 && pct >= 30
      ? 'often'
      : 'sometimes';
  return ProfilePickView(
    id: id,
    name: name,
    count: n,
    sharePct: pct,
    strength: strength,
    strengthLabel: _w('customers.strength_$strength', ar),
    detail: coreWordCount(
      addon ? 'customers.of_lines' : 'customers.of_visits',
      of,
      arabic: ar,
    ).replaceAll('{n}', '$n').replaceAll('{of}', '$of'),
    line: line,
  );
}

ProfileInsightView _ins(String key, String text, String tone) =>
    ProfileInsightView(key: key, text: text, tone: tone);

/// The core's profile of [f], in the till's language.
CustomerProfileView _profileOf(_Fx f, bool ar) {
  final row = _rowOf(f, ar);
  final since = _w(
    'customers.since',
    ar,
  ).replaceAll('{date}', ar ? '1 مارس 2026' : 'Mar 1, 2026');
  if (f.visits == 0) {
    return CustomerProfileView(
      row: row,
      hasHistory: false,
      avgTicketMinor: 0,
      sinceLabel: f.pending ? '' : since,
      historyPending: f.pending,
      historyNote: f.pending ? _w('customers.history_pending', ar) : '',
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
  if (f.id == 'c-youssef') {
    final espresso = _pl('i-espresso', 'Espresso', words: 'Double');
    return CustomerProfileView(
      row: row,
      hasHistory: true,
      avgTicketMinor: 15100,
      sinceLabel: since,
      historyPending: false,
      historyNote: '',
      spendVisible: true,
      usual: espresso,
      usualDetail: coreWordCount(
        'customers.of_visits',
        8,
        arabic: ar,
      ).replaceAll('{n}', '6').replaceAll('{of}', '8'),
      usualSharePct: 75,
      lastOrder: [espresso],
      lastOrderLabel: _w(
        'customers.last_order_on',
        ar,
      ).replaceAll('{when}', _dayLabel(36, ar)),
      topItems: [
        _pp('i-espresso', 'Espresso', 6, 8, ar, line: espresso),
        _pp('i-croissant', 'Butter Croissant', 3, 8, ar),
      ],
      topAddons: const [],
      insights: [
        _ins(
          'due',
          _w('customers.insight_due', ar)
              .replaceAll(
                '{every}',
                coreWordCount(
                  'customers.every_n_days',
                  6,
                  arabic: ar,
                ).replaceAll('{n}', '6'),
              )
              .replaceAll(
                '{ago}',
                coreWordCount(
                  'customers.days_ago',
                  36,
                  arabic: ar,
                ).replaceAll('{n}', '36'),
              ),
          'warning',
        ),
        _ins('daypart', _w('customers.insight_morning', ar), 'info'),
      ],
      mayEdit: true,
      includesLocal: false,
    );
  }
  final usual = _pl(
    'i-spanish',
    'Iced Spanish Latte',
    words: 'Large · Oat milk · Extra shot',
    size: 'Large',
    addons: const [_oat, _shotAddon],
  );
  final roll = _pl('i-roll', 'Cinnamon Roll');
  final flat = _pl(
    'i-flat',
    'Flat White',
    words: 'Regular · Oat milk',
    size: 'Regular',
    addons: const [_oat],
  );
  final water = _pl('i-water', 'Sparkling Water');
  return CustomerProfileView(
    row: row,
    hasHistory: true,
    avgTicketMinor: 19800,
    sinceLabel: since,
    historyPending: false,
    historyNote: '',
    spendVisible: true,
    usual: usual,
    usualDetail: coreWordCount(
      'customers.of_visits',
      23,
      arabic: ar,
    ).replaceAll('{n}', '14').replaceAll('{of}', '23'),
    usualSharePct: 61,
    lastOrder: [
      usual,
      roll,
      _pl('i-tart', 'Pumpkin Spice Tart', available: false),
    ],
    lastOrderLabel: _w(
      'customers.last_order_on',
      ar,
    ).replaceAll('{when}', _dayLabel(0, ar)),
    topItems: [
      _pp('i-spanish', 'Iced Spanish Latte', 18, 23, ar, line: usual),
      _pp('i-roll', 'Cinnamon Roll', 9, 23, ar, line: roll),
      _pp('i-flat', 'Flat White', 4, 23, ar, line: flat),
      _pp('i-water', 'Sparkling Water', 2, 23, ar, line: water),
    ],
    topAddons: [
      _pp('a-oat', 'Oat milk', 22, 31, ar, addon: true),
      _pp('a-shot', 'Extra shot', 13, 31, ar, addon: true),
      _pp('a-caramel', 'Caramel drizzle', 4, 31, ar, addon: true),
    ],
    insights: [
      _ins(
        'cadence',
        _w('customers.insight_every', ar).replaceAll(
          '{every}',
          coreWordCount(
            'customers.every_n_days',
            3,
            arabic: ar,
          ).replaceAll('{n}', '3'),
        ),
        'accent',
      ),
      _ins('daypart', _w('customers.insight_morning', ar), 'info'),
      _ins('mode', _w('customers.insight_takeaway', ar), 'neutral'),
      _ins(
        'pay',
        _w(
          'customers.insight_pays',
          ar,
        ).replaceAll('{method}', ar ? 'البطاقة' : 'Card'),
        'neutral',
      ),
    ],
    mayEdit: true,
    includesLocal: true,
  );
}

/// The shell's fake with a shop's customers, and optionally a tap waiting.
class _CustomersShellBridge extends _FakeBridge {
  _CustomersShellBridge({super.rtl, super.online, super.pending});

  final List<TapView> taps = [];
  final List<String> queries = [];
  final List<(String, String?, String?)> edits = [];

  _Fx? _fx(String id) => _shop.where((f) => f.id == id).firstOrNull;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName;
    final a = invocation.namedArguments;
    if (name == #pendingTaps) return List<TapView>.of(taps);
    if (name == #customersPage) {
      final q = (a[#query] as String).trim().toLowerCase();
      queries.add(q);
      final digits = q.replaceAll(RegExp('[^0-9]'), '');
      final hits = [
        for (final f in _shop)
          if (q.isEmpty ||
              f.name.toLowerCase().contains(q) ||
              (digits.length >= 3 && (f.phone ?? '').contains(digits)))
            _rowOf(f, rtl),
      ];
      final offset = a[#offset] as int;
      final limit = a[#limit] as int;
      return Future.value(
        CustomerPageView(
          rows: hits.skip(offset).take(limit).toList(),
          total: hits.length,
          hasMore: hits.length > offset + limit,
          spendVisible: true,
        ),
      );
    }
    if (name == #customerProfile) {
      final f = _fx(a[#customerId] as String);
      return Future<CustomerProfileView?>.value(
        f == null ? null : _profileOf(f, rtl),
      );
    }
    if (name == #trCount) {
      return coreWordCount(a[#key] as String, a[#n] as int, arabic: rtl);
    }
    if (name == #customerWithPhone) {
      final digits = (a[#phone] as String).replaceAll(RegExp('[^0-9]'), '');
      final f = _shop
          .where((f) => f.phone != null && digits.endsWith(f.phone!.substring(1)))
          .firstOrNull;
      return f == null ? null : _customerOf(f, ar: rtl);
    }
    if (name == #acceptTap) {
      final id = a[#tapId] as String;
      taps.removeWhere((t) => t.tapId == id);
      return Future.value(
        TapAccepted(
          customerId: 'c-mona',
          customer: _customerOf(_fx('c-mona')!, ar: rtl),
        ),
      );
    }
    if (name == #customerById) {
      final f = _fx(a[#id] as String);
      return f == null ? null : _customerOf(f, ar: rtl);
    }
    if (name == #searchCustomers) {
      return [for (final f in _shop.take(5)) _customerOf(f, ar: rtl)];
    }
    if (name == #updateCustomer) {
      edits.add((
        a[#customerId] as String,
        a[#name] as String?,
        a[#phone] as String?,
      ));
      return _customerOf(_fx(a[#customerId] as String)!, ar: rtl);
    }
    if (name == #cartAddConfigured) {
      return Future.value(const <CartLineView>[]);
    }
    if (name == #humanMessage) return 'Something went wrong';
    return super.noSuchMethod(invocation);
  }
}

TapView _monaTap() => const TapView(
  tapId: 'tap-mona',
  standName: 'Counter',
  customerId: 'c-mona',
  name: 'Mona Adel',
  phoneHint: '•••• 4567',
  mode: 'visits',
  balance: 6,
  nextRewardCost: 8,
  rewardsReady: 0,
  secondsLeft: 81,
  waitedMs: 9000,
);

/// Writes the frame into the screenshot set when one is asked for (and
/// insists, like every shot, that it laid out cleanly).
Future<void> _customersShot(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull, reason: '$name laid out cleanly');
  _expectNoRawKeys(tester, name);
  if (_shotsDir.isEmpty) return;
  final boundary =
      tester.renderObject(find.byKey(const ValueKey('shot')))
          as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_shotsDir/$name.png')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// A fresh shell over [bridge]: the old tree goes first, so no route, sheet
/// or provider of the last scene carries over into this one.
Future<void> _remount(
  WidgetTester tester,
  _CustomersShellBridge bridge,
  Size size,
) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await _mount(tester, bridge: bridge, size: size);
}

/// Taps the first text that reads [label] (a table row, a chip).
Future<void> _tapText(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label).first);
  await _settle(tester);
  await tester.tap(find.text(label).first);
  await _settle(tester);
}

/// The whole set for one size and language.
Future<void> _customersSet(
  WidgetTester tester, {
  required Size size,
  required String device,
  required bool ar,
}) async {
  final lang = ar ? 'ar' : 'en';
  String n(String scene) => '$device-$lang-$scene';
  final windows = device == 'win';
  if (windows) debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  try {
    // 1. The table, most recent first.
    var bridge = _CustomersShellBridge(rtl: ar);
    await _mount(tester, bridge: bridge, size: size);
    await _tab(tester, 'customers');
    expect(find.text('Mona Adel'), findsWidgets);
    await _customersShot(tester, n('01-customers-table'));

    // 2. Search: by name, then by phone digits.
    final search = find.byKey(const ValueKey('customers.search'));
    await tester.enterText(search, 'mo');
    await _settle(tester);
    expect(bridge.queries.last, 'mo');
    await _customersShot(tester, n('02-search-name'));
    await tester.enterText(search, '0100');
    await _settle(tester);
    await _customersShot(tester, n('03-search-phone'));
    await tester.enterText(search, '');
    await _settle(tester);

    // 3. A regular's profile beside the table.
    await _tapText(tester, 'Mona Adel');
    expect(find.byKey(const ValueKey('profile.usual')), findsOneWidget);
    await _customersShot(tester, n('04-profile-regular'));
    // Scrolled down: the add-ons, the last order, what is worth knowing.
    final pane = find.ancestor(
      of: find.byKey(const ValueKey('profile.usual')),
      matching: find.byType(Scrollable),
    );
    await tester.drag(pane.first, const Offset(0, -600));
    await _settle(tester);
    await _customersShot(tester, n('05-profile-regular-more'));

    // Someone due back.
    await _tapText(tester, 'Youssef Ali');
    await _customersShot(tester, n('06-profile-due-back'));

    // 5. Editing them (the pencil).
    await _tapText(tester, 'Mona Adel');
    final pencil = find
        .byWidgetPredicate(
          (w) => w is MadarGlyphTile && w.glyph == MadarGlyph.edit,
        )
        .first;
    await tester.ensureVisible(pencil);
    await _settle(tester);
    await tester.tap(pencil);
    await _settle(tester);
    expect(find.byKey(const ValueKey('customer.edit.save')), findsOneWidget);
    await _customersShot(tester, n('07-edit-customer'));
    await tester.tap(find.byKey(const ValueKey('customer.edit.save')));
    await _settle(tester);
    expect(bridge.edits.single.$1, 'c-mona');

    // Offline, with work queued: a customer just added is on every till's
    // list at once, marked not synced yet; the pill counts what waits.
    bridge = _CustomersShellBridge(rtl: ar, online: false, pending: 2);
    await _remount(tester, bridge, size);
    await _tab(tester, 'customers');
    await _tapText(tester, 'Hana Sayed');
    await _customersShot(tester, n('08-queued-new-customer'));
    // Adding one: the New customer form.
    await tester.tap(find.byKey(const ValueKey('customers.new')));
    await _settle(tester);
    final form = find.descendant(
      of: find.byType(CustomerSheet),
      matching: find.byType(EditableText),
    );
    await tester.enterText(form.first, 'Rana Fathy');
    await tester.enterText(form.at(1), '0155 667 7889');
    await _settle(tester);
    await _customersShot(tester, n('09-add-customer'));
    // A number someone here already has: they are offered instead of a
    // second customer the server would only merge into them.
    await tester.enterText(form.at(1), '0100 123 4567');
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('customer.add.save')));
    await _settle(tester);
    expect(
      find.byKey(const ValueKey('customer.add.use-existing')),
      findsOneWidget,
    );
    await _customersShot(tester, n('13-add-known-number'));

    // 4. A tap at the stand: who it is, and their usual, before answering.
    bridge = _CustomersShellBridge(rtl: ar)..taps.add(_monaTap());
    await _remount(tester, bridge, size);
    expect(find.byType(TapQuestion), findsOneWidget);
    await _customersShot(tester, n('10-tap-question'));
    // Accepted: the cart names them, with their usual one tap away, and the
    // bar opens the profile with everything addable.
    bridge.taps.clear();
    bridge.metas[null] = const CartMeta(
      name: 'Mona Adel',
      customerId: 'c-mona',
    );
    await _remount(tester, bridge, size);
    expect(find.byKey(const ValueKey('cart.customer-picks')), findsOneWidget);
    await _customersShot(tester, n('11-cart-after-tap'));
    await tester.tap(find.byKey(const ValueKey('cart.customer-picks')));
    await _settle(tester);
    await _customersShot(tester, n('12-profile-from-tap'));
    // Accepting a tap opens their profile over the sale by itself.
    bridge = _CustomersShellBridge(rtl: ar)..taps.add(_monaTap());
    await _remount(tester, bridge, size);
    await tester.tap(find.text(_w('tap.accept', ar)));
    await _settle(tester);
    expect(find.byType(TapQuestion), findsNothing);
    expect(find.byKey(const ValueKey('profile.usual')), findsOneWidget);
    await _customersShot(tester, n('14-profile-after-accept'));
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
}

void customersMain() {
  for (final ar in [false, true]) {
    final lang = ar ? 'Arabic' : 'English';
    testWidgets('the Customers tab: table, search, a profile and the edit '
        'sheet, at the iPad size in $lang', (tester) async {
      final bridge = _CustomersShellBridge(rtl: ar);
      await _mount(tester, bridge: bridge, size: _ipad);
      expect(
        tester
            .widgetList<MadarRailTab>(find.byType(MadarRailTab))
            .map((t) => t.tab.key),
        containsAllInOrder(['orders', 'customers', 'till']),
        reason: 'beside the others on the rail',
      );
      await _tab(tester, 'customers');
      expect(find.text('Mona Adel'), findsWidgets);
      await _tapText(tester, 'Mona Adel');
      expect(find.byKey(const ValueKey('profile.usual')), findsOneWidget);
      // Adding their usual from here starts the counter's order for them and
      // goes to Sell.
      await tester.tap(find.byKey(const ValueKey('profile.add_usual')));
      await _settle(tester);
      expect(bridge.metas[null]?.customerId, 'c-mona');
      await _customersShot(tester, 'smoke-${ar ? 'ar' : 'en'}');
    });
  }

  if (_shotsDir.isEmpty) return;
  for (final (device, size) in [('win', _winTill), ('ipad', _ipad)]) {
    for (final ar in [false, true]) {
      testWidgets('screenshots: $device ${ar ? 'ar' : 'en'}', (tester) async {
        await _customersSet(tester, size: size, device: device, ar: ar);
      });
    }
  }
}
