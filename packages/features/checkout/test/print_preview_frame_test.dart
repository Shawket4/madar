// The print preview's two actions (Print, Done): side by side while each
// says its words whole in its half, one over the other where it cannot.
// "Send whole cart to kitchen" does not fit half of a phone, or half of the
// Sell screen's panel on a portrait tablet, and read "Send whole c…".

import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

class _Fake implements MadarBridge {
  @override
  dynamic noSuchMethod(Invocation i) {
    if (i.memberName == #tr) {
      return coreWord(i.namedArguments[#key] as String);
    }
    if (i.memberName == #isRtl) return false;
    return null;
  }
}

Future<void> _frame(
  WidgetTester tester, {
  required double width,
  required String printLabel,
  double textScale = 1,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(width, 700);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [bridgeProvider.overrideWithValue(_Fake())],
      child: MaterialApp(
        theme: MadarTheme.light(),
        home: Scaffold(
          body: PrintPreviewFrame(
            title: 'Preview',
            printLabel: printLabel,
            printing: false,
            onPrint: () {},
            paper: const SizedBox(height: 200),
          ),
        ),
      ),
    ),
  );
  expect(tester.takeException(), isNull);
}

bool _whole(WidgetTester tester, String label) => !tester
    .renderObject<RenderParagraph>(
      find.descendant(of: find.text(label), matching: find.byType(RichText)),
    )
    .didExceedMaxLines;

/// The design system's Plex faces: the frame measures its buttons' words, and
/// the test font is not the width a till shows.
Future<void> _loadFonts() async {
  const cuts = ['Regular', 'Medium', 'SemiBold', 'Bold'];
  for (final family in [MadarType.fontFamily, MadarType.monoFamily]) {
    final loader = FontLoader('packages/${MadarType.fontPackage}/$family');
    for (final cut in cuts) {
      final file = File('../../design_system/assets/fonts/$family-$cut.ttf');
      loader.addFont(file.readAsBytes().then(ByteData.sublistView));
    }
    await loader.load();
  }
}

void main() {
  setUpAll(_loadFonts);
  final whole = coreWord('printing.cart_chit');
  final done = coreWord('order.done');
  Rect button(WidgetTester tester, String label) => tester.getRect(
    find.byWidgetPredicate((w) => w is MadarButton && w.label == label),
  );

  testWidgets('a short label with room: side by side, as it was', (
    tester,
  ) async {
    final receipt = coreWord('receipt.print');
    await _frame(tester, width: 430, printLabel: receipt);
    expect(
      button(tester, receipt).center.dy,
      closeTo(button(tester, done).center.dy, 0.5),
    );
    expect(_whole(tester, receipt), isTrue);
    expect(_whole(tester, done), isTrue);
  });

  testWidgets('"Print receipt" on a 390 phone was cut by two points in its '
      'half: it goes over Done', (tester) async {
    final receipt = coreWord('receipt.print');
    await _frame(tester, width: 390, printLabel: receipt);
    expect(_whole(tester, receipt), isTrue);
    expect(
      button(tester, done).top,
      greaterThanOrEqualTo(button(tester, receipt).bottom),
    );
  });

  for (final (label, width, scale) in const [
    ('a phone', 390.0, 1.0),
    ("a portrait tablet's panel", 421.0, 1.0),
    ("an iPad's panel at text ×1.6", 765.0, 1.6),
  ]) {
    testWidgets('"$whole" in $label: over Done, and whole', (tester) async {
      await _frame(tester, width: width, printLabel: whole, textScale: scale);
      expect(_whole(tester, whole), isTrue);
      expect(_whole(tester, done), isTrue);
      expect(
        button(tester, done).top,
        greaterThanOrEqualTo(button(tester, whole).bottom),
      );
      expect(button(tester, whole).height, Metrics.buttonHeight);
    });
  }

  testWidgets('"$whole" in an iPad\u2019s panel: beside Done, and whole', (
    tester,
  ) async {
    await _frame(tester, width: 765, printLabel: whole);
    expect(_whole(tester, whole), isTrue);
    expect(
      button(tester, whole).center.dy,
      closeTo(button(tester, done).center.dy, 0.5),
    );
  });
}
