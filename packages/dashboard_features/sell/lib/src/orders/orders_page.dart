/// `/orders` (the web's `features/orders/orders-page.tsx`, SELL-ORD rows):
/// every sale of the top bar's branch and period, and (`?tab=progress`) what
/// is still being made at a branch right now. One page, two tabs, one title.
library;

import 'dart:math' as math;

import 'package:dashboard_api/dashboard_api.dart'
    show Order, OrderFull, PaginatedOrders;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../order_flow/order_flow_providers.dart';
import '../order_flow/orders_in_progress.dart';
import '../shared/customer_link.dart';
import 'export_data.dart';
import 'export_sheet.dart';
import 'order_lines.dart';
import 'order_sheet.dart';
import 'orders_parts.dart';
import 'orders_providers.dart';
import 'void_access.dart';
import 'void_dialog.dart';

/// `ORDER_STATUSES`.
const List<String> orderStatuses = ['completed', 'voided'];

/// The teller / waiter search delay (`useDebounced(…, 350)`).
const Duration ordersSearchDelay = Duration(milliseconds: 350);

class OrdersPage extends ConsumerWidget {
  const OrdersPage({this.query = const {}, super.key});

  /// The route's builder (routes.dart points here; the search params are
  /// this unit's to read).
  static Widget route(BuildContext context, GoRouterState state) =>
      OrdersPage(query: state.uri.queryParameters);

  /// The web's `prefetchRoute('/orders')`: the list's first page, unfiltered
  /// but for the excluded items, as the page keys it (one till's with
  /// `?till=`), and the delivery block, once a branch or an
  /// org is in scope; `?order=` warms that order's sheet too.
  static void prefetch(DashPrefetcher warm, Scope s) {
    final q = warm.query;
    String? nonEmpty(String? v) => v == null || v.isEmpty ? null : v;
    if (q['tab'] == 'progress') {
      final branch = s.branchId;
      if (branch != null) warm(orderFlowLiveProvider(branch));
      return;
    }
    if (s.ordersEnabled) {
      final till =
          nonEmpty(q['till']) ??
          nonEmpty(q['till_id']) ??
          nonEmpty(q['shift_id']);
      final excluded = warm.read(excludedItemsProvider(s.orgId));
      warm(
        ordersListProvider(
          s.ordersFirstPageOf(till: till, exclude: excludeItemsParam(excluded)),
        ),
      );
      warm(ordersDeliveryProvider(s.deliveryRange));
      // The payment filter's methods, in the shop's own words.
      if (warm.read(authzStateProvider).can(Cap.paymentMethodsRead)) {
        warm(shopPaymentMethodsProvider);
      }
    }
    final order = nonEmpty(q['order']);
    if (order != null) {
      warm(orderDetailProvider(order));
      if (s.orgId case final org?) warm(orderCatalogProvider(org));
    }
  }

  final Map<String, String> query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final progress = query['tab'] == 'progress';
    final tabs = DashTabs<String>(
      value: progress ? 'progress' : 'all',
      onChange: (v) => _setQuery(context, {'tab': v == 'all' ? null : v}),
      items: [
        DashTab(value: 'all', label: t('orders.tabAll')),
        DashTab(value: 'progress', label: t('orders.tabProgress')),
      ],
    );
    if (progress) return OrdersInProgress(tabs: tabs);
    String? nonEmpty(String? v) => v == null || v.isEmpty ? null : v;
    return AllOrders(
      tabs: tabs,
      query: query,
      orderId: nonEmpty(query['order']),
      tillId:
          nonEmpty(query['till']) ??
          nonEmpty(query['till_id']) ??
          nonEmpty(query['shift_id']),
    );
  }
}

/// [patch] laid over the open page's search params (null removes one).
void _setQuery(BuildContext context, Map<String, String?> patch) {
  final router = GoRouter.of(context);
  final uri = router.routerDelegate.currentConfiguration.uri;
  if (uri.path != '/orders') return;
  final q = {...uri.queryParameters};
  for (final e in patch.entries) {
    final v = e.value;
    if (v == null) {
      q.remove(e.key);
    } else {
      q[e.key] = v;
    }
  }
  router.go(
    Uri(path: uri.path, queryParameters: q.isEmpty ? null : q).toString(),
  );
}

