import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tayar/data/models.dart';
import 'package:tayar/screens/order_map.dart';
import 'package:tayar/map.dart';
import 'package:tayar/state/providers.dart';
import 'package:tayar/widgets.dart';
import 'package:tayar/words.dart';

/// One order: the stop to head for now, then everything else about it, with
/// the one next step under the thumb.
class OrderScreen extends ConsumerWidget {
  const OrderScreen(this.id, {super.key});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final order = ref.watch(riderProvider.select((s) => s.order(id)));
    void back() => context.canPop() ? context.pop() : context.go('/orders');
    if (order == null) {
      return MadarPageScaffold(
        title: context.tr('order.title', {'ref': MadarFormat.ltr(id)}),
        onBack: back,
        body: EmptyState(
          icon: 'bicycle',
          title: context.tr('order.gone'),
          actionLabel: context.tr('back'),
          onAction: back,
        ),
      );
    }
    final pickup = _Pickup(order);
    final drop = _Drop(order);
    return MadarPageScaffold(
      // The bare number: beside its status it must fit a small phone.
      title: MadarFormat.ltr('#${order.ref}'),
      subtitle: context.tr('order.from_${order.source.name}'),
      onBack: back,
      width: MadarContentWidth.form,
      bodyInset: false,
      actions: [MadarStatusPill(stageStatus(context, order))],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: TayarPage(
              children: [
                if (order.failReason != null)
                  NoticeBanner(
                    text: context.tr('fail.${order.failReason!.name}'),
                    tone: ChipTone.danger,
                    icon: 'exclamationmark.circle',
                  ),
                if (order.stage.isActive && ref.watch(mapViewProvider) != null)
                  OrderMapCard(order),
                // The stop the rider is heading for comes first.
                if (order.stage == RideStage.pickedUp) ...[
                  drop,
                  pickup,
                ] else ...[
                  pickup,
                  drop,
                ],
                _Bag(order),
                if (order.stage == RideStage.accepted)
                  _GiveBack(order, onGone: back),
                if (order.stage == RideStage.pickedUp) _CouldNotDeliver(order),
              ],
            ),
          ),
          if (order.stage.isActive) _NextStep(order),
        ],
      ),
    );
  }
}

class _Pickup extends ConsumerWidget {
  const _Pickup(this.order);

  final RiderOrder order;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final b = order.branch;
    final readyAt = order.readyAt;
    return _StopCard(
      icon: 'storefront',
      heading: context.tr(
        order.stage == RideStage.returning ? 'order.return_to' : 'order.pickup',
      ),
      title: '${b.org.name.on(context)} · ${b.name.on(context)}',
      address: b.address?.on(context),
      extra: [
        if (order.stage == RideStage.accepted &&
            !order.shopReady &&
            readyAt != null)
          Text(
            context.tr('order.ready_at', {
              'time': MadarFormat.isolate(
                MadarFormat.clock(
                  readyAt.hour,
                  readyAt.minute,
                  locale: context.lang,
                ),
              ),
            }),
            style: MadarType.bodySm.copyWith(color: c.warning),
          ),
      ],
      actions: order.stage.isActive
          ? [
              if (b.at != null)
                _LinkButton(
                  label: context.tr('order.directions'),
                  icon: 'navigation',
                  onTap: () => unawaited(
                    ref.directions(context, order, toCustomer: false),
                  ),
                ),
              if (b.phone case final phone?)
                _LinkButton(
                  label: context.tr('order.call'),
                  icon: 'phone',
                  onTap: () => unawaited(ref.open(context, callLink(phone))),
                ),
            ]
          : const [],
    );
  }
}

class _Drop extends ConsumerWidget {
  const _Drop(this.order);

