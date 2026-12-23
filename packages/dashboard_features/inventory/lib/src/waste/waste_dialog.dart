/// Record waste (INV-WST-014…023, -031; web `waste-dialog.tsx`), by the same
/// rules as the till: an ingredient or a menu item (its recipe comes off
/// stock), and more than the books hold is allowed, because the food is
/// already in the bin. Opened from the Waste log, from Stock Today and from an
/// ingredient's page (that ingredient picked).
library;

import 'package:collection/collection.dart';
import 'package:dashboard_api/dashboard_api.dart'
    show MenuItem, RecordWasteRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/inventory_data.dart';
import '../shared/inventory_labels.dart';
import '../shared/inventory_lib.dart';
import '../shared/number_input.dart';
import '../shared/page_parts.dart';
import 'waste_data.dart';

/// Opens the dialog for [branchId] (with [presetIngredientId] picked); true
/// once the waste was recorded (inventory invalidated, toast shown).
Future<bool?> showRecordWasteDialog(
  BuildContext context, {
  required String branchId,
  String? presetIngredientId,
}) => DashDialog.show<bool>(
  context,
  builder: (_) => RecordWasteDialog(
    branchId: branchId,
    presetIngredientId: presetIngredientId,
  ),
);

class RecordWasteDialog extends ConsumerStatefulWidget {
  const RecordWasteDialog({
    required this.branchId,
    this.presetIngredientId,
    super.key,
  });

  final String branchId;
  final String? presetIngredientId;

  @override
  ConsumerState<RecordWasteDialog> createState() => _RecordWasteDialogState();
}

class _RecordWasteDialogState extends ConsumerState<RecordWasteDialog> {
  /// One `client_ref` per write-off across tries (sweep T4, CAT-U7): Save
  /// again after an answer that never came is never written off twice.
  final _keys = AttemptKeys();
  late String? _ingredientId = widget.presetIngredientId;

  /// Null: an ingredient; else a menu item, once one is picked.
  bool _menuItem = false;
  String? _itemId;
  String? _size;
  String _qty = '';
  String _reason = 'expired';
  String _note = '';
  bool _busy = false;

