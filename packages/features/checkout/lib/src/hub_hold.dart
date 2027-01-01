import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:feature_checkout/src/charge_target.dart';
import 'package:feature_checkout/src/checkout_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// What the shop's main device says of the bill on the Charge sheet.
@immutable
class HubHold {
  const HubHold({
    required this.ticketId,
    this.held = false,
    this.missing,
    this.left,
    this.code,
    this.words,
    this.error,
    this.seconds,
    this.wayOut,
    this.ranOut,
    this.busy = false,
  });

  /// The bill on the sheet.
  final String ticketId;

  /// It is this sheet's to charge: nobody else in the shop can take its money.
  final bool held;

  /// Held, and to be read before the money is taken: a phone out of reach may
  /// have more for this bill.
  final String? missing;

  /// Held through the internet, and the time to take the money runs out:
  /// seconds to go. It is being asked for again meanwhile.
  final int? left;

  /// Why not (`HUB_…`), and in the shop's language.
  final String? code;
  final String? words;

  /// Any other failure.
  final UiText? error;

  /// The shop's main device is still being found: seconds to go.
  final int? seconds;

  /// What a manager can do when the device that was charging it is gone:
  /// `release` or `check_machine`.
  final String? wayOut;

  /// It was this sheet's, and nobody can say that it still is: another till may
  /// have taken the money. Said beside why it cannot be asked for.
  final String? ranOut;

  /// Being asked now.
  final bool busy;

  @override
  bool operator ==(Object other) =>
      other is HubHold &&
      other.ticketId == ticketId &&
      other.held == held &&
      other.missing == missing &&
      other.left == left &&
      other.code == code &&
      other.words == words &&
      other.error == error &&
      other.seconds == seconds &&
      other.wayOut == wayOut &&
      other.ranOut == ranOut &&
      other.busy == busy;

  @override
  int get hashCode => Object.hash(
    ticketId,
    held,
    missing,
    left,
    code,
    words,
    error,
    seconds,
    wayOut,
    ranOut,
    busy,
  );
}

/// The refusals of the main device this sheet does something about.
abstract final class HubRefusal {
  static const notReady = 'HUB_NOT_READY';
  static const beingPaid = 'HUB_BEING_PAID';
  static const paymentUnknown = 'HUB_PAYMENT_UNKNOWN';
  static const checkFirst = 'HUB_CHECK_FIRST';
  static const cardStarted = 'HUB_CARD_STARTED';
  static const paidElsewhere = 'HUB_PAID_ELSEWHERE';

  /// Said by this sheet itself: its claim ended while it was up.
  static const claimEnded = 'HUB_CLAIM_ENDED';
}

/// From here on the time left is shown.
const _lastSeconds = 30;

/// What is said of a bill that anybody may charge.
const _free = {'not_sent', 'mail_waiting', 'mail_refused', 'from_server'};

/// Holds the bill on the Charge sheet for this device while the sheet is up,
/// where the shop has a main device. `null` everywhere else, and for a counter
/// cart or an online order: the sheet is then what it always was.
///
/// The lock is the core's settle, which asks by itself; this asks EARLIER, so
/// that nobody takes money for a bill another till is being paid for.
class HubHoldNotifier extends Notifier<HubHold?> {
  bool _live = false;
  bool _asking = false;
  bool _again = false;
  bool _checked = false;

  /// The main device knows that a card may be in the machine for this bill.
  bool _carded = false;
  Timer? _clock;

  /// The figures the bill was last asked for with.
  Object? _asked;

  MadarBridge get _bridge => ref.read(bridgeProvider);

  @override
  HubHold? build() {
    _live = true;
    ref
      ..onDispose(() {
        _live = false;
        _clock?.cancel();
      })
      ..listen(checkoutProvider, (_, s) => _follow(s), fireImmediately: true)
      // Somebody let a bill go, or a main device was found.
      ..listen(ticketTickProvider, (_, _) => _look());
    return null;
  }

  static Object _figures(CheckoutState s, String ticketId) => (
    ticketId,
    s.tillId,
    s.summary.totalMinor,
    s.waiveService,
    s.billDiscount,
    s.billDiscountCleared,
    // Each reward: one swapped for another of the same worth is another bill.
    s.rewardRedemptions
        .map(
          (r) =>
              '${r.itemIndex}/${r.ticketLineId}/${r.units}/${r.track}/${r.gift}',
        )
        .join(','),
  );

  void _follow(CheckoutState s) {
    final target = s.target;
    if (target is! BillChargeTarget || !s.loaded || !s.tillOpen) return;
    // The money is moving or was taken: the settle has it from here.
    if (s.isPlacingOrder || s.outcome != null) return;
    if (!_bridge.hubStatus().isOn) return;
    final figures = _figures(s, target.ticket.id);
    if (figures == _asked) return _machine(s);
    if (state?.ticketId != target.ticket.id) _checked = false;
    _asked = figures;
    // Never in the middle of a build.
    scheduleMicrotask(() {
      if (_live) unawaited(ask());
    });
  }

