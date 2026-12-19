/// The Transfers unit's reads and the rules the web computes in the browser
/// (`transfers-page.tsx`, `transfer-drawer.tsx`, `lib.ts` at af50aa63): the
/// list keyed by scope, direction and status, the org's transfer locations,
/// the differences report, the replenishment rows, the export walk, the steps
/// open to the viewer (madar-inventory's table, through the core), `milli` and
/// the status words and tones.
library;

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart' show DashTone;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge_dashboard/rules.dart' as rules;

import '../inv_settings/inventory_settings_page.dart'
    show inventorySettingsProvider;
import '../shared/inventory_labels.dart';
import 'transfers_rules.dart';

/// The list's key: the location it reads (or the all-branches id), the
/// direction and the status it sends (null = omitted).
/// The list's key: the location, the direction, the status and how far
/// "Load more" went (the window from the newest, `limit`).
typedef TransfersKey = ({
  String branchId,
  String? direction,
  String? status,
  int limit,
});

/// The transfers list is a "Load more" window from the newest: the endpoint
/// answers 100 rows when no limit is sent and caps `limit` at 500, so a
/// plain read silently stopped at the latest 100 transfers.
const int transfersWindow = 100;
const int transfersWindowMax = 500;

/// The differences report's key: the org and the scope's period.
typedef DifferencesKey = ({String orgId, String from, String to});

/// The replenishment read's key: the warehouse and the branch to fill.
typedef ReplenishKey = ({String warehouseId, String branchId});

/// The tabs the bar shows, in order (Release D): Requests, Being prepared,
/// In transit, Differences, Received, All; Internal charges joins under
/// `cost_plus` ([visibleTransferTabs]).
const List<String> transferBarTabs = [
  'requested',
  'draft',
  'dispatched',
  'differences',
  'received',
  'all',
];

/// Every value the remembered tab may hold (old links keep parsing:
/// `cancelled` is reached from All but stays valid).
const List<String> transferTabs = [
  'all',
  'requested',
  'draft',
  'dispatched',
  'received',
  'cancelled',
  'differences',
  'charges',
];

/// The tab bar for [sw].
/// Cancelled stays, last (decision 16b): current clients use it today.
List<String> visibleTransferTabs(TransferSwitches sw) => [
  ...transferBarTabs,
  if (sw.costPlus) 'charges',
  'cancelled',
];

/// The direction segments (INV-TRF-006; null = "Both ways").
const List<String?> transferDirections = [null, 'incoming', 'outgoing'];

/// The five statuses a transfer can be in.
const List<String> transferStatuses = [
  'requested',
  'draft',
  'dispatched',
  'received',
  'cancelled',
];

/// The status a tab sends (`all` and `differences` send none).
String? tabStatus(String tab) => transferStatuses.contains(tab) ? tab : null;

extension TransfersKeys on Scope {
  /// INV-TRF-002: the scoped location, or the all-branches id.
  TransfersKey transfersKey({
    String? direction,
    String? status,
    int limit = transfersWindow,
  }) => (
    branchId: scopeBranchId,
    direction: direction,
    status: status,
    limit: limit,
  );

  /// INV-TRF-011: the org and the scope's period; null without an org.
  DifferencesKey? get differencesKey =>
      orgId == null ? null : (orgId: orgId!, from: from, to: to);
}

/// `GET /inventory/branches/{branch_id}/transfers` (listTransfers): the
/// [TransfersKey.limit] newest (always sent, from offset 0).
final transfersProvider = FutureProvider.autoDispose
    .family<List<StockTransfer>, TransfersKey>((ref, k) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider('/inventory/branches/${k.branchId}/transfers'),
      );
      return ref
          .watch(apiProvider)
          .inventory
          .listTransfers(
            branchId: k.branchId,
            direction: k.direction,
            status: k.status,
            limit: k.limit,
            offset: 0,
          );
    });

/// `GET /inventory/orgs/{org_id}/transfer-locations` (transferLocations):
/// every live location of the org, for the other side of a transfer.
final transferLocationsProvider = FutureProvider.autoDispose
    .family<List<TransferLocation>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider('/inventory/orgs/$orgId/transfer-locations'),
      );
      // Factories only on request: an older dashboard would read one as a
      // selling branch (main decision C).
      return ref
          .watch(apiProvider)
          .inventory
          .transferLocations(orgId: orgId, includeFactories: true);
    });

