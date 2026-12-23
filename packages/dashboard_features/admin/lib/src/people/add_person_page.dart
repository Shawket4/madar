/// `/people/new` (the web's `add-person-page.tsx`): the one way to add someone.
/// Tick what they need, fill in what those ticks ask for. Behind it are the
/// server's two records, an account (till and dashboard) and a staff record
/// (staff app, attendance, pay); neither ever creates the other. `?user=<id>`
/// puts an existing account on the staff records.
library;

import 'package:dashboard_api/dashboard_api.dart' hide Column;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart' hide Table;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/capability_catalog.dart' show bilingual;
import '../shared/field_pair.dart';
import '../shared/org_errors.dart';
import '../shared/url_params.dart';
import '../users/users_data.dart';
import '../users/works_at.dart';
import 'access_tab.dart' show watchKindsOffered;
import 'employment_tab.dart' show phoneProblem, salaryProblem;
import 'people.dart';
import 'people_data.dart';
import 'pin_field.dart';
import 'salary_calculator.dart';
import 'staff_rules.dart';

/// The role to start on when none is picked, or the picked one no longer fits
/// the ticks.
const _first = [
  UserRole.teller,
  UserRole.branchManager,
  UserRole.waiter,
  UserRole.production,
  UserRole.orgAdmin,
];

enum _Use { till, dashboard, staff, app }

class AddPersonPage extends ConsumerStatefulWidget {
  const AddPersonPage({super.key});

  static const String path = '/people/new';

  @override
  ConsumerState<AddPersonPage> createState() => _AddPersonPageState();
}

class _AddPersonPageState extends ConsumerState<AddPersonPage> {
  final _form = GlobalKey<FormState>();

  /// One key per record across tries: a save whose answer never came is that
  /// person, never a second one (sweep T4).
  final _keys = AttemptKeys();

  /// What was ticked; null until someone ticks: what they start on arrives
  /// with the rights and the modules.
  Set<_Use>? _ticked;
  String? _userId;
  String _name = '';
  String? _phone;
  String? _role;
  bool _worksAtAll = true;
  List<String>? _branches;
  String _pin = '';
  String _email = '';
  String _password = '';
  String _job = '';
  String _hired = '';
  String _gender = '';
  String _salary = '';
  bool _dirty = false;

  /// Saved, and on the way to their page: nothing typed is left to lose.
  bool _done = false;
  bool _tried = false;
  bool _busy = false;
  String? _failed;

  /// Already made by an earlier press of Add that then failed: never twice.
  String? _madeUser;
  bool _madeRole = false;

  void _set(VoidCallback change) => setState(() {
    change();
    _dirty = true;
    _failed = null;
  });

  Set<_Use> _start(PeopleCan can, bool pos, bool existing) => {
    if (!existing && can.addAccount && pos) _Use.till,
    if (!existing && can.addAccount && !pos && !can.addStaff) _Use.dashboard,
    if (!existing && can.addStaff && !(can.addAccount && pos)) _Use.app,
    if (can.addStaff && (existing || !(can.addAccount && pos))) _Use.staff,
  };

  void _tick(Set<_Use> now, _Use use, bool on) => _set(() {
    _ticked = {
      for (final u in now)
        if (u != use) u,
      if (on) use,
      // The staff app is for people on the staff records.
      if (use == _Use.app && on) _Use.staff,
    };
    if (use == _Use.staff && !on) _ticked!.remove(_Use.app);
  });

