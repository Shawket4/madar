/// Factory today (`/factory/today`; web `today-page.tsx`): the figures, then
/// what is due, what is missing, what is in stock and what was made.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show FactoryToday, FinishedGoodRow, ShortageRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart'
    show firstPartyLinkProvider, linkOpenerProvider, productionOrigin;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../orders/new_order_dialog.dart';
import '../shared/factory_data.dart';
import '../shared/factory_lib.dart';
import '../shared/factory_widgets.dart';
import '../shared/page_parts.dart';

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
        final q = ref.watch(factoryTodayProvider(place.branchId));
        return FactoryView(
          description: place.branchName,
          primary: canCreate
              ? DashButton(
                  key: const ValueKey('today-make'),
                  label: t.f('factory.orders.new', 'New production order'),
                  icon: 'plus',
                  onPressed: () => makeProduct(context, ref, place),
                )
              : null,
          more: [
            // Production by Madar is the factory team's own web app (C7).
            DashAct(
              label: t.f('nav.productionOpen', 'Production by Madar'),
              icon: 'external-link',
              run: () => ref.read(linkOpenerProvider)(
                ref.read(firstPartyLinkProvider)(productionOrigin),
              ),
            ),
          ],
          figures: q.failedFirst ? null : TodayFigures(today: q.value),
          child: q.failedFirst
              ? DashErrorState(
                  message: errorMessage(q.error, t),
                  retrying: q.isLoading,
                  onRetry: () =>
                      ref.invalidate(factoryTodayProvider(place.branchId)),
                )
              : q.value == null
              ? const DashSkeleton(height: Space.xxl * 6, radius: Radii.card)
              : TodayBody(
                  data: q.value!,
                  onMake: canCreate
                      ? (id) => makeProduct(context, ref, place, productId: id)
                      : null,
                ),
        );
      },
    );
  }
}

/// New production order (of [productId] when a low product asked for it),
/// then the order's page.
Future<void> makeProduct(
  BuildContext context,
  WidgetRef ref,
  ReadyPlace place, {
  String? productId,
}) async {
  final id = await showNewOrderDialog(
    context,
    place: place,
    today: ref.read(formatProvider).businessDate(),
    productId: productId,
  );
  if (id != null && context.mounted) openProductionOrder(context, ref, id);
}

/// Due · low products · short ingredients · requests waiting · made so far.
class TodayFigures extends ConsumerWidget {
  const TodayFigures({required this.today, super.key});

  /// Null while it loads.
  final FactoryToday? today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final d = today;
    DashLedgerItem item(
      String key,
      String label,
      num? value, {
      bool warn = false,
      String? hint,
    }) => DashLedgerItem(
      key: key,
      label: label,
      value: value ?? 0,
      format: DashStatFormat.number,
      tone: warn ? DashTone.warning : DashTone.neutral,
      loading: d == null,
      hint: hint,
    );
    return DashFigures(
      key: const ValueKey('today-figures'),
      items: [
        item('due', t.f('factory.today.dueToday', 'Due today'), d?.due.length),
        item(
          'low',
          t.f('factory.today.lowGoods', 'Products running low'),
          d?.finishedGoods.where((g) => g.low).length,
          warn: true,
        ),
        item(
          'short',
          t.f('factory.today.ingredientsShort', 'Short ingredients'),
          d == null ? null : shortItemCount(d.shortages),
          warn: true,
        ),
        item(
          'requests',
          t.f('factory.today.requestsWaiting', 'Requests waiting for you'),
          d?.requestsWaiting,
          hint: (d?.dispatchQueue ?? 0) > 0
              ? '${t.f('factory.today.dispatchQueue', 'Waiting to be sent')}: '
                    '${f.fmtNumber(d!.dispatchQueue)}'
              : null,
        ),
        item(
          'made',
          t.f('factory.today.madeSoFar', 'Made so far today'),
          d?.madeTodayTotal,
        ),
      ],
    );
  }
}

/// How many ingredients are short, whatever they are short for.
int shortItemCount(List<ShortageRow> rows) =>
    {for (final r in rows) r.orgIngredientId}.length;

class TodayBody extends ConsumerWidget {
  const TodayBody({required this.data, required this.onMake, super.key});

  final FactoryToday data;

