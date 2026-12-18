/// Step 1, "What kind of choice?": the name (and its Arabic), pick-from-a-list
/// or an-amount-on-a-dial, the templates that fit (greyed with the reason
/// when they do not) and "copy another choice". The kind is locked once the
/// choice has been sold; switching asks first.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'choice_draft.dart';
import 'choice_widgets.dart';
import 'choice_wire.dart';
import 'choices_providers.dart';

class StepKind extends ConsumerWidget {
  const StepKind({required this.editorKey, super.key});

  final ChoiceEditorKey editorKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final s = ref.watch(choiceEditorProvider(editorKey));
    final d = s.draft;
    if (d == null) return const SizedBox.shrink();
    final ctl = ref.read(choiceEditorProvider(editorKey).notifier);
    final org = choiceOrgId(ref);
    final templates =
        ref.watch(choiceTemplatesProvider(editorKey.itemId)).value ??
        const <TemplateOfferRow>[];
    final locked = d.sold;

    Future<void> switchKind(DraftKind to) async {
      if (to == d.kind) return;
      if (!d.isNew || s.dirty) {
        final ok = await showDashConfirm(
          context,
          title: t('choices.kind.switchTitle'),
          description: t('choices.kind.switchBody'),
          confirmLabel: t('choices.kind.switch'),
          cancelLabel: t('choices.actions.cancel'),
          destructive: true,
        );
        if (!ok || !context.mounted) return;
      }
      ctl.edit((x) => x.switchedTo(to));
    }

    void useTemplate(TemplateOfferRow o) {
      final doc = o.doc;
      ctl.edit((x) => doc == null ? x.switchedTo(o.kind) : x.withTemplate(doc));
    }

    Widget templateButtons(DraftKind kind) {
      final offers = [
        for (final o in templates)
          if (o.kind == kind) o,
      ];
      if (offers.isEmpty) return const SizedBox.shrink();
      return Wrap(
        spacing: Space.sm,
        runSpacing: Space.sm,
        children: [
          for (final o in offers)
            DashButton(
              key: ValueKey('choice-template-${o.key}'),
              label: t('choices.template.${o.key}'),
              variant: o.key == d.template
                  ? DashButtonVariant.secondary
                  : DashButtonVariant.outline,
              size: DashButtonSize.compact,
              tooltip: o.fits || o.reason == null
                  ? null
                  : t('choices.template.why.${o.reason}'),
              onPressed: o.fits ? () => useTemplate(o) : null,
            ),
        ],
      );
    }

    final items = ref.orgItems(org);
    final owner = d.ownerItemId == null
        ? null
        : items.where((i) => i.id == d.ownerItemId).firstOrNull;
    final summaries = d.isNew && org != null
        ? ref
                  .watch(choicesListProvider((orgId: org, itemId: editorKey.itemId)))
                  .value ??
              const <ChoiceSummaryRow>[]
        : const <ChoiceSummaryRow>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        StepHeading(t('choices.kind.title')),
        if (d.ownerItemId != null)
          Note(
            t(
              'choices.kind.privateTo',
              args: {'item': owner?.name ?? ''},
            ),
          ),
        NamePair(
          label: t('choices.kind.name'),
          labelAr: t('choices.kind.nameAr'),
          en: d.name,
          ar: d.nameAr ?? '',
          enKey: const ValueKey('choice-name'),
          arKey: const ValueKey('choice-name-ar'),
          autofocus: d.isNew,
          maxLength: 80,
          onEn: (v) => ctl.edit((x) => x.copyWith(name: v)),
          onAr: (v) => ctl.edit(
            (x) => x.copyWith(nameAr: v.trim().isEmpty ? null : v),
          ),
        ),
        StepProblems(
          editorKey: editorKey,
          step: DraftStep.kind,
        ),
        DashRadioGroup<DraftKind>(
          key: const ValueKey('choice-kind'),
          value: d.kind,
          enabled: !locked,
          onChanged: switchKind,
          options: [
            DashOption(
              value: DraftKind.list,
              label: t('choices.kind.list'),
              hint: t('choices.kind.listHint'),
            ),
            DashOption(
              value: DraftKind.amount,
              label: t('choices.kind.amount'),
              hint: t('choices.kind.amountHint'),
            ),
          ],
        ),
        if (locked) Note(t('choices.kind.kindLocked'), warning: true),
        if (d.isNew) ...[
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.sm,
            children: [
              Text(
                t('choices.kind.templates'),
                style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              ),
              FieldLabel(t('choices.kind.list')),
              templateButtons(DraftKind.list),
              FieldLabel(t('choices.kind.amount')),
              templateButtons(DraftKind.amount),
            ],
          ),
          if (summaries.isNotEmpty)
            DashSelect<String>(
              key: const ValueKey('choice-copy'),
              semanticLabel: t('choices.kind.copy'),
              placeholder: t('choices.kind.copy'),
              searchable: true,
              searchPlaceholder: t('choices.kind.copy'),
              value: null,
              options: [
                for (final r in summaries)
                  DashOption(value: r.id, label: r.name),
              ],
              onChanged: (id) async {
                final src = await ref.read(choiceProvider(id).future);
                ctl.edit(
                  (x) => x.withTemplate(
                    src.copiedAsNew(ownerItemId: x.ownerItemId),
                  ),
                );
              },
            ),
        ],
      ],
    );
  }
}
