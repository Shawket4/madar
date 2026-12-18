/// The branch's devices (web `devices-page.tsx` `DevicesSection` /
/// `DevicesTable`, ADM-DEV-004..009): 20 a page, no search, no Columns menu;
/// a row (or its pencil) opens the Edit device dialog.
library;

import 'package:dashboard_api/dashboard_api.dart' show Device, DeviceKind;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/org_errors.dart';
import '../shared/row_action.dart';
import 'devices_data.dart';

/// `devices.kinds.<kind>`, or the raw kind a newer server sent.
String deviceKindLabel(Translator t, DeviceKind kind) {
  final key = 'devices.kinds.${kind.value}';
  return t.exists(key) ? t(key) : kind.value;
}

/// The muted "—" an empty cell shows.
class DevicesDash extends StatelessWidget {
  const DevicesDash({super.key});

  @override
  Widget build(BuildContext context) => Text(
    '—',
    style: DashType.body.copyWith(color: context.madarColors.textSecondary),
  );
}

/// A stamp ("9 Oct · 09:25 AM") that drops its time under the date in a
/// narrow column instead of cutting it (the web's cells wrap).
class DevicesStamp extends StatelessWidget {
  const DevicesStamp(this.stamp, {super.key});

  final String stamp;

  @override
  Widget build(BuildContext context) {
    final i = stamp.lastIndexOf(' · ');
    if (i < 0) return Text(dashFigure(stamp));
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: Space.sm,
      children: [
        Text(dashFigure(stamp.substring(0, i + 2))),
        Text(dashFigure(stamp.substring(i + 3))),
      ],
    );
  }
}

class DevicesSection extends ConsumerWidget {
  const DevicesSection({
    required this.branchId,
    required this.onEdit,
    super.key,
  });

  final String branchId;
  final ValueChanged<Device> onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final q = ref.watch(devicesListProvider(branchId));
    return DevicesTable(
      devices: q.value ?? const [],
      loading: q.awaitingFirst,
      errorMessage: q.failedFirst ? orgErrorWords(q.error, t) : null,
      retrying: q.isLoading,
      onRetry: () => ref.invalidate(devicesListProvider(branchId)),
      onEdit: onEdit,
    );
  }
}

class DevicesTable extends ConsumerWidget {
  const DevicesTable({
    required this.devices,
    required this.onEdit,
    this.loading = false,
    this.errorMessage,
    this.retrying = false,
    this.onRetry,
    super.key,
  });

  final List<Device> devices;
  final bool loading;
  final String? errorMessage;
  final bool retrying;
  final VoidCallback? onRetry;
  final ValueChanged<Device> onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final muted = DashType.body.copyWith(color: c.textSecondary);
    String app(Device d) => [
      d.platform,
      d.appVersion,
    ].where((s) => s != null && s.isNotEmpty).join(' · ');
    return DashDataTable<Device>(
      key: const ValueKey('devices-table'),
      rows: devices,
      rowKey: (d) => d.id,
      loading: loading,
      errorMessage: errorMessage,
      retrying: retrying,
      onRetry: onRetry,
      onRowTap: onEdit,
      hideViewOptions: true,
      rowSemanticLabel: (d) =>
          d.label == null ? d.code : '${d.code} ${d.label}',
      rowActions: (context, d) => AdminRowAction(
        icon: 'pencil',
        label: t('common.edit'),
        onPressed: () => onEdit(d),
      ),
      empty: DashEmptyState(
        icon: 'tablet',
        title: t('devices.empty'),
        description: t('devices.emptyHint'),
      ),
      columns: [
        DashColumn<Device>(
          id: 'code',
          label: t('devices.code'),
          text: (d) => d.code,
          phone: DashPhoneRole.title,
          // Flex 2 hands Code the slack, so the conflict pill under it reads.
          flex: 2,
          minWidth: 72,
          cell: (context, d) => Wrap(
            key: ValueKey('device-row-${d.id}'),
            spacing: Space.sm,
            runSpacing: Space.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                d.code,
                style: DashType.monoStrong.copyWith(color: c.textPrimary),
              ),
              if (d.codeConflict)
                DashStatusPill(
                  key: ValueKey('code-conflict-${d.id}'),
                  label: t('devices.codeConflict'),
                  tone: DashTone.warning,
                  small: true,
                  wrap: true, // a narrow Code column wraps it, never cuts it
                ),
            ],
          ),
        ),
        DashColumn<Device>(
          id: 'label',
          label: t('devices.label'),
          text: (d) => d.label ?? '',
          minWidth: 96,
          cell: (context, d) {
            final label = d.label == null
                ? const DevicesDash()
                : MadarClippedText(
                    d.label!,
                    textDirection: dashTextDirectionOf(d.label!),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: DashType.body.copyWith(color: c.textPrimary),
                  );
            // Who keyed this till by signing in on it (a tablet bound the old
            // way), so the owner sees it (till trust, review round 1); and who
            // last reset its key check (T1b review).
            final keyedBy = d.credentialKeyedByName;
            final resetBy = d.credentialSeenResetByName;
            if (keyedBy == null && resetBy == null) return label;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                label,
                if (keyedBy != null)
                  MadarClippedText(
                    t(
                      'devices.keyedBy',
                      args: {
                        'name': keyedBy,
                        'when': fmt.fmtStamp(d.credentialKeyedAt),
                      },
                    ),
                    key: ValueKey('device-keyed-${d.id}'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: muted,
                  ),
                if (resetBy != null)
                  MadarClippedText(
                    t(
                      'devices.keyCheck.resetBy',
                      args: {
                        'name': resetBy,
                        'when': fmt.fmtStamp(d.credentialSeenResetAt),
                      },
                    ),
                    key: ValueKey('device-key-reset-${d.id}'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: muted,
                  ),
              ],
            );
          },
        ),
        DashColumn<Device>(
          id: 'kind',
          label: t('devices.kind'),
          text: (d) => deviceKindLabel(t, d.kind),
          minWidth: 88,
          cell: (context, d) => MadarClippedText(
            deviceKindLabel(t, d.kind),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        DashColumn<Device>(
          id: 'app',
          label: t('devices.app'),
          text: app,
          minWidth: 110,
          cell: (context, d) => MadarClippedText(
            app(d).isEmpty ? '—' : app(d),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: muted,
          ),
        ),
        DashColumn<Device>(
          id: 'state',
          label: t('common.status'),
          text: (d) =>
              d.retiredAt != null ? t('devices.retired') : t('devices.active'),
          minWidth: 96,
          cell: (context, d) => Align(
            alignment: AlignmentDirectional.centerStart,
            child: d.retiredAt != null
                ? DashStatusPill(label: t('devices.retired'), small: true)
                : DashStatusPill(
                    label: t('devices.active'),
                    tone: DashTone.success,
                    small: true,
                  ),
          ),
        ),
        DashColumn<Device>(
          id: 'last_seen_at',
          label: t('devices.lastSeen'),
          numeric: true,
          text: (d) => fmt.fmtStamp(d.lastSeenAt),
          cell: (context, d) => DevicesStamp(fmt.fmtStamp(d.lastSeenAt)),
        ),
      ],
    );
  }
}
