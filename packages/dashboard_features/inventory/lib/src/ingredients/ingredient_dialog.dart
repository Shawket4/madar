/// New ingredient (web `item-dialog.tsx`). An existing one is edited on its
/// own page, with the same fields.
library;

import 'package:dashboard_api/dashboard_api.dart' show Branch, OrgIngredient;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import 'ingredient_form.dart';

/// The new ingredient once saved; null when closed without one. [branches]:
/// the places whose reorder levels it can set.
Future<OrgIngredient?> showIngredientDialog(
  BuildContext context, {
  required String orgId,
  required List<Branch> branches,
}) => DashDialog.show<OrgIngredient>(
  context,
  builder: (_) => IngredientDialog(orgId: orgId, branches: branches),
);

class IngredientDialog extends ConsumerStatefulWidget {
  const IngredientDialog({
    required this.orgId,
    required this.branches,
    super.key,
  });

  final String orgId;
  final List<Branch> branches;

  @override
  ConsumerState<IngredientDialog> createState() => _IngredientDialogState();
}

class _IngredientDialogState extends ConsumerState<IngredientDialog> {
  late final _saver = IngredientSaver(widget.orgId);
  IngredientValues _values = const IngredientValues();
  bool _more = false;
  bool _busy = false;
  String? _error;

  Future<void> _submit() async {
    final t = ref.read(tProvider);
    final cats = ref.read(ingredientCategoriesProvider(widget.orgId)).value;
    final values = _values.categoryId.isEmpty
        ? _values.copyWith(categoryId: startCategory(cats ?? const []))
        : _values;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final saved = await _saver.save(ref, context, values);
      if (!mounted) return;
      DashToast.success(context, t('common.savedChanges'));
      Navigator.of(context).pop(saved);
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
    final canLevels = ref.watch(
      authzProvider.select((a) => a.can(Cap.inventoryAdjust)),
    );
    void change(IngredientValues v) => setState(() => _values = v);
    return DashDialog(
      title: t('inventory.catalog.newItem'),
      description: t('inventory.catalog.newItemHint'),
      actions: DashDialogActions(
        busy: _busy,
        onSave: _values.ready ? _submit : null,
      ),
      children: [
        IngredientBasics(
          orgId: widget.orgId,
          values: _values,
          onChange: change,
          autofocus: true,
        ),
        _MoreToggle(
          open: _more,
          label: t('inventory.catalog.moreFields'),
          onTap: () => setState(() => _more = !_more),
        ),
        if (_more) ...[
          IngredientBuying(
            orgId: widget.orgId,
            values: _values,
            onChange: change,
          ),
          IngredientRecipeUse(values: _values, onChange: change),
          if (canLevels && widget.branches.isNotEmpty)
            IngredientLevels(
              branches: widget.branches,
              values: _values,
              onChange: change,
            ),
        ],
        if (_error != null)
          Text(
            _error!,
            key: const ValueKey('dialog-refusal'),
            style: DashType.body.copyWith(color: context.madarColors.danger),
          ),
      ],
    );
  }
}

/// Opens the rest of the fields: a chevron that turns (not under reduced
/// motion) and the muted label.
class _MoreToggle extends StatelessWidget {
  const _MoreToggle({
    required this.open,
    required this.label,
    required this.onTap,
  });

  final bool open;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Semantics(
        expanded: open,
        child: DashPressable(
          key: const ValueKey('ingredient-more'),
          onTap: onTap,
          pressScale: false,
          semanticLabel: label,
          excludeChildSemantics: true,
          builder: (context, s) {
            final fg = s.hovered ? c.textPrimary : c.textSecondary;
            return ConstrainedBox(
              constraints: const BoxConstraints(minHeight: DashMetrics.target),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: Space.xs,
                children: [
                  AnimatedRotation(
                    turns: open ? 0.5 : 0,
                    duration: DashMotion.of(context, DashMotion.base),
                    child: DashIcon(
                      'chevron-down',
                      size: IconSize.sm,
                      color: fg,
                    ),
                  ),
                  Flexible(
                    child: Text(
                      label,
                      style: DashType.bodyMedium.copyWith(color: fg),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
