// Every Settings pane in pictures: desktop English and phone Arabic, on a
// screen tall enough for the whole form. PNGs only with FDASH_SHOTS set.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'stock_rules/support.dart';
import 'support.dart';

final _panes = {
  'appearance': '/settings',
  'brand': '/settings/brand',
  'links': '/settings/links-qr?tab=links',
  'menu': '/settings/links-qr?tab=menu',
  'codes': '/settings/links-qr?tab=codes',
  'bookings': '/settings/bookings?branchId=${SeedIds.zamalek}',
  'payments': '/settings/payment-methods',
  'payments-branch': '/settings/payment-methods?tab=availability',
  'till-rules': '/settings/till-rules',
  'integrations': '/settings/integrations',
  'whatsapp': '/settings/whatsapp',
  'stock-counts': '/settings/stock?tab=counts',
  'stock-purchasing': '/settings/stock?tab=purchasing',
  'stock-terms': '/settings/stock?tab=terms',
  'books': '/settings/accounting',
  'mapping': '/settings/accounting?tab=mapping',
};

void main() {
  for (final MapEntry(key: name, value: path) in _panes.entries) {
    for (final (lang, size, screen) in [
      ('en', DashSize.desktop, const Size(1440, 2600)),
      ('ar', DashSize.phone, const Size(390, 3200)),
    ]) {
      testWidgets('$name, ${size.name} $lang', (tester) async {
        // Every module on, and the reads the stock area answers.
        final b = stockBackend();
        final h = await pumpSetup(
          tester,
          path: path,
          size: size,
          locale: lang,
          server: b.server,
          db: b.db,
        );
        tester.view.physicalSize = screen * DashSize.pixelRatio;
        await h.settle();
        expect(tester.takeException(), isNull);
        await h.shot('panes/$name');
      });
    }
  }
}
