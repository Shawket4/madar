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

/// Where on screen the letters of [text] are (a cut one has none).
List<double> _letters(WidgetTester tester, String text, Finder? within) {
  final found = find.descendant(
    of: within == null
        ? find.text(text)
        : find.descendant(of: within, matching: find.text(text)),
    matching: find.byType(RichText),
    matchRoot: true,
  );
  final line = tester.renderObject<RenderParagraph>(found.first);
  return [
    for (var i = 0; i < text.length; i++)
      for (final box in line.getBoxesForSelection(
        TextSelection(baseOffset: i, extentOffset: i + 1),
      ))
        line.localToGlobal(box.toRect().center).dx,
  ];
}

void _reads(WidgetTester tester, String text, {Finder? within}) {
  final x = _letters(tester, text, within);
  expect(x.length, greaterThan(5), reason: text);
  expect(
    text == _arabic ? x.first > x.last : x.first < x.last,
    isTrue,
    reason: '"$text" starts at ${x.first} and ends at ${x.last}',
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

  testWidgets('a line of several runs the page\'s way, each part in its own', (
    tester,
  ) async {
    await show(tester, const DashDataText('7 Seas Bar · كاشير · Zamalek'));
    final shown = tester.widget<Text>(find.textContaining('كاشير')).data!;
    final line = tester.renderObject<RenderParagraph>(
      find.descendant(of: find.text(shown), matching: find.byType(RichText)),
    );
    // By place in the text itself: the marks that hold a part together may
    // have a box of their own.
    double at(String s) {
      final i = shown.indexOf(s);
      return line
          .getBoxesForSelection(
            TextSelection(baseOffset: i, extentOffset: i + 1),
          )
          .single
          .toRect()
          .center
          .dx;
    }

    expect(
      at('7'),
      lessThan(at('Bar')),
      reason: 'the first part keeps its order',
    );
    expect(at('7'), greaterThan(at('كاشير')), reason: 'and comes first');
    expect(at('كاشير'), greaterThan(at('Zamalek')));
    expect(find.bySemanticsLabel('7 Seas Bar · كاشير · Zamalek'), findsOne);
  });

  testWidgets('a dot inside a part isolated already is left alone: the '
      'brackets stay around their words', (tester) async {
    const account = '\u20681000 · Cash (Bar)\u2069';
    await show(tester, const DashDataText('حساب ($account) · نشط'));
    expect(find.text('حساب ($account) · نشط'), findsOne);
    await show(tester, const DashDataText('$account · نشط'));
    final shown = tester.widget<Text>(find.textContaining('Cash')).data!;
    expect(
      '\u2068'.allMatches(shown).length,
      '\u2069'.allMatches(shown).length,
    );
    expect(shown, contains(account));
  });
}
