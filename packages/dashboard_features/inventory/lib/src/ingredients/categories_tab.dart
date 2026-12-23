/// Ingredients ▸ Categories (web `categories-tab.tsx`): how ingredients are
/// grouped for counts and reports, and which groups are packaging.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        CreateIngredientCategoryRequest,
        IngredientCategory,
        UpdateIngredientCategoryRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import '../shared/page_parts.dart';

class CategoriesTab extends ConsumerStatefulWidget {
  const CategoriesTab({required this.orgId, required this.frame, super.key});

  final String orgId;
  final TabFrame frame;

  @override
  ConsumerState<CategoriesTab> createState() => _CategoriesTabState();
}

class _CategoriesTabState extends ConsumerState<CategoriesTab>
    with DashRememberedState {
  String _q = '';

  @override
  String get memoryKey => 'inventory.categories';

  @override
  Map<String, Object?> get rememberedValues => {'q': _q};

  @override
  void restoreRemembered(DashMemo m) => _q = m.string('q') ?? '';

  /// The switch answers at once; the list follows.
  ({String id, bool on})? _flipping;

  Future<void> _setPackaging(IngredientCategory c, bool on) async {
    final t = ref.read(tProvider);
    setState(() => _flipping = (id: c.id, on: on));
    try {
      await ref
          .read(apiProvider)
          .inventory
          .updateIngredientCategory(
            orgId: widget.orgId,
            id: c.id,
            body: UpdateIngredientCategoryRequest(isPackaging: on),
          );
      if (!mounted) return;
      invalidateInventory(ref);
      await ref
          .read(ingredientCategoriesProvider(widget.orgId).future)
          .then<void>((_) {}, onError: (_) {});
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    } finally {
      if (mounted) setState(() => _flipping = null);
    }
  }

  Future<void> _name([IngredientCategory? c]) => DashDialog.show<void>(
    context,
    size: DashDialogSize.sm,
    builder: (_) => CategoryNameDialog(orgId: widget.orgId, category: c),
  );

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final a = ref.watch(authzProvider);
    final canEdit = a.can(Cap.inventoryAdjust);
    final canDelete = a.can(Cap.inventoryItemsDelete);
    final async = ref.watch(ingredientCategoriesProvider(widget.orgId));
    final all = [...async.value ?? const <IngredientCategory>[]]
      ..sort((x, y) {
        final by = x.sortOrder.compareTo(y.sortOrder);
        return by != 0 ? by : x.name.compareTo(y.name);
      });
    final rows = [
      for (final x in all)
        if (matchesText(_q, [x.name])) x,
    ];
    final flipping = _flipping;

    return widget.frame(
      TabParts(
        primary: a.can(Cap.inventoryItemsCreate)
            ? DashButton(
                key: const ValueKey('category-new'),
                label: t('inventory.categories.new'),
                icon: 'plus',
                onPressed: _name,
              )
            : null,
        search: DashSearch(
          value: _q,
          debounce: null,
          onChange: (v) => setState(() => _q = v),
          placeholder: t('inventory.categories.search'),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: Space.md,
          children: [
            Text(
              t('inventory.categories.hint'),
              style: DashType.body.copyWith(color: c.textSecondary),
            ),
            DashDataTable<IngredientCategory>(
              key: const ValueKey('categories-table'),
              columns: [
                DashColumn(
                  id: 'name',
                  label: t('inventory.catalog.category'),
                  text: (x) => x.name,
                  cell: (context, x) => Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: Space.sm,
                    children: [
                      Flexible(
                        child: MadarClippedText(
                          x.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: dashTextDirectionOf(x.name),
                          style: DashType.bodyMedium.copyWith(
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                      if (x.slug == 'general')
                        DashBadge(t('inventory.settings.defaultCategory')),
                    ],
                  ),
                  phone: DashPhoneRole.title,
                  minWidth: Space.xxl * 6,
                ),
                DashColumn(
                  id: 'ingredient_count',
                  label: t('inventory.catalog.title'),
                  text: (x) => f.fmtNumber(x.ingredientCount),
                  sortValue: (x) => x.ingredientCount,
                  numeric: true,
                  minWidth: Space.xxl * 3,
                ),
                DashColumn(
                  id: 'packaging',
                  label: t('modeling.packaging.isPackaging'),
                  cell: (context, x) => DashSwitch(
                    key: ValueKey('category-packaging-${x.id}'),
                    value: flipping?.id == x.id ? flipping!.on : x.isPackaging,
                    enabled: canEdit && flipping?.id != x.id,
                    onChanged: (v) => _setPackaging(x, v),
                    semanticLabel: t(
                      'modeling.packaging.isPackagingAria',
                      args: {'name': x.name},
                    ),
                  ),
                  minWidth: Space.xxl * 3,
                ),
              ],
              rows: rows,
              rowKey: (x) => x.id,
              loading: async.awaitingFirst,
              errorMessage: async.errorText(t),
              onRetry: () =>
                  ref.invalidate(ingredientCategoriesProvider(widget.orgId)),
              retrying: async.isLoading,
              onRowTap: canEdit ? _name : null,
              rowActions: !canEdit && !canDelete
                  ? null
                  : (context, x) => DashRowMenu(
                      key: ValueKey('category-menu-${x.id}'),
                      name: x.name,
                      acts: [
                        if (canEdit)
                          DashAct(
                            label: t('inventory.categories.rename'),
                            icon: 'pencil',
                            run: () => _name(x),
                          ),
                        if (canDelete && x.slug != 'general')
                          DashAct(
                            label: t('common.delete'),
                            icon: 'trash-2',
                            danger: true,
                            run: () => DashDialog.show<void>(
                              context,
                              builder: (_) => DeleteCategoryDialog(
                                orgId: widget.orgId,
                                category: x,
                                others: [
                                  for (final o in all)
                                    if (o.id != x.id) o,
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
              empty: all.isEmpty
                  ? DashEmptyState(
                      icon: 'tags',
                      title: t('inventory.settings.noCategoriesHint'),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

/// New category, or Rename.
class CategoryNameDialog extends ConsumerStatefulWidget {
  const CategoryNameDialog({required this.orgId, this.category, super.key});

  final String orgId;
  final IngredientCategory? category;

  @override
  ConsumerState<CategoryNameDialog> createState() => _CategoryNameDialogState();
}

class _CategoryNameDialogState extends ConsumerState<CategoryNameDialog> {
  late String _name = widget.category?.name ?? '';
  bool _busy = false;

  Future<void> _save() async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).inventory;
    final bus = ref.read(realtimeBusProvider);
    final c = widget.category;
    setState(() => _busy = true);
    try {
      if (c != null) {
        await api.updateIngredientCategory(
          orgId: widget.orgId,
          id: c.id,
          body: UpdateIngredientCategoryRequest(name: _name.trim()),
        );
      } else {
        await api.createIngredientCategory(
          orgId: widget.orgId,
          body: CreateIngredientCategoryRequest(name: _name.trim()),
        );
      }
      bus.invalidate(inventoryPathFamilies);
      if (!mounted) return;
      DashToast.success(context, t('common.savedChanges'));
      Navigator.of(context).pop();
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = widget.category;
    return DashDialog(
      title: c == null
          ? t('inventory.categories.new')
          : t('inventory.categories.rename'),
      description: c?.name ?? t('inventory.settings.noCategoriesHint'),
      actions: DashDialogActions(
        busy: _busy,
        onSave: _name.trim().isEmpty ? null : _save,
      ),
      children: [
        DashTextField(
          key: const ValueKey('category-name'),
          label: t('inventory.catalog.newCategoryName'),
          value: _name,
          autofocus: true,
          onChanged: (v) => setState(() => _name = v),
        ),
      ],
    );
  }
}

/// A category in use is deleted by saying where its ingredients go.
class DeleteCategoryDialog extends ConsumerStatefulWidget {
  const DeleteCategoryDialog({
    required this.orgId,
    required this.category,
    required this.others,
    super.key,
  });

  final String orgId;
  final IngredientCategory category;
  final List<IngredientCategory> others;

  @override
  ConsumerState<DeleteCategoryDialog> createState() =>
      _DeleteCategoryDialogState();
}

class _DeleteCategoryDialogState extends ConsumerState<DeleteCategoryDialog> {
  String? _to;
  bool _busy = false;

  Future<void> _delete() async {
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    setState(() => _busy = true);
    try {
      await ref
          .read(apiProvider)
          .inventory
          .deleteIngredientCategory(
            orgId: widget.orgId,
            id: widget.category.id,
            reassignTo: _to,
          );
      bus.invalidate(inventoryPathFamilies);
      if (!mounted) return;
      DashToast.success(context, t('common.done'));
      Navigator.of(context).pop();
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = widget.category;
    final inUse = c.ingredientCount > 0;
    return DashDialog(
      title: t('inventory.settings.deleteCategory', args: {'name': c.name}),
      description: [
        inUse
            ? t(
                'inventory.settings.deleteCategoryReassign',
                count: c.ingredientCount,
              )
            : t('inventory.settings.deleteCategoryEmpty'),
        t('inventory.settings.deleteCategoryConsequence'),
      ].join(' '),
      actions: DashDialogActions(
        label: t('common.delete'),
        destructive: true,
        busy: _busy,
        onSave: inUse && _to == null ? null : _delete,
      ),
      children: [
        if (inUse)
          DashSelectField<String>(
            key: const ValueKey('category-move-to'),
            label: t('inventory.settings.moveTo'),
            placeholder: t('inventory.catalog.category'),
            options: [
              for (final o in widget.others)
                DashOption(value: o.id, label: o.name),
            ],
            value: _to,
            onChanged: (v) => setState(() => _to = v),
          ),
      ],
    );
  }
}
