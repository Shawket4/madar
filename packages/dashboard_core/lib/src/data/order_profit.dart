/// What an order's profit is measured on: the server's analytics measure
/// (`profit` / `margin_pct`, MadarRust analytics/schema.rs).
///
/// Net revenue is the total less the tax (the state's) and the delivery fee
/// (the courier's); the service charge stays in; a tip was never in the
/// total. Profit is the net revenue less the cost of goods, and its share is
/// of the net revenue. Every "Gross profit" the dashboard shows takes it from
/// here (FDASH-W2-7, the web's WEB-13; `apps/dashboard/test/
/// gross_profit_test.dart` holds them to it).
library;

/// The total less the tax and the delivery fee.
int orderNetRevenue({
  required int total,
  required int tax,
  required int deliveryFee,
}) => total - tax - deliveryFee;
