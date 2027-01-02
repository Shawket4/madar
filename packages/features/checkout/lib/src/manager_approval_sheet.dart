import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Ask a manager (PERMISSIONS_ARCHITECTURE §4.2): a manager types THEIR PIN
/// on this device, over the teller's session. [approve] hands the PIN to the
/// core, which finds them, checks they may approve this act for this person,
/// and returns the approval the act then carries. Pops the approval, or null
/// when dismissed. Shared by every act that can need a manager (void, refund,
/// discount). [who] says whose PIN it takes when not every manager's will do.
Future<ApprovalView?> askManagerWith(
  BuildContext context, {
  required String reason,
  required Future<ApprovalView> Function(String pin) approve,
  String who = '',
}) {
  return showMadarSheet<ApprovalView>(
    context,
    size: SheetSize.hug,
    maxWidth: 420,
    builder: (_) => _ApprovalSheet(reason: reason, approve: approve, who: who),
  );
}

class _ApprovalSheet extends ConsumerStatefulWidget {
  const _ApprovalSheet({
    required this.reason,
    required this.approve,
    required this.who,
  });

  final String reason;
  final Future<ApprovalView> Function(String pin) approve;
  final String who;

  @override
  ConsumerState<_ApprovalSheet> createState() => _ApprovalSheetState();
}

class _ApprovalSheetState extends ConsumerState<_ApprovalSheet> {
  final TextEditingController _pin = TextEditingController();
  bool _busy = false;
  UiText? _error;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _approve() async {
    if (_busy || _pin.text.trim().length < 4) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final approval = await widget.approve(_pin.text.trim());
      if (mounted) await Navigator.of(context).maybePop(approval);
    } on MadarError catch (e) {
      MadarHaptics.warning();
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e is MadarError_Forbidden
              ? UiText.raw(e.action)
              : UiText.error(e);
          _pin.clear();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    return Padding(
      padding: const EdgeInsetsDirectional.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Text(
            widget.who.isEmpty ? t('approval.title') : widget.who,
            style: MadarType.h3.copyWith(color: colors.textPrimary),
          ),
          Text(
            widget.reason,
            style: MadarType.body.copyWith(color: colors.textSecondary),
          ),
          if (widget.who.isEmpty)
            Text(
              t('approval.desc'),
              style: MadarType.bodySm.copyWith(color: colors.textMuted),
            ),
          MadarField(
            controller: _pin,
            placeholder: t(
              widget.who.isEmpty ? 'approval.pin' : 'bill.their_pin',
            ),
            kind: MadarFieldKind.pin,
            maxLength: 6,
            icon: 'lock',
            autofocus: true,
            enabled: !_busy,
            onSubmitted: (_) => _approve(),
          ),
          if (_error != null)
            NoticeBanner(
              text: _error!.of(bridge),
              tone: ChipTone.danger,
              icon: 'exclamationmark.circle',
            ),
          MadarButton(
            label: t('approval.approve'),
            onTap: _approve,
            loading: _busy,
            icon: 'checkmark.circle',
          ),
        ],
      ),
    );
  }
}
