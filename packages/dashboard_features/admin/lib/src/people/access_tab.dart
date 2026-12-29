/// What someone may do with their account (the web's `access-tab.tsx`): their
/// role, where, and single permissions on top.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        AssignmentInput,
        Branch,
        RoleView,
        SetAssignmentsRequest,
        UpdateUserRequest,
        UserAccess,
        UserPublic,
        UserRole;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../branches/branches_data.dart' show adminBranchesProvider;
import '../shared/capability_catalog.dart' show bilingual;
import '../shared/org_errors.dart';
import '../users/users_data.dart';
import '../users/works_at.dart';
import 'people.dart';
import 'people_data.dart';
import 'person_bits.dart';
import 'person_permissions.dart';

class PersonAccessTab extends ConsumerWidget {
  const PersonAccessTab({required this.person, super.key});
  final Person person;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final can = ref.watch(peopleCanProvider);
    final me = ref.watch(currentSessionProvider.select((s) => s?.user.id));
    final account = person.account;
    if (account == null) {
      final hidden = person.employee?.userId != null;
      return DashEmptyState(
        icon: 'lock',
        title: t(hidden ? 'people.accountHidden' : 'people.noAccount'),
        description: t(
          hidden ? 'people.accountHiddenHint' : 'people.noAccountHint',
        ),
      );
    }
    // Someone's access is read by whoever may read permissions, and by
    // themselves.
    return can.access || me == account.id
        ? _FullAccess(account: account)
        : _RoleOnly(account: account);
  }
}

/// The roles this reader may give, by their real names, plus whatever the
/// person already holds.
List<RoleChoice> watchRoleChoices(WidgetRef ref, Set<String> held) {
  final t = ref.watch(tProvider);
  final lang = ref.watch(localeProvider);
  final can = ref.watch(peopleCanProvider);
  final roles = can.roles
      ? ref.watch(accessRolesProvider).value ?? const <RoleView>[]
      : const <RoleView>[];
  return roleChoicesOf(
    watchKindsOffered(ref, held),
    roles,
    nameOf: (r) => bilingual(r.nameEn, r.nameAr, lang),
    kindName: (k) => t('roles.${k.value}', defaultValue: k.value),
  );
}

List<UserRole> watchKindsOffered(
  WidgetRef ref, [
  Set<String> held = const {},
]) => kindsOffered(
  viewer: ref.watch(currentSessionProvider.select((s) => s?.user.role)),
  factory: ref.watch(orgModulesProvider).has(OrgModule.factory),
  waiters: planHasFeature(ref.watch(planFeaturesProvider), 'floor'),
  held: held,
);

// ── whoever manages accounts but not permissions: the built-in role alone ──

class _RoleOnly extends ConsumerStatefulWidget {
  const _RoleOnly({required this.account});
  final UserPublic account;

  @override
  ConsumerState<_RoleOnly> createState() => _RoleOnlyState();
}

class _RoleOnlyState extends ConsumerState<_RoleOnly> {
  UserRole? _picked;
  bool _busy = false;
  String? _failed;

  Future<void> _save(UserRole role) async {
    if (_busy) return;
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    setState(() {
      _busy = true;
      _failed = null;
    });
    try {
      await ref
          .read(apiProvider)
          .users
          .updateUser(
            id: widget.account.id,
            body: UpdateUserRequest(role: role),
          );
      invalidatePeople(bus);
      if (mounted) DashToast.success(context, t('people.accessSaved'));
    } on Object catch (e) {
      _failed = orgErrorWords(e, t);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final can = ref.watch(peopleCanProvider);
    final me = ref.watch(currentSessionProvider.select((s) => s?.user));
    final a = widget.account;
    final kind = _picked ?? a.role;
    final may =
        can.editAccount &&
        me?.id != a.id &&
        accountReach(viewerId: me?.id, viewerRole: me?.role, target: a).edit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DashFormSection(
          title: t('people.roleSection'),
          hint: may ? t('people.roleOnlyHint') : null,
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: DashMetrics.prose),
                child: DashSelectField<UserRole>(
                  key: const ValueKey('person-role'),
                  label: t('users.role'),
                  value: kind,
                  enabled: may,
                  options: [
                    for (final c in watchRoleChoices(ref, {a.role.value}))
                      if (!c.custom) DashOption(value: c.kind, label: c.name),
                  ],
                  onChanged: (v) => setState(() => _picked = v),
                ),
              ),
            ),
          ],
        ),
        DashSaveBar(
          dirty: kind != a.role,
          busy: _busy,
          error: _failed,
          onSave: () => _save(kind),
          onDiscard: () => setState(() {
            _picked = null;
            _failed = null;
          }),
        ),
      ],
    );
  }
}

