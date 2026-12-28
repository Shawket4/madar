/// Menu › Items (the web's `features/menu/items-tab.tsx`): every item in the
/// menu's order, a picture card each. A card opens the full editor, the one
/// place an item is changed; the switches here save at once.
///
/// The list is the server's, paged; the category and recipe filters, the
/// search and the page come back with the page (`DashRememberedState`). With
/// one branch in the top bar a card also says whether that branch sells it.
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart'
    show
        BranchMenuOverride,
        Category,
        CreateMenuItemRequest,
        MenuItemWithCosts,
        PaginatedMenuItems,
        UpdateMenuItemRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart'
    show DashRoutePrefetch, publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../menu_import/foodics_import.dart' show foodicsImportAct;
import '../shared/menu_providers.dart';
import '../shared/menu_queries.dart';
import '../shared/menu_text.dart';
import 'items_data.dart';
import 'items_export.dart';
import 'items_providers.dart';
import 'items_widgets.dart';
import 'new_item_dialog.dart';
import 'paste_rows_dialog.dart';
import 'recipe_book.dart' show recipeBookMeta;
import 'recipe_book_export.dart';

/// The page an item opens: a combo its own page, anything else the editor.
String itemLocation({required String id, String? kind}) =>
    kind == 'combo' ? '/offers/combos/$id' : '/menu/items/$id';

/// The filters' floor (`min-w-36`).
const double _filterWidth = 144;

class ItemsTab extends ConsumerStatefulWidget {
  const ItemsTab({
    required this.orgId,
    required this.tabs,
    this.recipe,
    super.key,
  });

  final String orgId;
  final DashTabs<MenuTab> tabs;
  final RecipeFilter? recipe;

  @override
  ConsumerState<ItemsTab> createState() => _ItemsTabState();
}

class _ItemsTabState extends ConsumerState<ItemsTab> with DashRememberedState {
  /// One `client_ref` per pasted row across "Retry failed" (sweep T4): a
  /// row whose answer never came is not created twice.
  final _pasteKeys = AttemptKeys();

  String? _category;
  RecipeFilter _recipe = RecipeFilter.all;
  int _page = 0;
  String _q = '';
  bool _exporting = false;

  /// Items whose switch is on its way.
  final Set<String> _switching = {};

  /// The last page shown, kept on screen while the next loads.
  PaginatedMenuItems? _last;

  Translator get _t => ref.read(tProvider);

  bool get _filtered =>
      _q.isNotEmpty || _category != null || _recipe != RecipeFilter.all;

  @override
  String get memoryKey => 'menu.items';

  @override
  Map<String, Object?> get rememberedValues => {
    'category': _category,
    'recipe': _recipe.name,
    'page': _page,
    'q': _q,
  };

  @override
  void restoreRemembered(DashMemo m) {
    _category = m.string('category');
    _recipe = m.enumOr('recipe', RecipeFilter.values, RecipeFilter.all);
    _page = m.getOr('page', 0);
    _q = m.getOr('q', '');
    if (widget.recipe case final asked?) {
      _recipe = asked;
      _page = 0;
    }
  }

  void _filter(void Function() change) => setState(() {
    change();
    _page = 0;
  });

  CatalogQuery _query(bool canRecipes) => (
    orgId: widget.orgId,
    categoryId: _category,
    search: _q.isEmpty ? null : _q,
    hasRecipe: canRecipes ? hasRecipeParam(_recipe) : null,
    page: _page + 1,
  );

  /// [q] with another filter or page.
  static CatalogQuery _with(
    CatalogQuery q, {
    required String? categoryId,
    required bool? hasRecipe,
    int page = 1,
  }) => (
    orgId: q.orgId,
    categoryId: categoryId,
    search: q.search,
    hasRecipe: hasRecipe,
    page: page,
  );

  String _name(MenuItemWithCosts m) =>
      translatedName(m.name, m.nameTranslations, _t.lang);

  void _open(String to) {
    // Its Back returns here, with this page's filters (`DashListMemory`).
    ref.dashOpenedFrom(context, to);
    context.go(to);
  }

  // ── writes ────────────────────────────────────────────────────────────

