/// Factory today (`/factory/today`; `factory-today.html`): the finished goods
/// in stock (low, made, expiring), the ingredients short for a batch, the
/// requests waiting, what is due today and what was made so far, with Make.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show FactoryToday, FinishedGoodRow, ShortageRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show
    firstPartyLinkProvider,
    linkOpenerProvider,
    productionOrigin;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../orders/new_order_dialog.dart';
import '../orders/order_drawer.dart';
import '../shared/factory_data.dart';
import '../shared/factory_lib.dart';
import '../shared/factory_widgets.dart';

/// The shortages grouped by what they are short for (an order, or one batch
/// of a low product), in the server's order.
List<({String title, bool forOrder, List<ShortageRow> rows})> shortageGroups(
  List<ShortageRow> rows,
) {
  final groups = <String, List<ShortageRow>>{};
  for (final r in rows) {
    groups.putIfAbsent(r.orderId ?? 'item:${r.outputItemId}', () => []).add(r);
  }
  return [
    for (final g in groups.values)
      (
        title: g.first.reference ?? g.first.outputName,
        forOrder: g.first.orderId != null,
        rows: g,
      ),
  ];
}

class TodayPage extends ConsumerWidget {
  const TodayPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return FactoryPage(
      title: t.f('factory.today.title', 'Factory today'),
      view: (context, ref, place) {
        final canCreate = ref.watch(
          authzProvider.select((a) => a.can(Cap.productionOrdersCreate)),
        );
        final today = ref.watch(formatProvider).businessDate();
        return (
          tabs: null,
          actions: [
            // Production by Madar is the factory team's own web app (C7).
            DashButton(
              key: const ValueKey('today-production-open'),
              label: t.f('nav.productionOpen', 'Production by Madar'),
              icon: 'external-link',
              variant: DashButtonVariant.outline,
              onPressed: () => ref.read(linkOpenerProvider)(
                ref.read(firstPartyLinkProvider)(productionOrigin),
              ),
            ),
            if (canCreate)
              DashButton(
                key: const ValueKey('today-make'),
                label: t.f('factory.today.make', 'Make'),
                icon: 'plus',
                onPressed: () async {
                  final id = await showNewOrderDialog(
                    context,
                    place: place,
                    today: today,
                  );
                  if (id != null && context.mounted) {
                    await showOrderDrawer(
                      context,
                      orderId: id,
                      place: place,
                      today: today,
                    );
                  }
                },
              ),
          ],
          body: TodayBody(place: place, today: today),
        );
      },
    );
  }
}

class TodayBody extends ConsumerWidget {
  const TodayBody({required this.place, required this.today, super.key});

  final ReadyPlace place;
  final String today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final q = ref.watch(factoryTodayProvider(place.branchId));
    final d = q.value;
    if (d == null) {
      return q.failedFirst
          ? DashErrorState(
              message: errorMessage(q.error, t),
              retrying: q.isLoading,
              onRetry: () =>
                  ref.invalidate(factoryTodayProvider(place.branchId)),
            )
          : const DashCard(child: DashSkeleton(width: Space.xxl * 6));
    }
    final wide = MediaQuery.sizeOf(context).width >= DashBreakpoints.lg;
    final left = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xl,
      children: [
        _FinishedGoods(data: d),
        _Shortages(data: d),
      ],
    );
    final right = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xl,
      children: [
        _Requests(data: d),
        _DueToday(data: d, place: place, today: today),
        _MadeToday(data: d),
      ],
    );
    return wide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.xl,
            children: [
              Expanded(flex: 3, child: left),
              Expanded(flex: 2, child: right),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.xl,
            children: [left, right],
          );
  }
}

class _FinishedGoods extends ConsumerWidget {
  const _FinishedGoods({required this.data});

  final FactoryToday data;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    Widget row(FinishedGoodRow g) {
      final age = g.ageState?.value;
      final notes = [
        if (g.oldestInOn != null)
          t.f(
            'factory.today.madeOn',
            'made {{date}}',
            args: {'date': dayLabel(f, g.oldestInOn)},
          ),
        if (g.expiresOn != null && age == 'fresh')
          t.f(
            'factory.today.useBy',
            'use by {{date}}',
            args: {'date': dayLabel(f, g.expiresOn)},
          ),
      ];
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.sm),
        child: Row(
          key: ValueKey('good-${g.orgIngredientId}'),
          spacing: Space.sm,
          children: [
            Expanded(
              child: Wrap(
                spacing: Space.sm,
                runSpacing: Space.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(g.name, style: DashType.bodyMedium),
                  Text(
                    qtyWithUnit(f, g.onHand, g.unit),
                    style: DashType.body.copyWith(color: c.textSecondary),
                  ),
                  if (notes.isNotEmpty)
                    Text(
                      notes.join(' · '),
                      style: DashType.small.copyWith(color: c.textMuted),
                    ),
                ],
              ),
            ),
            if (g.low)
              DashStatusPill(
                label: t.f('factory.today.low', 'Low'),
                tone: DashTone.danger,
                small: true,
              ),
            if (age == 'expiring_today')
              DashStatusPill(
                label: t.f('factory.today.expiringToday', 'Expiring today'),
                tone: DashTone.warning,
                small: true,
              ),
            if (age == 'expired')
              DashStatusPill(
                label: t.f('factory.today.expired', 'Expired'),
                tone: DashTone.danger,
                small: true,
              ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        DashSectionHeader(
          title: t.f('factory.today.finishedGoods', 'Finished goods in stock'),
        ),
        data.finishedGoods.isEmpty
            ? DashEmptyState(
                icon: 'layers',
                title: t.f('factory.products.noRecipe', 'No recipe yet'),
              )
            : DashCard(
                key: const ValueKey('today-goods'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [for (final g in data.finishedGoods) row(g)],
                ),
              ),
      ],
    );
  }
}

