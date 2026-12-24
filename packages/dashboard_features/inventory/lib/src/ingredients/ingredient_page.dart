/// `/inventory/ingredients/:ingredientId` (web `ingredient-page.tsx`): one
/// ingredient. Its form, its stock at the branch in the top bar, and what
/// uses it, each on its tab (`?tab=`).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        Branch,
        CreateStocktakeRequest,
        IngredientUsageRef,
        OrgIngredient,
        StockMovement;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/archive.dart';
import '../shared/inventory_data.dart';
import '../shared/inventory_labels.dart';
import '../shared/inventory_lib.dart';
import '../shared/on_hand.dart';
import '../shared/page_parts.dart';
import '../waste/waste_dialog.dart';
import 'archive_dialog.dart';
import 'ingredient_form.dart';
import 'ingredient_usage.dart';
import 'ingredients_data.dart';

/// "Count this item": join the branch's open count, or start a one-item
/// count, then open Stock counts. Whether one is open is asked now, never
/// guessed from a list still loading.
Future<void> countIngredient(
  BuildContext context,
  WidgetRef ref, {
  required String branchId,
  required String ingredientId,
}) async {
  final t = ref.read(tProvider);
  final bus = ref.read(realtimeBusProvider);
  final api = ref.read(apiProvider).stocktakes;
  try {
    final counts = await api.listStocktakes(branchId: branchId);
    if (!counts.any((s) => isOpenStocktake(s.status))) {
      await api.createStocktake(
        branchId: branchId,
        body: CreateStocktakeRequest(
          orgIngredientIds: [ingredientId],
          explicitNulls: const {'note', 'category_id'},
        ),
      );
      bus.invalidate(inventoryPathFamilies);
    }
    if (context.mounted) {
      GoRouter.of(context).go(context.scopedTo('/inventory/counts'));
    }
  } on Object catch (e) {
    if (context.mounted) DashToast.error(context, errorMessage(e, t));
  }
}

class IngredientPage extends ConsumerStatefulWidget {
  const IngredientPage({required this.ingredientId, super.key});

  final String ingredientId;

  @override
  ConsumerState<IngredientPage> createState() => _IngredientPageState();
}

class _IngredientPageState extends ConsumerState<IngredientPage> {
  bool _counting = false;

  Future<void> _count(String branchId) async {
    setState(() => _counting = true);
    await countIngredient(
      context,
      ref,
      branchId: branchId,
      ingredientId: widget.ingredientId,
    );
    if (mounted) setState(() => _counting = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final orgId = ref.watch(orgIdProvider) ?? '';
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final a = ref.watch(authzProvider);
    final canEdit = a.can(Cap.inventoryAdjust);
    final catalog = ref.watch(inventoryCatalogProvider(orgId));
    final item = catalog.value
        ?.where((c) => c.id == widget.ingredientId)
        .firstOrNull;
    final archived = item?.archivedAt != null;
    final tab = switch (context.pageParam('tab')) {
      final v? when v == 'stock' || v == 'used' => v,
      _ => 'details',
    };
    final supplier = item?.supplierName;

    return DashPageScope(
      branch: true,
      dates: false,
      child: DashRecordPage(
        back: recordBack(
          context,
          ref,
          path: ingredientPath(widget.ingredientId),
          fallback: '/inventory/ingredients',
          label: t('inventory.catalog.title'),
        ),
        title: item?.name ?? '',
        status: archived ? const ArchivedBadge() : null,
        subtitle: item == null
            ? null
            : [item.categoryName, ?supplier].join(' · '),
        primary:
            branchId != null && !archived && a.can(Cap.inventoryCountsCreate)
            ? DashButton(
                key: const ValueKey('ingredient-count'),
                label: t('inventory.catalog.countThisItem'),
                icon: 'clipboard-list',
                // The page's Save is its main button.
                variant: DashButtonVariant.outline,
                loading: _counting,
                onPressed: () => _count(branchId),
              )
            : null,
        more: [
          if (item != null) ...[
            if (branchId != null && a.can(Cap.inventoryWasteRecord))
              DashAct(
                label: t('inventory.waste.record'),
                icon: 'trash-2',
                run: () => showRecordWasteDialog(
                  context,
                  branchId: branchId,
                  presetIngredientId: item.id,
                ),
              ),
            if (canEdit && archived)
              DashAct(
                label: t('inventory.archive.unarchive'),
                icon: unarchiveGlyph,
                run: () => unarchiveIngredient(
                  context,
                  ref,
                  orgId: orgId,
                  id: item.id,
                  name: item.name,
                ),
              ),
            if (canEdit && !archived)
              DashAct(
                label: t('inventory.archive.action'),
                icon: archiveGlyph,
                run: () => showArchiveIngredientDialog(
                  context,
                  orgId: orgId,
                  item: item,
                ),
              ),
          ],
        ],
        tabs: DashTabs<String>(
          value: tab,
          onChange: (v) =>
              context.setPageParams({'tab': v == 'details' ? null : v}),
          items: [
            DashTab(value: 'details', label: t('common.details')),
            DashTab(value: 'stock', label: t('inventory.catalog.stockTab')),
            DashTab(value: 'used', label: t('inventory.catalog.usedIn')),
          ],
        ),
        loading: catalog.awaitingFirst,
        error: catalog.failedFirst
            ? catalog.error
            : catalog.hasValue && item == null
            ? t('inventory.catalog.notFound')
            : null,
        onRetry: () => ref.invalidate(inventoryCatalogProvider(orgId)),
        retrying: catalog.isLoading,
        child: item == null
            ? const SizedBox.shrink()
            : switch (tab) {
                'stock' when branchId != null => _StockTab(
                  item: item,
                  branchId: branchId,
                ),
                'stock' => _PlacesStock(orgId: orgId, item: item),
                'used' => _UsedIn(orgId: orgId, item: item),
                _ => _Details(
                  key: ValueKey(item.id),
                  orgId: orgId,
                  item: item,
                  canEdit: canEdit,
                ),
              },
      ),
    );
  }
}

/// One form, one Save. Until something is typed it follows what the server
/// says.
class _Details extends ConsumerStatefulWidget {
  const _Details({
    required this.orgId,
    required this.item,
    required this.canEdit,
    super.key,
  });

