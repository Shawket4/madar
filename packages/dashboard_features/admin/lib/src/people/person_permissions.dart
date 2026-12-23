/// Single permissions of one person (the web's `person-permissions.tsx`): what
/// their roles give them, and allow or deny on top, everywhere or at one
/// branch, with a "Why?" for each. Each choice saves at once.
library;

import 'package:collection/collection.dart';
import 'package:dashboard_api/dashboard_api.dart'
    show
        Branch,
        CapabilityAccess,
        Explanation,
        ExplainStep,
        LimitsView,
        SetOverrideRequest,
        UserAccess,
        UserPublic;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../branches/branches_data.dart' show adminBranchesProvider;
import '../shared/capability_catalog.dart' show bilingual;
import '../shared/capability_groups.dart';
import '../shared/limits_button.dart';
import '../shared/org_errors.dart' show orgErrorWords;
import '../users/users_data.dart';

/// The "Where" select's All branches value.
const String _all = 'all';

class PersonPermissions extends ConsumerStatefulWidget {
  const PersonPermissions({required this.user, super.key});

  final UserPublic user;

  @override
  ConsumerState<PersonPermissions> createState() => _PersonPermissionsState();
}

class _PersonPermissionsState extends ConsumerState<PersonPermissions> {
  /// Where: null = All branches.
  String? _branch;

  /// Rides every change until edited (ADM-USR-058).
  String _reason = '';

  /// The capability whose change is in flight.
  String? _busy;

  /// Kept for after a call: the sheet may have closed while it ran.
  late final _bus = ref.read(realtimeBusProvider);

  UserAccessKey get _key => (id: widget.user.id, branchId: _branch);

  @override
  void initState() {
    super.initState();
    _bus;
  }

  /// `invalidateQueries`: asks again and waits for the answer. A failed
  /// refetch never fails the write that caused it (the web's never throws);
  /// the sheet keeps the last answer.
  Future<void> _refresh() async {
    _bus.invalidate(['/authz/users/${widget.user.id}']);
    if (!mounted) return;
    try {
      await ref.read(userAccessProvider(_key).future);
    } on Object {
      // The read shows its own state.
    }
  }

  Future<void> _write(
    CapabilityMeta meta,
    String effect, [
    LimitsView? limits,
  ]) async {
    final t = ref.read(tProvider);
    setState(() => _busy = meta.key);
    try {
      final reason = _reason.trim();
      await ref
          .read(apiProvider)
          .authz
          .setOverride(
            id: widget.user.id,
            body: SetOverrideRequest(
              capability: meta.key,
              effect: effect,
              branchId: _branch,
              reason: reason.isEmpty ? null : reason,
              limits: limits,
              explicitNulls: const {'branch_id', 'reason', 'limits'},
            ),
          );
      await _refresh();
    } on Object catch (e) {
      if (mounted) DashToast.error(context, orgErrorWords(e, t));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Widget _control(
    BuildContext context,
    CapabilityMeta meta,
    UserAccess access,
    Map<String, CapabilityAccess> byKey,
  ) {
    final t = ref.read(tProvider);
    final row = byKey[meta.key];
    if (row == null) return const SizedBox.shrink();
    final why = WhyButton(
      userId: widget.user.id,
      capability: meta.key,
      branchId: _branch,
    );
    if (row.source == 'core') {
      return Row(
        mainAxisSize: MainAxisSize.min,
        spacing: Space.sm,
        children: [const AlwaysOnBadge(), why],
      );
    }
    if (row.source == 'owner') {
      return Row(
        mainAxisSize: MainAxisSize.min,
        spacing: Space.sm,
        children: [
          Text(
            t('access.owner'),
            style: DashType.small.copyWith(
              color: context.madarColors.textSecondary,
            ),
          ),
          why,
        ],
      );
    }
    final disabled = !access.canEdit || !row.editable || _busy == meta.key;
    final inherited = row.fromRoles.isNotEmpty;
    return Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: Space.sm,
      runSpacing: Space.xs,
      children: [
        DashSegmentedControl<String>(
          key: ValueKey('effect-${meta.key}'),
          semanticLabel: meta.label(ref.read(localeProvider)),
          value: effectAt(row, _branch),
          enabled: !disabled,
          options: [
            DashOption(
              value: 'inherit',
              label: t(inherited ? 'access.inheritOn' : 'access.inheritOff'),
            ),
            DashOption(value: 'allow', label: t('access.allow')),
            DashOption(value: 'deny', label: t('access.deny')),
          ],
          onChanged: (v) {
            if (!disabled) _write(meta, v);
          },
        ),
        if (meta.limits.isNotEmpty && row.effective)
          LimitsButton(
            key: ValueKey('limits-${meta.key}'),
            meta: meta,
            value: row.limits,
            disabled: disabled,
            onSave: (l) => _write(meta, 'allow', l),
          ),
        why,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final orgId = widget.user.orgId;
    final branches = orgId == null
        ? const <Branch>[]
        : ref.watch(adminBranchesProvider(orgId)).value ?? const <Branch>[];
    final q = ref.watch(userAccessProvider(_key));
    final access = q.value;
    final ready = ref.watch(authzProvider.select((a) => a.ready));
    final wide = MediaQuery.sizeOf(context).width >= DashBreakpoints.sm;

    final Widget body;
    if (q.awaitingFirst) {
      body = Column(
        spacing: Space.sm,
        children: [
          for (var i = 0; i < 6; i++)
            const DashSkeleton(height: DashMetrics.control),
        ],
      );
    } else if (access == null) {
      // The web leaves the body empty; a failed read says so here (see the
      // divergence log).
      body = DashErrorState(
        framed: false,
        title: t('common.loadFailed'),
        message: orgErrorWords(q.error, t),
        retryLabel: t('common.retry'),
        retrying: q.isLoading,
        onRetry: () => ref.invalidate(userAccessProvider(_key)),
      );
    } else {
      final byKey = {for (final r in access.capabilities) r.capability: r};
      final where = DashSelectField<String>(
        key: const ValueKey('access-where'),
        label: t('access.where'),
        value: _branch ?? _all,
        options: [
          DashOption(value: _all, label: t('access.allBranches')),
          for (final b in branches) DashOption(value: b.id, label: b.name),
        ],
        onOptionIntent: (v) => ref.warm(
          userAccessProvider((
            id: widget.user.id,
            branchId: v == _all ? null : v,
          )),
        ),
        onChanged: (v) => setState(() => _branch = v == _all ? null : v),
      );
      final reason = DashTextField(
        key: const ValueKey('access-reason'),
        label: t('access.reason'),
        description: t('access.reasonHint'),
        value: _reason,
        maxLength: 200,
        onChanged: (v) => setState(() => _reason = v),
      );
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.md,
              children: [
                Expanded(child: where),
                Expanded(child: reason),
              ],
            )
          else ...[
            where,
            reason,
          ],
          if (ready)
            CapabilityGroupsList(
              stacked: !wide,
              control: (context, meta) =>
                  _control(context, meta, access, byKey),
            ),
        ],
      );
    }

    return Align(
      alignment: AlignmentDirectional.topStart,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: DashMetrics.pageReading),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.lg,
          children: [
            DashSectionHeader(
              title: t('people.permissions'),
              description:
                  '${t('access.personHint')} ${t('people.savesAtOnce')}',
            ),
            body,
          ],
        ),
      ),
    );
  }
}

