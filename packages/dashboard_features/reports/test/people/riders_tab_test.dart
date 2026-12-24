// People ▸ Riders (the web's `people-report-page.test.tsx`, "riders").
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart' show allBranchesId;
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/reports.dart';

const _path = '/reports/people?tab=riders';
const _query = '/metrics/query';

Map<String, Object?> _ok(List<Map<String, Object?>> rows) => {
  'status': 'ok',
  'columns': <Object?>[],
  'grain': 'categorical',
  'period': <String, Object?>{},
  'row_count': rows.length,
  'rows': rows,
  'truncated': false,
  'viz': 'table',
};

Map<String, Object?> _row(
  int orders,
  int value,
  int fees, {
  String? branch,
  String? rider,
}) => {
  'branch': ?branch,
  'rider': ?rider,
  'order_count': orders,
  'gross_sales': value,
  'delivery_fees': fees,
};

/// The server answers the riders' query with [riders] and [total].
({MockServer server, MockDb db}) _answering(
  Map<String, Object?> riders,
  Map<String, Object?> total,
) => reportsServer()
  ..server.on(
    'POST',
    _query,
    (_) => MockResponse.ok({
      'scope': {
        'all_branches': true,
        'branches': <String>[],
        'label': 'All branches',
      },
      'timezone': MockClock.timezone,
      'results': {'riders': riders, 'total': total},
    }),
  );

/// The table's cells, row by row (the header first).
List<List<String>> _cells(WidgetTester tester) => [
  for (final r
      in tester
          .widget<Table>(
            find.descendant(
              of: find.byType(DashSheetTable),
              matching: find.byType(Table),
            ),
          )
          .children
          .indexed)
    [
      for (final cell in r.$2.children)
        tester
            .widgetList<Text>(
              find.descendant(
                of: find.byWidget(cell),
                matching: find.byType(Text),
              ),
            )
            .map((w) => w.data ?? '')
            .join(),
    ],
];

