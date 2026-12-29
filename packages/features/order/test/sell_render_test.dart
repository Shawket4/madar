// The Sell redesign matrix: every Sell state at iPad landscape and portrait,
// desktop and phone, in English and Arabic, light and dark — so the screen can
// be LOOKED at beside the spec renders.
//
// `MADAR_RENDER=true` writes `build/render/sell-<scene>-<device>-<lang>-<theme>.png`.
// Without it every frame still lays out and fails on any exception.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart'
    show
        CartKitchenChitSheet,
        ChargeOutcome,
        ChargeSheet,
        DoneCard,
        KitchenChitSheet;
import 'package:feature_order/feature_order.dart';
import 'package:feature_order/src/combo_sheet.dart';
import 'package:feature_order/src/held_orders_strip.dart';
import 'package:feature_order/src/item_detail_sheet.dart';
import 'package:feature_order/src/menu_sections.dart';
import 'package:feature_order/src/phone_order.dart' show phoneDraftProvider;
import 'package:feature_order/src/sell_cart.dart';
import 'package:feature_order/src/sell_screen.dart';
import 'package:feature_order/src/tables_screen.dart' show FloorCanvas;
import 'package:feature_order/src/teller_held_strip.dart' show ParkedFoldButton;
import 'package:feature_order/src/widgets.dart' show monogram;
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader, LogicalKeyboardKey;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

part 'hold_hint_scenes.dart';
part 'menu_heading_scenes.dart';
part 'cart_layout_scenes.dart';
part 'category_picture_scenes.dart';
part 'combined_category_scenes.dart';
part 'phone_order_scenes.dart';
part 'sell_harness.dart';
part 'sell_keys_scenes.dart';
part 'sell_size_matrix.dart';

const Size _ipadPortrait = Size(834, 1194);
const Size _desktop = Size(1280, 800);

/// The iPad 9th generation (10.2", 4:3): the smallest iPad the till ships on.
const Size _ipad9 = Size(1080, 810);
const Size _ipad9Portrait = Size(810, 1080);

/// An 8" Android tablet, portrait.
const Size _tab8 = Size(800, 1280);

/// A Lenovo Tab (M8 rotated, M10/M11 natural) in landscape.
const Size _lenovo = Size(1280, 800);

const _devices = <(String, Size)>[
  ('ipad', _ipad),
  ('ipadp', _ipadPortrait),
  ('ipad9', _ipad9),
  ('ipad9p', _ipad9Portrait),
  ('tab8', _tab8),
  ('lenovo', _lenovo),
  ('desktop', _desktop),
  ('phone', _phone),
];

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

