// The ways of paying, whole: the key on a tile (F1) keeps off the way's name,
// and a split's rows show the name, not its beginning. Arabic, large text and
// narrow columns too.

import 'dart:io';

import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/src/payment_ways.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart' show MaterialApp, Scaffold;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

PaymentMethodView _way(String id, String name, String icon) =>
    PaymentMethodView(
      id: id,
      name: name,
      isCash: id == 'cash',
      icon: icon,
      color: '#7A3FF2',
    );

final List<PaymentMethodView> _en = [
  _way('digital_wallet', 'Digital Wallet', 'wallet'),
  _way('card', 'Card', 'card'),
  _way('cash', 'Cash', 'cash'),
];
final List<PaymentMethodView> _ar = [
  _way('digital_wallet', 'محفظة رقمية', 'wallet'),
  _way('card', 'بطاقة', 'card'),
  _way('cash', 'نقدي', 'cash'),
];

Future<void> _show(
  WidgetTester t,
  Widget child, {
  required bool arabic,
  required double width,
  required double text,
}) async {
  t.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(1280, 1400);
  t.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  await t.pumpWidget(
    MaterialApp(
      theme: MadarTheme.light(),
      home: Directionality(
        textDirection: arabic ? TextDirection.rtl : TextDirection.ltr,
        child: Scaffold(
          body: Center(
            child: SizedBox(width: width, child: child),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

/// [name] shows whole, and no word of it is broken across lines.
void _whole(WidgetTester t, Finder name, String said) {
  final p = t.renderObject<RenderParagraph>(
    find.descendant(of: name, matching: find.byType(RichText), matchRoot: true),
  );
  expect(p.didExceedMaxLines, isFalse, reason: '$said is cut');
  expect(
    p.size.width + 1,
    greaterThanOrEqualTo(p.getMinIntrinsicWidth(double.infinity)),
    reason: 'a word of $said is broken',
  );
}

void main() {
  setUpAll(() async {
    for (final family in [MadarType.fontFamily, MadarType.monoFamily]) {
      final loader = FontLoader('packages/${MadarType.fontPackage}/$family');
      for (final cut in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
        final file = File('../../design_system/assets/fonts/$family-$cut.ttf');
        loader.addFont(file.readAsBytes().then(ByteData.sublistView));
      }
      await loader.load();
    }
  });

  for (final arabic in [false, true]) {
    final ways = arabic ? _ar : _en;
    String tr(String key) => coreWord(key, arabic: arabic);
    for (final text in [1.0, 1.3, 2.0]) {
      for (final width in [300.0, 380.0, 462.0, 552.0]) {
        final tag = '${arabic ? 'ar' : 'en'}, text $text, $width wide';

        testWidgets('the key keeps off the name: $tag', (t) async {
          debugDefaultTargetPlatformOverride = TargetPlatform.linux;
          try {
            for (final picked in [null, ...ways.map((w) => w.id)]) {
              await _show(
                t,
                PaymentWays(
                  methods: ways,
                  selected: picked,
                  split: false,
                  canSplit: false,
                  tr: tr,
                  onSelect: (_) {},
                  onToggleSplit: () {},
                ),
                arabic: arabic,
                width: width,
                text: text,
              );
              for (final (i, w) in ways.indexed) {
                final name = find.text(w.name).first;
                _whole(t, name, w.name);
                final key = t.getRect(find.text('F${i + 1}')).inflate(2);
                expect(
                  key.overlaps(t.getRect(name)),
                  isFalse,
                  reason: 'F${i + 1} over ${w.name}, $picked picked',
                );
              }
            }
          } finally {
            debugDefaultTargetPlatformOverride = null;
          }
        });

        testWidgets('a split names each way: $tag', (t) async {
          await _show(
            t,
            SplitAllocator(
              methods: ways,
              amounts: const {'card': 125000},
              remaining: 5000,
              currency: 'EGP',
              remainingLabel: tr('order.split_remaining'),
              restLabel: tr('charge.rest_here'),
              onAmount: (_, _) {},
              onRest: (_) {},
            ),
            arabic: arabic,
            width: width,
            text: text,
          );
          for (final w in ways) {
            _whole(t, find.text(w.name), w.name);
          }
        });
      }
    }
  }
}
