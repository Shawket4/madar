part of 'shell_render_test.dart';

// ── Parked orders over the real shell ────────────────────────────────────────
//
// The counter's parked orders as the core would answer them: an order in
// hand, three waiting on the strip (one for a customer, one on a table, one
// another teller started). Always run: resuming one parks the order in hand
// on the way, says what moved on the menu since it was parked, and the
// order in hand becomes the resumed one — at the iPad and the Windows till
// sizes, in English and Arabic.
//
// `--dart-define=MADAR_SHOTS=<dir>` also writes the screenshot set (the
// strip, the parked list, a resume that re-priced a line, the discard
// confirm) into <dir>.

/// One parked order of the fixture: its strip view and its lines.
class _Parked {
  _Parked(this.view, this.lines);

  final DraftView view;
  final List<CartLineView> lines;
}

int _sum(List<CartLineView> lines) =>
    lines.fold(0, (s, l) => s + l.lineTotalMinor);

int _count(List<CartLineView> lines) => lines.fold(0, (s, l) => s + l.qty);

class _ParkedShellBridge extends _FakeBridge {
  _ParkedShellBridge({super.rtl}) {
    _park('p-window', 'Window', '2026-12-13T09:05:00Z', [
      _cartLine('latte', 'Latte', 5000, 2),
      _cartLine('croissant', 'Croissant', 3500, 1),
    ]);
    _park('p-mona', rtl ? 'منى عادل' : 'Mona Adel', '2026-12-13T09:12:00Z', [
      _cartLine('mocha', 'Mocha', 5500, 1),
    ]);
    _park(
      'p-t4',
      '',
      '2026-12-13T09:20:00Z',
      [
        _cartLine('soup', 'Lentil soup', 4000, 2),
        _cartLine('bread', 'Bread', 1000, 1),
      ],
      tableId: 't4',
      tableLabel: 'T4',
      by: rtl ? 'بدر' : 'Badr',
    );
    metas[null] = const CartMeta(
      name: 'Omar',
      startedAt: '2026-12-13T09:30:00Z',
    );
  }

  final List<_Parked> parked = [];

  /// The counter's cart in hand.
  List<CartLineView> counter = List.of(_cart);

  /// What the core says about a resumed order (what moved on the menu).
  List<String> notices = [];

  final List<String> discarded = [];

  void _park(
    String id,
    String name,
    String at,
    List<CartLineView> lines, {
    String? tableId,
    String? tableLabel,
    String? by,
  }) => parked.add(
    _Parked(
      DraftView(
        id: id,
        name: name,
        itemCount: _count(lines),
        totalMinor: _sum(lines),
        createdAt: at,
        tableId: tableId,
        tableLabel: tableLabel,
        lockedByOther: false,
        byOther: by != null,
        createdByName: by,
      ),
      lines,
    ),
  );

