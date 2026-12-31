import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/src/charge_strings.dart';
import 'package:feature_checkout/src/charge_target.dart';
import 'package:feature_checkout/src/checkout_provider.dart';
import 'package:feature_checkout/src/customer_card.dart';
import 'package:feature_checkout/src/customer_sheet.dart';
import 'package:feature_checkout/src/discount_sheet.dart';
import 'package:feature_checkout/src/done_card.dart';
import 'package:feature_checkout/src/hub_hold.dart';
import 'package:feature_checkout/src/hub_hold_panel.dart';
import 'package:feature_checkout/src/loyalty_scan_sheet.dart';
import 'package:feature_checkout/src/loyalty_words.dart';
import 'package:feature_checkout/src/manager_approval_sheet.dart';
import 'package:feature_checkout/src/refused_bill.dart';
import 'package:feature_checkout/src/serve_split_panel.dart';
import 'package:feature_checkout/src/who_serving.dart';
import 'package:feature_checkout/src/who_serving_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// The modal's width on a tablet: two columns — how they pay on the start
/// side, what is owed, handed over and given back on the end side.
const double _modalWidth = 880;

/// The end column of the tablet modal: the figures and the one Charge.
const double _readoutWidth = 340;

/// The least the start column may be given beside the figures: the methods,
/// then Exact beside two notes with a four-figure total still readable.
const double _tenderMinWidth = 400;

/// Charge takes two columns only in a box this wide ([chargeTwoColumns]).
const double kChargeTwoColumnMinWidth = _readoutWidth + 1 + _tenderMinWidth;

/// Exact sits beside the notes only in a tender column this wide; narrower
/// (a portrait tablet's panel), Exact takes the row and the notes go under.
const double _exactBesideNotesMinWidth = 360;

/// Change sits beside the cash received only in a column this wide, times the
/// text's scale; else under it.
const double _changeBesideMinWidth = 240;

/// One column shorter than this scrolls as ONE (its header and its bar with
/// what is between them), and the figures column of two scrolls with its bar
/// under [_readoutScrollsBelow]: the keyboard the amount field raises leaves
/// a 600-tall till's page 147 points, and the header and the bar pinned are
/// 190.
const double _chargeScrollsAsOneBelow = 320;
const double _readoutScrollsBelow = 240;

/// What a refused bill's word and its ways on add to that.
const double _refusedNoteHeight = 360;

/// Whether Charge lays out as two columns in a box [width] wide: how they
/// pay on the start side, the figures and the one Charge on the end side.
///
/// Decided by the box Charge is GIVEN, never by the device: the same sheet is
/// a 880 modal over a bill, a page of the Sell screen's panel (the window
/// less the rail and the cart) and a phone's sheet. A tablet's panel in
/// portrait is ~420 wide, and two columns there left the tender column 80.
/// Larger text needs the room sooner, so the line moves with [textScaler].
bool chargeTwoColumns(double width, TextScaler textScaler) =>
    width >= kChargeTwoColumnMinWidth * math.max(1, textScaler.scale(1));

/// The tablet modal's height cap — a two-column body needs a bounded height,
/// and the figures sit at the foot of the end column where the thumb is.
const double _modalMaxHeight = 700;

/// How much of the window the modal may take before its middle scrolls.
const double _modalHeightFraction = 0.92;

/// The hero figure — 44 on a tablet, 34 on a phone (the canvas's 44 does
/// not fit "EGP 1,234.00" beside a 16px gutter).
const double _heroTablet = 44;
const double _heroPhone = 34;

/// The hero block's corner and inset (the canvas: 14 / 16).
const double _heroRadius = 14;
const double _heroPad = 16;

/// A quiet row (Discount, Member) and the tip link (the canvas: 52 / 40).
const double _quietRow = 52;
const double _linkRow = 40;

/// A reward line under the member row.
const double _rewardRow = 44;

/// The Exact button takes 1.6× a preset's width (the canvas's flex).
const int _exactFlex = 16;
const int _presetFlex = 10;

/// A method tile's width band inside the [Wrap] — wide enough that "Cash"
/// doesn't read as a stray chip, capped so one very long or Arabic name
/// wraps its OWN text with an ellipsis rather than stretching the tile (and
/// the row) past what should just flow to a second line.
const double _methodTileMinWidth = 132;
const double _methodTileMaxWidth = 208;

/// Present Charge for [target] and, once money is taken, the Done card over
/// whatever the caller is standing on.
///
/// A centred 620 modal on a tablet; a full-height sheet on a phone. Resolves
/// with the [ChargeOutcome] — null when the teller closed it without
/// charging. The Done card is presented by default; pass
/// [presentDoneCard] false to handle the outcome yourself. Under a panel
/// host (the Sell screen's Fast mode) Charge is a page of the panel, and so
/// is Done ([showDonePage]): the same view model, drawn as a page.
///
/// ```dart
/// await showCharge(context, ChargeTarget.bill(ticket, tableLabel: 'T5'));
/// ```
Future<ChargeOutcome?> showCharge(
  BuildContext context,
  ChargeTarget target, {
  bool presentDoneCard = true,
  VoidCallback? onPrinterSettings,
  DoneCardCallback? onDone,
  PickBillTable? pickTable,
  bool refusalRead = false,
}) async {
  // A bill the server refused is settled with the server first: the cashier
  // reads why before any money is asked for.
  if (target case BillChargeTarget(
    :final ticket,
    :final tableLabel,
  ) when ticket.refused != null && !refusalRead) {
    final core = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(bridgeProvider);
    final now = await resendBeforeCharge(context, ticket, pickTable: pickTable);
    try {
      if (now == null || !context.mounted) return null;
      return await showCharge(
        context,
        ChargeTarget.bill(
          now,
          tableLabel: now.tableId == ticket.tableId ? tableLabel : null,
        ),
        presentDoneCard: presentDoneCard,
        onPrinterSettings: onPrinterSettings,
        onDone: onDone,
        refusalRead: true,
      );
    } finally {
      // "Take the payment anyway" was said of this Charge, not of the next.
      core.chargeOver(ticketId: ticket.id);
    }
  }
  // Sent and never answered: it may be on the list a second time, and paid.
  if (target case BillChargeTarget(
    :final ticket,
    :final tableLabel,
  ) when ticket.maybeThere && !refusalRead) {
    final core = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(bridgeProvider);
    final now = await sureBeforeCharge(context, ticket);
    try {
      if (now == null || !context.mounted) return null;
      return await showCharge(
        context,
        ChargeTarget.bill(
          now,
          tableLabel: now.tableId == ticket.tableId ? tableLabel : null,
        ),
        presentDoneCard: presentDoneCard,
        onPrinterSettings: onPrinterSettings,
        onDone: onDone,
        refusalRead: true,
      );
    } finally {
      // "Charge anyway" was said of this Charge, not of the next one.
      core.chargeOver(ticketId: ticket.id);
    }
  }
  final container = ProviderScope.containerOf(context, listen: false);
  // Every way to a bill's payment comes through here, a bill just sent again
  // too: one that is paid is not asked for a second time.
  if (target case BillChargeTarget(:final ticket)) {
    if (billPaidWord(container.read(bridgeProvider), ticket.id)
        case final paid?) {
      container
          .read(appToastProvider.notifier)
          .show(paid, tone: ChipTone.success, icon: 'checkmark.circle');
      return null;
    }
  }
  // Hold the session for the whole presentation, not just while the sheet is
  // mounted: a sheet put away while the charge is landing (a scrim tap that
  // slipped past the lock, a drag) must still hand its outcome to the Done
  // flow — the money is taken either way.
  final open = container.read(chargeOpenProvider.notifier);
  // The second tap of a double tap lands before the first one's Charge covers
  // the button: one sale has one Charge.
  if (open._targets.any(target.sameSale)) return null;
  final hold = container.listen(checkoutProvider, (_, _) {});
  // The bill is this device's while the sheet is up, where the shop has a main
  // device.
  final bill = container.listen(hubHoldProvider, (_, _) {});
  final bridge = container.read(bridgeProvider);
  final session = container.read(checkoutProvider.notifier);
  final presented = session.present();
  // A payment is being taken from here until the money has landed or the
  // teller put Charge away: whatever must not interrupt one waits on this.
  open._opened(target);
  // Sell can go with Charge still a page of it (the till closed on another
  // tab, a sign-out): that page never answers, so its going is the answer. A
  // resized window builds the sheet anew on a route that is still there.
  final gone = Completer<ChargeOutcome?>();
  ModalRoute<Object?>? route;
  void left() => scheduleMicrotask(() {
    if (!(route?.isActive ?? false) && !gone.isCompleted) gone.complete();
  });
  Widget sheet(BuildContext context) {
    route = ModalRoute.of(context);
    return ChargeSheet(target: target, onGone: left);
  }

  ChargeOutcome? outcome;
  var letGo = true;
  var paidAlready = false;
  try {
    // A tablet's centred modal, unless the screen hosts its sheets in a
    // panel (the Sell screen's Fast mode): then Charge replaces the menu
    // beside the cart, as the sheet it is everywhere else.
    outcome = await Future.any([
      gone.future,
      if (MadarLayout.of(context).isTablet &&
          MadarPanelHost.maybeOf(context) == null)
        _showChargeModal(context, sheet)
      else
        showMadarSheet<ChargeOutcome>(
          context,
          size: SheetSize.large,
          builder: sheet,
        ),
    ]);
    outcome ??= await session.settledOutcome(presented);
  } finally {
    if (outcome == null) {
      letGo = hubLetGoOf(bridge, target);
    }
    // The screen may have gone with the app's own container.
    if (context.mounted) {
      final last = container.read(checkoutProvider);
      paidAlready = outcome == null && last.paidAlready;
      // Refused while this was up, and taken anyway on a person's word.
      if (last.target case BillChargeTarget(
        :final ticket,
      ) when ticket.refused != null && !refusalRead) {
        bridge.chargeOver(ticketId: ticket.id);
      }
    } else if (target case BillChargeTarget(
      :final ticket,
    ) when !refusalRead) {
      bridge.chargeOver(ticketId: ticket.id);
    }
    bill.close();
    session.putAway(presented);
    open._closed(target);
    hold.close();
  }
  if (paidAlready && context.mounted) {
    await showPaidAlready(context);
    return null;
  }
  // A card payment had started: what the machine did decides, and closing the
  // sheet does not.
  if (!letGo && context.mounted) {
    final nothing = await showMadarConfirm(
      context,
      title: chargeTr(bridge, 'hub.check_machine'),
      body: chargeTr(bridge, 'hub.payment_unknown_short'),
      confirmLabel: chargeTr(bridge, 'hub.machine_did_not'),
      cancelLabel: chargeTr(bridge, 'hub.machine_took'),
    );
    if (nothing) {
      hubDeclinedOf(bridge, target);
    } else if (context.mounted) {
      return await showCharge(
        context,
        target,
        presentDoneCard: presentDoneCard,
        onPrinterSettings: onPrinterSettings,
        onDone: onDone,
        refusalRead: true,
      );
    }
    return null;
  }
  final landed = outcome;
  if (landed != null && presentDoneCard && context.mounted) {
    // Where Charge was a page of the panel, Done is one too; everywhere else
    // it is the card.
    final done = MadarPanelHost.maybeOf(context) == null
        ? showDoneCard(context, landed, onPrinterSettings: onPrinterSettings)
        : showDonePage(context, landed, onPrinterSettings: onPrinterSettings);
    unawaited(done.then((result) => onDone?.call(landed, result)));
  }
  return outcome;
}

