/// The choice editor: a stepper dialog (the web's twin, same steps and
/// words). The step rail sits at the side on a wide screen and on top on a
/// phone, the live preview beside the step (below on a phone). A new choice
/// walks the steps in order; Next is blocked only by blocking problems of the
/// current step. An existing choice opens on Review, every section has Edit,
/// and Save is there from any step once nothing blocks. Dots on the rail mark
/// steps with changes (ink) or problems (danger). Closing with changes asks
/// first. One Save sends the whole choice in one request.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'choice_draft.dart';
import 'choices_providers.dart';
import 'preview_pane.dart';
import 'step_amount.dart';
import 'step_kind.dart';
import 'step_options.dart';
import 'step_prices.dart';
import 'step_review.dart';
import 'step_stock.dart';
import 'step_used_on.dart';

/// Opens the editor: [choiceId] null = a new choice. [itemId] = opened from
/// that drink (its templates, a new choice starts used on it; [isPrivate]
/// makes it private to it). [addOption] starts an existing list with a new,
/// empty add-on; [readOnly] is a look, with nothing to change and no Save.
/// Resolves with the saved choice, or null.
Future<ChoiceDraft?> showChoiceEditorDialog(
  BuildContext context, {
  String? choiceId,
  String? itemId,
  bool isPrivate = false,
  DraftStep? startOn,
  bool addOption = false,
  bool readOnly = false,
}) {
  final key = newChoiceEditorKey(
    choiceId: choiceId,
    itemId: itemId,
    isPrivate: isPrivate,
    addOption: addOption,
  );
  return showDashDialog<ChoiceDraft>(
    context,
    width: ChoiceEditorDialog.width,
    builder: (_) => ChoiceEditorDialog(
      editorKey: key,
      startOn: startOn,
      readOnly: readOnly,
    ),
  );
}

class ChoiceEditorDialog extends ConsumerStatefulWidget {
  const ChoiceEditorDialog({
    required this.editorKey,
    this.startOn,
    this.readOnly = false,
    super.key,
  });

  /// The wide dialog: rail, step and preview side by side.
  static const double width = 1120;

  final ChoiceEditorKey editorKey;

  /// Opens on this step instead of the default (Review for an existing
  /// choice, the first for a new one).
  final DraftStep? startOn;

  /// Seen without the right to edit.
  final bool readOnly;

  @override
  ConsumerState<ChoiceEditorDialog> createState() => _ChoiceEditorDialogState();
}

class _ChoiceEditorDialogState extends ConsumerState<ChoiceEditorDialog> {
  bool _started = false;

