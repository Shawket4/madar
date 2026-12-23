/// People, Everyone (the web's `everyone-tab.tsx`): one row per person, an
/// account, a staff record, or both. The role, department, status and search
/// are in the address.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/export.dart';
import '../shared/org_errors.dart';
import '../shared/url_params.dart';
import 'departments_dialog.dart';
import 'import_people_dialog.dart';
import 'people.dart';
import 'people_data.dart';
import 'person_bits.dart';
import 'staff_rules.dart';

class EveryoneTab extends ConsumerStatefulWidget {
  const EveryoneTab({required this.title, required this.tabs, super.key});
  final String title;
  final DashTabRow tabs;

  @override
  ConsumerState<EveryoneTab> createState() => _EveryoneTabState();
}

class _EveryoneTabState extends ConsumerState<EveryoneTab> {
  bool _exporting = false;

  void _filter(String key, String? v) =>
      context.setQueryParams({key: v == null || v.isEmpty ? null : v});

  /// A role nobody holds any more, or a deleted department, falls back to
  /// everyone.
  void _dropUnknown(String key, Iterable<String>? known) {
    final v = context.queryParam(key);
    if (v == null || known == null || known.contains(v)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && context.queryParam(key) == v) _filter(key, null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final can = ref.watch(peopleCanProvider);
    final orgId = ref.watch(orgIdProvider);
    // The export's logo, in hand before the press.
    ref.watch(publicBrandProvider);
    final all = ref.watch(peopleProvider);
    final departments = can.staff ? ref.watch(departmentsProvider).value : null;
    final role = context.queryParam('role');
    final dept = context.queryParam('dept');
    final status = PersonStatus.of(context.queryParam('status'));
    final q = context.queryParam('q') ?? '';

    final settled = !all.loading && all.error == null;
    final held = <String, String>{
      for (final p in all.people)
        for (final r in all.rolesOf(p)) r.value: r.name,
    };
    _dropUnknown('role', settled ? held.keys : null);
    _dropUnknown('dept', departments?.map((d) => d.id));

    String names(Person p) => all.rolesOf(p).map((r) => r.name).join(' · ');
    final words = [
      for (final w in q.toLowerCase().split(RegExp(r'\s+')))
        if (w.isNotEmpty) w,
    ];
    bool found(Person p) {
      final e = p.employee;
      final hay = [
        p.name,
        e?.name,
        p.account?.email,
        p.phone,
        e?.phone,
        e?.jobTitle,
        e?.employeeCode,
        names(p),
      ].whereType<String>().join(' ').toLowerCase();
      return words.every(hay.contains);
    }

    final rows = [
      for (final p in all.people)
        if (matchesStatus(p, status) &&
            (role == null || all.rolesOf(p).any((r) => r.value == role)) &&
            (dept == null || p.employee?.departmentId == dept) &&
            found(p))
          p,
    ];
    final add = !can.addAccount && !can.addStaff
        ? null
        : DashButton(
            key: const ValueKey('people-add'),
            label: t('people.add'),
            icon: 'plus',
            to: '/people/new',
            onPressed: () =>
                context.go(scopedLocation('/people/new', context.pageUri)),
          );
    String page(Person p) => scopedLocation('/people/${p.id}', context.pageUri);

    return DashListPage(
      title: widget.title,
      description: t('people.subtitle'),
      tabs: widget.tabs,
      exportButton: DashExportButton(
        onExport: (_) => _export(rows, all, names),
        loading: _exporting,
        enabled: rows.isNotEmpty,
        rowCount: rows.length,
      ),
      primary: add,
      more: [
        if (can.addStaff)
          DashAct(
            label: t('dawam.importTitle'),
            icon: 'file-spreadsheet',
            run: () => showImportPeopleDialog(context),
          ),
        if (can.staff)
          DashAct(
            label: t('staff.departments'),
            icon: 'users',
            run: () => showDepartmentsDialog(context),
          ),
      ],
      search: DashSearch(
        value: q,
        placeholder: t('people.search'),
        onChange: (v) => _filter('q', v),
      ),
      filters: [
        DashFilterSelect<String>(
          key: const ValueKey('people-role'),
          label: t('users.role'),
          allLabel: t('people.allRoles'),
          value: role,
          options: [
            for (final e
                in (held.entries.toList()
                  ..sort((a, b) => a.value.compareTo(b.value))))
              DashOption(value: e.key, label: e.value),
          ],
          onChanged: (v) => _filter('role', v),
        ),
        if (departments != null && departments.isNotEmpty)
          DashFilterSelect<String>(
            key: const ValueKey('people-dept'),
            label: t('staff.department'),
            allLabel: t('staff.allDepartments'),
            value: dept,
            options: [
              for (final d in departments)
                DashOption(value: d.id, label: d.name),
            ],
            onChanged: (v) => _filter('dept', v),
          ),
        DashFilterSelect<PersonStatus>(
          key: const ValueKey('people-status'),
          label: t('common.status'),
          allLabel: t('staff.allStatuses'),
          value: status,
          options: [
            for (final s in PersonStatus.values)
              if (can.staff ||
                  s == PersonStatus.active ||
                  s == PersonStatus.off)
                DashOption(value: s, label: t(s.key)),
          ],
          onChanged: (v) => _filter('status', v?.name),
        ),
        if (role != null || dept != null || status != null || q.isNotEmpty)
          DashButton(
            key: const ValueKey('people-clear'),
            label: t('common.clear'),
            icon: 'x',
            variant: DashButtonVariant.ghost,
            size: DashButtonSize.compact,
            onPressed: () => context.setQueryParams(const {
              'role': null,
              'dept': null,
              'status': null,
              'q': null,
            }),
          ),
      ],
      child: DashDataTable<Person>(
        rows: rows,
        rowKey: (p) => p.id,
        loading: orgId != null && all.loading,
        errorMessage: all.error == null ? null : orgErrorWords(all.error, t),
        retrying: all.fetching,
        onRetry: () => retryPeople(ref),
        onRowTap: (p) => context.go(page(p)),
        rowTo: page,
        rowSemanticLabel: (p) => p.name,
        empty: DashEmptyState(
          icon: 'users',
          title: t(
            orgId == null
                ? 'users.pickOrg'
                : all.people.isEmpty
                ? 'people.empty'
                : 'people.noMatch',
          ),
          action: all.people.isEmpty ? add : null,
        ),
        columns: _columns(t, fmt, can, all, names),
      ),
    );
  }

  List<DashColumn<Person>> _columns(
    Translator t,
    DashFormat fmt,
    PeopleCan can,
    People all,
    String Function(Person) names,
  ) {
    // A column nobody fills only makes the table wider: it waits under
    // Columns.
    bool nobody(Object? Function(Person) v) =>
        !all.people.any((p) => v(p) != null && v(p) != '');
    // Hidden pay hides the column, never a wall of dashes; whoever sets pay
    // sees it even before anyone has a salary.
    final salary =
        can.staff &&
        (can.setPay ||
            all.people.any((p) => p.employee?.baseSalaryPiastres != null));
    return [
      DashColumn(
        id: 'name',
        label: t('common.name'),
        phone: DashPhoneRole.title,
        flex: 3,
        minWidth: 190,
        text: (p) => p.name,
        sortValue: (p) => p.name.toLowerCase(),
        cell: (context, p) => _NameCell(person: p),
      ),
      DashColumn(
        id: 'role',
        label: t('users.role'),
        flex: 2,
        text: (p) => names(p).isEmpty ? '—' : names(p),
        sortValue: names,
      ),
      DashColumn(
        id: 'signIns',
        label: t('people.canSignInTo'),
        flex: 2,
        minWidth: 150,
        cell: (context, p) => PersonSignIns(p),
      ),
      DashColumn(
        id: 'places',
        label: t('users.worksAt'),
        flex: 2,
        text: (p) => all.placesOf(p) ?? '—',
        sortValue: (p) => all.placesOf(p) ?? '',
      ),
      DashColumn(
        id: 'status',
        label: t('common.status'),
        minWidth: 110,
        sortValue: (p) => statusesOf(p).map((s) => s.index).join(),
        cell: (context, p) => PersonStatuses(p),
      ),
      DashColumn(
        id: 'phone',
        label: t('users.phone'),
        numeric: true,
        align: DashAlign.start,
        minWidth: 160,
        initiallyHidden: nobody((p) => p.phone),
        text: (p) => p.phone == null ? '—' : dashFormatPhoneDisplay(p.phone),
      ),
      if (can.staff) ...[
        DashColumn(
          id: 'department',
          label: t('staff.department'),
          initiallyHidden: nobody((p) => p.employee?.departmentName),
          text: (p) => p.employee?.departmentName ?? '—',
          sortValue: (p) => p.employee?.departmentName ?? '',
        ),
        DashColumn(
          id: 'device',
          label: t('people.staffAppPhone'),
          // The person's own page has it: a wide list is a slow read.
          initiallyHidden: true,
          text: (p) {
            final e = p.employee;
            if (e?.deviceModel == null) return '—';
            return '${e!.deviceModel} · '
                '${t('staff.deviceSince', args: {'date': fmt.fmtDate(e.deviceSince)})}';
          },
        ),
      ],
      if (salary)
        DashColumn(
          id: 'salary',
          label: t('staff.baseSalary'),
          numeric: true,
          minWidth: 130,
          sortValue: (p) => p.employee?.baseSalaryPiastres ?? -1,
          cell: (context, p) {
            final e = p.employee;
            return switch (e == null ? SalaryState.hidden : salaryStateOf(e)) {
              SalaryState.notSet => DashStatusPill(
                label: t('dawam.notSet'),
                tone: DashTone.warning,
                small: true,
              ),
              SalaryState.hidden => const Text('—'),
              SalaryState.set => Text(
                dashFigure(fmt.fmtMoney(e!.baseSalaryPiastres)),
              ),
            };
          },
        ),
    ];
  }

  Future<void> _export(
    List<Person> rows,
    People all,
    String Function(Person) names,
  ) async {
    final t = ref.read(tProvider);
    final can = ref.read(peopleCanProvider);
    ExcelColumn<Person> text(
      String header,
      String? Function(Person) v, [
      double width = 20,
    ]) => ExcelColumn(
      header: header,
      accessor: (p) => switch (v(p)) {
        null || '' => '—',
        final s => s,
      },
      type: ExcelColumnType.text,
      width: width,
    );
    setState(() => _exporting = true);
    await exportSheets(
      context,
      ref,
      filename: 'Madar-People',
      sheets: [
        ExcelSheet<Person>(
          name: widget.title,
          title: widget.title,
          rows: rows,
          columns: [
            text(t('common.name'), (p) => p.name, 28),
            text(t('auth.email'), (p) => p.account?.email, 30),
            text(t('users.phone'), (p) => p.phone),
            text(t('users.role'), names),
            text(
              t('people.canSignInTo'),
              (p) => signInsOf(p).map((s) => t(s.key)).join(' · '),
              26,
            ),
            text(t('users.worksAt'), all.placesOf, 26),
            if (can.staff) ...[
              text(t('staff.jobTitle'), (p) => p.employee?.jobTitle),
              text(t('staff.department'), (p) => p.employee?.departmentName),
            ],
            text(
              t('common.status'),
              (p) => statusesOf(p).map((s) => t(s.key)).join(' · '),
              16,
            ),
          ],
        ),
      ],
    );
    if (mounted) setState(() => _exporting = false);
  }
}

class _NameCell extends ConsumerWidget {
  const _NameCell({required this.person});
  final Person person;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final t = ref.watch(tProvider);
    final job = person.employee?.jobTitle;
    final under = job != null && job.isNotEmpty
        ? job
        : person.account?.email ??
              (person.account == null ? t('people.staffOnly') : '—');
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: Space.md,
      children: [
        Container(
          width: Space.xxl,
          height: Space.xxl,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: c.muted, shape: BoxShape.circle),
          child: ExcludeSemantics(
            child: Text(
              initials(person.name),
              style: DashType.smallMedium.copyWith(color: c.textPrimary),
            ),
          ),
        ),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (s, style) in [
                (
                  person.name,
                  DashType.bodyStrong.copyWith(color: c.textPrimary),
                ),
                (under, DashType.small.copyWith(color: c.textSecondary)),
              ])
                MadarClippedText(
                  s,
                  textDirection: dashTextDirectionOf(s),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
            ],
          ),
        ),
      ],
    );
  }
}