/// Whether a payment is being taken: true from the moment Charge is presented
/// ([showCharge], the one way in) until it is put away and any charge it
/// started has landed. The Done card that follows is not a payment.
///
/// Read by what must never interrupt a payment (the tap question).
final chargeOpenProvider = NotifierProvider<ChargeOpenNotifier, bool>(
  ChargeOpenNotifier.new,
);

/// Keeps the Charge presentations in flight; see [chargeOpenProvider].
class ChargeOpenNotifier extends Notifier<bool> {
  final List<ChargeTarget> _targets = [];

  @override
  bool build() => false;

  void _opened(ChargeTarget target) {
    _targets.add(target);
    state = true;
  }

  void _closed(ChargeTarget target) {
    _targets.remove(target);
    if (ref.mounted) state = _targets.isNotEmpty;
  }
}

/// Called with what the Done card decided, once it is gone.
typedef DoneCardCallback =
    void Function(ChargeOutcome outcome, DoneCardResult result);

/// The tablet presentation: a scrim and a centred card that hugs its
/// content up to [_modalHeightFraction] of the window.
Future<ChargeOutcome?> _showChargeModal(
  BuildContext context,
  WidgetBuilder sheet,
) {
  final colors = context.madarColors;
  final dark = Theme.of(context).brightness == Brightness.dark;
  // The shared dialog presenter owns the dim (scrim.dart): claimed on push,
  // handed on the moment the modal starts to leave — so a sheet raised from
  // inside it never dims twice, and the Done card that follows it never
  // lands on an undimmed flash or on the modal's fading barrier.
  return showMadarDialogSurface<ChargeOutcome>(
    context,
    // A Builder, so the read of the keyboard inset is a widget dependency
    // and the card re-lays when the keyboard comes and goes — the route's
    // page builder alone runs once.
    pageBuilder: (context) => Builder(
      builder: (context) {
        final window = MediaQuery.sizeOf(context);
        // The keyboard the amount field raises takes the bottom of the window;
        // the card shrinks to what is left above it, and the Charge bar at
        // its foot stays in reach — on a 10.2" iPad in landscape the keys
        // would otherwise cover it.
        final keyboard = MediaQuery.viewInsetsOf(context).bottom;
        final maxHeight = math.min(
          (window.height - keyboard) * _modalHeightFraction,
          _modalMaxHeight,
        );
        return MadarKeyboardInset(
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: math.min(_modalWidth, window.width - Space.xl * 2),
                  maxHeight: maxHeight,
                  minHeight: maxHeight,
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(Radii.sheet),
                      boxShadow: MadarElevation.raised.shadows(
                        colors,
                        dark: dark,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(Radii.sheet),
                      child: sheet(context),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}

/// THE tender drawer — one for a counter cart, a table's bill and an online
/// order. Cash is preselected; Exact is the loudest thing and charges
/// directly; the bar at the foot stays dimmed until a tender is picked or
/// typed. Discount, member and tip live here, quietly, and only where the
/// bridge call behind the caller can carry them.
///
/// Owns its [checkoutProvider] session (autoDispose): starts it on mount,
/// pops with the [ChargeOutcome] the moment the charge has landed and the
/// Taking the customer off a sale: no points earned, no reward applied.
/// Reversible only by scanning them again, which needs the card or the phone
/// back in hand — so it asks first.
Future<void> _confirmRemoveMember(
  BuildContext context,
  MadarBridge bridge,
  VoidCallback clear,
) async {
  if (kEdition) return;
  final ok = await showMadarConfirm(
    context,
    title: bridge.tr(key: 'loyalty.remove_title'),
    body: bridge.tr(key: 'loyalty.remove_body'),
    confirmLabel: bridge.tr(key: 'loyalty.remove'),
    cancelLabel: bridge.tr(key: 'common.cancel'),
  );
  if (ok) clear();
}

/// auto-print has answered.
class ChargeSheet extends ConsumerStatefulWidget {
  const ChargeSheet({required this.target, this.onGone, super.key});

  final ChargeTarget target;

  /// This sheet left the tree, however it went.
  final VoidCallback? onGone;

  @override
  ConsumerState<ChargeSheet> createState() => _ChargeSheetState();
}

class _ChargeSheetState extends ConsumerState<ChargeSheet> {
  bool _popped = false;

  /// Whether a change of tender scrolls the sheet to its foot: only in the
  /// one column that pins its bar (a phone's sheet, a portrait panel), whose
  /// foot IS the change figure. The start column of two ends in the discount
  /// and the customer, so following its foot scrolled the amount field out of
  /// view the moment a figure was typed with the keyboard up; and a sheet
  /// short enough to scroll as one keeps the field being typed in on screen.
  bool _followsFoot = false;
  final ScrollController _scroll = ScrollController();

  /// "Who's serving?" on a branch that asks: who to offer, from the core's
  /// local rows, read once as the sheet opens.
  late final TellerPick _pick = ref.read(bridgeProvider).tellerPick();

  /// No tender until the question is answered — one person picked, or a
  /// split the core calls ready (every unit has a person, the tip adds up).
  /// The gate, here; the core holds the same line again at checkout. The
  /// answer itself lives in [whoServingProvider]: never preselected, never
  /// carried to another sheet or sale.
  /// Whether this sheet asks "Who's serving?". A branch that names counter
  /// sales and bills at the handover still asks for an online order here
  /// (it has no handover on the till).
  bool get _asks => widget.target is OnlineChargeTarget
      ? _pick.requiredOnline
      : _pick.required_;

  bool _lockedFor(WhoServingState who) => _asks && !who.answered;

  /// Holds the sheet's keys with a hardware keyboard: F1… pick the payment
  /// method, 1–9 pick who's serving, a digit starts the cash received, Space
  /// is Exact and Enter charges. It shows nothing: with no keyboard attached
  /// the sheet is as it was.
  final FocusNode _keys = FocusNode(debugLabel: 'charge-keys');

  /// The cash-received field's focus, so a digit typed anywhere starts it.
  final FocusNode _amountFocus = FocusNode(debugLabel: 'charge-amount');

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    _scroll.dispose();
    _keys.dispose();
    _amountFocus.dispose();
    widget.onGone?.call();
    super.dispose();
  }

  /// A key, from the keyboard itself (see [madarKeysAreFor]): taken (true)
  /// when the sheet used it.
  bool _onHardwareKey(KeyEvent event) =>
      _onKey(event) == KeyEventResult.handled;

  /// The people "Who's serving?" shows, in the order their tiles stand.
  List<PickPerson> _peopleShown(WhoServingState who) => [
    ..._pick.primary,
    if (_pick.mode == PickMode.focused && who.showMore) ..._pick.more,
  ];

  KeyEventResult _onKey(KeyEvent event) {
    // A computer only, and only while nothing is over the sheet (a manager's
    // PIN, the customer search): those have the keys then.
    if (!mounted ||
        event is KeyUpEvent ||
        _popped ||
        !madarKeysAreFor(context, _keys)) {
      return KeyEventResult.ignored;
    }
    final s = ref.read(checkoutProvider);
    // Money is moving: nothing more is taken.
    if (s.block == ChargeBlock.charging) return KeyEventResult.ignored;
    final notifier = ref.read(checkoutProvider.notifier);
    final serving = ref.read(whoServingProvider);
    final locked = _lockedFor(serving);
    final repeat = event is KeyRepeatEvent;
    final pressed = HardwareKeyboard.instance;
    final typing = madarTyping();

    // F1…: the payment methods, in the order their tiles stand. They work
    // while an amount is being typed too.
    if (madarFunctionKeyOf(event) case final n?) {
      if (!locked &&
          !repeat &&
          !s.splitMode &&
          s.takesTender &&
          n <= s.paymentMethods.length) {
        notifier.selectMethod(s.paymentMethods[n - 1].id);
      }
      return KeyEventResult.handled;
    }
    // Who's serving: the number row's 1–9 pick the person, and pick again
    // to change it (owner, 2026-12-05: "the numbers work once"); the
    // numeric keypad is for money. Alt+1–9 picks even from inside the
    // amount (never the keypad's: Alt + keypad digits type a character on
    // Windows).
    final digit = madarDigitOf(event);
    final numpad = madarOnNumpad(event);
    final asks = _asks && !serving.split;
    if (digit != null &&
        digit >= 1 &&
        asks &&
        !numpad &&
        (pressed.isAltPressed || !typing)) {
      final people = _peopleShown(serving);
      if (!repeat && digit <= people.length) {
        ref.read(whoServingProvider.notifier).pick(people[digit - 1].userId);
      }
      return KeyEventResult.handled;
    }
    // A field has the keyboard (the amount, a tip): its keys are its own, and
    // the amount's Enter is its `onSubmitted`.
    if (typing) return KeyEventResult.ignored;
    if (pressed.isControlPressed ||
        pressed.isMetaPressed ||
        pressed.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final cash = s.takesTender && s.isCash && !s.splitMode;
    // A digit starts the cash received: it lands in the field, which takes
    // the rest of the figure. The keypad's always; the number row's only
    // where it picks nobody. Before a person is picked too: the bar still
    // waits for one.
    if (digit != null && cash && (numpad || !asks)) {
      notifier.setTendered(textToMinor('$digit'));
      _amountFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (locked) return KeyEventResult.ignored;
    if (madarIsEnter(event)) {
      if (!repeat) _chargeFromKey();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.space) {
      if (!repeat && cash && s.canChargeExact) {
        unawaited(_chargeExactGated(context, notifier));
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Enter: the bar's own tap, when the bar could be tapped.
  void _chargeFromKey() {
    final s = ref.read(checkoutProvider);
    if (s.block != ChargeBlock.none ||
        _lockedFor(ref.read(whoServingProvider))) {
      return;
    }
    unawaited(_chargeGated(context, ref.read(checkoutProvider.notifier)));
  }

  /// Bring the foot of the sheet into view — the change figure lives there,
  /// and a member's reward rows can push it under the bar.
  void _revealFoot() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final end = _scroll.position.maxScrollExtent;
      if (end <= 0) return;
      _scroll.animateTo(
        end,
        duration: MotionSpec.standardDuration,
        curve: MotionSpec.standardCurve,
      );
    });
  }

  @override
  void initState() {
    super.initState();
    if (madarOnDesktop) HardwareKeyboard.instance.addHandler(_onHardwareKey);
    // Post-frame: notifier writes during initState land mid-build (crash).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // "Never preselected": a sheet closed without charging left its pick
      // standing, and the next sheet — often another order, resumed from
      // the parked strip — opened with that person already credited.
      ref.read(whoServingProvider.notifier).clear();
      unawaited(ref.read(checkoutProvider.notifier).start(widget.target));
    });
  }

  void _resolve(ChargeOutcome? outcome) {
    if (_popped || !mounted) return;
    // A landed outcome still counts as "charging" (nothing else may close the
    // sheet), so the PopScope would refuse this close too. Mark it resolved,
    // rebuild so the scope lets go, then close after that frame. The sale is
    // done: its person goes with it.
    ref.read(whoServingProvider.notifier).clear();
    setState(() => _popped = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) MadarSheet.close(context, outcome);
    });
  }

  @override
  Widget build(BuildContext context) {
    // The drawer pops the moment the money is taken. The receipt prints in
    // the background; the outcome carries that job to the Done card, so a
    // slow printer never holds the sale open.
    ref.listen(checkoutProvider.select((s) => s.outcome), (_, outcome) {
      // Another Charge may be up over this one: its sale is not this one's.
      if (outcome != null && outcome.target.sameSale(widget.target)) {
        _resolve(outcome);
      }
    });
    // Somebody has the money of this bill already: nothing is left to charge.
    ref.listen(checkoutProvider.select((s) => s.paidAlready), (_, paid) {
      if (paid) _resolve(null);
    });
    // Anything that changes what is owed or handed over moves the figure
    // the teller reads next to the foot of the sheet; follow it there.
    ref.listen(
      checkoutProvider.select(
        (s) => (s.tenderedMinor, s.tipOpen, s.splitMode, s.loyaltyMember?.id),
      ),
      (_, _) {
        if (_followsFoot) _revealFoot();
      },
    );
    // The tip by person follows the tip the tender holds.
    ref.listen(checkoutProvider.select((s) => s.tipMinor), (_, tip) {
      ref.read(whoServingProvider.notifier).setTip(tip);
    });
    final colors = context.madarColors;
    final bridge = ref.bridge;
    // "Who's serving?" as this sheet holds it: one person, or a split.
    final serving = ref.watch(whoServingProvider);
    final servingNotifier = ref.read(whoServingProvider.notifier);
    // The drawer renders nearly every session field — the one legitimate
    // whole-state watch; the leaf widgets receive plain data below.
    final s = ref.watch(checkoutProvider);
    final notifier = ref.read(checkoutProvider.notifier);
    // Another till is being paid for this bill, or no main device yet.
    final elsewhere = ref.watch(hubHoldProvider.select(hubBlocks));
    final hubNote = ref.watch(hubHoldProvider.select(hubSpeaks))
        ? const HubHoldPanel()
        : null;
    // Refused while the sheet was up, or once more: the ways on, right here.
    final refusedNote = switch (s.target) {
      BillChargeTarget(:final ticket, :final tableLabel)
          when ticket.refused != null && s.error != null =>
        RefusedBillNotice(
          ticket: ticket,
          onChanged: (t) => unawaited(
            billPaidWord(bridge, t.id) != null
                ? Navigator.of(context).maybePop()
                : notifier.start(BillChargeTarget(t, tableLabel: tableLabel)),
          ),
          onTake: (t) => unawaited(
            notifier.start(BillChargeTarget(t, tableLabel: tableLabel)),
          ),
        ),
      _ => null,
    };
    final layout = MadarLayout.of(context);
    String tr(String key) => chargeTr(bridge, key);

    final block = s.block;
    // Every dimmed state says why — a grey bar with no words was the audit's
    // "Charge dim, no reason".
    final reason = switch (block) {
      ChargeBlock.noTill => bridge.tr(key: 'waiter.need_shift'),
      ChargeBlock.noMethods => tr('charge.no_methods'),
      ChargeBlock.needTender when s.splitMode => tr('charge.reason_split'),
      ChargeBlock.needTender when s.isCash => tr('charge.reason_cash'),
      ChargeBlock.needTender => tr('charge.reason_method'),
      _ => null,
    };
    // Money is moving: nothing may close the drawer until it has landed — not
    // the close tile, not system back, not the tablet's scrim.
    final paying = block == ChargeBlock.charging;

    // An online order takes no tender, but it still has a person: its quiet
    // rows are the customer row alone. None opens while money is moving: a
    // pick made then would land after the sale.
    final quiet = s.takesTender || bridge.can(cap: Cap.customersAttach)
        ? _QuietRows(
            state: s,
            tr: tr,
            bridge: bridge,
            pickedDiscount: notifier.pickedDiscount,
            onDiscount: () => unawaited(_pickDiscount(context, s)),
            onMember: () => unawaited(
              showMadarSheet<void>(
                context,
                size: SheetSize.hug,
                maxWidth: Responsive.sheetCompactMaxWidth,
                builder: (_) => kEdition
                    ? const SizedBox.shrink()
                    : const LoyaltyScanSheet(),
              ),
            ),
            onRemoveMember: () => unawaited(
              _confirmRemoveMember(context, bridge, notifier.clearLoyalty),
            ),
            onCustomer: () => unawaited(
              showMadarSheet<void>(
                context,
                size: SheetSize.hug,
                maxWidth: Responsive.sheetCompactMaxWidth,
                // An online order already names a phone: search starts there.
                builder: (_) => CustomerSheet(
                  initialQuery: switch (s.target) {
                    OnlineChargeTarget(:final order) => order.customerPhone,
                    _ => null,
                  },
                ),
              ),
            ),
            // The customer and the member are one person: taking them off a
            // sale with a member on it asks first, as the member's row does.
            onRemoveCustomer: kEdition || s.loyaltyMember == null
                ? notifier.clearCustomer
                : () => unawaited(
                    _confirmRemoveMember(
                      context,
                      bridge,
                      notifier.clearLoyalty,
                    ),
                  ),
            onUseLoyalty: () => unawaited(notifier.useCustomerLoyalty()),
            onToggleReward: notifier.toggleReward,
            onChooseRewardTrack: notifier.chooseRewardTrack,
            onToggleGift: notifier.toggleGift,
            // Read only while a gift is on offer: nothing else here needs it.
            giftReachable:
                !(s.giftBoard?.open ?? false) ||
                ref.watch(tillConnectionProvider.select((c) => c.isOnline)),
            onOpenTip: notifier.openTip,
            onCloseTip: notifier.closeTip,
            onTip: notifier.setTip,
            onTipMethod: notifier.setTipMethod,
            onWaiveService: (waive) => notifier.setWaiveService(waive: waive),
          )
        : null;
    // One arrangement for the box Charge is given (see [chargeTwoColumns]).
    Widget arrange(double width, double height) {
      final wide = chargeTwoColumns(width, MediaQuery.textScalerOf(context));
      _followsFoot = !wide && height >= _chargeScrollsAsOneBelow;
      // A narrow box (a phone's sheet, a portrait tablet's panel) keeps the
      // phone's 16 inset: 24 either side of a 355 panel leaves the cash row 307.
      final pad = layout.isPhone || width < Responsive.tablet
          ? Space.lg
          : Space.xl;
      // A page of the Sell screen's panel fills it, the bar at its foot where
      // the cart's own Charge is; a sheet hugs what it holds.
      final fills = MadarPanelHost.isPanelPage(context);
      final tender = <Widget>[
        if (s.paymentMethods.length >= 2)
          _MethodsRow(
            state: s,
            tr: tr,
            onSelect: notifier.selectMethod,
            onToggleSplit: notifier.toggleSplit,
          ),
        if (s.splitMode)
          _SplitAllocator(
            state: s,
            remainingLabel: bridge.tr(key: 'order.split_remaining'),
            restLabel: tr('charge.rest_here'),
            onAmount: notifier.setSplitAmount,
            onRest: notifier.fillSplitRest,
          )
        else if (s.takesTender && s.isCash)
          _CashSection(
            state: s,
            tr: tr,
            bridge: bridge,
            layout: layout,
            showChange: !wide,
            amountFocus: _amountFocus,
            // A computer's Enter. On a tablet the number pad's own done key
            // must never take the money.
            onSubmitted: madarOnDesktop ? _chargeFromKey : null,
            onTendered: notifier.setTendered,
            onExact: () => unawaited(_chargeExactGated(context, notifier)),
          ),
      ];
      final locked = _lockedFor(serving);
      // Until someone is picked every tender control is inert and dimmed —
      // methods, cash, Exact, split — and the bar below stays dark. The line
      // under the people says why.
      Widget lockedTender(double spacing) => IgnorePointer(
        ignoring: locked,
        child: ExcludeSemantics(
          excluding: locked,
          child: AnimatedOpacity(
            opacity: locked ? Opacities.disabled : 1,
            duration: motionReduced(context)
                ? Duration.zero
                : MotionSpec.standardDuration,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: spacing,
              children: tender,
            ),
          ),
        ),
      );
      final view = serving.view;
      String? nameOf(String? id) => id == null
          ? null
          : [
              ..._pick.primary,
              ..._pick.more,
            ].where((p) => p.userId == id).map((p) => p.name).firstOrNull;
      final who = _asks
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.md,
              children: [
                WhoServing(
                  pick: _pick,
                  picked: serving.picked,
                  expanded: serving.showMore,
                  keyHints: true,
                  split: serving.split,
                  units: {
                    for (final p in view?.people ?? const <ServePersonView>[])
                      p.userId: p.units,
                  },
                  tr: tr,
                  onPick: servingNotifier.pick,
                  onToggleMore: servingNotifier.toggleMore,
                  onToggleSplit: () => serving.split
                      ? servingNotifier.closeSplit()
                      : servingNotifier.openSplit(
                          widget.target,
                          tipMinor: s.tipMinor,
                        ),
                ),
                if (serving.split && view != null)
                  ServeSplitPanel(
                    view: view,
                    active: serving.picked,
                    activeName: nameOf(serving.picked),
                    divided: serving.divided,
                    currency: s.currency,
                    tr: tr,
                    money: (minor) => bridge.formatMoney(
                      minor: minor,
                      currency: s.currency,
                      signed: false,
                    ),
                    onPaint: servingNotifier.paint,
                    onRest: servingNotifier.restToActive,
                    onToggleDivide: servingNotifier.toggleDivide,
                    onUnits: servingNotifier.setUnits,
                    onAddActive: servingNotifier.addActiveTo,
                    onRemovePerson: servingNotifier.removePerson,
                    onTip: servingNotifier.setTipFor,
                  ),
              ],
            )
          : null;
      // A refused bill's note says it already, with its ways on.
      final error = s.error == null || refusedNote != null
          ? null
          : NoticeBanner(
              text: s.error!.of(bridge),
              tone: ChipTone.danger,
              icon: 'exclamationmark.circle',
            );
      final bar = MadarKeyHint(
        keys: 'Enter',
        child: MadarMoneyBar(
          label: tr('charge.title'),
          amountMinor: s.chargeTotalMinor,
          currency: s.currency,
          enabled: block == ChargeBlock.none && !locked && !elsewhere,
          loading: paying || block == ChargeBlock.loading,
          // Locked for a person: the figure stays on the bar (the total is
          // still in view) and the section above says what is missing — unless
          // the till itself cannot charge (no till, no methods), which still
          // says so.
          reason: locked && block == ChargeBlock.needTender ? null : reason,
          onTap: () => unawaited(_chargeGated(context, notifier)),
        ),
      );
      final oneMethod =
          s.paymentMethods.length == 1 && s.effectiveMethod != null
          // One method: no grid — the bar names it.
          ? Text(
              s.effectiveMethod!.name,
              textAlign: TextAlign.center,
              style: MadarType.bodySm.copyWith(color: colors.textMuted),
            )
          : null;
      final header = _ChargeHeader(
        target: widget.target,
        tr: tr,
        bridge: bridge,
        closing: !paying,
        onClose: () => Navigator.of(context).maybePop(),
      );

      final Widget body;
      if (wide) {
        // iPad / desktop: two columns. Start — how they pay: the methods, the
        // cash notes and the amount, then discount · member · tip. End — the
        // figures a teller reads aloud (total, received, change) over the one
        // Charge, which never scrolls away.
        body = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(pad, pad, pad, Space.lg),
              child: header,
            ),
            const MadarHairline(),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      controller: _scroll,
                      padding: EdgeInsetsDirectional.all(pad),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: Space.xl,
                        children: [
                          ?who,
                          if (tender.isNotEmpty) lockedTender(Space.xl),
                          if (quiet != null)
                            IgnorePointer(ignoring: paying, child: quiet),
                        ],
                      ),
                    ),
                  ),
                  const VerticalDivider(width: 1, thickness: 1),
                  SizedBox(
                    width: _readoutWidth,
                    child: ColoredBox(
                      color: colors.bg,
                      child: Padding(
                        padding: EdgeInsetsDirectional.all(pad),
                        child: LayoutBuilder(
                          builder: (context, column) {
                            final figures = <Widget>[
                              _Hero(
                                state: s,
                                tr: tr,
                                bridge: bridge,
                                flat: true,
                              ),
                              if (!s.splitMode && s.takesTender && s.isCash)
                                _Readout(state: s, bridge: bridge),
                            ];
                            // Too short to pin the bar under the figures (the
                            // keyboard up on a 768-tall screen): they scroll
                            // together. Nothing here holds the keyboard's
                            // focus, so the swap costs nothing.
                            if (column.maxHeight <
                                _readoutScrollsBelow +
                                    (refusedNote == null
                                        ? 0
                                        : _refusedNoteHeight)) {
                              return SingleChildScrollView(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  spacing: Space.lg,
                                  children: [
                                    ...figures,
                                    ?error,
                                    ?hubNote,
                                    ?refusedNote,
                                    bar,
                                    ?oneMethod,
                                  ],
                                ),
                              );
                            }
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              spacing: Space.lg,
                              children: [
                                // The figures scroll if they must (the card
                                // shrunk above a keyboard on a small iPad);
                                // the bar does not.
                                Expanded(
                                  child: SingleChildScrollView(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      spacing: Space.lg,
                                      children: figures,
                                    ),
                                  ),
                                ),
                                ?error,
                                ?hubNote,
                                ?refusedNote,
                                bar,
                                ?oneMethod,
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      } else {
        // Short (the keyboard up in a small window): the header and the bar
        // go into what scrolls, so the field being typed in has the page.
        // What is between them keeps its place in the tree either way: the
        // amount field must keep its focus when the keyboard it raised makes
        // the sheet short.
        final short = height < _chargeScrollsAsOneBelow;
        const gap = SizedBox(height: Space.lg);
        final foot = <Widget>[
          // Pinned with the bar: money is not taken for a bill another till is
          // being paid for, so it must be read without scrolling.
          if (hubNote != null) ...[gap, hubNote],
          if (refusedNote != null) ...[gap, refusedNote],
          gap,
          bar,
          if (oneMethod != null) ...[gap, oneMethod],
        ];
        body = Padding(
          padding: EdgeInsetsDirectional.all(pad),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!short) ...[header, gap],
              Flexible(
                key: const ValueKey('charge-scroll'),
                fit: fills ? FlexFit.tight : FlexFit.loose,
                child: SingleChildScrollView(
                  controller: _scroll,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (short) ...[header, gap],
                      Column(
                        key: const ValueKey('charge-content'),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: Space.lg,
                        children: [
                          ?who,
                          _Hero(state: s, tr: tr, bridge: bridge),
                          if (quiet != null)
                            IgnorePointer(ignoring: paying, child: quiet),
                          if (tender.isNotEmpty) lockedTender(Space.lg),
                          ?error,
                        ],
                      ),
                      if (short) ...foot,
                    ],
                  ),
                ),
              ),
              if (!short) ...foot,
            ],
          ),
        );
      }

      return body;
    }

    return PopScope<Object?>(
      canPop: !paying || _popped,
      child: Focus(
        focusNode: _keys,
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, box) => arrange(box.maxWidth, box.maxHeight),
        ),
      ),
    );
  }

  /// Charge — but a DISCOUNT ON THIS BILL is a discount, and it answers to the
  /// same three capabilities and the same per-person caps a counter sale does.
  /// Over the cap, a manager types their PIN here, before anything is queued;
  /// refused outright, the drawer stays open and the bar says why.
  ///
  /// The core asks again when it builds the settle, and the server asks a third
  /// time at replay — this is the prompt, not the lock.
  Future<void> _chargeGated(
    BuildContext context,
    CheckoutNotifier notifier,
  ) async {
    if (hubBlocks(ref.read(hubHoldProvider))) return;
    final decision = notifier.billDiscountDecision();
    if (decision != null && decision.outcome == 'deny') {
      notifier.showDiscountRefusal(decision.reason);
      return;
    }
    if (decision != null && decision.outcome == 'needs_approval') {
      final approval = await askManagerWith(
        context,
        reason: decision.reason,
        approve: notifier.approveBillDiscount,
      );
      if (approval == null || !mounted) return;
      notifier.setBillDiscountApproval(approval);
    }
    if (!ref.read(checkoutProvider).cashOnly) {
      ref.read(hubHoldProvider.notifier).cardStarted();
    }
    final serving = ref.read(whoServingProvider);
    await notifier.charge(
      soldBy: serving.soldBy,
      serveSplit: serving.serveSplit,
    );
  }

  /// Exact — the lit primary and the desktop Space key — through the SAME
  /// gate as the bar (TILL-3): the tender is set to what is due, then a
  /// bill's over-cap discount asks the manager before the money is taken.
  /// Exact used to go straight to the charge, so the settle was refused with
  /// an error instead of the PIN sheet.
  Future<void> _chargeExactGated(
    BuildContext context,
    CheckoutNotifier notifier,
  ) async {
    final s = ref.read(checkoutProvider);
    if (!s.canChargeExact) return;
    notifier.setTendered(s.dueCashMinor);
    await _chargeGated(context, notifier);
  }

  /// The discount picker: No discount + every active discount as chips.
  /// The cart's applies live in the core; a bill's is a pick the server
  /// applies at settle.
  Future<void> _pickDiscount(BuildContext context, CheckoutState s) async {
    final notifier = ref.read(checkoutProvider.notifier);
    if (!s.isBill) {
      // The cart's: preset, amount or percent, each capped per person.
      final changed = await showCartDiscountSheet(
        context,
        ref,
        presets: s.discounts,
        currency: s.currency,
        tableId: s.cartTableId,
      );
      if (changed) await notifier.reloadCartDiscount();
      return;
    }
    final picked = await showMadarSheet<_DiscountPick>(
      context,
      size: SheetSize.hug,
      maxWidth: Responsive.sheetCompactMaxWidth,
      builder: (_) => _DiscountSheet(
        discounts: s.discounts.where((d) => d.isActive).toList(),
        current: notifier.pickedDiscount?.id,
      ),
    );
    if (picked == null) return;
    if (s.isBill) {
      notifier.setBillDiscount(picked.discount);
    } else {
      await notifier.setDiscount(picked.discount?.id);
    }
  }
}

