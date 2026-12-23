/// The sell area's pieces other areas open (dashboard_core's [AreaOpeners],
/// wired by the app): a customer, by their page, and an order, by its sheet.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../customers/customers_data.dart' show warmCustomer;
import '../orders/order_sheet.dart';
import '../orders/orders_providers.dart'
    show orderCatalogProvider, orderDetailProvider;
import 'customer_link.dart';

/// Opens a customer's page. Kept for the areas that still open a "sheet"; a
/// name is a link now (`/customers/<id>`).
const CustomerSheetOpener customerSheetOpener = CustomerSheetOpener(
  open: _openCustomer,
  warm: _warmCustomer,
);

/// A loyalty screen ([readOnly] false) opens the person on their card.
Future<void> _openCustomer(
  BuildContext context,
  String customerId, {
  bool readOnly = false,
  String? branchId,
}) async => leaveSheetsFor(
  context,
  customerPath(customerId, tab: readOnly ? null : 'card'),
);

void _warmCustomer(WidgetRef ref, String customerId, {String? branchId}) =>
    warmCustomer(ref, customerId);

/// The order sheet as another area opens it, without Void: reports' staff
/// drinks and a loyalty card's ledger.
const OrderSheetOpener orderSheetOpener = OrderSheetOpener(
  open: _openOrder,
  warm: warmOrderSheet,
);

Future<void> _openOrder(BuildContext context, String orderId) =>
    showOrderSheet(context, orderId: orderId);

/// The order sheet's first reads: what an order link warms on intent.
void warmOrderSheet(WidgetRef ref, String orderId) {
  ref.warm(orderDetailProvider(orderId));
  final orgId = ref.read(orgIdProvider);
  if (orgId != null) ref.warm(orderCatalogProvider(orgId));
}
