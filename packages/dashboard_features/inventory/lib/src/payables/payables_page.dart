/// `/inventory/payables` "Bills & payments" (web `payables-page.tsx`): what
/// the business owes its suppliers. Bills (and debit notes), Payments (and
/// what falls due), Balances (and by age). One supplier's statement is on
/// that supplier's page, and payment terms are a setting.
///
/// A tab shows only to someone who can read what it holds. The open tab and
/// view are in the address (`?tab=`, `?view=`); `?forOrder=` opens New bill
/// with that order ticked, once.
library;

import 'package:dashboard_api/dashboard_api.dart' show DocKind;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/no_org.dart';
import '../shared/page_parts.dart';
import 'aging_tab.dart';
import 'balances_tab.dart';
import 'bills_tab.dart';
import 'docs_table.dart';
import 'payments_tab.dart';
import 'schedule_tab.dart';

/// Each tab's second list, by its `?view=`.
const Map<String, String> _otherView = {
  'bills': 'debitNotes',
  'payments': 'schedule',
  'balances': 'aging',
};

class PayablesPage extends ConsumerStatefulWidget {
  const PayablesPage({super.key});

  @override
  ConsumerState<PayablesPage> createState() => _PayablesPageState();
}

class _PayablesPageState extends ConsumerState<PayablesPage> {
  /// One frame whichever tab is open: the tab row keeps its place.
  final _frame = GlobalKey();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final order = context.pageParam('forOrder');
    if (order != null) _billFor(order);
  }

  /// "Create the bill" on an order: opens the form on it once, and forgets
  /// the ask.
  void _billFor(String orderId) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || context.pageParam('forOrder') != orderId) return;
        context.setPageParams({'forOrder': null});
        final orgId = ref.read(orgIdProvider);
        if (orgId == null ||
            !ref.read(authzProvider).can(Cap.purchasingBillsCreate)) {
          return;
        }
        startNewBill(context, ref, orgId: orgId, orderId: orderId);
      });

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final orgId = ref.watch(orgIdProvider);
    if (orgId == null) {
      return InventoryNoOrgPage(title: t('payables.title'), icon: 'hand-coins');
    }
    final a = ref.watch(authzProvider);
    final can = {
      'bills': a.can(Cap.purchasingBillsRead),
      'payments': a.can(Cap.purchasingPaymentsRead),
      'balances': a.can(Cap.purchasingStatementsRead),
    };
    // Never a tab this person cannot read.
    final wanted = context.pageParam('tab');
    final tab = can[wanted] ?? false
        ? wanted!
        : can.entries.where((e) => e.value).firstOrNull?.key ?? 'bills';
    final other = _otherView[tab]!;
    final second = context.pageParam('view') == other;

    final pills = [
      DashSegmentedControl<bool>(
        key: const ValueKey('payables-view'),
        semanticLabel: t('inventory.purchasing.show'),
        options: [
          for (final (value, key) in switch (tab) {
            'bills' => const [
              (false, 'payables.tabs.bills'),
              (true, 'payables.tabs.debitNotes'),
            ],
            'payments' => const [
              (false, 'payables.tabs.payments'),
              (true, 'payables.tabs.scheduleShort'),
            ],
            _ => const [
              (false, 'payables.tabs.bySupplier'),
              (true, 'payables.tabs.aging'),
            ],
          })
            DashOption(value: value, label: t(key)),
        ],
        value: second,
        onChanged: (v) => context.setPageParams({'view': v ? other : null}),
      ),
    ];

    Widget frame(TabParts p) => DashListPage(
      key: _frame,
      title: t('payables.title'),
      description: t('payables.subtitle'),
      exportButton: p.exportButton,
      primary: p.primary,
      more: p.more,
      tabs: DashTabs<String>(
        value: tab,
        onChange: (v) => context.setPageParams({'tab': v, 'view': null}),
        items: [
          for (final k in can.keys)
            DashTab(value: k, label: t('payables.tabs.$k'), hidden: !can[k]!),
        ],
      ),
      search: p.search,
      filters: p.filters,
      figures: p.figures,
      child: p.child,
    );

    return DashPageScope(
      branch: true,
      // The period names the day the ages are counted on, and the
      // accountant's ledger file.
      dates: tab == 'balances',
      child: switch ((tab, second)) {
        ('bills', _) => BillsTab(
          key: ValueKey('bills-$second'),
          orgId: orgId,
          kind: second ? DocKind.debitNote : DocKind.bill,
          frame: frame,
          pills: pills,
        ),
        ('payments', false) => PaymentsTab(
          orgId: orgId,
          frame: frame,
          pills: pills,
        ),
        ('payments', true) => ScheduleTab(
          orgId: orgId,
          frame: frame,
          pills: pills,
        ),
        (_, false) => BalancesTab(orgId: orgId, frame: frame, pills: pills),
        (_, true) => AgingTab(orgId: orgId, frame: frame, pills: pills),
      },
    );
  }
}
