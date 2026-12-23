/// Another area's sheet or dialog, opened from a page that cannot depend on
/// that area's package (reports, setup and admin cannot import sell or
/// team). The app, which composes every area, wires [areaOpenersProvider] to
/// the real implementations; unwired (a package's own tests) every opener is
/// null and the caller keeps its own fallback.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The customer sheet (sell's `CustomerDetailSheet`).
class CustomerSheetOpener {
  const CustomerSheetOpener({required this.open, required this.warm});

  /// Opens [customerId]'s sheet; resolves when it closes. [readOnly]: no
  /// edit, merge, erase or loyalty actions, and choosing an order closes it
  /// first. [branchId]: the programme a balance is read under (null = the
  /// org's).
  final Future<void> Function(
    BuildContext context,
    String customerId, {
    bool readOnly,
    String? branchId,
  })
  open;

  /// Warms the sheet's first reads (intent).
  final void Function(WidgetRef ref, String customerId, {String? branchId})
  warm;
}

/// The order sheet (sell's `OrderDetailSheet`), without Void.
class OrderSheetOpener {
  const OrderSheetOpener({required this.open, required this.warm});

  final Future<void> Function(BuildContext context, String orderId) open;
  final void Function(WidgetRef ref, String orderId) warm;
}

/// Team's Add employee dialog ("Make employee" with [userId] preset).
class AddEmployeeOpener {
  const AddEmployeeOpener({required this.open, required this.warm});

  final Future<void> Function(BuildContext context, {String? userId}) open;
  final void Function(WidgetRef ref) warm;
}

/// A till's report in its side panel (the sell area's; the Tills page opens
/// the same one), from a row of Reports > Tills.
class TillReportOpener {
  const TillReportOpener({required this.open, required this.warm});

  final Future<void> Function(BuildContext context, String tillId) open;

  /// The report's read, warmed on intent.
  final void Function(WidgetRef ref, String tillId) warm;
}

/// One pay-out as the Fix dialog takes it, whichever list it is on. What the
/// person may do is the server's answer on the row.
class PayoutToFix {
  const PayoutToFix({
    required this.id,
    required this.tillId,
    required this.branchId,
    required this.amount,
    required this.note,
    required this.canFixAmount,
    required this.canFixLabels,
    this.type,
    this.itemId,
    this.itemName,
    this.edited = false,
    this.tillOpen = false,
  });

  final String id;
  final String tillId;
  final String branchId;

  /// Piastres, positive.
  final int amount;
  final String? type;
  final String? itemId;
  final String? itemName;
  final String note;
  final bool canFixAmount;
  final bool canFixLabels;
  final bool edited;

  /// Why an amount is locked: a closed till, or (on an open one) a supplier
  /// payment behind it.
  final bool tillOpen;
}

/// The Fix dialog of a pay-out (the sell area's), from the till's report and
/// from Reports > Tills > Pay-outs. It refreshes what it changed itself.
typedef PayoutFixOpener =
    Future<void> Function(BuildContext context, PayoutToFix payout);

/// The cross-area openers the app wires; null = not wired.
class AreaOpeners {
  const AreaOpeners({
    this.customerSheet,
    this.orderSheet,
    this.addEmployee,
    this.tillReport,
    this.payoutFix,
  });

  final CustomerSheetOpener? customerSheet;
  final OrderSheetOpener? orderSheet;
  final AddEmployeeOpener? addEmployee;
  final TillReportOpener? tillReport;
  final PayoutFixOpener? payoutFix;
}

/// Unwired by default; the app overrides it at boot.
final areaOpenersProvider = Provider<AreaOpeners>((_) => const AreaOpeners());