  final RiderOrder order;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final d = order.drop;
    // The customer's name, phone and door belong to the ride: once it is
    // over the rider keeps only the neighbourhood.
    final over = !order.stage.isActive;
    final area = d.area?.on(context);
    final phone = over ? null : d.phone;
    return _StopCard(
      icon: 'mappin.and.ellipse',
      heading: context.tr('order.drop'),
      title:
          (over ? null : d.customer?.on(context)) ??
          area ??
          context.tr('order.customer'),
      address: over ? null : [?d.address?.on(context), ?area].join('\n'),
      extra: [
        if (phone != null)
          Text(
            MadarFormat.ltr(localPhone(phone)),
            style: MadarType.numLg.copyWith(color: c.textPrimary),
          ),
        if (!over && d.notes != null)
          NoticeBanner(
            text: d.notes!.on(context),
            tone: ChipTone.info,
            icon: 'exclamationmark.bubble',
          ),
        // Written down from a call: nobody picked a point on the map.
        if (phone != null && d.at == null)
          NoticeBanner(
            text: context.tr('order.no_place'),
            tone: ChipTone.warning,
            icon: 'mappin.and.ellipse',
          ),
      ],
      actions: phone == null
          ? const []
          : [
              if (d.at != null)
                _LinkButton(
                  label: context.tr('order.directions'),
                  icon: 'navigation',
                  onTap: () => unawaited(
                    ref.directions(context, order, toCustomer: true),
                  ),
                ),
              _LinkButton(
                label: context.tr('order.call'),
                icon: 'phone',
                onTap: () => unawaited(ref.open(context, callLink(phone))),
              ),
              _LinkButton(
                label: context.tr('order.whatsapp'),
                icon: 'message-circle',
                onTap: () => unawaited(ref.open(context, whatsAppLink(phone))),
              ),
            ],
    );
  }
}

class _StopCard extends StatelessWidget {
  const _StopCard({
    required this.icon,
    required this.heading,
    required this.title,
    required this.address,
    required this.extra,
    required this.actions,
  });

  final String icon;
  final String heading;
  final String title;
  final String? address;
  final List<Widget> extra;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final muted = MadarType.bodySm.copyWith(color: c.textSecondary);
    return MadarCard.column(
      children: [
        Row(
          spacing: Space.sm,
          children: [
            MadarIcon(icon, tint: c.textSecondary),
            Text(heading, style: muted),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.xs,
          children: [
            Text(title, style: MadarType.h3),
            if (address != null)
              Text(
                address!,
                style: MadarType.body.copyWith(color: c.textSecondary),
              ),
          ],
        ),
        ...extra,
        // Wide targets for a thumb on the move: two to a row, and with
        // three, directions takes its own.
        if (actions.length > 2) actions.first,
        if (actions.isNotEmpty)
          Row(
            spacing: Space.sm,
            children: [
              for (final a in actions.skip(actions.length > 2 ? 1 : 0))
                Expanded(child: a),
            ],
          ),
      ],
    );
  }
}

class _LinkButton extends StatelessWidget {
  const _LinkButton({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final String icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => MadarButton(
    label: label,
    icon: icon,
    size: MadarButtonSize.compact,
    variant: MadarButtonVariant.secondary,
    onTap: onTap,
  );
}

class _Bag extends StatelessWidget {
  const _Bag(this.order);

  final RiderOrder order;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return MadarCard.column(
      children: [
        Text(
          context.tr('order.items'),
          style: MadarType.bodySm.copyWith(color: c.textSecondary),
        ),
        for (final line in order.lines)
          Row(
            spacing: Space.md,
            children: [
              Text(
                MadarFormat.ltr('${line.qty}×'),
                style: MadarType.numMd.copyWith(color: c.textPrimary),
              ),
              Expanded(
                child: Text(line.name.on(context), style: MadarType.body),
              ),
            ],
          ),
        const MadarHairline(light: true),
        Column(
          children: [
            MadarSummaryLine(
              label: context.tr('order.items_total'),
              minor: order.subtotal,
              currency: currency,
            ),
            MadarSummaryLine(
              label: context.tr('order.fee'),
              minor: order.fee,
              currency: currency,
            ),
            MadarSummaryLine(
              label: context.tr('order.total'),
              minor: order.total,
              currency: currency,
              emphasis: true,
            ),
          ],
        ),
        if (order.pay case final pay?)
          MadarSummaryLine(
            label: context.tr('order.pay'),
            minor: pay,
            currency: currency,
          ),
        if (!order.stage.isDone) CollectLine(order: order),
      ],
    );
  }
}

/// The one thing to do next, pinned under the thumb.
class _NextStep extends ConsumerWidget {
  const _NextStep(this.order);

  final RiderOrder order;

  String get _name => 'next.${order.id}';

  Future<void> _pickUp(BuildContext context, WidgetRef ref) async {
    // The shop may forget to mark it ready; the rider holding the bag knows.
    final go =
        order.shopReady ||
        await confirmStep(
          context,
          title: context.tr('act.early_title'),
          body: context.tr('act.early_body'),
          confirmLabel: context.tr('act.early_yes'),
          cancelLabel: context.tr('act.not_yet'),
        );
    if (!go || !context.mounted) return;
    await ref.act(context, _name, (b) => b.pickUp(order.id));
  }

