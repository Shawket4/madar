/// The app on a phone, walked through by a test on the fake core.
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl_platform_interface/maplibre_gl_platform_interface.dart'
    show MapLibrePlatform;
import 'package:tayar/app.dart';
import 'package:tayar/map/map_files.dart';
import 'package:tayar/providers.dart';
import 'package:tayar/screens/scan_camera.dart';

import 'fake/fake_map.dart';
import 'fake/fake_tayar.dart';

/// `--dart-define=MADAR_RENDER=true`: the walks also write build/shots/*.png.
const render = bool.fromEnvironment('MADAR_RENDER');

/// The real faces, so text measures as it does on a phone.
Future<void> loadFonts() async {
  await loadStreets();
  const ds = '../../packages/design_system/assets/fonts';
  for (final family in [MadarType.fontFamily, MadarType.monoFamily]) {
    final loader = FontLoader('packages/${MadarType.fontPackage}/$family');
    for (final cut in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(
        File('$ds/$family-$cut.ttf').readAsBytes().then(ByteData.sublistView),
      );
    }
    await loader.load();
  }
  final lucide = FontLoader('packages/lucide_icons_flutter/Lucide')
    ..addFont(
      rootBundle.load('packages/lucide_icons_flutter/assets/lucide.ttf'),
    );
  await lucide.load();
}

class FakeRinger implements Ringer {
  FakeRinger({this.on = true});

  bool? on;
  int asked = 0;

  @override
  Future<bool?> rings() async => on;

  @override
  Future<void> allow() async {
    asked++;
    on = true;
  }
}

/// A walk through the app: taps by the words on screen.
class Walk {
  Walk(
    this.t, {
    FakeTayar? core,
    FakeRinger? ringer,
    this.scan,
    this.map = false,
  }) : core = core ?? FakeTayar(),
       ringer = ringer ?? FakeRinger();

  final WidgetTester t;
  final FakeTayar core;
  final FakeRinger ringer;

  /// Stands where the camera would.
  final Widget? scan;

  /// This phone holds the branch's map.
  final bool map;

  /// Links handed to the phone, and whether it can open them.
  final links = <Uri>[];
  bool opens = true;

  /// What was asked of the phone itself: `ring`, `about`…
  final asked = <String>[];

  /// Hands a code to the scan screen, as the camera would.
  late ValueChanged<String> show;

  static const ValueKey<String> camera = ValueKey('camera');

  Future<void> start({
    Size size = const Size(360, 800),
    ThemeChoice theme = ThemeChoice.light,
    double text = 1,
    EdgeInsets inset = const EdgeInsets.only(top: 24, bottom: 16),
  }) async {
    FakeViewPadding pad(EdgeInsets e) => FakeViewPadding(
      left: e.left * 3,
      top: e.top * 3,
      right: e.right * 3,
      bottom: e.bottom * 3,
    );
    t.view
      ..physicalSize = size * 3
      ..devicePixelRatio = 3
      ..padding = pad(inset)
      ..viewPadding = pad(inset);
    // A picture's shadows are soft ones, as on a phone.
    debugDisableShadows = !render;
    t.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    const phone = MethodChannel('tayar/phone');
    final messenger = t.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(phone, (call) async {
        asked.add(call.method);
        return call.method == 'about'
            ? {'model': 'Samsung SM-A155F', 'version': '1.0.0'}
            : null;
      });
    addTearDown(() => messenger.setMockMethodCallHandler(phone, null));
    if (map) {
      final before = MapLibrePlatform.createInstance;
      MapLibrePlatform.createInstance = FakeMap.new;
      addTearDown(() => MapLibrePlatform.createInstance = before);
    }
    await t.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: ProviderScope(
          overrides: [
            tayarCoreProvider.overrideWithValue(core),
            ringerProvider.overrideWithValue(ringer),
            mapFilesProvider.overrideWith((_) => map ? octoberMap : null),
            themeProvider.overrideWith(() => ThemeNotifier(theme)),
            linkOpenerProvider.overrideWithValue((uri) async {
              links.add(uri);
              return opens;
            }),
            scanViewProvider.overrideWithValue(({required onCode}) {
              show = onCode;
              return KeyedSubtree(
                key: camera,
                child: scan ?? const CameraGround(),
              );
            }),
          ],
          child: const TayarApp(),
        ),
      ),
    );
    await frames();
  }

  /// Real frames: a sheet springs and a badge breathes for ever.
  Future<void> frames([int n = 16]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  String w(String key, [Map<String, String> args = const {}]) =>
      core.tr(key, args);

  Finder say(String key, [Map<String, String> args = const {}]) =>
      find.text(w(key, args));

  Future<void> tap(String key) => tapOn(say(key).last);

  /// Taps, and with [then] a keyboard that tall comes up for it.
  Future<void> tapOn(Finder f, {double? then}) async {
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    if (then != null) await keys(then);
    await frames();
  }

  Future<void> tapKey(String key, {double? then}) =>
      tapOn(find.byKey(ValueKey(key)), then: then);

  /// The stop's card on the list, by the number on its bag.
  Finder card(String number) => find.byKey(ValueKey('order-$number'));

  Future<void> open(String number) async {
    final tag = find.descendant(
      of: card(number),
      matching: find.text(MadarFormat.ltr(number)),
    );
    await reach(tag);
    await tapOn(tag);
  }

  /// The row of an order that has a word: a tap opens what can be put right.
  Future<void> fix(String number) async {
    final row = find.descendant(
      of: card(number),
      matching: find.textContaining(number),
    );
    await reach(row);
    await tapOn(row);
  }

  /// Scrolls the page down until [f] is built: a list builds what it shows.
  Future<void> reach(Finder f) async {
    for (var i = 0; i < 20 && f.evaluate().isEmpty; i++) {
      await t.drag(find.byType(Scrollable).first, const Offset(0, -200));
      await t.pump();
    }
  }

  Future<void> type(String amount) async {
    await t.enterText(find.byType(EditableText), amount);
    await frames();
  }

  /// The keyboard comes up, [height] points of it, or goes.
  Future<void> keys(double height) async {
    final under = t.view.viewPadding;
    t.view
      ..viewInsets = FakeViewPadding(bottom: height * 3)
      // Over the keys there is no home indicator to keep clear of.
      ..padding = FakeViewPadding(
        left: under.left,
        top: under.top,
        right: under.right,
        bottom: height > 0 ? 0 : under.bottom,
      );
    await t.pump();
  }

  Future<void> back() async {
    await t.binding.handlePopRoute();
    await frames();
  }

  /// Until the toast has gone.
  Future<void> quiet() async {
    await t.pump(const Duration(seconds: 9));
    await frames();
  }

  /// Words on the screen that end in "…". Only a customer's own may: a name,
  /// a landmark or a note as long as they like.
  Iterable<String> get _cut => [
    for (final e in find.byType(RichText).evaluate())
      if (e.renderObject case final RenderParagraph p
          when p.didExceedMaxLines &&
              !core.typedWords.any(p.text.toPlainText().contains))
        p.text.toPlainText(),
  ];

  /// Nothing threw, no word of ours is cut, and with [render] the screen is
  /// written down.
  Future<void> shot(String name) async {
    expect(t.takeException(), isNull, reason: name);
    expect(_cut, isEmpty, reason: 'cut on $name');
    if (!render) return;
    final boundary = t.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    await t.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      Directory('build/shots').createSync(recursive: true);
      File(
        'build/shots/$name.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Future<void> finish() async {
    await t.pumpWidget(const SizedBox());
    core.dispose();
    await t.pump(const Duration(seconds: 10));
    debugDisableShadows = true;
  }
}
