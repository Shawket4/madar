/// Release D, the Transfers tabs that are reports rather than lists: In
/// transit (one row per open line), Differences review (settle them), and
/// Internal charges (`cost_plus`). Words and order from the owner-locked
/// visuals (`transfers-in-transit`, `transfers-settle`).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show InTransitReport, InTransitRow, InternalChargeRow, TransferDifference;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_labels.dart';
import 'settle_dialog.dart';
import 'transfers_page.dart' show TransferRoute, transferBranches;
import 'transfers_rules.dart';

/// "Lost · driver pays" / "Never left Maadi" / "Sender's count": how a
/// settled difference was settled; null while it is open.
String? settledAsText(Translator t, TransferDifference d) {
  final res = d.resolution?.value;
  if (res == null) return null;
  if (res == 'loss') {
    final who = d.chargedTo?.value;
    return t(
      'inventory.transfers.lostCharged',
      args: {'who': who == null ? '' : t('inventory.transfers.chargedTo.$who')},
    );
  }
  return t(
    'inventory.transfers.resolution.${resolutionKey(res)}',
    args: {'from': d.sourceBranchName, 'qty': ''},
  );
}

/// `not_sent` -> `notSent`.
String resolutionKey(String v) => switch (v) {
  'not_sent' => 'notSent',
  'sender_correction' => 'senderCorrection',
  _ => v,
};

/// The report is the whole business's: with [branchId] picked, only what
/// leaves or reaches it, with its own totals.
InTransitReport? inTransitOf(InTransitReport? r, String? branchId) {
  if (r == null || branchId == null) return r;
  final rows = [
    for (final x in r.rows)
      if (x.sourceBranchId == branchId || x.destinationBranchId == branchId) x,
  ];
  return InTransitReport(
    overdueHours: r.overdueHours,
    rows: rows,
    lines: rows.length,
    transfers: {for (final x in rows) x.transferId}.length,
    missingCostLines: rows.where((x) => x.value == null).length,
    totalValue: rows.fold(0, (sum, x) => sum + (x.value ?? 0)),
  );
}

/// The In transit tab: caption, the report's rows, the footer.
class InTransitView extends ConsumerWidget {
  const InTransitView({
    required this.report,
    required this.loading,
    required this.errorText,
    required this.onRetry,
    required this.onOpen,
    this.retrying = false,
    super.key,
  });

  final InTransitReport? report;
  final bool loading;
  final String? errorText;
  final VoidCallback onRetry;
  final bool retrying;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final r = report;
    final muted = DashType.small.copyWith(color: c.textMuted);
    final danger = Color.lerp(c.danger, c.textPrimary, 0.5)!;
    return Column(
      key: const ValueKey('transfers-in-transit'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        if (r != null)
          Text(
            t(
              'inventory.transfers.overdueAfter',
              args: {'hours': '${r.overdueHours}'},
            ),
            key: const ValueKey('transit-caption'),
            style: muted,
          ),
        DashDataTable<InTransitRow>(
          key: const ValueKey('transit-table'),
          rows: r?.rows ?? const [],
          rowKey: (x) => x.lineId,
          loading: loading,
          errorMessage: errorText,
          onRetry: onRetry,
          retrying: retrying,
          onRowTap: (x) => onOpen(x.transferId),
          empty: DashEmptyState(
            icon: 'truck',
            title: t('inventory.transfers.nothingInTransit'),
            description: t('inventory.transfers.nothingInTransitHint'),
          ),
          columns: [
            DashColumn(
              id: 'reference',
              label: t('inventory.transfers.reference'),
              cell: (context, x) => Text(
                x.reference,
                style: DashType.mono.copyWith(color: c.textPrimary),
              ),
              phone: DashPhoneRole.title,
              width: Space.xxl * 3,
            ),
            DashColumn(
              id: 'route',
              label: t('inventory.transfers.direction'),
              cell: (context, x) => TransferRoute(
                source: x.sourceBranchName,
                destination: x.destinationBranchName,
              ),
              minWidth: Space.xxl * 6,
            ),
            DashColumn(
              id: 'item',
              label: t('inventory.transfers.item'),
              cell: (context, x) => Text(
                x.ingredientName,
                textDirection: dashTextDirectionOf(x.ingredientName),
              ),
              minWidth: Space.xxl * 5,
            ),
            DashColumn(
              id: 'open',
              label: t('inventory.transfers.stillOpen'),
              cell: (context, x) => Text(qtyWithUnit(f, x.qtyOpen, x.unit)),
              numeric: true,
              width: Space.xxl * 4,
            ),
            DashColumn(
              id: 'value',
              label: t('inventory.transfers.value'),
              figure: (x) => f.fmtMoney(x.value),
              cell: (context, x) =>
                  Text(x.value == null ? '—' : f.fmtMoney(x.value)),
              numeric: true,
              width: Space.xxl * 3 + Space.lg,
            ),
            DashColumn(
              id: 'sent',
              label: t('inventory.transfers.sent'),
              cell: (context, x) => Text(f.fmtDateTime(x.dispatchedAt)),
              numeric: true,
              align: DashAlign.start,
              width: Space.xxl * 5,
            ),
            DashColumn(
              id: 'age',
              label: t('inventory.transfers.age'),
              cell: (context, x) => Row(
                mainAxisSize: MainAxisSize.min,
                spacing: Space.xs,
                children: [
                  if (x.overdue == true)
                    DashStatusPill(
                      key: ValueKey('transit-overdue-${x.lineId}'),
                      label: t('inventory.transfers.overdue'),
                      tone: DashTone.danger,
                      small: true,
                    ),
                  Text(
                    ageText(x.ageMinutes, (k, a) => t(k, args: a)),
                    style: x.overdue == true
                        ? DashType.body.copyWith(color: danger)
                        : null,
                  ),
                ],
              ),
              numeric: true,
              align: DashAlign.start,
              width: Space.xxl * 5,
            ),
          ],
        ),
        if (r != null && r.rows.isNotEmpty)
          Row(
            key: const ValueKey('transit-footer'),
            spacing: Space.md,
            children: [
              Expanded(
                child: Text(
                  t(
                    'inventory.transfers.onTheRoad',
                    args: {
                      'lines': '${r.lines}',
                      'transfers': '${r.transfers}',
                    },
                  ),
                  style: DashType.body.copyWith(color: c.textSecondary),
                ),
              ),
              if (r.missingCostLines > 0)
                Text(
                  t(
                    'inventory.transfers.missingCost',
                    args: {'count': '${r.missingCostLines}'},
                  ),
                  style: muted,
                ),
              Text(
                f.fmtMoney(r.totalValue),
                style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              ),
            ],
          ),
      ],
    );
  }
}

