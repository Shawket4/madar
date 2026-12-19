// Every screen in both languages, on a small phone, a phone and a tablet,
// light and dark: nothing may overflow. With
//   flutter test test/screens_test.dart --dart-define=MADAR_RENDER=true
// it also writes build/shots/*.png.
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tayar/data/mock_backend.dart';

import 'support.dart';

void main() {
  setUpAll(loadFonts);

  const devices = {
    'small': (Size(320, 568), ThemeChoice.light),
    'phone': (Size(390, 844), ThemeChoice.light),
    'dark': (Size(390, 844), ThemeChoice.dark),
    'tablet': (Size(1180, 820), ThemeChoice.light),
  };
  for (final lang in ['ar', 'en']) {
    for (final MapEntry(key: device, value: (size, theme)) in devices.entries) {
      final at = '$lang-$device';
      testWidgets('screens $at', (t) async {
        final a = Walk(t, lang: lang, map: true);
        await a.start(size: size, theme: theme);
        await a.shot('$at-1-offline');
        await a.goOnline();
        await a.shot('$at-2-offer');
        await a.tap('offer.accept');
        await a.openOrder('1042');
        await a.shot('$at-3-order');
        await a.tap('act.pick_up');
        await a.shot('$at-4-early');
        await a.tap('act.early_yes');
        await a.shot('$at-5-carrying');
        await a.tap('act.fail');
        await a.shot('$at-6-reason');
        await t.tapAt(const Offset(10, 60));
        await a.frames();
        await a.tapOn(find.byKey(const ValueKey('next')));
        await a.shot('$at-7-collect');
        await a.tap('act.collected');
        await t.pump(MockRiderBackend.nextOfferAfter);
        await a.frames();
        await a.tap('offer.accept');
        await a.shot('$at-8-active');
        await a.tap('tab.cash');
        await a.shot('$at-9-cash');
        await a.tap('tab.history');
        await a.shot('$at-a-history');
        await a.finish();
      });

      testWidgets('sign-in and settings $at', (t) async {
        final a = Walk(t, lang: lang);
        await a.start(signedIn: false, size: size, theme: theme);
        await a.shot('$at-0-sign-in');
        await t.enterText(find.byType(EditableText), '01012345678');
        await a.tap('sign_in.send');
        await a.shot('$at-0-code');
        await t.enterText(find.byType(EditableText), '123456');
        await a.tapOn(find.widgetWithText(MadarButton, a.w('sign_in.verify')));
        await a.tapOn(find.byType(MadarAvatar).first);
        await a.shot('$at-b-settings');
        await a.finish();
      });
    }
  }
}
