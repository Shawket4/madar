/// Who they are, and how they sign in to Madar (the web's `details-tab.tsx`).
/// The account and the staff record are saved apart, each only when it
/// changed.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show TillCloseReport, UpdateUserRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/field_pair.dart';
import '../shared/form_draft.dart';
import '../shared/org_errors.dart';
import '../users/users_data.dart';
import 'employee_body.dart';
import 'people.dart';
import 'people_data.dart';
import 'pin_field.dart';

/// "Follow the branch": the person keeps no setting of their own.
const String _follow = 'follow';

const _accountFields = [
  'name',
  'phone',
  'email',
  'pin',
  'password',
  'is_active',
  'till_close_report',
];
const _staffFields = [
  'name',
  'gender',
  'national_id',
  'emergency_contact_name',
  'emergency_contact_phone',
  'notes',
];

class PersonDetailsTab extends ConsumerStatefulWidget {
  const PersonDetailsTab({required this.person, super.key});
  final Person person;

  @override
  ConsumerState<PersonDetailsTab> createState() => _PersonDetailsTabState();
}

class _PersonDetailsTabState extends ConsumerState<PersonDetailsTab> {
  final _form = GlobalKey<FormState>();
  late final FormDraft _d = FormDraft(_stored(widget.person));
  bool _busy = false;
  String? _failed;

  static Map<String, Object?> _stored(Person p) {
    final a = p.account;
    final e = p.employee;
    return {
      'name': p.name,
      'phone': a?.phone ?? '',
      'email': a?.email ?? '',
      'pin': '',
      'password': '',
      'end_till': false,
      'is_active': a?.isActive ?? true,
      'till_close_report': a?.tillCloseReport?.value ?? _follow,
      'gender': e?.gender ?? '',
      'national_id': e?.nationalId ?? '',
      'emergency_contact_name': e?.emergencyContactName ?? '',
      'emergency_contact_phone': e?.emergencyContactPhone ?? '',
      'notes': e?.notes ?? '',
    };
  }

  @override
  void didUpdateWidget(PersonDetailsTab old) {
    super.didUpdateWidget(old);
    // Fresh data never wipes what is being typed, nor what a half-done save
    // still has to send.
    if (old.person != widget.person) _d.follow(_stored(widget.person));
  }

  String _s(String k) => _d.get<String>(k);

  void _set(String k, Object? v) => setState(() {
    _d.set(k, v);
    _failed = null;
  });

