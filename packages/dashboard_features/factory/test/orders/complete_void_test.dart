// Completing sends good / rejected / inputs and shows the preview figures;
// Void needs a note and the cap.
import 'package:dashboard_api/dashboard_api.dart' show ApiRequest;
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../caps_support.dart';
import '../support.dart';
import '../dialog_buttons.dart';

Finder byKey(String key) => find.byKey(ValueKey(key));

void main() {
  testWidgets('Complete posts good, rejected and the typed inputs', (
    tester,
  ) async {
    final h = await pumpFactory(tester);
    await h.tap(find.text('PR-14'));
    await h.tap(byKey('order-start'));
    await h.tap(byKey('order-complete'));
    await h.enterText(byKey('complete-good'), '18');
    await h.enterText(byKey('complete-scrap'), '2');
    await tester.pump(const Duration(seconds: 1));
    // The preview's figures: 18 good of 20 planned.
    expect(byKey('complete-formula'), findsOneWidget);
    await h.tap(dialogSave);
    final post = h.server.callsTo('/production/orders/{id}/complete').single;
    final body = post.body! as Map<String, Object?>;
    expect(body['good_qty'], 18);
    expect(body['scrap_qty'], 2);
    expect(body['inputs'], isNotEmpty);
    // Let the step toasts run out (DashToast keeps a 4 s timer).
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('an order a colleague started first: once refused, its page no '
      'longer offers Start', (tester) async {
    final h = await pumpFactory(tester);
    await h.tap(find.text('PR-14'));
    final id = h.location.path.split('/').last;
    await h.server.send(
      ApiRequest(method: 'POST', path: '/production/orders/$id/start'),
    );
    expect(byKey('order-start'), findsOneWidget);
    await h.tap(byKey('order-start'));
    await h.settle();
    expect(byKey('order-start'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('zero good output keeps Confirm off', (tester) async {
    final h = await pumpFactory(tester);
    await h.tap(find.text('PR-14'));
    await h.tap(byKey('order-start'));
    await h.tap(byKey('order-complete'));
    await h.enterText(byKey('complete-good'), '0');
    expect(byKey('complete-zero'), findsOneWidget);
    final confirm = tester.widget<DashButton>(dialogSave);
    expect(confirm.onPressed, isNull);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Void without the cap is not offered', (tester) async {
    final s = factoryServer();
    grantWithout(s.server, Persona.owner, {'production.orders.void'});
    final h = await pumpFactory(tester, server: s.server, db: s.db);
    await h.tap(find.text('PR-13'));
    expect(find.text('What was posted'), findsOneWidget);
    expect(find.byType(DashPageMenu), findsNothing);
  });

  testWidgets('Void needs a note', (tester) async {
    final h = await pumpFactory(tester);
    await h.tap(find.text('PR-13'));
    await h.tap(find.byType(DashPageMenu));
    await h.tap(find.text('Void'));
    final confirm = tester.widget<DashButton>(dialogSave);
    expect(confirm.onPressed, isNull);
    await h.enterText(byKey('void-note'), 'wrong batch');
    final ready = tester.widget<DashButton>(dialogSave);
    expect(ready.onPressed, isNotNull);
  });
}
