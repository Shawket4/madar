/// The live preview beside (or, on a phone, below) the steps: the till's
/// sheet and the storefront's sheet of the choice as it stands, from
/// `POST /choices/preview` (the same rule that prices a sale).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'choice_draft.dart';
import 'choice_wire.dart';
import 'choices_providers.dart';

/// One sheet as a customer or a teller sees it.
class PreviewSheetView extends ConsumerWidget {
  const PreviewSheetView({
    required this.heading,
    required this.sheet,
    this.sheetKey,
    super.key,
  });

  final String heading;
  final PreviewSheetData sheet;
  final Key? sheetKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final cur = t('choices.prices.currency');
    final capKey = 'choices.preview.caption.${sheet.caption}';
    final caption = t.exists(capKey)
        ? t(capKey, args: {'min': sheet.min ?? 0, 'max': sheet.max ?? 0})
        : sheet.caption;
    final dial = sheet.dial;
    return DashCard(
      key: sheetKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.xs,
        children: [
          Text(
            heading,
            style: DashType.smallMedium.copyWith(color: c.textSecondary),
          ),
          Row(
            spacing: Space.sm,
            children: [
              Expanded(
                child: Text(
                  sheet.title,
                  style: DashType.bodyStrong.copyWith(color: c.textPrimary),
                ),
              ),
              DashBadge(
                sheet.required
                    ? t('choices.preview.required')
                    : t('choices.preview.optional'),
                outline: true,
              ),
            ],
          ),
          Text(
            caption,
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
          for (final r in sheet.rows)
            Row(
              spacing: Space.sm,
              children: [
                Expanded(
                  child: Text(
                    r.label,
                    style: DashType.body.copyWith(color: c.textPrimary),
                  ),
                ),
                if (r.price != null && r.price! != 0)
                  Text(
                    '+${egpText(r.price!)} $cur',
                    textDirection: TextDirection.ltr,
                    style: DashType.small.copyWith(color: c.textSecondary),
                  )
                else if (r.amount != null)
                  Text(
                    amountText(r.amount!),
                    textDirection: TextDirection.ltr,
                    style: DashType.small.copyWith(color: c.textSecondary),
                  ),
              ],
            ),
          if (dial != null)
            Text(
              '${amountText(dial.min)} – ${amountText(dial.max)} '
              '${dial.unit ?? ''} · ${amountText(dial.start)}',
              textDirection: TextDirection.ltr,
              style: DashType.small.copyWith(color: c.textSecondary),
            ),
        ],
      ),
    );
  }
}

class PreviewPane extends ConsumerWidget {
  const PreviewPane({required this.editorKey, super.key});

  final ChoiceEditorKey editorKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final p = ref.watch(choicePreviewProvider(editorKey));
    final data = p.data;
    return Column(
      key: const ValueKey('choice-preview'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        Text(
          t('choices.preview.title'),
          style: DashType.sectionTitle.copyWith(color: c.textPrimary),
        ),
        if (p.loading)
          Text(
            t('choices.preview.loading'),
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
        if (p.failed && data == null)
          Text(
            t('choices.preview.unavailable'),
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
        if (data != null) ...[
          PreviewSheetView(
            sheetKey: const ValueKey('choice-preview-till'),
            heading: t('choices.review.till'),
            sheet: data.till,
          ),
          PreviewSheetView(
            sheetKey: const ValueKey('choice-preview-storefront'),
            heading: t('choices.review.storefront'),
            sheet: data.storefront,
          ),
        ],
      ],
    );
  }
}
