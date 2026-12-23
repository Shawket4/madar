/// `/people/:personId` (the web's `person-page.tsx`): who they are, what they
/// may do, and their employment. `?tab=access|employment`.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/org_errors.dart';
import '../shared/url_params.dart';
import '../users/users_data.dart' show accountReach;
import 'access_tab.dart';
import 'employment_tab.dart';
import 'people.dart';
import 'people_data.dart';
import 'person_bits.dart';
import 'person_details_tab.dart';

enum PersonTab {
  details('people.tabDetails'),
  access('people.tabAccess'),
  employment('people.tabEmployment');

  const PersonTab(this.labelKey);
  final String labelKey;
}

class PersonPage extends ConsumerWidget {
  const PersonPage({required this.personId, super.key});

  static const String path = '/people/:personId';

  /// The account's id, or the staff record's: both open the same page.
  final String personId;

  Future<void> _deleteAccount(
    BuildContext context,
    WidgetRef ref,
    Person p,
  ) async {
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    final ok = await dashConfirm(
      context,
      title: t('users.deleteTitle', args: {'name': p.name}),
      text: t('users.deleteDescription'),
      verb: t('people.deleteAccount'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    try {
      await ref.read(apiProvider).users.deleteUser(id: p.account!.id);
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, orgErrorWords(e, t));
      return;
    }
    if (context.mounted) {
      DashToast.success(context, t('people.accountDeleted'));
      context.go(scopedLocation('/people', context.pageUri));
    }
    invalidatePeople(bus);
  }

  /// Someone with history is never deleted (AT-6): it ends their employment,
  /// signs their phone out and keeps every record.
  Future<void> _endEmployment(
    BuildContext context,
    WidgetRef ref,
    Person p,
  ) async {
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    final ok = await dashConfirm(
      context,
      title: t('staff.endEmploymentTitle', args: {'name': p.name}),
      text: t('staff.endEmploymentHint'),
      verb: t('staff.endEmployment'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    try {
      await ref
          .read(apiProvider)
          .staff
          .deleteEmployee(employeeId: p.employee!.id);
      invalidatePeople(bus);
      if (context.mounted) {
        DashToast.success(context, t('staff.employmentEnded'));
      }
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, orgErrorWords(e, t));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final can = ref.watch(peopleCanProvider);
    final me = ref.watch(currentSessionProvider.select((s) => s?.user));
    final title = t('people.title');
    if (can.ready && !can.accounts && !can.staff) {
      return Restricted(title: title, who: t('people.noAccess'));
    }
    final all = ref.watch(peopleProvider);
    final p = all.error == null ? findPerson(all.people, personId) : null;
    final account = p?.account;
    final employee = p?.employee;

    final showEmployment =
        can.dawam &&
        (employee != null ||
            (can.addStaff &&
                account != null &&
                account.isActive &&
                account.role.value != 'super_admin'));
    final asked = context.queryParam('tab');
    final tab = switch (asked) {
      'access' => PersonTab.access,
      'employment' when showEmployment => PersonTab.employment,
      _ => PersonTab.details,
    };
    final waiting = !can.ready || all.loading;

    return DashPageScope(
      branch: false,
      dates: false,
      child: DashRecordPage(
        back: DashBack(
          to: '/people',
          label: title,
          onBack: () => context.go(scopedLocation('/people', context.pageUri)),
        ),
        title: p?.name ?? '',
        status: p == null ? null : PersonStatuses(p),
        subtitle: p == null
            ? null
            : [
                employee?.jobTitle,
                all.rolesOf(p).map((r) => r.name).join(' · '),
                all.placesOf(p),
              ].whereType<String>().where((s) => s.isNotEmpty).join(' · '),
        more: [
          if (p != null &&
              employee != null &&
              can.endStaff &&
              employee.employmentStatus != 'terminated')
            DashAct(
              label: t('staff.endEmployment'),
              icon: 'user-x',
              danger: true,
              run: () => _endEmployment(context, ref, p),
            ),
          if (p != null &&
              account != null &&
              can.deleteAccount &&
              accountReach(
                viewerId: me?.id,
                viewerRole: me?.role,
                target: account,
              ).delete)
            DashAct(
              label: t('people.deleteAccount'),
              icon: 'trash-2',
              danger: true,
              run: () => _deleteAccount(context, ref, p),
            ),
        ],
        tabs: DashTabs<PersonTab>(
          value: tab,
          onChange: (v) => context.setQueryParams({
            'tab': v == PersonTab.details ? null : v.name,
          }),
          items: [
            for (final x in PersonTab.values)
              DashTab(
                value: x,
                label: t(x.labelKey),
                hidden: x == PersonTab.employment && !showEmployment,
              ),
          ],
        ),
        loading: waiting,
        error: waiting
            ? null
            : all.error != null
            ? orgErrorWords(all.error, t)
            : p == null
            ? t('people.notFound')
            : null,
        retrying: all.fetching,
        onRetry: () => retryPeople(ref),
        child: p == null
            ? const SizedBox.shrink()
            // Nothing typed for one is ever saved on another.
            : KeyedSubtree(
                key: ValueKey((p.id, tab)),
                child: switch (tab) {
                  PersonTab.details => PersonDetailsTab(person: p),
                  PersonTab.access => PersonAccessTab(person: p),
                  PersonTab.employment => EmploymentTab(person: p),
                },
              ),
      ),
    );
  }
}
