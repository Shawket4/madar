import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/src/charge_strings.dart';
import 'package:feature_checkout/src/manager_approval_sheet.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// What the shop's main device can say no to, and a manager can go past on the
/// spot: recorded, never a dead end (the owner's rule).
enum HubWay {
  /// `HUB_TILL_OPEN`: their till is open on another device.
  closeOtherTill('hub.close_other_till'),

  /// `HUB_PERSON`: the main device's list lacks someone new.
  letIn('hub.let_in'),

  /// `HUB_NOT_READY` with nothing left to wait for: no main device.
  chargeHere('hub.charge_here');

  const HubWay(this.key);

  final String key;

  String get hint => '${key}_hint';

  /// The way past [code]; `null`: there is none.
  static HubWay? of(String? code, {bool charging = false}) => switch (code) {
    'HUB_TILL_OPEN' => closeOtherTill,
    'HUB_PERSON' => letIn,
    'HUB_NOT_READY' when charging => chargeHere,
    _ => null,
  };
}

/// The main device's code in [e], when it is one of its refusals.
String? hubCodeOf(Object e) =>
    e is MadarError_Forbidden && e.resource.startsWith('HUB_')
    ? e.resource
    : null;

/// Ask why and for a manager's PIN, then go on. `false`: they turned back, or
/// it was refused (said in a toast).
Future<bool> takeHubWay(
  BuildContext context,
  WidgetRef ref,
  HubWay way, {
  String? ticketId,
}) async {
  final bridge = ref.read(bridgeProvider);
  final toasts = ref.read(appToastProvider.notifier);
  final why = await showMadarSheet<String>(
    context,
    size: SheetSize.hug,
    maxWidth: Responsive.sheetCompactMaxWidth,
    builder: (_) => _WhySheet(way: way),
  );
  if (why == null || !context.mounted) return false;
  final alone = way != HubWay.letIn && bridge.can(cap: Cap.tillForceClose);
  ApprovalView? approval;
  if (!alone) {
    approval = await askManagerWith(
      context,
      reason: chargeTr(bridge, way.hint),
      approve: (pin) =>
          bridge.approveAct(approverPin: pin, capKey: Cap.tillForceClose),
    );
    if (approval == null) return false;
  }
  try {
    switch (way) {
      case HubWay.closeOtherTill:
        // Closed there meanwhile: nothing stands in the way.
        final till = bridge.hubMyOpenTill();
        if (till != null) {
          await bridge.forceCloseTillApproved(
            tillId: till,
            reason: why,
            approval: approval,
          );
        }
      case HubWay.letIn:
        await bridge.hubLetMeIn(reason: why, approval: approval!);
      case HubWay.chargeHere:
        bridge.hubChargeAlone(
          ticketId: ticketId ?? '',
          reason: why,
          approval: approval,
        );
    }
    return true;
  } on MadarError catch (e) {
    toasts.show(
      UiText.error(e).of(bridge),
      tone: ChipTone.danger,
      icon: 'xmark.circle',
    );
    return false;
  }
}

/// The way past [code] as a button; nothing where there is none.
class HubWayOn extends ConsumerWidget {
  const HubWayOn({required this.code, required this.onDone, super.key});

  final String? code;

  /// It worked: what was refused can be tried again.
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final way = HubWay.of(code);
    if (way == null) return const SizedBox.shrink();
    return MadarButton(
      key: const ValueKey('hub.way_on'),
      label: chargeTr(ref.bridge, way.key),
      variant: MadarButtonVariant.secondary,
      onTap: () => unawaited(
        takeHubWay(context, ref, way).then((ok) {
          if (ok && context.mounted) onDone();
        }),
      ),
    );
  }
}

/// "Why?" in a few words: it goes to the owner beside what was done.
class _WhySheet extends ConsumerStatefulWidget {
  const _WhySheet({required this.way});

  final HubWay way;

  @override
  ConsumerState<_WhySheet> createState() => _WhySheetState();
}

class _WhySheetState extends ConsumerState<_WhySheet> {
  final TextEditingController _why = TextEditingController();

  @override
  void dispose() {
    _why.dispose();
    super.dispose();
  }

  void _go() {
    final why = _why.text.trim();
    if (why.isEmpty) return;
    Navigator.of(context).maybePop(why);
  }

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    String tr(String key) => chargeTr(bridge, key);
    final colors = context.madarColors;
    return Padding(
      padding: const EdgeInsetsDirectional.all(Space.xl),
      child: ListenableBuilder(
        listenable: _why,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.md,
          children: [
            Text(
              tr(widget.way.key),
              style: MadarType.h2.copyWith(color: colors.textPrimary),
            ),
            Text(
              tr(widget.way.hint),
              style: MadarType.body.copyWith(color: colors.textSecondary),
            ),
            MadarField(
              key: const ValueKey('hub.why'),
              controller: _why,
              placeholder: tr('hub.reason'),
              maxLength: 200,
              autofocus: true,
              onSubmitted: (_) => _go(),
            ),
            MadarButton(
              key: const ValueKey('hub.why.go'),
              label: tr(widget.way.key),
              enabled: _why.text.trim().isNotEmpty,
              onTap: _go,
            ),
          ],
        ),
      ),
    );
  }
}
