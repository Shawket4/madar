/// Queue › Online — the branch's live online orders as a table (rows beside
/// the order's pane on a wide iPad, like Bills), one next step per row:
/// `NEW → Accept · ACCEPTED → Start preparing · PREPARING → Mark ready ·
/// READY → Out for delivery · OUT → Charge`. A pickup order walks no steps:
/// once accepted, its one act is Charge. Where the shop has riders a street
/// order's one act is Send; one a rider has leaves the list for the riders'
/// strip above it, and their pane takes the order pane's place.
///
/// A step is BLOCKING: its button spins, steady, until the server has
/// answered, then shows the next step's words — once. It asks for the step's
/// target, so a second tap or a retry cannot move the order twice.
///
/// Accept is one act with the ready-in time: the branch's base is the
/// preselected chip, so a new order is accepted in one tap on the card.
/// Decline needs a reason. A card whose status changed under the teller
/// (409) flips to its new state with a one-line notice, no dialog. Offline,
/// the segment shows the last list and says so; every action here is an
/// online call and answers in words where you tap it.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:feature_incoming/src/details_sheets.dart';
import 'package:feature_incoming/src/incoming_provider.dart';
import 'package:feature_incoming/src/queue_strings.dart';
import 'package:feature_incoming/src/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

class OnlineSegment extends ConsumerStatefulWidget {
  const OnlineSegment({super.key});

  @override
  ConsumerState<OnlineSegment> createState() => _OnlineSegmentState();
}

class _OnlineSegmentState extends ConsumerState<OnlineSegment> {
  @override
  void initState() {
    super.initState();
    // (Re)entering the segment refreshes the board — deferred a microtask
    // because provider writes are illegal while the tree is building.
    unawaited(
      Future<void>.microtask(() {
        if (mounted) _reload();
      }),
    );
  }

  void _reload() =>
      unawaited(ref.read(incomingProvider.notifier).loadDeliveryOrders());

  // ── sheet launchers ────────────────────────────────────────────────────────

  /// The order over the list, where there is no pane beside it: the same
  /// details with the same acts under them. An act closes the sheet first,
  /// so whatever it opens stands alone.
  Future<void> _view(DeliveryOrderView tapped) async {
    final act = await showMadarSheet<VoidCallback>(
      context,
      size: SheetSize.large,
      maxWidth: Responsive.listMaxWidth,
      builder: (sheetContext) => Consumer(
        builder: (context, ref, _) {
          // As it is now: it may move while the sheet is open.
          final o =
              ref.watch(
                incomingProvider.select(
                  (s) => s.onlineOrders
                      .where((o) => o.id == tapped.id)
                      .firstOrNull,
                ),
              ) ??
              tapped;
          return DeliveryDetailsSheet(
            order: o,
            footer: _footer(o, (act) => MadarSheet.close(sheetContext, act)),
          );
        },
      ),
    );
    if (mounted) act?.call();
  }

  /// The acts under an order's details; [run] does the chosen one (or first
  /// closes the sheet it was chosen in).
  Widget _footer(DeliveryOrderView o, void Function(VoidCallback act) run) =>
      _OnlinePaneFooter(
        key: ValueKey('foot-${o.id}'),
        order: o,
        onPrimary: (readyIn) => run(() => _primary(o, readyIn: readyIn)),
        onSend: () => run(() => _send(o)),
        onReady: () => run(() => _step(o, 'ready')),
        onPaid: () => run(() => unawaited(_paid(o))),
        onDecline: () => run(() => unawaited(_decline(o))),
        onCancel: () => run(() => unawaited(_cancel(o))),
      );

  void _send(DeliveryOrderView o) {
    ref.read(incomingProvider.notifier).clearError();
    unawaited(showSendSheet(context, orderId: o.id));
  }

  void _step(DeliveryOrderView o, String to) =>
      unawaited(ref.read(incomingProvider.notifier).stepDelivery(o, to: to));

  Future<void> _paid(DeliveryOrderView o) => showMadarSheet<void>(
    context,
    size: SheetSize.hug,
    maxWidth: Responsive.sheetCompactMaxWidth,
    builder: (_) => _PaidSheet(order: o),
  );

  /// Charge = the ONE tender drawer; method-only for an online order (all
  /// `deliveryFinalize` takes). The drawer books the sale and prints; the
  /// board re-reads so the card leaves, and the shell learns of the sale.
  /// One drawer at a time: a double tap on Charge opened two over one order.
  bool _charging = false;

