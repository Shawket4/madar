/// The Payment schedule tab: what is due, in four groups (Overdue, This
/// week, Next week, Later; weeks start on Saturday), with the cash each
/// group needs. Tick lines to see the cash they need together and schedule
/// them: the server makes one DRAFT payment per supplier and day, set
/// against those installments. Bills on hold are left out.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show DueLine, ScheduleItem, SchedulePayments;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import 'payables_data.dart';
import 'payables_format.dart';
import 'payables_logic.dart';

class ScheduleTab extends ConsumerStatefulWidget {
  const ScheduleTab({required this.orgId, super.key});

  final String orgId;

  @override
  ConsumerState<ScheduleTab> createState() => _ScheduleTabState();
}

class _ScheduleTabState extends ConsumerState<ScheduleTab> {
  final Set<String> _selected = {};
  String? _payOn;
  bool _busy = false;
  final _keys = AttemptKeys();

  Future<void> _schedule(List<DueLine> lines, String date) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).payables;
    final bus = ref.read(realtimeBusProvider);
    final items = [
      for (final l in lines)
        if (_selected.contains(l.installmentId) && l.residual - l.scheduled > 0)
          ScheduleItem(
            installmentId: l.installmentId,
            amount: l.residual - l.scheduled,
            scheduledFor: date,
          ),
    ];
    if (items.isEmpty) return;
    final act = {
      'org': widget.orgId,
      'date': date,
      'items': [for (final i in items) '${i.installmentId}:${i.amount}'],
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
      setState(() {
        _busy = false;
        _selected.clear();
      });
      DashToast.success(
        context,
        t('payables.toast.scheduled', args: {'count': made.length}),
      );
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
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final today = context.dashFormats.today();
    final key = (
      orgId: widget.orgId,
      until: addDays(ymd(today), 365),
      supplierId: null,
      branchId: branchId,
    );
    final async = ref.watch(payablesDueProvider(key));
    final data = async.value;
    final canSchedule = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingPaymentsCreate)),
    );
    if (data == null) {
      return async.hasError && !async.isLoading
          ? DashErrorState(
              message: errorMessage(async.error, t),
              onRetry: () => ref.invalidate(payablesDueProvider(key)),
              retrying: async.isLoading,
            )
          : const DashSkeleton(height: Space.xxl * 6);
    }
    final all = [for (final g in data.groups) ...g.lines];
    final cash = selectedCash([
      for (final l in all)
        (
          installmentId: l.installmentId,
          residual: l.residual,
          scheduled: l.scheduled,
        ),
    ], _selected);
    final date = _payOn ?? ymd(today);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        Text(
          t('payables.schedule.heldLeftOut'),
          style: DashType.small.copyWith(color: c.textSecondary),
        ),
        for (final g in data.groups)
          DashCard(
            key: ValueKey('schedule-group-${g.group.value}'),
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(Space.md),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          dueGroupLabel(t, g.group),
                          style: DashType.sectionTitle.copyWith(
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                      Text(
                        '${t('payables.col.cashNeeded')} ${f.fmtMoney(g.cashNeeded)}',
                        style: DashType.monoMedium.copyWith(
                          color: c.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (g.lines.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      Space.md,
                      0,
                      Space.md,
                      Space.md,
                    ),
                    child: Text(
                      t('payables.schedule.nothingDue'),
                      style: DashType.body.copyWith(color: c.textSecondary),
                    ),
                  ),
                for (final l in g.lines) ...[
                  Divider(height: 1, color: c.hairline),
                  Padding(
                    key: ValueKey('schedule-line-${l.installmentId}'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: Space.md,
                      vertical: Space.xs,
                    ),
                    child: Row(
                      spacing: Space.sm,
                      children: [
                        if (canSchedule)
                          DashCheckbox(
                            value: _selected.contains(l.installmentId),
                            semanticLabel: l.ref,
                            alignStart: true,
                            onChanged: (v) => setState(() {
                              if (v) {
                                _selected.add(l.installmentId);
                              } else {
                                _selected.remove(l.installmentId);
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
                                  args: {
                                    'seq': l.seq,
                                    'count': l.installmentsOf,
                                  },
                                ),
                              if (l.scheduled > 0)
                                t(
                                  'payables.schedule.alreadyScheduled',
                                  args: {'amount': f.fmtMoney(l.scheduled)},
                                ),
                            ].join(' · '),
                          ),
                        ),
                        Text(
                          f.fmtDate(l.dueDate),
                          style: DashType.body.copyWith(color: c.textPrimary),
                        ),
                        SizedBox(
                          width: 130,
                          child: Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: MoneyCell(l.residual, f),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        if (canSchedule)
          DashCard(
            child: Wrap(
              spacing: Space.lg,
              runSpacing: Space.md,
              crossAxisAlignment: WrapCrossAlignment.end,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      t('payables.schedule.selectedCash'),
                      style: DashType.small.copyWith(color: c.textSecondary),
                    ),
                    Text(
                      f.fmtMoney(cash),
                      key: const ValueKey('schedule-selected-cash'),
                      style: DashType.statFigure(18).copyWith(
                        color: c.textPrimary,
                      ),
                    ),
                  ],
                ),
                SizedBox(
                  width: 200,
                  child: DashDateFormField(
                    key: const ValueKey('schedule-pay-on'),
                    label: t('payables.schedule.pickDate'),
                    value: parseYmd(date),
                    onChanged: (d) => setState(() => _payOn = ymd(d)),
                  ),
                ),
                DashButton(
                  key: const ValueKey('schedule-submit'),
                  label: t('payables.action.schedulePayments'),
                  loading: _busy,
                  onPressed: cash > 0 ? () => _schedule(all, date) : null,
                ),
              ],
            ),
          ),
      ],
    );
  }
}
