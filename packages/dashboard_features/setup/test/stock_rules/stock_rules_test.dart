// Settings › Stock and suppliers as data (web `stock/rules.test.ts`, and the
// payment term's lines).
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_setup/src/stock_rules/stock_rules.dart';
import 'package:flutter_test/flutter_test.dart';

final OrgInventorySettings _saved = OrgInventorySettings.fromJson({
  'stocktake_variance_threshold_pct': 5.0,
  'transfer_rule': 'open',
  'transfer_pricing': 'cost_plus',
  'transfer_markup_bp': 1000,
  'transfer_overdue_hours': 24,
  'transfer_approve_over': 50000,
  'transfer_location_markups': [
    {
      'branch_id': 'a',
      'branch_name': 'Maadi',
      'kind': 'branch',
      'markup_bp': 2000,
    },
    {
      'branch_id': 'b',
      'branch_name': 'Store',
      'kind': 'warehouse',
      'markup_bp': null,
    },
  ],
});

Map<String, Object?>? _patch(CountRules Function(CountRules) change) {
  final rules = CountRules.of(_saved);
  return countPatch(rules, change(rules), const ['a', 'b'])?.toJson();
}

void main() {
  test('nothing changed is no request', () {
    expect(_patch((r) => r), isNull);
    expect(_patch((r) => r.copyWith(markups: {...r.markups})), isNull);
  });

  test('only what changed is sent, with the tolerance the PUT asks for', () {
    expect(_patch((r) => r.copyWith(partialReceive: true)), {
      'stocktake_variance_threshold_pct': 5.0,
      'transfer_partial_receive': true,
    });
    expect(_patch((r) => r.copyWith(tolerancePct: 7)), {
      'stocktake_variance_threshold_pct': 7.0,
    });
  });

  test('clearing the limit says null out loud', () {
    expect(_patch((r) => r.copyWith(approveOver: () => null)), {
      'stocktake_variance_threshold_pct': 5.0,
      'transfer_approve_over': null,
    });
  });

  test("a place put back to the business's markup is sent as null, with "
      'every place', () {
    expect(_patch((r) => r.copyWith(markups: const {})), {
      'stocktake_variance_threshold_pct': 5.0,
      'transfer_location_markups': [
        {'branch_id': 'a', 'markup_bp': null},
        {'branch_id': 'b', 'markup_bp': null},
      ],
    });
  });

  test('the last instalment takes what the percents before it leave', () {
    final lines = termLines(const [
      TermLineDraft(percentBp: 3000, days: 0),
      TermLineDraft(kind: TermLineKind.fixed, amount: 50000),
      TermLineDraft(mode: DueMode.dayOfNextMonth, days: 9, dayOfMonth: 5),
    ]);
    expect([for (final l in lines) l.percentBp], [3000, null, 7000]);
    expect(lines[1].amount, 50000);
    expect(lines.last.kind, TermLineKind.percent);
    expect((lines.last.days, lines.last.dayOfMonth), (0, 5));
  });
}
