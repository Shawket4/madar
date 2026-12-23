/// `/staff/requests`: Waiting (everything this person decides, in one queue)
/// and History (every request and what became of it); the port of the web's
/// `staff/requests-page.tsx`. Each tab shows by its own right: the deciding
/// rights open Waiting, `hr.leave.read` opens History. Filing one for
/// somebody (`hr.leave.create`) is the header's button on both.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../employees/employees_providers.dart' show employeesReadFor;
import '../shared/page_gate.dart';
import '../shared/page_query.dart';
import 'history_tab.dart';
import 'requests_dialogs.dart';
import 'requests_providers.dart';
import 'waiting_data.dart' show WaitingCanAny;
import 'waiting_tab.dart';

/// The filters the page keeps in the address: `section` is Waiting's, the
/// rest History's.
const requestsQuery = ['tab', 'section', 'status', 'kind'];

/// The tabs this person may open, and the one shown: the picked one, else the
/// first (`requestsTabs`).
({List<String> tabs, String? tab}) requestsTabsOf(String? picked, Authz a) {
  final tabs = [
    if (waitingCan(a).any) 'waiting',
    if (a.can(Cap.hrLeaveRead)) 'history',
  ];
  return (tabs: tabs, tab: tabs.contains(picked) ? picked : tabs.firstOrNull);
}

class RequestsPage extends ConsumerWidget {
  const RequestsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final authz = ref.watch(authzProvider);
    final (:tabs, :tab) = requestsTabsOf(context.pageQuery['tab'], authz);
    final newRequest = authz.can(Cap.hrLeaveCreate)
        ? DashButton(
            label: t('staff.newRequest'),
            icon: 'plus',
            onIntent: () => ref.warm(employeesReadFor(activeEmployees)),
            onPressed: () => showNewRequestDialog(context),
          )
        : null;
    final row = DashTabs(
      value: tab ?? '',
      onChange: (v) => context.setPageQuery({'tab': v}),
      onIntent: (v) {
        final scope = ref.read(currentScopeProvider);
        final at = context.pageQuery;
        ref.warm(
          v == 'history'
              ? requestsListProvider(
                  historyQueryOf(
                    scope,
                    ref.read(formatProvider),
                    status: historyStatus(at['status']),
                    kind: historyKind(at['kind']),
                  ),
                )
              : waitingRequestsProvider(scope.branchId),
        );
      },
      items: [
        DashTab(
          value: 'waiting',
          label: t('staff.tabWaiting'),
          hidden: !tabs.contains('waiting'),
        ),
        DashTab(
          value: 'history',
          label: t('staff.tabHistory'),
          hidden: !tabs.contains('history'),
        ),
      ],
    );
    return TeamPageGate(
      allowed: (a) =>
          requestsTabsOf(null, a).tab != null || a.can(Cap.hrLeaveCreate),
      titleKey: 'staff.requests',
      whoKey: 'dawam.approvalsNoAccess',
      // What waits is waiting whatever its date; History is the top bar's
      // period.
      child: DashPageScope(
        branch: true,
        dates: tab == 'history',
        child: switch (tab) {
          'waiting' => WaitingTab(tabs: row, newRequest: newRequest),
          'history' => HistoryTab(tabs: row, newRequest: newRequest),
          _ => DashListPage(
            title: t('staff.requests'),
            description: t('staff.waitingSubtitle'),
            primary: newRequest,
            child: const SizedBox.shrink(),
          ),
        },
      ),
    );
  }
}
