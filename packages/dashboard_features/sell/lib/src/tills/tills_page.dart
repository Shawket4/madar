/// `/tills` (the web's `features/tills/tills-page.tsx`), live: who is selling
/// now, the bills still open, what can be done about a till, and the sessions
/// of the top bar's branch and period. The record with every column and the
/// export is Reports › Tills; both open the same report (`?report=`). The
/// legacy `/shifts?…` is redirected here by the shell (SELL-ALL-007).
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart'
    show ForceCloseRequest, PaginatedTills, Till, TillPreFill;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'cash_movement_dialog.dart';
import 'close_till_dialog.dart';
import 'open_till_dialog.dart';
import 'till_report_sheet.dart';
import 'tills_data.dart';
import 'tills_sections.dart';
import '../shared/error_text.dart';

class TillsPage extends ConsumerStatefulWidget {
  const TillsPage({this.query = const {}, super.key});

  /// The route's builder (routes.dart points here; the search params —
  /// `report`, `status`, `teller`, `device`, `flagged` — are this
  /// page's, SELL-TIL-008).
  static Widget route(BuildContext context, GoRouterState state) =>
      TillsPage(query: state.uri.queryParameters);

  /// The web's `prefetchTills`: the branch's open tills (every branch's when
  /// none is picked), my till, the open-bills notice, and the period's list
  /// under the URL's filters, with the page's exact keys.
  static void prefetch(DashPrefetcher warm, Scope scope) {
    final branchId = scope.branchId;
    if (branchId != null) {
      warm(openTillsProvider(branchId));
      warm(tillPreFillProvider(branchId));
      warm(openBillsNoticeProvider(branchId));
    } else {
      warm(tillsListProvider(openEverywhereKey(scope)));
    }
    final search = TillsSearch.fromQuery(warm.query);
    warm(
      tillsListProvider(
        tillsListKey(scope, search, perPage: warm.read(pageSizeProvider)),
      ),
    );
    warm(tillsListProvider(tillsOptionsKey(scope)));
    // `?report=`: the panel's report, summary and deductions.
    if (search.report case final till?) {
      warm(tillReportProvider(till));
      warm(tillSummaryProvider(till));
      if (warm.read(authzStateProvider).can(Cap.inventoryRead)) {
        warm(tillDeductionsProvider(till));
      }
    }
  }

  final Map<String, String> query;

  @override
  ConsumerState<TillsPage> createState() => _TillsPageState();
}

class _TillsPageState extends ConsumerState<TillsPage> {
  /// The till whose report is open (`?report=`), shared with the panel so a
  /// "See the other till" switches it in place.
  late final ValueNotifier<String?> _report = ValueNotifier(
    TillsSearch.fromQuery(widget.query).report,
  );
  bool _panelOpen = false;

  /// The page on screen while the next page of the SAME filters loads
  /// (`keepWhilePaging`), and the filters it was read under.
  PaginatedTills? _shown;
  TillsListKey? _shownKey;

  TillsSearch get _search => TillsSearch.fromQuery(widget.query);

  @override
  void initState() {
    super.initState();
    _syncReport();
  }

