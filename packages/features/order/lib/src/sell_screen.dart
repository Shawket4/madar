// Sell — the counter screen and, when entered from a table or a bill, the
// round builder. The header says which.
//
// The one big saving in the redesign lives here: QUICK-ADD. A tap on a tile
// adds one; the item sheet opens only when the item has a required choice
// (more than one size, or a modifier group that must be answered), on a
// long-press, or to edit a line. A counter sale is tile → Charge → Exact.
//
// On an iPad the cart is a column beside the catalog; on a phone it is a bar
// at the bottom whose ▲ opens it as a sheet. Both draw `SellCart`.
//
// THE PANEL (every tablet, both layouts; owner, 2026-12-03): the menu sits in a
// panel that hosts the screen's sheets (`MadarPanelHost`). An item's choices,
// a combo, Charge, a note: each replaces the menu in place, beside a cart
// that stays in view, and gives the menu back when it closes. No drawer over
// the window. The sheets are the same widgets with the same rules; only
// where they are drawn changes. Standard used to open them as a drawer.
//
// A tablet too narrow for both (`Responsive.sellSplitFits`: a 600-wide
// window leaves the panel 211 beside the rail and the cart) sells the way a
// phone does: the cart behind a bar, sheets as sheets.
//
// The two layouts (a per-till setting, `sellLayoutProvider`, tablets only)
// differ in what the menu looks like and where the cart sits:
//   STANDARD: the menu first, every item on show under its category tabs,
//             the cart at the end.
//   FAST:     the cart first, the menu at the end as category boxes (the
//             first pick is a category), and a line tapped in the cart opens
//             to edit.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:feature_order/src/cart_anchor.dart';
import 'package:feature_order/src/combo_sheet.dart';
import 'package:feature_order/src/floor_list.dart' show groupBillByRound;
import 'package:feature_order/src/item_detail_sheet.dart';
import 'package:feature_order/src/menu_sections.dart';
import 'package:feature_order/src/order_providers.dart';
import 'package:feature_order/src/phone_order.dart';
import 'package:feature_order/src/sale_on_screen.dart';
import 'package:feature_order/src/sell_cart.dart';
import 'package:feature_order/src/table_clear_prompt.dart';
import 'package:feature_order/src/widgets.dart';
import 'package:feature_order/src/words.dart';
import 'package:feature_settings/feature_settings.dart';
import 'package:feature_till/feature_till.dart' show TillSyncStrip;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

// Combined categories (a POS-only selling shortcut): the headed item page.
part 'sell_combined.dart';

/// Tile geometry — a VERTICAL card: the picture on top, the name and the
/// price under it, full width.
///
/// The card it replaces was horizontal: a square photo the card's height,
/// flush to the leading edge, and the text squeezed into what was left. On an
/// iPad column the photo took ~60% of the card, so "Affogato" broke as
/// "Affogat/o" and the price was crammed beside it. Stacked, the name gets
/// the card's whole width, like the pre-rebuild catalog card and the natives.
///
/// A WIDTH BAND, never a fixed size: the grid picks a column count from the
/// width it is actually handed ([sellGridColumns]) and the height follows the
/// width and the text scale ([sellTileExtent]).
const double kSellTileMinWidth = 150;
const double kSellTileMaxWidth = 210;

/// The compact band — a catalog column narrower than
/// [Responsive.sellGridCompact] on a tablet (the 10.2" iPad in portrait with
/// the cart beside it): three columns of smaller tiles rather than two
/// oversized ones, and every tile still well past a 44pt target.
const double kSellTileMinWidthCompact = 112;
const double kSellTileMaxWidthCompact = 160;

/// The gap between tiles.
const double kSellTileGap = Space.md;

/// The picture's height as a fraction of the card's width (4:3).
const double _kTileImageAspect = 0.75;

/// The text block under the picture, before text scaling: top/bottom padding,
/// two lines of name, the gap, one line of price.
const double _kTileTextPad = Space.sm + 2;
const double _kTileNameSize = 15;
const double _kTileNameLineHeight = 1.25;
const double _kTilePriceSize = 16;
const double _kTileTextBlock =
    _kTileTextPad * 2 +
    _kTileNameSize * _kTileNameLineHeight * 2 +
    Space.xs +
    _kTilePriceSize * 1.3;

/// Columns for a catalog [usable] pixels wide (gutters already removed): as
/// many as fit at the minimum, then one more for as long as the tiles would
/// otherwise grow past the maximum. Both ends matter — a 13" of four 300px
/// cards looks as wrong as a phone of five 70px ones.
///
/// [compact] picks the compact band ([kSellTileMinWidthCompact]) — the
/// caller says so for a tablet's narrow column, never for a phone, whose
/// two wide tiles are the right shape for a thumb.
int sellGridColumns(double usable, {bool compact = false}) {
  final minWidth = compact ? kSellTileMinWidthCompact : kSellTileMinWidth;
  final maxWidth = compact ? kSellTileMaxWidthCompact : kSellTileMaxWidth;
  var columns = math.max(1, (usable / minWidth).floor());
  double widthAt(int n) => (usable - kSellTileGap * (n - 1)) / n;
  while (widthAt(columns) > maxWidth) {
    columns += 1;
  }
  return columns;
}

/// A tile's height for a tile [width] wide under [textScaler].
double sellTileExtent(double width, TextScaler textScaler) =>
    width * _kTileImageAspect +
    textScaler.scale(_kTileTextBlock) +
    // The selected state's 2px border, so choosing a tile never reflows it.
    2;

/// The SELL TAB — the counter's takeaway cart, and only that cart.
///
/// It reads `cartProvider(null)` and nothing else, so a launch, a sign-in, a
/// tab change or a table screen standing on another tab can never make it
/// show a table. [pushed] is the waiter's "+ New bill" at a floorless branch,
/// which opens the same counter cart as a page of its own.
class TakeawaySellScreen extends StatelessWidget {
  const TakeawaySellScreen({this.pushed = false, super.key});

  /// Pushed as a page (pays the top inset) rather than a tab body.
  final bool pushed;

  @override
  Widget build(BuildContext context) =>
      OrderScreen(tableId: null, pushed: pushed);
}

/// Taking an order FOR ONE TABLE — a pushed page with its own back, bound to
/// `cartProvider(tableId)` for its whole life. Same menu, different cart.
class TableOrderScreen extends StatelessWidget {
  const TableOrderScreen({required this.tableId, super.key});

  final String tableId;

  /// While it is in front, this table's cart is the sale on screen (a
  /// customer's tap accepted now goes on it, or on the table's open bill).
  @override
  Widget build(BuildContext context) => SaleOnScreenMarker(
    sale: SaleOnScreen.cart(tableId),
    child: OrderScreen(tableId: tableId, pushed: true),
  );
}

/// The order screen over ONE cart context: the shared [MenuGrid] beside (or
/// above) that context's own cart. Use [TakeawaySellScreen] or
/// [TableOrderScreen].
class OrderScreen extends ConsumerStatefulWidget {
  const OrderScreen({required this.tableId, required this.pushed, super.key});

  /// The context — null = takeaway. Fixed for the life of the screen.
  final String? tableId;

  /// Pushed as a page rather than mounted as a tab body.
  final bool pushed;

  @override
  ConsumerState<OrderScreen> createState() => _OrderScreenState();
}

class _OrderScreenState extends ConsumerState<OrderScreen> {
  final _search = TextEditingController();
  bool _searching = false;

  /// Holds the screen's keys with a hardware keyboard: typing searches,
  /// Enter adds the first match or opens Charge, the arrows walk the cart,
  /// + and − step a line and Delete takes it off. It shows nothing: with no
  /// keyboard attached the screen is as it was.
  final FocusNode _keys = FocusNode(debugLabel: 'sell-keys');
  final FocusNode _searchFocus = FocusNode(debugLabel: 'sell-search');

  /// Whether this screen's tab was the one shown at the last build.
  bool _tabShown = false;

  /// Whether an item needs its sheet, remembered per item. The answer needs
  /// the item's modifier groups from the core, which is a bridge call — once
  /// per item per menu read is plenty; per tap would put a round-trip
  /// between the finger and the cart. Cleared whenever the catalogue changes,
  /// or a synced required pick would keep being skipped by a quick add.
  final _needsSheet = <String, bool>{};

  /// This screen's cart landing pads — its own, so a table's screen never
  /// shares a GlobalKey with the Sell tab mounted underneath it.
  final _anchors = CartAnchors();

  // ── the panel ──────────────────────────────────────────────────────────────

  /// The menu panel's navigator (a tablet): the menu is its first page,
  /// and the sheets this screen opens are pushed over it, in place.
  final _panelNav = GlobalKey<NavigatorState>();

  /// A context UNDER the panel host: sheets opened from here land in the
  /// panel. This State's own context sits above the host its build provides.
  final GlobalKey _hostKey = GlobalKey();

  /// Charge is up in the panel. The cart beside it takes no taps meanwhile:
  /// the modal it replaces kept the cart out of reach under its scrim, and a
  /// line changed while money is being taken would charge the old cart.
  bool _chargingInPanel = false;

  /// What locks the cart is a caller's form, not a charge.
  bool _callInPanel = false;

  /// Whether the cart is a column beside the menu's panel right now: a tablet
  /// whose page has the room for both ([Responsive.sellSplitFits]). Set by
  /// [build] from the page's own width; a phone, and a tablet window too
  /// narrow for the pair, keep the cart behind its bar.
  bool _split = false;

  /// Whether what this screen opens is drawn in the menu's place: wherever
  /// the cart is a column, in both layouts. Elsewhere there is no room beside
  /// the cart's bar, so its sheets stay sheets. Kept while a charge is up in
  /// the panel, so a window resized mid-charge cannot tear the panel (and the
  /// charge in it) away.
  bool get _panel => _chargingInPanel || _split;

