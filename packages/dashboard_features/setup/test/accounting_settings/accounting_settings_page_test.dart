// Settings › Accounting (`/settings/accounting`, web `accounting/settings/
// accounting-settings-page.test.tsx` and `mapping-tab.test.tsx`), driven
// through the real app shell. The accounting area owns the mock data; this
// package's tests run without it.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart' show Restricted;
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_setup/src/accounting_settings/accounting_settings_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

const _settings = '/accounting/orgs/{org_id}/settings';
const _mapping = '/accounting/orgs/{org_id}/mapping';
const _accounts = '/accounting/orgs/{org_id}/accounts';

Finder _key(String k) => find.byKey(ValueKey(k));

Map<String, Object?> _books({bool setUp = true}) => {
  'org_id': SeedIds.sabahOrg,
  'set_up': setUp,
  'start_date': setUp ? '2026-01-01' : null,
  'lock_date': setUp ? '2026-03-31' : null,
  'fiscal_year_start_month': 1,
  'template': 'eg_standard',
  'entries_count': 12,
  'unposted_count': 2,
  'last_run_at': null,
  'last_error': null,
  'posted_through': '2026-09-30',
};

Map<String, Object?> _account(String id, String code, String subtype) => {
  'id': id,
  'org_id': SeedIds.sabahOrg,
  'code': code,
  'name': id,
  'name_en': id,
  'name_ar': id,
  'type': 'asset',
  'subtype': subtype,
  'is_active': true,
  'used': false,
  'balance': 0,
  'mapped_roles': <String>[],
  'parent_id': null,
  'template_key': null,
};

Map<String, Object?> _row(
  String role, {
  String? ref,
  String? account,
  String? standard,
}) => {
  'role': role,
  'ref': ref,
  'ref_label': ref ?? '',
  'account_id': account,
  'default_account_id': standard,
  'allowed': ['cash'],
  'required': true,
};

typedef _Backend = ({MockServer server, MockDb db});

_Backend _backend({bool setUp = true}) {
  final m = setupMockServer();
  m.db['orgs'].get(SeedIds.sabahOrg)['modules'] = [
    'pos',
    'dawam',
    'accounting',
  ];
  m.server
    ..on('GET', _settings, (_) => MockResponse.ok(_books(setUp: setUp)))
    ..on('PUT', _settings, (_) => MockResponse.ok(_books()))
    ..on(
      'GET',
      _mapping,
      (_) => MockResponse.ok({
        'rows': [
          _row('tender', ref: 'card', standard: 'Safe'),
          _row('till_cash'),
        ],
      }),
    )
    ..on('PUT', _mapping, (_) => MockResponse.ok({'rows': <Object>[]}))
    ..on(
      'GET',
      _accounts,
      (_) => MockResponse.ok([
        _account('Safe', '1010', 'cash'),
        _account('Tills', '1020', 'cash'),
      ]),
    );
  return m;
}

Future<DashHarness> _pump(
  WidgetTester tester,
  _Backend m, {
  String query = '',
  DashSize size = DashSize.desktop,
  String locale = 'en',
}) => pumpSetup(
  tester,
  path: '${AccountingSettingsPage.path}$query',
  size: size,
  locale: locale,
  server: m.server,
  db: m.db,
);

void main() {
  testWidgets('not set up: only the start form, and no mapping tab', (
    tester,
  ) async {
    final m = _backend(setUp: false);
    final h = await _pump(tester, m);
    expect(_key('as-not-set-up'), findsOneWidget);
    expect(_key('as-start-card'), findsOneWidget);
    expect(_key('as-poster'), findsNothing);
    expect(find.text(h.t('accounting.settings.tabMapping')), findsNothing);
    expect(tester.widget<DashButton>(_key('as-start-save')).onPressed, isNull);
  });

  testWidgets('clearing the lock sends null and nothing else', (tester) async {
    final m = _backend();
    final h = await _pump(tester, m);
    expect(saveButton, findsNothing);
    tester.widget<DashDateFormField>(_key('as-lock')).onCleared!();
    await h.settle();
    await h.tap(saveButton);
    await h.expectToast('Saved.');
    expect(m.server.callsTo(_settings, method: 'PUT').single.body, {
      'lock_date': null,
    });
  });

  testWidgets('the mapping: a changed row alone is sent; a row with no '
      'account and no default says Required', (tester) async {
    final m = _backend();
    final h = await _pump(tester, m);
    await h.tap(find.text(h.t('accounting.settings.tabMapping')));
    expect(h.location.queryParameters['tab'], 'mapping');
    expect(_key('am-required-till_cash|'), findsOneWidget);
    expect(_key('am-required-tender|card'), findsNothing);
    tester
        .widget<DashSelect<String>>(_key('am-select-till_cash|'))
        .onChanged('Tills');
    await h.settle();
    await h.tap(saveButton);
    await h.expectToast('Saved');
    final body =
        m.server.callsTo(_mapping, method: 'PUT').single.body!
            as Map<String, Object?>;
    expect(body['rows'], [
      {'role': 'till_cash', 'account_id': 'Tills'},
    ]);
  });

  testWidgets('a link from the Journal opens the row it names', (tester) async {
    final m = _backend();
    final h = await _pump(
      tester,
      m,
      query: '?tab=mapping&role=tender&ref=card',
    );
    expect(_key('am-family-payments'), findsOneWidget);
    // The other rows keep their key; the one named is marked.
    expect(_key('am-row-till_cash|'), findsOneWidget);
    expect(_key('am-row-tender|card'), findsNothing);
    await h.tap(find.text(h.t('accounting.settings.tabBooks')));
    expect(h.location.queryParameters.containsKey('role'), isFalse);
  });

  testWidgets('without accounting.settings.edit it says so', (tester) async {
    final m = _backend();
    grantOnly(m.server, const ['orders.read']);
    await _pump(tester, m);
    expect(find.byType(Restricted), findsOneWidget);
    expect(m.server.callsTo(_settings), isEmpty);
  });

  for (final (lang, size) in [
    ('en', DashSize.desktop),
    ('ar', DashSize.phone),
  ]) {
    testWidgets('pictures, ${size.name} $lang', (tester) async {
      final h = await _pump(tester, _backend(), size: size, locale: lang);
      await h.shot('books');
      await h.tap(find.text(h.t('accounting.settings.tabMapping')));
      await h.shot('mapping');
    });
  }
}
