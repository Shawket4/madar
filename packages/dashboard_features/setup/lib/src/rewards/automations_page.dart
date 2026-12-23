/// Rewards › Automations: what the programme does on its own: birthday gifts,
/// win-back, the sign-up check, and the pass (terms, locations). The same
/// settings as Rewards › Programme, its other half; Save sends the whole
/// settings object, for the top bar's branch.
library;

import 'dart:async';

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/setup_note.dart';
import 'birthday_preview.dart';
import 'programme_rules.dart';
import 'rewards_data.dart';
import 'rewards_page.dart';
import 'wallet_status.dart';

class AutomationsPage extends ConsumerWidget {
  const AutomationsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final title = t('nav.rewardsAutomations');
    final access = ref.watch(loyaltyAccessProvider);
    final refused = rewardsGate(
      ref,
      title: title,
      canSee: access.canReadProgram || access.canEditProgram,
    );
    if (refused != null) return refused;
    final branchId = ref.watch(scopeProvider.select((s) => s.branchId));
    return DashPageScope(
      branch: true,
      dates: false,
      child: DashListPage(
        title: title,
        description: t('rewards.automations.subtitle'),
        more: rewardsActs(ref),
        width: DashPageWidth.reading,
        // Another branch is another form, never the last one's numbers.
        child: _Form(key: ValueKey(branchId ?? 'org'), branchId: branchId),
      ),
    );
  }
}

class _Form extends ConsumerStatefulWidget {
  const _Form({required this.branchId, super.key});

  final String? branchId;

  @override
  ConsumerState<_Form> createState() => _FormState();
}

class _FormState extends ConsumerState<_Form> with ProgrammeRules<_Form> {
  bool _busy = false;
  String? _error;

  @override
  String? get branchId => widget.branchId;

