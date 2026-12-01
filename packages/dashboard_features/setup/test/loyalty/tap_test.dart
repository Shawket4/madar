// "Tap to identify" on Settings › Loyalty: a branch's NFC stands (the web's
// `features/rewards/tap/tap-card.tsx`). The switch, each stand's name, till,
// address and printable code, a new address, remove and add; who sees it,
// and what a refusal says.
import 'dart:convert';

import 'package:dashboard_api/dashboard_api.dart' show ApiRequest, TapSettings;
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show routePrefetchesProvider;
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_setup/src/loyalty/tap_data.dart';
import 'package:dashboard_setup/src/mock/loyalty_tap_mock.dart';
import 'package:dashboard_setup/src/mock/payment_methods_mock.dart' show PmSeed;
import 'package:dashboard_setup/src/shared/qr_preview_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../brand_appearance/support.dart' show FakeClipboard;
import '../support.dart' show pumpSetup;
import 'support.dart';

const _card = ValueKey('loyalty-tap');
const _title = 'Tap to identify';
const _pickBranch = 'Pick a branch in the header to set up its tap stands.';
const _advice =
    'Write the address to a plain NFC tag with any tag-writer app, then lock '
    'the tag so nobody can rewrite it. Print the code beside it for phones '
    'without NFC.';

final String _zamalek = SeedIds.zamalek;

Finder _in(Finder f) => find.descendant(of: find.byKey(_card), matching: f);

Finder _key(String key) => find.byKey(ValueKey(key));

List<MockCall> _calls(DashHarness h, String route, String method) =>
    h.server.callsTo(route, method: method);

/// The branch's stands as the mock holds them, oldest first.
List<MockRow> _stands(MockDb db, [String? branchId]) =>
    tapStandRows(db, branchId ?? _zamalek);

/// A backend where Zamalek already has taps on, with [names] as its stands.
({MockServer server, MockDb db}) _on({
  List<String> names = const ['Counter'],
  Persona persona = Persona.owner,
  String? branchId,
}) {
  final m = loyaltyServer(persona: persona);
  seedTaps(m.db, branchId ?? _zamalek, enabled: true, stands: names);
  return m;
}

Future<DashHarness> _pump(
  WidgetTester tester, {
  ({MockServer server, MockDb db})? backend,
  Persona persona = Persona.owner,
  String? branchId,
  bool allBranches = false,
  DashSize size = DashSize.desktop,
}) => pumpLoyalty(
  tester,
  query: allBranches ? '' : atBranch(branchId ?? _zamalek),
  persona: persona,
  size: size,
  backend: backend,
);

Future<void> _pickTill(DashHarness h, String standId, String label) async {
  final select = _key('loyalty-tap-till-$standId');
  await h.tester.ensureVisible(select);
  await h.tap(
    find.descendant(of: select, matching: find.byType(DashSelectTrigger)),
  );
  await h.tap(find.text(label).hitTestable().last);
}

String _till(WidgetTester tester, String standId) => tester
    .widget<DashSelectTrigger>(
      find.descendant(
        of: _key('loyalty-tap-till-$standId'),
        matching: find.byType(DashSelectTrigger),
      ),
    )
    .label;