void main() {
  setUpAll(_loadFonts);
  group('Fast mode category pictures', _categoryPicturesMain);
  group('the menu under category headings', _menuHeadingsMain);
  group('a hardware keyboard', _sellKeysMain);
  group('Combined categories', _combinedCategoriesMain);
  group('a tap after Clear', _clearThenTapMain);
  group('one tap on a combo with nothing to choose', _oneTapComboMain);
  group('a tap is never answered with nothing', _neverNothingMain);
  group('the keyboard up on an iPad in landscape', _keyboardMain);
  group('Done after Charge, and the service mode it charges', _doneMain);
  group('a selected cart line', _selectedLineMain);
  group("a selected line's buttons: one row, or two on purpose", _lineRowsMain);
  group('hold hints', _holdHintsMain);
  group('the cart column layout', _cartLayoutMain);
  group('an item in several sizes', _sizesMain);
  group('the cart beside the menu needs room for both', _splitRuleMain);
  group('the item sheet in the room it is given', _itemSheetRoomMain);
  group('larger text', _largerTextMain);
  group('the keyboard up', _keyboardRoomMain);
  group('a sheet owns its text controller', _ownedControllersMain);

  group('assigning a held order to a table', () {
    Future<void> assignVia(WidgetTester tester, String chip) async {
      // Invoked: the strip draws the pencil on the chip in hand only.
      final tab = _parkedTabs(tester).firstWhere((t) => t.key == chip);
      tab.onRename!();
      await _settle(tester);
      await tester.tap(find.text(coreWord('tables.assign')).last);
      await _settle(tester);
      await tester.tap(find.text('T6').last);
      await _settle(tester);
    }

    testWidgets('the order in hand parks ON the table, and says so', (
      tester,
    ) async {
      final bridge = _FakeBridge();
      final c = await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
      );
      final lines = c.read(orderProvider).drafts.length;
      expect(lines, 1);
      await assignVia(tester, '__current__');
      expect(bridge.parked, ['t6'], reason: 'the lines go to the table');
      expect(
        bridge.carts['t6'] ?? const [],
        isEmpty,
        reason: 'the Sell tab never becomes the table',
      );
      expect(bridge.carts[null], isEmpty, reason: 'the lines left takeaway');
      expect(c.read(appToastProvider)?.text, 'Parked on T6');
    });

    testWidgets('a parked order moves to the table, and says so', (
      tester,
    ) async {
      final bridge = _FakeBridge();
      final c = await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
      );
      await assignVia(tester, 'd1');
      expect(bridge.assigned, ['t6']);
      expect(c.read(appToastProvider)?.text, 'Parked on T6');
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('a cart line says its own dine in or pickup', () {
    const chip = ValueKey('mode-k-espresso');
    const pickup = ValueKey('mode-k-espresso-pickup');
    const dineIn = ValueKey('mode-k-espresso-dine-in');
    const mark = ValueKey('line-mode-k-espresso');
    bool shownDineIn(WidgetTester t) =>
        t.widget<MadarSegmented<bool>>(find.byKey(chip)).value;

    testWidgets('the open line has "This item: Pickup | Dine in" on what it '
        'is now; choosing the cart\u2019s way lets it follow the cart; closed, '
        'only its own way shows; the cart switch clears every line', (
      tester,
    ) async {
      final bridge = _FakeBridge();
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
      );
      expect(find.byKey(chip), findsNothing, reason: 'no line is open');
      await _selectLine(tester, 'k-espresso');
      expect(find.text(coreWord('sell.line_mode')), findsOneWidget);
      expect(
        shownDineIn(tester),
        isFalse,
        reason: 'it follows the pickup cart',
      );
      await tester.tap(find.byKey(dineIn));
      await _settle(tester);
      expect(bridge.carts[null]!.map((l) => l.dineIn), [true, null]);
      expect(shownDineIn(tester), isTrue);
      await _capture(tester, 'line-mode-own-way-ipad-en');
      // The cart's way again: it follows the cart, not a fixed pickup.
      await tester.tap(find.byKey(pickup));
      await _settle(tester);
      expect(bridge.carts[null]!.map((l) => l.dineIn), [null, null]);
      expect(shownDineIn(tester), isFalse);

      // Its own way again; closed, the line still says so.
      await tester.tap(find.byKey(dineIn));
      await _settle(tester);
      await _selectLine(tester, 'k-espresso');
      expect(find.byKey(chip), findsNothing);
      expect(
        tester.widget<MadarClippedText>(find.byKey(mark)).data,
        coreWord('charge.dine_in'),
      );
      // The whole cart goes dine in: nothing is its own way any more.
      await tester.tap(find.byKey(const ValueKey('cart-mode-dine-in')));
      await _settle(tester);
      expect(bridge.carts[null]!.map((l) => l.dineIn), [null, null]);
      expect(find.byKey(mark), findsNothing);
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('a cart line prints its own kitchen chit', () {
    const tile = ValueKey('kitchen-k-espresso');

    testWidgets('a tap prints at once, with no sheet', (tester) async {
      final bridge = _FakeBridge();
      final c = await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
      );
      await _selectLine(tester, 'k-espresso');
      expect(
        find.bySemanticsLabel(coreWord('sell.kitchen_row_hint')),
        findsWidgets,
        reason:
            'the button says what it does, distinct from the cart-level one',
      );
      await tester.tap(find.byKey(tile));
      await _settle(tester);
      expect(bridge.chitsBuilt, ['k-espresso'], reason: 'just that line');
      expect(bridge.chitsSent.map((s) => s.$1), ['10.0.0.5']);
      expect(find.byType(KitchenChitSheet), findsNothing);
      expect(c.read(appToastProvider)?.text, coreWord('printing.chit_sent'));
      expect(bridge.carts[null]!.map((l) => l.key), [
        'k-espresso',
        'k-flat',
      ], reason: 'printing a chit changes nothing in the cart');
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a second press while it prints is not a second paper, and '
        'one after it is', (tester) async {
      final bridge = _FakeBridge()..printing = Completer<void>();
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
      );
      await _selectLine(tester, 'k-espresso');
      await tester.tap(find.byKey(tile));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byKey(tile), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 500));
      expect(bridge.chitsSent, hasLength(1));
      expect(find.byKey(tile), findsOneWidget, reason: 'the line stays open');

      bridge.printing!.complete();
      await _settle(tester);
      await tester.tap(find.byKey(tile));
      await _settle(tester);
      expect(bridge.chitsSent, hasLength(2), reason: 'printed on purpose');
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets(
      'a long press opens the row sheet, titled with the item, with its own note/preview/print',
      (tester) async {
        final bridge = _FakeBridge();
        await _mount(
          tester,
          screen: const TakeawaySellScreen(),
          size: _ipad,
          bridge: bridge,
        );
        await _selectLine(tester, 'k-espresso');
        await tester.longPress(find.byKey(tile));
        await _settle(tester);
        expect(
          find.text('Espresso'),
          findsWidgets,
          reason: 'titled with the item',
        );
        expect(
          find.text(coreWord('sell.kitchen_row_sheet_preview')),
          findsOneWidget,
        );
        expect(
          find.text(coreWord('sell.kitchen_row_sheet_print')),
          findsOneWidget,
        );

        // Preview opens the shared chit sheet; it prints nothing by itself.
        await tester.tap(find.text(coreWord('sell.kitchen_row_sheet_preview')));
        await _settle(tester);
        expect(find.byType(KitchenChitSheet), findsOneWidget);
        expect(find.text('1x k-espresso'), findsOneWidget);
        expect(bridge.chitsSent, isEmpty, reason: 'a preview prints nothing');

        await tester.tap(
          find.descendant(
            of: find.byType(KitchenChitSheet),
            matching: find.text(coreWord('printing.chit')),
          ),
        );
        await _settle(tester);
        expect(bridge.chitsSent.map((s) => s.$1), ['10.0.0.5']);
        await tester.pump(const Duration(seconds: 5));
      },
    );

    testWidgets("the sheet's Print for kitchen prints without a preview", (
      tester,
    ) async {
      final bridge = _FakeBridge();
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
      );
      await _selectLine(tester, 'k-espresso');
      await tester.longPress(find.byKey(tile));
      await _settle(tester);
      await tester.tap(find.text(coreWord('sell.kitchen_row_sheet_print')));
      await _settle(tester);
      expect(bridge.chitsSent.map((s) => s.$1), ['10.0.0.5']);
      expect(find.byType(KitchenChitSheet), findsNothing);
    });
  });

  group('a kitchen note is local, print-only, and stays with the order', () {
    const tile = ValueKey('kitchen-k-espresso');

    testWidgets(
      'setting it shows on the line, and it is still there after that line prints',
      (tester) async {
        final bridge = _FakeBridge();
        await _mount(
          tester,
          screen: const TakeawaySellScreen(),
          size: _ipad,
          bridge: bridge,
        );
        await _selectLine(tester, 'k-espresso');
        await tester.longPress(find.byKey(tile));
        await _settle(tester);
        await tester.tap(find.text(coreWord('sell.kitchen_row_sheet_note')));
        await _settle(tester);
        await tester.enterText(find.byType(TextField).first, 'no ice');
        await tester.tap(find.text(coreWord('common.save')));
        await _settle(tester);

        expect(
          bridge.lineKitchenNotes[null]?['k-espresso'],
          'no ice',
          reason: 'the core keeps it, keyed by cart line',
        );
        // On the line, and on the still-open row sheet's note chip, which
        // now follows the line it was opened for.
        expect(find.textContaining('no ice'), findsNWidgets(2));

        // Print from the still-open row sheet (the note-edit sheet popped back
        // to it) — the same "Print for kitchen" action the row's own tile
        // triggers on a short press.
        await tester.tap(find.text(coreWord('sell.kitchen_row_sheet_print')));
        await _settle(tester);
        expect(
          bridge.lineKitchenNotes[null]?['k-espresso'],
          'no ice',
          reason: 'the next paper and the kitchen screen need it too',
        );
        await tester.pump(const Duration(seconds: 5));
      },
    );
  });

  group('the whole cart prints one kitchen job', () {
    const cartPrintButton = ValueKey('print-cart-kitchen');

    testWidgets('a tap builds and sends the whole-cart chit at once', (
      tester,
    ) async {
      final bridge = _FakeBridge();
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
      );
      expect(
        find.textContaining(coreWord('sell.kitchen_cart_button')),
        findsWidgets,
      );
      await tester.tap(find.byKey(cartPrintButton));
      await _settle(tester);
      expect(bridge.cartKitchenChitsBuilt, 1);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a second press while it goes is not a second send, and one '
        'after it is', (tester) async {
      final bridge = _FakeBridge()..printing = Completer<void>();
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
      );
      for (var press = 0; press < 2; press++) {
        await tester.tap(find.byKey(cartPrintButton), warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 500));
      }
      bridge.printing!.complete();
      await _settle(tester);
      expect(bridge.cartKitchenChitsBuilt, 1);
      await tester.tap(find.byKey(cartPrintButton));
      await _settle(tester);
      expect(bridge.cartKitchenChitsBuilt, 2, reason: 'sent on purpose');
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a long press previews the whole cart before printing', (
      tester,
    ) async {
      final bridge = _FakeBridge();
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
      );
      await tester.longPress(find.byKey(cartPrintButton));
      await _settle(tester);
      expect(find.byType(CartKitchenChitSheet), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('destructive acts confirm', () {
    testWidgets('clearing the cart asks, and Cancel keeps it', (tester) async {
      final bridge = _FakeBridge();
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
      );
      Future<void> openClear() async {
        // Invoked directly: the tap lands on the header, not the glyph tile.
        tester
            .widget<MadarGlyphTile>(
              find
                  .byWidgetPredicate(
                    (w) => w is MadarGlyphTile && w.glyph == MadarGlyph.more,
                  )
                  .first,
            )
            .onTap();
        await _settle(tester);
        await tester.tap(find.text(coreWord('order.clear')).last);
        await _settle(tester);
      }

      await openClear();
      expect(find.textContaining('items from the cart?'), findsOneWidget);
      expect(bridge.cleared, 0, reason: 'nothing goes before the answer');
      await tester.tap(find.text(coreWord('common.cancel')).last);
      await _settle(tester);
      expect(bridge.cleared, 0, reason: 'Cancel keeps the cart');

      await openClear();
      await tester.tap(find.text(coreWord('order.clear_cart')).last);
      await _settle(tester);
      expect(bridge.cleared, 1);
    });

    testWidgets('discarding a parked order asks, and Cancel keeps it', (
      tester,
    ) async {
      final bridge = _FakeBridge();
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
      );
      Future<void> tapClose() async {
        // The ✕ of its chip, or of its row where the cart folds the list.
        final close = find.byKey(const ValueKey('held-close-d1'));
        if (close.evaluate().isNotEmpty) {
          await tester.tap(close);
        } else {
          _parkedTabs(tester).firstWhere((t) => t.key == 'd1').onClose!();
        }
        await _settle(tester);
      }

      await tapClose();
      expect(
        find.text(
          coreWord('drafts.discard_title').replaceAll('{name}', 'Ahmed'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text(coreWord('common.cancel')).last);
      await _settle(tester);
      expect(bridge.discarded, isEmpty);

      await tapClose();
      await tester.tap(find.text(coreWord('drafts.discard')).last);
      await _settle(tester);
      expect(bridge.discarded, ['d1']);
    });
  });

  group('a bill round on the small iPad', () {
    for (final (label, size) in const [
      ('ipad9', _ipad9),
      ('lenovo', _lenovo),
    ]) {
      testWidgets('both lines of the round are in view on the $label', (
        tester,
      ) async {
        final bridge = _FakeBridge();
        bridge.carts['t2'] = List.of(_cart);
        await _mount(
          tester,
          screen: const TableOrderScreen(tableId: 't2'),
          size: size,
          bridge: bridge,
        );
        await _settle(tester);
        final cart = tester.getRect(find.byType(SellCart));
        // Every round line whole inside the cart: the footer no longer leaves
        // the list one line and a half tall.
        for (final key in ['round-k-espresso', 'round-k-flat']) {
          final line = tester.getRect(find.byKey(ValueKey(key)));
          expect(
            line.bottom <= cart.bottom && line.top >= cart.top,
            isTrue,
            reason: '$key is fully in view ($line within $cart)',
          );
        }
        // The toolbar: the 48 kitchen button with its note as a tile beside
        // it — nothing hidden, the note still one tap away.
        expect(find.byKey(const ValueKey('cart-kitchen-note')), findsOneWidget);
        expect(
          tester
              .widget<MadarButton>(
                find.byKey(const ValueKey('print-cart-kitchen')),
              )
              .size,
          MadarButtonSize.tool,
        );
        // The controls sit on the selected line only.
        expect(find.byType(MadarStepper), findsNothing);
        await _selectLine(tester, 'k-espresso');
        await _selectLine(tester, 'k-flat');
        expect(
          find.byType(MadarStepper),
          findsOneWidget,
          reason: 'one line is selected at a time',
        );
        for (final stepper in find.byType(MadarStepper).evaluate()) {
          expect(
            tester.getSize(find.byWidget(stepper.widget)).height,
            Metrics.stepperDense,
            reason: "the cart line's dense stepper",
          );
        }
        await _capture(tester, 'sell-round-$label-inview');
      });
    }

    testWidgets(
      'in portrait the catalog keeps three columns beside a 300 cart',
      (tester) async {
        await _mount(
          tester,
          screen: const TakeawaySellScreen(),
          size: const Size(722, 1024),
          bridge: _FakeBridge(),
        );
        expect(tester.getSize(find.byType(SellCart)).width, 300);
        final tiles = find.byType(SellTile);
        final firstRowY = tester.getTopLeft(tiles.first).dy;
        final inFirstRow = tiles
            .evaluate()
            .where(
              (e) => tester.getTopLeft(find.byWidget(e.widget)).dy == firstRowY,
            )
            .length;
        expect(inFirstRow, 3);
        // Park stays beside Charge in the narrow column, its word under
        // its glyph.
        final park = tester.widget<MadarGlyphTile>(
          find.byKey(const ValueKey('cart-park')),
        );
        expect(park.caption, isNotEmpty);
        expect(
          tester.getCenter(find.byKey(const ValueKey('cart-park'))).dy,
          closeTo(
            tester.getCenter(find.byKey(const ValueKey('cart-charge'))).dy,
            0.5,
          ),
        );
        await _capture(tester, 'sell-counter-narrow-column');
      },
    );
  });

  group('Fast mode', () {
    Finder inCart(Finder f) =>
        find.descendant(of: find.byType(SellCart), matching: f);

    /// Fast mode's menu opens on the category boxes: open one.
    Future<void> openCategory(WidgetTester tester, String id) async {
      await tester.tap(find.byKey(ValueKey('category-box-$id')));
      await _settle(tester);
    }

    testWidgets('the menu is category boxes; one opens, back returns', (
      tester,
    ) async {
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        layout: SellLayout.fast,
      );
      expect(find.byType(SellTile), findsNothing);
      for (final id in ['hot', 'cold', 'food']) {
        expect(find.byKey(ValueKey('category-box-$id')), findsOneWidget);
      }
      await openCategory(tester, 'cold');
      expect(find.byType(SellTile), findsNWidgets(2));
      expect(find.text('Iced latte'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('category-back')));
      await _settle(tester);
      expect(find.byType(SellTile), findsNothing);
      expect(find.byKey(const ValueKey('category-box-cold')), findsOneWidget);
    });

    testWidgets('a page in the panel closes from its back bar', (tester) async {
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        layout: SellLayout.fast,
      );
      await tester.tap(inCart(find.text(coreWord('sell.charge'))).last);
      await _settle(tester);
      expect(find.byType(ChargeSheet), findsOneWidget);
      expect(find.text(coreWord('sell.back_to_menu')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('panel-back')));
      await _settle(tester);
      expect(find.byType(ChargeSheet), findsNothing);
      expect(find.byKey(const ValueKey('category-box-hot')), findsOneWidget);
    });

    /// The page that holds [f]: a panel page, a sheet, or the screen.
    Route<Object?>? routeOf(WidgetTester tester, Finder f) =>
        ModalRoute.of(tester.element(f.first));

    testWidgets('the cart comes first and the menu sits at the end', (
      tester,
    ) async {
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        layout: SellLayout.fast,
      );
      final cart = tester.getRect(find.byType(SellCart));
      final menu = tester.getRect(find.byType(MenuGrid));
      expect(cart.left, lessThan(menu.left));
      expect(cart.right, lessThanOrEqualTo(menu.left + 1));
      await _capture(tester, 'fast-counter-order');
    });

    testWidgets('in Arabic the cart comes first from the right', (
      tester,
    ) async {
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: _FakeBridge(rtl: true),
        layout: SellLayout.fast,
      );
      final cart = tester.getRect(find.byType(SellCart));
      final menu = tester.getRect(find.byType(MenuGrid));
      expect(cart.left, greaterThan(menu.left));
    });

    testWidgets("an item's choices replace the menu, and close back to it", (
      tester,
    ) async {
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        layout: SellLayout.fast,
      );
      final menu = tester.getRect(find.byType(MenuGrid));
      await openCategory(tester, 'hot');
      await tester.longPress(find.byType(SellTile).at(1));
      await _settle(tester);

      final sheet = find.byType(ItemDetailSheet);
      expect(sheet, findsOneWidget);
      expect(routeOf(tester, sheet), isA<MadarPanelRoute<Object?>>());
      // It fills the panel beside the cart, not a sheet over the window.
      final rect = tester.getRect(sheet);
      expect(rect.left, closeTo(menu.left, 1));
      expect(rect.right, closeTo(menu.right, 1));
      expect(find.byType(SellCart), findsOneWidget);
      // The footer sits at the panel's foot.
      expect(
        tester.getRect(find.byType(ItemSheetFooter)).bottom,
        closeTo(rect.bottom, 1),
      );
      await _capture(tester, 'fast-item-open');

      // Close: the menu is back.
      await tester.tap(
        find
            .descendant(
              of: find.byType(ItemSheetHeader),
              matching: find.byType(TactileScale),
            )
            .last,
      );
      await _settle(tester);
      expect(find.byType(ItemDetailSheet), findsNothing);
      expect(find.byType(SellTile), findsWidgets);
      expect(tester.getRect(find.byType(MenuGrid)), menu);
    });

    testWidgets(
      'a cart line opens in the panel, and another line replaces it',
      (tester) async {
        await _mount(
          tester,
          screen: const TakeawaySellScreen(),
          size: _ipad,
          layout: SellLayout.fast,
        );
        await tester.tap(inCart(find.text('Espresso')).first);
        await _settle(tester);
        expect(find.byType(ItemDetailSheet), findsOneWidget);
        expect(
          tester.widget<ItemDetailSheet>(find.byType(ItemDetailSheet)).item.id,
          'espresso',
        );
        expect(
          find.text(coreWord('order.update_item')),
          findsOneWidget,
          reason: 'editing the line, not adding a new one',
        );

        // The cart is still in reach: the next line replaces the choices.
        await tester.tap(inCart(find.text('Flat white')).first);
        await _settle(tester);
        expect(find.byType(ItemDetailSheet), findsOneWidget);
        expect(
          tester.widget<ItemDetailSheet>(find.byType(ItemDetailSheet)).item.id,
          'flat',
        );
        await _capture(tester, 'fast-line-edit');
      },
    );

    testWidgets('Charge opens in the panel and locks the cart meanwhile', (
      tester,
    ) async {
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        layout: SellLayout.fast,
      );
      final menu = tester.getRect(find.byType(MenuGrid));
      await tester.tap(inCart(find.text(coreWord('sell.charge'))).last);
      await _settle(tester);

      final charge = find.byType(ChargeSheet);
      expect(charge, findsOneWidget);
      expect(routeOf(tester, charge), isA<MadarPanelRoute<ChargeOutcome>>());
      expect(tester.getRect(charge).left, closeTo(menu.left, 1));
      final lock = tester.widget<AbsorbPointer>(
        find
            .ancestor(
              of: find.byType(SellCart),
              matching: find.byType(AbsorbPointer),
            )
            .first,
      );
      expect(lock.absorbing, isTrue, reason: 'no cart edits mid-charge');
      await _capture(tester, 'fast-charge');

      // Put away without taking money: the menu and the cart are back.
      MadarSheet.close<ChargeOutcome>(tester.element(charge));
      await _settle(tester);
      expect(find.byType(ChargeSheet), findsNothing);
      expect(find.byKey(const ValueKey('category-box-hot')), findsOneWidget);
      expect(
        tester
            .widget<AbsorbPointer>(
              find
                  .ancestor(
                    of: find.byType(SellCart),
                    matching: find.byType(AbsorbPointer),
                  )
                  .first,
            )
            .absorbing,
        isFalse,
      );
    });

    // "Who's serving?" as a page of the panel: Focused and All, both
    // languages, locked until someone is picked.
    for (final (mode, pick) in [
      (
        'focused',
        const TellerPick(
          required_: true,
          requiredOnline: true,
          atHandover: false,
          mode: PickMode.focused,
          primary: [
            PickPerson(
              userId: 'u-karim',
              name: 'Karim Adel',
              onShiftSince: '2026-10-30T08:02:00Z',
            ),
            PickPerson(
              userId: 'u-mona',
              name: 'Mona',
              onShiftSince: '2026-10-30T07:58:00Z',
            ),
          ],
          more: [
            PickPerson(userId: 'u-aya', name: 'Aya'),
            PickPerson(userId: 'u-sara', name: 'Sara'),
          ],
        ),
      ),
      (
        'all',
        const TellerPick(
          required_: true,
          requiredOnline: true,
          atHandover: false,
          mode: PickMode.all,
          primary: [
            PickPerson(userId: 'u-aya', name: 'Aya'),
            PickPerson(userId: 'u-karim', name: 'Karim Adel'),
            PickPerson(userId: 'u-mona', name: 'Mona'),
            PickPerson(userId: 'u-sara', name: 'Sara'),
          ],
          more: [],
        ),
      ),
    ]) {
      for (final rtl in const [false, true]) {
        final tag = 'fast-charge-pick-$mode-${rtl ? 'ar' : 'en'}';
        testWidgets(tag, (tester) async {
          await _mount(
            tester,
            screen: const TakeawaySellScreen(),
            size: _ipad,
            layout: SellLayout.fast,
            bridge: _FakeBridge(rtl: rtl, pick: pick),
          );
          await tester.tap(
            inCart(find.text(coreWord('sell.charge', arabic: rtl))).last,
          );
          await _settle(tester);
          final charge = find.byType(ChargeSheet);
          expect(
            routeOf(tester, charge),
            isA<MadarPanelRoute<ChargeOutcome>>(),
          );
          expect(
            find.text(coreWord('charge.who_serving', arabic: rtl)),
            findsOneWidget,
          );
          expect(
            find.text(coreWord('charge.pick_hint', arabic: rtl)),
            findsOneWidget,
          );
          await _capture(tester, tag);
          MadarSheet.close<ChargeOutcome>(tester.element(charge));
          await _settle(tester);
        });
      }
    }

    testWidgets('a phone ignores the setting: the cart is still its bar', (
      tester,
    ) async {
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _phone,
        layout: SellLayout.fast,
      );
      expect(find.byType(SellBar), findsOneWidget);
      expect(find.byType(MadarPanelHost), findsNothing);
    });

    // Owner, 2026-12-03: Standard keeps its own screen (the menu first with
    // every item and the category tabs, the cart at the end) but has no
    // drawer any more: what opens fills the menu's place, as in Fast mode.
    testWidgets('Standard: the menu is first, with tabs, and the cart at the '
        'end', (tester) async {
      await _mount(tester, screen: const TakeawaySellScreen(), size: _ipad);
      final cart = tester.getRect(find.byType(SellCart));
      final menu = tester.getRect(find.byType(MenuGrid));
      expect(menu.left, lessThan(cart.left));
      expect(menu.right, lessThanOrEqualTo(cart.left + 1));
      // Every item is on show at once: tiles, not category boxes.
      expect(find.byType(SellTile), findsWidgets);
      expect(
        tester.widget<MenuGrid>(find.byType(MenuGrid)).categoryBoxes,
        isFalse,
      );
    });

    testWidgets("Standard: an item's choices fill the menu's place, with no "
        'drawer, and close back to it', (tester) async {
      await _mount(tester, screen: const TakeawaySellScreen(), size: _ipad);
      expect(find.byType(MadarPanelHost), findsOneWidget);
      final menu = tester.getRect(find.byType(MenuGrid));
      await tester.longPress(find.byType(SellTile).at(1));
      await _settle(tester);

      final sheet = find.byType(ItemDetailSheet);
      expect(sheet, findsOneWidget);
      expect(routeOf(tester, sheet), isA<MadarPanelRoute<Object?>>());
      final rect = tester.getRect(sheet);
      expect(rect.left, closeTo(menu.left, 1));
      expect(rect.right, closeTo(menu.right, 1));
      // The cart is still there beside it, and in reach.
      expect(find.byType(SellCart), findsOneWidget);
      expect(
        tester.getRect(find.byType(ItemSheetFooter)).bottom,
        closeTo(rect.bottom, 1),
      );
      await _capture(tester, 'standard-item-open');

      await tester.tap(
        find
            .descendant(
              of: find.byType(ItemSheetHeader),
              matching: find.byType(TactileScale),
            )
            .last,
      );
      await _settle(tester);
      expect(find.byType(ItemDetailSheet), findsNothing);
      expect(tester.getRect(find.byType(MenuGrid)), menu);
    });

    testWidgets("Standard: Charge opens in the menu's place and locks the "
        'cart meanwhile', (tester) async {
      final container = await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
      );
      expect(container, isNotNull);
      final menu = tester.getRect(find.byType(MenuGrid));
      await tester.tap(inCart(find.text(coreWord('sell.charge'))).last);
      await _settle(tester);
      final charge = find.byType(ChargeSheet);
      expect(charge, findsOneWidget);
      expect(routeOf(tester, charge), isA<MadarPanelRoute<ChargeOutcome>>());
      expect(tester.getRect(charge).left, closeTo(menu.left, 1));
      expect(tester.getRect(charge).right, closeTo(menu.right, 1));
      expect(find.byKey(const ValueKey('cart-locked')), findsOneWidget);
      expect(find.byType(SellCart), findsOneWidget);
      await _capture(tester, 'standard-charge');
      MadarSheet.close<ChargeOutcome>(tester.element(charge));
      await _settle(tester);
    });

    testWidgets('Standard in Arabic: the menu is first from the right', (
      tester,
    ) async {
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: _FakeBridge(rtl: true),
      );
      final cart = tester.getRect(find.byType(SellCart));
      final menu = tester.getRect(find.byType(MenuGrid));
      expect(menu.left, greaterThan(cart.left));
    });

    testWidgets('a table round sells in Fast mode too', (tester) async {
      final bridge = _FakeBridge();
      bridge.carts['t2'] = List.of(_cart);
      await _mount(
        tester,
        screen: const TableOrderScreen(tableId: 't2'),
        size: _ipad,
        bridge: bridge,
        layout: SellLayout.fast,
      );
      await _settle(tester);
      expect(find.byType(MadarPanelHost), findsOneWidget);
      expect(
        tester.getRect(find.byType(SellCart)).left,
        lessThan(tester.getRect(find.byType(MenuGrid)).left),
      );
    });

    // ── T2's walkthrough findings (DEFERRED_T2_REPORT.md, Legacy Mode) ────

    Finder inMenu(Finder f) =>
        find.descendant(of: find.byType(MenuGrid), matching: f);

    testWidgets('LG1: Add on a combo from its tile closes back to the menu', (
      tester,
    ) async {
      final bridge = _FakeBridge()..withCombo = true;
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
        layout: SellLayout.fast,
      );
      // Fast mode opens on the category boxes: into Food, where the combo is.
      await tester.tap(find.byKey(const ValueKey('category-box-food')));
      await _settle(tester);
      await tester.ensureVisible(inMenu(find.text('Lunch deal')));
      await _settle(tester);
      await tester.tap(inMenu(find.text('Lunch deal')));
      await _settle(tester);
      expect(find.byType(ComboSheet), findsOneWidget);
      expect(find.text(coreWord('combo.add')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('combo-save')));
      await _settle(tester);
      expect(
        find.byType(ComboSheet),
        findsNothing,
        reason: 'no "Update combo"',
      );
      expect(find.byType(SellTile), findsWidgets, reason: 'the menu is back');
      expect(bridge.carts[null]!.where((l) => l.kind == 'combo'), hasLength(1));
    });

    testWidgets("LG1: the combo's cart line is what opens it to update", (
      tester,
    ) async {
      final bridge = _FakeBridge()..withCombo = true;
      bridge.carts[null]!.add(_comboCartLine('combo:lunch-x'));
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
        layout: SellLayout.fast,
      );
      // Its part's name is in the cart too (T2's harness tapped the first
      // "Americano" on screen, which in this layout is the cart's).
      await tester.tap(inCart(find.text('Lunch deal')).first);
      await _settle(tester);
      expect(find.byType(ComboSheet), findsOneWidget);
      expect(find.text(coreWord('combo.update')), findsOneWidget);
    });

    testWidgets(
      'LG2: a long-press on a TILE already in the cart starts a fresh item, '
      'and its meal is a new line',
      (tester) async {
        final bridge = _FakeBridge()..withCombo = true;
        await _mount(
          tester,
          screen: const TakeawaySellScreen(),
          size: _ipad,
          bridge: bridge,
          layout: SellLayout.fast,
        );
        // Espresso is in the cart AND on the menu.
        expect(inCart(find.text('Espresso')), findsWidgets);
        await tester.tap(find.byKey(const ValueKey('category-box-hot')));
        await _settle(tester);
        await tester.longPress(inMenu(find.text('Espresso')));
        await _settle(tester);
        final sheet = tester.widget<ItemDetailSheet>(
          find.byType(ItemDetailSheet),
        );
        expect(sheet.editLine, isNull, reason: 'the tile, not the cart line');
        expect(find.text(coreWord('order.add_to_cart')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('make-it-a-meal')));
        await _settle(tester);
        expect(bridge.mealDrafts, ['item']);
        expect(find.byType(ComboSheet), findsOneWidget);
        expect(find.text(coreWord('combo.add')), findsOneWidget);
        expect(
          bridge.carts[null]!.map((l) => l.key),
          contains('k-espresso'),
          reason: 'the Espresso line is untouched',
        );
      },
    );

    for (final (label, size) in [('ipad', _ipad), ('ipad9', _ipad9)]) {
      for (final layout in SellLayout.values) {
        testWidgets('LG3: a line with the staff tile keeps a readable name '
            '(${layout.name}, $label)', (tester) async {
          final bridge = _FakeBridge()..staffOffered = true;
          await _mount(
            tester,
            screen: const TakeawaySellScreen(),
            size: size,
            bridge: bridge,
            layout: layout,
          );
          await _settle(tester);
          // The line's controls (the staff tile among them) show on the
          // selected line: select it.
          await tester.tap(inCart(find.text('Espresso')).first);
          await _settle(tester);
          expect(
            find.byKey(const ValueKey('staff-drink-k-espresso')),
            findsOneWidget,
          );
          for (final name in ['Espresso', 'Flat white']) {
            // Whole, never "E…": the name is not cut short.
            final text = tester.renderObject<RenderParagraph>(
              inCart(find.text(name)).first,
            );
            expect(text.didExceedMaxLines, isFalse, reason: '$name is cut');
          }
          await _capture(tester, 'lg3-${layout.name}-$label');
        });
      }
    }

    testWidgets('LG4: the cart says it is locked while Charge is up', (
      tester,
    ) async {
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        layout: SellLayout.fast,
      );
      final notice = find.byKey(const ValueKey('cart-locked'));
      expect(notice, findsNothing);
      await tester.tap(inCart(find.text(coreWord('sell.charge'))).last);
      await _settle(tester);
      expect(notice, findsOneWidget);
      expect(
        find.descendant(
          of: notice,
          matching: find.text(coreWord('sell.cart_locked')),
        ),
        findsOneWidget,
      );
      final dim = tester.widget<Opacity>(
        find
            .ancestor(of: find.byType(SellCart), matching: find.byType(Opacity))
            .first,
      );
      expect(dim.opacity, lessThan(1));
      await _capture(tester, 'lg4-locked');

      MadarSheet.close<ChargeOutcome>(tester.element(find.byType(ChargeSheet)));
      await _settle(tester);
      expect(notice, findsNothing);
    });

    for (final (device, size) in _devices) {
      if (size == _phone) continue;
      for (final ar in [false, true]) {
        for (final dark in [false, true]) {
          final tag = '$device-${ar ? 'ar' : 'en'}-${dark ? 'dark' : 'light'}';
          testWidgets('fast mode counter and item $tag', (tester) async {
            await _mount(
              tester,
              screen: const TakeawaySellScreen(),
              size: size,
              dark: dark,
              bridge: _FakeBridge(rtl: ar),
              layout: SellLayout.fast,
            );
            await _capture(tester, 'fast-counter-$tag');
            await openCategory(tester, 'hot');
            await tester.longPress(find.byType(SellTile).at(1));
            await _settle(tester);
            expect(find.byType(ItemDetailSheet), findsOneWidget);
            await _capture(tester, 'fast-item-$tag');
          });
        }
      }
    }
  });

  for (final (device, size) in _devices) {
    for (final ar in [false, true]) {
      for (final dark in [false, true]) {
        final tag = '$device-${ar ? 'ar' : 'en'}-${dark ? 'dark' : 'light'}';

        testWidgets('sell counter $tag', (tester) async {
          await _mount(
            tester,
            screen: const TakeawaySellScreen(),
            size: size,
            dark: dark,
            bridge: _FakeBridge(rtl: ar),
          );
          await _capture(tester, 'sell-counter-$tag');
          if (size == _phone) {
            await tester.tap(
              find
                  .descendant(
                    of: find.byType(SellBar),
                    matching: find.byType(Nudge),
                  )
                  .last,
            );
            await _settle(tester);
            await _capture(tester, 'sell-cartsheet-$tag');
          }
        });

        if (dark) continue;

        testWidgets('sell round on a bill $tag', (tester) async {
          final bridge = _FakeBridge(rtl: ar);
          bridge.carts['t2'] = List.of(_cart);
          await _mount(
            tester,
            screen: const TableOrderScreen(tableId: 't2'),
            size: size,
            bridge: bridge,
          );
          await _settle(tester);
          await _capture(tester, 'sell-round-$tag');
        });

        testWidgets('sell with no shift $tag', (tester) async {
          await _mount(
            tester,
            screen: const TakeawaySellScreen(),
            size: size,
            bridge: _FakeBridge(rtl: ar, tillOpen: false),
          );
          expect(find.byType(SellNoTillNotice), findsOneWidget);
          await _capture(tester, 'sell-noshift-$tag');
        });

        testWidgets('sell item sheet $tag', (tester) async {
          await _mount(
            tester,
            screen: const TakeawaySellScreen(),
            size: size,
            bridge: _FakeBridge(rtl: ar),
          );
          await tester.longPress(find.byType(SellTile).at(1));
          await _settle(tester);
          expect(find.byType(ItemDetailSheet), findsOneWidget);
          await _capture(tester, 'sell-item-$tag');
        });
      }
    }
  }
}

