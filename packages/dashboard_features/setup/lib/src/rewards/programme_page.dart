/// Rewards › Programme: what customers collect, what earns it and what it
/// buys, the limits, in one form with one Save; and beside it the join codes
/// (with tap to identify, the branch's NFC stands).
///
/// The rules (`/loyalty/settings`), what earns (`/loyalty/earning-items`) and
/// what it buys (`/loyalty/reward-items`) are three things to the server; Save
/// sends the ones that changed, rules first (the rest are priced and checked
/// by them). The scope is the top bar's: "All branches" is the business's own,
/// a branch is that branch's override.
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart'
    show MenuItem, PutEarningItems, PutRewardItems;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/setup_note.dart';
import 'fields.dart';
import 'item_lists.dart';
import 'programme_rules.dart';
import 'rewards_data.dart';
import 'rewards_page.dart';
import 'sign_up_code.dart';
import 'tap_card.dart';
import 'tap_data.dart' show tapSettingsWarmProvider;

class ProgrammePage extends ConsumerWidget {
  const ProgrammePage({this.tab, super.key});

  /// `?tab=codes`; anything else is the programme.
  final String? tab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final title = t('nav.rewardsProgramme');
    final access = ref.watch(loyaltyAccessProvider);
    final refused = rewardsGate(
      ref,
      title: title,
      canSee: access.canReadProgram || access.canEditProgram,
    );
    if (refused != null) return refused;
    final orgId = ref.watch(orgIdProvider) ?? '';
    final branchId = ref.watch(scopeProvider.select((s) => s.branchId));
    final codes = tab == 'codes';
    return DashPageScope(
      branch: true,
      dates: false,
      child: DashListPage(
        title: title,
        description: t('rewards.programme.subtitle'),
        more: rewardsActs(ref),
        width: DashPageWidth.reading,
        tabs: DashTabs<Object?>(
          value: codes ? 'codes' : 'programme',
          onChange: (v) => context.go(
            v == 'codes'
                ? '/rewards/programme?tab=codes'
                : '/rewards/programme',
          ),
          onIntent: (v) {
            // The branch's tap stands, for who may set them up.
            if (v == 'codes' && branchId != null) {
              ref.warm(tapSettingsWarmProvider(branchId));
            }
          },
          items: [
            DashTab(value: 'programme', label: t('rewards.programme.tabRules')),
            DashTab(value: 'codes', label: t('rewards.programme.tabCodes')),
          ],
        ),
        child: codes
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.lg,
                children: [
                  SignUpCode(
                    orgId: orgId,
                    branchId: branchId,
                    branchName: ref.watch(scopedBranchNameProvider),
                  ),
                  // Nothing for someone who may not set the stands up.
                  TapCard(orgId: orgId, branchId: branchId),
                ],
              )
            // Another branch is another form, never the last one's numbers.
            : ProgrammeForm(
                key: ValueKey(branchId ?? 'org'),
                orgId: orgId,
                branchId: branchId,
              ),
      ),
    );
  }
}

class ProgrammeForm extends ConsumerStatefulWidget {
  const ProgrammeForm({required this.orgId, required this.branchId, super.key});

  final String orgId;
  final String? branchId;

  @override
  ConsumerState<ProgrammeForm> createState() => _ProgrammeFormState();
}

