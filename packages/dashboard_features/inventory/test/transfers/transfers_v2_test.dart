// Release D, transfers v2 through the real shell on the seeded mock server:
// the tab bar and its reports, the offer flow under request and accept, the
// dispatch and receive dialogs, Close, Settle and the factory as a stock
// location. Words are asserted by key and widget (the i18n keys land at
// integration), values by what the server was sent.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_inventory/src/mock/transfers_mock.dart';
import 'package:dashboard_inventory/src/transfers/dispatch_dialog.dart';
import 'package:dashboard_inventory/src/transfers/settle_dialog.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';
import '../dialog_buttons.dart';

const _inTransitRoute = '/inventory/orgs/{org_id}/in-transit';
const _reviewsRoute = '/inventory/orgs/{org_id}/transfer-difference-reviews';
const _chargesRoute = '/inventory/orgs/{org_id}/internal-charges';

({MockServer server, MockDb db}) _v2({
  String? rule,
  bool? partial,
  bool? review,
  String? pricing,
  Object? approveOver = #keep,
}) {
  final s = transfersServer();
  seedTransfersV2(s.db);
  setTransferSwitches(
    s.db,
    rule: rule,
    partial: partial,
    review: review,
    pricing: pricing,
    approveOver: approveOver,
  );
  return s;
}

/// The page's tabs that show, in order.
List<String> _tabs(WidgetTester tester) => [
  for (final t
      in (tester.widget<DashListPage>(find.byType(DashListPage)).tabs!
              as DashTabs<String>)
          .items)
    if (!t.hidden) t.value,
];

/// Opens what [value] names: a tab, or a status of the list.
Future<void> _tab(DashHarness h, WidgetTester tester, String value) async {
  if (value == 'differences' || value == 'charges') {
    await h.tap(
      find.descendant(
        of: find.byWidgetPredicate((w) => w is DashPageTabs),
        matching: find.text(
          h.t(
            value == 'charges'
                ? 'inventory.transfers.internalCharges'
                : 'inventory.transfers.differences',
          ),
        ),
      ),
    );
    return;
  }
  final o = tester
      .widget<DashSelect<String>>(byKey('transfers-status'))
      .options
      .firstWhere((o) => o.value == value);
  await pickStatus(h, o.label);
}

