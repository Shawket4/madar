/// A caller's order, taken on the Sell screen.
///
/// The caller (number, name, address, fee, how they pay) belongs to the
/// counter's cart: the core keeps them beside it, and they park, resume and go
/// with it ([phoneDraftProvider]). [PhoneTile] opens the form, [CallerLine]
/// stands on the cart where Pickup | Dine in is, and the cart's main button
/// opens the form again to place the order at the server's total
/// ([phoneOrderProvider]). Nothing here adds money up.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart'
    show kReceiptChars, printDeliveryPaper, printerBrandOf, sameCartOrder;
import 'package:feature_order/src/order_providers.dart';
import 'package:feature_order/src/words.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

const PhoneDraft _nobody = PhoneDraft(
  phone: '',
  name: '',
  address: '',
  note: '',
  prepaid: false,
);

/// Nothing typed for a caller. How they pay does not count: it always has an
/// answer.
bool _blank(PhoneDraft d) =>
    d.phone.trim().isEmpty &&
    d.name.trim().isEmpty &&
    d.address.trim().isEmpty &&
    d.note.trim().isEmpty &&
    d.feeMinor == null &&
    d.zoneId == null;

/// The caller the counter's cart is for; null on a counter sale.
final phoneDraftProvider = NotifierProvider<PhoneDraftNotifier, PhoneDraft?>(
  PhoneDraftNotifier.new,
);

class PhoneDraftNotifier extends Notifier<PhoneDraft?> {
  /// Typing settles this long before the core is told.
  static const _settle = Duration(milliseconds: 400);

  /// What was typed and the core does not have yet.
  ({PhoneDraft? draft})? _typed;
  Timer? _timer;

  MadarBridge get _bridge => ref.read(bridgeProvider);

  @override
  PhoneDraft? build() {
    // The caller goes where the cart goes: parked, resumed, sold or cleared.
    ref.watch(cartProvider(null));
    final typed = _typed;
    if (typed != null) _saveSoon();
    ref.onDispose(() => _timer?.cancel());
    return typed == null ? _kept() : typed.draft;
  }

  /// The core's copy. A core that cannot answer has no caller.
  PhoneDraft? _kept() {
    try {
      return _bridge.phoneDraft();
      // It throws an Error as readily as an Exception.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      return null;
    }
  }

  void _say(MadarError e) => ref
      .read(appToastProvider.notifier)
      .show(
        _bridge.humanMessage(e),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );

  void _saveSoon() {
    _timer?.cancel();
    _timer = Timer(_settle, () => unawaited(save()));
  }

  /// This is what is typed now; the core gets it once the typing settles.
  void keep(PhoneDraft? draft) {
    if (draft == state) return;
    _typed = (draft: draft);
    state = draft;
    _saveSoon();
  }

  /// Give the core what was typed, now.
  Future<void> flush() async {
    _timer?.cancel();
    final typed = _typed;
    if (typed == null) return;
    await _bridge.setPhoneDraft(draft: typed.draft);
    if (identical(_typed, typed)) _typed = null;
    // The core calls the order by its caller, and takes the staff drinks off a
    // caller's cart: the cart's own read shows both, and says why.
    if (ref.mounted) await ref.read(cartProvider(null).notifier).load();
  }

  /// [flush], with a refusal said on the toast.
  Future<void> save() async {
    try {
      await flush();
    } on MadarError catch (e) {
      if (ref.mounted) _say(e);
    }
  }

  /// A new call while a cart is in hand: that cart is parked, with whoever it
  /// is for, and [draft] starts the next one. False when it did not park.
  Future<bool> startNew(PhoneDraft draft) async {
    await ref.read(phoneOrderProvider.notifier).settled();
    await save();
    if (!await ref.read(cartProvider(null).notifier).parkForNext()) {
      return false;
    }
    keep(_blank(draft) ? null : draft);
    await save();
    return true;
  }

  /// The × on the caller's line: a counter sale again, with Undo.
  Future<void> remove() async {
    final gone = state;
    if (gone == null) return;
    final order = ref.read(cartProvider(null)).meta;
    MadarHaptics.impact();
    keep(null);
    await save();
    if (!ref.mounted) return;
    ref
        .read(appToastProvider.notifier)
        .show(
          _bridge
              .tr(key: 'customers.removed_from_order')
              .replaceAll('{name}', callerName(_bridge, gone)),
          icon: 'person',
          actionLabel: _bridge.tr(key: 'order.undo'),
          seconds: 6,
          // Back on that order only, and only while nobody else called.
          action: () {
            if (state != null ||
                !sameCartOrder(ref.read(cartProvider(null)).meta, order)) {
              return;
            }
            keep(gone);
            unawaited(save());
          },
        );
  }
}