  Future<void> _save() async {
    final t = ref.read(tProvider);
    if (!checkRules()) {
      setState(() => _error = t('loyalty.fixErrors'));
      return;
    }
    final bus = ref.read(realtimeBusProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await putRules(ref.read(orgIdProvider) ?? '');
      if (mounted) DashToast.success(context, t('loyalty.saved'));
    } on Object catch (e) {
      if (mounted) setState(() => _error = errorMessage(e, t));
    } finally {
      bus.invalidate(const [LoyaltyPaths.settings]);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final q = ref.watch(loyaltySettingsProvider(branchId));
    final canEdit = ref.watch(
      loyaltyAccessProvider.select((a) => a.canEditProgram),
    );
    final platform = ref.watch(authzProvider.select((a) => a.platform));
    if (q.awaitingFirst) return const RewardsFormLoading();
    final settings = q.value;
    if (settings == null) {
      return DashErrorState(
        title: t('loyalty.loadFailed'),
        message: q.hasError ? errorMessage(q.error, t) : null,
        retryLabel: t('common.retry'),
        retrying: q.isLoading,
        onRetry: () => ref.invalidate(loyaltySettingsProvider(branchId)),
      );
    }
    syncRules(settings);
    final gift = values.text('birthday_gift');
    final preview = birthdayPreviewOf(values, settings);

    return Column(
      key: const ValueKey('rewards-automations'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        ScopeNote(
          branchName: ref.watch(scopedBranchNameProvider),
          inherited: settingsInherited(settings, branchId),
          onFollow: canEdit ? () => unawaited(followBusiness()) : null,
          busy: following,
        ),
        if (!canEdit) SetupNote(t('loyalty.readOnly')),
        DashFormSection(
          title: t('loyalty.signUp'),
          children: [
            toggleRow(
              'require_otp',
              t('loyalty.requireOtp'),
              hint: t('loyalty.requireOtpHint'),
              enabled: canEdit,
            ),
          ],
        ),
        DashFormSection(
          title: t('loyalty.birthdays'),
          children: [
            toggleRow(
              'birthday_enabled',
              t('loyalty.birthdaysOn'),
              hint: t('loyalty.birthdaysHint'),
              enabled: canEdit,
            ),
            if (values.flag('birthday_enabled')) ...[
              Text(
                t('loyalty.birthdayGiftKind'),
                style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: DashSegmentedControl<String>(
                  key: const ValueKey('birthday-gift'),
                  semanticLabel: t('loyalty.birthdayGiftKind'),
                  enabled: canEdit,
                  value: gift,
                  onChanged: (v) => setRule('birthday_gift', v),
                  options: [
                    DashOption(
                      value: 'none',
                      label: t('loyalty.birthdayGiftKindNone'),
                    ),
                    DashOption(
                      value: 'amount',
                      label: t('loyalty.birthdayGiftKindAmount'),
                    ),
                    DashOption(
                      value: 'item',
                      label: t('loyalty.birthdayGiftKindItem'),
                    ),
                  ],
                ),
              ),
              if (gift == 'amount')
                textRow(
                  'birthday_reward_amount',
                  t('loyalty.birthdayGiftAmount'),
                  placeholder: t('loyalty.birthdayGiftNone'),
                  hint: t('loyalty.birthdayGiftHint'),
                  enabled: canEdit,
                ),
              if (gift == 'item')
                textRow(
                  'birthday_gift_days',
                  t('loyalty.birthdayGiftDays'),
                  hint: t('loyalty.birthdayGiftItemHint'),
                  number: true,
                  enabled: canEdit,
                ),
              textRow(
                'birthday_message',
                t('loyalty.birthdayMessage'),
                placeholder: t('loyalty.birthdayMessagePlaceholder'),
                enabled: canEdit,
              ),
              textRow(
                'birthday_message_ar',
                t('loyalty.birthdayMessageAr'),
                placeholder: t('loyalty.birthdayMessageArPlaceholder'),
                rtl: true,
                enabled: canEdit,
              ),
              if (preview != null) BirthdayPreviewPanel(settings: preview),
            ],
          ],
        ),
        DashFormSection(
          title: t('loyalty.quiet'),
          children: [
            toggleRow(
              'winback_enabled',
              t('loyalty.winback'),
              hint: t('loyalty.winbackHint'),
              enabled: canEdit,
            ),
            if (values.flag('winback_enabled')) ...[
              textRow(
                'winback_reward_amount',
                t('loyalty.winbackGift'),
                placeholder: t('loyalty.winbackGiftNone'),
                hint: t('loyalty.winbackGiftHint'),
                enabled: canEdit,
              ),
              textRow(
                'winback_message',
                t('loyalty.winbackMessage'),
                placeholder: t('loyalty.winbackMessagePlaceholder'),
                hint: t('loyalty.winbackMessageHint'),
                enabled: canEdit,
              ),
            ],
          ],
        ),
        DashFormSection(
          title: t('loyalty.onTheCard'),
          children: [
            textRow('terms', t('loyalty.terms'), enabled: canEdit),
            // Both wallets find the shop by the branch coordinates on the
            // pass. With none, the phone never prompts and nothing else would
            // say why.
            if ((settings.geofencedBranches ?? 0) == 0)
              Row(
                key: const ValueKey('loyalty-no-geofence'),
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Space.sm,
                children: [
                  DashIcon(
                    'map-pin',
                    size: IconSize.sm,
                    color: c.textSecondary,
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: Space.xs,
                      children: [
                        Text(
                          t('loyalty.noGeofence'),
                          style: DashType.bodyMedium.copyWith(
                            color: c.textPrimary,
                          ),
                        ),
                        Text(
                          t('loyalty.noGeofenceHint'),
                          style: DashType.small.copyWith(
                            color: c.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            // Platform only: it names Madar's own configuration.
            if (platform) WalletStatusPanel(branchId: branchId),
          ],
        ),
        DashSaveBar(
          dirty: rulesDirty,
          busy: _busy,
          onSave: () => unawaited(_save()),
          onDiscard: () {
            discardRules();
            setState(() => _error = null);
          },
          error: _error,
        ),
      ],
    );
  }
}