// ── Header ───────────────────────────────────────────────────────────────

/// "Charge · T5" with the bill's ref beside it; "Charge · Takeaway" for a
/// cart; "Charge · #D-118" with the customer under it for an online order.
class _ChargeHeader extends StatelessWidget {
  const _ChargeHeader({
    required this.target,
    required this.tr,
    required this.bridge,
    required this.onClose,
    this.closing = true,
  });

  final ChargeTarget target;
  final String Function(String) tr;
  final MadarBridge bridge;
  final VoidCallback onClose;

  /// False while a charge is in flight — the close tile is disabled.
  final bool closing;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final (String? ref, String? word, String? sub) = switch (target) {
      CartChargeTarget(:final label) => (
        null,
        label ?? tr('charge.takeaway'),
        null,
      ),
      BillChargeTarget(:final ticket, :final tableLabel) => (
        tableLabel ?? ticket.ticketRef,
        null,
        tableLabel != null && ticket.ticketRef != null
            ? '${tr('charge.bill')} ${ticket.ticketRef}'
            : ticket.customerName,
      ),
      OnlineChargeTarget(:final order) => (
        order.number ??
            order.orderRef ??
            '#${order.id.substring(0, order.id.length.clamp(0, 6))}',
        null,
        [
          order.customerName,
          order.customerPhone,
          bridge.tr(key: 'delivery.${order.channel}'),
        ].where((p) => p.isNotEmpty).join(' · '),
      ),
    };
    final title = MadarType.h2.copyWith(color: colors.textPrimary);
    return Row(
      spacing: Space.md,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              MadarClippedText.rich(
                TextSpan(
                  children: [
                    TextSpan(text: '${tr('charge.title')} · '),
                    if (ref != null)
                      // The ref is a figure: mono, and an LTR island in both
                      // scripts.
                      WidgetSpan(
                        alignment: PlaceholderAlignment.baseline,
                        baseline: TextBaseline.alphabetic,
                        child: Text(
                          ref,
                          textDirection: TextDirection.ltr,
                          style: MadarType.moneyLg.copyWith(
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                    if (word != null) TextSpan(text: word),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: title,
              ),
              if (sub != null && sub.isNotEmpty)
                MadarClippedText(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MadarType.bodySm.copyWith(color: colors.textSecondary),
                ),
            ],
          ),
        ),
        MadarGlyphTile(
          glyph: MadarGlyph.close,
          semanticLabel: bridge.tr(key: 'common.cancel'),
          enabled: closing,
          onTap: onClose,
        ),
      ],
    );
  }
}

