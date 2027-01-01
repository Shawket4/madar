/// The tills page's reads and URL state: the web's `features/tills/api.ts`
/// (one provider per generated hook, keyed like its React Query key and
/// refreshed by the realtime prefixes `/tills` and `/reports`, SELL-TIL-057),
/// `validateTillsSearch` (SELL-TIL-008) and `getErrorMessage`
/// (`data/api/errors.ts`, SELL-ALL-017) for every toast and inline error.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        CloseTillPreview,
        DeductionLogRow,
        OpenBillsNotice,
        PaginatedTills,
        PaidLeg,
        ReconciliationInput,
        ShiftSummary,
        Till,
        TillPreFill,
        TillReportResponse,
        TillSpotView;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge_dashboard/rules.dart' as rules;

import '../shared/invalidate.dart';

/// The page's search params (`TillsSearch`), URL-held and shareable.
class TillsSearch {
  const TillsSearch({
    this.report,
    this.status,
    this.teller,
    this.device,
    this.flagged = false,
    this.page = 1,
  });

  /// `validateTillsSearch`: blank strings are absent, an unknown status is
  /// ignored, booleans accept `true` and `1`.
  factory TillsSearch.fromQuery(Map<String, String> q) {
    String? str(String key) {
      final v = q[key];
      return v == null || v.isEmpty ? null : v;
    }

    bool flag(String key) => q[key] == 'true' || q[key] == '1';
    final status = str('status');
    final page = int.tryParse(q['page'] ?? '');
    return TillsSearch(
      report: str('report'),
      status: statuses.contains(status) ? status : null,
      teller: str('teller'),
      device: str('device'),
      flagged: flag('flagged'),
      page: page != null && page > 1 ? page : 1,
    );
  }

  static const List<String> statuses = ['open', 'closed', 'force_closed'];

  /// The till whose report is open.
  final String? report;
  final String? status;
  final String? teller;
  final String? device;
  final bool flagged;

  /// The server's page of the period's sessions (`?page=`, 1-based; absent = 1).
  final int page;
}

/// How many of the latest tills the teller/device menus are read from (the
/// server's per-page cap). The list is one page, so its rows cannot name
/// every teller; this bounded window covers everyone who sold lately.
const int tillsOptionsWindow = 200;

/// The query after a filter change: the old params with [patch] laid over
/// them (a null value removes its key), as the web's
/// `navigate({search: (p) => ({...p, ...patch})})`.
Map<String, String> patchQuery(
  Map<String, String> query,
  Map<String, String?> patch,
) {
  final out = {...query};
  for (final e in patch.entries) {
    final v = e.value;
    if (v == null || v.isEmpty) {
      out.remove(e.key);
    } else {
      out[e.key] = v;
    }
  }
  return out;
}

/// `useListTills` params after `cleanParams` (empty and false dropped),
/// with the server page asked for. Always paged: without `page`/`per_page`
/// the endpoint answers with every till the branch ever had (the old-client
/// contract).
typedef TillsListKey = ({
  String branchId,
  String? status,
  String? tellerId,
  String? deviceId,
  bool flagged,
  DateTime? from,
  DateTime? to,
  int page,
  int perPage,
});

/// The list's key for [scope] under [s]: a session belongs to the top bar's
/// period by when it opened. The page is `?page=`, or [page] when given, at
/// [perPage] rows (the device's `pageSizeProvider`: the server pages, never
/// the table).
TillsListKey tillsListKey(
  Scope scope,
  TillsSearch s, {
  required int perPage,
  int? page,
}) => (
  branchId: scope.scopeBranchId,
  status: s.status,
  tellerId: s.teller,
  deviceId: s.device,
  flagged: s.flagged,
  from: DateTime.parse(scope.from),
  to: DateTime.parse(scope.to),
  page: page ?? s.page,
  perPage: perPage,
);

/// Every open till of every branch, whenever it opened: "Open now" with no
/// branch picked.
TillsListKey openEverywhereKey(Scope scope) => (
  branchId: scope.scopeBranchId,
  status: 'open',
  tellerId: null,
  deviceId: null,
  flagged: false,
  from: null,
  to: null,
  page: 1,
  perPage: tillsOptionsWindow,
);

/// The teller/device menus' key: the scope's latest tills, unfiltered.
TillsListKey tillsOptionsKey(Scope scope) => (
  branchId: scope.scopeBranchId,
  status: null,
  tellerId: null,
  deviceId: null,
  flagged: false,
  from: null,
  to: null,
  page: 1,
  perPage: tillsOptionsWindow,
);

