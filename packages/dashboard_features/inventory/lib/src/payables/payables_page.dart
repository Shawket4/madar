/// `/inventory/payables` (web `features/payables`): what the business owes
/// its suppliers. Bills, debit notes and payments are documents; the payment
/// schedule, balances, statement and aging are worked out from them (never
/// typed in); payment terms say when a bill falls due.
///
/// A tab shows only to someone who can read what it holds. The tab is kept
/// across visits (`DashRememberedState`), never in the URL.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart' show inventorySuppliersProvider;
import '../shared/no_org.dart';
import 'aging_tab.dart';
import 'balances_tab.dart';
import 'bill_dialog.dart';
import 'bill_from_orders_dialog.dart';
import 'bills_tab.dart';
import 'debit_note_dialog.dart';
import 'debit_notes_tab.dart';
import 'opening_balance_dialog.dart';
import 'payment_dialog.dart';
import 'payments_tab.dart';
import 'schedule_tab.dart';
import 'statement_tab.dart';
import 'term_dialog.dart';
import 'terms_tab.dart';

/// The page's tabs, in the visuals' order.
enum PayablesView {
  bills,
  debitNotes,
  payments,
  schedule,
  balances,
  statement,
  aging,
  terms,
}

class PayablesPage extends ConsumerStatefulWidget {
  const PayablesPage({super.key});

  @override
  ConsumerState<PayablesPage> createState() => _PayablesPageState();
}

class _PayablesPageState extends ConsumerState<PayablesPage>
    with DashRememberedState {
  PayablesView _view = PayablesView.bills;

  @override
  String get memoryKey => 'inventory.payables';

  @override
  Map<String, Object?> get rememberedValues => {'view': _view.name};

  @override
  void restoreRemembered(DashMemo m) {
    _view = m.enumOr('view', PayablesView.values, PayablesView.bills);
  }

  /// The tabs this person may open.
  List<PayablesView> _visible(Authz a) => [
    if (a.can(Cap.purchasingBillsRead)) ...[
      PayablesView.bills,
      PayablesView.debitNotes,
    ],
    if (a.can(Cap.purchasingPaymentsRead)) ...[
      PayablesView.payments,
      PayablesView.schedule,
    ],
    if (a.can(Cap.purchasingStatementsRead)) ...[
      PayablesView.balances,
      PayablesView.statement,
      PayablesView.aging,
    ],
    if (a.can(Cap.purchasingBillsRead) || a.can(Cap.purchasingSuppliersRead))
      PayablesView.terms,
  ];

  String _tabLabel(Translator t, PayablesView v) => switch (v) {
    PayablesView.bills => t('payables.tabs.bills'),
    PayablesView.debitNotes => t('payables.tabs.debitNotes'),
    PayablesView.payments => t('payables.tabs.payments'),
    PayablesView.schedule => t('payables.tabs.schedule'),
    PayablesView.balances => t('payables.tabs.balances'),
    PayablesView.statement => t('payables.tabs.statement'),
    PayablesView.aging => t('payables.tabs.aging'),
    PayablesView.terms => t('payables.tabs.terms'),
  };

  List<Widget> _actions(
    Translator t,
    String orgId,
    PayablesView view,
    Authz a,
  ) {
    final canCreateDoc = a.can(Cap.purchasingBillsCreate);
    return switch (view) {
      PayablesView.bills => [
        if (canCreateDoc)
          DashButton(
            key: const ValueKey('payables-bill-from-orders'),
            label: t('payables.action.billFromOrders'),
            icon: 'file-text',
            variant: DashButtonVariant.outline,
            onPressed: () => showBillFromOrdersDialog(context, orgId: orgId),
          ),
        if (canCreateDoc)
          DashButton(
            key: const ValueKey('payables-opening'),
            label: t('payables.action.openingBalance'),
            icon: 'scale',
            variant: DashButtonVariant.outline,
            onPressed: () => showOpeningBalanceDialog(context, orgId: orgId),
          ),
        if (canCreateDoc)
          DashButton(
            key: const ValueKey('payables-new-bill'),
            label: t('payables.action.createBill'),
            icon: 'plus-circle',
            onPressed: () => showBillDialog(context, orgId: orgId),
          ),
      ],
      PayablesView.debitNotes => [
        if (canCreateDoc)
          DashButton(
            key: const ValueKey('payables-new-debit-note'),
            label: t('payables.action.newDebitNote'),
            icon: 'plus-circle',
            onPressed: () => showDebitNoteDialog(context, orgId: orgId),
          ),
      ],
      PayablesView.payments => [
        if (a.can(Cap.purchasingPaymentsCreate))
          DashButton(
            key: const ValueKey('payables-new-payment'),
            label: t('payables.action.newPayment'),
            icon: 'plus-circle',
            onPressed: () => showPaymentDialog(context, orgId: orgId),
          ),
      ],
      PayablesView.terms => [
        if (a.can(Cap.purchasingBillsPost))
          DashButton(
            key: const ValueKey('payables-new-term'),
            label: t('payables.action.newTerm'),
            icon: 'plus-circle',
            onPressed: () => showTermDialog(context, orgId: orgId),
          ),
      ],
      _ => const [],
    };
  }

  Widget _body(String orgId, PayablesView view) => switch (view) {
    PayablesView.bills => BillsTab(orgId: orgId),
    PayablesView.debitNotes => DebitNotesTab(orgId: orgId),
    PayablesView.payments => PaymentsTab(orgId: orgId),
    PayablesView.schedule => ScheduleTab(orgId: orgId),
    PayablesView.balances => BalancesTab(orgId: orgId),
    PayablesView.statement => StatementTab(orgId: orgId),
    PayablesView.aging => AgingTab(orgId: orgId),
    PayablesView.terms => TermsTab(orgId: orgId),
  };

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final orgId = ref.watch(orgIdProvider);
    if (orgId == null) {
      return InventoryNoOrgPage(
        title: t('payables.title'),
        icon: 'hand-coins',
      );
    }
    final authz = ref.watch(authzProvider);
    final tabs = _visible(authz);
    if (authz.ready && tabs.isEmpty) {
      return DashPageScaffold(
        title: t('payables.title'),
        body: DashEmptyState(
          key: const ValueKey('payables-no-access'),
          icon: 'hand-coins',
          title: t('payables.noAccess'),
        ),
      );
    }
    // The tab is kept, but never one this person cannot read.
    final view = tabs.contains(_view)
        ? _view
        : (tabs.isEmpty ? _view : tabs.first);
    // The pickers of the dialogs read the suppliers; one cache for all.
    ref.watch(inventorySuppliersProvider(orgId));

    return DashPageScaffold(
      title: t('payables.title'),
      actions: _actions(t, orgId, view, authz),
      tabs: DashPageTabs<PayablesView>(
        key: const ValueKey('payables-tabs'),
        tabs: [
          for (final v in tabs) DashTab(value: v, label: _tabLabel(t, v)),
        ],
        value: view,
        onChanged: (v) => setState(() => _view = v),
      ),
      body: _body(orgId, view),
    );
  }
}