/// Who the caller is, in one word: their name, else their number.
String callerName(MadarBridge bridge, PhoneDraft d) {
  final name = d.name.trim();
  if (name.isNotEmpty) return name;
  final phone = d.phone.trim();
  return phone.isEmpty
      ? orderWord(bridge, 'phone_order.title')
      : MadarFormat.ltr(phone);
}

/// What the server says the caller's order costs, and placing it.
@immutable
class PhoneOrderState {
  const PhoneOrderState({
    this.quote,
    this.asking = false,
    this.placing = false,
    this.refusal,
    this.unreached = false,
  });

  /// The total the caller can be told. Null until the server says it.
  final PhoneQuoteView? quote;
  final bool asking;
  final bool placing;

  /// Why the last ask was refused, in words.
  final String? refusal;

  /// The last ask got no answer: [refusal] says so until the till is back in
  /// reach.
  final bool unreached;
}

final phoneOrderProvider =
    NotifierProvider<PhoneOrderNotifier, PhoneOrderState>(
      PhoneOrderNotifier.new,
    );

/// Lives with the app, not with the form: a form closed while its order is on
/// the way still prints the paper and empties the cart.
class PhoneOrderNotifier extends Notifier<PhoneOrderState> {
  /// A fee being typed settles this long before the server is asked.
  static const _settle = Duration(milliseconds: 500);

  Timer? _timer;

  /// The ask whose answer counts: an older one says a total that is not this
  /// order's any more.
  int _ask = 0;

  /// The order on its way, if one is.
  Future<void>? _placing;

  MadarBridge get _bridge => ref.read(bridgeProvider);
  PhoneDraftNotifier get _caller => ref.read(phoneDraftProvider.notifier);

  @override
  PhoneOrderState build() {
    ref.onDispose(() => _timer?.cancel());
    return const PhoneOrderState();
  }

  /// No total stands for what is on the form now.
  void forget() {
    _timer?.cancel();
    _ask += 1;
    if (!state.placing) state = const PhoneOrderState();
  }

  /// Ask once the typing settles; the old total goes at once.
  void askSoon() {
    if (state.placing) return;
    forget();
    state = const PhoneOrderState(asking: true);
    _timer = Timer(_settle, () => unawaited(ask()));
  }

  /// Ask the server for the total. [because] stays on screen with the answer.
  Future<void> ask({String? because}) async {
    if (state.placing) return;
    _timer?.cancel();
    final ask = _ask += 1;
    state = PhoneOrderState(asking: true, refusal: because);
    try {
      await _caller.flush();
      final quote = await _bridge.phoneOrderQuote();
      if (ask == _ask) state = PhoneOrderState(quote: quote, refusal: because);
    } on MadarError catch (e) {
      if (ask == _ask) _refused(e);
    } finally {
      if (ask == _ask && state.asking) state = const PhoneOrderState();
    }
  }

  /// The server is back in reach: that an ask got no answer is old news.
  void reached() {
    if (state.unreached) state = PhoneOrderState(quote: state.quote);
  }

  /// Done once no order is on its way: until its answer the cart is that
  /// order's, and not to be parked for another.
  Future<void> settled() => _placing ?? Future<void>.value();

  /// Place the order at the total on the bar. True once the server has it:
  /// its paper is on the way and the cart is empty. Any refusal keeps the cart
  /// and what was typed.
  Future<bool> place() async {
    final quote = state.quote;
    if (state.placing || quote == null) return false;
    state = PhoneOrderState(quote: quote, placing: true);
    final placing = _place(quote);
    _placing = placing;
    try {
      return await placing;
    } finally {
      _placing = null;
      if (state.placing) state = const PhoneOrderState();
    }
  }

