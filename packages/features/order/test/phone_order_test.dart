// An order taken by phone: it is priced to the picked zone, sent once with what
// the teller typed, and a price that moved is shown before it is saved again.

import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_order/src/phone_order_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _saved = DeliveryOrderView(
  byPhone: true,
  id: 'o1',
  orderRef: 'D-1',
  channel: 'outside',
  status: 'confirmed',
  customerName: 'Sara',
  customerPhone: '201000000000',
  subtotalMinor: 20000,
  discountMinor: 0,
  deliveryFeeMinor: 2500,
  taxMinor: 0,
  taxInclusive: false,
  totalMinor: 22500,
  itemCount: 2,
  lines: [],
  createdAt: '2026-12-20T10:00:00Z',
  extraPrepMinutes: 0,
  isTerminal: false,
  contactOverride: false,
);

class _Fake implements MadarBridge {
  _Fake({this.arabic = false, this.zones = _two});

  static const _two = [
    PhoneZoneView(id: 'near', name: 'Near', feeMinor: 2500),
    PhoneZoneView(id: 'far', name: 'Far', feeMinor: 6000),
  ];

  final bool arabic;
  final List<PhoneZoneView> zones;
  final List<PhoneOrderDraft> sent = [];
  int subtotal = 20000;

  /// The first save is refused: the total moved.
  bool moveOnce = false;

  @override
  String phoneOrderKey() => 'key-1';

  @override
  Future<List<PhoneZoneView>> phoneOrderZones() async => zones;

  @override
  Future<PhoneQuoteView> phoneOrderQuote({
    required String zoneId,
    String? tableId,
  }) async {
    final fee = zones.firstWhere((z) => z.id == zoneId).feeMinor;
    return PhoneQuoteView(
      subtotalMinor: subtotal,
      discountMinor: 0,
      taxMinor: 0,
      taxInclusive: false,
      deliveryFeeMinor: fee,
      totalMinor: subtotal + fee,
    );
  }

  @override
  Future<DeliveryOrderView> phoneOrderCreate({
    required PhoneOrderDraft draft,
    String? tableId,
  }) async {
    sent.add(draft);
    if (moveOnce) {
      moveOnce = false;
      subtotal = 21000;
      throw const MadarError.server(
        status: 409,
        detail: 'changed',
        code: 'DELIVERY_TOTAL_CHANGED',
      );
    }
    return _saved;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName;
    final a = invocation.namedArguments;
    if (name == #tr || name == #trChecked) {
      return coreWord(a[#key] as String? ?? '', arabic: arabic);
    }
    if (name == #humanMessage) return 'refused';
    if (name == #isRtl) return arabic;
    if (name == #appRoute) return AppRoute.order;
    if (name == #locale) return arabic ? 'ar' : 'en';
    return null;
  }
}

Future<void> _pump(
  WidgetTester tester,
  _Fake bridge, {
  Size size = const Size(390, 844),
  double text = 1,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [bridgeProvider.overrideWithValue(bridge)],
      child: MaterialApp(
        theme: MadarTheme.light(),
        locale: Locale(bridge.arabic ? 'ar' : 'en'),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const Material(child: PhoneOrderSheet(tableId: null)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _key(String k) => find.byKey(ValueKey(k));

MadarMoneyBar _bar(WidgetTester tester) =>
    tester.widget<MadarMoneyBar>(_key('phone-order-save'));

Future<void> _type(WidgetTester tester, String key, String text) =>
    tester.enterText(
      find.descendant(of: _key(key), matching: find.byType(EditableText)),
      text,
    );

Future<void> _fill(WidgetTester tester) async {
  await _type(tester, 'phone-order-name', 'Sara');
  await _type(tester, 'phone-order-phone', '01000000000');
  await _type(tester, 'phone-order-address', '12 Abbas El Akkad, 2nd floor');
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

/// The app's own letters: the test font is far wider, and would judge the
/// layout by words nobody sees.
Future<void> _loadFonts() async {
  const dir = '../../design_system/assets/fonts';
  for (final family in [MadarType.fontFamily, MadarType.monoFamily]) {
    final loader = FontLoader('packages/${MadarType.fontPackage}/$family');
    for (final file in Directory(dir).listSync().whereType<File>()) {
      if (file.path.split('/').last.startsWith(family)) {
        loader.addFont(file.readAsBytes().then(ByteData.sublistView));
      }
    }
    await loader.load();
  }
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('it waits for who, where and the zone, then is sent as typed', (
    tester,
  ) async {
    final bridge = _Fake();
    await _pump(tester, bridge);
    expect(_bar(tester).enabled, isFalse);
    await _fill(tester);
    expect(_bar(tester).enabled, isFalse, reason: 'no zone, so no fee yet');

    await _tap(tester, 'zone-far');
    expect(_bar(tester).amountMinor, 26000);
    await _tap(tester, 'zone-near');
    expect(_bar(tester).amountMinor, 22500);

    await _tap(tester, 'phone-order-save');
    final d = bridge.sent.single;
    expect(
      (d.zoneId, d.customerName, d.customerPhone, d.address),
      ('near', 'Sara', '01000000000', '12 Abbas El Akkad, 2nd floor'),
    );
    expect(
      (d.paymentHint, d.quotedTotalMinor, d.key),
      ('cash', 22500, 'key-1'),
    );
  });

  testWidgets('a price that moved is shown, and the same order is saved', (
    tester,
  ) async {
    final bridge = _Fake()..moveOnce = true;
    await _pump(tester, bridge);
    await _fill(tester);
    await _tap(tester, 'zone-near');
    await _tap(tester, 'phone-order-save');
    expect(_bar(tester).amountMinor, 23500);
    expect(find.byType(NoticeBanner), findsOneWidget);
    expect(find.text('Sara'), findsOneWidget, reason: 'nothing typed is lost');

    await _tap(tester, 'phone-order-save');
    expect(bridge.sent.map((d) => d.quotedTotalMinor), [22500, 23500]);
    expect(bridge.sent.map((d) => d.key).toSet(), {'key-1'});
  });

  testWidgets('a branch with no zones says so and cannot save', (tester) async {
    await _pump(tester, _Fake(zones: const []));
    await _fill(tester);
    expect(find.text(coreWord('phone_order.no_zones')), findsOneWidget);
    expect(_bar(tester).enabled, isFalse);
  });

  testWidgets('it fits a phone and a tablet, in Arabic and larger text', (
    tester,
  ) async {
    for (final size in const [Size(360, 640), Size(834, 1194)]) {
      for (final text in const [1.0, 1.6]) {
        for (final arabic in const [false, true]) {
          await tester.pumpWidget(const SizedBox());
          final bridge = _Fake(arabic: arabic);
          await _pump(tester, bridge, size: size, text: text);
          await _tap(tester, 'zone-near');
          expect(tester.takeException(), isNull, reason: '$size $text $arabic');
        }
      }
    }
  });
}
