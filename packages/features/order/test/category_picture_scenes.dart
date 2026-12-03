// Fast mode's category boxes with pictures: the catalogue's art, the shop's
// own picture, an item's picture, and the box as it always was when there is
// none or it cannot be drawn. The picture is what the SERVER resolved and the
// core found on the device; the box only draws it.
//
// `MADAR_RENDER=true` writes `build/render/fast-pictures-<device>-<lang>-<theme>-<scale>.png`.
// With `MADAR_CATEGORY_ART_DIR` pointing at madar-shared's
// `crates/madar-catalog/art/category`, the frames show the real art; with
// `MADAR_CATEGORY_PHOTO` a real photo stands in for the upload.
part of 'sell_render_test.dart';

/// A cup in the catalogue's frame (one ink, a 2.5 line, a 14% wash): what
/// `bridge.categoryArt` hands over for a kind.
const String _cupArt =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48" fill="none" '
    'stroke="#101820" stroke-width="2.5" stroke-linecap="round" '
    'stroke-linejoin="round"><g fill="#101820" fill-opacity=".14" '
    'stroke="none"><path d="M11 21h22v7a11 11 0 0 1-22 0z"/></g> '
    '<path d="M11 21h22v7a11 11 0 0 1-22 0z"/> '
    '<path d="M33 23h3a4.5 4.5 0 0 1 0 9h-3.6"/><path d="M8 43h28"/></svg>';

/// An 8×8 PNG, one colour: a picture file for the boxes that show one.
final Uint8List _pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAEUlEQVR42mM40uKFFTEMLQkAY5FkgVsEA8QAAAAASUVORK5CYII=',
);

CategoryView _pictured(
  String id,
  String name, {
  String source = 'none',
  String? kind,
  String? path,
}) => CategoryView(
  id: id,
  name: name,
  isActive: true,
  displayOrder: 0,
  imageSource: source,
  imageCatalogKey: kind,
  localImagePath: path,
);

/// A picture file in a directory the test owns.
String _photoFile() {
  final real = Platform.environment['MADAR_CATEGORY_PHOTO'];
  if (real != null && File(real).existsSync()) return real;
  final dir = Directory.systemTemp.createTempSync('madar-category-photo');
  addTearDown(() => dir.deleteSync(recursive: true));
  final file = File('${dir.path}/own.png')..writeAsBytesSync(_pngBytes);
  return file.path;
}

/// The catalogue's art for [kind]: the real file when the render points at
/// madar-shared's art, else the cup.
String _artOf(String kind) {
  final dir = Platform.environment['MADAR_CATEGORY_ART_DIR'];
  if (dir != null) {
    final file = File('$dir/$kind.svg');
    if (file.existsSync()) return file.readAsStringSync();
  }
  return _cupArt;
}