void main() {
  group('who and where', () {
    testWidgets('someone without loyalty.tap.manage sees no card and asks '
        'the server nothing', (tester) async {
      final m = loyaltyServer();
      grantOnly(m.server, const ['loyalty.read', 'loyalty.use']);
      final h = await _pump(tester, backend: m);
      expect(find.byKey(_card), findsNothing);
      expect(h.server.callsTo(TapRoutes.settings), isEmpty);
    });

    testWidgets('All branches: one line asking for a branch, and no read', (
      tester,
    ) async {
      final h = await _pump(tester, allBranches: true);
      expect(_in(find.text(_title)), findsOneWidget);
      expect(_in(find.text(_pickBranch)), findsOneWidget);
      expect(toggle(_title), findsNothing);
      expect(h.server.callsTo(TapRoutes.settings), isEmpty);
    });

    testWidgets('a branch manager sets up their own branch', (tester) async {
      final m = _on(persona: Persona.manager);
      final h = await _pump(tester, backend: m, persona: Persona.manager);
      expect(toggleOn(tester, _title), isTrue);
      expect(_in(find.text('Counter')), findsWidgets);
      expect(q1(h.server.callsTo(TapRoutes.settings).single), {
        'branch_id': _zamalek,
      });
    });

    testWidgets('another branch in scope shows that branch, never the last '
        "one's stands", (tester) async {
      final m = _on(names: const ['Zamalek bar']);
      final h = await _pump(tester, backend: m);
      expect(_in(find.text(_advice)), findsOneWidget);
      await h.container.read(scopeProvider.notifier).setBranch(SeedIds.maadi);
      await h.settle();
      expect(toggleOn(tester, _title), isFalse);
      expect(_in(find.text(_advice)), findsNothing);
    });
  });

  group('states', () {
    testWidgets('loading: a skeleton under the title, no switch yet', (
      tester,
    ) async {
      final m = loyaltyServer();
      final gate = m.server.hold('GET', TapRoutes.settings);
      final h = await _pump(tester, backend: m);
      expect(_in(find.text(_title)), findsOneWidget);
      expect(_in(find.byType(DashSkeleton)), findsOneWidget);
      expect(toggle(_title), findsNothing);
      gate.release();
      await h.settle();
      expect(_in(find.byType(DashSkeleton)), findsNothing);
      expect(toggle(_title), findsOneWidget);
    });

    testWidgets("a failed read: the server's words and Retry, which reads "
        'only this again', (tester) async {
      final m = loyaltyServer();
      final boom = MockResponse.error(500, 'Database error: timeout');
      m.server.fail('GET', TapRoutes.settings, boom);
      final h = await _pump(tester, backend: m);
      expect(_in(find.text(h.refusalWords(boom))), findsOneWidget);
      expect(toggle(_title), findsNothing);
      final others = h.server.callsTo(LoyaltyRoutes.settings).length;
      await h.tap(_in(find.text('Retry')));
      expect(h.server.callsTo(TapRoutes.settings), hasLength(2));
      expect(h.server.callsTo(LoyaltyRoutes.settings), hasLength(others));
      expect(toggle(_title), findsOneWidget);
    });

    testWidgets('off (the empty state): the switch and nothing under it', (
      tester,
    ) async {
      final h = await _pump(tester);
      expect(toggleOn(tester, _title), isFalse);
      expect(_in(find.text(_advice)), findsNothing);
      expect(_key('loyalty-tap-add'), findsNothing);
      // Neither the tills nor a code are asked for while it is off.
      expect(h.server.callsTo(TapRoutes.devices), isEmpty);
      expect(h.server.callsTo(TapRoutes.qr), isEmpty);
    });
  });

  group('the switch', () {
    testWidgets('on for the first time: PUT {branch_id, enabled}, and the '
        "answer's first stand shows with no second read", (tester) async {
      final m = loyaltyServer();
      final h = await _pump(tester, backend: m);
      await h.tap(toggle(_title));
      final put = _calls(h, TapRoutes.settings, 'PUT').single;
      expect(bodyOf(put), {'branch_id': _zamalek, 'enabled': true});
      expect(toggleOn(tester, _title), isTrue);
      final stand = _stands(m.db).single;
      expect(stand['name'], 'Counter');
      expect(_in(find.text(tapStandUrl(stand))), findsOneWidget);
      expect(_till(tester, stand['id']! as String), 'Every till');
      expect(_in(find.text(_advice)), findsOneWidget);
      expect(_calls(h, TapRoutes.settings, 'GET'), hasLength(1));
    });

    testWidgets('off keeps the stands on the server and hides them here; on '
        'again brings the same address back', (tester) async {
      final m = _on();
      final h = await _pump(tester, backend: m);
      final url = tapStandUrl(_stands(m.db).single);
      await h.tap(toggle(_title));
      expect(bodyOf(_calls(h, TapRoutes.settings, 'PUT').single), {
        'branch_id': _zamalek,
        'enabled': false,
      });
      expect(_in(find.text(url)), findsNothing);
      expect(_stands(m.db), hasLength(1));
      await h.tap(toggle(_title));
      expect(_in(find.text(url)), findsOneWidget);
    });

    testWidgets("a refusal says the server's words and the switch stays "
        'where it was', (tester) async {
      final m = loyaltyServer();
      final no = MockResponse.forbidden('Rewards is not part of this plan');
      m.server.fail('PUT', TapRoutes.settings, no);
      final h = await _pump(tester, backend: m);
      await h.tap(toggle(_title));
      expect(find.text(h.refusalWords(no)), findsOneWidget);
      expect(toggleOn(tester, _title), isFalse);
    });
  });

  group('a stand', () {
    testWidgets('rename: Save appears once the name changed, PATCHes the '
        'trimmed name only, and goes again', (tester) async {
      final m = _on();
      final h = await _pump(tester, backend: m);
      final id = _stands(m.db).single['id']! as String;
      expect(_key('loyalty-tap-save-$id'), findsNothing);
      await h.enterText(_key('loyalty-tap-name-$id'), '  Front counter ');
      await h.tap(_key('loyalty-tap-save-$id'));
      final patch = _calls(h, TapRoutes.stand, 'PATCH').single;
      expect(patch.path, '/loyalty/taps/stands/$id');
      expect(bodyOf(patch), {'name': 'Front counter'});
      expect(_stands(m.db).single['name'], 'Front counter');
      expect(_key('loyalty-tap-save-$id'), findsNothing);
    });

    testWidgets('an empty name is refused here: "Give the stand a name." '
        'and nothing is sent', (tester) async {
      final m = _on();
      final h = await _pump(tester, backend: m);
      final id = _stands(m.db).single['id']! as String;
      await h.enterText(_key('loyalty-tap-name-$id'), '   ');
      await h.tap(_key('loyalty-tap-save-$id'));
      expect(_in(find.text('Give the stand a name.')), findsOneWidget);
      expect(_calls(h, TapRoutes.stand, 'PATCH'), isEmpty);
    });

    testWidgets("the till picker: Every till and the branch's live POS "
        'tills only; picking one sends its id', (tester) async {
      final m = _on();
      final h = await _pump(tester, backend: m);
      final id = _stands(m.db).single['id']! as String;
      final select = _key('loyalty-tap-till-$id');
      await h.tester.ensureVisible(select);
      await h.tap(
        find.descendant(of: select, matching: find.byType(DashSelectTrigger)),
      );
      expect(find.text('T1 · Counter 1').hitTestable(), findsOneWidget);
      expect(find.text('T2 · Counter 2').hitTestable(), findsOneWidget);
      // A kitchen screen and a waiter's tablet are not tills.
      expect(find.textContaining('K1'), findsNothing);
      expect(find.textContaining('W1'), findsNothing);
      await h.tap(find.text('T2 · Counter 2').hitTestable().last);
      final t2 = PmSeed.deviceId('zamalek', 'T2');
      expect(bodyOf(_calls(h, TapRoutes.stand, 'PATCH').single), {
        'device_id': t2,
      });
      expect(_stands(m.db).single['device_id'], t2);
      expect(_till(tester, id), 'T2 · Counter 2');
      expect(q1(h.server.callsTo(TapRoutes.devices).first), {
        'branch_id': _zamalek,
      });
    });

    testWidgets('back to Every till sends device_id: null explicitly', (
      tester,
    ) async {
      final m = _on();
      final stand = _stands(m.db).single;
      stand['device_id'] = PmSeed.deviceId('zamalek', 'T1');
      final h = await _pump(tester, backend: m);
      final id = stand['id']! as String;
      expect(_till(tester, id), 'T1 · Counter 1');
      await _pickTill(h, id, 'Every till');
      final body = bodyOf(_calls(h, TapRoutes.stand, 'PATCH').single);
      expect(body.containsKey('device_id'), isTrue);
      expect(body['device_id'], isNull);
      expect(body.containsKey('name'), isFalse);
      expect(_stands(m.db).single['device_id'], isNull);
    });

    testWidgets('a stand whose till was retired says so', (tester) async {
      final m = _on(branchId: SeedIds.maadi);
      _stands(m.db, SeedIds.maadi).single['device_id'] = PmSeed.deviceId(
        'maadi',
        'T9',
      );
      final h = await _pump(tester, backend: m, branchId: SeedIds.maadi);
      final id = _stands(m.db, SeedIds.maadi).single['id']! as String;
      expect(_till(tester, id), 'A till that was retired');
      expect(
        _in(
          find.text(
            "This stand's till was retired, so it rings nothing. Pick "
            'another till.',
          ),
        ),
        findsOneWidget,
      );
      expect(h.server.unmatched, isEmpty);
    });

    testWidgets("a till the server refuses: the code's own words", (
      tester,
    ) async {
      final m = _on();
      final h = await _pump(tester, backend: m);
      final id = _stands(m.db).single['id']! as String;
      final no = MockResponse.badRequest(
        'That till is not a till of this branch',
        code: 'LOYALTY_TAP_TILL_INVALID',
      );
      m.server.fail('PATCH', TapRoutes.stand, no);
      await _pickTill(h, id, 'T1 · Counter 1');
      expect(
        find.text('That till is not a till of this branch. Pick another.'),
        findsOneWidget,
      );
      expect(_till(tester, id), 'Every till');
    });

    testWidgets('Copy link puts the address on the clipboard', (tester) async {
      final clip = FakeClipboard(tester);
      final m = _on();
      final h = await _pump(tester, backend: m);
      final stand = _stands(m.db).single;
      await h.tap(_key('loyalty-tap-copy-${stand['id']}'));
      expect(clip.text, tapStandUrl(stand));
      expect(_in(find.text('Copied')), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('Printable code: asked for only when pressed, then the '
        "stand's code opens under its name", (tester) async {
      final m = _on();
      final h = await _pump(tester, backend: m);
      final stand = _stands(m.db).single;
      expect(h.server.callsTo(TapRoutes.qr), isEmpty);
      await h.tap(_key('loyalty-tap-code-${stand['id']}'));
      final call = h.server.callsTo(TapRoutes.qr).single;
      expect(call.path, '/loyalty/taps/stands/${stand['id']}/qr');
      expect(find.byType(QrPreviewDialog), findsOneWidget);
      expect(inDialog(find.text('Tap stand: Counter')), findsOneWidget);
      expect(inDialog(find.textContaining(tapStandUrl(stand))), findsWidgets);
    });

    testWidgets('a code the server refuses: its words in a toast, no dialog', (
      tester,
    ) async {
      final m = _on();
      final h = await _pump(tester, backend: m);
      final no = MockResponse.notFound('Stand not found');
      m.server.fail('GET', TapRoutes.qr, no);
      await h.tap(_key('loyalty-tap-code-${_stands(m.db).single['id']}'));
      expect(find.text(h.refusalWords(no)), findsOneWidget);
      expect(find.byType(QrPreviewDialog), findsNothing);
    });

    testWidgets('New address asks first, saying the printed tag stops '
        'working; Cancel sends nothing', (tester) async {
      final m = _on();
      final h = await _pump(tester, backend: m);
      final stand = _stands(m.db).single;
      final before = tapStandUrl(stand);
      await h.tap(_key('loyalty-tap-renew-${stand['id']}'));
      expect(
        inDialog(find.text('Give “Counter” a new address?')),
        findsOneWidget,
      );
      expect(
        inDialog(
          find.text(
            'The printed tag and code for this stand stop working at once. '
            'You will need to write the tag again and print the new code.',
          ),
        ),
        findsOneWidget,
      );
      await h.tap(inDialog(find.text('Cancel')));
      expect(_calls(h, TapRoutes.renew, 'POST'), isEmpty);

      await h.tap(_key('loyalty-tap-renew-${stand['id']}'));
      await h.tap(inDialog(find.text('New address')));
      expect(
        _calls(h, TapRoutes.renew, 'POST').single.path,
        '/loyalty/taps/stands/${stand['id']}/new-url',
      );
      final after = tapStandUrl(_stands(m.db).single);
      expect(after, isNot(before));
      expect(_in(find.text(after)), findsOneWidget);
      expect(_in(find.text(before)), findsNothing);
    });

    testWidgets('Remove asks first with the same warning, then the stand '
        'goes', (tester) async {
      final m = _on(names: const ['Counter', 'Terrace']);
      final h = await _pump(tester, backend: m);
      final terrace = _stands(m.db).last;
      await h.tap(_key('loyalty-tap-remove-${terrace['id']}'));
      expect(inDialog(find.text('Remove “Terrace”?')), findsOneWidget);
      expect(
        inDialog(
          find.text(
            'The printed tag and code for this stand stop working at once.',
          ),
        ),
        findsOneWidget,
      );
      await h.tap(inDialog(find.text('Remove')));
      expect(
        _calls(h, TapRoutes.stand, 'DELETE').single.path,
        '/loyalty/taps/stands/${terrace['id']}',
      );
      expect(_stands(m.db).map((s) => s['name']), ['Counter']);
      expect(_key('loyalty-tap-stand-${terrace['id']}'), findsNothing);
    });
  });

  group('add a stand', () {
    testWidgets('a name is all it needs: POST {branch_id, name}, the new '
        'stand shows and the field empties', (tester) async {
      final m = _on();
      final h = await _pump(tester, backend: m);
      await h.enterText(_key('loyalty-tap-new'), ' Second counter ');
      await h.tap(_key('loyalty-tap-add'));
      expect(bodyOf(_calls(h, TapRoutes.stands, 'POST').single), {
        'branch_id': _zamalek,
        'name': 'Second counter',
      });
      final added = _stands(m.db).last;
      expect(added['name'], 'Second counter');
      expect(added['device_id'], isNull);
      expect(_key('loyalty-tap-stand-${added['id']}'), findsOneWidget);
      expect(
        tester
            .widget<EditableText>(inputOf(_key('loyalty-tap-new')))
            .controller
            .text,
        isEmpty,
      );
    });

    testWidgets('no name: "Give the stand a name." and nothing is sent', (
      tester,
    ) async {
      final h = await _pump(tester, backend: _on());
      await h.tap(_key('loyalty-tap-add'));
      expect(_in(find.text('Give the stand a name.')), findsOneWidget);
      expect(_calls(h, TapRoutes.stands, 'POST'), isEmpty);
    });

    testWidgets("the server's limit is said in its words", (tester) async {
      final m = _on(names: [for (var i = 1; i <= 20; i++) 'Stand $i']);
      final h = await _pump(tester, backend: m);
      await h.enterText(_key('loyalty-tap-new'), 'One too many');
      await h.tap(_key('loyalty-tap-add'));
      expect(
        find.text(
          h.refusalWords(
            MockResponse.conflict('A branch has at most 20 stands'),
          ),
        ),
        findsOneWidget,
      );
      expect(_stands(m.db), hasLength(20));
    });
  });

  group('prefetch', () {
    Future<DashHarness> elsewhere(
      WidgetTester tester,
      ({MockServer server, MockDb db}) m, {
      String? branchId,
    }) => pumpSetup(
      tester,
      path:
          '/settings/payment-methods'
          '${branchId == null ? '' : atBranch(branchId)}',
      server: m.server,
      db: m.db,
    );

    void prefetch(DashHarness h) =>
        h.container.read(routePrefetchesProvider)[loyaltyPath]!(
          DashPrefetcher(h.container),
          h.container.read(currentScopeProvider),
        );

    testWidgets("the route warms the branch's tap settings with the card's "
        'own key; the page then asks nothing more, and never a code', (
      tester,
    ) async {
      final m = _on();
      final h = await elsewhere(tester, m, branchId: _zamalek);
      expect(h.server.callsTo(TapRoutes.settings), isEmpty);
      prefetch(h);
      await h.settle();
      expect(q1(h.server.callsTo(TapRoutes.settings).single), {
        'branch_id': _zamalek,
      });
      await h.go('$loyaltyPath${atBranch(_zamalek)}');
      expect(toggleOn(tester, _title), isTrue);
      expect(h.server.callsTo(TapRoutes.settings), hasLength(1));
      expect(h.server.callsTo(TapRoutes.qr), isEmpty);
    });

    testWidgets('it warms nothing of it without the capability, or in All '
        'branches', (tester) async {
      final m = loyaltyServer();
      grantOnly(m.server, const ['loyalty.read', 'loyalty.use']);
      final h = await elsewhere(tester, m, branchId: _zamalek);
      prefetch(h);
      await h.settle();
      expect(h.server.callsTo(TapRoutes.settings), isEmpty);
    });

    testWidgets('All branches: nothing to warm', (tester) async {
      final h = await elsewhere(tester, loyaltyServer());
      prefetch(h);
      await h.settle();
      expect(h.server.callsTo(TapRoutes.settings), isEmpty);
    });
  });

  group('layouts', () {
    for (final size in [DashSize.phone, DashSize.desktop]) {
      testWidgets('${size.name}: a stand lays out with every control', (
        tester,
      ) async {
        final m = _on(names: const ['Counter', 'Terrace']);
        await _pump(tester, backend: m, size: size);
        final id = _stands(m.db).first['id']! as String;
        for (final part in [
          'name',
          'till',
          'copy',
          'code',
          'renew',
          'remove',
        ]) {
          expect(_key('loyalty-tap-$part-$id'), findsOneWidget);
        }
        // Side by side from 760, stacked on a phone.
        final name = tester.getTopLeft(_key('loyalty-tap-name-$id'));
        final till = tester.getTopLeft(_key('loyalty-tap-till-$id'));
        if (size == DashSize.phone) {
          expect(till.dy, greaterThan(name.dy));
        } else {
          expect(till.dy, moreOrLessEquals(name.dy, epsilon: 1));
        }
        expect(tester.takeException(), isNull);
      });
    }
  });

  test('tillOptions: live POS installs only, named by code and label', () {
    final options = tillOptions(PmSeed.devices);
    expect(
      options.where((o) => o.id == PmSeed.deviceId('zamalek', 'T1')).single,
      (id: PmSeed.deviceId('zamalek', 'T1'), label: 'T1 · Counter 1'),
    );
    expect(
      options.any((o) => o.id == PmSeed.deviceId('maadi', 'T9')),
      isFalse,
      reason: 'retired',
    );
    expect(
      options.any((o) => o.id == PmSeed.deviceId('zamalek', 'K1')),
      isFalse,
      reason: 'not a till',
    );
  });

  test('the mock answers a settings read as TapSettings decodes it', () async {
    final m = _on(names: const ['Counter', 'Terrace']);
    final answer = await m.server.send(
      ApiRequest(
        method: 'GET',
        path: TapRoutes.settings,
        query: {
          'branch_id': [_zamalek],
        },
      ),
    );
    final settings = TapSettings.fromJson(
      (jsonDecode(utf8.decode(answer.bodyBytes)) as Map)
          .cast<String, Object?>(),
    );
    expect(settings.enabled, isTrue);
    expect(settings.stands.map((s) => s.name), ['Counter', 'Terrace']);
    expect(
      settings.stands.first.url,
      startsWith('https://loyalty.madar-pos.cloud/api/public/loyalty/tap/'),
    );
  });
}
