/// Release D, transfers v2: the rules the dashboard mirrors in Dart (no FRB
/// change; the server is the judge, the UI only decides what to offer) and
/// the small pure helpers the screens share: the step table with the side
/// swap, the status pill, the Requests grouping, ages and open quantities.
///
/// Pure Dart: nothing here reads a provider, the core or a widget, so every
/// function is unit-tested directly (`test/transfers/transfers_rules_test`).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        StockTransfer,
        StockTransferLine,
        TransferDifference,
        TransferReceipt;

/// One cell of the step table: who acts, with which capability, and the
/// status it leads to.
typedef TransferStepCell = ({String side, String cap, String next});

/// The step table of madar-inventory (`transfer::step`): today's table, as
/// the core answers it. The default argument of [stepFor] is the core.
typedef BaseStep = TransferStepCell? Function(String status, String action);

const String capCreate = 'inventory.transfers.create';
const String capEdit = 'inventory.transfers.edit';
const String capApprove = 'inventory.transfers.approve';

/// The four actions of a `requested` transfer that swap sides with the side
/// that started it.
const Set<String> _swapped = {'edit', 'cancel', 'accept', 'decline'};

/// `madar_inventory::step_for`: [initiated] is the side that started the
/// transfer ('source' or 'destination'). In `requested`, edit and cancel
/// belong to the side that started it, accept and decline to the other
/// side; every other cell is [base]'s. With `initiated == 'destination'`
/// the answer is [base]'s for every cell (today's behaviour).
/// New cells: `(dispatched, close)` at the destination (`.edit`) and
/// `(received, resolve)` at the source (`.approve`).
TransferStepCell? stepFor(
  String initiated,
  String status,
  String action,
  BaseStep base,
) {
  if (action == 'close') {
    return status == 'dispatched'
        ? (side: 'destination', cap: capEdit, next: 'received')
        : null;
  }
  if (action == 'resolve') {
    return status == 'received'
        ? (side: 'source', cap: capApprove, next: 'received')
        : null;
  }
  final cell = base(status, action);
  if (cell == null) return null;
  if (status == 'requested' &&
      initiated == 'source' &&
      _swapped.contains(action)) {
    return (
      side: cell.side == 'source' ? 'destination' : 'source',
      cap: cell.cap,
      next: cell.next,
    );
  }
  return cell;
}

/// The side that started [t] ('source' | 'destination'); an old server's
/// answer without it is a request from the destination.
String initiatedSide(StockTransfer t) =>
    // The generated field is a `Side`; guessed non-null with a default.
    t.initiatedBy?.value ?? 'destination';

/// A proposal: an offer from the sender, waiting for the receiver.
bool isProposal(StockTransfer t) =>
    t.status.value == 'requested' && initiatedSide(t) == 'source';

/// The location that must answer a `requested` transfer: the side that did
/// NOT start it.
String acceptingBranchId(StockTransfer t) => initiatedSide(t) == 'source'
    ? t.destinationBranchId
    : t.sourceBranchId;

/// The location that started [t].
String startingBranchId(StockTransfer t) => initiatedSide(t) == 'source'
    ? t.sourceBranchId
    : t.destinationBranchId;

/// `lines_fixed(rule, status)`: under `request_accept` a draft's lines are
/// fixed (its note is all that can change).
bool linesFixed(String rule, String status) =>
    rule == 'request_accept' && status == 'draft';

/// Accepting needs the approver right instead of `.create` when the server
/// says so (`approval_needed`).
String acceptCap(StockTransfer t) =>
    t.approvalNeeded == true ? capApprove : capCreate;

/// The pill's key under `inventory.transfers.status.`: Proposed for an
/// offer, Accepted for an accepted draft, else the status itself.
String pillKey(StockTransfer t) {
  final s = t.status.value;
  if (s == 'requested' && initiatedSide(t) == 'source') return 'proposed';
  if (s == 'draft' && t.accepted != null) return 'accepted';
  return s;
}

