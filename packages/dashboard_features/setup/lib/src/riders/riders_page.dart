/// `/settings/riders` Riders (web `features/riders/riders-page.tsx`): the
/// people who deliver for the business, what they earn and the cash they
/// hold, and the rules of the scope in the header (the business, or the
/// branch picked there). Earnings are a running total: Madar pays nobody.
///
/// Rendered inside the settings shell (`routes.dart`); refuses in place
/// without `delivery.riders.manage` and asks nothing.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show Branch, RiderReportRow, RiderRow, RiderRules, RiderRulesInput;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/scope.dart';
import 'rider_dialog.dart';
import 'riders_data.dart';
import 'rules_fields.dart';

/// The web's `prefetchRoute('/settings/riders')`.
void prefetchRiders(DashPrefetcher warm, Scope s) {
  if (s.orgId == null) return;
  final authz = warm.read(authzProvider);
  if (!authz.ready || !authz.can(Cap.deliveryRidersManage)) return;
  warm(ridersProvider);
  warm(riderRulesProvider);
  warm(branchesProvider);
  final fmt = warm.read(formatProvider);
  warm(
    riderReportProvider((
      from: fmt.businessDate(s.range.fromInstant),
      to: fmt.businessDate(s.range.toInstant),
      branchId: s.branchId,
    )),
  );
}

/// A rider and what they did in the period (null: nothing).
typedef RiderLine = ({RiderRow rider, RiderReportRow? did});

class RidersPage extends ConsumerWidget {
  const RidersPage({super.key});

  static const String path = '/settings/riders';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final authz = ref.watch(authzProvider);
    if (authz.ready && !authz.can(Cap.deliveryRidersManage)) {
      return SetupRefusalPane(
        key: const ValueKey('rid-restricted'),
        title: t('riders.title'),
        stateTitle: t('common.restrictedTitle'),
        message: t('riders.noAccess'),
      );
    }
    if (!authz.ready && authz.error != null) return const AuthzLoadError();
    final branches = ref.watch(branchesProvider).value;
    return DashPageScaffold(
      title: t('riders.title'),
      subtitle: t('riders.subtitle'),
      width: DashPageWidth.reading,
      actions: [
        DashButton(
          key: const ValueKey('rid-add'),
          label: t('riders.add'),
          icon: 'plus',
          onPressed: authz.ready && branches != null
              ? () => showRiderDialog(context, rider: null, branches: branches)
              : null,
        ),
      ],
      body: authz.ready
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.xl,
              children: [
                const _Rules(),
                _Riders(branches: branches ?? const []),
              ],
            )
          : const DashSkeleton(height: 192, radius: Radii.card),
    );
  }
}

/// The rules of the header's scope: read, then the card.
class _Rules extends ConsumerWidget {
  const _Rules();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final q = ref.watch(riderRulesProvider);
    final branchId = ref.watch(scopeProvider.select((s) => s.branchId));
    if (q.failedFirst) {
      return DashErrorState(
        key: const ValueKey('rid-rules-failed'),
        title: t('riders.loadFailed'),
        message: errorMessage(q.error, t),
        retryLabel: t('common.retry'),
        retrying: q.isLoading,
        onRetry: () => ref.invalidate(riderRulesProvider),
      );
    }
    final all = q.value;
    if (all == null) return const DashSkeleton(height: 192, radius: Radii.card);
    final saved = branchId == null
        ? all.org
        : all.branches.where((b) => b.branchId == branchId).firstOrNull?.rules;
    return _RulesCard(
      key: ValueKey('rid-rules-${branchId ?? 'org'}'),
      branchId: branchId,
      saved: saved,
    );
  }
}

/// What is on screen until saved, per scope; null = as saved.
final _rulesDraftProvider = NotifierProvider.autoDispose
    .family<RidersCell<RulesDraft?>, RulesDraft?, String?>(
      (_) => RidersCell(() => null),
    );

final _rulesBusyProvider =
    NotifierProvider.autoDispose<RidersCell<bool>, bool>(
      () => RidersCell(() => false),
    );

class _RulesCard extends ConsumerWidget {
  const _RulesCard({required this.branchId, required this.saved, super.key});

  final String? branchId;
  final RiderRules? saved;

  Future<void> _save(
    BuildContext context,
    WidgetRef ref,
    RulesDraft draft,
  ) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).riders;
    final bus = ref.read(realtimeBusProvider);
    final busy = ref.read(_rulesBusyProvider.notifier)..set(true);
    try {
      await api.putRiderRules(
        body: RiderRulesInput(branchId: branchId, rules: draft.toRules()),
      );
    } on Object catch (e) {
      if (!context.mounted) return;
      busy.set(false);
      DashToast.error(context, errorMessage(e, t));
      return;
    }
    invalidateRiders(bus);
    if (!context.mounted) return;
    busy.set(false);
    DashToast.success(context, t('riders.rulesSaved'));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final authz = ref.watch(authzProvider);
    final before = RulesDraft.of(saved);
    final draft = ref.watch(_rulesDraftProvider(branchId)) ?? before;
    final branch = ref
        .watch(branchesProvider)
        .value
        ?.where((b) => b.id == branchId)
        .firstOrNull;
    final org = branchId == null;
    // The business's own rule reaches every branch.
    final may = !org || authz.canEverywhere(Cap.deliveryRidersManage);
    return DashCard(
      padding: EdgeInsets.all(
        DashBreakpoints.isPhone(context) ? Space.lg : Space.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: DashMetrics.hair,
            children: [
              Text(
                org
                    ? t('riders.rulesOrg')
                    : t('riders.rulesBranch', args: {'branch': branch?.name}),
                style: DashType.bodyStrong.copyWith(color: c.textPrimary),
              ),
              Text(
                t(org ? 'riders.rulesOrgHint' : 'riders.rulesBranchHint'),
                style: DashType.small.copyWith(color: c.textSecondary),
              ),
            ],
          ),
          RulesFields(
            level: org ? RulesLevel.org : RulesLevel.branch,
            value: draft,
            enabled: may,
            onChanged: ref.read(_rulesDraftProvider(branchId).notifier).set,
          ),
          if (may)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: DashButton(
                key: const ValueKey('rid-rules-save'),
                label: t('common.save'),
                loading: ref.watch(_rulesBusyProvider),
                onPressed: draft.valid && draft != before
                    ? () => _save(context, ref, draft)
                    : null,
              ),
            )
          else
            Text(
              t('riders.rulesOrgLocked'),
              style: DashType.small.copyWith(color: c.textSecondary),
            ),
        ],
      ),
    );
  }
}

