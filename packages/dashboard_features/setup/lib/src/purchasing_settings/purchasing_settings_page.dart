/// `/settings/purchasing` (web `features/payables/settings`): the rules for
/// buying. Orders above an amount need approval (or no limit), a bill is
/// matched against what was Received or Ordered, the price tolerance (typed
/// in percent, stored as basis points) and whether a bill with a warning
/// needs an approver to post.
///
/// Rendered inside the settings shell. Saved by whoever holds
/// `org.settings.edit` (the owner); anyone else reads it, with no Save.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show BillControl, PurchasingSettings, UpdatePurchasingSettings;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/setup_note.dart';
import 'purchasing_settings_logic.dart';

/// `GET /purchasing/orgs/{org_id}/settings`.
final purchasingSettingsProvider = FutureProvider.autoDispose
    .family<PurchasingSettings, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/orgs/$orgId/settings'));
      return ref
          .watch(apiProvider)
          .payables
          .getPurchasingSettings(orgId: orgId);
    });

class PurchasingSettingsPage extends ConsumerWidget {
  const PurchasingSettingsPage({super.key});

  static const String path = '/settings/purchasing';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.orgSettingsEdit)),
    );
    return DashPageScaffold(
      title: t('payables.settings.title'),
      subtitle: canEdit
          ? t('payables.settings.desc')
          : t('payables.settings.readOnly'),
      width: DashPageWidth.reading,
      body: const PurchasingSettingsForm(),
    );
  }
}

class PurchasingSettingsForm extends ConsumerStatefulWidget {
  const PurchasingSettingsForm({super.key});

  @override
  ConsumerState<PurchasingSettingsForm> createState() =>
      _PurchasingSettingsFormState();
}

class _PurchasingSettingsFormState
    extends ConsumerState<PurchasingSettingsForm> {
  /// What the server holds, and what is on screen until the person changes
  /// it (a refreshed answer refills it).
  String? _seed;
  bool _noLimit = true;
  int? _limit;
  BillControl _control = BillControl.received;
  String _tol = '2';
  bool _blocks = false;
  bool _dirty = false;
  bool _busy = false;

  void _follow(PurchasingSettings s) {
    final seed =
        '${s.poApproveOver}|${s.billControl.value}|${s.billPriceToleranceBp}|${s.billMatchBlocks}';
    if (seed == _seed || _dirty) return;
    _seed = seed;
    _noLimit = s.poApproveOver == null;
    _limit = s.poApproveOver;
    _control = s.billControl;
    _tol = bpToPercentText(s.billPriceToleranceBp);
    _blocks = s.billMatchBlocks;
  }

  void _edit(VoidCallback change) => setState(() {
    _dirty = true;
    change();
  });

  Future<void> _save(String orgId) async {
    final bp = percentTextToBp(_tol);
    if (bp == null) return;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).payables;
    final bus = ref.read(realtimeBusProvider);
    setState(() => _busy = true);
    try {
      await api.putPurchasingSettings(
        orgId: orgId,
        body: UpdatePurchasingSettings(
          poApproveOver: _noLimit ? null : _limit,
          billControl: _control,
          billPriceToleranceBp: bp,
          billMatchBlocks: _blocks,
          explicitNulls: {if (_noLimit) 'po_approve_over'},
        ),
      );
      bus.invalidate(const ['/purchasing']);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _dirty = false;
        _seed = null;
      });
      DashToast.success(context, t('payables.toast.saved'));
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final orgId = ref.watch(orgIdProvider);
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.orgSettingsEdit)),
    );
    if (orgId == null) {
      return DashEmptyState(icon: 'settings-2', title: t('inventory.pickOrg'));
    }
    final async = ref.watch(purchasingSettingsProvider(orgId));
    final data = async.value;
    if (data == null) {
      return async.hasError && !async.isLoading
          ? DashErrorState(
              key: const ValueKey('ps-failed'),
              message: errorMessage(async.error, t),
              onRetry: () => ref.invalidate(purchasingSettingsProvider(orgId)),
              retrying: async.isLoading,
            )
          : const DashSkeleton(
              key: ValueKey('ps-loading'),
              height: Space.xxl * 6,
            );
    }
    _follow(data);
    final bp = percentTextToBp(_tol);
    final valid = bp != null && (_noLimit || (_limit ?? -1) >= 0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        if (!canEdit)
          SetupNote(
            t('payables.settings.readOnly'),
            key: const ValueKey('ps-ro'),
          ),
        DashCard(
          key: const ValueKey('ps-card'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.lg,
            children: [
              DashMoneyField(
                key: const ValueKey('ps-limit'),
                label: t('payables.settings.poApproveOver'),
                value: _limit,
                allowEmpty: true,
                enabled: canEdit && !_noLimit,
                onChanged: (v) => _edit(() => _limit = v),
              ),
              DashSwitchField(
                key: const ValueKey('ps-no-limit'),
                label: t('payables.settings.poApproveNone'),
                value: _noLimit,
                enabled: canEdit,
                onChanged: (v) => _edit(() => _noLimit = v),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Space.xs,
                children: [
                  Text(
                    t('payables.settings.billControl'),
                    style: DashType.bodyMedium.copyWith(
                      color: context.madarColors.textPrimary,
                    ),
                  ),
                  DashSegmentedControl<BillControl>(
                    key: const ValueKey('ps-control'),
                    semanticLabel: t('payables.settings.billControl'),
                    enabled: canEdit,
                    options: [
                      DashOption(
                        value: BillControl.received,
                        label: t('payables.settings.billControlReceived'),
                      ),
                      DashOption(
                        value: BillControl.ordered,
                        label: t('payables.settings.billControlOrdered'),
                      ),
                    ],
                    value: _control,
                    onChanged: (v) => _edit(() => _control = v),
                  ),
                ],
              ),
              DashTextField(
                key: const ValueKey('ps-tolerance'),
                label: '${t('payables.settings.tolerance')} (%)',
                value: _tol,
                enabled: canEdit,
                mono: true,
                textDirection: TextDirection.ltr,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (v) => _edit(() => _tol = v),
              ),
              DashSwitchField(
                key: const ValueKey('ps-blocks'),
                label: t('payables.settings.matchBlocks'),
                value: _blocks,
                enabled: canEdit,
                onChanged: (v) => _edit(() => _blocks = v),
              ),
              if (canEdit)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: DashButton(
                    key: const ValueKey('ps-save'),
                    label: t('common.save'),
                    loading: _busy,
                    onPressed: valid && _dirty ? () => _save(orgId) : null,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
