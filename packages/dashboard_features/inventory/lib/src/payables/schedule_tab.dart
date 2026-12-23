/// Bills & payments ▸ Payments ▸ What falls due: grouped Overdue / This week
/// / Next week / Later (weeks start on Saturday, set by the server), with the
/// cash each needs. Tick lines, see the cash they need together, and schedule
/// them as draft payments, one per supplier and date. Bills on hold are left
/// out.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show DueGroup, DueLine, ScheduleItem, SchedulePayments, SupplierPayment;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import '../shared/inventory_export.dart';
import '../shared/page_parts.dart';
import 'payables_data.dart';
import 'payables_format.dart';
import 'payables_logic.dart';

/// What is still to schedule on a line.
int toSchedule(DueLine l) =>
    l.residual > l.scheduled ? l.residual - l.scheduled : 0;

class ScheduleTab extends ConsumerStatefulWidget {
  const ScheduleTab({
    required this.orgId,
    required this.frame,
    required this.pills,
    super.key,
  });

  final String orgId;
  final TabFrame frame;
  final List<Widget> pills;

  @override
  ConsumerState<ScheduleTab> createState() => _ScheduleTabState();
}

class _ScheduleTabState extends ConsumerState<ScheduleTab> {
  final Set<String> _selected = {};

  /// What this visit scheduled.
  List<SupplierPayment> _made = const [];

  Future<void> _schedule(List<DueLine> all) async {
    final made = await DashDialog.show<List<SupplierPayment>>(
      context,
      builder: (_) => ScheduleDialog(
        orgId: widget.orgId,
        lines: [
          for (final l in all)
            if (_selected.contains(l.installmentId)) l,
        ],
      ),
    );
    if (made == null || !mounted) return;
    setState(() {
      _made = made;
      _selected.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final key = (
      orgId: widget.orgId,
      until: null,
      supplierId: null,
      branchId: branchId,
    );
    final async = ref.watch(payablesDueProvider(key));
    final data = async.value;
    final canSchedule = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingPaymentsCreate)),
    );
    final rows = <({DueGroup group, DueLine line})>[
      for (final g in data?.groups ?? const [])
        for (final l in g.lines) (group: g.group, line: l),
    ];
    final all = [for (final r in rows) r.line];
    final cash = selectedCash([
      for (final l in all)
        (
          installmentId: l.installmentId,
          residual: l.residual,
          scheduled: l.scheduled,
        ),
    ], _selected);
    final small = DashType.small.copyWith(color: c.textSecondary);

    Widget line(DueLine l) => Padding(
      key: ValueKey('schedule-line-${l.installmentId}'),
      padding: const EdgeInsets.symmetric(
        horizontal: Space.md,
        vertical: Space.xs,
      ),
      child: Row(
        spacing: Space.sm,
        children: [
          DashCheckbox(
            value: _selected.contains(l.installmentId),
            enabled: canSchedule && toSchedule(l) > 0,
            semanticLabel: '${l.supplierName} ${l.ref}',
            alignStart: true,
            onChanged: (_) => setState(() {
              if (!_selected.remove(l.installmentId)) {
                _selected.add(l.installmentId);
              }
            }),
          ),
          Expanded(
            child: TwoLineCell(
              l.supplierName,
              [
                l.ref,
                if (l.installmentsOf > 1)
                  t(
                    'payables.schedule.installmentOf',
                    args: {'seq': l.seq, 'count': l.installmentsOf},
                  ),
                if (l.scheduled > 0)
                  t(
                    'payables.schedule.alreadyScheduled',
                    args: {'amount': f.fmtMoney(l.scheduled)},
                  ),
              ].join(' · '),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              MoneyCell(l.residual, f),
              Text(dashFigure(f.fmtDate(l.dueDate)), style: small),
            ],
          ),
        ],
      ),
    );

