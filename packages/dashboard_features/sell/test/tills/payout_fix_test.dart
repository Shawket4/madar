// Fixing or cancelling a pay-out from the till's report (the web's
// payout-fix-dialog.test.tsx), against the mock's own rules.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart' show PayoutToFix;
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_sell/src/tills/payout_fix_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tills_support.dart';

const _fixRoute = '/tills/{tillId}/cash-movements/{movementId}/fix';

Finder _in(Finder f) =>
    find.descendant(of: find.byType(PayoutFixDialog), matching: f);

DashButton _button(WidgetTester tester, String label) =>
    tester.widget<DashButton>(
      _in(find.byWidgetPredicate((w) => w is DashButton && w.label == label)),
    );

/// The morning till's pay-out (EGP 45.00 of milk).
MockRow _milk(MockDb db) => db[TillTables.movements].rows.firstWhere(
  (m) => m['kind'] == 'pay_out' && m['till_id'] == TillIds.helioMorning,
);

Future<DashHarness> _report(
  WidgetTester tester, {
  ({MockServer server, MockDb db})? s,
  bool arabic = false,
}) => pumpTills(
  tester,
  locale: arabic ? 'ar' : 'en',
  server: s?.server,
  db: s?.db,
  query: 'report=${TillIds.helioMorning}',
);

/// The server's answer to a fix: the pay-out as it stands, and the edit.
Map<String, Object?> _fixed(MockRow m, {String action = 'fix'}) => {
  'movement': m,
  'reversal': null,
  'edit': {
    'id': 'e1',
    'action': action,
    'edited_by': 'u1',
    'edited_by_name': 'Nour',
    'edited_at': '2026-10-08T10:00:00Z',
    'from_movement_id': m['id'],
    'to_movement_id': m['id'],
    'old_amount': 1,
    'new_amount': 1,
    'old_note': '',
    'new_note': '',
  },
};

Future<void> _open(DashHarness h, String id) =>
    h.tapKey(ValueKey('payout-fix:$id'));