// ── Hero ─────────────────────────────────────────────────────────────────

/// TOTAL (or SUBTOTAL, on a bill) as the hero figure, with the one-line
/// breakdown under it worded per the tax policy.
class _Hero extends StatelessWidget {
  const _Hero({
    required this.state,
    required this.tr,
    required this.bridge,
    this.flat = false,
  });

  final CheckoutState state;
  final String Function(String) tr;
  final MadarBridge bridge;

  /// On the tablet's figures column, which is already the sunk ground: a
  /// surface card instead of a second grey box.
  final bool flat;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final s = state;
    final sum = s.summary;
    final phone = context.isPhone;
    // An LTR island, so "Subtotal 175.00" reads the right way round in Arabic.
    String money(int minor) => MadarFormat.ltr(Money.format(minor));

    // The breakdown, as "Subtotal 175.00 · Service 21.00 · VAT incl. 24.07".
    // Only lines that exist: a zero rate draws nothing.
    final parts = <String>[];
    // A counter sale's staff drinks, stated before the subtotal they already
    // left: the pool's comp as a discount, and what those lines still pay.
    // The core's figures (local, synchronous); nothing here adds money up.
    if (s.target case CartChargeTarget(:final tableId) when !kEdition) {
      CartStaffSummary? staff;
      try {
        staff = bridge.cartStaffSummary(tableId: tableId);
      } on Object {
        staff = null;
      }
      if (staff != null) {
        parts.add(
          '${bridge.tr(key: 'staff_pool.badge')} −${money(staff.compMinor)}',
        );
        if (staff.chargedMinor > 0) {
          parts.add(
            '${bridge.tr(key: 'staff_pool.line_extras')} '
            '${money(staff.chargedMinor)}',
          );
        }
      }
    }
    if (!s.heroIsSubtotal) {
      parts.add(
        '${bridge.tr(key: 'order.subtotal')} ${money(sum.subtotalMinor)}',
      );
      if (sum.discountMinor > 0) {
        parts.add(
          '${bridge.tr(key: 'order.discount')} −${money(sum.discountMinor)}',
        );
      }
      if (sum.serviceChargeMinor > 0) {
        parts.add(
          '${bridge.tr(key: 'order.service_charge')} '
          '${money(sum.serviceChargeMinor)}',
        );
      }
      if (!kEdition && sum.deliveryFeeMinor > 0) {
        parts.add(
          '${bridge.tr(key: 'receipt.delivery_fee')} '
          '${money(sum.deliveryFeeMinor)}',
        );
      }
      if (sum.taxMinor > 0) {
        final rate = s.taxRate > 0 ? ' ${Money.ratePercent(s.taxRate)}%' : '';
        parts.add(
          s.taxInclusive
              ? '${tr('charge.vat_included')}$rate ${money(sum.taxMinor)}'
              : '${bridge.tr(key: 'order.tax')}$rate +${money(sum.taxMinor)}',
        );
      }
    } else if (s.serviceChargeRate > 0 || !s.taxInclusive) {
      // A bill's hero is its subtotal; when the server will add on top of
      // it, say so rather than let the figure pass for a total.
      parts.add(tr('charge.subtotal_hint'));
    }

