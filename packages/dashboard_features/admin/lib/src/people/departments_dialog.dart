/// The Departments dialog (`staff/employees-page.tsx` `DepartmentsDialog`,
/// TEAM-EMP-060…063): the list for everyone; adding and deleting are
/// business-wide acts (the right at every branch), so a branch manager only
/// reads it.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show Department, UpsertDepartmentRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/org_errors.dart';
import 'people_data.dart';

Future<void> showDepartmentsDialog(BuildContext context) =>
    DashDialog.show<void>(context, builder: (_) => const DepartmentsDialog());

class DepartmentsDialog extends ConsumerStatefulWidget {
  const DepartmentsDialog({super.key});

  @override
  ConsumerState<DepartmentsDialog> createState() => _DepartmentsDialogState();
}

class _DepartmentsDialogState extends ConsumerState<DepartmentsDialog> {
  String _name = '';
  bool _busy = false;

  String _err(Object e) => orgErrorWords(e, ref.read(tProvider));

  Future<void> _add() async {
    final name = _name.trim();
    if (name.isEmpty || _busy) return;
    setState(() => _busy = true);
    final bus = ref.read(realtimeBusProvider);
    try {
      await ref
          .read(apiProvider)
          .staff
          .createDepartment(body: UpsertDepartmentRequest(name: name));
      invalidatePeople(bus);
      if (!mounted) return;
      setState(() => _name = '');
    } on Object catch (e) {
      if (mounted) DashToast.error(context, _err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(Department d) async {
    final t = ref.read(tProvider);
    final ok = await dashConfirm(
      context,
      title: t('staff.deleteDepartmentTitle', args: {'name': d.name}),
      text: t('staff.deleteDepartmentHint'),
      verb: t('common.delete'),
      danger: true,
    );
    if (!ok || !mounted) return;
    final bus = ref.read(realtimeBusProvider);
    try {
      await ref.read(apiProvider).staff.deleteDepartment(id: d.id);
      invalidatePeople(bus);
    } on Object catch (e) {
      // Still has staff: the server says how many, shown as it is.
      if (mounted) DashToast.error(context, _err(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final authz = ref.watch(authzProvider);
    final canAdd = authz.canEverywhere(Cap.hrStaffCreate);
    final canDelete = authz.canEverywhere(Cap.hrStaffDelete);
    final read = ref.watch(departmentsProvider);
    final departments = read.value;
    final empty = _name.trim().isEmpty;
    return DashDialog(
      title: t('staff.departments'),
      description: t('people.departmentsHint'),
      actions: const DashDialogActions.close(),
      children: [
        if (canAdd)
          Row(
            spacing: Space.sm,
            children: [
              Expanded(
                child: DashTextInput(
                  value: _name,
                  placeholder: t('staff.newDepartment'),
                  semanticLabel: t('staff.newDepartment'),
                  onChanged: (v) => setState(() => _name = v),
                  onSubmitted: (_) => _add(),
                ),
              ),
              DashIconButton(
                icon: 'plus',
                semanticLabel: t('staff.addDepartment'),
                variant: DashButtonVariant.primary,
                onPressed: _busy || empty ? null : _add,
              ),
            ],
          ),
        if (departments == null && read.hasError)
          DashErrorState(
            framed: false,
            message: _err(read.error!),
            retrying: read.isLoading,
            onRetry: () => ref.invalidate(departmentsProvider),
          )
        else if (departments == null)
          for (var i = 0; i < 3; i++)
            const DashSkeleton(height: Space.xxl * 2, radius: Radii.card)
        else if (departments.isEmpty)
          Text(
            t('staff.noDepartments'),
            style: DashType.body.copyWith(color: c.textSecondary),
          )
        else
          DashListCard(
            children: [
              for (final d in departments)
                DashListRow(
                  key: ValueKey('department-${d.id}'),
                  title: d.name,
                  meta: d.managerName == null
                      ? null
                      : t('staff.managedBy', args: {'name': d.managerName}),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DashBadge(
                        t(
                          'staff.employeeCount',
                          args: {'count': d.employeeCount},
                        ),
                      ),
                      DashRowMenu(
                        name: d.name,
                        acts: [
                          if (canDelete)
                            DashAct(
                              label: t('common.delete'),
                              icon: 'trash-2',
                              danger: true,
                              run: () => _remove(d),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
