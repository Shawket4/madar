import 'package:dashboard_core/dashboard_core.dart';

/// One figure, one name, on every report (the web's `frame/names.ts`):
/// [sales] is what the orders came to after refunds; [itemSales] adds up the
/// item lines (no service, delivery or order discount), so the two never pass
/// for each other.
extension FigureNames on Translator {
  String _n(String key) => this('reports.names.$key');

  String get nSales => _n('sales');
  String get nItemSales => _n('itemSales');
  String get nOrders => _n('orders');
  String get nAverageBill => _n('averageBill');
  String get nDifference => _n('difference');
  String get nCounted => _n('counted');
  String get nExpected => _n('expected');
  String get nVoided => _n('voided');
  String get nTeller => _n('teller');
  String get nWaiter => _n('waiter');
  String get nRider => _n('rider');

  /// What the orders came to, before any refund. Never [nSales], which is
  /// after refunds.
  String get nOrderValue => _n('orderValue');
  String get nDeliveryFees => _n('deliveryFees');
  String get nBranch => _n('branch');
  String get nItem => _n('item');
  String get nCategory => _n('category');
  String get nSupplier => _n('supplier');
  String get nItemsSold => _n('itemsSold');
  String get nAmount => _n('amount');
  String get nFigure => _n('figure');
  String get nCount => _n('count');

  /// A tab's own words.
  String reportTab(String id) => this('reports.tabs.$id');
}
