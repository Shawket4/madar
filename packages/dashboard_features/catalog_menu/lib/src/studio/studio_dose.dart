/// Where a dose starts for each size of this item (the web's
/// `studio/dose-by-size.tsx`): Small 14 g, Large 18 g; a size left empty
/// starts at the group's default. It saves on its own, like the base and the
/// recipe link above it: the server keeps these amounts apart from the
/// attachment, so the Studio's Save of the attached groups never touches
/// them.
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
  bool _submitted = false;
  bool _busy = false;

  int get _places => amountPlaces(widget.dose.rule);

  /// A stored amount as its field shows it.
  String _storedText(String label) {
    final n = widget.dose.bySize[label];
    if (n == null) return '';
    return _places == 0 ? jsNumberText(n) : n.toStringAsFixed(_places);
  }

  String _text(String label) => _typed[label] ?? _storedText(label);

  List<(String, String)> get _rows => [
    for (final label in widget.sizes) (label, _text(label)),
  ];

  /// Something typed differs from what is stored.
  bool get _dirty => widget.sizes.any((l) => _text(l).trim() != _storedText(l));

  @override
  void didUpdateWidget(StudioDoseBySize old) {
    super.didUpdateWidget(old);
    // The server's amounts changed (a save, a refresh): what was typed and
    // now says the same as the stored value is no longer an edit.
    _typed.removeWhere((label, text) => text.trim() == _storedText(label));
  }

  Future<void> _save() async {
    if (_busy || widget.readOnly) return;
    final t = ref.read(tProvider);
    final fmt = amountText(ref.read(formatProvider));
    setState(() => _submitted = true);
    final rows = _rows;
    if (validateBySize(widget.dose.rule, rows, _messages(t, fmt)).isNotEmpty) {
      return;
    }
    setState(() => _busy = true);
    final api = ref.read(apiProvider).menu;
    final invalidate = ref.menuInvalidate;
    try {
      await api.putMenuItemDose(
        id: widget.itemId,
        gid: widget.dose.groupId,
        body: bySizeBody(rows),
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
    final errors = _submitted
        ? validateBySize(rule, _rows, _messages(t, fmt))
        : const <int, String>{};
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
                  t('menu.dose.bySize.heading'),
                  style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                ),
                Text(
                  t(
                    'menu.dose.bySize.hint',
                    args: {'default': withUnit(rule.default_)},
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
                    child: DashTextField(
                      key: ValueKey('dose-size-${dose.groupId}-$label'),
                      label: label == oneSize
                          ? t('menu.dose.bySize.oneSize')
                          : label,
                      value: _text(label),
                      // An empty field means the group's default.
                      // Kept left to right: "16 g" must not read "g 16" in Arabic.
                      placeholder: '\u2066${withUnit(rule.default_)}\u2069',
                      enabled: !widget.readOnly,
                      mono: true,
                      errorText: errors[i],
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      // One place is always typeable: 17.5 in a whole-number
                      // dose is refused in words, never rounded away.
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp('[0-9.]')),
                      ],
                      onChanged: (v) => setState(() => _typed[label] = v),
                      onSubmitted: (_) => _save(),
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
