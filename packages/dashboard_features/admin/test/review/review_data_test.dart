// The Review page's pure rules (`flag-detail.ts`, `REASON_TONE`) and its
// mock handlers against MadarRust `src/authz/api.rs`.
import 'dart:convert';
import 'dart:io';

import 'package:dashboard_admin/src/review/review_data.dart';
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart' show DashTone;
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

Future<ApiResponse> _send(
  MockServer s,
  String method,
  String path, {
  Map<String, List<String>> query = const {},
  Object? body,
}) => s.send(ApiRequest(method: method, path: path, query: query, body: body));

Object? _json(ApiResponse r) => jsonDecode(utf8.decode(r.bodyBytes));

/// The status a call answers (the mock throws a refusal as an exception).
Future<int> _status(Future<ApiResponse> call) async {
  try {
    return (await call).status;
  } on ApiException catch (e) {
    return e.status;
  }
}

ReplayFlag flag(
  String reason,
  Map<String, Object?> details, {
  String? approver,
}) => ReplayFlag(
  approverName: approver,
  authorId: 'a',
  capability: 'c',
  createdAt: DateTime.utc(2026, 12, 11),
  details: details,
  id: 1,
  occurredAt: DateTime.utc(2026, 12, 11),
  op: 'RefundOrder',
  reason: reason,
);

List<String> lines(ReplayFlag f) => [
  for (final l in flagDetailLines(f, (m) => 'EGP $m')) '${l.key} ${l.args}',
];

/// The words the dashboard ships, the web's.
Strings syncedStrings() => Strings({
  for (final l in ['en', 'ar'])
    l: parseStringTable(
      File('../../dashboard_core/assets/i18n/$l.json').readAsStringSync(),
    ),
});