  /// Ask for the bill, with the figures on the sheet now. [checked]: the
  /// cashier looked, after "may have taken payment".
  Future<void> ask({bool checked = false}) async {
    if (checked) _checked = true;
    if (_asking) {
      _again = true;
      // On its way through the internet with figures that no longer hold.
      final now = state;
      if (now != null && now.busy && now.words != null) _leave(now.ticketId);
      return;
    }
    _asking = true;
    try {
      do {
        _again = false;
        await _askOnce();
      } while (_live && _again);
    } finally {
      _asking = false;
    }
  }

  Future<void> _askOnce() async {
    final s = ref.read(checkoutProvider);
    final target = s.target;
    final till = s.tillId;
    if (target is! BillChargeTarget || till == null) return;
    if (s.isPlacingOrder || s.outcome != null) return;
    final id = target.ticket.id;
    final was = state?.ticketId == id ? state : null;
    // Held already: a change of figures does not blink the bar.
    _set(
      HubHold(
        ticketId: id,
        held: was?.held ?? false,
        missing: was?.missing,
        busy: true,
      ),
    );
    final bridge = _bridge;
    try {
      final missing = await bridge.hubCharge(
        ticketId: id,
        tillId: till,
        loyaltyRedemptions: s.rewardRedemptions,
        discountType:
            s.billDiscount?.dtype ?? (s.billDiscountCleared ? 'none' : null),
        discountValue: s.billDiscount?.value,
        waiveService: s.waiveService,
        checked: _checked,
      );
      if (!_live) {
        // The sheet went away while it was being asked: nobody is charging.
        hubLetGoOf(bridge, target);
        return;
      }
      _held(HubHold(ticketId: id, held: true, missing: missing));
      // Picked before the yes came, or a yes under another name.
      _carded = false;
      _machine(ref.read(checkoutProvider));
    } on MadarError catch (e) {
      if (!_live) return;
      final coded = e is MadarError_Forbidden && e.resource.startsWith('HUB_');
      _set(
        HubHold(
          ticketId: id,
          code: coded ? e.resource : null,
          words: coded ? e.action : null,
          error: coded ? null : UiText.error(e),
          seconds: _seconds(coded ? e.resource : null),
          wayOut: _wayOut(id),
          ranOut: bridge.hubRanOut(ticketId: id),
        ),
      );
    }
  }

  /// Nobody waits for the answer about [ticketId] any more.
  void _leave(String ticketId) {
    try {
      _bridge.hubLetGo(ticketId: ticketId, declined: false);
    } on MadarError {
      // A card is in the machine: it is held, and being asked about again.
    }
  }

  /// The bill is this sheet's. Given through the internet it is so for a time:
  /// that is said at its end, and once it is over the bill is asked for before
  /// any money is taken.
  void _held(HubHold now) {
    final left = _bridge.hubYesSeconds(ticketId: now.ticketId);
    if (left == 0) {
      _set(HubHold(ticketId: now.ticketId));
      unawaited(ask());
      return;
    }
    _set(
      HubHold(
        ticketId: now.ticketId,
        held: true,
        missing: now.missing,
        left: left != null && left <= _lastSeconds ? left : null,
      ),
    );
  }

  int? _seconds(String? code) =>
      code == HubRefusal.notReady ? _bridge.hubStartingSeconds() : null;

  String? _wayOut(String id) => _of(id)?.wayOut;

  HubBillView? _of(String id) => _bridge
      .hubBills()
      .where((b) => b.ticketId == id || b.billKey == id)
      // A round of it still on its way, or how old this device's copy is,
      // keeps nobody from charging it.
      .where((b) => !_free.contains(b.state))
      .firstOrNull;

  void _set(HubHold? hold) {
    if (!_live) return;
    state = hold;
    final waits =
        hold?.code == HubRefusal.notReady ||
        // The main device can go out of reach while the sheet is up.
        (hold?.held ?? false) ||
        hold?.ranOut != null;
    if (waits && _clock == null) {
      _clock = Timer.periodic(const Duration(seconds: 1), (_) => _look());
    } else if (!waits && !(hold?.busy ?? false)) {
      _clock?.cancel();
      _clock = null;
    }
  }

