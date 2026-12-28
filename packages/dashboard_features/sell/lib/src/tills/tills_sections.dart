/// The parts of `/tills` (the web's `open-now.tsx`, `tills-table.tsx`):
/// SELL-TIL-003–026.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show OpenBillsNotice, PaginatedTills, Till;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'till_badges.dart';
import 'tills_data.dart';
import '../shared/error_text.dart';

/// The page's figures, for one branch: open now, open bills, old bills.
class TillsFigures extends ConsumerWidget {
  const TillsFigures({required this.openNow, required this.notice, super.key});

  final AsyncValue<List<Till>> openNow;
  final AsyncValue<OpenBillsNotice> notice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final open = openNow.value?.length ?? 0;
    final n = notice.value;
    final bills = n?.openBillsCount ?? 0;
    final old = n?.oldBillsCount ?? 0;
    return DashFigures(
      key: const ValueKey('tills-kpis'),
      items: [
        DashLedgerItem(
          key: 'open',
          label: t('tills.openNow'),
          value: open,
          icon: 'clock',
          tone: open > 0 ? DashTone.success : DashTone.neutral,
          loading: openNow.awaitingFirst,
        ),
        DashLedgerItem(
          key: 'bills',
          label: t('tills.openBills'),
          value: bills,
          icon: 'receipt-text',
          hint: n != null && bills > 0 ? fmt.fmtMoney(n.openBillsAmount) : null,
          loading: notice.awaitingFirst,
        ),
        DashLedgerItem(
          key: 'old',
          label: t('tills.oldBillsKpi', args: {'hours': n?.oldBillHours ?? 3}),
          value: old,
          icon: 'alert-triangle',
          tone: old > 0 ? DashTone.warning : DashTone.neutral,
          loading: notice.awaitingFirst,
        ),
      ],
    );
  }
}

/// "Open now" (SELL-TIL-010–012, -060): the open tills, live. Every branch in
/// scope: each row names its own. A failed load says so: it is never "No open
/// till".
class OpenNowSection extends ConsumerWidget {
  const OpenNowSection({
    required this.openNow,
    required this.notice,
    required this.showBranch,
    required this.onOpen,
    required this.onRetry,
    required this.acts,
    super.key,
  });

  final AsyncValue<List<Till>> openNow;
  final OpenBillsNotice? notice;
  final bool showBranch;
  final ValueChanged<String> onOpen;
  final VoidCallback onRetry;
  final List<DashAct> Function(Till till) acts;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final tills = openNow.value ?? const <Till>[];
    final n = notice;
    Widget content;
    if (openNow.awaitingFirst) {
      content = const DashSkeleton(
        key: ValueKey('open-now-loading'),
        height: DashMetrics.listRow * 2,
        radius: Radii.card,
      );
    } else if (openNow.failedFirst) {
      content = DashErrorState(
        key: const ValueKey('open-now-error'),
        title: t('tills.openFailed'),
        message: sellErrorText(openNow.error, t),
        onRetry: onRetry,
        retrying: openNow.isLoading,
      );
    } else if (tills.isEmpty) {
      content = DashEmptyState(
        key: const ValueKey('open-now-empty'),
        icon: 'wallet',
        title: t('dashboard.noOpenTill'),
        description: t('tills.noOpenHint'),
      );
    } else {
      content = LayoutBuilder(
        builder: (context, box) {
          // The list's own room, not the window's: beside the sidebar on an
          // upright tablet it is a phone's.
          final wide = box.maxWidth >= DashBreakpoints.sm;
          return DashListCard(
            key: const ValueKey('open-now-list'),
            children: [
              for (final s in tills)
                Row(
                  children: [
                    Expanded(
                      child: DashListRow(
                        key: ValueKey('open-now-${s.id}'),
                        leading: _OpenGlyph(color: c),
                        title: s.tellerName,
                        meta: [
                          if (showBranch) s.branchName,
                          s.deviceCode,
                          s.deviceLabel,
                          fmt.fmtDuration(s.openedAt),
                        ].where((p) => p != null && p.isNotEmpty).join(' · '),
                        wrapMeta: !wide,
                        // Wide: the badges, then the float last so the figures line
                        // up down the list; a phone has no room for the badges.
                        trailing: wide
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                spacing: Space.md,
                                children: [
                                  Wrap(
                                    spacing: Space.xs + DashMetrics.hair,
                                    runSpacing: Space.xs,
                                    alignment: WrapAlignment.end,
                                    children: [
                                      if (VerificationBadge.shows(
                                        s.verification,
                                      ))
                                        VerificationBadge(
                                          verification: s.verification,
                                        ),
                                      // No link to the other till here (SELL-TIL-011).
                                      if (s.openedWhileAnotherOpen)
                                        FlagBadge(till: s),
                                    ],
                                  ),
                                  Text(
                                    dashFigure(fmt.fmtMoney(s.openingCash)),
                                    maxLines: 1,
                                    softWrap: false,
                                    style: DashType.monoStrong.copyWith(
                                      fontSize: 14,
                                      color: c.textPrimary,
                                    ),
                                  ),
                                ],
                              )
                            : null,
                        value: wide ? null : fmt.fmtMoney(s.openingCash),
                        numericValue: true,
                        onTap: () => onOpen(s.id),
                        onIntent: () => warmTillReport(ref, s.id),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: Space.sm),
                      child: DashRowMenu(
                        key: ValueKey('open-now-actions-${s.id}'),
                        name: s.tellerName,
                        acts: acts(s),
                      ),
                    ),
                  ],
                ),
            ],
          );
        },
      );
    }
    return Column(
      key: const ValueKey('open-now'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            DashSectionHeader(
              title: t('tills.openNow'),
              count: openNow.value?.length,
              countTone: tills.isNotEmpty ? DashTone.success : null,
            ),
            if (n != null && n.openBillsCount > 0) OpenBillsLine(notice: n),
          ],
        ),
        content,
      ],
    );
  }
}

