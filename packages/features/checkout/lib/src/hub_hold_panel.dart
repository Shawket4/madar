import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/src/charge_strings.dart';
import 'package:feature_checkout/src/checkout_provider.dart';
import 'package:feature_checkout/src/hub_hold.dart';
import 'package:feature_checkout/src/hub_way_on.dart';
import 'package:feature_checkout/src/manager_approval_sheet.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Why this bill cannot be charged here now, and the way out of it: wait, say
/// "I checked", free it, or look at the card machine of a till that is gone.
/// While the bill is held, only a phone out of reach that may have more for
/// it. Nothing at all where the shop has no main device.
class HubHoldPanel extends ConsumerWidget {
  const HubHoldPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hold = ref.watch(hubHoldProvider);
    if (hold == null) return const SizedBox.shrink();
    if (hold.held) {
      final HubHold(:missing, :left) = hold;
      if (missing == null && left == null) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          if (left != null)
            NoticeBanner(
              key: const ValueKey('charge.hub.left'),
              text: chargeTr(
                ref.bridge,
                'hub.yours_for',
              ).replaceAll('{seconds}', MadarFormat.ltr('$left')),
              icon: 'clock',
            ),
          if (missing != null)
            NoticeBanner(
              key: const ValueKey('charge.hub.missing'),
              text: missing,
              icon: 'exclamationmark.circle',
            ),
        ],
      );
    }
    final bridge = ref.bridge;
    final notifier = ref.read(hubHoldProvider.notifier);
    String tr(String key) => chargeTr(bridge, key);
    final seconds = hold.seconds;
    final words = switch (hold) {
      HubHold(:final int seconds) => tr(
        'hub.starting',
      ).replaceAll('{seconds}', MadarFormat.ltr('$seconds')),
      HubHold(:final String words) => words,
      HubHold(:final UiText error) => error.of(bridge),
      _ => null,
    };
    if (words == null) return const SizedBox.shrink();
    final way = hold.seconds != null
        ? null
        : HubWay.of(hold.code, charging: true);
    final act = switch (hold) {
      // Being asked through the internet: the sheet can be left meanwhile.
      HubHold(busy: true, code: null) => null,
      HubHold(code: HubRefusal.checkFirst) => (
        'hub.i_checked',
        () => unawaited(notifier.ask(checked: true)),
      ),
      HubHold(code: HubRefusal.paidElsewhere) => (
        'hub.took_it_too',
        notifier.tookItToo,
      ),
      HubHold(code: HubRefusal.cardStarted) => (
        'hub.card_declined',
        notifier.declined,
      ),
      HubHold(wayOut: 'release') => (
        'hub.free_it',
        () => unawaited(_release(context, ref, hold)),
      ),
      HubHold(wayOut: 'check_machine') => (
        'hub.check_machine',
        () => unawaited(_checkMachine(context, ref, hold)),
      ),
      _ when way != null => (
        way.key,
        () => unawaited(
          takeHubWay(context, ref, way, ticketId: hold.ticketId).then((ok) {
            if (ok && context.mounted) unawaited(notifier.ask());
          }),
        ),
      ),
      // Waiting, or somebody else's until they let go: it asks by itself.
      HubHold(seconds: int()) ||
      HubHold(code: HubRefusal.beingPaid) ||
      HubHold(code: HubRefusal.paymentUnknown) => null,
      // Anything else that was put right meanwhile (a till opened, space made).
      _ => ('staff.try_again', () => unawaited(notifier.ask())),
    };
    return Column(
      key: const ValueKey('charge.hub'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        if (hold.ranOut case final ranOut?) ...[
          NoticeBanner(
            key: const ValueKey('charge.hub.ran_out'),
            text: ranOut,
            icon: 'exclamationmark.circle',
          ),
          MadarButton(
            key: const ValueKey('charge.hub.have_it'),
            label: tr('hub.have_it'),
            variant: MadarButtonVariant.secondary,
            enabled: !hold.busy,
            onTap: notifier.tookItToo,
          ),
        ],
        NoticeBanner(
          text: words,
          icon: seconds == null && !hold.busy
              ? 'exclamationmark.circle'
              : 'clock',
        ),
        if (act case (final label, final onTap))
          MadarButton(
            key: const ValueKey('charge.hub.act'),
            label: tr(label),
            variant: MadarButtonVariant.secondary,
            enabled: !hold.busy,
            onTap: onTap,
          ),
      ],
    );
  }

  Future<void> _release(
    BuildContext context,
    WidgetRef ref,
    HubHold hold,
  ) async {
    final bridge = ref.read(bridgeProvider);
    final ok = await showMadarConfirm(
      context,
      title: chargeTr(bridge, 'hub.free_it'),
      body: chargeTr(bridge, 'hub.free_it_hint'),
      confirmLabel: chargeTr(bridge, 'hub.free_it'),
      cancelLabel: bridge.tr(key: 'common.cancel'),
    );
    if (!ok || !context.mounted) return;
    await _asManager(
      context,
      ref,
      (b, approval) =>
          b.hubReleaseBill(ticketId: hold.ticketId, approval: approval),
    );
  }

  Future<void> _checkMachine(
    BuildContext context,
    WidgetRef ref,
    HubHold hold,
  ) async {
    final cards = [
      for (final m in ref.read(checkoutProvider).paymentMethods)
        if (!m.isCash) m,
    ];
    final said = await showMadarSheet<_MachineSaid>(
      context,
      size: SheetSize.hug,
      maxWidth: Responsive.sheetCompactMaxWidth,
      builder: (_) => _MachineSheet(cards: cards),
    );
    if (said == null || !context.mounted) return;
    await _asManager(
      context,
      ref,
      (b, approval) => b.hubResolvePayment(
        ticketId: hold.ticketId,
        paymentMethodId: said.methodId,
        reference: said.number,
        approval: approval,
      ),
    );
  }

  /// Do it as the person signed in; with a manager's PIN when they may not.
  Future<void> _asManager(
    BuildContext context,
    WidgetRef ref,
    Future<void> Function(MadarBridge bridge, ApprovalView? approval) act,
  ) async {
    final notifier = ref.read(hubHoldProvider.notifier);
    final toasts = ref.read(appToastProvider.notifier);
    final bridge = ref.read(bridgeProvider);
    void say(MadarError e) => toasts.show(
      UiText.error(e).of(bridge),
      tone: ChipTone.danger,
      icon: 'xmark.circle',
    );
    try {
      await notifier.settleTheOther((b) => act(b, null));
      return;
    } on MadarError_Forbidden catch (e) {
      if (e.resource != 'approval') return say(e);
    } on MadarError catch (e) {
      return say(e);
    }
    if (!context.mounted) return;
    final approval = await askManagerWith(
      context,
      reason: bridge.tr(key: 'approval.why_not_held'),
      approve: (pin) =>
          bridge.approveAct(approverPin: pin, capKey: Cap.tillForceClose),
    );
    if (approval == null) return;
    try {
      await notifier.settleTheOther((b) => act(b, approval));
    } on MadarError catch (e) {
      say(e);
    }
  }
}

