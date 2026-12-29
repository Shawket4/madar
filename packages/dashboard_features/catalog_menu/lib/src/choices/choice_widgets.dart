/// Small pieces the choice editor's steps share: the problem words, a step
/// heading, labelled rows, a bilingual name row, and the reads every step
/// needs (the org, its ingredients, categories, drinks and branches).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show Branch, Category, IngredientCategory, MenuItem, OrgIngredient;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../combined/combined_providers.dart' show combinedMenuItemsProvider;
import '../shared/menu_providers.dart';
import 'choice_draft.dart';
import 'choices_providers.dart';

/// The words of a problem: `choices.problem.<code>` (`unknown` when the code
/// is not worded), with `{{item}}` from the drink the problem's field names.
String problemWords(Translator t, DraftProblem p, ChoiceDraft d) {
  final key = 'choices.problem.${p.code}';
  final i = p.usedOnIndex;
  final u = i != null && i < d.usedOn.length ? d.usedOn[i] : null;
  final item = u == null
      ? ''
      : (t.lang == 'ar' ? (u.itemNameAr ?? u.itemName) : u.itemName) ?? '';
  return t.exists(key)
      ? t(key, args: {'item': item})
      : t('choices.problem.unknown');
}

/// The problems of one step, worded; errors in the danger ink, warnings in
/// the quiet one. Nothing when there are none.
class StepProblems extends ConsumerWidget {
  const StepProblems({
    required this.editorKey,
    required this.step,
    this.fieldPrefix,
    this.excludePrefixes = const [],
    super.key,
  });

  final ChoiceEditorKey editorKey;
  final DraftStep step;

  /// Problems whose field starts with one of these are shown elsewhere.
  final List<String> excludePrefixes;

  /// Only the problems whose field starts with this (one row's).
  final String? fieldPrefix;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final s = ref.watch(choiceEditorProvider(editorKey));
    final d = s.draft;
    if (d == null) return const SizedBox.shrink();
    final mine = [
      for (final p in s.problems)
        if (p.step == step &&
            (fieldPrefix == null || p.field.startsWith(fieldPrefix!)) &&
            !excludePrefixes.any(p.field.startsWith))
          p,
    ];
    if (mine.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.xs,
      children: [
        for (final p in mine)
          Row(
            key: ValueKey('choice-problem-${p.code}'),
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.sm,
            children: [
              DashIcon(
                'alert-triangle',
                size: IconSize.xs,
                color: p.blocking ? c.danger : c.textSecondary,
              ),
              Expanded(
                child: Text(
                  problemWords(t, p, d),
                  style: DashType.small.copyWith(
                    color: p.blocking ? c.danger : c.textSecondary,
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// A step's title and an optional line under it.
class StepHeading extends StatelessWidget {
  const StepHeading(this.title, {this.hint, super.key});

  final String title;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.xs,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: DashType.sectionTitle.copyWith(color: c.textPrimary),
          ),
        ),
        if (hint != null)
          Text(hint!, style: DashType.small.copyWith(color: c.textSecondary)),
      ],
    );
  }
}

/// A quiet explanatory line.
class Note extends StatelessWidget {
  const Note(this.text, {this.warning = false, super.key});

  final String text;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.sm,
      children: [
        DashIcon(
          warning ? 'alert-triangle' : 'info',
          size: IconSize.xs,
          color: c.textSecondary,
        ),
        Expanded(
          child: Text(
            text,
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
        ),
      ],
    );
  }
}

/// A small label above a control.
class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: DashType.smallMedium.copyWith(
      color: context.madarColors.textSecondary,
    ),
  );
}

/// The English and the Arabic text of a name, side by side from the `sm`
/// width and stacked below it.
class NamePair extends StatelessWidget {
  const NamePair({
    required this.label,
    required this.labelAr,
    required this.en,
    required this.ar,
    required this.onEn,
    required this.onAr,
    this.enError,
    this.enKey,
    this.arKey,
    this.autofocus = false,
    this.maxLength,
    super.key,
  });