  Future<void> _save({
    required Set<_Use> uses,
    required RoleChoice? role,
    required List<String> branchIds,
    required ({bool ask, bool everywhere}) where,
    required bool rolePlaces,
    required List<Branch> places,
    required String? existing,
    required String phone,
  }) async {
    if (_busy) return;
    setState(() => _tried = true);
    final t = ref.read(tProvider);
    if (!_form.currentState!.validate() || uses.isEmpty) {
      setState(() => _failed = t('branches.fixFields'));
      return;
    }
    final api = ref.read(apiProvider);
    final bus = ref.read(realtimeBusProvider);
    final can = ref.read(peopleCanProvider);
    final orgId = ref.read(orgIdProvider)!;
    final everywhere = where.everywhere && _worksAtAll;
    final name = _name.trim();
    final till = uses.contains(_Use.till);
    final dashboard = uses.contains(_Use.dashboard);
    setState(() {
      _busy = true;
      _failed = null;
    });
    var userId = existing ?? _madeUser;
    try {
      if ((till || dashboard) && role != null && userId == null) {
        final act = {
          'name': name,
          'role': role.kind.value,
          'org_id': orgId,
          'phone': phone.isEmpty ? null : phone,
          'email': dashboard ? _email.trim() : null,
          'pin': till && _pin.isNotEmpty ? _pin : null,
          'password': dashboard ? _password : null,
          'branch_ids': rolePlaces && !everywhere ? branchIds : null,
        };
        final made = await api.users.createUser(
          body: CreateUserRequest(
            name: name,
            role: role.kind,
            orgId: orgId,
            phone: act['phone'] as String?,
            email: act['email'] as String?,
            pin: act['pin'] as String?,
            password: act['password'] as String?,
            branchIds: rolePlaces && !everywhere ? branchIds : null,
            clientRef: _keys.keyFor(act),
            explicitNulls: const {'phone', 'email'},
          ),
        );
        _keys.settle(act);
        userId = _madeUser = made.user.id;
      }
      if (_madeUser != null &&
          !_madeRole &&
          role != null &&
          role.custom &&
          role.roleId != null) {
        await api.authz.setAssignments(
          id: _madeUser!,
          body: SetAssignmentsRequest(
            assignments: [
              AssignmentInput(
                roleId: role.roleId!,
                allBranches: everywhere,
                branchIds: everywhere ? const [] : branchIds,
              ),
            ],
          ),
        );
        _madeRole = true;
      }
      String? staffId;
      final app = uses.contains(_Use.app);
      if (uses.contains(_Use.staff) || app) {
        final salary = can.setPay ? readPounds(_salary) : null;
        final act = {
          'user_id': userId,
          'name': userId == null ? name : null,
          'phone': phone.isEmpty ? null : dashCanonicalPhone(phone),
          'app_access': app,
          'branch_ids': everywhere ? [for (final p in places) p.id] : branchIds,
          'job_title': _job.trim(),
          'hire_date': _hired,
          'gender': _gender,
          'salary': salary,
        };
        final made = await api.staff.createEmployee(
          body: CreateEmployeeRequest(
            userId: userId,
            name: act['name'] as String?,
            phone: act['phone'] as String?,
            appAccess: app,
            branchIds: act['branch_ids']! as List<String>,
            jobTitle: _job.trim().isEmpty ? null : _job.trim(),
            hireDate: _hired.isEmpty ? null : _hired,
            gender: _gender.isEmpty ? null : _gender,
            baseSalaryPiastres: salary,
            clientRef: _keys.keyFor(act),
          ),
        );
        staffId = made.id;
        _keys.settle(act);
      }
      // The next page must find them.
      invalidatePeople(bus);
      if (!mounted) return;
      setState(() => _done = true);
      DashToast.success(context, t(app ? 'people.addedApp' : 'people.added'));
      final id = userId ?? staffId;
      // The save bar learns that nothing is left to lose when it is next drawn;
      // leaving before that would ask.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      context.go(
        scopedLocation(id == null ? '/people' : '/people/$id', context.pageUri),
      );
    } on Object catch (e) {
      final message = orgErrorWords(e, t);
      _failed = _madeUser == null
          ? message
          : t('people.halfDone', args: {'message': message});
      if (_madeUser != null) invalidatePeople(bus);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final lang = ref.watch(localeProvider);
    final authz = ref.watch(authzProvider);
    final can = ref.watch(peopleCanProvider);
    final title = t('people.title');
    if (can.ready && !can.addAccount && !can.addStaff) {
      return Restricted(title: title, who: t('people.noAdd'));
    }
    final orgId = ref.watch(orgIdProvider);
    final pos = ref.watch(orgModulesProvider).has(OrgModule.pos);
    final asked = context.queryParam('user');
    final existing = asked != null;
    final userId = asked ?? _userId;

    // Someone who may add staff but not see accounts picks the account here;
    // everyone else comes from that person's page.
    final linkableQ = can.addStaff && (existing || !can.accounts)
        ? ref.watch(linkableUsersProvider)
        : const AsyncData<List<LinkableUser>>([]);
    final linkable = linkableQ.value ?? const <LinkableUser>[];
    final linked = linkable.where((l) => l.userId == userId).firstOrNull;
    final placesQ = ref
        .watch(branchesProvider)
        .whenData(
          (all) => [
            for (final b in all ?? const <Branch>[])
              if (b.isActive) b,
          ],
        );
    final places = placesQ.value ?? const <Branch>[];
    final roles = can.roles
        ? ref.watch(accessRolesProvider).value ?? const <RoleView>[]
        : const <RoleView>[];

    final uses = _ticked ?? _start(can, pos, existing);
    final till = uses.contains(_Use.till);
    final dashboard = uses.contains(_Use.dashboard);
    final app = uses.contains(_Use.app);
    final staff = app || uses.contains(_Use.staff);
    final account = till || dashboard;

    // A role the business made is given in a second call, with its own rights.
    final mayGiveCustom = can.access && can.editAccount;
    final choices = roleChoicesOf(
      kindsFor(watchKindsOffered(ref), till: till, dashboard: dashboard),
      [
        for (final r in roles)
          if (r.isSystem || mayGiveCustom) r,
      ],
      nameOf: (r) => bilingual(r.nameEn, r.nameAr, lang),
      kindName: (k) => t('roles.${k.value}', defaultValue: k.value),
    );
    final role = !account
        ? null
        : choices.where((c) => c.value == _role).firstOrNull ??
              [
                for (final k in _first)
                  for (final c in choices)
                    if (c.kind == k && !c.custom) c,
              ].firstOrNull ??
              choices.firstOrNull;

    // Accounts at every branch, or only at one's own: the server lets the
    // latter create one only with its branches named.
    final rule = role == null
        ? (ask: false, everywhere: false)
        : worksAtRule(
            role.kind,
            creatorEverywhere: authz.canEverywhere(Cap.staffUsersCreate),
          );
    final where = (ask: rule.ask || staff, everywhere: rule.everywhere);
    final branchIds =
        _branches ?? startingPlaces(role?.kind ?? UserRole.teller, places);
    // An existing account's number is where to start for the staff app.
    final phone = _phone ?? linked?.phone ?? '';
    // Made already by an earlier press: what it was made with can't change
    // here.
    final locked = _madeUser != null;
    final tillKind = role != null && isTillRole(role.kind);

    void save() => _save(
      uses: uses,
      role: role,
      branchIds: branchIds,
      where: where,
      rolePlaces: rule.ask,
      places: places,
      existing: userId,
      phone: phone.trim(),
    );

    Widget use(_Use u, String key, {bool fixed = false}) => _UseCard(
      key: ValueKey('use-${u.name}'),
      label: t('people.$key'),
      hint: t('people.${key}Hint'),
      value: uses.contains(u),
      enabled: !fixed && !(locked && (u == _Use.till || u == _Use.dashboard)),
      onChanged: (on) => _tick(uses, u, on),
    );
    final offered = [
      if (can.addAccount && pos && userId == null) use(_Use.till, 'useTill'),
      if (can.addAccount && userId == null) use(_Use.dashboard, 'useDashboard'),
      if (can.addStaff) use(_Use.staff, 'useStaff', fixed: userId != null),
      if (can.addStaff) use(_Use.app, 'useApp'),
    ];
    final wide = MediaQuery.sizeOf(context).width >= DashBreakpoints.sm;
    final perRow = wide ? 2 : 1;

    final waiting = !can.ready || (existing && linkableQ.awaitingFirst);
    return DashPageScope(
      branch: false,
      dates: false,
      child: DashRecordPage(
        back: DashBack(
          to: '/people',
          label: title,
          onBack: () => context.go(scopedLocation('/people', context.pageUri)),
        ),
        title: t(existing ? 'people.addToStaff' : 'people.add'),
        subtitle: existing ? linked?.name : t('people.addHint'),
        loading: waiting,
        error: waiting
            ? null
            : orgId == null
            ? t('users.pickOrg')
            : existing && linked == null
            ? linkableQ.hasError
                  ? orgErrorWords(linkableQ.error, t)
                  : t('people.alreadyStaff')
            : null,
        retrying: linkableQ.isLoading,
        onRetry: () => ref.invalidate(linkableUsersProvider),
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.xl,
            children: [
              DashFormSection(
                title: t('people.needs'),
                children: [
                  for (var i = 0; i < offered.length; i += perRow)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: Space.md,
                      children: [
                        for (var j = i; j < i + perRow; j++)
                          Expanded(
                            child: j < offered.length
                                ? offered[j]
                                : const SizedBox.shrink(),
                          ),
                      ],
                    ),
                  if (_tried && uses.isEmpty)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        t('people.tickOne'),
                        style: DashType.small.copyWith(
                          color: context.madarColors.errorText,
                        ),
                      ),
                    ),
                ],
              ),
              DashFormSection(
                title: t('people.who'),
                children: [
                  if (!existing && !can.accounts && linkable.isNotEmpty)
                    DashSelectField<String>(
                      key: const ValueKey('add-user'),
                      label: t('dawam.madarUser'),
                      value: _userId ?? '',
                      options: [
                        DashOption(value: '', label: t('people.someoneNew')),
                        for (final u in linkable)
                          DashOption(
                            value: u.userId,
                            label:
                                '${u.name} · '
                                '${t('roles.${u.role}', defaultValue: u.role)}',
                          ),
                      ],
                      onChanged: (id) => _set(() {
                        _userId = id.isEmpty ? null : id;
                        _ticked = {...uses, if (id.isNotEmpty) _Use.staff}
                          ..removeAll([
                            if (id.isNotEmpty) ...[_Use.till, _Use.dashboard],
                          ]);
                      }),
                    ),
                  FieldPair([
                    if (userId == null)
                      DashTextField(
                        key: const ValueKey('add-name'),
                        label: t('users.fullName'),
                        value: _name,
                        enabled: !locked,
                        validator: (v) => v.trim().isEmpty
                            ? t('common.requiredField')
                            : v.length > 120
                            ? t('common.atMostChars', args: {'n': 120})
                            : null,
                        onChanged: (v) => _set(() => _name = v),
                      ),
                    DashPhoneField(
                      key: const ValueKey('add-phone'),
                      label: t(app ? 'dawam.whatsapp' : 'people.phoneOptional'),
                      value: phone,
                      validator: (v) => phoneProblem(t, v, needed: app),
                      onChanged: (v) => _set(() => _phone = v),
                    ),
                  ]),
                ],
              ),
              if (role != null)
                DashFormSection(
                  title: t('people.roleSection'),
                  hint: role.kind == UserRole.production
                      ? t('access.productionHint')
                      : null,
                  children: [
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: DashMetrics.prose,
                        ),
                        child: DashSelectField<String>(
                          key: const ValueKey('add-role'),
                          label: t('users.role'),
                          value: role.value,
                          enabled: !locked,
                          description: till && !dashboard
                              ? t('people.rolesTillOnly')
                              : null,
                          options: [
                            for (final c in choices)
                              DashOption(value: c.value, label: c.name),
                          ],
                          onChanged: (v) => _set(() {
                            final now = choices.firstWhere((c) => c.value == v);
                            // To and from production is another set of places.
                            if ((now.kind == UserRole.production) !=
                                (role.kind == UserRole.production)) {
                              _branches = null;
                            }
                            _role = v;
                          }),
                        ),
                      ),
                    ),
                  ],
                ),
              if (where.ask)
                DashFormSection(
                  title: t('access.where'),
                  children: [
                    WorksAtField(
                      places: placesQ,
                      onRetry: () => ref.invalidate(branchesProvider),
                      everywhere: where.everywhere,
                      all: _worksAtAll,
                      onAll: (v) => _set(() => _worksAtAll = v),
                      value: branchIds,
                      onChanged: (v) => _set(() => _branches = v),
                    ),
                  ],
                ),
              if (account && !locked)
                DashFormSection(
                  title: t('people.signingIn'),
                  children: [
                    if (till)
                      PinField(
                        key: const ValueKey('add-pin'),
                        label: t(tillKind ? 'users.pin6' : 'users.pinOptional'),
                        value: _pin,
                        validator: (v) => v.isEmpty
                            ? (tillKind ? t('users.pinRequired') : null)
                            : pinPattern.hasMatch(v)
                            ? null
                            : t('users.pinError6'),
                        onChanged: (v) => _set(() => _pin = v),
                      ),
                    if (dashboard)
                      FieldPair([
                        DashTextField(
                          key: const ValueKey('add-email'),
                          label: t('auth.email'),
                          value: _email,
                          keyboardType: TextInputType.emailAddress,
                          textDirection: TextDirection.ltr,
                          autofillHints: const [],
                          validator: (v) => v.trim().isEmpty
                              ? t('users.emailRequired')
                              : emailPattern.hasMatch(v.trim())
                              ? null
                              : t('common.invalidEmail'),
                          onChanged: (v) => _set(() => _email = v),
                        ),
                        DashTextField(
                          key: const ValueKey('add-password'),
                          label: t('auth.password'),
                          value: _password,
                          obscure: true,
                          textDirection: TextDirection.ltr,
                          autofillHints: const [],
                          validator: (v) => v.isEmpty
                              ? t('users.passwordRequired')
                              : passwordLongEnough(v)
                              ? null
                              : t('users.passwordMin8'),
                          onChanged: (v) => _set(() => _password = v),
                        ),
                      ]),
                  ],
                ),
              if (staff)
                DashFormSection(
                  title: t('people.tabEmployment'),
                  children: [
                    FieldPair([
                      DashTextField(
                        key: const ValueKey('add-job'),
                        label: t('staff.jobTitle'),
                        placeholder: t('staff.jobTitlePlaceholder'),
                        value: _job,
                        validator: (v) => v.length > 120
                            ? t('common.atMostChars', args: {'n': 120})
                            : null,
                        onChanged: (v) => _set(() => _job = v),
                      ),
                      DashDateFormField(
                        key: const ValueKey('add-hired'),
                        label: t('staff.hireDate'),
                        value: dashParseYmd(_hired),
                        onChanged: (d) => _set(() => _hired = dashYmd(d)),
                        onCleared: () => _set(() => _hired = ''),
                      ),
                      DashSelectField<String>(
                        key: const ValueKey('add-gender'),
                        label: t('dawam.gender'),
                        value: _gender,
                        options: [
                          DashOption(value: '', label: t('dawam.notSet')),
                          DashOption(value: 'f', label: t('dawam.gender_f')),
                          DashOption(value: 'm', label: t('dawam.gender_m')),
                        ],
                        onChanged: (v) => _set(() => _gender = v),
                      ),
                    ]),
                    if (can.setPay)
                      DashFormField<String>(
                        value: _salary,
                        validator: (v) => salaryProblem(t, v),
                        builder: (context, invalid) => SalaryCalculator(
                          label: t('dawam.salaryEgp'),
                          monthly: _salary,
                          onMonthly: (v) => _set(() => _salary = v),
                          hireDate: _hired.isEmpty
                              ? dashYmd(context.dashFormats.today())
                              : _hired,
                          description: _salary.trim().isEmpty
                              ? t('dawam.salaryEmptyHint')
                              : null,
                        ),
                      )
                    else
                      Text(
                        t('dawam.salaryNoAccessHint'),
                        style: DashType.body.copyWith(
                          color: context.madarColors.textSecondary,
                        ),
                      ),
                  ],
                ),
              DashSaveBar(
                isNew: true,
                dirty: !_done && (_dirty || locked),
                busy: _busy,
                error: _failed,
                label: t(existing ? 'people.addToStaff' : 'people.add'),
                onSave: save,
                onDiscard: () => setState(() {
                  _ticked = null;
                  _userId = null;
                  _name = _pin = _email = _password = '';
                  _job = _hired = _gender = _salary = '';
                  _phone = _role = _madeUser = _failed = null;
                  _branches = null;
                  _worksAtAll = true;
                  _madeRole = _dirty = _tried = false;
                  _form.currentState?.reset();
                }),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One thing they may need: a tick with a line saying how they get in.
class _UseCard extends StatelessWidget {
  const _UseCard({
    required this.label,
    required this.hint,
    required this.value,
    required this.enabled,
    required this.onChanged,
    super.key,
  });
  final String label;
  final String hint;
  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return DashPressable(
      onTap: enabled ? () => onChanged(!value) : null,
      enabled: enabled,
      isButton: false,
      checked: value,
      pressScale: false,
      semanticLabel: '$label. $hint',
      excludeChildSemantics: true,
      builder: (context, s) => Container(
        padding: const EdgeInsetsDirectional.fromSTEB(
          0,
          Space.xs,
          Space.md,
          Space.md,
        ),
        decoration: BoxDecoration(
          color: value || s.highlighted ? c.hover : null,
          borderRadius: BorderRadius.circular(Radii.control),
          border: Border.all(
            color: value ? c.textPrimary.withValues(alpha: 0.4) : c.hairline,
          ),
        ),
        foregroundDecoration: dashFocusRing(
          context,
          s,
          BorderRadius.circular(Radii.control),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            IgnorePointer(
              child: DashCheckbox(
                value: value,
                enabled: enabled,
                semanticLabel: label,
                onChanged: (_) {},
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: Space.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                    ),
                    Text(
                      hint,
                      style: DashType.small.copyWith(color: c.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
