/// Items › Categories (the web's `features/menu/categories-tab.tsx`): the
/// menu's categories in the till's order, and the combined ones under them.
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart'
    show Category, ReorderCategoriesRequest, UpdateCategoryRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../combined/combined_section.dart';
import '../shared/category_dialog.dart';
import '../shared/menu_providers.dart';
import '../shared/menu_queries.dart';
import '../shared/menu_text.dart';
import '../shared/sortable.dart';
import 'items_data.dart';
import 'items_widgets.dart';

/// A row's picture (`size-10`) and a drawing inside it (`size-6`).
const double _tile = 40;
const double _tileArt = 24;

/// A row while it loads (`h-14`).
const double _rowSkeleton = 56;

class CategoriesTab extends ConsumerStatefulWidget {
  const CategoriesTab({required this.orgId, required this.tabs, super.key});

  final String orgId;
  final DashTabs<MenuTab> tabs;

  @override
  ConsumerState<CategoriesTab> createState() => _CategoriesTabState();
}

class _CategoriesTabState extends ConsumerState<CategoriesTab>
    with DashRememberedState {
  String _q = '';

  @override
  String get memoryKey => 'menu.items.categories';

  @override
  Map<String, Object?> get rememberedValues => {'q': _q};

  @override
  void restoreRemembered(DashMemo m) => _q = m.getOr('q', '');

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final authz = ref.watch(authzProvider);
    final orgId = widget.orgId;
    final q = ref.watch(menuCategoriesProvider(orgId));
    final all = q.value ?? const <Category>[];
    final shown = searchRows(
      all,
      _q,
      (c) => '${c.name} ${translatedName(c.name, c.nameTranslations, t.lang)}',
    );
    final searching = _q.trim().isNotEmpty;

    final Widget list;
    if (q.failedFirst) {
      list = DashErrorState(
        message: errorMessage(q.error, t),
        onRetry: () => ref.invalidate(menuCategoriesProvider(orgId)),
        retrying: q.isLoading,
      );
    } else if (!q.hasValue) {
      list = Column(
        spacing: Space.sm,
        children: [
          for (var i = 0; i < 4; i++)
            const DashSkeleton(height: _rowSkeleton, radius: Radii.control),
        ],
      );
    } else if (shown.isEmpty) {
      list = DashEmptyState(
        icon: 'tag',
        title: t(searching ? 'common.noResults' : 'menu.noCategories'),
      );
    } else {
      list = CategoryList(
        orgId: orgId,
        categories: shown,
        // A search shows some of them, so it cannot say where one goes among
        // all.
        canMove: !searching && authz.canEverywhere(Cap.menuCategoriesEdit),
      );
    }

    return DashListPage(
      title: t('nav.items'),
      description: t('menu.categoriesSubtitle'),
      tabs: widget.tabs,
      primary: authz.canEverywhere(Cap.menuCategoriesCreate)
          ? DashButton(
              label: t('menu.newCategory'),
              icon: 'plus',
              onPressed: () => showCategoryDialog(context, orgId: orgId),
            )
          : null,
      search: DashSearch(
        value: _q,
        onChange: (v) => setState(() => _q = v),
        placeholder: t('menu.searchCategories'),
        debounce: null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.xxl,
        children: [
          list,
          if (authz.can(Cap.menuCategoriesRead)) CombinedSection(orgId: orgId),
        ],
      ),
    );
  }
}

/// The categories in the till's order. Optimistic: a move shows at once,
/// `PUT /categories/order` keeps it, and a refused one goes back with a toast.
class CategoryList extends ConsumerStatefulWidget {
  const CategoryList({
    required this.orgId,
    required this.categories,
    required this.canMove,
    super.key,
  });

  final String orgId;
  final List<Category> categories;
  final bool canMove;

  @override
  ConsumerState<CategoryList> createState() => _CategoryListState();
}

class _CategoryListState extends ConsumerState<CategoryList> {
  late List<Category> _order = widget.categories;
  bool _saving = false;

  /// The category whose switch is on its way.
  String? _switching;

  @override
  void didUpdateWidget(CategoryList old) {
    super.didUpdateWidget(old);
    // Follow the server's list, but not over a save of our own.
    if (!_saving) _order = widget.categories;
  }

  String _name(Category c) =>
      translatedName(c.name, c.nameTranslations, ref.read(localeProvider));

  /// Runs [write], refreshes the catalogue and says how it went; true when it
  /// was saved.
  Future<bool> _write(Future<void> Function() write) async {
    final t = ref.read(tProvider);
    final invalidate = ref.menuInvalidate;
    try {
      await write();
      invalidate.catalog();
      if (mounted) DashToast.success(context, t('common.savedChanges'));
      return true;
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
      return false;
    }
  }

  Future<void> _move(int from, int to) async {
    if (to < 0 || to >= _order.length) return;
    final next = [..._order];
    next.insert(to, next.removeAt(from));
    setState(() {
      _order = next;
      _saving = true;
    });
    final api = ref.read(apiProvider).menu;
    final ok = await _write(
      () => api.reorderCategories(
        body: ReorderCategoriesRequest(
          orgId: widget.orgId,
          orderedIds: [for (final c in next) c.id],
        ),
      ),
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (!ok) _order = widget.categories;
    });
  }

  Future<void> _setActive(Category c, bool on) async {
    final api = ref.read(apiProvider).menu;
    setState(() => _switching = c.id);
    await _write(
      () => api.updateCategory(
        id: c.id,
        body: UpdateCategoryRequest(isActive: on),
      ),
    );
    if (mounted) setState(() => _switching = null);
  }

  Future<void> _remove(Category c) async {
    final t = ref.read(tProvider);
    final ok = await dashConfirm(
      context,
      title: t('common.confirmDelete', args: {'name': _name(c)}),
      text: t('menu.deleteCategoryConsequence'),
      verb: t('common.delete'),
      danger: true,
    );
    if (!ok || !mounted) return;
    final api = ref.read(apiProvider).menu;
    await _write(() => api.deleteCategory(id: c.id));
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final authz = ref.watch(authzProvider);
    final canEdit = authz.canEverywhere(Cap.menuCategoriesEdit);
    final canDelete = authz.canEverywhere(Cap.menuCategoriesDelete);

    Widget row(int i, Category cat) {
      final name = _name(cat);
      void edit() =>
          showCategoryDialog(context, orgId: widget.orgId, category: cat);
      return MenuSortableRow(
        key: ValueKey('category-row-${cat.id}'),
        name: name,
        sortable: widget.canMove
            ? MenuSortable(index: i, count: _order.length, onMove: _move)
            : null,
        leading: CategoryImageTile(
          category: cat,
          size: _tile,
          artSize: _tileArt,
        ),
        body: MadarClippedText(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: DashType.bodyMedium.copyWith(color: c.textPrimary),
        ),
        trailing: DashSwitch(
          value: cat.isActive,
          enabled: canEdit && _switching != cat.id,
          semanticLabel: t('menu.categoryShownNamed', args: {'name': name}),
          onChanged: (on) => _setActive(cat, on),
        ),
        onOpen: canEdit ? edit : null,
        acts: [
          if (canEdit)
            DashAct(label: t('common.edit'), icon: 'pencil', run: edit),
          if (canDelete)
            DashAct(
              label: t('common.delete'),
              icon: 'trash-2',
              danger: true,
              run: () => unawaited(_remove(cat)),
            ),
        ],
      );
    }

    return MenuSortableList(
      onMove: _move,
      children: [for (final (i, cat) in _order.indexed) row(i, cat)],
    );
  }
}