/// The owner, on 0.12.0: with a cart line selected, "depending on the text
/// the buttons get thrown out or right around the border", and a second line
/// selected left the first one highlighted.
///
/// The opened line held its stepper and up to five tiles in ONE row: a staff
/// drink with a recipe needs ~300 points, and a 300 cart column gives the
/// row ~250, so the end tiles ran past the card's border and were clipped.
void _selectedLineMain() {
  Finder inLine(String key, Finder f) =>
      find.descendant(of: find.byKey(ValueKey('round-$key')), matching: f);

  BoxBorder? borderOf(WidgetTester tester, String key) {
    final box = tester.widget<AnimatedContainer>(
      inLine(key, find.byType(AnimatedContainer)).first,
    );
    return (box.decoration! as BoxDecoration).border;
  }

  testWidgets('one line is selected at a time', (tester) async {
    await _mount(tester, screen: const TakeawaySellScreen(), size: _ipad);
    await _settle(tester);
    final plain = borderOf(tester, 'k-espresso');

    await _selectLine(tester, 'k-espresso');
    expect(inLine('k-espresso', find.byType(MadarStepper)), findsOneWidget);
    expect(borderOf(tester, 'k-espresso'), isNot(plain));

    await _selectLine(tester, 'k-flat');
    expect(inLine('k-flat', find.byType(MadarStepper)), findsOneWidget);
    expect(
      inLine('k-espresso', find.byType(MadarStepper)),
      findsNothing,
      reason: 'selecting a line folds the one before',
    );
    expect(
      borderOf(tester, 'k-espresso'),
      plain,
      reason: 'and takes its highlight off',
    );

    await _selectLine(tester, 'k-flat');
    expect(
      find.byType(MadarStepper),
      findsNothing,
      reason: 'a second tap on the selected line folds it',
    );
    expect(borderOf(tester, 'k-flat'), plain);
  });

  for (final ar in [false, true]) {
    final lang = ar ? 'ar' : 'en';
    for (final (label, size) in const [
      ('ipad9p', _ipad9Portrait),
      ('tab8', _tab8),
      ('ipad9', _ipad9),
      ('lenovo', _lenovo),
      ('ipad', _ipad),
    ]) {
      for (final layout in SellLayout.values) {
        testWidgets('its buttons sit inside its card · $label · '
            '${layout.name} · $lang', (tester) async {
          final bridge = _WideLineBridge(rtl: ar);
          bridge.carts[null] = [_StaffBridge._latte];
          await _mount(
            tester,
            screen: const TakeawaySellScreen(),
            size: size,
            bridge: bridge,
            layout: layout,
          );
          await _settle(tester);
          await _selectLine(tester, 'k-latte');
          await _settle(tester);

          final card = tester.getRect(
            find.byKey(const ValueKey('line-tap-k-latte')),
          );
          // Clear of the selected border, with room to spare: a tile flush
          // with the edge reads as falling out of the card.
          final room = card.deflate(Space.sm);
          final controls = <String, Rect>{
            'stepper': tester.getRect(
              inLine('k-latte', find.byType(MadarStepper)),
            ),
            for (final k in const [
              'staff-drink-k-latte',
              'kitchen-k-latte',
              'recipe-k-latte',
              'edit-k-latte',
              'remove-k-latte',
            ])
              k: tester.getRect(find.byKey(ValueKey(k))),
          };
          for (final MapEntry(key: k, value: r) in controls.entries) {
            expect(
              r.left >= room.left - 0.5 && r.right <= room.right + 0.5,
              isTrue,
              reason: '$k ($r) sits inside the card ($card)',
            );
          }
          final rects = controls.entries.toList();
          for (var i = 0; i < rects.length; i++) {
            for (var j = i + 1; j < rects.length; j++) {
              final overlap = rects[i].value.intersect(rects[j].value);
              expect(
                overlap.width > 0.5 && overlap.height > 0.5,
                isFalse,
                reason: '${rects[i].key} and ${rects[j].key} do not overlap',
              );
            }
          }
          await _capture(tester, 'sell-line-open-$label-${layout.name}-$lang');
        });
      }
    }
  }
}

