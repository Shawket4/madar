import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tayar/data/models.dart';
import 'package:tayar/state/providers.dart';
import 'package:tayar/widgets.dart';
import 'package:tayar/words.dart';

/// Finished orders, newest first, under their day.
class HistoryTab extends ConsumerWidget {
  const HistoryTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final done = ref.watch(riderProvider.select((s) => s.done));
    final shown = ref.watch(riderProvider.select((s) => s.showsHistory));
    final now = ref.read(backendProvider).now();
    if (done.isEmpty) {
      return EmptyState(
        icon: 'bicycle',
        title: context.tr(shown ? 'history.none' : 'history.hidden'),
        message: shown ? context.tr('history.none_help') : null,
      );
    }
    final days = <List<RiderOrder>>[];
    for (final o in done) {
      if (days.isNotEmpty && sameDay(days.last.first.doneAt!, o.doneAt!)) {
        days.last.add(o);
      } else {
        days.add([o]);
      }
    }
    return TayarPage(
      children: [
        for (final day in days) ...[
          MadarSectionHeader(text: _day(context, day.first.doneAt!, now)),
          MadarCard(
            flush: true,
            clip: true,
            child: Column(
              children: [
                for (final (i, o) in day.indexed) ...[
                  if (i > 0) const MadarHairline.row(),
                  _Row(o),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  static String _day(BuildContext context, DateTime day, DateTime now) {
    if (sameDay(day, now)) return context.tr('history.today');
    if (sameDay(day, DateTime(now.year, now.month, now.day - 1))) {
      return context.tr('history.yesterday');
    }
    // `12 Sep · 06:02 PM`: the day is the part before the dot.
    return MadarFormat.stamp(day, now, locale: context.lang).split(' · ').first;
  }
}

class _Row extends StatelessWidget {
  const _Row(this.order);

  final RiderOrder order;

  @override
  Widget build(BuildContext context) {
    final at = order.doneAt!;
    return MadarListRow.bill(
      title: order.branch.org.name.on(context),
      meta: [
        ?order.drop.area?.on(context),
        MadarFormat.clock(at.hour, at.minute, locale: context.lang),
      ].join(' · '),
      minor: order.stage == RideStage.delivered ? order.total : null,
      currency: currency,
      status: stageStatus(context, order),
      onTap: () => unawaited(context.push('/order/${order.id}')),
    );
  }
}
