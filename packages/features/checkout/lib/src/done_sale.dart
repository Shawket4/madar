part of 'done_card.dart';

/// The Done card's view model, shared with Fast mode's [DonePage]: one sale's
/// live state and its actions, drawn two ways.
///
/// The state: how the print went (the auto-print answers after the sale),
/// whether the sale is still queued (a sync tick re-reads it), a table
/// clear in flight or refused. The actions: Reprint, Cleared, Add points,
/// and the auto-dismiss that steps aside once nothing is left to answer.
/// Self-contained: the Charge session is gone by the time Done is up, so it
/// prints, awards and clears with its own calls.
mixin _DoneSale<W extends ConsumerStatefulWidget> on ConsumerState<W> {
  /// The sale being shown.
  ChargeOutcome get _outcome;

  /// Put Done away with [result].
  void _finish(DoneCardResult result);

  late PrintState _print = _outcome.printState;

  /// The kitchen chits this sale printed by itself (set once they are built
  /// and sent), and a resend in flight. The Kitchen action shows only when
  /// there were any.
  List<CartLineChit> _kitchenChits = const [];
  bool _kitchenPrinting = false;
  bool _clearing = false;
  String? _clearError;

  // A card kept open for a table's "cleared?" answer can outlive the
  // outbox drain — without this it would say "Queued" forever even after
  // the sale synced. Local state so a sync tick can flip it live.
  late bool _queued = _outcome.queued;
  late ReceiptView? _receipt = _outcome.receipt;

  /// The pool line the core worded when the sale was rung ("3 left today").
  /// The synced record does not carry it, so it is kept across the re-read —
  /// unless the server turned out not to support staff drinks, which the
  /// re-read says instead.
  late String? _staffNotice = _outcome.receipt?.staffNotice;
  bool _syncChecking = false;
  ProviderSubscription<int>? _syncSub;

  /// The card steps aside by itself once nothing is left to answer — the
  /// next customer is already at the counter. A touch on the card holds it.
  Timer? _autoDismiss;

  static const Duration _dismissAfter = Duration(seconds: 6);

  /// The sale's reference: the device number reads the same queued or
  /// synced (`36B-12`); the older fallbacks stay for a sale rung without one.
  String get _saleRef {
    final o = _outcome;
    final display = _receipt?.displayNumber ?? '';
    return display.isNotEmpty
        ? '#$display'
        : _queued
        ? '#${o.orderKey?.substring(0, o.orderKey!.length.clamp(0, 8)) ?? ''}'
        : o.orderNumber != null
        ? '#${o.orderNumber}'
        : (_receipt?.orderRef ?? '');
  }

  /// Add points is offered only where a programme runs — and the sale must
  /// name itself. Read off the OUTCOME: the Charge session may already be
  /// gone, and a fresh one knows nothing about the programme.
  bool get _offersPoints =>
      !kEdition &&
      _outcome.canAwardPoints &&
      _outcome.loyaltyOffered &&
      !_pointsAdded;

  /// A tapped customer's points were added on their own: nothing to press.
  bool _pointsAdded = false;

  /// The sale just paid is told to the tap question, and a customer a tap
  /// put on it gets its points now (tap_award.dart). Never throws: a refusal
  /// is said on the toast and Add points stays for the teller.
  Future<void> _afterPaid() async {
    final o = _outcome;
    if (kEdition || !mounted || !o.canAwardPoints || !o.loyaltyOffered) return;
    final member = o.loyaltyCustomerId;
    ref
        .read(lastSaleProvider.notifier)
        .set(
          LastSale(
            orderId: o.orderId,
            orderKey: o.orderKey,
            createdAt: o.createdAt,
            paidAt: DateTime.now(),
            hasMember: member != null,
          ),
        );
    if (member == null || !ref.read(tapQueueProvider.notifier).take(member)) {
      return;
    }
    final bridge = ref.read(bridgeProvider);
    final toast = ref.read(appToastProvider.notifier);
    try {
      final outcome = await bridge.loyaltyAward(
        orderId: o.orderId,
        orderKey: o.orderId == null ? o.orderKey : null,
        orderCreatedAt: o.createdAt,
        customerId: member,
      );
      toast.show(
        outcome.headline,
        tone: ChipTone.success,
        icon: 'checkmark.circle',
      );
      if (mounted) setState(() => _pointsAdded = true);
    } on MadarError catch (e) {
      toast.show(
        UiText.error(e).of(bridge),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
    }
  }

  /// This bill was paid twice and the guest is still here: said on the card,
  /// which then waits. Null in a shop with no main device.
  late final String? _paidTooMuch = _readPaidTooMuch();

  String? _readPaidTooMuch() {
    final id = _outcome.orderId ?? _outcome.orderKey;
    if (id == null) return null;
    return ref.read(bridgeProvider).hubSaleWarning(orderId: id);
  }

  void _holdOpen() {
    _autoDismiss?.cancel();
    _autoDismiss = null;
  }

  void _armDismiss() {
    _holdOpen();
    // A table still waiting for "cleared?", or paper that did not come out,
    // is a question for the teller: those cards wait.
    final o = _outcome;
    if (o.tableId != null || _paidTooMuch != null) return;
    if (_print == PrintState.failed || _print == PrintState.noPrinter) return;
    _autoDismiss = Timer(_dismissAfter, () {
      // Paper still on its way: the printer's answer arms this again.
      if (!mounted || _print == PrintState.printing) return;
      _finish(DoneCardResult.notYet);
    });
  }

  @override
  void dispose() {
    _syncSub?.close();
    _holdOpen();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _armDismiss();
    // After the frame: a provider is not written while the tree builds.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_afterPaid());
    });
    // The auto-print is still running in the background: say "Printing…"
    // until it answers. It always answers — a timeout is a state too.
    final job = _outcome.printJob;
    if (job != null) {
      unawaited(
        job.then((result) {
          if (mounted && _print == PrintState.printing) {
            setState(() => _print = result);
            if (_autoDismiss != null) _armDismiss();
          }
        }),
      );
    }
    // The sale's automatic kitchen chits answer with what they built; the
    // Kitchen action appears then. It never throws.
    final chitsJob = _outcome.kitchenChitsJob;
    if (chitsJob != null) {
      unawaited(
        chitsJob.then((chits) {
          if (mounted && chits.isNotEmpty) {
            setState(() => _kitchenChits = chits);
          }
        }),
      );
    }
    // The core bumps this on every sync event; a queued sale re-checks its
    // own record on each one rather than polling on a timer.
    if (_queued) {
      _syncSub = ref.listenManual(syncTickProvider, (_, _) {
        unawaited(_checkSynced());
      });
      // The answer may have come before the card did, and says nothing more.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _isSecond) _finish(DoneCardResult.notYet);
      });
    }
  }

  /// Re-read this sale's record — a LOCAL lookup by client key or server id
  /// (`order_full_for` resolves either), so this only reaches the network in
  /// the rare case the row is not local yet. Flips the card out of "Queued"
  /// the moment the outbox has actually acked it.
  Future<void> _checkSynced() async {
    final key = _outcome.orderKey;
    if (!mounted || !_queued || _syncChecking || key == null) return;
    // The sale is another payment's: this one is to be given back, and the
    // message about it is the only word on it.
    if (_isSecond) return _finish(DoneCardResult.notYet);
    _syncChecking = true;
    try {
      final r = await ref.read(bridgeProvider).orderReceiptView(orderId: key);
      if (!mounted || r.queuedOffline) return;
      // A bill's sale may be one that another payment made: this one is
      // booked once it has left the queue.
      final out = await ref.read(bridgeProvider).listOutbox();
      if (!mounted || out.any((i) => i.id == '$key:settle')) return;
      setState(() {
        _queued = false;
        _receipt = r;
        _staffNotice = r.staffNotice ?? _staffNotice;
      });
      _syncSub?.close();
      _syncSub = null;
      if (_autoDismiss != null) _armDismiss();
    } on Object catch (_) {
      // Best-effort, as printReceiptView: the row may not have landed
      // locally yet, or the bridge threw — the next sync tick tries again.
    } finally {
      _syncChecking = false;
    }
  }

  /// Whether the server answered this payment with another payment's sale.
  bool get _isSecond {
    final key = _outcome.orderKey;
    if (key == null) return false;
    try {
      final twice = ref.read(bridgeProvider).paidTwice();
      return twice.any((p) => p.id == '$key:settle');
    } on Object catch (_) {
      return false;
    }
  }

  Future<void> _reprint() async {
    final receipt = _receipt;
    if (receipt == null || _print == PrintState.printing) return;
    setState(() => _print = PrintState.printing);
    final result = await printReceiptView(
      ref.read(bridgeProvider),
      ref.read(printerServiceProvider),
      receipt,
      kickDrawer: false,
    );
    if (mounted) setState(() => _print = result);
  }

  /// Send every kitchen chit of the sale again, headed as a reprint, each to
  /// its own printer; a chit that fails says so on its own toast.
  Future<void> _reprintKitchen() async {
    if (_kitchenChits.isEmpty || _kitchenPrinting) return;
    setState(() => _kitchenPrinting = true);
    final bridge = ref.read(bridgeProvider);
    final toasts = ref.read(appToastProvider.notifier);
    await printKitchenChits(
      bridge,
      ref.read(printerServiceProvider),
      _kitchenChits,
      onFailure: (message) =>
          toasts.show(message, tone: ChipTone.danger, icon: 'printer'),
    );
    if (mounted) setState(() => _kitchenPrinting = false);
  }

  /// The plates are gone. Optimistic locally and queued for the server, so
  /// it works offline like everything else on the floor.
  Future<void> _clear(String tableId) async {
    if (_clearing) return;
    setState(() {
      _clearing = true;
      _clearError = null;
    });
    final bridge = ref.read(bridgeProvider);
    try {
      await bridge.clearTable(tableId: tableId);
      if (!mounted) return;
      // The core emptied that table's cart; every open cart re-reads.
      ref.read(cartsClearedTickProvider.notifier).bump();
      MadarHaptics.success();
      _finish(DoneCardResult.cleared);
    } on MadarError catch (e) {
      if (!mounted) return;
      setState(() {
        _clearing = false;
        _clearError = bridge.humanMessage(e);
      });
    }
  }

  Future<void> _addPoints() async {
    final o = _outcome;
    await showMadarSheet<bool>(
      context,
      size: SheetSize.hug,
      maxWidth: Responsive.sheetCompactMaxWidth,
      builder: (_) => LoyaltyAwardSheet(
        orderId: o.orderId,
        // A just-rung cart sale is known by its client key — the server id
        // may not exist yet.
        orderKey: o.orderId == null ? o.orderKey : null,
        orderCreatedAt: o.createdAt,
        // If a card was scanned to pay, it is the same customer collecting —
        // no second scan.
        customerId: o.loyaltyCustomerId,
      ),
    );
  }
}