/// The owner, on the first cart redesign: "make the stepper narrower because
/// on smaller tablets it makes the buttons take a second row, and if for some
/// reason it needs to take a second row make it look polished not like it
/// overflowed."
///
/// The dense stepper is 86 wide (32 keys). A food line (kitchen + recipe) fits
/// one row in a 300 column; a staff drink with a recipe fits one row at 340,
/// and at 300 takes two rows ON PURPOSE: the stepper, edit and remove on top,
/// its tools as one even row of labelled buttons under them.
void _lineRowsMain() {
  const cake = CartLineView(
    dealCutMinor: 0,
    kind: 'item',
    parts: [],
    key: 'k-cake',
    itemId: 'cake',
    name: 'Chocolate cake',
    addons: [],
    optionals: [],
    unitPriceMinor: 6000,
    qty: 1,
    lineTotalMinor: 6000,
  );

  Future<void> open(
    WidgetTester tester,
    Size size,
    String key, {
    bool ar = false,
  }) async {
    final bridge = _WideLineBridge(rtl: ar);
    bridge.carts[null] = [_StaffBridge._latte, cake];
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: size,
      bridge: bridge,
    );
    await _settle(tester);
    await _selectLine(tester, key);
    await _settle(tester);
  }

  Rect rectOf(WidgetTester tester, String key) =>
      tester.getRect(find.byKey(ValueKey(key)));

  Rect stepperOf(WidgetTester tester, String line) => tester.getRect(
    find.descendant(
      of: find.byKey(ValueKey('round-$line')),
      matching: find.byType(MadarStepper),
    ),
  );

  testWidgets('the dense stepper is 86 wide: two 32 keys and the figure', (
    tester,
  ) async {
    await open(tester, _ipad, 'k-cake');
    expect(stepperOf(tester, 'k-cake').width, Metrics.stepperDenseWidth);
    expect(Metrics.stepperDenseWidth, 86);
    expect(stepperOf(tester, 'k-cake').height, Metrics.stepperDense);
  });

  for (final (label, size) in const [
    ('tab8', _tab8),
    ('ipad9p', _ipad9Portrait),
  ]) {
    testWidgets('a food line keeps every button on one row · $label', (
      tester,
    ) async {
      await open(tester, size, 'k-cake');
      final row = stepperOf(tester, 'k-cake').center.dy;
      for (final k in const [
        'kitchen-k-cake',
        'recipe-k-cake',
        'edit-k-cake',
        'remove-k-cake',
      ]) {
        expect(
          rectOf(tester, k).center.dy,
          moreOrLessEquals(row, epsilon: 0.5),
          reason: "$k is on the stepper's row",
        );
      }
      await _capture(tester, 'sell-line-rows-food-$label');
    });
  }

  for (final ar in [false, true]) {
    final lang = ar ? 'ar' : 'en';
    testWidgets('a staff drink with a recipe takes two even rows · tab8 · '
        '$lang', (tester) async {
      await open(tester, _tab8, 'k-latte', ar: ar);
      final stepper = stepperOf(tester, 'k-latte');
      final edit = rectOf(tester, 'edit-k-latte');
      final remove = rectOf(tester, 'remove-k-latte');
      for (final r in [edit, remove]) {
        expect(
          r.center.dy,
          moreOrLessEquals(stepper.center.dy, epsilon: 0.5),
          reason: "edit and remove stay on the stepper's row",
        );
      }
      final tools = [
        for (final k in const [
          'staff-drink-k-latte',
          'kitchen-k-latte',
          'recipe-k-latte',
        ])
          rectOf(tester, k),
      ];
      for (final t in tools) {
        expect(
          t.top,
          greaterThan(stepper.bottom),
          reason: 'the tools are the second row',
        );
        expect(
          t.center.dy,
          moreOrLessEquals(tools.first.center.dy, epsilon: 0.5),
          reason: 'one row of them',
        );
        expect(
          t.width,
          moreOrLessEquals(tools.first.width, epsilon: 0.5),
          reason: 'even widths: the row is laid out, not spilled',
        );
      }
      // The row spans the card's content, edge to edge with the row above.
      final start = ar ? remove.left : stepper.left;
      final end = ar ? stepper.right : remove.right;
      final left = tools.map((t) => t.left).reduce((a, b) => a < b ? a : b);
      final right = tools.map((t) => t.right).reduce((a, b) => a > b ? a : b);
      expect(left, moreOrLessEquals(start, epsilon: 0.5));
      expect(right, moreOrLessEquals(end, epsilon: 0.5));
      // Each says what it does, in the language on screen.
      for (final k in const [
        'sell.tool_staff',
        'sell.tool_kitchen',
        'sell.tool_recipe',
      ]) {
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('round-k-latte')),
            matching: find.text(coreWord(k, arabic: ar)),
          ),
          findsOneWidget,
          reason: '$k labels its button',
        );
      }
      await _capture(tester, 'sell-line-rows-two-tab8-$lang');
    });
  }

  testWidgets('the same staff drink is one row at 340 · ipad', (tester) async {
    await open(tester, _ipad, 'k-latte');
    final row = stepperOf(tester, 'k-latte').center.dy;
    for (final k in const [
      'staff-drink-k-latte',
      'kitchen-k-latte',
      'recipe-k-latte',
      'edit-k-latte',
      'remove-k-latte',
    ]) {
      expect(
        rectOf(tester, k).center.dy,
        moreOrLessEquals(row, epsilon: 0.5),
        reason: "$k is on the stepper's row",
      );
    }
    await _capture(tester, 'sell-line-rows-one-ipad');
  });

  testWidgets('in two rows the kitchen button keeps its long press', (
    tester,
  ) async {
    await open(tester, _tab8, 'k-latte');
    await tester.longPress(find.byKey(const ValueKey('kitchen-k-latte')));
    await _settle(tester);
    expect(
      find.text(coreWord('sell.kitchen_row_sheet_preview')),
      findsOneWidget,
      reason: 'the row sheet opened: its note, preview and print',
    );
  });
}

