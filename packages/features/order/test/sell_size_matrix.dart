// The Sell screen at every size it can be handed — the ones the till ships on
// and the awkward ones nobody draws: cheap 7" tills, a resized desktop window,
// an ultrawide, a window one point either side of the tablet line.
//
// Each case mounts the real screen INSIDE the shell's chrome (the rail and
// the top bar, or the phone's tab bar: `_ShellFrame`), in one layout, one
// language and one text scale, and walks it: at rest, search, an item with
// sizes + a required choice + a dose wheel, a long item that must scroll, a
// combo, a full cart with a line selected, the parked orders, the rename
// sheet and the table picker, the note, the kitchen chit, Charge and Done.
// After every step it checks what a teller would notice (`_SizeProbe`):
// nothing overflowed, nothing is drawn past the window's edge, the page's
// one action is whole, at least 44 tall and takes a tap, the cart and the
// panel keep their widths, the menu keeps two columns, the way back is in
// view, and Arabic mirrors.
//
// A case does not stop at its first finding: it lists them all, then fails.
//
// `--dart-define=MADAR_RENDER=true` writes `build/render/sizes/<case>-<step>.png`.
// `--dart-define=MADAR_SIZE_REPORT=true` writes one line of JSON per case to
// `build/size-matrix/<case>.json` (the widths measured and every finding).
// `--dart-define=MADAR_SIZES=full` runs both languages at text ×1.0 and ×1.3
// at every size (308 cases); without it each size runs twice per layout, one
// language at ×1.0 and the other at ×1.3 (154 cases; see [_sizeCases]). Five
// sizes also run at ×1.6. The cases are split over sell_sizes_0..3_test.dart
// so they run side by side.
part of 'sell_render_test.dart';

const _sizeReport = bool.fromEnvironment('MADAR_SIZE_REPORT');
const _sizesFull = String.fromEnvironment('MADAR_SIZES') == 'full';

/// One window the matrix mounts.
@immutable
class _SizeDevice {
  const _SizeDevice(
    this.name,
    this.size, {
    this.safe,
    this.wide = false,
    this.platform,
  });

  final String name;
  final Size size;

  /// The platform the case runs as (a computer's window gets the desktop
  /// layout rule); the test default (Android) when null.
  final TargetPlatform? platform;

  /// A notch and a home indicator.
  final FakeViewPadding? safe;

  /// Also run at text scale 1.6.
  final bool wide;
}

const _notch = FakeViewPadding(top: 24, bottom: 20);
const _phoneNotch = FakeViewPadding(top: 47, bottom: 34);

/// Every window, by the logical size the app is handed.
const _sizeDevices = <_SizeDevice>[
  // iPads.
  _SizeDevice('ipad102', Size(1080, 810), wide: true),
  _SizeDevice('ipad102p', Size(810, 1080), wide: true),
  _SizeDevice('ipad11', Size(1194, 834), wide: true),
  _SizeDevice('ipad11p', Size(834, 1194)),
  _SizeDevice('ipad129', Size(1366, 1024)),
  _SizeDevice('ipad129p', Size(1024, 1366)),
  _SizeDevice('ipadmini', Size(1133, 744)),
  _SizeDevice('ipadminip', Size(744, 1133), wide: true),
  // Android tablets and cheap tills.
  _SizeDevice('tab1280', Size(1280, 800)),
  _SizeDevice('tab1280p', Size(800, 1280)),
  _SizeDevice('tab1024x600', Size(1024, 600), wide: true),
  _SizeDevice('tab600x1024', Size(600, 1024)),
  _SizeDevice('till960x540', Size(960, 540)),
  _SizeDevice('tab1340', Size(1340, 800)),
  // Sunmi and desktop-style POS screens.
  _SizeDevice('pos1366x768', Size(1366, 768)),
  _SizeDevice('pos1024x768', Size(1024, 768)),
  _SizeDevice('pos1280x1024', Size(1280, 1024)),
  _SizeDevice('fhd', Size(1920, 1080)),
  _SizeDevice('ultrawide', Size(2560, 1080)),
  _SizeDevice('tall700x1400', Size(700, 1400)),
  // Either side of the phone / tablet line (`MadarLayout.tabletMinShortSide`,
  // the window's SHORTEST side), in both orientations.
  _SizeDevice('line599p', Size(599, 960)),
  _SizeDevice('line600p', Size(600, 960)),
  _SizeDevice('line601p', Size(601, 960)),
  _SizeDevice('line599l', Size(960, 599)),
  _SizeDevice('line600l', Size(960, 600)),
  _SizeDevice('line601l', Size(960, 601)),
  // Either side of the width where the cart column goes from 300 to 340
  // (`MadarRoom.snugWidth`).
  _SizeDevice('room999', Size(999, 768)),
  _SizeDevice('room1000', Size(1000, 768)),
  // Either side of the width where a tablet's page stops having room for
  // the cart column and a panel beside it (`Responsive.sellSplitFits`): the
  // rail's 88, the 300 cart, a rule and a 320 panel are 709.
  _SizeDevice('split708', Size(708, 1100)),
  _SizeDevice('split709', Size(709, 1100)),
  // A very short window.
  _SizeDevice('short1000x480', Size(1000, 480)),
  // Phones: nothing here may change.
  _SizeDevice('phone390', Size(390, 844)),
  _SizeDevice('phone360', Size(360, 640)),
  // A notch and a home indicator.
  _SizeDevice('ipad11-notch', Size(1194, 834), safe: _notch),
  _SizeDevice('ipad11p-notch', Size(834, 1194), safe: _notch),
  _SizeDevice('phone390-notch', Size(390, 844), safe: _phoneNotch),
  // Windows, maximised: the logical work area under the title bar and above
  // the taskbar. A 1366 x 768 laptop at 100% and at 125% (Windows' default
  // for it), a window opened at 1280 x 720, a 4:3 1024 x 768 till, a
  // 1920 x 1080 screen at 150% (owner, 2026-12-09: on Windows, things were
  // out of reach and could not be scrolled to).
  _SizeDevice('win1366', Size(1366, 697), platform: TargetPlatform.windows),
  _SizeDevice(
    'win1366at125',
    Size(1093, 557),
    platform: TargetPlatform.windows,
  ),
  _SizeDevice('win1280', Size(1264, 681), platform: TargetPlatform.windows),
  _SizeDevice('win1024', Size(1024, 697), platform: TargetPlatform.windows),
  _SizeDevice(
    'win1080at150',
    Size(1280, 658),
    platform: TargetPlatform.windows,
  ),
  // The narrowest phone sold.
  _SizeDevice('phone320', Size(320, 640)),
];

/// One case of the matrix.
@immutable
class _SizeCase {
  const _SizeCase(this.device, this.layout, this.scale, {required this.ar});

  final _SizeDevice device;
  final SellLayout layout;
  final bool ar;
  final double scale;

  String get name =>
      '${device.name}-${layout.name}-${ar ? 'ar' : 'en'}-'
      'x${(scale * 10).round()}';
}

/// The cases to run. Every size in both layouts, always. Without
/// `MADAR_SIZES=full` each size alternates its language and text scale (so
/// both languages and both scales are still met in each layout at every other
/// size); with it, every size runs in both languages at 1.0 and 1.3, and the
/// [_SizeDevice.wide] ones at 1.6 as well.
List<_SizeCase> _sizeCases() => [
  for (final (i, d) in _sizeDevices.indexed)
    for (final layout in SellLayout.values)
      if (_sizesFull) ...[
        for (final ar in [false, true])
          for (final scale in [1.0, 1.3, if (d.wide) 1.6])
            _SizeCase(d, layout, scale, ar: ar),
      ] else ...[
        _SizeCase(d, layout, 1, ar: (i + layout.index).isOdd),
        _SizeCase(d, layout, 1.3, ar: (i + layout.index).isEven),
        if (d.wide) _SizeCase(d, layout, 1.6, ar: (i + layout.index).isOdd),
      ],
];

/// The matrix. [shard] of [shards] splits it across test files so they run
/// side by side.
void sizeMatrixMain({int shard = 0, int shards = 1}) {
  setUpAll(_loadFonts);
  for (final (i, c) in _sizeCases().indexed) {
    if (i % shards != shard) continue;
    testWidgets('size ${c.name}', (tester) async {
      final probe = _SizeProbe(tester, c);
      await probe.run();
    });
  }
}

/// A window can be a tablet by `MadarLayout` (its shortest side) and still
/// have no room for the cart column and a panel beside it: 600 wide leaves the
/// panel 211 between the rail and a 300 cart, and since 0.19.1 everything the
/// screen opens is drawn in that panel. Such a window sells as a phone does.
void _splitRuleMain() {
  for (final layout in SellLayout.values) {
    testWidgets('a 600-wide tablet sells like a phone: the cart behind its '
        'bar, sheets as sheets (${layout.name})', (tester) async {
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: const Size(600, 1024),
        bridge: _SizeBridge(),
        layout: layout,
        shell: true,
      );
      await _settle(tester);
      expect(find.byType(MadarRail), findsOneWidget, reason: 'still a tablet');
      expect(find.byType(MadarPanelHost), findsNothing);
      expect(find.byType(SellBar), findsOneWidget);
      // The menu has the page: every item on show, whatever the setting.
      expect(find.byType(SellTile), findsWidgets);
      expect(
        tester.getSize(find.byType(MenuGrid)).width,
        600 - Metrics.railWidth,
      );
      await tester.tap(
        find.byWidgetPredicate((x) => x is SellTile && x.item.id == 'dial'),
      );
      await _settle(tester);
      final sheet = find.byType(ItemDetailSheet);
      expect(sheet, findsOneWidget);
      expect(
        ModalRoute.of(tester.element(sheet)),
        isA<MadarSheetRoute<Object?>>(),
        reason: 'a sheet over the window, not a page of a 211 panel',
      );
      expect(tester.takeException(), isNull);
      MadarSheet.close<void>(tester.element(sheet));
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));
    });
  }

  for (final (width, split) in const [(708.0, false), (709.0, true)]) {
    testWidgets('$width wide: the cart is ${split ? '' : 'not '}a column '
        '(the panel would be ${width - 389})', (tester) async {
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: Size(width, 1100),
        bridge: _SizeBridge(),
        shell: true,
      );
      await _settle(tester);
      expect(
        find.byType(MadarPanelHost),
        split ? findsOneWidget : findsNothing,
      );
      expect(find.byType(SellBar), split ? findsNothing : findsOneWidget);
      if (split) {
        expect(
          tester.getSize(find.byType(MenuGrid)).width,
          Responsive.sellPanelMinWidth,
        );
      }
    });
  }

  testWidgets('a phone is as it was: the bar', (tester) async {
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _phone,
      shell: true,
    );
    expect(find.byType(SellBar), findsOneWidget);
    expect(find.byType(MadarPanelHost), findsNothing);
  });

  testWidgets('an iPad mini in portrait is as it was: a 300 cart beside a '
      '355 panel', (tester) async {
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: const Size(744, 1133),
      shell: true,
    );
    await _settle(tester);
    expect(find.byType(MadarPanelHost), findsOneWidget);
    expect(tester.getSize(find.byType(SellCart)).width, 300);
    expect(tester.getSize(find.byType(MenuGrid)).width, 355);
  });
}