/// Lets the boxes' picture files load, then draws the frame that shows them.
///
/// A file is read and decoded by real I/O, whose answers arrive outside the
/// test's fake clock and are only acted on at the next pump: so real time
/// and frames take turns until every step (open, read, decode, or the error)
/// has come through.
Future<void> _loadPictures(WidgetTester tester) async {
  for (var round = 0; round < 12; round++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  await _settle(tester);
}

Finder _inBox(String id, Finder what) => find.descendant(
  of: find.byKey(ValueKey('category-box-$id')),
  matching: what,
);

const ValueKey<String> _art = ValueKey('category-art');
const ValueKey<String> _photo = ValueKey('category-photo');
const ValueKey<String> _monogram = ValueKey('category-monogram');

void _categoryPicturesMain() {
  testWidgets("the catalogue's art is drawn in the category's own colour", (
    tester,
  ) async {
    final bridge = _FakeBridge()
      ..art = {'coffee': _cupArt}
      ..categories = [
        _pictured('hot', 'Hot', source: 'matched', kind: 'coffee'),
        _pictured('cold', 'Cold', source: 'override_catalog', kind: 'coffee'),
        _pictured('food', 'Food'),
      ];
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _ipad,
      bridge: bridge,
      layout: SellLayout.fast,
    );
    await _settle(tester);
    for (final id in ['hot', 'cold']) {
      expect(_inBox(id, find.byKey(_art)), findsOneWidget);
      expect(_inBox(id, find.byKey(_monogram)), findsNothing);
      final art = tester.widget<MadarCategoryArt>(
        _inBox(id, find.byType(MadarCategoryArt)),
      );
      expect(art.svg, _cupArt);
    }
    // Tinted with the colour the category already has (Hot is brown, Cold
    // blue in the fixture), not one of its own.
    Color tint(String id) => tester
        .widget<MadarCategoryArt>(_inBox(id, find.byType(MadarCategoryArt)))
        .color;
    expect(tint('hot'), isNot(tint('cold')));
    // The name and the count are still what the box says, and what it reads.
    expect(_inBox('hot', find.text('Hot')), findsOneWidget);
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel(RegExp('^Hot, 6 ')), findsOneWidget);
    semantics.dispose();
    // A category with no picture is the box it always was.
    expect(_inBox('food', find.byKey(_monogram)), findsOneWidget);
    expect(_inBox('food', find.byType(MadarCategoryArt)), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets("the shop's own picture and an item's are shown from their "
      'files', (tester) async {
    final path = _photoFile();
    final bridge = _FakeBridge()
      ..categories = [
        _pictured('hot', 'Hot', source: 'override_upload', path: path),
        _pictured('cold', 'Cold', source: 'item', path: path),
        _pictured('food', 'Food'),
      ];
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _ipad,
      bridge: bridge,
      layout: SellLayout.fast,
    );
    await _loadPictures(tester);
    for (final id in ['hot', 'cold']) {
      expect(_inBox(id, find.byKey(_photo)), findsOneWidget);
      expect(_inBox(id, find.byKey(_monogram)), findsNothing);
      final image = tester.widget<Image>(_inBox(id, find.byType(Image)));
      final provider = (image.image as ResizeImage).imageProvider;
      expect((provider as FileImage).file.path, path);
      expect(image.fit, BoxFit.cover);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('a picture that cannot be drawn is the monogram', (tester) async {
    final gone = '${Directory.systemTemp.path}/madar-no-such-picture.png';
    final bridge = _FakeBridge()
      // The core holds no art for the kind the server named.
      ..art = {'broken': 'this is not a picture'}
      ..categories = [
        // A kind this build's catalogue does not hold reaches the box as
        // no kind at all (the core drops it): nothing to draw.
        _pictured('hot', 'Hot', source: 'matched'),
        // Art that is not a picture.
        _pictured('cold', 'Cold', source: 'matched', kind: 'broken'),
        // A file that is no longer on disk.
        _pictured('food', 'Food', source: 'override_upload', path: gone),
      ];
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _ipad,
      bridge: bridge,
      layout: SellLayout.fast,
    );
    await _loadPictures(tester);
    expect(_inBox('hot', find.byKey(_monogram)), findsOneWidget);
    expect(_inBox('hot', find.text(monogram('Hot'))), findsOneWidget);
    // The art's own square falls back to the letter.
    expect(_inBox('cold', find.text(monogram('Cold'))), findsOneWidget);
    // The photo's falls back to the whole monogram square.
    expect(_inBox('food', find.byKey(_monogram)), findsOneWidget);
    expect(_inBox('food', find.text(monogram('Food'))), findsOneWidget);
    // And every box still opens.
    await tester.tap(find.byKey(const ValueKey('category-box-food')));
    await _settle(tester);
    expect(find.byType(SellTile), findsNWidgets(4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a kind the core holds no art for is the monogram', (
    tester,
  ) async {
    final bridge = _FakeBridge()
      ..categories = [
        _pictured('hot', 'Hot', source: 'matched', kind: 'next_years_kind'),
        _pictured('cold', 'Cold'),
        _pictured('food', 'Food'),
      ];
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _ipad,
      bridge: bridge,
      layout: SellLayout.fast,
    );
    await _settle(tester);
    expect(_inBox('hot', find.byKey(_monogram)), findsOneWidget);
    expect(_inBox('hot', find.byType(MadarCategoryArt)), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a name on two lines fits the box, with or without a picture', (
    tester,
  ) async {
    const long = 'Signature Iced Coffee & Cold Drinks';
    final bridge = _FakeBridge()
      ..art = {'coffee': _cupArt}
      ..categories = [
        _pictured('hot', long, source: 'matched', kind: 'coffee'),
        _pictured('cold', '$long ', source: 'item', path: _photoFile()),
        _pictured('food', '$long  '),
      ];
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _ipad,
      bridge: bridge,
      layout: SellLayout.fast,
    );
    await _loadPictures(tester);
    // No overflow: the count is inside the box, under the name's two lines.
    expect(tester.takeException(), isNull);
    for (final id in ['hot', 'cold', 'food']) {
      final box = tester.getRect(find.byKey(ValueKey('category-box-$id')));
      final count = tester.getRect(
        _inBox(id, find.textContaining(coreWord('order.items'))),
      );
      expect(box.height, kCategoryBoxHeight);
      expect(count.bottom, lessThanOrEqualTo(box.bottom - Space.lg + 0.5));
      // The square gave a little; it is still a square, and still there.
      final square = tester.getSize(
        _inBox(
          id,
          find.byWidgetPredicate(
            (w) => w.key == _art || w.key == _photo || w.key == _monogram,
          ),
        ),
      );
      expect(square.width, square.height);
    }
  });

  testWidgets('a picture changes nothing else about the box', (tester) async {
    final bridge = _FakeBridge()
      ..art = {'coffee': _cupArt}
      ..categories = [
        _pictured('hot', 'Hot', source: 'matched', kind: 'coffee'),
        _pictured('cold', 'Cold', source: 'item', path: _photoFile()),
        _pictured('food', 'Food'),
      ];
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _ipad,
      bridge: bridge,
      layout: SellLayout.fast,
    );
    await _loadPictures(tester);
    Rect box(String id) =>
        tester.getRect(find.byKey(ValueKey('category-box-$id')));
    Offset within(String id, Finder f) =>
        tester.getTopLeft(_inBox(id, f)) - box(id).topLeft;
    // The same box: its size and its tap target.
    expect(box('hot').size, box('food').size);
    expect(box('cold').size, box('food').size);
    expect(box('food').height, kCategoryBoxHeight);
    // The picture sits where the monogram sits, at its size.
    final square = tester.getSize(_inBox('food', find.byKey(_monogram)));
    expect(tester.getSize(_inBox('hot', find.byKey(_art))), square);
    expect(tester.getSize(_inBox('cold', find.byKey(_photo))), square);
    final at = within('food', find.byKey(_monogram));
    expect(within('hot', find.byKey(_art)), at);
    expect(within('cold', find.byKey(_photo)), at);
    // The name has not moved.
    expect(
      within('hot', find.text('Hot')).dy,
      within('food', find.text('Food')).dy,
    );
    expect(
      within('cold', find.text('Cold')).dx,
      within('food', find.text('Food')).dx,
    );
  });

  // The frames to look at: long names in both scripts, both themes, and the
  // largest text the boxes grow for.
  for (final (device, size) in [('ipad', _ipad), ('tab8', _tab8)]) {
    for (final ar in [false, true]) {
      for (final dark in [false, true]) {
        for (final scale in [1.0, 1.4]) {
          final tag =
              '$device-${ar ? 'ar' : 'en'}-${dark ? 'dark' : 'light'}'
              '-${scale == 1.0 ? 'x1' : 'x14'}';
          testWidgets('fast mode pictures $tag', (tester) async {
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            final photo = _photoFile();
            final bridge = _FakeBridge(rtl: ar)
              ..art = {
                for (final kind in ['hot_drinks', 'iced_coffee', 'desserts'])
                  kind: _artOf(kind),
              }
              ..categories = [
                _pictured(
                  'hot',
                  ar ? 'مشروبات ساخنة' : 'Hot Drinks',
                  source: 'matched',
                  kind: 'hot_drinks',
                ),
                _pictured(
                  'cold',
                  ar
                      ? 'قهوة مثلجة ومشروبات باردة مميزة'
                      : 'Signature Iced Coffee & Cold Drinks',
                  source: 'override_catalog',
                  kind: 'iced_coffee',
                ),
                _pictured(
                  'food',
                  ar ? 'مخبوزات اليوم' : "Today's Bakes",
                  source: 'override_upload',
                  path: photo,
                ),
                _pictured(
                  'item',
                  ar ? 'ركن الشيف' : "Chef's Corner",
                  source: 'item',
                  path: photo,
                ),
                _pictured(
                  'sweet',
                  ar ? 'حلويات' : 'Desserts',
                  source: 'matched',
                  kind: 'desserts',
                ),
                _pictured('none', ar ? 'عروض الموسم' : 'Seasonal'),
              ];
            await _mount(
              tester,
              screen: const TakeawaySellScreen(),
              size: size,
              dark: dark,
              bridge: bridge,
              layout: SellLayout.fast,
            );
            await _loadPictures(tester);
            await _capture(tester, 'fast-pictures-$tag');
            // Every name is on screen, whole or cut with its hint.
            for (final c in bridge.categories) {
              expect(_inBox(c.id, find.text(c.name)), findsOneWidget);
            }
          });
        }
      }
    }
  }
}