  Future<void> _charge(DeliveryOrderView o) async {
    if (_charging) return;
    _charging = true;
    try {
      ref.read(incomingProvider.notifier).clearError();
      final outcome = await showCharge(context, ChargeTarget.online(o));
      if (outcome == null || !mounted) return;
      await ref.read(incomingProvider.notifier).loadDeliveryOrders();
      ref.read(shellProvider.notifier).refresh();
    } finally {
      if (mounted) _charging = false;
    }
  }

  Future<void> _decline(DeliveryOrderView o) async {
    await showMadarSheet<void>(
      context,
      size: SheetSize.hug,
      maxWidth: Responsive.sheetCompactMaxWidth,
      builder: (_) => _DeclineSheet(order: o),
    );
  }

  Future<void> _cancel(DeliveryOrderView o) async {
    await showMadarSheet<void>(
      context,
      size: SheetSize.hug,
      maxWidth: Responsive.sheetCompactMaxWidth,
      builder: (_) => _CancelSheet(order: o),
    );
  }

  /// The order shown in the pane beside the list (wide layouts only).
  String? _selectedId;

  /// The rider whose count is open in the pane's place, instead of an order.
  String? _riderId;

  /// The row's one next act. Accept from a row takes the branch's base
  /// ready-in time; the pane offers the other choices. A step asks for its
  /// TARGET — the step after the one the teller is looking at.
  void _primary(DeliveryOrderView o, {int? readyIn}) {
    final notifier = ref.read(incomingProvider.notifier);
    switch (onlineAct(o, riders: ref.read(shopUsesRidersProvider))) {
      case OnlineAct.accept:
        final prep = ref.read(incomingProvider).prepChoices;
        unawaited(
          notifier.acceptDelivery(o, readyInMinutes: readyIn ?? prep?.first),
        );
      case OnlineAct.send:
        _send(o);
      case OnlineAct.charge:
        unawaited(_charge(o));
      case OnlineAct.step:
        _step(o, onlineStepTarget(o)!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    ref.watch(incomingProvider.select((s) => s.deliveryOrders));
    final orders = ref.read(incomingProvider).onlineOrders.toList();
    final riders = ref.watch(shopUsesRidersProvider);
    final loading = ref.watch(
      incomingProvider.select((s) => s.isLoadingDelivery),
    );
    final stale = ref.watch(incomingProvider.select((s) => s.onlineStale));
    final error = ref.watch(incomingProvider.select((s) => s.error));
    final busyIds = ref.watch(incomingProvider.select((s) => s.busyOrderIds));
    final currency = ref.watch(
      shellProvider.select((s) => s.session?.currencyCode ?? ''),
    );
    final layout = context.madarLayout;
    String t(String key) => bridge.tr(key: key);

    // New orders first (they want a hand), then by arrival.
    final sorted = [...orders]
      ..sort((a, b) {
        final ra = a.status == 'received' ? 0 : 1;
        final rb = b.status == 'received' ? 0 : 1;
        if (ra != rb) return ra - rb;
        return a.createdAt.compareTo(b.createdAt);
      });

    final MadarTableState<DeliveryOrderView> tableState;
    if (loading && orders.isEmpty && !stale) {
      tableState = const MadarTableState.loading(rows: 4);
    } else if (error != null && orders.isEmpty && !stale) {
      tableState = MadarTableState.error(
        message: error.of(bridge),
        retryLabel: t('history.retry'),
        onRetry: _reload,
      );
    } else {
      tableState = MadarTableState.data(sorted);
    }

    // A tap on the spinning button is its own: it must not reach the row and
    // open the order.
    Widget primaryFor(DeliveryOrderView o) => GestureDetector(
      onTap: busyIds.contains(o.id) ? () {} : null,
      child: MadarButton(
        label: onlinePrimaryLabel(bridge, o, riders: riders),
        size: MadarButtonSize.compact,
        variant: o.status == 'received'
            ? MadarButtonVariant.primary
            : MadarButtonVariant.secondary,
        loading: busyIds.contains(o.id),
        onTap: () => _primary(o),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final inner = constraints.maxWidth - 2 * layout.gutter;
        final split = !layout.isPhone && inner >= kQueueSplitMinWidth;
        final paneWidth = queuePaneWidth(inner);
        // Their pane stays while they have anything to count.
        final riderId =
            split &&
                ref
                    .watch(ridersProvider)
                    .any(
                      (r) => r.id == _riderId && (r.ordersOut > 0 || r.unsaved),
                    )
            ? _riderId
            : null;
        final selected = split && riderId == null
            ? sorted.where((o) => o.id == _selectedId).firstOrNull ??
                  sorted.firstOrNull
            : null;

        // Beside the pane the columns are too narrow for a number, a name and
        // the facts: the facts then stand under the name.
        final listWidth = split ? inner - paneWidth - Space.lg : inner;
        final twoLines = split && listWidth >= Responsive.wideTable;

        final table = MadarDataTable<DeliveryOrderView>(
          state: tableState,
          // A short or empty list still pulls to refresh.
          physics: MadarRefresh.physics,
          rowKey: (o) => o.id,
          empty: MadarEmptyContent(
            title: bridge.trOr(QueueKeys.emptyOnline),
            message: t('queue.empty_online_hint'),
          ),
          columns: [
            MadarColumn(
              id: 'customer',
              label: t('order.customer'),
              text: twoLines ? null : deliveryTitle,
              cell: twoLines
                  ? (context, o) => _OrderCell(
                      title: deliveryTitle(o),
                      facts: onlineFacts(bridge, o),
                    )
                  : null,
              emphasis: true,
              flex: 2,
              phone: MadarPhoneRole.title,
            ),
            if (!twoLines)
              MadarColumn(
                id: 'channel',
                label: t('queue.col_channel'),
                text: (o) => onlineFacts(bridge, o),
                flex: 3,
              ),
            MadarColumn.status(
              id: 'status',
              label: t('queue.col_status'),
              status: (o) => MadarStatus(
                t('delivery.status.${o.status}'),
                tone: deliveryTone(o.status),
              ),
              width: 150,
            ),
            if (!twoLines || listWidth >= _timeFitsFrom)
              MadarColumn(
                id: 'time',
                label: t('queue.col_time'),
                text: (o) => clockLabel(bridge, o.createdAt),
                mono: true,
                muted: true,
                width: 72,
                priority: 1,
              ),
            MadarColumn.money(
              id: 'total',
              label: t('order.total'),
              minor: (o) => o.totalMinor,
              currency: currency,
              width: 132,
            ),
            MadarColumn(
              id: 'next',
              label: '',
              cell: (context, o) => primaryFor(o),
              width: 136,
              align: MadarColumnAlign.end,
              phone: MadarPhoneRole.hidden,
            ),
          ],
          rail: (o) => deliveryTone(o.status),
          selected: split ? (o) => o.id == selected?.id : null,
          onTap: (o) => split
              ? setState(() {
                  _selectedId = o.id;
                  _riderId = null;
                })
              : unawaited(_view(o)),
          chevron: false,
          trailing: layout.isPhone ? (context, o) => primaryFor(o) : null,
        );

        final list = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.md,
          children: [
            if (stale)
              NoticeBanner(
                text: bridge.trOr(QueueKeys.offlineNotice),
                icon: 'wifi.slash',
              ),
            if (error != null && (orders.isNotEmpty || stale))
              NoticeBanner(
                text: error.of(bridge),
                tone: ChipTone.danger,
                icon: 'exclamationmark.circle',
              ),
            Flexible(child: table),
            // Accepting per channel stays at the foot of the segment on a
            // phone; the tablet header carries it, via the screen.
            if (layout.isPhone) const AcceptingRow(),
          ],
        );

        return Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
            layout.gutter,
            Space.lg,
            layout.gutter,
            Space.lg,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              RidersStrip(
                padding: const EdgeInsetsDirectional.only(bottom: Space.md),
                selectedId: riderId,
                onOpen: split ? (id) => setState(() => _riderId = id) : null,
              ),
              Expanded(
                child: !split
                    ? list
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: Space.lg,
                        children: [
                          Expanded(child: list),
                          SizedBox(
                            width: paneWidth,
                            child: riderId != null
                                ? MadarCard(
                                    flush: true,
                                    child: RiderPane(
                                      key: ValueKey('rider-$riderId'),
                                      riderId: riderId,
                                      onClose: () => mounted
                                          ? setState(() => _riderId = null)
                                          : null,
                                    ),
                                  )
                                : selected == null
                                ? const SizedBox.shrink()
                                : MadarCard(
                                    flush: true,
                                    child: DeliveryDetailsSheet(
                                      key: ValueKey('pane-${selected.id}'),
                                      order: selected,
                                      footer: _footer(selected, (act) => act()),
                                    ),
                                  ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Beside the pane, the list has room for when an order came from this width.
const double _timeFitsFrom = 780;

/// A row's quiet line, what matters first (a narrow list cuts its end): it came
/// back, where it goes, how it is paid, when it is ready, how it came. A street
/// order's zone says more than the word for its channel.
String onlineFacts(MadarBridge bridge, DeliveryOrderView o) {
  final byPhone = o.byPhone ?? false;
  return [
    ?wasWithLabel(bridge, o),
    if (o.zoneName case final zone?)
      zone
    else if (!byPhone)
      bridge.tr(key: 'delivery.${o.channel}'),
    ?onlinePaysLabel(bridge, o),
    ?onlineReadyLabel(bridge, o),
    if (byPhone) bridge.tr(key: 'phone_order.badge'),
  ].join(' · ');
}

/// The order in one cell: its number and name over its facts.
class _OrderCell extends StatelessWidget {
  const _OrderCell({required this.title, required this.facts});

  final String title;
  final String facts;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MadarClippedText(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: MadarType.title.copyWith(color: colors.textPrimary),
        ),
        MadarClippedText(
          facts,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: MadarType.bodySm.copyWith(color: colors.textSecondary),
        ),
      ],
    );
  }
}

/// What the kitchen said, or what the shop promised — never both, and
/// nothing at all before the order is accepted (the core drops the promise
/// the moment the kitchen calls the order ready).
String? onlineReadyLabel(MadarBridge bridge, DeliveryOrderView o) {
  final stamp = o.readyAt ?? o.promisedReadyAt;
  if (stamp == null) return null;
  final word = bridge.trOr(
    o.readyAt == null ? QueueKeys.readyBy : QueueKeys.readyAt,
  );
  return '$word ${clockLabel(bridge, stamp)}';
}

/// How it is paid: already, by what, or how the customer said they would.
String? onlinePaysLabel(MadarBridge bridge, DeliveryOrderView o) {
  if (o.prepaidMethod case final method?) {
    return '${bridge.tr(key: 'phone_order.already_paid')} '
        '(${o.prepaidLabel ?? method})';
  }
  final hint = o.paymentHint ?? '';
  return hint.isEmpty ? null : hint;
}

/// "Was with Ahmed": it left once and came back.
String? wasWithLabel(MadarBridge bridge, DeliveryOrderView o) {
  final name = o.riderName;
  if (name == null || o.isTerminal || (o.withRider ?? false)) return null;
  return bridge.tr(key: 'riders.was_with').replaceAll('{name}', name);
}

/// The primary's word for an order's next act: Accept, Send, the step's own
/// word, or Charge where the order is finalised (see [onlineAct]).
String onlinePrimaryLabel(
  MadarBridge bridge,
  DeliveryOrderView o, {
  required bool riders,
}) => switch (onlineAct(o, riders: riders)) {
  OnlineAct.accept => bridge.trOr(QueueKeys.accept),
  OnlineAct.send => bridge.tr(key: 'riders.send'),
  OnlineAct.charge => bridge.trOr(QueueKeys.chargeOnline),
  OnlineAct.step => bridge.tr(key: 'delivery.action.${onlineStepTarget(o)}'),
};

/// Under an order's details: a NEW order's ready-in choice with Accept and
/// Decline; later, the next act (Send with a rider, a step, or Charge with its
/// figure at the last one, the same bar Bills uses), its paper, and Cancel.
class _OnlinePaneFooter extends ConsumerStatefulWidget {
  const _OnlinePaneFooter({
    required this.order,
    required this.onPrimary,
    required this.onSend,
    required this.onReady,
    required this.onPaid,
    required this.onDecline,
    required this.onCancel,
    super.key,
  });

  final DeliveryOrderView order;
  final ValueChanged<int?> onPrimary;

  /// Pick a rider for it.
  final VoidCallback onSend;
  final VoidCallback onReady;

  /// "Already paid…": say what with.
  final VoidCallback onPaid;
  final VoidCallback onDecline;
  final VoidCallback onCancel;

  @override
  ConsumerState<_OnlinePaneFooter> createState() => _OnlinePaneFooterState();
}

class _OnlinePaneFooterState extends ConsumerState<_OnlinePaneFooter> {
  int? _readyIn;

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    final o = widget.order;
    final busy = ref.watch(
      incomingProvider.select((s) => s.busyOrderIds.contains(o.id)),
    );
    final notice = ref.watch(incomingProvider.select((s) => s.notices[o.id]));
    final prep = ref.watch(incomingProvider.select((s) => s.prepChoices));
    final currency = ref.watch(
      shellProvider.select((s) => s.session?.currencyCode ?? ''),
    );
    final isNew = o.status == 'received';
    final riders = ref.watch(shopUsesRidersProvider);
    final act = onlineAct(o, riders: riders);
    final street = isStreetOrder(o);
    MadarButton small(String label, MadarGlyph glyph, VoidCallback onTap) =>
        MadarButton(
          label: label,
          glyph: glyph,
          size: MadarButtonSize.compact,
          variant: MadarButtonVariant.secondary,
          enabled: !busy,
          onTap: onTap,
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        if (notice != null)
          CardNotice(
            text: notice.of(bridge),
            onDismiss: () =>
                ref.read(incomingProvider.notifier).clearNotice(o.id),
          ),
        if (isNew && prep != null) ...[
          MadarSectionHeader(text: bridge.trOr(QueueKeys.readyIn)),
          Row(
            spacing: Space.sm,
            children: [
              for (final m in prep)
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: MadarChip.tile(
                      label: bridge
                          .tr(key: 'queue.prep_minutes')
                          .replaceAll('{count}', '$m'),
                      selected: (_readyIn ?? prep.first) == m,
                      onTap: () => setState(() => _readyIn = m),
                    ),
                  ),
                ),
            ],
          ),
        ],
        if (act == OnlineAct.charge)
          MadarMoneyBar(
            label: bridge.trOr(QueueKeys.chargeOnline),
            amountMinor: o.totalMinor,
            currency: currency,
            loading: busy,
            onTap: () => widget.onPrimary(null),
          )
        else
          MadarButton(
            label: onlinePrimaryLabel(bridge, o, riders: riders),
            glyph: act == OnlineAct.send ? MadarGlyph.bike : null,
            loading: busy,
            onTap: () => widget.onPrimary(_readyIn),
          ),
        if (!isNew)
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              // Out with nobody, or the shop's first rider is still to add.
              if (street && act != OnlineAct.send && (o.canSend ?? false))
                small(
                  bridge.tr(key: 'riders.send_title'),
                  MadarGlyph.bike,
                  widget.onSend,
                ),
              if (act == OnlineAct.send && o.status != 'ready')
                small(
                  bridge.tr(key: 'delivery.action.ready'),
                  MadarGlyph.check,
                  widget.onReady,
                ),
              if (street && riders) ...[
                small(
                  '${bridge.tr(key: 'phone_order.already_paid')}…',
                  MadarGlyph.wallet,
                  widget.onPaid,
                ),
                small(
                  bridge.tr(key: 'slip.print'),
                  MadarGlyph.printer,
                  () => printBagSlip(ref, o.id),
                ),
              ],
              small(
                bridge.tr(key: 'slip.kitchen'),
                MadarGlyph.chef,
                () => unawaited(
                  ref.read(incomingProvider.notifier).printForKitchen(o),
                ),
              ),
            ],
          ),
        MadarButton(
          label: isNew
              ? bridge.trOr(QueueKeys.decline)
              : bridge.tr(key: 'delivery.cancel'),
          variant: MadarButtonVariant.ghost,
          enabled: !busy,
          onTap: isNew ? widget.onDecline : widget.onCancel,
        ),
      ],
    );
  }
}