// ── roles, where, and single permissions ──────────────────────────────────

class _FullAccess extends ConsumerWidget {
  const _FullAccess({required this.account});
  final UserPublic account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final read = userAccessProvider((id: account.id, branchId: null));
    final q = ref.watch(read);
    final access = q.value;
    if (access == null) {
      return q.hasError
          ? DashErrorState(
              message: orgErrorWords(q.error, t),
              retrying: q.isLoading,
              onRetry: () => ref.invalidate(read),
            )
          : const Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.lg,
              children: [
                DashSkeleton(height: 160, radius: Radii.card),
                DashSkeleton(height: 256, radius: Radii.card),
              ],
            );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xl,
      children: [
        if (!access.canEdit)
          QuietNote(
            key: const ValueKey('access-locked'),
            lockedReasonText(access.lockedReason, t),
            icon: 'lock',
          ),
        _RolesForm(account: account, access: access),
        PersonPermissions(user: account),
      ],
    );
  }
}

typedef _Line = ({String roleId, String kind, bool all, List<String> branches});

String _sign(List<_Line> lines) =>
    lines.map((l) => '${l.roleId}|${l.all}|${l.branches.join(',')}').join(';');

class _RolesForm extends ConsumerStatefulWidget {
  const _RolesForm({required this.account, required this.access});
  final UserPublic account;
  final UserAccess access;

  @override
  ConsumerState<_RolesForm> createState() => _RolesFormState();
}

class _RolesFormState extends ConsumerState<_RolesForm> {
  late List<_Line> _lines = _saved;

  /// What the last save sent, until its answer is read again.
  List<_Line>? _sent;
  bool _busy = false;
  bool _tried = false;
  String? _failed;

  List<_Line> get _saved => [
    for (final a in widget.access.assignments)
      (
        roleId: a.roleId,
        kind: a.kind,
        all: a.allBranches,
        branches: a.branchIds,
      ),
  ];

  @override
  void didUpdateWidget(_RolesForm old) {
    super.didUpdateWidget(old);
    // Saved here or by someone else: the form follows the server's answer.
    if (_sign([
          for (final a in old.access.assignments)
            (
              roleId: a.roleId,
              kind: a.kind,
              all: a.allBranches,
              branches: a.branchIds,
            ),
        ]) !=
        _sign(_saved)) {
      // What was changed while the save ran stays, still to be saved.
      if (_sent == null || identical(_lines, _sent)) _reset();
      _sent = null;
    }
  }

  void _reset() {
    _lines = _saved;
    _tried = false;
    _failed = null;
  }

  bool _missing(_Line l) => !l.all && l.branches.isEmpty;

  void _patch(int i, _Line l) => setState(() {
    _lines = [..._lines]..[i] = l;
    _failed = null;
  });