  /// Where this screen's sheets open: the panel on a tablet, the window
  /// otherwise.
  BuildContext get _sheetContext =>
      _panel ? (_hostKey.currentContext ?? context) : context;

  String? get _tableId => widget.tableId;

  OrderNotifier get _notifier => ref.read(orderProvider.notifier);
  CartNotifier get _cart => ref.read(cartProvider(_tableId).notifier);

  @override
  void initState() {
    super.initState();
    // A computer's keys, from the keyboard itself (see [madarKeysAreFor]).
    if (madarOnDesktop) HardwareKeyboard.instance.addHandler(_onHardwareKey);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_notifier.ensureInit());
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    _slowTimer?.cancel();
    _search.dispose();
    _keys.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  // ── a hardware keyboard ────────────────────────────────────────────────────

  /// The screen's keys take the focus back (a search closed, the tab shown
  /// again), unless someone is typing in a field.
  void _claimKeys() {
    if (!mounted || madarTyping()) return;
    _keys.requestFocus();
  }

  void _closeSearch() {
    setState(() {
      _searching = false;
      _search.clear();
    });
    _keys.requestFocus();
  }

  /// A character typed with no field focused starts (or carries on) a search.
  void _typeIntoSearch(String char) {
    final text = _search.text + char;
    setState(() {
      _searching = true;
      _search.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _searching) _searchFocus.requestFocus();
    });
  }

  /// Enter in the search: the first item shown goes into the cart (or opens,
  /// when it has a choice to make), and the search closes for the next one.
  void _addFirstMatch() {
    final first = menuItemsMatching(
      ref.read(orderProvider).menuItems,
      query: _search.text,
    ).firstOrNull;
    if (_search.text.trim().isEmpty || first == null) return;
    final box = context.findRenderObject();
    final origin = box is RenderBox && box.hasSize
        ? box.localToGlobal(box.size.topCenter(Offset.zero))
        : Offset.zero;
    _closeSearch();
    unawaited(_onTileTap(first, origin));
  }

  /// The cart's keys: only where the cart is a column beside the menu, so a
  /// line is never changed out of sight.
  KeyEventResult _cartKey(KeyEvent event) {
    final lines = ref.read(cartProvider(_tableId)).lines;
    if (!_split || lines.isEmpty) return KeyEventResult.ignored;
    final selection = ref.read(selectedCartLineProvider(_tableId).notifier);
    final selectedKey = ref.read(selectedCartLineProvider(_tableId));
    final at = lines.indexWhere((l) => l.key == selectedKey);
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      final down = key == LogicalKeyboardKey.arrowDown;
      final next = at < 0
          ? (down ? 0 : lines.length - 1)
          : (at + (down ? 1 : -1)).clamp(0, lines.length - 1);
      selection.selected = lines[next].key;
      return KeyEventResult.handled;
    }
    // With no line picked, + and − mean the line just added (the last one).
    final line = at < 0 ? lines.last : lines[at];
    final plus =
        key == LogicalKeyboardKey.add ||
        key == LogicalKeyboardKey.numpadAdd ||
        event.character == '+' ||
        event.character == '=';
    final minus =
        key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract ||
        event.character == '-';
    if (plus || minus) {
      selection.selected = line.key;
      unawaited(_cart.setQty(line.key, line.qty + (plus ? 1 : -1)));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      // Never a line nobody picked: the first press picks the last one.
      if (at < 0) {
        selection.selected = lines.last.key;
        return KeyEventResult.handled;
      }
      // A held key takes one line off, not the cart.
      if (event is KeyRepeatEvent) return KeyEventResult.handled;
      final after = lines.length == 1
          ? null
          : lines[at == lines.length - 1 ? at - 1 : at + 1].key;
      selection.selected = after;
      unawaited(_cart.swipeRemove(line));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// A key, from the keyboard itself: taken (true) when the screen used it.
  bool _onHardwareKey(KeyEvent event) =>
      _onKey(event) == KeyEventResult.handled;

  KeyEventResult _onKey(KeyEvent event) {
    // A computer only (Windows, Linux, macOS): a tablet keeps its touch
    // behaviour, a keyboard clipped onto it included.
    if (!mounted || event is KeyUpEvent) return KeyEventResult.ignored;
    // Only the screen in front answers: never under a sheet or a dialog, nor
    // from a tab behind another. Charge up in the panel, or a sheet in it,
    // has the keys meanwhile.
    if (!madarKeysAreFor(context, _keys) ||
        _chargingInPanel ||
        (_tableId == null && ref.read(phoneOrderProvider).placing) ||
        (_panelNav.currentState?.canPop() ?? false)) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      if (_searching) {
        _closeSearch();
        return KeyEventResult.handled;
      }
      if (ref.read(selectedCartLineProvider(_tableId)) != null) {
        ref.read(selectedCartLineProvider(_tableId).notifier).selected = null;
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    // A field has the keyboard: its keys are its own (the search's Enter is
    // its `onSubmitted`).
    if (madarTyping()) return KeyEventResult.ignored;
    final pressed = HardwareKeyboard.instance;
    if (pressed.isControlPressed ||
        pressed.isMetaPressed ||
        pressed.isAltPressed) {
      return KeyEventResult.ignored;
    }
    if (madarIsEnter(event) || key == LogicalKeyboardKey.f9) {
      // Never twice from a held key.
      if (event is! KeyRepeatEvent) unawaited(_terminal());
      return KeyEventResult.handled;
    }
    final cart = _cartKey(event);
    if (cart == KeyEventResult.handled) return cart;
    // Anything printable is a search: letters and digits in any script.
    final char = event.character;
    if (char != null &&
        char.length == 1 &&
        char.trim().isNotEmpty &&
        char.codeUnitAt(0) >= 0x20 &&
        char != '+' &&
        char != '-' &&
        char != '=') {
      _typeIntoSearch(char);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ── quick-add ──────────────────────────────────────────────────────────────

  /// The rule: a sheet iff the item has a modifier group that is required
  /// (or wants at least one pick), or sells in more than one size: the teller
  /// picks the size (owner, 2026-10-08; it used to land at its base size).
  /// Everything else is one tap.
  ///
  /// Null when the options could not be read: nothing is added then (the
  /// notifier says why), and nothing is remembered, so the next tap asks
  /// again. A failed read used to count as "no options" and put an item with
  /// a required pick straight into the cart.
  Future<bool?> _itemNeedsSheet(MenuItemView item) async {
    final known = _needsSheet[item.id];
    if (known != null) return known;
    if (sizeMustBePicked(item)) return _needsSheet[item.id] = true;
    final groups = await _notifier.tryLoadItemModifierGroups(item.id);
    if (groups == null) return null;
    final needs = groups.any((g) => g.isRequired || g.minSelections > 0);
    _needsSheet[item.id] = needs;
    return needs;
  }

  /// A tile tap, a line edit or Charge already on its way. A second tap
  /// while one is opening used to stack two sheets (or two drawers).
  bool _opening = false;

  /// The tap holding [_opening] has outlasted a double tap.
  bool _openingSlow = false;
  Timer? _slowTimer;

  /// A second tap this soon after the first is a double tap: dropped without
  /// a word, the first one's result is about to show. Later than this, the
  /// teller is waiting on something slow (a round on its way to the kitchen)
  /// and is TOLD so — a tap is never answered with nothing.
  static const _doubleTap = Duration(milliseconds: 1500);

  /// Run [op] for one tap, once at a time. Whatever goes wrong in it is said
  /// on the toast — the core's sentence for a refusal, else [failed] — and
  /// never dies quietly in an unawaited future (T2 B3: a tap on the menu
  /// that did nothing at all).
  Future<void> _once(
    Future<void> Function() op, {
    String Function()? failed,
  }) async {
    if (_opening) {
      if (_openingSlow) {
        _notifier.showToast(
          ref.read(bridgeProvider).tr(key: 'order.still_busy'),
          icon: 'clock',
        );
      }
      return;
    }
    _opening = true;
    _slowTimer = Timer(_doubleTap, () => _openingSlow = true);
    try {
      await _saying(op, failed: failed);
    } finally {
      _slowTimer?.cancel();
      _slowTimer = null;
      _openingSlow = false;
      if (mounted) _opening = false;
    }
  }

  /// [op], with any failure said on the toast rather than lost: a refusal in
  /// the core's words, anything else as [failed] (or the generic sentence).
  /// The unexpected ones are still reported, as an uncaught error would be.
  Future<void> _saying(
    Future<void> Function() op, {
    String Function()? failed,
  }) async {
    try {
      await op();
    } on MadarError catch (e) {
      if (mounted) {
        _notifier.showToast(
          ref.read(bridgeProvider).humanMessage(e),
          tone: ChipTone.danger,
          icon: 'xmark.circle',
        );
      }
    } on Object catch (e, st) {
      if (mounted) {
        _notifier.showToast(
          failed?.call() ?? ref.read(bridgeProvider).tr(key: 'err.generic'),
          tone: ChipTone.danger,
          icon: 'xmark.circle',
        );
      }
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: e,
          stack: st,
          library: 'feature_order',
          context: ErrorDescription('while answering a tap on the Sell screen'),
        ),
      );
    }
  }

  /// "Couldn't add Latte. Try again." / "Couldn't open Latte. Try again."
  String _failedOn(String key, String name) =>
      ref.read(bridgeProvider).tr(key: key).replaceAll('{item}', name);

  Future<void> _onTileTap(MenuItemView item, Offset origin) =>
      _once(failed: () => _failedOn('order.add_failed', item.name), () async {
        // A combo opens its sheet: its slots are the choice to make. One with
        // nothing to choose (a fixed bundle) goes straight into the cart, as
        // the sheet's Add would put it (owner, 2026-09-27); the core decides.
        if (!kEdition && item.kind == 'combo') {
          final draft = ref
              .read(bridgeProvider)
              .comboOneTapDraft(itemId: item.id);
          if (draft != null) {
            final added = await _cart.saveCombo(
              comboId: item.id,
              picks: draft.picks,
              qty: draft.qty,
              notes: draft.notes,
            );
            if (added && mounted) _flyToCart(origin);
            return;
          }
          await _openComboSheet(item.id);
          return;
        }
        final needs = await _itemNeedsSheet(item);
        if (needs == null || !mounted) return;
        if (needs) {
          await _openItemSheet(item);
          return;
        }
        await _quickAdd(item);
        if (!mounted) return;
        _flyToCart(origin);
      });

  /// A long press: the item's sheet, whatever its options — its failures
  /// said like a tap's.
  Future<void> _onTileLongPress(MenuItemView item) => _saying(
    failed: () => _failedOn('order.add_failed', item.name),
    () => _openItemSheet(item),
  );

  /// The quick-add path skips the sheet, but a recipe's base modifier — full
  /// -fat milk under a latte — must still land on the line. `addConfigured`
  /// is what carries an addon selection, so an item with a default rides the
  /// exact same commit path a manual pick gets in [ItemDetailSheet]; plain
  /// items keep the cheaper `add`.
  Future<void> _quickAdd(MenuItemView item) {
    final milk = item.defaultMilkAddonId;
    final size = baseSizeLabel(item);
    if (milk == null && size == null) return _cart.add(item);
    return _cart.addConfigured(
      itemId: item.id,
      addons: [if (milk != null) AddonSelection(addonItemId: milk, qty: 1)],
      optionalIds: const [],
      qty: 1,
      sizeLabel: size,
    );
  }

  /// The dot arcing into THIS screen's cart anchor from the tapped tile.
  void _flyToCart(Offset origin) {
    // `_anchors` directly, NOT `CartAnchors.maybeOf(context)`: this State's
    // context sits ABOVE the `CartAnchorScope` its own build() provides.
    unawaited(_anchors.fly(origin));
  }

  Future<void> _openItemSheet(MenuItemView item, {CartLineView? edit}) async {
    if (!kEdition && item.kind == 'combo') {
      await _openComboSheet(item.id);
      return;
    }
    final addons = await _notifier.loadItemAddons(item.id);
    final groups = await _notifier.loadItemModifierGroups(item.id);
    if (!mounted) return;
    // The sheet closes with a combo draft when the teller chose "Make it a
    // meal": the combo sheet takes over from there, on that draft.
    final pending = showMadarSheet<Object?>(
      _sheetContext,
      size: SheetSize.hug,
      builder: (_) => CartAnchorScope(
        anchors: _anchors,
        child: ItemDetailSheet(
          item: item,
          addons: addons,
          groups: groups,
          editLine: edit,
          tableId: _tableId,
        ),
      ),
    );
    // In the panel the choices stay up beside a cart that is still
    // in reach: the tap is done once they are shown, so the next tile or
    // line tap is taken (and replaces them) instead of waiting behind them.
    if (_panel) {
      unawaited(pending.then(_afterItemSheet));
      return;
    }
    await _afterItemSheet(await pending);
  }

  Future<void> _afterItemSheet(Object? result) async {
    if (!kEdition && result is ComboDraft && mounted) {
      await _openComboSheet(result.comboId, draft: result);
    }
  }

  /// The combo sheet: a fresh combo, or [draft] (a combo line to edit, or a
  /// meal made from an item).
  Future<void> _openComboSheet(String comboId, {ComboDraft? draft}) async {
    if (kEdition) return;
    final shown = showComboSheet(
      _sheetContext,
      ref,
      comboId: comboId,
      tableId: _tableId,
      draft: draft,
      anchors: _anchors,
    );
    // In the panel: shown is done (see [_openItemSheet]).
    if (_panel) {
      unawaited(shown);
      return;
    }
    await shown;
  }

  Future<void> _editLine(CartLineView line) =>
      _once(failed: () => _failedOn('order.edit_failed', line.name), () async {
        if (!kEdition && line.kind == 'combo') {
          // A refusal (the line is gone) is the core's sentence, on the toast.
          final draft = await ref
              .read(bridgeProvider)
              .cartComboDraft(tableId: _tableId, lineKey: line.key);
          if (!mounted) return;
          await _openComboSheet(line.itemId, draft: draft);
          return;
        }
        final item = ref.read(orderProvider).menuItemById(line.itemId);
        if (item == null) {
          // Off the menu since it was added: say so, never a dead tap.
          _notifier.showToast(
            _failedOn('order.edit_failed', line.name),
            tone: ChipTone.warning,
            icon: 'exclamationmark.triangle',
          );
          return;
        }
        await _openItemSheet(item, edit: line);
      });

  // ── terminal ───────────────────────────────────────────────────────────────

  /// Charge this cart through the tender drawer, or fire its round — once
  /// per tap: a double tap opened two drawers over one cart.
  Future<void> _terminal() => _once(_terminalOnce);

  Future<void> _terminalOnce() async {
    final state = ref.read(orderProvider);
    final cart = ref.read(cartProvider(_tableId));
    final cta = sellCtaFor(
      state,
      cart,
      ref.read(bridgeProvider),
      tillOpen: ref.read(shellProvider).tillOpen,
      hasCaller: _tableId == null && ref.read(phoneDraftProvider) != null,
    );
    if (!cta.enabled) return;
    if (cta.placesOrder) {
      await _showPhoneOrder();
      return;
    }
    if (cta.sendsToKitchen) {
      // A round on this cart's bill, or its first round. The covers picked
      // at seating and the booking ride along from the cart's own meta.
      await _cart.fireOrAddRound();
      return;
    }
    // Captured BEFORE the drawer: settling clears the cart (and with it the
    // draft identity) — this is the parked order the sale completes.
    final settledDraftId = cart.draftId;
    // The customer as the core keeps it with the cart: this screen's copy of
    // the meta can be stale or not loaded yet, and a sale opened without the
    // customer earns them no points.
    var customerId = cart.meta.customerId;
    try {
      customerId = (await ref.read(bridgeProvider).cartMeta(tableId: _tableId))
          .customerId;
    } on Object {
      // Keep the copy's.
    }
    if (!mounted) return;
    final inPanel = _panel;
    if (inPanel) setState(() => _chargingInPanel = true);
    final ChargeOutcome? outcome;
    try {
      outcome = await showCharge(
        _sheetContext,
        ChargeTarget.cart(tableId: _tableId, customerId: customerId),
        // "Not printed — no printer ›" on the Done card lands on the printer
        // sheet, not on a dead end.
        onPrinterSettings: () => unawaited(showPrinterSheet(context)),
      );
    } finally {
      if (inPanel && mounted) setState(() => _chargingInPanel = false);
    }
    if (!mounted) return;
    if (outcome != null) {
      await _cart.onOrderSettled(settledDraftId);
      return;
    }
    // Closed without taking money: the cart is as it was, but the drawer
    // may have applied a discount to it on the way.
    await _cart.load();
  }

  /// The caller's form, in the menu's place where the cart is a column. The
  /// cart beside it takes no taps meanwhile, as for a charge.
  Future<void> _showPhoneOrder({bool newCall = false}) async {
    final inPanel = _panel;
    if (inPanel) setState(() => _chargingInPanel = _callInPanel = true);
    try {
      await showPhoneOrderForm(_sheetContext, newCall: newCall);
    } finally {
      if (inPanel && mounted) {
        setState(() => _chargingInPanel = _callInPanel = false);
      }
    }
  }

  void _openPhoneOrder({bool newCall = false}) =>
      unawaited(_once(() => _showPhoneOrder(newCall: newCall)));

  Future<void> _openCartSheet() async {
    await showMadarSheet<void>(
      context,
      size: SheetSize.large,
      // The cart paints the page ground; the handle strip must match it.
      tone: MadarSheetTone.ground,
      builder: (sheetContext) => CartAnchorScope(
        anchors: _anchors,
        child: SellCart(
          tableId: _tableId,
          onTerminal: () {
            // Not maybePop: Charge is pushed in this same tick, and maybePop
            // drops its pop when that happens (the cart sheet stayed up
            // under Charge). See MadarSheet.close.
            MadarSheet.close<void>(sheetContext);
            unawaited(_terminal());
          },
          onEditLine: (line) => unawaited(_editLine(line)),
          onCaller: () {
            MadarSheet.close<void>(sheetContext);
            _openPhoneOrder();
          },
          onClose: () => Navigator.of(sheetContext).maybePop(),
        ),
      ),
    );
  }

  // ── build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    listenForTableClear(context, ref);
    // Back to where the round came from once it is in — only when this
    // screen was PUSHED (from a table, from a bill). As a tab it stays.
    ref
      ..listen(cartProvider(_tableId).select((c) => c.firedSeq), (prev, next) {
        if (prev == null || next == prev || !widget.pushed) return;
        if (Navigator.of(context).canPop()) Navigator.of(context).pop();
      })
      ..listen(ticketTickProvider, (_, _) {
        unawaited(_notifier.loadOpenTickets());
      })
      // A sync (manual or a background pull) changed the catalogue: re-read the
      // menu so paths the sync just cached (step animations, photos) reach the
      // item sheet, and forget which items needed a sheet — a synced required
      // pick (say, a bread) must open the sheet on the very next tap.
      ..listen(catalogTickProvider, (_, _) {
        _needsSheet.clear();
        unawaited(_notifier.loadCatalog());
      })
      // Any new menu read (sync, language, re-init) invalidates the answers too.
      ..listen(orderProvider.select((s) => s.menuItems), (_, _) {
        _needsSheet.clear();
      })
      ..listen(localeProvider.select((s) => s.locale), (_, _) {
        unawaited(_notifier.loadCatalog());
      });

    // Back on this tab: the keys come back with it (another tab's field
    // may have held the focus meanwhile).
    final tabShown = MadarPages.watchTabShown(context);
    if (tabShown && !_tabShown) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _claimKeys());
    }
    _tabShown = tabShown;

    final layout = MadarLayout.of(context);
    final wantsFast = ref.watch(sellLayoutProvider) == SellLayout.fast;
    final order = ref.watch(orderProvider);
    final cart = ref.watch(cartProvider(_tableId));
    final dineIn = ref.watch(dineInProvider(_tableId));
    final counter =
        !order.isWaiter && _tableId == null && cartTicket(order, cart) == null;
    final drafts = order.drafts.length;
    // Until the server answers, the counter's cart is the caller's order as it
    // was sent: anything added to it now would be on neither.
    final placing =
        counter && ref.watch(phoneOrderProvider.select((s) => s.placing));
    // 340 with the width to spare, 300 on a portrait or small tablet: the
    // catalog keeps three columns.
    final cartWidth = MadarRoom.of(context).cartColumnWidth;
    final sideInsets = MediaQuery.paddingOf(context).horizontal;

    // The page's OWN width decides whether the cart sits beside the menu:
    // the window less the rail, which `MadarLayout` cannot see.
    return LayoutBuilder(
      builder: (context, page) {
        final split =
            layout.isTablet &&
            Responsive.sellSplitFits(
              page.maxWidth - sideInsets,
              cartColumn: cartWidth,
            );
        _split = split;
        final panel = _chargingInPanel || split;
        // Fast: the cart first, the menu as category boxes, a tapped line
        // opening to edit. Only where the cart is a column.
        final fast = split && wantsFast;
        final header = orderHeaderFor(
          bridge,
          order,
          cart,
          dineIn: dineIn,
          // The cart column carries its own Pickup / Dine in; behind the bar
          // the cart is a sheet, and the title is the only place the mode
          // shows until it opens.
          cartShowsMode: split,
          hasCaller: counter && ref.watch(phoneDraftProvider) != null,
        );
        // A place for the focus to rest in this screen (a search closed);
        // the keys themselves come from the keyboard ([_onHardwareKey]).
        return Focus(
          focusNode: _keys,
          autofocus: true,
          child: AbsorbPointer(
            absorbing: placing,
            child: _page(
              context,
              bridge: bridge,
              header: header,
              split: split,
              panel: panel,
              fast: fast,
              counter: counter,
              drafts: drafts,
              cartWidth: cartWidth,
            ),
          ),
        );
      },
    );
  }

  Widget _page(
    BuildContext context, {
    required MadarBridge bridge,
    required ({String title, String? subtitle}) header,
    required bool split,
    required bool panel,
    required bool fast,
    required bool counter,
    required int drafts,
    required double cartWidth,
  }) {
    final searchTile = MadarKeyHint(
      keys: 'A–Z',
      child: MadarGlyphTile(
        glyph: _searching ? MadarGlyph.close : MadarGlyph.search,
        semanticLabel: bridge.tr(key: 'order.search'),
        onTap: () {
          if (_searching) {
            _closeSearch();
          } else {
            setState(() => _searching = true);
          }
        },
      ),
    );
    // The Sell tab beside its cart column has no page title (the cart
    // carries Pickup / Dine in), so its header held only the search button:
    // a ~72-point band across the whole width, the cart column pushed down
    // under it, and while searching the field under that, until a 1366 x 768
    // laptop's window at 125% cut Charge off at the foot (owner, 2026-12-09).
    // There, search sits at the top of the menu column instead, beside the
    // orders waiting to be handed over, and the cart starts at the top.
    final compact = panel && header.title.isEmpty && !widget.pushed;
    final phoneTile = !kEdition && counter && ref.watch(phoneOrdersOnProvider)
        ? PhoneTile(onTap: () => _openPhoneOrder(newCall: true))
        : null;
    final headerActions = <Widget>[
      ?phoneTile,
      searchTile,
      // Behind its bar the cart (and its parked strip) is a sheet, so this
      // is that sheet's door — only with something parked.
      if (counter && !split && drafts > 0)
        MadarButton(
          label: '$drafts',
          tooltip: orderWord(bridge, 'sell.parked'),
          // Parking's own glyph, as on Park and the strip (the bag is Pickup).
          glyph: MadarGlyph.pause,
          variant: MadarButtonVariant.secondary,
          size: MadarButtonSize.compact,
          onTap: () => unawaited(_openCartSheet()),
        ),
    ];
    final searchField = MadarField(
      controller: _search,
      placeholder: bridge.tr(key: 'order.search'),
      kind: MadarFieldKind.search,
      glyph: MadarGlyph.search,
      autofocus: true,
      focusNode: _searchFocus,
      // The first letter was typed before the field had the focus:
      // selecting it would let the second one replace it.
      selectAllOnFocus: false,
      onChanged: (_) => setState(() {}),
      // A computer's Enter. On a tablet the on-screen keyboard's own
      // search key must not put an item in the cart.
      onSubmitted: madarOnDesktop ? (_) => _addFirstMatch() : null,
    );
    final headerBelow = _searching
        ? searchField
        // The sync opening a till started, for its first minute: one line,
        // never in the way of selling.
        : const TillSyncStrip(headerOnly: true);

    final grid = MenuGrid(
      tableId: _tableId,
      query: _searching ? _search.text : null,
      onItemTap: (item, origin) => unawaited(_onTileTap(item, origin)),
      onItemLongPress: (item) => unawaited(_onTileLongPress(item)),
      categoryBoxes: fast,
      flowStrip: !compact,
    );
    final catalog = compact
        ? _SellMenuTop(
            searching: _searching,
            phoneTile: phoneTile,
            searchTile: searchTile,
            searchField: searchField,
            grid: grid,
          )
        : grid;

    // As a tab body the shell's top bar above it already paid the top inset;
    // pushed it is the topmost thing and pays the inset itself.
    return CartAnchorScope(
      anchors: _anchors,
      // The flight's own overlay, clipped to this screen: the dot never
      // crosses the shell's top bar, rail or tab bar.
      child: CartFlightLayer(
        overlayKey: _anchors.flightOverlay,
        child: MadarPageScaffold(
          safeTop: widget.pushed,
          width: MadarContentWidth.full,
          bodyInset: false,
          title: compact ? null : header.title,
          subtitle: header.subtitle,
          actions: headerActions,
          below: headerBelow,
          body: SafeArea(
            top: false,
            child: panel
                ? _PanelSellBody(
                    panelNav: _panelNav,
                    hostKey: _hostKey,
                    cartWidth: cartWidth,
                    cartLocked: !kEdition && _callInPanel
                        ? orderWord(bridge, 'phone_order.title')
                        : _chargingInPanel
                        ? orderWord(bridge, 'sell.cart_locked')
                        : null,
                    // Fast: the cart first. Standard: the menu first.
                    cartFirst: fast,
                    backLabel: orderWord(bridge, 'sell.back_to_menu'),
                    catalog: catalog,
                    cart: SellCart(
                      tableId: _tableId,
                      onTerminal: () => unawaited(_terminal()),
                      onEditLine: (line) => unawaited(_editLine(line)),
                      onCaller: _openPhoneOrder,
                      editOnSelect: fast,
                    ),
                  )
                : _BarSellBody(
                    catalog: catalog,
                    bar: SellBar(
                      tableId: _tableId,
                      onOpen: () => unawaited(_openCartSheet()),
                      onTerminal: () => unawaited(_terminal()),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// The menu column's top in the side-by-side layout, where the page has no
/// header (see `compact` in `_page`): the orders waiting to be handed over
/// (or, while searching, the search field) and the search button on one row,
/// then the sync line of a till just opened, then the menu.
class _SellMenuTop extends StatelessWidget {
  const _SellMenuTop({
    required this.searching,
    required this.searchTile,
    required this.searchField,
    required this.grid,
    this.phoneTile,
  });

  final bool searching;

  /// Only where the shop takes phone orders. Gone while searching: the field
  /// needs the row.
  final Widget? phoneTile;
  final Widget searchTile;
  final Widget searchField;
  final Widget grid;

  @override
  Widget build(BuildContext context) {
    final gutter = context.madarLayout.gutter;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          key: const ValueKey('sell-menu-top'),
          padding: EdgeInsetsDirectional.fromSTEB(gutter, Space.md, gutter, 0),
          child: Row(
            spacing: Space.sm,
            children: [
              Expanded(child: searching ? searchField : const FlowStrip()),
              if (!searching) ?phoneTile,
              searchTile,
            ],
          ),
        ),
        if (!searching)
          Padding(
            padding: EdgeInsetsDirectional.symmetric(horizontal: gutter),
            child: const TillSyncStrip(headerOnly: true),
          ),
        Expanded(child: grid),
      ],
    );
  }
}

/// A body shorter than this cannot pin the cart's bar under the menu: the
/// keyboard up while searching on a phone turned sideways leaves it ~16
/// points, and the bar alone is 73.
const double kSellBarPinsAbove = 200;

/// A phone's body (and a tablet's too narrow for the cart column): the menu,
/// and the cart's bar pinned at its foot.
///
/// In a body under [kSellBarPinsAbove] the two scroll as one instead: the
/// menu keeps the height there is, and the bar is under it, a scroll away.
/// Pinned there, the bar overflowed the page.
class _BarSellBody extends StatefulWidget {
  const _BarSellBody({required this.catalog, required this.bar});

  final Widget catalog;
  final Widget bar;

  @override
  State<_BarSellBody> createState() => _BarSellBodyState();
}

class _BarSellBodyState extends State<_BarSellBody> {
  /// The menu keeps its state (the open category, where it is scrolled to)
  /// when the keyboard coming up moves it from one arrangement to the other.
  final GlobalKey _menu = GlobalKey();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final menu = KeyedSubtree(key: _menu, child: widget.catalog);
        if (box.maxHeight < kSellBarPinsAbove) {
          return SingleChildScrollView(
            child: Column(
              children: [
                SizedBox(height: box.maxHeight, child: menu),
                widget.bar,
              ],
            ),
          );
        }
        return Column(
          children: [
            Expanded(child: menu),
            widget.bar,
          ],
        );
      },
    );
  }
}

/// A tablet's body, in both layouts: the cart beside the menu, and the menu in
/// a panel that hosts this screen's sheets in place ([MadarPanelHost]). The
/// cart is on the start edge in Fast mode ([cartFirst]) and at the end in
/// Standard. The
/// menu is the panel's first page; whatever opens over it (an item's
/// choices, a combo, Charge, a note from the cart) is pushed on top and
/// popped back to it.
class _PanelSellBody extends StatelessWidget {
  const _PanelSellBody({
    required this.panelNav,
    required this.hostKey,
    required this.cartWidth,
    required this.cartLocked,
    required this.cartFirst,
    required this.catalog,
    required this.cart,
    required this.backLabel,
  });

  final GlobalKey<NavigatorState> panelNav;

  /// The bar over whatever opens in the panel ("Back to menu").
  final String backLabel;

  /// Keys a context under the host, for the screen's own sheet calls.
  final GlobalKey hostKey;
  final double cartWidth;

  /// Charge or a caller's form is up in the panel, in words: the cart stays in
  /// view but takes no taps. Null: it is live.
  final String? cartLocked;

  /// The cart on the start edge (Fast mode); otherwise the menu comes first.
  final bool cartFirst;
  final Widget catalog;
  final Widget cart;

  @override
  Widget build(BuildContext context) {
    final cartColumn = SizedBox(
      width: cartWidth,
      child: _LockableCart(locked: cartLocked, cart: cart),
    );
    final menuPanel = Expanded(
      child: ClipRect(
        // The system back closes what the panel shows before it ever
        // leaves the screen: the panel's navigator is nested, and the
        // root one would otherwise take the gesture.
        child: NavigatorPopHandler(
          onPopWithResult: (_) => panelNav.currentState?.maybePop(),
          child: Navigator(
            key: panelNav,
            // A page, not an initial route: the menu rebuilds with the
            // screen (search, the cart's badges) under whatever is open.
            pages: [
              MaterialPage<void>(
                key: const ValueKey('sell-menu'),
                child: catalog,
              ),
            ],
            onDidRemovePage: (_) {},
          ),
        ),
      ),
    );
    const divider = VerticalDivider(width: 1, thickness: 1);
    return MadarPanelHost(
      navigatorKey: panelNav,
      backLabel: backLabel,
      child: Row(
        key: hostKey,
        children: cartFirst
            ? [cartColumn, divider, menuPanel]
            : [menuPanel, divider, cartColumn],
      ),
    );
  }
}

/// The cart beside Charge: it stays in view (it is what is being charged)
/// but takes no taps, and SAYS so — a lock line on top and the lines dimmed.
/// A cart that only ignored taps looked live and swallowed them silently
/// (T2, LG4).
class _LockableCart extends ConsumerWidget {
  const _LockableCart({required this.locked, required this.cart});

  /// Why it takes no taps; null when it does.
  final String? locked;
  final Widget cart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (locked case final why?)
          Semantics(
            liveRegion: true,
            child: Container(
              key: const ValueKey('cart-locked'),
              color: colors.surfaceAlt,
              padding: const EdgeInsetsDirectional.symmetric(
                horizontal: Space.lg,
                vertical: Space.md,
              ),
              child: Row(
                spacing: Space.sm,
                children: [
                  MadarIcon(
                    'lock',
                    tint: colors.textSecondary,
                    size: IconSize.sm,
                  ),
                  Expanded(
                    child: Text(
                      why,
                      style: MadarType.bodySm.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        Expanded(
          child: AbsorbPointer(
            absorbing: locked != null,
            child: Opacity(opacity: locked != null ? 0.5 : 1, child: cart),
          ),
        ),
      ],
    );
  }
}

/// The page header over one cart: "Takeaway" at the counter; "T5 · 4 guests"
/// with the round under it for a table; "New bill · Sara" for a waiter's
/// table-less bill.
///
/// A counter cart says what the cart's toggle says: "Pickup" or "Dine in" —
/// but only where the toggle is not in view ([cartShowsMode] false, a phone).
/// Beside the cart column the title was the toggle's twin, so it is left
/// empty: the header row stays for its actions (search, the sync strip).
/// A table's name, a bill's guest and a waiter's "New bill" always stay.
({String title, String? subtitle}) orderHeaderFor(
  MadarBridge bridge,
  OrderState s,
  CartState c, {
  bool dineIn = false,
  bool cartShowsMode = false,
  bool hasCaller = false,
}) {
  final ticket = cartTicket(s, c);
  final label = cartTableLabel(s, c);
  final round = ticket == null ? 1 : groupBillByRound(ticket.lines).length + 1;
  final roundWord = '${bridge.tr(key: 'tables.round')} $round';
  if (label != null) {
    final guests = cartGuests(s, c);
    return (
      title: guests == null
          ? label
          : '$label · $guests ${bridge.tr(key: 'tables.guests')}',
      subtitle: roundWord,
    );
  }
  if (ticket != null) {
    final who = ticket.customerName ?? ticket.ticketRef ?? '';
    return (title: who, subtitle: roundWord);
  }
  if (s.isWaiter) {
    final name = c.name;
    return (
      title: name == null
          ? orderWord(bridge, 'bills.new_bill')
          : '${orderWord(bridge, 'bills.new_bill')} · $name',
      subtitle: null,
    );
  }
  if (cartShowsMode) return (title: '', subtitle: null);
  if (!kEdition && hasCaller) {
    return (title: orderWord(bridge, 'phone_order.title'), subtitle: null);
  }
  return (
    title: dineIn
        ? bridge.tr(key: 'charge.dine_in')
        : orderWord(bridge, 'sell.takeaway'),
    subtitle: null,
  );
}

/// The menu both order screens share: category chips over the tile grid,
/// filtered by the chip and the search. The in-cart badges count [tableId]'s
/// cart — the screen's own, never another's.
class MenuGrid extends ConsumerStatefulWidget {
  const MenuGrid({
    required this.tableId,
    required this.onItemTap,
    required this.onItemLongPress,
    this.query,
    this.categoryBoxes = false,
    this.flowStrip = true,
    super.key,
  });

  final String? tableId;

  /// The orders waiting to be handed over, over the menu. Off where the
  /// screen puts the strip beside its search instead ([_SellMenuTop]).
  final bool flowStrip;

  /// Fast mode: the categories as whole boxes that open into their items,
  /// with a back bar over the items, instead of the chip strip over every
  /// item. Search still reaches every item from either.
  final bool categoryBoxes;

  /// The search text while searching (null = not searching: chips shown).
  final String? query;
  final void Function(MenuItemView item, Offset origin) onItemTap;
  final ValueChanged<MenuItemView> onItemLongPress;

  @override
  ConsumerState<MenuGrid> createState() => _MenuGridState();
}

class _MenuGridState extends ConsumerState<MenuGrid> {
  String? _categoryId;

  @override
  Widget build(BuildContext context) {
    final layout = MadarLayout.of(context);
    final searching = widget.query != null;
    final grid = _grid(context, layout, searching: searching);
    if (searching || !widget.flowStrip) return grid;
    // The order flow: orders not handed over yet, over the catalogue in both
    // layouts. No room at all while the branch's switch is off or nothing
    // waits (`FlowStrip`).
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FlowStrip(
          padding: EdgeInsetsDirectional.fromSTEB(
            layout.gutter,
            Space.md,
            layout.gutter,
            0,
          ),
        ),
        Expanded(child: grid),
      ],
    );
  }

  Widget _grid(
    BuildContext context,
    MadarLayout layout, {
    required bool searching,
  }) {
    // The open entry is one the row still holds: a category or a combined
    // category a sync took away is no longer open.
    final open = ref.watch(
      orderProvider.select(
        (s) =>
            s.categoryRow.any((e) => e.id == _categoryId) ||
                (_categoryId == kOtherItems &&
                    otherItems(s.menuItems, s.categories).isNotEmpty)
            ? _categoryId
            : null,
      ),
    );
    // A combined category opens every item of its member categories, under a
    // heading per category, instead of one category's grid.
    final combined = ref.watch(
      orderProvider.select((s) => s.combinedById(open) != null),
    );
    // `headings`: a grid of several categories puts each under its name
    // (menu order); a combined category brings its own.
    Widget items(String? categoryId, String query, {bool headings = false}) =>
        combined && categoryId != null && query.isEmpty
        ? _CombinedCatalog(
            tableId: widget.tableId,
            combinedId: categoryId,
            onItemTap: widget.onItemTap,
            onItemLongPress: widget.onItemLongPress,
          )
        : _Catalog(
            tableId: widget.tableId,
            categoryId: categoryId,
            query: query,
            headings: headings,
            onItemTap: widget.onItemTap,
            onItemLongPress: widget.onItemLongPress,
          );
    if (widget.categoryBoxes && !searching) {
      if (open == null) {
        return _CategoryBoxes(onOpen: (id) => setState(() => _categoryId = id));
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CategoryBar(
            categoryId: open,
            onBack: () => setState(() => _categoryId = null),
          ),
          const MadarHairline(light: true),
          Expanded(child: items(open, '')),
        ],
      );
    }
    // The strip belongs to the catalog's width, not the window's: hung under
    // the page header it ran across the divider and over the cart.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!searching)
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              layout.gutter,
              Space.md,
              layout.gutter,
              0,
            ),
            child: _CategoryChips(
              selected: open,
              onSelect: (id) => setState(() => _categoryId = id),
            ),
          ),
        Expanded(
          child: items(
            searching ? null : open,
            widget.query ?? '',
            headings: !searching,
          ),
        ),
      ],
    );
  }
}

