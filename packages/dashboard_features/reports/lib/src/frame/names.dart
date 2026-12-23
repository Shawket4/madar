import 'package:dashboard_core/dashboard_core.dart';

/// One figure, one name, on every report (the web's `frame/names.ts`):
/// [sales] is what the orders came to after refunds; [itemSales] adds up the
/// item lines (no service, delivery or order discount), so the two never pass
/// for each other.
extension FigureNames on Translator {
  String _n(String key, String fallback) =>
      this('reports.names.$key', defaultValue: fallback);

  String get nSales => _n('sales', 'Sales');
  String get nItemSales => _n('itemSales', 'Item sales');
  String get nOrders => _n('orders', 'Orders');
  String get nAverageBill => _n('averageBill', 'Average bill');
  String get nDifference => _n('difference', 'Difference');
  String get nCounted => _n('counted', 'Counted');
  String get nExpected => _n('expected', 'Expected');
  String get nVoided => _n('voided', 'Voided');
  String get nTeller => _n('teller', 'Teller');
  String get nWaiter => _n('waiter', 'Waiter');
  String get nBranch => _n('branch', 'Branch');
  String get nItem => _n('item', 'Item');
  String get nCategory => _n('category', 'Category');
  String get nSupplier => _n('supplier', 'Supplier');
  String get nItemsSold => _n('itemsSold', 'Items sold');
  String get nAmount => _n('amount', 'Amount');
  String get nFigure => _n('figure', 'Figure');
  String get nCount => _n('count', 'Count');

  /// A tab's own words.
  String reportTab(String id, String fallback) =>
      this('reports.tabs.$id', defaultValue: fallback);
}

/// What an average bill is: the sales over the orders beside it, rounded.
int averageTicket(int sales, int orders) =>
    orders > 0 ? (sales / orders).round() : 0;
