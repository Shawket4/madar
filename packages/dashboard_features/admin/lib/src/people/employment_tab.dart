/// Their staff record (the web's `employment-tab.tsx`): attendance, the staff
/// app and pay (Dawam only).
library;

import 'package:dashboard_api/dashboard_api.dart' show Employee;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/field_pair.dart';
import '../shared/form_draft.dart';
import '../shared/org_errors.dart';
import '../shared/url_params.dart';
import '../users/works_at.dart';
import 'employee_body.dart';
import 'people.dart';
import 'people_data.dart';
import 'salary_calculator.dart';
import 'staff_rules.dart';

class EmploymentTab extends ConsumerWidget {
  const EmploymentTab({required this.person, super.key});
  final Person person;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final employee = person.employee;
    if (employee != null) return _EmploymentForm(employee: employee);
    final t = ref.watch(tProvider);
    final can = ref.watch(peopleCanProvider);
    return DashEmptyState(
      icon: 'briefcase-business',
      title: t('people.noStaffRecord'),
      description: t('people.noStaffRecordHint'),
      action: !can.addStaff
          ? null
          : DashButton(
              key: const ValueKey('person-add-to-staff'),
              label: t('people.addToStaff'),
              onPressed: () => context.go(
                withQueryParams(
                  Uri.parse(scopedLocation('/people/new', context.pageUri)),
                  {'user': person.id},
                ).toString(),
              ),
            ),
    );
  }
}

/// Salary is typed in pounds and sent in piastres, only by someone who may set
/// it (`hr.payroll.edit` at every branch). Hidden pay has no box at all: an
/// empty one invites a number the server would ignore. A salary nobody set
/// shows an empty box marked "Not set" and stays unset unless a figure is
/// typed.
class _EmploymentForm extends ConsumerStatefulWidget {
  const _EmploymentForm({required this.employee});
  final Employee employee;

  @override
  ConsumerState<_EmploymentForm> createState() => _EmploymentFormState();
}

class _EmploymentFormState extends ConsumerState<_EmploymentForm> {
  final _form = GlobalKey<FormState>();
  late final FormDraft _d = FormDraft(_stored(widget.employee));
  bool _busy = false;
  String? _failed;

  static Map<String, Object?> _stored(Employee e) => {
    'phone': e.phone ?? '',
    'app_access': e.appAccess,
    'branch_ids': e.branchIds.join(','),
    'department_id': e.departmentId ?? '',
    'employee_code': e.employeeCode ?? '',
    'job_title': e.jobTitle ?? '',
    'hire_date': e.hireDate ?? '',
    'employment_status': e.employmentStatus,
    'termination_date': e.terminationDate ?? '',
    'salary': e.baseSalaryPiastres == null
        ? ''
        : egpText(e.baseSalaryPiastres!),
    'pay_method': e.payMethod,
    'pay_account': e.payAccount ?? '',
    'on_payroll': e.onPayroll,
  };

  @override
  void didUpdateWidget(_EmploymentForm old) {
    super.didUpdateWidget(old);
    if (old.employee != widget.employee) _d.follow(_stored(widget.employee));
  }

  String _s(String k) => _d.get<String>(k);
  List<String> get _branches =>
      _s('branch_ids').isEmpty ? const [] : _s('branch_ids').split(',');

  void _set(String k, Object? v) => setState(() {
    _d.set(k, v);
    _failed = null;
  });

  /// One live phone per person (RO-4): signed out, they sign in again with a
  /// WhatsApp code; their records stay.
  Future<void> _revokePhone() async {
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    final e = widget.employee;
    final ok = await dashConfirm(
      context,
      title: t('dawam.revokeTitle', args: {'name': e.name}),
      text: t('dawam.revokeHint'),
      verb: t('dawam.revokePhoneShort'),
      danger: true,
    );
    if (!ok) return;
    try {
      await ref.read(apiProvider).staff.revokeDevice(employeeId: e.id);
      invalidatePeople(bus);
      if (mounted) DashToast.success(context, t('dawam.phoneRevoked'));
    } on Object catch (x) {
      if (mounted) DashToast.error(context, orgErrorWords(x, t));
    }
  }