  /// Makes a low product; null: this person may not.
  final ValueChanged<String>? onMake;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final d = data;
    Widget section(
      String key,
      String title, {
      required String empty,
      required List<Widget> rows,
      int? count,
      Widget? trailing,
    }) => Column(
      key: ValueKey('today-$key'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.md,
      children: [
        DashSectionHeader(title: title, count: count, trailing: trailing),
        rows.isEmpty
            ? DashCard(
                child: Text(
                  empty,
                  style: DashType.body.copyWith(color: c.textSecondary),
                ),
              )
            : DashListCard(children: rows),
      ],
    );

    final due = section(
      'due',
      t.f('factory.today.dueToday', 'Due today'),
      count: d.due.length,
      empty: t.f(
        'factory.today.dueEmpty',
        'Nothing is due today. Make a product whenever you choose.',
      ),
      rows: [
        for (final o in d.due)
          DashListRow(
            key: ValueKey('due-${o.id}'),
            title: '${ltr(o.reference)} · ${o.outputName}',
            meta: qtyWithUnit(f, o.plannedQty, o.unit),
            trailing: OrderStatusPill(o.status.value),
            onTap: () => openProductionOrder(context, ref, o.id),
          ),
      ],
    );

    final groups = shortageGroups(d.shortages);
    final short = Column(
      key: const ValueKey('today-shortages'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.md,
      children: [
        DashSectionHeader(
          title: t.f('factory.today.ingredientsShort', 'Short ingredients'),
          count: shortItemCount(d.shortages),
        ),
        if (groups.isEmpty)
          DashCard(
            child: Text(
              t.f('factory.today.allInStock', 'Every ingredient is in stock.'),
              style: DashType.body.copyWith(color: c.textSecondary),
            ),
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
            style: DashType.bodyMedium.copyWith(color: c.textPrimary),
          ),
          DashListCard(
            children: [
              for (final r in g.rows)
                DashListRow(
                  title: r.name,
                  meta: t.f(
                    'factory.today.needHave',
                    'need {{need}}, have {{have}}',
                    args: {
                      'need': qtyWithUnit(f, r.need, r.unit),
                      'have': qtyWithUnit(f, r.onHand, r.unit),
                    },
                  ),
                  trailing: DashStatusPill(
                    label: t.f(
                      'factory.today.shortBy',
                      'Short {{qty}}',
                      args: {'qty': qtyWithUnit(f, r.short, r.unit)},
                    ),
                    tone: DashTone.danger,
                    small: true,
                  ),
                ),
            ],
          ),
        ],
      ],
    );

    final goods = section(
      'goods',
      t.f('factory.today.finishedGoods', 'Finished goods in stock'),
      count: d.finishedGoods.length,
      empty: t.f('factory.today.noGoods', 'No finished goods in stock yet.'),
      rows: [for (final g in d.finishedGoods) _good(t, f, g)],
    );

    final made = section(
      'made',
      t.f('factory.today.madeSoFar', 'Made so far today'),
      empty: t.f('factory.today.noneMade', 'Nothing has been made today yet.'),
      trailing: DashButton(
        key: const ValueKey('today-transfers'),
        label: t.f('factory.today.openTransfers', 'Open transfers'),
        variant: DashButtonVariant.outline,
        size: DashButtonSize.compact,
        trailingIcon: DashIcon.forward(context),
        to: '/inventory/transfers',
        onPressed: () => context.go(context.scopedTo('/inventory/transfers')),
      ),
      rows: [
        for (final m in d.madeToday)
          DashListRow(
            title: m.name,
            value: qtyWithUnit(f, m.goodQty, m.unit),
            numericValue: true,
          ),
      ],
    );

    Widget column(List<Widget> children) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xl,
      children: children,
    );
    return MediaQuery.sizeOf(context).width >= DashBreakpoints.lg
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.xl,
            children: [
              Expanded(child: column([due, goods])),
              Expanded(child: column([short, made])),
            ],
          )
        : column([due, short, goods, made]);
  }

  Widget _good(Translator t, DashFormat f, FinishedGoodRow g) {
    final age = g.ageState?.value;
    final note = g.oldestInOn != null
        ? t.f(
            'factory.today.madeOn',
            'made {{date}}',
            args: {'date': dayLabel(f, g.oldestInOn)},
          )
        : g.expiresOn != null
        ? t.f(
            'factory.today.useBy',
            'use by {{date}}',
            args: {'date': dayLabel(f, g.expiresOn)},
          )
        : null;
    final make = onMake;
    DashStatusPill pill(String key, String en, DashTone tone) =>
        DashStatusPill(label: t.f(key, en), tone: tone, small: true);
    return DashListRow(
      key: ValueKey('good-${g.orgIngredientId}'),
      title: g.name,
      meta: [qtyWithUnit(f, g.onHand, g.unit), ?note].join(' · '),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: Space.xs,
        children: [
          if (g.low) pill('factory.today.low', 'Low', DashTone.warning),
          if (age == 'expiring_today')
            pill(
              'factory.today.expiringToday',
              'Expiring today',
              DashTone.warning,
            ),
          if (age == 'expired')
            pill('factory.today.expired', 'Expired', DashTone.danger),
          if (make != null && g.low)
            DashIconButton(
              key: ValueKey('good-make-${g.orgIngredientId}'),
              icon: 'plus',
              semanticLabel:
                  '${t.f('factory.orders.new', 'New production order')}: '
                  '${g.name}',
              onPressed: () => make(g.orgIngredientId),
            ),
        ],
      ),
    );
  }
}