  Future<void> _setActive(MenuItemWithCosts m, bool on) async {
    final t = _t;
    final api = ref.read(apiProvider).menu;
    final invalidate = ref.menuInvalidate;
    setState(() => _switching.add(m.id));
    try {
      await api.updateMenuItem(
        id: m.id,
        body: UpdateMenuItemRequest(isActive: on),
      );
      invalidate.catalog();
      if (mounted) DashToast.success(context, t('common.savedChanges'));
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    } finally {
      if (mounted) setState(() => _switching.remove(m.id));
    }
  }

  Future<void> _remove(MenuItemWithCosts m) async {
    final t = _t;
    final ok = await dashConfirm(
      context,
      title: t('common.confirmDelete', args: {'name': _name(m)}),
      text: t('menu.deleteItemConsequence'),
      verb: t('common.delete'),
      danger: true,
    );
    if (!ok || !mounted) return;
    final api = ref.read(apiProvider).menu;
    final invalidate = ref.menuInvalidate;
    try {
      await api.deleteMenuItem(id: m.id);
      invalidate.catalog();
      if (mounted) DashToast.success(context, t('common.savedChanges'));
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  Future<void> _duplicate(MenuItemWithCosts m) async {
    final t = _t;
    final invalidate = ref.menuInvalidate;
    try {
      final copy = await duplicateSwitchedOff(ref.read(apiProvider), m.id);
      invalidate.catalog();
      if (!mounted) return;
      DashToast.success(
        context,
        t('menu.grid.duplicated', args: {'name': _name(m)}),
      );
      _open(itemLocation(id: copy));
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  Future<void> _createFromPaste(
    List<Category> categories,
    List<Map<String, String>> rows,
  ) async {
    final t = _t;
    final api = ref.read(apiProvider).menu;
    final invalidate = ref.menuInvalidate;
    final made = <Object>[];
    final r = await runBulk(rows, (row) async {
      final categoryId = pasteCategoryId(row, categories);
      final price = pastePricePiastres(row);
      if (categoryId == null) throw StateError(row['category'] ?? '');
      if (price == null) throw StateError(row['base_price'] ?? '');
      final name = row['name'] ?? '';
      final desc = row['description'] ?? '';
      final act = {
        'org': widget.orgId,
        'name': name,
        'price': price,
        'category': categoryId,
        'description': desc,
      };
      await api.createMenuItem(
        body: CreateMenuItemRequest(
          orgId: widget.orgId,
          name: name,
          basePrice: price,
          categoryId: categoryId,
          description: desc.isEmpty ? null : desc,
          clientRef: _pasteKeys.keyFor(act),
          explicitNulls: const {'description'},
        ),
      );
      made.add(act);
    });
    // Only once the whole paste is done: the same row twice in it stays one
    // item.
    made.forEach(_pasteKeys.settle);
    invalidate.catalog();
    if (!mounted) return;
    if (r.failed.isEmpty) {
      DashToast.success(
        context,
        t('menu.grid.bulkCreated', args: {'count': r.ok.length}),
      );
      return;
    }
    DashToast.show(
      context,
      t(
        'menu.grid.bulkCreateFailed',
        args: {'ok': r.ok.length, 'failed': r.failed.length},
      ),
      kind: DashToastKind.error,
      actionLabel: t('menu.grid.retryFailed'),
      onAction: () => _createFromPaste(categories, r.failed),
    );
  }

  // ── export ────────────────────────────────────────────────────────────

  Future<void> _exportWith(Future<void> Function() run) async {
    setState(() => _exporting = true);
    try {
      await run();
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  /// The recipe files of the Export panel, and their words.
  static const _recipeFiles = [
    (RecipeExportKind.recipes, 'recipeBook.exportRecipes'),
    (RecipeExportKind.cards, 'recipeBook.exportCards'),
  ];

  Widget _exportButton(
    CatalogQuery query,
    List<Category> categories,
    int? total, {
    required bool canRecipes,
  }) {
    final t = _t;
    final category = categories.where((c) => c.id == _category).firstOrNull;
    return DashExportButton(
      loading: _exporting,
      // Every item under the list's filters: the server's count.
      rowCount: total,
      sheets: [
        DashExportSheet(t('nav.items')),
        DashExportSheet(t('menu.categories')),
        DashExportSheet(t('menu.optionsSheet')),
      ],
      onExport: (pick) => unawaited(
        _exportWith(
          () => exportMenu(
            context,
            ref,
            query: query,
            categories: categories,
            pick: pick,
          ),
        ),
      ),
      // Recipes are recipes.read (the plan ceiling included): the files are
      // offered only to those who may open a recipe.
      fileLabel: canRecipes ? t('recipeBook.menuFile') : null,
      more: [
        if (canRecipes)
          for (final (kind, key) in _recipeFiles)
            DashExportFile(
              key: kind.name,
              label: t(key),
              sheets: recipeBookSheetLabels(t),
              // The book follows the list's filters and is read whole.
              onExport: (pick) => unawaited(
                _exportWith(
                  () => exportRecipeBook(
                    context,
                    ref,
                    kind: kind,
                    query: query,
                    meta: recipeBookMeta(
                      t,
                      category: category == null
                          ? null
                          : translatedName(
                              category.name,
                              category.nameTranslations,
                              t.lang,
                            ),
                      search: _q,
                      recipe: _recipe,
                    ),
                    pick: pick,
                  ),
                ),
              ),
            ),
      ],
    );
  }

  // ── build ─────────────────────────────────────────────────────────────

  List<DashColumn<MenuItemWithCosts>> _columns(
    Translator t,
    DashFormat f,
    Map<String, String> categoryNames, {
    required bool canEdit,
    required bool canEditBranch,
    required String? branchId,
    required Map<String, BranchMenuOverride>? overrides,
  }) {
    String category(MenuItemWithCosts m) =>
        categoryNames[m.categoryId ?? ''] ?? '—';
    return [
      DashColumn(
        id: 'name',
        label: t('common.name'),
        text: _name,
        phone: DashPhoneRole.title,
        cell: (context, m) {
          final c = context.madarColors;
          return Wrap(
            spacing: Space.xs + DashMetrics.hair,
            runSpacing: DashMetrics.hair,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                _name(m),
                style: DashType.bodyStrong.copyWith(
                  color: m.isActive ? c.textPrimary : c.textSecondary,
                ),
              ),
              if (m.kind == 'combo') DashBadge(t('menu.comboBadge')),
            ],
          );
        },
      ),
      DashColumn(
        id: 'category',
        label: t('common.category'),
        text: category,
        card: DashCardRole.plain,
        cell: (context, m) => Wrap(
          spacing: Space.xs + DashMetrics.hair,
          runSpacing: DashMetrics.hair,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              category(m),
              style: DashType.small.copyWith(
                color: context.madarColors.textSecondary,
              ),
            ),
            if (cheapestSku(m.skuCosts) case final s?
                when s.cost != null && !s.costMissing)
              DashFoodCostChip(cost: s.cost!, price: s.price),
          ],
        ),
      ),
      DashColumn(
        // Read only: an item's price lives in its sizes, set in the editor.
        id: 'price',
        label: t('common.price'),
        text: (m) => itemPriceText(t, f, m),
        card: DashCardRole.plain,
        cell: (context, m) => ItemPrice(item: m),
      ),
      DashColumn(
        id: 'active',
        label: t('menu.onSale'),
        text: (m) => m.isActive ? t('menu.onSale') : t('menu.off'),
        card: DashCardRole.end,
        cell: (context, m) => Row(
          mainAxisSize: MainAxisSize.min,
          spacing: Space.xs,
          children: [
            if (!m.isActive)
              ExcludeSemantics(
                child: Text(
                  t('menu.off'),
                  style: DashType.small.copyWith(
                    color: context.madarColors.textSecondary,
                  ),
                ),
              ),
            DashSwitch(
              value: m.isActive,
              enabled: canEdit && !_switching.contains(m.id),
              semanticLabel: t('menu.onSaleNamed', args: {'name': _name(m)}),
              onChanged: (on) => _setActive(m, on),
            ),
          ],
        ),
      ),
      if (branchId != null)
        DashColumn(
          id: 'branch',
          label: t('menu.atBranch'),
          text: (m) => t('menu.atBranch'),
          card: DashCardRole.control,
          // Not read is not "no setting of its own", which shows as on sale.
          cell: (context, m) => overrides == null
              ? const Text('—')
              : ItemBranchSwitch(
                  key: ValueKey('branch-switch-${m.id}'),
                  branchId: branchId,
                  itemId: m.id,
                  itemName: _name(m),
                  row: overrides[m.id],
                  enabled: canEditBranch,
                ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final orgId = widget.orgId;
    final authz = ref.watch(authzProvider);
    final canEdit = authz.canEverywhere(Cap.menuItemsEdit);
    final canCreate = authz.canEverywhere(Cap.menuItemsCreate);
    final canDelete = authz.canEverywhere(Cap.menuItemsDelete);
    // "No recipe" is the onboarding worklist; it reads recipes.
    final canRecipes = authz.can(Cap.recipesRead);
    final branchId = ref.watch(scopeProvider.select((s) => s.branchId));
    // The export's logo: the org's public brand.
    ref.watch(publicBrandProvider);

    final categoriesQ = ref.watch(menuCategoriesProvider(orgId));
    final categories = categoriesQ.value ?? const <Category>[];
    // A remembered category that was deleted meanwhile falls back to "All".
    if (categoriesQ.hasValue &&
        dashStale(_category, categories.map((c) => c.id))) {
      _category = null;
      _page = 0;
      rememberNow();
    }
    final names = {
      for (final c in categories)
        c.id: translatedName(c.name, c.nameTranslations, t.lang),
    };
    final query = _query(canRecipes);
    final q = ref.watch(menuCatalogProvider(query));
    final catalog = q.value ?? (q.hasError ? null : _last);
    if (q.hasValue) _last = q.value;
    final overridesQ = branchId == null
        ? null
        : ref.watch(branchMenuOverridesProvider(branchId));
    final overrides = overridesQ?.value;
    // What the shop has, whatever the list is filtered to: an empty menu adds,
    // any other replaces.
    final whole = canCreate
        ? ref.watch(menuCatalogProvider(firstCatalogPage(orgId))).value
        : null;

    void warm({String? category, RecipeFilter? recipe}) => ref.warm(
      menuCatalogProvider(
        _with(
          query,
          categoryId: category,
          hasRecipe: recipe == null ? query.hasRecipe : hasRecipeParam(recipe),
        ),
      ),
    );

    return DashListPage(
      title: t('nav.items'),
      description: t('menu.itemsSubtitle'),
      tabs: widget.tabs,
      exportButton: _exportButton(
        query,
        categories,
        catalog?.total,
        canRecipes: canRecipes,
      ),
      primary: canCreate
          ? DashButton(
              label: t('menu.newItem'),
              icon: 'plus',
              onPressed: () async {
                final id = await showNewItemDialog(
                  context,
                  orgId: orgId,
                  defaultCategoryId: _category,
                );
                if (id != null && mounted) _open(itemLocation(id: id));
              },
              onIntent: () => ref.warm(menuCategoriesProvider(orgId)),
            )
          : null,
      more: [
        if (canCreate)
          DashAct(
            label: t('grid.pasteRows'),
            icon: 'clipboard-paste',
            run: () => showPasteRowsDialog(
              context,
              fields: [
                (key: 'name', header: t('common.name')),
                (
                  key: 'base_price',
                  header: '${t('common.price')} (${f.currencyLabel()})',
                ),
                (key: 'category', header: t('common.category')),
                (key: 'description', header: t('common.description')),
              ],
              validate: (row) {
                final key = pasteRowError(row, categories);
                return key == null ? null : t(key);
              },
              onPasteRows: (rows) => _createFromPaste(categories, rows),
            ),
          ),
        if (whole != null && categoriesQ.hasValue)
          ?foodicsImportAct(
            context,
            ref,
            orgId: orgId,
            categories: categories.length,
            items: whole.total,
          ),
      ],
      search: DashSearch(
        value: _q,
        onChange: (v) => _filter(() => _q = v.trim()),
        placeholder: t('menu.searchItems'),
      ),
      filters: [
        DashFilterSelect<String>(
          key: const ValueKey('filter-category'),
          label: t('common.category'),
          allLabel: t('menu.allCategories'),
          minWidth: _filterWidth,
          options: [
            for (final c in categories)
              DashOption(value: c.id, label: names[c.id]!),
          ],
          value: _category,
          onChanged: (v) => _filter(() => _category = v),
          onOptionIntent: (v) => warm(category: v),
        ),
        if (canRecipes)
          DashFilterSelect<RecipeFilter>(
            key: const ValueKey('filter-recipe'),
            label: t('menu.recipeFilter'),
            allLabel: t('menu.recipeAll'),
            minWidth: _filterWidth,
            options: [
              DashOption(
                value: RecipeFilter.missing,
                label: t('menu.recipeMissing'),
              ),
              DashOption(value: RecipeFilter.has, label: t('menu.recipeHas')),
            ],
            value: _recipe == RecipeFilter.all ? null : _recipe,
            onChanged: (v) => _filter(() => _recipe = v ?? RecipeFilter.all),
            onOptionIntent: (v) =>
                warm(category: _category, recipe: v ?? RecipeFilter.all),
          ),
        if (_filtered)
          DashButton(
            label: t('common.clearFilters'),
            icon: 'x',
            variant: DashButtonVariant.ghost,
            size: DashButtonSize.compact,
            onPressed: () => _filter(() {
              _q = '';
              _category = null;
              _recipe = RecipeFilter.all;
            }),
          ),
      ],
      // The switches for this branch could not be read; the list itself was.
      figures: overridesQ != null && overridesQ.failedFirst
          ? DashErrorState(
              message: errorMessage(overridesQ.error, t),
              onRetry: () =>
                  ref.invalidate(branchMenuOverridesProvider(branchId!)),
              retrying: overridesQ.isLoading,
            )
          : null,
      child: DashDataTable<MenuItemWithCosts>(
        columns: _columns(
          t,
          f,
          names,
          canEdit: canEdit,
          // "At this branch" is that branch's own row: the right held there
          // is enough.
          canEditBranch: authz.can(Cap.menuItemsEdit),
          branchId: branchId,
          overrides: overrides == null
              ? null
              : {for (final o in overrides) o.menuItemId: o},
        ),
        cards: DashCards(
          picture: (context, m) => DashCardPicture(
            icon: 'cup-soda',
            image: switch (menuCardImageUrl(m.image, m.imageUrl)) {
              final url? => NetworkImage(url),
              null => null,
            },
            dim: !m.isActive,
          ),
        ),
        rows: catalog?.data ?? const [],
        rowKey: (m) => m.id,
        loading: catalog == null && q.awaitingFirst,
        errorMessage: catalog == null && q.failedFirst
            ? errorMessage(q.error, t)
            : null,
        onRetry: () => ref.invalidate(menuCatalogProvider(query)),
        retrying: q.isLoading,
        onRowTap: (m) => _open(itemLocation(id: m.id, kind: m.kind)),
        // Pointing at a card warms the page it opens.
        onRowIntent: (m) =>
            ref.prefetchRoute(itemLocation(id: m.id, kind: m.kind)),
        rowTo: (m) => itemLocation(id: m.id, kind: m.kind),
        rowSemanticLabel: _name,
        rowActions: (context, m) => DashRowMenu(
          name: _name(m),
          acts: [
            DashAct(
              label: t(
                m.kind == 'combo'
                    ? 'menu.grid.comboEditor'
                    : 'menu.grid.fullEditor',
              ),
              icon: 'pencil',
              run: () => _open(itemLocation(id: m.id, kind: m.kind)),
            ),
            if (canEdit && m.kind != 'combo')
              DashAct(
                label: t('menu.grid.duplicate'),
                icon: 'copy',
                run: () => unawaited(_duplicate(m)),
              ),
            if (canDelete)
              DashAct(
                label: t('common.delete'),
                icon: 'trash-2',
                danger: true,
                run: () => unawaited(_remove(m)),
              ),
          ],
        ),
        pageIndex: _page,
        total: catalog?.total,
        onPageChanged: (p) => setState(() => _page = p),
        onPageIntent: (p) => ref.warm(
          menuCatalogProvider(
            _with(
              query,
              categoryId: query.categoryId,
              hasRecipe: query.hasRecipe,
              page: p + 1,
            ),
          ),
        ),
        empty: _filtered
            ? null
            : DashEmptyState(
                icon: 'utensils-crossed',
                title: t('menu.noItems'),
              ),
      ),
    );
  }
}