/// T3 `GET /tills/branches/{branch_id}` (the all-branches id with All
/// branches selected), one server page.
final tillsListProvider = FutureProvider.autoDispose
    .family<PaginatedTills, TillsListKey>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/tills/branches/${k.branchId}'));
      return ref
          .watch(apiProvider)
          .tills
          .listTills(
            branchId: k.branchId,
            status: k.status,
            tellerId: k.tellerId,
            deviceId: k.deviceId,
            flagged: k.flagged ? true : null,
            from: k.from,
            to: k.to,
            page: k.page,
            perPage: k.perPage,
          );
    });

/// T1 `GET /tills/branches/{branch_id}/current` — my till and the pre-fill.
final tillPreFillProvider = FutureProvider.autoDispose
    .family<TillPreFill, String>((ref, branchId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/tills/branches/$branchId/current'));
      return ref.watch(apiProvider).tills.getCurrentTill(branchId: branchId);
    });

/// T4 `GET /tills/branches/{branch_id}/open` — newest first.
final openTillsProvider = FutureProvider.autoDispose.family<List<Till>, String>(
  (ref, branchId) {
    ref.webCache();
    ref.watch(realtimeEpochProvider('/tills/branches/$branchId/open'));
    return ref.watch(apiProvider).tills.listOpenTills(branchId: branchId);
  },
);

/// T5 `GET /tills/branches/{branch_id}/open-bills-notice`.
final openBillsNoticeProvider = FutureProvider.autoDispose
    .family<OpenBillsNotice, String>((ref, branchId) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider('/tills/branches/$branchId/open-bills-notice'),
      );
      return ref
          .watch(apiProvider)
          .tills
          .getOpenBillsNotice(branchId: branchId);
    });

/// T7 `GET /tills/{till_id}/report`.
final tillReportProvider = FutureProvider.autoDispose
    .family<TillReportResponse, String>((ref, tillId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/tills/$tillId/report'));
      return ref.watch(apiProvider).tills.getTillReport(tillId: tillId);
    });

/// T15 `GET /reports/tills/{till_id}/summary`.
final tillSummaryProvider = FutureProvider.autoDispose
    .family<ShiftSummary, String>((ref, tillId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/reports/tills/$tillId/summary'));
      return ref.watch(apiProvider).reports.tillSummary(tillId: tillId);
    });

/// T16 `GET /reports/tills/{till_id}/deductions`.
final tillDeductionsProvider = FutureProvider.autoDispose
    .family<List<DeductionLogRow>, String>((ref, tillId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/reports/tills/$tillId/deductions'));
      return ref.watch(apiProvider).reports.tillDeductions(tillId: tillId);
    });

/// T17 `GET /tills/{till_id}/spot-views`.
final tillSpotViewsProvider = FutureProvider.autoDispose
    .family<List<TillSpotView>, String>((ref, tillId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/tills/$tillId/spot-views'));
      return ref.watch(apiProvider).tills.listSpotViews(tillId: tillId);
    });

/// T8 `GET /tills/{till_id}/close-preview`.
final closePreviewProvider = FutureProvider.autoDispose
    .family<CloseTillPreview, String>((ref, tillId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/tills/$tillId/close-preview'));
      return ref.watch(apiProvider).tills.closePreview(tillId: tillId);
    });

/// `GET /tills/{till_id}/cash-movements/{movement_id}/history`: who fixed or
/// cancelled a pay-out, oldest first.
final payoutHistoryProvider = FutureProvider.autoDispose
    .family<
      List<PayoutChange>,
      ({String tillId, String movementId, String? actId})
    >((ref, k) async {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/tills/${k.tillId}/cash-movements'));
      final tills = ref.watch(apiProvider).tills;
      if (k.actId case final act?) {
        List<PayoutPart> parts(List<PaidLeg> legs) => [
          for (final l in legs)
            (method: l.isCash ? 'cash' : l.method, amount: l.amount),
        ];
        return [
          for (final e in await tills.payOutActHistory(
            tillId: k.tillId,
            actId: act,
          ))
            (
              id: e.id,
              action: e.action,
              editedByName: e.editedByName,
              editedAt: e.editedAt,
              reason: e.reason,
              oldParts: parts(e.oldLegs),
              newParts: parts(e.newLegs),
              oldPayoutType: e.oldPayoutType,
              newPayoutType: e.newPayoutType,
              oldPayoutItemName: e.oldPayoutItemName,
              newPayoutItemName: e.newPayoutItemName,
              oldNote: e.oldNote,
              newNote: e.newNote,
            ),
        ];
      }
      return [
        for (final e in await tills.payoutHistory(
          tillId: k.tillId,
          movementId: k.movementId,
        ))
          (
            id: e.id,
            action: e.action,
            editedByName: e.editedByName,
            editedAt: e.editedAt,
            reason: e.reason,
            oldParts: [(method: '', amount: e.oldAmount)],
            newParts: [(method: '', amount: e.newAmount)],
            oldPayoutType: e.oldPayoutType,
            newPayoutType: e.newPayoutType,
            oldPayoutItemName: e.oldPayoutItemName,
            newPayoutItemName: e.newPayoutItemName,
            oldNote: e.oldNote,
            newNote: e.newNote,
          ),
      ];
    });

