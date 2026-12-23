// The Choices tab, By choice: the per-option price grid under each choice's
// heading, in the choices' order, the options of no choice last under
// "Other"; saving is the page's own (the same override writes as the flat
// "All options" list).
//
// The mock server lists every choice, so "Other" is there only for the add-ons
// of an item's own choice ([_withOwn]).
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/mock/choices_mock.dart'
    show ChoicesBackend;
import 'package:dashboard_catalog_menu/src/pricing/pricing_model.dart';
import 'package:dashboard_catalog_menu/src/choices/choice_draft.dart'
    show ChoiceDraft, DraftOption;
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart' show saveBar;
import 'support.dart';

final String _oat = optionId('milk', 'oat');

Finder _group(String key) => find.byKey(ValueKey('pricing-choice-$key'));

Finder get _bar => saveBar;

Future<void> _save(DashHarness h) =>
    h.tap(find.descendant(of: _bar, matching: find.text('Save')));

Future<void> _addonsTab(DashHarness h) => h.tap(pageText('Choices & add-ons'));

List<Map<String, Object?>> _puts(DashHarness h) => [
  for (final c in h.server.callsTo(overrideT, method: 'PUT'))
    (c.body! as Map).cast<String, Object?>(),
];

/// A server where Extras is one item's own choice: no shared one holds its
/// add-ons.
({MockServer server, MockDb db}) _withOwn() {
  final s = pricingServer();
  s.server.on('GET', '/choices', (req) {
    final b = ChoicesBackend(s.db);
    return MockResponse.ok([
      for (final d in b.all())
        if (d['name'] != 'Extras') b.summary(d),
    ]);
  });
  return s;
}

void main() {
  group('By choice', () {
    testWidgets('is the default: the choice first, then "Other"', (
      tester,
    ) async {
      final h = await pumpPricing(tester, seeded: _withOwn());
      await _addonsTab(h);
      final milk = _group(ChoicesBackend.milkId);
      final other = _group(byChoiceOtherKey);
      expect(milk, findsOneWidget);
      expect(other, findsOneWidget);
      expect(tester.getTopLeft(milk).dy, lessThan(tester.getTopLeft(other).dy));
      expect(
        find.descendant(of: milk, matching: find.text('Milk')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: other, matching: find.text('Other')),
        findsOneWidget,
      );
    });

    testWidgets('an option sits under its choice, the rest under Other', (
      tester,
    ) async {
      final h = await pumpPricing(tester, seeded: _withOwn());
      await _addonsTab(h);
      expect(
        find.descendant(
          of: _group(ChoicesBackend.milkId),
          matching: find.text('Full cream'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _group(ChoicesBackend.milkId),
          matching: cellOf(_oat, 'in_store'),
        ),
        findsOneWidget,
      );
      await reveal(h, pageText('Vanilla syrup'));
      expect(
        find.descendant(
          of: _group(byChoiceOtherKey),
          matching: find.text('Vanilla syrup'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('an edit writes the same override as the flat list', (
      tester,
    ) async {
      final h = await pumpPricing(tester);
      await _addonsTab(h);
      await typePrice(h, _oat, 'in_store', '27');
      await _save(h);
      final grouped = _puts(h).single;
      expect(grouped['target_type'], 'modifier_option');
      expect(grouped['target_id'], _oat);
      expect(grouped['scope'], 'branch');
      expect(grouped['price'], 2700);

      await h.tap(pageText('All add-ons'));
      await typePrice(h, _oat, 'in_store', '28');
      await _save(h);
      final flat = _puts(h).last;
      expect(flat, {...grouped, 'price': 2800});
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('the search narrows the groups', (tester) async {
      final h = await pumpPricing(tester);
      await _addonsTab(h);
      await h.enterText(inPage(find.byType(DashSearchInput)), 'full cream');
      await h.tester.pump(DashSearchInput.listDelay);
      await h.settle();
      expect(_group(ChoicesBackend.milkId), findsOneWidget);
      expect(cellOf(_oat, 'in_store'), findsNothing);
    });

    testWidgets('the view comes back with the page', (tester) async {
      final h = await pumpPricing(tester, seeded: _withOwn());
      await _addonsTab(h);
      await h.tap(pageText('All add-ons'));
      expect(_group(byChoiceOtherKey), findsNothing);
      await h.go('/menu/groups');
      await h.go(pricingPath);
      expect(_group(byChoiceOtherKey), findsNothing);
      await h.tap(pageText('By choice'));
      expect(_group(byChoiceOtherKey), findsOneWidget);
    });
  });

  group('groupByChoice', () {
    const catalog = [
      (id: 'o1', name: 'Oat', price: 1500),
      (id: 'o2', name: 'Soy', price: 1000),
      (id: 'o3', name: 'Loose', price: 100),
    ];

    test('choices in order, options in theirs, the rest last', () {
      final groups = groupByChoice(
        [
          ChoiceDraft(
            id: 'c1',
            name: 'Milk',
            options: [
              DraftOption(id: 'o2'),
              DraftOption(id: 'o1'),
            ],
          ),
        ],
        catalog,
        'en',
        'Other',
      );
      expect([for (final g in groups) g.name], ['Milk', 'Other']);
      expect([for (final o in groups[0].options) o.id], ['o2', 'o1']);
      expect(groups[0].options[0].name, 'Soy');
      expect(groups[0].options[0].price, 1000);
      expect([for (final o in groups[1].options) o.id], ['o3']);
    });

    test('no "Other" when every option has a choice; empty choice hidden', () {
      final groups = groupByChoice(
        [
          ChoiceDraft(
            id: 'c1',
            name: 'All',
            options: [
              DraftOption(id: 'o1'),
              DraftOption(id: 'o2'),
              DraftOption(id: 'o3'),
            ],
          ),
          const ChoiceDraft(id: 'c2', name: 'Empty'),
        ],
        catalog,
        'en',
        'Other',
      );
      expect([for (final g in groups) g.name], ['All']);
    });

    test('Arabic names, and filterByChoice keeps matching rows only', () {
      final groups = groupByChoice(
        [
          ChoiceDraft(
            id: 'c1',
            name: 'Milk',
            nameAr: 'اللبن',
            options: [DraftOption(id: 'o1')],
          ),
        ],
        catalog,
        'ar',
        'أخرى',
      );
      expect(groups.first.name, 'اللبن');
      final hit = filterByChoice(groups, 'soy');
      expect([for (final g in hit) g.name], ['أخرى']);
      expect(hit.first.options.single.id, 'o2');
    });
  });
}