/// The receipts on [t] (an old server sends none). The generated field is
/// guessed as a list with a default; `??` keeps either shape compiling.
List<TransferReceipt> receiptsOf(StockTransfer t) => t.receipts ?? const [];

/// The differences on [t].
List<TransferDifference> differencesOf(StockTransfer t) =>
    t.differences ?? const [];

/// A transfer in transit that has had a receipt: "Part received".
bool isPartReceived(StockTransfer t) =>
    t.status.value == 'dispatched' && receiptsOf(t).isNotEmpty;

/// The Requests tab's two groups: rows waiting for a place [mine] works at
/// (the accepting side) and rows waiting for the other side.
({List<StockTransfer> waiting, List<StockTransfer> other}) groupRequests(
  List<StockTransfer> rows,
  Set<String> mine,
) {
  final waiting = <StockTransfer>[], other = <StockTransfer>[];
  for (final t in rows) {
    if (t.status.value != 'requested') continue;
    (mine.contains(acceptingBranchId(t)) ? waiting : other).add(t);
  }
  return (waiting: waiting, other: other);
}

/// A key and its arguments, worded by the caller's translator.
typedef SayKey = String Function(String key, Map<String, String> args);

/// The age as (hours, minutes); hours are 0 under an hour.
(int, int) ageParts(int minutes) {
  final m = minutes < 0 ? 0 : minutes;
  return (m ~/ 60, m % 60);
}

/// "40 m", "1 h 0 m", "26 h 30 m" (Arabic: "40 د", "1 س 00 د"), worded
/// through [say] with the keys `inventory.transfers.ageM` / `ageHM`. `m` is
/// the minutes as they are, `mm` zero-padded to two digits.
String ageText(int minutes, SayKey say) {
  final (h, m) = ageParts(minutes);
  return h == 0
      ? say('inventory.transfers.ageM', {'m': '$m'})
      : say('inventory.transfers.ageHM', {
          'h': '$h',
          'm': '$m',
          'mm': m.toString().padLeft(2, '0'),
        });
}

int _milli(num q) => (q * 1000).round();

/// What is still on the way on a line: sent minus received so far, never
/// below zero, in whole thousandths.
double openQty(StockTransferLine l) {
  final open = _milli(l.qtySent) - _milli(l.qtyReceived ?? 0);
  return open <= 0 ? 0 : open / 1000;
}

/// What a line was asked for: the frozen request, else what it carries.
double askedQty(StockTransferLine l) => l.qtyRequested ?? l.qtySent;

/// "Quantities fixed at 12 and 48" list: the asked quantities, joined.
List<double> fixedQuantities(StockTransfer t) => [
  for (final l in t.lines) askedQty(l),
];

/// A signed quantity: "−1", "+2" (a true minus sign, as the visuals).
String signedQty(num q, String Function(num) fmt) =>
    q < 0 ? '−${fmt(-q)}' : (q > 0 ? '+${fmt(q)}' : fmt(q));

/// Locations sort Factories, Warehouses, Branches (a factory is a stock
/// location like a warehouse; an unknown kind sorts with the branches).
int kindRank(String kind) => switch (kind) {
  'factory' => 0,
  'warehouse' => 1,
  _ => 2,
};

/// The group key under `inventory.transfers.group.` for a location kind.
String kindGroup(String kind) => switch (kind) {
  'factory' => 'factories',
  'warehouse' => 'warehouses',
  _ => 'branches',
};

/// A stock location that does not sell: anything but a branch.
bool isStockLocation(String kind) => kind != 'branch';

/// "12", "12 and 48", "12, 48 and 6": [and] is the localized word.
String joinAnd(List<String> items, String and) => items.length < 2
    ? items.join()
    : '${items.sublist(0, items.length - 1).join(', ')} $and ${items.last}';
