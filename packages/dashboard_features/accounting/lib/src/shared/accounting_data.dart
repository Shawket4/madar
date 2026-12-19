/// The accounting area's reads, one provider per endpoint, each keyed by a
/// record the way the inventory area's are and watching its API path's
/// realtime epoch, so [invalidateAccounting] (and a realtime `resync`)
/// refetches it.
///
/// Calls go through `ref.watch(apiProvider).accounting.<operationId>`.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        Account,
        AccountingSettings,
        BalanceSheet,
        EntryKind,
        EntryStatus,
        GeneralLedger,
        JournalEntry,
        JournalEntryPage,
        ProfitLoss,
        SourceType,
        TrialBalance,
        VatSummary;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The path families an accounting change makes stale: the books and their
/// reports.
const List<String> accountingPathFamilies = ['/accounting'];

/// After a successful write: every read under [accountingPathFamilies].
void invalidateAccounting(WidgetRef ref) =>
    ref.read(realtimeBusProvider).invalidate(accountingPathFamilies);

/// A value as a hand-written notifier: no `setState`, one value replaced
/// whole. Filters, tabs and dialog inputs live in these.
class Cell<T> extends Notifier<T> {
  Cell(this._init);

  final T Function() _init;

  @override
  T build() => _init();

  void set(T value) => state = value;

  void update(T Function(T current) change) => state = change(state);
}

/// A provider of one [Cell] that starts at [init] and goes with its page.
NotifierProvider<Cell<T>, T> cellProvider<T>(T init) =>
    NotifierProvider.autoDispose<Cell<T>, T>(() => Cell<T>(() => init));

// ── Settings and chart ─────────────────────────────────────────────────────

/// One `AttemptKeys` for the accounting writes: Save again after an answer
/// that never came reuses the same `client_ref`.
final accountingAttemptKeysProvider = Provider<AttemptKeys>(
  (ref) => AttemptKeys(),
);

/// `GET /accounting/orgs/{org_id}/settings` (getAccountingSettings): the
/// start and lock dates, how far the books are posted, the not-posted count.
final accountingSettingsProvider = FutureProvider.autoDispose
    .family<AccountingSettings, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/accounting/orgs/$orgId/settings'));
      return ref
          .watch(apiProvider)
          .accounting
          .getAccountingSettings(orgId: orgId);
    });

/// `GET /accounting/orgs/{org_id}/accounts` (listAccounts): the active chart.
final accountsProvider = FutureProvider.autoDispose
    .family<List<Account>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/accounting/orgs/$orgId/accounts'));
      return ref.watch(apiProvider).accounting.listAccounts(orgId: orgId);
    });

// ── Journal ────────────────────────────────────────────────────────────────

/// `listJournalEntries(orgId, query)`.
typedef EntriesKey = ({
  String orgId,
  String? from,
  String? to,
  SourceType? sourceType,
  EntryKind? kind,
  EntryStatus? status,
  String? branchId,
  String? q,
  int limit,
  int offset,
});

/// `GET /accounting/orgs/{org_id}/entries`: one page, newest first.
final journalEntriesProvider = FutureProvider.autoDispose
    .family<JournalEntryPage, EntriesKey>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/accounting/orgs/${k.orgId}/entries'));
      return ref
          .watch(apiProvider)
          .accounting
          .listJournalEntries(
            orgId: k.orgId,
            from: k.from,
            to: k.to,
            sourceType: k.sourceType,
            kind: k.kind,
            status: k.status,
            branchId: k.branchId,
            q: k.q,
            limit: k.limit,
            offset: k.offset,
          );
    });

/// `GET /accounting/entries/{id}`: an entry with its lines.
final journalEntryProvider = FutureProvider.autoDispose
    .family<JournalEntry, String>((ref, id) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/accounting/entries/$id'));
      return ref.watch(apiProvider).accounting.getJournalEntry(id: id);
    });

// ── Reports ────────────────────────────────────────────────────────────────

/// A report over a period: `from` and `to` are `YYYY-MM-DD`.
typedef PeriodKey = ({String orgId, String from, String to, String? branchId});

/// `GET .../reports/trial-balance` (reportTrialBalance).
final trialBalanceProvider = FutureProvider.autoDispose
    .family<TrialBalance, PeriodKey>((ref, k) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider(
          '/accounting/orgs/${k.orgId}/reports/trial-balance',
        ),
      );
      return ref
          .watch(apiProvider)
          .accounting
          .reportTrialBalance(
            orgId: k.orgId,
            from: k.from,
            to: k.to,
            branchId: k.branchId,
          );
    });

/// `reportProfitLoss(orgId, query)`: the period, an optional comparison
/// period and the by-branch split.
typedef ProfitLossKey = ({
  String orgId,
  String from,
  String to,
  String? branchId,
  String? compareFrom,
  String? compareTo,
  bool byBranch,
});

/// `GET .../reports/profit-loss`.
final profitLossProvider = FutureProvider.autoDispose
    .family<ProfitLoss, ProfitLossKey>((ref, k) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider(
          '/accounting/orgs/${k.orgId}/reports/profit-loss',
        ),
      );
      return ref
          .watch(apiProvider)
          .accounting
          .reportProfitLoss(
            orgId: k.orgId,
            from: k.from,
            to: k.to,
            branchId: k.branchId,
            compareFrom: k.compareFrom,
            compareTo: k.compareTo,
            byBranch: k.byBranch ? true : null,
          );
    });

/// `reportBalanceSheet(orgId, asOf, branchId)`.
typedef BalanceKey = ({String orgId, String asOf, String? branchId});

/// `GET .../reports/balance-sheet`.
final balanceSheetProvider = FutureProvider.autoDispose
    .family<BalanceSheet, BalanceKey>((ref, k) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider(
          '/accounting/orgs/${k.orgId}/reports/balance-sheet',
        ),
      );
      return ref
          .watch(apiProvider)
          .accounting
          .reportBalanceSheet(
            orgId: k.orgId,
            asOf: k.asOf,
            branchId: k.branchId,
          );
    });

/// `GET .../reports/vat` (reportVatSummary).
final vatSummaryProvider = FutureProvider.autoDispose
    .family<VatSummary, PeriodKey>((ref, k) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider('/accounting/orgs/${k.orgId}/reports/vat'),
      );
      return ref
          .watch(apiProvider)
          .accounting
          .reportVatSummary(
            orgId: k.orgId,
            from: k.from,
            to: k.to,
            branchId: k.branchId,
          );
    });

/// `reportGeneralLedger(orgId, accountId, from, to, branchId)`.
typedef LedgerKey = ({
  String orgId,
  String accountId,
  String from,
  String to,
  String? branchId,
});

/// `GET .../reports/general-ledger`.
final generalLedgerProvider = FutureProvider.autoDispose
    .family<GeneralLedger, LedgerKey>((ref, k) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider(
          '/accounting/orgs/${k.orgId}/reports/general-ledger',
        ),
      );
      return ref
          .watch(apiProvider)
          .accounting
          .reportGeneralLedger(
            orgId: k.orgId,
            accountId: k.accountId,
            from: k.from,
            to: k.to,
            branchId: k.branchId,
          );
    });
