// The factory's Today page links to Production by Madar (C7), for whoever
// sees the factory pages.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

void main() {
  testWidgets('Today carries "Production by Madar", which opens its address', (
    tester,
  ) async {
    final h = await pumpFactory(tester, path: '/factory/today');
    final link = find.byKey(const ValueKey('today-production-open'));
    expect(link, findsOneWidget);
    expect(find.text('Production by Madar'), findsWidgets);
    await h.tap(link);
    expect(h.openedLinks.map((u) => u.toString()), [
      'https://production.madar-pos.cloud/',
    ]);
  });
}