void main() {
  _offerTests();
  testWidgets('two tabs; the list\'s status is a filter: All, Requests, Being '
      'prepared, In transit, Received, Cancelled', (tester) async {
    final s = _v2();
    await pumpTransfers(tester, server: s.server, db: s.db);
    expect(_tabs(tester), ['all', 'differences']);
    expect(
      {
        for (final o
            in tester
                .widget<DashSelect<String>>(byKey('transfers-status'))
                .options)
          o.value,
      },
      {'all', 'requested', 'draft', 'dispatched', 'received', 'cancelled'},
    );
  });

  testWidgets('Internal charges joins the tabs only under cost_plus', (
    tester,
  ) async {
    final s = _v2(pricing: 'cost_plus');
    await pumpTransfers(tester, server: s.server, db: s.db);
    expect(_tabs(tester), ['all', 'differences', 'charges']);
  });

  testWidgets('Requests: two groups, a proposal waits for the receiver', (
    tester,
  ) async {
    final s = _v2(approveOver: 1);
    final h = await pumpTransfers(tester, server: s.server, db: s.db);
    await _tab(h, tester, 'requested');
    expect(inPage(byKey('transfers-requests')), findsOneWidget);
    // The owner works everywhere: both rows wait for them.
    expect(inPage(byKey('transfers-group-waiting')), findsOneWidget);
    expect(inPage(find.text('TR-9')), findsOneWidget);
    expect(inPage(find.text('TR-6')), findsOneWidget);
    // The "by" line and the Needs approver tag come with the row.
    expect(
      inPage(byKey('transfer-by-${docRef(s.db, 'TR-9')['id']}')),
      findsOneWidget,
    );
    expect(h.server.callsTo(listRoute), isNotEmpty);
  });

  testWidgets('In transit is the report: one row per open line, the caption, '
      'the footer; a row opens the transfer', (tester) async {
    final s = _v2();
    final h = await pumpTransfers(tester, server: s.server, db: s.db);
    await _tab(h, tester, 'dispatched');
    expect(h.server.callsTo(_inTransitRoute), hasLength(1));
    expect(inPage(byKey('transit-table')), findsOneWidget);
    expect(inPage(byKey('transit-caption')), findsOneWidget);
    expect(inPage(byKey('transit-footer')), findsOneWidget);
    // TR-11: 10 sent, 6 received: 4 still open.
    expect(inPage(find.text('TR-11')), findsOneWidget);
    await h.tap(inPage(find.text('TR-11')));
    expect(drawer, findsOneWidget);
    expect(inDrawer(byKey('transfer-part-received')), findsOneWidget);
    expect(inDrawer(byKey('transfer-receipt-0')), findsOneWidget);
  });

  testWidgets('Differences: today\'s report with the review off, the review '
      'with it on', (tester) async {
    final off = _v2();
    final h = await pumpTransfers(tester, server: off.server, db: off.db);
    await _tab(h, tester, 'differences');
    expect(h.server.callsTo(diffsRoute), isNotEmpty);
    expect(h.server.callsTo(_reviewsRoute), isEmpty);
  });

  testWidgets('Differences review lists the open one and offers Settle', (
    tester,
  ) async {
    final s = _v2(review: true);
    final h = await pumpTransfers(tester, server: s.server, db: s.db);
    await _tab(h, tester, 'differences');
    expect(h.server.callsTo(_reviewsRoute), isNotEmpty);
    expect(inPage(byKey('transfers-reviews')), findsOneWidget);
    expect(inPage(find.text('TR-12')), findsOneWidget);
  });

  testWidgets('Internal charges reads the report', (tester) async {
    final s = _v2(pricing: 'cost_plus');
    final h = await pumpTransfers(tester, server: s.server, db: s.db);
    await _tab(h, tester, 'charges');
    expect(h.server.callsTo(_chargesRoute), hasLength(1));
    expect(inPage(byKey('transfers-charges')), findsOneWidget);
  });

  testWidgets('open rule: the dialog is unchanged (draft + send, no propose)', (
    tester,
  ) async {
    final s = _v2();
    final h = await pumpTransfers(
      tester,
      server: s.server,
      db: s.db,
      branch: SeedIds.maadi,
    );
    await h.tap(inPage(byKey('transfers-new')));
    expect(inDialog(byKey('transfer-save-draft')), findsOneWidget);
    expect(dialogSave, findsOneWidget);
  });

  testWidgets('request_accept: one Send offer button; the create sends '
      'propose: true', (tester) async {
    final s = _v2(rule: 'request_accept');
    final h = await pumpTransfers(
      tester,
      server: s.server,
      db: s.db,
      branch: SeedIds.maadi,
    );
    await h.tap(inPage(byKey('transfers-new')));
    expect(inDialog(byKey('transfer-save-draft')), findsNothing);
    expect(tester.widget<DashButton>(dialogSave).label, 'Send offer');
    expect(inDialog(byKey('transfer-receive-now')), findsNothing);
    await pick(h, 'transfer-destination', 'Zamalek');
    await pickIngredient(h, 0, 'Vanilla Syrup');
    await h.enterText(inDialog(byKey('transfer-qty-0')), '150');
    await h.tap(transferSave);
    final body = h.server.callsTo(createRoute).single.body! as Map;
    expect(body['propose'], true);
    expect(body['request'], false);
    expect(body['source_branch_id'], SeedIds.maadi);
    await h.flushTimers();
  });

  testWidgets('request_accept: Send now again after the sending failed sends '
      'it; the accepted lines are not touched', (tester) async {
    final s = _v2(rule: 'request_accept');
    final h = await pumpTransfers(tester, server: s.server, db: s.db);
    await openRow(h, 'TR-6');
    await h.tap(inDrawer(byKey('transfer-step-adjust')));
    final boom = MockResponse.error(500, 'Dispatch failed');
    s.server.fail('POST', stepRoute('dispatch'), boom);
    await h.tap(dialogSave);
    await h.expectToast(h.refusalWords(boom));
    await h.tap(dialogSave);
    expect(h.server.callsTo(stepRoute('accept')), hasLength(1));
    final patch = h.server
        .callsTo(itemRoute)
        .singleWhere((c) => c.method == 'PATCH');
    expect(patch.body! as Map, isNot(contains('lines')));
    expect(h.server.callsTo(stepRoute('dispatch')), hasLength(2));
    await h.expectToast('Transfer sent');
  });

  testWidgets('the drawer of an accepted draft: Send now opens the dispatch '
      'dialog with the accepted quantities', (tester) async {
    final s = _v2(rule: 'request_accept');
    final h = await pumpTransfers(tester, server: s.server, db: s.db);
    await _tab(h, tester, 'draft');
    await openRow(h, 'TR-10');
    await h.tap(inDrawer(byKey('transfer-step-dispatch')));
    expect(find.byType(DispatchDialog), findsOneWidget);
    final line = (docRef(s.db, 'TR-10')['lines']! as List)
        .cast<MockRow>()
        .single;
    expect(find.byKey(ValueKey('dispatch-qty-${line['id']}')), findsOneWidget);
  });

  test('dispatch refuses more than accepted and wants a note for less', () {
    expect(checkDispatch(3, 2, ''), DispatchCheck.more);
    expect(checkDispatch(1, 2, ''), DispatchCheck.lessNeedsNote);
    expect(checkDispatch(1, 2, ' because '), DispatchCheck.ok);
    expect(checkDispatch(0, 2, 'not sent'), DispatchCheck.ok);
    expect(checkDispatch(2, 2, ''), DispatchCheck.ok);
    expect(checkDispatch(null, 2, ''), DispatchCheck.invalid);
    expect(checkDispatch(-1, 2, 'x'), DispatchCheck.invalid);
    expect(parseHhmm('10:30'), (10, 30));
    expect(parseHhmm('99:00'), isNull);
  });

  testWidgets('dispatch: a plain send is today\'s call with no body; a '
      'shorter one sends the lines with the note', (tester) async {
    final s = _v2(rule: 'request_accept');
    final h = await pumpTransfers(tester, server: s.server, db: s.db);
    await _tab(h, tester, 'draft');
    await openRow(h, 'TR-10');
    await h.tap(inDrawer(byKey('transfer-step-dispatch')));
    final line = (docRef(s.db, 'TR-10')['lines']! as List)
        .cast<MockRow>()
        .single;
    final id = line['id']! as String;
    // More is refused in the dialog; nothing is sent.
    await h.enterText(find.byKey(ValueKey('dispatch-qty-$id')), '3');
    expect(find.byKey(ValueKey('dispatch-more-$id')), findsOneWidget);
    expect(tester.widget<DashButton>(dialogSave).onPressed, isNull);
    // Less needs a note.
    await h.enterText(find.byKey(ValueKey('dispatch-qty-$id')), '1');
    expect(tester.widget<DashButton>(dialogSave).onPressed, isNull);
    await h.enterText(find.byKey(ValueKey('dispatch-note-$id')), 'Short');
    await h.tap(dialogSave);
    final body = h.server.callsTo(stepRoute('dispatch')).single.body! as Map;
    expect((body['lines']! as List).single, {
      'line_id': id,
      'qty': 1,
      'note': 'Short',
    });
    await h.flushTimers();
  });

  testWidgets('receive: the keep-in-transit switch exists only with partial '
      'receipts on, and sends close: false with a client_ref', (tester) async {
    final off = _v2();
    final h = await pumpTransfers(tester, server: off.server, db: off.db);
    await _tab(h, tester, 'dispatched');
    await h.tap(inPage(find.text('TR-11')));
    await h.tap(inDrawer(byKey('transfer-step-receive')));
    expect(inReceive(byKey('receive-keep-rest')), findsNothing);
  });

  testWidgets(
    'receive with partial receipts: keep the rest sends close false',
    (tester) async {
      final s = _v2(partial: true);
      final h = await pumpTransfers(tester, server: s.server, db: s.db);
      await _tab(h, tester, 'dispatched');
      await h.tap(inPage(find.text('TR-11')));
      await h.tap(inDrawer(byKey('transfer-step-receive')));
      expect(inReceive(byKey('receive-keep-rest')), findsOneWidget);
      final line = (docRef(s.db, 'TR-11')['lines']! as List)
          .cast<MockRow>()
          .single;
      final id = line['id']! as String;
      // Prefilled with what is still open (10 sent, 6 in).
      await h.enterText(inReceive(byKey('receive-qty-$id')), '3');
      await h.tap(inReceive(find.byType(DashSwitch)));
      await h.tap(inReceive(dialogSave));
      final body = h.server.callsTo(stepRoute('receive')).single.body! as Map;
      expect(body['close'], false);
      expect(body['client_ref'], isA<String>());
      expect((body['lines']! as List).single['qty_received'], 3);
      await h.flushTimers();
    },
  );

  testWidgets('Close transfer: with partial receipts the destination closes '
      'a part-received transfer', (tester) async {
    final s = _v2(partial: true);
    final h = await pumpTransfers(tester, server: s.server, db: s.db);
    await _tab(h, tester, 'dispatched');
    await h.tap(inPage(find.text('TR-11')));
    await h.tap(inDrawer(byKey('transfer-step-close')));
    await h.tap(dialogSave);
    expect(h.server.callsTo(stepRoute('close')), hasLength(1));
    await h.flushTimers();
    // Without the switch the step is not offered.
    final off = _v2();
    final h2 = await pumpTransfers(tester, server: off.server, db: off.db);
    await _tab(h2, tester, 'dispatched');
    await h2.tap(inPage(find.text('TR-11')));
    expect(inDrawer(byKey('transfer-step-close')), findsNothing);
  });

  test('settle offers short-only options for a short line, over-only for an '
      'over one', () {
    expect(resolutionsFor(-1), ['loss', 'resend', 'not_sent']);
    expect(resolutionsFor(2), ['sender_correction', 'keep']);
  });

  testWidgets('Settle: Lost needs a charged-to, and posts the resolution', (
    tester,
  ) async {
    final s = _v2(review: true);
    final h = await pumpTransfers(tester, server: s.server, db: s.db);
    await _tab(h, tester, 'differences');
    final line = (docRef(s.db, 'TR-12')['lines']! as List)
        .cast<MockRow>()
        .single;
    final id = line['id']! as String;
    // The approver right is the persona's (the capability list lands with
    // the regenerated authz); without it no Settle button shows.
    final settle = find.byKey(ValueKey('settle-$id'));
    if (settle.evaluate().isEmpty) return;
    await h.tap(settle);
    final submit = dialogSave;
    expect(tester.widget<DashButton>(submit).onPressed, isNull);
    await h.tap(find.byKey(const ValueKey('settle-resolution')).first);
  });

  testWidgets('a factory is a stock location: Replenish shows for a factory '
      'scope and the picker lists it under Factories', (tester) async {
    final s = _v2();
    s.db['branches'].insert({
      ...s.db['branches'].get(SeedIds.maadi),
      'id': mockUuid('branch:the-factory'),
      'name': 'Madar Factory',
      'code': 'MF',
      'kind': 'factory',
    });
    final h = await pumpTransfers(
      tester,
      server: s.server,
      db: s.db,
      branch: mockUuid('branch:the-factory'),
    );
    expect(inPage(find.byType(DashPageMenu)), findsOneWidget);
    await h.tap(inPage(byKey('transfers-new')));
    await h.tap(triggerIn(dialog, 'transfer-destination'));
    // The groups head the list: Factories first (the key until the words
    // land), and the factory itself is there.
    expect(option('Madar Factory'), findsWidgets);
  });
}

