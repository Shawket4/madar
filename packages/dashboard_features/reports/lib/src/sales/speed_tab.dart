/// Sales ▸ Order speed: how long orders take from paid to handed over, by
/// branch, person, hour and kind, and how many ran late or were closed at till
/// close. Every figure is the server's (madar-shared's `speed::report`); this
/// tab only lays them out.
library;

import 'package:dashboard_api/dashboard_api.dart' show FlowSpeedFigures;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../frame/columns.dart';
import '../frame/names.dart';
import '../frame/report_kit.dart';
import '../frame/report_page.dart';
import '../frame/report_table.dart';
import 'speed_reads.dart';

/// One row of a breakdown: a branch, an hour, a person or a kind.
typedef SpeedRow = ({String key, String label, FlowSpeedFigures figures});

/// Seconds as "4 min 05 s"; "—" for none (the web's `flowDuration`).
String flowDuration(Translator t, int? seconds) => seconds == null
    ? '—'
    : t(
        'orderFlow.duration',
        args: {
          'm': seconds ~/ 60,
          's': (seconds % 60).toString().padLeft(2, '0'),
        },
      );

String _kind(Translator t, String kind) => switch (kind) {
  'round' => t('orderFlow.kind.round'),
  'online' => t('orderFlow.kind.online'),
  _ => t('orderFlow.kind.counter'),
};

/// A breakdown's columns, headed by [first].
List<ReportColumn<SpeedRow>> speedColumns(Translator t, String first) {
  ReportColumn<SpeedRow> time(
    String id,
    String header,
    int? Function(FlowSpeedFigures f) of,
  ) => ReportColumn(
    id,
    header,
    (r) => of(r.figures),
    type: ExcelColumnType.number,
    text: (r) => flowDuration(t, of(r.figures)),
    file: ReportFileCell(
      header: t(
        'orderFlow.speed.inSeconds',
        args: {'name': header},
        defaultValue: '{{name}} (seconds)',
      ),
      value: (r) => of(r.figures),
    ),
  );
  return [
    ReportColumn('label', first, (r) => r.label, title: true),
    ReportColumn(
      'handed',
      t('orderFlow.speed.handedOver'),
      (r) => r.figures.handedOver,
      type: ExcelColumnType.integer,
    ),
    time('avg', t('orderFlow.speed.avg'), (f) => f.avgSeconds),
    time('median', t('orderFlow.speed.median'), (f) => f.medianSeconds),
    time('p90', t('orderFlow.speed.p90'), (f) => f.p90Seconds),
    ReportColumn(
      'late',
      t('orderFlow.speed.late'),
      (r) => r.figures.late_,
      type: ExcelColumnType.integer,
    ),
    ReportColumn(
      'closed',
      t('orderFlow.speed.closed'),
      (r) => r.figures.closedAtTillClose,
      type: ExcelColumnType.integer,
      minWidth: 160,
    ),
  ];
}

class SalesSpeedTab extends ConsumerWidget {
  const SalesSpeedTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final key = flowSpeedKey(f, ref.watch(currentScopeProvider));
    final q = ref.watch(flowSpeedProvider(key));
    final report = q.value;
    final total = report?.total;
    if (total != null &&
        total.handedOver == 0 &&
        total.closedAtTillClose == 0 &&
        total.open == 0) {
      return DashEmptyState(
        key: const ValueKey('flow-speed-empty'),
        icon: 'timer',
        title: t('orderFlow.speed.empty'),
        description: t('orderFlow.speed.emptyHint'),
      );
    }

    final unnamed = t('orderFlow.speed.nobody');
    final sections = <(String, String, String, List<SpeedRow>)>[
      (
        'branch',
        t('orderFlow.speed.byBranch'),
        t.nBranch,
        [
          for (final g in report?.byBranch ?? const [])
            (
              key: g.key ?? 'none',
              label: g.name ?? g.key ?? unnamed,
              figures: g.figures,
            ),
        ],
      ),
      (
        'person',
        t('orderFlow.speed.byPerson'),
        t('reports.names.person', defaultValue: 'Person'),
        [
          for (final g in report?.byPerson ?? const [])
            (
              key: g.key ?? 'none',
              label: g.name ?? unnamed,
              figures: g.figures,
            ),
        ],
      ),
      (
        'hour',
        t('orderFlow.speed.byHour'),
        t('reports.names.hour', defaultValue: 'Hour'),
        [
          for (final g in report?.byHour ?? const [])
            (key: '${g.hour}', label: f.fmtHour(g.hour), figures: g.figures),
        ],
      ),
      (
        'kind',
        t('orderFlow.speed.byKind'),
        t('reports.names.type', defaultValue: 'Type'),
        [
          for (final g in report?.byKind ?? const [])
            (key: g.kind, label: _kind(t, g.kind), figures: g.figures),
        ],
      ),
    ];
    ReportRows<SpeedRow> readOf(List<SpeedRow> rows) => ReportRows.of(
      q,
      (_) => rows,
      onRetry: () => ref.invalidate(flowSpeedProvider(key)),
    );
    final read = readOf(const []);

    return ReportStack(
      children: [
        ReportExport(
          title: t.reportTab('speed', 'Order speed'),
          sheets: (_) => [
            for (final (_, title, first, rows) in sections)
              sheetOf(title, speedColumns(t, first), rows),
          ],
          sheetNames: [for (final (_, title, _, _) in sections) title],
          enabled: report != null,
        ),
        DashLedgerStrip(
          items: figuresOf(
            [
              countFigure(
                'handed',
                t('orderFlow.speed.handedOver'),
                total?.handedOver ?? 0,
              ),
              DashLedgerItem(
                key: 'avg',
                label: t('orderFlow.speed.avg'),
                valueText: flowDuration(t, total?.avgSeconds),
              ),
              DashLedgerItem(
                key: 'median',
                label: t('orderFlow.speed.median'),
                valueText: flowDuration(t, total?.medianSeconds),
              ),
              countFigure('late', t('orderFlow.speed.late'), total?.late_ ?? 0),
              countFigure(
                'closed',
                t('orderFlow.speed.closed'),
                total?.closedAtTillClose ?? 0,
              ),
            ],
            loading: read.loading,
            failed: read.failed,
          ),
        ),
        ReportNote(t('orderFlow.speed.subtitle')),
        for (final (id, title, first, rows) in sections)
          ReportTableCard<SpeedRow>(
            key: ValueKey('flow-speed-$id'),
            title: title,
            read: readOf(rows),
            cols: speedColumns(t, first),
            rowKey: (r) => r.key,
            emptyTitle: t('orderFlow.speed.emptySection'),
          ),
      ],
    );
  }
}