  /// The most letters either box takes (the server's own limit).
  final int? maxLength;
  final String label;
  final String labelAr;
  final String en;
  final String ar;
  final ValueChanged<String> onEn;
  final ValueChanged<String> onAr;
  final String? enError;
  final Key? enKey;
  final Key? arKey;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final enF = DashTextField(
      key: enKey,
      label: label,
      value: en,
      errorText: enError,
      autofocus: autofocus,
      maxLength: maxLength,
      textDirection: TextDirection.ltr,
      onChanged: onEn,
    );
    final arF = DashTextField(
      key: arKey,
      label: labelAr,
      value: ar,
      maxLength: maxLength,
      textDirection: TextDirection.rtl,
      onChanged: onAr,
    );
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth >= 420
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.md,
              children: [
                Expanded(child: enF),
                Expanded(child: arF),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.md,
              children: [enF, arF],
            ),
    );
  }
}

/// A number box: two [decimals] for an amount on a dial, three for a quantity
/// of an ingredient (what a recipe keeps). [onChanged] gets NaN while it holds
/// no number, null when emptied and [allowEmpty].
class AmountBox extends StatelessWidget {
  const AmountBox({
    required this.value,
    required this.onChanged,
    required this.semanticLabel,
    this.allowEmpty = false,
    this.max = 1000000,
    this.decimals = 2,
    this.suffix,
    super.key,
  });

  final double? value;
  final ValueChanged<double?> onChanged;
  final String semanticLabel;
  final bool allowEmpty;
  final double max;
  final int decimals;
  final String? suffix;

  @override
  Widget build(BuildContext context) => DashNumberInput(
    value: value,
    onChanged: onChanged,
    semanticLabel: semanticLabel,
    decimals: decimals,
    max: max,
    step: 0.5,
    allowEmpty: allowEmpty,
    grouped: false,
    suffix: suffix,
  );
}

/// The org the editor reads for (a platform admin's pick, else the user's).
String? choiceOrgId(WidgetRef ref) => ref.watch(orgIdProvider);

/// The reads the steps share, each empty until it lands.
extension ChoiceReads on WidgetRef {
  List<OrgIngredient> ingredients(String? orgId) => orgId == null
      ? const []
      : watch(ingredientCatalogProvider(orgId)).value ?? const [];

  List<IngredientCategory> ingredientCategories(String? orgId) => orgId == null
      ? const []
      : watch(ingredientCategoriesProvider(orgId)).value ?? const [];

  List<Category> menuCategories(String? orgId) => orgId == null
      ? const []
      : watch(menuCategoriesProvider(orgId)).value ?? const [];

  List<MenuItem> orgItems(String? orgId) => orgId == null
      ? const []
      : watch(combinedMenuItemsProvider(orgId)).value ?? const [];

  List<Branch> branches() => watch(branchesProvider).value ?? const [];

  /// Whether the plan has inventory (unknown = yes, as the plan gate).
  bool get hasInventory {
    final f = watch(planFeaturesProvider);
    return f == null || f.contains('inventory');
  }
}

/// An open / closed flag of a collapsible part, by name (no widget state).
class ToggleNotifier extends Notifier<bool> {
  ToggleNotifier(this.initial);

  final bool initial;

  @override
  bool build() => initial;

  void toggle() => state = !state;

  // A notifier's verb, not a setter.
  // ignore: use_setters_to_change_properties
  void set(bool v) => state = v;
}

final choiceToggleProvider = NotifierProvider.autoDispose
    .family<ToggleNotifier, bool, String>((name) => ToggleNotifier(false));

/// A header that opens and closes the part below it.
class CollapseHeader extends ConsumerWidget {
  const CollapseHeader({
    required this.toggleKey,
    required this.label,
    super.key,
  });

  final String toggleKey;
  final String label;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(choiceToggleProvider(toggleKey));
    return DashButton(
      label: label,
      icon: open ? 'chevron-down' : 'chevron-right',
      variant: DashButtonVariant.ghost,
      onPressed: () =>
          ref.read(choiceToggleProvider(toggleKey).notifier).toggle(),
    );
  }
}

/// A piece of text kept outside the widgets (the drinks search).
class TextNotifier extends Notifier<String> {
  @override
  String build() => '';

  // A notifier's verb, not a setter.
  // ignore: use_setters_to_change_properties
  void set(String v) => state = v;
}

final choiceSearchProvider = NotifierProvider.autoDispose
    .family<TextNotifier, String, ChoiceEditorKey>((key) => TextNotifier());
