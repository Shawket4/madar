/// A packaging rule's form (the web's `RuleDialog`): what it matches (an item,
/// or a category and a size), what it adds, on or off. The page saves it: it
/// first says how many sizes change.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        Category,
        CreatePackagingRuleRequest,
        MenuItemWithCosts,
        OrgIngredient,
        PackagingRuleLineInput,
        PackagingRuleLineOut,
        PackagingRuleOut,
        PatchPackagingRuleRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/grid_model.dart';
import '../shared/ingredient_options.dart';
import '../shared/label_grid_editor.dart';
import '../shared/menu_providers.dart';
import '../shared/menu_text.dart';
import 'bases_providers.dart';
import 'bases_widgets.dart';

/// The "Any" option's value (the web's `ANY = ""`).
const String _any = '';

/// The single lines column's key (the web's `RULE_COL`).
const String _ruleCol = 'qty';

/// What a rule can match, in the reader's language.
typedef RuleOptions = ({
  List<DashOption<String>> items,
  List<DashOption<String>> categories,
  List<DashOption<String>> sizes,
});

/// Watches what a rule can match. A combo has no recipe of its own, so it is
/// not an item here; the sizes are the labels the items use.
RuleOptions watchRuleOptions(WidgetRef ref, String orgId, Translator t) {
  final items = [
    for (final m
        in ref.watch(packagingItemOptionsProvider(orgId)).value ??
            const <MenuItemWithCosts>[])
      if (m.kind != 'combo') m,
  ];
  return (
    items: [
      for (final m in items)
        DashOption(
          value: m.id,
          label: translatedName(m.name, m.nameTranslations, t.lang),
        ),
    ],
    categories: [
      for (final c
          in ref.watch(menuCategoriesProvider(orgId)).value ??
              const <Category>[])
        DashOption(
          value: c.id,
          label: translatedName(c.name, c.nameTranslations, t.lang),
        ),
    ],
    sizes: [
      for (final l in {
        for (final m in items)
          for (final s in m.skuCosts) s.sizeLabel,
      })
        DashOption(value: l, label: sizeLabelText(l, t('recipes.oneSize'))),
    ],
  );
}

/// The form's rule, as both writes want it.
typedef RuleBody = ({
  CreatePackagingRuleRequest create,
  PatchPackagingRuleRequest patch,
});

/// Saves the rule; false = not agreed to, the dialog stays as it is.
typedef RuleSaver =
    Future<bool> Function(
      BuildContext dialog,
      PackagingRuleOut? rule,
      RuleBody body,
    );

/// Opens the form: a new rule when [rule] is null.
Future<void> showRuleDialog(
  BuildContext context, {
  required String orgId,
  required PackagingRuleOut? rule,
  required RuleSaver onSave,
}) => DashDialog.show<void>(
  context,
  size: DashDialogSize.lg,
  builder: (_) => RuleDialog(orgId: orgId, rule: rule, onSave: onSave),
);

class RuleDialog extends ConsumerStatefulWidget {
  const RuleDialog({
    required this.orgId,
    required this.onSave,
    this.rule,
    super.key,
  });

  final String orgId;
  final RuleSaver onSave;

  /// Null = a new rule.
  final PackagingRuleOut? rule;

  @override
  ConsumerState<RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends ConsumerState<RuleDialog> {
  /// The rule the form was seeded from: the list's newer copy replaces it
  /// until the person edits (a background refresh never loses to old data).
  late PackagingRuleOut? _rule = widget.rule;
  late String _name;
  late String _category;
  late String _sizeLabel;
  late String _item;
  late bool _active;
  late List<GridBlock> _blocks;
  bool _touched = false;
  bool _submitted = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _seed();
  }

  void _seed() {
    final t = ref.read(tProvider);
    _name = _rule?.name ?? '';
    _category = _rule?.matchCategoryId ?? _any;
    _sizeLabel = _rule?.matchSizeLabel ?? '';
    _item = _rule?.matchItemId ?? _any;
    _active = _rule?.isActive ?? true;
    _blocks = [
      GridBlock(
        key: _ruleCol,
        label: t('common.quantity'),
        lines: [
          for (final l in _rule?.lines ?? const <PackagingRuleLineOut>[])
            GridLine(
              ingredientId: l.ingredientId,
              // Before yield loss: sent back unchanged, the server keeps it.
              quantity: jsNumberText(typedNumber(l.usableQuantity)),
              unit: l.unit,
            ),
        ],
      ),
    ];
  }

