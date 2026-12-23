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
    expect(featureOfPath('/menu/recipe-setup'), 'inventory');
    expect(featureOfPath('/settings/integrations'), 'online');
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
      '/offers',
      '/reports/profit',
      '/reports/stock',
      '/settings',
      '/settings/payment-methods',
      '/people',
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
      '/menu/recipe-setup',
      '/staff/attendance',
      '/rewards',
      '/rewards/programme',
    ]) {
      expect(free, isNot(contains(gone)), reason: gone);
    }
    for (final kept in [
      '/',
      '/orders',
      '/tills',
      '/customers',
      '/menu/items',
      '/offers',
      '/reports/profit',
      '/reports/sales',
      '/people',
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
      '/settings/bookings',
      '/settings/stock',
      '/settings/attendance',
      '/settings/integrations',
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
    for (final r in featureRoutes) {
      if (_free.contains(r.$2)) continue; // Free's own feature here.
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
