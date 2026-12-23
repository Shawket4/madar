/// A combo's mix (REP-BUN-013…017, `features/reports/bundles/mix-dialog.tsx`):
/// per slot, what customers picked, at which size, how often, and what the
/// upgrades brought in.
library;

import 'package:dashboard_api/dashboard_api.dart' show MixPick, MixSlot;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/report_shared.dart';
import 'combos_reads.dart';

/// The combo slot label of a single-size pick (`ONE_SIZE`).
const String _oneSize = 'one_size';

/// `sizeLabelText`: `one_size` reads "Standard"; any other label as stored.
String sizeLabelText(Translator t, String label) =>
    label == _oneSize ? t('combos.oneSize') : label;

class BundlesMixDialog extends ConsumerWidget {
  const BundlesMixDialog({required this.name, required this.query, super.key});

  static Future<void> show(
    BuildContext context, {
    required String name,
    required ComboMixQuery query,
  }) => DashDialog.show<void>(
    context,
    size: DashDialogSize.lg,
    builder: (_) => BundlesMixDialog(name: name, query: query),
  );

  /// The combo's name in the active language.
  final String name;
  final ComboMixQuery query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final q = ref.watch(comboMixProvider(query));
    final Widget body;
    if (q.awaitingFirst) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          for (var i = 0; i < 4; i++) const DashSkeleton(height: Space.xxl),
        ],
      );
    } else if (q.failed || q.value == null) {
      body = DashErrorState(
        framed: false,
        retryLabel: t('common.retry'),
        retrying: q.isLoading,
        onRetry: () => ref.invalidate(comboMixProvider(query)),
      );
    } else if (q.value!.slots.isEmpty) {
      body = Text(
        t('reports.bundles.mixEmpty'),
        style: DashType.body.copyWith(color: context.madarColors.textSecondary),
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg + Space.xs,
        children: [for (final s in q.value!.slots) _SlotSection(slot: s)],
      );
    }
    return DashDialog(
      title: t('reports.bundles.mixTitle', args: {'name': name}),
      description: t('reports.bundles.mixHint'),
      children: [body],
    );
  }
}

/// One slot: its name as a heading, then Pick / Times / Share / Extras.
class _SlotSection extends ConsumerWidget {
  const _SlotSection({required this.slot});

  final MixSlot slot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final slotName = translatedName(slot.name, slot.nameTranslations, t.lang);
    final total = slot.picks.fold<int>(0, (n, p) => n + p.count);
    // Most-picked first (a stable sort keeps the server's order on a tie).
    final picks = [...slot.picks];
    mergeSortPicks(picks);
    return Semantics(
      container: true,
      label: slotName,
      explicitChildNodes: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          Semantics(
            header: true,
            child: Text(
              slotName,
              style: DashType.bodyStrong.copyWith(color: c.textPrimary),
            ),
          ),
          DashSheetTable(
            compact: true,
            columns: [
              DashSheetColumn(t('reports.bundles.mixItem')),
              DashSheetColumn(t('reports.bundles.mixCount'), figures: true),
              DashSheetColumn(t('reports.bundles.mixShare'), figures: true),
              DashSheetColumn(t('reports.bundles.mixExtra'), figures: true),
            ],
            rows: [
              for (final p in picks)
                DashSheetRow([
                  _PickName(pick: p),
                  f.fmtNumber(p.count),
                  f.fmtShare(p.count, total),
                  if (p.surchargeTotal > 0)
                    f.fmtMoney(p.surchargeTotal)
                  else
                    '—',
                ]),
            ],
          ),
        ],
      ),
    );
  }
}

/// "Burger · Large": the pick in the active language, its size muted.
class _PickName extends ConsumerWidget {
  const _PickName({required this.pick});

  final MixPick pick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final size = pick.sizeLabel;
    return Text.rich(
      TextSpan(
        text: translatedName(pick.name, pick.nameTranslations, t.lang),
        children: [
          if (size != null && size.isNotEmpty)
            TextSpan(
              text: ' · ${sizeLabelText(t, size)}',
              style: TextStyle(color: c.textSecondary),
            ),
        ],
      ),
      style: DashType.body.copyWith(color: c.textPrimary),
    );
  }
}

/// Sorts [picks] by count, most first, keeping the server's order on a tie
/// (`[...s.picks].sort((a, b) => b.count - a.count)` is stable).
void mergeSortPicks(List<MixPick> picks) {
  final indexed = [for (final (i, p) in picks.indexed) (i, p)]
    ..sort((a, b) {
      final d = b.$2.count.compareTo(a.$2.count);
      return d != 0 ? d : a.$1.compareTo(b.$1);
    });
  for (var i = 0; i < picks.length; i++) {
    picks[i] = indexed[i].$2;
  }
}
