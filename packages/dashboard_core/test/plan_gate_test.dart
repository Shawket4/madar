// The plan gate: a Free organisation's nav, settings panes and routes lose
// the paid features; an unknown plan hides nothing; Free keeps selling.
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_test/flutter_test.dart';

/// Free's features: the floor (tables, open tickets).
const Set<String> _free = <String>{'floor'};
const Set<String> _paid = <String>{
  'basira',
  'bookings',
  'branding',
  'dawam',
  'floor',
  'inventory',
  'kitchen',
  'loyalty',
  'online',
};

List<String> _shown(Set<String>? features) => [
  for (final l in navLeaves())
    if (leafVisible(
      l,
      Authz.platformAdmin(),
      modules: OrgModule.all,
      features: features,
    ))
      l.to,
];

void main() {
  test('a path belongs to the longest listed feature prefix', () {
    expect(featureOfPath('/inventory/counts'), 'inventory');
    expect(featureOfPath('/reports/inventory'), 'inventory');
    expect(featureOfPath('/settings/delivery-zones'), 'online');
    expect(featureOfPath('/settings/brand'), 'branding');
    expect(featureOfPath('/floor/'), 'floor');
    // On every plan.
    for (final p in [
      '/',
      '/orders',
      '/tills',
      '/customers',
      '/menu/items',
      '/menu/pricing',
      '/discounts',
      '/reports/financial',
      '/reports/operations',
      '/settings',
      '/settings/payment-methods',
      '/access/users',
    ]) {
      expect(featureOfPath(p), isNull, reason: p);
    }
  });

  test('Free loses the paid pages and keeps selling', () {
    final free = _shown(_free);
    for (final gone in [
      '/bookings',
      '/basira',
      '/inventory/today',
      '/inventory/counts',
      '/inventory/purchasing',
      '/reports/inventory',
      '/staff/team',
      '/settings/loyalty',
      '/settings/delivery',
      '/settings/brand',
      '/settings/bookings',
      '/settings/kitchen-stations',
    ]) {
      expect(free, isNot(contains(gone)), reason: gone);
    }
    for (final kept in [
      '/',
      '/orders',
      '/tills',
      '/customers',
      '/menu/items',
      '/discounts',
      '/reports/financial',
      '/reports/operations',
      '/floor',
    ]) {
      expect(free, contains(kept), reason: kept);
    }
  });

  test('a paid plan, and an unknown one, lose nothing', () {
    final everything = _shown(null);
    expect(_shown(_paid), everything);
    expect(everything, contains('/inventory/today'));
    expect(everything, contains('/floor'));
  });

  test('the settings panes follow the plan the same way', () {
    List<String> panes(Set<String>? f) => [
      for (final g in visibleSettings(
        Authz.platformAdmin(),
        OrgModule.all,
        features: f,
      ))
        for (final i in g.items) i.to,
    ];
    final free = panes(_free);
    for (final gone in [
      '/settings/brand',
      '/settings/delivery',
      '/settings/bookings',
      '/settings/loyalty',
      '/settings/kitchen-stations',
      '/settings/kitchen-routing',
    ]) {
      expect(free, isNot(contains(gone)), reason: gone);
    }
    expect(free, contains('/settings/payment-methods'));
    // Every plan opens Links & QR codes, for its "Menu (no prices)" section
    // and that menu's code.
    expect(free, contains('/settings/links-qr'));
    expect(panes(_paid), panes(null));
    // Listed once, and neither page it replaced.
    final all = panes(null);
    expect(all.where((p) => p == '/settings/links-qr'), hasLength(1));
    expect(all, isNot(contains('/settings/links')));
    expect(all, isNot(contains('/settings/qr')));
  });

  test('Links & QR codes and its old addresses are on every plan; every '
      'other gated route stays', () {
    for (final p in [
      '/settings/links-qr',
      '/settings/links',
      '/settings/qr',
      '/qr',
    ]) {
      expect(featureOfPath(p), isNull, reason: p);
      expect(planHasPath(_free, p), isTrue, reason: p);
    }
    expect(
      {for (final r in featureRoutes) r.$1: r.$2},
      {
        '/inventory': 'inventory',
        '/reports/inventory': 'inventory',
        '/menu/bases': 'inventory',
        '/menu/packaging': 'inventory',
        '/settings/loyalty': 'loyalty',
        '/reports/loyalty': 'loyalty',
        '/delivery': 'online',
        '/settings/delivery': 'online',
        '/settings/delivery-zones': 'online',
        '/settings/riders': 'online',
        '/bookings': 'bookings',
        '/settings/bookings': 'bookings',
        '/floor': 'floor',
        '/kitchen': 'kitchen',
        '/settings/kitchen-stations': 'kitchen',
        '/settings/kitchen-routing': 'kitchen',
        '/staff': 'dawam',
        '/reports/staff': 'dawam',
        '/settings/brand': 'branding',
        '/basira': 'basira',
      },
    );
    for (final r in featureRoutes) {
      if (r.$2 == 'floor') continue; // Free's own feature here.
      expect(planHasPath(_free, r.$1), isFalse, reason: r.$1);
    }
  });

  test('the plan check answers for a path, unknown meaning yes', () {
    expect(planHasPath(null, '/inventory/today'), isTrue);
    expect(planHasPath(_free, '/inventory/today'), isFalse);
    expect(planHasPath(_free, '/orders'), isTrue);
    expect(planHasPath(_paid, '/inventory/today'), isTrue);
  });

  test('Contact Madar opens WhatsApp with the message', () {
    final u = madarWhatsAppUri('Hello Madar');
    expect(u.host, 'wa.me');
    expect(u.path, '/$madarWhatsAppNumber');
    expect(u.queryParameters['text'], 'Hello Madar');
  });
}
