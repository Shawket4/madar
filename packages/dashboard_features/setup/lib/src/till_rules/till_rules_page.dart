/// `/settings/till-rules` (web `features/settings/till-rules/
/// till-rules-pane.tsx`): how every till behaves, in one form with one Save.
/// Each rule is the business's, with the branches that differ under it; order
/// tracking, the opening float and old bills are per branch (the server keeps
/// no business value for them).
///
/// The owner saves the business's rules (`org.settings.edit`); whoever may
/// edit branches (`branches.edit`) saves a branch's own. They get in without
/// `org.settings.read` too (this page is the only home of those settings): the
/// business's rules are then what a branch that follows them ends up with.
library;

import 'package:dashboard_api/dashboard_api.dart' hide Column;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/rule_choice.dart';
import '../shared/ruled_list.dart';
import '../shared/setup_note.dart';
import 'rules.dart';
import 'till_rules_data.dart';

class TillRulesPage extends ConsumerWidget {
  const TillRulesPage({super.key});

  static const String path = '/settings/till-rules';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final authz = ref.watch(authzProvider);
    final title = t('nav.settingsTillRules');
    if (!authz.ready && authz.error != null) return const AuthzLoadError();
    if (authz.ready && !opensTillRules(authz)) {
      return Restricted(title: title, who: t('servePick.noAccess'));
    }
    return DashPageScope(
      branch: false,
      dates: false,
      child: DashListPage(
        title: title,
        description: t('nav.settingsTillRulesDesc'),
        child: authz.ready ? _content(ref, t, authz) : const _Loading(),
      ),
    );
  }

  Widget _content(WidgetRef ref, Translator t, Authz authz) {
    final orgId = ref.watch(orgIdProvider);
    final readsOrg = readsBusinessRules(authz);
    final orgQ = ref.watch(currentOrgProvider);
    final branchesQ = ref.watch(branchesProvider);
    final (failed, again) = readsOrg && orgQ.failedFirst
        ? (orgQ, () => ref.invalidate(currentOrgProvider))
        : branchesQ.failedFirst
        ? (branchesQ, () => ref.invalidate(branchesProvider))
        : (null, null);
    if (failed != null) {
      return DashErrorState(
        key: const ValueKey('till-rules-failed'),
        title: t('servePick.loadError'),
        message: errorMessage(failed.error, t),
        retryLabel: t('common.retry'),
        retrying: failed.isLoading,
        onRetry: again,
      );
    }
    final branches = branchesQ.value;
    final org = readsOrg ? orgQ.value : null;
    if (orgId == null || branches == null || (readsOrg && org == null)) {
      return const _Loading();
    }
    return TillRulesForm(
      key: ValueKey(orgId),
      org: org,
      branches: tillBranches(branches),
      peopleOf: authz.can(Cap.staffUsersRead) ? orgId : null,
    );
  }
}

/// The skeleton's heights (the web's `h-56` and `h-40`).
const double _skeletonTall = Space.xxl * 7;
const double _skeletonShort = Space.xxl * 5;

class _Loading extends ConsumerWidget {
  const _Loading();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Semantics(
    key: const ValueKey('till-rules-loading'),
    label: ref.watch(tProvider)('common.loading'),
    child: const Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        DashSkeleton(height: _skeletonTall, radius: Radii.card),
        DashSkeleton(height: _skeletonShort, radius: Radii.card),
        DashSkeleton(height: _skeletonShort, radius: Radii.card),
      ],
    ),
  );
}

class TillRulesForm extends ConsumerStatefulWidget {
  const TillRulesForm({
    required this.org,
    required this.branches,
    required this.peopleOf,
    super.key,
  });

  /// Null = this person may not read the business, only its branches.
  final Org? org;
  final List<Branch> branches;

  /// The org whose people are listed; null = this person may not read them.
  final String? peopleOf;

  @override
  ConsumerState<TillRulesForm> createState() => _TillRulesFormState();
}

class _TillRulesFormState extends ConsumerState<TillRulesForm> {
  TillRuleEdits _edits = const TillRuleEdits();
  bool _busy = false;

