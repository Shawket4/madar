// Release D, transfers v2: the rules the dashboard mirrors in Dart (the side
// swap for a proposal, close and resolve, the pill, the Requests grouping,
// ages and open quantities). Pure functions; the core table is the real one.
import 'package:dashboard_api/dashboard_api.dart' show StockTransfer;
import 'package:dashboard_inventory/src/transfers/transfers_data.dart';
import 'package:dashboard_inventory/src/transfers/transfers_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge_dashboard/rules.dart' as rules;

const _statuses = ['requested', 'draft', 'dispatched', 'received', 'cancelled'];
const _actions = ['edit', 'accept', 'decline', 'dispatch', 'receive', 'cancel'];

TransferStepCell? _core(String status, String action) =>
    switch (rules.transferStep(status: status, action: action)) {
      final s? => (side: s.side, cap: s.cap, next: s.next),
      _ => null,
    };

Map<String, Object?> _stamp() => {
  'at': '2026-10-08T09:00:00Z',
  'by': 'u1',
  'by_name': 'Karim',
};

StockTransfer _tr(
  String status, {
  String? initiated,
  bool accepted = false,
  bool approval = false,
  List<Map<String, Object?>> lines = const [],
  List<Map<String, Object?>> receipts = const [],
}) => StockTransfer.fromJson({
  'id': 't-$status',
  'org_id': 'o',
  'reference': 'TR-1',
  'status': status,
  'source_branch_id': 'src',
  'source_branch_name': 'Maadi',
  'source_kind': 'branch',
  'destination_branch_id': 'dst',
  'destination_branch_name': 'Zamalek',
  'destination_kind': 'branch',
  'created': _stamp(),
  'lines': lines,
  if (initiated != null) 'initiated_by': initiated,
  if (accepted) 'accepted': _stamp(),
  'approval_needed': approval,
  'receipts': receipts,
});

Map<String, Object?> _line(double sent, double? got, {double? asked}) => {
  'id': 'l',
  'org_ingredient_id': 'i',
  'ingredient_name': 'Oat',
  'unit': 'l',
  'qty_sent': sent,
  'qty_received': got,
  if (asked != null) 'qty_requested': asked,
};