  void _edit(VoidCallback change) => setState(() {
    _touched = true;
    change();
  });

  Future<void> _save() async {
    if (_busy) return;
    final t = ref.read(tProvider);
    setState(() => _submitted = true);
    final name = _name.trim();
    if (name.isEmpty) return;
    if (hasUnreadable(_blocks)) {
      DashToast.error(context, t('inputs.unreadable'));
      return;
    }
    setState(() => _busy = true);
    final item = _item.isEmpty ? null : _item;
    // An item is in one category: a rule for an item asks nothing about it.
    final category = item != null || _category.isEmpty ? null : _category;
    final label = _sizeLabel.isEmpty ? null : _sizeLabel;
    final nulls = {
      if (category == null) 'match_category_id',
      if (label == null) 'match_size_label',
      if (item == null) 'match_item_id',
    };
    final lines = [
      for (final l in ownPayload(_blocks.firstOrNull?.lines ?? const []))
        PackagingRuleLineInput(
          ingredientId: l.ingredientId,
          quantity: l.quantity,
          unit: l.unit,
        ),
    ];
    try {
      final saved = await widget.onSave(context, _rule, (
        create: CreatePackagingRuleRequest(
          name: name,
          matchCategoryId: category,
          matchSizeLabel: label,
          matchItemId: item,
          isActive: _active,
          lines: lines,
          explicitNulls: nulls,
        ),
        patch: PatchPackagingRuleRequest(
          name: name,
          matchCategoryId: category,
          matchSizeLabel: label,
          matchItemId: item,
          isActive: _active,
          lines: lines,
          explicitNulls: nulls,
        ),
      ));
      if (!mounted) return;
      if (saved) {
        Navigator.of(context).pop();
      } else {
        setState(() => _busy = false);
      }
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final orgId = widget.orgId;
    if (widget.rule case final opened?) {
      final live = ref
          .watch(packagingRulesProvider(orgId))
          .value
          ?.where((r) => r.id == opened.id)
          .firstOrNull;
      if (live != null && !_touched && !identical(live, _rule)) {
        _rule = live;
        _seed();
      }
    }
    final catalog =
        ref.watch(ingredientCatalogProvider(orgId)).value ??
        const <OrgIngredient>[];
    final options = watchRuleOptions(ref, orgId, t);
    final any = DashOption<String>(
      value: _any,
      label: t('modeling.packaging.any'),
    );

    Widget pick(
      String label,
      List<DashOption<String>> from,
      String value,
      ValueChanged<String> onChanged,
    ) => DashSelectField<String>(
      label: label,
      options: [
        any,
        ...from,
        // A label no item has any more stays pickable on the rule naming it.
        if (value.isNotEmpty && !from.any((o) => o.value == value))
          DashOption(value: value, label: value),
      ],
      value: value,
      searchable: true,
      searchPlaceholder: t('common.search'),
      emptyText: t('common.noResults'),
      onChanged: onChanged,
    );

    final matches = [
      pick(
        t('modeling.packaging.matchItem'),
        options.items,
        _item,
        (v) => _edit(() => _item = v),
      ),
      if (_item.isEmpty)
        pick(
          t('modeling.packaging.matchCategory'),
          options.categories,
          _category,
          (v) => _edit(() => _category = v),
        ),
      pick(
        t('modeling.packaging.matchSize'),
        options.sizes,
        _sizeLabel,
        (v) => _edit(() => _sizeLabel = v),
      ),
    ];

    return DashDialog(
      title: widget.rule == null
          ? t('modeling.packaging.new')
          : t('modeling.packaging.edit'),
      description: t('modeling.packaging.matchHelp'),
      actions: DashDialogActions(onSave: _save, busy: _busy),
      children: [
        DashTextField(
          label: t('common.name'),
          value: _name,
          errorText: _submitted && _name.trim().isEmpty
              ? t('common.requiredField')
              : null,
          onChanged: (v) => _edit(() => _name = v),
        ),
        if (MediaQuery.sizeOf(context).width >= DashBreakpoints.sm)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [for (final m in matches) Expanded(child: m)],
          )
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.md,
            children: matches,
          ),
        ModelingSwitch(
          label: t('modeling.packaging.on'),
          value: _active,
          onChanged: (v) => _edit(() => _active = v),
        ),
        LabelGridEditor(
          blocks: _blocks,
          onChanged: (b) => _edit(() => _blocks = b),
          catalogById: ingredientsById(catalog),
          ingredientOptions: ingredientOptions(catalog, t),
          onSubmit: _save,
        ),
      ],
    );
  }
}