/// "Already paid…": the method the customer has paid with, or that they have
/// not after all.
class _PaidSheet extends ConsumerWidget {
  const _PaidSheet({required this.order});

  final DeliveryOrderView order;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final colors = context.madarColors;
    final methods = ref.watch(deliveryMethodsProvider);
    final error = ref.watch(incomingProvider.select((s) => s.error));
    final prepaid = order.prepaidMethod;

    Future<void> mark(String? method) async {
      final ok = await ref
          .read(incomingProvider.notifier)
          .setPrepaid(order, method);
      if (ok && context.mounted) MadarSheet.close<void>(context);
    }

    return SingleChildScrollView(
      padding: const EdgeInsetsDirectional.symmetric(vertical: Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.symmetric(
              horizontal: Space.xl,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.sm,
              children: [
                Text(
                  bridge.tr(key: 'phone_order.already_paid'),
                  style: MadarType.h2.copyWith(color: colors.textPrimary),
                ),
                Text(
                  deliveryTitle(order),
                  style: MadarType.body.copyWith(color: colors.textSecondary),
                ),
                if (error != null)
                  NoticeBanner(
                    text: error.of(bridge),
                    tone: ChipTone.danger,
                    icon: 'exclamationmark.circle',
                  ),
              ],
            ),
          ),
          Column(
            children: [
              for (final m in methods.where((m) => !m.isCash))
                MadarListRow.pick(
                  key: ValueKey('paid:${m.name}'),
                  title: m.label,
                  glyph: paymentGlyph(m.icon),
                  selected: m.name == prepaid,
                  onTap: () => unawaited(mark(m.name)),
                ),
            ],
          ),
          if (prepaid != null)
            Padding(
              padding: const EdgeInsetsDirectional.symmetric(
                horizontal: Space.xl,
              ),
              child: MadarButton(
                key: const ValueKey('paid:none'),
                label: bridge.tr(key: 'phone_order.not_paid'),
                variant: MadarButtonVariant.secondary,
                onTap: () => unawaited(mark(null)),
              ),
            ),
        ],
      ),
    );
  }
}

