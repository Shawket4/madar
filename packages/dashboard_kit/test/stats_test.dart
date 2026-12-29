// DashLedgerStrip columns by window width, equal-height rows, the corner
// action; DashStatCard's skeleton in a narrow card.
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_kit/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

List<DashLedgerItem> _items({Widget? action, bool firstLoading = false}) => [
  DashLedgerItem(
    key: 'rev',
    label: 'Revenue',
    value: 452865,
    loading: firstLoading,
  ),
  const DashLedgerItem(key: 'tax', label: 'Tax', value: 6300),
  DashLedgerItem(
    key: 'items',
    label: 'Items sold',
    icon: 'shopping-basket',
    value: 1284,
    action: action,
  ),
  const DashLedgerItem(key: 'void', label: 'Voided', value: 3),
];

Rect _card(WidgetTester tester, String key) =>
    tester.getRect(find.byKey(ValueKey(key)));

void main() {
  // Real faces: whether a label is cut depends on its real width.
  setUpAll(loadDashFonts);

  testWidgets('the web lg: four across at a 1024 window, even in 800 px', (
    tester,
  ) async {
    await pumpDashApp(
      tester,
      Scaffold(
        body: SizedBox(width: 800, child: DashLedgerStrip(items: _items())),
      ),
      size: DashSize.tablet,
    );
    final tops = {
      for (final k in ['rev', 'tax', 'items', 'void']) _card(tester, k).top,
    };
    expect(tops, hasLength(1), reason: 'one row');

    // Below the window's lg the same strip is two by two.
    tester.view.physicalSize = const Size(900, 768) * DashSize.pixelRatio;
    await tester.pump();
    expect(_card(tester, 'items').top, greaterThan(_card(tester, 'rev').top));
  });

  for (final scale in [1.0, 1.3, 2.0]) {
    testWidgets('a figure is whole at the phone text size $scale', (
      tester,
    ) async {
      await pumpDashApp(
        tester,
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: DashLedgerStrip(
                items: [
                  for (final key in ['rev', 'tax'])
                    DashLedgerItem(
                      key: key,
                      label: 'Revenue',
                      value: 123456789,
                      format: DashStatFormat.money,
                    ),
                ],
              ),
            ),
          ),
        ),
        size: DashSize.phone,
      );
      await tester.pumpAndSettle();
      final figure = find.descendant(
        of: find.byKey(const ValueKey('rev')),
        matching: find.byType(DashAnimatedNumber),
      );
      final p = tester.renderObject<RenderParagraph>(
        find.descendant(of: figure, matching: find.byType(RichText)),
      );
      final need = p.getMaxIntrinsicWidth(double.infinity);
      expect(need, lessThanOrEqualTo(p.size.width + 0.5));
      if (scale < 2) {
        // It took a shorter form or a smaller size that fits as it is.
        final slot = find.ancestor(
          of: figure,
          matching: find.byType(FittedBox),
        );
        expect(need, lessThanOrEqualTo(tester.getSize(slot).width + 0.5));
      }
    });
  }

  testWidgets('six figures beside the sidebar on a tablet sit three across', (
    tester,
  ) async {
    Widget strip(double width) => Scaffold(
      body: SizedBox(
        width: width,
        child: DashLedgerStrip(
          items: [
            for (var i = 0; i < 6; i++)
              DashLedgerItem(key: '$i', label: 'Taxable sales', value: i),
          ],
        ),
      ),
    );
    await pumpDashApp(tester, strip(704), size: DashSize.tablet);
    expect(_card(tester, '2').top, _card(tester, '0').top);
    expect(_card(tester, '3').top, greaterThan(_card(tester, '0').top));
    // The desktop's page keeps them in one row.
    await pumpDashApp(tester, strip(1120));
    expect(_card(tester, '5').top, _card(tester, '0').top);
  });

  testWidgets('cards in a row share one height (a skeleton, large text)', (
    tester,
  ) async {
    await pumpDashApp(
      tester,
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
        child: Scaffold(
          body: DashLedgerStrip(items: _items(firstLoading: true)),
        ),
      ),
    );
    final heights = {
      for (final k in ['rev', 'tax', 'items', 'void']) _card(tester, k).height,
    };
    expect(heights, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a 44 pt corner action: no taller card, the label not cut', (
    tester,
  ) async {
    var taps = 0;
    final funnel = DashIconButton(
      icon: 'list-filter',
      semanticLabel: 'Exclude items',
      onPressed: () => taps++,
    );
    await pumpDashApp(
      tester,
      Scaffold(
        body: Center(
          child: SizedBox(
            // Six across at 1440: a card about 170 wide.
            width: 360,
            child: Row(
              spacing: 16,
              children: [
                Expanded(
                  child: DashStatCard(
                    key: const ValueKey('with'),
                    label: 'Items sold',
                    icon: 'shopping-basket',
                    value: 1284,
                    dense: true,
                    action: funnel,
                  ),
                ),
                const Expanded(
                  child: DashStatCard(
                    key: ValueKey('without'),
                    label: 'Voided',
                    icon: 'ban',
                    value: 3,
                    dense: true,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(_card(tester, 'with').height, _card(tester, 'without').height);
    final label = tester.renderObject<RenderParagraph>(find.text('Items sold'));
    expect(label.didExceedMaxLines, isFalse, reason: 'not "Items S…"');
    final target = tester.getRect(find.byType(DashIconButton));
    expect(target.size, const Size.square(DashMetrics.target));
    final card = _card(tester, 'with');
    expect(
      card.contains(target.topLeft) &&
          card.contains(target.bottomRight - const Offset(1, 1)),
      isTrue,
    );
    await tester.tap(find.byType(DashIconButton));
    expect(taps, 1);
  });

  testWidgets('three skeleton cards across a phone do not overflow', (
    tester,
  ) async {
    await pumpDashApp(
      tester,
      Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            spacing: 12,
            children: [
              for (var i = 0; i < 3; i++)
                const Expanded(
                  child: DashStatCard(
                    label: 'Orders',
                    icon: 'receipt',
                    loading: true,
                    dense: true,
                  ),
                ),
            ],
          ),
        ),
      ),
      size: DashSize.phone,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a second muted line (note) under the hint; the cards of a row '
      'keep one height when only one has it', (tester) async {
    await pumpDashApp(
      tester,
      const Scaffold(
        body: DashLedgerStrip(
          items: [
            DashLedgerItem(
              key: 'a',
              label: 'Expense',
              value: 10000,
              hint: '3 pay-outs',
              note: '12.5% more than the previous period',
            ),
            DashLedgerItem(
              key: 'b',
              label: 'Bank deposit',
              value: 0,
              hint: '0 pay-outs',
            ),
          ],
        ),
      ),
    );
    expect(find.text('3 pay-outs'), findsOneWidget);
    expect(find.text('12.5% more than the previous period'), findsOneWidget);
    final hint = tester.getRect(find.text('3 pay-outs'));
    final note = tester.getRect(
      find.text('12.5% more than the previous period'),
    );
    expect(note.top, greaterThanOrEqualTo(hint.bottom), reason: 'under it');
    expect(_card(tester, 'a').height, _card(tester, 'b').height);
    expect(tester.takeException(), isNull);
  });
}