  @override
  void didUpdateWidget(TillsPage old) {
    super.didUpdateWidget(old);
    // After this build: the panel lives in another route and rebuilds then.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncReport();
    });
  }

  @override
  void dispose() {
    _report.dispose();
    super.dispose();
  }

  /// The URL holds the open report (SELL-TIL-055): opening it shows the
  /// panel, clearing it closes the panel (the panel listens).
  void _syncReport() {
    final id = _search.report;
    if (_report.value != id) _report.value = id;
    if (id != null && !_panelOpen) {
      _panelOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _showReport());
    }
  }

  Future<void> _showReport() async {
    if (!mounted || _report.value == null) {
      _panelOpen = false;
      return;
    }
    await showTillReport(
      context,
      tillId: _report,
      onOpenTill: (id) => _setSearch({'report': id}),
    );
    _panelOpen = false;
    // Closing the panel removes `?report=` (×, Escape, a tap outside).
    if (mounted && _search.report != null) _setSearch({'report': null});
  }

  /// `navigate({search: (p) => ({...p, ...patch}), replace: true})`.
  void _setSearch(Map<String, String?> patch) {
    if (!mounted) return;
    final router = GoRouter.of(context);
    final at = router.routerDelegate.currentConfiguration.uri;
    if (at.path != '/tills') return;
    final query = patchQuery(at.queryParameters, patch);
    router.go(
      Uri(
        path: '/tills',
        queryParameters: query.isEmpty ? null : query,
      ).toString(),
    );
  }

  void _openReport(String id) => _setSearch({'report': id});

  TillsListKey _listKey(Scope scope, TillsSearch s, {int? page}) =>
      tillsListKey(scope, s, perPage: ref.read(pageSizeProvider), page: page);

  /// A filter change starts again at page 1; `?report=` keeps the page.
  void _setFilters(Map<String, String?> patch) =>
      _setSearch({...patch, 'page': null});

  void _setPage(int page) => _setSearch({'page': page > 1 ? '$page' : null});

  /// Two keys for the same filters, whatever their page.
  static bool _sameFilters(TillsListKey a, TillsListKey b) =>
      a.branchId == b.branchId &&
      a.status == b.status &&
      a.tellerId == b.tellerId &&
      a.deviceId == b.deviceId &&
      a.flagged == b.flagged &&
      a.from == b.from &&
      a.to == b.to;

  // ── Actions ──────────────────────────────────────────────────────────

  Future<void> _forceClose(Till till) async {
    final t = ref.read(tProvider);
    final ok = await dashConfirm(
      context,
      title: t('tills.forceCloseTitle', args: {'name': till.tellerName}),
      text: t('tills.forceCloseDesc'),
      danger: true,
      verb: t('tills.forceClose'),
    );
    if (!ok || !mounted) return;
    final refresh = tillsInvalidator(ref);
    try {
      await ref
          .read(apiProvider)
          .tills
          .forceCloseTill(
            tillId: till.id,
            body: const ForceCloseRequest(explicitNulls: {'reason'}),
          );
      refresh();
      if (mounted) DashToast.success(context, t('tills.forceClosed'));
    } on Object catch (e) {
      if (mounted) DashToast.error(context, sellErrorText(e, t));
    }
  }

  Future<void> _delete(Till till) async {
    final t = ref.read(tProvider);
    final fmt = ref.read(formatProvider);
    final ok = await dashConfirm(
      context,
      title: t('tills.deleteTitle', args: {'name': till.tellerName}),
      text: t(
        'tills.deleteBody',
        args: {
          'when': MadarFormat.isolate(
            fmt.fmtDateTime(till.openedAt, till.timezone),
          ),
        },
      ),
      danger: true,
      verb: t('common.delete'),
    );
    if (!ok || !mounted) return;
    final refresh = tillsInvalidator(ref);
    try {
      await ref.read(apiProvider).tills.deleteTill(tillId: till.id);
      refresh();
      if (mounted) DashToast.success(context, t('tills.deleted'));
    } on Object catch (e) {
      if (mounted) DashToast.error(context, sellErrorText(e, t));
    }
  }

  // ── Build ────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final scope = ref.watch(currentScopeProvider);
    final branchId = scope.branchId;
    final search = _search;
    final canForceClose = ref.watch(
      authzStateProvider.select((a) => a.can(Cap.tillForceClose)),
    );
    final canDelete = ref.watch(
      authzStateProvider.select((a) => a.can(Cap.tillDelete)),
    );
    // The server's tills:create (Open till) and tills:update (Cash movement,
    // Close till). An owner can be denied either by an override (WEB-12).
    final canOpen = ref.watch(
      authzStateProvider.select((a) => a.can(Cap.tillOpen)),
    );
    final canOperate = ref.watch(
      authzStateProvider.select((a) => a.can(Cap.tillOperate)),
    );

    // Another period or branch starts again at page 1.
    ref.listen(
      currentScopeProvider.select((s) => (s.scopeBranchId, s.from, s.to)),
      (_, _) {
        if (_search.page > 1) _setPage(1);
      },
    );
    // My till and the open bills are one branch's.
    final AsyncValue<TillPreFill>? current = branchId == null
        ? null
        : ref.watch(tillPreFillProvider(branchId));
    // One branch has its own live list; every branch at once is the open
    // sessions of the list endpoint.
    final everywhere = tillsListProvider(openEverywhereKey(scope));
    final AsyncValue<List<Till>> openNow = branchId == null
        ? ref.watch(everywhere).whenData((p) => p.data)
        : ref.watch(openTillsProvider(branchId));
    final notice = branchId == null
        ? null
        : ref.watch(openBillsNoticeProvider(branchId));
    // A rows-per-page pick is another key: read the list again.
    ref.watch(pageSizeProvider);
    final key = _listKey(scope, search);
    final list = ref.watch(tillsListProvider(key));
    // The teller/device menus read the latest tills, not the page on screen.
    final recent = ref.watch(tillsListProvider(tillsOptionsKey(scope)));

    // Paging keeps the previous page on screen (count, page total) while the
    // next one loads; a filter change shows the skeleton.
    if (list.value case final v?) {
      _shown = v;
      _shownKey = key;
    }
    final paging =
        list.value == null &&
        list.isLoading &&
        _shownKey != null &&
        _sameFilters(_shownKey!, key);
    final data = list.value ?? (paging ? _shown : null);
    final rows = data?.data ?? const <Till>[];
    final totalPages = data?.totalPages ?? 0;
    // A page past the end (tills deleted meanwhile): the last real page.
    if (list.value != null && search.page > 1 && search.page > totalPages) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _setPage(totalPages));
    }
    final optionRows = [...?recent.value?.data, ...rows];
    final pre = current?.value;

    final myId = pre?.openTill?.id;
    // Offered until my till is known; the server refuses a second one.
    final mayOpen = !(pre?.hasOpenTill ?? false);
    List<DashAct> acts(Till s) {
      final open = s.status.value == 'open';
      final operates = open && s.id == myId && canOperate;
      return [
        DashAct(
          label: t('tills.viewReport'),
          icon: 'receipt-text',
          run: () => _openReport(s.id),
          onIntent: () => warmTillReport(ref, s.id),
        ),
        if (operates) ...[
          DashAct(
            label: t('tills.cashMovement'),
            icon: 'wallet',
            run: () => showCashMovementDialog(context, tillId: s.id),
          ),
          DashAct(
            label: t('tills.closeTill'),
            icon: 'lock',
            run: () => showCloseTillDialog(context, till: s),
            onIntent: () => ref.warm(closePreviewProvider(s.id)),
          ),
        ],
        if (open && canForceClose)
          DashAct(
            label: t('tills.forceClose'),
            icon: 'x-circle',
            danger: true,
            run: () => _forceClose(s),
          ),
        if (canDelete)
          DashAct(
            label: t('common.delete'),
            icon: 'trash-2',
            danger: true,
            run: () => _delete(s),
          ),
      ];
    }

    // A figure that didn't load is not a zero: the strip shows once both
    // reads answered.
    final figuresReady =
        branchId != null && !openNow.failedFirst && !notice!.failedFirst;

    return DashPageScope(
      branch: true,
      dates: true,
      child: DashListPage(
        title: t('nav.tills'),
        description: t('tills.subtitle'),
        primary: canOpen && branchId != null && mayOpen
            ? DashButton(
                key: const ValueKey('open-till'),
                label: t('tills.openTill'),
                icon: 'plus',
                onPressed: () =>
                    showOpenTillDialog(context, branchId: branchId),
              )
            : null,
        figures: figuresReady
            ? TillsFigures(openNow: openNow, notice: notice)
            : null,
        child: Column(
          key: const ValueKey('tills-body'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.xl,
          children: [
            OpenNowSection(
              openNow: openNow,
              notice: notice?.value,
              showBranch: scope.isAllBranches,
              onOpen: _openReport,
              onRetry: () => branchId == null
                  ? ref.invalidate(everywhere)
                  : ref.invalidate(openTillsProvider(branchId)),
              acts: acts,
            ),
            SessionsSection(
              list: list,
              rows: rows,
              total: data?.total,
              loading: data == null && list.awaitingFirst || paging,
              pageIndex: search.page - 1,
              onPageChanged: (i) => _setPage(i + 1),
              onPageIntent: (i) => ref.warm(
                tillsListProvider(_listKey(scope, search, page: i + 1)),
              ),
              showBranch: scope.isAllBranches,
              onOpenReport: _openReport,
              onRetry: () => ref.invalidate(tillsListProvider(key)),
              acts: acts,
              filters: TillFilters(
                search: search,
                rows: optionRows,
                onChange: _setFilters,
                onIntent: (patch) {
                  final next = TillsSearch.fromQuery(
                    patchQuery(widget.query, {...patch, 'page': null}),
                  );
                  ref.warm(tillsListProvider(_listKey(scope, next)));
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
