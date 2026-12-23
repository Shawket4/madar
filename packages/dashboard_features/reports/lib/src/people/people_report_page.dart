/// Reports › People: who sold, who was in, and what they were paid (the web's
/// `features/reports/people`).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../frame/report_kit.dart';
import '../frame/report_page.dart';
import '../sales/sales_reads.dart';
import '../shared/report_dates.dart';
import '../tabs.dart';
import 'people_reads.dart';
import 'sellers_tabs.dart';
import 'staff_tabs.dart';

/// Whether [tab] is one of Dawam's.
bool _staff(String tab) =>
    Report.people.tab(tab)!.modules.contains(OrgModule.dawam);

/// The route's page.
Widget peopleReportPageBuilder(BuildContext context, GoRouterState state) =>
    ReportPage(
      report: Report.people,
      uri: state.uri,
      onTabIntent: (ref, tab) => _reads(
        tab,
        ref.read(currentScopeProvider),
        ref.read(formatProvider),
      ).forEach(ref.warm),
      actionsFor: (tab) => _staff(tab) ? const _Refresh() : null,
      body: (context, tab, query) => _staff(tab)
          ? ReportStack(
              children: [
                const PayPeriods(),
                _StaffTab(tab: tab),
              ],
            )
          : tab == 'tellers'
          ? const TellersTab()
          : const WaitersTab(),
    );

/// The first tab this person sees.
void prefetchPeopleReport(DashPrefetcher warm, Scope s) {
  final open = openReportTab(
    null,
    Report.people.visible(warm.read(reportAccessProvider)),
  );
  if (open == null) return;
  for (final read in _reads(open.id, s, warm.read(formatProvider))) {
    warm(read);
  }
}

List<FutureProvider<Object?>> _reads(String tab, Scope s, DashFormat f) {
  final at = staffKeyOf(f, s);
  return switch (tab) {
    'tellers' => [opsTellersProvider(s.opsRange)],
    'waiters' => [opsWaitersProvider(s.opsRange)],
    'attendance' => [attendanceTotalsProvider(at), disciplineProvider(at)],
    'labour' => [labourProvider(at)],
    'payroll' => [payrollProvider(at)],
    _ => [advancesProvider(at)],
  };
}

class _StaffTab extends ConsumerWidget {
  const _StaffTab({required this.tab});

  final String tab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final at = staffKeyOf(
      ref.watch(formatProvider),
      ref.watch(currentScopeProvider),
    );
    return switch (tab) {
      'attendance' => AttendanceTab(at: at),
      'labour' => LabourTab(at: at),
      'payroll' => PayrollTab(at: at),
      _ => AdvancesTab(at: at),
    };
  }
}

class _Refresh extends ConsumerWidget {
  const _Refresh();

  @override
  Widget build(BuildContext context, WidgetRef ref) => DashIconButton(
    key: const ValueKey('people-refresh'),
    icon: 'refresh-cw',
    variant: DashButtonVariant.outline,
    semanticLabel: ref.watch(tProvider)('common.refresh'),
    onPressed: () => refreshStaffReads(ref),
  );
}

/// The month payroll pays, in one tap: it sets the top bar's dates, which the
/// report reads like every other.
class PayPeriods extends ConsumerWidget {
  const PayPeriods({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final scope = ref.watch(currentScopeProvider);
    final startDay = ref.watch(periodStartDayProvider).value ?? 1;
    final now = inZone(ref.watch(clockProvider)(), f.timezone);
    final today = DateTime(now.year, now.month, now.day);
    final shown = (localDateParam(f, scope.from), localDateParam(f, scope.to));
    return Wrap(
      spacing: Space.sm,
      runSpacing: Space.sm,
      children: [
        for (final (kind, key) in const [
          (DashQuickRange.thisPeriod, 'thisPeriod'),
          (DashQuickRange.lastPeriod, 'lastPeriod'),
        ])
          () {
            final r = dashQuickRange(
              kind,
              today: today,
              periodStartDay: startDay,
            );
            return DashChoiceChip(
              key: ValueKey('pay-$key'),
              label: t('reports.people.$key'),
              selected: shown == (dashYmd(r.from), dashYmd(r.to)),
              onTap: () =>
                  ref.read(scopeProvider.notifier).setCustomDays(r.from, r.to),
            );
          }(),
      ],
    );
  }
}
