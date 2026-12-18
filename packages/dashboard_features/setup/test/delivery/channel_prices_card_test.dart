// Delivery settings > "Charge channel prices online" (D7, Release C.1; web
// `features/settings/channel-prices-card.test.tsx`), through the real app
// shell on the mock server: off by default, a flip sends
// `charge_channel_prices` alone, a reader sees it disabled.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../staff_pool/support.dart' show grantOnly;
import '../support.dart';
import 'support.dart';

const _org = '/orgs/{id}';

Finder get _switch => inKey('ccp-switch', find.byType(DashSwitch));

void main() {
  testWidgets('off by default, shown even with no branch picked; a flip sends '
      'charge_channel_prices alone and says so', (tester) async {
    final m = setupMockServer();
    final h = await pumpDelivery(tester, backend: m);
    expect(
      inSettings(find.text('Charge channel prices online')),
      findsOneWidget,
    );
    expect(tester.widget<DashSwitch>(_switch).value, isFalse);
    await h.tap(_switch);
    await h.expectToast('Saved');
    final patches = m.server.callsTo(_org, method: 'PATCH');
    expect(patches, hasLength(1));
    expect(patches.single.body, {'charge_channel_prices': true});
    expect(m.db['orgs'].get(SeedIds.sabahOrg)['charge_channel_prices'], isTrue);
    expect(tester.widget<DashSwitch>(_switch).value, isTrue);
  });

  testWidgets('a reader sees it disabled and sends nothing', (tester) async {
    final m = setupMockServer();
    m.db['orgs'].get(SeedIds.sabahOrg)['charge_channel_prices'] = true;
    grantOnly(m.server, const [
      'org.settings.read',
      'delivery.settings.read',
      'branches.read',
    ]);
    await pumpDelivery(tester, backend: m);
    final sw = tester.widget<DashSwitch>(_switch);
    expect(sw.value, isTrue);
    expect(sw.enabled, isFalse);
    expect(m.server.callsTo(_org, method: 'PATCH'), isEmpty);
  });

  testWidgets('its Arabic label', (tester) async {
    await pumpDelivery(tester, locale: 'ar');
    expect(find.text('تحصيل أسعار القنوات أونلاين'), findsOneWidget);
  });
}
