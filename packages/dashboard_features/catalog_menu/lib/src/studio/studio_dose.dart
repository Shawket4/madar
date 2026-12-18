/// Where a dose starts for each size of this item, and the most each size
/// may be dialled to (the web's `studio/dose-by-size.tsx`): Small starts at
/// 14 g and goes up to 15, Large starts at 18 and goes up to 30; a start
/// left empty is the group's default, a most left empty is the group's max.
/// One Save sends both. It saves on its own, like the base and the
/// recipe link above it: the server keeps these amounts apart from the
/// attachment, so the Studio's Save of the attached groups never touches
/// them.
///
/// Below them, [StudioDoseStops]: the named stops this drink's dial shows,
/// and the drink's own list.
///
/// Divergence from the web: after a save the item's doses are read again
/// (the web writes the PUT's answer into its cache); see
/// `docs/fdash/divergences/catalog_menu-studio.md`.
library;

import 'package:dashboard_api/dashboard_api.dart' show ItemDose;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../groups/dose_model.dart';
import '../groups/dose_stops_level.dart';
import '../shared/menu_queries.dart';
import '../shared/menu_text.dart';

class StudioDoseBySize extends ConsumerStatefulWidget {
  const StudioDoseBySize({
    required this.itemId,
    required this.dose,
    required this.sizes,
    required this.readOnly,
    this.onGoToRecipe,
    super.key,
  });

  final String itemId;
  final ItemDose dose;

  /// The item's saved, active size labels, in menu order.
  final List<String> sizes;
  final bool readOnly;

  /// "Go to the recipe": the studio scrolls to its sizes and recipe section.
  final VoidCallback? onGoToRecipe;

  @override
  ConsumerState<StudioDoseBySize> createState() => _StudioDoseBySizeState();
}

class _StudioDoseBySizeState extends ConsumerState<StudioDoseBySize> {
  /// What is typed, by size label. A label not in here shows what is stored.
  final Map<String, String> _typed = {};

  /// The same for each size's most ("up to").
  final Map<String, String> _typedMost = {};
  bool _submitted = false;
  bool _busy = false;

  int get _places => amountPlaces(widget.dose.rule);

  String _shown(double? n) {
    if (n == null) return '';
    return _places == 0 ? jsNumberText(n) : n.toStringAsFixed(_places);
  }

  /// A stored amount as its field shows it.
  String _storedText(String label) => _shown(widget.dose.bySize[label]);

  /// A stored most as its field shows it.
  String _storedMost(String label) => _shown(widget.dose.maxBySize[label]);

  String _text(String label) => _typed[label] ?? _storedText(label);

  String _mostText(String label) => _typedMost[label] ?? _storedMost(label);

  List<(String, String)> get _rows => [
    for (final label in widget.sizes) (label, _text(label)),
  ];

  /// Each size's most as typed, in the rows' order.
  List<String> get _most => [for (final l in widget.sizes) _mostText(l)];

  /// Something typed differs from what is stored.
  bool get _dirty => widget.sizes.any(
    (l) =>
        _text(l).trim() != _storedText(l) ||
        _mostText(l).trim() != _storedMost(l),
  );

  @override
  void didUpdateWidget(StudioDoseBySize old) {
    super.didUpdateWidget(old);
    // The server's amounts changed (a save, a refresh): what was typed and
    // now says the same as the stored value is no longer an edit.
    _typed.removeWhere((label, text) => text.trim() == _storedText(label));
    _typedMost.removeWhere((label, text) => text.trim() == _storedMost(label));
  }