/// Accepting per channel: auto / open / closed, a tap cycles. Only the
/// channels the dashboard enabled are shown — a disabled one cannot be
/// opened from the till, so it is not a control. `pickup` / `umbrella` are
/// on the wire but not in the view, so they cannot appear yet.
class AcceptingRow extends ConsumerWidget {
  const AcceptingRow({this.compact = false, super.key});

  /// The tablet header's version: no leading label, chips only.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    final settings = ref.watch(
      incomingProvider.select((s) => s.deliverySettings),
    );
    if (settings == null) return const SizedBox.shrink();
    final channels = <(String, String, String)>[
      if (settings.inMallEnabled)
        (
          'in_mall',
          bridge.tr(key: 'delivery.in_mall'),
          settings.inMallOverride,
        ),
      if (settings.outsideEnabled)
        (
          'outside',
          bridge.tr(key: 'delivery.outside'),
          settings.outsideOverride,
        ),
    ];
    if (channels.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: Space.sm,
      runSpacing: Space.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (!compact)
          Text(
            bridge.tr(key: 'delivery.accepting'),
            style: MadarType.label.copyWith(color: colors.textSecondary),
          ),
        for (final (channel, label, mode) in channels)
          _AcceptingChip(channel: channel, label: label, mode: mode),
      ],
    );
  }
}