/// [_StaffBridge] with recipe steps on the Latte: its line opens the widest
/// row a line can have (stepper, staff drink, kitchen, recipe, edit,
/// remove).
class _WideLineBridge extends _StaffBridge {
  _WideLineBridge({super.rtl}) {
    recipeItemIds = const {'latte', 'cake'};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #listMenuItems) {
      return Future<List<MenuItemView>>.value([
        for (final i in _items)
          if (i.id == 'latte' || i.id == 'cake')
            MenuItemView(
              kind: i.kind,
              id: i.id,
              name: i.name,
              categoryId: i.categoryId,
              basePriceMinor: i.basePriceMinor,
              isActive: true,
              allowedAddonIds: const [],
              sizes: const [],
              addonSlots: const [],
              optionalFields: const [],
              recipes: const [],
              recipeSteps: const [RecipeStepView(name: 'Pull a double shot')],
            )
          else
            i,
      ]);
    }
    return super.noSuchMethod(invocation);
  }
}

/// Select a cart line: its stepper and actions open under it.
Future<void> _selectLine(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey('line-tap-$key')));
  await tester.pumpAndSettle();
}

/// T2 B3 (POS 0.9/0.10 on the iPad): after "Make it a meal" and a Clear, a
/// tap on the Latte tile did nothing at all — no line, no sheet, no toast.
///
/// The ⋯ sheet's Clear closed itself with `Navigator.maybePop()` and raised
/// the confirm in the same tick. `maybePop` is async and drops the pop when
/// the navigator's history changed meanwhile — which the confirm always
/// does — so the ⋯ sheet stayed up after "Clear cart", and its scrim
/// swallowed the next tap on the menu.
void _clearThenTapMain() {
  Finder latte() => find
      .descendant(of: find.byType(SellTile), matching: find.text('Latte'))
      .hitTestable();

  Future<void> clearFromTheMenu(WidgetTester tester) async {
    await tester.tap(
      find
          .byWidgetPredicate(
            (w) => w is MadarGlyphTile && w.glyph == MadarGlyph.more,
          )
          .hitTestable()
          .first,
    );
    await _settle(tester);
    await tester.tap(find.text(coreWord('order.clear')).last);
    await _settle(tester);
    await tester.tap(find.text(coreWord('order.clear_cart')).last);
    await _settle(tester);
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets(
    "Clear closes the cart's ⋯ sheet: nothing is left over the menu",
    (tester) async {
      final bridge = _FakeBridge();
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
      );
      await clearFromTheMenu(tester);
      expect(bridge.cleared, 1);
      expect(
        find.byWidgetPredicate((w) => w is MadarButton && w.label == 'Clear'),
        findsNothing,
        reason: "the ⋯ sheet's Clear button is gone with its sheet",
      );
      expect(latte(), findsOneWidget, reason: 'the menu takes taps again');
    },
  );

  testWidgets('the Latte tile still sells after a meal and a Clear (T2 B3)', (
    tester,
  ) async {
    final bridge = _MealBridge()..latency = const Duration(milliseconds: 40);
    bridge.carts[null] = [];
    final container = await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _ipad,
      bridge: bridge,
    );
    // Long press → the item sheet → "Make it a meal" → the combo sheet → Add.
    await tester.longPress(latte().first);
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('make-it-a-meal')));
    await _settle(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byKey(const ValueKey('combo-save')));
    await _settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(bridge.combosAdded, 1, reason: 'the meal went into the cart');

    await clearFromTheMenu(tester);
    expect(bridge.carts[null], isEmpty);
    expect(container.read(cartProvider(null)).lines, isEmpty);

    await tester.tap(latte().first);
    await _settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(bridge.configuredAdds, [
      'latte',
    ], reason: 'the tap reached the cart');
    expect(bridge.carts[null]!.map((l) => l.itemId), ['latte']);
  });
}