  Future<bool> _place(PhoneQuoteView quote) async {
    final PhonePlacedView placed;
    try {
      await _caller.flush();
      placed = await _bridge.placePhoneOrder(
        quotedTotalMinor: quote.totalMinor,
        width: kReceiptChars,
        tillBrand: printerBrandOf(_bridge.deviceConfig().printerBrand),
      );
    } on MadarError catch (e) {
      state = const PhoneOrderState();
      if (e is MadarError_Server && e.code == 'DELIVERY_TOTAL_CHANGED') {
        // The new total goes on the bar; the next tap places it.
        await ask(because: _bridge.humanMessage(e));
      } else {
        _refused(e, quote: quote);
      }
      return false;
    }
    final bridge = _bridge;
    final toast = ref.read(appToastProvider.notifier);
    final printer = ref.read(printerServiceProvider);
    void print({List<CartLineChit> chits = const [], ReceiptView? slip}) =>
        unawaited(
          printDeliveryPaper(
            bridge,
            printer,
            chits: chits,
            slip: slip,
            onFailure: (why) =>
                toast.show(why, tone: ChipTone.warning, icon: 'printer'),
          ),
        );
    // A till with no printer has no slip to miss.
    print(
      chits: placed.inKitchen ? placed.chits : const [],
      slip: printer.activeTransport() == null ? null : placed.slip,
    );
    final number = MadarFormat.ltr(
      placed.order.number ?? placed.order.orderRef ?? '',
    );
    String said(String key) =>
        orderWord(bridge, key).replaceAll('{number}', number);
    if (placed.inKitchen || placed.chits.isEmpty) {
      toast.show(
        said(placed.inKitchen ? 'phone_order.placed' : 'phone_order.saved'),
        tone: ChipTone.success,
        icon: 'checkmark.circle',
      );
    } else {
      // Kitchen paper prints on a tap here, and nobody has told the cook yet:
      // the tap is on the toast, and the Queue has it for later.
      toast.show(
        said('phone_order.saved'),
        tone: ChipTone.success,
        icon: 'checkmark.circle',
        actionLabel: bridge.tr(key: 'slip.kitchen'),
        action: () => print(chits: placed.chits),
        seconds: 10,
      );
    }
    // The core emptied the cart, and closed the parked order it came from.
    final order = ref.read(orderProvider.notifier);
    await Future.wait([
      ref.read(cartProvider(null).notifier).load(),
      order.loadDrafts(),
      order.loadFloor(),
    ]);
    return true;
  }

  void _refused(MadarError e, {PhoneQuoteView? quote}) {
    ref.read(tillConnectionProvider.notifier).reportError(e);
    final lost = isTransportError(e);
    state = PhoneOrderState(
      quote: quote,
      refusal: lost ? _bridge.tr(key: 'err.network') : _bridge.humanMessage(e),
      unreached: lost || (e is MadarError_Server && e.code == 'OFFLINE'),
    );
  }
}

/// The phone tile beside Search: a call starts here, whatever is in the cart.
/// Accented while the cart in hand is a caller's.
class PhoneTile extends ConsumerWidget {
  const PhoneTile({required this.onTap, super.key});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final calling = ref.watch(phoneDraftProvider) != null;
    final word = orderWord(ref.bridge, 'phone_order.title');
    return MadarGlyphTile(
      key: const ValueKey('phone-order-tile'),
      glyph: MadarGlyph.phone,
      tint: calling ? colors.accent : null,
      background: calling ? colors.accentBg : null,
      semanticLabel: word,
      tooltip: word,
      onTap: onTap,
    );
  }
}

