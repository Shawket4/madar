import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_kit/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

class _Order {
  const _Order(this.id, this.name, this.total);
  final String id;
  final String name;
  final int total;
}

final _rows = [
  for (var i = 0; i < 23; i++)
    _Order(
      'o$i',
      'Order ${String.fromCharCode(65 + (i * 7) % 26)}$i',
      (i * 37) % 100,
    ),
];

List<DashColumn<_Order>> _cols() => [
  DashColumn<_Order>(
    id: 'name',
    label: 'Name',
    text: (o) => o.name,
    sortValue: (o) => o.name,
  ),
  DashColumn<_Order>(
    id: 'total',
    label: 'Total',
    text: (o) => '${o.total}',
    sortValue: (o) => o.total,
    numeric: true,
  ),
];

Widget _table({
  List<_Order>? rows,
  ValueChanged<_Order>? onTap,
  bool Function(_Order)? tappable,
  bool selectable = false,
  bool loading = false,
  String? error,
  VoidCallback? onRetry,
  String? search,
  ValueChanged<Set<Object>>? onSelection,
  Widget Function(BuildContext, List<_Order>, VoidCallback)? bulk,
}) => DashPageSizeHost(
  initial: 10,
  child: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: DashDataTable<_Order>(
        columns: _cols(),
        rows: rows ?? _rows,
        rowKey: (o) => o.id,
        onRowTap: onTap,
        rowTappable: tappable,
        selectable: selectable,
        loading: loading,
        errorMessage: error,
        onRetry: onRetry,
        searchPlaceholder: search,
        onSelectionChanged: onSelection,
        bulkActions: bulk,
      ),
    ),
  ),
);