  Future<void> _save() async {
    if (_busy) return;
    final t = ref.read(tProvider);
    setState(() => _tried = true);
    if (_lines.any(_missing)) {
      setState(() => _failed = t('people.whereMissing'));
      return;
    }
    final bus = ref.read(realtimeBusProvider);
    final lines = _sent = _lines;
    setState(() {
      _busy = true;
      _failed = null;
    });
    try {
      await ref
          .read(apiProvider)
          .authz
          .setAssignments(
            id: widget.account.id,
            body: SetAssignmentsRequest(
              assignments: [
                for (final l in lines)
                  AssignmentInput(
                    roleId: l.roleId,
                    allBranches: l.all,
                    branchIds: l.all ? const [] : l.branches,
                  ),
              ],
            ),
          );
      invalidatePeople(bus);
      if (mounted) DashToast.success(context, t('people.accessSaved'));
    } on Object catch (e) {
      _sent = null;
      _failed = orgErrorWords(e, t);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final lang = ref.watch(localeProvider);
    final authz = ref.watch(authzProvider);
    final access = widget.access;
    final orgId = widget.account.orgId;
    final branchesQ = orgId == null
        ? const AsyncData<List<Branch>>([])
        : ref.watch(adminBranchesProvider(orgId));
    final places = branchesQ.whenData(
      (all) => [
        for (final b in all)
          if (b.isActive || _lines.any((l) => l.branches.contains(b.id))) b,
      ],
    );
    final choices = [
      for (final c in watchRoleChoices(ref, {
        for (final a in access.assignments) a.kind,
      }))
        if (c.roleId != null) c,
    ];
    final may = access.canEdit && authz.can(Cap.staffUsersEdit);
    // Someone who works at only some branches gives only those (the server
    // refuses more).
    final everywhere = authz.canEverywhere(Cap.staffUsersEdit);

    String nameOf(_Line l) {
      for (final c in choices) {
        if (c.roleId == l.roleId) return c.name;
      }
      for (final a in access.assignments) {
        if (a.roleId == l.roleId) {
          return bilingual(a.roleNameEn, a.roleNameAr, lang);
        }
      }
      return l.kind;
    }

    List<RoleChoice> free([_Line? l]) => [
      for (final c in choices)
        if (c.roleId == l?.roleId || !_lines.any((x) => x.roleId == c.roleId))
          c,
    ];
    _Line lineFor(RoleChoice c) {
      final owner = everywhereAlways(c.kind.value);
      return (
        roleId: c.roleId!,
        kind: c.kind.value,
        all: owner,
        branches: owner
            ? const []
            : startingPlaces(c.kind, places.value ?? const []),
      );
    }

    final spare = free();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DashFormSection(
          title: t('people.roleAndWhere'),
          hint: t('people.roleAndWhereHint'),
          children: [
            for (final (i, l) in _lines.indexed)
              _LineCard(
                key: ValueKey('role-line-$i'),
                role: DashSelectField<String>(
                  key: ValueKey('role-$i'),
                  label: t('users.role'),
                  value: l.roleId,
                  enabled: may,
                  options: [
                    if (!choices.any((c) => c.roleId == l.roleId))
                      DashOption(value: l.roleId, label: nameOf(l)),
                    for (final c in free(l))
                      DashOption(value: c.roleId!, label: c.name),
                  ],
                  onChanged: (id) {
                    final c = choices.where((c) => c.roleId == id).firstOrNull;
                    if (c == null) return;
                    // The same branches stay, except to and from an owner, who
                    // works everywhere.
                    _patch(
                      i,
                      everywhereAlways(c.kind.value) != everywhereAlways(l.kind)
                          ? lineFor(c)
                          : (
                              roleId: id,
                              kind: c.kind.value,
                              all: l.all,
                              branches: l.branches,
                            ),
                    );
                  },
                ),
                where: everywhereAlways(l.kind)
                    ? Text(
                        t('access.allBranches'),
                        style: DashType.body.copyWith(
                          color: context.madarColors.textSecondary,
                        ),
                      )
                    : WorksAtField(
                        places: places,
                        onRetry: () =>
                            ref.invalidate(adminBranchesProvider(orgId!)),
                        everywhere: everywhere || l.all,
                        all: l.all,
                        onAll: (all) => _patch(i, (
                          roleId: l.roleId,
                          kind: l.kind,
                          all: all,
                          branches: l.branches,
                        )),
                        value: l.branches,
                        onChanged: (ids) => _patch(i, (
                          roleId: l.roleId,
                          kind: l.kind,
                          all: l.all,
                          branches: ids,
                        )),
                        enabled: may,
                        errorText: _tried && _missing(l)
                            ? t('users.worksAtRequired')
                            : null,
                      ),
                remove: may && _lines.length > 1
                    ? DashIconButton(
                        icon: 'trash-2',
                        semanticLabel: t(
                          'people.removeRole',
                          args: {'role': nameOf(l)},
                        ),
                        color: context.madarColors.danger,
                        onPressed: () =>
                            setState(() => _lines = [..._lines]..removeAt(i)),
                      )
                    : null,
              ),
            if (may &&
                spare.isNotEmpty &&
                !_lines.any((l) => everywhereAlways(l.kind)))
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: DashButton(
                  key: const ValueKey('role-add'),
                  label: t(
                    _lines.isEmpty ? 'people.addFirstRole' : 'people.addRole',
                  ),
                  icon: 'plus',
                  variant: DashButtonVariant.outline,
                  size: DashButtonSize.compact,
                  onPressed: () => setState(
                    () => _lines = [
                      ..._lines,
                      lineFor(
                        spare
                                .where((c) => !everywhereAlways(c.kind.value))
                                .firstOrNull ??
                            spare.first,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        DashSaveBar(
          dirty: _sign(_lines) != _sign(_saved),
          busy: _busy,
          error: _failed,
          onSave: _save,
          onDiscard: () => setState(_reset),
        ),
      ],
    );
  }
}

/// One role and where it applies.
class _LineCard extends StatelessWidget {
  const _LineCard({
    required this.role,
    required this.where,
    this.remove,
    super.key,
  });
  final Widget role;
  final Widget where;
  final Widget? remove;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= DashBreakpoints.sm;
    return Container(
      padding: const EdgeInsets.all(Space.lg),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.control),
        border: Border.all(color: context.madarColors.hairline),
      ),
      child: wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.lg,
              children: [
                SizedBox(width: 256, child: role),
                Expanded(child: where),
                ?remove,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.lg,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  spacing: Space.sm,
                  children: [
                    Expanded(child: role),
                    ?remove,
                  ],
                ),
                where,
              ],
            ),
    );
  }
}