/// The item sheet (and the combo sheet, which stands in the same frame) in
/// the room it is given: pinned header and total where there is the height,
/// one scroll where there is not; the quantity beside the button where there
/// is the width, above it where there is not.
void _itemSheetRoomMain() {
  Future<void> open(
    WidgetTester tester,
    Size size, {
    String item = 'dial',
    double textScale = 1,
  }) async {
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: size,
      bridge: _SizeBridge(),
      shell: true,
      textScale: textScale,
    );
    await _settle(tester);
    await tester.tap(
      find.byWidgetPredicate((x) => x is SellTile && x.item.id == item),
    );
    await _settle(tester);
    expect(find.byType(ItemDetailSheet), findsOneWidget);
  }

  final scroll = find.descendant(
    of: find.byType(ItemDetailSheet),
    matching: find.byType(SingleChildScrollView),
  );
  final add = find.descendant(
    of: find.byType(ItemSheetFooter),
    matching: find.byType(MadarButton),
  );
  bool inScroll(Finder f) =>
      find.descendant(of: scroll.first, matching: f).evaluate().isNotEmpty;

  testWidgets('an iPad in landscape: the header and the total stay pinned '
      'around the choices', (tester) async {
    await open(tester, _ipad);
    expect(inScroll(find.byType(ItemSheetHeader)), isFalse);
    expect(inScroll(find.byType(ItemSheetTotals)), isFalse);
    expect(
      find.descendant(
        of: find.byType(ItemSheetFooter),
        matching: find.byType(ItemSheetTotals),
      ),
      findsOneWidget,
    );
    expect(
      tester.widget<ItemSheetFooter>(find.byType(ItemSheetFooter)).compact,
      isFalse,
    );
  });

  testWidgets('a 1024 × 600 till: the sheet scrolls as one, the dose wheel '
      'fits in it, and Add stays pinned', (tester) async {
    await open(tester, const Size(1024, 600));
    // Pinned, the header and the total left the choices 102 of 472 points.
    expect(inScroll(find.byType(ItemSheetHeader)), isTrue);
    expect(inScroll(find.byType(ItemSheetTotals)), isTrue);
    final view = tester.getRect(scroll.first);
    expect(
      view.height,
      greaterThan(MadarWheel.rowExtent * MadarWheel.rowsInView + 100),
    );
    await tester.ensureVisible(find.byType(MadarWheel));
    await _settle(tester);
    final wheel = tester.getRect(find.byType(MadarWheel));
    expect(wheel.top, greaterThanOrEqualTo(view.top));
    expect(wheel.bottom, lessThanOrEqualTo(view.bottom));
    // The commit row is the whole footer, at the panel's foot.
    final footer = tester.getRect(find.byType(ItemSheetFooter));
    expect(footer.top, closeTo(view.bottom, 0.5));
    expect(footer.height, lessThan(Metrics.buttonHeight + 2 * Space.xl));
    expect(add.hitTestable(), findsOneWidget);
    // Nothing was dropped: the total is at the end of what scrolls.
    await tester.ensureVisible(find.byType(ItemSheetTotals));
    await _settle(tester);
    expect(find.byType(GrandTotalBlock).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'item-room-1024x600');
  });

  testWidgets('the keyboard up on an iPad while a note is typed: the note '
      'keeps its focus, and Add stays above the keys', (tester) async {
    const keyboard = 430.0;
    await open(tester, _ipad, item: 'feast');
    final note = find.descendant(
      of: find.byType(ItemDetailSheet),
      matching: find.byWidgetPredicate(
        (x) => x is MadarField && x.kind == MadarFieldKind.note,
      ),
    );
    await tester.ensureVisible(note.last);
    await _settle(tester);
    await tester.tap(note.last);
    await _settle(tester);
    final field = find.descendant(
      of: note.last,
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    // The keyboard takes 430 of the 834: the panel's page is left ~230.
    tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
    addTearDown(tester.view.resetViewInsets);
    await _settle(tester);
    await _settle(tester);
    expect(tester.takeException(), isNull, reason: 'nothing overflowed');
    expect(
      tester.widget<EditableText>(field).focusNode.hasFocus,
      isTrue,
      reason: 'the sheet re-laid around the field, it did not rebuild it',
    );
    await tester.enterText(field, 'no onions');
    await _settle(tester);
    expect(find.text('no onions'), findsOneWidget);
    expect(
      tester.getRect(add.first).bottom,
      lessThanOrEqualTo(_ipad.height - keyboard),
      reason: 'the button is above the keyboard',
    );
    expect(add.hitTestable(), findsOneWidget);
    // The field being typed in is in view, above the pinned button.
    final typed = tester.getRect(note.last);
    expect(typed.bottom, lessThanOrEqualTo(tester.getRect(add.first).top));
    expect(typed.top, greaterThanOrEqualTo(0));
    await _capture(tester, 'item-room-ipad-keyboard');
    // The keyboard down: the header and the total are pinned again.
    tester.view.resetViewInsets();
    await _settle(tester);
    expect(inScroll(find.byType(ItemSheetHeader)), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a 320 panel: the quantity takes its own row and "Add to '
      'cart" is whole', (tester) async {
    await open(tester, const Size(709, 1100));
    final sheet = find.byType(ItemDetailSheet);
    for (final pick in ['Large', 'Oat milk']) {
      final chip = find.descendant(of: sheet, matching: find.text(pick));
      await tester.ensureVisible(chip);
      await tester.pump();
      await tester.tap(chip);
      await _settle(tester);
    }
    final button = tester.widget<MadarButton>(add.first);
    expect(button.label, coreWord('order.add_to_cart'));
    final label = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.descendant(of: add.first, matching: find.text(button.label)),
        matching: find.byType(RichText),
      ),
    );
    expect(label.didExceedMaxLines, isFalse);
    final steps = find.descendant(
      of: find.byType(ItemSheetFooter),
      matching: find.byType(StepButton),
    );
    expect(steps, findsNWidgets(2));
    expect(
      tester.getRect(steps.first).bottom,
      lessThanOrEqualTo(tester.getRect(add.first).top),
      reason: 'the quantity is the row above the button',
    );
    expect(tester.getSize(add.first).width, 320 - 2 * Space.xl);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'item-room-320-panel');
  });

  testWidgets('an iPad in portrait: the quantity is beside the button, as it '
      'was', (tester) async {
    await open(tester, const Size(834, 1194));
    final steps = find.descendant(
      of: find.byType(ItemSheetFooter),
      matching: find.byType(StepButton),
    );
    expect(
      tester.getRect(steps.first).center.dy,
      closeTo(tester.getRect(add.first).center.dy, 0.5),
    );
  });

  testWidgets('a long option with a price wraps inside its card at larger '
      'text, it does not run off it', (tester) async {
    await open(tester, const Size(744, 1133), item: 'feast', textScale: 1.3);
    expect(tester.takeException(), isNull);
    final sheet = tester.getRect(find.byType(ItemDetailSheet));
    for (final name in ['Sourdough', 'Brioche bun', 'Gluten-free bread']) {
      final chip = find.descendant(
        of: find.byType(ItemDetailSheet),
        matching: find.text(name),
      );
      await tester.ensureVisible(chip.first);
      await tester.pump();
      final rect = tester.getRect(chip.first);
      expect(rect.left, greaterThanOrEqualTo(sheet.left + Space.xl));
      expect(rect.right, lessThanOrEqualTo(sheet.right - Space.xl));
    }
    expect(tester.takeException(), isNull);
  });
}

/// The phone's bar and the narrow cart column's parked button at larger
/// text: each says its figure where its words do not fit, and nothing is
/// squeezed out or runs off.
void _largerTextMain() {
  testWidgets("the phone's bar at text ×1.3: the count is whole, opens the "
      'cart, and a four-figure total does not overflow', (tester) async {
    final bridge = _SizeBridge();
    final container = await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _phone,
      bridge: bridge,
      shell: true,
      textScale: 1.3,
    );
    await _settle(tester);
    RenderParagraph count(String words) => tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.descendant(
          of: find.byType(SellBar),
          matching: find.text(words),
        ),
        matching: find.byType(RichText),
      ),
    );
    // Beside the figure it had 10 points.
    expect(count('3 items').didExceedMaxLines, isFalse);
    expect(count('3 items').size.width, greaterThan(40));

    bridge
      ..carts[null] = bridge.fullCart
      ..totals = _SizeBridge.fullTotals;
    await container.read(cartProvider(null).notifier).load();
    await _settle(tester);
    expect(tester.takeException(), isNull, reason: 'EGP 1,464.90 fits');
    expect(count('27 items').didExceedMaxLines, isFalse);
    final bar = tester.getRect(find.byType(SellBar));
    for (final e
        in find
            .descendant(
              of: find.byType(SellBar),
              matching: find.byType(RichText),
            )
            .evaluate()) {
      final rect = tester.getRect(find.byWidget(e.widget));
      expect(rect.left, greaterThanOrEqualTo(bar.left));
      expect(rect.right, lessThanOrEqualTo(bar.right));
    }
    await tester.tap(find.text('27 items'));
    await _settle(tester);
    expect(find.byType(SellCart), findsOneWidget, reason: 'the cart sheet');
    await _capture(tester, 'phone-bar-x13');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets("the phone's bar at the size the till ships with: the count "
      'and the figure share the line, and the count is whole', (tester) async {
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _phone,
      bridge: _SizeBridge(),
      shell: true,
    );
    await _settle(tester);
    final count = find.descendant(
      of: find.byType(SellBar),
      matching: find.text('3 items'),
    );
    final figure = find.descendant(
      of: find.byType(SellBar),
      matching: find.byType(AnimatedMoneyText),
    );
    // On a 390 phone the figure was 3 points short of fitting beside it,
    // and the count gave way: "3 ite…".
    expect(
      tester
          .renderObject<RenderParagraph>(
            find.descendant(of: count, matching: find.byType(RichText)),
          )
          .didExceedMaxLines,
      isFalse,
    );
    expect(
      tester.getCenter(count).dy,
      closeTo(tester.getCenter(figure).dy, 2),
      reason: 'one line, as it was',
    );
    expect(
      tester.getRect(figure).left,
      greaterThanOrEqualTo(tester.getRect(count).right),
    );
  });

  testWidgets('the parked button in a 300 cart at text ×1.6 says its figure, '
      'and still opens the parked orders', (tester) async {
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: const Size(810, 1080),
      bridge: _SizeBridge(),
      shell: true,
      textScale: 1.6,
    );
    await _settle(tester);
    final fold = find.byKey(const ValueKey('cart-parked-fold'));
    expect(fold, findsOneWidget);
    expect(find.descendant(of: fold, matching: find.text('4')), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        coreWord('sell.parked_count').replaceAll('{count}', '4'),
      ),
      findsOneWidget,
      reason: 'its words are still what it is called',
    );
    await tester.tap(fold);
    await _settle(tester);
    expect(find.byKey(const ValueKey('parked-row-d1')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('at the size the till ships with, the parked button says '
      '"4 parked"', (tester) async {
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: const Size(810, 1080),
      bridge: _SizeBridge(),
      shell: true,
    );
    await _settle(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('cart-parked-fold')),
        matching: find.text(
          coreWord('sell.parked_count').replaceAll('{count}', '4'),
        ),
      ),
      findsOneWidget,
    );
  });
}

