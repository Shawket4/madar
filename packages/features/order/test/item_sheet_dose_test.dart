// The dose on the item sheet: under the sizes, a wheel for each dose the core
// lists (a coffee dose in grams). The sheet decides nothing: the fake core
// below hands it every stop (ticks + a ready label) and where the wheel starts
// for a size, and the tests pin that the sheet shows those and sends back the
// core's own ticks.
//
// - the wheel is there only for an item with a dose;
// - it starts at the size's amount, and a change of size moves it;
// - once dialled it stays put through a change of size;
// - the add carries the dose option and the dialled stop, zero included;
// - a dose nobody touched is not sent (the core makes it at the size's own);
// - an OPTIONAL dose (sugar) starts untouched and is not sent; its named stops
//   are chips that jump the wheel; Clear takes it back to untouched;
// - an item without a dose renders and adds exactly as before.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_order/src/item_detail_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// `--dart-define=MADAR_RENDER=true` writes `build/render/sheet-dose-*.png`.
const _render = bool.fromEnvironment('MADAR_RENDER');

MenuItemView _item(String id, String name) => MenuItemView(
  kind: 'item',
  id: id,
  name: name,
  basePriceMinor: 4500,
  isActive: true,
  allowedAddonIds: const [],
  sizes: const [
    ItemSizeView(id: 's', label: 'Small', priceMinor: 4500, isActive: true),
    ItemSizeView(id: 'l', label: 'Large', priceMinor: 5500, isActive: true),
  ],
  addonSlots: const [],
  optionalFields: const [],
  recipes: const [],
  recipeSteps: const [],
);

/// The stops the fake core lists: 0 to 20 g in halves, as (ticks, label).
/// Written out as a table on purpose: the labels are the CORE's words, and a
/// sheet that formatted its own would not match "17.5".
const _labels = [
  '0.0', '0.5', '1.0', '1.5', '2.0', '2.5', '3.0', '3.5', '4.0', '4.5', //
  '5.0', '5.5', '6.0', '6.5', '7.0', '7.5', '8.0', '8.5', '9.0', '9.5', //
  '10.0', '10.5', '11.0', '11.5', '12.0', '12.5', '13.0', '13.5', '14.0', //
  '14.5', '15.0', '15.5', '16.0', '16.5', '17.0', '17.5', '18.0', '18.5', //
  '19.0', '19.5', '20.0',
];
final List<DoseStopView> _stops = [
  for (final (i, label) in _labels.indexed)
    DoseStopView(ticks: i * 5, label: label),
];

/// Sugar, as the fake core lists it: 0 to 4 tsp in halves, optional, and the
/// four Egyptian stops the server resolved (labels in the core's words).
final List<DoseStopView> _sugarStops = [
  for (var t = 0; t <= 40; t += 5)
    DoseStopView(ticks: t, label: '${t ~/ 10}.${t % 10}'),
];
const _sugarNamed = [
  DoseNamedStopView(ticks: 0, label: 'Sada', amountLabel: '0 tsp'),
  DoseNamedStopView(ticks: 5, label: 'Ala el-riha', amountLabel: '0.5 tsp'),
  DoseNamedStopView(ticks: 10, label: 'Mazboot', amountLabel: '1 tsp'),
  DoseNamedStopView(ticks: 20, label: 'Ziyada', amountLabel: '2 tsp'),
];

/// The same stops as the core words them on an Arabic till: each stop's
/// Arabic name and the unit's Arabic word.
const _sugarNamedAr = [
  DoseNamedStopView(ticks: 0, label: 'سادة', amountLabel: '0 معلقة'),
  DoseNamedStopView(ticks: 5, label: 'ع الريحة', amountLabel: '0.5 معلقة'),
  DoseNamedStopView(ticks: 10, label: 'مظبوط', amountLabel: '1 معلقة'),
  DoseNamedStopView(ticks: 20, label: 'زيادة', amountLabel: '2 معلقة'),
];