  /// Branches whose float box holds text that is no amount: Save is refused,
  /// never sent as "no float". [_resets] puts the boxes back on Discard.
  final Set<String> _unreadFloats = {};
  int _resets = 0;

  void _setOrg(TillRule rule, Object? value) =>
      setState(() => _edits = _edits.withOrg(rule, value));

  void _setBranch(String id, TillRule rule, Object? value) =>
      setState(() => _edits = _edits.withBranch(id, rule, value));

  /// One Save, several requests: what went through is read back and so leaves
  /// the draft, and a refusal keeps only what is still to save.
  Future<void> _save(TillRulesSave save) async {
    final t = ref.read(tProvider);
    if (_unreadFloats.isNotEmpty || !_edits.readable) {
      DashToast.error(context, t('inputs.unreadable'));
      return;
    }
    final sent = _edits;
    final api = ref.read(apiProvider);
    final container = ProviderScope.containerOf(context, listen: false);
    final bus = ref.read(realtimeBusProvider);
    setState(() => _busy = true);
    String? at;
    Object? failure;
    try {
      if (save.org case final body?) {
        await api.orgs.updateOrg(id: widget.org!.id, body: body);
      }
      for (final b in save.branches) {
        at = b.name;
        await api.branches.patchBranch(id: b.id, body: b.patch);
      }
    } on Object catch (e) {
      failure = e;
    }
    bus.invalidate(const ['/branches']);
    container
      ..invalidate(currentOrgProvider)
      ..invalidate(branchesProvider);
    try {
      await container.read(currentOrgProvider.future);
      await container.read(branchesProvider.future);
    } on Object {
      // The page says so itself, with Retry.
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (failure == null) _edits = _edits.without(sent);
    });
    if (failure == null) {
      DashToast.success(context, t('common.saved'));
    } else {
      final why = errorMessage(failure, t);
      DashToast.error(context, at == null ? why : '$at: $why');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final authz = ref.watch(authzProvider);
    final features = ref.watch(planFeaturesProvider);
    final org = widget.org;
    final branches = widget.branches;
    final canEdit = org != null && authz.can(Cap.orgSettingsEdit);
    final canEditBranches = authz.can(Cap.branchesEdit);
    final save = saveOf(org, branches, _edits);
    final rules = org == null
        ? followedRules(branches)
        : {...orgRules(org), ..._edits.org};
    final own = {
      for (final b in branches)
        b.id: {...branchRules(b), ...?_edits.branches[b.id]},
    };
    final form = _Rules(
      t: t,
      branches: branches,
      rules: rules,
      own: own,
      canEdit: canEdit,
      canEditBranches: canEditBranches,
      onOrg: _setOrg,
      onBranch: _setBranch,
      onFloatUnread: (id, unread) => setState(() {
        if (unread) {
          _unreadFloats.add(id);
        } else {
          _unreadFloats.remove(id);
        }
      }),
    );
    final dawam =
        planHasFeature(features, 'dawam') &&
        ref.watch(orgModulesProvider).modules.contains(OrgModule.dawam);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xl,
      children: [
        if (!canEdit)
          SetupNote(
            key: const ValueKey('till-rules-ro'),
            canEditBranches && branches.isNotEmpty
                ? t('tillRules.readOnlyTop')
                : t('printing.readOnly'),
          ),
        form.serving(dawam: dawam),
        if (planHasFeature(features, 'kitchen')) form.chits(),
        form.closing(
          people: widget.peopleOf == null ? null : _People(widget.peopleOf!),
        ),
        form.orderFlow(),
        KeyedSubtree(key: ValueKey(_resets), child: form.drawer()),
        DashSaveBar(
          dirty: !save.isEmpty,
          busy: _busy,
          onSave: () => _save(save),
          onDiscard: () => setState(() {
            _edits = const TillRuleEdits();
            _unreadFloats.clear();
            _resets++;
          }),
        ),
      ],
    );
  }
}

/// The five cards, over one set of values.
class _Rules {
  const _Rules({
    required this.t,
    required this.branches,
    required this.rules,
    required this.own,
    required this.canEdit,
    required this.canEditBranches,
    required this.onOrg,
    required this.onBranch,
    required this.onFloatUnread,
  });