/// `GET /inventory/orgs/{org_id}/transfer-differences` (transferDifferences).
final transferDifferencesProvider = FutureProvider.autoDispose
    .family<List<TransferDifferenceRow>, DifferencesKey>((ref, k) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider(
          '/inventory/orgs/${k.orgId}/transfer-differences',
        ),
      );
      return ref
          .watch(apiProvider)
          .inventory
          .transferDifferences(
            orgId: k.orgId,
            from: DateTime.parse(k.from),
            to: DateTime.parse(k.to),
          );
    });

/// `GET /inventory/warehouses/{warehouse_id}/replenishment` (replenishment).
final replenishmentProvider = FutureProvider.autoDispose
    .family<List<ReplenishmentRow>, ReplenishKey>((ref, k) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider(
          '/inventory/warehouses/${k.warehouseId}/replenishment',
        ),
      );
      return ref
          .watch(apiProvider)
          .inventory
          .replenishment(warehouseId: k.warehouseId, branchId: k.branchId);
    });

/// INV-TRF-007: the whole list for [k] (same scope, direction and status),
/// walked 500 at a time and declared as an export (`X-Madar-Export: 1`).
Future<List<StockTransfer>> fetchAllTransfers(
  ApiTransport transport,
  TransfersKey k, {
  ExportRun? run,
}) {
  final api = apiWithHeaders(transport, exportRequestHeaders);
  return fetchAllPages(
    idOf: (t) => t.id,
    run: run,
    (offset, limit) async => ExportPage(
      await api.inventory.listTransfers(
        branchId: k.branchId,
        direction: k.direction,
        status: k.status,
        limit: limit,
        offset: offset,
      ),
    ),
  );
}

// ── Steps ──────────────────────────────────────────────────────────────────

/// The steps a transfer may take; each name is the step table's action word.
/// `close` ends a part-received transfer; `resolve` settles a difference
/// (a difference's step, not a transfer's: [transferActions] never lists it).
enum TransferAction { edit, accept, decline, dispatch, receive, cancel, close }

/// The steps open to someone working at [mine] who holds the step's
/// capability AT the acting side (`can(cap, at)`), where the server checks.
/// The table is madar-inventory's (`transfer::step`) through the core, with
/// the side swap for a proposal ([stepFor]); accept needs the approver right
/// when the server says so, and `close` exists only with [partialReceive].
Set<TransferAction> transferActions(
  StockTransfer t,
  Set<String> mine,
  bool Function(String cap, String at) can, {
  bool partialReceive = false,
}) => {
  for (final a in TransferAction.values)
    if (a != TransferAction.close || partialReceive)
      if (stepFor(initiatedSide(t), t.status.value, a.name, _coreStep)
          case final step?)
        if (step.side == 'source' ? t.sourceBranchId : t.destinationBranchId
            case final at
            when mine.contains(at) &&
                can(a == TransferAction.accept ? acceptCap(t) : step.cap, at))
          a,
};

TransferStepCell? _coreStep(String status, String action) =>
    switch (rules.transferStep(status: status, action: action)) {
      final s? => (side: s.side, cap: s.cap, next: s.next),
      _ => null,
    };

/// A quantity in whole thousandths, as the server compares them
/// (`madar_inventory::milli` through the core).
int milli(num q) => rules.milli(q: q.toDouble());

/// `TRANSFER_TONES` (an unknown status is neutral).
DashTone transferTone(String status) => switch (status) {
  'requested' || 'proposed' => DashTone.info,
  'dispatched' => DashTone.accent,
  'received' => DashTone.success,
  'cancelled' => DashTone.danger,
  _ => DashTone.neutral,
};

/// `transferStatusLabel`: the status's words, an unknown one raw.
String transferStatusLabel(Translator t, String status) =>
    transferStatuses.contains(status)
    ? t('inventory.transfers.status.$status')
    : status;

/// The pill's words for [tr]: Proposed, Accepted or the status's own.
String transferPillLabel(Translator t, StockTransfer tr) =>
    switch (pillKey(tr)) {
      final k when k == 'proposed' || k == 'accepted' => t(
        'inventory.transfers.status.$k',
      ),
      final k => transferStatusLabel(t, k),
    };

/// The pill's tone for [tr].
DashTone transferPillTone(StockTransfer tr) => switch (pillKey(tr)) {
  'accepted' => DashTone.accent,
  final k => transferTone(k),
};

