/// Offers › Staff drinks: the business's rule and the branches that differ,
/// with one Save (the web's `features/staff-pool/staff-drinks-tab.tsx`).
///
/// The pool belongs to the BRANCH for a business day, not to a person: a shop
/// gives out so many drinks and a human writes down who got one and why, so
/// there is nothing about people here. Going over is marked, never blocked. On
/// with no items is off, so it can't be saved that way.
///
/// `org.settings.edit` changes it; without it every control is disabled and
/// there is no Save.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../offers/offers_page.dart' show OffersFrame;
import '../shared/form_parts.dart';
import '../shared/menu_options.dart' show sellingBranchesProvider;
import 'eligible_items_control.dart';
import 'staff_rules.dart';

/// The skeleton cards' heights (`h-28`, `h-48`).
const double _skeletonTop = Space.xxl * 3.5;
const double _skeletonBottom = Space.xxl * 6;

/// The allowance box (`w-36`).
const double _allowanceWidth = 144;

class StaffDrinksTab extends ConsumerWidget {
  const StaffDrinksTab({required this.frame, super.key});

  final OffersFrame frame;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final org = ref.watch(orgIdProvider);
    final Widget body;
    if (org == null) {
      body = DashEmptyState(icon: 'cup-soda', title: t('discounts.pickOrg'));
    } else {
      final q = ref.watch(staffRulesProvider(org));
      final branches = ref.watch(branchesProvider);
      final failed = q.failedFirst
          ? q.error
          : (branches.failedFirst ? branches.error : null);
      if (failed != null) {
        body = DashErrorState(
          key: const ValueKey('spl-failed'),
          title: t('staffPool.loadFailed'),
          message: errorMessage(failed, t),
          onRetry: () {
            ref
              ..invalidate(staffRulesProvider(org))
              ..invalidate(branchesProvider);
          },
          retrying: q.isLoading || branches.isLoading,
        );
      } else if (q.value case final saved? when branches.hasValue) {
        body = _StaffRulesForm(key: ValueKey(org), orgId: org, saved: saved);
      } else {
        body = Semantics(
          key: const ValueKey('spl-loading'),
          label: t('common.loading'),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.md,
            children: [
              DashSkeleton(height: _skeletonTop, radius: Radii.card),
              DashSkeleton(height: _skeletonBottom, radius: Radii.card),
            ],
          ),
        );
      }
    }
    return DashListPage(
      title: frame.title,
      description: frame.description,
      tabs: frame.tabs,
      child: body,
    );
  }
}

class _StaffRulesForm extends ConsumerStatefulWidget {
  const _StaffRulesForm({required this.orgId, required this.saved, super.key});

  final String orgId;
  final SavedStaffRules saved;

  @override
  ConsumerState<_StaffRulesForm> createState() => _StaffRulesFormState();
}

class _StaffRulesFormState extends ConsumerState<_StaffRulesForm> {
  late StaffRules _v = StaffRules.from(widget.saved);

  /// Save was pressed: errors show, and follow each change after.
  bool _submitted = false;
  bool _saving = false;

  bool _dirtyAgainst(SavedStaffRules saved) {
    final w = staffRulesWrites(saved, _v);
    return w.put.isNotEmpty || w.clear.isNotEmpty;
  }

  @override
  void didUpdateWidget(_StaffRulesForm old) {
    super.didUpdateWidget(old);
    // What the server holds, unless somebody is in the middle of a change.
    if (!identical(old.saved, widget.saved) && !_dirtyAgainst(old.saved)) {
      _v = StaffRules.from(widget.saved);
    }
  }