class _ProgrammeFormState extends ConsumerState<ProgrammeForm>
    with ProgrammeRules<ProgrammeForm> {
  /// The two lists as edited; null = the server's.
  List<RewardRow>? _rewards;
  List<EarningRow>? _earning;
  bool _busy = false;
  String? _error;

  @override
  String? get branchId => widget.branchId;

  Future<void> _save({
    required List<RewardRow>? rewards,
    required List<EarningRow>? earning,
    required List<MenuItem>? menu,
  }) async {
    final t = ref.read(tProvider);
    final rulesOk = !rulesDirty || checkRules();
    if (!rulesOk ||
        (rewards != null &&
            rewardProblems(rewards, menu).any(rewardBlocking))) {
      setState(() => _error = t('loyalty.fixErrors'));
      return;
    }
    final api = ref.read(apiProvider).loyalty;
    final bus = ref.read(realtimeBusProvider);
    final mode = values.mode;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (rulesDirty) await putRules(widget.orgId);
      if (earning != null) {
        await api.putLoyaltyEarningItems(
          body: PutEarningItems(
            branchId: branchId,
            menuItemIds: earningToWire(earning),
            explicitNulls: const {'branch_id'},
          ),
        );
        // A list changed while the save ran stays, still to be saved.
        if (mounted && identical(_earning, earning)) {
          setState(() => _earning = null);
        }
      }
      if (rewards != null) {
        await api.putLoyaltyRewardItems(
          body: PutRewardItems(
            branchId: branchId,
            items: rewardsToWire(rewards, mode),
            explicitNulls: const {'branch_id'},
          ),
        );
        if (mounted && identical(_rewards, rewards)) {
          setState(() => _rewards = null);
        }
      }
      if (mounted) DashToast.success(context, t('loyalty.saved'));
    } on Object catch (e) {
      if (mounted) setState(() => _error = loyaltyServerError(e, t).message);
    } finally {
      // What was saved before a refusal is saved: read it all again.
      bus.invalidate(const [
        LoyaltyPaths.settings,
        LoyaltyPaths.earningItems,
        LoyaltyPaths.rewardItems,
        '/loyalty/tracks',
      ]);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final access = ref.watch(loyaltyAccessProvider);
    final canEdit = access.canEditProgram;
    final settingsQ = ref.watch(loyaltySettingsProvider(branchId));
    final rewardsQ = ref.watch(rewardItemsProvider(branchId));
    final earningQ = ref.watch(earningItemsProvider(branchId));
    final reads = [settingsQ, rewardsQ, earningQ];
    if (reads.any((q) => q.failedFirst)) {
      return DashErrorState(
        title: t('loyalty.loadFailed'),
        message: errorMessage(reads.firstWhere((q) => q.failedFirst).error, t),
        retryLabel: t('common.retry'),
        retrying: reads.any((q) => q.isLoading),
        onRetry: () {
          if (settingsQ.failedFirst) {
            ref.invalidate(loyaltySettingsProvider(branchId));
          }
          if (rewardsQ.failedFirst) {
            ref.invalidate(rewardItemsProvider(branchId));
          }
          if (earningQ.failedFirst) {
            ref.invalidate(earningItemsProvider(branchId));
          }
        },
      );
    }
    final settings = settingsQ.value;
    final catalogue = rewardsQ.value;
    final earners = earningQ.value;
    if (settings == null || catalogue == null || earners == null) {
      return const RewardsFormLoading();
    }
    syncRules(settings);
    final menu = widget.orgId.isEmpty
        ? null
        : ref.watch(loyaltyMenuProvider(widget.orgId)).value;
    final branchName = ref.watch(scopedBranchNameProvider);
    final mode = values.mode;
    final points = mode == 'points';
    final perItem = values.flag('stamp_per_line_item');
    final anyItem = values.flag('reward_any_item');
    final inherited = settingsInherited(settings, branchId);
    final rewards = _rewards ?? rewardRowsFrom(catalogue.items);
    final earning = _earning ?? earningRowsFrom(earners.items);
    // The earning list is not on screen when it is not in force, and is then
    // neither checked nor sent. The rewards always are in force: with "Any
    // item" on, a listed one still keeps its own price.
    final rewardsDirty = rewardsChanged(rewards, catalogue.items);
    final earningDirty =
        !points && perItem && earningChanged(earning, earners.items);
    final startsAt = wholeOf(values.text('default_reward_cost')) ?? 0;
    final fills = cardSize(startsAt, rewards, anyItem: anyItem);
    String unit(num n) => loyaltyUnit(t, mode, n);
    final small = DashType.small.copyWith(color: c.textSecondary);
    Widget pill({required bool follows}) =>
        ScopePill(branchName: branchName, own: !follows);
    final sizeWords = points
        ? t('rewards.tracks.firstReward')
        : t('rewards.tracks.size');
    final givesWords = points
        ? t('rewards.tracks.givesPoints')
        : t('rewards.tracks.gives');
    final cap = settings.effectiveBalanceCap;

    return Column(
      key: const ValueKey('rewards-programme'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        ScopeNote(
          branchName: branchName,
          inherited: inherited,
          onFollow: canEdit ? () => unawaited(followBusiness()) : null,
          busy: following,
        ),
        if (!canEdit) SetupNote(t('loyalty.readOnly')),
        DashFormSection(
          title: t('rewards.programme.basics'),
          children: [
            toggleRow(
              'enabled',
              t('loyalty.enabled'),
              hint: t('loyalty.enabledHint'),
              enabled: canEdit,
            ),
            LoyaltyPair(
              first: textRow(
                'program_name',
                t('loyalty.programName'),
                enabled: canEdit,
              ),
              second: textRow(
                'program_name_ar',
                t('loyalty.programNameAr'),
                rtl: true,
                enabled: canEdit,
              ),
            ),
          ],
        ),
        DashFormSection(
          title: t('loyalty.whatTheyCollect'),
          hint: t('loyalty.whatTheyCollectHint'),
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DashSegmentedControl<String>(
                key: const ValueKey('loyalty-mode'),
                semanticLabel: t('loyalty.whatTheyCollect'),
                enabled: canEdit,
                value: mode,
                onChanged: (m) => setRule('mode', m),
                options: [
                  DashOption(value: 'visits', label: t('loyalty.modeVisits')),
                  DashOption(value: 'points', label: t('loyalty.modePoints')),
                ],
              ),
            ),
            if (points) ...[
              textRow(
                'earn_egp_per_point',
                t('loyalty.earnRate'),
                hint: t('loyalty.tipsNeverEarn'),
                number: true,
                enabled: canEdit,
              ),
              toggleRow(
                'earn_on_discounted',
                t('loyalty.onDiscounted'),
                subdued: true,
                enabled: canEdit,
              ),
              toggleRow(
                'earn_include_tax',
                t('loyalty.includeTax'),
                subdued: true,
                enabled: canEdit,
              ),
            ],
          ],
        ),
        DashFormSection(
          key: const ValueKey('rewards-main-card'),
          title: points
              ? t('rewards.tracks.pointsTitle')
              : t('rewards.common.trackOne'),
          children: [
            _Part(
              title: sizeWords,
              pill: pill(follows: inherited),
              children: [
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SizedBox(
                    width: Space.xxl * 7,
                    child: textRow(
                      'default_reward_cost',
                      sizeWords,
                      labelShown: false,
                      number: true,
                      enabled: canEdit,
                    ),
                  ),
                ),
                if (rewards.isNotEmpty && fills != startsAt)
                  Text(
                    t(
                      'rewards.tracks.fillsAt',
                      args: {
                        'n': fills,
                        'unit': unit(fills),
                        'start': startsAt,
                      },
                    ),
                    key: const ValueKey('rewards-fills-at'),
                    style: small,
                  ),
              ],
            ),
            if (!points)
              _Part(
                title: t('rewards.tracks.earns'),
                pill: pill(follows: perItem ? earners.inherited : inherited),
                children: [
                  _Choice(
                    key: const ValueKey('rewards-earns'),
                    label: t('rewards.tracks.earns'),
                    enabled: canEdit,
                    value: perItem,
                    off: t('rewards.tracks.everyOrder'),
                    on: t('rewards.tracks.everyItem'),
                    onChanged: (v) => setRule('stamp_per_line_item', v),
                  ),
                  Text(
                    !perItem
                        ? t('rewards.tracks.earnsOrder')
                        : branchId != null
                        ? t(
                            earning.isEmpty
                                ? 'rewards.tracks.earnsBranchNone'
                                : 'rewards.tracks.earnsBranchSome',
                          )
                        : earning.isEmpty
                        ? t('rewards.tracks.earnsAll')
                        : t('rewards.tracks.earnsSome'),
                    style: small,
                  ),
                  if (perItem)
                    EarningItems(
                      rows: earning,
                      menu: menu,
                      onChanged: canEdit
                          ? (rows) => setState(() => _earning = rows)
                          : null,
                    ),
                ],
              ),
            _Part(
              title: givesWords,
              pill: pill(follows: anyItem ? inherited : catalogue.inherited),
              children: [
                _Choice(
                  key: const ValueKey('rewards-gives'),
                  label: givesWords,
                  enabled: canEdit,
                  value: anyItem,
                  off: t('rewards.tracks.givesList'),
                  on: t('rewards.tracks.givesAny'),
                  onChanged: (v) => setRule('reward_any_item', v),
                ),
                Text(
                  anyItem
                      ? t(
                          rewards.isNotEmpty
                              ? 'rewards.tracks.givesAnyElse'
                              : branchId != null
                              ? 'rewards.tracks.givesAnyBranch'
                              : 'rewards.tracks.givesAnyHint',
                          args: {'n': startsAt, 'unit': unit(startsAt)},
                        )
                      : rewards.isEmpty
                      ? t(
                          branchId != null
                              ? 'rewards.tracks.givesBranchNone'
                              : 'rewards.tracks.givesNone',
                        )
                      : t('rewards.tracks.givesListHint'),
                  style: small,
                ),
                // A listed item keeps its own price with "Any item" on (the
                // server's rule), so it is shown.
                if (!anyItem || rewards.isNotEmpty)
                  RewardItems(
                    rows: rewards,
                    menu: menu,
                    mode: mode,
                    startsAt: startsAt > 0 ? startsAt : 1,
                    onChanged: canEdit
                        ? (rows) => setState(() => _rewards = rows)
                        : null,
                  ),
              ],
            ),
          ],
        ),
        DashFormSection(
          title: t('loyalty.limits'),
          hint: t('loyalty.limitsHint'),
          children: [
            toggleRow(
              'balance_cap_enabled',
              t('loyalty.capBalance'),
              hint: t('loyalty.capBalanceHint'),
              enabled: canEdit,
            ),
            if (values.flag('balance_cap_enabled'))
              textRow(
                'balance_cap',
                '${t('loyalty.capBalanceMax')} '
                    '(${unit(dashParseNumber(values.text('balance_cap')) ?? 0)})',
                hint: values.text('balance_cap').isNotEmpty
                    ? null
                    : cap != null
                    ? t(
                        'loyalty.capBalanceDerived',
                        args: {'amount': loyaltyCost(t, mode, cap)},
                      )
                    : t('loyalty.capBalanceMaxHint'),
                number: true,
                enabled: canEdit,
              ),
            textRow(
              'max_rewards_per_order',
              t('loyalty.maxRewardsPerOrder'),
              placeholder: t('loyalty.maxRewardsPerOrderNone'),
              hint: t('loyalty.maxRewardsPerOrderHint'),
              number: true,
              enabled: canEdit,
            ),
          ],
        ),
        DashSaveBar(
          dirty: rulesDirty || rewardsDirty || earningDirty,
          busy: _busy,
          error: _error,
          onSave: () => unawaited(
            _save(
              rewards: rewardsDirty ? rewards : null,
              earning: earningDirty ? earning : null,
              menu: menu,
            ),
          ),
          onDiscard: () {
            discardRules();
            setState(() {
              _rewards = null;
              _earning = null;
              _error = null;
            });
          },
        ),
      ],
    );
  }
}

/// One question of the card, and whose answer it is.
class _Part extends StatelessWidget {
  const _Part({
    required this.title,
    required this.pill,
    required this.children,
  });

  final String title;
  final Widget pill;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: Space.sm,
    children: [
      Wrap(
        spacing: Space.sm,
        runSpacing: Space.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            title,
            style: DashType.bodyStrong.copyWith(
              color: context.madarColors.textPrimary,
            ),
          ),
          pill,
        ],
      ),
      ...children,
    ],
  );
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.value,
    required this.off,
    required this.on,
    required this.onChanged,
    required this.enabled,
    super.key,
  });

  final String label;
  final bool value;
  final String off;
  final String on;
  final ValueChanged<bool> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: DashSegmentedControl<bool>(
      semanticLabel: label,
      enabled: enabled,
      value: value,
      onChanged: onChanged,
      options: [
        DashOption(value: false, label: off),
        DashOption(value: true, label: on),
      ],
    ),
  );
}