    return widget.frame(
      TabParts(
        exportButton: DashExportButton(
          key: const ValueKey('payables-export'),
          rowCount: rows.length,
          enabled: rows.isNotEmpty,
          onExport: (_) => exportRows<({DueGroup group, DueLine line})>(
            context,
            ref,
            filename: 'Madar-Payment-Schedule',
            title: t('payables.tabs.schedule'),
            rows: rows,
            totals: true,
            columns: [
              xcol(
                t('payables.schedule.when'),
                (r) => dueGroupLabel(t, r.group),
                width: 14,
              ),
              xcol(
                t('payables.col.supplier'),
                (r) => r.line.supplierName,
                width: 24,
              ),
              xcol(t('payables.col.bill'), (r) => r.line.ref, width: 14),
              xcol(t('payables.col.due'), (r) => r.line.dueDate, width: 14),
              xcol(
                t('payables.col.open'),
                (r) => r.line.residual,
                type: ExcelColumnType.money,
                total: true,
              ),
              xcol(
                t('payables.schedule.scheduledCol'),
                (r) => r.line.scheduled,
                type: ExcelColumnType.money,
                total: true,
                width: 18,
              ),
            ],
          ),
        ),
        filters: widget.pills,
        child: async.failedFirst
            ? DashErrorState(
                message: errorMessage(async.error, t),
                onRetry: () => ref.invalidate(payablesDueProvider(key)),
                retrying: async.isLoading,
              )
            : data == null
            ? const DashSkeleton(height: Space.xxl * 8, radius: Radii.card)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                spacing: Space.xl,
                children: [
                  for (final g in data.groups)
                    Column(
                      key: ValueKey('schedule-group-${g.group.value}'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      spacing: Space.sm,
                      children: [
                        DashSectionHeader(
                          title: dueGroupLabel(t, g.group),
                          count: g.lines.length,
                          trailing: Text(
                            '${t('payables.col.cashNeeded')}: '
                            '${dashFigure(f.fmtMoney(g.cashNeeded))}',
                            style: small,
                          ),
                        ),
                        if (g.lines.isEmpty)
                          Text(
                            t('payables.schedule.nothingDue'),
                            style: DashType.body.copyWith(
                              color: c.textSecondary,
                            ),
                          )
                        else
                          DashListCard(
                            children: [for (final l in g.lines) line(l)],
                          ),
                      ],
                    ),
                  Text(t('payables.schedule.heldLeftOut'), style: small),
                  DashCard(
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: Space.lg,
                      runSpacing: Space.md,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              t('payables.schedule.selectedCash'),
                              style: small,
                            ),
                            Text(
                              dashFigure(f.fmtMoney(cash)),
                              key: const ValueKey('schedule-selected-cash'),
                              style: DashType.statFigure(
                                18,
                              ).copyWith(color: c.textPrimary),
                            ),
                          ],
                        ),
                        if (canSchedule)
                          DashButton(
                            key: const ValueKey('schedule-open'),
                            label: t('payables.action.schedulePayments'),
                            onPressed: _selected.isEmpty
                                ? null
                                : () => _schedule(all),
                          ),
                      ],
                    ),
                  ),
                  if (_made.isNotEmpty)
                    Column(
                      key: const ValueKey('schedule-made'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      spacing: Space.sm,
                      children: [
                        DashSectionHeader(
                          title: t('payables.schedule.scheduledAsDrafts'),
                          count: _made.length,
                        ),
                        DashListCard(
                          children: [
                            for (final p in _made)
                              Padding(
                                padding: const EdgeInsets.all(Space.md),
                                child: Row(
                                  spacing: Space.sm,
                                  children: [
                                    Expanded(
                                      child: TwoLineCell(
                                        p.ref,
                                        '${p.supplierName} · '
                                        '${f.fmtDate(p.scheduledFor)}',
                                      ),
                                    ),
                                    MoneyCell(p.amount, f),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                ],
              ),
      ),
    );
  }
}

/// One date per supplier, then one draft payment per supplier and date, set
/// against the ticked instalments.
class ScheduleDialog extends ConsumerStatefulWidget {
  const ScheduleDialog({required this.orgId, required this.lines, super.key});

  final String orgId;
  final List<DueLine> lines;

  @override
  ConsumerState<ScheduleDialog> createState() => _ScheduleDialogState();
}

class _ScheduleDialogState extends ConsumerState<ScheduleDialog> {
  final _keys = AttemptKeys();
  final Map<String, String> _dates = {};
  bool _busy = false;

  Future<void> _save(String today) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).payables;
    final bus = ref.read(realtimeBusProvider);
    final items = [
      for (final l in widget.lines)
        ScheduleItem(
          installmentId: l.installmentId,
          amount: toSchedule(l),
          scheduledFor: _dates[l.supplierId] ?? today,
        ),
    ];
    final act = {
      'org': widget.orgId,
      'items': [for (final i in items) i.toJson()],
    };
    setState(() => _busy = true);
    try {
      final made = await api.scheduleSupplierPayments(
        orgId: widget.orgId,
        body: SchedulePayments(items: items, clientRef: _keys.keyFor(act)),
      );
      _keys.settle(act);
      bus.invalidate(payablesPathFamilies);
      if (!mounted) return;
      DashToast.success(
        context,
        t('payables.toast.scheduled', args: {'count': made.length}),
      );
      Navigator.of(context).pop(made);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final today = ymd(context.dashFormats.today());
    final suppliers = <String, ({String name, int cash})>{};
    for (final l in widget.lines) {
      suppliers[l.supplierId] = (
        name: l.supplierName,
        cash: (suppliers[l.supplierId]?.cash ?? 0) + toSchedule(l),
      );
    }
    return DashDialog(
      title: t('payables.action.schedulePayments'),
      description: t('payables.schedule.scheduledAsDrafts'),
      actions: DashDialogActions(
        label: t('payables.action.schedulePayments'),
        busy: _busy,
        onSave: () => _save(today),
      ),
      children: [
        for (final MapEntry(key: id, value: s) in suppliers.entries)
          Container(
            padding: const EdgeInsets.all(Space.md),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Radii.sm),
              border: Border.all(color: c.hairline),
            ),
            child: Row(
              spacing: Space.md,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        s.name,
                        style: DashType.bodyMedium.copyWith(
                          color: c.textPrimary,
                        ),
                      ),
                      MoneyCell(s.cash, f),
                    ],
                  ),
                ),
                Expanded(
                  child: DashDateField(
                    key: ValueKey('schedule-date-$id'),
                    value: parseYmd(_dates[id] ?? today),
                    onChanged: (d) => setState(() => _dates[id] = ymd(d)),
                    semanticLabel:
                        '${t('payables.schedule.pickDate')} ${s.name}',
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