class _AcceptingChip extends ConsumerWidget {
  const _AcceptingChip({
    required this.channel,
    required this.label,
    required this.mode,
  });

  final String channel;
  final String label;
  final String mode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    final tone = switch (mode) {
      'closed' => MadarTone.danger,
      'open' => MadarTone.success,
      _ => MadarTone.accent,
    };
    return TactileScale(
      onTap: () {
        if (ref.read(incomingProvider).isBusy) return;
        MadarHaptics.selection();
        unawaited(
          ref.read(incomingProvider.notifier).cycleAccepting(channel, mode),
        );
      },
      child: Container(
        height: Metrics.chipHeight,
        padding: const EdgeInsetsDirectional.symmetric(horizontal: Space.lg),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(Radii.pill),
          border: Border.all(color: colors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: Space.sm,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: tone.color(colors),
                shape: BoxShape.circle,
              ),
              child: const SizedBox.square(dimension: 10),
            ),
            Text(
              '$label · ${bridge.tr(key: 'delivery.mode_$mode')}',
              style: MadarType.body.copyWith(color: colors.textPrimary),
            ),
          ],
        ),
      ),
    );
  }
}

/// Decline a NEW order. The reason is required here — the wire would take
/// none, but a refusal with no why is what the owner asks about the next
/// morning. Stock goes back: nothing was made.
class _DeclineSheet extends ConsumerStatefulWidget {
  const _DeclineSheet({required this.order});

