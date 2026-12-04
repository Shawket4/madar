// THE pager (DashPagination) over madar-paging through the bridge: the wide
// and narrow layouts, Arabic, "Go to page", and a rows-per-page pick that
// keeps the first row on screen and is one choice for every list.
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_kit/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _rows = [for (var i = 1; i <= 1240; i++) 'Row $i'];

/// A client-paged list of 1,240 rows.
Widget _list({int? initial, double? width, int tables = 1}) => DashPageSizeHost(
  initial: initial,
  child: Scaffold(
    body: SingleChildScrollView(
      child: Center(
        child: SizedBox(
          width: width,
          child: Column(
            children: [
              for (var t = 0; t < tables; t++)
                DashDataTable<String>(
                  key: ValueKey('table-$t'),
                  columns: [
                    DashColumn<String>(
                      id: 'n$t',
                      label: 'Name',
                      text: (s) => s,
                    ),
                  ],
                  rows: _rows,
                  rowKey: (s) => s,
                ),
            ],
          ),
        ),
      ),
    ),
  ),
);

List<String> _cells(WidgetTester tester) => [
  for (final e in find.byType(DashPagination).evaluate().take(1))
    for (final k
        in find
            .descendant(
              of: find.byWidget(e.widget),
              matching: find.byWidgetPredicate(
                (w) =>
                    w.key is ValueKey<String> &&
                    ((w.key! as ValueKey<String>).value.startsWith(
                          'pager-page-',
                        ) ||
                        (w.key! as ValueKey<String>).value.startsWith(
                          'pager-gap-',
                        )),
              ),
            )
            .evaluate())
      (k.widget.key! as ValueKey<String>).value.startsWith('pager-gap-')
          ? '…'
          : (k.widget.key! as ValueKey<String>).value.substring(11),
];

/// Scrolls to [f] (the pager sits under the rows) and taps it.
Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Future<void> _pickSize(WidgetTester tester, int size) async {
  await _tap(tester, find.byKey(const ValueKey('pager-size')).first);
  await _tap(tester, find.text('$size').last);
}

void main() {
  test('the rule is the bridge\'s: sizes, default, window, go-to, large', () {
    expect(DashPaging.sizes, [10, 25, 50, 100, 200]);
    expect(DashPaging.defaultSize, 25);
    expect(DashPaging.normalize(20), 25);
    expect(DashPaging.resize(3, 25, 10), 6);
    expect(DashPaging.goTo('٥١', 50), 50);
    expect(DashPaging.goTo('2.5', 50), isNull);
    expect(DashPaging.view(page: 3, size: 25, total: 1240).window, [
      1, 2, 3, 4, 5, 0, 50, //
    ]);
    // The threshold is the rule's own number (it has moved once already).
    final at = DashPaging.largeExportRows;
    expect(DashPaging.isLargeExport(at - 1), isFalse);
    expect(DashPaging.isLargeExport(at), isTrue);
  });

  testWidgets('wide: rows per page, the range, numbered pages with a gap, '
      'Go to page', (tester) async {
    await pumpDashApp(tester, _list());
    expect(find.byKey(const ValueKey('pager-wide')), findsOneWidget);
    expect(find.text('Rows per page'), findsOneWidget);
    expect(dashPagerLabel(tester), '1–25 of 1,240');
    expect(_cells(tester), ['1', '2', '3', '4', '5', '…', '50']);
    expect(find.text('Go to page'), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('pager-page-3')));
    expect(dashPagerLabel(tester), '51–75 of 1,240');
    expect(find.text('Row 51'), findsOneWidget);
    expect(find.text('Row 50'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow (a phone): rows per page, Page X of Y, previous and '
      'next only', (tester) async {
    await pumpDashApp(tester, _list(), size: DashSize.phone);
    expect(find.byKey(const ValueKey('pager-narrow')), findsOneWidget);
    expect(find.byKey(const ValueKey('pager-size')), findsOneWidget);
    expect(dashPagerLabel(tester), 'Page 1 of 50');
    expect(_cells(tester), isEmpty);
    expect(find.byKey(const ValueKey('pager-goto')), findsNothing);
    await _tap(tester, find.bySemanticsLabel('Next'));
    expect(dashPagerLabel(tester), 'Page 2 of 50');
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow too when its own row is tight on a wide screen', (
    tester,
  ) async {
    await pumpDashApp(tester, _list(width: 500));
    expect(find.byKey(const ValueKey('pager-narrow')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Arabic: mirrored, Arabic words, Western figures kept whole', (
    tester,
  ) async {
    await pumpDashApp(tester, _list(), lang: 'ar');
    expect(find.text('عدد الصفوف في الصفحة'), findsOneWidget);
    expect(dashPagerLabel(tester), '1–25 من 1,240');
    // The figures are isolated left-to-right inside the Arabic sentence.
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('pager-range'))).data,
      contains('\u20661–25\u2069'),
    );
    // Right-to-left: Previous sits on the reading-start side (the right),
    // page 1 to the right of page 2.
    final prev = tester.getCenter(find.bySemanticsLabel('السابق'));
    final next = tester.getCenter(find.bySemanticsLabel('التالي'));
    expect(prev.dx, greaterThan(next.dx));
    expect(
      tester.getCenter(find.byKey(const ValueKey('pager-page-1'))).dx,
      greaterThan(
        tester.getCenter(find.byKey(const ValueKey('pager-page-2'))).dx,
      ),
    );
    await _tap(tester, find.bySemanticsLabel('التالي'));
    expect(dashPagerLabel(tester), '26–50 من 1,240');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Go to page: a number goes there (clamped, Arabic digits too); '
      'anything else is refused and the list stays', (tester) async {
    await pumpDashApp(tester, _list());
    final field = find.descendant(
      of: find.byKey(const ValueKey('pager-goto')),
      matching: find.byType(EditableText),
    );
    Future<void> go(String typed) async {
      await tester.enterText(field, typed);
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();
    }

    await go('7');
    expect(dashPagerLabel(tester), '151–175 of 1,240');
    expect(tester.widget<EditableText>(field).controller.text, isEmpty);

    await go('abc');
    expect(find.text('Enter a page number'), findsOneWidget);
    expect(dashPagerLabel(tester), '151–175 of 1,240');
    // Typing again clears the error.
    await tester.enterText(field, '٣');
    await tester.pump();
    expect(find.text('Enter a page number'), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(dashPagerLabel(tester), '51–75 of 1,240');

    await go('999');
    expect(dashPagerLabel(tester), '1,226–1,240 of 1,240');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a rows-per-page pick keeps the first row on screen and is one '
      'choice for every list', (tester) async {
    await pumpDashApp(tester, _list(tables: 2));
    // The first list on page 3 at 25: rows 51–75.
    await _tap(tester, find.byKey(const ValueKey('pager-page-3')).first);
    expect(find.text('Row 51'), findsOneWidget);
    await _pickSize(tester, 10);
    // Row 51 is still the first row: page 6 at 10.
    final ranges = tester
        .widgetList<Text>(find.byKey(const ValueKey('pager-range')))
        .map((t) => t.data!.replaceAll(RegExp('[\u2066\u2069]'), ''))
        .toList();
    expect(ranges, ['51–60 of 1,240', '1–10 of 1,240']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a short list on one page carries no pager', (tester) async {
    await pumpDashApp(
      tester,
      Scaffold(
        body: DashDataTable<String>(
          columns: [DashColumn<String>(id: 'n', label: 'Name', text: (s) => s)],
          rows: _rows.take(10).toList(),
          rowKey: (s) => s,
        ),
      ),
    );
    expect(find.byType(DashPagination), findsNothing);
  });
}