    return Container(
      padding: const EdgeInsetsDirectional.all(_heroPad),
      decoration: BoxDecoration(
        color: flat ? colors.surface : colors.bg,
        borderRadius: BorderRadius.circular(_heroRadius),
        border: flat ? Border.all(color: colors.borderLight) : null,
      ),
      child: Column(
        spacing: Space.xs,
        children: [
          _Eyebrow(bridge.tr(key: s.heroLabelKey)),
          // The figures roll as they change — the natives' numericText. One
          // line, scaled down before it ever wraps: "EGP 1,464.90" at 44 is
          // wider than the 340 figures column, and a figure broken over two
          // lines reads as two figures.
          FittedBox(
            fit: BoxFit.scaleDown,
            child: AnimatedMoneyText(
              s.dueMinor,
              currency: s.currency,
              style: MadarType.moneyDisplay.copyWith(
                fontSize: phone ? _heroPhone : _heroTablet,
                letterSpacing: -1,
                height: 1,
              ),
              color: colors.textPrimary,
            ),
          ),
          if (parts.isNotEmpty)
            Text(
              parts.join(' · '),
              textAlign: TextAlign.center,
              style: MadarType.bodySm.copyWith(color: colors.textSecondary),
            ),
        ],
      ),
    );
  }
}

/// A small label without a row of its own,
/// shrink-wrapped, so it can sit centred over the hero or at the end of the
/// change column where a row would have no width to fill.
class _Eyebrow extends StatelessWidget {
  const _Eyebrow(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 1,
    style: MadarType.bodySm.copyWith(color: context.madarColors.textSecondary),
  );
}

// ── Quiet rows: discount · member · tip ───────────────────────────────────

class _QuietRows extends StatelessWidget {
  const _QuietRows({
    required this.state,
    required this.tr,
    required this.bridge,
    required this.pickedDiscount,
    required this.onDiscount,
    required this.onMember,
    required this.onRemoveMember,
    required this.onCustomer,
    required this.onRemoveCustomer,
    required this.onUseLoyalty,
    required this.onToggleReward,
    required this.onChooseRewardTrack,
    required this.onToggleGift,
    required this.giftReachable,
    required this.onOpenTip,
    required this.onCloseTip,
    required this.onTip,
    required this.onTipMethod,
    required this.onWaiveService,
  });

  final CheckoutState state;
  final String Function(String) tr;
  final MadarBridge bridge;
  final DiscountView? pickedDiscount;
  final VoidCallback onDiscount;
  final VoidCallback onMember;
  final VoidCallback onRemoveMember;
  final VoidCallback onCustomer;
  final VoidCallback onRemoveCustomer;
  final VoidCallback onUseLoyalty;
  final ValueChanged<int> onToggleReward;
  final void Function(int line, int track) onChooseRewardTrack;
  final ValueChanged<int> onToggleGift;

  /// The server can be reached, so the birthday gift may be picked.
  final bool giftReachable;
  final VoidCallback onOpenTip;
  final VoidCallback onCloseTip;
  final ValueChanged<int> onTip;
  final ValueChanged<String> onTipMethod;
  final ValueChanged<bool> onWaiveService;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final s = state;
    // Presets, or a discount this person may type by hand.
    final hasDiscounts =
        s.discounts.any((d) => d.isActive) ||
        (!s.isBill &&
            [
              Cap.ordersDiscountManualAmount,
              Cap.ordersDiscountManualPercent,
            ].any((c) => bridge.can(cap: c) || bridge.canAskManager(cap: c)));
    final member = kEdition ? null : s.loyaltyMember;
    final rows = <Widget>[];

    // Discount — only when the branch has any. Order-level: that is all
    // the server has. On a bill too it is priced at once by the core, so the
    // row states what it takes off, the same figure the settle books.
    if (hasDiscounts) {
      final d = pickedDiscount;
      final off = s.summary.discountMinor;
      final cart = s.isBill || s.cartDiscount == null
          ? null
          : cartDiscountLabel(
              bridge,
              s.cartDiscount!,
              s.discounts,
              discountLabel,
            );
      final value = cart != null
          ? off > 0
                ? '$cart · −${MadarFormat.ltr(Money.format(off))}'
                : cart
          : d == null
          ? bridge.tr(key: 'order.no_discount')
          : s.isBill && off > 0
          ? '${discountLabel(d)} · −${MadarFormat.ltr(Money.format(off))}'
          : discountLabel(d);
      rows.add(
        _QuietRow(
          label: bridge.tr(key: 'order.discount'),
          value: value,
          onTap: onDiscount,
        ),
      );
    }

    // Service charge — a table's bill only, and only for someone whose
    // effective permissions include `orders:waive_service` (the core reads
    // them; the role's name is never consulted). Shown while there is a
    // charge to remove, or once it has been removed so it can be put back.
    final serviceOnBill = s.summary.serviceChargeMinor > 0 || s.waiveService;
    if (s.isBill && s.canWaiveService && serviceOnBill) {
      rows.add(
        _QuietRow(
          label: s.waiveService
              ? bridge.tr(key: 'checkout.service_removed_hint')
              : bridge.tr(key: 'order.service_charge'),
          value: s.waiveService
              ? bridge.tr(key: 'checkout.keep_service')
              : bridge.tr(key: 'checkout.remove_service'),
          onTap: () => onWaiveService(!s.waiveService),
        ),
      );
    }

    // Customer — every target, for someone who may attach one. Works
    // offline: a bill or an online order gets them as an op queued behind
    // the charge.
    if (bridge.can(cap: Cap.customersAttach)) {
      final customer = s.customer;
      rows.add(
        _QuietRow(
          label: bridge.tr(key: 'customers.attach'),
          value: customer == null
              ? bridge.tr(key: 'customers.search_hint')
              : customer.isMember
              ? '${customer.name} · ${bridge.tr(key: 'customers.member')}'
              : customer.name,
          // Nobody yet: pick one. Somebody: their card.
          onTap: customer == null
              ? onCustomer
              : () => unawaited(showCustomerCard(context, customer)),
          trailing: customer == null
              ? null
              : MadarGlyphTile(
                  glyph: MadarGlyph.close,
                  semanticLabel: bridge.tr(key: 'customers.remove'),
                  onTap: onRemoveCustomer,
                ),
        ),
      );
    }