  final String orgId;
  final OrgIngredient item;
  final bool canEdit;

  @override
  ConsumerState<_Details> createState() => _DetailsState();
}

class _DetailsState extends ConsumerState<_Details> {
  late final _saver = IngredientSaver(widget.orgId);
  IngredientValues? _draft;
  bool _busy = false;
  String? _error;

  Future<void> _save(
    IngredientValues values,
    Map<String, LevelText> stored,
  ) async {
    final t = ref.read(tProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _saver.save(
        ref,
        context,
        values,
        item: widget.item,
        stored: stored,
      );
      if (!mounted) return;
      DashToast.success(context, t('common.savedChanges'));
      // What was saved shows until the catalog comes back with it.
      await ref
          .read(inventoryCatalogProvider(widget.orgId).future)
          .then<void>((_) {}, onError: (_) {});
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (_draft == values) _draft = null;
      });
    } on IngredientRefusal catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
      e.toast(context, ref, orgId: widget.orgId, name: values.name.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final branches = ref.watch(branchesProvider);
    final places = [
      for (final b in branches.value ?? const <Branch>[])
        if (b.isActive) b,
    ];
    final start = IngredientValues.of(widget.item);
    final values = _draft ?? start;
    final inUse = watchLevels(ref, widget.item.id, places);
    // Everything on the page is in the unit picked.
    final stored = (
      levels: levelsIn(inUse.levels, widget.item.unit, values.unit),
      loading: inUse.loading,
      error: inUse.error,
    );
    final dirty =
        _draft != null &&
        (!values.sameFields(start) ||
            values.changedLevels(stored.levels).isNotEmpty);
    void change(IngredientValues v) => setState(() => _draft = v);
    final levelsError = branches.failedFirst ? branches.error : stored.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xl,
      children: [
        DashFormSection(
          title: t('inventory.catalog.basics'),
          children: [
            IngredientBasics(
              orgId: widget.orgId,
              item: widget.item,
              values: values,
              onChange: change,
              enabled: widget.canEdit,
            ),
          ],
        ),
        DashFormSection(
          title: t('inventory.catalog.buying'),
          children: [
            IngredientBuying(
              orgId: widget.orgId,
              values: values,
              onChange: change,
              enabled: widget.canEdit,
            ),
          ],
        ),
        DashFormSection(
          title: t('inventory.catalog.reorderLevels'),
          hint: t('inventory.catalog.reorderLevelsHint'),
          children: [
            if (levelsError != null)
              DashErrorState(
                message: errorMessage(levelsError, t),
                onRetry: () {
                  ref.invalidate(branchesProvider);
                  for (final b in places) {
                    ref.invalidate(branchStockProvider(b.id));
                  }
                },
              )
            else if (branches.awaitingFirst || stored.loading)
              const DashSkeleton(height: Space.xxl * 4)
            else
              IngredientLevels(
                branches: places,
                values: values,
                stored: stored.levels,
                onChange: change,
                enabled: widget.canEdit,
              ),
          ],
        ),
        DashFormSection(
          title: t('inventory.catalog.recipeUse'),
          hint: t('inventory.catalog.recipeUseHint'),
          children: [
            IngredientRecipeUse(
              values: values,
              onChange: change,
              enabled: widget.canEdit,
            ),
          ],
        ),
        if (widget.canEdit)
          DashSaveBar(
            dirty: dirty,
            busy: _busy,
            error: _error,
            onSave: values.ready ? () => _save(values, stored.levels) : null,
            onDiscard: () => setState(() {
              _draft = null;
              _error = null;
            }),
          ),
      ],
    );
  }
}