  CartTotals _totalsOf(List<CartLineView> lines) {
    final sub = _sum(lines);
    final tax = (sub * 14) ~/ 100;
    return CartTotals(
      itemCount: _count(lines),
      subtotalMinor: sub,
      discountMinor: 0,
      taxMinor: tax,
      serviceChargeMinor: 0,
      totalMinor: sub + tax,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName;
    final a = invocation.namedArguments;
    final table = a[#tableId] as String?;
    if (name == #listDrafts) {
      return Future<List<DraftView>>.value([for (final p in parked) p.view]);
    }
    if (name == #cartLines && table == null) {
      return Future<List<CartLineView>>.value(List.of(counter));
    }
    if (name == #cartTotals && table == null) {
      return Future<CartTotals>.value(_totalsOf(counter));
    }
    if (name == #decideDraftAct) {
      return const ActDecisionView(outcome: 'allow', reason: '');
    }
    if (name == #discardDraft) {
      final id = a[#id] as String;
      discarded.add(id);
      parked.removeWhere((p) => p.view.id == id);
      return Future<void>.value();
    }
    if (name == #switchToDraft) {
      final id = a[#id] as String;
      final p = parked.firstWhere((p) => p.view.id == id);
      parked.remove(p);
      final inHand = a[#parkInHand] as HeldParkInput?;
      if (inHand != null && counter.isNotEmpty && p.view.tableId == null) {
        _park('p-omar', inHand.name, '2026-12-13T09:30:00Z', counter);
      }
      if (p.view.tableId == null) {
        counter = p.lines;
        metas[null] = CartMeta(
          name: p.view.name,
          draftId: id,
          startedAt: p.view.createdAt,
        );
      } else {
        tableCarts[p.view.tableId!] = p.lines;
      }
      return Future<DraftSwitchView>.value(
        DraftSwitchView(
          lines: p.lines,
          tableId: p.view.tableId,
          tableLabel: p.view.tableLabel,
          name: p.view.name,
          createdAt: p.view.createdAt,
          tableTaken: false,
          notices: notices,
        ),
      );
    }
    return super.noSuchMethod(invocation);
  }
}

/// Writes the frame into the screenshot set when one is asked for (and
/// insists, like every shot, that it laid out cleanly).
Future<void> _parkedShot(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull, reason: '$name laid out cleanly');
  _expectNoRawKeys(tester, name);
  if (_shotsDir.isEmpty) return;
  final boundary =
      tester.renderObject(find.byKey(const ValueKey('shot')))
          as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_shotsDir/$name.png')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// The parked chip (or the folded list's row) of order [id].
Finder _parkedChip(String id) => find.byKey(ValueKey(id));

/// Opens parked order [id] the way a teller would: from the parked list
/// where the cart folds it, else its chip on the strip.
Future<void> _openParked(WidgetTester tester, String id, {String? shot}) async {
  final fold = find.byKey(const ValueKey('cart-parked-fold'));
  if (fold.evaluate().isNotEmpty) {
    await tester.tap(fold);
    await _settle(tester);
    if (shot != null) await _parkedShot(tester, shot);
    final row = find.byKey(ValueKey('parked-row-$id'));
    await tester.tap(
      find.descendant(of: row, matching: find.byType(TactileScale)).first,
    );
  } else {
    await tester.tap(
      find
          .descendant(
            of: _parkedChip(id),
            matching: find.byType(MadarClippedText),
          )
          .first,
    );
  }
  await _settle(tester);
}

/// The discard ✕ of parked order [id], on its chip or its list row.
Future<void> _discardParked(WidgetTester tester, String id) async {
  final fold = find.byKey(const ValueKey('cart-parked-fold'));
  if (fold.evaluate().isNotEmpty) {
    await tester.tap(fold);
    await _settle(tester);
    final close = find.descendant(
      of: find.byKey(ValueKey('parked-row-$id')),
      matching: find.byWidgetPredicate(
        (w) => w is MadarGlyphTile && w.glyph == MadarGlyph.close,
      ),
    );
    await tester.tap(close.first);
  } else {
    await tester.tap(find.byKey(ValueKey('held-close-$id')).first);
  }
  await _settle(tester);
}

Future<void> _parkedSet(
  WidgetTester tester, {
  required Size size,
  required String device,
  required bool ar,
}) async {
  final lang = ar ? 'ar' : 'en';
  String n(String scene) => '$device-$lang-$scene';
  if (device == 'win') {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  }
  try {
    // 1. Sell: the order in hand, three parked beside it.
    var bridge = _ParkedShellBridge(rtl: ar)
      ..notices = [
        coreWord('drafts.reprice_moved', arabic: ar).replaceAll(
          '{list}',
          ar ? 'Latte ‏50٫00 ج.م ← 55٫00 ج.م' : 'Latte EGP 50.00 → EGP 55.00',
        ),
      ];
    await _mount(tester, bridge: bridge, size: size);
    await _parkedShot(tester, n('01-sell-parked-strip'));

    // 2. The parked list (the folded button, where the column folds it;
    // else the strip's own chips are the list), and Window resumed from it.
    await _openParked(tester, 'p-window', shot: n('02-parked-list'));

    // 3. Resumed: the order in hand parked on the way, Window in the cart,
    // and the menu change said out loud.
    expect(bridge.counter.first.name, 'Latte');
    expect(
      bridge.parked.map((p) => p.view.id),
      contains('p-omar'),
      reason: 'the order in hand waited on the strip, it was not overwritten',
    );
    await _parkedShot(tester, n('03-resumed-prices-moved'));

    // 4. Discarding a parked order asks first, naming it.
    bridge = _ParkedShellBridge(rtl: ar);
    await tester.pumpWidget(const SizedBox.shrink());
    await _mount(tester, bridge: bridge, size: size);
    await _discardParked(tester, 'p-mona');
    expect(find.byType(MadarModalBody), findsOneWidget);
    await _parkedShot(tester, n('04-discard-confirm'));
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
}

void parkedMain() {
  for (final ar in [false, true]) {
    final lang = ar ? 'Arabic' : 'English';
    testWidgets('parked orders: the strip, a resume that parks the order in '
        'hand and says what moved, in $lang', (tester) async {
      final bridge = _ParkedShellBridge(rtl: ar)
        ..notices = [coreWord('drafts.reprice_moved', arabic: ar)];
      await _mount(tester, bridge: bridge, size: _ipad);
      await _openParked(tester, 'p-window');
      expect(bridge.counter.first.name, 'Latte', reason: 'resumed');
      expect(bridge.parked.map((p) => p.view.id), contains('p-omar'));
      final said = coreWord('drafts.reprice_moved', arabic: ar).split('{')[0];
      expect(
        find.textContaining(said.trim()),
        findsOneWidget,
        reason: 'the teller is told what moved on the menu',
      );
      await _parkedShot(tester, 'parked-smoke-${ar ? 'ar' : 'en'}');
    });
  }

  if (_shotsDir.isEmpty) return;
  for (final (device, size) in [('win', _winTill), ('ipad', _ipad)]) {
    for (final ar in [false, true]) {
      testWidgets('parked screenshots: $device ${ar ? 'ar' : 'en'}', (
        tester,
      ) async {
        await _parkedSet(tester, size: size, device: device, ar: ar);
      });
    }
  }
}
