/// Where a dose starts for each size of this item, and the most each size may
/// be dialled to (the web's `studio/dose-by-size.tsx`): Small starts at 14 g and
/// goes up to 15, Large starts at 18 and goes up to 30; a start left empty is
/// the choice's default, a most left empty is the choice's max. Below them, the
/// drink's own named stops. All of it is a draft ([DoseDraft]) of the page's one
/// Save.
library;

import 'package:dashboard_api/dashboard_api.dart' show ItemDose, MenuApi;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../dose/dose_model.dart';
import '../dose/dose_stops_editor.dart' show stopMessages;
import '../dose/dose_stops_level.dart';
import '../shared/menu_text.dart';

/// What the item's page changed about one dose: each size's amounts as typed
/// (a label not here is as stored) and the drink's own named stops.
@immutable
class DoseDraft {
  const DoseDraft({this.start = const {}, this.most = const {}, this.stops});

  /// Where the dial starts, by size label.
  final Map<String, String> start;

  /// The most it goes to, by size label.
  final Map<String, String> most;
  final StopsDraft? stops;

  DoseDraft withStart(String label, String text) =>
      DoseDraft(start: {...start, label: text}, most: most, stops: stops);

  DoseDraft withMost(String label, String text) =>
      DoseDraft(start: start, most: {...most, label: text}, stops: stops);

  DoseDraft withStops(StopsDraft? next) =>
      DoseDraft(start: start, most: most, stops: next);

  /// The amounts under the name [nameNow] gives each size; a size that is gone
  /// (null) loses its own.
  DoseDraft renamed(String? Function(String label) nameNow) {
    Map<String, String> under(Map<String, String> typed) => {
      for (final e in typed.entries) ?nameNow(e.key): e.value,
    };
    return DoseDraft(start: under(start), most: under(most), stops: stops);
  }
}

/// One dose of the item as its page edits it: what is stored, with [draft] over
/// it, for the saved [sizes].
class DoseEdit {
  const DoseEdit(this.dose, this.draft, this.sizes);

  final ItemDose dose;
  final DoseDraft draft;

  /// The item's saved, active size labels, in menu order.
  final List<String> sizes;

  int get _places => amountPlaces(dose.rule);

  String _shown(double? n) => n == null
      ? ''
      : _places == 0
      ? jsNumberText(n)
      : n.toStringAsFixed(_places);

  String _storedStart(String label) => _shown(dose.bySize[label]);
  String _storedMost(String label) => _shown(dose.maxBySize[label]);

  String startText(String label) => draft.start[label] ?? _storedStart(label);
  String mostText(String label) => draft.most[label] ?? _storedMost(label);

  List<(String, String)> get rows => [for (final l in sizes) (l, startText(l))];
  List<String> get most => [for (final l in sizes) mostText(l)];

  StoredStops get storedStops => (
    stops: dose.stops ?? const [],
    own: dose.stopsSource == StopsLevel.drink.source,
  );

  bool get sizesChanged => sizes.any(
    (l) =>
        startText(l).trim() != _storedStart(l) ||
        mostText(l).trim() != _storedMost(l),
  );

  bool get stopsAreChanged => stopsChanged(draft.stops, storedStops, dose.rule);

  bool get changed => sizesChanged || stopsAreChanged;

  /// The server would take it (the fields say what is wrong with it).
  bool holds(Translator t, AmountText fmt) {
    final m = bySizeMessages(t, fmt);
    return validateBySize(dose.rule, rows, m, most: most).isEmpty &&
        validateMostBySize(dose.rule, rows, most, m).isEmpty &&
        stopsHold(
          draft.stops,
          dose.rule,
          stopMessages(t, fmt, dialOf(dose.rule)),
        );
  }

  /// Writes what changed: the amounts, each under the name [nameNow] gives its
  /// size (null = the size is gone), then the drink's own stops.
  Future<void> write(
    MenuApi api,
    String itemId,
    String? Function(String label) nameNow,
  ) async {
    if (sizesChanged) {
      final kept = [
        for (final l in sizes)
          if (nameNow(l) case final now?) (now, startText(l), mostText(l)),
      ];
      await api.putMenuItemDose(
        id: itemId,
        gid: dose.groupId,
        // The ceilings always go: an empty map clears the stored ones.
        body: bySizeBody(
          [for (final (l, start, _) in kept) (l, start)],
          most: [for (final (_, _, most) in kept) most],
        ),
      );
    }
    if (draft.stops case final stops? when stopsAreChanged) {
      await writeStops(
        api,
        level: StopsLevel.drink,
        ownerId: itemId,
        groupId: dose.groupId,
        draft: stops,
      );
    }
  }

  BySizeMessages bySizeMessages(Translator t, AmountText fmt) => BySizeMessages(
    required: t('menu.dose.errors.required'),
    whole: t('menu.dose.bySize.wholeOnly'),
    oneDecimal: t('menu.dose.errors.oneDecimal'),
    range: t(
      'menu.dose.bySize.range',
      args: {
        'min': fmt(dose.rule.min ?? 0, _places),
        'max': fmt(dose.rule.max, _places),
      },
    ),
    startAboveMost: t('menu.dose.bySize.startAboveMost'),
  );
}

class StudioDoseBySize extends ConsumerWidget {
  const StudioDoseBySize({
    required this.edit,
    required this.onChanged,
    required this.showIssues,
    required this.readOnly,
    this.onGoToRecipe,
    super.key,
  });

  final DoseEdit edit;
  final ValueChanged<DoseDraft> onChanged;

  /// A save was tried: say what is wrong beside the fields.
  final bool showIssues;
  final bool readOnly;

