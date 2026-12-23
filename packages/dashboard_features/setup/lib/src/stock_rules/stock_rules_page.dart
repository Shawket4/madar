/// `/settings/stock` (web `features/settings/stock/stock-settings-page.tsx`):
/// every company-wide stock rule in one place. Counts and transfers are the
/// OWNER's alone (owner, 2026-12-22); purchasing and bill rules need
/// `org.settings.edit`; payment terms `purchasing.bills.post`.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/page_query.dart';
import 'counts_form.dart';
import 'purchasing_form.dart';
import 'stock_rules_data.dart';
import 'term_dialog.dart';
import 'terms_table.dart';

class StockRulesPage extends ConsumerWidget {
  const StockRulesPage({super.key});

  static const String path = '/settings/stock';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final authz = ref.watch(authzProvider);
    final mods = ref.watch(orgModulesProvider);
    final features = ref.watch(planFeaturesProvider);
    final orgId = ref.watch(orgIdProvider);
    final asked = StockRulesTab.values.asNameMap()[context.pageQuery['tab']];
    final title = t('nav.settingsStock');
    if (!authz.ready && authz.error != null) return const AuthzLoadError();

    final known = authz.ready && mods.known;
    final tabs = openStockRulesTabs(
      authz,
      modules: mods.modules,
      features: features,
    );
    final closed = known ? _closed(t, mods, features, asked) : null;
    final tab = tabs.contains(asked) ? asked : tabs.firstOrNull;
    if (known && closed == null && tab == null) {
      return Restricted(title: title, who: t('servePick.noAccess'));
    }
    return DashPageScope(
      branch: false,
      dates: false,
      child: DashListPage(
        title: title,
        description: t('nav.settingsStockDesc'),
        primary: closed == null && tab == StockRulesTab.terms && orgId != null
            ? DashButton(
                key: const ValueKey('term-new'),
                label: t('payables.action.newTerm'),
                icon: 'plus',
                onPressed: () => showTermDialog(context, orgId: orgId),
              )
            : null,
        tabs: closed != null || tab == null
            ? null
            : DashTabs<StockRulesTab>(
                value: tab,
                onChange: (v) => context.setPageQuery({'tab': v.name}),
                items: [
                  for (final v in tabs) DashTab(value: v, label: _name(t, v)),
                ],
              ),
        child:
            closed ??
            (orgId == null || !known
                ? const DashSkeleton(height: 288)
                : switch (tab!) {
                    StockRulesTab.counts => CountsForm(orgId: orgId),
                    StockRulesTab.purchasing => PurchasingForm(orgId: orgId),
                    StockRulesTab.terms => TermsTable(orgId: orgId),
                  }),
      ),
    );
  }

  static String _name(Translator t, StockRulesTab tab) => t(switch (tab) {
    StockRulesTab.counts => 'nav.settingsCounts',
    StockRulesTab.purchasing => 'nav.settingsPurchasing',
    StockRulesTab.terms => 'nav.settingsTerms',
  });

  /// The shop's plan or modules lack the tab a link asked for, or every tab:
  /// said as that, never as somebody's rights.
  static Widget? _closed(
    Translator t,
    OrgModulesState mods,
    Set<String>? features,
    StockRulesTab? asked,
  ) {
    final pos = mods.modules.contains(OrgModule.pos);
    final payables = mods.modules.contains(OrgModule.payables);
    final needsPos = asked == StockRulesTab.counts;
    final off = switch (asked) {
      null => !pos && !payables,
      StockRulesTab.counts => !pos,
      _ => !payables,
    };
    if (off) {
      return DashEmptyState(
        key: const ValueKey('stock-rules-module-off'),
        icon: 'layers',
        title: t('dawam.moduleOffTitle'),
        description: t(
          needsPos || asked == null
              ? 'dawam.modulePosOff'
              : 'org.modulePayablesOff',
        ),
      );
    }
    return planHasFeature(features, 'inventory')
        ? null
        : const PlanLocked(feature: 'inventory');
  }
}
