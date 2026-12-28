/// Transfers (`/inventory/transfers`, INV-TRF-001…012; web
/// `transfers-page.tsx`): the transfer documents touching the scoped location
/// (or every location the person works at), by status and direction; what
/// arrived different from what was sent; and, when transfers are priced above
/// cost, the internal charges. The tab is in the address (`?tab=`).
library;

import 'package:collection/collection.dart';
import 'package:dashboard_api/dashboard_api.dart'
    show
        Branch,
        BranchKind,
        StockTransfer,
        StockTransferLine,
        TransferDifferenceRow,
        TransferLineInput,
        TransferLocation;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import '../shared/inventory_export.dart';
import '../shared/inventory_labels.dart';
import '../shared/page_parts.dart';
import 'replenish_dialog.dart';
import 'transfer_dialog.dart';
import 'transfer_drawer.dart';
import 'transfers_data.dart';
import 'transfers_reports.dart';
import 'transfers_rules.dart';

/// The page's own view of the org (INV-TRF-002): the active locations this
/// person works at (warehouses included on Inventory), none without an org.
List<Branch> transferBranches(WidgetRef ref) => ref.watch(orgIdProvider) == null
    ? const []
    : ref.watch(activeBranchesProvider) ?? const [];

class TransfersPage extends ConsumerStatefulWidget {
  const TransfersPage({super.key});

  @override
  ConsumerState<TransfersPage> createState() => _TransfersPageState();
}

