// The app's screens over the real core: the only test in which both halves are
// the ones that ship. It needs the library for this machine:
//
//   cd rust-core && cargo rustc -p madar_frb_tayar --lib --crate-type cdylib
//   cd apps/tayar && flutter test qa_test \
//     --dart-define=TAYAR_LIB=<target>/debug/libmadar_frb_tayar.so
//
// With --dart-define=MADAR_RENDER=true it also writes build/shots/real-*.png.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge_tayar/rust_bridge_tayar.dart' as rust;
import 'package:tayar/app.dart';
import 'package:tayar/core/bridge_tayar.dart';
import 'package:tayar/core/tayar_core.dart';
import 'package:tayar/map/map_files.dart';
import 'package:tayar/providers.dart';
import 'package:tayar/screens/scan_camera.dart';

import '../test/support.dart' show loadFonts, render;

const _library = String.fromEnvironment('TAYAR_LIB');

void main() {
  setUpAll(() async {
    expect(File(_library).existsSync(), isTrue, reason: 'TAYAR_LIB: $_library');
    await loadFonts();
    await rust.BridgeTayar.initForTest(_library);
  });

  for (final lang in ['ar', 'en']) {
    testWidgets('an evening of the demo, $lang', (t) async {
      final dir = Directory.systemTemp.createTempSync('tayar-app-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final core = (await t.runAsync(
        () => BridgeTayar.open(
          dir: dir.path,
          baseUrl: 'http://127.0.0.1:9',
          lang: lang,
          installId: '5b0a7a6e-1b1e-4b7e-9a55-0123456789ab',
          platform: 'android',
          keepToken: (_) async {},
        ),
      ))!;
      t.view
        ..physicalSize = const Size(360, 800) * 3
        ..devicePixelRatio = 3;
      addTearDown(t.view.reset);
      debugDisableShadows = !render;
      await t.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('shot'),
          child: ProviderScope(
            overrides: [
              tayarCoreProvider.overrideWithValue(core),
              mapFilesProvider.overrideWith((_) => null),
              scanViewProvider.overrideWithValue(
                ({required onCode}) => const CameraGround(),
              ),
            ],
            child: const TayarApp(),
          ),
        ),
      );

      // The core answers from its own threads, so a tap is given real time.
      Future<void> settle() async {
        for (var i = 0; i < 12; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await t.pump(const Duration(milliseconds: 60));
        }
        expect(t.takeException(), isNull);
      }

      Future<void> tap(String key) async {
        final f = find.text(core.tr(key)).last;
        await t.ensureVisible(f);
        await t.pump();
        await t.tap(f);
        await settle();
      }

      Future<void> shot(String name) async {
        if (!render) return;
        final at = t.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('shot')),
        );
        await t.runAsync(() async {
          final image = await at.toImage(pixelRatio: 2);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File('build/shots/real-$lang-$name.png')
            ..createSync(recursive: true)
            ..writeAsBytesSync(png!.buffer.asUint8List());
        });
      }

      Stop first() => core.picture().stops.firstWhere((s) => s.number == 'D41');

      await settle();
      await shot('1-scan');
      await tap('tayar.scan.demo');
      expect(core.picture().demo, isTrue);
      await shot('2-orders');

      await t.tap(find.textContaining(first().name!).first);
      await settle();
      await shot('3-order');
      final Picture(:bringMinor, :stillMinor) = core.picture();
      await tap('tayar.order.not_delivered');
      await shot('4-why');
      await tap('tayar.door.refused');
      await settle();
      expect(first().state, StopState.notDelivered);
      // Nothing was taken there, and nothing is to be taken any more.
      expect(core.picture().bringMinor, bringMinor);
      expect(core.picture().stillMinor, stillMinor - first().collectMinor);
      await shot('5-said');

      t.element(find.byType(TayarApp));
      ProviderScope.containerOf(
        t.element(find.byType(TayarApp)),
      ).read(routerProvider).go('/cash');
      await settle();
      expect(find.text(core.picture().bringLabel), findsWidgets);
      await shot('6-cash');
      await t.pumpWidget(const SizedBox());
      debugDisableShadows = true;
    });
  }
}