void main() {
  test('a destination-started transfer has today\'s table in every cell', () {
    for (final s in _statuses) {
      for (final a in _actions) {
        expect(
          stepFor('destination', s, a, _core),
          _core(s, a),
          reason: '$s/$a',
        );
      }
    }
  });

  test('a proposal swaps edit and cancel to the sender and accept and '
      'decline to the receiver, only while requested', () {
    for (final a in ['edit', 'cancel', 'accept', 'decline']) {
      final base = _core('requested', a)!;
      final swapped = stepFor('source', 'requested', a, _core)!;
      expect(swapped.side, base.side == 'source' ? 'destination' : 'source');
      expect(swapped.cap, base.cap);
    }
    // A proposal's accept is at the destination.
    expect(
      stepFor('source', 'requested', 'accept', _core)!.side,
      'destination',
    );
    for (final s in _statuses.where((s) => s != 'requested')) {
      for (final a in _actions) {
        expect(stepFor('source', s, a, _core), _core(s, a), reason: '$s/$a');
      }
    }
  });

  test('close is the destination\'s, in transit; resolve the source\'s, '
      'received, with the approver right', () {
    final close = stepFor('destination', 'dispatched', 'close', _core)!;
    expect(
      (close.side, close.cap),
      ('destination', 'inventory.transfers.edit'),
    );
    expect(stepFor('destination', 'draft', 'close', _core), isNull);
    final resolve = stepFor('destination', 'received', 'resolve', _core)!;
    expect(
      (resolve.side, resolve.cap),
      ('source', 'inventory.transfers.approve'),
    );
    expect(stepFor('destination', 'requested', 'resolve', _core), isNull);
  });

  test('accept needs the approver right when the server says so', () {
    expect(acceptCap(_tr('requested')), capCreate);
    expect(acceptCap(_tr('requested', approval: true)), capApprove);
  });

  test('transferActions: a proposal is accepted at the destination; close '
      'only with partial receipts', () {
    final p = _tr('requested', initiated: 'source');
    bool all(String cap, String at) => true;
    expect(
      transferActions(p, {'dst'}, all),
      containsAll([TransferAction.accept, TransferAction.decline]),
    );
    expect(
      transferActions(p, {'src'}, all),
      isNot(contains(TransferAction.accept)),
    );
    expect(transferActions(p, {'src'}, all), contains(TransferAction.cancel));
    final d = _tr('dispatched');
    expect(
      transferActions(d, {'dst'}, all),
      isNot(contains(TransferAction.close)),
    );
    expect(
      transferActions(d, {'dst'}, all, partialReceive: true),
      contains(TransferAction.close),
    );
    // A destination-started request is today's: the source answers.
    final r = _tr('requested');
    expect(transferActions(r, {'src'}, all), contains(TransferAction.accept));
    expect(
      transferActions(r, {'dst'}, all),
      isNot(contains(TransferAction.accept)),
    );
  });

  test('lines are fixed only for a draft under request and accept', () {
    expect(linesFixed('request_accept', 'draft'), isTrue);
    expect(linesFixed('request_accept', 'requested'), isFalse);
    expect(linesFixed('open', 'draft'), isFalse);
  });

  test('the pill: Proposed, Accepted, else the status', () {
    expect(pillKey(_tr('requested', initiated: 'source')), 'proposed');
    expect(pillKey(_tr('requested', initiated: 'destination')), 'requested');
    expect(pillKey(_tr('requested')), 'requested');
    expect(pillKey(_tr('draft', accepted: true)), 'accepted');
    expect(pillKey(_tr('draft')), 'draft');
    expect(pillKey(_tr('dispatched')), 'dispatched');
  });

  test('part received: in transit with a receipt', () {
    final receipt = {
      'id': 'r',
      'at': '2026-10-08T13:00:00Z',
      'by': 'u',
      'by_name': 'Karim',
      'lines': [
        {'line_id': 'l', 'qty': 6.0},
      ],
    };
    expect(isPartReceived(_tr('dispatched')), isFalse);
    expect(isPartReceived(_tr('dispatched', receipts: [receipt])), isTrue);
    expect(isPartReceived(_tr('received', receipts: [receipt])), isFalse);
  });

  test('Requests group by who must answer', () {
    final mine = _tr('requested'); // destination started: source answers
    final theirs = _tr('requested', initiated: 'source'); // destination answers
    final g = groupRequests([mine, theirs], {'src'});
    expect(g.waiting, [mine]);
    expect(g.other, [theirs]);
    final g2 = groupRequests([mine, theirs], {'dst'});
    expect(g2.waiting, [theirs]);
    expect(g2.other, [mine]);
    expect(groupRequests([_tr('draft')], {'src', 'dst'}).waiting, isEmpty);
  });

  test('ages: parts, and the words through the translator', () {
    String say(String k, Map<String, String> a) =>
        '$k|${a['h']}|${a['m']}|${a['mm']}';
    expect(ageParts(40), (0, 40));
    expect(ageParts(26 * 60 + 30), (26, 30));
    expect(ageParts(-5), (0, 0));
    expect(ageText(40, say), 'inventory.transfers.ageM|null|40|null');
    expect(ageText(60, say), 'inventory.transfers.ageHM|1|0|00');
    expect(ageText(26 * 60 + 30, say), 'inventory.transfers.ageHM|26|30|30');
  });

  test('open quantity: sent minus received, never below zero', () {
    final l = _tr('dispatched', lines: [_line(10, 6)]).lines.single;
    expect(openQty(l), 4);
    expect(
      openQty(_tr('dispatched', lines: [_line(10, null)]).lines.single),
      10,
    );
    expect(openQty(_tr('dispatched', lines: [_line(10, 12)]).lines.single), 0);
    expect(
      openQty(_tr('dispatched', lines: [_line(1, 0.9)]).lines.single),
      closeTo(0.1, 1e-9),
    );
  });

  test('asked quantity falls back to what the line carries', () {
    expect(
      askedQty(_tr('draft', lines: [_line(8, null, asked: 10)]).lines.single),
      10,
    );
    expect(askedQty(_tr('draft', lines: [_line(8, null)]).lines.single), 8);
  });

  test('helpers: signed quantity, join, location kinds', () {
    expect(signedQty(-1, (q) => '$q'), '−1');
    expect(signedQty(2, (q) => '$q'), '+2');
    expect(joinAnd(['12', '48'], 'and'), '12 and 48');
    expect(joinAnd(['12', '48', '6'], 'and'), '12, 48 and 6');
    expect(joinAnd(['12'], 'and'), '12');
    expect(
      ['branch', 'warehouse', 'factory'].toList()
        ..sort((a, b) => kindRank(a).compareTo(kindRank(b))),
      ['factory', 'warehouse', 'branch'],
    );
    expect(kindGroup('factory'), 'factories');
    expect(isStockLocation('factory'), isTrue);
    expect(isStockLocation('branch'), isFalse);
  });
}
