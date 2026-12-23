/// `/people` (the web's `people-page.tsx`): everyone who works here, what each
/// role may do, and what needs a look. `?tab=roles|review`.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../review/review_page.dart';
import '../roles/roles_page.dart';
import '../shared/url_params.dart';
import 'everyone_tab.dart';
import 'people_data.dart';

enum PeopleTab {
  everyone('people.tabEveryone'),
  roles('people.tabRoles'),
  review('people.tabReview');

  const PeopleTab(this.labelKey);
  final String labelKey;

  bool shownTo(PeopleCan can) => switch (this) {
    everyone => can.accounts || can.staff,
    roles => can.roles,
    review => can.review,
  };
}

/// The tab an address opens; a link to one that isn't theirs opens the first
/// that is. Null: none of the page is theirs.
PeopleTab? peopleTabOf(String? asked, PeopleCan can) {
  final shown = [
    for (final x in PeopleTab.values)
      if (x.shownTo(can)) x,
  ];
  for (final x in shown) {
    if (x.name == asked) return x;
  }
  return shown.firstOrNull;
}

class PeoplePage extends ConsumerWidget {
  const PeoplePage({super.key});

  static const String path = '/people';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final can = ref.watch(peopleCanProvider);
    final title = t('people.title');
    final tab = peopleTabOf(context.queryParam('tab'), can);
    if (tab == null) {
      return can.ready
          ? Restricted(title: title, who: t('people.noAccess'))
          : const SizedBox.shrink();
    }
    final tabs = DashTabs<PeopleTab>(
      value: tab,
      // `role` filters one tab and opens a role on the other: it never crosses
      // by accident.
      onChange: (v) => context.setQueryParams({
        'tab': v == PeopleTab.everyone ? null : v.name,
        'role': null,
      }),
      items: [
        for (final x in PeopleTab.values)
          DashTab(value: x, label: t(x.labelKey), hidden: !x.shownTo(can)),
      ],
    );
    return DashPageScope(
      branch: false,
      dates: false,
      child: KeyedSubtree(
        key: ValueKey(tab),
        child: switch (tab) {
          PeopleTab.everyone => EveryoneTab(title: title, tabs: tabs),
          PeopleTab.roles => RolesPage(title: title, tabs: tabs),
          PeopleTab.review => ReviewPage(title: title, tabs: tabs),
        },
      ),
    );
  }
}
