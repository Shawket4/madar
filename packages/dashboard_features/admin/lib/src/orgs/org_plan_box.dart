/// What the shop pays for, in the organization editor (the web's
/// `org-dialog.tsx`): Paid or Free, the loyalty add-on sold on its own, and
/// what a Free shop has past Free's limits.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show AddonRequest, Org, PlanState;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/org_errors.dart';
import 'org_form_parts.dart';

const String _loyalty = 'loyalty';

/// `GET /orgs/{id}/plan`: the limits a Free shop is held to, and its add-ons.
final orgPlanStateProvider = FutureProvider.autoDispose
    .family<PlanState, String>((ref, id) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/orgs/$id/plan'));
      return ref.watch(apiProvider).orgs.getOrgPlan(id: id);
    });

class OrgPlanBox extends ConsumerWidget {
  const OrgPlanBox({
    required this.org,
    required this.plan,
    required this.onChanged,
    super.key,
  });

  /// As the server holds it.
  final Org org;

  /// As picked: `paid` or `free`.
  final String plan;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return OrgMutedBox(
      child: DashSelectField<String>(
        key: const ValueKey('org-plan'),
        label: t('orgs.plan'),
        value: plan,
        options: [
          for (final p in const ['paid', 'free'])
            DashOption(value: p, label: t('plan.$p')),
        ],
        description: plan == 'free' && org.plan != 'free'
            ? t('orgs.planDowngradeHint')
            : t(
                org.signupSource == 'self'
                    ? 'orgs.planSelfHint'
                    : 'orgs.planHint',
              ),
        onChanged: onChanged,
      ),
    );
  }
}

/// Loyalty on the Free plan (Rewards by Madar). It saves at once, apart from
/// the form: it is a sale, not an edit of the shop.
class LoyaltyAddonSwitch extends ConsumerStatefulWidget {
  const LoyaltyAddonSwitch({required this.orgId, super.key});

  final String orgId;

  @override
  ConsumerState<LoyaltyAddonSwitch> createState() => _LoyaltyAddonSwitchState();
}

class _LoyaltyAddonSwitchState extends ConsumerState<LoyaltyAddonSwitch> {
  bool _busy = false;

  Future<void> _set(bool on) async {
    final t = ref.read(tProvider);
    final orgs = ref.read(apiProvider).orgs;
    final bus = ref.read(realtimeBusProvider);
    setState(() => _busy = true);
    try {
      if (on) {
        await orgs.putOrgAddon(
          id: widget.orgId,
          feature: _loyalty,
          body: const AddonRequest(),
        );
      } else {
        await orgs.endOrgAddon(id: widget.orgId, feature: _loyalty);
      }
      bus.invalidate(['/orgs/${widget.orgId}']);
    } on Object catch (e) {
      if (mounted) DashToast.error(context, orgErrorWords(e, t));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final plan = ref.watch(orgPlanStateProvider(widget.orgId));
    return OrgSwitchBox(
      key: const ValueKey('org-addon-loyalty'),
      label: t('orgs.addonLoyalty'),
      hint: t('orgs.addonLoyaltyHint'),
      value: plan.value?.addons?.contains(_loyalty) ?? false,
      enabled: plan.hasValue && !_busy,
      onChanged: _set,
    );
  }
}

/// A shop moved to Free keeps all its branches and sells on one till in each:
/// why a till says "not active", and what to do about it.
class OverFreeLimitsNote extends ConsumerWidget {
  const OverFreeLimitsNote({required this.orgId, super.key});

  final String orgId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plan = ref.watch(orgPlanStateProvider(orgId)).value;
    if (plan == null ||
        plan.plan != 'free' ||
        (!plan.overBranchLimit && plan.inactiveTills == 0)) {
      return const SizedBox.shrink();
    }
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final small = DashType.body.copyWith(color: c.textSecondary);
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        key: const ValueKey('org-over-free'),
        padding: const EdgeInsets.all(Space.md),
        decoration: BoxDecoration(
          color: c.warning.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(Radii.xs),
          border: Border.all(color: c.warning.withValues(alpha: 0.4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: Space.xs,
          children: [
            Text(
              t('orgs.overFreeTitle'),
              style: DashType.bodyMedium.copyWith(color: c.textPrimary),
            ),
            if (plan.overBranchLimit)
              Text(
                t(
                  'orgs.overFreeBranches',
                  args: {
                    'branches': plan.liveBranches,
                    'limit': plan.branchLimit ?? 1,
                  },
                ),
                style: small,
              ),
            if (plan.inactiveTills > 0)
              Text(
                t('orgs.overFreeTills', args: {'tills': plan.inactiveTills}),
                style: small,
              ),
            Text(t('orgs.overFreeAction'), style: small),
          ],
        ),
      ),
    );
  }
}
