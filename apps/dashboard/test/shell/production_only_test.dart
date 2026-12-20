// A person whose only role is Production (C8): every page of this dashboard
// sends them to a page that points at Production by Madar; nothing else is
// reachable. Owners and everyone else are untouched.
import 'package:dashboard_api/dashboard_api.dart' show MyAuthz;
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

Authz _authz({
  List<String> kinds = const ['production'],
  bool owner = false,
  bool platform = false,
}) => Authz.from(
  MyAuthz(
    userId: 'u',
    epoch: 1,
    specVersion: 2,
    owner: owner,
    platform: platform,
    roleKinds: kinds,
    capabilities: const [],
    askManager: const [],
    limits: const {},
  ),
);

void main() {
  group('isProductionOnly (pure)', () {
    test('only production kinds, no owner, no platform', () {
      expect(isProductionOnly(_authz()), isTrue);
      expect(isProductionOnly(_authz(kinds: ['production', 'production'])), isTrue);
    });

    test('any other kind, an owner, a platform admin or nothing known is not', () {
      expect(isProductionOnly(_authz(kinds: ['production', 'teller'])), isFalse);
      expect(isProductionOnly(_authz(kinds: ['teller'])), isFalse);
      expect(isProductionOnly(_authz(kinds: [])), isFalse);
      expect(isProductionOnly(_authz(owner: true)), isFalse);
      expect(isProductionOnly(_authz(platform: true)), isFalse);
      expect(isProductionOnly(Authz.none), isFalse);
      expect(isProductionOnly(Authz.platformAdmin()), isFalse);
    });

    test('the link is the production host', () {
      expect(productionAppUrl, 'https://production.madar-pos.cloud');
    });
  });

  group('dashRedirect', () {
    String? r(String loc, {bool only = true}) => dashRedirect(
      uri: Uri.parse(loc),
      session: SessionStatus.signedIn,
      productionOnly: only,
    );

    test('every page goes to the production-only page, once there it stays', () {
      for (final p in ['/', '/orders', '/factory/today', '/access/users', '/login']) {
        expect(r(p), '/production-only', reason: p);
      }
      expect(r('/production-only'), isNull);
    });

    test('anyone else cannot sit on that page', () {
      expect(r('/production-only', only: false), '/');
      expect(r('/orders', only: false), isNull);
    });
  });

  group('in the app', () {
    testWidgets('a production-only person lands on the page from any route, '
        'and Open launches Production by Madar', (tester) async {
      final h = await pumpShell(
        tester,
        path: '/orders',
        persona: Persona.production,
      );
      await h.settle();
      expect(h.location.path, '/production-only');
      expect(text('Use Production by Madar'), findsOneWidget);
      expect(find.byType(DashSidebar), findsNothing);
      await h.tapText('Open Production by Madar');
      expect(h.openedLinks.map((u) => u.toString()), [
        'https://production.madar-pos.cloud',
      ]);
    });

    testWidgets('Sign out on that page signs out', (tester) async {
      final h = await pumpShell(tester, persona: Persona.production);
      await h.settle();
      await h.tapText('Sign out');
      await h.settle();
      expect(h.location.path, '/login');
    });

    testWidgets('an owner never sees it', (tester) async {
      final h = await pumpShell(tester, path: '/production-only');
      await h.settle();
      expect(h.location.path, '/');
    });
  });
}
