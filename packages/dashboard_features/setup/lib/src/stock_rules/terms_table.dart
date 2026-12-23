/// Payment terms: when each part of a supplier's bill falls due (web
/// `terms-tab.tsx`). A bill keeps the instalments it was posted with, so
/// changing or deleting a term never moves a posted bill.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show PaymentTerm, PaymentTermLine, TermLineKind;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'stock_rules_data.dart';
import 'term_dialog.dart';

/// "50%: 15 days after the bill date", "The rest: End of month + 30 days".
String termLineText(
  Translator t,
  DashFormat f,
  PaymentTermLine l, {
  required bool last,
}) {
  final share = last
      ? t('payables.terms.rest')
      : l.kind == TermLineKind.percent
      ? '${f.fmtNumber((l.percentBp ?? 0) / 100, const NumberOptions(maximumFractionDigits: 2))}%'
      : f.fmtMoney(l.amount ?? 0);
  final due = t(
    'payables.terms.due.${l.dueMode.value}',
    args: {'days': l.days, 'day': l.dayOfMonth ?? 1},
  );
  return '$share: $due';
}

class TermsTable extends ConsumerWidget {
  const TermsTable({required this.orgId, super.key});

  final String orgId;

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    PaymentTerm term,
  ) async {
    final t = ref.read(tProvider);
    final ok = await dashConfirm(
      context,
      title: t('common.confirmDelete', args: {'name': term.name}),
      verb: t('common.delete'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    final bus = ref.read(realtimeBusProvider);
    try {
      await ref.read(apiProvider).payables.deletePaymentTerm(id: term.id);
      bus.invalidate(stockRulePaths);
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final q = ref.watch(termsProvider(orgId));
    void edit(PaymentTerm x) => showTermDialog(context, orgId: orgId, term: x);

    return DashDataTable<PaymentTerm>(
      key: const ValueKey('terms-table'),
      columns: [
        DashColumn(
          id: 'name',
          label: t('payables.terms.name'),
          text: (x) => x.name,
          phone: DashPhoneRole.title,
          minWidth: 180,
        ),
        DashColumn(
          id: 'lines',
          label: t('payables.terms.lines'),
          text: (x) => [
            for (final (i, l) in x.lines.indexed)
              termLineText(t, f, l, last: i == x.lines.length - 1),
          ].join('\n'),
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
          minWidth: 320,
        ),
        DashColumn(
          id: 'active',
          label: t('payables.col.status'),
          text: (x) => t(
            x.isActive ? 'payables.terms.active' : 'payables.terms.inactive',
          ),
          minWidth: 120,
        ),
      ],
      rows: q.value ?? const [],
      rowKey: (x) => x.id,
      loading: q.awaitingFirst,
      errorMessage: q.failedFirst ? errorMessage(q.error, t) : null,
      onRetry: () => ref.invalidate(termsProvider(orgId)),
      retrying: q.isLoading,
      empty: DashEmptyState(
        icon: 'list-checks',
        title: t('payables.terms.empty'),
      ),
      onRowTap: edit,
      rowActions: (context, x) => DashRowMenu(
        name: x.name,
        acts: [
          DashAct(label: t('common.edit'), icon: 'pencil', run: () => edit(x)),
          DashAct(
            label: t('common.delete'),
            icon: 'trash-2',
            danger: true,
            run: () => _delete(context, ref, x),
          ),
        ],
      ),
    );
  }
}