/// On hand is the ledger's figure, read-only: the way to correct it is to
/// count the item.
class _StockTab extends ConsumerWidget {
  const _StockTab({required this.item, required this.branchId});

  final OrgIngredient item;
  final String branchId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final stock = ref.watch(branchStockProvider(branchId));
    if (stock.failedFirst) {
      return DashErrorState(
        message: errorMessage(stock.error, t),
        onRetry: () => ref.invalidate(branchStockProvider(branchId)),
        retrying: stock.isLoading,
      );
    }
    if (stock.awaitingFirst) {
      return const DashSkeleton(height: Space.xxl * 5, radius: Radii.card);
    }
    final row = stockByIngredient(stock.value)[item.id];
    final onHand = row?.onHand ?? 0;
    final below = isBelowZero(onHand);
    final counted = row?.lastCountedAt;
    final cost = ingredientCost(item, row);
    final muted = DashType.small.copyWith(color: c.textSecondary);
    return RecordColumns(
      sideFirst: true,
      main: [
        DashFormSection(
          title: t('inventory.stockHistory'),
          children: [_History(branchId: branchId, ingredientId: item.id)],
        ),
      ],
      side: [
        DashFormSection(
          title: t('inventory.catalog.onHand'),
          children: [
            Column(
              key: const ValueKey('ingredient-on-hand'),
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: Space.xs,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: dashFigure(f.fmtNumber(onHand)),
                        style: MadarType.numLg.copyWith(
                          fontWeight: FontWeight.w600,
                          color: below
                              ? OnHand.negativeColor(context)
                              : c.textPrimary,
                        ),
                      ),
                      TextSpan(
                        text: ' ${f.fmtUnit(item.unit)}',
                        style: DashType.body.copyWith(color: c.textSecondary),
                      ),
                    ],
                  ),
                ),
                if (below)
                  DashStatusPill(
                    label: t('inventory.catalog.belowZero'),
                    tone: DashTone.danger,
                    small: true,
                  ),
                Text(
                  counted != null
                      ? t(
                          'inventory.catalog.lastCounted',
                          args: {'when': dashFigure(f.fmtDateTime(counted))},
                        )
                      : t('inventory.catalog.neverCountedHint'),
                  style: muted,
                ),
              ],
            ),
            Text(
              '${t(cost.branchLabel ? 'inventory.catalog.branchCost' : 'inventory.catalog.standardCost')}: '
              '${dashFigure(f.fmtMoney(cost.cost))}',
              key: const ValueKey('ingredient-cost-line'),
              style: DashType.body.copyWith(color: c.textSecondary),
            ),
          ],
        ),
      ],
    );
  }
}

/// All branches: what each place holds.
class _PlacesStock extends ConsumerWidget {
  const _PlacesStock({required this.orgId, required this.item});