/// T2 B3's rule: whatever stops a tap on the Sell screen, the teller is told.
void _neverNothingMain() {
  Finder tile(String name) => find
      .descendant(of: find.byType(SellTile), matching: find.text(name))
      .hitTestable();

  Future<(ProviderContainer, _MealBridge)> mount(WidgetTester tester) async {
    final bridge = _MealBridge();
    bridge.carts[null] = [];
    final container = await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _ipad,
      bridge: bridge,
    );
    return (container, bridge);
  }

  String? toast(ProviderContainer c) => c.read(appToastProvider)?.text;

  testWidgets('a tap that fails unexpectedly says so', (tester) async {
    final (container, bridge) = await mount(tester);
    bridge.breakAdd = StateError('the bridge fell over');
    await tester.tap(tile('Latte').first);
    await _settle(tester);
    expect(toast(container), "Couldn't add Latte. Try again.");
    expect(
      tester.takeException(),
      isA<StateError>(),
      reason: 'still reported, as an uncaught error would be',
    );
    expect(bridge.configuredAdds, isEmpty);

    // …and the next tap is taken as usual.
    await tester.tap(tile('Latte').first);
    await _settle(tester);
    expect(bridge.configuredAdds, ['latte']);
  });

  testWidgets('a tap held behind a slow one says so; a double tap does not', (
    tester,
  ) async {
    final (container, bridge) = await mount(tester);
    bridge.slowGroups = Completer<List<ModifierGroupView>>();
    await tester.tap(tile('Latte').first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(tile('Espresso').first);
    await tester.pump();
    expect(toast(container), isNull, reason: 'a double tap is not news');

    await tester.pump(const Duration(seconds: 2));
    await tester.tap(tile('Espresso').first);
    await tester.pump();
    expect(
      toast(container),
      'One moment, the last tap is still going through.',
    );

    bridge.slowGroups!.complete(const []);
    bridge.slowGroups = null;
    await _settle(tester);
    expect(bridge.configuredAdds, ['latte'], reason: 'the slow one lands');
  });

  testWidgets('editing a line whose item left the menu says so', (
    tester,
  ) async {
    final (container, bridge) = await mount(tester);
    bridge.carts[null] = [_cartLine('gone', 'Pumpkin latte', 6000, 1)];
    await container.read(cartProvider(null).notifier).load();
    await _settle(tester);
    // 0.11.0's cart: a tap selects the line, its edit tile opens the sheet.
    await _selectLine(tester, 'k-gone');
    await tester.tap(find.byKey(const ValueKey('edit-k-gone')));
    await _settle(tester);
    expect(toast(container), "Couldn't open Pumpkin latte. Try again.");
  });

  testWidgets('a combo this till cannot show says so', (tester) async {
    final (container, bridge) = await mount(tester);
    bridge.comboGone = true;
    // Under the category headings the last block is a scroll away.
    await _scrollMenuTo(
      tester,
      find.widgetWithText(SellTile, 'Coffee & Treat'),
    );
    await tester.tap(tile('Coffee & Treat').first);
    await _settle(tester);
    expect(toast(container), "This combo isn't available right now.");
  });
}

