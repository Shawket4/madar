// The generated capability registry and navigation against the web's own
// source, plus the web's nav tests (modules-nav, settings-nav, customers/nav)
// translated.
import 'dart:convert';
import 'dart:io';

import 'package:dashboard_api/dashboard_api.dart' show MyAuthz;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';

/// The web repo: MADAR_DASHBOARD_DIR, else the owner's checkout. The tools
/// get it as `--web` so they read the same one.
final _webRoot =
    Platform.environment['MADAR_DASHBOARD_DIR'] ??
    '/Users/shawket/Desktop/Madar/MadarDashboard';
final _worktree = Directory.current.parent.parent.path;

Authz _holding(
  List<String> caps, {
  bool owner = false,
  List<String>? roleKinds,
}) => Authz.from(
  MyAuthz(
    userId: 'u',
    epoch: 0,
    specVersion: 0,
    owner: owner,
    platform: false,
    roleKinds: roleKinds ?? const [],
    capabilities: caps,
    askManager: const [],
    limits: const {},
  ),
);

final _everyone = Authz.platformAdmin();

List<String> _shown(List<String>? modules) => [
  for (final l in navLeaves())
    if (leafVisible(l, _everyone, modules: modules)) l.to,
];

NavLeaf _leaf(String to) => navLeaves().firstWhere((l) => l.to == to);

/// The tabs of [to] this person may open; null when the page does not show.
List<String>? _see(
  String to,
  List<String> caps, {
  List<String> modules = const ['pos', 'dawam'],
  Set<String>? features,
}) {
  final k = _holding(caps);
  final l = _leaf(to);
  return leafVisible(l, k, modules: modules, features: features)
      ? [
          for (final t in openTabs(
            l.tabs,
            k,
            modules: modules,
            features: features,
          ))
            t.value,
        ]
      : null;
}

