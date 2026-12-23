/// `/staff/schedule`: This week (one branch's dated week), Usual week (the
/// pattern every new week starts from) and Shifts (the blocks people are
/// rostered on); the port of the web's `dawam/schedule-page.tsx`.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/page_gate.dart';
import '../shared/page_query.dart';
import 'shifts_providers.dart';
import 'shifts_tab.dart';
import 'usual_tab.dart';
import 'week_tab.dart';

/// The state the page keeps in the address. Absent tab = This week; absent
/// week = this one.
const scheduleQuery = ['tab', 'week', 'coverage'];

class SchedulePage extends ConsumerWidget {
  const SchedulePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final at = context.pageQuery['tab'];
    final tab = const ['usual', 'shifts'].contains(at) ? at! : 'week';
    final tabs = DashTabs(
      value: tab,
      onChange: (v) => context.setPageQuery({'tab': v}),
      onIntent: (v) {
        if (v == 'week') return;
        ref.warm(staffWorkShiftsProvider);
        if (v == 'usual') {
          ref
            ..warm(staffActiveEmployeesProvider)
            ..warm(shiftsRosterProvider);
        }
      },
      items: [
        DashTab(value: 'week', label: t('staff.tabWeek')),
        DashTab(value: 'usual', label: t('staff.tabUsual')),
        DashTab(value: 'shifts', label: t('staff.tabShifts')),
      ],
    );
    return TeamPageGate(
      allowed: (a) => a.can(Cap.hrScheduleRead),
      titleKey: 'dawam.schedule',
      whoKey: 'dawam.scheduleNoAccess',
      // The week is picked on the page: the top bar's period means nothing
      // here.
      child: DashPageScope(
        branch: true,
        dates: false,
        child: switch (tab) {
          'usual' => UsualTab(tabs: tabs),
          'shifts' => ShiftsTab(tabs: tabs),
          _ => WeekTab(tabs: tabs),
        },
      ),
    );
  }
}