  final DeliveryOrderView order;

  @override
  ConsumerState<_DeclineSheet> createState() => _DeclineSheetState();
}

class _DeclineSheetState extends ConsumerState<_DeclineSheet> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    final reason = _reason.text.trim();
    if (reason.isEmpty) return;
    final ok = await ref
        .read(incomingProvider.notifier)
        .declineDelivery(widget.order, reason: reason);
    if (!mounted || !ok) return;
    await Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    final error = ref.watch(incomingProvider.select((s) => s.error));
    final busy = ref.watch(incomingProvider.select((s) => s.isBusy));
    final o = widget.order;
    return Padding(
      padding: const EdgeInsetsDirectional.all(Space.card),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          Text(
            bridge.trOr(QueueKeys.decline),
            style: MadarType.h2.copyWith(color: colors.textPrimary),
          ),
          Row(
            spacing: Space.sm,
            children: [
              Flexible(
                child: MadarClippedText(
                  deliveryTitle(o),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MadarType.body.copyWith(color: colors.textSecondary),
                ),
              ),
              if (o.orderRef case final ref?)
                FigureText(ref, color: colors.textSecondary),
            ],
          ),
          // A failed decline surfaces INSIDE the sheet — the board's banner
          // sits behind the modal scrim.
          if (error case final error?)
            NoticeBanner(
              text: error.of(ref.bridge),
              tone: ChipTone.danger,
              icon: 'exclamationmark.circle',
            ),
          MadarField(
            controller: _reason,
            kind: MadarFieldKind.note,
            placeholder: bridge.trOr(QueueKeys.declineReason),
            glyph: MadarGlyph.note,
            autofocus: true,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => unawaited(_confirm()),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _reason,
            builder: (_, v, _) => MadarButton(
              label: bridge.trOr(QueueKeys.decline),
              glyph: MadarGlyph.xCircle,
              variant: MadarButtonVariant.danger,
              enabled: v.text.trim().isNotEmpty,
              loading: busy,
              onTap: () => unawaited(_confirm()),
            ),
          ),
        ],
      ),
    );
  }
}

