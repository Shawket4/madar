/// One customer's page (`/customers/<id>`, the web's
/// `features/customers/customer-page.tsx`, SELL-CUS-026 … SELL-CUS-056): who
/// they are, their orders at every branch, addresses, bookings and loyalty
/// card, one tab each.
///
/// A loyalty member IS a customer under the same id, so this is the member's
/// page too. Each tab follows its own capability family: `customers.view`
/// reads the customer; `customers.addresses.view` the addresses;
/// `loyalty.members.list` / `loyalty.read` the card. Someone holding only the
/// loyalty side sees the card alone.
library;

import 'package:dashboard_api/dashboard_api.dart' hide Column;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../orders/order_sheet.dart';
import '../shared/customer_link.dart';
import '../shared/error_text.dart';
import '../shared/sheets.dart' show warmOrderSheet;
import 'addresses_section.dart';
import 'bookings_section.dart';
import 'customer_dialog.dart';
import 'customers_data.dart';
import 'member_section.dart';
import 'merge_dialog.dart';
import 'people_widgets.dart';

/// `?tab=`, in the order they show; `overview` is the page without one.
const List<String> customerTabs = [
  'overview',
  'orders',
  'addresses',
  'bookings',
  'card',
];

class CustomerPage extends ConsumerWidget {
  const CustomerPage({required this.id, this.tab, super.key});

  static Widget route(BuildContext context, GoRouterState state) =>
      CustomerPage(
        id: state.pathParameters['customerId'] ?? '',
        tab: state.uri.queryParameters['tab'],
      );

  /// The web's `prefetchCustomerPage`: the person, and what the tab the link
  /// names reads.
  static void prefetch(DashPrefetcher warm, Scope s) {
    final id = warm.params['customerId'];
    if (id == null) return;
    final access = warm.read(peopleAccessProvider);
    if (!access.canViewCustomers) {
      if (access.canViewMember) {
        warm(loyaltyMemberProvider((id: id, branchId: null)));
      }
      return;
    }
    warm(customerDetailProvider(id));
    final tab = warm.query['tab'];
    if (tab == 'addresses' && access.canViewAddresses) {
      warm(customerAddressesProvider(id));
    }
    if (tab == 'bookings') {
      warm(
        customerBookingsProvider(
          customerBookingsKey(id, 0, warm.read(pageSizeProvider)),
        ),
      );
    }
  }

  final String id;
  final String? tab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final access = ref.watch(peopleAccessProvider);
    final ready = ref.watch(authzProvider.select((a) => a.ready));
    final page = ready && !access.canViewCustomers && !access.canViewMember
        ? Restricted(
            title: t('customers.customer'),
            who: t('customers.noAccess'),
          )
        // Another person is another page: no open dialog carries over.
        : _Person(key: ValueKey(id), id: id, asked: tab);
    return DashPageScope(branch: false, dates: false, child: page);
  }
}

class _Person extends ConsumerStatefulWidget {
  const _Person({required this.id, required this.asked, super.key});

  final String id;
  final String? asked;

  @override
  ConsumerState<_Person> createState() => _PersonState();
}

class _PersonState extends ConsumerState<_Person> {
  bool _erasing = false;

  void _setTab(String tab) => GoRouter.of(
    context,
  ).go(customerPath(widget.id, tab: tab == 'overview' ? null : tab));

  void _openOrder(String id) => showOrderSheet(context, orderId: id);

  Future<void> _erase(Customer c, String backTo) async {
    final t = ref.read(tProvider);
    final ok = await dashConfirm(
      context,
      title: t('customers.eraseTitle', args: {'name': c.name}),
      text: t('customers.eraseBody'),
      verb: t('customers.erase'),
      danger: true,
    );
    if (!ok || !mounted) return;
    setState(() => _erasing = true);
    final refresh = peopleInvalidator(ref);
    try {
      await ref.read(apiProvider).customers.eraseCustomer(id: c.id);
      refresh();
      if (!mounted) return;
      DashToast.success(context, t('customers.erased'));
      GoRouter.of(context).go(backTo);
    } on Object catch (e) {
      if (!mounted) return;
      DashToast.error(context, sellErrorText(e, t));
      setState(() => _erasing = false);
    }
  }

