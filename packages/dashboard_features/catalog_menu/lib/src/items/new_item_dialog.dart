/// New item (the web's `new-item-dialog.tsx`): a name, a category and a price.
/// It makes the item (on sale, with that one price) and hands it to the full
/// editor, the only place where the rest of it is set: sizes, recipe, steps,
/// choices.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show ApiException, Category, CreateMenuItemRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/category_dialog.dart';
import '../shared/menu_bilingual_field.dart';
import '../shared/menu_providers.dart';
import '../shared/menu_queries.dart';
import '../shared/menu_text.dart';
import 'items_data.dart';
import 'items_widgets.dart';

/// Resolves with the new item's id, or null when cancelled. A new item starts
/// in [defaultCategoryId] (the category the list is filtered to).
Future<String?> showNewItemDialog(
  BuildContext context, {
  required String orgId,
  String? defaultCategoryId,
}) => DashDialog.show<String>(
  context,
  builder: (_) =>
      NewItemDialog(orgId: orgId, defaultCategoryId: defaultCategoryId),
);

class NewItemDialog extends ConsumerStatefulWidget {
  const NewItemDialog({required this.orgId, this.defaultCategoryId, super.key});

  final String orgId;
  final String? defaultCategoryId;

  @override
  ConsumerState<NewItemDialog> createState() => _NewItemDialogState();
}

class _NewItemDialogState extends ConsumerState<NewItemDialog> {
  /// One `client_ref` per new item across retries: a create whose answer never
  /// came is that item, never a second one (sweep T4).
  final _keys = AttemptKeys();
  String _name = '';
  String _nameAr = '';
  late String? _categoryId = widget.defaultCategoryId;
  String _price = '';
  bool _submitted = false;
  bool _busy = false;

  int? get _piastres => pastePricePiastres({'base_price': _price});

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _submitted = true);
    final name = _name.trim();
    final category = _categoryId;
    final price = _piastres;
    if (name.isEmpty || category == null || price == null) return;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).menu;
    final invalidate = ref.menuInvalidate;
    final startedAt = ref.read(clockProvider)();
    final ar = _nameAr.trim();
    setState(() => _busy = true);
    try {
      final item = await api.createMenuItem(
        body: CreateMenuItemRequest(
          orgId: widget.orgId,
          name: name,
          nameTranslations: ar.isEmpty ? null : {'ar': ar},
          categoryId: category,
          // The server gives the item one size holding this price.
          basePrice: price,
          clientRef: _keys.keyFor({
            'org': widget.orgId,
            'name': name,
            'ar': ar,
            'category': category,
            'price': price,
          }),
        ),
      );
      invalidate.catalog();
      if (mounted) Navigator.of(context).pop(item.id);
    } on Object catch (e) {
      if (!mounted) return;
      DashToast.error(context, errorMessage(e, t));
      final found = e is ApiException && e.code == saveUnconfirmedCode
          ? await _lost(e, startedAt, name: name, categoryId: category)
          : null;
      if (!mounted) return;
      setState(() => _busy = false);
      if (found == null) return;
      DashToast.success(context, t('shell.saveFoundSaved'));
      invalidate.catalog();
      Navigator.of(context).pop(found);
    }
  }

  /// After a create with no answer: once the page is read again, the item this
  /// attempt made (its name and category, created since it began) is it.
  Future<String?> _lost(
    ApiException e,
    DateTime startedAt, {
    required String name,
    required String categoryId,
  }) async {
    final saves = ref.read(unconfirmedSavesProvider);
    final api = ref.read(apiProvider).menu;
    if (!await saves.settled) return null;
    try {
      final since = startedAt.subtract(const Duration(minutes: 10));
      final made = [
        for (final i in await api.listMenuItems(
          orgId: widget.orgId,
          categoryId: categoryId,
        ))
          if (i.name == name &&
              i.categoryId == categoryId &&
              !i.createdAt.isBefore(since))
            i,
      ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      saves.forget(saveSignatureOf(e));
      return made.firstOrNull?.id;
    } on Object {
      return null;
    }
  }

  Future<void> _addCategory() async {
    final c = await showCategoryDialog(context, orgId: widget.orgId);
    if (c != null && mounted) setState(() => _categoryId = c.id);
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final canAdd = ref.watch(
      authzProvider.select((a) => a.canEverywhere(Cap.menuCategoriesCreate)),
    );
    final categories =
        ref.watch(menuCategoriesProvider(widget.orgId)).value ??
        const <Category>[];
    final required = t('common.requiredField');
    String? unless(bool ok, String words) => !_submitted || ok ? null : words;
    return DashDialog(
      title: t('menu.newItem'),
      description: t('menu.newItemDesc'),
      actions: DashDialogActions(
        label: t('menu.createItem'),
        busy: _busy,
        onSave: _save,
      ),
      children: [
        MenuBilingualField(
          label: t('common.name'),
          en: _name,
          ar: _nameAr,
          enError: unless(_name.trim().isNotEmpty, required),
          onEnChanged: (v) => setState(() => _name = v),
          onArChanged: (v) => setState(() => _nameAr = v),
          onSubmit: _save,
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: Space.sm,
          children: [
            Expanded(
              child: DashSelectField<String>(
                label: t('common.category'),
                options: [
                  for (final c in categories)
                    DashOption(
                      value: c.id,
                      label: translatedName(c.name, c.nameTranslations, t.lang),
                    ),
                ],
                value: _categoryId,
                placeholder: t('menu.selectCategory'),
                errorText: unless(_categoryId != null, required),
                onChanged: (v) => setState(() => _categoryId = v),
              ),
            ),
            if (canAdd)
              DashIconButton(
                icon: 'plus',
                semanticLabel: t('menu.newCategory'),
                variant: DashButtonVariant.outline,
                onPressed: _addCategory,
              ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: Space.xs,
          children: [
            MenuPriceField(
              label: '${t('common.price')} (${f.currencyLabel()})',
              value: _price,
              errorText: unless(
                _piastres != null,
                _price.trim().isEmpty ? required : t('menu.grid.priceInvalid'),
              ),
              onChanged: (v) => setState(() => _price = v),
              onSubmit: _save,
            ),
            const PriceTaxHint(),
          ],
        ),
      ],
    );
  }
}