    // An online order is finalized with a method and nothing else.
    if (!s.takesTender) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: rows,
      );
    }

    // The customer picked is a member: their rewards are one tap away, with
    // no card to scan a second time.
    if (!kEdition &&
        s.loyaltyOffered &&
        member == null &&
        s.customer?.loyaltyCustomerId != null) {
      rows.add(
        _LinkRow(
          label: bridge.tr(key: 'customers.use_loyalty'),
          onTap: onUseLoyalty,
        ),
      );
    }

    // Member — attach from here; the member card is the rows under it.
    // Only where a programme actually runs: in a shop with none, every scan
    // answers "no member", which reads as a broken till. The row names the
    // programme when the shop gave it a name.
    if (!kEdition && s.loyaltyOffered) {
      rows.add(
        _QuietRow(
          label: s.loyaltyProgramme?.programName.trim().isNotEmpty ?? false
              ? s.loyaltyProgramme!.programName
              : tr('charge.member'),
          value: member == null
              ? bridge.tr(key: 'loyalty.scan_card')
              : '${member.name} · ${member.balance} '
                    '${loyaltyUnit((k) => bridge.tr(key: k), member.mode)}',
          onTap: member == null ? onMember : null,
          trailing: member == null
              ? null
              : MadarGlyphTile(
                  glyph: MadarGlyph.close,
                  semanticLabel: bridge.tr(key: 'loyalty.remove'),
                  onTap: onRemoveMember,
                ),
        ),
      );
      // A card with several stamp tracks: one line each under the member.
      // A one-track card (or an older server) has none, and reads as before.
      for (final t in member?.tracks ?? const <LoyaltyTrackView>[]) {
        rows.add(
          _TrackLine(
            track: t,
            progress: loyaltyTrackProgress(
              (k) => bridge.tr(key: k),
              t.balance,
              t.size,
            ),
          ),
        );
      }
    }
    if (!kEdition && s.loyaltyOffered && member != null) {
      final board = s.rewardBoard;
      final claimable = [
        for (final l in board?.lines ?? const <RewardLineState>[])
          if (l.claimable || l.blockedReason != null) l,
      ];
      if (claimable.isEmpty) {
        rows.add(
          Padding(
            padding: const EdgeInsetsDirectional.only(bottom: Space.sm),
            child: Text(
              bridge.tr(key: 'loyalty.nothing_claimable'),
              style: MadarType.bodySm.copyWith(color: colors.textMuted),
            ),
          ),
        );
      } else {
        final tracked = member.tracks.isNotEmpty;
        for (final l in claimable) {
          rows.add(
            _RewardLine(
              name: s.rewardLines[l.line].name,
              costLabel: l.costLabel,
              costUnder: tracked,
              covered: l.units,
              quantity: s.rewardLines[l.line].qty,
              freeWord: tr('charge.free'),
              // The core's reason a row cannot take another: the shop's cap,
              // the balance. Said under the row, never guessed.
              reason: l.canAdd || l.units > 0 ? null : l.blockedReason,
              onTap: !l.claimable
                  ? null
                  // Two tracks could pay: the teller says which (D5).
                  : l.units == 0 && l.trackChoices.length > 1
                  ? () => unawaited(_chooseTrack(context, l, member))
                  : () => onToggleReward(l.line),
            ),
          );
        }
        final adjusted = board?.adjustedReason;
        rows.add(
          Padding(
            padding: const EdgeInsetsDirectional.only(bottom: Space.sm),
            child: Text(
              // What is left AFTER what is ticked — the number the customer
              // will ask about — and why a tap did not all go through. With
              // several tracks, each track's.
              tracked && (board?.tracksAfter.isNotEmpty ?? false)
                  ? '${[for (final t in board!.tracksAfter) '${t.name} ${t.balanceAfter} ${bridge.tr(key: 'loyalty.left')}'].join(' · ')}'
                        '${adjusted == null ? '' : ' · $adjusted'}'
                  : '${board?.balanceAfter ?? member.balance} '
                        '${loyaltyUnit((k) => bridge.tr(key: k), member.mode)} '
                        '${bridge.tr(key: 'loyalty.left')}'
                        '${adjusted == null ? '' : ' · $adjusted'}',
              style: MadarType.bodySm.copyWith(color: colors.textMuted),
            ),
          ),
        );
      }
      // The birthday gift: one free item, whatever it costs, no balance
      // spent. The teller picks the line (even a lone candidate: the gift
      // is the customer's to keep for another visit). Online only.
      if (s.giftBoard case final gift? when gift.open) {
        rows.add(
          Padding(
            padding: const EdgeInsetsDirectional.only(top: Space.sm),
            child: Text(
              gift.headline,
              style: MadarType.body.copyWith(
                fontWeight: FontWeight.w600,
                color: colors.accent,
              ),
            ),
          ),
        );
        for (final i in gift.eligible) {
          final l = s.rewardLines[i];
          rows.add(
            _RewardLine(
              name: l.name,
              costLabel: '',
              covered: gift.line == i ? 1 : 0,
              quantity: l.qty,
              freeWord: tr('charge.free'),
              reason: giftReachable
                  ? null
                  : bridge.tr(key: 'loyalty.gift_offline'),
              onTap: giftReachable ? () => onToggleGift(i) : null,
            ),
          );
        }
        if (gift.note case final why?) {
          rows.add(
            Padding(
              padding: const EdgeInsetsDirectional.only(bottom: Space.sm),
              child: Text(
                why,
                style: MadarType.bodySm.copyWith(color: colors.textMuted),
              ),
            ),
          );
        }
      }
    }

    // Tip — a quiet link until asked for (there is no tips flag to hide it
    // behind), then an amount row and, with several methods, which one
    // pays it.
    if (!s.tipOpen) {
      rows.add(_LinkRow(label: tr('charge.add_tip'), onTap: onOpenTip));
    } else {
      rows.add(
        Padding(
          padding: const EdgeInsetsDirectional.symmetric(vertical: Space.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.sm,
            children: [
              Row(
                spacing: Space.md,
                children: [
                  Text(
                    bridge.tr(key: 'order.tip'),
                    style: MadarType.title.copyWith(color: colors.textPrimary),
                  ),
                  Expanded(
                    child: MadarAmountField(
                      amountMinor: s.tipMinor,
                      onAmountMinor: onTip,
                      currencyCode: s.currency,
                      autofocus: true,
                    ),
                  ),
                  MadarGlyphTile(
                    glyph: MadarGlyph.close,
                    semanticLabel: tr('charge.remove_tip'),
                    size: MadarButtonSize.regular,
                    onTap: onCloseTip,
                  ),
                ],
              ),
              if (s.paymentMethods.length > 1)
                Wrap(
                  spacing: Space.sm,
                  runSpacing: Space.sm,
                  children: [
                    for (final m in s.paymentMethods)
                      MadarChip(
                        label: m.name,
                        glyph: paymentGlyph(m.icon),
                        selected: s.effectiveTipMethodId == m.id,
                        onTap: () => onTipMethod(m.id),
                      ),
                  ],
                ),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          rows[i],
          if (i < rows.length - 1) const MadarHairline.row(),
        ],
      ],
    );
  }
}

/// "Which card pays for it?": the tracks that can cover the line, none of them
/// preselected (no-preselect rule); a tap answers, a dismissal is no answer.
extension on _QuietRows {
  Future<void> _chooseTrack(
    BuildContext context,
    RewardLineState line,
    LoyaltyMemberView member,
  ) async {
    final track = await showMadarSheet<int>(
      context,
      size: SheetSize.hug,
      maxWidth: Responsive.sheetCompactMaxWidth,
      builder: (sheet) => Padding(
        padding: const EdgeInsetsDirectional.all(Space.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.sm,
          children: [
            Text(
              bridge.tr(key: 'loyalty.pick_track'),
              textAlign: TextAlign.center,
              style: MadarType.h3.copyWith(
                color: sheet.madarColors.textPrimary,
              ),
            ),
            for (final t in member.tracks)
              if (line.trackChoices.contains(t.position))
                MadarButton(
                  label: t.name,
                  variant: MadarButtonVariant.outline,
                  onTap: () => MadarSheet.close(sheet, t.position),
                ),
          ],
        ),
      ),
    );
    if (track != null) onChooseRewardTrack(line.line, track);
  }
}

/// One stamp track under the member: its colour, name and progress.
class _TrackLine extends StatelessWidget {
  const _TrackLine({required this.track, required this.progress});

  final LoyaltyTrackView track;
  final String progress;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final hex = int.tryParse(
      track.colour?.replaceFirst('#', '') ?? '',
      radix: 16,
    );
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: Space.xs),
      child: Row(
        spacing: Space.sm,
        children: [
          SizedBox.square(
            dimension: Space.sm,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: hex == null ? colors.accent : Color(0xFF000000 | hex),
              ),
            ),
          ),
          Expanded(
            child: MadarClippedText(
              track.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MadarType.bodySm.copyWith(color: colors.textSecondary),
            ),
          ),
          Text(
            progress,
            // "2 / 4" is a figure: it reads left to right in Arabic too.
            textDirection: TextDirection.ltr,
            style: MadarType.bodySm.copyWith(
              color: track.rewardsReady > 0
                  ? colors.success
                  : colors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

/// A 52 row: label at the start, the current value muted, a chevron when it
/// goes somewhere (or a supplied trailing control).
class _QuietRow extends StatelessWidget {
  const _QuietRow({
    required this.label,
    required this.value,
    this.onTap,
    this.trailing,
  });

  final String label;
  final String value;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final row = SizedBox(
      height: _quietRow,
      child: Row(
        spacing: Space.md,
        children: [
          Expanded(
            child: Text(
              label,
              style: MadarType.title.copyWith(color: colors.textPrimary),
            ),
          ),
          Flexible(
            child: MadarClippedText(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MadarType.body.copyWith(color: colors.textSecondary),
            ),
          ),
          if (trailing != null)
            trailing!
          else if (onTap != null)
            MadarGlyphIcon(
              MadarGlyph.chevronForward,
              size: IconSize.xl,
              color: colors.textMuted,
            ),
        ],
      ),
    );
    if (onTap == null) return row;
    return TactileScale(onTap: onTap, child: row);
  }
}

/// A link-weight row: ink words and a chevron. "Add tip ›".
class _LinkRow extends StatelessWidget {
  const _LinkRow({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return TactileScale(
      onTap: onTap,
      child: SizedBox(
        height: _linkRow,
        child: Row(
          spacing: Space.xs,
          children: [
            Text(
              label,
              style: MadarType.body.copyWith(
                fontWeight: FontWeight.w700,
                color: colors.accent,
              ),
            ),
            MadarGlyphIcon(
              MadarGlyph.chevronForward,
              size: IconSize.md,
              color: colors.accent,
            ),
          ],
        ),
      ),
    );
  }
}

/// One line a reward could cover, and how many of its units are. Tapping
/// ticks one more unit; past the quantity it clears.
class _RewardLine extends StatelessWidget {
  const _RewardLine({
    required this.name,
    required this.costLabel,
    required this.covered,
    required this.quantity,
    required this.freeWord,
    required this.onTap,
    this.reason,
    this.costUnder = false,
  });

  final String name;
  final String costLabel;

  /// The cost goes under the name rather than at the end: a several-track
  /// cost ("6 stamps · Sandwiches") is too long to sit beside it.
  final bool costUnder;
  final int covered;
  final int quantity;
  final String freeWord;
  final VoidCallback? onTap;
  final String? reason;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final on = covered > 0;
    return TactileScale(
      onTap: onTap,
      child: SizedBox(
        height: _rewardRow,
        child: Row(
          spacing: Space.md,
          children: [
            MadarGlyphIcon(
              on ? MadarGlyph.squareCheck : MadarGlyph.square,
              size: IconSize.xl,
              color: on ? colors.accent : colors.textMuted,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  MadarClippedText(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MadarType.body.copyWith(
                      color: onTap == null
                          ? colors.textMuted
                          : colors.textPrimary,
                    ),
                  ),
                  if (reason case final why?)
                    MadarClippedText(
                      why,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MadarType.bodySm.copyWith(color: colors.textMuted),
                    )
                  else if (costUnder && costLabel.isNotEmpty)
                    MadarClippedText(
                      costLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MadarType.bodySm.copyWith(color: colors.textMuted),
                    ),
                ],
              ),
            ),
            if (on)
              // "2/3 free" reads correctly whether one unit is covered or all
              // of them; "free" alone would lie on a partly covered line.
              Text.rich(
                TextSpan(
                  children: [
                    if (quantity > 1)
                      TextSpan(
                        text: '$covered/$quantity ',
                        style: MadarType.numMd.copyWith(color: colors.success),
                      ),
                    TextSpan(text: freeWord),
                  ],
                ),
                textDirection: TextDirection.ltr,
                style: MadarType.bodySm.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colors.success,
                ),
              ),
            if (!costUnder)
              Text(
                costLabel,
                style: MadarType.bodySm.copyWith(color: colors.textMuted),
              ),
          ],
        ),
      ),
    );
  }
}