  @override
  Widget build(BuildContext context) {
    final key = widget.editorKey;
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final s = ref.watch(choiceEditorProvider(key));
    final ctl = ref.read(choiceEditorProvider(key).notifier);
    final steps = ctl.steps();
    final phone = DashBreakpoints.isPhone(context);

    // `startOn` once the choice has been read.
    if (!_started && s.ready && !s.loading) {
      _started = true;
      final want = widget.startOn;
      if (want != null && want != s.step) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) ctl.goTo(want);
        });
      }
    }

    Future<void> close() async {
      if (s.dirty && !widget.readOnly) {
        final ok = await showDashConfirm(
          context,
          title: t('choices.actions.discardTitle'),
          confirmLabel: t('choices.actions.discard'),
          cancelLabel: t('choices.actions.keepEditing'),
          destructive: true,
        );
        if (!ok || !context.mounted) return;
      }
      if (context.mounted) Navigator.of(context).pop();
    }

    Future<void> save() async {
      final ok = await ctl.save();
      if (!context.mounted) return;
      if (ok) {
        final saved = ref.read(choiceEditorProvider(key)).saved;
        DashToast.success(context, t('common.savedChanges'));
        Navigator.of(context).pop(saved);
      }
    }

    final i = steps.indexOf(s.step);
    final last = i == steps.length - 1;
    final isNew = s.draft?.isNew ?? true;
    final showSave = !widget.readOnly && s.ready && (last || !isNew);

    Widget content() {
      if (s.loading) {
        return const Center(child: CircularProgressIndicator());
      }
      if (s.loadFailed || s.draft == null) {
        return DashErrorState(
          title: t('choices.errors.saveFailed'),
          onRetry: ctl.load,
        );
      }
      final step = switch (s.step) {
        DraftStep.kind => StepKind(editorKey: key),
        DraftStep.options => StepOptions(editorKey: key),
        DraftStep.amount => StepAmount(editorKey: key),
        DraftStep.prices => StepPrices(editorKey: key),
        DraftStep.stock => StepStock(editorKey: key),
        DraftStep.usedOn => StepUsedOn(editorKey: key),
        DraftStep.review => StepReview(editorKey: key),
      };
      // Review only leads to the steps.
      return widget.readOnly && s.step != DraftStep.review
          ? ExcludeFocus(
              child: IgnorePointer(child: Opacity(opacity: 0.6, child: step)),
            )
          : step;
    }

    final rail = _Rail(editorKey: key, steps: steps, horizontal: phone);
    final showPane = s.ready && s.step != DraftStep.review;
    final height = (MediaQuery.sizeOf(context).height * 0.72).clamp(
      360.0,
      760.0,
    );

    final Widget body = phone
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              rail,
              const SizedBox(height: Space.md),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: Space.xl,
                    children: [
                      content(),
                      if (showPane) PreviewPane(editorKey: key),
                    ],
                  ),
                ),
              ),
            ],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.xl,
            children: [
              SizedBox(width: 180, child: rail),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsetsDirectional.only(end: Space.sm),
                  child: content(),
                ),
              ),
              if (showPane)
                SizedBox(
                  width: 300,
                  child: SingleChildScrollView(
                    child: PreviewPane(editorKey: key),
                  ),
                ),
            ],
          );

    return PopScope(
      canPop: !s.dirty || s.saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) close();
      },
      child: DashSurface(
        title: t(isNew ? 'choices.new' : 'choices.edit'),
        scrollable: false,
        onClose: close,
        body: SizedBox(
          height: height,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: body),
              if (s.saveError != null)
                Padding(
                  padding: const EdgeInsets.only(top: Space.sm),
                  child: Row(
                    key: const ValueKey('choice-save-error'),
                    spacing: Space.sm,
                    children: [
                      Expanded(
                        child: Text(
                          s.saveError!,
                          style: DashType.small.copyWith(color: c.danger),
                        ),
                      ),
                      if (s.changedElsewhere)
                        DashButton(
                          key: const ValueKey('choice-reload'),
                          label: t('choices.errors.reload'),
                          variant: DashButtonVariant.outline,
                          size: DashButtonSize.compact,
                          onPressed: ctl.load,
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [
          DashButton(
            key: const ValueKey('choice-cancel'),
            label: t(
              widget.readOnly ? 'common.close' : 'choices.actions.cancel',
            ),
            variant: DashButtonVariant.outline,
            onPressed: close,
          ),
          if (i > 0)
            DashButton(
              key: const ValueKey('choice-back'),
              label: t('choices.actions.back'),
              variant: DashButtonVariant.outline,
              onPressed: ctl.back,
            ),
          if (!last)
            DashButton(
              key: const ValueKey('choice-next'),
              label: t('choices.actions.next'),
              variant: showSave
                  ? DashButtonVariant.outline
                  : DashButtonVariant.primary,
              onPressed: s.ready && !ctl.nextBlocked ? ctl.next : null,
            ),
          if (showSave)
            DashButton(
              key: const ValueKey('choice-save'),
              label: s.saving
                  ? t('choices.actions.saving')
                  : t('choices.actions.save'),
              loading: s.saving,
              onPressed: ctl.canSave && (isNew || s.dirty) ? save : null,
            ),
        ],
      ),
    );
  }
}

/// The step rail: the steps in order with their dots.
class _Rail extends ConsumerWidget {
  const _Rail({
    required this.editorKey,
    required this.steps,
    required this.horizontal,
  });

  final ChoiceEditorKey editorKey;
  final List<DraftStep> steps;
  final bool horizontal;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final s = ref.watch(choiceEditorProvider(editorKey));
    final ctl = ref.read(choiceEditorProvider(editorKey).notifier);
    final isNew = s.draft?.isNew ?? true;
    final changed = s.changed;

    Widget item(DraftStep step) {
      final dirty = changed.contains(step);
      final canJump = s.ready && (!isNew || s.visited.contains(step));
      final current = s.step == step;
      return DashButton(
        key: ValueKey('choice-rail-${step.name}'),
        label: t(step.wordKey),
        semanticLabel: [
          t(step.wordKey),
          if (dirty) t('choices.actions.changed'),
        ].join(', '),
        variant: current
            ? DashButtonVariant.secondary
            : DashButtonVariant.ghost,
        size: DashButtonSize.compact,
        onPressed: canJump ? () => ctl.goTo(step) : null,
      );
    }

    Widget dot(DraftStep step) {
      final problem = anyBlocking(s.problems, step);
      final dirty = changed.contains(step);
      if (!problem && !dirty) return const SizedBox(width: 8, height: 8);
      return Container(
        key: ValueKey(
          'choice-dot-${step.name}-${problem ? 'problem' : 'changed'}',
        ),
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: problem ? c.danger : c.textPrimary,
        ),
      );
    }

    final entries = [
      for (final step in steps)
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: Space.xs,
          children: [
            Flexible(child: item(step)),
            dot(step),
          ],
        ),
    ];
    return horizontal
        ? SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(spacing: Space.xs, children: entries),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.xs,
            children: entries,
          );
  }
}