void main() {
  testWidgets('pages ten at a time with the range, previous and next', (
    tester,
  ) async {
    await pumpDashApp(tester, _table());
    expect(dashPagerLabel(tester), '1–10 of 23');
    expect(find.text(_rows[0].name), findsOneWidget);
    expect(find.text(_rows[10].name), findsNothing);
    await tester.tap(find.bySemanticsLabel('Next'));
    await tester.pumpAndSettle();
    expect(dashPagerLabel(tester), '11–20 of 23');
    expect(find.text(_rows[10].name), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Next'));
    await tester.pumpAndSettle();
    expect(dashPagerLabel(tester), '21–23 of 23');
    expect(find.text(_rows[22].name), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Previous'));
    await tester.pumpAndSettle();
    expect(dashPagerLabel(tester), '11–20 of 23');
  });

  testWidgets('no pager for a single page', (tester) async {
    await pumpDashApp(tester, _table(rows: _rows.take(4).toList()));
    expect(find.byType(DashPagination), findsNothing);
  });

  testWidgets('a header tap sorts ascending, then descending, then ascending', (
    tester,
  ) async {
    await pumpDashApp(tester, _table());
    List<int> totalsOnPage() => [
      for (final o in _rows)
        if (find.text(o.name).evaluate().isNotEmpty) o.total,
    ];
    await tester.tap(find.bySemanticsLabel('Total'));
    await tester.pumpAndSettle();
    final asc = [..._rows]..sort((a, b) => a.total.compareTo(b.total));
    expect(find.text(asc.first.name), findsOneWidget);
    expect(totalsOnPage().length, 10);
    expect(totalsOnPage().every((t) => t <= asc[9].total), isTrue);

    await tester.tap(find.bySemanticsLabel('Total'));
    await tester.pumpAndSettle();
    expect(find.text(asc.last.name), findsOneWidget);
    expect(
      totalsOnPage().every((t) => t >= asc[asc.length - 10].total),
      isTrue,
    );

    await tester.tap(find.bySemanticsLabel('Total'));
    await tester.pumpAndSettle();
    expect(find.text(asc.first.name), findsOneWidget);
  });

  for (final amount in ['EGP 700.00', 'EGP 1,234,567.89']) {
    testWidgets('an amount is never cut on a tablet: $amount', (tester) async {
      Widget cell(BuildContext context, String s) =>
          Text(dashFigure(s), maxLines: 1, softWrap: false);
      await pumpDashApp(
        tester,
        Scaffold(
          body: DashDataTable<String>(
            rows: [amount],
            rowKey: (r) => r,
            columns: [
              DashColumn(id: 'name', label: 'Name', text: (_) => 'Omar'),
              for (var i = 0; i < 6; i++)
                DashColumn(
                  id: 'type$i',
                  label: 'Type $i',
                  numeric: true,
                  text: (r) => r,
                ),
              DashColumn(
                id: 'total',
                label: 'Total',
                numeric: true,
                figure: (r) => r,
                cell: cell,
              ),
              DashColumn(
                id: 'fixed',
                label: 'Fixed',
                numeric: true,
                width: 112,
                figure: (r) => r,
                cell: cell,
              ),
            ],
          ),
        ),
        size: DashSize.tablet,
      );
      final written = find.byWidgetPredicate(
        (w) => w is RichText && w.text.toPlainText().contains(amount),
      );
      expect(written, findsNWidgets(8));
      for (final p in tester.renderObjectList<RenderParagraph>(written)) {
        expect(
          p.getMaxIntrinsicWidth(double.infinity),
          lessThanOrEqualTo(p.size.width + 0.5),
        );
      }
    });
  }

  testWidgets('server sort is reported, not applied', (tester) async {
    DashSort? got;
    await pumpDashApp(
      tester,
      Scaffold(
        body: DashDataTable<_Order>(
          columns: _cols(),
          rows: _rows.take(5).toList(),
          rowKey: (o) => o.id,
          sort: const DashSort('name'),
          onSortChanged: (s) => got = s,
        ),
      ),
    );
    await tester.tap(find.bySemanticsLabel('Name'));
    expect(got, const DashSort('name', descending: true));
    await tester.tap(find.bySemanticsLabel('Total'));
    expect(got, const DashSort('total'));
  });

  testWidgets('server paging hands the page to the caller', (tester) async {
    var page = 0;
    await pumpDashApp(
      tester,
      DashPageSizeHost(
        initial: 10,
        child: StatefulBuilder(
          builder: (context, set) => Scaffold(
            body: DashDataTable<_Order>(
              columns: _cols(),
              rows: _rows.skip(page * 10).take(10).toList(),
              rowKey: (o) => o.id,
              pageIndex: page,
              total: 23,
              onPageChanged: (p) => set(() => page = p),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.bySemanticsLabel('Next'));
    await tester.pumpAndSettle();
    expect(page, 1);
    expect(dashPagerLabel(tester), '11–20 of 23');
    expect(find.text(_rows[10].name), findsOneWidget);
  });

  testWidgets('row tap opens the record; a window of rows widens when paged '
      'past, and keeps the page', (tester) async {
    _Order? opened;
    var held = 10;
    var widened = 0;
    await pumpDashApp(
      tester,
      DashPageSizeHost(
        initial: 10,
        child: StatefulBuilder(
          builder: (context, set) => Scaffold(
            body: SingleChildScrollView(
              child: DashDataTable<_Order>(
                columns: _cols(),
                rows: _rows.take(held).toList(),
                rowKey: (o) => o.id,
                onRowTap: (o) => opened = o,
                more: DashRowWindow(
                  hasMore: held < _rows.length,
                  onMore: () => set(() {
                    widened++;
                    held = 23;
                  }),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text(_rows[1].name));
    expect(opened, _rows[1]);
    // The total is not known while more rows exist: no "of".
    expect(dashPagerLabel(tester), '1–10');
    await tester.tap(find.bySemanticsLabel('Next'));
    await tester.pumpAndSettle();
    expect(widened, 1);
    expect(dashPagerLabel(tester), '11–20 of 23');
    expect(find.text(_rows[10].name), findsOneWidget);
  });

  testWidgets('selection: a row, select all, the bulk bar, clear', (
    tester,
  ) async {
    Set<Object> sel = {};
    List<_Order> bulkGot = [];
    await pumpDashApp(
      tester,
      _table(
        selectable: true,
        onSelection: (s) => sel = s,
        bulk: (context, selected, clear) {
          bulkGot = selected;
          return DashButton(label: 'Approve', onPressed: clear);
        },
      ),
    );
    expect(find.text('Approve'), findsNothing);
    await tester.tap(find.bySemanticsLabel('Select row').at(1));
    await tester.pumpAndSettle();
    expect(sel, {'o1'});
    expect(find.text('1 selected'), findsOneWidget);
    expect(bulkGot.map((o) => o.id), ['o1']);

    await tester.tap(find.bySemanticsLabel('Select all'));
    await tester.pumpAndSettle();
    expect(sel.length, 10);
    expect(find.text('10 selected'), findsOneWidget);

    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(sel, isEmpty);
    expect(find.text('Approve'), findsNothing);
  });

  testWidgets('a row checkbox never opens the row', (tester) async {
    _Order? opened;
    await pumpDashApp(
      tester,
      _table(selectable: true, onTap: (o) => opened = o),
    );
    await tester.tap(find.bySemanticsLabel('Select row').first);
    await tester.pumpAndSettle();
    expect(opened, isNull);
  });

  testWidgets('the Columns menu hides and shows a column', (tester) async {
    await pumpDashApp(
      tester,
      Scaffold(
        body: DashDataTable<_Order>(
          rows: _rows.take(3).toList(),
          rowKey: (o) => o.id,
          columns: [
            ..._cols(),
            // From seven columns there is something to choose.
            for (var i = 0; i < 5; i++)
              DashColumn(id: 'x$i', label: 'X$i', text: (_) => '-'),
          ],
        ),
      ),
    );
    expect(find.text('TOTAL'), findsOneWidget);
    await tester.tap(find.text('Columns'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Total').first);
    await tester.pumpAndSettle();
    expect(find.text('TOTAL'), findsNothing);
    await tester.tap(find.bySemanticsLabel('Total').first);
    await tester.pumpAndSettle();
    expect(find.text('TOTAL'), findsOneWidget);
  });

  testWidgets('search filters the rows on their text', (tester) async {
    await pumpDashApp(tester, _table(search: 'Search orders'));
    await tester.enterText(find.byType(TextField).first, _rows[13].name);
    await tester.pumpAndSettle();
    expect(find.text(_rows[13].name), findsNWidgets(2));
    expect(find.text(_rows[0].name), findsNothing);
    expect(find.byType(DashPagination), findsNothing);
  });

  testWidgets('loading draws skeleton rows, never the empty state', (
    tester,
  ) async {
    await pumpDashApp(tester, _table(rows: const [], loading: true));
    expect(find.text('NAME'), findsOneWidget);
    expect(find.text('No results found'), findsNothing);
  });

  testWidgets('an error shows its words and Retry instead of an empty table', (
    tester,
  ) async {
    var retried = 0;
    await pumpDashApp(
      tester,
      _table(rows: const [], error: 'Network down', onRetry: () => retried++),
    );
    expect(find.text('Network down'), findsOneWidget);
    expect(find.text("Couldn't load this"), findsOneWidget);
    expect(find.text('No results found'), findsNothing);
    await tester.tap(find.text('Retry'));
    expect(retried, 1);
  });

  testWidgets('a manual Retry keeps the error on screen and spins its button', (
    tester,
  ) async {
    Widget table({required bool retrying}) => Scaffold(
      body: DashDataTable<_Order>(
        columns: _cols(),
        rows: const [],
        rowKey: (o) => o.id,
        // The page refetches: loading AND retrying.
        loading: retrying,
        retrying: retrying,
        errorMessage: 'Network down',
        onRetry: () {},
      ),
    );
    await pumpDashApp(tester, table(retrying: true));
    expect(find.text('Network down'), findsOneWidget, reason: 'no skeleton');
    expect(find.text('NAME'), findsNothing);
    final retry = find.ancestor(
      of: find.text('Retry'),
      matching: find.byType(DashButton),
    );
    expect(tester.widget<DashButton>(retry).loading, isTrue);
    expect(
      find.descendant(
        of: retry,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );

    await tester.pumpWidget(dashTestApp(child: table(retrying: false)));
    expect(tester.widget<DashButton>(retry).loading, isFalse);
  });

  testWidgets('free text reads in its own direction inside an Arabic table', (
    tester,
  ) async {
    await pumpDashApp(
      tester,
      Scaffold(
        body: DashDataTable<String>(
          columns: [
            DashColumn<String>(id: 'name', label: 'المورد', text: (s) => s),
          ],
          rows: const ['.Delta Dairy Co', 'ألبان الدلتا', '1042'],
          rowKey: (s) => s,
        ),
      ),
      lang: 'ar',
    );
    TextDirection? dirOf(String s) =>
        tester.renderObject<RenderParagraph>(find.text(s)).textDirection;
    expect(dirOf('.Delta Dairy Co'), TextDirection.ltr);
    expect(dirOf('ألبان الدلتا'), TextDirection.rtl);
    expect(dirOf('1042'), TextDirection.rtl, reason: 'no letter: the line');
    // Still at the column's start: the right edge in Arabic.
    final latin = tester.getRect(find.text('.Delta Dairy Co'));
    final arabic = tester.getRect(find.text('ألبان الدلتا'));
    expect(latin.right, moreOrLessEquals(arabic.right, epsilon: 1));
  });

  testWidgets('an empty list draws the empty state', (tester) async {
    await pumpDashApp(tester, _table(rows: const []));
    expect(find.text('No results found'), findsOneWidget);
  });

  testWidgets('a phone draws a card per row with label/value pairs', (
    tester,
  ) async {
    _Order? opened;
    await pumpDashApp(
      tester,
      _table(rows: _rows.take(3).toList(), onTap: (o) => opened = o),
      size: DashSize.phone,
    );
    expect(find.text('NAME'), findsNothing);
    expect(find.text('Total'), findsNWidgets(3));
    await tester.tap(find.text(_rows[2].name));
    expect(opened, _rows[2]);
  });

  testWidgets('rowTappable: a row that opens nothing is plain, on a desktop '
      'and on a phone (the web\'s isRowClickable)', (tester) async {
    for (final size in [DashSize.desktop, DashSize.phone]) {
      final opened = <_Order>[];
      await pumpDashApp(
        tester,
        _table(
          rows: _rows.take(3).toList(),
          onTap: opened.add,
          tappable: (o) => o != _rows[1],
        ),
        size: size,
      );
      final pressables = find.byWidgetPredicate(
        (w) => w.runtimeType.toString().startsWith('DashPressable'),
      );
      Finder pressable(_Order o) =>
          find.ancestor(of: find.text(o.name), matching: pressables);
      expect(pressable(_rows[1]), findsNothing, reason: '$size');
      expect(pressable(_rows[0]), findsWidgets, reason: '$size');
      await tester.tap(find.text(_rows[1].name));
      await tester.tap(find.text(_rows[2].name));
      expect(opened, [_rows[2]], reason: '$size');
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('Arabic: the pager reads in Arabic and next still goes forward', (
    tester,
  ) async {
    await pumpDashApp(tester, _table(), lang: 'ar');
    expect(dashPagerLabel(tester), '1–10 من 23');
    await tester.tap(find.bySemanticsLabel('التالي'));
    await tester.pumpAndSettle();
    expect(dashPagerLabel(tester), '11–20 من 23');
  });

  testWidgets(
    'narrower than its columns, the table scrolls sideways instead of overflowing',
    (tester) async {
      await pumpDashApp(
        tester,
        Scaffold(
          body: DashDataTable<_Order>(
            columns: [
              for (var i = 0; i < 9; i++)
                DashColumn<_Order>(
                  id: 'c$i',
                  label: 'Column $i',
                  text: (o) => o.name,
                  width: 160,
                ),
            ],
            rows: _rows.take(3).toList(),
            rowKey: (o) => o.id,
          ),
        ),
        size: DashSize.tablet,
      );
      expect(tester.takeException(), isNull);
      final scroll = find.byWidgetPredicate(
        (w) =>
            w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
      );
      expect(scroll, findsOneWidget);
      expect(find.text('COLUMN 8'), findsOneWidget);
      await tester.drag(scroll, const Offset(-600, 0));
      await tester.pump();
      expect(
        tester.getRect(find.text('COLUMN 8')).right,
        lessThan(DashSize.tablet.size.width),
      );
    },
  );

  testWidgets('with expand, the header stays while the rows scroll under it', (
    tester,
  ) async {
    await pumpDashApp(
      tester,
      Scaffold(
        body: SizedBox(
          height: 400,
          child: DashDataTable<_Order>(
            columns: _cols(),
            rows: _rows,
            rowKey: (o) => o.id,
            expand: true,
          ),
        ),
      ),
    );
    final headerTop = tester.getRect(find.text('NAME')).top;
    await tester.drag(find.text(_rows[3].name), const Offset(0, -300));
    await tester.pump();
    expect(tester.getRect(find.text('NAME')).top, headerTop);
    expect(find.text(_rows[0].name), findsNothing);
  });
}
