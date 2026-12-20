// Production by Madar in the Roles unit (C1, C6): the "Works like" field
// offers Production only when the org runs the factory module, and says what
// the kind does.
import 'package:dashboard_admin/src/roles/roles_data.dart';
import 'package:dashboard_core/dashboard_core.dart' show RoleKind;
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

List<String> _options(WidgetTester tester, String key) => [
  for (final o in tester.widget<DashSelectField<String>>(field(key)).options)
    o.label,
];

void main() {
  test('creatableKindsFor offers Production only with the factory module', () {
    expect(creatableKindsFor(factory: false), creatableKinds);
    expect(creatableKindsFor(factory: true), [
      ...creatableKinds,
      RoleKind.production,
    ]);
  });

  test('kindLabel words Production in both languages', () {
    expect(kindLabel('production', 'en'), 'Production');
    expect(kindLabel('production', 'ar'), 'الإنتاج');
  });

  testWidgets('New role: Production offered with the factory module, with '
      'its hint once picked', (tester) async {
    final s = rolesServer();
    final org = s.db['orgs'].find(SeedIds.sabahOrg)!;
    s.db['orgs'].update(SeedIds.sabahOrg, {
      'modules': [...(org['modules']! as List).cast<String>(), 'factory'],
    });
    final h = await pumpRoles(tester, server: s.server, db: s.db);
    await h.tapKey(const ValueKey('roles-new'));
    expect(_options(tester, 'role-kind'), contains('Production'));
    expect(
      inSurface('Works at the factory locations and uses Production by Madar.'),
      findsNothing,
    );
    await h.tap(field('role-kind'));
    await pick(h, 'Production');
    expect(
      inSurface('Works at the factory locations and uses Production by Madar.'),
      findsOneWidget,
    );
  });
}