/// The success-tinted wallet tile of an open till.
class _OpenGlyph extends StatelessWidget {
  const _OpenGlyph({required this.color});

  final MadarColors color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: Space.xxl + Space.xs,
      height: Space.xxl + Space.xs,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: DashTone.success.wash(color),
        borderRadius: BorderRadius.circular(Radii.sm),
      ),
      child: DashIcon(
        'wallet',
        size: IconSize.sm,
        color: DashTone.success.foreground(color),
      ),
    ),
  );
}

/// "N bills left open since …" + (amount) + the old-bill pill (SELL-TIL-010).
class OpenBillsLine extends ConsumerWidget {
  const OpenBillsLine({required this.notice, super.key});

  final OpenBillsNotice notice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final n = notice;
    final words = n.since != null
        ? t(
            'tills.openBillsNotice',
            count: n.openBillsCount,
            args: {'since': fmt.fmtDateTime(n.since)},
          )
        : t('tills.openBillsCount', args: {'count': n.openBillsCount});
    return Padding(
      key: const ValueKey('open-bills-notice'),
      padding: const EdgeInsets.only(top: DashMetrics.hair),
      child: Wrap(
        spacing: Space.sm,
        runSpacing: Space.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text.rich(
            TextSpan(
              text: words,
              children: [
                TextSpan(
                  text:
                      ' ${MadarFormat.isolate('(${fmt.fmtMoney(n.openBillsAmount)})')}',
                  style: DashType.mono.copyWith(
                    fontSize: 13,
                    color: c.textSecondary,
                  ),
                ),
              ],
            ),
            style: DashType.body.copyWith(color: c.textSecondary),
          ),
          if (n.oldBillsCount > 0)
            DashStatusPill(
              key: const ValueKey('old-bills'),
              label: t(
                'tills.oldBills',
                args: {'count': n.oldBillsCount, 'hours': n.oldBillHours},
              ),
              tone: DashTone.warning,
              small: true,
            ),
        ],
      ),
    );
  }
}

/// The filter row (SELL-TIL-003–007, -064). Teller and device options come
/// from [rows]: the branch's latest tills plus the page on screen.
class TillFilters extends ConsumerWidget {
  const TillFilters({
    required this.search,
    required this.rows,
    required this.onChange,
    this.onIntent,
    super.key,
  });

  final TillsSearch search;
  final List<Till> rows;
  final ValueChanged<Map<String, String?>> onChange;