  Future<void> _save({required bool salary, required bool setPay}) async {
    if (_busy || !_d.dirty) return;
    final t = ref.read(tProvider);
    if (!_form.currentState!.validate()) {
      setState(() => _failed = t('branches.fixFields'));
      return;
    }
    final bus = ref.read(realtimeBusProvider);
    final api = ref.read(apiProvider).staff;
    final e = widget.employee;
    // The server signs the phone in use out when the number changes or the app
    // is turned off (RO-4): said before saving, never after.
    final phone = _s('phone').trim().isEmpty
        ? ''
        : dashCanonicalPhone(_s('phone')) ?? '';
    final before = (e.phone ?? '').isEmpty
        ? ''
        : dashCanonicalPhone(e.phone!) ?? '';
    final newNumber = phone != before;
    final app = _d.get<bool>('app_access');
    if (e.deviceModel != null && (newNumber || (e.appAccess && !app))) {
      final ok = await dashConfirm(
        context,
        title: t('dawam.revokeTitle', args: {'name': e.name}),
        text: t(
          newNumber ? 'dawam.signOutOnNewNumber' : 'dawam.signOutOnAccessOff',
          args: {'model': e.deviceModel},
        ),
        verb: t('dawam.saveAndSignOut'),
        danger: true,
      );
      if (!ok || !mounted) return;
    }
    String? blank(String k) => _s(k).trim().isEmpty ? null : _s(k).trim();
    final left = _s('employment_status') == 'terminated';
    // Set back after leaving: only a yes leaves the days away unpaid.
    bool? away;
    if (e.employmentStatus == 'terminated' &&
        !left &&
        e.terminationDate != null) {
      final fmt = ref.read(formatProvider);
      away = await dashConfirm(
        context,
        title: t(
          'dawam.awayWhileLeftTitle',
          args: {'name': e.name, 'date': fmt.fmtDate(e.terminationDate)},
        ),
        text: t('dawam.awayWhileLeftHint'),
        verb: t('dawam.awayWhileLeftYes'),
        cancelLabel: t('dawam.awayWhileLeftNo'),
      );
      if (!mounted) return;
    }
    final sent = _d.sent;
    setState(() {
      _busy = true;
      _failed = null;
    });
    try {
      await api.putEmployee(
        employeeId: e.id,
        body: employeeBody(e, {
          'phone': phone,
          'app_access': app,
          'branch_ids': _branches,
          'department_id': blank('department_id'),
          'employee_code': blank('employee_code'),
          'job_title': blank('job_title'),
          'hire_date': blank('hire_date'),
          'employment_status': _s('employment_status'),
          'termination_date': left ? blank('termination_date') : null,
          if (salary && blank('salary') != null)
            'base_salary_piastres': readPounds(_s('salary')),
          if (setPay) 'on_payroll': _d.get<bool>('on_payroll'),
          'pay_method': _s('pay_method'),
          'pay_account': _s('pay_method') == 'cash'
              ? null
              : blank('pay_account'),
          'away_while_left': ?away,
        }),
      );
      invalidatePeople(bus);
      if (!mounted) return;
      _d.saved(sent);
      DashToast.success(context, t('staff.employeeSaved'));
    } on Object catch (x) {
      _failed = orgErrorWords(x, t);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final can = ref.watch(peopleCanProvider);
    final may = can.editStaff;
    final e = widget.employee;
    final pay = salaryStateOf(e);
    final showSalary = can.setPay && pay != SalaryState.hidden;
    final departments = ref.watch(departmentsProvider).value ?? const [];
    final branches = ref.watch(branchesProvider);
    void save() => _save(salary: showSalary, setPay: can.setPay);

    DashTextField text(
      String k,
      String label, {
      int max = 120,
      String? placeholder,
      bool ltr = false,
      String? description,
    }) => DashTextField(
      key: ValueKey('employee-$k'),
      label: label,
      value: _s(k),
      placeholder: placeholder,
      description: description,
      enabled: may,
      textDirection: ltr ? TextDirection.ltr : null,
      validator: (v) =>
          v.length > max ? t('common.atMostChars', args: {'n': max}) : null,
      onChanged: (v) => _set(k, v),
      onSubmitted: (_) => save(),
    );
    Widget day(String k, String label, {DashValidator<DateTime?>? check}) =>
        DashDateFormField(
          key: ValueKey('employee-$k'),
          label: label,
          value: dashParseYmd(_s(k)),
          enabled: may,
          validator: check,
          onChanged: (d) => _set(k, dashYmd(d)),
          onCleared: () => _set(k, ''),
        );
    final left = _s('employment_status') == 'terminated';

    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.xl,
        children: [
          DashFormSection(
            title: t('people.work'),
            children: [
              FieldPair([
                text(
                  'job_title',
                  t('staff.jobTitle'),
                  placeholder: t('staff.jobTitlePlaceholder'),
                ),
                text(
                  'employee_code',
                  t('staff.employeeCode'),
                  max: 64,
                  placeholder: 'EMP-001',
                ),
              ]),
              FieldPair([
                DashSelectField<String>(
                  key: const ValueKey('employee-department_id'),
                  label: t('staff.department'),
                  value: _s('department_id'),
                  enabled: may,
                  options: [
                    DashOption(value: '', label: t('staff.noDepartment')),
                    for (final d in departments)
                      DashOption(value: d.id, label: d.name),
                    if (e.departmentId != null &&
                        !departments.any((d) => d.id == e.departmentId))
                      DashOption(
                        value: e.departmentId!,
                        label: e.departmentName ?? '—',
                      ),
                  ],
                  onChanged: (v) => _set('department_id', v),
                ),
                day('hire_date', t('staff.hireDate')),
              ]),
              FieldPair([
                DashSelectField<String>(
                  key: const ValueKey('employee-employment_status'),
                  label: t('staff.employmentStatus'),
                  description: t('staff.suspendedCannotClockIn'),
                  value: _s('employment_status'),
                  enabled: may,
                  options: [
                    DashOption(value: 'active', label: t('staff.statusActive')),
                    DashOption(
                      value: 'suspended',
                      label: t('staff.statusSuspended'),
                    ),
                    DashOption(
                      value: 'terminated',
                      label: t('staff.statusTerminated'),
                    ),
                  ],
                  onChanged: (v) => _set('employment_status', v),
                ),
                if (left)
                  // The database's own rules: whoever left has a date, and not
                  // one before they were hired.
                  day(
                    'termination_date',
                    t('staff.terminationDate'),
                    check: (d) => d == null
                        ? t('staff.terminationDateRequired')
                        : dashYmd(d).compareTo(_s('hire_date')) < 0
                        ? t('staff.terminationBeforeHire')
                        : null,
                  )
                else
                  const SizedBox.shrink(),
              ]),
              WorksAtField(
                places: branches.whenData((b) => b ?? const []),
                onRetry: () => ref.invalidate(branchesProvider),
                everywhere: false,
                all: false,
                onAll: (_) {},
                value: _branches,
                enabled: may,
                onChanged: (ids) => _set('branch_ids', ids.join(',')),
              ),
            ],
          ),
          DashFormSection(
            title: t('staff.appAccess'),
            hint: e.deviceModel == null
                ? t('dawam.noDevice')
                : t(
                    'dawam.deviceSince',
                    args: {
                      'model': e.deviceModel,
                      'since': fmt.fmtDate(e.deviceSince),
                    },
                  ),
            footer: !may || e.deviceModel == null
                ? null
                : Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: DashButton(
                      key: const ValueKey('employee-revoke'),
                      label: t('dawam.revokePhoneShort'),
                      variant: DashButtonVariant.outline,
                      size: DashButtonSize.compact,
                      onPressed: _revokePhone,
                    ),
                  ),
            children: [
              DashCheckboxField(
                key: const ValueKey('employee-app_access'),
                label: t('dawam.appAccessLabel'),
                value: _d.get<bool>('app_access'),
                enabled: may,
                onChanged: (v) => _set('app_access', v),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: DashMetrics.prose,
                  ),
                  child: DashPhoneField(
                    key: const ValueKey('employee-phone'),
                    label: t('dawam.whatsapp'),
                    value: _s('phone'),
                    enabled: may,
                    validator: (v) =>
                        phoneProblem(t, v, needed: _d.get<bool>('app_access')),
                    onChanged: (v) => _set('phone', v),
                  ),
                ),
              ),
            ],
          ),
          DashFormSection(
            title: t('people.pay'),
            children: [
              if (can.setPay)
                DashCheckboxField(
                  key: const ValueKey('employee-on_payroll'),
                  label: t('dawam.onPayroll'),
                  description: t('dawam.onPayrollHint'),
                  value: _d.get<bool>('on_payroll'),
                  enabled: may,
                  onChanged: (v) => _set('on_payroll', v),
                ),
              if (showSalary)
                DashFormField<String>(
                  value: _s('salary'),
                  validator: (v) => salaryProblem(t, v),
                  builder: (context, invalid) => SalaryCalculator(
                    label: t('staff.baseSalary'),
                    monthly: _s('salary'),
                    onMonthly: (v) => _set('salary', v),
                    enabled: may,
                    placeholder: pay == SalaryState.notSet
                        ? t('dawam.notSet')
                        : null,
                    description: pay == SalaryState.notSet
                        ? t('dawam.salaryNotSetHint')
                        : null,
                    hireDate: _s('hire_date').isEmpty ? null : _s('hire_date'),
                    onlyOpenPeriod: true,
                  ),
                ),
              FieldPair([
                DashSelectField<String>(
                  key: const ValueKey('employee-pay_method'),
                  label: t('dawam.payMethod'),
                  value: _s('pay_method'),
                  enabled: may,
                  options: [
                    for (final m in const ['cash', 'bank', 'wallet'])
                      DashOption(value: m, label: t('dawam.pay_$m')),
                  ],
                  onChanged: (v) => _set('pay_method', v),
                ),
                // The account is hidden with the salary; saving keeps it.
                if (_s('pay_method') == 'cash' || pay == SalaryState.hidden)
                  const SizedBox.shrink()
                else
                  text(
                    'pay_account',
                    t(
                      _s('pay_method') == 'bank'
                          ? 'dawam.iban'
                          : 'dawam.walletNumber',
                    ),
                    max: 64,
                    ltr: true,
                    description: t('dawam.payAccountHint'),
                  ),
              ]),
            ],
          ),
          DashSaveBar(
            dirty: _d.dirty,
            busy: _busy,
            error: _failed,
            onSave: save,
            onDiscard: () => setState(() {
              _d.discard();
              _failed = null;
              _form.currentState?.reset();
            }),
          ),
        ],
      ),
    );
  }
}

/// A phone that isn't one, or none where the staff app needs it.
String? phoneProblem(Translator t, String v, {required bool needed}) {
  if (v.trim().isEmpty) return needed ? t('dawam.phoneForApp') : null;
  return dashCanonicalPhone(v) == null ? t('dawam.badPhone') : null;
}

/// Empty keeps a salary nobody set unset; a figure is above zero.
String? salaryProblem(Translator t, String v) =>
    v.trim().isEmpty || readPounds(v) != null ? null : t('dawam.badSalary');