  final Translator t;
  final List<Branch> branches;

  /// The business's; a rule left out is one nobody here can tell.
  final TillRules rules;

  /// Each branch's own, by its id.
  final Map<String, TillRules> own;
  final bool canEdit;
  final bool canEditBranches;
  final void Function(TillRule rule, Object? value) onOrg;
  final void Function(String branch, TillRule rule, Object? value) onBranch;
  final void Function(String branch, bool unread) onFloatUnread;

  Widget serving({required bool dawam}) {
    const rule = TillRule.servePick;
    final value = rules[rule] as ServePick?;
    // At handover, and a branch that doesn't track orders: say which, since
    // nothing else would.
    final fallBack = [
      if (value == ServePick.atHandover)
        for (final b in branches)
          if (own[b.id]![rule] == null &&
              own[b.id]![TillRule.orderFlow] != true)
            b.name,
    ];
    return DashFormSection(
      key: const ValueKey('rules-serving'),
      title: t('servePick.title'),
      hint: t('tillRules.servingHint'),
      children: [
        _choice<ServePick>(rule, t('servePick.when'), ServePick.values),
        if (dawam && value != ServePick.off) RuleNote(t('servePick.dawam')),
        if (fallBack.isNotEmpty)
          RuleNote(
            key: const ValueKey('rules-flow-off'),
            warning: true,
            t(
              'tillRules.flowOffAt',
              args: {'branches': fallBack.join(t('common.listSeparator'))},
            ),
          ),
        ?_exceptions<ServePick>(
          rule,
          t('servePick.title'),
          ServePick.values,
          note: (own) =>
              (own[rule] ?? value) == ServePick.atHandover &&
                  own[TillRule.orderFlow] != true
              ? t('servePick.flowOff')
              : null,
        ),
      ],
    );
  }

  Widget chits() {
    const rule = TillRule.kitchenChits;
    return DashFormSection(
      key: const ValueKey('rules-chits'),
      title: t('printing.kitchenChits'),
      hint: t('printing.kitchenChitsHelp'),
      children: [
        _choice<KitchenChitPrint>(
          rule,
          t('printing.kitchenChits'),
          KitchenChitPrint.values,
        ),
        RuleNote(t('tillRules.chitsTill')),
        if (branchChitsKnown(branches))
          ?_exceptions<KitchenChitPrint>(
            rule,
            t('printing.kitchenChits'),
            KitchenChitPrint.values,
          ),
      ],
    );
  }

  Widget closing({Widget? people}) {
    const rule = TillRule.closeReport;
    return DashFormSection(
      key: const ValueKey('rules-closing'),
      title: t('tillClose.title'),
      hint: t('tillClose.paneDesc'),
      children: [
        _choice<TillCloseReport>(
          rule,
          t('tillClose.title'),
          TillCloseReport.values,
        ),
        RuleNote(t('tillClose.versionNote')),
        ?_exceptions<TillCloseReport>(
          rule,
          t('tillClose.title'),
          TillCloseReport.values,
        ),
        ?people,
      ],
    );
  }

  Widget orderFlow() => DashFormSection(
    key: const ValueKey('rules-order-flow'),
    title: t('tillRules.orderFlow'),
    hint: t('tillRules.orderFlowHint'),
    children: [
      RuledList(children: [for (final b in branches) _flow(b, own[b.id]!)]),
    ],
  );