/// All · the category row, as chips in a horizontal strip: the combined
/// categories first, then the categories (the core's order).
class _CategoryChips extends ConsumerWidget {
  const _CategoryChips({required this.selected, required this.onSelect});

  final String? selected;
  final ValueChanged<String?> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final row = ref.watch(orderProvider.select((s) => s.categoryRow));
    final categories = ref.watch(orderProvider.select((s) => s.categories));
    final combined = ref.watch(
      orderProvider.select((s) => s.combinedCategories),
    );
    String label(CategoryRowEntryView e) =>
        (e.kind == kRowCombined
            ? combined.where((c) => c.id == e.id).firstOrNull?.name
            : categories.where((c) => c.id == e.id).firstOrNull?.name) ??
        '';
    return SizedBox(
      height: Metrics.chipHeight,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          MadarChip(
            label: bridge.tr(key: 'order.all'),
            selected: selected == null,
            onTap: () => onSelect(null),
          ),
          for (final e in row) ...[
            const SizedBox(width: Space.sm),
            MadarChip(
              key: ValueKey('${e.kind}-chip-${e.id}'),
              label: label(e),
              selected: selected == e.id,
              onTap: () => onSelect(e.id),
            ),
          ],
        ],
      ),
    );
  }
}

/// Fast mode's front page: every active category as a box — its picture (or
/// its monogram on a wash of its colour), its name, how many items it holds.
/// A tap opens it.
///
/// The picture is the one the SERVER resolved for the category (the shop's
/// pick or upload, the automatic match, one of its items' pictures) as the
/// core found it on this device: the catalogue's art by kind, drawn from the
/// core with no network, or a file already downloaded. A category with no
/// picture, or one whose file is not here yet, is the box it always was.
class _CategoryBoxes extends ConsumerWidget {
  const _CategoryBoxes({required this.onOpen});

  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final notifier = ref.read(orderProvider.notifier);
    final layout = MadarLayout.of(context);
    final loading = ref.watch(orderProvider.select((s) => s.isLoadingCatalog));
    // The row in the core's order: a combined category (one box that opens
    // the items of several categories) first, then every category that is on.
    final row = ref.watch(orderProvider.select((s) => s.categoryRow));
    final categories = ref.watch(orderProvider.select((s) => s.categories));
    final combined = ref.watch(
      orderProvider.select((s) => s.combinedCategories),
    );
    final items = ref.watch(orderProvider.select((s) => s.menuItems));
    final others = otherItems(items, categories);
    if (!loading && row.isEmpty && others.isEmpty) {
      return const _NoMenu();
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final itemsWord = bridge.tr(key: 'order.items');
    return GridView.builder(
      key: const PageStorageKey('sell-category-boxes'),
      padding: EdgeInsetsDirectional.all(layout.gutter),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: kCategoryBoxMaxWidth,
        mainAxisExtent:
            kCategoryBoxHeight *
            MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.4),
        mainAxisSpacing: kSellTileGap,
        crossAxisSpacing: kSellTileGap,
      ),
      itemCount: row.length + (others.isEmpty ? 0 : 1),
      itemBuilder: (context, i) {
        if (i == row.length) {
          final name = orderWord(bridge, 'sell.other_items');
          return _CategoryBox(
            key: const ValueKey('category-box-$kOtherItems'),
            name: name,
            count: '${others.length} $itemsWord',
            accent: hexColor(notifier.categoryStyle(name, dark: dark).accent),
            onTap: () => onOpen(kOtherItems),
          );
        }
        final entry = row[i];
        if (entry.kind == kRowCombined) {
          final k = combined.where((c) => c.id == entry.id).firstOrNull;
          if (k == null) return const SizedBox.shrink();
          final kind = k.imageCatalogKey;
          return _CategoryBox(
            key: ValueKey('combined-box-${k.id}'),
            name: k.name,
            count: '${k.itemCount} $itemsWord',
            accent: hexColor(notifier.categoryStyle(k.name, dark: dark).accent),
            art: kind == null ? null : notifier.categoryArt(kind),
            imagePath: k.localImagePath,
            onTap: () => onOpen(k.id),
          );
        }
        final c = categories.where((c) => c.id == entry.id).firstOrNull;
        if (c == null) return const SizedBox.shrink();
        final count = items
            .where((it) => it.isActive && it.categoryId == c.id)
            .length;
        final kind = c.imageCatalogKey;
        return _CategoryBox(
          key: ValueKey('category-box-${c.id}'),
          name: c.name,
          count: '$count $itemsWord',
          accent: hexColor(notifier.categoryStyle(c.name, dark: dark).accent),
          art: kind == null ? null : notifier.categoryArt(kind),
          imagePath: c.localImagePath,
          onTap: () => onOpen(c.id),
        );
      },
    );
  }
}

