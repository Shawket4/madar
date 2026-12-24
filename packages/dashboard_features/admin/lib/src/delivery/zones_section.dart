/// The rings of outside delivery (the web's `zones-section.tsx`): how far, and
/// for how much. On a phone order they are quick picks for the fee. Each zone
/// is saved in its own dialog.
library;

import 'package:dashboard_api/dashboard_api.dart' show DeliveryZone;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/org_errors.dart';
import 'delivery_data.dart';
import 'zone_dialog.dart';

class ZonesSection extends ConsumerWidget {
  const ZonesSection({
    required this.branchId,
    required this.outsideOn,
    required this.phoneOn,
    super.key,
  });
  final String branchId;
  final bool outsideOn;
  final bool phoneOn;

  Future<void> _remove(
    BuildContext context,
    WidgetRef ref,
    DeliveryZone z,
  ) async {
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    final ok = await dashConfirm(
      context,
      title: t('delivery.deleteZoneTitle', args: {'name': z.name}),
      text: t('delivery.deleteZoneHint'),
      verb: t('common.delete'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    try {
      await ref
          .read(apiProvider)
          .delivery
          .deleteZone(id: z.id, branchId: branchId);
      invalidateZones(bus);
      if (context.mounted) {
        DashToast.success(context, t('delivery.zoneDeleted'));
      }
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, orgErrorWords(e, t));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final (canAdd, canEdit, canDelete) = ref.watch(
      authzProvider.select(
        (a) => (
          a.can(Cap.deliverySettingsCreate),
          a.can(Cap.deliverySettingsEdit),
          a.can(Cap.deliverySettingsDelete),
        ),
      ),
    );
    final q = ref.watch(deliveryZonesProvider(branchId));
    final zones = q.value ?? const <DeliveryZone>[];
    // Zones only mean something to outside delivery and phone orders: with
    // both off and none drawn, there is nothing to show.
    if (!outsideOn && !phoneOn && !q.hasError && zones.isEmpty) {
      return const SizedBox.shrink();
    }
    void open(DeliveryZone? z) =>
        showZoneDialog(context, branchId: branchId, zone: z, zones: zones);
    final add = !canAdd
        ? null
        : DashButton(
            key: const ValueKey('dzn-new'),
            label: t('delivery.newZone'),
            icon: 'plus',
            size: DashButtonSize.compact,
            onPressed: () => open(null),
          );
    return Align(
      alignment: AlignmentDirectional.topStart,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: DashMetrics.pageReading),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.md,
          children: [
            DashSectionHeader(
              title: t('delivery.zonesTitle'),
              description: [
                t('delivery.zonesSubtitle'),
                if (phoneOn) t('delivery.zonesPhoneHint'),
              ].join(' '),
              trailing: zones.isEmpty ? null : add,
            ),
            DashDataTable<NumberedZone>(
              key: const ValueKey('dzn-table'),
              rows: numberZones(zones),
              rowKey: (z) => z.zone.id,
              loading: q.awaitingFirst,
              errorMessage: q.failedFirst ? orgErrorWords(q.error, t) : null,
              retrying: q.isLoading,
              onRetry: () => ref.invalidate(deliveryZonesProvider(branchId)),
              onRowTap: canEdit ? (z) => open(z.zone) : null,
              rowSemanticLabel: (z) => zoneLabel(t, z.number),
              rowActions: !canEdit && !canDelete
                  ? null
                  : (context, z) => DashRowMenu(
                      key: ValueKey('dzn-menu-${z.zone.id}'),
                      name: z.zone.name,
                      acts: [
                        if (canEdit)
                          DashAct(
                            label: t('common.edit'),
                            icon: 'pencil',
                            run: () => open(z.zone),
                          ),
                        if (canDelete)
                          DashAct(
                            label: t('common.delete'),
                            icon: 'trash-2',
                            danger: true,
                            run: () => _remove(context, ref, z.zone),
                          ),
                      ],
                    ),
              empty: DashEmptyState(
                icon: 'map-pin',
                title: t('delivery.noZones'),
                description: outsideOn ? t('delivery.noZonesHint') : null,
                action: add,
              ),
              columns: [
                DashColumn(
                  id: 'zoneNumber',
                  label: t('delivery.zone'),
                  phone: DashPhoneRole.title,
                  flex: 3,
                  minWidth: 160,
                  text: (z) => zoneLabel(t, z.number),
                  cell: (context, z) => _ZoneCell(zone: z),
                ),
                DashColumn(
                  id: 'max_road_distance_meters',
                  label: t('delivery.maxDistance'),
                  numeric: true,
                  text: (z) =>
                      '${fmt.fmtNumber(z.zone.maxRoadDistanceMeters / 1000, const NumberOptions(maximumFractionDigits: 1))} '
                      '${t('delivery.kmUnit')}',
                ),
                DashColumn(
                  id: 'fee',
                  label: t('delivery.zoneFeeShort'),
                  numeric: true,
                  text: (z) => fmt.fmtMoney(z.zone.fee),
                ),
                DashColumn(
                  id: 'is_active',
                  label: t('common.status'),
                  cell: (context, z) => DashStatusPill(
                    label: t(
                      z.zone.isActive ? 'common.active' : 'common.inactive',
                    ),
                    tone: z.zone.isActive ? DashTone.success : DashTone.neutral,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The ring number on a square badge, "Zone N", and the zone's own name under
/// it only when it says something else.
class _ZoneCell extends ConsumerWidget {
  const _ZoneCell({required this.zone});
  final NumberedZone zone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final label = zoneLabel(ref.watch(tProvider), zone.number);
    final name = zone.zone.name;
    return Row(
      spacing: Space.md,
      children: [
        Container(
          width: Space.xxl,
          height: Space.xxl,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: c.muted,
            borderRadius: BorderRadius.circular(Radii.xs),
          ),
          child: Text(
            '${zone.number}',
            style: DashType.monoStrong.copyWith(color: c.textSecondary),
          ),
        ),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              MadarClippedText(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DashType.bodyStrong.copyWith(color: c.textPrimary),
              ),
              if (name.isNotEmpty && name != label)
                DashDataText(
                  name,
                  maxLines: 1,
                  style: DashType.small.copyWith(color: c.textSecondary),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