  /// A filter change is about to happen: warm the list under [onChange]'s
  /// patch.
  final ValueChanged<Map<String, String?>>? onIntent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final tellers = <String, String>{};
    final devices = <String, String>{};
    for (final r in rows) {
      tellers.putIfAbsent(r.tellerId, () => r.tellerName);
      final d = r.deviceId;
      if (d == null) continue;
      devices.putIfAbsent(d, () {
        final label = r.deviceLabel;
        final code = r.deviceCode;
        if (label != null && label.isNotEmpty) return label;
        if (code != null && code.isNotEmpty) return code;
        return '—';
      });
    }
    return Wrap(
      key: const ValueKey('tills-filters'),
      spacing: Space.sm,
      runSpacing: Space.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        DashFilterSelect<String>(
          key: const ValueKey('filter-status'),
          label: t('common.status'),
          allLabel: t('tills.allStatuses'),
          minWidth: 128,
          options: [
            for (final s in TillsSearch.statuses)
              DashOption(value: s, label: tillStatusLabel(t, s)),
          ],
          value: search.status,
          onChanged: (v) => onChange({'status': v}),
          onOptionIntent: onIntent == null
              ? null
              : (v) => onIntent!({'status': v}),
        ),
        DashFilterSelect<String>(
          key: const ValueKey('filter-teller'),
          label: t('tills.teller'),
          allLabel: t('tills.allTellers'),
          minWidth: 144,
          options: [
            for (final e in tellers.entries)
              DashOption(value: e.key, label: e.value),
          ],
          value: search.teller,
          onChanged: (v) => onChange({'teller': v}),
          onOptionIntent: onIntent == null
              ? null
              : (v) => onIntent!({'teller': v}),
        ),
        DashFilterSelect<String>(
          key: const ValueKey('filter-device'),
          label: t('tills.device'),
          allLabel: t('tills.allDevices'),
          minWidth: 144,
          options: [
            for (final e in devices.entries)
              DashOption(value: e.key, label: e.value),
          ],
          value: search.device,
          onChanged: (v) => onChange({'device': v}),
          onOptionIntent: onIntent == null
              ? null
              : (v) => onIntent!({'device': v}),
        ),
        DashIntent(
          onIntent: onIntent == null
              ? null
              : () => onIntent!({'flagged': search.flagged ? null : 'true'}),
          child: DashFilterToggle(
            key: const ValueKey('filter-flagged'),
            label: t('tills.filters.flagged'),
            value: search.flagged,
            onChanged: (v) => onChange({'flagged': v ? 'true' : null}),
          ),
        ),
      ],
    );
  }
}

/// The sessions of the top bar's period and their filters (SELL-TIL-013–026).
/// The record with every column and the export is Reports › Tills.
class SessionsSection extends ConsumerWidget {
  const SessionsSection({
    required this.list,
    required this.rows,
    required this.pageIndex,
    required this.onPageChanged,
    required this.showBranch,
    this.total,
    this.loading = false,
    this.onPageIntent,
    required this.onOpenReport,
    required this.onRetry,
    required this.acts,
    required this.filters,
    super.key,
  });

  final AsyncValue<PaginatedTills> list;

  /// One server page.
  final List<Till> rows;

  /// Every till under the filters (the server's `total`).
  final int? total;
  final bool loading;
  final int pageIndex;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<int>? onPageIntent;
  final bool showBranch;
  final ValueChanged<String> onOpenReport;
  final VoidCallback onRetry;
  final List<DashAct> Function(Till till) acts;

  /// The [TillFilters], over the table they narrow.
  final Widget filters;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final canReport = ref.watch(
      authzStateProvider.select((a) => a.can(Cap.tillReadBranch)),
    );
    final muted = DashType.body.copyWith(color: c.textSecondary);

