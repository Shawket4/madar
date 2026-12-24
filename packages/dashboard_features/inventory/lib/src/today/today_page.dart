/// Stock today (`/inventory/today`; web `today-page.tsx`): the figures, then
/// what runs low, what arrives and what was wasted. It orders nothing:
/// Purchasing ▸ Reorder does.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/no_org.dart';
import 'today_parts.dart';

class TodayPage extends ConsumerWidget {
  const TodayPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final orgId = ref.watch(orgIdProvider);
    if (orgId == null) {
      return InventoryNoOrgPage(title: t('inventory.today.title'));
    }
    final branchId = ref.watch(scopeProvider.select((s) => s.branchId));
    final data = TodayData.watch(ref, orgId: orgId, branchId: branchId);
    final wide = MediaQuery.sizeOf(context).width >= DashBreakpoints.lg;
    final sections = [
      if (data.orders != null) TodayArrivingSection(data: data),
      if (data.seesWaste || (data.canRecordWaste && branchId != null))
        TodayWasteSection(data: data),
    ];
    return DashPageScope(
      branch: true,
      dates: false,
      child: DashListPage(
        title: t('inventory.today.title'),
        description: t('inventory.today.subtitle'),
        exportButton: DashExportButton(
          key: const ValueKey('today-export'),
          fileLabel: t('inventory.today.lowStock'),
          rowCount: data.lowRows.length,
          enabled: data.lowRows.isNotEmpty,
          onExport: (_) => exportLowStock(context, ref, data.lowRows),
        ),
        figures: TodayKpiStrip(data: data),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.xl,
          children: [
            if (data.firstRun) const TodayFirstRunCard(),
            TodayLowStockSection(data: data),
            if (wide && sections.length == 2)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Space.xl,
                children: [for (final s in sections) Expanded(child: s)],
              )
            else
              ...sections,
          ],
        ),
      ),
    );
  }
}
