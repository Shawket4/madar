/// The dashboard home (`/`): `routes/_app/index.tsx` and
/// `features/dashboard/dashboard-page.tsx`.
///
/// Top to bottom: "Home" with what it covers; the Setup card; the figures; who
/// is selling now (a branch picked); sales over time beside the payment mix;
/// the branches side by side (several of them); margin watch; delivery. A
/// load that failed says so where its figures would be, never zeros.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_core/shell.dart' show visibleNavProvider;
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'delivery.dart';
import 'home_branches.dart';
import 'home_charts.dart';
import 'home_data.dart';
import 'home_kpis.dart';
import 'home_parts.dart';
import 'margin_watch.dart';
import '../setup/setup_card.dart';

/// Home is the shop's sales. Someone without them to see (a Dawam-only shop; a
/// person who may not read orders, so every figure would be refused) starts
/// on the first page of their own sidebar instead (`home-page.tsx`).
class HomeRoute extends ConsumerWidget {
  const HomeRoute({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mods = ref.watch(orgModulesProvider);
    final authz = ref.watch(authzProvider);
    final t = ref.watch(tProvider);
    if (!mods.known && mods.error != null) {
      return Padding(
        padding: const EdgeInsets.all(Space.xl),
        child: Align(
          alignment: Alignment.topCenter,
          child: DashErrorState(
            title: t('dawam.modulesLoadError'),
            message: errorMessage(mods.error!, t),
            retryLabel: t('common.retry'),
            onRetry: () => retryOrgModules(ref),
          ),
        ),
      );
    }
    if (authz.error != null) return const AuthzLoadError();
    // Nothing on a guess: a Dawam-only org's manager never sees the sales
    // home.
    if (!mods.known || !authz.ready) return const SizedBox.shrink();
    if (mods.has(OrgModule.pos) && authz.can(Cap.ordersRead)) {
      return const HomePage();
    }
    // The set-up checklist comes and goes, and another site is not a page to
    // land on.
    final first = ref
        .watch(visibleNavProvider)
        .groups
        .expand((g) => g.entries)
        .where((l) => l.to != '/' && !l.setup && l.site == null)
        .firstOrNull;
    return _GoTo(first?.to ?? '/settings');
  }
}

/// Opens [to] in place of this page.
class _GoTo extends StatefulWidget {
  const _GoTo(this.to);
  final String to;

  @override
  State<_GoTo> createState() => _GoToState();
}

class _GoToState extends State<_GoTo> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.go(widget.to);
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final scope = ref.watch(currentScopeProvider);
    // The page does not watch the home's reads itself: each part that shows
    // them watches them ([_WithHomeData]), so a realtime refetch (a till
    // event, every few seconds on a busy branch) rebuilds the figures and
    // the cards that show them, not the whole page with its charts.
    final branch = scope.branchId == null
        ? t('scope.allBranches')
        : ref
                  .watch(branchesProvider)
                  .value
                  ?.where((b) => b.id == scope.branchId)
                  .firstOrNull
                  ?.name ??
              t('scope.branch');
    // Delivery and margins are the paid plan's (online ordering; recipe
    // costs): a Free shop's home is its till, so neither is asked for.
    final features = ref.watch(planFeaturesProvider);
    bool has(String feature) => features?.contains(feature) ?? true;
    final canSeeTills = ref.watch(
      authzProvider.select((a) => a.can(Cap.tillRead)),
    );
    // Margins are made from what each item costs: "See recipes and costs".
    final canSeeCosts = ref.watch(
      authzProvider.select((a) => a.can(Cap.recipesRead)),
    );
    final wide = MediaQuery.sizeOf(context).width >= DashBreakpoints.lg;
    final trend = HomeRevenueTrendCard(scope: scope);
    final payments = _WithHomeData(
      scope: scope,
      builder: (data) => HomePaymentMixCard(data: data),
    );
    return DashPageScope(
      branch: true,
      dates: true,
      child: DashListPage(
        title: t('nav.home'),
        description: [
          branch,
          periodWords(scope, t, fmt),
          timezoneLabel(scope.timezone, t),
        ].join(' · '),
        figures: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.lg,
          children: [
            if (SetupHomeCard.visible(ref)) const SetupHomeCard(),
            _WithHomeData(
              scope: scope,
              builder: (data) => HomeKpiStrip(data: data),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          // OVW-HOME-045: the web's `space-y-4`, 16 at every width.
          spacing: Space.lg,
          children: [
            // Whoever may not see the tills is not told they failed to load.
            if (scope.branchId != null && canSeeTills)
              HomeOpenTillsCard(branchId: scope.branchId!),
            if (wide)
              HomeEqualRow(
                flex: const [2, 1],
                children: [
                  HomeReveal(child: trend),
                  HomeReveal(order: 1, child: payments),
                ],
              )
            else ...[
              HomeReveal(child: trend),
              HomeReveal(order: 1, child: payments),
            ],
            // Below the fold: built a frame apart after the first, so a first
            // visit spreads its build instead of dropping frames in one.
            if (scope.branchId == null)
              DashDeferred(
                child: _WithHomeData(
                  scope: scope,
                  builder: (data) => HomeBranchPerformanceCard(data: data),
                ),
              ),
            if (has('inventory') && canSeeCosts)
              DashDeferred(frames: 2, child: HomeMarginWatchCard(scope: scope)),
            if (has('online'))
              DashDeferred(frames: 3, child: HomeDeliverySection(scope: scope)),
          ],
        ),
      ),
    );
  }
}

/// [builder] over the home's reads for [scope] ([HomeData.watch]), watched
/// here, below the page.
class _WithHomeData extends ConsumerWidget {
  const _WithHomeData({required this.scope, required this.builder});

  final Scope scope;
  final Widget Function(HomeData data) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      builder(HomeData.watch(ref, scope));
}