  /// Something moved while the bill was refused: ask again once it could be
  /// had, and keep the words and the countdown true until then. While it is
  /// held: a manager can let it go, or another till close it. Then it is said,
  /// and nothing is taken here before it was asked for again.
  void _look() {
    final now = state;
    if (!_live || now == null) return;
    if (now.busy) {
      // A phone out of the shop's Wi-Fi asks through the internet, and says so.
      final words = _bridge.hubAsking(ticketId: now.ticketId);
      if (words != null && words != now.words) {
        _set(
          HubHold(
            ticketId: now.ticketId,
            held: now.held,
            missing: now.missing,
            words: words,
            busy: true,
          ),
        );
      }
      return;
    }
    if (now.held) {
      final paying = ref.read(checkoutProvider);
      if (paying.isPlacingOrder || paying.outcome != null) return;
      if (_bridge.hubStillMine(ticketId: now.ticketId)) return _held(now);
      // Nobody vouches for it any more: asked for again, before any money.
      if (_bridge.hubRanOut(ticketId: now.ticketId) != null) {
        _set(HubHold(ticketId: now.ticketId));
        unawaited(ask());
        return;
      }
      _set(
        HubHold(
          ticketId: now.ticketId,
          code: HubRefusal.claimEnded,
          words: _bridge.tr(key: 'hub.claim_ended'),
        ),
      );
      return;
    }
    final bill = _of(now.ticketId);
    final waits = now.code == HubRefusal.notReady;
    final seconds = _seconds(now.code);
    // A device that does not work with the hub at all says why until it does.
    final found =
        waits &&
        seconds == null &&
        // The wait is over: a phone hears where to charge it instead.
        (now.seconds != null || _bridge.hubStatus().ready);
    final over = _wasSomebody(now.code) || now.code == HubRefusal.checkFirst;
    if (waits ? found : (bill == null && over)) {
      unawaited(ask());
      return;
    }
    _set(
      HubHold(
        ticketId: now.ticketId,
        code: now.code,
        words: waits ? now.words : (bill?.words ?? now.words),
        error: now.error,
        seconds: seconds,
        wayOut: bill?.wayOut,
        ranOut: _bridge.hubRanOut(ticketId: now.ticketId),
      ),
    );
  }

  static bool _wasSomebody(String? code) =>
      code == HubRefusal.beingPaid || code == HubRefusal.paymentUnknown;

  /// A card pays, or a part of it, and the bill is held: whichever came first,
  /// the main device hears of it before the machine can have been used.
  void _machine(CheckoutState s) {
    if (!s.mayUseMachine || _carded) return;
    if (s.isPlacingOrder || s.outcome != null) return;
    cardStarted();
  }

  /// The guest is paying by card: from now on only the machine's own answer
  /// lets the bill go. Nothing where it is not held.
  void cardStarted() {
    final hold = state;
    if (hold == null || !hold.held) return;
    try {
      _bridge.hubCardStarted(ticketId: hold.ticketId);
      _carded = true;
    } on MadarError catch (e) {
      // The yes ran out this very moment: asked for again, before the card.
      if (_bridge.hubRanOut(ticketId: hold.ticketId) != null) {
        _set(HubHold(ticketId: hold.ticketId));
        unawaited(ask());
        return;
      }
      _set(HubHold(ticketId: hold.ticketId, error: UiText.error(e)));
    }
  }

  /// The machine said no, or never got the card.
  void declined() {
    final hold = state;
    if (hold == null) return;
    try {
      _bridge.hubLetGo(ticketId: hold.ticketId, declined: true);
    } on MadarError catch (e) {
      _set(HubHold(ticketId: hold.ticketId, error: UiText.error(e)));
      return;
    }
    unawaited(ask());
  }

  /// "Did you take this guest's money too?", or "I already took this money".
  /// Yes: the settle books it, beside whatever another till took.
  void tookItToo() {
    final hold = state;
    if (hold == null) return;
    try {
      _bridge.hubTookIt(ticketId: hold.ticketId);
      _set(HubHold(ticketId: hold.ticketId, held: true));
    } on MadarError catch (e) {
      _set(HubHold(ticketId: hold.ticketId, error: UiText.error(e)));
    }
  }

  /// A manager lets the bill go, or says what the card machine took. Rethrows
  /// what the sheet answers with a PIN.
  Future<void> settleTheOther(Future<void> Function(MadarBridge b) act) async {
    await act(_bridge);
    if (_live) await ask();
  }
}

/// See [HubHoldNotifier]. Held for the life of a Charge sheet (`showCharge`).
final NotifierProvider<HubHoldNotifier, HubHold?> hubHoldProvider =
    NotifierProvider.autoDispose(HubHoldNotifier.new);

/// The Charge sheet of [target] went away with nothing taken: let the bill go.
/// `false`: a card payment had started, so the cashier has to say what the
/// machine did. Always `true` where the shop has no main device.
bool hubLetGoOf(MadarBridge bridge, ChargeTarget target) {
  if (target is! BillChargeTarget || !bridge.hubStatus().isOn) return true;
  try {
    bridge.hubLetGo(ticketId: target.ticket.id, declined: false);
    return true;
  } on MadarError_Forbidden catch (e) {
    return e.resource != HubRefusal.cardStarted;
  } on MadarError {
    return true;
  }
}

/// The card machine took nothing after all: the bill is free again.
void hubDeclinedOf(MadarBridge bridge, ChargeTarget target) {
  if (target is! BillChargeTarget) return;
  try {
    bridge.hubLetGo(ticketId: target.ticket.id, declined: true);
  } on MadarError {
    // Settled or freed meanwhile: the list says so.
  }
}

/// The Charge bar waits: the main device said no, or has not answered yet. Not
/// for anything else that went wrong: the settle asks again and says what.
bool hubBlocks(HubHold? hold) =>
    hold != null && !hold.held && (hold.busy || hold.code != null);

/// Whether there is something to read about it on the sheet.
bool hubSpeaks(HubHold? hold) =>
    hold != null &&
    (hold.held
        ? hold.missing != null || hold.left != null
        : hold.words != null ||
              hold.error != null ||
              hold.seconds != null ||
              hold.ranOut != null);
