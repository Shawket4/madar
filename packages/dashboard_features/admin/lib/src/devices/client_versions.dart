/// App versions (web `app-versions.tsx`): the version each device runs, and
/// which ones need an update. A panel over the branches or over one branch.
library;

import 'package:dashboard_api/dashboard_api.dart' show ClientSeen;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/org_errors.dart';
import 'devices_data.dart';
import 'devices_table.dart';

/// Opens the App versions panel over the branches, or one branch
/// ([branchId]). [onChange] keeps its filters in the page's address.
Future<String?> showAppVersions(
  BuildContext context, {
  required String? branchId,
  required VersionsSearch search,
  required ValueChanged<VersionsSearch> onChange,
}) => DashSidePanel.show<String>(
  context,
  width: 768,
  builder: (_) =>
      AppVersionsPanel(branchId: branchId, search: search, onChange: onChange),
);

class AppVersionsPanel extends ConsumerStatefulWidget {
  const AppVersionsPanel({
    required this.branchId,
    required this.search,
    required this.onChange,
    super.key,
  });

  final String? branchId;
  final VersionsSearch search;
  final ValueChanged<VersionsSearch> onChange;

  @override
  ConsumerState<AppVersionsPanel> createState() => _AppVersionsPanelState();
}

class _AppVersionsPanelState extends ConsumerState<AppVersionsPanel> {
  late VersionsSearch _search = widget.search;

  void _set({int? days, bool? old}) {
    setState(
      () => _search = VersionsSearch(
        days: days ?? _search.days,
        old: old ?? _search.old,
      ),
    );
    widget.onChange(_search);
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final read = clientVersionsProvider(_search.key(widget.branchId));
    final q = ref.watch(read);
    return DashSurface(
      title: t('devices.clients.title'),
      description: t('devices.clients.subtitle'),
      body: ClientVersionsTable(
        rows: q.value ?? const [],
        loading: q.awaitingFirst,
        errorMessage: q.failedFirst ? orgErrorWords(q.error, t) : null,
        retrying: q.isLoading,
        onRetry: () => ref.invalidate(read),
        showBranch: widget.branchId == null,
        days: _search.days,
        legacyOnly: _search.old,
        toolbar: _Toolbar(
          branchId: widget.branchId,
          days: _search.days,
          legacyOnly: _search.old,
          onDays: (d) => _set(days: d),
          onLegacyOnly: (on) => _set(old: on),
        ),
      ),
    );
  }
}

/// The window select and the legacy-only switch.
class _Toolbar extends ConsumerWidget {
  const _Toolbar({
    required this.branchId,
    required this.days,
    required this.legacyOnly,
    required this.onDays,
    required this.onLegacyOnly,
  });