/// The Differences tab with the review on: closed lines that differ, with
/// their state and a Settle… button on open rows (the sender, with the
/// approver right).
class DifferenceReviewsTable extends ConsumerWidget {
  const DifferenceReviewsTable({
    required this.rows,
    required this.loading,
    required this.errorText,
    required this.onRetry,
    required this.onOpen,
    this.retrying = false,
    super.key,
  });

  final List<TransferDifference> rows;
  final bool loading;
  final String? errorText;
  final VoidCallback onRetry;
  final bool retrying;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    return DashDataTable<TransferDifference>(
      key: const ValueKey('transfers-reviews'),
      rows: rows,
      rowKey: (d) => d.id,
      loading: loading,
      errorMessage: errorText,
      onRetry: onRetry,
      retrying: retrying,
      onRowTap: (d) => onOpen(d.transferId),
      empty: DashEmptyState(
        icon: 'arrow-left-right',
        title: t('inventory.transfers.noOpenDifferences'),
        description: t('inventory.transfers.noOpenDifferencesHint'),
      ),
      columns: [
        DashColumn(
          id: 'reference',
          label: t('inventory.transfers.reference'),
          cell: (context, d) => Text(
            d.reference,
            style: DashType.mono.copyWith(color: c.textPrimary),
          ),
          phone: DashPhoneRole.title,
          width: Space.xxl * 3,
        ),
        DashColumn(
          id: 'closed',
          label: t('inventory.transfers.closedCol'),
          cell: (context, d) => Text(f.fmtDateTime(d.closedAt)),
          numeric: true,
          align: DashAlign.start,
          width: Space.xxl * 5,
        ),
        DashColumn(
          id: 'route',
          label: t('inventory.transfers.direction'),
          cell: (context, d) => TransferRoute(
            source: d.sourceBranchName,
            destination: d.destinationBranchName,
          ),
          minWidth: Space.xxl * 6,
        ),
        DashColumn(
          id: 'item',
          label: t('inventory.transfers.item'),
          cell: (context, d) => Text(
            d.ingredientName,
            textDirection: dashTextDirectionOf(d.ingredientName),
          ),
          minWidth: Space.xxl * 5,
        ),
        DashColumn(
          id: 'difference',
          label: t('inventory.transfers.difference'),
          cell: (context, d) =>
              Text(signedQty(d.difference, (q) => qtyWithUnit(f, q, d.unit))),
          numeric: true,
          width: Space.xxl * 4,
        ),
        DashColumn(
          id: 'value',
          label: t('inventory.transfers.value'),
          figure: (d) => f.fmtMoney(d.value, signed: true),
          cell: (context, d) =>
              Text(d.value == null ? '—' : f.fmtMoney(d.value, signed: true)),
          numeric: true,
          width: Space.xxl * 4,
        ),
        DashColumn(
          id: 'state',
          label: t('inventory.transfers.state'),
          cell: (context, d) => Align(
            alignment: AlignmentDirectional.centerStart,
            child: d.state.value == 'resolved'
                ? DashStatusPill(
                    label: t('inventory.transfers.stateSettled'),
                    tone: DashTone.success,
                  )
                : DashStatusPill(
                    label: t('inventory.transfers.stateOpen'),
                    tone: DashTone.warning,
                  ),
          ),
          width: Space.xxl * 3 + Space.lg,
        ),
        DashColumn(
          id: 'settled_as',
          label: t('inventory.transfers.settledAs'),
          cell: (context, d) {
            final text = settledAsText(t, d);
            if (text != null) return Text(text);
            return SettleButton(difference: d);
          },
          minWidth: Space.xxl * 5,
        ),
      ],
    );
  }
}