class _Riders extends ConsumerWidget {
  const _Riders({required this.branches});

  final List<Branch> branches;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final scope = ref.watch(currentScopeProvider);
    final branchId = scope.branchId;
    final riders = ref.watch(ridersProvider);
    final report = ref.watch(
      riderReportProvider((
        from: fmt.businessDate(scope.range.fromInstant),
        to: fmt.businessDate(scope.range.toInstant),
        branchId: branchId,
      )),
    );
    final did = {
      for (final r in report.value ?? const <RiderReportRow>[]) r.riderId: r,
    };
    final nameOf = {for (final b in branches) b.id: b.name};
    final rows = <RiderLine>[
      for (final r in riders.value ?? const <RiderRow>[])
        if (branchId == null ||
            r.branchIds.contains(branchId) ||
            did.containsKey(r.id))
          (rider: r, did: did[r.id]),
    ];
    void open(RiderRow? r) =>
        showRiderDialog(context, rider: r, branches: branches);
    DashColumn<RiderLine> number(
      String id,
      String label,
      int Function(RiderReportRow d) of, {
      bool money = false,
    }) => DashColumn(
      id: id,
      label: t(label),
      numeric: true,
      text: (l) {
        final v = l.did == null ? 0 : of(l.did!);
        return money ? fmt.fmtMoney(v) : fmt.fmtNumber(v);
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        DashSectionHeader(
          title: t('riders.listTitle'),
          description: t('riders.listHint'),
        ),
        if (report.hasError)
          Text(
            errorMessage(report.error, t),
            key: const ValueKey('rid-report-failed'),
            style: DashType.body.copyWith(color: c.danger),
          ),
        DashDataTable<RiderLine>(
          key: const ValueKey('rid-table'),
          rows: rows,
          rowKey: (l) => l.rider.id,
          loading: riders.awaitingFirst,
          errorMessage: riders.failedFirst
              ? errorMessage(riders.error, t)
              : null,
          retrying: riders.isLoading,
          onRetry: () => ref.invalidate(ridersProvider),
          hideViewOptions: true,
          onRowTap: (l) => open(l.rider),
          rowSemanticLabel: (l) => l.rider.name,
          empty: DashEmptyState(
            icon: 'bike',
            title: t('riders.empty'),
            description: t('riders.emptyHint'),
            action: DashButton(
              key: const ValueKey('rid-empty-add'),
              label: t('riders.add'),
              icon: 'plus',
              onPressed: () => open(null),
            ),
          ),
          columns: [
            DashColumn(
              id: 'name',
              label: t('riders.rider'),
              phone: DashPhoneRole.title,
              flex: 3,
              minWidth: 160,
              text: (l) => l.rider.name,
              cell: (context, l) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  MadarClippedText(
                    l.rider.name,
                    textDirection: dashTextDirectionOf(l.rider.name),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DashType.bodyMedium.copyWith(
                      color: c.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    dashFormatPhoneDisplay(l.rider.phone),
                    textDirection: TextDirection.ltr,
                    style: DashType.small.copyWith(color: c.textSecondary),
                  ),
                ],
              ),
            ),
            DashColumn(
              id: 'status',
              label: t('common.status'),
              cell: (context, l) => Align(
                alignment: AlignmentDirectional.centerStart,
                child: DashStatusPill(
                  label: t(
                    !l.rider.isActive
                        ? 'riders.stopped'
                        : l.rider.online
                        ? 'riders.online'
                        : 'riders.offline',
                  ),
                  tone: l.rider.isActive && l.rider.online
                      ? DashTone.success
                      : DashTone.neutral,
                ),
              ),
            ),
            number('cash', 'riders.cashHeld', (d) => d.cashHeld, money: true),
            number('earned', 'riders.earned', (d) => d.earned, money: true),
            number('delivered', 'riders.delivered', (d) => d.delivered),
            number('returned', 'riders.returned', (d) => d.returned),
            DashColumn(
              id: 'branches',
              label: t('riders.branches'),
              text: (l) =>
                  l.rider.branchIds.map((b) => nameOf[b]).nonNulls.join(' · '),
            ),
            DashColumn(
              id: 'pay',
              label: t('riders.ownPay'),
              text: (l) =>
                  payWords(t, fmt, l.rider.rules.pay) ??
                  t('riders.sameAsBranch'),
            ),
          ],
        ),
      ],
    );
  }
}