class _TransfersPageState extends ConsumerState<TransfersPage>
    with DashRememberedState {
  /// The status and the direction (null = both ways); they come back with the
  /// page (`DashRememberedState`).
  String _status = 'all';
  String? _dir;
  bool _exporting = false;

  /// How far "Load more" went, and the list it went there on (another tab,
  /// direction or location starts again from the first window).
  int _limit = transfersWindow;
  String? _limitFor;

  /// Rows waiting for you, from the last list that held the requests.
  int _waiting = 0;

  /// The rows on screen while the window widens (`keepWhilePaging`).
  List<StockTransfer>? _shown;
  String? _shownFor;

  @override
  String get memoryKey => 'inventory.transfers';

  @override
  Map<String, Object?> get rememberedValues => {'status': _status, 'dir': _dir};

  @override
  void restoreRemembered(DashMemo m) {
    final status = m.string('status');
    _status = status != null && transferFilterStatuses.contains(status)
        ? status
        : 'all';
    final dir = m.string('dir');
    _dir = transferDirections.contains(dir) ? dir : null;
  }

  TransfersKey _key(Scope s, {String? tab, String? dir, int? limit}) =>
      s.transfersKey(
        direction: dir ?? _dir,
        status: tabStatus(tab ?? _status),
        limit: limit ?? transfersWindow,
      );

  /// INV-TRF-007: every page of the list (same scope, direction and status),
  /// one row per line, as `Madar-Transfers-<date>.xlsx`.
  Future<void> _export(TransfersKey key) async {
    final t = ref.read(tProvider);
    final transport = ref.read(transportProvider);
    setState(() => _exporting = true);
    try {
      final rows = await fetchAllTransfers(
        transport,
        key,
        run: ref.read(exportRunProvider.notifier),
      );
      if (!mounted) return;
      await inventoryExportExcel(context, ref, _config(t, rows));
    } on ExportCancelled catch (e) {
      if (mounted) DashToast.info(context, e.message(t));
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  ExcelConfig _config(Translator t, List<StockTransfer> rows) {
    final f = ref.read(formatProvider);
    final flat = [
      for (final tr in rows)
        for (final l in tr.lines) (tr: tr, l: l),
    ];
    ExcelColumn<Object?> col(
      String header,
      Object? Function(StockTransfer tr, StockTransferLine l) value,
      ExcelColumnType type,
      double width,
    ) => ExcelColumn<Object?>(
      header: header,
      accessor: (r) {
        final row = r! as ({StockTransfer tr, StockTransferLine l});
        return value(row.tr, row.l);
      },
      type: type,
      width: width,
    );
    const text = ExcelColumnType.text, number = ExcelColumnType.number;
    return ExcelConfig(
      filename: 'Madar-Transfers',
      logoUrl: exportLogoUrl(ref.read(publicBrandProvider).value),
      sheets: [
        ExcelSheet<Object?>(
          name: t('inventory.transfers.title'),
          title: t('inventory.transfers.title'),
          rows: flat,
          columns: [
            col(
              t('inventory.transfers.reference'),
              (tr, _) => tr.reference,
              text,
              10,
            ),
            col(
              t('common.date'),
              (tr, _) => tr.created.at,
              ExcelColumnType.dateTime,
              20,
            ),
            col(
              t('common.status'),
              (tr, _) => transferStatusLabel(t, tr.status.value),
              text,
              12,
            ),
            col(
              t('inventory.transfers.from'),
              (tr, _) => tr.sourceBranchName,
              text,
              22,
            ),
            col(
              t('inventory.transfers.to'),
              (tr, _) => tr.destinationBranchName,
              text,
              22,
            ),
            col(
              t('inventory.transfers.ingredient'),
              (_, l) => l.ingredientName,
              text,
              26,
            ),
            col(t('inventory.transfers.sent'), (_, l) => l.qtySent, number, 10),
            col(
              t('inventory.transfers.received'),
              (_, l) => l.qtyReceived,
              number,
              10,
            ),
            col(
              t('inventory.catalog.unit'),
              (_, l) => f.fmtUnit(l.unit),
              text,
              8,
            ),
            col(
              t('inventory.transfers.note'),
              (tr, _) => tr.note ?? '',
              text,
              30,
            ),
          ],
        ),
      ],
    );
  }

  /// INV-TRF-009: the drawer on [tr], kept open after a step moves it out
  /// of the current tab.
  void _open(StockTransfer tr) => showTransferDrawer(
    context,
    transfer: tr,
    listKey: _key(ref.read(currentScopeProvider)),
  );

  /// INV-TRF-003/040: the transfer dialog in send mode from "here"; its
  /// result opens in the drawer.
  Future<void> _newTransfer(
    Branch? here, {
    String? dest,
    List<TransferLineInput>? lines,
  }) async {
    final tr = await showTransferDialog(
      context,
      defaultSourceId: here?.id,
      defaultDestinationId: dest,
      prefillLines: lines,
    );
    if (tr != null && mounted) _open(tr);
  }

  /// INV-TRF-004/040: the replenish dialog; its picked lines open the
  /// transfer dialog from the warehouse.
  Future<void> _replenish(
    Branch here,
    List<({String id, String name})> to,
  ) async {
    final pick = await showReplenishDialog(
      context,
      warehouse: here,
      branches: to,
    );
    if (pick != null && mounted) {
      await _newTransfer(here, dest: pick.dest, lines: pick.lines);
    }
  }

  /// A row of the in-transit report opens its transfer (the cached list's
  /// copy, else a read).
  Future<void> _openById(String id) async {
    final tr = await ref.read(apiProvider).inventory.getTransfer(id: id);
    if (mounted) _open(tr);
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final scope = ref.watch(currentScopeProvider);
    final orgId = scope.orgId;
    final sw = watchSwitches(ref);
    final active = transferBranches(ref);
    final mine = {for (final b in active) b.id};
    final here = active.firstWhereOrNull((b) => b.id == scope.branchId);
    final canCreate = ref.watch(
      authzProvider.select((a) => a.can(Cap.inventoryTransfersCreate)),
    );
    // Only with the cap (INV-TRF-041): someone who cannot send never asks.
    final locations = orgId != null && canCreate
        ? ref.watch(transferLocationsProvider(orgId)).value
        : null;
    final selling = [
      for (final l in locations ?? const <TransferLocation>[])
        if (l.kind == 'branch') (id: l.id, name: l.name),
    ];
    final canCreateHere =
        here != null &&
        (ref.watch(authzAtProvider(here.id)).value ?? Authz.none).can(
          Cap.inventoryTransfersCreate,
        );
    final asked = context.pageParam('tab');
    // A link to Internal charges outlives the pricing switch.
    final page = asked == 'differences' || (asked == 'charges' && sw.costPlus)
        ? asked!
        : 'all';
    // The report open, or the list's status.
    final tab = page == 'all' ? _status : page;
    final diffTab = tab == 'differences';
    final transitTab = tab == 'dispatched';
    final chargesTab = tab == 'charges';
    final reportTab = diffTab || transitTab || chargesTab;
    final listFor = '${scope.scopeBranchId}|$tab|$_dir';
    if (listFor != _limitFor) {
      _limitFor = listFor;
      _limit = transfersWindow;
    }
    final key = _key(scope, tab: tab, limit: _limit);
    final list = reportTab ? null : ref.watch(transfersProvider(key));
    final dkey = scope.differencesKey;
    final reviewOn = sw.differenceReview && orgId != null;
    final diffs = diffTab && !reviewOn && dkey != null
        ? ref.watch(transferDifferencesProvider(dkey))
        : null;
    // Open differences always show, whatever the period; settled ones follow
    // the period.
    final openKey = (orgId: orgId ?? '', state: 'open', from: null, to: null);
    final doneKey = (
      orgId: orgId ?? '',
      state: 'resolved',
      from: scope.from,
      to: scope.to,
    );
    final openReviews = reviewOn
        ? ref.watch(differenceReviewsProvider(openKey))
        : null;
    final doneReviews = diffTab && reviewOn
        ? ref.watch(differenceReviewsProvider(doneKey))
        : null;
    final transit = transitTab && orgId != null
        ? ref.watch(inTransitProvider(orgId))
        : null;
    final charges = chargesTab && dkey != null
        ? ref.watch(internalChargesProvider(dkey))
        : null;
    // The badges: rows waiting for you, open differences.
    // Counted from the list when it holds the requests (Requests, All); the
    // other tabs keep the last count (no extra read for a badge).
    if (list?.value != null && (tab == 'requested' || tab == 'all')) {
      _waiting = groupRequests(list!.value!, mine).waiting.length;
    }
    final waitingCount = _waiting;
    final openDiffs = openReviews?.value?.length ?? 0;
    if (list?.value case final v?) {
      _shown = v;
      _shownFor = listFor;
    }
    final widening =
        list != null &&
        list.value == null &&
        list.isLoading &&
        _shownFor == listFor;
    final rows =
        list?.value ?? (widening ? _shown : null) ?? const <StockTransfer>[];
    final hasMore =
        list?.value != null &&
        rows.length >= _limit &&
        _limit < transfersWindowMax;

    /// The dialog's first reads in send mode from "here".
    void warmNew() {
      if (here == null) return;
      ref
        ..warm(branchStockProvider(here.id))
        ..warm(authzAtProvider(here.id));
    }

    String statusLabel(String s) => switch (s) {
      'requested' =>
        waitingCount > 0
            ? '${t('inventory.transfers.tabRequests')} ($waitingCount)'
            : t('inventory.transfers.tabRequests'),
      'draft' => t('inventory.transfers.tabPreparing'),
      'dispatched' => t('inventory.transfers.tabInTransit'),
      'received' => t('inventory.transfers.tabReceived'),
      'cancelled' => t('inventory.transfers.status.cancelled'),
      _ => t('inventory.purchasing.allStatuses'),
    };

    Widget body;
    if (transitTab) {
      body = InTransitView(
        report: inTransitOf(transit?.value, scope.branchId),
        loading: transit?.awaitingFirst ?? false,
        errorText: transit != null && transit.failedFirst
            ? errorMessage(transit.error, t)
            : null,
        onRetry: () => ref.invalidate(inTransitProvider(orgId!)),
        retrying: transit?.isLoading ?? false,
        onOpen: _openById,
      );
    } else if (diffTab && reviewOn) {
      final failed = openReviews!.failedFirst
          ? openReviews
          : doneReviews!.failedFirst
          ? doneReviews
          : null;
      body = DifferenceReviewsTable(
        rows: [...?openReviews.value, ...?doneReviews!.value],
        loading: openReviews.awaitingFirst || doneReviews.awaitingFirst,
        errorText: failed == null ? null : errorMessage(failed.error, t),
        onRetry: () => ref
          ..invalidate(differenceReviewsProvider(openKey))
          ..invalidate(differenceReviewsProvider(doneKey)),
        retrying: openReviews.isLoading || doneReviews.isLoading,
        onOpen: _openById,
      );
    } else if (diffTab) {
      body = DifferencesTable(
        rows: diffs?.value ?? const [],
        loading: diffs?.awaitingFirst ?? false,
        errorText: diffs != null && diffs.failedFirst
            ? errorMessage(diffs.error, t)
            : null,
        onRetry: () => ref.invalidate(transferDifferencesProvider(dkey!)),
        retrying: diffs?.isLoading ?? false,
      );
    } else if (chargesTab) {
      body = InternalChargesTable(
        rows: charges?.value ?? const [],
        loading: charges?.awaitingFirst ?? false,
        errorText: charges != null && charges.failedFirst
            ? errorMessage(charges.error, t)
            : null,
        onRetry: () => ref.invalidate(internalChargesProvider(dkey!)),
        retrying: charges?.isLoading ?? false,
      );
    } else if (tab == 'requested') {
      final g = groupRequests(rows, mine);
      Widget table(List<StockTransfer> r, String id) => TransfersTable(
        key: ValueKey('transfers-table-$id'),
        kind: TransfersTableKind.requests,
        mine: mine,
        rows: r,
        loading: false,
        errorText: null,
        onRetry: () {},
        onOpen: _open,
        onIntent: (tr) => warmDrawer(ref, tr),
      );
      final loading = list!.awaitingFirst && !widening;
      final failed = list.failedFirst;
      body = loading || failed || rows.isEmpty
          ? TransfersTable(
              kind: TransfersTableKind.requests,
              mine: mine,
              rows: const [],
              loading: loading,
              errorText: failed ? errorMessage(list.error, t) : null,
              onRetry: () => ref.invalidate(transfersProvider(key)),
              retrying: list.isLoading,
              onOpen: _open,
              onIntent: (tr) => warmDrawer(ref, tr),
              emptyTitle: t('inventory.transfers.noRequests'),
              emptyHint: t('inventory.transfers.noRequestsHint'),
            )
          : Column(
              key: const ValueKey('transfers-requests'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.lg,
              children: [
                if (g.waiting.isNotEmpty) ...[
                  DashSectionHeader(
                    key: const ValueKey('transfers-group-waiting'),
                    title: t('inventory.transfers.waitingForYou'),
                    count: g.waiting.length,
                  ),
                  table(g.waiting, 'waiting'),
                ],
                if (g.other.isNotEmpty) ...[
                  DashSectionHeader(
                    key: const ValueKey('transfers-group-other'),
                    title: t('inventory.transfers.waitingForOther'),
                    count: g.other.length,
                  ),
                  table(g.other, 'other'),
                ],
              ],
            );
    } else {
      body = TransfersTable(
        kind: tab == 'draft'
            ? TransfersTableKind.preparing
            : TransfersTableKind.standard,
        mine: mine,
        rows: rows,
        loading: list!.awaitingFirst && !widening,
        more: DashRowWindow(
          hasMore: hasMore,
          onMore: () => setState(
            () => _limit = (_limit + transfersWindow).clamp(
              transfersWindow,
              transfersWindowMax,
            ),
          ),
        ),
        // Kept while Retry runs (no false "No transfers found" between).
        errorText: list.failedFirst ? errorMessage(list.error, t) : null,
        onRetry: () => ref.invalidate(transfersProvider(key)),
        retrying: list.isLoading,
        onOpen: _open,
        onIntent: (tr) => warmDrawer(ref, tr),
      );
    }

    final canReplenish =
        here != null &&
        here.kind != BranchKind.branch &&
        canCreateHere &&
        selling.isNotEmpty;
    return DashPageScope(
      // What is settled and the charges follow the period; the list does not.
      branch: page == 'all',
      dates: page != 'all',
      child: DashListPage(
        title: t('inventory.transfers.title'),
        description: t('inventory.transfers.subtitle'),
        exportButton: page == 'all'
            ? DashExportButton(
                key: const ValueKey('transfers-export'),
                loading: _exporting,
                enabled: transitTab || rows.isNotEmpty,
                onExport: (_) => _export(key),
              )
            : null,
        primary: canCreate
            ? DashButton(
                key: const ValueKey('transfers-new'),
                label: t('inventory.transfers.create'),
                icon: 'plus',
                onIntent: warmNew,
                onPressed: () => _newTransfer(here),
              )
            : null,
        more: [
          if (canReplenish)
            DashAct(
              label: t('inventory.transfers.replenish'),
              icon: 'package',
              onIntent: selling.length == 1
                  ? () => ref.warm(
                      replenishmentProvider((
                        warehouseId: here.id,
                        branchId: selling.single.id,
                      )),
                    )
                  : null,
              run: () => _replenish(here, selling),
            ),
        ],
        tabs: DashTabs<String>(
          value: page,
          onChange: (v) =>
              context.setPageParams({'tab': v == 'all' ? null : v}),
          onIntent: (v) {
            if (v == 'differences' && dkey != null && !reviewOn) {
              ref.warm(transferDifferencesProvider(dkey));
            }
          },
          items: [
            DashTab(value: 'all', label: t('inventory.transfers.title')),
            DashTab(
              value: 'differences',
              label: t('inventory.transfers.differences'),
              count: openDiffs > 0 ? openDiffs : null,
            ),
            DashTab(
              value: 'charges',
              label: t('inventory.transfers.internalCharges'),
              hidden: !sw.costPlus,
            ),
          ],
        ),
        filters: page != 'all'
            ? const []
            : [
                DashSelect<String>(
                  key: const ValueKey('transfers-status'),
                  value: _status,
                  semanticLabel: t('common.status'),
                  expand: false,
                  width: Space.xxl * 5 + Space.lg,
                  options: [
                    for (final s in transferFilterStatuses)
                      DashOption(value: s, label: statusLabel(s)),
                  ],
                  onOptionIntent: (s) {
                    if (s != 'dispatched') {
                      ref.warm(transfersProvider(_key(scope, tab: s)));
                    }
                  },
                  onChanged: (s) => setState(() => _status = s),
                ),
                if (!transitTab)
                  DashSegmentedControl<String?>(
                    key: const ValueKey('transfers-direction'),
                    value: _dir,
                    semanticLabel: t('inventory.transfers.direction'),
                    options: [
                      for (final d in transferDirections)
                        DashOption(
                          value: d,
                          label: t('inventory.transfers.${d ?? 'bothWays'}'),
                        ),
                    ],
                    onIntent: (d) => ref.warm(
                      transfersProvider(
                        scope.transfersKey(
                          direction: d,
                          status: tabStatus(tab),
                        ),
                      ),
                    ),
                    onChanged: (d) => setState(() => _dir = d),
                  ),
              ],
        child: tab == 'all' && waitingCount > 0
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                spacing: Space.lg,
                children: [
                  _WaitingCard(
                    count: waitingCount,
                    onAnswer: () => setState(() => _status = 'requested'),
                  ),
                  body,
                ],
              )
            : body,
      ),
    );
  }
}

/// "2 requests wait for you", and the way to them.
class _WaitingCard extends ConsumerWidget {
  const _WaitingCard({required this.count, required this.onAnswer});

  final int count;
  final VoidCallback onAnswer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return DashCard(
      key: const ValueKey('transfers-waiting'),
      padding: const EdgeInsets.symmetric(
        horizontal: Space.lg,
        vertical: Space.sm,
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: Space.md,
        runSpacing: Space.xs,
        children: [
          Text(
            t('inventory.transfers.waitingCount', count: count),
            style: DashType.body.copyWith(
              color: context.madarColors.textPrimary,
            ),
          ),
          DashButton(
            key: const ValueKey('transfers-answer'),
            label: t('inventory.transfers.answer'),
            variant: DashButtonVariant.outline,
            size: DashButtonSize.compact,
            onPressed: onAnswer,
          ),
        ],
      ),
    );
  }
}

/// A route `<source> → <destination>`, a Warehouse glyph before a warehouse
/// side when [kinds], the arrow mirrored in RTL.
class TransferRoute extends StatelessWidget {
  const TransferRoute({
    required this.source,
    required this.destination,
    this.sourceWarehouse = false,
    this.destinationWarehouse = false,
    this.sourceFactory = false,
    this.destinationFactory = false,
    this.style,
    super.key,
  });

  final String source;
  final String destination;
  final bool sourceWarehouse;
  final bool destinationWarehouse;

  /// A factory side wears the factory glyph instead of the warehouse's.
  final bool sourceFactory;
  final bool destinationFactory;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    Widget glyph(String name) =>
        DashIcon(name, size: IconSize.xs, color: c.textMuted);
    Widget factory() =>
        Icon(Icons.factory_outlined, size: IconSize.xs, color: c.textMuted);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: Space.xs,
      runSpacing: Space.xs,
      children: [
        if (sourceFactory)
          factory()
        else if (sourceWarehouse)
          glyph('warehouse'),
        Text(source, textDirection: dashTextDirectionOf(source), style: style),
        glyph(DashIcon.arrowForward(context)),
        if (destinationFactory)
          factory()
        else if (destinationWarehouse)
          glyph('warehouse'),
        Text(
          destination,
          textDirection: dashTextDirectionOf(destination),
          style: style,
        ),
      ],
    );
  }
}