/// T2 B1: on an iPad in landscape with the on-screen keyboard up (the staff
/// drink's note), the sheet overflowed and its "Mark as staff drink" sat under
/// the keyboard, and the cart beside it overflowed too: ~300 px were left above
/// the keyboard and neither could scroll.
void _keyboardMain() {
  /// What T2's shot measures: the iPad's keyboard with its suggestion bar.
  const keyboard = 430.0;

  for (final ar in [false, true]) {
    final lang = ar ? 'ar' : 'en';
    Future<_StaffBridge> mount(WidgetTester tester) async {
      final bridge = _StaffBridge(rtl: ar);
      bridge.carts[null] = [_StaffBridge._combo, _StaffBridge._latte];
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
      );
      return bridge;
    }

    void keyboardUp(WidgetTester tester) {
      tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
      addTearDown(tester.view.resetViewInsets);
    }

    testWidgets('the cart fits and scrolls above the keyboard · $lang', (
      tester,
    ) async {
      await mount(tester);
      expect(tester.takeException(), isNull, reason: 'fits with no keyboard');
      keyboardUp(tester);
      await _settle(tester);
      expect(tester.takeException(), isNull, reason: 'no overflow over it');
      // The cart's action is still there to reach: it scrolls into view.
      final charge = find.text(coreWord('sell.charge', arabic: ar));
      expect(charge, findsWidgets);
      await tester.dragUntilVisible(
        charge.first,
        find.byType(SellCart),
        const Offset(0, -120),
      );
      expect(charge.hitTestable(), findsWidgets);
      await tester.pump(const Duration(milliseconds: 500));
      await _capture(tester, 'sell-keyboard-cart-$lang');
    });

    testWidgets('an empty cart fits above the keyboard too · $lang', (
      tester,
    ) async {
      final bridge = _StaffBridge(rtl: ar);
      bridge.carts[null] = [];
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
      );
      // The menu's search raises the same keyboard.
      await tester.tap(find.byType(MadarGlyphTile).first);
      await _settle(tester);
      keyboardUp(tester);
      await _settle(tester);
      expect(tester.takeException(), isNull);
      await _capture(tester, 'sell-keyboard-empty-$lang');
    });

    testWidgets('the staff drink sheet keeps its button above the keyboard · '
        '$lang', (tester) async {
      await mount(tester);
      // 0.11.0's cart: the staff-drink tile is on the selected line.
      await _selectLine(tester, 'k-latte');
      await tester.tap(find.byKey(const ValueKey('staff-drink-k-latte')));
      await _settle(tester);
      keyboardUp(tester);
      await _settle(tester);
      expect(tester.takeException(), isNull, reason: 'the sheet fits');
      final save = find.byKey(const ValueKey('staff-drink-save'));
      expect(save.hitTestable(), findsOneWidget, reason: 'not under the keys');
      expect(
        tester.getRect(save).bottom,
        lessThanOrEqualTo(_ipad.height - keyboard),
        reason: 'the whole button is above the keyboard',
      );
      await tester.enterText(
        find.byKey(const ValueKey('staff-drink-note')),
        'Sara, closing shift',
      );
      await _settle(tester);
      expect(tester.widget<MadarButton>(save).enabled, isTrue);
      await _capture(tester, 'sell-keyboard-staff-sheet-$lang');
    });
  }
}