void main() {
  testWidgets(
    "each rider's orders, their value and fees, those charged without one, "
    "and the server's total",
    (tester) async {
      final h = await pumpReport(
        tester,
        _path,
        branchId: SeedIds.zamalek,
        on: _answering(
          _ok([
            _row(14, 448000, 28000, rider: 'Ahmed'),
            _row(1, 9000, 0, rider: 'No rider'),
          ]),
          // Not the rows' sum on purpose: the total shown is the server's.
          _ok([_row(16, 460000, 29000)]),
        ),
      );
      expect(_cells(tester).skip(1), [
        ['Ahmed', '14', 'EGP 4,480.00', 'EGP 280.00'],
        ['No rider', '1', 'EGP 90.00', 'EGP 0.00'],
        ['Total', '16', 'EGP 4,600.00', 'EGP 290.00'],
      ]);
      final sent = h.server.callsTo(_query, method: 'POST').single.body! as Map;
      expect(sent['branch_id'], SeedIds.zamalek);
      final specs = [
        for (final w in sent['widgets']! as List) (w as Map)['spec']! as Map,
      ];
      for (final spec in specs) {
        expect(spec['dataset'], 'orders');
        expect(spec['measures'], [
          'order_count',
          'gross_sales',
          'delivery_fees',
        ]);
        expect(spec['filters'], {
          'order_type': 'delivery',
          'channel': 'not_pickup',
          'status': 'all',
        });
      }
      expect(specs.first['dimensions'], ['rider']);

      await h.exportVia('Excel', find.byKey(const ValueKey('report-export')));
      final sheet = h.exports.built.single.sheets.single;
      expect(
        [for (final c in sheet.columns) c.header],
        ['Rider', 'Orders', 'Order value', 'Delivery fees'],
      );
      expect(sheet.rows, hasLength(2));
      await h.flushTimers();
    },
  );

  testWidgets(
    'over all branches two riders of one name are two rows, on screen '
    'and in the file',
    (tester) async {
      final h = await pumpReport(
        tester,
        _path,
        on: _answering(
          _ok([
            _row(14, 448000, 28000, branch: 'Maadi', rider: 'Ahmed'),
            _row(9, 90000, 18000, branch: 'Zamalek', rider: 'Ahmed'),
          ]),
          _ok([_row(23, 538000, 46000)]),
        ),
      );
      expect(_cells(tester).skip(1), [
        ['AhmedMaadi', '14', 'EGP 4,480.00', 'EGP 280.00'],
        ['AhmedZamalek', '9', 'EGP 900.00', 'EGP 180.00'],
        ['Total', '23', 'EGP 5,380.00', 'EGP 460.00'],
      ]);
      final sent = h.server.callsTo(_query, method: 'POST').single.body! as Map;
      expect(sent['branch_id'], allBranchesId);
      final [riders, total] = [
        for (final w in sent['widgets']! as List) (w as Map)['spec']! as Map,
      ];
      expect(riders['dimensions'], ['branch', 'rider']);
      expect(total, isNot(contains('dimensions')));

      await h.exportVia('Excel', find.byKey(const ValueKey('report-export')));
      final sheet = h.exports.built.single.sheets.single;
      expect(
        [for (final c in sheet.columns) c.header],
        ['Branch', 'Rider', 'Orders', 'Order value', 'Delivery fees'],
      );
      expect(
        [for (final r in sheet.rows) r.take(2)],
        [
          ['Maadi', 'Ahmed'],
          ['Zamalek', 'Ahmed'],
        ],
      );
      await h.flushTimers();
    },
  );

  testWidgets('a figure that failed inside a good answer says so with Retry, '
      'never an empty report', (tester) async {
    await pumpReport(
      tester,
      _path,
      on: _answering({'status': 'error', 'error': 'x'}, _ok([])),
    );
    expect(inReport(find.text('Retry')), findsOne);
    expect(find.textContaining('No delivered orders'), findsNothing);
  });

  testWidgets('nothing delivered says so', (tester) async {
    await pumpReport(
      tester,
      _path,
      on: _answering(_ok([]), _ok([_row(0, 0, 0)])),
    );
    expect(
      find.text(
        'No delivered orders in these dates. Orders still out with a rider '
        'show here once they are counted at the till.',
      ),
      findsOne,
    );
  });

  testWidgets('pointing at the tab warms its figures: opening it asks nothing '
      'more', (tester) async {
    final h = await pumpReport(tester, '/reports/people?tab=waiters');
    expect(h.server.callsTo(_query, method: 'POST'), isEmpty);
    await openTab(h, 'Riders');
    expect(h.server.callsTo(_query, method: 'POST'), hasLength(1));
  });

  for (final (branchId, shot) in [
    (SeedIds.zamalek, 'riders-report'),
    (null, 'riders-report-all'),
  ]) {
    for (final (size, lang) in [
      for (final s in [DashSize.phone, DashSize.desktop])
        for (final l in ['en', 'ar']) (s, l),
    ]) {
      testWidgets('it fits, $shot ${size.name} $lang', (tester) async {
        final h = await pumpReport(
          tester,
          _path,
          size: size,
          locale: lang,
          branchId: branchId,
        );
        // The server's English word is said in the reader's language.
        expect(find.text(h.t('reports.people.noRider')), findsOne);
        // Two branches have an Ahmed.
        expect(
          find.text('Ahmed Fathy'),
          findsNWidgets(branchId == null ? 2 : 1),
        );
        // The fees are in sight without sliding the table.
        final fees = tester.getRect(
          find.text(h.t('reports.names.deliveryFees').toUpperCase()),
        );
        final card = tester.getRect(find.byType(DashSheetTable));
        expect(fees.left, greaterThanOrEqualTo(card.left));
        expect(fees.right, lessThanOrEqualTo(card.right));
        await h.shot('fl-dash/$shot');
      });
    }
  }
}
