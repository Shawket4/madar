/// Recipe setup › Packaging (the web's
/// `features/menu/recipe/packaging-tab.tsx`): cups, lids and straws added to
/// sizes by match. The most specific matching rule wins.
///
/// Saving or deleting a rule says how many sizes change, then changes them:
/// there is no second button to remember. How many is the server's own answer
/// (`?dry_run=true`). Reaching the whole menu is its own capability
/// (`menu.packaging_rules.apply`, the owner's by default); without it each size
/// follows when its item is next saved.
library;

import 'dart:async';
import 'dart:convert';

import 'package:dashboard_api/dashboard_api.dart'
    show ApiRequest, ApplyPackagingRulesResult, PackagingRuleOut;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/menu_providers.dart';
import '../shared/menu_queries.dart';
import '../shared/menu_text.dart';
import 'bases_providers.dart';
import 'bases_widgets.dart';
import 'recipe_setup_page.dart' show RecipeSetupTab;
import 'rule_dialog.dart';

class PackagingTab extends ConsumerStatefulWidget {
  const PackagingTab({required this.orgId, required this.tabs, super.key});

  final String orgId;
  final DashTabs<RecipeSetupTab> tabs;

  @override
  ConsumerState<PackagingTab> createState() => _PackagingTabState();
}

class _PackagingTabState extends ConsumerState<PackagingTab> {
  bool get _canApply =>
      ref.read(authzProvider).can(Cap.menuPackagingRulesApply);

  /// How many sizes this write would change, applied; null when the server
  /// can't say. Changes nothing.
  Future<int?> _reach(String method, String path, Object? body) async {
    try {
      final res = await ref
          .read(apiProvider)
          .transport
          .send(
            ApiRequest(
              method: method,
              path: path,
              query: const {
                'dry_run': ['true'],
              },
              body: body,
            ),
          );
      final json = jsonDecode(utf8.decode(res.bodyBytes));
      return ApplyPackagingRulesResult.fromJson(
        (json as Map).cast<String, Object?>(),
      ).sizesChanged;
    } on Object {
      return null;
    }
  }

  /// Says how many sizes the change reaches and asks; true = go on.
  Future<bool> _agreed(
    BuildContext context, {
    required String title,
    required String verb,
    required Future<int?> Function() reach,
    bool danger = false,
  }) async {
    final t = ref.read(tProvider);
    final canApply = _canApply;
    final count = canApply ? await reach() : null;
    if (!context.mounted) return false;
    if (count == 0 && !danger) return true;
    return dashConfirm(
      context,
      title: title,
      text: !canApply
          ? t('modeling.packaging.laterNote')
          : count == null
          ? t('modeling.packaging.reachUnknown')
          : t('modeling.packaging.reach', count: count),
      verb: verb,
      danger: danger,
    );
  }

  /// Puts the stored rules on every size. The rule is already saved, so a
  /// refusal here offers another try.
  Future<void> _reachTheMenu() async {
    final t = ref.read(tProvider);
    final invalidate = ref.menuInvalidate;
    try {
      final r = await ref.read(apiProvider).menu.applyRules();
      invalidate.catalog();
      if (!mounted) return;
      DashToast.success(
        context,
        [
          t('modeling.packaging.savedReach', count: r.sizesChanged),
          if (r.sizesWithManualPackaging > 0)
            t(
              'modeling.packaging.manualKept',
              count: r.sizesWithManualPackaging,
            ),
        ].join(' '),
      );
    } on Object catch (e) {
      if (!mounted) return;
      DashToast.show(
        context,
        t('modeling.packaging.notApplied', args: {'error': errorMessage(e, t)}),
        kind: DashToastKind.error,
        actionLabel: t('common.retry'),
        onAction: () => unawaited(_reachTheMenu()),
      );
    }
  }

  Future<void> _done() async {
    ref.menuInvalidate.paths(const [MenuPaths.packagingRules]);
    if (_canApply) return _reachTheMenu();
    DashToast.success(context, ref.read(tProvider)('common.savedChanges'));
  }

  /// Saves the dialog's rule; false = not agreed to, the dialog stays.
  Future<bool> _save(
    BuildContext dialog,
    PackagingRuleOut? rule,
    RuleBody body,
  ) async {
    final t = ref.read(tProvider);
    final ok = await _agreed(
      dialog,
      title: t('modeling.packaging.saveTitle'),
      verb: t('common.save'),
      reach: () => rule == null
          ? _reach('POST', MenuPaths.packagingRules, body.create.toJson())
          : _reach(
              'PATCH',
              '${MenuPaths.packagingRules}/${rule.id}',
              body.patch.toJson(),
            ),
    );
    if (!ok) return false;
    final api = ref.read(apiProvider).menu;
    if (rule == null) {
      await api.createRule(body: body.create);
    } else {
      await api.patchRule(id: rule.id, body: body.patch);
    }
    if (mounted) unawaited(_done());
    return true;
  }

