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

/// A Windows till: a 1366 x 768 screen, the app maximised.
const Size _windows = Size(1366, 768);

// ── Fixture data ───────────────────────────────────────────────────────
//
// The core's own rows and profiles, computed from a café's real sales
// (`CustomerViewsFixture`): MadarRust's profile compute, then the till's.

final CustomerViewsFixture _views = CustomerViewsFixture.instance;

List<CustomerRowView> _rows(bool arabic) => _views.rows(arabic: arabic);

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

  /// What Mona spent, when a test needs a bigger figure.
  int? spentMinor;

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
      return coreWordCount(a[#key] as String, a[#n] as int, arabic: arabic);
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
      return Future<CustomerProfileView?>.value(
        _views.profile(
          id,
          arabic: arabic,
          spendVisible: spendVisible,
          spentMinor: id == 'c-mona' ? spentMinor : null,
        ),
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
    expect(names.take(3), ['Hana Sayed', 'Mona Adel', 'كريم منصور']);
    expect(_plain('9 customers'), findsOneWidget);
    // The profile beside it: the usual with its Add, the colour-coded habits.
    expect(find.byKey(const ValueKey('profile.usual')), findsOneWidget);
    expect(find.text('Their usual'.toUpperCase()), findsOneWidget);
    expect(find.textContaining('ALWAYS'), findsWidgets);
    expect(find.text('No longer on the menu'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('profile.add_usual')));
    await _frames(tester);
    expect(started.single.$1, 'c-mona');
    expect(started.single.$2, ['Iced Spanish Latte']);

    await tester.tap(find.byKey(const ValueKey('customers.start_order')));
    await _frames(tester);
    expect(started.last.$1, 'c-mona');
    expect(started.last.$2, isEmpty);

    // A favourite is one tap too: the way they have it.
    await tester.ensureVisible(find.text('Cinnamon Roll').first);
    await _frames(tester);
    await tester.tap(find.text('Cinnamon Roll').first);
    await _frames(tester);
    expect(started.last.$2, ['Cinnamon Roll']);

    // The search asks the core again.
    await tester.enterText(
      find.byKey(const ValueKey('customers.search')),
      'om',
    );
    await _frames(tester);
    expect(bridge.queries.last, 'om');
    expect(find.text('Omar Khaled'), findsWidgets);
    expect(find.text('Youssef Ali'), findsNothing);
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
      then: (t) => _openRow(t, 'ليلى إبراهيم'),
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

  // A money amount is never cut: the biggest a café sees, whole, beside the
  // profile at the iPad and the Windows till, in both languages.
  for (final (size, device) in [(_ipad, 'ipad'), (_windows, 'windows')]) {
    for (final arabic in [false, true]) {
      testWidgets('Spent shows a five-figure amount whole '
          '($device, ${arabic ? 'ar' : 'en'})', (tester) async {
        final bridge = _FakeBridge(arabic: arabic)..spentMinor = 9999999;
        await _shoot(
          tester,
          screen: CustomersScreen(onStartOrder: (_, _) async {}),
          bridge: bridge,
          size: size,
          theme: MadarTheme.light(),
          name: '$device-${arabic ? 'ar' : 'en'}-big-spend',
          then: (t) => _openRow(t, 'Mona Adel'),
        );
        final amount = MadarFormat.money(
          9999999,
          currency: 'EGP',
          locale: arabic ? 'ar' : 'en',
        );
        final shown = find.byWidgetPredicate(
          (w) => w is Text && w.data == amount,
        );
        expect(shown, findsOneWidget, reason: amount);
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: shown, matching: find.byType(RichText)),
        );
        expect(paragraph.didExceedMaxLines, isFalse, reason: 'never cut');
        expect(paragraph.text.toPlainText(), amount);
      });
    }
  }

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