  Future<void> _merge(Customer c) async {
    final kept = await showMergeDialog(context, duplicate: c);
    // The page follows the customer that was kept.
    if (kept == null || !mounted) return;
    GoRouter.of(context).go(customerPath(kept.customer.id, tab: widget.asked));
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final access = ref.watch(peopleAccessProvider);
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final sees = access.canViewCustomers;

    final AsyncValue<CustomerDetail>? detail = sees
        ? ref.watch(customerDetailProvider(widget.id))
        : null;
    final customer = detail?.value?.customer;
    // After a merge the id that was opened resolves to the one that was kept;
    // the card, if there is one, lives under the kept id.
    final personId = customer?.id ?? widget.id;
    // The card: asked for once the customer says there is one, or straight
    // away by someone who can only see the loyalty side.
    final wantsCard =
        access.canViewMember && (!sees || (customer?.isMember ?? false));
    final cardKey = loyaltyMemberProvider((id: personId, branchId: null));
    final card = wantsCard ? ref.watch(cardKey) : null;

    final AsyncValue<Object>? primary = sees ? detail : card;
    final name = customer?.name ?? card?.value?.member.name;
    final phone = customer?.phone ?? card?.value?.member.phone;
    final isMember = customer != null
        ? customer.isMember ?? false
        : card?.value != null;

    // Where they were found: the customers list, or Members for someone
    // without one.
    final backTo = sees ? '/customers' : '/rewards/members';
    final back = DashBack(
      to: backTo,
      label: sees ? t('customers.title') : t('loyalty.members'),
      onBack: () => GoRouter.of(context).go(backTo),
    );

    final shown = {
      'overview': sees,
      'orders': sees,
      'addresses': sees && access.canViewAddresses,
      'bookings': sees,
      'card': wantsCard,
    };
    final asked = widget.asked;
    final tab = asked != null && (shown[asked] ?? false)
        ? asked
        : customerTabs.firstWhere((v) => shown[v]!, orElse: () => 'overview');

    final data = detail?.value;
    final Widget content = switch (tab) {
      'overview' when data != null => _Overview(detail: data),
      'orders' when data != null => _Orders(detail: data, onOpen: _openOrder),
      'addresses' => AddressesSection(customerId: personId),
      'bookings' => BookingsSection(customerId: personId),
      'card' => _card(t, card, cardKey, access, branchId, backTo),
      _ => const SizedBox.shrink(),
    };

    return DashRecordPage(
      back: back,
      title: name ?? '',
      status: isMember ? const MemberPill() : null,
      subtitleWidget: phone == null || phone.isEmpty ? null : PhoneText(phone),
      primary: customer != null && access.canEdit
          ? DashButton(
              key: const ValueKey('customer-edit'),
              label: t('common.edit'),
              icon: 'pencil',
              onPressed: () => showCustomerDialog(context, customer: customer),
            )
          : null,
      moreBusy: _erasing,
      more: [
        if (customer != null && access.canMerge)
          DashAct(
            label: t('customers.mergeInto'),
            icon: 'git-merge',
            run: () => _merge(customer),
            onIntent: () => ref.warm(mergePickProvider('')),
          ),
        // PDPL erase is its own capability: the owner's by default, never a
        // manager's.
        if (customer != null && access.canErase)
          DashAct(
            label: t('customers.erase'),
            icon: 'eraser',
            danger: true,
            run: () => _erase(customer, backTo),
          ),
      ],
      loading: primary == null || primary.awaitingFirst,
      error: primary != null && primary.failedFirst
          ? sellErrorText(primary.error, t)
          : null,
      onRetry: () =>
          ref.invalidate(sees ? customerDetailProvider(widget.id) : cardKey),
      retrying: primary?.isLoading ?? false,
      tabs: DashTabs<String>(
        value: tab,
        onChange: _setTab,
        items: [
          for (final v in customerTabs)
            DashTab(value: v, label: _tabLabel(t, v), hidden: !shown[v]!),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          if (data?.resolvedFrom != null)
            StatusNote(children: [NoteText(t('customers.resolvedFrom'))]),
          content,
        ],
      ),
    );
  }