// ── Methods ──────────────────────────────────────────────────────────────

/// The branch's methods as self-sizing tiles in a [Wrap] — never a fixed
/// row of equal-width buttons. That was the old shape (one `Expanded` row
/// on a tablet, two per row on a phone), and it divided the row by COUNT: a
/// shop with five or six methods, or one Arabic name that reads wider than
/// its English counterpart, squeezed every tile under a legible width at
/// once. A [Wrap] hands each tile only the width its name needs and drops
/// the rest to a new line instead of shrinking all of them; a horizontal
/// scroll was the other option and was rejected — a method that only
/// appears after a swipe a teller doesn't know to try is worse than one
/// that's merely a row down (the sheet already scrolls vertically). The
/// Split chip rides in the same [Wrap], at the end, only where the bridge
/// carries splits.
class _MethodsRow extends StatelessWidget {
  const _MethodsRow({
    required this.state,
    required this.tr,
    required this.onSelect,
    required this.onToggleSplit,
  });

  final CheckoutState state;
  final String Function(String) tr;
  final ValueChanged<String> onSelect;
  final VoidCallback onToggleSplit;

  @override
  Widget build(BuildContext context) {
    final s = state;
    final selected = s.splitMode ? null : s.effectiveMethodId;
    return Wrap(
      spacing: Space.sm + 2,
      runSpacing: Space.sm + 2,
      children: [
        // In a split the allocator below names every method with its own
        // amount; the tiles above it were the same list twice.
        if (!s.splitMode)
          for (final (i, m) in s.paymentMethods.indexed)
            MadarKeyHint(
              keys: 'F${i + 1}',
              child: _MethodTile(
                method: m,
                tr: tr,
                selected: m.id == selected,
                onTap: () => onSelect(m.id),
              ),
            ),
        if (s.canSplit)
          SizedBox(
            width: double.infinity,
            child: MadarSegmented<bool>(
              items: [
                MadarSegmentItem(false, tr('toggle.single_payment')),
                MadarSegmentItem(
                  true,
                  tr('order.split_payment'),
                  glyph: MadarGlyph.split,
                ),
              ],
              value: s.splitMode,
              onChanged: (_) => onToggleSplit(),
            ),
          ),
      ],
    );
  }
}

/// One payment method. The org's own colour and icon are SUPPORT for its
/// NAME, never a replacement for it — a custom method with a generic icon
/// used to be identifiable only by that icon, indistinguishable from any
/// other custom method that happened to share it. The muted line under the
/// name flags what the method actually IS — cash, a card, a wallet, or the
/// shop's own — so a branded name like "InstaPay" still reads as a wallet
/// at a glance, not only by its colour (which a washed-out brand colour, or
/// a colourblind teller, can't be relied on alone to carry).
class _MethodTile extends StatelessWidget {
  const _MethodTile({
    required this.method,
    required this.tr,
    required this.selected,
    required this.onTap,
  });

  final PaymentMethodView method;
  final String Function(String) tr;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final brand = hexColor(method.color);
    final glyph = paymentGlyph(method.icon);
    final fg = selected ? colors.textOnAccent : colors.textPrimary;
    final kind = _kindLabel(method, tr);
    // Skip the caption when the org just named the method after its own
    // kind — "Cash" over a caption reading "Cash" repeats itself. It earns
    // its place only when it tells the teller something the name doesn't.
    final showKind = kind.toLowerCase() != method.name.trim().toLowerCase();