  Future<void> _delete(PackagingRuleOut r) async {
    final t = ref.read(tProvider);
    final ok = await _agreed(
      context,
      title: t('modeling.packaging.deleteTitle', args: {'name': r.name}),
      verb: t('common.delete'),
      reach: () =>
          _reach('DELETE', '${MenuPaths.packagingRules}/${r.id}', null),
      danger: true,
    );
    if (!ok || !mounted) return;
    try {
      await ref.read(apiProvider).menu.deleteRule(id: r.id);
      if (mounted) await _done();
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final orgId = widget.orgId;
    final canEdit = ref.watch(
      authzProvider.select((a) => a.canEverywhere(Cap.menuItemsEdit)),
    );
    // What the dialog's ingredient picker reads, with the page.
    ref.watch(ingredientCatalogProvider(orgId));
    final options = watchRuleOptions(ref, orgId, t);
    final provider = packagingRulesProvider(orgId);
    final q = ref.watch(provider);
    void edit(PackagingRuleOut? r) => unawaited(
      showRuleDialog(context, orgId: orgId, rule: r, onSave: _save),
    );
    String matches(PackagingRuleOut r) {
      String? named(List<DashOption<String>> from, String? id) => id == null
          ? null
          : from.where((o) => o.value == id).firstOrNull?.label ?? '—';
      final parts = [
        ?named(options.items, r.matchItemId),
        ?named(options.categories, r.matchCategoryId),
        if (r.matchSizeLabel case final s? when s.isNotEmpty)
          sizeLabelText(s, t('recipes.oneSize')),
      ];
      return parts.isEmpty
          ? t('modeling.packaging.matchAll')
          : parts.join(' · ');
    }

    String adds(PackagingRuleOut r) => r.lines.isEmpty
        ? '—'
        : [
            for (final l in r.lines)
              '${l.ingredientName} '
                  '${f.fmtNumber(typedNumber(l.usableQuantity))} '
                  '${unitWord(t, l.unit)}',
          ].join(' · ');

    return DashListPage(
      title: t('modeling.setup.title'),
      description: t('modeling.packaging.subtitle'),
      tabs: widget.tabs,
      primary: canEdit
          ? DashButton(
              label: t('modeling.packaging.new'),
              icon: 'plus',
              onPressed: () => edit(null),
            )
          : null,
      child: DashDataTable<PackagingRuleOut>(
        columns: [
          DashColumn(
            id: 'name',
            label: t('common.name'),
            text: (r) => r.name,
            phone: DashPhoneRole.title,
            flex: 2,
            cell: (context, r) =>
                NameWithState(name: r.name, active: r.isActive),
          ),
          DashColumn(
            id: 'match',
            label: t('modeling.packaging.for'),
            text: matches,
            flex: 2,
          ),
          DashColumn(
            id: 'adds',
            label: t('modeling.packaging.adds'),
            text: adds,
            flex: 3,
            cell: (context, r) => Text(
              adds(r),
              style: DashType.body.copyWith(
                color: context.madarColors.textSecondary,
              ),
            ),
          ),
        ],
        rows: q.value ?? const [],
        rowKey: (r) => r.id,
        loading: q.awaitingFirst,
        errorMessage: q.failedFirst ? errorMessage(q.error, t) : null,
        onRetry: () => ref.invalidate(provider),
        retrying: q.isLoading,
        onRowTap: canEdit ? edit : null,
        rowSemanticLabel: (r) => r.name,
        rowActions: canEdit
            ? (context, r) => DashRowMenu(
                name: r.name,
                acts: [
                  DashAct(
                    label: t('common.edit'),
                    icon: 'pencil',
                    run: () => edit(r),
                  ),
                  DashAct(
                    label: t('common.delete'),
                    icon: 'trash-2',
                    danger: true,
                    run: () => unawaited(_delete(r)),
                  ),
                ],
              )
            : null,
        empty: DashEmptyState(
          icon: 'package',
          title: t('modeling.packaging.empty'),
          description: t('modeling.packaging.emptyHint'),
        ),
      ),
    );
  }
}