  static String _tabLabel(Translator t, String tab) => switch (tab) {
    'orders' => t('customers.orders'),
    'addresses' => t('customers.addresses.title'),
    'bookings' => t('customers.bookings.title'),
    'card' => t('customers.tabs.card'),
    _ => t('customers.tabs.overview'),
  };

  Widget _card(
    Translator t,
    AsyncValue<MemberDetail>? card,
    FutureProvider<MemberDetail> key,
    PeopleAccess access,
    String? branchId,
    String backTo,
  ) {
    final data = card?.value;
    if (data != null) {
      return MemberSection(
        detail: data,
        branchId: branchId,
        onOpenOrder: _openOrder,
        // They left the programme and are still a customer: the page stays
        // for someone who can see the customer, and closes for someone who
        // could only ever see the card.
        onForgotten: () {
          if (!access.canViewCustomers) GoRouter.of(context).go(backTo);
        },
      );
    }
    if (card != null && card.failedFirst) {
      return DashErrorState(
        key: const ValueKey('customer-card-error'),
        title: t('loyalty.memberLoadFailed'),
        message: sellErrorText(card.error, t),
        onRetry: () => ref.invalidate(key),
        retrying: card.isLoading,
      );
    }
    return const DashSkeleton(height: Space.xxl * 8, radius: Radii.card);
  }
}

/// Orders, spend, last visit, since when; then who they are.
class _Overview extends ConsumerWidget {
  const _Overview({required this.detail});

  final CustomerDetail detail;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = detail.customer;
    return Column(
      key: const ValueKey('customer-overview'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        DashFigures(
          items: [
            DashLedgerItem(
              key: 'orders',
              label: t('customers.orders'),
              value: c.ordersCount,
              format: DashStatFormat.number,
              icon: 'receipt',
            ),
            DashLedgerItem(
              key: 'spent',
              label: t('customers.totalSpent'),
              value: c.totalSpent,
              format: DashStatFormat.money,
              icon: 'coins',
            ),
            DashLedgerItem(
              key: 'last',
              label: t('customers.lastVisit'),
              valueWidget: _DateFigure(
                c.lastOrderAt == null ? '—' : fmt.fmtDate(c.lastOrderAt),
              ),
              icon: 'calendar-days',
            ),
            DashLedgerItem(
              key: 'since',
              label: t('customers.since'),
              valueWidget: _DateFigure(fmt.fmtDate(c.createdAt)),
              icon: 'user-plus',
            ),
          ],
        ),
        _Identity(detail: detail),
      ],
    );
  }
}

/// A date as a figure: whole on a phone's narrow card, never cut.
class _DateFigure extends StatelessWidget {
  const _DateFigure(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: AlignmentDirectional.centerStart,
    child: Text(dashFigure(text), maxLines: 1, softWrap: false),
  );
}

/// Who they are (`Identity`). Read-only: Edit changes name, phone and notes;
/// only the customer changes their consent.
class _Identity extends ConsumerWidget {
  const _Identity({required this.detail});