  Widget _flow(Branch b, TillRules own) => Column(
    key: ValueKey('flow-${b.id}'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: Space.md,
    children: [
      DashSwitchField(
        label: b.name,
        value: own[TillRule.orderFlow] == true,
        enabled: canEditBranches,
        onChanged: (v) {
          onBranch(b.id, TillRule.orderFlow, v);
          // The minutes box goes with the switch: one that could not be read
          // is as saved again.
          if (own[TillRule.lateMinutes] case final num n when !n.isFinite) {
            onBranch(b.id, TillRule.lateMinutes, b.orderFlowLateMinutes);
          }
        },
      ),
      if (own[TillRule.orderFlow] == true) ...[
        DashSwitchField(
          key: ValueKey('flow-qr-${b.id}'),
          label: t('tillRules.orderFlowQr'),
          description: t('tillRules.orderFlowQrHint'),
          value: own[TillRule.receiptQr] == true,
          enabled: canEditBranches,
          onChanged: (v) => onBranch(b.id, TillRule.receiptQr, v),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _fieldWidth),
            child: DashNumberField(
              key: ValueKey('flow-late-${b.id}'),
              label: t('tillRules.lateAfter'),
              value: (own[TillRule.lateMinutes] as num?)?.toDouble(),
              onChanged: (v) =>
                  onBranch(b.id, TillRule.lateMinutes, dashWhole(v)),
              allowEmpty: true,
              emptyLabel: '${lateMinutesRange.fallback}',
              min: lateMinutesRange.min.toDouble(),
              max: lateMinutesRange.max.toDouble(),
              decimals: 0,
              suffix: t('tillRules.minutes'),
              enabled: canEditBranches,
            ),
          ),
        ),
      ],
    ],
  );

  Widget drawer() => DashFormSection(
    key: const ValueKey('rules-drawer'),
    title: t('tillRules.drawer'),
    hint: t('tillRules.drawerHint'),
    children: [
      RuledList(children: [for (final b in branches) _drawer(b, own[b.id]!)]),
    ],
  );

  Widget _drawer(Branch b, TillRules own) => Builder(
    key: ValueKey('drawer-${b.id}'),
    builder: (context) {
      final name = Text(
        b.name,
        style: DashType.bodyMedium.copyWith(
          color: context.madarColors.textPrimary,
        ),
      );
      final float = DashMoneyField(
        key: ValueKey('float-${b.id}'),
        label: t('tillRules.float'),
        value: own[TillRule.openingFloat] as int?,
        onChanged: (v) => onBranch(b.id, TillRule.openingFloat, v),
        onUnreadable: (unread) => onFloatUnread(b.id, unread),
        allowEmpty: true,
        emptyLabel: t('tillRules.noFloat'),
        enabled: canEditBranches,
      );
      final old = DashNumberField(
        key: ValueKey('old-bills-${b.id}'),
        label: t('tillRules.oldBills'),
        value: (own[TillRule.oldBillHours]! as num).toDouble(),
        onChanged: (v) => onBranch(
          b.id,
          TillRule.oldBillHours,
          dashWhole(v) ?? oldBillHoursRange.fallback,
        ),
        min: oldBillHoursRange.min.toDouble(),
        max: oldBillHoursRange.max.toDouble(),
        decimals: 0,
        suffix: t('tillRules.hours'),
        enabled: canEditBranches,
      );
      // Three across where the card has room for them; a settings pane beside
      // its rail on a tablet does not.
      final row = LayoutBuilder(
        builder: (context, box) => box.maxWidth < _drawerFieldWidth * 3
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.md,
                children: [name, float, old],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Space.md,
                children: [
                  Expanded(child: name),
                  SizedBox(width: _drawerFieldWidth, child: float),
                  SizedBox(width: _drawerFieldWidth, child: old),
                ],
              ),
      );
      return Semantics(
        container: true,
        explicitChildNodes: true,
        label: b.name,
        child: row,
      );
    },
  );

  Widget _choice<T extends Object>(
    TillRule rule,
    String label,
    List<T> values,
  ) {
    final value = rules[rule] as T?;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xs,
      children: [
        RuleChoice<T>(
          key: ValueKey('choice-${rule.wire}'),
          label: label,
          value: value,
          enabled: canEdit,
          options: [
            for (final v in values)
              DashOption(value: v, label: _name(v), hint: _hint(v)),
          ],
          onChanged: (v) => onOrg(rule, v),
        ),
        if (value == null) RuleNote(t('tillRules.ruleNotShown')),
      ],
    );
  }

  /// "Branches that differ" for a rule a branch may keep for itself. Null: one
  /// branch with nothing of its own, for who can change the business's: the
  /// business's rule IS the branch's.
  Widget? _exceptions<T extends Object>(
    TillRule rule,
    String label,
    List<T> values, {
    String? Function(TillRules own)? note,
  }) {
    if (canEdit &&
        branches.length < 2 &&
        !branches.any((b) => own[b.id]![rule] != null)) {
      return null;
    }
    return DashBranchExceptions<T>(
      key: ValueKey('differ-${rule.wire}'),
      branches: [for (final b in branches) DashBranch(id: b.id, name: b.name)],
      value: {for (final b in branches) b.id: ?(own[b.id]![rule] as T?)},
      enabled: canEditBranches,
      initial: (_) => values.firstWhere(
        (v) => v != rules[rule],
        orElse: () => values.first,
      ),
      onChange: (next) {
        for (final b in branches) {
          if (next[b.id] != own[b.id]![rule]) onBranch(b.id, rule, next[b.id]);
        }
      },
      render: (value, onChange, b) {
        final words = note?.call(own[b.id]!);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: Space.xs,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _fieldWidth),
              child: DashSelect<T>(
                key: ValueKey('differ-${rule.wire}-${b.id}'),
                semanticLabel: '$label: ${b.name}',
                value: value,
                enabled: canEditBranches,
                options: [
                  for (final v in values) DashOption(value: v, label: _name(v)),
                ],
                onChanged: onChange,
              ),
            ),
            if (words != null) RuleNote(words, warning: true),
          ],
        );
      },
    );
  }

  String _name(Object v) => switch (v) {
    ServePick.off => t('servePick.off'),
    ServePick.atCharge => t('servePick.atCharge'),
    ServePick.atHandover => t('servePick.atHandover'),
    KitchenChitPrint.autoAfterReceipt => t('printing.auto'),
    KitchenChitPrint.onTap => t('printing.onTap'),
    TillCloseReport.show => t('tillClose.show'),
    TillCloseReport.hide => t('tillClose.hide'),
    _ => '',
  };

  String? _hint(Object v) => switch (v) {
    ServePick.off => t('servePick.offHint'),
    ServePick.atCharge => t('servePick.atChargeHint'),
    ServePick.atHandover => t('servePick.atHandoverHint'),
    TillCloseReport.show => t('tillClose.outcomeShow'),
    TillCloseReport.hide => t('tillClose.outcomeHide'),
    _ => null,
  };
}

