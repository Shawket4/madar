/// `/settings/plan` (web `features/settings/plan-pane.tsx`), a Free shop's: the
/// plan's limits in plain words and, for each branch, its tills with their
/// last sale and which one is active. A Free branch sells on ONE till (without
/// the realtime stream two tills cannot stay in step); the owner chooses which
/// here. The others show "this till isn't active" until the owner switches
/// them or the shop moves to the paid plan.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show ActiveTillRequest, PlanBranch, PlanState, PlanTill;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/ruled_list.dart';
import '../shared/rules_read.dart';

/// `GET /orgs/{id}/plan` (getOrgPlan).
final orgPlanProvider = FutureProvider.autoDispose.family<PlanState, String>((
  ref,
  orgId,
) {
  ref.webCache();
  ref.watch(realtimeEpochProvider('/orgs/$orgId/plan'));
  return ref.watch(apiProvider).orgs.getOrgPlan(id: orgId);
});

void prefetchPlan(DashPrefetcher warm, Scope s) {
  if (s.orgId != null) warm(orgPlanProvider(s.orgId!));
}

/// What a till is called: its label when it has one, else its short code.
String planTillName(PlanTill till) {
  final label = (till.label ?? '').trim();
  return label.isEmpty ? till.code : label;
}

class PlanPage extends ConsumerWidget {
  const PlanPage({super.key});

  static const String path = '/settings/plan';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final orgId = ref.watch(orgIdProvider);
    return DashPageScope(
      branch: false,
      dates: false,
      child: DashListPage(
        title: t('settings.plan'),
        description: t('plan.pane.desc'),
        child: orgId == null
            ? DashEmptyState(icon: 'badge-check', title: t('users.pickOrg'))
            : RulesRead<PlanState>(
                provider: orgPlanProvider(orgId),
                title: t('plan.pane.loadError'),
                builder: (context, plan) => plan.plan == 'free'
                    ? _FreePlan(orgId: orgId, plan: plan)
                    : DashEmptyState(
                        key: const ValueKey('plan-paid'),
                        icon: 'badge-check',
                        title: t('plan.pane.paidTitle'),
                        description: t('plan.pane.paidBody'),
                      ),
              ),
      ),
    );
  }
}

class _FreePlan extends ConsumerStatefulWidget {
  const _FreePlan({required this.orgId, required this.plan});

  final String orgId;
  final PlanState plan;

  @override
  ConsumerState<_FreePlan> createState() => _FreePlanState();
}

class _FreePlanState extends ConsumerState<_FreePlan> {
  /// The till being switched to.
  String? _switching;

  Future<void> _switchTo(PlanBranch branch, PlanTill till) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).orgs;
    final bus = ref.read(realtimeBusProvider);
    final others = [
      for (final x in branch.tills)
        if (x.deviceId != till.deviceId && x.active) planTillName(x),
    ];
    final ok = await dashConfirm(
      context,
      title: t(
        'plan.pane.switchTitle',
        args: {'till': planTillName(till), 'branch': branch.name},
      ),
      text: others.isEmpty
          ? t('plan.pane.switchBodyNone')
          : t(
              'plan.pane.switchBody',
              args: {'others': others.join(t('common.listSeparator'))},
            ),
      verb: t('plan.pane.switch'),
    );
    if (!ok || !mounted) return;
    setState(() => _switching = till.deviceId);
    try {
      await api.putActiveTill(
        id: widget.orgId,
        body: ActiveTillRequest(
          branchId: branch.branchId,
          deviceId: till.deviceId,
        ),
      );
      bus.invalidate(['/orgs/${widget.orgId}/plan']);
      if (mounted) DashToast.success(context, t('plan.pane.switched'));
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    } finally {
      if (mounted) setState(() => _switching = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final plan = widget.plan;
    final canSwitch = ref.watch(
      authzProvider.select(
        (a) => a.may(Act.planActiveTillChoose, olderServer: a.owner),
      ),
    );
    final muted = DashType.body.copyWith(color: c.textSecondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xl,
      children: [
        DashFormSection(
          key: const ValueKey('plan-free'),
          title: t('plan.pane.yourPlan'),
          trailing: DashStatusPill(
            label: t('plan.free'),
            icon: 'badge-check',
            tone: DashTone.info,
          ),
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.xs,
              children: [
                for (final line in const [
                  'plan.pane.limitBranch',
                  'plan.pane.limitStaff',
                  'plan.pane.limitFeatures',
                ])
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: Space.sm,
                    children: [
                      Text('•', style: muted),
                      Expanded(child: Text(t(line), style: muted)),
                    ],
                  ),
              ],
            ),
            if (plan.overBranchLimit)
              Container(
                key: const ValueKey('plan-over-branches'),
                padding: const EdgeInsets.all(Space.md),
                decoration: BoxDecoration(
                  color: DashTone.warning.wash(c),
                  borderRadius: BorderRadius.circular(Radii.control),
                ),
                child: Text(
                  t(
                    'plan.pane.overBranches',
                    args: {
                      'branches': plan.liveBranches,
                      'limit': plan.branchLimit ?? 1,
                    },
                  ),
                  style: DashType.body.copyWith(color: c.textPrimary),
                ),
              ),
          ],
        ),
        if (plan.branches.isEmpty)
          DashEmptyState(icon: 'store', title: t('plan.pane.noBranches')),
        for (final b in plan.branches) _branch(t, b, canSwitch: canSwitch),
        if (!canSwitch)
          Text(
            t('plan.pane.ownerOnly'),
            key: const ValueKey('plan-owner-only'),
            style: muted,
          ),
      ],
    );
  }

  Widget _branch(Translator t, PlanBranch branch, {required bool canSwitch}) {
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    return DashFormSection(
      key: ValueKey('plan-branch-${branch.branchId}'),
      title: branch.name,
      children: [
        if (branch.tills.isEmpty)
          Text(
            t('plan.pane.noTills'),
            style: DashType.body.copyWith(color: c.textSecondary),
          )
        else
          RuledList(
            padding: const EdgeInsets.all(Space.md),
            children: [
              for (final till in branch.tills)
                Wrap(
                  key: ValueKey('plan-till-${till.deviceId}'),
                  spacing: Space.md,
                  runSpacing: Space.sm,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          planTillName(till),
                          style: DashType.bodyMedium.copyWith(
                            color: c.textPrimary,
                          ),
                        ),
                        RuleNote(
                          [
                            till.lastSaleAt == null
                                ? t('plan.pane.noSales')
                                : t(
                                    'plan.pane.lastSale',
                                    args: {'when': f.fmtStamp(till.lastSaleAt)},
                                  ),
                            t(
                              'plan.pane.lastSeen',
                              args: {'when': f.fmtStamp(till.lastSeenAt)},
                            ),
                          ].join(' · '),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: Space.sm,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        DashStatusPill(
                          label: t(
                            till.active ? 'plan.pane.active' : 'plan.pane.off',
                          ),
                          tone: till.active
                              ? DashTone.success
                              : DashTone.neutral,
                        ),
                        if (!till.active && canSwitch)
                          DashButton(
                            label: t('plan.pane.switch'),
                            variant: DashButtonVariant.outline,
                            size: DashButtonSize.compact,
                            loading: _switching == till.deviceId,
                            onPressed: _switching == null
                                ? () => _switchTo(branch, till)
                                : null,
                          ),
                      ],
                    ),
                  ],
                ),
            ],
          ),
      ],
    );
  }
}