    return Semantics(
      button: true,
      selected: selected,
      child: TactileScale(
        onTap: onTap,
        child: Container(
          // At least a button's height, not exactly: a name over its kind
          // ("InstaPay" over "Wallet") is taller than 56 at larger text.
          constraints: const BoxConstraints(
            minHeight: Metrics.buttonHeight,
            minWidth: _methodTileMinWidth,
            maxWidth: _methodTileMaxWidth,
          ),
          padding: const EdgeInsetsDirectional.symmetric(horizontal: Space.md),
          decoration: BoxDecoration(
            color: selected ? brand : colors.surface,
            borderRadius: BorderRadius.circular(Radii.control),
            border: Border.all(color: selected ? brand : colors.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: Space.sm,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: (selected ? colors.textOnAccent : brand).withValues(
                    alpha: Opacities.subtle,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(Space.xs),
                  child: MadarGlyphIcon(
                    glyph,
                    size: IconSize.md,
                    color: selected ? colors.textOnAccent : brand,
                  ),
                ),
              ),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MadarClippedText(
                      method.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MadarType.buttonSm.copyWith(color: fg),
                    ),
                    if (showKind)
                      MadarClippedText(
                        kind,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MadarType.labelSm.copyWith(
                          color: selected
                              ? colors.textOnAccent.withValues(alpha: 0.8)
                              : colors.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
              if (selected)
                MadarGlyphIcon(
                  MadarGlyph.check,
                  size: IconSize.md,
                  color: colors.textOnAccent,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Cash vs card vs wallet vs the shop's own — the four ways a teller reads
/// a method at a glance. `isCash` is authoritative for cash (it also gates
/// the cash-tender section below, so the caption must never disagree with
/// it); everything else follows the same icon family [paymentGlyph]
/// resolves, so the caption never contradicts the glyph beside it. A token
/// [paymentGlyph] doesn't recognise — an org's own, invented for a method
/// it defined itself — falls to "the shop's own" rather than guessing Cash
/// or Card.
String _kindLabel(PaymentMethodView m, String Function(String) tr) {
  if (m.isCash) return tr('charge.kind_cash');
  return switch (m.icon.toLowerCase()) {
    'credit_card' ||
    'card' ||
    'creditcard' ||
    'visa' ||
    'mastercard' ||
    'debit' => tr('charge.kind_card'),
    'wallet' ||
    'ewallet' ||
    'e_wallet' ||
    'qr_code' ||
    'qr' ||
    'smartphone' ||
    'phone' ||
    'mobile' ||
    'vodafone' ||
    'instapay' => tr('charge.kind_wallet'),
    _ => tr('charge.kind_custom'),
  };
}

/// Map a backend payment-icon token to a glyph — the natives' payGlyph.
/// Unknown tokens (an org's own custom method) fall to [MadarGlyph.tag], not
/// [MadarGlyph.banknote] — the old default made every custom method LOOK
/// like cash, which is the exact confusion this screen exists to fix.
MadarGlyph paymentGlyph(String icon) => switch (icon.toLowerCase()) {
  'money' || 'cash' || 'banknote' => MadarGlyph.banknote,
  'credit_card' ||
  'card' ||
  'creditcard' ||
  'visa' ||
  'mastercard' ||
  'debit' => MadarGlyph.card,
  'wallet' || 'ewallet' || 'e_wallet' => MadarGlyph.wallet,
  'qr_code' || 'qr' => MadarGlyph.scan,
  'smartphone' ||
  'phone' ||
  'mobile' ||
  'vodafone' ||
  'instapay' => MadarGlyph.phone,
  'delivery' => MadarGlyph.bike,
  'gift_card' => MadarGlyph.star,
  'link' => MadarGlyph.globe,
  _ => MadarGlyph.tag,
};

// ── Split ────────────────────────────────────────────────────────────────

/// Per-method amount entry + a live remaining indicator (must reach 0).
/// The narrowest split column that keeps a method's name, its amount field
/// and "Rest here" on one line with room for a four-figure amount.
const double kSplitRowOneLineMinWidth = 460;

class _SplitAllocator extends StatelessWidget {
  const _SplitAllocator({
    required this.state,
    required this.remainingLabel,
    required this.restLabel,
    required this.onAmount,
    required this.onRest,
  });

  final CheckoutState state;
  final String remainingLabel;

  /// "Rest here" — the compact action that puts what is left on one method.
  final String restLabel;
  final void Function(String id, int minor) onAmount;
  final ValueChanged<String> onRest;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final s = state;
    final settled = s.splitRemaining == 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        for (final m in s.paymentMethods)
          LayoutBuilder(
            builder: (context, box) {
              final name = MadarClippedText(
                m.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MadarType.title.copyWith(color: colors.textPrimary),
              );
              final field = Expanded(
                child: MadarAmountField(
                  amountMinor: s.splitAmounts[m.id] ?? 0,
                  onAmountMinor: (minor) => onAmount(m.id, minor),
                  currencyCode: s.currency,
                ),
              );
              final rest = MadarButton(
                label: restLabel,
                variant: MadarButtonVariant.secondary,
                size: MadarButtonSize.compact,
                enabled: s.splitRemaining > 0,
                onTap: () => onRest(m.id),
              );
              // Name, field and "Rest here" on one line need room for a
              // four-figure amount in the field. A narrower column (an iPad
              // 9th gen in portrait) puts the name above, so the field is
              // never squeezed to "EGP 0.…".
              if (box.maxWidth >= kSplitRowOneLineMinWidth) {
                return Row(
                  spacing: Space.md,
                  children: [
                    SizedBox(width: 96, child: name),
                    field,
                    rest,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.xs,
                children: [
                  name,
                  Row(spacing: Space.md, children: [field, rest]),
                ],
              );
            },
          ),
        Container(
          height: Metrics.chipHeight,
          padding: const EdgeInsetsDirectional.symmetric(horizontal: Space.lg),
          decoration: BoxDecoration(
            color: settled ? colors.successBg : colors.warningBg,
            borderRadius: BorderRadius.circular(Radii.control),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  remainingLabel,
                  style: MadarType.label.copyWith(
                    color: settled ? colors.success : colors.warning,
                  ),
                ),
              ),
              AnimatedMoneyText(
                s.splitRemaining,
                currency: s.currency,
                style: MadarType.money,
                color: settled ? colors.success : colors.warning,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ── Cash ─────────────────────────────────────────────────────────────────

/// The tablet's big figures under the total: what the customer handed over
/// and what goes back (or what is still short), read across the counter.
class _Readout extends StatelessWidget {
  const _Readout({required this.state, required this.bridge});

  final CheckoutState state;
  final MadarBridge bridge;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final s = state;
    final typed = s.tenderedMinor > 0;
    final short = typed && s.shortMinor > 0;
    // The label keeps its width; the figure takes what is left and scales
    // down to it. The other way round a four-figure amount (or larger text)
    // squeezed "CASH RECEIVED" against its own figure, then to nothing.
    Widget line(String label, Widget figure) => Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      spacing: Space.md,
      children: [
        _Eyebrow(label),
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FittedBox(fit: BoxFit.scaleDown, child: figure),
          ),
        ),
      ],
    );
    return MadarCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          line(
            bridge.tr(key: 'order.cash_received'),
            typed
                ? AnimatedMoneyText(
                    s.tenderedMinor,
                    currency: s.currency,
                    style: MadarType.moneyMd,
                    color: colors.textPrimary,
                  )
                : Text(
                    '—',
                    style: MadarType.moneyMd.copyWith(color: colors.textMuted),
                  ),
          ),
          const MadarHairline(light: true),
          line(
            bridge.tr(key: short ? 'order.short_by' : 'order.change'),
            typed
                ? AnimatedMoneyText(
                    short ? s.shortMinor : s.changeMinor,
                    currency: s.currency,
                    style: MadarType.moneyDisplay,
                    color: short ? colors.danger : colors.success,
                  )
                : Text(
                    '—',
                    style: MadarType.moneyDisplay.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// CASH RECEIVED: Exact (the lit primary — it charges directly), the two
/// round notes at or above the due, the typed amount, and the change.
class _CashSection extends StatelessWidget {
  const _CashSection({
    required this.state,
    required this.tr,
    required this.bridge,
    required this.layout,
    required this.onTendered,
    required this.onExact,
    this.amountFocus,
    this.onSubmitted,
    this.showChange = true,
  });

  final CheckoutState state;
  final String Function(String) tr;
  final MadarBridge bridge;
  final MadarLayout layout;

  /// The amount field's focus, held by the sheet (a digit key starts it).
  final FocusNode? amountFocus;

  /// Enter in the amount field: charge.
  final VoidCallback? onSubmitted;

  /// Off on the tablet, whose figures column carries the change in large.
  final bool showChange;
  final ValueChanged<int> onTendered;
  final VoidCallback onExact;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final s = state;
    final due = s.dueCashMinor;
    // The round notes that cover the due — the one equal to it included —
    // scaled by the currency's own minor digits. The core picks them.
    final presets = bridge.cashQuickTenders(
      dueMinor: due,
      currency: s.currency,
    );
    final typed = s.tenderedMinor > 0;
    final short = s.shortMinor > 0;

    // One selected style for the whole row: the amount in the field is the
    // filled tile, every other tile is secondary — Exact included, until the
    // amount in hand IS the due.
    final exact = MadarKeyHint(
      keys: 'Space',
      child: _PresetTile(
        word: bridge.tr(key: 'order.exact'),
        label: MadarFormat.ltr(Money.format(due)),
        selected: typed && s.tenderedMinor == due,
        enabled: s.canChargeExact,
        loading: s.isPlacingOrder,
        onTap: onExact,
      ),
    );
    final tiles = [
      for (final p in presets)
        Expanded(
          flex: _presetFlex,
          child: _PresetTile(
            label: p.label,
            selected: typed && s.tenderedMinor == p.amountMinor,
            onTap: () => onTendered(p.amountMinor),
          ),
        ),
    ];

    final amount = MadarAmountField(
      amountMinor: s.tenderedMinor,
      onAmountMinor: onTendered,
      currencyCode: s.currency,
      focusNode: amountFocus,
      // A digit typed outside starts the figure here: selecting it
      // on focus would let the next digit replace it.
      selectAllOnFocus: false,
      onSubmitted: (_) => onSubmitted?.call(),
    );
    final change = s.showsChange && showChange
        ? ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 110),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: 2,
              children: [
                _Eyebrow(
                  bridge.tr(
                    key: short && typed ? 'order.short_by' : 'order.change',
                  ),
                ),
                if (!typed)
                  Text(
                    '—',
                    style: MadarType.moneyLg.copyWith(color: colors.textMuted),
                  )
                else
                  AnimatedMoneyText(
                    short ? s.shortMinor : s.changeMinor,
                    style: MadarType.moneyLg,
                    color: short ? colors.danger : colors.textPrimary,
                  ),
              ],
            ),
          )
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm + 2,
      children: [
        MadarSectionHeader(text: bridge.tr(key: 'order.cash_received')),
        // Exact beside the notes on a tablet; on a phone the bar's word
        // would be squeezed out by its own figure, so Exact takes the row
        // and the notes sit under it.
        //
        // "A tablet" is not enough: its panel in portrait is a phone's width,
        // and there too Exact takes the row.
        LayoutBuilder(
          builder: (context, box) {
            final beside =
                layout.isTablet &&
                box.maxWidth >=
                    _exactBesideNotesMinWidth *
                        math.max(1, MediaQuery.textScalerOf(context).scale(1));
            if (beside) {
              return Row(
                spacing: Space.sm + 2,
                children: [
                  Expanded(flex: _exactFlex, child: exact),
                  ...tiles,
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.sm + 2,
              children: [
                exact,
                if (tiles.isNotEmpty)
                  Row(spacing: Space.sm + 2, children: tiles),
              ],
            );
          },
        ),
        LayoutBuilder(
          builder: (context, box) {
            // Change goes under the field where the text is too large for
            // both: the first digits of the cash in hand were out of its box.
            final scale = MediaQuery.textScalerOf(context).scale(1);
            final under =
                scale > 1 && box.maxWidth < _changeBesideMinWidth * scale;
            return Flex(
              direction: under ? Axis.vertical : Axis.horizontal,
              mainAxisSize: under ? MainAxisSize.min : MainAxisSize.max,
              crossAxisAlignment: under
                  ? CrossAxisAlignment.stretch
                  : CrossAxisAlignment.center,
              spacing: under ? Space.sm + 2 : Space.lg,
              children: [
                if (under) amount else Expanded(child: amount),
                ?change,
              ],
            );
          },
        ),
      ],
    );
  }
}

/// A quick tender: 64 high on the sunk grey, the figure centred in mono,
/// with Exact's word at the start. Filled ink once it is the amount in the
/// field; every other tile stays secondary, so one style says "selected".
class _PresetTile extends StatelessWidget {
  const _PresetTile({
    required this.label,
    required this.selected,
    required this.onTap,
    this.word,
    this.enabled = true,
    this.loading = false,
  });

  /// The note as the core words it: "200", never "200.00".
  final String label;
  final String? word;
  final bool selected;
  final bool enabled;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final ink = selected ? Colors.white : colors.textPrimary;
    final figure = MadarClippedText(
      label,
      textDirection: TextDirection.ltr,
      maxLines: 1,
      overflow: TextOverflow.fade,
      softWrap: false,
      style: MadarType.numLg.copyWith(fontSize: 18, color: ink),
    );
    final w = word;
    return Semantics(
      button: true,
      enabled: enabled,
      selected: selected,
      child: Opacity(
        opacity: enabled ? 1 : 0.45,
        child: TactileScale(
          onTap: enabled && !loading ? onTap : null,
          child: Container(
            height: Metrics.moneyBarHeight,
            padding: const EdgeInsetsDirectional.symmetric(
              horizontal: Space.lg,
            ),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? colors.chromeAlt : colors.surface,
              borderRadius: BorderRadius.circular(Radii.control),
              border: Border.all(
                color: selected ? colors.chromeAlt : colors.border,
              ),
            ),
            child: loading
                ? MadarSpinner(color: ink)
                : w == null
                // Scaled down before it is cut: "1500" in a narrow tile
                // read "150".
                ? FittedBox(fit: BoxFit.scaleDown, child: figure)
                : Row(
                    spacing: Space.sm,
                    children: [
                      Text(w, style: MadarType.title.copyWith(color: ink)),
                      Expanded(
                        child: Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: figure,
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

// ── Discount sheet ───────────────────────────────────────────────────────

/// The cart's discount, picked from the cart itself — before Charge.
///
/// The same sheet Charge opens, over the same core calls: the core prices the
/// discount live, so the cart's figures move the moment it is applied. Returns
/// whether anything was picked (the caller re-reads its cart).
Future<bool> showCartDiscountPicker(
  BuildContext context,
  WidgetRef ref, {
  String? tableId,
}) async {
  final bridge = ref.read(bridgeProvider);
  final List<DiscountView> discounts;
  try {
    discounts = await bridge.listDiscounts();
  } on Object {
    return false;
  }
  if (!context.mounted) return false;
  return await showCartDiscountSheet(
    context,
    ref,
    presets: discounts,
    currency: bridge.currentSession()?.currencyCode ?? '',
    tableId: tableId,
  );
}

/// What the discount sheet pops with. A null [discount] is "No discount";
/// the sheet dismissing pops nothing.
@immutable
class _DiscountPick {
  const _DiscountPick(this.discount);

  final DiscountView? discount;
}

class _DiscountSheet extends ConsumerWidget {
  const _DiscountSheet({required this.discounts, required this.current});

  final List<DiscountView> discounts;
  final String? current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final colors = context.madarColors;
    return Padding(
      padding: const EdgeInsetsDirectional.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          Text(
            bridge.tr(key: 'order.discount'),
            style: MadarType.h3.copyWith(color: colors.textPrimary),
          ),
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              MadarChip(
                label: bridge.tr(key: 'order.no_discount'),
                selected: current == null,
                onTap: () =>
                    MadarSheet.close(context, const _DiscountPick(null)),
              ),
              for (final d in discounts)
                MadarChip(
                  label: discountLabel(d),
                  selected: current == d.id,
                  onTap: () => MadarSheet.close(context, _DiscountPick(d)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// `value` is a FRACTION for a percentage discount (0.125 = 12.5%), the same
/// convention as the tax rate — so the chip multiplies it back up, and drops a
/// trailing `.0` so the common case still reads "10%" and not "10.0%".
String discountLabel(DiscountView d) {
  if (d.dtype != 'percentage') return d.name;
  // Rounded to a tenth first — see `_pct`.
  final pct = (d.value * 1000).round() / 10;
  final text = pct == pct.roundToDouble()
      ? pct.toStringAsFixed(0)
      : pct.toStringAsFixed(1);
  return '${d.name} $text%';
}