  Future<void> _save({
    required bool self,
    required bool mayAccount,
    required bool mayStaff,
  }) async {
    if (_busy || !_d.dirty) return;
    final t = ref.read(tProvider);
    if (!_form.currentState!.validate()) {
      setState(() => _failed = t('branches.fixFields'));
      return;
    }
    final api = ref.read(apiProvider);
    final bus = ref.read(realtimeBusProvider);
    final account = widget.person.account;
    final employee = widget.person.employee;
    final password = _s('password');
    final endTill = password.isNotEmpty && _d.get<bool>('end_till');
    final accountChanged = mayAccount && _accountFields.any(_d.touched);
    final staffChanged = mayStaff && _staffFields.any(_d.touched);
    String? blank(String k) => _s(k).trim().isEmpty ? null : _s(k).trim();
    final sent = _d.sent;
    setState(() {
      _busy = true;
      _failed = null;
    });
    try {
      if (account != null && accountChanged) {
        final clears = emptiesOnNull(account);
        final report = _s('till_close_report');
        final ownReport =
            closesTill(account.role) && _d.touched('till_close_report');
        final phone = _s('phone').trim();
        await api.users.updateUser(
          id: account.id,
          // A blank credential is left out: it keeps the one they have.
          body: UpdateUserRequest(
            name: _s('name').trim(),
            email: blank('email'),
            // An older server keeps the number on null; empty text clears it
            // there.
            phone: phone.isNotEmpty
                ? phone
                : (account.phone ?? '').isNotEmpty && !clears
                ? ''
                : null,
            nullClears: clears ? true : null,
            isActive: self ? null : _d.get<bool>('is_active'),
            pin: _s('pin').isNotEmpty && takesPin(account.role)
                ? _s('pin')
                : null,
            password: password.isEmpty ? null : password,
            endTillSessions: endTill ? true : null,
            // Only when changed: absent keeps, null follows the branch.
            tillCloseReport: ownReport && report != _follow
                ? TillCloseReport.fromJson(report)
                : null,
            explicitNulls: {
              'email',
              'phone',
              if (ownReport && report == _follow) 'till_close_report',
            },
          ),
        );
      }
      if (employee != null && staffChanged) {
        await api.staff.putEmployee(
          employeeId: employee.id,
          body: employeeBody(employee, {
            'name': _s('name').trim(),
            for (final k in _staffFields.skip(1)) k: blank(k),
          }),
        );
      }
      if (!mounted) return;
      final name = _s('name').trim();
      // Never shown again; one typed while the save ran stays.
      const once = {'pin': '', 'password': '', 'end_till': false};
      for (final MapEntry(:key, :value) in once.entries) {
        if (_d.get<Object>(key) == sent.remove(key)) _d.set(key, value);
      }
      _d.saved(sent);
      DashToast.success(
        context,
        password.isEmpty
            ? t('people.saved')
            : t(
                'users.passwordChanged${self ? 'Self' : 'Other'}'
                '${endTill ? 'Till' : ''}',
                args: {'name': name},
              ),
      );
    } on Object catch (e) {
      _failed = orgErrorWords(e, t);
    } finally {
      // Even after a refusal: of two records, the first may have been saved.
      invalidatePeople(bus);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final can = ref.watch(peopleCanProvider);
    final me = ref.watch(currentSessionProvider.select((s) => s?.user));
    final account = widget.person.account;
    final employee = widget.person.employee;
    final self = account != null && me?.id == account.id;
    final mayAccount =
        account != null &&
        can.editAccount &&
        accountReach(
          viewerId: me?.id,
          viewerRole: me?.role,
          target: account,
        ).edit;
    final mayStaff = employee != null && can.editStaff;
    final till = account != null && isTillRole(account.role);
    void save() =>
        _save(self: self, mayAccount: mayAccount, mayStaff: mayStaff);

    String? atMost(String v, int n) =>
        v.length > n ? t('common.atMostChars', args: {'n': n}) : null;
    DashTextField text(
      String k,
      String label, {
      required bool may,
      int max = 120,
      bool ltr = false,
      TextInputType? keyboard,
      DashValidator<String>? check,
      String? placeholder,
      bool obscure = false,
    }) => DashTextField(
      key: ValueKey('person-$k'),
      label: label,
      value: _s(k),
      enabled: may,
      obscure: obscure,
      placeholder: placeholder,
      keyboardType: keyboard,
      textDirection: ltr ? TextDirection.ltr : null,
      autofillHints: const [],
      validator: (v) => check?.call(v) ?? atMost(v, max),
      onChanged: (v) => _set(k, v),
      onSubmitted: (_) => save(),
    );

    final report = _s('till_close_report');
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.xl,
        children: [
          DashFormSection(
            title: t('people.who'),
            children: [
              FieldPair([
                text(
                  'name',
                  t('users.fullName'),
                  // The name on the page is the account's, when there is one.
                  may: account != null ? mayAccount : mayStaff,
                  check: (v) =>
                      v.trim().isEmpty ? t('common.requiredField') : null,
                ),
                if (account != null)
                  text(
                    'phone',
                    t('users.phone'),
                    may: mayAccount,
                    ltr: true,
                    keyboard: TextInputType.phone,
                  ),
              ]),
              if (employee != null) ...[
                FieldPair([
                  DashSelectField<String>(
                    key: const ValueKey('person-gender'),
                    label: t('dawam.gender'),
                    description: t('dawam.genderSuggestHint'),
                    value: _s('gender'),
                    enabled: mayStaff,
                    options: [
                      DashOption(value: '', label: t('dawam.notSet')),
                      DashOption(value: 'f', label: t('dawam.gender_f')),
                      DashOption(value: 'm', label: t('dawam.gender_m')),
                    ],
                    onChanged: (v) => _set('gender', v),
                  ),
                  text(
                    'national_id',
                    t('staff.nationalId'),
                    may: mayStaff,
                    max: 64,
                    ltr: true,
                    keyboard: TextInputType.number,
                  ),
                ]),
                FieldPair([
                  text(
                    'emergency_contact_name',
                    t('staff.emergencyName'),
                    may: mayStaff,
                  ),
                  text(
                    'emergency_contact_phone',
                    t('staff.emergencyPhone'),
                    may: mayStaff,
                    max: 40,
                    ltr: true,
                    keyboard: TextInputType.phone,
                  ),
                ]),
                text('notes', t('staff.notes'), may: mayStaff, max: 2000),
              ],
            ],
          ),
          if (account != null)
            DashFormSection(
              title: t('people.signingIn'),
              hint: t(
                isProductionRole(account.role)
                    ? 'people.credHintProduction'
                    : till
                    ? 'users.posCredHint2'
                    : 'users.dashCredHint2',
              ),
              children: [
                if (!self)
                  DashSwitchField(
                    key: const ValueKey('person-active'),
                    label: t('users.activeAccount'),
                    description: t('people.activeHint'),
                    value: _d.get<bool>('is_active'),
                    enabled: mayAccount,
                    onChanged: (v) => _set('is_active', v),
                  ),
                if (takesPin(account.role))
                  PinField(
                    key: const ValueKey('person-pin'),
                    label: t(till ? 'users.pin6' : 'users.pinOptional'),
                    value: _s('pin'),
                    enabled: mayAccount,
                    placeholder: t('users.leaveBlank'),
                    // A new PIN is six digits; a shorter one already in use
                    // keeps working.
                    validator: (v) => v.isEmpty || pinPattern.hasMatch(v)
                        ? null
                        : t('users.pinError6'),
                    onChanged: (v) => _set('pin', v),
                  ),
                FieldPair([
                  text(
                    'email',
                    t(till ? 'users.emailOptional' : 'auth.email'),
                    may: mayAccount,
                    max: 254,
                    ltr: true,
                    keyboard: TextInputType.emailAddress,
                    check: (v) {
                      final email = v.trim();
                      if (email.isNotEmpty) {
                        return emailPattern.hasMatch(email)
                            ? null
                            : t('common.invalidEmail');
                      }
                      if (!mayAccount) return null;
                      if (!till || _s('password').isNotEmpty) {
                        return t('users.emailRequired');
                      }
                      // An older server keeps an email sent empty: say so,
                      // never "Saved".
                      return (account.email ?? '').isNotEmpty &&
                              !emptiesOnNull(account)
                          ? t('people.emailKept')
                          : null;
                    },
                  ),
                  text(
                    'password',
                    t('people.newPassword'),
                    may: mayAccount,
                    max: 200,
                    ltr: true,
                    obscure: true,
                    placeholder: t('users.leaveBlank'),
                    check: (v) => v.isEmpty || passwordLongEnough(v)
                        ? null
                        : t('users.passwordMin8'),
                  ),
                ]),
                if (_s('password').isNotEmpty)
                  DashCheckboxField(
                    key: const ValueKey('person-end-till'),
                    label: self
                        ? t('users.endTillSelf')
                        : t('users.endTillOther', args: {'name': account.name}),
                    description: t('users.endTillHint'),
                    value: _d.get<bool>('end_till'),
                    onChanged: (v) => _set('end_till', v),
                  ),
                if (closesTill(account.role))
                  DashSelectField<String>(
                    key: const ValueKey('person-till-report'),
                    label: t('tillClose.title'),
                    value: report,
                    enabled: mayAccount,
                    description:
                        '${report == _follow ? t('tillClose.hintFollowsBranches') : t('tillClose.hintOwn', args: {'sentence': t(report == 'hide' ? 'tillClose.sentenceHide' : 'tillClose.sentenceShow')})}\n'
                        '${t('tillClose.versionNote')}',
                    options: [
                      DashOption(
                        value: _follow,
                        label: t('tillClose.followBranchPlain'),
                      ),
                      DashOption(value: 'show', label: t('tillClose.show')),
                      DashOption(value: 'hide', label: t('tillClose.hide')),
                    ],
                    onChanged: (v) => _set('till_close_report', v),
                  ),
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