/// The Items cell (INV-TRF-008): one line `<name> · <qty> <unit>`, several
/// the names joined.
String lineSummary(DashFormat f, StockTransfer tr) => tr.lines.length == 1
    ? '${tr.lines.first.ingredientName} · '
          '${qtyWithUnit(f, tr.lines.first.qtySent, tr.lines.first.unit)}'
    : tr.lines.map((l) => l.ingredientName).join(', ');

/// The Date cell: received, else sent, else created.
DateTime transferWhen(StockTransfer tr) =>
    (tr.received ?? tr.dispatched ?? tr.created).at;

/// INV-TRF-015: Σ (received − sent) × unit cost over the costed lines.
double transitValue(StockTransfer tr) {
  var sum = 0.0;
  for (final l in tr.lines) {
    final cost = l.unitCost, got = l.qtyReceived;
    if (cost != null && got != null) sum += (got - l.qtySent) * cost;
  }
  return sum;
}

// ── Release D: switches and reads ──────────────────────────────────────────

/// The org's transfer switches (`GET .../settings`); the defaults are
/// today's behaviour, so a screen reading them before the answer lands acts
/// as it did.
class TransferSwitches {
  const TransferSwitches({
    this.rule = 'open',
    this.approveOver,
    this.partialReceive = false,
    this.differenceReview = false,
    this.pricing = 'cost',
    this.markupBp = 0,
    this.overdueHours = 24,
  });

  final String rule;
  final int? approveOver;
  final bool partialReceive;
  final bool differenceReview;
  final String pricing;
  final int markupBp;
  final int overdueHours;

  bool get requestAccept => rule == 'request_accept';
  bool get costPlus => pricing == 'cost_plus';
}

/// The switches read from the settings answer (null = defaults). The
/// generated names are guessed from the contract (`transfer_rule` ...).
TransferSwitches transferSwitches(OrgInventorySettings? s) => s == null
    ? const TransferSwitches()
    : TransferSwitches(
        rule: s.transferRule?.value ?? 'open',
        approveOver: s.transferApproveOver,
        partialReceive: s.transferPartialReceive == true,
        differenceReview: s.transferDifferenceReview == true,
        pricing: s.transferPricing?.value ?? 'cost',
        markupBp: s.transferMarkupBp ?? 0,
        overdueHours: s.transferOverdueHours ?? 24,
      );

/// The org's switches, from the cached settings read.
final transferSwitchesProvider = Provider.autoDispose
    .family<TransferSwitches, String>(
      (ref, orgId) =>
          transferSwitches(ref.watch(inventorySettingsProvider(orgId)).value),
    );

/// The org's switches for the signed-in org (defaults without one).
TransferSwitches watchSwitches(WidgetRef ref) {
  final orgId = ref.watch(orgIdProvider);
  return orgId == null
      ? const TransferSwitches()
      : ref.watch(transferSwitchesProvider(orgId));
}

/// `GET /inventory/orgs/{org_id}/in-transit` (inTransit).
final inTransitProvider = FutureProvider.autoDispose
    .family<InTransitReport, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/inventory/orgs/$orgId/in-transit'));
      return ref.watch(apiProvider).inventory.inTransit(orgId: orgId);
    });

/// The difference reviews' key: the org and the state (`open`, `resolved`,
/// null = all).
typedef ReviewsKey = ({String orgId, String? state});

/// `GET /inventory/orgs/{org_id}/transfer-difference-reviews`
/// (listTransferDifferenceReviews).
final differenceReviewsProvider = FutureProvider.autoDispose
    .family<List<TransferDifference>, ReviewsKey>((ref, k) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider(
          '/inventory/orgs/${k.orgId}/transfer-difference-reviews',
        ),
      );
      return ref
          .watch(apiProvider)
          .inventory
          .listTransferDifferenceReviews(orgId: k.orgId, state: k.state);
    });

/// `GET /inventory/orgs/{org_id}/internal-charges` (internalCharges): the
/// scope's period.
final internalChargesProvider = FutureProvider.autoDispose
    .family<List<InternalChargeRow>, DifferencesKey>((ref, k) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider('/inventory/orgs/${k.orgId}/internal-charges'),
      );
      return ref
          .watch(apiProvider)
          .inventory
          .internalCharges(
            orgId: k.orgId,
            from: DateTime.parse(k.from),
            to: DateTime.parse(k.to),
          );
    });