/// "Why?": asks `/authz/explain` on every open and words the answer in the
/// viewer's language (ADM-USR-049, 057).
class WhyButton extends ConsumerStatefulWidget {
  const WhyButton({
    required this.userId,
    required this.capability,
    this.branchId,
    super.key,
  });

  final String userId;
  final String capability;
  final String? branchId;

  @override
  ConsumerState<WhyButton> createState() => _WhyButtonState();
}

class _WhyButtonState extends ConsumerState<WhyButton> {
  final _popover = DashPopoverController();
  Explanation? _data;
  bool _loading = false;

  @override
  void dispose() {
    _popover.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    final t = ref.read(tProvider);
    _popover.open();
    setState(() => _loading = true);
    try {
      final data = await ref
          .read(apiProvider)
          .authz
          .explain(
            userId: widget.userId,
            capability: widget.capability,
            branchId: widget.branchId,
          );
      if (mounted) setState(() => _data = data);
    } on Object catch (e) {
      if (mounted) DashToast.error(context, orgErrorWords(e, t));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _step(ExplainStep s, Translator t, String lang) {
    final name = s.roleName;
    final role = name == null
        ? ''
        : bilingual(name, s.roleNameAr ?? name, lang);
    return switch (s.kind) {
      'owner' => t('access.whyOwner'),
      'inactive' => t('access.whyInactive'),
      'core' => t('access.whyCore', args: {'role': role}),
      'assignment' when s.appliesHere == false => t(
        'access.whyNotHere',
        args: {'role': role},
      ),
      'assignment' => t(
        s.grants == true ? 'access.whyRoleGrants' : 'access.whyRoleNot',
        args: {'role': role},
      ),
      'override_allow' => t('access.whyAllow'),
      'override_deny' => t('access.whyDeny'),
      'protected' => t('access.whyProtected'),
      'limit' => t('access.whyLimit'),
      'ask_manager' => t('access.whyAsk'),
      'not_held' => t('access.whyNotHeld'),
      _ => s.kind,
    };
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final lang = ref.watch(localeProvider);
    final c = context.madarColors;
    return DashPopover(
      controller: _popover,
      align: DashPopoverAlign.end,
      width: DashMetrics.popover + Space.xxl,
      anchor: (context, _) => DashIconButton(
        icon: 'help-circle',
        semanticLabel: t('access.why'),
        onPressed: _open,
      ),
      content: (context, _) {
        final d = _data;
        return Padding(
          padding: const EdgeInsets.all(Space.md),
          child: _loading || d == null
              ? const DashSkeleton(height: Space.xxl * 2)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  spacing: Space.sm,
                  children: [
                    Text(
                      bilingual(d.labelEn, d.labelAr, lang),
                      style: DashType.bodyStrong.copyWith(color: c.textPrimary),
                    ),
                    Text(
                      t(
                        d.effective
                            ? 'access.resultAllowed'
                            : 'access.resultNotAllowed',
                      ),
                      style: DashType.smallMedium.copyWith(
                        color: c.textPrimary,
                      ),
                    ),
                    for (final s in d.steps)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: Space.xs,
                        children: [
                          Text(
                            '•',
                            style: DashType.small.copyWith(
                              color: c.textSecondary,
                            ),
                          ),
                          Expanded(
                            child: Text(
                              _step(s, t, lang),
                              style: DashType.small.copyWith(
                                color: c.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
        );
      },
    );
  }
}