/// The software keyboard up, with the field it was raised for focused: on a
/// tablet in landscape it leaves the panel's page ~230 points (an iPad) or
/// ~130 (a 1024 × 600 till). Nothing may overflow, the field being typed in
/// stays in view above the keys, and the page's action is back in reach the
/// moment the keyboard goes.
void _keyboardRoomMain() {
  const cases = <(String, Size, double)>[
    ('ipad11', Size(1194, 834), 430),
    ('ipad102', Size(1080, 810), 400),
    ('ipad11p', Size(834, 1194), 340),
    ('tab1280p', Size(800, 1280), 300),
    ('tab1024x600', Size(1024, 600), 280),
    ('short1000x480', Size(1000, 480), 220),
    ('phone390', Size(390, 844), 336),
  ];
  for (final (name, size, keyboard) in cases) {
    for (final layout in SellLayout.values) {
      if (layout == SellLayout.fast && !MadarLayout.fromSize(size).isTablet) {
        continue;
      }
      testWidgets('keyboard $name ${layout.name}', (tester) async {
        final bridge = _SizeBridge();
        await _mount(
          tester,
          screen: const TakeawaySellScreen(),
          size: size,
          bridge: bridge,
          layout: layout,
          shell: true,
        );
        await _settle(tester);
        final panel = find.byType(MadarPanelHost).evaluate().isNotEmpty;
        final found = <String>[];
        var step = '';
        final errors = <FlutterErrorDetails>[];
        final reporter = FlutterError.onError;
        FlutterError.onError = errors.add;
        void drain() {
          final thrown = tester.takeException();
          if (thrown != null) found.add('$step: threw $thrown');
          for (final e in errors) {
            final line = '$step: ${e.exceptionAsString().split('\n').first}';
            if (!found.contains(line)) found.add(line);
          }
          errors.clear();
        }

        /// The keyboard comes up as it does on a device: a moment after
        /// the field took the focus, and the field then brings itself into
        /// view above it.
        Future<void> keyboardUp() async {
          tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
          await _settle(tester);
          await _settle(tester);
        }

        /// Tap [field] and raise the keyboard it asks for.
        Future<void> focus(Finder field) async {
          await tester.tap(field);
          await tester.pump(const Duration(milliseconds: 60));
          await keyboardUp();
        }

        Future<void> keyboardDown() async {
          FocusManager.instance.primaryFocus?.unfocus();
          tester.view.resetViewInsets();
          await _settle(tester);
        }

        /// The focused field is whole: above the keys (and the Done bar a
        /// number pad wears), inside whatever scrolls it, and not under
        /// anything.
        void fieldInView(Finder field) {
          if (field.evaluate().isEmpty) {
            found.add('$step: no field');
            return;
          }
          final rect = tester.getRect(field.first);
          final floor =
              size.height - keyboard - MadarKeyboardDone.heightOver(keyboard);
          if (rect.top < -0.5 || rect.bottom > floor + 0.5) {
            found.add(
              '$step: the field ($rect) is not above the keys ($floor)',
            );
          }
          final scrolls = Scrollable.maybeOf(tester.element(field.first));
          final view = scrolls?.context.findRenderObject();
          if (view is RenderBox) {
            final frame = view.localToGlobal(Offset.zero) & view.size;
            if (rect.top < frame.top - 0.5 ||
                rect.bottom > frame.bottom + 0.5) {
              found.add('$step: the field ($rect) is cut by its page ($frame)');
            }
          }
          if (field.hitTestable().evaluate().isEmpty) {
            found.add('$step: the field is under something');
          }
        }

        Future<void> back() async {
          final bar = find.byKey(const ValueKey('panel-back'));
          for (var i = 0; i < 3 && bar.evaluate().isNotEmpty; i++) {
            tester.widget<InkWell>(bar.first).onTap!();
            await _settle(tester);
          }
          final root = tester.state<NavigatorState>(
            find.byType(Navigator).first,
          );
          for (var i = 0; i < 3 && root.canPop(); i++) {
            root.pop();
            await _settle(tester);
            await tester.pump(const Duration(milliseconds: 600));
          }
        }

        try {
          // Search: the menu's own field.
          step = 'search';
          await tester.tap(
            find
                .byWidgetPredicate(
                  (x) => x is MadarGlyphTile && x.glyph == MadarGlyph.search,
                )
                .first,
          );
          await _settle(tester);
          await keyboardUp();
          drain();
          fieldInView(
            find.byWidgetPredicate(
              (x) => x is MadarField && x.kind == MadarFieldKind.search,
            ),
          );
          await keyboardDown();
          await tester.tap(
            find
                .byWidgetPredicate(
                  (x) => x is MadarGlyphTile && x.glyph == MadarGlyph.close,
                )
                .first,
          );
          await _settle(tester);
          drain();

          if (panel) {
            // The order's note, and the name sheet: forms in the panel.
            for (final (what, open, action) in [
              (
                'note',
                () => tester.tap(find.byKey(const ValueKey('cart-order-note'))),
                coreWord('common.save'),
              ),
              (
                'kitchen-note',
                () =>
                    tester.tap(find.byKey(const ValueKey('cart-kitchen-note'))),
                coreWord('common.save'),
              ),
            ]) {
              step = what;
              final tile = find.byKey(
                ValueKey(
                  what == 'note' ? 'cart-order-note' : 'cart-kitchen-note',
                ),
              );
              await tester.ensureVisible(tile);
              await tester.pump();
              await open();
              await _settle(tester);
              final field = find.byWidgetPredicate(
                (x) => x is MadarField && x.kind == MadarFieldKind.note,
              );
              if (field.evaluate().isEmpty) {
                found.add('$step: the sheet did not open');
              } else {
                await focus(field.first);
                drain();
                fieldInView(field);
                await tester.enterText(
                  find.descendant(
                    of: field.first,
                    matching: find.byType(EditableText),
                  ),
                  'no sugar',
                );
                await _settle(tester);
                drain();
                // Save can be reached with the keyboard still up.
                final save = find.byWidgetPredicate(
                  (x) => x is MadarButton && x.label == action,
                );
                await tester.ensureVisible(save.first);
                await _settle(tester);
                final rect = tester.getRect(save.first);
                if (rect.bottom > size.height - keyboard + 0.5 ||
                    save.hitTestable().evaluate().isEmpty) {
                  found.add('$step: Save ($rect) is not above the keyboard');
                }
              }
              await keyboardDown();
              drain();
              await back();
            }
          }

          // Charge: Cash, the amount field focused, a figure typed.
          step = 'charge';
          if (panel) {
            final charge = find.byKey(const ValueKey('cart-charge'));
            await tester.ensureVisible(charge);
            await tester.pump();
            await tester.tap(charge);
          } else {
            await tester.tap(
              find.descendant(
                of: find.byType(SellBar),
                matching: find.byType(MadarButton),
              ),
            );
          }
          await _settle(tester);
          final sheet = find.byType(ChargeSheet);
          if (sheet.evaluate().isEmpty) {
            found.add('$step: Charge did not open');
          } else {
            final cash = find
                .ancestor(
                  of: find.descendant(of: sheet, matching: find.text('Cash')),
                  matching: find.byType(TactileScale),
                )
                .first;
            await tester.ensureVisible(cash);
            await _settle(tester);
            await tester.tap(cash);
            await _settle(tester);
            final amount = find.descendant(
              of: sheet,
              matching: find.byType(MadarAmountField),
            );
            await tester.ensureVisible(amount.first);
            await _settle(tester);
            await focus(amount.first);
            drain();
            fieldInView(amount);
            // The sheet re-laid around the field; it did not rebuild it (a
            // field that lost its focus would drop the keyboard it raised).
            final typing = tester.widget<EditableText>(
              find.descendant(
                of: amount.first,
                matching: find.byType(EditableText),
              ),
            );
            if (!typing.focusNode.hasFocus) {
              found.add('$step: the amount field lost its focus');
            }
            await tester.enterText(
              find.descendant(
                of: amount.first,
                matching: find.byType(EditableText),
              ),
              '200',
            );
            await _settle(tester);
            await _settle(tester);
            drain();
            // Still in view once a figure is in it.
            fieldInView(amount);
            if (_render) {
              await _writeFrame(
                tester,
                'keyboard-$name-${layout.name}-charge',
                pixelRatio: 1,
                dir: 'build/render/sizes',
              );
            }
            // The keyboard away: the bar is whole and takes the tap.
            await keyboardDown();
            drain();
            final bar = find.descendant(
              of: sheet,
              matching: find.byType(MadarMoneyBar),
            );
            final rect = tester.getRect(bar.first);
            if (rect.bottom > size.height + 0.5 ||
                bar.hitTestable().evaluate().isEmpty) {
              found.add('$step: the Charge bar ($rect) is out of reach');
            } else {
              await tester.tap(bar.first);
              await _settle(tester);
              await tester.pump(const Duration(milliseconds: 600));
              if (bridge.checkedOut == null) {
                found.add('$step: Charge took no money');
              }
            }
          }
          drain();
        } finally {
          FlutterError.onError = reporter;
          tester.view.resetViewInsets();
        }
        await tester.pump(const Duration(seconds: 8));
        expect(found, isEmpty, reason: found.join('\n'));
      });
    }
  }
}