  final String? branchId;
  final int days;
  final bool legacyOnly;
  final ValueChanged<int> onDays;
  final ValueChanged<bool> onLegacyOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    void warm({required int days, required bool legacyOnly}) => ref.warm(
      clientVersionsProvider((
        branchId: branchId,
        legacyOnly: legacyOnly,
        days: days,
      )),
    );
    return Wrap(
      spacing: Space.sm,
      runSpacing: Space.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        DashSelect<int>(
          key: const ValueKey('clients-window'),
          value: days,
          expand: false,
          minWidth: DashMetrics.target * 3,
          semanticLabel: t('devices.clients.window'),
          options: [
            for (final d in clientWindowDays)
              DashOption(
                value: d,
                label: t('devices.clients.lastDays', count: d),
              ),
          ],
          onChanged: onDays,
          onOptionIntent: (d) => warm(days: d, legacyOnly: legacyOnly),
        ),
        // The label wraps the switch: a tap anywhere on it toggles.
        DashPressable(
          key: const ValueKey('clients-legacy-only'),
          onTap: () => onLegacyOnly(!legacyOnly),
          onIntent: () => warm(days: days, legacyOnly: !legacyOnly),
          isButton: false,
          checked: legacyOnly,
          semanticLabel: t('devices.clients.legacyOnly'),
          excludeChildSemantics: true,
          pressScale: false,
          builder: (context, s) => Container(
            height: DashMetrics.control,
            padding: const EdgeInsetsDirectional.only(end: Space.md),
            decoration: BoxDecoration(
              color: s.highlighted ? c.hover : c.card,
              borderRadius: BorderRadius.circular(Radii.sm),
              border: Border.all(color: c.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                DashSwitch(
                  value: legacyOnly,
                  semanticLabel: t('devices.clients.legacyOnly'),
                  onChanged: onLegacyOnly,
                ),
                Text(
                  t('devices.clients.legacyOnly'),
                  style: DashType.body.copyWith(color: c.textPrimary),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class ClientVersionsTable extends ConsumerWidget {
  const ClientVersionsTable({
    required this.rows,
    required this.days,
    required this.legacyOnly,
    this.loading = false,
    this.errorMessage,
    this.retrying = false,
    this.onRetry,
    this.showBranch = false,
    this.toolbar,
    super.key,
  });

  final List<ClientSeen> rows;
  final bool loading;
  final String? errorMessage;
  final bool retrying;
  final VoidCallback? onRetry;
  final bool showBranch;
  final int days;
  final bool legacyOnly;
  final Widget? toolbar;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final mutedSmall = DashType.small.copyWith(color: c.textSecondary);
    final monoSmall = DashType.mono.copyWith(
      fontSize: DashType.small.fontSize,
      color: c.textSecondary,
    );
    return DashDataTable<ClientSeen>(
      key: const ValueKey('clients-table'),
      rows: rows,
      rowKey: (r) =>
          '${r.deviceId ?? ''}|${r.client ?? ''}|${r.firstSeenAt.toIso8601String()}',
      loading: loading,
      errorMessage: errorMessage,
      retrying: retrying,
      onRetry: onRetry,
      hideViewOptions: true,
      toolbar: toolbar,
      empty: legacyOnly
          ? DashEmptyState(
              icon: 'check-circle-2',
              title: t('devices.clients.noLegacy'),
              description: t('devices.clients.noLegacyHint', count: days),
            )
          : DashEmptyState(
              icon: 'history',
              title: t('devices.clients.none'),
              description: t('devices.clients.noneHint', count: days),
            ),
      columns: [
        DashColumn<ClientSeen>(
          id: 'device',
          label: t('devices.clients.device'),
          phone: DashPhoneRole.title,
          flex: 2,
          minWidth: 140,
          text: (r) => r.deviceCode ?? t('devices.clients.unregistered'),
          cell: (context, r) => Column(
            key: ValueKey('client-row-${r.deviceId ?? r.client}'),
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (r.deviceCode != null)
                Text(
                  r.deviceCode!,
                  style: DashType.monoStrong.copyWith(color: c.textPrimary),
                )
              else
                MadarClippedText(
                  t('devices.clients.unregistered'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DashType.bodyStrong.copyWith(color: c.textPrimary),
                ),
              _LtrLine(text: r.client ?? '—', style: mutedSmall),
            ],
          ),
        ),
        if (showBranch)
          DashColumn<ClientSeen>(
            id: 'branch',
            label: t('tills.branch'),
            text: (r) => r.branchName ?? '—',
          ),
        DashColumn<ClientSeen>(
          id: 'app_version',
          label: t('devices.clients.version'),
          text: (r) => r.appVersion ?? '',
          cell: (context, r) => r.appVersion == null
              ? const DevicesDash()
              : Text(
                  r.appVersion!,
                  textDirection: TextDirection.ltr,
                  style: DashType.mono.copyWith(color: c.textPrimary),
                ),
        ),
        DashColumn<ClientSeen>(
          id: 'last_seen_at',
          label: t('devices.lastSeen'),
          numeric: true,
          text: (r) => fmt.fmtStamp(r.lastSeenAt),
          cell: (context, r) => DevicesStamp(fmt.fmtStamp(r.lastSeenAt)),
        ),
        DashColumn<ClientSeen>(
          id: 'legacy',
          label: t('common.status'),
          flex: 2,
          minWidth: 140,
          text: (r) => r.lastLegacyAt == null
              ? t('devices.clients.upToDate')
              : t('devices.clients.legacy'),
          cell: (context, r) {
            if (r.lastLegacyAt == null) {
              return DashStatusPill(
                label: t('devices.clients.upToDate'),
                tone: DashTone.success,
                small: true,
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: Space.xs,
              children: [
                Wrap(
                  spacing: Space.sm,
                  runSpacing: Space.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    DashStatusPill(
                      label: t('devices.clients.legacy'),
                      tone: DashTone.warning,
                      small: true,
                    ),
                    Text(
                      dashFigure(fmt.fmtStamp(r.lastLegacyAt)),
                      style: DashType.mono.copyWith(color: c.textPrimary),
                    ),
                  ],
                ),
                if (r.lastLegacyKind != null)
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: dashFigure(r.lastLegacyKind!),
                          style: DashType.monoMedium.copyWith(
                            fontSize: DashType.small.fontSize,
                            color: c.textPrimary,
                          ),
                        ),
                        if (r.legacyKinds.length > 1)
                          TextSpan(
                            text:
                                '  ${dashFigure('+${r.legacyKinds.length - 1}')}',
                            style: mutedSmall,
                          ),
                      ],
                    ),
                  ),
                if (r.lastLegacyPath != null)
                  _LtrLine(text: r.lastLegacyPath!, style: monoSmall),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// A left-to-right line (a client string, a path) cut to one line; when it
/// is cut, a resting pointer or a hold shows the whole (`title=`).
class _LtrLine extends StatelessWidget {
  const _LtrLine({required this.text, required this.style});

  final String text;
  final TextStyle style;

  /// The web's `max-w-xs`.
  static const double maxWidth = DashMetrics.prose - Space.xxl * 2;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: maxWidth),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        widthFactor: 1,
        child: MadarClippedText(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textDirection: TextDirection.ltr,
          // `text-left rtl:text-right`.
          textAlign: rtl ? TextAlign.right : TextAlign.left,
          style: style,
        ),
      ),
    );
  }
}