  void _set(StaffRules next) => setState(() => _v = next);

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _submitted = true);
    if (!_v.valid) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) scrollToFirstInvalid(context);
      });
      return;
    }
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).staffPool;
    final container = ProviderScope.containerOf(context, listen: false);
    final provider = staffRulesProvider(widget.orgId);
    final sent = _v;
    final (:put, :clear) = staffRulesWrites(widget.saved, sent);
    setState(() => _saving = true);
    Object? failure;
    try {
      for (final p in put) {
        await api.putStaffPoolSettings(
          body: p.rule.toWire(orgId: widget.orgId, branchId: p.branchId),
        );
      }
      for (final id in clear) {
        await api.deleteStaffPoolSettings(branchId: id);
      }
    } on Object catch (e) {
      // The form stays as typed; what did save is read back, so Save sends
      // only the rest.
      failure = e;
    }
    try {
      final now = await container.refresh(provider.future);
      // What was changed while the save ran stays, still to be saved.
      if (mounted && failure == null && identical(_v, sent)) {
        _v = StaffRules.from(now);
      }
    } on Object {
      // The rows are written; the page says the read failed by itself.
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (failure == null) _submitted = false;
    });
    if (failure == null) {
      DashToast.success(context, t('staffPool.saved'));
    } else {
      DashToast.error(context, errorMessage(failure, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.orgSettingsEdit)),
    );
    final branches = ref.watch(sellingBranchesProvider);
    final v = _v;
    StaffRuleErrors errorsOf(StaffRule r) =>
        _submitted ? validateStaffRule(r) : (allowance: null, items: null);
    // One branch has nothing to differ from, unless it already does.
    final showBranches =
        branches.length > 1 ||
        branches.any((b) => v.branches.containsKey(b.id));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.lg,
      children: [
        if (!canEdit)
          Text(
            t('staffPool.readOnly'),
            key: const ValueKey('spl-ro'),
            style: DashType.body.copyWith(color: c.textSecondary),
          ),
        DashFormSection(
          title: t('staffPool.businessTitle'),
          hint: t('staffPool.settingsSubtitle'),
          children: [
            _RuleFields(
              key: const ValueKey('spl-business'),
              orgId: widget.orgId,
              value: v.business,
              onChanged: (r) => _set(_v.copyWith(business: r)),
              errors: errorsOf(v.business),
              enabled: canEdit,
            ),
            if (showBranches) ...[
              Divider(height: 1, thickness: 1, color: c.hairline),
              DashBranchExceptions<StaffRule>(
                branches: branches,
                value: v.branches,
                onChange: (next) => _set(_v.copyWith(branches: next)),
                initial: (_) => _v.business,
                enabled: canEdit,
                render: (rule, onChange, branch) => _RuleFields(
                  key: ValueKey('spl-${branch.id}'),
                  brief: true,
                  orgId: widget.orgId,
                  value: rule,
                  onChanged: onChange,
                  errors: errorsOf(rule),
                  enabled: canEdit,
                ),
              ),
            ],
          ],
        ),
        if (canEdit)
          DashSaveBar(
            dirty: _dirtyAgainst(widget.saved),
            busy: _saving,
            onSave: _save,
            onDiscard: () => setState(() {
              _v = StaffRules.from(widget.saved);
              _submitted = false;
            }),
            error: _submitted && !v.valid ? t('staffPool.fixErrors') : null,
          ),
      ],
    );
  }
}

/// One rule: on or off, how many a day, which items. The same fields for the
/// business and for a branch ([brief]: the explanations are said once, above).
class _RuleFields extends ConsumerWidget {
  const _RuleFields({
    required this.orgId,
    required this.value,
    required this.onChanged,
    required this.errors,
    required this.enabled,
    this.brief = false,
    super.key,
  });

  final String orgId;
  final StaffRule value;
  final ValueChanged<StaffRule> onChanged;
  final StaffRuleErrors errors;
  final bool enabled;
  final bool brief;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    String? hint(String key) => brief ? null : t(key);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: brief ? Space.md : Space.card,
      children: [
        SwitchLine(
          label: t('staffPool.enabled'),
          hint: hint('staffPool.enabledHint'),
          value: value.enabled,
          enabled: enabled,
          onChanged: (on) => onChanged(value.copyWith(enabled: on)),
        ),
        LabelledField(
          label: t('staffPool.allowance'),
          error: errors.allowance == null ? null : t(errors.allowance!),
          hint: hint('staffPool.allowanceHint'),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            heightFactor: 1,
            child: SizedBox(
              width: _allowanceWidth,
              child: DashTextInput(
                value: value.allowance,
                onChanged: (s) => onChanged(value.copyWith(allowance: s)),
                semanticLabel: t('staffPool.allowance'),
                keyboardType: TextInputType.number,
                inputFormatters: dashAmountInput,
                textDirection: TextDirection.ltr,
                mono: true,
                invalid: errors.allowance != null,
                enabled: enabled,
              ),
            ),
          ),
        ),
        LabelledField(
          label: t('staffPool.items'),
          error: errors.items == null ? null : t(errors.items!),
          // The server's rule and not a setting: said, not offered.
          hint: hint('staffPool.pricingRule'),
          child: EligibleItemsControl(
            orgId: orgId,
            value: value.itemIds,
            enabled: enabled,
            onChanged: (ids) => onChanged(value.copyWith(itemIds: ids)),
          ),
        ),
      ],
    );
  }
}
