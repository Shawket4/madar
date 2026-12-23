/// Device activation codes (web `features/devices/activation-codes.tsx`,
/// ADM-DEV-014..019): an owner issues an 8-digit, single-use code for the
/// branch; a tablet types it to bind itself. Only for `branches.edit`: the
/// section is absent and its list never read otherwise.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        ActivationCode,
        ActivationCodeState,
        CreateActivationCodeRequest,
        DeviceKind;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/org_errors.dart';
import 'devices_data.dart';
import 'devices_table.dart';

/// `STATE_TONE`.
DashTone activationStateTone(ActivationCodeState s) => switch (s.value) {
  'free' => DashTone.success,
  'used' => DashTone.neutral,
  'expired' => DashTone.warning,
  'revoked' => DashTone.danger,
  _ => DashTone.neutral,
};

String activationStateLabel(Translator t, ActivationCodeState s) {
  final key = 'devices.activation.states.${s.value}';
  return t.exists(key) ? t(key) : s.value;
}

class ActivationCodesSection extends ConsumerWidget {
  const ActivationCodesSection({required this.branchId, super.key});

  final String branchId;

  Future<void> _revoke(
    BuildContext context,
    WidgetRef ref,
    ActivationCode code,
  ) async {
    final t = ref.read(tProvider);
    final label = code.label;
    final ok = await dashConfirm(
      context,
      title: t(
        'devices.activation.revokeTitle',
        args: {'name': label == null || label.isEmpty ? code.code : label},
      ),
      text: t('devices.activation.revokeBody'),
      verb: t('devices.activation.revoke'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    final api = ref.read(apiProvider);
    final invalidate = ref.devicesInvalidate;
    try {
      await api.devices.revokeCode(id: code.id);
      invalidate.codesChanged();
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, orgErrorWords(e, t));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canIssue = ref.watch(
      authzProvider.select((a) => a.can(Cap.branchesEdit)),
    );
    if (!canIssue) return const SizedBox.shrink();
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final q = ref.watch(activationCodesProvider(branchId));
    return Semantics(
      container: true,
      label: t('devices.activation.title'),
      child: Column(
        key: const ValueKey('activation-codes'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          DashSectionHeader(
            title: t('devices.activation.title'),
            description: t('devices.activation.subtitle'),
          ),
          DashDataTable<ActivationCode>(
            key: const ValueKey('codes-table'),
            rows: q.value ?? const [],
            rowKey: (r) => r.id,
            loading: q.awaitingFirst,
            errorMessage: q.failedFirst ? orgErrorWords(q.error, t) : null,
            retrying: q.isLoading,
            onRetry: () => ref.invalidate(activationCodesProvider(branchId)),
            hideViewOptions: true,
            rowActions: (context, r) => DashRowMenu(
              key: ValueKey('code-menu-${r.id}'),
              name: r.code,
              acts: [
                if (r.state == ActivationCodeState.free)
                  DashAct(
                    label: t('devices.activation.revoke'),
                    icon: 'ban',
                    danger: true,
                    run: () => _revoke(context, ref, r),
                  ),
              ],
            ),
            empty: DashEmptyState(
              icon: 'key-round',
              title: t('devices.activation.empty'),
              description: t('devices.activation.emptyHint'),
            ),
            columns: [
              DashColumn<ActivationCode>(
                id: 'code',
                label: t('devices.activation.code'),
                text: (r) => r.code,
                phone: DashPhoneRole.title,
                cell: (context, r) {
                  final free = r.state == ActivationCodeState.free;
                  return Text(
                    groupActivationCode(r.code),
                    key: ValueKey('activation-code-${r.id}'),
                    textDirection: TextDirection.ltr,
                    style: free
                        ? DashType.monoStrong.copyWith(
                            color: c.textPrimary,
                            fontSize: DashType.sectionTitle.fontSize,
                          )
                        : DashType.mono.copyWith(
                            color: c.textSecondary,
                            decoration: TextDecoration.lineThrough,
                            decorationColor: c.textSecondary,
                          ),
                  );
                },
              ),
              DashColumn<ActivationCode>(
                id: 'label',
                label: t('devices.label'),
                text: (r) => r.label ?? '',
                minWidth: 96,
                cell: (context, r) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (r.label == null)
                      const DevicesDash()
                    else
                      MadarClippedText(
                        r.label!,
                        textDirection: dashTextDirectionOf(r.label!),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: DashType.body.copyWith(color: c.textPrimary),
                      ),
                    if (r.kind == DeviceKind.rewards)
                      Text(
                        t('devices.kinds.rewards'),
                        style: DashType.small.copyWith(color: c.textSecondary),
                      ),
                  ],
                ),
              ),
              DashColumn<ActivationCode>(
                id: 'state',
                label: t('common.status'),
                text: (r) => activationStateLabel(t, r.state),
                minWidth: 110, // the "Withdrawn" pill uncut
                cell: (context, r) => Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: DashStatusPill(
                    label: activationStateLabel(t, r.state),
                    tone: activationStateTone(r.state),
                    small: true,
                  ),
                ),
              ),
              DashColumn<ActivationCode>(
                id: 'when',
                label: t('devices.activation.when'),
                numeric: true,
                text: (r) =>
                    fmt.fmtStamp(r.usedAt ?? r.revokedAt ?? r.expiresAt),
                cell: (context, r) => DevicesStamp(
                  fmt.fmtStamp(r.usedAt ?? r.revokedAt ?? r.expiresAt),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The one way a tablet, a till or a Rewards counter joins a branch. Nothing
/// for someone who can't issue codes. [compact]: beside a section's title.
class NewCodeButton extends ConsumerWidget {
  const NewCodeButton({
    required this.branchId,
    this.compact = false,
    super.key,
  });

  final String branchId;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(authzProvider.select((a) => a.can(Cap.branchesEdit)))) {
      return const SizedBox.shrink();
    }
    return DashButton(
      key: const ValueKey('issue-code'),
      label: ref.watch(tProvider)('devices.activation.issue'),
      icon: 'plus',
      size: compact ? DashButtonSize.compact : DashButtonSize.regular,
      onPressed: () => showIssueCodeDialog(context, branchId),
    );
  }
}

/// Opens the New code dialog for [branchId].
Future<void> showIssueCodeDialog(BuildContext host, String branchId) =>
    DashDialog.show<void>(
      host,
      builder: (_) => IssueCodeDialog(branchId: branchId),
    );

/// The New activation code dialog: what it is for, a name, then the issued
/// code itself, large, with Done. A tablet's app says what it is, so nobody is
/// asked; the Rewards counter is a web page, so its code has to say it.
class IssueCodeDialog extends ConsumerStatefulWidget {
  const IssueCodeDialog({required this.branchId, super.key});

  final String branchId;

  @override
  ConsumerState<IssueCodeDialog> createState() => _IssueCodeDialogState();
}

class _IssueCodeDialogState extends ConsumerState<IssueCodeDialog> {
  String _label = '';
  bool _counter = false;
  bool _busy = false;
  ActivationCode? _issued;

  Future<void> _issue() async {
    if (_busy) return;
    final t = ref.read(tProvider);
    final invalidate = ref.devicesInvalidate;
    final label = _label.trim();
    setState(() => _busy = true);
    try {
      final code = await ref
          .read(apiProvider)
          .devices
          .createCode(
            body: CreateActivationCodeRequest(
              branchId: widget.branchId,
              label: label.isEmpty ? null : label,
              kind: _counter ? DeviceKind.rewards : null,
              explicitNulls: label.isEmpty ? const {'label'} : const {},
            ),
          );
      invalidate.codesChanged();
      _issued = code;
    } on Object catch (e) {
      if (mounted) DashToast.error(context, orgErrorWords(e, t));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final rewards = planHasFeature(ref.watch(planFeaturesProvider), 'loyalty');
    final issued = _issued;
    return DashDialog(
      title: t('devices.activation.issueTitle'),
      description: t(
        _counter
            ? 'devices.activation.issueHintRewards'
            : 'devices.activation.issueHint',
      ),
      actions: issued != null
          ? DashDialogActions.close(cancelLabel: t('common.done'))
          : DashDialogActions(
              label: t('devices.activation.issue'),
              busy: _busy,
              onSave: _issue,
            ),
      children: issued != null
          ? [
              Container(
                key: const ValueKey('issued-code'),
                padding: const EdgeInsets.symmetric(vertical: Space.card),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: c.muted,
                  borderRadius: BorderRadius.circular(Radii.sm),
                  border: Border.all(color: c.border),
                ),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    groupActivationCode(issued.code),
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.center,
                    style: DashType.statFigure(DashType.pageTitle.fontSize!)
                        .copyWith(
                          color: c.textPrimary,
                          letterSpacing: DashType.pageTitle.fontSize! * 0.2,
                        ),
                  ),
                ),
              ),
            ]
          : [
              if (rewards)
                DashSelectField<bool>(
                  key: const ValueKey('code-use'),
                  label: t('devices.activation.use'),
                  value: _counter,
                  options: [
                    DashOption(
                      value: false,
                      label: t('devices.activation.useTablet'),
                    ),
                    DashOption(
                      value: true,
                      label: t('devices.activation.useRewards'),
                    ),
                  ],
                  onChanged: (v) => setState(() => _counter = v),
                ),
              DashTextField(
                key: const ValueKey('code-label'),
                label: t('devices.activation.labelField'),
                placeholder: t('devices.activation.labelPlaceholder'),
                value: _label,
                maxLength: 120,
                autofocus: true,
                onChanged: (v) => setState(() => _label = v),
              ),
            ],
    );
  }
}