/// A category box's widest column and its height: three across a landscape
/// tablet's menu panel, two on a portrait one.
const double kCategoryBoxMaxWidth = 240;
const double kCategoryBoxHeight = 132;

class _CategoryBox extends StatelessWidget {
  const _CategoryBox({
    required this.name,
    required this.count,
    required this.accent,
    required this.onTap,
    this.art,
    this.imagePath,
    super.key,
  });

  final String name;
  final String count;
  final Color accent;
  final VoidCallback onTap;

  /// The catalogue art of the category's kind (SVG text), when its picture
  /// is the catalogue's.
  final String? art;

  /// The file of its picture (the shop's upload, or an item's), when that is
  /// what it shows and the file is on this device.
  final String? imagePath;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final wash = accent.withValues(alpha: dark ? 0.2 : 0.14);
    return Semantics(
      button: true,
      label: '$name, $count',
      excludeSemantics: true,
      child: TactileScale(
        onTap: () {
          MadarHaptics.selection();
          onTap();
        },
        child: Container(
          clipBehavior: Clip.antiAlias,
          padding: const EdgeInsetsDirectional.all(Space.lg),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(Radii.card),
            border: Border.all(color: colors.borderLight),
          ),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // The soft disc bleeding off the top corner, the design's.
              PositionedDirectional(
                top: -64,
                end: -54,
                width: 140,
                height: 140,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: wash,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              LayoutBuilder(
                builder: (context, box) {
                  final nameStyle = MadarType.title.copyWith(
                    color: colors.textPrimary,
                  );
                  final countStyle = MadarType.bodySm.copyWith(
                    color: colors.textSecondary,
                  );
                  // The name takes two lines only where they fit: the square
                  // above gives way to them (see below), but no further than
                  // [_CategoryPicture.minSide]. In the narrowest panel a box
                  // is 130 wide and a two-word name ("مشروبات ساخنة") takes
                  // two lines over a 36 square; past the floor it would keep
                  // one line and its ellipsis instead.
                  double tall(String text, TextStyle style, int lines) {
                    final painter = TextPainter(
                      text: TextSpan(
                        text: text,
                        style: DefaultTextStyle.of(context).style.merge(style),
                      ),
                      textDirection: Directionality.of(context),
                      textScaler: MediaQuery.textScalerOf(context),
                      maxLines: lines,
                    )..layout(maxWidth: box.maxWidth);
                    final height = painter.height;
                    painter.dispose();
                    return height;
                  }

                  final twoLines =
                      _CategoryPicture.minSide +
                          tall(name, nameStyle, 2) +
                          tall(count, countStyle, 1) <=
                      box.maxHeight;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // The square gives way before the words do: a name on
                      // two lines leaves it a few points short of its 44, and
                      // it shrinks to fit rather than push the count out of
                      // the box.
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.topStart,
                          child: _CategoryPicture(
                            name: name,
                            accent: accent,
                            wash: wash,
                            art: art,
                            imagePath: imagePath,
                          ),
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          MadarClippedText(
                            name,
                            maxLines: twoLines ? 2 : 1,
                            overflow: TextOverflow.ellipsis,
                            style: nameStyle,
                          ),
                          Text(count, maxLines: 1, style: countStyle),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The square at the top of a category box: the category's picture, in the
/// place and at the size its monogram has, so a box with a picture and one
/// without are the same box and the name under it never moves.
///
/// Catalogue art is drawn in the category's own colour on its wash. A photo
/// (the shop's upload, an item's picture) fills the square. Anything that
/// fails to draw — a file gone from disk, text that is not a picture — is the
/// monogram, exactly as a category with no picture shows it.
class _CategoryPicture extends StatelessWidget {
  const _CategoryPicture({
    required this.name,
    required this.accent,
    required this.wash,
    this.art,
    this.imagePath,
  });

  final String name;
  final Color accent;
  final Color wash;
  final String? art;
  final String? imagePath;

  /// The square's side: the monogram's, since the first build of the boxes.
  static const double side = 44;

  /// The least the square shrinks to for a name on two lines: under this a
  /// picture stops reading as one, and the name keeps to one line instead.
  static const double minSide = 32;

  @override
  Widget build(BuildContext context) {
    final monogramTile = Container(
      key: const ValueKey('category-monogram'),
      width: side,
      height: side,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: wash,
        borderRadius: BorderRadius.circular(Radii.control),
      ),
      child: Text(
        monogram(name),
        style: MadarType.title.copyWith(
          fontWeight: FontWeight.w700,
          color: accent,
        ),
      ),
    );
    if (art case final svg?) {
      return Container(
        key: const ValueKey('category-art'),
        width: side,
        height: side,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: wash,
          borderRadius: BorderRadius.circular(Radii.control),
        ),
        child: MadarCategoryArt(
          svg: svg,
          color: accent,
          size: 30,
          fallback: Text(
            monogram(name),
            style: MadarType.title.copyWith(
              fontWeight: FontWeight.w700,
              color: accent,
            ),
          ),
        ),
      );
    }
    if (imagePath case final path?) {
      return ClipRRect(
        key: const ValueKey('category-photo'),
        borderRadius: BorderRadius.circular(Radii.control),
        child: SizedBox.square(
          dimension: side,
          child: Image(
            image: ResizeImage(
              FileImage(File(path)),
              width: (side * MediaQuery.devicePixelRatioOf(context)).round(),
            ),
            fit: BoxFit.cover,
            // The picture stands for a name that is written beside it.
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => monogramTile,
          ),
        ),
      );
    }
    return monogramTile;
  }
}

/// Over an open category's items: back to the boxes, and which one is open.
class _CategoryBar extends ConsumerWidget {
  const _CategoryBar({required this.categoryId, required this.onBack});

  final String categoryId;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    final layout = MadarLayout.of(context);
    // A combined category says its own name and how many items it opens.
    final name = ref.watch(
      orderProvider.select(
        (s) =>
            s.combinedById(categoryId)?.name ??
            s.categories.where((c) => c.id == categoryId).firstOrNull?.name ??
            (categoryId == kOtherItems
                ? orderWord(bridge, 'sell.other_items')
                : null),
      ),
    );
    final count = ref.watch(
      orderProvider.select(
        (s) =>
            s.combinedById(categoryId)?.itemCount ??
            (categoryId == kOtherItems
                    ? otherItems(s.menuItems, s.categories)
                    : s.menuItems.where(
                        (i) => i.isActive && i.categoryId == categoryId,
                      ))
                .length,
      ),
    );
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        layout.gutter,
        Space.sm,
        layout.gutter,
        Space.sm,
      ),
      child: Row(
        spacing: Space.md,
        children: [
          MadarGlyphTile(
            key: const ValueKey('category-back'),
            glyph: MadarGlyph.chevronBack,
            semanticLabel: orderWord(bridge, 'sell.back_to_categories'),
            onTap: onBack,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                MadarClippedText(
                  name ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MadarType.h3.copyWith(color: colors.textPrimary),
                ),
                Text(
                  '$count ${bridge.tr(key: 'order.items')}',
                  style: MadarType.bodySm.copyWith(color: colors.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The items the menu shows for a category and a search: active, in the
/// category (null: every one), matching the words typed by name or
/// description, in the menu's order. The grid and the keyboard's "Enter adds
/// the first match" read the same list.
List<MenuItemView> menuItemsMatching(
  List<MenuItemView> items, {
  String? categoryId,
  String query = '',
}) {
  final q = foldForSearch(query);
  return items
      .where(
        (i) =>
            i.isActive &&
            (categoryId == null || i.categoryId == categoryId) &&
            (q.isEmpty ||
                foldForSearch(i.name).contains(q) ||
                foldForSearch(i.description ?? '').contains(q)),
      )
      .toList(growable: false);
}

/// The tile grid, filtered by category and search.
class _Catalog extends ConsumerWidget {
  const _Catalog({
    required this.tableId,
    required this.categoryId,
    required this.query,
    required this.onItemTap,
    required this.onItemLongPress,
    this.headings = false,
  });

  final String? tableId;
  final String? categoryId;
  final String query;

  /// Whether a grid of several categories puts each under its name
  /// (menu_sections.dart). The menu itself does; a search does not.
  final bool headings;

  /// `origin` is the tapped tile's on-screen center — the add-to-cart
  /// flight's launch point, so it has to come from whichever tile was
  /// actually hit, not a fixed spot on the screen.
  final void Function(MenuItemView item, Offset origin) onItemTap;
  final ValueChanged<MenuItemView> onItemLongPress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final notifier = ref.read(orderProvider.notifier);
    final loading = ref.watch(orderProvider.select((s) => s.isLoadingCatalog));
    final currency = ref.watch(orderProvider.select((s) => s.currency));
    final layout = MadarLayout.of(context);
    final padding = EdgeInsetsDirectional.all(layout.gutter);
    // Derived from the width this column ACTUALLY has — which on a tablet is
    // the window minus the rail minus the cart, not the window — so the same
    // rule holds on a phone, a split iPad and a 13".
    final textScaler = MediaQuery.textScalerOf(context);
    SliverGridDelegate delegateFor(double width) {
      final usable = width - layout.gutter * 2;
      final columns = sellGridColumns(
        usable,
        compact: layout.isTablet && usable < Responsive.sellGridCompact,
      );
      final tileWidth = (usable - kSellTileGap * (columns - 1)) / columns;
      return SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        // Height from the width AND the text scale: a larger type setting
        // grows the card instead of clipping its second line.
        mainAxisExtent: sellTileExtent(tileWidth, textScaler),
        mainAxisSpacing: kSellTileGap,
        crossAxisSpacing: kSellTileGap,
      );
    }

    // Card-shaped placeholders in the grid the cards will land in (the
    // pre-rebuild catalog's skeleton), not a list of rows.
    if (loading) {
      return LayoutBuilder(
        builder: (context, c) => SkeletonScope(
          child: GridView.builder(
            physics: const NeverScrollableScrollPhysics(),
            padding: padding,
            gridDelegate: delegateFor(c.maxWidth),
            itemCount: 12,
            itemBuilder: (context, _) => const SellTileSkeleton(),
          ),
        ),
      );
    }

    final items = ref.watch(orderProvider.select((s) => s.menuItems));
    final cartLines = ref.watch(cartProvider(tableId).select((c) => c.lines));
    final categories = ref.watch(orderProvider.select((s) => s.categories));
    final visible = categoryId == kOtherItems
        ? otherItems(items, categories)
        : menuItemsMatching(items, categoryId: categoryId, query: query);
    if (visible.isEmpty) {
      if (query.trim().isNotEmpty) {
        return EmptyState(
          icon: 'magnifyingglass',
          lottieAsset: 'no_results',
          title: bridge.tr(key: 'order.empty_search'),
        );
      }
      return const _NoMenu();
    }
    int inCart(String id) =>
        cartLines.where((l) => l.itemId == id).fold(0, (n, l) => n + l.qty);
    String categoryName(String? id) =>
        categories.where((c) => c.id == id).firstOrNull?.name ?? '';
    final dark = Theme.of(context).brightness == Brightness.dark;
    Widget tile(MenuItemView item) {
      final cat = categoryName(item.categoryId);
      return SellTile(
        item: item,
        currency: currency,
        inCart: inCart(item.id),
        accent: hexColor(
          notifier
              .categoryStyle(cat.isEmpty ? item.name : cat, dark: dark)
              .accent,
        ),
        badge: !kEdition && item.kind == 'combo'
            ? bridge.tr(key: 'combo.badge')
            : null,
        onTap: (origin) => onItemTap(item, origin),
        onLongPress: () => onItemLongPress(item),
      );
    }

    // Every category at once ("All", not a search): each category's items
    // under a small heading with its name (menu_sections.dart). The order is
    // the core's; one category alone, or a search, is the plain grid.
    final sections = headings && categoryId == null
        ? menuSections(
            items: visible,
            categories: categories,
            otherTitle: orderWord(bridge, 'sell.other_items'),
          )
        : const <MenuSection>[];
    return LayoutBuilder(
      builder: (context, c) => sections.length > 1
          ? SectionedMenuGrid(
              storageKey: const PageStorageKey('sell-all'),
              padding: padding,
              gridDelegate: delegateFor(c.maxWidth),
              sections: sections,
              tileBuilder: tile,
            )
          : GridView.builder(
              key: PageStorageKey('sell-${categoryId ?? 'all'}'),
              padding: padding,
              gridDelegate: delegateFor(c.maxWidth),
              itemCount: visible.length,
              itemBuilder: (context, i) => tile(visible[i]),
            ),
    );
  }
}

/// One item tile — a vertical card: the photo (or the item's initials on a
/// wash of its category colour) across the top, the name in up to two lines
/// under it, the price in the body face with tabular figures beneath.
///
/// Tap is QUICK-ADD and reports the tile's centre for the add-to-cart
/// flight; long-press opens the item. Once the item is in the cart the card
/// takes an accent border and a count disc that pops as the count rises.
/// RTL-safe: everything is start/end, and the price is an LTR island.
class SellTile extends StatelessWidget {
  const SellTile({
    required this.item,
    required this.currency,
    required this.inCart,
    required this.accent,
    required this.onTap,
    required this.onLongPress,
    this.badge,
    super.key,
  });

  final MenuItemView item;
  final String currency;
  final int inCart;
  final Color accent;

  /// A word on the photo — "Combo" on a combo — already localized.
  final String? badge;

  /// Called with the tile's on-screen center, for the add-to-cart flight.
  final void Function(Offset origin) onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final selected = inCart > 0;
    return Semantics(
      button: true,
      selected: selected,
      label: [
        item.name,
        ?badge,
        Money.format(item.basePriceMinor, currency: currency),
      ].join(', '),
      child: GestureDetector(
        onLongPress: () {
          MadarHaptics.impact();
          onLongPress();
        },
        // The long press OPENS the item, whose sheet is titled with its whole
        // name: a cut name on the tile must not take the press for a hint.
        child: MadarHoldHints.off(
          child: TactileScale(
            onTap: () {
              final box = context.findRenderObject();
              final origin = box is RenderBox && box.hasSize
                  ? box.localToGlobal(box.size.center(Offset.zero))
                  : Offset.zero;
              onTap(origin);
            },
            child: AnimatedContainer(
              duration: MotionSpec.standardDuration,
              curve: MotionSpec.standardCurve,
              // The card clips its photo to the rounded shape; the BORDER is a
              // foreground painted over the whole card, photo included. As a
              // background border it sat UNDER the edge-to-edge photo, so a
              // selected card showed its accent only around the text strip —
              // a thin, broken outline. No padding either way: selecting
              // never moves the picture.
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(Radii.card),
              ),
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Radii.card),
                border: Border.all(
                  color: selected ? colors.accent : colors.borderLight,
                  width: selected ? 2 : 1,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _TileThumb(item: item, accent: accent),
                        if (badge case final b?)
                          PositionedDirectional(
                            top: Space.sm,
                            start: Space.sm,
                            end: selected ? Space.xxl : Space.sm,
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: MadarTag(label: b, tone: MadarTone.accent),
                            ),
                          ),
                        if (selected)
                          PositionedDirectional(
                            top: Space.sm,
                            end: Space.sm,
                            child: Nudge(
                              trigger: inCart,
                              child: _CountDisc(count: inCart),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsetsDirectional.symmetric(
                      horizontal: Space.md,
                      vertical: _kTileTextPad,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      spacing: Space.xs,
                      children: [
                        SellTileName(item.name, color: colors.textPrimary),
                        _TilePrice(
                          minor: item.basePriceMinor,
                          currency: currency,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A tile's name: two lines at most, broken BETWEEN words only.
///
/// Flutter breaks a word that is wider than its line mid-word — that is how
/// "Americano" became "Americ/ano". So before laying out, the longest single
/// word is measured; if it cannot fit the line at the tile's size, the size
/// steps down until it does (never below a legible floor). Past the floor the
/// word keeps its letters together and ellipsizes instead of splitting.
/// The box is always two lines tall, so prices align across a row.
class SellTileName extends StatelessWidget {
  const SellTileName(this.name, {required this.color, super.key});

  final String name;
  final Color color;

  /// The smallest size a tile name steps down to.
  static const double minSize = 12;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final base = MadarType.title.copyWith(
      fontSize: _kTileNameSize,
      height: _kTileNameLineHeight,
      color: color,
    );
    return LayoutBuilder(
      builder: (context, c) {
        var style = base;
        final words = name.split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
        // Measured as the name is drawn: the ambient style under the tile's
        // own. Material's adds a quarter point of tracking a letter, which
        // the bare style does not carry, so "Cappuccino" measured to fit a
        // 107-wide tile and then broke as "Cappuccin / o".
        final ambient = DefaultTextStyle.of(context).style;
        double widest(TextStyle st) {
          var w = 0.0;
          for (final word in words) {
            final painter = TextPainter(
              text: TextSpan(text: word, style: ambient.merge(st)),
              textDirection: direction,
              textScaler: scaler,
              maxLines: 1,
            )..layout();
            w = math.max(w, painter.width);
            painter.dispose();
          }
          return w;
        }

        // A point of slack: a word measured a hair under the box still
        // broke mid-word on a 116-wide tile once the paragraph laid it out
        // ("Cappuccin/o"), so "fits" means fits with room to spare.
        final maxW = c.maxWidth - 1;
        var longest = maxW.isFinite ? widest(style) : 0.0;
        var wordFits = longest <= maxW;
        if (!wordFits) {
          final size = math.max(minSize, _kTileNameSize * maxW / longest);
          style = base.copyWith(fontSize: size.floorToDouble());
          longest = widest(style);
          wordFits = longest <= maxW;
        }
        final lineBox = scaler.scale(_kTileNameSize * _kTileNameLineHeight);
        return SizedBox(
          height: lineBox * 2,
          child: Align(
            alignment: AlignmentDirectional.topStart,
            child: MadarClippedText(
              name,
              // A word that still cannot fit its line stays ONE line, whole
              // letters and an ellipsis — never broken across two.
              maxLines: wordFits ? 2 : 1,
              softWrap: wordFits,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        );
      },
    );
  }
}

/// The tile's price in the body face with tabular figures — the currency
/// code quiet and small, the amount bold — one LTR line that scales down
/// rather than wrapping "EGP" away from its own amount.
class _TilePrice extends StatelessWidget {
  const _TilePrice({required this.minor, required this.currency});

  final int minor;
  final String currency;

  @override
  Widget build(BuildContext context) {
    // The one money display (SPEC §9): the same figure, label and Arabic
    // order as the cart, Charge and the Queue — it used to be a sans figure
    // with a small grey code here and mono everywhere else.
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: MoneyText(
        minor,
        currency: currency,
        style: MadarType.money.copyWith(
          fontSize: _kTilePriceSize,
          fontWeight: FontWeight.w600,
        ),
        color: context.madarColors.textPrimary,
      ),
    );
  }
}

/// The in-cart count on a tile's picture: an ink pill with a surface ring so
/// it reads on a white product shot as well as on the wash.
class _CountDisc extends StatelessWidget {
  const _CountDisc({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return Container(
      constraints: const BoxConstraints(minWidth: 26),
      height: 26,
      padding: const EdgeInsetsDirectional.symmetric(horizontal: Space.sm),
      decoration: BoxDecoration(
        color: colors.accent,
        borderRadius: BorderRadius.circular(Radii.pill),
        border: Border.all(color: colors.surface, width: 1.5),
      ),
      alignment: Alignment.center,
      child: Text(
        '$count',
        textDirection: TextDirection.ltr,
        style: MadarType.title.copyWith(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: colors.textOnAccent,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// The card's picture — the full width of the card, cover-fit, under the
/// card's rounded top corners.
///
/// The core-cached local file when one has synced, else the item's initials
/// over a quiet wash of the category's accent with a soft ring bleeding off
/// the corner (the pre-rebuild catalog card). LOCAL-ONLY (the core downloads
/// and caches during `refresh_catalog`; this never fetches), and a decode
/// failure falls back to the initials rather than showing a broken-image
/// glyph to a customer.
class _TileThumb extends StatelessWidget {
  const _TileThumb({required this.item, required this.accent});

  final MenuItemView item;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final path = item.localImagePath;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (context, c) {
        final width = c.maxWidth.isFinite ? c.maxWidth : _fallbackSide;
        final height = c.maxHeight.isFinite ? c.maxHeight : _fallbackSide;
        final ring = math.min(width, height) * 0.9;
        final fallback = Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: AlignmentDirectional.topStart,
                  end: AlignmentDirectional.bottomEnd,
                  colors: [
                    accent.withValues(alpha: dark ? 0.22 : 0.12),
                    accent.withValues(alpha: dark ? 0.12 : 0.22),
                  ],
                ),
              ),
            ),
            PositionedDirectional(
              bottom: -ring * 0.35,
              end: -ring * 0.35,
              width: ring,
              height: ring,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: accent.withValues(alpha: 0.18),
                    width: 2,
                  ),
                ),
              ),
            ),
            Center(
              child: Text(
                monogram(item.name),
                textDirection: Directionality.of(context),
                style: MadarType.h1.copyWith(
                  fontSize: math.min(34, height * 0.34),
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.5,
                  color: accent.withValues(alpha: dark ? 0.8 : 0.7),
                ),
              ),
            ),
          ],
        );
        return ColoredBox(
          color: context.madarColors.surfaceAlt,
          child: path == null
              ? fallback
              : Image(
                  image: ResizeImage(
                    FileImage(File(path)),
                    width: (width * MediaQuery.devicePixelRatioOf(context))
                        .round(),
                  ),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => fallback,
                ),
        );
      },
    );
  }

  /// Only reached under unbounded constraints, which the grid never gives.
  static const double _fallbackSide = 120;
}

/// The loading stand-in for a [SellTile]: the same card, its picture and its
/// two text lines pulsing (under a [SkeletonScope], one shared pulse).
class SellTileSkeleton extends StatelessWidget {
  const SellTileSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final pulse = SkeletonScope.maybePulseOf(context);
    Widget hero = ColoredBox(
      color: colors.surfaceAlt,
      child: const SizedBox.expand(),
    );
    if (pulse != null) hero = FadeTransition(opacity: pulse, child: hero);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(Radii.card),
        border: Border.all(color: colors.borderLight),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Radii.card),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: hero),
            const Padding(
              padding: EdgeInsetsDirectional.all(Space.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Space.sm,
                children: [
                  SkeletonBlock(width: 96),
                  SkeletonBlock(width: 56, height: 15),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// No item to show: the menu is not on this till yet, with the way to fetch it.
class _NoMenu extends ConsumerWidget {
  const _NoMenu();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    return EmptyState(
      icon: 'tray',
      title: bridge.tr(key: 'order.empty'),
      message: bridge.tr(key: 'order.empty_desc'),
      error: ref.watch(orderProvider.select((s) => s.menuError))?.of(bridge),
      busy: ref.watch(orderProvider.select((s) => s.isSyncingData)),
      actionLabel: bridge.tr(key: 'order.sync_menu'),
      onAction: () =>
          unawaited(ref.read(orderProvider.notifier).refreshServerData()),
    );
  }
}