void main() {
  testWidgets('sends only what changed', (tester) async {
    final h = await _report(tester);
    final milk = _milk(h.db!);
    await _open(h, milk['id']! as String);
    expect(_button(tester, h.t('common.save')).onPressed, isNull);
    await h.enterText(
      find.byKey(const ValueKey('payout-fix-note')),
      'Milk and sugar',
    );
    await h.tap(_in(find.text(h.t('common.save'))));
    final body = h.server.callsTo(_fixRoute).single.body! as Map;
    expect(body.keys, unorderedEquals(['note', 'client_ref']));
    expect(body['note'], 'Milk and sugar');
    await h.expectToast('Pay-out fixed');
    expect(find.byType(PayoutFixDialog), findsNothing);
    expect(find.text('Milk and sugar'), findsOneWidget);
  });

  testWidgets('a wrong amount goes as positive piastres; the old row stays, '
      'struck, with no Fix, and the new one keeps its history', (tester) async {
    final h = await _report(tester);
    final milk = _milk(h.db!);
    final id = milk['id']! as String;
    await _open(h, id);
    await h.enterText(find.byKey(const ValueKey('payout-fix-amount')), '150');
    await h.tap(_in(find.text(h.t('common.save'))));
    final body = h.server.callsTo(_fixRoute).single.body! as Map;
    expect(body['amount'], 15000);
    expect(find.byKey(ValueKey('payout-fix:$id')), findsNothing);
    expect(find.textContaining(h.t('tills.fix.wasReplaced')), findsOneWidget);
    final now = h.db![TillTables.movements].rows.firstWhere(
      (m) => m['fixes_id'] == id,
    );
    await h.flushTimers();
    await _open(h, now['id']! as String);
    final history = find.byKey(const ValueKey('payout-history'));
    final said = textsOf(tester, history);
    expect(said, contains('150.00'));
    expect(said, contains('Amount'));
    expect(said, contains('Nour El-Sayed'));
  });

  testWidgets('cancelling needs a reason and sends only it', (tester) async {
    final h = await _report(tester);
    final milk = _milk(h.db!);
    await _open(h, milk['id']! as String);
    await h.tapKey(const ValueKey('payout-cancel-open'));
    expect(_button(tester, h.t('tills.fix.cancel')).onPressed, isNull);
    await h.enterText(
      find.byKey(const ValueKey('payout-cancel-reason')),
      'Never happened',
    );
    await h.tap(_in(find.text(h.t('tills.fix.cancel'))));
    final body = h.server.callsTo(_fixRoute).single.body! as Map;
    expect(body.keys, unorderedEquals(['cancel_reason', 'client_ref']));
    await h.expectToast('Pay-out cancelled');
    expect(find.textContaining('Cancelled: Never happened'), findsOneWidget);
  });

  testWidgets('a closed till: the amount is locked and says why, the labels '
      'still change, no cancelling', (tester) async {
    final s = tillsServer();
    final till = s.db['tills'].get(TillIds.helioMorning);
    till['status'] = 'closed';
    till['closed_at'] = '2026-10-08T12:00:00Z';
    final h = await _report(tester, s: s);
    await _open(h, _milk(s.db)['id']! as String);
    expect(find.text(h.t('tills.fix.amountLocked')), findsOneWidget);
    expect(find.byKey(const ValueKey('payout-cancel-open')), findsNothing);
    expect(
      tester
          .widget<DashMoneyField>(
            find.byKey(const ValueKey('payout-fix-amount')),
          )
          .enabled,
      isFalse,
    );
  });

  testWidgets('someone else fixed it first: said, and back on the reloaded '
      'report; no history is an error, not nothing', (tester) async {
    final s = tillsServer();
    _milk(s.db)['edited'] = true;
    s.server
      ..fail(
        'POST',
        _fixRoute,
        MockResponse.error(
          409,
          'Already corrected',
          code: 'CASH_ALREADY_CORRECTED',
        ),
      )
      ..fail(
        'GET',
        '/tills/{tillId}/cash-movements/{movementId}/history',
        MockResponse.error(500, 'Database error: gone'),
        times: null,
      );
    final h = await _report(tester, s: s);
    await _open(h, _milk(s.db)['id']! as String);
    expect(_in(find.byType(DashErrorState)), findsOneWidget);
    await h.enterText(find.byKey(const ValueKey('payout-fix-note')), 'Other');
    final reads = h.server.callsTo(tillReport).length;
    await h.tap(_in(find.text(h.t('common.save'))));
    expect(find.byType(PayoutFixDialog), findsNothing);
    expect(h.server.callsTo(tillReport).length, reads + 1);
    await h.flushTimers();
  });

  testWidgets('a fix whose answer is lost is sent again as it was, so "fixed" '
      'is never said of an earlier try', (tester) async {
    final s = tillsServer();
    final milk = _milk(s.db);
    final done = <Object?>{};
    var lose = 2;
    // The server's rule: a reference it has seen changes nothing, and the
    // answer is the pay-out as it now stands.
    s.server.on('POST', _fixRoute, (req) {
      final body = req.body! as Map;
      if (done.add(body['client_ref'])) milk['note'] = body['note'];
      if (lose-- > 0) return MockResponse.error(502, 'HTTP 502');
      return MockResponse.ok(_fixed(milk));
    });
    final h = await _report(tester, s: s);
    await _open(h, milk['id']! as String);
    void type(String v) => tester
        .widget<DashTextField>(find.byKey(const ValueKey('payout-fix-note')))
        .onChanged(v);
    for (final note in ['First', 'Second', 'First']) {
      type(note);
      await h.settle();
      await h.tap(_in(find.text(h.t('common.save'))));
    }
    await h.expectToast('Pay-out fixed');
    expect(milk['note'], 'First');
    expect(done, hasLength(1));
  });

  testWidgets('"fixed" is said only when the answer is what was entered', (
    tester,
  ) async {
    final s = tillsServer();
    final milk = _milk(s.db);
    s.server.on(
      'POST',
      _fixRoute,
      (req) => MockResponse.ok(_fixed({...milk, 'amount': -7000})),
    );
    final h = await _report(tester, s: s);
    await _open(h, milk['id']! as String);
    await h.enterText(find.byKey(const ValueKey('payout-fix-amount')), '150');
    await h.tap(_in(find.text(h.t('common.save'))));
    expect(find.text('Pay-out fixed'), findsNothing);
    expect(find.textContaining('70.00'), findsWidgets);
    expect(find.byType(PayoutFixDialog), findsNothing);
    await h.flushTimers();
  });

  // A colleague gave part of it, or all of it, another way: this answer does
  // not show the whole.
  for (final arabic in [false, true]) {
    for (final (what, now) in [
      ('half by card', {'amount': -7000, 'act_id': 'act-9'}),
      ('as much in cash, more by card', {'act_id': 'act-9'}),
      ('all by card', {'cancelled': true}),
    ]) {
      testWidgets('$what since: changed in the meantime, arabic $arabic', (
        tester,
      ) async {
        final s = tillsServer();
        final milk = _milk(s.db);
        s.server.on(
          'POST',
          _fixRoute,
          (req) => MockResponse.ok(_fixed({...milk, 'note': 'New', ...now})),
        );
        final h = await _report(tester, s: s, arabic: arabic);
        await _open(h, milk['id']! as String);
        await h.enterText(find.byKey(const ValueKey('payout-fix-note')), 'New');
        final reads = h.server.callsTo(tillReport).length;
        await h.tap(_in(find.text(h.t('common.save'))));
        expect(find.text(h.t('tills.changedMeanwhile')), findsOneWidget);
        expect(find.text(h.t('tills.fix.saved')), findsNothing);
        expect(find.byType(PayoutFixDialog), findsNothing);
        expect(h.server.callsTo(tillReport).length, greaterThan(reads));
        await h.flushTimers();
      });
    }
  }

  for (final (what, now) in [
    ('type', {'payout_type': 'expense'}),
    ('item', {'payout_item_id': 'another', 'payout_item_name': 'Ice'}),
  ]) {
    testWidgets('"fixed" is not said when the $what came back another', (
      tester,
    ) async {
      final s = tillsServer();
      final milk = _milk(s.db);
      s.server.on(
        'POST',
        _fixRoute,
        (req) => MockResponse.ok(_fixed({...milk, 'note': 'New', ...now})),
      );
      final h = await _report(tester, s: s);
      await _open(h, milk['id']! as String);
      await h.enterText(find.byKey(const ValueKey('payout-fix-note')), 'New');
      await h.tap(_in(find.text(h.t('common.save'))));
      expect(find.text('Pay-out fixed'), findsNothing);
      expect(find.textContaining("isn't what you entered"), findsOneWidget);
      await h.flushTimers();
    });
  }

  testWidgets('cancelled by a colleague meanwhile: said, and not as if this '
      'press had done it', (tester) async {
    final s = tillsServer();
    final milk = _milk(s.db);
    s.server.on(
      'POST',
      _fixRoute,
      (req) => MockResponse.ok(
        _fixed({...milk, 'note': 'New', 'cancelled': true}, action: 'cancel'),
      ),
    );
    final h = await _report(tester, s: s);
    await _open(h, milk['id']! as String);
    await h.enterText(find.byKey(const ValueKey('payout-fix-note')), 'New');
    await h.tap(_in(find.text(h.t('common.save'))));
    expect(find.text('Pay-out fixed'), findsNothing);
    expect(find.text(h.t('tills.cancelledMeanwhile')), findsOneWidget);
    await h.flushTimers();
  });

  testWidgets(
    'a cancel whose answer is lost says so and sends the same again',
    (tester) async {
      final s = tillsServer();
      final milk = _milk(s.db);
      final refs = <Object?>[];
      s.server.on('POST', _fixRoute, (req) {
        refs.add((req.body! as Map)['client_ref']);
        if (refs.length == 1) return MockResponse.error(504, 'HTTP 504');
        return MockResponse.ok(
          _fixed({...milk, 'cancelled': true}, action: 'cancel'),
        );
      });
      final h = await _report(tester, s: s);
      await _open(h, milk['id']! as String);
      await h.tapKey(const ValueKey('payout-cancel-open'));
      await h.enterText(
        find.byKey(const ValueKey('payout-cancel-reason')),
        'Never happened',
      );
      await h.tap(_in(find.text(h.t('tills.fix.cancel'))));
      expect(find.text(h.t('tills.answerLostCancel')), findsOneWidget);
      expect(find.text(h.t('errors.saveUnconfirmed')), findsOneWidget);
      await h.shot('tills/answer-lost-cancel');
      await h.tap(_in(find.text(h.t('tills.fix.cancel'))));
      await h.expectToast('Pay-out cancelled');
      expect(refs, [refs.first, refs.first]);
    },
  );

  for (final ar in [false, true]) {
    testWidgets('a pay-out that was split says its parts and its whole amount, '
        'which only a till changes; its type and note change here '
        '(${ar ? 'Arabic' : 'English'})', (tester) async {
      const fixAct = '/tills/{tillId}/pay-outs/{actId}/fix';
      final s = tillsServer();
      final milk = _milk(s.db)
        ..addAll({
          'act_id': 'act-1',
          'parts': [
            {'method': 'card', 'amount': -2000},
          ],
        });
      s.server.on(
        'POST',
        fixAct,
        (req) => MockResponse.ok({
          'id': 'act-1',
          'till_id': TillIds.helioMorning,
          'amount': 10500,
          'cash_amount': 8500,
          'legs': <Object?>[],
          'note': 'Milk and sugar',
          'moved_by': milk['moved_by'],
          'moved_by_name': milk['moved_by_name'],
          'created_at': milk['created_at'],
          'cancelled': false,
          'fixed': true,
        }),
      );
      final h = await _report(tester, s: s, arabic: ar);
      await _open(h, milk['id']! as String);
      final parts = textsOf(
        tester,
        find.byKey(const ValueKey('payout-parts')),
      ).toString();
      expect(parts, contains('85.00'));
      expect(parts, contains('20.00'));
      expect(parts, contains(h.t('payments.card')));
      expect(
        find.text(
          ar
              ? 'لتغيير المبلغ أو إلغاء السحب، افعل ذلك من جهاز الكاشير. '
                    'يمكن تغيير النوع والملاحظة هنا.'
              : 'To change the amount or cancel it, do it on a till. '
                    'The type and the note can change here.',
        ),
        findsOneWidget,
      );
      await h.shot('tills/payout-split');
      final amount = tester.widget<DashMoneyField>(
        find.byKey(const ValueKey('payout-fix-amount')),
      );
      expect((amount.value, amount.enabled), (10500, false));
      expect(find.byKey(const ValueKey('payout-cancel-open')), findsNothing);
      await h.enterText(
        find.byKey(const ValueKey('payout-fix-note')),
        'Milk and sugar',
      );
      await h.tap(_in(find.text(h.t('common.save'))));
      final body = h.server.callsTo(fixAct).single.body! as Map;
      expect(body.keys, unorderedEquals(['note', 'client_ref']));
      expect(h.server.callsTo(_fixRoute), isEmpty);
      await h.flushTimers();
    });
  }

  for (final ar in [false, true]) {
    testWidgets('a pay-out no drawer paid is in the report, apart from the '
        'cash (${ar ? 'Arabic' : 'English'})', (tester) async {
      final s = tillsServer();
      final milk = _milk(s.db);
      final cash = milk['amount']! as int;
      milk.addAll({
        'act_id': 'act-1',
        'amount': 0,
        'parts': [
          {'method': 'card', 'amount': cash},
        ],
      });
      final h = await _report(tester, s: s, arabic: ar);
      final id = milk['id']! as String;
      expect(find.byKey(ValueKey('till-movement:$id')), findsNothing);
      final apart = textsOf(
        tester,
        find.byKey(const ValueKey('till-payouts-not-cash')),
      ).toString();
      expect(apart, contains(h.t('tills.payoutsNotCash')));
      expect(apart, contains(milk['note']! as String));
      expect(apart, contains(h.t('payments.card')));
      final ways = textsOf(
        tester,
        find.byKey(const ValueKey('payouts-by-method')),
      ).toString();
      expect(ways, contains(h.t('payments.cash')));
      expect(ways, contains(h.t('payments.card')));
      // Its Fix is on its own row, and takes the whole of it.
      final row = '$id-0';
      await tester.ensureVisible(find.byKey(ValueKey('till-payout:$row')));
      await tester.pump(const Duration(milliseconds: 300));
      await h.shot('tills/payout-not-cash');
      await _open(h, row);
      final amount = tester.widget<DashMoneyField>(
        find.byKey(const ValueKey('payout-fix-amount')),
      );
      expect(amount.value, -cash);
      await h.flushTimers();
    });
  }

  test('an older server says nothing about fixing: nothing is offered', () {
    const p = PayoutToFix(
      id: 'm',
      tillId: 't',
      branchId: 'b',
      amount: 1,
      note: '',
      canFixAmount: false,
      canFixLabels: false,
    );
    expect(canFixPayout(p), isFalse);
  });

  test('the request: type cleared, item only when asked, an emptied note', () {
    const p = PayoutToFix(
      id: 'm',
      tillId: 't',
      branchId: 'b',
      amount: 5000,
      note: 'Milk',
      type: 'stock_purchase',
      itemId: 'i1',
      itemName: 'Milk',
      canFixAmount: true,
      canFixLabels: true,
    );
    Map<String, Object?>? ask({
      int? amount = 5000,
      String? type = 'stock_purchase',
      String? item = 'i1',
      String note = 'Milk',
      bool asks = true,
    }) => payoutChanges(
      p,
      amount: amount,
      type: type,
      itemId: item,
      note: note,
      asksItem: asks,
    );
    expect(ask(), isNull);
    expect(ask(type: 'expense', item: null, asks: false), {
      'payout_type': 'expense',
    });
    expect(ask(item: null), {'payout_item_id': null});
    expect(ask(note: '  '), {'note': ''});
  });
}