/// The three sheets whose text controller is made by the function that opens
/// them (the live order's name, a parked order's rename, the cart's note):
/// each is opened, something else is opened from it or over it, and it is
/// closed, in both layouts. Nothing may be used after it was disposed, and
/// the controller must be gone once its sheet is (`DisposesController`).
void _ownedControllersMain() {
  /// The controller of the one text field on screen.
  TextEditingController controllerOf(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField).first).controller!;

  /// Disposed: a ChangeNotifier refuses a listener after dispose.
  void expectDisposed(TextEditingController c, String what) => expect(
    () => c.addListener(() {}),
    throwsFlutterError,
    reason: '$what: its controller is disposed with its sheet',
  );

  Future<void> rename(WidgetTester tester, String chip) async {
    _parkedTabs(tester).firstWhere((t) => t.key == chip).onRename!();
    await _settle(tester);
  }

  Finder button(String key) => find.byWidgetPredicate(
    (x) => x is MadarButton && x.label == coreWord(key),
  );
  final back = find.byKey(const ValueKey('panel-back'));

  for (final layout in SellLayout.values) {
    Future<_SizeBridge> mount(WidgetTester tester) async {
      final bridge = _SizeBridge();
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
        layout: layout,
        shell: true,
      );
      await _settle(tester);
      return bridge;
    }

    testWidgets("the live order's name: the table picker and back, then "
        'another sheet over it (${layout.name})', (tester) async {
      await mount(tester);
      await rename(tester, '__current__');
      final name = controllerOf(tester);
      await tester.enterText(find.byType(TextField).first, 'Mona');
      // Something else FROM it: the picker stacks on the sheet.
      await tester.tap(button('tables.assign'));
      await _settle(tester);
      expect(find.text(coreWord('tables.pick')), findsOneWidget);
      await tester.tap(back.last);
      await _settle(tester);
      // Back on the sheet, its field alive and still holding the name.
      expect(button('common.done'), findsOneWidget);
      expect(name.text, 'Mona');
      await tester.enterText(find.byType(TextField).first, 'Mona Adel');
      expect(tester.takeException(), isNull);
      // Something else OVER it: the cart's note replaces it in the panel.
      await tester.tap(find.byKey(const ValueKey('cart-order-note')));
      await _settle(tester);
      expect(button('common.done'), findsNothing);
      expect(button('common.save'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expectDisposed(name, 'the name sheet');
      await tester.tap(back.first);
      await _settle(tester);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('renaming a parked order: Assign table from it, pick a '
        'table (${layout.name})', (tester) async {
      final bridge = await mount(tester);
      await rename(tester, 'd1');
      final name = controllerOf(tester);
      await tester.tap(button('tables.assign'));
      await _settle(tester);
      await tester.tap(find.text('T6').last);
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));
      // The pick closed the picker and the sheet under it, and moved it.
      expect(tester.takeException(), isNull, reason: 'used after dispose');
      expect(bridge.assigned, ['t6']);
      expect(button('common.save'), findsNothing);
      expectDisposed(name, 'the rename sheet');
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('renaming a parked order: the picker and back, then Save '
        '(${layout.name})', (tester) async {
      final bridge = await mount(tester);
      await rename(tester, 'd2');
      final name = controllerOf(tester);
      await tester.tap(button('tables.assign'));
      await _settle(tester);
      await tester.tap(back.last);
      await _settle(tester);
      await tester.enterText(find.byType(TextField).first, 'Table by the door');
      await tester.tap(button('common.save'));
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(bridge.renamed, {'d2': 'Table by the door'});
      expect(button('common.save'), findsNothing);
      expectDisposed(name, 'the rename sheet');
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets("the cart's note: another sheet over it, then opened again "
        'and saved (${layout.name})', (tester) async {
      final bridge = await mount(tester);
      await tester.tap(find.byKey(const ValueKey('cart-order-note')));
      await _settle(tester);
      final first = controllerOf(tester);
      await tester.enterText(find.byType(TextField).first, 'never saved');
      // Something else over it, from the cart beside it.
      await tester.tap(find.byKey(const ValueKey('cart-kitchen-note')));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expectDisposed(first, 'the note sheet');
      // The kitchen's own note is a sheet of the same kind: put away, its
      // controller goes too (it used to be left for the collector).
      final kitchen = controllerOf(tester);
      await tester.tap(back.first);
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expectDisposed(kitchen, 'the kitchen note sheet');
      expect(bridge.orderNote, 'Birthday — bring the cake last');

      await tester.tap(find.byKey(const ValueKey('cart-order-note')));
      await _settle(tester);
      final second = controllerOf(tester);
      expect(second, isNot(same(first)));
      await tester.enterText(find.byType(TextField).first, 'No sugar');
      await tester.tap(button('common.save'));
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(bridge.orderNote, 'No sugar');
      expectDisposed(second, 'the note sheet');
      await tester.pump(const Duration(seconds: 5));
    });
  }

  testWidgets("behind the bar (sheets over the window): the cart's note "
      'opens over the cart sheet, saves, and its controller goes', (
    tester,
  ) async {
    final bridge = _SizeBridge();
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _phone,
      bridge: bridge,
      shell: true,
    );
    await _settle(tester);
    await tester.tap(find.text('3 items'));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('cart-order-note')));
    await _settle(tester);
    final note = controllerOf(tester);
    await tester.enterText(find.byType(TextField).first, 'To go');
    await tester.tap(button('common.save'));
    await _settle(tester);
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
    expect(bridge.orderNote, 'To go');
    expectDisposed(note, 'the note sheet');
    await tester.pump(const Duration(seconds: 5));
  });
}

// ── fixtures ────────────────────────────────────────────────────────────────

const _arNames = {
  'espresso': 'إسبريسو',
  'latte': 'لاتيه',
  'flat': 'فلات وايت',
  'mocha': 'موكا',
  'cappuccino': 'كابتشينو',
  'americano': 'أمريكانو',
  'iced-latte': 'لاتيه مثلج',
  'lemonade': 'ليمونادة طازجة',
  'cake': 'كيكة الشوكولاتة',
  'croissant': 'كرواسون',
  'sandwich': 'كلوب ساندويتش',
  'salad': 'سلطة سيزر',
};

/// The stops of the matrix's dose: 0 to 20 g in halves.
final List<DoseStopView> _sizeDoseStops = [
  for (var i = 0; i <= 40; i++)
    DoseStopView(ticks: i * 5, label: (i / 2).toStringAsFixed(1)),
];

/// The matrix's counter: a menu led by an item with sizes, a required choice
/// and a dose wheel ("dial"), a long item that must scroll ("feast") and a
/// combo, all in the first category; four parked orders; three ways to pay
/// and the round notes; a floor. Arabic names in Arabic.
class _SizeBridge extends _FakeBridge {
  _SizeBridge({super.rtl}) : super(drafts: _sizeDrafts(rtl)) {
    withCombo = true;
    carts[null] = _restCart;
    // Fast mode's boxes, one of each kind of picture: the catalogue's art,
    // a photo from a file (the shop's upload), and none (the monogram).
    art = {'coffee': _artOf('coffee')};
    categories = [
      _pictured(
        'hot',
        _t('Hot', 'مشروبات ساخنة'),
        source: 'matched',
        kind: 'coffee',
      ),
      _pictured(
        'cold',
        _t('Cold', 'مشروبات باردة'),
        source: 'override_upload',
        path: _photoFile(),
      ),
      _pictured('food', _t('Food', 'مأكولات')),
    ];
    // Two combined categories stand first in the row (a box in Fast mode, a
    // chip in Standard): one with the catalogue's art and a name that takes
    // two lines, one with none; each opens its categories' items under a
    // heading per category.
    combined = [
      CombinedCategoryView(
        id: 'k-drinks',
        name: _t('Drinks and coffee', 'مشروبات ساخنة وباردة'),
        itemCount: 8,
        imageSource: 'matched',
        imageCatalogKey: 'coffee',
        sections: [
          CombinedSectionView(
            categoryId: 'cold',
            name: _t('Cold', 'مشروبات باردة'),
            itemIds: const ['iced-latte', 'lemonade'],
          ),
          CombinedSectionView(
            categoryId: 'hot',
            name: _t('Hot', 'مشروبات ساخنة'),
            itemIds: const [
              'espresso',
              'latte',
              'flat',
              'mocha',
              'cappuccino',
              'americano',
            ],
          ),
        ],
      ),
      CombinedCategoryView(
        id: 'k-all',
        name: _t('Everything', 'كل الأصناف'),
        itemCount: 12,
        imageSource: 'none',
        sections: [
          CombinedSectionView(
            categoryId: 'food',
            name: _t('Food', 'مأكولات'),
            itemIds: const ['cake', 'croissant', 'sandwich', 'salad'],
          ),
          CombinedSectionView(
            categoryId: 'hot',
            name: _t('Hot', 'مشروبات ساخنة'),
            itemIds: const [
              'espresso',
              'latte',
              'flat',
              'mocha',
              'cappuccino',
              'americano',
            ],
          ),
          CombinedSectionView(
            categoryId: 'cold',
            name: _t('Cold', 'مشروبات باردة'),
            itemIds: const ['iced-latte', 'lemonade'],
          ),
        ],
      ),
    ];
  }

  String _t(String en, String ar) => rtl ? ar : en;

  /// The parked orders renamed, by id.
  final Map<String, String> renamed = {};

  static List<DraftView> _sizeDrafts(bool rtl) => [
    DraftView(
      id: 'd1',
      name: rtl ? 'أحمد' : 'Ahmed',
      itemCount: 2,
      totalMinor: 9000,
      createdAt: '2026-09-12T18:40:00Z',
      lockedByOther: false,
      byOther: false,
    ),
    const DraftView(
      id: 'd2',
      name: '',
      itemCount: 3,
      totalMinor: 13500,
      createdAt: '2026-09-12T18:52:00Z',
      lockedByOther: false,
      byOther: false,
    ),
    DraftView(
      id: 'd3',
      name: rtl ? 'منى عادل' : 'Mona Adel',
      itemCount: 1,
      totalMinor: 4500,
      createdAt: '2026-09-12T19:03:00Z',
      tableId: 't6',
      tableLabel: 'T6',
      lockedByOther: false,
      byOther: false,
    ),
    DraftView(
      id: 'd4',
      name: '',
      itemCount: 6,
      totalMinor: 31000,
      createdAt: '2026-09-12T19:10:00Z',
      lockedByOther: false,
      byOther: true,
      createdByName: rtl ? 'كريم' : 'Karim',
    ),
  ];

  List<CartLineView> get _restCart => [
    _cartLine('espresso', _name('espresso', 'Espresso'), 3500, 1),
    _cartLine('flat', _name('flat', 'Flat white'), 5000, 2),
  ];

  String _name(String id, String en) => rtl ? (_arNames[id] ?? en) : en;

  /// Nine lines, one with choices and a note, one a combo: a cart that has to
  /// scroll on every tablet.
  List<CartLineView> get fullCart => [
    _cartLine('espresso', _name('espresso', 'Espresso'), 3500, 1),
    CartLineView(
      dealCutMinor: 0,
      kind: 'item',
      parts: const [],
      key: 'k-flat',
      itemId: 'flat',
      name: _name('flat', 'Flat white'),
      sizeLabel: _t('Large', 'كبير'),
      addons: [
        CartAddonView(
          addonItemId: 'oat',
          name: _t('Oat milk', 'حليب الشوفان'),
          qty: 1,
          priceModifierMinor: 1500,
        ),
        CartAddonView(
          addonItemId: 'shot',
          name: _t('Extra shot', 'جرعة إضافية'),
          qty: 2,
          priceModifierMinor: 1500,
        ),
      ],
      optionals: const [],
      notes: _t('Extra hot, no foam', 'ساخن جدًا، بدون رغوة'),
      unitPriceMinor: 9500,
      qty: 2,
      lineTotalMinor: 19000,
    ),
    _comboCartLine('combo:lunch-1'),
    for (final id in const [
      'latte',
      'mocha',
      'cappuccino',
      'americano',
      'iced-latte',
      'cake',
    ])
      _cartLine(
        id,
        _name(id, _items.firstWhere((i) => i.id == id).name),
        _items.firstWhere((i) => i.id == id).basePriceMinor,
        id == 'cake' ? 12 : 1,
      ),
  ];

  static const fullTotals = CartTotals(
    itemCount: 27,
    subtotalMinor: 128500,
    discountMinor: 0,
    taxMinor: 17990,
    serviceChargeMinor: 0,
    totalMinor: 146490,
  );

  MenuItemView get _dial => MenuItemView(
    kind: 'item',
    id: 'dial',
    name: _t('Spanish latte', 'سبانيش لاتيه'),
    description: _t(
      'Espresso, condensed milk, steamed milk',
      'إسبريسو، حليب مكثف، حليب مبخر',
    ),
    categoryId: 'hot',
    basePriceMinor: 6500,
    isActive: true,
    allowedAddonIds: const [],
    sizes: [
      ItemSizeView(
        id: 'ds',
        label: _t('Small', 'صغير'),
        priceMinor: 6500,
        isActive: true,
      ),
      ItemSizeView(
        id: 'dm',
        label: _t('Medium', 'وسط'),
        priceMinor: 7500,
        isActive: true,
      ),
      ItemSizeView(
        id: 'dl',
        label: _t('Large', 'كبير'),
        priceMinor: 8500,
        isActive: true,
      ),
    ],
    addonSlots: const [],
    optionalFields: const [],
    recipes: const [],
    recipeSteps: const [],
  );

  MenuItemView get _feast => MenuItemView(
    kind: 'item',
    id: 'feast',
    name: _t('Build-your-own sandwich', 'ساندويتش على ذوقك'),
    description: _t(
      'Pick a bread, a cheese, up to three sauces and as many vegetables '
          'as you like. Toasted on request.',
      'اختر الخبز والجبن وحتى ثلاث صلصات وما تشاء من الخضروات. يُحمَّص عند '
          'الطلب.',
    ),
    categoryId: 'hot',
    basePriceMinor: 9500,
    isActive: true,
    allowedAddonIds: const [],
    sizes: const [],
    addonSlots: const [],
    optionalFields: [
      for (final (i, n) in [
        _t('Toasted', 'محمص'),
        _t('Cut in half', 'مقطوع نصفين'),
        _t('No salt', 'بدون ملح'),
        _t('Extra napkins', 'مناديل إضافية'),
        _t('Gluten-free bread', 'خبز خالٍ من الغلوتين'),
        _t('Wrap it to go', 'تغليف للسفر'),
      ].indexed)
        OptionalFieldView(
          id: 'of$i',
          name: n,
          priceMinor: i == 4 ? 1500 : 0,
          isActive: true,
        ),
    ],
    recipes: const [],
    recipeSteps: [
      RecipeStepView(
        name: _t('Toast the bread', 'حمّص الخبز'),
        note: _t('Two minutes each side', 'دقيقتان لكل جانب'),
      ),
      RecipeStepView(name: _t('Layer the fillings', 'رتّب الحشوات')),
      RecipeStepView(name: _t('Wrap and label', 'غلّف وضع الملصق')),
    ],
  );

  MenuItemView get _lunch => MenuItemView(
    kind: 'combo',
    id: 'lunch',
    name: _t('Lunch deal', 'عرض الغداء'),
    categoryId: 'hot',
    basePriceMinor: 8000,
    isActive: true,
    allowedAddonIds: const [],
    sizes: const [],
    addonSlots: const [],
    optionalFields: const [],
    recipes: const [],
    recipeSteps: const [],
  );

  ComboChoiceDetail _choice(
    String id,
    String name, {
    int surcharge = 0,
    bool isDefault = false,
  }) => ComboChoiceDetail(
    itemId: id,
    name: name,
    basePriceMinor: 3000,
    surchargeMinor: surcharge,
    sizes: const [],
    isDefault: isDefault,
    customisable: false,
    mustCustomise: false,
    available: true,
  );

  ComboDetail get _lunchDetail => ComboDetail(
    id: 'lunch',
    name: _t('Lunch deal', 'عرض الغداء'),
    description: _t(
      'A main, a drink and a side',
      'طبق رئيسي ومشروب وطبق جانبي',
    ),
    priceMinor: 8000,
    isFixed: false,
    availableNow: true,
    slots: [
      ComboSlotDetail(
        id: 's-main',
        name: _t('Main', 'الطبق الرئيسي'),
        min: 1,
        max: 1,
        ruleLabel: _t('Choose 1', 'اختر 1'),
        defaultItemId: 'croissant',
        choices: [
          _choice(
            'croissant',
            _name('croissant', 'Croissant'),
            isDefault: true,
          ),
          _choice('cake', _name('cake', 'Chocolate cake')),
          _choice(
            'sandwich',
            _name('sandwich', 'Club sandwich'),
            surcharge: 2500,
          ),
          _choice('salad', _name('salad', 'Caesar salad'), surcharge: 1500),
        ],
      ),
      ComboSlotDetail(
        id: 's-drink',
        name: _t('Drink', 'المشروب'),
        min: 1,
        max: 1,
        ruleLabel: _t('Choose 1', 'اختر 1'),
        choices: [
          _choice('latte', _name('latte', 'Latte')),
          _choice('americano', _name('americano', 'Americano')),
          _choice('iced-latte', _name('iced-latte', 'Iced latte')),
          _choice('lemonade', _name('lemonade', 'Fresh lemonade')),
        ],
      ),
    ],
  );

  ModifierOptionView _opt(String id, String en, String ar, [int price = 0]) =>
      ModifierOptionView(id: id, name: _t(en, ar), chargedPriceMinor: price);

  ModifierGroupView get _milk => ModifierGroupView(
    groupId: 'g-milk',
    name: _t('Milk', 'الحليب'),
    kind: ModifierGroupKind.addon,
    addonType: 'milk_type',
    isRequired: true,
    minSelections: 1,
    maxSelections: 1,
    options: [
      _opt('full', 'Full fat', 'كامل الدسم'),
      _opt('skim', 'Skimmed', 'خالي الدسم'),
      _opt('oat', 'Oat milk', 'حليب الشوفان', 1500),
      _opt('almond', 'Almond milk', 'حليب اللوز', 1500),
      _opt('lactose', 'Lactose free', 'خالٍ من اللاكتوز', 1000),
    ],
  );

  ModifierGroupView get _syrup => ModifierGroupView(
    groupId: 'g-syrup',
    name: _t('Syrup', 'النكهة'),
    kind: ModifierGroupKind.addon,
    addonType: 'syrup',
    isRequired: false,
    minSelections: 0,
    maxSelections: 2,
    options: [
      _opt('vanilla', 'Vanilla', 'فانيليا', 1000),
      _opt('caramel', 'Caramel', 'كراميل', 1000),
      _opt('hazelnut', 'Hazelnut', 'بندق', 1000),
    ],
  );

  ModifierGroupView get _extras => ModifierGroupView(
    groupId: 'g-extra',
    name: 'extra',
    kind: ModifierGroupKind.addon,
    addonType: 'extra',
    isRequired: false,
    minSelections: 0,
    options: [
      _opt('shot', 'Extra shot', 'جرعة إضافية', 1500),
      _opt('cream', 'Whipped cream', 'كريمة مخفوقة', 1000),
      _opt('cinnamon', 'Cinnamon', 'قرفة'),
      _opt('drizzle', 'Chocolate drizzle', 'صوص الشوكولاتة', 800),
    ],
  );

  List<ModifierGroupView> get _feastGroups => [
    ModifierGroupView(
      groupId: 'g-bread',
      name: _t('Bread', 'الخبز'),
      kind: ModifierGroupKind.addon,
      addonType: 'bread',
      isRequired: true,
      minSelections: 1,
      maxSelections: 1,
      options: [
        _opt('white', 'White', 'أبيض'),
        _opt('brown', 'Brown', 'أسمر'),
        _opt('sourdough', 'Sourdough', 'خبز العجين المخمر', 1000),
        _opt('baguette', 'Baguette', 'باجيت'),
        _opt('brioche', 'Brioche bun', 'خبز البريوش', 1200),
      ],
    ),
    ModifierGroupView(
      groupId: 'g-cheese',
      name: _t('Cheese', 'الجبن'),
      kind: ModifierGroupKind.addon,
      addonType: 'cheese',
      isRequired: true,
      minSelections: 1,
      maxSelections: 1,
      options: [
        _opt('cheddar', 'Cheddar', 'شيدر'),
        _opt('mozzarella', 'Mozzarella', 'موتزاريلا'),
        _opt('halloumi', 'Grilled halloumi', 'حلوم مشوي', 1500),
        _opt('nocheese', 'No cheese', 'بدون جبن'),
      ],
    ),
    ModifierGroupView(
      groupId: 'g-sauce',
      name: _t('Sauces', 'الصلصات'),
      kind: ModifierGroupKind.addon,
      addonType: 'sauce',
      isRequired: false,
      minSelections: 0,
      maxSelections: 3,
      options: [
        _opt('mayo', 'Mayonnaise', 'مايونيز'),
        _opt('mustard', 'Honey mustard', 'خردل بالعسل'),
        _opt('bbq', 'Barbecue', 'باربكيو'),
        _opt('garlic', 'Garlic sauce', 'ثومية'),
        _opt('tahini', 'Tahini', 'طحينة'),
        _opt('hot', 'Hot sauce', 'صلصة حارة'),
        _opt('pesto', 'Basil pesto', 'بيستو الريحان', 800),
        _opt('ranch', 'Ranch', 'رانش'),
      ],
    ),
    ModifierGroupView(
      groupId: 'g-veg',
      name: _t('Vegetables', 'الخضروات'),
      kind: ModifierGroupKind.addon,
      addonType: 'veg',
      isRequired: false,
      minSelections: 0,
      options: [
        _opt('lettuce', 'Lettuce', 'خس'),
        _opt('tomato', 'Tomato', 'طماطم'),
        _opt('cucumber', 'Cucumber', 'خيار'),
        _opt('onion', 'Red onion', 'بصل أحمر'),
        _opt('pickles', 'Pickles', 'مخلل'),
        _opt('olives', 'Black olives', 'زيتون أسود'),
        _opt('jalapeno', 'Jalapeño', 'هالبينو'),
        _opt('rocket', 'Rocket', 'جرجير'),
        _opt('peppers', 'Roasted peppers', 'فلفل مشوي', 500),
        _opt('mushroom', 'Mushrooms', 'مشروم', 700),
      ],
    ),
  ];

  List<ModifierGroupView> _groupsOf(String? id) => switch (id) {
    'dial' => [_milk, _syrup, _extras],
    'feast' => _feastGroups,
    _ => const [],
  };

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName;
    final a = invocation.namedArguments;
    if (name == #renameDraft) {
      renamed[a[#id] as String] = a[#name] as String;
      return Future<void>.value();
    }
    if (name == #listMenuItems) {
      menuReads++;
      return Future<List<MenuItemView>>.value([
        _dial,
        _feast,
        _lunch,
        for (final i in _items)
          MenuItemView(
            kind: i.kind,
            id: i.id,
            name: _name(i.id, i.name),
            categoryId: i.categoryId,
            basePriceMinor: i.basePriceMinor,
            isActive: true,
            allowedAddonIds: const [],
            sizes: i.sizes,
            addonSlots: const [],
            optionalFields: const [],
            recipes: const [],
            recipeSteps: const [],
          ),
      ]);
    }
    if (name == #comboDetail) return _lunchDetail;
    if (name == #listItemModifierGroups) {
      return Future<List<ModifierGroupView>>.value(
        _groupsOf(a[#itemId] as String?),
      );
    }
    if (name == #listItemAddons) {
      return Future<List<ItemAddonView>>.value([
        for (final g in _groupsOf(a[#itemId] as String?))
          for (final o in g.options)
            ItemAddonView(
              addonItemId: o.id,
              name: o.name,
              addonType: g.addonType ?? '',
              chargedPriceMinor: o.chargedPriceMinor,
            ),
      ]);
    }
    if (name == #listItemDoses) {
      return Future<List<ItemDoseView>>.value([
        if (a[#itemId] == 'dial')
          ItemDoseView(
            groupId: 'g-dose',
            name: _t('Coffee dose', 'جرعة القهوة'),
            optionId: 'coffee',
            unit: _t('g', 'جم'),
            stops: _sizeDoseStops,
            startTicks: 160,
            unitPriceMinor: 50,
            optional: false,
            namedStops: const [],
          ),
      ]);
    }
    if (name == #previewConfiguredLine &&
        (a[#itemId] == 'dial' || a[#itemId] == 'feast')) {
      final qty = a[#qty] as int;
      final size = a[#sizeLabel] as String?;
      final addons = a[#addons] as List<AddonSelection>? ?? const [];
      final names = {
        for (final g in _groupsOf(a[#itemId] as String?))
          for (final o in g.options) o.id: o.name,
      };
      final base = a[#itemId] == 'dial' ? 6500 : 9500;
      return Future<LinePreviewView>.value(
        LinePreviewView(
          unitTotalMinor: base + 1500,
          extrasMinor: 1500,
          lineTotalMinor: (base + 1500) * qty,
          qty: qty,
          baseMinor: base,
          sizeLabel: size,
          sizeDeltaMinor: 0,
          paid: const [],
          // The selection in words, as the core says it: the footer's chips.
          summary: [
            if (size != null)
              LineSummaryPartView(kind: 'size', refId: size, text: size),
            for (final s in addons)
              LineSummaryPartView(
                kind: 'addon',
                refId: s.addonItemId,
                text: names[s.addonItemId] ?? s.addonItemId,
              ),
          ],
        ),
      );
    }
    if (name == #cartAddConfigured &&
        (a[#itemId] == 'dial' || a[#itemId] == 'feast')) {
      final id = a[#itemId] as String;
      final item = id == 'dial' ? _dial : _feast;
      _cartOf(invocation).add(_cartLine(id, item.name, item.basePriceMinor, 1));
      return Future<List<CartLineView>>.value(List.of(_cartOf(invocation)));
    }
    if (name == #availablePaymentMethods) {
      return Future<List<PaymentMethodView>>.value([
        PaymentMethodView(
          id: 'cash',
          name: _t('Cash', 'نقدي'),
          isCash: true,
          icon: 'cash',
          color: '#178A4C',
        ),
        PaymentMethodView(
          id: 'card',
          name: _t('Card', 'بطاقة'),
          isCash: false,
          icon: 'card',
          color: '#1F5FBF',
        ),
        PaymentMethodView(
          id: 'instapay',
          name: _t('InstaPay', 'إنستاباي'),
          isCash: false,
          icon: 'instapay',
          color: '#6B3FA0',
        ),
      ]);
    }
    if (name == #cashQuickTenders) {
      // The two round notes over the due, as the core picks them.
      final due = a[#dueMinor] as int;
      final up = ((due ~/ 10000) + 1) * 10000;
      return [
        CashQuickTenderView(amountMinor: up, label: '${up ~/ 100}'),
        CashQuickTenderView(
          amountMinor: up + 10000,
          label: '${(up + 10000) ~/ 100}',
        ),
      ];
    }
    return super.noSuchMethod(invocation);
  }
}

// ── the probe ───────────────────────────────────────────────────────────────

/// The smallest thing a finger is asked to hit (SPEC §13).
const double _minTarget = 44;

/// Walks one [_SizeCase] and lists what is wrong with it.
class _SizeProbe {
  _SizeProbe(this.tester, this.c);

  final WidgetTester tester;
  final _SizeCase c;

  late final _SizeBridge bridge;
  late final ProviderContainer container;

  /// What is wrong, as "step: finding".
  final findings = <String>[];

  /// What was measured (widths, columns), for the report.
  final measured = <String, Object?>{};

  final _errors = <FlutterErrorDetails>[];
  String _step = 'mount';

  Size get window => c.device.size;
  bool get ar => c.ar;
  bool get tablet => MadarLayout.fromSize(window).isTablet;

  /// Whether the cart should be a column beside the menu's panel in this
  /// window: a tablet whose page (the window less the rail) has the room.
  bool get splits =>
      tablet &&
      Responsive.sellSplitFits(
        window.width - Metrics.railWidth,
        cartColumn: MadarRoom.fromSize(window).cartColumnWidth,
      );

  bool get fast => panel && c.layout == SellLayout.fast;

  /// Whether the screen is hosting its sheets in the panel right now.
  bool get panel => find.byType(MadarPanelHost).evaluate().isNotEmpty;

  String w(String key) => coreWord(key, arabic: ar);

  void _fail(String what) => findings.add('$_step: $what');

  // ── finders ───────────────────────────────────────────────────────────────

  Finder get _cart => find.byType(SellCart);
  Finder get _menu => find.byType(MenuGrid);
  Finder get _back => find.byKey(const ValueKey('panel-back'));

  Finder _in(Finder of, Finder matching) =>
      find.descendant(of: of, matching: matching);

  Finder _tile(String id) =>
      find.byWidgetPredicate((x) => x is SellTile && x.item.id == id);

  Finder _button(String label) =>
      find.byWidgetPredicate((x) => x is MadarButton && x.label == label);

  // ── the run ───────────────────────────────────────────────────────────────

  Future<void> run() async {
    // Every layout error, not only the first: the binding keeps one and
    // prints the rest.
    final reporter = FlutterError.onError;
    FlutterError.onError = _errors.add;
    // A computer's window lays out by the desktop rule (MadarLayout).
    debugDefaultTargetPlatformOverride = c.device.platform;
    try {
      await _walk();
    } finally {
      FlutterError.onError = reporter;
    }
    // Let the toast and the Done page's timers run out.
    await tester.pump(const Duration(seconds: 8));
    if (_sizeReport) {
      Directory('build/size-matrix').createSync(recursive: true);
      File('build/size-matrix/${c.name}.json').writeAsStringSync(
        jsonEncode({
          'case': c.name,
          'device': c.device.name,
          'width': window.width,
          'height': window.height,
          'layout': c.layout.name,
          'lang': ar ? 'ar' : 'en',
          'scale': c.scale,
          'measured': measured,
          'findings': findings,
        }),
      );
    }
    debugDefaultTargetPlatformOverride = null;
    expect(findings, isEmpty, reason: '${c.name}:\n  ${findings.join('\n  ')}');
  }

  Future<void> _walk() async {
    bridge = _SizeBridge(rtl: ar);
    container = await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: window,
      bridge: bridge,
      layout: c.layout,
      shell: true,
      textScale: c.scale,
      safeArea: c.device.safe,
    );
    await _settle(tester);
    for (final (name, step) in <(String, Future<void> Function())>[
      ('rest', _rest),
      ('flow', _flow),
      ('combined', _combined),
      ('search', _search),
      ('item', _item),
      ('long', _longItem),
      ('combo', _combo),
      ('cart', _fullCart),
      ('parked', _parkedAndRename),
      ('note', _note),
      ('chit', _chit),
      ('charge', _chargeAndDone),
    ]) {
      _step = name;
      try {
        await step();
      } on Object catch (e) {
        // A step that could not be walked is a finding, not the end of the
        // case: say so, put the screen back, go on.
        _fail('could not be walked: ${'$e'.split('\n').first}');
      }
      await _home();
    }
  }

  /// Back to the screen at rest: whatever a step left open is put away.
  Future<void> _home() async {
    await _check(picture: false);
    FocusManager.instance.primaryFocus?.unfocus();
    for (var i = 0; i < 4 && _back.evaluate().isNotEmpty; i++) {
      tester.widget<InkWell>(_back.first).onTap!();
      await _settle(tester);
    }
    for (var i = 0; i < 4; i++) {
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      if (!nav.canPop()) break;
      nav.pop();
      await _settle(tester);
      await tester.pump(const Duration(milliseconds: 600));
    }
  }

  // ── steps ─────────────────────────────────────────────────────────────────

  Future<void> _rest() async {
    measured['panel'] = panel;
    if (panel != splits) {
      _fail(
        splits
            ? 'the cart is not a column beside the menu'
            : 'the cart is a column where there is no room for the panel',
      );
    }
    if (panel) {
      final cart = tester.getRect(_cart);
      final menu = tester.getRect(_menu);
      measured['cartWidth'] = cart.width;
      measured['panelWidth'] = menu.width;
      measured['panelHeight'] = menu.height;
      final column = MadarRoom.fromSize(window).cartColumnWidth;
      if ((cart.width - column).abs() > 0.5) {
        _fail('the cart column is ${cart.width} wide, not $column');
      }
      if (menu.width < Responsive.sellPanelMinWidth - 0.5) {
        _fail('the panel is ${menu.width} wide');
      }
      // The cart first in Fast mode, the menu first in Standard; "first" is
      // the right-hand side in Arabic.
      final cartOnLeft = cart.center.dx < menu.center.dx;
      if (cartOnLeft != (fast != ar)) {
        _fail('the cart is on the ${cartOnLeft ? 'left' : 'right'}');
      }
      if (cart.overlaps(menu.deflate(0.5))) {
        _fail('the cart ($cart) and the menu ($menu) overlap');
      }
      _whole('the cart', _cart);
      _whole('the menu', _menu);
      _cartCharge();
    } else {
      _primary(
        'the bar',
        find.byType(SellBar),
        minHeight: 0,
        mayTruncate: true,
      );
    }
    final rail = find.byType(MadarRail);
    if (rail.evaluate().isNotEmpty) {
      final r = tester.getRect(rail);
      final onLeft = r.center.dx < window.width / 2;
      if (onLeft == ar) {
        _fail('the rail is on the ${onLeft ? 'left' : 'right'}');
      }
    }
    if (fast) {
      final boxes = find.byWidgetPredicate(
        (x) =>
            x.key is ValueKey<String> &&
            (x.key! as ValueKey<String>).value.contains('-box-'),
      );
      measured['boxColumns'] = _firstRow(boxes);
      if (_firstRow(boxes) < 2) {
        _fail('the category boxes are ${_firstRow(boxes)} across');
      }
      // Each box draws its picture, whole: the catalogue's art, the photo
      // once its file is read, the monogram.
      await _loadPictures(tester);
      for (final (id, key) in const [
        ('hot', 'category-art'),
        ('cold', 'category-photo'),
        ('food', 'category-monogram'),
      ]) {
        final box = find.byKey(ValueKey('category-box-$id'));
        final picture = _in(box, find.byKey(ValueKey(key)));
        if (picture.evaluate().isEmpty) {
          _fail('the $id box does not draw its $key');
          continue;
        }
        final frame = tester.getRect(box);
        final rect = tester.getRect(picture.first);
        if (!_contains(frame, rect)) {
          _fail('the $id picture ($rect) is outside its box ($frame)');
        }
        // It gives way to a name on two lines, never past its floor of 32.
        measured['picture-$id'] = rect.shortestSide;
        if (rect.shortestSide < 32 - 0.5) {
          _fail(
            'the $id picture is squeezed to '
            '${rect.shortestSide.toStringAsFixed(1)}',
          );
        }
        final label = _in(box, find.byType(MadarClippedText));
        if (label.evaluate().isNotEmpty) {
          final p = tester.renderObject<RenderParagraph>(
            _in(label.first, find.byType(RichText)).first,
          );
          measured['nameCut-$id'] = p.didExceedMaxLines;
        }
        // Clear of the name under it.
        for (final e in _in(box, find.byType(RichText)).evaluate()) {
          final words = tester.getRect(find.byWidget(e.widget));
          if (_in(picture.first, find.byWidget(e.widget)).evaluate().isEmpty &&
              words.overlaps(rect.deflate(0.5))) {
            _fail('the $id picture is under its words ($words over $rect)');
          }
        }
      }
      await _check();
      await _tap(
        'the Hot category',
        find.byKey(const ValueKey('category-box-hot')),
      );
      _step = 'category';
    }
    final columns = _firstRow(find.byType(SellTile));
    measured['tileColumns'] = columns;
    if (find.byType(SellTile).evaluate().isNotEmpty) {
      measured['tileWidth'] = tester.getSize(find.byType(SellTile).first).width;
    }
    if (columns < 2) _fail('the tiles are $columns across');
    await _check();
  }

  /// A combined category: its entry stands first in the row (a box in Fast
  /// mode, a chip in Standard), whole and tappable; it opens the items of its
  /// categories under a heading per category, the grid keeping its columns;
  /// the last section can be reached. Then the screen is put back as [_rest]
  /// left it (Fast: the Hot category open; Standard: every item on show).
  Future<void> _combined() async {
    final fastNow = fast;
    final back = find.byKey(const ValueKey('category-back'));
    if (fastNow) {
      if (!await _tap('back to the boxes', back)) return;
      // First in the row: before every real category, in reading order.
      final first = find.byKey(const ValueKey('combined-box-k-drinks'));
      final hot = find.byKey(const ValueKey('category-box-hot'));
      if (first.evaluate().isEmpty || hot.evaluate().isEmpty) {
        return _fail('the combined box is not in the row');
      }
      final a = tester.getRect(first);
      final b = tester.getRect(hot);
      final before =
          a.top < b.top - 0.5 ||
          ((a.top - b.top).abs() < 0.5 &&
              (ar ? a.center.dx > b.center.dx : a.center.dx < b.center.dx));
      if (!before) _fail('the combined box ($a) is not before Hot ($b)');
      // Its picture and its words, whole, as a category's box.
      for (final (id, key) in const [
        ('k-drinks', 'category-art'),
        ('k-all', 'category-monogram'),
      ]) {
        final box = find.byKey(ValueKey('combined-box-$id'));
        final picture = _in(box, find.byKey(ValueKey(key)));
        if (picture.evaluate().isEmpty) {
          _fail('the $id box does not draw its $key');
          continue;
        }
        final frame = tester.getRect(box);
        final rect = tester.getRect(picture.first);
        if (!_contains(frame, rect)) {
          _fail('the $id picture ($rect) is outside its box ($frame)');
        }
        if (rect.shortestSide < 32 - 0.5) {
          _fail(
            'the $id picture is squeezed to '
            '${rect.shortestSide.toStringAsFixed(1)}',
          );
        }
      }
      await _check();
      if (!await _tap('the combined box', first)) return;
    } else {
      final chip = find.byKey(const ValueKey('combined-chip-k-drinks'));
      final hot = find.byKey(const ValueKey('category-chip-hot'));
      if (chip.evaluate().isEmpty) return _fail('no combined chip');
      if (hot.evaluate().isNotEmpty) {
        final a = tester.getRect(chip).center.dx;
        final b = tester.getRect(hot).center.dx;
        if (ar ? a < b : a > b) _fail('the combined chip is after Hot');
      }
      if (!await _tap('the combined chip', chip)) return;
    }
    // The headed page.
    final cold = find.byKey(const ValueKey('combined-heading-cold'));
    final hotHeading = find.byKey(const ValueKey('combined-heading-hot'));
    if (cold.evaluate().isEmpty) {
      _fail('no heading over the first section');
    } else {
      _whole('the first heading', cold);
      // The heading is as wide as the grid under it, and says its name whole.
      final p = tester.renderObject<RenderParagraph>(
        _in(cold, find.byType(RichText)).first,
      );
      if (p.didExceedMaxLines) _fail('the heading is cut');
      final firstTile = _tile('iced-latte');
      if (firstTile.evaluate().isEmpty) {
        _fail('the first section has no tile under its heading');
      } else if (tester.getRect(firstTile).top <
          tester.getRect(cold).bottom - 0.5) {
        _fail('the first tile is over its heading');
      }
    }
    final columns = _firstRow(find.byType(SellTile));
    measured['combinedTileColumns'] = columns;
    if (columns < 2) _fail('the tiles are $columns across');
    // A headed section keeps the grid a category has: the same tile width.
    if (find.byType(SellTile).evaluate().isNotEmpty) {
      final width = tester.getSize(find.byType(SellTile).first).width;
      measured['combinedTileWidth'] = width;
      if (measured['tileWidth'] case final double rest
          when (rest - width).abs() > 0.5) {
        _fail('a tile is $width wide, not the $rest of a category');
      }
    }
    await _check();
    // The second section is a scroll away at most, and whole once there.
    if (hotHeading.evaluate().isEmpty) {
      // Below the fold (a short window shows one section at a time): scroll
      // the page as a finger does, a little at a time, until it comes up.
      final page = find.descendant(
        of: find.byKey(const PageStorageKey('sell-combined-k-drinks')),
        matching: find.byType(Scrollable),
      );
      try {
        await tester.scrollUntilVisible(
          hotHeading,
          80,
          scrollable: page.first,
          maxScrolls: 60,
        );
      } on Object {
        // Not found: said below.
      }
      await _settle(tester);
    }
    if (hotHeading.evaluate().isEmpty) {
      _fail('the second section cannot be reached');
    } else {
      await tester.ensureVisible(hotHeading);
      await _settle(tester);
      _whole('the second heading', hotHeading);
    }
    await _check(picture: false);
    // Put the screen back.
    if (fastNow) {
      await _tap('back to the boxes', back);
      await _tap(
        'the Hot category',
        find.byKey(const ValueKey('category-box-hot')),
      );
    } else {
      // The strip scrolls sideways: opening a chip further along can leave
      // All off its near edge, a swipe away. [_tap] brings it back first.
      await _tap(
        'the All chip',
        find.widgetWithText(MadarChip, w('order.all'), skipOffstage: false),
      );
    }
  }

  /// The cart's own action. In a column too short to pin its footer the cart
  /// scrolls as one (`kCartScrollsBelow`): Charge is then a scroll away, and
  /// must be whole once it is brought into view.
  void _cartCharge() {
    final charge = find.byKey(const ValueKey('cart-charge'));
    if (charge.evaluate().isEmpty) return _fail('no Charge in the cart');
    final pinned = tester.getSize(_cart).height >= kCartScrollsBelow;
    measured['cartPinned'] = pinned;
    if (pinned) _primary('Charge in the cart', charge);
  }

  /// The order flow's strip over the catalogue: orders that wait (one late,
  /// one with a long name, a table's round, an online order), in the menu's
  /// own width, checked like every other state; and gone, giving the room
  /// back, when nothing waits.
  Future<void> _flow() async {
    FlowUnitView unit(
      String id, {
      String kind = 'counter',
      String step = 'preparing',
      String? number,
      String? customer,
      String? table,
      int? round,
      int waited = 120,
      bool late = false,
      bool onTheWay = false,
    }) => FlowUnitView(
      id: id,
      kind: kind,
      step: step,
      displayNumber: number,
      customerName: customer,
      tableLabel: table,
      roundNumber: round,
      startedAtMs: 0,
      onTheWay: onTheWay,
      waitedSeconds: waited,
      late_: late,
      canHandOver: kind != 'online',
      canReopen: false,
      queued: false,
      needsServePick: false,
      lines: const [],
    );
    void reread() {
      container.read(catalogTickProvider.notifier).bump();
      container.read(orderFlowTickProvider.notifier).bump();
    }

    final before = tester.getRect(_menu);
    bridge
      ..flowOn = true
      ..flowUnits = [
        unit('f1', number: 'A-41', waited: 780, late: true),
        unit(
          'f2',
          number: 'A-42',
          customer: ar
              ? 'عبد الرحمن عبد العزيز المصري'
              : 'Abdelrahman Abdelaziz Elmasry',
        ),
        unit('f3', kind: 'round', step: 'ready', table: 'T12', round: 3),
        unit(
          'f4',
          kind: 'online',
          step: 'ready',
          number: 'D-9',
          onTheWay: true,
        ),
        unit('f5', number: 'A-43', waited: 20),
        unit('f6', number: 'A-44', waited: 5),
      ];
    reread();
    await _settle(tester);
    final strip = find.byKey(const ValueKey('flow-strip'));
    if (strip.evaluate().isEmpty) {
      _fail('the orders strip is not shown');
    } else {
      final r = tester.getRect(strip);
      measured['flowStripHeight'] = r.height;
      final menu = tester.getRect(_menu);
      if (r.left < menu.left - 0.5 || r.right > menu.right + 0.5) {
        _fail('the orders strip ($r) leaves the menu ($menu)');
      }
      _whole(
        'the first waiting order',
        find.byKey(const ValueKey('flow-chip:f1')),
      );
    }
    await _check();
    // A tap opens the first one; its sheet hands it over and closes (the
    // core answers; the fake keeps it).
    final chip = find.byKey(const ValueKey('flow-chip:f1'));
    if (chip.evaluate().isNotEmpty) {
      await tester.tap(chip);
      await _settle(tester);
      final handOver = find.byKey(const ValueKey('flow-unit-hand-over'));
      if (handOver.evaluate().isEmpty) {
        _fail('a tap on a waiting order does not open it');
      } else {
        await tester.tap(handOver);
        await _settle(tester);
      }
      await _check(picture: false);
    }
    // A rush: fourteen waiting, more than any window's strip shows. Every
    // one stays one tap away: All 14 stands whole in the window, and its
    // list reaches the last order.
    _step = 'flow-many';
    bridge.flowUnits = [
      for (var i = 1; i <= 14; i++)
        unit('m$i', number: 'B-${10 + i}', waited: 60 * i, late: i == 1),
    ];
    reread();
    await _settle(tester);
    final all = find.byKey(const ValueKey('flow-all'));
    _whole('All, with fourteen waiting', all);
    await _check();
    if (all.evaluate().isNotEmpty) {
      await tester.tap(all);
      await _settle(tester);
      final last = find.byKey(const ValueKey('flow-all-row:m14'));
      final list = find.byKey(const ValueKey('flow-all-list'));
      if (list.evaluate().isEmpty) {
        _fail('All does not open the list of every waiting order');
      } else {
        await tester.scrollUntilVisible(
          last,
          120,
          scrollable: find.descendant(
            of: list,
            matching: find.byType(Scrollable),
          ),
        );
        await _settle(tester);
        _whole('the last waiting order in the list', last);
        _whole(
          "the last order's Hand over",
          find.byKey(const ValueKey('flow-all-hand-over:m14')),
        );
      }
      await _check();
      await _home();
    }
    _step = 'flow';
    bridge
      ..flowUnits = const []
      ..flowOn = false;
    reread();
    await _settle(tester);
    if (strip.evaluate().isNotEmpty) {
      _fail('the orders strip stays with nothing waiting');
    }
    final after = tester.getRect(_menu);
    if (after != before) {
      _fail('the menu did not get its room back: $before -> $after');
    }
  }

  Future<void> _search() async {
    final glyph = find.byWidgetPredicate(
      (x) => x is MadarGlyphTile && x.glyph == MadarGlyph.search,
    );
    _primary('the search tile', glyph, mayTruncate: true);
    if (!await _tap('the search tile', glyph)) return;
    final field = find.byWidgetPredicate(
      (x) => x is MadarField && x.kind == MadarFieldKind.search,
    );
    if (field.evaluate().isEmpty) {
      _fail('the search field did not open');
    } else {
      _primary('the search field', field, mayTruncate: true);
      await tester.enterText(
        _in(field, find.byType(EditableText)).first,
        ar ? 'لا' : 'la',
      );
      await _settle(tester);
      if (find.byType(SellTile).evaluate().isEmpty) {
        _fail('search found nothing');
      }
    }
    await _check();
    await _tap(
      'the search close tile',
      find.byWidgetPredicate(
        (x) => x is MadarGlyphTile && x.glyph == MadarGlyph.close,
      ),
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await _settle(tester);
  }

  /// Close what is open: by the panel's own way back, or the sheet's.
  Future<void> _close(Type sheet) async {
    if (panel) await _tap('"Back to menu"', _back);
    final open = find.byType(sheet);
    if (open.evaluate().isNotEmpty) {
      if (panel) _fail('"Back to menu" left $sheet open');
      MadarSheet.close<void>(tester.element(open.first));
      await _settle(tester);
      await tester.pump(const Duration(milliseconds: 600));
    }
  }

  Future<void> _item() async {
    if (!await _tap('the Spanish latte tile', _tile('dial'))) return;
    final sheet = find.byType(ItemDetailSheet);
    if (sheet.evaluate().isEmpty) return _fail('the item sheet did not open');
    final footer = _in(find.byType(ItemSheetFooter), find.byType(MadarButton));
    // Nothing chosen yet: the button says what is missing, and is all there.
    _primary('"Select size"', footer, enabled: false);
    _page(sheet);
    await _check();
    // The size, the required milk: Add is live.
    _step = 'item-picked';
    await _tapIn('Large', sheet, find.text(bridge._t('Large', 'كبير')));
    await _tapIn(
      'Oat milk',
      sheet,
      find.text(bridge._t('Oat milk', 'حليب الشوفان')),
    );
    final wheel = find.byType(MadarWheel);
    if (wheel.evaluate().isEmpty) {
      _fail('no dose wheel');
    } else {
      await tester.ensureVisible(wheel.first);
      await _settle(tester);
      measured['itemBodyHeight'] = tester
          .getSize(_in(sheet, find.byType(SingleChildScrollView)).first)
          .height;
      final box = tester.getSize(wheel.first);
      if (box.height < MadarWheel.rowExtent * MadarWheel.rowsInView - 0.5) {
        _fail('the dose wheel is ${box.height} tall');
      }
      _shown(
        'the dose wheel',
        wheel,
        within: _in(sheet, find.byType(SingleChildScrollView)).first,
      );
    }
    _primary('Add to cart', footer, label: w('order.add_to_cart'));
    await _check();
    await _close(ItemDetailSheet);
  }

  Future<void> _longItem() async {
    if (!await _tap('the sandwich tile', _tile('feast'))) return;
    final sheet = find.byType(ItemDetailSheet);
    if (sheet.evaluate().isEmpty) return _fail('the long item did not open');
    final footer = _in(find.byType(ItemSheetFooter), find.byType(MadarButton));
    _primary('"Select bread"', footer, enabled: false);
    _page(sheet);
    await _check();
    // It scrolls: the note at its very end comes into view, and the footer
    // has not moved.
    _step = 'long-end';
    final before = tester.getRect(footer.first);
    final body = _in(sheet, find.byType(SingleChildScrollView)).first;
    measured['longBodyHeight'] = tester.getSize(body).height;
    final note = _in(
      sheet,
      find.byWidgetPredicate(
        (x) => x is MadarField && x.kind == MadarFieldKind.note,
      ),
    );
    if (note.evaluate().isEmpty) {
      _fail('no note field at the end of the item');
    } else {
      await tester.ensureVisible(note.last);
      await _settle(tester);
      _shown('the note field', note.last, within: body);
    }
    final after = tester.getRect(footer.first);
    if ((after.top - before.top).abs() > 0.5) {
      _fail('the footer moved when the item scrolled');
    }
    _primary('"Select bread"', footer, enabled: false);
    await _check();
    await _close(ItemDetailSheet);
  }

  Future<void> _combo() async {
    if (!await _tap('the Lunch deal tile', _tile('lunch'))) return;
    final sheet = find.byType(ComboSheet);
    if (sheet.evaluate().isEmpty) return _fail('the combo sheet did not open');
    _primary('Add combo', find.byKey(const ValueKey('combo-save')));
    _page(sheet);
    await _check();
    await _close(ComboSheet);
  }

  Future<void> _fullCart() async {
    bridge
      ..carts[null] = bridge.fullCart
      ..totals = _SizeBridge.fullTotals;
    await container.read(cartProvider(null).notifier).load();
    await _settle(tester);
    if (!panel) {
      // A phone: the cart is a sheet behind the bar.
      final opened = await _tap(
        "the bar's cart",
        _in(find.byType(SellBar), find.byType(Nudge)).last,
      );
      if (!opened || _cart.evaluate().isEmpty) {
        return _fail('the cart sheet did not open');
      }
    }
    final line = find.byKey(const ValueKey('line-tap-k-flat'));
    if (!await _tap('the Flat white line', line)) return;
    final card = find.byKey(const ValueKey('round-k-flat'));
    final stepper = _in(card, find.byType(MadarStepper));
    if (stepper.evaluate().isEmpty) {
      _fail('the selected line shows no stepper');
    } else {
      final inside = tester.getRect(line).inflate(0.5);
      for (final key in const ['edit-k-flat', 'remove-k-flat']) {
        final f = find.byKey(ValueKey(key));
        if (f.evaluate().isEmpty) {
          _fail('the selected line has no $key');
        } else if (!_contains(inside, tester.getRect(f))) {
          _fail('$key (${tester.getRect(f)}) is outside its card ($inside)');
        }
      }
    }
    if (panel) _cartCharge();
    if (fast) {
      // Fast mode: the tapped line opens to edit, beside the cart.
      final sheet = find.byType(ItemDetailSheet);
      if (sheet.evaluate().isEmpty) {
        _fail('the tapped line did not open to edit');
      } else {
        _page(sheet);
        _primary(
          'Update item',
          _in(find.byType(ItemSheetFooter), find.byType(MadarButton)),
          label: w('order.update_item'),
        );
      }
    }
    await _check();
    if (fast) await _close(ItemDetailSheet);
    if (!panel) {
      MadarSheet.close<void>(tester.element(_cart.first));
      await _settle(tester);
      await tester.pump(const Duration(milliseconds: 600));
    }
  }

  /// The parked orders (chips, or the folded list on a narrow column), the
  /// live order's name sheet and the table picker opened from it, then a
  /// parked order's rename sheet.
  Future<void> _parkedAndRename() async {
    if (!panel) return;
    final fold = find.byKey(const ValueKey('cart-parked-fold'));
    final folded = fold.evaluate().isNotEmpty;
    measured['parkedFolded'] = folded;
    Future<bool> openRename(String chip) async {
      if (folded) {
        if (!await _tap('the parked button', fold)) return false;
        final row = find.byKey(ValueKey('parked-row-$chip'));
        if (row.evaluate().isEmpty) {
          _fail('no parked row for $chip');
          return false;
        }
        if (chip == '__current__') {
          _shown('the parked list', row);
          _backBar();
          await _check();
        }
        return await _tap(
          'the pencil of $chip',
          _in(
            row,
            find.byWidgetPredicate(
              (x) => x is MadarGlyphTile && x.glyph == MadarGlyph.edit,
            ),
          ),
        );
      }
      final strip = find.byType(HeldOrdersStrip);
      if (strip.evaluate().isEmpty) {
        _fail('no parked strip');
        return false;
      }
      if (chip == '__current__') {
        // A short cart scrolls as one (kCartScrollsBelow), so an earlier
        // step can leave the strip scrolled above the lines; the pencil is
        // tapped on the chip, so bring it into view as a person would, and
        // hold it to being SHOWN (inside the cart's scroll, not only the
        // window: behind the old search band it was clipped and passed).
        await tester.ensureVisible(strip);
        await _settle(tester);
        _shown('the parked strip', strip, within: _cart);
        await _check();
      }
      // Invoked: the strip draws the pencil on the chip in hand only.
      tester
          .widget<HeldOrdersStrip>(strip)
          .tabs
          .firstWhere((t) => t.key == chip)
          .onRename!();
      await _settle(tester);
      return true;
    }

    _step = 'name';
    if (await openRename('__current__')) {
      final done = _button(w('common.done'));
      if (done.evaluate().isEmpty) {
        _fail('the name sheet did not open');
      } else {
        _primary('Done', done);
        _backBar();
        await _check();
        _step = 'tables';
        if (await _tap('Assign table', _button(w('tables.assign')))) {
          final title = find.text(w('tables.pick'));
          if (title.evaluate().isEmpty) {
            _fail('the table picker did not open');
          } else {
            _shown('the table picker title', title.first);
            final free = find.text('T6');
            if (free.evaluate().isEmpty) {
              _fail('no free table to pick');
            } else {
              // The room scrolls inside the picker.
              await tester.ensureVisible(free.last);
              await _settle(tester);
              _shown('a free table', free.last);
            }
            _backBar();
            await _check();
            // Back from the picker lands on the name sheet, not the menu.
            await _tap('"Back to menu"', _back);
            if (_button(w('common.done')).evaluate().isEmpty) {
              _fail('back from the table picker did not return to the name');
            }
          }
        }
      }
    }
    await _home();

    _step = 'rename';
    if (await openRename('d1')) {
      final save = _button(w('common.save'));
      if (save.evaluate().isEmpty) {
        _fail('the rename sheet did not open');
      } else {
        _primary('Save', save);
        _backBar();
        await _check();
      }
    }
  }

  Future<void> _note() async {
    if (!panel) return;
    final tile = find.byKey(const ValueKey('cart-order-note'));
    if (!await _tap('the note tile', tile)) return;
    final save = _button(w('common.save'));
    if (save.evaluate().isEmpty) return _fail('the note sheet did not open');
    _primary('Save', save);
    _backBar();
    await _check();
  }

  Future<void> _chit() async {
    if (!panel) return;
    final print = find.byKey(const ValueKey('print-cart-kitchen'));
    if (!await _tap('Send to kitchen', print, long: true)) return;
    final sheet = find.byType(CartKitchenChitSheet);
    if (sheet.evaluate().isEmpty) return _fail('the chit preview did not open');
    _primary(
      'Print',
      _in(sheet, _button(w('printing.cart_chit'))),
      // "Send whole cart to kitchen" at text ×1.6 is wider than a portrait
      // iPad mini's whole panel, even a size down and without its glyph: it
      // is cut there, and a long press reads it out. Known, and reported.
      mayTruncate: c.scale > 1.3,
    );
    _backBar();
    await _check();
  }

  Future<void> _chargeAndDone() async {
    final opened = panel
        ? await _tap(
            'Charge in the cart',
            find.byKey(const ValueKey('cart-charge')),
          )
        : await _tap(
            "the bar's Charge",
            _in(find.byType(SellBar), find.byType(MadarButton)),
          );
    if (!opened) return;
    final sheet = find.byType(ChargeSheet);
    if (sheet.evaluate().isEmpty) return _fail('Charge did not open');
    final bar = _in(sheet, find.byType(MadarMoneyBar));
    _page(sheet);
    measured['chargeColumns'] =
        _in(sheet, find.byType(VerticalDivider)).evaluate().isEmpty ? 1 : 2;
    measured['chargeWidth'] = tester.getSize(sheet).width;
    // Nothing is preselected (owner, 2026-10-11): the teller says how they
    // are paying. Until then the bar says so.
    _primary('Charge, before a method', bar, enabled: false, mayTruncate: true);
    await _check();

    _step = 'charge-cash';
    final cash = find.text(bridge._t('Cash', 'نقدي'));
    await _tap(
      'the Cash method',
      find.ancestor(of: _in(sheet, cash), matching: find.byType(TactileScale)),
    );
    final exact = _in(sheet, find.text(w('order.exact')));
    if (exact.evaluate().isEmpty) {
      _fail('no Exact');
    } else {
      await tester.ensureVisible(exact.first);
      await _settle(tester);
      _shown('Exact', exact.first);
    }
    // The amount field, focused, with a figure typed: the bar is the action.
    final amount = _in(sheet, find.byType(MadarAmountField));
    if (amount.evaluate().isEmpty) {
      _fail('no amount field');
    } else {
      measured['amountFieldWidth'] = tester.getSize(amount.first).width;
      if (await _tap('the amount field', amount.first)) {
        await tester.enterText(
          _in(amount.first, find.byType(EditableText)),
          '2000',
        );
        await _settle(tester);
        _shown('the amount field', amount.first);
      }
    }
    _primary('Charge', bar, label: w('charge.title'));
    if (panel && find.byKey(const ValueKey('cart-locked')).evaluate().isEmpty) {
      _fail('the cart is not locked while Charge is up');
    }
    await _check();

    _step = 'done';
    FocusManager.instance.primaryFocus?.unfocus();
    await _settle(tester);
    if (!await _tap('Charge', bar)) return;
    await tester.pump(const Duration(milliseconds: 600));
    if (bridge.checkedOut == null) return _fail('Charge took no money');
    if (panel) {
      final page = find.byKey(const ValueKey('done-page'));
      if (page.evaluate().isEmpty) return _fail('no Done page');
      _page(page);
      final next = find.byKey(const ValueKey('done-new-sale'));
      _primary('New sale', next, label: w('charge.new_sale'));
      await _check();
      await _tap('New sale', next);
      if (_menu.evaluate().isEmpty) {
        _fail('New sale did not give the menu back');
      }
    } else {
      final card = find.byType(DoneCard);
      if (card.evaluate().isEmpty) return _fail('no Done card');
      _whole('the Done card', card);
      await _check();
    }
  }

  // ── checks ────────────────────────────────────────────────────────────────

  /// The window, less a keyboard.
  Rect get _usable => Rect.fromLTRB(
    0,
    0,
    window.width,
    window.height - tester.view.viewInsets.bottom,
  );

  static bool _contains(Rect outer, Rect inner) =>
      inner.left >= outer.left - 0.5 &&
      inner.top >= outer.top - 0.5 &&
      inner.right <= outer.right + 0.5 &&
      inner.bottom <= outer.bottom + 0.5;

  /// How many of [items] sit on the first row.
  int _firstRow(Finder items) {
    final all = items.evaluate().toList();
    if (all.isEmpty) return 0;
    final top = tester.getTopLeft(find.byWidget(all.first.widget)).dy;
    return all
        .where(
          (e) =>
              (tester.getTopLeft(find.byWidget(e.widget)).dy - top).abs() < 0.5,
        )
        .length;
  }

  Future<bool> _tapIn(String what, Finder sheet, Finder target) =>
      _tap(what, _in(sheet, target));

  /// Tap [f] as a finger would: scrolled into view, and only if the tap
  /// would land on it. A control that cannot be tapped is a finding.
  Future<bool> _tap(String what, Finder f, {bool long = false}) async {
    if (f.evaluate().isEmpty) {
      _fail('$what: not there to tap');
      return false;
    }
    final target = f.first;
    try {
      await tester.ensureVisible(target);
    } on Object {
      // Not in a scrollable: where it is, is where it is.
    }
    await tester.pump();
    final box = tester.renderObject<RenderBox>(target);
    final at = box.localToGlobal(box.size.center(Offset.zero));
    if (!_hits(box, at)) {
      _fail(
        '$what: a tap at its centre ($at) does not reach it '
        '(it is ${box.size.width.toStringAsFixed(1)} × '
        '${box.size.height.toStringAsFixed(1)})',
      );
      return false;
    }
    if (long) {
      await tester.longPressAt(at);
    } else {
      await tester.tapAt(at);
    }
    await _settle(tester);
    return true;
  }

  /// Whether a pointer at [at] lands on [box] or something inside it.
  bool _hits(RenderBox box, Offset at) {
    if (!(Offset.zero & window).contains(at)) return false;
    final result = HitTestResult();
    tester.binding.hitTestInView(result, at, tester.view.viewId);
    return result.path.any((entry) {
      final target = entry.target;
      if (target is! RenderObject) return false;
      for (RenderObject? o = target; o != null; o = o.parent) {
        if (o == box) return true;
      }
      return false;
    });
  }

  /// [f] is wholly inside the window (above any keyboard).
  void _whole(String what, Finder f) {
    if (f.evaluate().isEmpty) return _fail('$what: not there');
    final rect = tester.getRect(f.first);
    if (!_contains(_usable, rect)) {
      _fail('$what ($rect) is not wholly inside the window ($_usable)');
    }
  }

  /// [f] is in view and takes a tap: wholly inside the window and, where it
  /// sits in something that scrolls, inside that too.
  void _shown(String what, Finder f, {Finder? within}) {
    if (f.evaluate().isEmpty) return _fail('$what: not there');
    _whole(what, f);
    if (within != null && within.evaluate().isNotEmpty) {
      final frame = tester.getRect(within.first);
      final rect = tester.getRect(f.first);
      if (!_contains(frame, rect)) {
        _fail(
          '$what ($rect) does not fit in what scrolls it ($frame): it can '
          'never be seen whole',
        );
        return;
      }
    }
    _reaches(what, f);
  }

  /// A tap anywhere on [f] lands on it: its centre and just inside each
  /// corner.
  void _reaches(String what, Finder f) {
    if (f.evaluate().isEmpty) return;
    final box = tester.renderObject<RenderBox>(f.first);
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final inset = rect.deflate(math.min(8, rect.shortestSide / 4));
    for (final (where, at) in [
      ('centre', rect.center),
      ('top start', inset.topLeft),
      ('top end', inset.topRight),
      ('bottom start', inset.bottomLeft),
      ('bottom end', inset.bottomRight),
    ]) {
      final hit = _hits(box, at);
      if (!hit) {
        _fail('$what: a tap at its $where ($at) does not reach it');
        return;
      }
    }
  }

  /// A page's one action: whole, [minHeight] tall, takes a tap, its words
  /// uncut.
  void _primary(
    String what,
    Finder f, {
    String? label,
    double minHeight = _minTarget,
    bool enabled = true,
    bool mayTruncate = false,
  }) {
    if (f.evaluate().isEmpty) return _fail('$what: not there');
    final rect = tester.getRect(f.first);
    _whole(what, f);
    if (rect.height < minHeight - 0.5) {
      _fail('$what is ${rect.height.toStringAsFixed(1)} tall');
    }
    if (rect.width < _minTarget - 0.5) {
      _fail('$what is ${rect.width.toStringAsFixed(1)} wide');
    }
    _reaches(what, f);
    final widget = f.evaluate().first.widget;
    if (widget is MadarButton) {
      if (enabled && !widget.enabled) _fail('$what is disabled');
      if (label != null && widget.label != label) {
        _fail('$what reads "${widget.label}", not "$label"');
      }
    }
    if (mayTruncate) return;
    for (final e in _in(f.first, find.byType(RichText)).evaluate()) {
      final p = e.renderObject;
      if (p is RenderParagraph && p.didExceedMaxLines) {
        _fail('$what: "${p.text.toPlainText()}" is cut short');
      }
    }
  }

  /// A page in the panel fills it beside the cart, with its way back; a
  /// sheet on a phone stays inside the window.
  void _page(Finder sheet) {
    _whole('${sheet.evaluate().first.widget.runtimeType}', sheet);
    if (!panel) return;
    final rect = tester.getRect(sheet.first);
    final cart = tester.getRect(_cart);
    if (rect.overlaps(cart.deflate(0.5))) {
      _fail('the page ($rect) is over the cart ($cart)');
    }
    _backBar();
  }

  void _backBar() {
    if (!panel) return;
    if (_back.evaluate().isEmpty) return _fail('no "Back to menu" bar');
    _primary('"Back to menu"', _back, mayTruncate: true);
    final label = _in(_back, find.text(w('sell.back_to_menu')));
    if (label.evaluate().isEmpty) {
      _fail('"Back to menu" has no words');
    } else {
      final p = tester.renderObject<RenderParagraph>(
        _in(label.first, find.byType(RichText)).first,
      );
      if (p.didExceedMaxLines) _fail('"Back to menu" is cut short');
      // On the start edge of the panel: the left in English, the right in
      // Arabic.
      final bar = tester.getRect(_back.first);
      final text = tester.getRect(label.first);
      final atStart = ar
          ? text.center.dx > bar.center.dx
          : text.center.dx < bar.center.dx;
      if (!atStart) _fail('"Back to menu" is not on the start edge');
    }
  }

  /// After a step: the layout errors it raised, what it painted outside the
  /// window, any text squeezed to nothing — and its picture.
  Future<void> _check({bool picture = true}) async {
    final thrown = tester.takeException();
    if (thrown != null) _fail('threw: ${'$thrown'.split('\n').first}');
    // Once each: an overflow is reported again on every frame it survives.
    final said = <String>{};
    for (final e in _errors) {
      final text = e.toString();
      if (const bool.fromEnvironment('MADAR_SIZE_DEBUG')) {
        debugPrint('SIZEDEBUG $_step\n$text\n${e.stack}');
      }
      // "Row\n  Row:file:///…/item_detail_sheet.dart:2949:16"
      final where = RegExp(
        r'The relevant error-causing widget was:\s+(\S+)\s+\S*?'
        r'([a-z_]+\.dart:\d+)',
      ).firstMatch(text);
      final line =
          'layout: ${e.exceptionAsString().split('\n').first}'
          '${where == null ? '' : ' [${where[1]} ${where[2]}]'}';
      if (said.add(line)) _fail(line);
    }
    _errors.clear();
    if (!picture) return;
    _sweep();
    if (_render) {
      await _writeFrame(
        tester,
        '${c.name}-$_step',
        pixelRatio: 1,
        dir: 'build/render/sizes',
      );
    }
  }

  /// A table's label on the floor plan. The plan is drawn to scale: a label
  /// is sized from its table's geometry and clips at its edge on purpose
  /// (table_glyph.dart), so at text ×1.6 "T4" on a two-seat table in a narrow
  /// picker is cut. The floor canvas is not this matrix's to judge.
  static bool _onTheFloor(RenderObject o) {
    final creator = o.debugCreator;
    return creator is DebugCreator &&
        creator.element.findAncestorWidgetOfExactType<FloorCanvas>() != null;
  }

  /// Every piece of text on screen: none painted past the window's edge, none
  /// squeezed to a sliver.
  void _sweep() {
    final edge = Offset.zero & window;
    final seen = <String>{};
    void visit(RenderObject o, Rect clip) {
      if (o is RenderOffstage && o.offstage) return;
      if (o is RenderOpacity && o.opacity == 0) return;
      if (o is RenderAnimatedOpacity && o.opacity.value == 0) return;
      if (o is RenderParagraph && o.hasSize) {
        final text = o.text.toPlainText().trim();
        if (text.isNotEmpty && text != '￼') {
          final rect = MatrixUtils.transformRect(
            o.getTransformTo(null),
            Offset.zero & o.size,
          );
          // A box with no width still has a place: is that place in view?
          final probe = rect.width < 1
              ? Rect.fromLTWH(rect.left - 0.5, rect.top, 1, rect.height)
              : rect;
          final shown = probe.intersect(clip);
          if (shown.width > 0.4 && shown.height > 0.5) {
            if (!_contains(edge, shown) && seen.add('out:$text')) {
              _fail('"$text" is painted outside the window ($shown)');
            }
            // Squeezed to nothing: given less than its words need, and less
            // than a letter or two of it can show.
            final size = (o.text.style?.fontSize ?? 14) * c.scale;
            if (rect.width < size * 1.2 &&
                !_onTheFloor(o) &&
                seen.add('thin:$text')) {
              var need = double.infinity;
              try {
                need = o.getMaxIntrinsicWidth(double.infinity);
              } on Object {
                // A span the painter cannot measure alone: judged by size.
              }
              if (rect.width + 0.5 < need) {
                _fail(
                  '"$text" is squeezed to '
                  '${rect.width.toStringAsFixed(1)} wide',
                );
              }
            }
          }
        }
      }
      void child(RenderObject child) {
        var inner = clip;
        final own = o.describeApproximatePaintClip(child);
        if (own != null && o is RenderBox && o.hasSize) {
          inner = clip.intersect(
            MatrixUtils.transformRect(o.getTransformTo(null), own),
          );
        }
        visit(child, inner);
      }

      // What is painted, not what is merely kept: a page under the one in
      // front, a hidden tab, a sliver out of view.
      if (o is RenderIndexedStack ||
          o is RenderViewportBase ||
          o.runtimeType.toString() == '_RenderTheater') {
        o.visitChildrenForSemantics(child);
      } else {
        o.visitChildren(child);
      }
    }

    visit(tester.binding.rootElement!.renderObject!, Rect.largest);
  }
}