/// After Charge: Fast mode shows Done as a PAGE of the menu panel, the
/// standard layout keeps the Done card. And Charge no longer asks pickup or
/// dine in: the cart's choice is what the sale carries.
void _doneMain() {
  Finder inCart(Finder f) =>
      find.descendant(of: find.byType(SellCart), matching: f);
  Finder inCharge(Finder f) =>
      find.descendant(of: find.byType(ChargeSheet), matching: f);
  final donePage = find.byKey(const ValueKey('done-page'));

  /// Charge from the cart and take the exact amount.
  Future<void> chargeExact(WidgetTester tester, {bool ar = false}) async {
    await tester.tap(
      inCart(find.text(coreWord('sell.charge', arabic: ar))).last,
    );
    await _settle(tester);
    expect(find.byType(ChargeSheet), findsOneWidget);
    await tester.tap(
      inCharge(find.text(coreWord('order.exact', arabic: ar))).first,
    );
    await _settle(tester);
  }

  for (final ar in [false, true]) {
    final lang = ar ? 'ar' : 'en';
    String w(String key) => coreWord(key, arabic: ar);

    testWidgets('Fast mode: Done fills the panel beside the cart, and New '
        'sale returns to the menu · $lang', (tester) async {
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: _FakeBridge(rtl: ar),
        layout: SellLayout.fast,
      );
      final menu = tester.getRect(find.byType(MenuGrid));
      await chargeExact(tester, ar: ar);

      expect(find.byType(ChargeSheet), findsNothing);
      expect(donePage, findsOneWidget);
      expect(find.byType(DoneCard), findsNothing, reason: 'not a card');
      expect(
        ModalRoute.of(tester.element(donePage)),
        isA<MadarPanelRoute<Object?>>(),
      );
      // It takes the menu's place, the whole panel, beside the cart.
      final page = tester.getRect(donePage);
      expect(page.left, closeTo(menu.left, 1));
      expect(page.right, closeTo(menu.right, 1));
      expect(page.bottom, closeTo(menu.bottom, 1));
      expect(find.byType(SellCart), findsOneWidget);
      expect(find.byType(MenuGrid), findsNothing);
      Finder inPage(Finder f) => find.descendant(of: donePage, matching: f);
      expect(inPage(find.text('#1043')), findsOneWidget);
      expect(inPage(find.textContaining(w('charge.sale'))), findsWidgets);
      expect(
        inPage(
          find.byWidgetPredicate((x) => x is MoneyText && x.minor == 15390),
        ),
        findsOneWidget,
      );
      expect(inPage(find.text(w('charge.new_sale'))), findsOneWidget);
      await _capture(tester, 'done-page-fast-counter-ipad-$lang');

      await tester.tap(find.byKey(const ValueKey('done-new-sale')));
      await _settle(tester);
      expect(donePage, findsNothing);
      expect(find.byType(MenuGrid), findsOneWidget);
      expect(find.byKey(const ValueKey('category-box-hot')), findsOneWidget);
    });

    testWidgets('Fast mode: a sale rung offline says Queued on the page · '
        '$lang', (tester) async {
      final bridge = _FakeBridge(rtl: ar)..checkoutQueued = true;
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
        layout: SellLayout.fast,
      );
      await chargeExact(tester, ar: ar);
      Finder inPage(Finder f) => find.descendant(of: donePage, matching: f);
      expect(inPage(find.textContaining(w('sync.queued'))), findsWidgets);
      expect(inPage(find.text('#8f2a4c1e')), findsOneWidget);
      expect(
        inPage(find.textContaining(w('charge.will_send'))),
        findsOneWidget,
      );
      await _capture(tester, 'done-page-fast-queued-ipad-$lang');
    });

    // Owner, 2026-12-03: Standard has no drawer or card over the window any
    // more; Done takes the menu's place, as in Fast mode.
    testWidgets("Standard: Done fills the menu's place beside the cart, and "
        'New sale returns to the menu · $lang', (tester) async {
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: _FakeBridge(rtl: ar),
      );
      final menu = tester.getRect(find.byType(MenuGrid));
      await chargeExact(tester, ar: ar);
      expect(find.byType(ChargeSheet), findsNothing);
      expect(donePage, findsOneWidget);
      expect(find.byType(DoneCard), findsNothing, reason: 'not a card');
      expect(
        ModalRoute.of(tester.element(donePage)),
        isA<MadarPanelRoute<Object?>>(),
      );
      final page = tester.getRect(donePage);
      expect(page.left, closeTo(menu.left, 1));
      expect(page.right, closeTo(menu.right, 1));
      expect(find.byType(SellCart), findsOneWidget);
      await _capture(tester, 'done-page-standard-counter-ipad-$lang');
      await tester.tap(
        find.descendant(
          of: donePage,
          matching: find.text(w('charge.new_sale')),
        ),
      );
      await _settle(tester);
      expect(donePage, findsNothing);
      expect(tester.getRect(find.byType(MenuGrid)), menu);
    });

    for (final layout in SellLayout.values) {
      testWidgets('Charge has no Pickup / Dine in; a dine-in cart charges '
          'as dine-in · ${layout.name} · $lang', (tester) async {
        final bridge = _FakeBridge(rtl: ar);
        await _mount(
          tester,
          screen: const TakeawaySellScreen(),
          size: _ipad,
          bridge: bridge,
          layout: layout,
        );
        // The cart owns the choice.
        final mode = find.byKey(const ValueKey('cart-service-mode'));
        expect(mode, findsOneWidget);
        await tester.tap(
          find.descendant(of: mode, matching: find.text(w('charge.dine_in'))),
        );
        await _settle(tester);

        await tester.tap(inCart(find.text(w('sell.charge'))).last);
        await _settle(tester);
        expect(find.byType(ChargeSheet), findsOneWidget);
        expect(inCharge(find.text(w('charge.dine_in'))), findsNothing);
        expect(inCharge(find.text(w('charge.pickup'))), findsNothing);
        await _capture(tester, 'charge-no-service-mode-${layout.name}-$lang');

        await tester.tap(inCharge(find.text(w('order.exact'))).first);
        await _settle(tester);
        expect(bridge.checkedOut, isNotNull);
        expect(bridge.checkedOut!.dineIn, isTrue);
      });
    }

    testWidgets('a pickup cart (the default) charges as pickup · $lang', (
      tester,
    ) async {
      final bridge = _FakeBridge(rtl: ar);
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
        layout: SellLayout.fast,
      );
      await chargeExact(tester, ar: ar);
      expect(bridge.checkedOut, isNotNull);
      expect(bridge.checkedOut!.dineIn, isFalse);
    });
  }
}

/// One tap (owner, 2026-09-27): a combo with nothing to choose (the core's
/// call) goes straight into the cart from its tile, in the standard layout
/// and in Fast mode alike; a combo with any choice still opens its sheet.
void _oneTapComboMain() {
  Finder inMenu(Finder f) =>
      find.descendant(of: find.byType(MenuGrid), matching: f);

  Future<void> toTheCombo(WidgetTester tester, SellLayout layout) async {
    // Fast mode opens on the category boxes: into Food, where the combo is.
    if (layout == SellLayout.fast) {
      await tester.tap(find.byKey(const ValueKey('category-box-food')));
      await _settle(tester);
    }
    // Under the category headings the last block is a scroll away.
    await _scrollMenuTo(tester, inMenu(find.text('Lunch deal')));
  }

  for (final layout in SellLayout.values) {
    testWidgets('a fixed bundle adds in one tap (${layout.name})', (
      tester,
    ) async {
      final bridge = _FakeBridge()
        ..withCombo = true
        ..comboOneTap = true;
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
        layout: layout,
      );
      final before = bridge.carts[null]!.length;
      await toTheCombo(tester, layout);
      await tester.tap(inMenu(find.text('Lunch deal')));
      await _settle(tester);
      expect(bridge.oneTapAsked, ['lunch']);
      expect(find.byType(ComboSheet), findsNothing, reason: 'no sheet');
      final cart = bridge.carts[null]!;
      expect(cart.length, before + 1);
      final combo = cart.where((l) => l.kind == 'combo').single;
      expect((combo.itemId, combo.qty), ('lunch', 1));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'a combo with a choice still opens the sheet (${layout.name})',
      (tester) async {
        final bridge = _FakeBridge()..withCombo = true;
        await _mount(
          tester,
          screen: const TakeawaySellScreen(),
          size: _ipad,
          bridge: bridge,
          layout: layout,
        );
        await toTheCombo(tester, layout);
        await tester.tap(inMenu(find.text('Lunch deal')));
        await _settle(tester);
        expect(bridge.oneTapAsked, ['lunch']);
        expect(find.byType(ComboSheet), findsOneWidget);
        expect(
          bridge.carts[null]!.where((l) => l.kind == 'combo'),
          isEmpty,
          reason: 'nothing added until the sheet saves',
        );
      },
    );
  }
}

/// Owner, 2026-10-08: an item sold in several sizes never lands at a default
/// one. A tile tap opens its sheet with no size chosen, and Add waits for the
/// teller's pick, in either layout.
void _sizesMain() {
  for (final layout in SellLayout.values) {
    testWidgets('a tap opens the sheet with no size; Add waits '
        '(${layout.name})', (tester) async {
      final bridge = _FakeBridge();
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
        layout: layout,
      );
      if (layout == SellLayout.fast) {
        await tester.tap(find.byKey(const ValueKey('category-box-hot')));
        await _settle(tester);
      }
      final before = bridge.carts[null]!.length;
      await tester.tap(
        find.descendant(
          of: find.byType(MenuGrid),
          matching: find.text('Mocha'),
        ),
      );
      await _settle(tester);

      final sheet = find.byType(ItemDetailSheet);
      expect(sheet, findsOneWidget, reason: 'never a one-tap add');
      Finder inFooter(String text) => find.descendant(
        of: find.byType(ItemSheetFooter),
        matching: find.text(text),
      );
      final add = inFooter(coreWord('order.add_to_cart'));
      expect(add, findsNothing);
      expect(
        inFooter(
          '${coreWord('order.select_prefix')} ${coreWord('order.size')}',
        ),
        findsOneWidget,
      );

      await tester.tap(
        find.descendant(of: sheet, matching: find.text('Small')).first,
      );
      await _settle(tester);
      expect(add, findsOneWidget);
      await tester.tap(add);
      await _settle(tester);
      expect(bridge.carts[null]!.skip(before).single.itemId, 'mocha');
      expect(bridge.addedSizes, ['Small']);
      expect(tester.takeException(), isNull);
    });
  }
}

/// The parked orders as the cart draws them: the strip's chips, or the
/// folded list's rows where the cart cannot name every chip.
List<HeldOrderTab> _parkedTabs(WidgetTester tester) {
  final strip = find.byType(HeldOrdersStrip);
  if (strip.evaluate().isNotEmpty) {
    return tester.widget<HeldOrdersStrip>(strip.first).tabs;
  }
  return tester
      .widget<ParkedFoldButton>(find.byType(ParkedFoldButton).first)
      .tabs;
}