/// The "All orders" tab: the figures, the filters, the list and its export.
class AllOrders extends ConsumerStatefulWidget {
  const AllOrders({
    required this.tabs,
    this.query = const {},
    this.orderId,
    this.tillId,
    super.key,
  });

  final DashTabs<Object?> tabs;

  /// The search params a link opened the page with (`?pay=card`): they win
  /// over the filters remembered from last time.
  final Map<String, String> query;

  /// `?order=`: that order's sheet opens on load (SELL-ORD-011).
  final String? orderId;

  /// `?till=` (`?till_id=`, legacy `?shift_id=`): one till (SELL-ORD-010).
  final String? tillId;

  @override
  ConsumerState<AllOrders> createState() => _AllOrdersState();
}

class _AllOrdersState extends ConsumerState<AllOrders>
    with DashRememberedState {
  String _teller = '';
  String _waiter = '';
  String? _status;
  String? _payment;
  String? _type;
  String? _channel;

  /// The page asked for, and the filters it was asked under: any change to
  /// those filters is page 1 again (SELL-ORD-003).
  int _page = 0;
  String? _pageSig;

  /// The rows on screen while the next key loads (`keepPreviousData`).
  PaginatedOrders? _shown;

  final VoidDraft _voidDraft = VoidDraft();

  /// The order whose sheet is up.
  String? _sheet;

  // ── memory: the searches, filters and page come back with the page
  // (`DashRememberedState`). Not `?order=` (a sheet) nor `?till=` (a link's
  // one-till view, which the page offers no way to clear). ──

  @override
  String get memoryKey => 'sell.orders';

  @override
  Map<String, Object?> get rememberedValues => {
    'teller': _teller,
    'waiter': _waiter,
    'status': _status,
    'payment': _payment,
    'type': _type,
    'channel': _channel,
    'page': _page,
    'pageSig': _pageSig,
  };

  @override
  void restoreRemembered(DashMemo m) {
    String? known(String key, List<String> all) {
      final v = m.string(key);
      return dashStale(v, all) ? null : v;
    }

    _teller = m.getOr('teller', '');
    _waiter = m.getOr('waiter', '');
    _status = known('status', orderStatuses);
    // A method the shop no longer has is dropped once its list is here.
    _payment = m.string('payment');
    _type = known('type', const ['dine_in', 'delivery']);
    _channel = _type == 'delivery' ? known('channel', orderChannels) : null;
    // The page holds only under the filters (and scope) it was asked under.
    _page = m.getOr('page', 0);
    _pageSig = m.string('pageSig');
  }

  /// A link's own filters (`?status=`, `?pay=`, `?type=`, `?channel=`,
  /// `?teller=`, `?waiter=`) replace every remembered one.
  void _readLink() {
    final q = widget.query;
    const keys = ['status', 'pay', 'type', 'channel', 'teller', 'waiter'];
    if (!keys.any(q.containsKey)) return;
    String? one(String key, [List<String>? of]) {
      final v = q[key];
      if (v == null || v.isEmpty || v == 'all') return null;
      return of == null || of.contains(v) ? v : null;
    }

    _teller = one('teller') ?? '';
    _waiter = one('waiter') ?? '';
    _status = one('status', orderStatuses);
    _payment = one('pay');
    _type = one('type', const ['dine_in', 'delivery']);
    _channel = _type == 'delivery' ? one('channel', orderChannels) : null;
    _page = 0;
  }

  @override
  void initState() {
    super.initState();
    _readLink();
    _syncSheet(widget.orderId);
  }

  @override
  void didUpdateWidget(AllOrders old) {
    super.didUpdateWidget(old);
    if (old.orderId != widget.orderId) _syncSheet(widget.orderId);
  }

  Uri get _location =>
      GoRouter.of(context).routerDelegate.currentConfiguration.uri;

  /// `?order=` in place (shareable; closing removes it).
  void _setOrder(String? id) => _setQuery(context, {'order': id});

  /// Opens the sheet `?order=` names; another id closes the one up first.
  void _syncSheet(String? id) {
    if (id == _sheet) return;
    final previous = _sheet;
    _sheet = id;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (previous != null) {
        await Navigator.of(context, rootNavigator: true).maybePop();
      }
      if (id == null || !mounted || _sheet != id) return;
      await showOrderSheet(
        context,
        orderId: id,
        onVoid: (o) => _openVoid(o.id, _plainRefFull(o)),
      );
      if (!mounted || _sheet != id) return;
      _sheet = null;
      if (_location.queryParameters['order'] == id) _setOrder(null);
    });
  }

  static String _plainRefFull(OrderFull o) =>
      orderPlainRef(orderRef: o.orderRef, orderNumber: o.orderNumber);

  /// What the order sheet reads on open, warmed on a row's intent.
  void _warmSheet(Order o) {
    ref.warm(orderDetailProvider(o.id));
    final orgId = ref.read(orgIdProvider);
    if (orgId != null) ref.warm(orderCatalogProvider(orgId));
    final delivery = o.deliveryOrderId;
    if (o.orderType == 'delivery' && delivery != null) {
      ref.warm(orderDeliveryProvider(delivery));
    }
  }

  void _openVoid(String id, String ref) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        showVoidDialog(context, orderId: id, ref: ref, draft: _voidDraft);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(paymentTProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final scope = ref.watch(currentScopeProvider);
    final methods = ref.watch(paymentNamesProvider);
    // A method the shop no longer has (an old link) is no filter at all.
    if (_payment != null && methods != null && !methods.contains(_payment)) {
      _payment = null;
    }
    final excluded = ref.watch(excludedItemsProvider(scope.orgId));
    final enabled = scope.ordersEnabled;
    final phone = DashBreakpoints.isPhone(context);

    final sig = [
      scope.branchId,
      scope.from,
      scope.to,
      _status,
      _payment,
      _teller,
      _waiter,
      _type,
      _channel,
    ].join('|');
    // Another filter set is page 1 again; changing it back does not bring
    // the old page back (the web resets on every change).
    if (sig != _pageSig) {
      _pageSig = sig;
      _page = 0;
      rememberNow();
    }
    final page = _page;
    OrdersKey keyAt(int p) => (
      branchId: scope.branchId,
      from: scope.from,
      to: scope.to,
      status: _status,
      payment: _payment,
      teller: _teller.isEmpty ? null : _teller,
      waiter: _waiter.isEmpty ? null : _waiter,
      type: _type,
      // Channel only narrows delivery orders.
      channel: _type == 'delivery' ? _channel : null,
      exclude: excludeItemsParam(excluded),
      till: widget.tillId,
      page: p,
    );
    final key = keyAt(page + 1);
    final q = watchIfOrders(ref, enabled, () => ordersListProvider(key));
    if (q.value != null) _shown = q.value;
    final data = q.value ?? (q.isLoading ? _shown : null);
    final loading = data == null && q.awaitingFirst;
    // The web's table shows the error once React Query's retries are spent.
    final failed = q.hasError && !q.retrying;
    final summary = data?.summary;

    final delivery = watchIfOrders(
      ref,
      enabled,
      () => ordersDeliveryProvider(scope.deliveryRange),
    );

    final kpis = DashFigures(
      items: [
        DashLedgerItem(
          key: 'revenue',
          label: t('dashboard.revenue'),
          hint: t('orders.beforeRefunds'),
          value: summary?.revenue ?? 0,
          format: DashStatFormat.money,
          icon: 'coins',
          loading: loading,
        ),
        DashLedgerItem(
          key: 'completed',
          label: t('orders.completed'),
          value: summary?.completed ?? 0,
          format: DashStatFormat.number,
          icon: 'receipt',
          loading: loading,
        ),
        DashLedgerItem(
          key: 'line_items',
          label: t('orders.itemsSold'),
          value: summary?.lineItems ?? 0,
          format: DashStatFormat.number,
          icon: 'shopping-basket',
          loading: loading,
          hint: excluded.isEmpty
              ? null
              : t('analytics.nExcluded', count: excluded.length),
          action: OrdersExcludeItemsControl(orgId: scope.orgId),
        ),
        DashLedgerItem(
          key: 'voided',
          label: t('dashboard.voided'),
          value: summary?.voided ?? 0,
          format: DashStatFormat.number,
          icon: 'ban',
          tone: (summary?.voided ?? 0) > 0 ? DashTone.danger : DashTone.neutral,
          loading: loading,
        ),
        DashLedgerItem(
          key: 'discounts',
          label: t('orders.discounts'),
          value: summary?.discounts ?? 0,
          format: DashStatFormat.money,
          icon: 'percent',
          loading: loading,
        ),
      ],
    );

    final deliveryData = delivery.value;
    final deliveryBlock = (deliveryData?.totalOrders ?? 0) > 0
        ? Column(
            key: const ValueKey('orders-delivery'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.md,
            children: [
              DashSectionHeader(
                title: t('delivery.kpisTitle'),
                description: t('delivery.byChannel'),
              ),
              DeliveryChannels(
                data: deliveryData,
                loading: delivery.awaitingFirst,
              ),
            ],
          )
        : null;

    final table = DashDataTable<Order>(
      key: const ValueKey('orders-table'),
      columns: _columns(
        t,
        fmt,
        c,
        rows: data?.data ?? const [],
        // A counter has no waiters: no column of dashes pushing the total
        // off the page.
        waited:
            _waiter.isNotEmpty ||
            (data?.data ?? const <Order>[]).any(
              (o) => (o.waiterName ?? '').isNotEmpty,
            ),
      ),
      rows: data?.data ?? const [],
      rowKey: (o) => o.id,
      loading: loading,
      errorMessage: failed ? errorMessage(q.error, t) : null,
      onRetry: () => ref.invalidate(ordersListProvider(key)),
      retrying: q.isLoading,
      empty: DashEmptyState(
        icon: 'receipt',
        title: t('orders.emptyTitle'),
        description: t('orders.emptyBody'),
      ),
      onRowTap: (o) => _setOrder(o.id),
      onRowIntent: _warmSheet,
      selectedRowKey: widget.orderId,
      rowActions: (context, o) => _RowActions(
        order: o,
        onDetails: () => _setOrder(o.id),
        onDetailsIntent: () => _warmSheet(o),
        onVoid: () => _openVoid(
          o.id,
          orderPlainRef(orderRef: o.orderRef, orderNumber: o.orderNumber),
        ),
      ),
      pageIndex: page,
      total: failed ? null : data?.total,
      onPageChanged: (n) => setState(() {
        _page = n;
      }),
      onPageIntent: (n) => ref.warm(ordersListProvider(keyAt(n + 1))),
      rowSemanticLabel: (o) => orderDisplayRef(
        orderRef: o.orderRef,
        displayNumber: o.displayNumber,
        orderNumber: o.orderNumber,
      ),
    );

    DashOption<String> opt(String v, String label) =>
        DashOption(value: v, label: label);
    // An option about to be picked warms the first page it will show.
    void warmPick(void Function() pick) {
      if (!enabled) return;
      final (status, payment, type, channel) = (
        _status,
        _payment,
        _type,
        _channel,
      );
      pick();
      final k = keyAt(1);
      _status = status;
      _payment = payment;
      _type = type;
      _channel = channel;
      ref.warm(ordersListProvider(k));
    }

    final filtered =
        _teller.isNotEmpty ||
        _waiter.isNotEmpty ||
        _status != null ||
        _payment != null ||
        _type != null;
    final filters = <Widget>[
      _sized(
        phone,
        DashSearchInput(
          key: const ValueKey('orders-teller'),
          value: _teller,
          placeholder: t('orders.searchTeller'),
          debounce: ordersSearchDelay,
          onChanged: (v) => setState(() => _teller = v),
        ),
      ),
      _sized(
        phone,
        DashSearchInput(
          key: const ValueKey('orders-waiter'),
          value: _waiter,
          placeholder: t('orders.searchWaiter'),
          debounce: ordersSearchDelay,
          onChanged: (v) => setState(() => _waiter = v),
        ),
      ),
      DashFilterSelect<String>(
        key: const ValueKey('orders-status'),
        label: t('common.status'),
        allLabel: t('orders.allStatuses'),
        value: _status,
        minWidth: Space.xxl * 3.5,
        options: [for (final s in orderStatuses) opt(s, t('orderStatus.$s'))],
        onChanged: (v) => setState(() => _status = v),
        onOptionIntent: (v) => warmPick(() => _status = v),
      ),
      DashFilterSelect<String>(
        key: const ValueKey('orders-payment'),
        label: t('orders.payment'),
        allLabel: t('orders.allPayments'),
        value: _payment,
        minWidth: Space.xxl * 4,
        options: [
          for (final m in methods ?? const <String>[])
            opt(m, orTranslated(t, 'payments.$m', m)),
        ],
        onChanged: (v) => setState(() => _payment = v),
        onOptionIntent: (v) => warmPick(() => _payment = v),
      ),
      DashFilterSelect<String>(
        key: const ValueKey('orders-type'),
        label: t('orders.type'),
        allLabel: t('orders.allTypes'),
        value: _type,
        minWidth: Space.xxl * 3.5,
        options: [
          opt('dine_in', t('orders.dineIn')),
          opt('delivery', t('orders.delivery')),
        ],
        onChanged: (v) => setState(() {
          _type = v;
          if (v != 'delivery') _channel = null;
        }),
        onOptionIntent: (v) => warmPick(() {
          _type = v;
          if (v != 'delivery') _channel = null;
        }),
      ),
      if (_type == 'delivery')
        DashFilterSelect<String>(
          key: const ValueKey('orders-channel'),
          label: t('orders.channel'),
          allLabel: t('orders.allChannels'),
          value: _channel,
          minWidth: Space.xxl * 3.5,
          options: [
            for (final ch in orderChannels) opt(ch, channelLabel(t, ch)),
          ],
          onChanged: (v) => setState(() => _channel = v),
          onOptionIntent: (v) => warmPick(() => _channel = v),
        ),
      if (filtered)
        DashButton(
          key: const ValueKey('orders-clear-filters'),
          label: t('common.clearFilters'),
          icon: 'x',
          variant: DashButtonVariant.ghost,
          onPressed: () => setState(() {
            _teller = '';
            _waiter = '';
            _status = null;
            _payment = null;
            _type = null;
            _channel = null;
          }),
        ),
    ];

    return DashPageScope(
      branch: true,
      dates: true,
      child: DashListPage(
        title: t('nav.orders'),
        description: t('orders.subtitle'),
        tabs: widget.tabs,
        // The orders export is its own panel (presets, sheets, format, file
        // name); its branch read (the name in the file) is warmed first.
        exportButton: DashIntent(
          onIntent: scope.branchId == null || !enabled
              ? null
              : () => ref.warm(ordersExportBranchProvider(scope.branchId!)),
          // A plain button: the export sheet asks the format itself.
          child: DashButton(
            key: const ValueKey('orders-export'),
            label: t('common.exportMenu'),
            icon: 'download',
            variant: DashButtonVariant.outline,
            onPressed: !enabled
                ? null
                : () => showOrdersExport(
                    context,
                    listKey: key,
                    filters: OrdersExportFilters(
                      branchId: scope.branchId,
                      from: scope.from,
                      to: scope.to,
                      status: _status,
                      payment: _payment,
                      teller: key.teller,
                      waiter: key.waiter,
                      till: widget.tillId,
                    ),
                  ),
          ),
        ),
        figures: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.xl,
          children: [kpis, ?deliveryBlock],
        ),
        filters: filters,
        child: table,
      ),
    );
  }

  /// Full width on a phone, 192 from `sm` (`w-full sm:w-48`).
  Widget _sized(bool phone, Widget child) =>
      SizedBox(width: phone ? double.infinity : Space.xxl * 6, child: child);

  /// The room the page's longest number needs: its last digits are the only
  /// ones that tell two orders of a day apart, so it is never cut.
  double _refWidth(List<Order> rows) {
    final longest = rows
        .map(
          (o) => orderDisplayRef(
            orderRef: o.orderRef,
            displayNumber: o.displayNumber,
            orderNumber: o.orderNumber,
          ),
        )
        .fold('', (a, b) => b.length > a.length ? b : a);
    final painter = TextPainter(
      text: TextSpan(
        text: longest,
        // The page's own letter spacing counts too.
        style: DefaultTextStyle.of(context).style.merge(DashType.monoMedium),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width.ceilToDouble() + Space.md * 2 + Space.sm;
    painter.dispose();
    return math.max(width, Space.xxl * 5 + Space.xs);
  }

  List<DashColumn<Order>> _columns(
    Translator t,
    DashFormat fmt,
    MadarColors c, {
    required bool waited,
    required List<Order> rows,
  }) {
    String payments(Order o) => o.paymentLegs.length <= 1
        ? orTranslated(t, 'payments.${o.paymentMethod}', o.paymentMethod)
        : o.paymentLegs
              .map(
                (l) =>
                    '${orTranslated(t, 'payments.${l.method}', l.method)} ${fmt.fmtMoney(l.amount)}',
              )
              .join(' ');
    return [
      DashColumn<Order>(
        id: 'ref',
        label: '#',
        numeric: true,
        align: DashAlign.start,
        phone: DashPhoneRole.title,
        text: (o) => orderDisplayRef(
          orderRef: o.orderRef,
          displayNumber: o.displayNumber,
          orderNumber: o.orderNumber,
        ),
        cell: (context, o) => Wrap(
          spacing: Space.sm,
          runSpacing: DashMetrics.hair,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            MadarClippedText(
              orderDisplayRef(
                orderRef: o.orderRef,
                displayNumber: o.displayNumber,
                orderNumber: o.orderNumber,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DashType.monoMedium.copyWith(color: c.textPrimary),
            ),
            if (o.orderType == 'delivery')
              DeliveryChannelBadge(
                channel: o.deliveryChannel,
                label: channelLabel(t, o.deliveryChannel),
              ),
          ],
        ),
        minWidth: _refWidth(rows),
      ),
      DashColumn<Order>(
        id: 'date',
        label: t('common.date'),
        numeric: true,
        align: DashAlign.start,
        text: (o) => fmt.fmtDateTime(o.createdAt, o.timezone),
        cell: (context, o) => Text(
          fmt.fmtDateTime(o.createdAt, o.timezone),
          maxLines: 1,
          softWrap: false,
          style: DashType.mono.copyWith(color: c.textSecondary),
        ),
        minWidth: Space.xxl * 5 - Space.xs,
      ),
      DashColumn<Order>(
        id: 'customer',
        label: t('orders.customer'),
        text: (o) => o.customerName ?? '—',
        cell: (context, o) => (o.customerName ?? '').isEmpty
            ? Text('—', style: DashType.body.copyWith(color: c.textPrimary))
            : CustomerLink(name: o.customerName!, customerId: o.customerId),
        // The floors fit every column at 1440 (the web's content-sized
        // table); a longer name is cut and reads whole on a hold.
        minWidth: Space.xxl * 2.25,
        flex: 3,
      ),
      DashColumn<Order>(
        id: 'service',
        label: t('orders.service'),
        text: (o) => t('orders.serviceMode.${serviceModeOf(o.serviceMode)}'),
        cell: (context, o) => _ServiceMode(mode: serviceModeOf(o.serviceMode)),
        minWidth: Space.xxl * 2.75,
      ),
      DashColumn<Order>(
        id: 'teller',
        label: t('tills.teller'),
        // Who sold: the person picked at checkout, else the signed-in one.
        text: (o) => o.seller.teller,
        minWidth: Space.xxl * 2.5,
      ),
      if (waited)
        DashColumn<Order>(
          id: 'waiter',
          label: t('tills.waiter'),
          text: (o) => (o.waiterName ?? '').isEmpty ? '—' : o.waiterName!,
          // Mostly "—": the narrowest name column.
          minWidth: Space.xxl * 2 + Space.sm,
        ),
      DashColumn<Order>(
        id: 'status',
        label: t('common.status'),
        text: (o) => orTranslated(t, 'orderStatus.${o.status}', o.status),
        cell: (context, o) => Wrap(
          spacing: Space.xs + DashMetrics.hair,
          runSpacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OrderStatusPill(status: o.status),
            if (o.priceFlagged ?? false) _PriceFlagBadge(order: o),
          ],
        ),
        minWidth: Space.xxl * 4 - Space.xs,
      ),
      DashColumn<Order>(
        id: 'payment',
        label: t('orders.payment'),
        text: payments,
        cell: (context, o) => o.paymentLegs.length <= 1
            ? Text(
                payments(o),
                style: DashType.body.copyWith(color: c.textPrimary),
              )
            : Wrap(
                spacing: Space.xs,
                runSpacing: DashMetrics.hair,
                children: [
                  for (final l in o.paymentLegs)
                    Text.rich(
                      TextSpan(
                        style: DashType.small.copyWith(color: c.textPrimary),
                        children: [
                          TextSpan(
                            text: orTranslated(
                              t,
                              'payments.${l.method}',
                              l.method,
                            ),
                          ),
                          TextSpan(
                            text: ' ${fmt.fmtMoney(l.amount)}',
                            style: DashType.mono.copyWith(
                              fontSize: DashType.small.fontSize,
                              color: c.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
        minWidth: Space.xxl * 3,
      ),
      DashColumn<Order>(
        id: 'tax',
        label: t('orders.tax'),
        numeric: true,
        text: (o) => fmt.fmtMoney(o.taxAmount),
        figure: (o) => fmt.fmtMoney(o.taxAmount),
        cell: (context, o) => Text(
          fmt.fmtMoney(o.taxAmount),
          maxLines: 1,
          softWrap: false,
          style: DashType.mono.copyWith(color: c.textSecondary),
        ),
        minWidth: Space.xxl * 3,
      ),
      DashColumn<Order>(
        id: 'total',
        label: t('common.total'),
        numeric: true,
        text: (o) => fmt.fmtMoney(o.totalAmount),
        figure: (o) => fmt.fmtMoney(o.totalAmount),
        cell: (context, o) => Text(
          fmt.fmtMoney(o.totalAmount),
          maxLines: 1,
          softWrap: false,
          style: DashType.monoStrong.copyWith(color: c.textPrimary),
        ),
        minWidth: Space.xxl * 3.5 + Space.xs,
      ),
    ];
  }
}

/// "…" on a row: Details, and Void order on a completed one (SELL-ORD-028).
class _RowActions extends ConsumerWidget {
  const _RowActions({
    required this.order,
    required this.onDetails,
    required this.onDetailsIntent,
    required this.onVoid,
  });

  final Order order;
  final VoidCallback onDetails;
  final VoidCallback onDetailsIntent;
  final VoidCallback onVoid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    // As far as the server would take it (FDASH-W2-6): not offered without
    // `orders.void`, disabled with the reason beyond its limits.
    final access = order.status != 'completed'
        ? VoidAccess.none
        : voidAccess(
            ref.watch(authzProvider),
            tellerId: order.tellerId,
            createdAt: order.createdAt,
            meId: ref.watch(currentSessionProvider.select((s) => s?.user.id)),
            now: ref.read(clockProvider)(),
          );
    return DashRowMenu(
      key: ValueKey('order-actions-${order.id}'),
      name: orderPlainRef(
        orderRef: order.orderRef,
        orderNumber: order.orderNumber,
      ),
      acts: [
        DashAct(
          label: t('common.details'),
          icon: 'eye',
          run: onDetails,
          onIntent: onDetailsIntent,
        ),
        if (access != VoidAccess.none)
          DashAct(
            label: t('orders.void'),
            icon: 'ban',
            danger: true,
            blockedBecause: access == VoidAccess.overLimit
                ? t('orders.voidOverLimit')
                : null,
            run: onVoid,
          ),
      ],
    );
  }
}

/// Pickup / Dine in on an order: a glyph and a word, never colour alone.
class _ServiceMode extends StatelessWidget {
  const _ServiceMode({required this.mode});

  final String mode;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xs,
      children: [
        DashIcon(
          mode == 'dine_in' ? 'utensils-crossed' : 'shopping-bag',
          size: IconSize.xs,
          color: c.textSecondary,
        ),
        Flexible(
          child: MadarClippedText(
            context.t('orders.serviceMode.$mode'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: DashType.body.copyWith(color: c.textPrimary),
          ),
        ),
      ],
    );
  }
}

/// "Offline price" (SELL-ORD-023): the sale was rung offline against an
/// older menu; the tooltip says by how much.
class _PriceFlagBadge extends ConsumerWidget {
  const _PriceFlagBadge({required this.order});

  final Order order;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final expected = order.priceExpectedTotal;
    final hint = [
      t('orders.offlinePriceHint'),
      if (expected != null && expected != order.totalAmount)
        t(
          'orders.offlinePriceExpected',
          args: {'amount': fmt.fmtMoney(expected)},
        ),
    ].join(' ');
    return DashPressable(
      key: ValueKey('price-flag-${order.id}'),
      tooltip: hint,
      semanticLabel: '${t('orders.offlinePrice')}. $hint',
      excludeChildSemantics: true,
      pressScale: false,
      onTap: () {},
      builder: (context, s) => DashStatusPill(
        small: true,
        tone: DashTone.warning,
        icon: 'triangle-alert',
        label: t('orders.offlinePrice'),
      ),
    );
  }
}