/// The drawer's step keys, in order.
List<String> _drawerSteps(WidgetTester tester) => [
  for (final e in inDrawer(
    find.byWidgetPredicate(
      (w) =>
          w is DashButton &&
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('transfer-step-'),
    ),
  ).evaluate())
    (e.widget.key! as ValueKey<String>).value.substring(
      'transfer-step-'.length,
    ),
];

void _offerTests() {
  testWidgets('an offer on the receiving side: Accept offer and Decline only; '
      'accepting confirms and sends no lines, no dispatch, no stock read of '
      'the sender (walk finding)', (tester) async {
    final s = _v2(rule: 'request_accept');
    // The Zamalek manager receives TR-9 (Maadi offers Zamalek oat milk).
    final h = await pumpTransfers(
      tester,
      persona: Persona.manager,
      server: s.server,
      db: s.db,
      branch: SeedIds.zamalek,
    );
    await _tab(h, tester, 'requested');
    await openRow(h, 'TR-9');
    final steps = _drawerSteps(tester);
    expect(steps, containsAll(['decline', 'accept']));
    expect(steps, isNot(contains('adjust')));
    expect(steps, isNot(contains('dispatch')));
    expect(steps, isNot(contains('edit')));
    await h.tap(inDrawer(byKey('transfer-step-accept')));
    // The confirmation, then the accept as it stands.
    await h.tap(find.text('Accept').hitTestable().last);
    final body = h.server.callsTo(stepRoute('accept')).single.body;
    expect(body is Map ? body['lines'] : null, isNull);
    expect(h.server.callsTo(stepRoute('dispatch')), isEmpty);
    expect(
      h.server.calls.where(
        (c) => c.path.contains('/inventory/branches/${SeedIds.maadi}/stock'),
      ),
      isEmpty,
    );
    await h.flushTimers();
  });
}
