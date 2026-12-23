import 'package:dashboard_api/dashboard_api.dart' show QrResponse;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/qr_preview_dialog.dart';
import 'rewards_data.dart';

/// Which programme the page edits, and the code that signs people up for it
/// (`sign-up-code.tsx`): a locked label reporting the header scope, why the
/// scope matters, and the code button.
class SignUpCode extends ConsumerStatefulWidget {
  const SignUpCode({
    required this.orgId,
    required this.branchId,
    required this.branchName,
    super.key,
  });

  final String orgId;

  /// The header scope's branch (the button follows it).
  final String? branchId;

  /// The scoped branch's name among the active ones; null = the whole shop.
  final String? branchName;

  @override
  ConsumerState<SignUpCode> createState() => _SignUpCodeState();
}

class _SignUpCodeState extends ConsumerState<SignUpCode> {
  bool _busy = false;

  LoyaltyQrKey get _key => (orgId: widget.orgId, branchId: widget.branchId);

  Future<void> _show() async {
    final t = ref.read(tProvider);
    final read = loyaltyQrProvider(_key);
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() => _busy = true);
    QrResponse? qr;
    try {
      qr = await container.read(read.future);
    } on Object catch (e) {
      // A refusal is not kept: the next press asks again.
      container.invalidate(read);
      // "We run no programme here", worth saying rather than swallowing.
      if (mounted) DashToast.error(context, errorMessage(e, t));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (qr == null || !mounted) return;
    await showQrPreview(context, qr: qr, title: t('loyalty.joinQr'));
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final wide = MediaQuery.sizeOf(context).width >= DashBreakpoints.sm;
    final name = widget.branchName;

    final label = Tooltip(
      message: t('loyalty.scopeLocked'),
      child: Container(
        key: const ValueKey('loyalty-scope'),
        width: wide ? Space.xxl * 8 : double.infinity,
        constraints: const BoxConstraints(minHeight: DashMetrics.control),
        padding: const EdgeInsets.symmetric(
          horizontal: Space.md,
          vertical: Space.sm,
        ),
        decoration: BoxDecoration(
          color: c.muted,
          borderRadius: BorderRadius.circular(Radii.xs),
          border: Border.all(color: c.hairline),
        ),
        child: Row(
          spacing: Space.sm,
          children: [
            DashIcon('lock', size: IconSize.xs, color: c.textSecondary),
            Expanded(
              child: MadarClippedText(
                name ?? t('loyalty.wholeOrg'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              ),
            ),
          ],
        ),
      ),
    );
    final hint = Text(
      name != null ? t('loyalty.qrPerBranch') : t('loyalty.qrOrgTip'),
      style: DashType.small.copyWith(color: c.textSecondary),
    );
    final button = DashButton(
      key: const ValueKey('loyalty-code'),
      label: widget.branchId != null
          ? t('loyalty.counterQr')
          : t('loyalty.orgQr'),
      icon: 'qr-code',
      variant: DashButtonVariant.outline,
      loading: _busy,
      onPressed: widget.orgId.isEmpty ? null : _show,
      onIntent: widget.orgId.isEmpty
          ? null
          : () => ref.warm(loyaltyQrProvider(_key)),
    );

    return DashCard(
      key: const ValueKey('loyalty-signup-code'),
      padding: const EdgeInsets.all(Space.lg),
      child: wide
          ? Row(
              spacing: Space.md,
              children: [
                // The web's w-64 label gives way only once the hint has no
                // room left (flex-shrink), so a 1024 window never overflows.
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) => Row(
                      spacing: Space.md,
                      children: [
                        SizedBox(
                          width: (box.maxWidth - Space.md)
                              .clamp(0.0, Space.xxl * 8)
                              .toDouble(),
                          child: label,
                        ),
                        Expanded(child: hint),
                      ],
                    ),
                  ),
                ),
                button,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.md,
              children: [
                label,
                hint,
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: button,
                ),
              ],
            ),
    );
  }
}
