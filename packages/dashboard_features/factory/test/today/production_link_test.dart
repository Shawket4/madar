// The factory's Today page links to Production by Madar (C7), for whoever
// sees the factory pages.
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

void main() {
  testWidgets('Today carries "Production by Madar", which opens its address', (
    tester,
  ) async {
    final h = await pumpFactory(tester, path: '/factory/today');
    await h.tap(find.byType(DashPageMenu));
    await h.tap(find.text('Production by Madar').last);
    expect(h.openedLinks.map((u) => u.toString()), [
      'https://production.madar-pos.cloud/',
    ]);
  });
}
