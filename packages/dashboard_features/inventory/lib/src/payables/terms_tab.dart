/// The Payment terms tab: the named schedules a bill's installments come
/// from ("30 days", "half now, half in 30"). A bill keeps the installments it
/// was posted with, so changing or deleting a term never moves a posted bill.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show PaymentTerm, PaymentTermLine, TermLineKind;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import 'payables_data.dart';
import 'payables_format.dart';
import 'payables_logic.dart';
import 'term_dialog.dart';

/// "50% · 0 days after the bill date", "The rest · End of month + 30 days".
String termLineText(
  Translator t,
  DashFormat f,
  PaymentTermLine l, {
  required bool last,
}) {
  final share = last
      ? t('payables.terms.rest')
      : l.kind == TermLineKind.percent
      ? fmtBp(f, l.percentBp ?? 0)
      : f.fmtMoney(l.amount ?? 0);
  final due = t(
    'payables.terms.due.${l.dueMode.value}',
    args: {'days': l.days, 'day': l.dayOfMonth ?? 1},
  );
  return '$share · $due';
}

class TermsTab extends ConsumerWidget {
  const TermsTab({required this.orgId, super.key});

  final String orgId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final async = ref.watch(paymentTermsProvider(orgId));
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingBillsPost)),
    );

    Future<void> delete(PaymentTerm term) async {
      final ok = await showDashConfirm(
        context,
        title: t('common.delete'),
        description: term.name,
        confirmLabel: t('common.delete'),
        destructive: true,
      );
      if (!ok || !context.mounted) return;
      final bus = ref.read(realtimeBusProvider);
      try {
        await ref.read(apiProvider).payables.deletePaymentTerm(id: term.id);
        bus.invalidate(payablesPathFamilies);
        if (context.mounted) DashToast.success(context, t('common.done'));
      } on Object catch (e) {
        if (context.mounted) DashToast.error(context, errorMessage(e, t));
      }
    }

    return DashDataTable<PaymentTerm>(
      key: const ValueKey('terms-table'),
      columns: [
        DashColumn(
          id: 'name',
          label: t('payables.terms.name'),
          text: (x) => x.name,
          cell: (context, x) => TwoLineCell(x.name, x.note),
          phone: DashPhoneRole.title,
          minWidth: 180,
        ),
        DashColumn(
          id: 'lines',
          label: t('payables.terms.lines'),
          text: (x) => '${x.lines.length}',
          cell: (context, x) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, l) in x.lines.indexed)
                Text(
                  termLineText(t, f, l, last: i == x.lines.length - 1),
                  style: DashType.body.copyWith(color: c.textPrimary),
                ),
            ],
          ),
          searchable: false,
          minWidth: 320,
        ),
        DashColumn(
          id: 'active',
          label: t('payables.col.status'),
          text: (x) => x.isActive
              ? t('payables.terms.active')
              : t('payables.terms.inactive'),
          cell: (context, x) => x.isActive
              ? DashStatusPill(
                  label: t('payables.terms.active'),
                  tone: DashTone.success,
                )
              : DashStatusPill(
                  label: t('payables.terms.inactive'),
                  icon: 'minus-circle',
                ),
          searchable: false,
          minWidth: 120,
        ),
      ],
      rows: async.value ?? const [],
      rowKey: (x) => x.id,
      loading: async.awaitingFirst,
      errorMessage: async.errorText(t),
      onRetry: () => ref.invalidate(paymentTermsProvider(orgId)),
      retrying: async.isLoading,
      searchPlaceholder: t('common.search'),
      empty: DashEmptyState(icon: 'calendar', title: t('payables.terms.empty')),
      rowActions: !canEdit
          ? null
          : (context, x) => DashMenu(
              key: ValueKey('term-menu-${x.id}'),
              items: [
                DashMenuItem(
                  label: t('common.edit'),
                  onSelected: () =>
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (context.mounted) {
                          showTermDialog(context, orgId: orgId, term: x);
                        }
                      }),
                ),
                DashMenuItem(
                  label: t('common.delete'),
                  destructive: true,
                  onSelected: () => WidgetsBinding.instance
                      .addPostFrameCallback((_) => delete(x)),
                ),
              ],
              builder: (context, ctl) => DashIconButton(
                icon: 'more-horizontal',
                semanticLabel: t('common.moreActions'),
                onPressed: ctl.toggle,
              ),
            ),
    );
  }
}