  Future<void> _submit(
    String subjectId,
    double quantity, {
    String? size,
    String? unit,
  }) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).inventory;
    // Captured now: inventory refreshes even if the dialog closes mid-save.
    final bus = ref.read(realtimeBusProvider);
    final note = _note.trim();
    setState(() => _busy = true);
    final act = {
      'branch': widget.branchId,
      'kind': _menuItem ? 'menu_item' : 'ingredient',
      'subject': subjectId,
      'size': size,
      'quantity': quantity,
      'reason': _reason,
      'note': note,
    };
    try {
      await api.recordWaste(
        body: RecordWasteRequest(
          id: _keys.keyFor(act),
          branchId: widget.branchId,
          subjectKind: _menuItem ? 'menu_item' : 'ingredient',
          subjectId: subjectId,
          sizeLabel: size,
          quantity: quantity,
          unit: unit,
          reason: _reason,
          note: note.isEmpty ? null : note,
        ),
      );
      _keys.settle(act);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      DashToast.error(context, errorMessage(e, t));
      return;
    }
    bus.invalidate(inventoryPathFamilies);
    if (!mounted) return;
    DashToast.success(context, t('inventory.waste.recorded'));
    Navigator.of(context).pop(true);
  }

  /// "Count it first" (INV-WST-015): Stock counts, the scope kept.
  void _countFirst() {
    final to = context.scopedTo('/inventory/counts');
    final router = GoRouter.of(context);
    Navigator.of(context).pop(false);
    router.go(to);
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final stock = ref.watch(branchStockProvider(widget.branchId));
    final rows = stock.value ?? const [];
    final selected = rows.firstWhereOrNull(
      (s) => s.orgIngredientId == _ingredientId,
    );
    final quantity = dashParseNumber(_qty);
    final below =
        selected != null && quantity != null && quantity > selected.onHand;
    final org = ref.watch(orgIdProvider);
    // An ingredient's own page already says what is wasted.
    final canMenu =
        widget.presetIngredientId == null &&
        org != null &&
        ref.watch(authzProvider.select((a) => a.can(Cap.menuItemsRead)));
    final menu = canMenu && _menuItem
        ? ref.watch(wasteMenuProvider(org))
        : null;
    final picked = _menuItem && _itemId != null
        ? ref.watch(wasteMenuItemProvider(_itemId!))
        : null;
    final sizes = [
      for (final x in picked?.value?.sizes ?? const [])
        if (x.isActive) x.label,
    ];
    final subject = _menuItem ? _itemId : _ingredientId;
    // A menu item is wasted whole: half a latte is one latte.
    final valid =
        subject != null &&
        quantity != null &&
        quantity > 0 &&
        (!_menuItem ||
            (quantity == quantity.roundToDouble() &&
                (picked?.hasValue ?? false) &&
                (sizes.length < 2 || _size != null)));
    final AsyncValue<Object?>? failing = _menuItem
        ? ((picked?.failedFirst ?? false) ? picked : menu)
        : stock;
    final failed = failing?.failedFirst ?? false;
    final nothingCounted =
        !_menuItem &&
        !failed &&
        !stock.awaitingFirst &&
        rows.every((s) => !s.hasActivity);

    Widget callout(DashTone tone, String text, Widget action) => Container(
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: Space.md,
        vertical: Space.xs,
      ),
      decoration: BoxDecoration(
        color: tone.wash(c),
        borderRadius: BorderRadius.circular(Radii.sm),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: Space.xs,
        children: [
          Text(text, style: DashType.small.copyWith(color: c.textPrimary)),
          action,
        ],
      ),
    );

    return DashDialog(
      title: t('inventory.waste.recordTitle'),
      description: t('inventory.waste.recordHint'),
      actions: DashDialogActions(
        label: t('inventory.waste.record'),
        busy: _busy,
        onSave: valid
            ? () => _submit(
                subject,
                quantity,
                size: _menuItem && sizes.length > 1 ? _size : null,
                unit: _menuItem ? null : selected?.unit,
              )
            : null,
      ),
      children: [
        if (canMenu)
          DashSegmentedControl<bool>(
            key: const ValueKey('waste-kind'),
            semanticLabel: t('inventory.waste.what'),
            expand: true,
            options: [
              DashOption(value: false, label: t('inventory.waste.ingredient')),
              DashOption(value: true, label: t('inventory.waste.item')),
            ],
            value: _menuItem,
            onChanged: (v) => setState(() => _menuItem = v),
          ),
        if (failed)
          DashErrorState(
            key: const ValueKey('waste-read-failed'),
            message: errorMessage(failing!.error, t),
            retrying: failing.isLoading,
            onRetry: () {
              if (!_menuItem) {
                ref.invalidate(branchStockProvider(widget.branchId));
              } else if (picked?.failedFirst ?? false) {
                ref.invalidate(wasteMenuItemProvider(_itemId!));
              } else {
                ref.invalidate(wasteMenuProvider(org!));
              }
            },
          )
        else if (nothingCounted)
          callout(
            DashTone.info,
            t('inventory.waste.countFirstHint'),
            DashButton(
              key: const ValueKey('waste-count-first'),
              label: t('inventory.waste.countFirstLink'),
              variant: DashButtonVariant.link,
              size: DashButtonSize.compact,
              to: '/inventory/counts',
              onPressed: _countFirst,
            ),
          ),
        if (_menuItem) ...[
          DashSelectField<String>(
            key: const ValueKey('waste-item'),
            label: t('inventory.waste.item'),
            placeholder: t('inventory.waste.pickItem'),
            searchable: true,
            searchPlaceholder: t('common.search'),
            value: _itemId,
            options: [
              for (final MenuItem m in menu?.value ?? const [])
                DashOption(value: m.id, label: m.name),
            ],
            onChanged: (v) => setState(() {
              _itemId = v;
              _size = null;
            }),
          ),
          if (sizes.length > 1)
            DashSelectField<String>(
              key: const ValueKey('waste-size'),
              label: t('inventory.waste.size'),
              value: _size,
              options: [for (final x in sizes) DashOption(value: x, label: x)],
              onChanged: (v) => setState(() => _size = v),
            ),
        ] else
          DashSelectField<String>(
            key: const ValueKey('waste-ingredient'),
            label: t('inventory.waste.ingredient'),
            placeholder: t('inventory.stock.pickIngredient'),
            searchable: true,
            searchPlaceholder: t('common.search'),
            value: _ingredientId,
            description: selected == null
                ? null
                : t(
                    'inventory.waste.onHandHint',
                    args: {
                      'qty': f.fmtNumber(selected.onHand),
                      'unit': f.fmtUnit(selected.unit),
                    },
                  ),
            options: [
              for (final s in rows)
                // An archived ingredient is offered only while there is
                // stock to waste down (or when it is the one asked for).
                if (s.archivedAt == null ||
                    s.onHand > 0 ||
                    s.orgIngredientId == widget.presetIngredientId ||
                    s.orgIngredientId == _ingredientId)
                  DashOption(
                    value: s.orgIngredientId,
                    label: s.ingredientName,
                    keywords: s.categoryName,
                    hint: s.onHand > 0
                        ? qtyWithUnit(f, s.onHand, s.unit)
                        : s.onHand < 0
                        ? t(
                            'inventory.catalog.belowZeroHint',
                            args: {'qty': qtyWithUnit(f, s.onHand, s.unit)},
                          )
                        : t('inventory.waste.nothingOnHand'),
                  ),
            ],
            onChanged: (v) => setState(() => _ingredientId = v),
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.md,
          children: [
            Expanded(
              child: DashFormField<String>(
                label: [
                  t('inventory.waste.quantity'),
                  if (!_menuItem && selected != null)
                    '(${f.fmtUnit(selected.unit)})',
                ].join(' '),
                builder: (context, _) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  spacing: Space.xs,
                  children: [
                    PoNumberInput(
                      key: const ValueKey('waste-quantity'),
                      value: _qty,
                      semanticLabel: t('inventory.waste.quantity'),
                      onChanged: (v) => setState(() => _qty = v),
                    ),
                    if (!_menuItem && below)
                      Text(
                        t('inventory.waste.goesBelow'),
                        key: const ValueKey('waste-below'),
                        style: DashType.small.copyWith(
                          color: DashTone.warning.foreground(c),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: DashSelectField<String>(
                key: const ValueKey('waste-reason'),
                label: t('inventory.waste.reason'),
                value: _reason,
                options: [
                  for (final r in wasteReasons)
                    DashOption(value: r, label: wasteReasonLabel(t, r)),
                ],
                onChanged: (v) => setState(() => _reason = v),
              ),
            ),
          ],
        ),
        DashFormField<String>(
          label: t('inventory.waste.note'),
          optionalText: '(${t('common.optional')})',
          builder: (context, _) => DashTextInput(
            key: const ValueKey('waste-note'),
            value: _note,
            semanticLabel: t('inventory.waste.note'),
            minLines: 2,
            maxLines: 4,
            onChanged: (v) => setState(() => _note = v),
          ),
        ),
      ],
    );
  }
}