  Future<void> _deliver(BuildContext context, WidgetRef ref) async {
    final go = await confirmStep(
      context,
      title: context.tr('act.${order.payment.name}_title', {
        'amount': money(context, order.toCollect),
      }),
      body: context.tr('act.deliver_body', {
        'name':
            order.drop.customer?.on(context) ?? context.tr('order.customer'),
      }),
      confirmLabel: context.tr(
        order.toCollect > 0 ? 'act.collected' : 'act.deliver',
      ),
      cancelLabel: context.tr('act.not_yet'),
    );
    if (!go || !context.mounted) return;
    await _finish(context, ref, 'done.delivered', (id) {
      return ref.act(context, _name, (b) => b.deliver(id));
    });
  }

  Future<void> _finish(
    BuildContext context,
    WidgetRef ref,
    String words,
    Future<bool> Function(String id) run,
  ) async {
    final said = context.tr(words, {'ref': MadarFormat.ltr(order.ref)});
    final toast = ref.read(toastProvider.notifier);
    final router = GoRouter.of(context);
    if (!await run(order.id)) return;
    MadarHaptics.success();
    toast.show(said);
    router.go('/orders');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (label, run) = switch (order.stage) {
      RideStage.accepted => ('act.pick_up', () => _pickUp(context, ref)),
      RideStage.pickedUp => ('act.deliver', () => _deliver(context, ref)),
      _ => (
        'act.returned',
        () => _finish(context, ref, 'done.returned', (id) {
          return ref.act(context, _name, (b) => b.returned(id));
        }),
      ),
    };
    return BottomAction(
      child: MadarButton(
        key: const ValueKey('next'),
        label: context.tr(label),
        loading: ref.watch(actionsProvider).contains(_name),
        onTap: () => unawaited(run()),
      ),
    );
  }
}

class _GiveBack extends ConsumerWidget {
  const _GiveBack(this.order, {required this.onGone});

  final RiderOrder order;
  final VoidCallback onGone;

  Future<void> _run(BuildContext context, WidgetRef ref) async {
    final go = await showMadarConfirm(
      context,
      title: context.tr('act.give_back_title'),
      body: context.tr('act.give_back_body'),
      confirmLabel: context.tr('act.give_back_yes'),
      cancelLabel: context.tr('act.keep'),
    );
    if (!go || !context.mounted) return;
    final router = GoRouter.of(context);
    final ok = await ref.act(
      context,
      'giveBack.${order.id}',
      (b) => b.giveBack(order.id),
    );
    if (ok) router.go('/orders');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => MadarButton(
    label: context.tr('act.give_back'),
    variant: MadarButtonVariant.ghost,
    loading: ref.watch(actionsProvider).contains('giveBack.${order.id}'),
    onTap: () => unawaited(_run(context, ref)),
  );
}

class _CouldNotDeliver extends ConsumerWidget {
  const _CouldNotDeliver(this.order);

  final RiderOrder order;

  Future<void> _run(BuildContext context, WidgetRef ref) async {
    final reason = await showMadarSheet<FailReason>(
      context,
      size: SheetSize.hug,
      builder: (_) => const _ReasonSheet(),
    );
    if (reason == null || !context.mounted) return;
    await ref.act(context, 'fail.${order.id}', (b) => b.fail(order.id, reason));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => MadarButton(
    label: context.tr('act.fail'),
    variant: MadarButtonVariant.ghost,
    loading: ref.watch(actionsProvider).contains('fail.${order.id}'),
    onTap: () => unawaited(_run(context, ref)),
  );
}

class _ReasonSheet extends StatelessWidget {
  const _ReasonSheet();

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      padding: const EdgeInsetsDirectional.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          Text(context.tr('fail.title'), style: MadarType.h3),
          Text(
            context.tr('fail.help'),
            style: MadarType.body.copyWith(
              color: context.madarColors.textSecondary,
            ),
          ),
          const SizedBox(height: Space.xs),
          MadarCard(
            flush: true,
            clip: true,
            child: Column(
              children: [
                for (final reason in FailReason.values) ...[
                  if (reason != FailReason.values.first)
                    const MadarHairline.row(),
                  MadarRow(
                    title: context.tr('fail.${reason.name}'),
                    onTap: () => MadarSheet.close(context, reason),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