/// One line of a pay-out's history. A part with no way is a cash pay-out's
/// plain amount.
typedef PayoutChange = ({
  String id,
  String action,
  String editedByName,
  DateTime editedAt,
  String? reason,
  List<PayoutPart> oldParts,
  List<PayoutPart> newParts,
  String? oldPayoutType,
  String? newPayoutType,
  String? oldPayoutItemName,
  String? newPayoutItemName,
  String oldNote,
  String newNote,
});

/// `invalidateTills`: every `/tills…` and `/reports…` read (after an open,
/// close, cash movement, force close or delete). Take it before the save's
/// `await` and call it after: the refresh then runs even when the dialog or
/// page closed mid-save, as the web's query client does.
VoidCallback tillsInvalidator(WidgetRef ref) {
  final bus = ref.read(realtimeBusProvider);
  return () => bus.invalidate(SellInvalidate.tills);
}

/// A payment method's name: `payments.<method>` when the tables have it,
/// else the method as stored (`t(\`payments.${m}\`, m)`).
String paymentMethodLabel(Translator t, String method) =>
    t.exists('payments.$method') ? t('payments.$method') : method;

/// A till's status word (`t(`tillStatus.${s}`, s)`).
String tillStatusLabel(Translator t, String status) =>
    t.exists('tillStatus.$status') ? t('tillStatus.$status') : status;

/// `isFlagged`: opened while another till was open, or its payment check
/// disagreed.
bool isFlaggedTill(Till t) =>
    t.openedWhileAnotherOpen || t.reconciliationStatus == 'disagreed';

/// Why the server would refuse a live close's payment check, or null:
/// madar-till `reconcile::plan_lines` run through the bridge
/// (`rules.reconcileRefusal`), pinned by the shared `reconcile_vectors.json`.
/// The refusal's code is null for a status that is neither `checked` nor
/// `disagreed`.
rules.ReconcileRefusal? reconcileRefusal(
  List<rules.ReconcileTotal> totals,
  List<ReconciliationInput> inputs, {
  required int closingCashDeclared,
  required int closingCashSystem,
  String? cashNote,
}) => rules.reconcileRefusal(
  totals: totals,
  closingCashDeclared: closingCashDeclared,
  closingCashSystem: closingCashSystem,
  cashNote: cashNote,
  inputs: [
    for (final i in inputs)
      rules.ReconcileInput(
        method: i.method,
        status: i.status,
        declaredAmount: i.declaredAmount,
        note: i.note,
      ),
  ],
);

/// The list's discrepancy (SELL-TIL-021): "—" for none, plain zero, else
/// signed money ("+EGP 20.00" / "−EGP 50.00").
String discrepancyText(DashFormat fmt, int? d) => d == null
    ? '—'
    : d == 0
    ? fmt.fmtMoney(0)
    : fmt.fmtMoneySigned(d);

/// Warms what [tillId]'s report panel reads on opening (the web's
/// `onRowPrefetch`, plus the panel's other reads), so it opens on data.
void warmTillReport(WidgetRef ref, String tillId) {
  ref
    ..warm(tillReportProvider(tillId))
    ..warm(tillSummaryProvider(tillId));
  final authz = ref.read(authzStateProvider);
  // Stock is its own right: without it the report has no such section.
  if (authz.can(Cap.inventoryRead)) ref.warm(tillDeductionsProvider(tillId));
  if (authz.can(Cap.tillRead)) {
    ref.warm(tillSpotViewsProvider(tillId));
  }
}
