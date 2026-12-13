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

/// One customer of the fixture shop: who they are. Every figure about them
/// is the core's (`_views`).
class _Fx {
  const _Fx(this.id, this.name, {this.phone});

  final String id;
  final String name;
  final String? phone;
}

/// The core's order (most recent first).
final List<_Fx> _shop = [
  for (final r in CustomerViewsFixture.instance.rows())
    _Fx(r.customer.id, r.customer.name, phone: r.customer.phone),
];

String _w(String key, bool ar) => coreWord(key, arabic: ar);

// Every number the screens show is the core's, from a café's real sales:
// MadarRust's profile compute over raw orders, then the till's analytics
// (`CustomerViewsFixture`, rust-core/crates/madar-core/src/fixtures). Nothing
// here is set by hand, so no screenshot can show an impossible combination.
final CustomerViewsFixture _views = CustomerViewsFixture.instance;

CustomerRowView _rowOf(_Fx f, bool ar) =>
    _views.rows(arabic: ar).firstWhere((r) => r.customer.id == f.id);

CustomerView _customerOf(_Fx f, {bool ar = false}) => _rowOf(f, ar).customer;

CustomerProfileView? _profileOf(_Fx f, bool ar) =>
    _views.profile(f.id, arabic: ar);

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
          .where(
            (f) => f.phone != null && digits.endsWith(f.phone!.substring(1)),
          )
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
      if (f == null) return null;
      final c = _customerOf(f, ar: rtl);
      return f.id == 'c-mona' ? _withBalanceLabel(c, rtl) : c;
    }
    if (name == #customerBalance) {
      return a[#customerId] == 'c-mona'
          ? _monaBalance(rtl, stale: !online)
          : null;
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

/// The screenshot set of the patch (2026-12-13): taking the customer off the
/// cart, and a member's balance on their profile. Written into
/// `--dart-define=MADAR_SHOTS_A1=<dir>`.
const _a1Dir = String.fromEnvironment('MADAR_SHOTS_A1');

/// Mona's loyalty balance as the core words it from the feed: 6 stamps on the
/// programme's 8-stamp card (`customers::balance_view`; its unit test pins
/// the same numbers and words). [stale]: the till has not heard the server
/// for a while (offline), so it says as of when.
CustomerBalanceView _monaBalance(bool ar, {bool stale = false}) =>
    CustomerBalanceView(
      mode: 'visits',
      cards: [
        BalanceCardView(
          title: _w('customers.balance_stamps', ar),
          balance: 6,
          goal: 8,
          valueLabel: coreWordCount(
            'customers.n_stamps',
            6,
            arabic: ar,
          ).replaceAll('{n}', '6'),
          progress: 6,
          progressLabel: _w('customers.to_reward', ar).replaceAll('{n}', '2'),
        ),
      ],
      asOfLabel: stale
          ? _w('customers.balance_as_of', ar).replaceAll(
              '{time}',
              ar ? '13 ديسمبر · 02:05 م' : 'Dec 13 · 02:05 PM',
            )
          : null,
    );

/// [c] as the till lists a member whose balance the feed now carries: the
/// chip's words ("6 / 8 to a reward"), the core's `balance_words`.
CustomerView _withBalanceLabel(CustomerView c, bool ar) => CustomerView(
  id: c.id,
  name: c.name,
  phone: c.phone,
  phoneHint: c.phoneHint,
  loyaltyCustomerId: c.loyaltyCustomerId,
  pending: c.pending,
  isMember: c.isMember,
  balanceLabel: _w(
    'customers.stamps_progress',
    ar,
  ).replaceAll('{n}', '6').replaceAll('{goal}', '8'),
  source: c.source,
);

/// Writes a frame of the patch's set (and insists it laid out cleanly).
Future<void> _a1Shot(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull, reason: '$name laid out cleanly');
  _expectNoRawKeys(tester, name);
  if (_a1Dir.isEmpty) return;
  final boundary =
      tester.renderObject(find.byKey(const ValueKey('shot')))
          as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_a1Dir/$name.png')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// The patch's scenes for one size and language: the cart names Mona with
/// her balance and the ×; one tap takes her off (Undo on the toast); her
/// profile shows the balance, and says "as of" offline.
Future<void> _a1Set(
  WidgetTester tester, {
  required Size size,
  required String device,
  required bool ar,
}) async {
  final lang = ar ? 'ar' : 'en';
  String n(String scene) => '$device-$lang-$scene';
  if (device == 'win') {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  }
  try {
    var bridge = _CustomersShellBridge(rtl: ar);
    bridge.metas[null] = const CartMeta(
      name: 'Mona Adel',
      customerId: 'c-mona',
      customerName: 'Mona Adel',
    );
    await _remount(tester, bridge, size);
    final remove = find.byKey(const ValueKey('cart.customer-remove'));
    expect(remove, findsOneWidget);
    await _a1Shot(tester, n('01-cart-customer-bar'));

    await tester.tap(remove);
    await _settle(tester);
    expect(bridge.metas[null]?.customerId, isNull);
    expect(bridge.metas[null]?.name, '');
    expect(find.byKey(const ValueKey('cart.customer-picks')), findsNothing);
    await _a1Shot(tester, n('02-after-remove-undo'));

    bridge = _CustomersShellBridge(rtl: ar);
    await _remount(tester, bridge, size);
    await _tab(tester, 'customers');
    await _tapText(tester, 'Mona Adel');
    expect(find.byKey(const ValueKey('profile.balance')), findsOneWidget);
    await _a1Shot(tester, n('03-profile-balance'));

    bridge = _CustomersShellBridge(rtl: ar, online: false);
    await _remount(tester, bridge, size);
    await _tab(tester, 'customers');
    await _tapText(tester, 'Mona Adel');
    expect(find.byKey(const ValueKey('profile.balance-as-of')), findsOneWidget);
    await _a1Shot(tester, n('04-profile-balance-offline'));
  } finally {
    debugDefaultTargetPlatformOverride = null;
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

  // The patch (2026-12-13): the cart's × and the profile's balance, laid
  // out at both sizes and languages on every run; written out when asked.
  for (final (device, size) in [('win', _winTill), ('ipad', _ipad)]) {
    for (final ar in [false, true]) {
      testWidgets('the cart takes its customer off in one tap, and a '
          'member profile shows the balance: $device ${ar ? 'ar' : 'en'}', (
        tester,
      ) async {
        await _a1Set(tester, size: size, device: device, ar: ar);
      });
    }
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