/// The list (INV-TRF-008/010/012): Ref, Date, Direction, Items, Status; 10
/// a page; a row opens the drawer. Below 760 each row is a card led by the
/// reference.
/// Which columns a list shows: today's (`standard`), the Requests groups
/// (a "by whom" line, Value, a Needs approver tag) or Being prepared
/// (Accepted instead of Date, Value).
enum TransfersTableKind { standard, requests, preparing }

class TransfersTable extends ConsumerWidget {
  const TransfersTable({
    required this.rows,
    required this.loading,
    required this.errorText,
    required this.onRetry,
    this.retrying = false,
    required this.onOpen,
    required this.onIntent,
    this.more,
    this.kind = TransfersTableKind.standard,
    this.mine = const {},
    this.emptyTitle,
    this.emptyHint,
    super.key,
  });

  /// The "Load more" footer (the list is a window from the newest).
  final DashRowWindow? more;
  final TransfersTableKind kind;

  /// The locations the viewer works at ("by you").
  final Set<String> mine;
  final String? emptyTitle;
  final String? emptyHint;
  final List<StockTransfer> rows;
  final bool loading;
  final String? errorText;
  final VoidCallback onRetry;
  final bool retrying;
  final ValueChanged<StockTransfer> onOpen;
  final ValueChanged<StockTransfer> onIntent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final requests = kind == TransfersTableKind.requests;
    final preparing = kind == TransfersTableKind.preparing;
    return DashDataTable<StockTransfer>(
      key: const ValueKey('transfers-table'),
      rows: rows,
      more: more,
      rowKey: (tr) => tr.id,
      loading: loading,
      errorMessage: errorText,
      onRetry: onRetry,
      retrying: retrying,
      onRowTap: onOpen,
      onRowIntent: onIntent,
      empty: DashEmptyState(
        icon: 'arrow-left-right',
        title: emptyTitle ?? t('inventory.transfers.noTransfers'),
        description: emptyHint,
      ),
      columns: [
        DashColumn(
          id: 'reference',
          label: t('inventory.transfers.reference'),
          cell: (context, tr) => Text(
            tr.reference,
            style: DashType.mono.copyWith(
              color: c.textPrimary,
              fontWeight: FontWeight.w500,
            ),
          ),
          phone: DashPhoneRole.title,
          width: Space.xxl * 2 + Space.lg,
        ),
        DashColumn(
          id: 'date',
          label: preparing
              ? t('inventory.transfers.acceptedCol')
              : t('common.date'),
          cell: (context, tr) => Text(
            f.fmtDateTime(
              preparing
                  ? (tr.accepted ?? tr.created).at
                  : requests
                  ? (tr.requested ?? tr.created).at
                  : transferWhen(tr),
            ),
          ),
          numeric: true,
          align: DashAlign.start,
          // "30 Sept, 12:15 PM" uncut, as the web's nowrap cell, leaving
          // Direction room for one line at tablet width.
          width: Space.xxl * 5 + Space.sm,
        ),
        DashColumn(
          id: 'route',
          label: t('inventory.transfers.direction'),
          cell: (context, tr) {
            final route = TransferRoute(
              source: tr.sourceBranchName,
              destination: tr.destinationBranchName,
              sourceWarehouse: tr.sourceKind != BranchKind.branch,
              destinationWarehouse: tr.destinationKind != BranchKind.branch,
              sourceFactory: tr.sourceKind.value == 'factory',
              destinationFactory: tr.destinationKind.value == 'factory',
            );
            if (!requests) return route;
            final proposal = isProposal(tr);
            final byYou = mine.contains(startingBranchId(tr));
            final name = initiatedSide(tr) == 'source'
                ? tr.sourceBranchName
                : tr.destinationBranchName;
            final by = byYou
                ? t(
                    proposal
                        ? 'inventory.transfers.proposedByYou'
                        : 'inventory.transfers.requestedByYou',
                  )
                : t(
                    proposal
                        ? 'inventory.transfers.proposedByLoc'
                        : 'inventory.transfers.requestedByLoc',
                    args: {'location': name},
                  );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                route,
                Text(
                  '$by · ${f.fmtDate((tr.requested ?? tr.created).at)}',
                  key: ValueKey('transfer-by-${tr.id}'),
                  style: DashType.small.copyWith(color: c.textMuted),
                ),
              ],
            );
          },
          // "New Cairo → Zamalek" on one line, as the web's sized column.
          minWidth: Space.xxl * 5 + Space.md,
        ),
        DashColumn(
          id: 'items',
          label: t('inventory.transfers.items'),
          cell: (context, tr) => MadarClippedText(
            lineSummary(f, tr),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          minWidth: Space.xxl * 4 + Space.lg,
        ),
        if (requests || preparing)
          DashColumn(
            id: 'value',
            label: t('inventory.transfers.value'),
            figure: (tr) => f.fmtMoney(tr.value),
            cell: (context, tr) =>
                Text(tr.value == null ? '—' : f.fmtMoney(tr.value)),
            numeric: true,
            width: Space.xxl * 3 + Space.lg,
          ),
        DashColumn(
          id: 'status',
          label: t('common.status'),
          cell: (context, tr) => Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [
              DashStatusPill(
                label: transferPillLabel(t, tr),
                tone: transferPillTone(tr),
              ),
              if (requests && tr.approvalNeeded == true)
                DashStatusPill(
                  key: ValueKey('transfer-needs-approver-${tr.id}'),
                  label: t('inventory.transfers.needsApprover'),
                  tone: DashTone.warning,
                  small: true,
                ),
            ],
          ),
          width: Space.xxl * 4 + Space.sm,
        ),
      ],
    );
  }
}

