/// Customers — every customer this till holds, most recent first, with the
/// open one's profile beside the table.
///
/// Laid out like Orders (the history screen): the header carries the count,
/// the search and "New customer" sit in its `below` slot, the body is one
/// [MadarDataTable]. Where the page is wide enough the profile opens in a pane
/// on the trailing side; narrower, a row pushes it ([CustomerProfileScreen]).
/// Both are the same [CustomerProfileBody].
///
/// Offline like every board: the rows are the till's own (`customersPage`),
/// a customer added or edited anywhere on the LAN or in the cloud shows on
/// the next tick, and nothing here waits on the network.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart'
    show
        AddProfileLines,
        CustomerProfileBody,
        CustomerSheet,
        CustomerTierTag,
        tierLook;
import 'package:feature_customers/src/customers_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Start the counter's order for a customer, with [lines] on it (their usual,
/// a favourite, their last order), and take the teller there. The shell's.
typedef StartCustomerOrder =
    Future<void> Function(CustomerView customer, List<ProfileLineView> lines);

/// The profile pane beside the table: this wide where there is room,
/// narrowing to [_paneMinWidth] before the profile is pushed instead.
const double _paneWidth = 520;
const double _paneMinWidth = 400;

/// The table keeps at least this much beside the pane.
const double _tableMinWidth = 460;

/// The pane's width for a page [width] wide, or null to push instead.
double? customerPaneWidth(double width) {
  final room = width - _tableMinWidth - Space.lg;
  if (room < _paneMinWidth) return null;
  return room.clamp(_paneMinWidth, _paneWidth);
}

/// The Customers screen.
class CustomersScreen extends ConsumerStatefulWidget {
  const CustomersScreen({this.onStartOrder, super.key});

  /// Puts the customer (and lines) on the counter's order and goes there.
  /// Null where there is no counter order to start (a waiter's shell).
  final StartCustomerOrder? onStartOrder;

  @override
  ConsumerState<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends ConsumerState<CustomersScreen> {
  final TextEditingController _search = TextEditingController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Read only while the tab is in front: a hidden tab notes that the
    // customers moved and reads once shown (review U1, S7). Told after the
    // frame: a provider is not written while widgets build.
    final shown = MadarPages.isActive(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(customersProvider.notifier).setShown(shown: shown);
      }
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _push(BuildContext context, CustomerRowView row) {
    ref.read(customersProvider.notifier).select(row.customer.id);
    unawaited(
      MadarPages.push<void>(
        context,
        (_) => CustomerProfileScreen(
          customerId: row.customer.id,
          onStartOrder: widget.onStartOrder,
        ),
      ),
    );
  }

  Future<void> _addCustomer(BuildContext context) => showMadarSheet<void>(
    context,
    size: SheetSize.hug,
    maxWidth: Responsive.sheetCompactMaxWidth,
    builder: (_) => CustomerSheet(
      title: ref.read(bridgeProvider).tr(key: 'customers.new'),
      startAdding: true,
      saveLabel: ref.read(bridgeProvider).tr(key: 'customers.add_customer'),
      onPicked: (c) {
        final notifier = ref.read(customersProvider.notifier);
        unawaited(notifier.reload());
        notifier.select(c.id);
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    final layout = context.madarLayout;
    final notifier = ref.read(customersProvider.notifier);
    final total = ref.watch(customersProvider.select((s) => s.total));
    final query = ref.watch(customersProvider.select((s) => s.query));
    String t(String k) => bridge.tr(key: k);
    final canCreate = bridge.can(cap: Cap.customersCreate);

    final search = MadarField(
      key: const ValueKey('customers.search'),
      controller: _search,
      placeholder: t('customers.search_table_hint'),
      kind: MadarFieldKind.search,
      glyph: MadarGlyph.search,
      onChanged: notifier.setSearch,
    );
    final add = canCreate
        ? MadarButton(
            key: const ValueKey('customers.new'),
            label: t('customers.new'),
            glyph: MadarGlyph.plus,
            variant: MadarButtonVariant.secondary,
            onTap: () => unawaited(_addCustomer(context)),
          )
        : null;
    final count = bridge
        .trCount(
          key: query.isEmpty ? 'customers.count' : 'customers.found',
          n: total,
        )
        .replaceAll('{count}', MadarFormat.ltr('$total'));

    return MadarPageScaffold(
      title: t('customers.title'),
      subtitle: count,
      width: MadarContentWidth.full,
      below: layout.isTablet
          ? Row(
              spacing: Space.md,
              children: [
                Expanded(child: search),
                ?add,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.md,
              children: [search, ?add],
            ),
      // Pulled: the manual sync, then the local rows again.
      body: MadarRefresh(
        nested: true,
        onRefresh: () => pullThenReread(ref, notifier.reload),
        child: MadarPullable(
          child: Padding(
            padding: const EdgeInsetsDirectional.only(bottom: Space.xl),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final pane = layout.isTablet
                    ? customerPaneWidth(constraints.maxWidth)
                    : null;
                return _Body(
                  paneWidth: pane,
                  onStartOrder: widget.onStartOrder,
                  onOpen: pane != null
                      ? (row) => notifier.select(row.customer.id)
                      : (row) => _push(context, row),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({
    required this.paneWidth,
    required this.onOpen,
    required this.onStartOrder,
  });

  final double? paneWidth;
  final ValueChanged<CustomerRowView> onOpen;
  final StartCustomerOrder? onStartOrder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(customersProvider.select((s) => s.selectedId));
    final pane = paneWidth;
    final table = _Table(onOpen: onOpen, split: pane != null);
    if (pane == null || selected == null) return table;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        Expanded(child: table),
        SizedBox(
          width: pane,
          child: MadarContentFrame(
            gutter: false,
            child: MadarCard(
              padding: EdgeInsetsDirectional.zero,
              child: SingleChildScrollView(
                padding: const EdgeInsetsDirectional.all(Space.xl),
                child: CustomerProfileBody(
                  key: ValueKey('profile:$selected'),
                  customerId: selected,
                  onAddLines: _adder(ref, selected, onStartOrder),
                  actions: _actions(ref, selected, onStartOrder),
                  onClose: ref.read(customersProvider.notifier).clearSelection,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The customer as the till holds them now.
CustomerView? _customer(WidgetRef ref, String id) {
  try {
    return ref.read(bridgeProvider).customerById(id: id);
  } on MadarError {
    return null;
  }
}

/// Adding from the Customers tab starts the counter's order for them.
AddProfileLines? _adder(WidgetRef ref, String id, StartCustomerOrder? start) {
  if (start == null) return null;
  return (lines) async {
    final c = _customer(ref, id);
    if (c != null) await start(c, lines);
  };
}

/// The profile's call to action on this tab: start their order.
List<Widget> _actions(WidgetRef ref, String id, StartCustomerOrder? start) {
  if (start == null) return const [];
  final bridge = ref.read(bridgeProvider);
  return [
    MadarButton(
      key: const ValueKey('customers.start_order'),
      label: bridge.tr(key: 'customers.start_order'),
      glyph: MadarGlyph.bag,
      size: MadarButtonSize.compact,
      onTap: () {
        final c = _customer(ref, id);
        if (c != null) unawaited(start(c, const []));
      },
    ),
  ];
}

/// The columns: the customer and their standing, phone, visits, last visit,
/// what they usually have, what they spent.
///
/// [compact] is the table beside an open profile: the profile says the
/// standing, the phone, the spend and the favourite, so the table keeps the
/// name, the visits and the last visit, each whole.
List<MadarColumn<CustomerRowView>> customerColumns(
  MadarBridge bridge, {
  required String currency,
  bool compact = false,
  bool spendVisible = true,
}) {
  String t(String k) => bridge.tr(key: k);
  final columns = <MadarColumn<CustomerRowView>>[
    MadarColumn(
      id: 'name',
      label: t('customers.col_customer'),
      text: (r) => r.customer.name,
      cell: (context, r) => _NameCell(row: r),
      flex: 3,
      emphasis: true,
      phone: MadarPhoneRole.title,
    ),
    MadarColumn(
      id: 'tier',
      label: '',
      text: (r) => r.tierLabel,
      cell: (context, r) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: CustomerTierTag(tier: r.tier, label: r.tierLabel),
      ),
      width: 124,
      priority: 3,
      phone: MadarPhoneRole.meta,
    ),
    MadarColumn(
      id: 'phone',
      label: t('customers.col_phone'),
      text: (r) => r.customer.phone ?? r.customer.phoneHint ?? '',
      flex: 2,
      mono: true,
      muted: true,
      priority: 4,
      phone: MadarPhoneRole.hidden,
    ),
    MadarColumn(
      id: 'visits',
      label: t('customers.col_visits'),
      // "3+" while their history is still on its way (the server's count
      // not in yet): at least this till's.
      text: (r) => r.visitsLabel,
      width: 72,
      align: MadarColumnAlign.end,
      mono: true,
      priority: 2,
      phone: MadarPhoneRole.hidden,
    ),
    MadarColumn(
      id: 'last',
      label: t('customers.col_last_visit'),
      text: (r) => r.lastVisitLabel,
      flex: 2,
      muted: true,
      priority: 1,
      phone: MadarPhoneRole.meta,
    ),
    MadarColumn(
      id: 'favorite',
      label: t('customers.col_favorite'),
      text: (r) => r.favorite ?? '',
      flex: 2,
      muted: true,
      priority: 5,
      phone: MadarPhoneRole.hidden,
    ),
    // What they spend: only to someone who may see customers' spend.
    if (spendVisible)
      MadarColumn.money(
        id: 'spent',
        label: t('customers.col_spent'),
        minor: (r) => r.spentMinor,
        currency: currency,
        width: 140,
        priority: 2,
        phone: MadarPhoneRole.value,
      ),
  ];
  if (!compact) return columns;
  const keep = {'name', 'visits', 'last'};
  return [
    for (final c in columns)
      if (keep.contains(c.id)) c,
  ];
}

class _NameCell extends ConsumerWidget {
  const _NameCell({required this.row});

  final CustomerRowView row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final c = row.customer;
    return Row(
      spacing: Space.xs,
      children: [
        Flexible(
          child: MadarClippedText(
            c.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            softWrap: false,
            style: MadarType.title.copyWith(color: colors.textPrimary),
          ),
        ),
        if (c.isMember)
          MadarGlyphIcon(
            MadarGlyph.star,
            size: IconSize.xs,
            color: colors.accent,
            filled: true,
            semanticLabel: ref.bridge.tr(key: 'customers.member'),
          ),
        // Added or edited here and not synced yet.
        if (c.pending)
          MadarGlyphIcon(
            MadarGlyph.half,
            size: IconSize.xs,
            color: colors.warning,
            semanticLabel: ref.bridge.tr(key: 'customers.not_synced'),
          ),
      ],
    );
  }
}

class _Table extends ConsumerWidget {
  const _Table({required this.onOpen, required this.split});

  final ValueChanged<CustomerRowView> onOpen;
  final bool split;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final notifier = ref.read(customersProvider.notifier);
    final rows = ref.watch(customersProvider.select((s) => s.rows));
    final hasMore = ref.watch(customersProvider.select((s) => s.hasMore));
    final loaded = ref.watch(customersProvider.select((s) => s.loaded));
    final error = ref.watch(customersProvider.select((s) => s.error));
    final query = ref.watch(customersProvider.select((s) => s.query));
    final selectedId = ref.watch(customersProvider.select((s) => s.selectedId));
    final spendVisible = ref.watch(
      customersProvider.select((s) => s.spendVisible),
    );
    final currency = ref.watch(
      shellProvider.select((s) => s.session?.currencyCode ?? ''),
    );
    String t(String k) => bridge.tr(key: k);
    final MadarTableState<CustomerRowView> state;
    if (!loaded) {
      state = const MadarTableState.loading();
    } else if (error != null && rows.isEmpty) {
      state = MadarTableState.error(
        message: error.of(bridge),
        retryLabel: t('history.retry'),
        onRetry: () => unawaited(notifier.reload()),
      );
    } else {
      state = MadarTableState.data(
        rows,
        hasMore: hasMore,
        onLoadMore: notifier.showMore,
      );
    }
    final empty = query.isEmpty
        ? MadarEmptyContent(
            icon: 'person',
            title: t('customers.empty'),
            message: t('customers.empty_message'),
          )
        : MadarEmptyContent(
            icon: 'line.3.horizontal.decrease.circle',
            title: t('customers.none_found'),
          );
    return MadarDataTable<CustomerRowView>(
      columns: customerColumns(
        bridge,
        currency: currency,
        // Beside the open profile on a tablet or a desktop.
        compact: split && selectedId != null,
        spendVisible: spendVisible,
      ),
      state: state,
      rowKey: (r) => r.customer.id,
      empty: empty,
      onTap: onOpen,
      selected: split && selectedId != null
          ? (r) => r.customer.id == selectedId
          : null,
      // Down the edge: who is due back, and the loyal.
      rail: (r) => switch (r.tier) {
        'lapsed' || 'loyal' => tierLook(r.tier).$1,
        _ => null,
      },
      loadMoreLabel: t('search.load_more'),
      physics: MadarRefresh.physics,
      collapse: context.madarLayout.isPhone ? null : false,
    );
  }
}

/// The profile on its own page (a phone, or a tablet too narrow for the pane).
class CustomerProfileScreen extends ConsumerWidget {
  const CustomerProfileScreen({
    required this.customerId,
    this.onStartOrder,
    super.key,
  });

  final String customerId;
  final StartCustomerOrder? onStartOrder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    return MadarPageScaffold(
      title: bridge.tr(key: 'customers.profile_title'),
      width: MadarContentWidth.form,
      body: SingleChildScrollView(
        padding: const EdgeInsetsDirectional.only(bottom: Space.xl),
        child: MadarCard(
          padding: const EdgeInsetsDirectional.all(Space.lg),
          child: CustomerProfileBody(
            customerId: customerId,
            onAddLines: _adder(ref, customerId, onStartOrder),
            actions: _actions(ref, customerId, onStartOrder),
          ),
        ),
      ),
    );
  }
}