class _Shortages extends ConsumerWidget {
  const _Shortages({required this.data});

  final FactoryToday data;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final groups = shortageGroups(data.shortages);
    return DashCard(
      key: const ValueKey('today-shortages'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          if (groups.isEmpty)
            Text(
              t.f('factory.today.allInStock', 'Every ingredient is in stock.'),
              style: DashType.body.copyWith(color: c.textMuted),
            ),
          for (final g in groups) ...[
            Text(
              g.forOrder
                  ? t.f(
                      'factory.today.forOrder',
                      'For {{ref}}',
                      args: {'ref': ltr(g.title)},
                    )
                  : t.f(
                      'factory.today.batchFor',
                      'Ingredients for a batch of {{product}}',
                      args: {'product': g.title},
                    ),
              style: DashType.bodyMedium,
            ),
            for (final r in g.rows)
              Row(
                spacing: Space.sm,
                children: [
                  Expanded(
                    child: Text(
                      '${r.name} · ${t.f('factory.today.needHave', 'need {{need}}, have {{have}}', args: {'need': qtyWithUnit(f, r.need, r.unit), 'have': qtyWithUnit(f, r.onHand, r.unit)})}',
                    ),
                  ),
                  DashStatusPill(
                    label: t.f(
                      'factory.today.shortBy',
                      'Short {{qty}}',
                      args: {'qty': qtyWithUnit(f, r.short, r.unit)},
                    ),
                    tone: DashTone.danger,
                    small: true,
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}

class _Requests extends ConsumerWidget {
  const _Requests({required this.data});

  final FactoryToday data;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        DashStatCard(
          key: const ValueKey('today-requests'),
          label: t.f(
            'factory.today.requestsWaiting',
            'Requests waiting for you',
          ),
          value: data.requestsWaiting,
          to: '/inventory/transfers',
          icon: 'arrow-left-right',
        ),
        if (data.requestsWaiting == 0)
          Text(
            t.f(
              'factory.today.requestsEmpty',
              'None yet. Requests are filled from factory stock.',
            ),
            style: DashType.small.copyWith(color: c.textMuted),
          ),
        if (data.dispatchQueue > 0)
          DashStatCard(
            key: const ValueKey('today-dispatch'),
            label: t.f('factory.today.dispatchQueue', 'Waiting to be sent'),
            value: data.dispatchQueue,
            to: '/inventory/transfers',
          ),
      ],
    );
  }
}

class _DueToday extends ConsumerWidget {
  const _DueToday({
    required this.data,
    required this.place,
    required this.today,
  });

  final FactoryToday data;
  final ReadyPlace place;
  final String today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        DashSectionHeader(
          title: t.f('factory.today.dueToday', 'Due today'),
          count: data.due.length,
        ),
        if (data.due.isEmpty)
          Text(
            t.f(
              'factory.today.dueEmpty',
              'No production orders yet. Make a product whenever you choose.',
            ),
            style: DashType.small.copyWith(color: c.textMuted),
          ),
        for (final o in data.due)
          DashListRow(
            key: ValueKey('due-${o.id}'),
            title: '${o.reference} · ${o.outputName}',
            meta: qtyWithUnit(f, o.plannedQty, o.unit),
            trailing: OrderStatusPill(o.status.value),
            onTap: () => showOrderDrawer(
              context,
              orderId: o.id,
              place: place,
              today: today,
            ),
          ),
      ],
    );
  }
}

class _MadeToday extends ConsumerWidget {
  const _MadeToday({required this.data});

  final FactoryToday data;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final unit = data.madeToday.isEmpty ? null : data.madeToday.first.unit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        DashStatCard(
          key: const ValueKey('today-made'),
          label: t.f('factory.today.madeSoFar', 'Made so far today'),
          valueText: qtyWithUnit(f, data.madeTodayTotal, unit),
        ),
        for (final m in data.madeToday)
          DashSummaryLine(
            label: m.name,
            value: qtyWithUnit(f, m.goodQty, m.unit),
          ),
      ],
    );
  }
}