/// Cancel a live order later in its life: optional reason, the restock
/// switch, a danger confirm. Restock off = the food was made and is wasted
/// (the frozen plan is deducted + logged as waste in the core).
class _CancelSheet extends ConsumerStatefulWidget {
  const _CancelSheet({required this.order});

  final DeliveryOrderView order;

  @override
  ConsumerState<_CancelSheet> createState() => _CancelSheetState();
}

class _CancelSheetState extends ConsumerState<_CancelSheet> {
  final _reason = TextEditingController();
  final _restock = ValueNotifier<bool>(true);

  @override
  void dispose() {
    _reason.dispose();
    _restock.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    final reason = _reason.text.trim();
    final ok = await ref
        .read(incomingProvider.notifier)
        .cancelDelivery(
          widget.order,
          reason: reason.isEmpty ? null : reason,
          restoreInventory: _restock.value,
        );
    if (!mounted || !ok) return;
    await Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    final error = ref.watch(incomingProvider.select((s) => s.error));
    final busy = ref.watch(incomingProvider.select((s) => s.isBusy));
    return Padding(
      padding: const EdgeInsetsDirectional.all(Space.card),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          Text(
            bridge.tr(key: 'delivery.cancel'),
            style: MadarType.h2.copyWith(color: colors.textPrimary),
          ),
          Text(
            deliveryTitle(widget.order),
            style: MadarType.body.copyWith(color: colors.textSecondary),
          ),
          if (error case final error?)
            NoticeBanner(
              text: error.of(ref.bridge),
              tone: ChipTone.danger,
              icon: 'exclamationmark.circle',
            ),
          MadarField(
            controller: _reason,
            kind: MadarFieldKind.note,
            placeholder: bridge.tr(key: 'delivery.cancel_reason'),
            glyph: MadarGlyph.note,
          ),
          Row(
            spacing: Space.sm,
            children: [
              Expanded(
                child: Text(
                  bridge.tr(key: 'delivery.restore_inventory'),
                  style: MadarType.body.copyWith(color: colors.textPrimary),
                ),
              ),
              Expanded(
                child: ValueListenableBuilder<bool>(
                  valueListenable: _restock,
                  builder: (_, restock, _) => MadarSegmented<bool>(
                    items: [
                      MadarSegmentItem(false, bridge.tr(key: 'toggle.off')),
                      MadarSegmentItem(true, bridge.tr(key: 'toggle.on')),
                    ],
                    value: restock,
                    onChanged: (value) => _restock.value = value,
                  ),
                ),
              ),
            ],
          ),
          MadarButton(
            label: bridge.tr(key: 'delivery.cancel'),
            glyph: MadarGlyph.xCircle,
            variant: MadarButtonVariant.danger,
            loading: busy,
            onTap: () => unawaited(_confirm()),
          ),
        ],
      ),
    );
  }
}