/// A dial with more named stops than any sheet fits in one row.
final List<DoseNamedStopView> _manyNamed = [
  for (var t = 0; t <= 40; t += 5)
    DoseNamedStopView(ticks: t, label: 'Level ${t ~/ 5}', amountLabel: '$t'),
];

/// Where the fake core starts the wheel: Small 14 g, Large 18 g, else 16 g.
const _starts = {'Small': 140, 'Large': 180};

class _Fake implements MadarBridge {
  _Fake({this.rtl = false});
  final bool rtl;

  /// Every `cartAddConfigured` / `cartReplaceConfigured` the sheet made.
  final adds = <Map<Symbol, dynamic>>[];

  /// The doses each price preview carried.
  final previewed = <List<DoseSelection>>[];

  /// The sizes the sheet asked the doses for.
  final asked = <String?>[];

  /// The item as this device last sold it.
  LastItemConfig? last;

  /// What the sheet closed with.
  Object? closed;

  @override
  dynamic noSuchMethod(Invocation i) {
    final can = fakeCanInvocation(i, () => currentSession()?.role);
    if (can != null) return can;
    final n = i.memberName;
    final a = i.namedArguments;
    if (n == #tr || n == #trChecked) {
      final key = (a[#key] ?? i.positionalArguments.firstOrNull) as String;
      return coreWord(key, arabic: rtl);
    }
    if (n == #isRtl) return rtl;
    if (n == #lastItemConfig) return last;
    if (n == #locale) return rtl ? 'ar' : 'en';
    if (n == #currentSession) {
      return const SessionSnapshot(
        userId: 'u',
        displayName: 'Sara',
        role: 'teller',
        currencyCode: 'EGP',
        taxRate: 0.14,
        taxInclusive: false,
        serviceChargeRate: 0,
        serviceChargeTaxable: false,
        requireTableForOrders: false,
        online: true,
        permissionsLoaded: true,
      );
    }
    if (n == #listItemDoses) {
      final size = a[#sizeLabel] as String?;
      asked.add(size);
      return Future<List<ItemDoseView>>.value([
        if (a[#itemId] == 'latte')
          ItemDoseView(
            groupId: 'g-dose',
            name: rtl ? 'جرعة القهوة' : 'Coffee dose',
            optionId: 'coffee',
            unit: 'g',
            stops: _stops,
            startTicks: _starts[size] ?? 160,
            unitPriceMinor: 50,
            optional: false,
            namedStops: const [],
          ),
        if (a[#itemId] == 'turkish')
          ItemDoseView(
            groupId: 'g-sugar',
            name: rtl ? 'سكر' : 'Sugar',
            optionId: 'sugar',
            unit: rtl ? 'معلقة' : 'tsp',
            stops: _sugarStops,
            startTicks: 0,
            unitPriceMinor: 0,
            optional: true,
            namedStops: rtl ? _sugarNamedAr : _sugarNamed,
          ),
        if (a[#itemId] == 'many')
          ItemDoseView(
            groupId: 'g-many',
            name: 'Syrup',
            optionId: 'syrup',
            stops: _sugarStops,
            startTicks: 0,
            unitPriceMinor: 0,
            optional: true,
            namedStops: _manyNamed,
          ),
      ]);
    }
    if (n == #previewConfiguredLine) {
      final doses = a[#doses] as List<DoseSelection>;
      previewed.add(doses);
      final qty = a[#qty] as int;
      // A canned figure that moves with the dial, so the footer's price is
      // seen to come from here.
      final unit = 4500 + (doses.isEmpty ? 700 : doses.first.ticks * 5);
      return Future.value(
        LinePreviewView(
          unitTotalMinor: unit,
          extrasMinor: unit - 4500,
          lineTotalMinor: unit * qty,
          qty: qty,
          baseMinor: 4500,
          sizeLabel: a[#sizeLabel] as String?,
          sizeDeltaMinor: 0,
          paid: const [],
          summary: const [],
        ),
      );
    }
    if (n == #cartAddConfigured || n == #cartReplaceConfigured) {
      adds.add(Map.of(a));
      return Future<List<CartLineView>>.value(const []);
    }
    if (n == #validateItemSelections) {
      return Future<List<GroupViolationView>>.value(const []);
    }
    if (n == #cartLines) return Future<List<CartLineView>>.value(const []);
    if (n == #cartTotals) {
      return Future<CartTotals>.value(
        const CartTotals(
          itemCount: 0,
          subtotalMinor: 0,
          discountMinor: 0,
          taxMinor: 0,
          serviceChargeMinor: 0,
          totalMinor: 0,
        ),
      );
    }
    if (n == #cartMeta) {
      return Future<CartMeta>.value(const CartMeta(name: ''));
    }
    if (n == #cartSetMeta) return Future<void>.value();
    if (n == #ownOpenTill) return null;
    if (n == #currentTill || n == #refreshTill) {
      return Future<TillView?>.value();
    }
    return null;
  }
}

Future<_Fake> _open(
  WidgetTester tester, {
  String item = 'latte',
  CartLineView? editLine,
  ComboPickInput? pick,
  LastItemConfig? last,
  bool ar = false,
  bool dark = false,
  Size size = const Size(1194, 834),
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final fake = _Fake(rtl: ar)..last = last;
  final container = ProviderContainer(
    overrides: [bridgeProvider.overrideWithValue(fake)],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: dark ? MadarTheme.dark() : MadarTheme.light(),
        locale: Locale(ar ? 'ar' : 'en'),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => RepaintBoundary(
          key: const ValueKey('shot'),
          child: Directionality(
            textDirection: ar ? TextDirection.rtl : TextDirection.ltr,
            child: child!,
          ),
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async =>
                    fake.closed = await showMadarSheet<Object>(
                      context,
                      size: SheetSize.hug,
                      builder: (_) => ItemDetailSheet(
                        item: _item(item, switch (item) {
                          'latte' => 'Latte',
                          'turkish' => 'Turkish Coffee',
                          'many' => 'Syrup drink',
                          _ => 'Tea',
                        }),
                        addons: const [],
                        editLine: editLine,
                        pick: pick,
                      ),
                    ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await _settle(tester);
  return fake;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text).first);
  await _settle(tester);
  await tester.tap(find.text(text).first);
  await _settle(tester);
}

/// The stop the wheel rests on, as the core labelled it.
String _resting(WidgetTester tester) {
  final wheel = tester.widget<MadarWheel>(find.byType(MadarWheel));
  return wheel.labels[wheel.index];
}

/// Turn the wheel by whole rows (down the list = a larger amount).
Future<void> _turn(WidgetTester tester, int rows) async {
  await tester.ensureVisible(find.byType(MadarWheel));
  await _settle(tester);
  await tester.drag(
    find.byType(MadarWheel),
    Offset(0, -rows * MadarWheel.rowExtent),
  );
  await _settle(tester);
}

/// The Windows till's window, maximised on a 1366 × 768 screen.
const _windows = Size(1366, 728);

/// A named stop's chip box: its decoration (fill and border).
BoxDecoration _chipBox(WidgetTester tester, String group, int ticks) {
  final box = tester.widget<Container>(
    find
        .descendant(
          of: find.byKey(ValueKey('dose-stop:$group:$ticks')),
          matching: find.byType(Container),
        )
        .first,
  );
  return box.decoration! as BoxDecoration;
}

/// The theme's colours where that stop's chip is.
MadarColors _colors(WidgetTester tester, String group, int ticks) =>
    tester.element(find.byKey(ValueKey('dose-stop:$group:$ticks'))).madarColors;

/// Is that stop's chip the picked one (filled with the accent)?
bool _picked(WidgetTester tester, String group, int ticks) =>
    _chipBox(tester, group, ticks).color ==
    _colors(tester, group, ticks).accent;

CartLineView _line({required int ticks, required bool dialled}) => CartLineView(
  key: 'k',
  itemId: 'latte',
  name: 'Latte',
  sizeLabel: 'Small',
  addons: [
    CartAddonView(
      addonItemId: 'coffee',
      name: 'Coffee',
      qty: 1,
      priceModifierMinor: 0,
      dose: CartDoseView(
        ticks: ticks,
        decimals: 1,
        dialled: dialled,
        optional: false,
      ),
    ),
  ],
  optionals: const [],
  unitPriceMinor: 4500,
  qty: 1,
  lineTotalMinor: 4500,
  kind: 'item',
  parts: const [],
  dealCutMinor: 0,
);

Future<void> _loadFonts() async {
  const cuts = ['Regular', 'Medium', 'SemiBold', 'Bold'];
  const dir = '../../design_system/assets/fonts';
  for (final family in [MadarType.fontFamily, MadarType.monoFamily]) {
    final loader = FontLoader('packages/${MadarType.fontPackage}/$family');
    for (final cut in cuts) {
      final file = File('$dir/$family-$cut.ttf');
      if (!file.existsSync()) return;
      loader.addFont(file.readAsBytes().then(ByteData.sublistView));
    }
    await loader.load();
  }
}

Future<void> _capture(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull, reason: '$name laid out cleanly');
  if (!_render) return;
  final boundary =
      tester.renderObject(find.byKey(const ValueKey('shot')))
          as RenderRepaintBoundary;
  final bytes = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    return await image.toByteData(format: ui.ImageByteFormat.png);
  });
  final dir = Directory('build/render')..createSync(recursive: true);
  File('${dir.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
}

void main() {
  setUpAll(_loadFonts);

  for (final (tag, size, ar, dark) in [
    ('ipad-en', const Size(1194, 834), false, false),
    ('phone-ar-dark', const Size(390, 844), true, true),
  ]) {
    testWidgets('the dose dial lays out · $tag', (tester) async {
      await _open(tester, ar: ar, dark: dark, size: size);
      await _tap(tester, 'Small');
      await _turn(tester, 7);
      expect(_resting(tester), '17.5');
      await _capture(tester, 'sheet-dose-$tag');
    });
  }

  testWidgets('an item with a dose shows its wheel under the sizes, named', (
    tester,
  ) async {
    await _open(tester);
    expect(find.byType(MadarWheel), findsOneWidget);
    expect(find.text('COFFEE DOSE'), findsOneWidget);
    final wheel = tester.widget<MadarWheel>(find.byType(MadarWheel));
    expect(wheel.labels, _labels, reason: "the core's stops, in its words");
    expect(wheel.suffix, 'g');
    expect(wheel.semanticLabel, 'Coffee dose');
    // Under the size row, above everything else.
    final size = tester.getTopLeft(find.text('Small').first).dy;
    expect(tester.getTopLeft(find.byType(MadarWheel)).dy, greaterThan(size));
    // No size picked yet: the core's start for no size.
    expect(_resting(tester), '16.0');
  });

  testWidgets('it starts at the size and a change of size moves it', (
    tester,
  ) async {
    final fake = await _open(tester);
    await _tap(tester, 'Small');
    expect(_resting(tester), '14.0');
    await _tap(tester, 'Large');
    expect(_resting(tester), '18.0');
    expect(fake.asked, [null, 'Small', 'Large'], reason: 'the core says where');
    // Nobody dialled: the add says nothing about the dose.
    await _tap(tester, 'Add to cart');
    expect(fake.adds.single[#doses], isEmpty);
    expect(fake.adds.single[#sizeLabel], 'Large');
  });

  testWidgets('a dialled dose is sent, priced by the core, and stays put', (
    tester,
  ) async {
    final fake = await _open(tester);
    await _tap(tester, 'Small');
    await _turn(tester, 7); // 14.0 → 17.5, seven half-gram stops
    expect(_resting(tester), '17.5');
    expect(fake.previewed.last.single.ticks, 175);
    // The footer shows the core's figure for that dial (4500 + 175 × 5).
    expect(find.textContaining('53.75'), findsWidgets);
    // Dialled: a new size no longer moves it.
    await _tap(tester, 'Large');
    expect(_resting(tester), '17.5');

    await _tap(tester, 'Add to cart');
    final doses = fake.adds.single[#doses] as List<DoseSelection>;
    expect(doses, hasLength(1));
    expect(doses.single.optionId, 'coffee');
    expect(doses.single.ticks, 175);
    expect(fake.adds.single[#addons], isEmpty, reason: 'never an add-on tick');
  });

  testWidgets('a dose dialled down to nothing is sent as zero', (tester) async {
    final fake = await _open(tester);
    await _tap(tester, 'Small');
    await _turn(tester, -60); // past the first stop: it rests on it
    expect(_resting(tester), '0.0');
    await _tap(tester, 'Add to cart');
    final doses = fake.adds.single[#doses] as List<DoseSelection>;
    expect(doses.single.optionId, 'coffee');
    expect(doses.single.ticks, 0);
  });

  testWidgets("a combo's pick is dialled, and keeps it when opened again", (
    tester,
  ) async {
    const pick = ComboPickInput(
      slotId: 'drink',
      itemId: 'latte',
      sizeLabel: 'Small',
      qty: 1,
      addons: [],
      doses: [],
      optionalFieldIds: [],
    );
    var fake = await _open(tester, pick: pick);
    expect(_resting(tester), '14.0');
    await _turn(tester, 7);
    await _tap(tester, 'Done');
    final dialled = fake.closed! as ComboPickInput;
    expect(dialled.doses.single.optionId, 'coffee');
    expect(dialled.doses.single.ticks, 175);

    await tester.pumpWidget(const SizedBox());
    fake = await _open(tester, pick: dialled);
    expect(_resting(tester), '17.5');
    await _tap(tester, 'Done');
    expect((fake.closed! as ComboPickInput).doses.single.ticks, 175);
  });

  testWidgets('"Last" puts the dial where it was', (tester) async {
    final fake = await _open(
      tester,
      last: const LastItemConfig(
        sizeLabel: 'Small',
        addons: [],
        doses: [DoseSelection(optionId: 'coffee', ticks: 175)],
        optionalFieldIds: [],
        words: 'Small · Coffee 17.5 g',
        text: 'Last: Small · Coffee 17.5 g',
      ),
    );
    await _tap(tester, 'Last: Small · Coffee 17.5 g');
    expect(_resting(tester), '17.5');
    await _tap(tester, 'Add to cart');
    expect((fake.adds.single[#doses] as List<DoseSelection>).single.ticks, 175);
  });

  testWidgets('editing a line: a dialled dose is kept, another follows', (
    tester,
  ) async {
    var fake = await _open(tester, editLine: _line(ticks: 120, dialled: true));
    expect(_resting(tester), '12.0');
    await _tap(tester, 'Large');
    expect(_resting(tester), '12.0');
    await _tap(tester, 'Update item');
    expect(fake.adds.single[#lineKey], 'k');
    expect((fake.adds.single[#doses] as List<DoseSelection>).single.ticks, 120);

    // A line whose dose was the size's own: it follows the size again.
    await tester.pumpWidget(const SizedBox());
    fake = await _open(tester, editLine: _line(ticks: 140, dialled: false));
    expect(_resting(tester), '14.0');
    await _tap(tester, 'Large');
    expect(_resting(tester), '18.0');
    await _tap(tester, 'Update item');
    expect(fake.adds.single[#doses], isEmpty);
  });

  for (final (tag, size, ar, dark) in [
    ('ipad-en', const Size(1194, 834), false, false),
    ('phone-ar-dark', const Size(390, 844), true, true),
    ('windows-en', _windows, false, false),
  ]) {
    testWidgets('the sugar chips lay out · $tag', (tester) async {
      await _open(tester, item: 'turkish', ar: ar, dark: dark, size: size);
      await _capture(tester, 'sheet-sugar-untouched-$tag');
      await tester.tap(find.byKey(const ValueKey('dose-stop:g-sugar:10')));
      await _settle(tester);
      await _capture(tester, 'sheet-sugar-mazboot-$tag');
    });
  }

  testWidgets('an optional dose starts untouched and is not sent', (
    tester,
  ) async {
    final fake = await _open(tester, item: 'turkish');
    expect(find.byKey(const ValueKey('dose-not-set:g-sugar')), findsOneWidget);
    expect(find.text('Not set'), findsOneWidget);
    expect(find.byKey(const ValueKey('dose-clear:g-sugar')), findsNothing);
    // Every named stop is a chip, none chosen.
    for (final stop in _sugarNamed) {
      final chip = find.byKey(ValueKey('dose-stop:g-sugar:${stop.ticks}'));
      expect(
        find.descendant(of: chip, matching: find.text(stop.label)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: chip, matching: find.text(stop.amountLabel)),
        findsOneWidget,
      );
      expect(_picked(tester, 'g-sugar', stop.ticks), isFalse);
    }
    await _tap(tester, 'Small');
    await _tap(tester, 'Add to cart');
    expect(fake.adds.single[#doses], isEmpty, reason: 'no sugar line at all');
  });

  testWidgets('a named stop jumps the wheel and is sent; Clear takes it back', (
    tester,
  ) async {
    final fake = await _open(tester, item: 'turkish');
    await tester.tap(find.byKey(const ValueKey('dose-stop:g-sugar:10')));
    await _settle(tester);
    expect(_resting(tester), '1.0', reason: 'the wheel jumped to Mazboot');
    expect(_picked(tester, 'g-sugar', 10), isTrue);
    expect(fake.previewed.last.single.ticks, 10);
    // Sada, the zero, is an answer and is sent as one.
    await tester.tap(find.byKey(const ValueKey('dose-stop:g-sugar:0')));
    await _settle(tester);
    await _tap(tester, 'Small');
    await _tap(tester, 'Add to cart');
    final doses = fake.adds.single[#doses] as List<DoseSelection>;
    expect((doses.single.optionId, doses.single.ticks), ('sugar', 0));

    // Clear: untouched again, nothing sent.
    await tester.pumpWidget(const SizedBox());
    final again = await _open(tester, item: 'turkish');
    await tester.tap(find.byKey(const ValueKey('dose-stop:g-sugar:20')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('dose-clear:g-sugar')));
    await _settle(tester);
    expect(find.text('Not set'), findsOneWidget);
    await _tap(tester, 'Small');
    await _tap(tester, 'Add to cart');
    expect(again.adds.single[#doses], isEmpty);
  });

  testWidgets('untouched, a tap on the wheel dials where it rests', (
    tester,
  ) async {
    final fake = await _open(tester, item: 'turkish');
    expect(find.text('Not set'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dose-wheel-tap:g-sugar')));
    await _settle(tester);
    expect(find.text('Not set'), findsNothing, reason: 'dialled at its start');
    await _tap(tester, 'Small');
    await _tap(tester, 'Add to cart');
    final doses = fake.adds.single[#doses] as List<DoseSelection>;
    expect((doses.single.optionId, doses.single.ticks), ('sugar', 0));
  });

  testWidgets('untouched, the wheel still turns under a drag', (tester) async {
    final fake = await _open(tester, item: 'turkish');
    await _turn(tester, 2);
    expect(_resting(tester), '1.0');
    expect(find.text('Not set'), findsNothing);
    expect(fake.previewed.last.single.ticks, 10);
  });

  testWidgets("the untouched words are the core's, in Arabic too", (
    tester,
  ) async {
    await _open(tester, item: 'turkish', ar: true);
    expect(
      find.text(coreWord('order.dose_not_set', arabic: true)),
      findsOneWidget,
    );
    expect(
      coreWord('order.dose_not_set', arabic: true),
      isNot('order.dose_not_set'),
    );
  });

  testWidgets('every stop looks like a chip, picked or not', (tester) async {
    await _open(tester, item: 'turkish');
    final colors = _colors(tester, 'g-sugar', 0);
    for (final stop in _sugarNamed) {
      final box = _chipBox(tester, 'g-sugar', stop.ticks);
      expect(box.color, colors.surfaceAlt, reason: '${stop.label} unpicked');
      expect(box.border, isNotNull, reason: 'outlined, not plain text');
    }
    await tester.tap(find.byKey(const ValueKey('dose-stop:g-sugar:10')));
    await _settle(tester);
    final picked = _chipBox(tester, 'g-sugar', 10);
    expect(picked.color, colors.accent, reason: 'filled when picked');
    expect(picked.border, isNull);
    for (final t in [0, 5, 20]) {
      expect(_chipBox(tester, 'g-sugar', t).border, isNotNull);
    }
  });

  for (final (tag, size) in [
    ('phone', const Size(390, 844)),
    ('ipad', const Size(1194, 834)),
    ('windows', _windows),
  ]) {
    for (final ar in [false, true]) {
      testWidgets(
        'the stops sit in one row, never wrapped · $tag${ar ? ' ar' : ''}',
        (tester) async {
          await _open(tester, item: 'turkish', size: size, ar: ar);
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const ValueKey('dose-stops-row:g-sugar')),
            findsOneWidget,
            reason: 'four sugar levels fit the sheet: no scrolling',
          );
          final rects = [
            for (final s in _sugarNamed)
              tester.getRect(
                find.byKey(ValueKey('dose-stop:g-sugar:${s.ticks}')),
              ),
          ];
          expect(
            rects.map((r) => r.top).toSet(),
            hasLength(1),
            reason: 'one line',
          );
          expect(
            rects.map((r) => r.width.round()).toSet(),
            hasLength(1),
            reason: 'equal widths',
          );
          final row = tester.getRect(
            find.byKey(const ValueKey('dose-stops-row:g-sugar')),
          );
          for (final r in rects) {
            expect(
              r.left >= row.left - 0.5 && r.right <= row.right + 0.5,
              isTrue,
            );
          }
        },
      );
    }
  }

  testWidgets('more stops than fit scroll sideways in one row', (tester) async {
    await _open(tester, item: 'many', size: const Size(390, 844));
    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey('dose-stops-scroll:g-many')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('dose-stops-row:g-many')), findsNothing);
    final tops = {
      for (final s in _manyNamed.take(3))
        tester.getRect(find.byKey(ValueKey('dose-stop:g-many:${s.ticks}'))).top,
    };
    expect(tops, hasLength(1), reason: 'one line, not a wrap');
  });

  testWidgets(
    'in Arabic the stops read the Arabic names and unit, right to left',
    (tester) async {
      await _open(
        tester,
        item: 'turkish',
        ar: true,
        size: const Size(390, 844),
      );
      for (final stop in _sugarNamedAr) {
        final chip = find.byKey(ValueKey('dose-stop:g-sugar:${stop.ticks}'));
        expect(
          find.descendant(of: chip, matching: find.text(stop.label)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: chip, matching: find.text(stop.amountLabel)),
          findsOneWidget,
        );
      }
      for (final english in [
        'Sada',
        'Ala el-riha',
        'Mazboot',
        'Ziyada',
        'tsp',
      ]) {
        expect(find.textContaining(english), findsNothing, reason: english);
      }
      final x = [
        for (final s in _sugarNamedAr)
          tester
              .getCenter(find.byKey(ValueKey('dose-stop:g-sugar:${s.ticks}')))
              .dx,
      ];
      for (var i = 1; i < x.length; i++) {
        expect(
          x[i] < x[i - 1],
          isTrue,
          reason: 'least on the right, in reading order',
        );
      }
    },
  );

  testWidgets('an item without a dose renders and adds as before', (
    tester,
  ) async {
    final fake = await _open(tester, item: 'tea');
    expect(find.byType(MadarWheel), findsNothing);
    expect(find.byType(ItemDoseDial), findsNothing);
    await _tap(tester, 'Small');
    await _tap(tester, 'Add to cart');
    expect(fake.adds.single[#doses], isEmpty);
    expect(fake.adds.single[#addons], isEmpty);
    expect(fake.previewed.every((d) => d.isEmpty), isTrue);
  });
}