  Future<void> _save() async {
    if (_busy || widget.readOnly) return;
    final t = ref.read(tProvider);
    final fmt = amountText(ref.read(formatProvider));
    setState(() => _submitted = true);
    final rows = _rows;
    final most = _most;
    final rule = widget.dose.rule;
    final m = _messages(t, fmt);
    if (validateBySize(rule, rows, m, most: most).isNotEmpty ||
        validateMostBySize(rule, rows, most, m).isNotEmpty) {
      return;
    }
    setState(() => _busy = true);
    final api = ref.read(apiProvider).menu;
    final invalidate = ref.menuInvalidate;
    try {
      await api.putMenuItemDose(
        id: widget.itemId,
        gid: widget.dose.groupId,
        // The ceilings always go: an empty map clears the stored ones.
        body: bySizeBody(rows, most: most),
      );
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      DashToast.error(context, errorMessage(e, t));
      return;
    }
    invalidate.paths([MenuPaths.itemDoses(widget.itemId)]);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _submitted = false;
    });
    DashToast.success(context, t('common.savedChanges'));
  }

  BySizeMessages _messages(Translator t, AmountText fmt) {
    final rule = widget.dose.rule;
    return BySizeMessages(
      required: t('menu.dose.errors.required'),
      whole: t('menu.dose.bySize.wholeOnly'),
      oneDecimal: t('menu.dose.errors.oneDecimal'),
      range: t(
        'menu.dose.bySize.range',
        args: {
          'min': fmt(rule.min ?? 0, _places),
          'max': fmt(rule.max, _places),
        },
      ),
      startAboveMost: t('menu.dose.bySize.startAboveMost'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final fmt = amountText(ref.watch(formatProvider));
    final dose = widget.dose;
    final rule = dose.rule;
    final unit = (rule.unit ?? '').trim();
    String withUnit(num n) =>
        unit.isEmpty ? fmt(n, _places) : '${fmt(n, _places)} $unit';
    final messages = _messages(t, fmt);
    final errors = _submitted
        ? validateBySize(rule, _rows, messages, most: _most)
        : const <int, String>{};
    final mostErrors = _submitted
        ? validateMostBySize(rule, _rows, _most, messages)
        : const <int, String>{};
    // One place is always typeable: 17.5 in a whole-number dose is refused
    // in words, never rounded away.
    final digits = [
      dashLatinDigits,
      FilteringTextInputFormatter.allow(RegExp('[0-9.]')),
    ];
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
                action: widget.onGoToRecipe == null
                    ? null
                    : DashButton(
                        label: t('menu.dose.bySize.goToRecipe'),
                        variant: DashButtonVariant.link,
                        size: DashButtonSize.compact,
                        onPressed: widget.onGoToRecipe,
                      ),
              ),
            Wrap(
              spacing: Space.md,
              runSpacing: Space.md,
              crossAxisAlignment: WrapCrossAlignment.start,
              children: [
                for (final (i, label) in widget.sizes.indexed)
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
                          value: _text(label),
                          // An empty field means the group's default.
                          // Kept left to right: "16 g" must not read "g 16"
                          // in Arabic.
                          placeholder: '\u2066${withUnit(rule.default_)}\u2069',
                          enabled: !widget.readOnly,
                          mono: true,
                          errorText: errors[i],
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          inputFormatters: digits,
                          onChanged: (v) => setState(() => _typed[label] = v),
                          onSubmitted: (_) => _save(),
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
                            value: _mostText(label),
                            // An empty field means the group's max.
                            placeholder: '\u2066${withUnit(rule.max)}\u2069',
                            enabled: !widget.readOnly,
                            mono: true,
                            errorText: mostErrors[i],
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            inputFormatters: digits,
                            onChanged: (v) =>
                                setState(() => _typedMost[label] = v),
                            onSubmitted: (_) => _save(),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            if (!widget.readOnly)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: DashButton(
                  label: t('menu.dose.bySize.save'),
                  variant: DashButtonVariant.outline,
                  size: DashButtonSize.compact,
                  loading: _busy,
                  onPressed: _dirty ? _save : null,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The named stops this drink's dial shows (the web's drink override in
/// the studio's dose block): the organisation's, or the drink's own list,
/// which then wins at every branch; "Remove this drink's own stops" drops
/// it. It saves on its own, like the amounts above it. Shown only for a dose
/// the server answered with `stops_source`: a server from before named
/// stops leaves it out, and the per-size amounts above still work (S1).
class StudioDoseStops extends ConsumerWidget {
  const StudioDoseStops({
    required this.itemId,
    required this.dose,
    required this.readOnly,
    super.key,
  });

  final String itemId;
  final ItemDose dose;
  final bool readOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return Container(
      key: ValueKey('studio-dose-stops-${dose.groupId}'),
      padding: const EdgeInsets.only(top: Space.md),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.madarColors.hairline)),
      ),
      child: LevelStopsPanel(
        level: StopsLevel.drink,
        ownerId: itemId,
        groupId: dose.groupId,
        rule: dose.rule,
        stops: dose.stops ?? const [],
        source: dose.stopsSource ?? 'none',
        readOnly: readOnly,
        help: t('menu.dose.stops.drinkHelp'),
      ),
    );
  }
}