/// The Differences tab (INV-TRF-011): received lines that differ from what
/// was sent; no row click.
class DifferencesTable extends ConsumerWidget {
  const DifferencesTable({
    required this.rows,
    required this.loading,
    required this.errorText,
    required this.onRetry,
    this.retrying = false,
    super.key,
  });

  final List<TransferDifferenceRow> rows;
  final bool loading;
  final String? errorText;
  final VoidCallback onRetry;
  final bool retrying;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    return DashDataTable<TransferDifferenceRow>(
      key: const ValueKey('transfers-differences'),
      rows: rows,
      rowKey: (r) => '${r.transferId}:${r.orgIngredientId}',
      loading: loading,
      errorMessage: errorText,
      onRetry: onRetry,
      retrying: retrying,
      empty: DashEmptyState(
        icon: 'arrow-left-right',
        title: t('inventory.transfers.noDifferences'),
        description: t('inventory.transfers.noDifferencesHint'),
      ),
      columns: [
        DashColumn(
          id: 'reference',
          label: t('inventory.transfers.reference'),
          cell: (context, r) => Text(
            r.reference,
            style: DashType.mono.copyWith(color: c.textPrimary),
          ),
          phone: DashPhoneRole.title,
          width: Space.xxl * 3,
        ),
        DashColumn(
          id: 'received_at',
          label: t('inventory.transfers.received'),
          cell: (context, r) => Text(f.fmtDateTime(r.receivedAt)),
          numeric: true,
          align: DashAlign.start,
          width: Space.xxl * 6,
        ),
        DashColumn(
          id: 'route',
          label: t('inventory.transfers.direction'),
          cell: (context, r) => TransferRoute(
            source: r.sourceBranchName,
            destination: r.destinationBranchName,
          ),
          minWidth: Space.xxl * 6,
        ),
        DashColumn(
          id: 'ingredient_name',
          label: t('inventory.transfers.ingredient'),
          cell: (context, r) => Text(
            r.ingredientName,
            textDirection: dashTextDirectionOf(r.ingredientName),
          ),
          minWidth: Space.xxl * 5,
        ),
        DashColumn(
          id: 'difference',
          label: t('inventory.transfers.difference'),
          cell: (context, r) => Text(
            '${r.difference > 0 ? '+' : ''}'
            '${qtyWithUnit(f, r.difference, r.unit)}',
          ),
          numeric: true,
          width: Space.xxl * 4,
        ),
        DashColumn(
          id: 'value_difference',
          label: t('inventory.transfers.value'),
          figure: (r) => f.fmtMoney(r.valueDifference, signed: true),
          cell: (context, r) =>
              Text(f.fmtMoney(r.valueDifference, signed: true)),
          numeric: true,
          width: Space.xxl * 4,
        ),
        DashColumn(
          id: 'note',
          label: t('inventory.transfers.note'),
          cell: (context, r) => Text(
            r.note ?? '—',
            textDirection: dashTextDirectionOf(r.note ?? ''),
          ),
          minWidth: Space.xxl * 5,
        ),
      ],
    );
  }
}