/// A branch's own value (the web's `sm:w-64`), and a drawer field (`11rem`).
const double _fieldWidth = 256;
const double _drawerFieldWidth = 176;

/// The people whose own closing report wins over the branch and the business.
/// They change it on their own page.
class _People extends ConsumerWidget {
  const _People(this.orgId);

  final String orgId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final q = ref.watch(tillUsersProvider(orgId));
    if (q.failedFirst) {
      return DashErrorState(
        message: errorMessage(q.error, t),
        retryLabel: t('common.retry'),
        retrying: q.isLoading,
        onRetry: () => ref.invalidate(tillUsersProvider(orgId)),
        framed: false,
      );
    }
    final people = [
      for (final u in q.value ?? const <UserPublic>[])
        if (u.isActive && u.tillCloseReport != null) u,
    ];
    if (people.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const ValueKey('till-close-people'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.sm,
      children: [
        Text(
          t('tillRules.peopleOwn'),
          style: DashType.bodyStrong.copyWith(color: c.textPrimary),
        ),
        RuleNote(t('tillRules.peopleOwnHint')),
        RuledList(
          padding: const EdgeInsets.symmetric(
            horizontal: Space.lg,
            vertical: Space.sm,
          ),
          children: [
            for (final u in people)
              Row(
                spacing: Space.md,
                children: [
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: DashButton(
                        label: u.name,
                        variant: DashButtonVariant.link,
                        size: DashButtonSize.compact,
                        to: '/people/${u.id}',
                        onPressed: () => context.go('/people/${u.id}'),
                      ),
                    ),
                  ),
                  Text(
                    t(
                      u.tillCloseReport == TillCloseReport.hide
                          ? 'tillClose.hide'
                          : 'tillClose.show',
                    ),
                    style: DashType.body.copyWith(color: c.textSecondary),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}
