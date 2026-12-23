import 'package:dashboard_api/dashboard_api.dart'
    show WalletProvider, WalletStatus;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Why there is no "Add to Wallet" button (platform only): asked for, never
/// polled. A failure is a red line under the header (cleared by the next
/// Check); a previous result stays beside it.
class WalletStatusPanel extends ConsumerStatefulWidget {
  const WalletStatusPanel({required this.branchId, super.key});

  final String? branchId;

  @override
  ConsumerState<WalletStatusPanel> createState() => _WalletStatusPanelState();
}

class _WalletStatusPanelState extends ConsumerState<WalletStatusPanel> {
  WalletStatus? _status;
  String? _error;
  bool _busy = false;

  Future<void> _run() async {
    final t = ref.read(tProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final s = await ref
          .read(apiProvider)
          .loyalty
          .getLoyaltyWalletStatus(branchId: widget.branchId);
      if (mounted) setState(() => _status = s);
    } on Object catch (e) {
      if (mounted) setState(() => _error = errorMessage(e, t));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final status = _status;
    final small = DashType.small.copyWith(color: c.textSecondary);

    Widget provider(String name, WalletProvider p) {
      // Configured is not the same as working: Google can refuse.
      final ok = p.configured && p.reachable != false;
      return Container(
        padding: const EdgeInsets.all(Space.md),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(Radii.xs),
          border: Border.all(color: c.hairline.withValues(alpha: 0.7)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.sm + DashMetrics.hair,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: DashMetrics.hair),
              child: DashIcon(
                ok ? 'circle-check' : 'alert-circle',
                size: IconSize.sm,
                color: ok
                    ? DashTone.success.foreground(c)
                    : DashTone.warning.foreground(c),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Space.xs,
                children: [
                  Text(
                    name,
                    style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                  ),
                  if (p.missing.isNotEmpty) ...[
                    Text(t('loyalty.walletMissing'), style: small),
                    for (final m in p.missing)
                      Text(
                        m,
                        textDirection: TextDirection.ltr,
                        style: DashType.mono.copyWith(
                          fontSize: 11,
                          color: c.textSecondary,
                        ),
                      ),
                  ],
                  if (p.detail case final d?) Text(d, style: small),
                  if (p.configured && p.detail == null)
                    Text(t('loyalty.walletReady'), style: small),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final tiles = status == null
        ? const <Widget>[]
        : [
            provider(t('loyalty.walletApple'), status.apple),
            provider(t('loyalty.walletApns'), status.apns),
            provider(t('loyalty.walletGoogle'), status.google),
          ];
    final twoColumns = MediaQuery.sizeOf(context).width >= DashBreakpoints.sm;
    return Column(
      key: const ValueKey('loyalty-wallet-status'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: Space.sm,
                  children: [
                    DashIcon('wallet', size: IconSize.sm, color: c.textPrimary),
                    Text(
                      t('loyalty.walletStatus'),
                      style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                    ),
                  ],
                ),
                Text(t('loyalty.walletStatusHint'), style: small),
              ],
            ),
            DashButton(
              key: const ValueKey('loyalty-wallet-check'),
              label: t('loyalty.walletCheck'),
              variant: DashButtonVariant.outline,
              size: DashButtonSize.compact,
              loading: _busy,
              onPressed: _run,
            ),
          ],
        ),
        if (_error case final e?)
          Text(
            e,
            key: const ValueKey('loyalty-wallet-error'),
            style: DashType.small.copyWith(color: c.errorText),
          ),
        if (tiles.isNotEmpty)
          twoColumns
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Space.sm,
                  children: [
                    for (var i = 0; i < tiles.length; i += 2)
                      IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: Space.sm,
                          children: [
                            Expanded(child: tiles[i]),
                            Expanded(
                              child: i + 1 < tiles.length
                                  ? tiles[i + 1]
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ),
                      ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Space.sm,
                  children: tiles,
                ),
      ],
    );
  }
}
