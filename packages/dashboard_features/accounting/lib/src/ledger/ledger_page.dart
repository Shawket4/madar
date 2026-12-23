/// `/accounting/ledger` (web `ledger-page.tsx`): the general ledger of one
/// account over the top bar's branch and period. The opening balance, every
/// line with its running balance, the period's totals and the closing
/// balance, all as the server worked them out. A line opens its entry.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show GeneralLedger, GeneralLedgerLine;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../journal/entry_sheet.dart';
import '../shared/account_picker.dart';
import '../shared/accounting_data.dart';
import '../shared/accounting_export.dart';
import '../shared/accounting_exports.dart';
import '../shared/accounting_format.dart';
import '../shared/accounting_widgets.dart';
import '../shared/page_parts.dart';

class LedgerPage extends ConsumerWidget {
  const LedgerPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return AccountingPage(
      title: t.a('accounting.ledger.title', 'General ledger'),
      view: (context, ref, orgId, settings) {
        final f = ref.watch(formatProvider);
        final accountId = context.pageParam('account');
        final days = ref.watch(scopeDaysProvider);
        final branchId = ref.watch(
          currentScopeProvider.select((s) => s.branchId),
        );
        return AccountingView(
          description: postedThrough(t, f, settings.postedThrough),
          exportButton: DashExportButton(
            key: const ValueKey('ledger-export'),
            onExport: (_) =>
                accountingExportRead(context, ref, (t, f, logoUrl) async {
                  final rows = await ref
                      .read(apiProvider)
                      .accounting
                      .exportGeneralLedger(
                        orgId: orgId,
                        from: days.from,
                        to: days.to,
                        branchId: branchId,
                        accountId: accountId,
                      );
                  return ledgerExcel(
                    t,
                    f,
                    rows,
                    from: days.from,
                    to: days.to,
                    logoUrl: logoUrl,
                  );
                }),
          ),
          filters: [
            SizedBox(
              width: Space.xxl * 9,
              child: AccountPicker(
                accounts: ref.watch(accountsProvider(orgId)).value ?? const [],
                value: accountId,
                onChanged: (a) => context.setPageParams({'account': a?.id}),
              ),
            ),
          ],
          child: accountId == null
              ? DashEmptyState(
                  key: const ValueKey('ledger-pick'),
                  icon: 'book-text',
                  title: t.a(
                    'accounting.ledger.pickAccountFirst',
                    'Pick an account to see its ledger.',
                  ),
                )
              : _ledger((
                  orgId: orgId,
                  accountId: accountId,
                  from: days.from,
                  to: days.to,
                  branchId: branchId,
                ), ref),
        );
      },
    );
  }

  Widget _ledger(LedgerKey key, WidgetRef ref) => ReadOf<GeneralLedger>(
    read: ref.watch(generalLedgerProvider(key)),
    retry: () => ref.invalidate(generalLedgerProvider(key)),
    builder: (g) => LedgerTable(ledger: g),
  );
}

/// What a line says: where it came from, its own words, its supplier.
String ledgerDetail(Translator t, GeneralLedgerLine l) => [
  if (l.sourceType != null)
    [
      sourceLabel(t, l.sourceType!),
      if ((l.sourceRef ?? '').isNotEmpty) l.sourceRef!,
    ].join(' · '),
  if ((l.label ?? l.memo ?? '').isNotEmpty) l.label ?? l.memo!,
  if ((l.supplierName ?? '').isNotEmpty) l.supplierName!,
].join(' · ');

class LedgerTable extends ConsumerWidget {
  const LedgerTable({required this.ledger, super.key});

  final GeneralLedger ledger;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final g = ledger;
    DashSheetColumn figures(String label) => DashSheetColumn(
      label,
      figures: true,
      minWidth: Space.xxl * 3 + Space.lg,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        Text(
          '${g.account.code} · ${g.account.name}',
          style: DashType.small.copyWith(
            color: context.madarColors.textSecondary,
          ),
        ),
        DashSheetTable(
          key: const ValueKey('ledger-table'),
          columns: [
            DashSheetColumn(
              t.a('accounting.common.date', 'Date'),
              minWidth: Space.xxl * 3 + Space.lg,
            ),
            DashSheetColumn(
              t.a('accounting.ledger.col.entry', 'Entry'),
              minWidth: Space.xxl * 5,
            ),
            DashSheetColumn(
              t.a('accounting.ledger.col.detail', 'Detail'),
              minWidth: Space.xxl * 6,
            ),
            DashSheetColumn(
              t.a('accounting.common.branch', 'Branch'),
              minWidth: Space.xxl * 3 + Space.lg,
            ),
            figures(t.a('accounting.common.debit', 'Debit')),
            figures(t.a('accounting.common.credit', 'Credit')),
            figures(t.a('accounting.common.balance', 'Balance')),
          ],
          rows: [
            DashSheetRow([
              f.fmtDate(g.from),
              t.a('accounting.common.opening', 'Opening balance'),
              null,
              null,
              null,
              null,
              f.fmtMoney(g.openingBalance),
            ]),
            for (final l in g.lines)
              DashSheetRow(
                [
                  f.fmtDate(l.date),
                  Wrap(
                    spacing: Space.sm,
                    runSpacing: Space.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(l.entryRef ?? '', textDirection: TextDirection.ltr),
                      StatusPill(kindLabel(t, l.kind), kindTone(l.kind)),
                    ],
                  ),
                  ledgerDetail(t, l),
                  l.branchName ?? '',
                  side(f, l.debit),
                  side(f, l.credit),
                  f.fmtMoney(l.balance),
                ],
                onTap: () => showEntrySheet(context, entryId: l.entryId),
                semanticLabel: l.entryRef,
              ),
            DashSheetRow.total([
              t.a('accounting.ledger.totalsRow', 'Period totals'),
              null,
              null,
              null,
              f.fmtMoney(g.totalDebit),
              f.fmtMoney(g.totalCredit),
              null,
            ]),
            DashSheetRow.total([
              t.a('accounting.common.closing', 'Closing balance'),
              null,
              null,
              null,
              null,
              null,
              f.fmtMoney(g.closingBalance),
            ]),
          ],
        ),
      ],
    );
  }
}