    final columns = <DashColumn<Till>>[
      DashColumn(
        id: 'teller',
        label: t('tills.teller'),
        phone: DashPhoneRole.title,
        flex: 3,
        minWidth: 150,
        text: (s) => s.tellerName,
        cell: (context, s) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            MadarClippedText(
              s.tellerName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textDirection: dashTextDirectionOf(s.tellerName),
              style: DashType.bodyStrong.copyWith(color: c.textPrimary),
            ),
            MadarClippedText(
              // Each stamp in its own direction (`<bdi>`).
              s.closedAt == null
                  ? MadarFormat.isolate(fmt.fmtDateTime(s.openedAt, s.timezone))
                  : '${MadarFormat.isolate(fmt.fmtDateTime(s.openedAt, s.timezone))} ${fmt.arrow} '
                        '${MadarFormat.isolate(fmt.fmtDateTime(s.closedAt, s.timezone))}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DashType.mono.copyWith(
                fontSize: 12,
                color: c.textSecondary,
              ),
            ),
          ],
        ),
      ),
      if (showBranch)
        DashColumn(
          id: 'branch',
          label: t('tills.branch'),
          flex: 2,
          text: (s) => s.branchName ?? '—',
          cell: (context, s) => MadarClippedText(
            s.branchName ?? '—',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textDirection: dashTextDirectionOf(s.branchName ?? ''),
            style: DashType.body.copyWith(color: c.textPrimary),
          ),
        ),
      DashColumn(
        id: 'device',
        label: t('tills.device'),
        flex: 2,
        minWidth: 110,
        text: (s) => s.deviceCode ?? s.deviceLabel ?? '—',
        cell: (context, s) {
          final code = s.deviceCode;
          final label = s.deviceLabel;
          if ((code == null || code.isEmpty) &&
              (label == null || label.isEmpty)) {
            return Text('—', style: muted);
          }
          return MadarClippedText.rich(
            TextSpan(
              children: [
                if (code != null && code.isNotEmpty)
                  TextSpan(
                    text: code,
                    style: DashType.monoMedium.copyWith(
                      fontSize: 14,
                      color: c.textPrimary,
                    ),
                  ),
                if (label != null && label.isNotEmpty)
                  TextSpan(
                    text: code != null && code.isNotEmpty ? '  $label' : label,
                    style: muted,
                  ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          );
        },
      ),
      DashColumn(
        id: 'status',
        label: t('common.status'),
        flex: 3,
        minWidth: 140,
        text: (s) => tillStatusLabel(t, s.status.value),
        cell: (context, s) => Wrap(
          key: ValueKey('till-badges-${s.id}'),
          spacing: Space.xs + DashMetrics.hair,
          runSpacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: tillBadges(s, onOpenOther: onOpenReport),
        ),
      ),
      DashColumn(
        id: 'opening',
        label: t('tills.openingCash'),
        numeric: true,
        minWidth: 130,
        text: (s) => fmt.fmtMoney(s.openingCash),
        figure: (s) => fmt.fmtMoney(s.openingCash),
        cell: (context, s) => FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            dashFigure(fmt.fmtMoney(s.openingCash)),
            maxLines: 1,
            softWrap: false,
            style: DashType.mono.copyWith(fontSize: 14, color: c.textPrimary),
          ),
        ),
      ),
      DashColumn(
        id: 'discrepancy',
        label: t('tills.discrepancy'),
        numeric: true,
        minWidth: 130,
        text: (s) => discrepancyText(fmt, s.cashDiscrepancy),
        figure: (s) => discrepancyText(fmt, s.cashDiscrepancy),
        cell: (context, s) {
          final d = s.cashDiscrepancy;
          final strong = d != null && d != 0;
          return FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              d == null ? '—' : dashFigure(discrepancyText(fmt, d)),
              key: ValueKey('discrepancy-${s.id}'),
              maxLines: 1,
              softWrap: false,
              style: strong
                  ? DashType.monoStrong.copyWith(
                      fontSize: 14,
                      color: DashTone.danger.foreground(c),
                    )
                  : DashType.mono.copyWith(
                      fontSize: 14,
                      color: c.textSecondary,
                    ),
            ),
          );
        },
      ),
    ];

    return Column(
      key: const ValueKey('all-tills'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        DashSectionHeader(
          title: t('tills.recent'),
          count: total,
          trailing: canReport
              ? DashButton(
                  key: const ValueKey('tills-full-report'),
                  label: t('tills.fullReport'),
                  variant: DashButtonVariant.link,
                  to: '/reports/tills',
                  onPressed: () => context.go('/reports/tills'),
                )
              : null,
        ),
        filters,
        DashDataTable<Till>(
          key: const ValueKey('tills-table'),
          columns: columns,
          rows: rows,
          rowKey: (s) => s.id,
          loading: loading,
          errorMessage: list.hasError && !list.retrying
              ? sellErrorText(list.error, t)
              : null,
          onRetry: onRetry,
          retrying: list.isLoading,
          onRowTap: (s) => onOpenReport(s.id),
          // Pointing at a row warms its report (`onRowPrefetch`).
          onRowIntent: (s) => warmTillReport(ref, s.id),
          rowSemanticLabel: (s) => s.tellerName,
          // The server pages: the table shows [rows] as they are.
          pageIndex: pageIndex,
          total: total,
          onPageChanged: onPageChanged,
          onPageIntent: onPageIntent,
          hideViewOptions: true,
          rowActions: (context, s) => DashRowMenu(
            key: ValueKey('till-actions-${s.id}'),
            name: s.tellerName,
            acts: acts(s),
          ),
          empty: DashEmptyState(
            key: const ValueKey('tills-empty'),
            icon: 'clock',
            title: t('tills.empty'),
            description: t('tills.emptyHint'),
          ),
        ),
      ],
    );
  }
}