/// "Settle…" on an open difference, for someone at the sending side holding
/// the approver right there; nothing otherwise.
class SettleButton extends ConsumerWidget {
  const SettleButton({required this.difference, super.key});

  final TransferDifference difference;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final d = difference;
    if (d.state.value != 'open') return const SizedBox.shrink();
    final mine = {for (final b in transferBranches(ref)) b.id};
    final held =
        ref.watch(authzAtProvider(d.sourceBranchId)).value ?? Authz.none;
    if (!mine.contains(d.sourceBranchId) || !held.can(capApprove)) {
      return const SizedBox.shrink();
    }
    return DashButton(
      key: ValueKey('settle-${d.lineId}'),
      label: t('inventory.transfers.settle'),
      variant: DashButtonVariant.outline,
      size: DashButtonSize.compact,
      onPressed: () => showSettleDialog(context, d),
    );
  }
}

/// The Internal charges tab: what each place supplied the others at its
/// internal price (`cost_plus`), with totals.
class InternalChargesTable extends ConsumerWidget {
  const InternalChargesTable({
    required this.rows,
    required this.loading,
    required this.errorText,
    required this.onRetry,
    this.retrying = false,
    super.key,
  });

  final List<InternalChargeRow> rows;
  final bool loading;
  final String? errorText;
  final VoidCallback onRetry;
  final bool retrying;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final cost = rows.fold<int>(0, (s, r) => s + r.valueAtCost);
    final charge = rows.fold<int>(0, (s, r) => s + r.charge);
    final margin = rows.fold<int>(0, (s, r) => s + r.margin);
    return Column(
      key: const ValueKey('transfers-charges'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        Text(
          t('inventory.transfers.internalChargesHint'),
          style: DashType.small.copyWith(color: c.textMuted),
        ),
        DashDataTable<InternalChargeRow>(
          rows: rows,
          rowKey: (r) => '${r.sourceBranchId}:${r.destinationBranchId}',
          loading: loading,
          errorMessage: errorText,
          onRetry: onRetry,
          retrying: retrying,
          empty: DashEmptyState(
            icon: 'arrow-left-right',
            title: t('inventory.transfers.noInternalCharges'),
          ),
          columns: [
            DashColumn(
              id: 'route',
              label: t('inventory.transfers.direction'),
              cell: (context, r) => TransferRoute(
                source: r.sourceBranchName,
                destination: r.destinationBranchName,
              ),
              phone: DashPhoneRole.title,
              minWidth: Space.xxl * 6,
            ),
            DashColumn(
              id: 'cost',
              label: t('inventory.transfers.atCost'),
              figure: (r) => f.fmtMoney(r.valueAtCost),
              cell: (context, r) => Text(f.fmtMoney(r.valueAtCost)),
              numeric: true,
              width: Space.xxl * 4,
            ),
            DashColumn(
              id: 'charge',
              label: t('inventory.transfers.internalPrice'),
              figure: (r) => f.fmtMoney(r.charge),
              cell: (context, r) => Text(f.fmtMoney(r.charge)),
              numeric: true,
              width: Space.xxl * 4,
            ),
            DashColumn(
              id: 'margin',
              label: t('inventory.transfers.margin'),
              figure: (r) => f.fmtMoney(r.margin),
              cell: (context, r) => Text(f.fmtMoney(r.margin)),
              numeric: true,
              width: Space.xxl * 4,
            ),
          ],
        ),
        if (rows.isNotEmpty)
          Row(
            key: const ValueKey('charges-totals'),
            mainAxisAlignment: MainAxisAlignment.end,
            spacing: Space.xl,
            children: [
              for (final v in [cost, charge, margin])
                Text(
                  f.fmtMoney(v),
                  style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                ),
            ],
          ),
      ],
    );
  }
}
