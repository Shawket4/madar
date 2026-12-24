import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tayar/core/tayar_core.dart';
import 'package:tayar/providers.dart';
import 'package:tayar/screens/orders.dart';
import 'package:tayar/widgets/widgets.dart';

/// What to bring the cashier, line by line, and the receipts of what was
/// brought today.
class CashTab extends ConsumerWidget {
  const CashTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final p = ref.watch(pictureProvider);
    final note = nothingYet(p) ? whyNothing(ref, p) : p.note;
    return MadarPageScaffold(
      safeTop: false,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Bring(p),
          Expanded(
            child: MadarRefresh(
              onRefresh: ref.read(pictureProvider.notifier).refresh,
              child: PageList(
                children: [
                  for (final n in p.notices) PocketCard(n),
                  if (note != null) ListNote(note),
                  if (p.bring.isNotEmpty) _Lines(p.bring),
                  if (p.doneToday > 0)
                    Fact(
                      ref.tr('tayar.cash.done_today', {
                        'count': '${p.doneToday}',
                      }),
                      glyph: MadarGlyph.checkCircle,
                      color: c.textPrimary,
                    ),
                  if (p.counts.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsetsDirectional.only(top: Space.sm),
                      child: MadarSectionHeader(
                        text: ref.tr('tayar.cash.counts'),
                      ),
                    ),
                    for (final n in p.counts) Receipt(n, key: ValueKey(n.id)),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The one figure to bring, on ink: what the rider took at the doors. While
/// they took nothing yet, what is still to collect stands there.
class _Bring extends ConsumerWidget {
  const _Bring(this.picture);

  final Picture picture;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flat = lying(context);
    final Picture(:bringMinor, :stillMinor, :bringLabel, :stillLabel) = picture;
    return InkHead(
      builder: (context) {
        final c = context.madarColors;
        if (bringMinor == 0 && stillMinor == 0) {
          return Padding(
            padding: const EdgeInsetsDirectional.only(
              top: Space.xs,
              bottom: Space.lg,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.xs,
              children: [
                Text(
                  ref.tr('tayar.cash.none'),
                  style: MadarType.h2.copyWith(
                    height: 1.25,
                    letterSpacing: 0,
                    color: c.textPrimary,
                  ),
                ),
                if (!flat)
                  Text(
                    ref.tr('tayar.cash.none_help'),
                    style: MadarType.body.copyWith(color: c.textSecondary),
                  ),
              ],
            ),
          );
        }
        final took = bringMinor > 0;
        final money = took ? bringLabel : stillLabel;
        final label = Text(
          ref.tr(took ? 'tayar.cash.bring' : 'tayar.cash.still'),
          style: MadarType.title.copyWith(color: c.textSecondary),
        );
        final figure = AnimatedSwitcher(
          duration: motionReduced(context)
              ? Duration.zero
              : MotionSpec.standardDuration,
          layoutBuilder: (now, before) => Stack(
            alignment: AlignmentDirectional.centerStart,
            children: [...before, ?now],
          ),
          child: Amount(money, key: ValueKey(money), size: flat ? 34 : 46),
        );
        final still = took && stillMinor > 0
            ? Text(
                ref.tr('tayar.cash.still_line', {'amount': tight(stillLabel)}),
                style: MadarType.title.copyWith(color: c.textPrimary),
              )
            : null;
        return Padding(
          padding: EdgeInsetsDirectional.only(
            bottom: flat ? Space.sm : Space.lg,
          ),
          child: flat
              ? Row(
                  spacing: Space.lg,
                  children: [
                    label,
                    Flexible(child: figure),
                    if (still != null) Flexible(child: still),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [label, figure, ?still],
                ),
        );
      },
    );
  }
}

/// Order by order: the cash, what is not cash, the bags to bring back; then
/// what nothing was said about, which is not in the figure.
class _Lines extends ConsumerWidget {
  const _Lines(this.lines);

  final List<BringLine> lines;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    List<BringLine> of(BringKind kind) => [
      for (final l in lines)
        if (l.kind == kind) l,
    ];
    final other = of(BringKind.notCash);
    final paid = {
      for (final s in ref.watch(pictureProvider).stops)
        if (s.paid) s.id,
    };
    final groups = [
      (null, of(BringKind.cash), false),
      (
        'tayar.cash.not_cash',
        other,
        // What was paid before it left has nothing left to arrive.
        other.any((l) => !paid.contains(l.orderId)),
      ),
      ('tayar.orders.to_bring', of(BringKind.bag), false),
      ('tayar.order.still', of(BringKind.stillOut), false),
    ].where((g) => g.$2.isNotEmpty).toList();
    return MadarCard.column(
      padding: const EdgeInsetsDirectional.all(Space.lg),
      children: [
        for (final (title, group, checked) in groups) ...[
          if (group != groups.first.$2) const MadarHairline(light: true),
          if (title != null) MadarSectionHeader(text: ref.tr(title)),
          for (final l in group) _Line(l),
          if (checked)
            Text(
              ref.tr('tayar.door.shop_checks'),
              style: MadarType.body.copyWith(color: c.textSecondary),
            ),
        ],
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.line);

  final BringLine line;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final amount = line.amountLabel.isEmpty
        ? null
        : Text(
            line.amountLabel,
            style: MadarType.numLg.copyWith(color: c.textPrimary),
          );
    final big = bigText(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.md,
      children: [
        BagNumber(line.number, quiet: true),
        Expanded(
          child: Padding(
            padding: const EdgeInsetsDirectional.only(top: 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  line.what,
                  style: MadarType.title.copyWith(
                    fontWeight: FontWeight.w500,
                    color: c.textPrimary,
                  ),
                ),
                if (big) ?amount,
              ],
            ),
          ),
        ),
        if (!big && amount != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(top: 2),
            child: amount,
          ),
      ],
    );
  }
}