  final CustomerDetail detail;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final lang = ref.watch(localeProvider);
    final c = context.madarColors;
    final cu = detail.customer;
    final birthday = formatBirthday(cu.birthMonth, cu.birthDay, lang);
    final muted = DashType.body.copyWith(color: c.textSecondary);
    final strong = DashType.body.copyWith(color: c.textPrimary);
    Widget unknown() => Text(t('customers.notGiven'), style: muted);
    Widget value(String s) => Text(s, textAlign: TextAlign.end, style: strong);
    Widget row(String label, Widget v) => Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.md,
        vertical: Space.sm,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Space.lg,
        children: [
          Text(label, style: muted),
          Expanded(
            child: Align(alignment: AlignmentDirectional.centerEnd, child: v),
          ),
        ],
      ),
    );
    final phone = cu.phone;
    return Semantics(
      container: true,
      label: t('customers.details'),
      child: Align(
        alignment: AlignmentDirectional.topStart,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: DashMetrics.pageReading),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.md,
            children: [
              RuledBox(
                children: [
                  row(
                    t('customers.phone'),
                    phone == null || phone.isEmpty
                        ? unknown()
                        : PhoneText(phone),
                  ),
                  row(t('customers.language'), switch (cu.locale) {
                    'ar' => value(t('customers.languageAr')),
                    'en' => value(t('customers.languageEn')),
                    _ => unknown(),
                  }),
                  row(
                    t('customers.birthday'),
                    birthday == null ? unknown() : value(birthday),
                  ),
                  row(
                    t('customers.source.label'),
                    isCustomerSource(cu.source)
                        ? value(t('customers.source.${cu.source}'))
                        : unknown(),
                  ),
                  row(
                    t('customers.marketing'),
                    value(
                      cu.marketingOptOut == true
                          ? t('customers.marketingOff')
                          : t('customers.marketingOn'),
                    ),
                  ),
                ],
              ),
              Text(
                t('customers.marketingNote'),
                style: DashType.small.copyWith(color: c.textSecondary),
              ),
              if (cu.notes case final n? when n.isNotEmpty)
                Container(
                  padding: const EdgeInsets.all(Space.md),
                  decoration: BoxDecoration(
                    color: c.card,
                    borderRadius: BorderRadius.circular(Radii.card),
                    border: Border.all(color: c.hairline),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: DashMetrics.hair,
                    children: [
                      Text(
                        t('customers.notes'),
                        style: DashType.small.copyWith(color: c.textSecondary),
                      ),
                      Text(
                        n,
                        textDirection: dashTextDirectionOf(n),
                        style: strong,
                      ),
                    ],
                  ),
                ),
              if (detail.mergedFrom.isNotEmpty)
                Text(
                  t(
                    'customers.mergedFrom',
                    args: {'n': detail.mergedFrom.length},
                  ),
                  style: DashType.small.copyWith(color: c.textSecondary),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The server's cap on `recent_orders` (MadarRust `customers/handlers.rs`).
const int recentOrdersMax = 50;

/// The customer's orders at every branch. Their own record carries the latest
/// 50; someone with more, for a person who may read orders, is paged from the
/// orders list.
class _Orders extends ConsumerStatefulWidget {
  const _Orders({required this.detail, required this.onOpen});

  final CustomerDetail detail;
  final ValueChanged<String> onOpen;

  @override
  ConsumerState<_Orders> createState() => _OrdersState();
}

class _OrdersState extends ConsumerState<_Orders> {
  /// 0-based.
  int _page = 0;
  PaginatedOrders? _shown;

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final id = widget.detail.customer.id;
    final recent = widget.detail.recentOrders;
    final more =
        recent.length >= recentOrdersMax &&
        ref.watch(authzStateProvider.select((a) => a.can(Cap.ordersRead)));
    final size = ref.watch(pageSizeProvider);
    CustomerOrdersQuery keyAt(int page) => (id: id, page: page + 1, size: size);
    final list = more
        ? ref.watch(customerOrdersProvider(keyAt(_page)))
        : const AsyncLoading<PaginatedOrders>();
    if (list.value case final v?) _shown = v;
    final data = list.value ?? _shown;
    // An older server ignores `customer_id` and answers everybody's orders:
    // then the record's own list stands, as it does when the list fails.
    final paged =
        more &&
        !list.failedFirst &&
        (data?.data ?? const <Order>[]).every((o) => o.customerId == id);
    final branches = more ? ref.watch(branchesProvider).value : null;
    String? branch(String branchId) =>
        branches?.where((b) => b.id == branchId).firstOrNull?.name;
    final rows = [
      if (paged)
        for (final o in data?.data ?? const <Order>[])
          (
            id: o.id,
            ref: o.orderRef,
            at: o.createdAt,
            branch: branch(o.branchId),
            status: o.status,
            total: o.totalAmount,
          )
      else
        for (final o in recent)
          (
            id: o.id,
            ref: o.orderRef,
            at: o.createdAt,
            branch: o.branchName,
            status: o.status,
            total: o.totalAmount,
          ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        DashDataTable<CustomerOrderRow>(
          key: const ValueKey('customer-orders'),
          rows: rows,
          rowKey: (o) => o.id,
          loading: paged && list.value == null,
          onRowTap: (o) => widget.onOpen(o.id),
          onRowIntent: (o) => warmOrderSheet(ref, o.id),
          rowSemanticLabel: _refOf,
          hideViewOptions: true,
          pageIndex: paged ? _page : null,
          total: paged ? data?.total : null,
          onPageChanged: paged ? (p) => setState(() => _page = p) : null,
          onPageIntent: paged
              ? (p) => ref.warm(customerOrdersProvider(keyAt(p)))
              : null,
          empty: DashEmptyState(
            icon: 'receipt',
            title: t('customers.noOrders'),
          ),
          columns: [
            DashColumn(
              id: 'order',
              label: t('customers.order'),
              numeric: true,
              align: DashAlign.start,
              phone: DashPhoneRole.title,
              minWidth: 120,
              text: _refOf,
              cell: (context, o) => MadarClippedText(
                _refOf(o),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DashType.monoMedium.copyWith(color: c.textPrimary),
              ),
            ),
            DashColumn(
              id: 'date',
              label: t('common.date'),
              numeric: true,
              align: DashAlign.start,
              minWidth: 150,
              text: (o) => fmt.fmtDateTime(o.at),
              cell: (context, o) => Text(
                dashFigure(fmt.fmtDateTime(o.at)),
                maxLines: 1,
                softWrap: false,
                style: DashType.mono.copyWith(color: c.textSecondary),
              ),
            ),
            DashColumn(
              id: 'branch',
              label: t('customers.branch'),
              minWidth: 120,
              text: (o) => o.branch ?? '—',
            ),
            DashColumn(
              id: 'status',
              label: t('common.status'),
              minWidth: 120,
              text: (o) => o.status,
              cell: (context, o) => OrderStatusPill(status: o.status),
            ),
            DashColumn(
              id: 'total',
              label: t('common.total'),
              numeric: true,
              minWidth: 120,
              text: (o) => fmt.fmtMoney(o.total),
              figure: (o) => fmt.fmtMoney(o.total),
              cell: (context, o) => Text(
                dashFigure(fmt.fmtMoney(o.total)),
                maxLines: 1,
                softWrap: false,
                style: DashType.monoStrong.copyWith(color: c.textPrimary),
              ),
            ),
          ],
        ),
        if (!paged && recent.length >= recentOrdersMax)
          Text(
            t('customers.latestOrders', args: {'n': recent.length}),
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
      ],
    );
  }

  static String _refOf(CustomerOrderRow o) =>
      o.ref ?? o.id.substring(0, o.id.length < 8 ? o.id.length : 8);
}

/// One order of the page's Orders tab, from the record or the orders list.
typedef CustomerOrderRow = ({
  String id,
  String? ref,
  DateTime at,
  String? branch,
  String status,
  int total,
});