  final String orgId;
  final OrgIngredient item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final key = (orgId: orgId, id: item.id);
    final usage = ref.watch(ingredientUsageProvider(key));
    if (usage.failedFirst) {
      return DashErrorState(
        message: errorMessage(usage.error, t),
        onRetry: () => ref.invalidate(ingredientUsageProvider(key)),
        retrying: usage.isLoading,
      );
    }
    final data = usage.value;
    if (data == null) {
      return const DashSkeleton(height: Space.xxl * 5, radius: Radii.card);
    }
    if (data.stock.isEmpty) {
      return DashEmptyState(
        icon: 'boxes',
        title: t('inventory.catalog.noStockAnywhere'),
      );
    }
    return DashFormSection(
      title: t('inventory.catalog.onHand'),
      footer: DashPickBranch(
        compact: true,
        title: t('inventory.catalog.pickBranchForHistory'),
      ),
      children: [
        for (final s in data.stock)
          Row(
            key: ValueKey('ingredient-place-${s.branchId}'),
            spacing: Space.md,
            children: [
              Expanded(
                child: Text(
                  s.branchName,
                  style: DashType.body.copyWith(color: c.textPrimary),
                ),
              ),
              Text(
                dashFigure(qtyWithUnit(f, s.onHand, item.unit)),
                style: DashType.mono.copyWith(
                  color: isBelowZero(s.onHand)
                      ? OnHand.negativeColor(context)
                      : c.textPrimary,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _UsedIn extends ConsumerWidget {
  const _UsedIn({required this.orgId, required this.item});

  final String orgId;
  final OrgIngredient item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final key = (orgId: orgId, id: item.id);
    final usage = ref.watch(ingredientUsageProvider(key));
    final factory = ref.watch(factoryUsagesProvider(key));
    if (usage.failedFirst || factory.failedFirst) {
      return DashErrorState(
        message: errorMessage(usage.error ?? factory.error, t),
        onRetry: () {
          ref
            ..invalidate(ingredientUsageProvider(key))
            ..invalidate(factoryUsagesProvider(key));
        },
        retrying: usage.isLoading || factory.isLoading,
      );
    }
    if (usage.awaitingFirst || factory.awaitingFirst) {
      return const DashSkeleton(height: Space.xxl * 5, radius: Radii.card);
    }
    final usages = <IngredientUsageRef>[
      ...?usage.value?.usages,
      ...?factory.value,
    ];
    if (usages.isEmpty) {
      return DashEmptyState(
        key: const ValueKey('ingredient-used-nowhere'),
        icon: 'chef-hat',
        title: t('inventory.catalog.usedNowhere'),
        description: t('inventory.catalog.usedNowhereHint'),
      );
    }
    return DashFormSection(
      title: t('inventory.catalog.usedIn'),
      children: [UsageList(usages: usages, links: true)],
    );
  }
}

/// The latest 50 movements of the ingredient at the branch.
class _History extends ConsumerWidget {
  const _History({required this.branchId, required this.ingredientId});

  final String branchId;
  final String ingredientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final key = (branchId: branchId, ingredientId: ingredientId);
    final q = ref.watch(ingredientMovementsProvider(key));
    final rows = q.value ?? const <StockMovement>[];
    Widget body;
    if (q.awaitingFirst) {
      body = Column(
        key: const ValueKey('ingredient-history-loading'),
        spacing: Space.md,
        children: [
          for (var i = 0; i < 4; i++)
            const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: Space.xs + DashMetrics.hair,
                    children: [
                      DashSkeleton(width: Space.xxl * 3.5, height: Space.lg),
                      DashSkeleton(width: Space.xxl * 2.5, height: Space.md),
                    ],
                  ),
                ),
                DashSkeleton(width: Space.xxl * 2, height: Space.lg),
              ],
            ),
        ],
      );
    } else if (q.hasError && !q.retrying) {
      body = DashErrorState(
        key: const ValueKey('ingredient-history-error'),
        framed: false,
        retrying: q.isLoading,
        title: t('inventory.movements.loadFailed'),
        retryLabel: t('common.retry'),
        onRetry: () => ref.invalidate(ingredientMovementsProvider(key)),
      );
    } else if (rows.isEmpty) {
      body = Text(
        t('inventory.movements.noMovements'),
        key: const ValueKey('ingredient-history-empty'),
        style: DashType.body.copyWith(color: c.textSecondary),
      );
    } else {
      body = Column(
        key: const ValueKey('ingredient-history'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < rows.length; i++)
            _MovementRow(
              key: ValueKey('movement-${rows[i].id}'),
              m: rows[i],
              last: i == rows.length - 1,
            ),
        ],
      );
    }
    return body;
  }
}

class _MovementRow extends ConsumerWidget {
  const _MovementRow({required this.m, required this.last, super.key});

  final StockMovement m;
  final bool last;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final muted = DashType.small.copyWith(color: c.textSecondary);
    final tone = m.quantity < 0 ? DashTone.danger : DashTone.success;
    return Container(
      padding: const EdgeInsets.only(bottom: Space.sm),
      margin: EdgeInsets.only(bottom: last ? 0 : Space.sm),
      decoration: BoxDecoration(
        border: last ? null : Border(bottom: BorderSide(color: c.hairline)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Space.md,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  movementTypeLabel(t, m.movementType),
                  style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                ),
                Text(dashFigure(f.fmtDateTime(m.createdAt)), style: muted),
                if (m.note != null && m.note!.isNotEmpty)
                  Text(m.note!, style: muted),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                dashFigure(
                  f.withUnit(
                    f.fmtNumber(
                      m.quantity,
                      const NumberOptions(signDisplay: SignDisplay.exceptZero),
                    ),
                    m.unit,
                  ),
                ),
                key: ValueKey('movement-qty-${m.id}'),
                style: DashType.mono.copyWith(color: tone.foreground(c)),
              ),
              Text(
                dashFigure(f.fmtNumber(m.balanceAfter)),
                style: DashType.mono.copyWith(
                  color: c.textSecondary,
                  fontSize: DashType.small.fontSize,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
