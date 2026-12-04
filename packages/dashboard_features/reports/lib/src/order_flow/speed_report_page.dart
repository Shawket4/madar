/// The order flow's speed report (web
/// `features/order-flow/speed-report-page.tsx`): how long orders take from
/// paid to handed over, by branch, person, hour and type, and how many ran
/// late or were closed at till close. Every figure is the server's
/// (madar-shared's `speed::report`); this page only lays them out.
library;

import 'package:dashboard_api/dashboard_api.dart' show FlowSpeedFigures;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/report_shared.dart' show ReportAsync;
import 'speed_providers.dart';

/// The route's page (`DashRoute.builder`).
Widget flowSpeedReportPageBuilder(BuildContext context, GoRouterState state) =>
    const FlowSpeedReportPage();

/// One row of a breakdown: a branch, a person, an hour or a type.
typedef _Row = ({String key, String label, FlowSpeedFigures figures});

/// Seconds as "4 min 05 s"; "—" for none (the web's `flowDuration`).
String _duration(Translator t, int? seconds) {
  if (seconds == null) return '—';
  return t(
    'orderFlow.duration',
    args: {'m': seconds ~/ 60, 's': (seconds % 60).toString().padLeft(2, '0')},
  );
}

String _kind(Translator t, String kind) => switch (kind) {
  'round' => t('orderFlow.kind.round'),
  'online' => t('orderFlow.kind.online'),
  _ => t('orderFlow.kind.counter'),
};

class FlowSpeedReportPage extends ConsumerWidget {
  const FlowSpeedReportPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final authz = ref.watch(authzProvider);
    final title = t('orderFlow.speed.title');
    if (!authz.ready) {
      final error = authz.error;
      if (error == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsetsDirectional.all(Space.xl),
        child: DashErrorState(
          title: t('shell.accessLoadError'),
          message: errorMessage(error, t),
          retryLabel: t('common.retry'),
          onRetry: () => ref.read(authzProvider.notifier).refresh(),
        ),
      );
    }
    if (!authz.can(Cap.reportsRead)) {
      return Restricted(title: title, who: t('reports.noAccess'));
    }

    final key = flowSpeedKey(f, ref.watch(currentScopeProvider));
    final q = ref.watch(flowSpeedProvider(key));
    final report = q.value;
    final error = q.failed ? q.error : null;
    final total = report?.total;
    final loading = q.awaitingFirst;
    final unnamed = t('orderFlow.speed.nobody');

    List<DashColumn<_Row>> columns() => [
      DashColumn(
        id: 'label',
        label: '',
        minWidth: 160,
        phone: DashPhoneRole.title,
        text: (r) => r.label,
      ),
      DashColumn(
        id: 'handed',
        label: t('orderFlow.speed.handedOver'),
        numeric: true,
        minWidth: 112,
        text: (r) => f.fmtNumber(r.figures.handedOver),
      ),
      DashColumn(
        id: 'avg',
        label: t('orderFlow.speed.avg'),
        numeric: true,
        minWidth: 128,
        text: (r) => _duration(t, r.figures.avgSeconds),
      ),
      DashColumn(
        id: 'median',
        label: t('orderFlow.speed.median'),
        numeric: true,
        minWidth: 128,
        text: (r) => _duration(t, r.figures.medianSeconds),
      ),
      DashColumn(
        id: 'p90',
        label: t('orderFlow.speed.p90'),
        numeric: true,
        minWidth: 140,
        text: (r) => _duration(t, r.figures.p90Seconds),
      ),
      DashColumn(
        id: 'late',
        label: t('orderFlow.speed.late'),
        numeric: true,
        minWidth: 96,
        text: (r) => f.fmtNumber(r.figures.late_),
      ),
      DashColumn(
        id: 'closed',
        label: t('orderFlow.speed.closed'),
        numeric: true,
        minWidth: 160,
        text: (r) => f.fmtNumber(r.figures.closedAtTillClose),
      ),
    ];

    final sections = <(String, String, List<_Row>)>[
      (
        'branch',
        t('orderFlow.speed.byBranch'),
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
        [
          for (final g in report?.byHour ?? const [])
            (
              key: '${g.hour}',
              label: dashFigure('${g.hour.toString().padLeft(2, '0')}:00'),
              figures: g.figures,
            ),
        ],
      ),
      (
        'kind',
        t('orderFlow.speed.byKind'),
        [
          for (final g in report?.byKind ?? const [])
            (key: g.kind, label: _kind(t, g.kind), figures: g.figures),
        ],
      ),
    ];
    final nothing =
        total != null &&
        total.handedOver == 0 &&
        total.closedAtTillClose == 0 &&
        total.open == 0;

    final Widget body;
    if (nothing) {
      body = DashEmptyState(
        key: const ValueKey('flow-speed-empty'),
        title: t('orderFlow.speed.empty'),
        description: t('orderFlow.speed.emptyHint'),
      );
    } else {
      // The page scrolls; the sections are laid out one under another.
      body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DashLedgerStrip(
            items: [
              DashLedgerItem(
                key: 'handed',
                label: t('orderFlow.speed.handedOver'),
                valueText: f.fmtNumber(total?.handedOver ?? 0),
                loading: loading,
              ),
              DashLedgerItem(
                key: 'avg',
                label: t('orderFlow.speed.avg'),
                valueText: _duration(t, total?.avgSeconds),
                loading: loading,
              ),
              DashLedgerItem(
                key: 'median',
                label: t('orderFlow.speed.median'),
                valueText: _duration(t, total?.medianSeconds),
                loading: loading,
              ),
              DashLedgerItem(
                key: 'late',
                label: t('orderFlow.speed.late'),
                valueText: f.fmtNumber(total?.late_ ?? 0),
                loading: loading,
              ),
              DashLedgerItem(
                key: 'closed',
                label: t('orderFlow.speed.closed'),
                valueText: f.fmtNumber(total?.closedAtTillClose ?? 0),
                loading: loading,
              ),
            ],
          ),
          for (final (id, heading, rows) in sections) ...[
            const SizedBox(height: Space.xl),
            Text(
              heading,
              style: MadarType.title.copyWith(color: c.textPrimary),
            ),
            const SizedBox(height: Space.sm),
            DashDataTable<_Row>(
              key: ValueKey('flow-speed-$id'),
              columns: columns(),
              rows: rows,
              rowKey: (r) => r.key,
              loading: loading,
              errorMessage: error == null ? null : errorMessage(error, t),
              onRetry: error == null
                  ? null
                  : () => ref.invalidate(flowSpeedProvider(key)),
              retrying: error != null && q.isLoading,
              pageSize: 50,
              expand: false,
              hideViewOptions: true,
              empty: DashEmptyState(title: t('orderFlow.speed.emptySection')),
            ),
          ],
        ],
      );
    }

    return DashPageScaffold(
      title: title,
      subtitle: t('orderFlow.speed.subtitle'),
      body: body,
    );
  }
}

/// The route's prefetch: the report, keyed as the page keys it.
void prefetchFlowSpeedReport(DashPrefetcher warm, Scope s) =>
    warm(flowSpeedProvider(flowSpeedKey(warm.read(formatProvider), s)));