void main() {
  group('ADM-REV-007/008 rules', () {
    test('ADM-REV-007 reason tones; unknown is neutral', () {
      expect(reasonTone('stale_snapshot'), DashTone.info);
      expect(reasonTone('unauthorized_offline'), DashTone.danger);
      expect(reasonTone('pin_wrong_branch'), DashTone.warning);
      expect(reasonTone('bill_mismatch'), DashTone.warning);
      expect(reasonTone('settled_twice'), DashTone.danger);
      expect(reasonTone('approved_offline'), DashTone.warning);
      expect(reasonTone('author_not_on_device'), DashTone.danger);
      expect(reasonTone('discarded'), DashTone.danger);
      expect(reasonTone('value_unknown'), DashTone.warning);
      expect(reasonTone('refund_over_payment'), DashTone.warning);
      expect(reasonTone('something_else'), DashTone.neutral);
    });

    test('a flag names the approver, the person, the two bills, the money', () {
      expect(lines(flag('approved_offline', {}, approver: 'Mona')), [
        'access.review.detail.approvedBy {name: Mona}',
      ]);
      expect(lines(flag('approved_offline', {'approver_name': 'Mona'})), [
        'access.review.detail.approvedBy {name: Mona}',
      ]);
      expect(
        lines(flag('author_not_on_device', {'claimed_author_name': 'Owner'})),
        ['access.review.detail.claimedAuthor {name: Owner}'],
      );
      expect(
        lines(
          flag('bill_mismatch', {'server_total': 5000, 'till_total': 4500}),
        ),
        ['access.review.detail.billTotals {server: EGP 5000, till: EGP 4500}'],
      );
      expect(
        lines(flag('settled_twice', {'booked_total': 900, 'other_total': 900})),
        ['access.review.detail.settledTwice {booked: EGP 900, other: EGP 900}'],
      );
      expect(
        lines(
          flag('discarded', {'amount_minor': 45000, 'approver_name': 'Owner'}),
        ),
        [
          'access.review.detail.discardedAmount {amount: EGP 45000}',
          'access.review.detail.approvedBy {name: Owner}',
        ],
      );
      final closed = [
        {'amount_minor': 2500},
        {'amount_minor': 2500},
        {'amount_minor': null},
      ];
      const both = [
        'access.review.detail.discardedOnServer {amount: EGP 2500}',
        'access.review.detail.noManager {}',
      ];
      expect(
        lines(
          flag('discarded', {
            'amount_minor': 1,
            'closed': closed,
            'no_valid_approval': true,
          }),
        ),
        ['access.review.detail.discardedAmount {amount: EGP 1}', ...both],
      );
      expect(
        lines(
          flag('discarded', {
            'already_booked': true,
            'booked_minor': 3000,
            'closed': closed,
            'no_valid_approval': true,
          }),
        ),
        ['access.review.detail.alreadyBooked {amount: EGP 3000}', ...both],
      );
      expect(
        lines(
          flag('discarded', {'amount_minor': 3000, 'already_reviewed': true}),
        ),
        [
          'access.review.detail.discardedAmount {amount: EGP 3000}',
          'access.review.detail.ownerDealtWith {}',
        ],
      );
      expect(
        lines(
          flag('discarded', {
            'amount_minor': 3000,
            'already_booked': true,
            'booked_minor': 3000,
            'again_minor': 2000,
          }),
        ),
        [
          'access.review.detail.alreadyBooked {amount: EGP 3000}',
          'access.review.detail.thenRecorded {amount: EGP 2000}',
        ],
      );
      expect(
        lines(
          flag('value_unknown', {
            'stated_value_minor': 1200,
            'approver_name': 'Mona',
          }),
        ),
        [
          'access.review.detail.statedValue {amount: EGP 1200}',
          'access.review.detail.approvedBy {name: Mona}',
        ],
      );
      expect(
        lines(
          flag('refund_over_payment', {
            'why': 'voided_twice',
            'ticket_ref': 'T-12',
            'amount_minor': 900,
            'left_minor': 0,
          }),
        ),
        [
          'access.review.detail.whyTwice.voided_twice {}',
          'access.review.detail.bill {bill: T-12}',
          'access.review.detail.givenBack {amount: EGP 900}',
          'access.review.detail.leftOfPayment {amount: EGP 0}',
        ],
      );
      final late = flag('kept_for_review', {
        'op_id': 'note:act:a',
        'code': 'THROWN_AWAY',
        'amount_minor': 3000,
      });
      expect(lines(late), [
        'access.review.detail.amount {amount: EGP 3000}',
        'access.review.detail.doItAgain {}',
      ]);
      expect(flagReasonKey(late), 'access.review.reasons.kept_thrown_away');
      expect(
        flagReasonKey(flag('refund_over_payment', {})),
        'access.review.reasons.refund_over_payment',
      );
      expect(
        lines(flag('refund_over_payment', {'why': 'new', 'known': false})),
        ['access.review.detail.unknownPayment {}'],
      );
      // Missing figures say nothing; they never fail.
      expect(lines(flag('bill_mismatch', {'server_total': 'x'})), isEmpty);
      expect(lines(flag('author_not_on_device', {})), isEmpty);
      expect(lines(flag('stale_snapshot', {'anything': 1})), isEmpty);
    });

    group('one act written down on two tills', () {
      const kinds = <String?, String>{
        'refund_order': 'refund',
        'refund_split': 'refund',
        'void_order': 'void',
        'void_lines': 'void',
        'pay_out': 'pay_out',
        // An older server does not say, a newer one may say something else.
        null: 'record',
        'something_new': 'record',
      };
      final en = Translator(syncedStrings(), 'en');
      final ar = Translator(syncedStrings(), 'ar');
      ReplayFlag twice(String? op, Map<String, Object?> amounts) => flag(
        'refund_over_payment',
        {'why': 'written_twice', 'op_type': ?op, ...amounts},
      );
      void worded(ReplayFlag f) {
        for (final key in [
          flagReasonKey(f),
          for (final l in flagDetailLines(f, (n) => 'EGP $n')) l.key,
        ]) {
          expect(en.exists(key), isTrue, reason: key);
          expect(ar.exists(key), isTrue, reason: key);
        }
      }

      for (final MapEntry(key: op, value: kind) in kinds.entries) {
        final byHand = [
          // Of a record of no known kind nobody can say where it goes.
          if (kind != 'record') 'access.review.detail.secondByHand.$kind {}',
        ];
        test('$op: the first is booked, the second is not', () {
          final f = twice(op, {'first_minor': 3000, 'amount_minor': 2000});
          expect(lines(f), [
            'access.review.detail.writtenTwice.$kind {}',
            'access.review.detail.booked {amount: EGP 3000}',
            'access.review.detail.notBooked {amount: EGP 2000}',
            ...byHand,
          ]);
          expect(flagReasonKey(f), 'access.review.reasons.${kind}_two_amounts');
          expect(en(flagReasonKey(f)), endsWith('Only the first is booked'));
          worded(f);
        });

        test('$op: with one amount it is said once', () {
          final f = twice(op, {'first_minor': 3000, 'amount_minor': 3000});
          expect(lines(f), [
            'access.review.detail.writtenTwice.$kind {}',
            'access.review.detail.sameAmount {amount: EGP 3000}',
            ...byHand,
          ]);
          worded(f);
          for (final amounts in [
            {'first_minor': 3000, 'amount_minor': 3000},
            {'first_minor': null, 'amount_minor': 3000},
            <String, Object?>{},
          ]) {
            final key = flagReasonKey(twice(op, amounts));
            expect(key, 'access.review.reasons.${kind}_came_twice');
            expect(en(key), isNot(contains('amount')));
            expect(ar(key), isNot(contains('مبلغ')));
          }
        });
      }

      test('one amount not known: the other still says if it is booked', () {
        List<String> said(Map<String, Object?> amounts) => [
          for (final l in flagDetailLines(
            twice('pay_out', amounts),
            (n) => '$n',
          ))
            l.key.split('.').last,
        ];
        expect(said({'first_minor': 3000}), ['pay_out', 'booked', 'pay_out']);
        expect(said({'amount_minor': 3000}), [
          'pay_out',
          'notBooked',
          'pay_out',
        ]);
      });

      test('its bill is named', () {
        expect(
          lines(twice('void_order', {'ticket_ref': 'T-12'}))[1],
          'access.review.detail.bill {bill: T-12}',
        );
      });
    });

    test('given back within what was left: the title does not say more', () {
      final en = Translator(syncedStrings(), 'en');
      final ar = Translator(syncedStrings(), 'ar');
      String title(Map<String, Object?> d) => flagReasonKey(
        flag('refund_over_payment', {
          'known': true,
          'left_minor': 5000,
          'amount_minor': 5000,
          ...d,
        }),
      ).split('.').last;
      expect(title({'no_drawer_entry': true}), 'refund_no_drawer');
      expect(title({'why': 'refunded_after_void'}), 'refund_twice');
      expect(
        title({'why': 'refunded_twice', 'no_drawer_entry': true}),
        'refund_twice',
      );
      expect(title({}), 'refund_to_check');
      // More than was left, or nobody knows what was: as before.
      expect(
        title({'amount_minor': 5001, 'no_drawer_entry': true}),
        'refund_over_payment',
      );
      expect(
        title({'left_minor': null, 'known': false, 'no_drawer_entry': true}),
        'refund_over_payment',
      );
      for (final k in ['refund_no_drawer', 'refund_twice', 'refund_to_check']) {
        expect(en('access.review.reasons.$k'), isNot(contains('ore')));
        expect(ar.exists('access.review.reasons.$k'), isTrue);
      }
    });

    test('out of a shift that was deleted: no drawer shows it', () {
      const key = 'access.review.detail.noDrawer';
      final d = {'amount_minor': 5000, 'left_minor': 0, 'known': true};
      expect(
        lines(
          flag('refund_over_payment', {...d, 'no_drawer_entry': true}),
        ).last,
        '$key {}',
      );
      expect(lines(flag('refund_over_payment', d)), isNot(contains('$key {}')));
    });

    test('a flag opens its sale only by a real id', () {
      const id = '0b7f3c1e-5a52-4a5e-9a51-1c0f7d2f3a10';
      expect(flagSale({'order_id': id}), id);
      for (final d in [
        <String, Object?>{},
        {'order_id': null},
        {'order_id': 'x'},
        {'order_id': 7},
      ]) {
        expect(flagSale(d), isNull);
      }
    });

    test('ADM-REV-008 a staff-drink detail has words and a tone', () {
      final tones = {
        'comp_mismatch': DashTone.warning,
        'overspent': DashTone.warning,
        'device_overcounted': DashTone.info,
        'duplicate_id': DashTone.warning,
        'pool_off': DashTone.danger,
        'no_eligible_items': DashTone.danger,
        'item_not_eligible': DashTone.danger,
        'note_required': DashTone.warning,
      };
      for (final MapEntry(key: d, value: tone) in tones.entries) {
        final r = readFlagCapability('orders.staff_drink.record:$d');
        expect(r.capability, 'orders.staff_drink.record');
        expect(r.known?.tone, tone, reason: d);
        expect(
          r.known?.key,
          'access.review.details.orders_staff_drink_record.$d',
        );
      }
    });

    test('ADM-REV-008 a dose rung offline outside its size: a warning', () {
      final r = readFlagCapability('orders.dose:outside_range');
      expect(r.capability, 'orders.dose');
      expect(r.known?.tone, DashTone.warning);
      expect(r.known?.key, 'access.review.details.orders_dose.outside_range');
      expect(readFlagCapability('orders.dose:new').known, isNull);
    });

    test('ADM-REV-008 a sale rung over the amount limits: a warning', () {
      final r = readFlagCapability('orders.create:amount_over_cap');
      expect(r.capability, 'orders.create');
      expect(r.known?.tone, DashTone.warning);
      expect(
        r.known?.key,
        'access.review.details.orders_create.amount_over_cap',
      );
      expect(readFlagCapability('orders.create:new').known, isNull);
    });

    test('ADM-REV-008 a sale queued by someone since deleted or switched '
        'off: a warning that names it', () {
      for (final d in ['author_deleted', 'author_inactive', 'author_moved']) {
        final r = readFlagCapability('pos.sign_in:$d');
        expect(r.capability, 'pos.sign_in');
        expect(r.known?.tone, DashTone.warning, reason: d);
        expect(r.known?.key, 'access.review.details.pos_sign_in.$d');
      }
      expect(readFlagCapability('pos.sign_in:new').known, isNull);
    });

    test('ADM-REV-008 a plain cell or an unknown detail has none', () {
      expect(readFlagCapability('orders.void').known, isNull);
      expect(readFlagCapability('orders.void').capability, 'orders.void');
      final other = readFlagCapability('orders.discount.preset:inactive');
      expect(other.capability, 'orders.discount.preset');
      expect(other.known, isNull);
      expect(readFlagCapability('orders.staff_drink.record:new').known, isNull);
    });
  });

  group('mock handlers', () {
    test('ADM-REV-003/005 open only, newest first; include_reviewed adds the '
        'reviewed', () async {
      final s = reviewServer();
      final open = _json(await _send(s.server, 'GET', '/authz/flags'))! as List;
      expect([for (final f in open) (f as Map)['id']], [1, 2, 3, 4, 5, 6]);
      final all =
          _json(
                await _send(
                  s.server,
                  'GET',
                  '/authz/flags',
                  query: {
                    'include_reviewed': ['true'],
                  },
                ),
              )!
              as List;
      expect(all, hasLength(8));
    });

    test('ADM-REV-004 every route refuses without approvals.review', () async {
      final s = reviewServer(persona: Persona.manager);
      expect(await _status(_send(s.server, 'GET', '/authz/flags')), 403);
      expect(
        await _status(_send(s.server, 'POST', '/authz/flags/1/review')),
        403,
      );
      expect(
        await _status(
          _send(
            s.server,
            'POST',
            '/authz/flags/bulk-review',
            body: {
              'flag_ids': [1],
            },
          ),
        ),
        403,
      );
    });

    test(
      'ADM-REV-011 review answers {"reviewed": true}; a second time 404',
      () async {
        final s = reviewServer();
        final r = await _send(s.server, 'POST', '/authz/flags/1/review');
        expect(r.status, 200);
        expect(_json(r), {'reviewed': true});
        // The spec's ReviewedOut (MadarRust 7043a9f4) decodes it.
        expect(
          ReviewedOut.fromJson(_json(r)! as Map<String, Object?>).reviewed,
          isTrue,
        );
        expect(
          await _status(_send(s.server, 'POST', '/authz/flags/1/review')),
          404,
        );
        final row = flagRows(s.db).rows.firstWhere((f) => f['id'] == 1);
        expect(row['reviewed_by'], SeedIds.owner);
      },
    );

    test('ADM-REV-015 bulk: per id; an already reviewed id is resolved, an '
        'unknown one pending with the reason; the note is kept', () async {
      final s = reviewServer();
      final r = await _send(
        s.server,
        'POST',
        '/authz/flags/bulk-review',
        body: {
          'flag_ids': [1, 7, 999],
          'note': 'checked',
        },
      );
      expect(_json(r), {
        'resolved': [1, 7],
        'pending': [
          {'id': 999, 'reason': 'no such open flag in this org'},
        ],
      });
      final row = flagRows(s.db).rows.firstWhere((f) => f['id'] == 1);
      expect(row['review_note'], 'checked');
      final bad = _send(
        s.server,
        'POST',
        '/authz/flags/bulk-review',
        body: {'note': 'x'},
      );
      expect(await _status(bad), 400, reason: 'flag_ids is required');
    });
  });
}
