/// Madar POS — FFI bridge to madar-core via flutter_rust_bridge.
///
/// Consumers get: the `MadarCore` lifecycle wrapper, the generated
/// `MadarBridge` handle (every core method), the DTO types, and the sealed
/// unions (AppRoute, MadarError, VaultCommand, RealtimeMessage, AlertCommand).
/// The generated internals (`src/generated/frb_generated*.dart`) stay private.
library;

export 'src/core.dart';
export 'src/edition.dart';
export 'src/failure.dart';
export 'src/generated/api/approvals.dart';
export 'src/generated/api/bookings.dart';
export 'src/generated/api/bridge.dart';
export 'src/generated/api/cart.dart';
export 'src/generated/api/cash_spot.dart';
export 'src/generated/api/catalog.dart';
export 'src/generated/api/customers.dart';
export 'src/generated/api/delivery.dart';
export 'src/generated/api/device.dart';
export 'src/generated/api/diag.dart';
export 'src/generated/api/drawer.dart';
export 'src/generated/api/error.dart';
export 'src/generated/api/floor.dart';
export 'src/generated/api/giveback.dart';
export 'src/generated/api/kds.dart';
export 'src/generated/api/loyalty.dart';
export 'src/generated/api/metrics.dart';
export 'src/generated/api/order_flow.dart';
export 'src/generated/api/orders.dart';
export 'src/generated/api/phone_order.dart';
export 'src/generated/api/plan.dart';
export 'src/generated/api/printing.dart';
export 'src/generated/api/realtime.dart';
export 'src/generated/api/riders.dart';
export 'src/generated/api/routes.dart';
export 'src/generated/api/staff_pool.dart';
export 'src/generated/api/sync.dart';
export 'src/generated/api/taps.dart';
export 'src/generated/api/tickets.dart';
export 'src/generated/api/till.dart';
export 'src/generated/api/till_review.dart';
export 'src/generated/api/types.dart';
export 'src/generated/api/updates.dart';
export 'src/generated/api/usb_printer.dart';
export 'src/generated/api/vault.dart';
export 'src/generated/api/waste.dart';
export 'src/tr_check.dart';
export 'src/ui_text.dart';