void main() {
  group('capabilities', () {
    test('Cap matches the web capabilities.ts, name for name', () {
      final f = File('$_webRoot/src/generated/capabilities.ts');
      if (!f.existsSync()) {
        markTestSkipped('web repo not on this machine');
        return;
      }
      final ts = f.readAsStringSync();
      final block = ts.substring(
        ts.indexOf('export const Cap = {'),
        ts.indexOf('} as const;'),
      );
      final web = {
        for (final m in RegExp(
          r'^\s+(\w+): "([^"]+)" as Capability,',
          multiLine: true,
        ).allMatches(block))
          m.group(1)!: m.group(2)!,
      };
      expect(Cap.byName, web);
      expect(Cap.all, web.values.toList());
      expect(
        capabilitySpecHash,
        RegExp(r'SPEC_HASH = "([^"]+)"').firstMatch(ts)!.group(1),
      );
      final metaCount = RegExp(
        r'^  \{ id: \d+, key: "',
        multiLine: true,
      ).allMatches(ts).length;
      expect(capabilityRegistry, hasLength(metaCount));
    });

    test('the generated file is current (gen_dashboard_caps.py --check)', () {
      if (!Directory(_webRoot).existsSync()) {
        markTestSkipped('web repo not on this machine');
        return;
      }
      final r = Process.runSync('python3', [
        '$_worktree/tool/gen_dashboard_caps.py',
        '--check',
        '--web',
        _webRoot,
      ]);
      expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
    });

    test('registry rows carry the web metadata', () {
      final first = capabilityRegistry.first;
      expect(first.key, Cap.platformOrgsCreate);
      expect(first.tier, 'legacy');
      expect(first.label('ar'), 'إنشاء المؤسسات (المنصة)');
      expect(capabilityGroups.map((g) => g.key), contains('hr'));
      expect(roleKindLabels['org_admin']!.en, 'Owner');
      // pos and dawam first; Release D adds factory (and later modules).
      expect(OrgModule.all.take(2), ['pos', 'dawam']);
      expect(OrgModule.all, contains(OrgModule.factory));
      for (final c in capabilityRegistry) {
        expect(capabilityTiers, contains(c.tier));
        expect(capabilityRisks, contains(c.risk));
      }
    });

    test('defaultsFor: the role registry defaults, legacy excluded', () {
      final m = defaultsFor('branch_manager', 'u1')!;
      expect(m.userId, 'u1');
      expect(m.owner, isFalse);
      expect(m.capabilities, contains(Cap.ordersRead));
      expect(m.capabilities, isNot(contains(Cap.platformOrgsCreate)));
      expect(defaultsFor('org_admin')!.owner, isTrue);
      expect(defaultsFor(null), isNull);
    });
  });

  group('ADM-APP-022: Authz (use-authz.test.ts)', () {
    MyAuthz me(List<String> caps, {List<String>? everywhere}) => MyAuthz(
      userId: 'u',
      epoch: 0,
      specVersion: 0,
      owner: false,
      platform: false,
      roleKinds: const [],
      capabilities: caps,
      askManager: const ['orders.void'],
      limits: const {},
      everywhere: everywhere,
    );

    test('canEverywhere is what the server lists as held at every branch', () {
      final k = Authz.from(me(['hr.staff.create'], everywhere: []));
      expect(k.can('hr.staff.create'), isTrue);
      expect(k.canEverywhere('hr.staff.create'), isFalse);
      expect(
        Authz.from(
          me(['hr.staff.create'], everywhere: ['hr.staff.create']),
        ).canEverywhere('hr.staff.create'),
        isTrue,
      );
    });

    test('falls back to the plain check without the list', () {
      expect(
        Authz.from(me(['hr.staff.create'])).canEverywhere('hr.staff.create'),
        isTrue,
      );
      expect(Authz.from(me([])).canEverywhere('hr.staff.create'), isFalse);
    });

    test('platform holds everything; nothing known holds nothing', () {
      expect(_everyone.canEverywhere('hr.staff.delete'), isTrue);
      expect(_everyone.can('anything'), isTrue);
      expect(_everyone.owner, isTrue);
      expect(Authz.none.ready, isFalse);
      expect(Authz.none.can(Cap.ordersRead), isFalse);
      expect(Authz.none.canAny(const []), isFalse);
    });

    test('canAsk: not held, but asking a manager is allowed', () {
      final k = Authz.from(me([Cap.ordersRead]));
      expect(k.canAsk('orders.void'), isTrue);
      expect(k.canAsk(Cap.ordersRead), isFalse);
      expect(k.canAny([Cap.tillRead, Cap.ordersRead]), isTrue);
    });
  });

  group('navigation parity', () {
    Map<String, Object?>? web;
    setUpAll(() {
      if (!Directory(_webRoot).existsSync()) return;
      final r = Process.runSync('node', [
        '$_worktree/tool/gen_dashboard_nav.mjs',
        '--json',
        '--web',
        _webRoot,
      ]);
      if (r.exitCode != 0) {
        fail('gen_dashboard_nav.mjs --json failed: ${r.stderr}');
      }
      web = json.decode(r.stdout as String) as Map<String, Object?>;
    });

    test('ADM-APP-032: the sidebar is the web NAV, entry for entry', () {
      if (web == null) return markTestSkipped('web repo not on this machine');
      final icons = (web!['icons']! as Map).cast<String, String>();
      final groups = (web!['nav']! as List).cast<Map<String, Object?>>();
      expect(dashNav, hasLength(groups.length));
      void gateMatches(NavGate ours, Map<String, Object?> w, Object? why) {
        expect(ours.caps, w['caps'], reason: '$why');
        expect(ours.module, w['module'], reason: '$why');
        expect(ours.feature, w['feature'], reason: '$why');
      }

      void tabsMatch(List<NavTab> ours, Map<String, Object?> w) {
        final tabs = ((w['tabs'] ?? const <Object?>[]) as List)
            .cast<Map<String, Object?>>();
        expect(ours.map((t) => t.value), tabs.map((t) => t['value']));
        for (var i = 0; i < tabs.length; i++) {
          expect(ours[i].labelKey, tabs[i]['labelKey']);
          expect(ours[i].fallback, tabs[i]['fallback']);
          gateMatches(ours[i], tabs[i], '${w['to']}?tab=${ours[i].value}');
        }
      }

      for (var g = 0; g < groups.length; g++) {
        final wg = groups[g];
        expect(dashNav[g].labelKey, wg['labelKey']);
        expect(dashNav[g].fallback, wg['fallback']);
        expect(dashNav[g].bare, wg['bare'] ?? false);
        final entries = (wg['entries']! as List).cast<Map<String, Object?>>();
        expect(
          dashNav[g].entries.map((l) => l.to),
          entries.map((l) => l['to']),
        );
        for (var e = 0; e < entries.length; e++) {
          final ours = dashNav[g].entries[e];
          final w = entries[e];
          expect(ours.labelKey, w['labelKey']);
          expect(ours.fallback, w['fallback']);
          gateMatches(ours, w, ours.to);
          tabsMatch(ours.tabs, w);
          expect(ours.everyday, w['everyday'] ?? false, reason: ours.to);
          expect(ours.words?.key, (w['words'] as Map?)?['key']);
          expect(ours.add?.to, (w['add'] as Map?)?['to']);
          expect(ours.site, w['site']);
          expect(ours.superAdminOnly, w['superAdminOnly'] ?? false);
          expect(ours.setup, w['setup'] ?? false);
          expect(ours.icon, icons[w['icon']]);
        }
      }
      final panes = [
        for (final g
            in (web!['settings']! as List).cast<Map<String, Object?>>())
          ...(g['items']! as List).cast<Map<String, Object?>>(),
      ];
      final ours = settingsNav.expand((g) => g.items).toList();
      expect(ours.map((p) => p.to), panes.map((p) => p['to']));
      for (var i = 0; i < panes.length; i++) {
        gateMatches(ours[i], panes[i], ours[i].to);
        tabsMatch(ours[i].tabs, panes[i]);
        expect(ours[i].allCaps, panes[i]['allCaps']);
      }
    });

    test('settings sub-nav is the web SETTINGS_NAV', () {
      if (web == null) return markTestSkipped('web repo not on this machine');
      final groups = (web!['settings']! as List).cast<Map<String, Object?>>();
      expect(settingsNav, hasLength(groups.length));
      for (var g = 0; g < groups.length; g++) {
        final items = (groups[g]['items']! as List)
            .cast<Map<String, Object?>>();
        expect(settingsNav[g].labelKey, groups[g]['labelKey']);
        expect(settingsNav[g].items, hasLength(items.length));
        for (var i = 0; i < items.length; i++) {
          final o = settingsNav[g].items[i];
          final w = items[i];
          expect(o.labelKey, w['labelKey']);
          expect(o.descKey, w['descKey']);
          expect(o.desc, w['desc']);
          expect(o.superAdminOnly, w['superAdminOnly'] ?? false);
          expect(o.freeOnly, w['freeOnly'] ?? false);
        }
      }
    });

    test('ADM-APP-077: module and feature routes are the web\'s', () {
      if (web == null) return markTestSkipped('web repo not on this machine');
      List<(String, String)> rows(String key) => [
        for (final r in (web![key]! as List).cast<List<Object?>>())
          (r[0]! as String, r[1]! as String),
      ];
      expect(moduleRoutes, rows('moduleRoutes'));
      expect(featureRoutes, rows('featureRoutes'));
    });

    test('ADM-APP-091..115: every old address of the web, with its cases', () {
      if (web == null) return markTestSkipped('web repo not on this machine');
      final wr = (web!['redirects']! as List).cast<Map<String, Object?>>();
      expect(legacyRedirects, hasLength(73));
      for (var i = 0; i < wr.length; i++) {
        final (o, w) = (legacyRedirects[i], wr[i]);
        final why = '${w['from']}';
        expect(o.from, w['from']);
        expect(o.target.to, w['to'], reason: why);
        expect(o.target.set, w['set'], reason: why);
        expect(o.target.noBranch?.to, w['without'], reason: why);
        expect(o.query.name, w['query'], reason: why);
        expect(o.keys, w['keys'], reason: why);
        expect(o.drop, w['drop'], reason: why);
        final cases = (w['cases']! as List).cast<Map<String, Object?>>();
        expect(o.cases.map((c) => c.when), cases.map((c) => c['when']));
        expect(o.cases.map((c) => c.target.to), cases.map((c) => c['to']));
        expect(o.cases.map((c) => c.target.set), cases.map((c) => c['set']));
      }
    });

    test('the generated file is current (gen_dashboard_nav.mjs --check)', () {
      if (web == null) return markTestSkipped('web repo not on this machine');
      final r = Process.runSync('node', [
        '$_worktree/tool/gen_dashboard_nav.mjs',
        '--check',
        '--web',
        _webRoot,
      ]);
      expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
    });

    test('every nav icon is a MadarIcon the design system draws', () {
      final names = {...madarIconCatalog.keys, ...madarIconGlyphs.keys};
      for (final l in navLeaves()) {
        expect(names, contains(l.icon), reason: l.to);
      }
      for (final g in settingsNav) {
        for (final i in g.items) {
          expect(names, contains(i.icon), reason: i.to);
        }
      }
      expect(names, contains(languageIcon));
    });
  });

  group('the sidebar (nav-plan.test.ts)', () {
    List<String> shown(List<String> caps, List<String> modules) => [
      for (final l in navLeaves())
        if (leafVisible(l, _holding(caps), modules: modules)) l.to,
    ];
    final everyCap = [for (final l in navLeaves()) ...?l.caps];

    test('the groups in the approved order; every page once', () {
      final seen = [
        for (final g in dashNav)
          if ([
                for (final l in g.entries)
                  if (leafVisible(
                    l,
                    _holding(everyCap),
                    modules: const ['pos', 'dawam'],
                  ))
                    l.fallback,
              ]
              case final pages when pages.isNotEmpty)
            (g.fallback, pages.join(', ')),
      ];
      expect(seen, [
        ('Home', 'Home'),
        ('Sell', 'Orders, Floor, Bookings, Tills, Customers'),
        (
          'Menu',
          'Items, Choices & add-ons, Pricing & availability, Offers, '
              'Recipe setup',
        ),
        (
          'Stock',
          'Today, Ingredients, Purchasing, Stock counts, Waste, Transfers',
        ),
        ('Staff', 'Attendance, Requests, Schedule, Payroll'),
        (
          'Reports',
          'Sales, Profit, Tills, Stock & purchasing, People, Tax & audit, '
              'Ask Basira',
        ),
        // The Rewards pages this app has, and the way to the rest.
        (
          'Rewards',
          'Overview, Members, Programme, Automations, Rewards by Madar',
        ),
        ('Shop', 'People, Branches, Settings, Shop health'),
      ]);
      final to = navLeaves().map((l) => l.to).toList();
      expect(to.toSet(), hasLength(to.length));
    });

    test('payables, accounting and the factory add their pages', () {
      final every = shown(everyCap, OrgModule.all);
      expect(
        every.indexOf('/inventory/payables'),
        every.indexOf('/inventory/purchasing') + 1,
      );
      expect(every.where((p) => p.startsWith('/accounting')), hasLength(4));
      expect(every.where((p) => p.startsWith('/factory')), hasLength(4));
      expect(
        shown(everyCap, ['pos', 'dawam']),
        isNot(contains('/inventory/payables')),
      );
    });

    test('what folds under "N more"', () {
      expect(
        {
          for (final g in dashNav)
            if (foldGroup(g.entries).folded case final f when f.isNotEmpty)
              g.fallback: f.map((l) => l.to).toList(),
        },
        {
          'Sell': ['/floor', '/bookings'],
          'Menu': ['/menu/pricing', '/menu/recipe-setup'],
          'Stock': [
            '/inventory/payables',
            '/inventory/waste',
            '/inventory/transfers',
          ],
          'Factory': ['/factory/products', '/factory/reports'],
          'Accounting': ['/accounting/statements', '/accounting/accounts'],
          'Reports': [
            '/reports/stock',
            '/reports/people',
            '/reports/legal',
            '/basira',
          ],
        },
      );
      // The unfinished set-up checklist is never behind the button.
      final staff = dashNav.firstWhere((g) => g.fallback == 'Staff');
      expect(foldGroup(staff.entries).rows.first.to, '/staff/setup');
    });

    test('a page they may not open never counts: one left over is shown, in '
        'its own place; nothing everyday folds nothing', () {
      final who = _holding([
        'orders.read', 'till.read', 'floor.layout.read', //
        'inventory.waste.read', 'inventory.transfers.read',
      ]);
      List<NavLeaf> of(String group) => [
        for (final l in dashNav.firstWhere((g) => g.fallback == group).entries)
          if (leafVisible(l, who, modules: const ['pos'])) l,
      ];
      expect(foldGroup(of('Sell')).folded, isEmpty);
      expect(foldGroup(of('Sell')).rows.map((l) => l.to), [
        '/orders',
        '/floor',
        '/tills',
      ]);
      expect(foldGroup(of('Stock')).folded, isEmpty);
    });

    test('a page opens for whoever may open one of its tabs, and lists only '
        'those', () {
      expect(_see('/offers', ['discounts.read']), ['discounts']);
      expect(_see('/offers', ['orders.read']), isNull);
      expect(_see('/reports/people', ['hr.attendance.read']), ['attendance']);
      // The right without the module opens nothing.
      expect(
        _see('/reports/people', ['hr.attendance.read'], modules: ['pos']),
        isNull,
      );
      expect(_see('/people', ['hr.staff.read'], modules: ['pos']), isNull);
      // Two ways in (the till, or payables), one tab.
      for (final modules in [
        ['pos', 'payables'],
        ['payables'],
      ]) {
        expect(
          _see('/reports/stock', ['purchasing.orders.read'], modules: modules),
          ['purchases'],
        );
      }
      expect(_see('/staff/requests', ['hr.leave.read']), ['history']);
      expect(_see('/staff/requests', ['hr.attendance.edit']), ['waiting']);
      // The plan, tab by tab: staff drinks are on every plan.
      expect(
        _see('/reports/stock', [
          'inventory.read',
          'orders.staff_drink.record',
        ], features: const {}),
        ['staffDrinks'],
      );
    });

    test('"Add a person" has two ways in', () {
      final people = _leaf('/people');
      const pos = ['pos'];
      expect(
        canAdd(people, _holding(['staff.users.create']), modules: pos),
        isTrue,
      );
      expect(
        canAdd(people, _holding(['hr.staff.create']), modules: pos),
        isFalse,
      );
      expect(
        canAdd(people, _holding(['hr.staff.create']), modules: ['dawam']),
        isTrue,
      );
      expect(canAdd(people, _holding([]), modules: pos), isFalse);
      expect(canAdd(_leaf('/orders'), _everyone), isFalse);
    });

    test('every page, tab and pane has a word in both languages, and English '
        'says what the code says', () {
      Map<String, String> table(String lang) =>
          parseStringTable(File('assets/i18n/$lang.json').readAsStringSync());
      final (en, ar) = (table('en'), table('ar'));
      final named = <(String, String)>{
        for (final g in dashNav) (g.labelKey, g.fallback),
        for (final l in navLeaves()) ...[
          (l.labelKey, l.fallback),
          if (l.words case final w?) (w.key, w.fallback),
          if (l.add case final a?) (a.labelKey, a.fallback),
          for (final t in l.tabs) (t.labelKey, t.fallback),
        ],
        for (final g in settingsNav) ...[
          (g.labelKey, g.fallback),
          for (final p in g.items) ...[
            (p.labelKey, p.fallback),
            for (final t in p.tabs) (t.labelKey, t.fallback),
          ],
        ],
      };
      for (final (key, fallback) in named) {
        expect(ar[key], isNotEmpty, reason: key);
        expect(en[key], isNotEmpty, reason: key);
        if (key.startsWith('nav.')) expect(en[key], fallback, reason: key);
      }
    });
  });

  group('nav by module', () {
    test('a Dawam-only org sees Dawam, people, branches and settings', () {
      final to = _shown(['dawam']);
      expect(
        to,
        containsAll([
          '/staff/attendance', '/staff/requests', '/staff/schedule', //
          '/staff/payroll', '/reports/people', '/reports/legal',
          '/people', '/branches', '/settings',
        ]),
      );
      for (final p in [
        '/', '/orders', '/tills', '/menu/items', '/offers', //
        '/inventory/today', '/reports/sales', '/rewards', '/setup',
      ]) {
        expect(to, isNot(contains(p)));
      }
    });

    test('a POS-only org sees no Dawam pages', () {
      final to = _shown(['pos']);
      expect(to, containsAll(['/orders', '/reports/people', '/people']));
      expect(to.where((p) => p.startsWith('/staff')), isEmpty);
    });

    test('an unknown module list hides nothing', () {
      expect(_shown(null).length, _shown(OrgModule.all).length);
    });

    test('the module of an address, detail pages and panes included', () {
      for (final (path, module) in const [
        ('/staff/attendance', 'dawam'),
        ('/staff/anything', 'dawam'),
        ('/settings/attendance', 'dawam'),
        ('/orders/', 'pos'),
        ('/menu/items/abc', 'pos'),
        ('/offers/combos/c1', 'pos'),
        ('/inventory/today', 'pos'),
        ('/rewards/programme', 'pos'),
        ('/inventory/payables', 'payables'),
        ('/factory/orders/abc', 'factory'),
        ('/accounting/journal', 'accounting'),
        ('/settings/accounting', 'accounting'),
      ]) {
        expect(moduleOfPath(path), module, reason: path);
      }
      for (final p in [
        '/', '/branches', '/branches/b1', '/settings', '/people/p1', //
        '/reports/legal', '/reports/people', '/reports/stock', '/orgs',
        '/settings/stock',
      ]) {
        expect(moduleOfPath(p), isNull, reason: p);
      }
    });

    test('Customers follows customers.view, never a role', () {
      final c = _leaf('/customers');
      expect(
        leafVisible(
          c,
          _holding(
            ['customers.create', 'loyalty.read'],
            roleKinds: ['org_admin'],
          ),
        ),
        isFalse,
      );
      expect(leafVisible(c, _holding(['customers.view'])), isTrue);
    });

    test('Set-up shows only while the checklist is unfinished', () {
      final s = _leaf('/staff/setup');
      final k = _holding([Cap.hrRulesEdit]);
      expect(leafVisible(s, k, modules: ['dawam']), isFalse);
      expect(
        leafVisible(s, k, modules: ['dawam'], setupIncomplete: true),
        isTrue,
      );
      expect(
        leafVisible(s, _holding([]), modules: ['dawam'], setupIncomplete: true),
        isFalse,
      );
    });

    test('Organizations is platform-only', () {
      expect(leafVisible(_leaf('/orgs'), _holding(Cap.all)), isFalse);
      expect(leafVisible(_leaf('/orgs'), _everyone), isTrue);
    });

    test("a page's own rights, by address: none for Home, for a page of many "
        "modules, or for Madar's own", () {
      expect(pageCaps('/tills/'), ['till.read']);
      expect(pageCaps('/settings/payment-methods'), ['payment_methods.edit']);
      for (final p in ['/', '/people', '/settings/stock', '/orgs', '/nope']) {
        expect(pageCaps(p), isEmpty, reason: p);
      }
    });
  });

  group('visibleSettings (settings-nav.test.ts)', () {
    final owner = _holding(
      [
        'bookings.edit', 'delivery.settings.edit', 'payment_methods.edit', //
        'org.settings.read', 'org.settings.edit', 'integrations.read',
        'inventory.adjust', 'purchasing.bills.post', 'hr.rules.edit',
      ],
      owner: true,
      roleKinds: ['org_admin'],
    );
    List<String> paths(
      List<String> modules, {
      Authz? who,
      Set<String>? features,
      String? plan,
    }) => [
      for (final g in visibleSettings(
        who ?? owner,
        modules,
        features: features,
        plan: plan,
      ))
        for (final i in g.items) i.to,
    ];

    test("a Dawam-only org keeps only what isn't the till's", () {
      expect(paths(['dawam']), ['/settings', '/settings/attendance']);
    });

    test('a POS org sees its panes', () {
      expect(paths(['pos']), [
        '/settings', '/settings/brand', '/settings/bookings', //
        '/settings/links-qr', '/settings/payment-methods',
        '/settings/till-rules', '/settings/stock', '/settings/integrations',
      ]);
    });

    test('Stock and suppliers opens on the tabs this shop and person have', () {
      final pane = settingsNav
          .expand((g) => g.items)
          .firstWhere((p) => p.to == '/settings/stock');
      List<String> tabs(List<String> caps, List<String> modules) => [
        for (final t in openTabs(pane.tabs, _holding(caps), modules: modules))
          t.value,
      ];
      expect(tabs(['org.settings.edit'], ['pos']), ['counts']);
      expect(tabs(['org.settings.edit'], ['pos', 'payables']), [
        'counts',
        'purchasing',
      ]);
      expect(tabs(['purchasing.bills.post'], ['payables']), ['terms']);
      expect(
        paths(['pos'], who: _holding(['purchasing.bills.post'])),
        isNot(contains('/settings/stock')),
      );
    });

    test('what belongs to one branch, to Offers or to Rewards has no pane', () {
      final all = settingsNav.expand((g) => g.items).map((i) => i.to);
      for (final p in [
        '/settings/delivery', '/settings/delivery-zones', '/settings/combos', //
        '/settings/kitchen-stations', '/settings/kitchen-routing',
        '/settings/staff-pool', '/settings/loyalty', '/settings/who-serving',
      ]) {
        expect(all, isNot(contains(p)));
      }
    });

    test('nothing module-tagged shows until the modules are known', () {
      expect(paths([]), ['/settings']);
    });

    test('every pane is refused by URL by the same module and feature', () {
      for (final i in settingsNav.expand((g) => g.items)) {
        expect(moduleOfPath(i.to), i.module, reason: i.to);
        expect(featureOfPath(i.to), i.feature, reason: i.to);
      }
    });

    test('Free keeps what a till needs', () {
      expect(paths(['pos', 'dawam'], features: const {'floor'}), [
        '/settings', '/settings/links-qr', '/settings/payment-methods', //
        '/settings/till-rules',
      ]);
    });

    test('Plan is a Free shop\'s alone', () {
      expect(
        paths(['pos'], features: const {'floor'}, plan: 'free'),
        contains('/settings/plan'),
      );
      for (final plan in ['paid', null]) {
        expect(paths(['pos'], plan: plan), isNot(contains('/settings/plan')));
      }
      expect(paths(['dawam'], plan: 'free'), isNot(contains('/settings/plan')));
    });

    test('WhatsApp is platform-only', () {
      expect(
        paths(OrgModule.all, who: _everyone),
        contains('/settings/whatsapp'),
      );
      expect(paths(OrgModule.all), isNot(contains('/settings/whatsapp')));
    });

    test('CUST-B8: the booking rules pane needs EVERY one of its allCaps', () {
      bool shows(List<String> held) =>
          paths(['pos'], who: _holding(held)).contains('/settings/bookings');
      expect(shows(['bookings.edit']), isFalse, reason: 'a teller or waiter');
      expect(shows(['delivery.settings.edit']), isFalse);
      expect(shows(['bookings.edit', 'delivery.settings.edit']), isTrue);
    });
  });

  group('old addresses (old-addresses.test.ts)', () {
    const scope =
        'branchId=b1&preset=custom&from=2026-11-30T22%3A00%3A00.000Z'
        '&to=2026-12-05T21%3A59%3A59.999Z';

    /// Old address -> page and tab, whatever the branch and dates.
    const moved = <(String, String, String?)>[
      ('/order-flow', '/orders', 'progress'),
      ('/shifts', '/tills', null),
      ('/menu/combined', '/menu/items', 'categories'),
      ('/menu/combos', '/offers', 'combos'),
      ('/menu/combos/c1', '/offers/combos/c1', null),
      ('/menu/deals', '/offers', 'deals'),
      ('/menu/deals?edit=d1', '/offers/deals/d1', null),
      ('/discounts', '/offers', 'discounts'),
      ('/settings/combos', '/offers', 'combos'),
      ('/settings/staff-pool', '/offers', 'staff-drinks'),
      ('/menu/bases', '/menu/recipe-setup', 'bases'),
      ('/menu/packaging', '/menu/recipe-setup', 'packaging'),
      ('/inventory/settings', '/settings/stock', 'counts'),
      ('/settings/purchasing', '/settings/stock', 'purchasing'),
      ('/settings/purchasing?tab=terms', '/settings/stock', 'terms'),
      ('/factory/plan', '/factory/orders', 'plan'),
      ('/rewards/members/m1', '/customers/m1', 'card'),
      ('/staff/team', '/staff/attendance', 'now'),
      ('/staff/approvals', '/staff/requests', 'waiting'),
      ('/staff/shifts', '/staff/schedule', 'shifts'),
      ('/staff/employees', '/people', 'everyone'),
      ('/staff/rules', '/settings/attendance', null),
      ('/staff/reports', '/reports/people', 'attendance'),
      ('/staff/reports?tab=payroll', '/reports/people', 'payroll'),
      ('/reports/staff', '/reports/people', 'attendance'),
      ('/reports/operations', '/reports/sales', 'overview'),
      ('/reports/operations?tab=items', '/reports/sales', 'items'),
      ('/reports/operations?tab=waiters', '/reports/people', 'waiters'),
      ('/reports/operations?tab=tellers', '/reports/people', 'tellers'),
      ('/reports/operations?tab=nope', '/reports/sales', 'overview'),
      ('/reports/operations/tables', '/reports/sales', 'tables'),
      ('/reports/operations/profitability', '/reports/profit', 'profitability'),
      ('/analytics', '/reports/sales', 'overview'),
      ('/insights/tables', '/reports/sales', 'tables'),
      ('/insights/inventory-reports', '/reports/stock', 'consumption'),
      ('/reports/financial', '/reports/profit', 'profitability'),
      ('/reports/financial?ptab=repricing', '/reports/profit', 'repricing'),
      ('/reports/financial?tab=valuation', '/reports/profit', 'valuation'),
      ('/reports/financial?tab=channel', '/reports/sales', 'channels'),
      ('/reports/financial?tab=supplierSpend', '/reports/stock', 'purchases'),
      ('/reports/inventory?tab=poLeadTime', '/reports/stock', 'suppliers'),
      ('/reports/inventory?tab=lowStock', '/inventory/today', null),
      ('/reports/purchasing', '/reports/stock', 'purchases'),
      ('/reports/purchasing?tab=ppv', '/reports/stock', 'differences'),
      ('/reports/bundles', '/reports/sales', 'combos'),
      ('/reports/order-flow', '/reports/sales', 'speed'),
      ('/reports/payouts', '/reports/tills', 'payouts'),
      ('/reports/staff-pool', '/reports/stock', 'staffDrinks'),
      ('/reports/loyalty', '/rewards', null),
      ('/settings/loyalty', '/rewards/programme', 'programme'),
      ('/settings/loyalty?tab=overview', '/rewards', null),
      ('/settings/loyalty?tab=members', '/rewards/members', null),
      ('/access', '/people', 'everyone'),
      ('/access/users', '/people', 'everyone'),
      ('/access/users?edit=new', '/people/new', null),
      ('/access/users?edit=u1', '/people/u1', null),
      ('/access/users?access=u1', '/people/u1', 'access'),
      ('/users?branches=u1', '/people/u1', 'access'),
      ('/access/roles', '/people', 'roles'),
      ('/permissions', '/people', 'roles'),
      ('/permissions?user=u9', '/people/u9', 'access'),
      ('/access/review', '/people', 'review'),
      ('/devices', '/branches/b1', 'devices'),
      ('/branch-setup', '/branches/b1', 'kitchen'),
      ('/settings/kitchen-stations', '/branches/b1', 'kitchen'),
      ('/kitchen/routing', '/branches/b1', 'kitchen'),
      ('/settings/delivery', '/branches/b1', 'delivery'),
      ('/delivery', '/branches/b1', 'delivery'),
      ('/settings/delivery-zones', '/branches/b1', 'delivery'),
      ('/settings/who-serving', '/settings/till-rules', null),
      ('/settings/printing', '/settings/till-rules', null),
      ('/settings/tills', '/settings/till-rules', null),
      ('/settings/links', '/settings/links-qr', 'links'),
      ('/settings/qr', '/settings/links-qr', 'codes'),
      ('/qr', '/settings/links-qr', 'codes'),
    ];

    test('each lands on the page and the tab that replaced it, with the '
        'branch and the dates it came with', () {
      final given = Uri.splitQueryString(scope);
      for (final (old, page, tab) in moved) {
        final to = resolveLegacyRedirect(
          Uri.parse('$old${old.contains('?') ? '&' : '?'}$scope'),
        );
        expect(to?.path, page, reason: old);
        final q = {...to!.queryParameters};
        expect(q.remove('tab'), tab, reason: old);
        expect(q, given, reason: old);
      }
    });

    test("a page about the top bar's branch: the picked one, or the list", () {
      Uri? to(String old, [String? branch]) =>
          resolveLegacyRedirect(Uri.parse(old), branchId: branch);
      expect(to('/devices', 'b2'), Uri.parse('/branches/b2?tab=devices'));
      expect(to('/devices'), Uri.parse('/branches?tab=devices'));
      // A link's own branch wins.
      expect(to('/devices?branchId=b1', 'b2')?.path, '/branches/b1');
      expect(
        to('/devices?view=clients', 'b2'),
        Uri.parse('/branches/b2?tab=devices&versions=true&old=true'),
      );
      expect(
        to('/devices?view=clients&all=true'),
        Uri.parse('/branches?versions=true'),
      );
    });

    test('a page still answering its old address keeps it; a live page is '
        'left alone; no redirect lands on another', () {
      expect(
        resolveLegacyRedirect(Uri.parse('/discounts'), kept: {'/discounts'}),
        isNull,
      );
      expect(resolveLegacyRedirect(Uri.parse('/orders')), isNull);
      for (final r in legacyRedirects) {
        for (final to in [r.target, ...r.cases.map((c) => c.target)]) {
          expect(resolveLegacyRedirect(Uri.parse(to.to)), isNull);
        }
      }
    });
  });
}