/// Who the cart is for, where Pickup | Dine in stands on a counter sale: the
/// name, then the number and the address. A tap opens the form; the × makes it
/// a counter sale again.
class CallerLine extends ConsumerWidget {
  const CallerLine({required this.onTap, super.key});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final caller = ref.watch(phoneDraftProvider);
    if (caller == null) return const SizedBox.shrink();
    final colors = context.madarColors;
    final bridge = ref.bridge;
    final under = [
      if (caller.name.trim().isNotEmpty && caller.phone.trim().isNotEmpty)
        MadarFormat.ltr(caller.phone.trim()),
      if (caller.address.trim().isNotEmpty)
        MadarFormat.isolate(caller.address.trim().replaceAll('\n', ' ')),
    ].join(' · ');
    return Material(
      color: colors.accentBg,
      borderRadius: BorderRadius.circular(Radii.control),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('cart-caller'),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: Metrics.segmentHeight),
          child: Padding(
            padding: const EdgeInsetsDirectional.only(
              start: Space.md,
              top: Space.xs,
              bottom: Space.xs,
            ),
            child: Row(
              spacing: Space.sm,
              children: [
                MadarGlyphIcon(
                  MadarGlyph.phone,
                  size: IconSize.sm,
                  color: colors.accent,
                ),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MadarClippedText(
                        callerName(bridge, caller),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MadarType.buttonSm.copyWith(
                          color: colors.textPrimary,
                        ),
                      ),
                      if (under.isNotEmpty)
                        MadarClippedText(
                          under,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MadarType.labelSm.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
                MadarGlyphTile(
                  key: const ValueKey('cart-caller-remove'),
                  glyph: MadarGlyph.close,
                  background: colors.accentBg,
                  semanticLabel: bridge.tr(key: 'customers.remove_from_order'),
                  onTap: () =>
                      unawaited(ref.read(phoneDraftProvider.notifier).remove()),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Open the form. [newCall]: the phone rang (the tile), so a counter sale in
/// hand is somebody else's until the teller says it is this caller's.
Future<void> showPhoneOrderForm(BuildContext context, {bool newCall = false}) =>
    showMadarSheet<void>(
      context,
      size: SheetSize.hug,
      maxWidth: Responsive.sheetCompactMaxWidth,
      builder: (_) => PhoneOrderForm(newCall: newCall),
    );

/// Shorter than this the bar scrolls with the rest: pinned, it would leave the
/// fields no room above the keyboard.
const double kPhoneFormPinsAbove = 380;

/// The bar carries its total from this width, at the usual text size. Narrower
/// (or with larger text) the figure would shrink beside the verb, and it is
/// read out to the caller: it stands over the bar.
const double kPhoneTotalFitsFrom = 240;

class PhoneOrderForm extends ConsumerStatefulWidget {
  const PhoneOrderForm({this.newCall = false, super.key});

  final bool newCall;

  @override
  ConsumerState<PhoneOrderForm> createState() => _PhoneOrderFormState();
}

class _PhoneOrderFormState extends ConsumerState<PhoneOrderForm> {
  final _phone = TextEditingController();
  final _name = TextEditingController();
  final _address = TextEditingController();
  final _note = TextEditingController();
  final _nameFocus = FocusNode();
  final _addressFocus = FocusNode();

  /// The fields keep their state when the keyboard moves the bar in or out of
  /// the scroll.
  final GlobalKey _fieldsKey = GlobalKey();

  int? _fee;
  String? _zoneId;
  String? _addressId;
  String? _method;
  bool _prepaid = false;

  /// "New order" over a cart with lines: what is typed is not that cart's, so
  /// it stays here until the cart is parked on the way out.
  late bool _apart;

  /// The cart in hand was a caller's already when the form opened. The two
  /// calls then keep their own words when the choice changes.
  bool _twoCallers = false;
  PhoneDraft _other = _nobody;

  /// The order this form is about while it is the one on the counter: which
  /// cart (the core's count), and its caller as this form last gave them.
  int? _cart;
  PhoneDraft? _given;

  /// Closing: what would close it again closes whatever is under it.
  bool _left = false;

  /// The customer this till knows by the number, and where they had orders
  /// sent, last used first.
  CustomerView? _known;
  List<CustomerAddressView> _saved = const [];
  bool _elsewhere = false;

  /// Both taken while the form is mounted: leaving it still keeps what was
  /// typed.
  late final PhoneDraftNotifier _caller;
  late List<CountMethod> _methods;

  MadarBridge get _bridge => ref.read(bridgeProvider);
  PhoneOrderNotifier get _order => ref.read(phoneOrderProvider.notifier);

  PhoneDraft get _typed => PhoneDraft(
    phone: _phone.text,
    name: _name.text,
    address: _address.text,
    addressId: _addressId,
    note: _note.text,
    zoneId: _zoneId,
    feeMinor: _fee,
    method: _pays?.name,
    prepaid: _prepaid,
  );

  /// Cash unless they said otherwise.
  CountMethod? get _pays =>
      _methods.where((m) => m.name == _method).firstOrNull ??
      _methods.firstOrNull;

  @override
  void initState() {
    super.initState();
    _caller = ref.read(phoneDraftProvider.notifier);
    _methods = ref.read(deliveryMethodsProvider);
    final cart = ref.read(cartProvider(null));
    final inHand = ref.read(phoneDraftProvider);
    // A caller's cart is most likely theirs again: a word they forgot.
    _twoCallers = widget.newCall && cart.lines.isNotEmpty && inHand != null;
    _apart = widget.newCall && cart.lines.isNotEmpty && inHand == null;
    if (!_apart) {
      _show(inHand ?? _ofCustomer(cart.meta.customerId));
      _standOnTheCart(inHand);
    }
    unawaited(
      Future.microtask(() {
        if (mounted) _price();
      }),
    );
  }

  /// This form is about the order on the counter now, and gave it [caller].
  void _standOnTheCart(PhoneDraft? caller) {
    _cart = ref.read(cartProvider(null)).meta.orderEpoch;
    _given = caller;
  }

  /// Another order is on the counter since (one started from Customers, one
  /// taken off the strip): what is typed here is not about it.
  bool get _strayed =>
      !_apart &&
      !ref.read(phoneOrderProvider).placing &&
      (ref.read(cartProvider(null)).meta.orderEpoch != _cart ||
          ref.read(phoneDraftProvider) != _given);

  void _leaveIfStrayed() {
    if (mounted && _strayed) _leave();
  }

  void _leave() {
    if (_left || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    _left = true;
    MadarSheet.close<void>(context);
  }

  @override
  void dispose() {
    final typed = _typed;
    if (_apart) {
      if (!_blank(typed)) unawaited(_caller.startNew(typed));
    } else {
      unawaited(_caller.save());
    }
    _phone.dispose();
    _name.dispose();
    _address.dispose();
    _note.dispose();
    _nameFocus.dispose();
    _addressFocus.dispose();
    super.dispose();
  }

  /// The customer already on the cart is who is calling.
  PhoneDraft _ofCustomer(String? id) {
    if (id == null) return _nobody;
    try {
      final c = _bridge.customerById(id: id);
      if (c == null) return _nobody;
      return PhoneDraft(
        phone: c.phone ?? '',
        name: c.name,
        address: '',
        note: '',
        prepaid: false,
      );
    } on MadarError {
      return _nobody;
    }
  }

  void _show(PhoneDraft d) {
    _phone.text = d.phone;
    _name.text = d.name;
    _address.text = d.address;
    _note.text = d.note;
    _fee = d.feeMinor;
    _zoneId = d.zoneId;
    _addressId = d.addressId;
    _method = d.method;
    _prepaid = d.prepaid;
    _known = null;
    _saved = const [];
    _elsewhere = d.address.isNotEmpty && d.addressId == null;
    _findCaller();
  }

  // ── the caller ────────────────────────────────────────────────────────────

  void _findCaller() {
    CustomerView? found;
    if (_phone.text.trim().isNotEmpty) {
      try {
        found = _bridge.customerWithPhone(phone: _phone.text);
      } on MadarError {
        found = null;
      }
    }
    final before = _known;
    if (found?.id == before?.id) return;
    // Another number: what came from the last customer leaves with them.
    if (before != null) {
      if (_name.text == before.name) _name.clear();
      _leaveAddress();
    }
    _known = found;
    _saved = const [];
    if (found == null) return;
    if (_name.text.trim().isEmpty) _name.text = found.name;
    unawaited(_loadSaved(found.id));
  }

  Future<void> _loadSaved(String customerId) async {
    try {
      final saved = await _bridge.customerAddresses(customerId: customerId);
      if (mounted && _known?.id == customerId) setState(() => _saved = saved);
    } on MadarError {
      // Offline, or not theirs to see: the address is typed.
    }
  }

  DeliveryZoneView? _zone(String? id) =>
      ref.read(deliveryZonesProvider).where((z) => z.id == id).firstOrNull;

  /// The saved address goes, and with it the note, the zone and the fee it
  /// brought. What the teller typed over them stays.
  void _leaveAddress() {
    final a = _saved.where((a) => a.id == _addressId).firstOrNull;
    if (_addressId != null) _address.clear();
    _addressId = null;
    if (a == null) return;
    if (_note.text == (a.notes ?? '')) _note.clear();
    if (_zoneId == a.zoneId) {
      if (_fee == _zone(_zoneId)?.feeMinor) _fee = null;
      _zoneId = null;
    }
  }

  void _pickSaved(CustomerAddressView a) {
    _leaveAddress();
    _elsewhere = false;
    _addressId = a.id;
    _address.text = a.line;
    if (_note.text.trim().isEmpty) _note.text = a.notes ?? '';
    if (_zone(a.zoneId) case final zone?) {
      _zoneId = zone.id;
      _fee = zone.feeMinor;
    }
    _changed();
    _price();
  }

  void _pickElsewhere() {
    _leaveAddress();
    _elsewhere = true;
    _changed();
    _price();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _addressFocus.requestFocus();
    });
  }

  void _pickZone(DeliveryZoneView z) {
    if (z.id == _zoneId) {
      _zoneId = null;
    } else {
      _zoneId = z.id;
      _fee = z.feeMinor;
    }
    _changed();
    _price();
  }

  void _typeFee(int? minor) {
    _fee = minor;
    _changed();
    _price(typing: true);
  }

  void _pay(CountMethod m) {
    _method = m.name;
    if (m.isCash) _prepaid = false;
    _changed();
  }

  /// Something on the form changed.
  void _changed() {
    if (_strayed) return _leaveIfStrayed();
    setState(() {});
    if (!_apart) _give(_blank(_typed) ? null : _typed);
  }

  /// The counter's order is for this caller.
  void _give(PhoneDraft? caller) {
    _given = caller;
    _caller.keep(caller);
  }

  /// The server's total, when there is one to ask for: it stands on the lines,
  /// the fee and the zone.
  void _price({bool typing = false}) {
    if (_apart || _fee == null || ref.read(cartProvider(null)).lines.isEmpty) {
      _order.forget();
    } else if (typing) {
      _order.askSoon();
    } else {
      unawaited(_order.ask());
    }
  }

  /// New order | This order.
  void _choose({required bool apart}) {
    if (_strayed) return _leaveIfStrayed();
    final typed = _typed;
    if (_twoCallers) {
      final other = _other;
      _other = typed;
      _show(other);
    } else if (apart) {
      _give(null);
    }
    _apart = apart;
    if (!apart) _standOnTheCart(ref.read(phoneDraftProvider));
    _changed();
    _price();
  }

  // ── the bar ───────────────────────────────────────────────────────────────

  String? _missing(MadarBridge bridge) {
    if (_phone.text.trim().isEmpty) {
      return orderWord(bridge, 'phone_order.need_phone');
    }
    if (_name.text.trim().isEmpty) {
      return orderWord(bridge, 'phone_order.need_name');
    }
    if (_address.text.trim().isEmpty) {
      return orderWord(bridge, 'phone_order.need_address');
    }
    if (_fee == null) return orderWord(bridge, 'phone_order.need_fee');
    return null;
  }

  Future<void> _place() async {
    if (_strayed) return _leaveIfStrayed();
    // How they pay may never have been touched.
    _give(_typed);
    if (ref.read(phoneOrderProvider).quote == null) {
      await _order.ask();
      return;
    }
    if (await _order.place() && mounted) _leave();
  }

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    final order = ref.watch(phoneOrderProvider);
    final hasLines = ref.watch(
      cartProvider(null).select((c) => c.lines.isNotEmpty),
    );
    ref
      ..listen(tillConnectionProvider.select((c) => c.isOnline), (_, online) {
        if (!online) return;
        _order.reached();
        // The total the bar was waiting for.
        if (ref.read(phoneOrderProvider).quote == null) _price();
      })
      ..listen(
        cartProvider(null).select((c) => c.meta.orderEpoch),
        (_, _) => _leaveIfStrayed(),
      )
      ..listen(phoneDraftProvider, (_, _) => _leaveIfStrayed());
    final offline = ref.watch(
      tillConnectionProvider.select((c) => c.isOffline),
    );
    final picks = _apart || !hasLines;

    final ready = _missing(bridge) == null && !order.asking && !order.placing;
    final act = picks
        ? _leave
        : ready
        ? () => unawaited(_place())
        : null;

    // An order on its way is as it was sent.
    final fields = AbsorbPointer(
      key: _fieldsKey,
      absorbing: order.placing,
      child: _fields(context),
    );
    final foot = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        if (offline)
          NoticeBanner(
            key: const ValueKey('phone-order-offline'),
            text: orderWord(bridge, 'phone_order.offline'),
            icon: 'wifi.slash',
          )
        else if (order.refusal case final why?)
          NoticeBanner(
            key: const ValueKey('phone-order-refusal'),
            text: why,
            icon: 'exclamationmark.circle',
          ),
        if (!picks)
          for (final notice in order.quote?.notices ?? const <String>[])
            NoticeBanner(text: notice, tone: ChipTone.neutral),
        if (picks)
          MadarButton(
            key: const ValueKey('phone-order-pick-items'),
            label: orderWord(bridge, 'phone_order.pick_items'),
            onTap: _leave,
          )
        else
          _placeBar(bridge, order),
      ],
    );

    // Enter presses the bar on a computer, from the fields too.
    return MadarEnterKey(
      onEnter: act,
      child: LayoutBuilder(
        builder: (context, box) {
          const inset = EdgeInsetsDirectional.symmetric(
            horizontal: Space.xl,
            vertical: Space.lg,
          );
          if (box.maxHeight < kPhoneFormPinsAbove) {
            return SingleChildScrollView(
              padding: inset,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.lg,
                children: [fields, foot],
              ),
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                fit: MadarPanelHost.isPanelPage(context)
                    ? FlexFit.tight
                    : FlexFit.loose,
                child: SingleChildScrollView(padding: inset, child: fields),
              ),
              const MadarHairline(light: true),
              Padding(padding: inset, child: foot),
            ],
          );
        },
      ),
    );
  }