  /// "Go to the recipe": the page scrolls to its sizes and recipe section.
  final VoidCallback? onGoToRecipe;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final fmt = amountText(ref.watch(formatProvider));
    final dose = edit.dose;
    final rule = dose.rule;
    final places = amountPlaces(rule);
    final unit = (rule.unit ?? '').trim();
    String withUnit(num n) =>
        unit.isEmpty ? fmt(n, places) : '${fmt(n, places)} $unit';
    final messages = edit.bySizeMessages(t, fmt);
    final errors = showIssues
        ? validateBySize(rule, edit.rows, messages, most: edit.most)
        : const <int, String>{};
    final mostErrors = showIssues
        ? validateMostBySize(rule, edit.rows, edit.most, messages)
        : const <int, String>{};
    // One place is always typeable: 17.5 in a whole-number dose is refused
    // in words, never rounded away.
    final digits = dashAmountInput;
    final title = t('menu.dose.bySize.title', args: {'name': dose.groupName});

    Widget warn(String text, {Widget? action, bool alert = false}) => Semantics(
      container: true,
      liveRegion: alert,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: Space.md,
          vertical: Space.sm,
        ),
        decoration: BoxDecoration(
          color: c.warningBg,
          borderRadius: BorderRadius.circular(Radii.sm),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.sm,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: DashMetrics.hair),
              child: DashIcon(
                'triangle-alert',
                size: IconSize.sm,
                color: c.warning,
              ),
            ),
            Expanded(
              child: Wrap(
                spacing: Space.sm,
                runSpacing: Space.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    text,
                    style: DashType.small.copyWith(color: c.textPrimary),
                  ),
                  ?action,
                ],
              ),
            ),
          ],
        ),
      ),
    );

    return Semantics(
      container: true,
      label: title,
      child: Container(
        key: ValueKey('studio-dose-${dose.groupId}'),
        padding: const EdgeInsets.only(top: Space.md),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.hairline)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.md,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: DashMetrics.hair,
              children: [
                Text(
                  t('menu.dose.bySize.headingBoth'),
                  style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                ),
                Text(
                  t(
                    'menu.dose.bySize.hint',
                    args: {'default': withUnit(rule.default_)},
                  ),
                  style: DashType.small.copyWith(color: c.textSecondary),
                ),
                Text(
                  t(
                    'menu.dose.bySize.hintMost',
                    args: {'max': withUnit(rule.max)},
                  ),
                  style: DashType.small.copyWith(color: c.textSecondary),
                ),
              ],
            ),
            if (dose.optionId == null) warn(t('menu.dose.bySize.noOption')),
            if (dose.doublesUp)
              warn(
                t('menu.dose.bySize.doublesUp'),
                alert: true,
                action: onGoToRecipe == null
                    ? null
                    : DashButton(
                        label: t('menu.dose.bySize.goToRecipe'),
                        variant: DashButtonVariant.link,
                        size: DashButtonSize.compact,
                        onPressed: onGoToRecipe,
                      ),
              ),
            Wrap(
              spacing: Space.md,
              runSpacing: Space.md,
              crossAxisAlignment: WrapCrossAlignment.start,
              children: [
                for (final (i, label) in edit.sizes.indexed)
                  SizedBox(
                    width: Space.xxl * 4,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: Space.sm,
                      children: [
                        DashTextField(
                          key: ValueKey('dose-size-${dose.groupId}-$label'),
                          label: label == oneSize
                              ? t('menu.dose.bySize.oneSize')
                              : label,
                          value: edit.startText(label),
                          // An empty field means the group's default.
                          // Kept left to right: "16 g" must not read "g 16"
                          // in Arabic.
                          placeholder: '\u2066${withUnit(rule.default_)}\u2069',
                          enabled: !readOnly,
                          mono: true,
                          errorText: errors[i],
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          inputFormatters: digits,
                          onChanged: (v) =>
                              onChanged(edit.draft.withStart(label, v)),
                        ),
                        // The most this size may be dialled to. The size's
                        // name is on the field above; a reader hears it with
                        // the words ("Large goes up to").
                        Semantics(
                          label: label == oneSize
                              ? null
                              : t(
                                  'menu.dose.bySize.sizeMost',
                                  args: {'size': label},
                                ),
                          child: DashTextField(
                            key: ValueKey('dose-most-${dose.groupId}-$label'),
                            label: t('menu.dose.bySize.most'),
                            value: edit.mostText(label),
                            // An empty field means the group's max.
                            placeholder: '\u2066${withUnit(rule.max)}\u2069',
                            enabled: !readOnly,
                            mono: true,
                            errorText: mostErrors[i],
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            inputFormatters: digits,
                            onChanged: (v) =>
                                onChanged(edit.draft.withMost(label, v)),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// This drink's own named stops on the dial, over the organisation's (and any
/// branch's: a drink's own list wins at every branch).
class StudioDoseStops extends StatelessWidget {
  const StudioDoseStops({
    required this.edit,
    required this.onChanged,
    required this.showIssues,
    required this.readOnly,
    super.key,
  });

  final DoseEdit edit;
  final ValueChanged<DoseDraft> onChanged;
  final bool showIssues;
  final bool readOnly;

  @override
  Widget build(BuildContext context) => Container(
    key: ValueKey('studio-dose-stops-${edit.dose.groupId}'),
    padding: const EdgeInsets.only(top: Space.md),
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: context.madarColors.hairline)),
    ),
    child: StopsOverride(
      level: StopsLevel.drink,
      id: edit.dose.groupId,
      rule: edit.dose.rule,
      stored: edit.storedStops,
      source: edit.dose.stopsSource ?? 'none',
      draft: edit.draft.stops,
      onDraft: (d) => onChanged(edit.draft.withStops(d)),
      showIssues: showIssues,
      readOnly: readOnly,
    ),
  );
}