/// What a manager read on the card machine.
class _MachineSaid {
  const _MachineSaid({required this.methodId, this.number});

  final String methodId;

  /// The machine's own number; `null`: it took nothing.
  final String? number;
}

/// "The machine took the payment" needs its number: without one nobody can
/// find the payment again.
class _MachineSheet extends ConsumerStatefulWidget {
  const _MachineSheet({required this.cards});

  final List<PaymentMethodView> cards;

  @override
  ConsumerState<_MachineSheet> createState() => _MachineSheetState();
}

class _MachineSheetState extends ConsumerState<_MachineSheet> {
  final TextEditingController _number = TextEditingController();
  late final ValueNotifier<String> _method = ValueNotifier(
    widget.cards.firstOrNull?.id ?? '',
  );

  @override
  void dispose() {
    _number.dispose();
    _method.dispose();
    super.dispose();
  }

  void _took() {
    final number = _number.text.trim();
    if (number.isEmpty || _method.value.isEmpty) return;
    Navigator.of(
      context,
    ).maybePop(_MachineSaid(methodId: _method.value, number: number));
  }

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    String tr(String key) => chargeTr(bridge, key);
    final colors = context.madarColors;
    return Padding(
      padding: const EdgeInsetsDirectional.all(Space.xl),
      child: ListenableBuilder(
        listenable: Listenable.merge([_number, _method]),
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.md,
          children: [
            Text(
              tr('hub.check_machine'),
              style: MadarType.h2.copyWith(color: colors.textPrimary),
            ),
            Text(
              tr('hub.reference_needed'),
              style: MadarType.body.copyWith(color: colors.textSecondary),
            ),
            if (widget.cards.length > 1)
              Wrap(
                spacing: Space.sm,
                runSpacing: Space.sm,
                children: [
                  for (final m in widget.cards)
                    MadarButton(
                      label: m.name,
                      size: MadarButtonSize.compact,
                      variant: m.id == _method.value
                          ? MadarButtonVariant.primary
                          : MadarButtonVariant.secondary,
                      onTap: () => _method.value = m.id,
                    ),
                ],
              ),
            MadarField(
              key: const ValueKey('hub.machine_number'),
              controller: _number,
              placeholder: tr('hub.machine_number'),
              maxLength: 64,
              autofocus: true,
              onSubmitted: (_) => _took(),
            ),
            MadarButton(
              key: const ValueKey('hub.machine_took'),
              label: tr('hub.machine_took'),
              enabled:
                  _number.text.trim().isNotEmpty && _method.value.isNotEmpty,
              onTap: _took,
            ),
            MadarButton(
              key: const ValueKey('hub.machine_did_not'),
              label: tr('hub.machine_did_not'),
              variant: MadarButtonVariant.secondary,
              onTap: () => Navigator.of(
                context,
              ).maybePop(_MachineSaid(methodId: _method.value)),
            ),
          ],
        ),
      ),
    );
  }
}
