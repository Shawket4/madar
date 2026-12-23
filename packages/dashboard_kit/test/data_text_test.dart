// Words that come from data keep their own order in an Arabic page, wherever
// the kit draws them: "26 July St" starts with its 26.
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_kit/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const _place = '26 July St, Zamalek, Cairo';
const _name = '7 Seas Cold Brew 500';
const _arabic = '26 يوليو، الزمالك';

/// Where on screen the letter at [i] of [text] is.
double _x(WidgetTester tester, String text, int i, {Finder? within}) {
  final found = find.descendant(
    of: within == null
        ? find.text(text)
        : find.descendant(of: within, matching: find.text(text)),
    matching: find.byType(RichText),
    matchRoot: true,
  );
  final line = tester.renderObject<RenderParagraph>(found.first);
  final box = line
      .getBoxesForSelection(TextSelection(baseOffset: i, extentOffset: i + 1))
      .single;
  return line.localToGlobal(box.toRect().center).dx;
}

void _reads(WidgetTester tester, String text, {Finder? within}) {
  final first = _x(tester, text, 0, within: within);
  final last = _x(tester, text, text.length - 1, within: within);
  expect(
    text == _arabic ? first > last : first < last,
    isTrue,
    reason: '"$text" starts at $first and ends at $last',
  );
}

DashDataTable<String> _table({DashCards<String>? cards}) =>
    DashDataTable<String>(
      rows: const [_name],
      rowKey: (r) => r,
      cards: cards,
      columns: [
        DashColumn(
          id: 'name',
          label: 'الاسم',
          phone: DashPhoneRole.title,
          minWidth: 220,
          text: (r) => r,
        ),
        DashColumn(
          id: 'place',
          label: 'العنوان',
          minWidth: 260,
          text: (r) => _place,
        ),
      ],
    );

void main() {
  Future<void> show(
    WidgetTester tester,
    Widget child, {
    DashSize size = DashSize.desktop,
  }) async {
    await pumpDashApp(
      tester,
      Scaffold(body: SingleChildScrollView(child: child)),
      size: size,
      lang: 'ar',
    );
    await tester.pumpAndSettle();
  }

  for (final size in [DashSize.phone, DashSize.desktop]) {
    testWidgets('a page title and the line under it, ${size.name}', (
      tester,
    ) async {
      await pumpDashApp(
        tester,
        const Scaffold(
          body: DashListPage(
            title: _name,
            description: _place,
            child: SizedBox(),
          ),
        ),
        size: size,
        lang: 'ar',
      );
      await tester.pumpAndSettle();
      _reads(tester, _name);
      _reads(tester, _place);
      // Both still start at the page's right edge.
      expect(
        tester.getTopRight(find.text(_place)).dx,
        closeTo(tester.getTopRight(find.text(_name)).dx, 1),
      );
    });

    testWidgets('a table on ${size.name}', (tester) async {
      await show(tester, _table(), size: size);
      _reads(tester, _name);
      _reads(tester, _place);
    });
  }

  testWidgets('a card', (tester) async {
    await show(tester, _table(cards: const DashCards()));
    _reads(tester, _name);
    _reads(tester, _place);
  });

  testWidgets('a list row, a panel, a sheet table, an option', (tester) async {
    await show(
      tester,
      Column(
        children: [
          const DashListRow(title: _name, meta: _place, value: '3 Bags'),
          const DashSheetTable(
            columns: [DashSheetColumn('الصنف'), DashSheetColumn('العنوان')],
            rows: [
              DashSheetRow([_arabic, '5 Bags of Beans']),
            ],
          ),
          DashSelectField<int>(
            value: 1,
            options: const [DashOption(value: 1, label: '1 Kilo Bag')],
            onChanged: (_) {},
          ),
        ],
      ),
    );
    for (final s in [
      _name,
      _place,
      '3 Bags',
      _arabic,
      '5 Bags of Beans',
      '1 Kilo Bag',
    ]) {
      _reads(tester, s);
    }
    await tester.tap(find.byType(DashSelectTrigger));
    await tester.pumpAndSettle();
    _reads(tester, '1 Kilo Bag', within: find.byType(DashOptionList<int>));
  });

  testWidgets('a dialog named after a record', (tester) async {
    await show(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => DashDialog.show<void>(
            context,
            builder: (_) => const DashDialog(
              title: _name,
              description: _place,
              children: [SizedBox()],
            ),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    _reads(tester, _name);
    _reads(tester, _place);
  });
}