  Widget _placeBar(MadarBridge bridge, PhoneOrderState order) {
    final missing = _missing(bridge);
    final label = orderWord(bridge, 'phone_order.place');
    // No total and none on the way (the ask was refused, or never got there):
    // the tap asks again.
    if (missing == null &&
        order.quote == null &&
        !order.asking &&
        !order.placing) {
      return MadarButton(
        key: const ValueKey('phone-order-place'),
        label: label,
        onTap: () => unawaited(_place()),
      );
    }
    final currency = ref.watch(orderProvider.select((s) => s.currency));
    final total = order.quote?.totalMinor ?? 0;
    final busy = missing == null && (order.asking || order.placing);
    return LayoutBuilder(
      builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
        if (missing != null || box.maxWidth >= kPhoneTotalFitsFrom * scale) {
          return MadarMoneyBar(
            key: const ValueKey('phone-order-place'),
            label: label,
            amountMinor: total,
            currency: currency,
            enabled: missing == null,
            reason: missing,
            loading: busy,
            onTap: () => unawaited(_place()),
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.sm,
          children: [
            if (order.quote != null)
              Row(
                spacing: Space.md,
                children: [
                  Text(
                    bridge.tr(key: 'order.total'),
                    style: MadarType.title.copyWith(
                      color: context.madarColors.textSecondary,
                    ),
                  ),
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerEnd,
                      child: MoneyText(
                        total,
                        currency: currency,
                        style: MadarType.moneyMd,
                      ),
                    ),
                  ),
                ],
              ),
            MadarButton(
              key: const ValueKey('phone-order-place'),
              label: label,
              loading: busy,
              onTap: () => unawaited(_place()),
            ),
          ],
        );
      },
    );
  }

  Widget _fields(BuildContext context) {
    final bridge = ref.bridge;
    final colors = context.madarColors;
    final currency = ref.watch(orderProvider.select((s) => s.currency));
    final zones = ref.watch(deliveryZonesProvider);
    _methods = ref.watch(deliveryMethodsProvider);
    final hasLines = ref.watch(
      cartProvider(null).select((c) => c.lines.isNotEmpty),
    );
    final pays = _pays;
    String w(String key) => orderWord(bridge, key);
    String money(int minor) => Money.format(
      minor,
      currency: currency,
      locale: MadarFormat.localeOf(context),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        Text(
          w('phone_order.title'),
          style: MadarType.h2.copyWith(color: colors.textPrimary),
        ),
        if (widget.newCall && hasLines)
          MadarSegmented<bool>(
            key: const ValueKey('phone-order-which'),
            style: MadarSegmentStyle.track,
            items: [
              MadarSegmentItem(
                true,
                w('phone_order.new'),
                key: const ValueKey('phone-order-new'),
              ),
              MadarSegmentItem(
                false,
                w('phone_order.this'),
                key: const ValueKey('phone-order-this'),
              ),
            ],
            value: _apart,
            onChanged: (apart) => _choose(apart: apart),
          ),
        if (_apart)
          Text(
            w('phone_order.parks'),
            style: MadarType.bodySm.copyWith(color: colors.textSecondary),
          ),
        MadarField(
          key: const ValueKey('phone-order-phone'),
          controller: _phone,
          placeholder: w('phone_order.need_phone'),
          kind: MadarFieldKind.phone,
          glyph: MadarGlyph.phone,
          autofocus: _phone.text.isEmpty,
          nextFocus: _nameFocus,
          onChanged: (_) {
            final fee = _fee;
            _findCaller();
            _changed();
            if (_fee != fee) _price();
          },
        ),
        MadarField(
          key: const ValueKey('phone-order-name'),
          controller: _name,
          placeholder: bridge.tr(key: 'customers.name'),
          kind: MadarFieldKind.name,
          glyph: MadarGlyph.user,
          focusNode: _nameFocus,
          onChanged: (_) => _changed(),
        ),
        if (_saved.isNotEmpty) ...[
          MadarSectionHeader(text: w('phone_order.address')),
          MadarCard(
            padding: EdgeInsetsDirectional.zero,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final a in _saved) ...[
                  // A pick row, but read in full: the teller reads it back to
                  // the caller.
                  MadarListRow.bill(
                    key: ValueKey('phone-order-address-${a.id}'),
                    title: MadarFormat.isolate(a.line),
                    titleLines: 4,
                    meta: a.label,
                    chevron: false,
                    trailing: MadarGlyphIcon(
                      a.id == _addressId
                          ? MadarGlyph.checkCircle
                          : MadarGlyph.radio,
                      size: IconSize.xl,
                      color: a.id == _addressId
                          ? colors.accent
                          : colors.textMuted,
                    ),
                    onTap: () => _pickSaved(a),
                  ),
                  const MadarHairline.row(),
                ],
                MadarListRow.pick(
                  key: const ValueKey('phone-order-address-other'),
                  title: w('phone_order.other_address'),
                  selected: _elsewhere,
                  onTap: _pickElsewhere,
                ),
              ],
            ),
          ),
        ],
        if (_saved.isEmpty || _elsewhere)
          MadarField(
            key: const ValueKey('phone-order-address'),
            controller: _address,
            placeholder: w('phone_order.address'),
            glyph: MadarGlyph.bike,
            maxLines: 3,
            focusNode: _addressFocus,
            onChanged: (_) {
              _addressId = null;
              _elsewhere = _address.text.isNotEmpty;
              _changed();
            },
          ),
        MadarSectionHeader(text: w('phone_order.fee')),
        if (zones.isNotEmpty)
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              for (final z in zones)
                MadarChip(
                  key: ValueKey('phone-order-zone-${z.id}'),
                  label: '${z.name} · ${money(z.feeMinor)}',
                  selected: z.id == _zoneId,
                  onTap: () => _pickZone(z),
                ),
            ],
          ),
        MadarAmountField(
          key: const ValueKey('phone-order-fee'),
          amountMinor: _fee,
          currencyCode: currency,
          onAmount: _typeFee,
        ),
        MadarField(
          key: const ValueKey('phone-order-note'),
          controller: _note,
          placeholder: w('phone_order.note'),
          kind: MadarFieldKind.note,
          glyph: MadarGlyph.note,
          maxLines: 2,
          onChanged: (_) => _changed(),
        ),
        if (_methods.isNotEmpty) ...[
          MadarSectionHeader(text: w('phone_order.pays_by')),
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              for (final m in _methods)
                MadarChip(
                  key: ValueKey('phone-order-method-${m.name}'),
                  label: m.label,
                  selected: m.name == pays?.name,
                  onTap: () => _pay(m),
                ),
            ],
          ),
          if (pays != null && !pays.isCash)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: MadarChip(
                key: const ValueKey('phone-order-prepaid'),
                label: w('phone_order.already_paid'),
                glyph: _prepaid ? MadarGlyph.squareCheck : MadarGlyph.square,
                selected: _prepaid,
                onTap: () {
                  _prepaid = !_prepaid;
                  _changed();
                },
              ),
            ),
        ],
      ],
    );
  }
}
