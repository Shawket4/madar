// The choice editor's number boxes, key by key as a keyboard sends them: a box
// emptied on the way to another number leaves the editor and what was typed
// where they are (Next and Save wait), and "Between" keeps its two boxes while
// they are typed in.
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_core/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

Future<DashHarness> _onAmount(WidgetTester tester) async {
  final h = await pumpChoices(tester);
  await press(h, 'choice-template-sugar');
  await previewSettles(h);
  await press(h, 'choice-next');
  return h;
}

/// The stored choice Extras, on [step].
Future<DashHarness> _onExtras(WidgetTester tester, String step) async {
  final h = await pumpChoices(
    tester,
    path: '/menu/groups?edit=${MenuSeedIds.group('extras')}',
  );
  await press(h, 'choice-review-edit-$step');
  return h;
}

Future<Map<String, Object?>> _saved(DashHarness h) async {
  await previewSettles(h);
  await press(h, 'choice-save');
  final put = h.server.callsTo('/choices/{id}', method: 'PUT').single;
  await h.tester.pump(const Duration(seconds: 5));
  return bodyOf(put);
}

Object? _firstQuantity(Map<String, Object?> doc) =>
    (((doc['options']! as List).first as Map)['recipe'] as List)
        .first['quantity'];

String _shown(DashHarness h, String key) => h.tester
    .state<EditableTextState>(
      find.descendant(of: byKey(key), matching: find.byType(EditableText)),
    )
    .textEditingValue
    .text;

void main() {
  testWidgets('an amount typed over goes on', (tester) async {
    final h = await _onAmount(tester);
    await typeKeys(h, 'choice-amount-max', '8');
    await previewSettles(h);
    expect(canPress(h, 'choice-next'), isTrue);
  });

  for (final (name, half) in const [('emptied', '<'), ('half typed', '0,')]) {
    testWidgets('an amount $name keeps the editor, and Next waits', (
      tester,
    ) async {
      final h = await _onAmount(tester);
      await typeKeys(h, 'choice-amount-max', half);
      await previewSettles(h);
      expect(byKey('choice-amount-max'), findsOneWidget);
      expect(canPress(h, 'choice-next'), isFalse);
      await typeKeys(h, 'choice-amount-max', '8');
      await previewSettles(h);
      expect(_shown(h, 'choice-amount-max'), '8');
      expect(canPress(h, 'choice-next'), isTrue);
    });
  }

  testWidgets('the price of an amount not typed yet does not break the '
      'editor', (tester) async {
    final h = await _onAmount(tester);
    await press(h, 'choice-next');
    await press(h, 'choice-back');
    await typeKeys(h, 'choice-amount-max', '<');
    await press(h, 'choice-rail-prices');
    expect(byKey('choice-price-costs'), findsOneWidget);
    await previewSettles(h);
  });

  testWidgets('a recipe quantity emptied holds Save; 0.015 is saved as '
      'typed', (tester) async {
    final h = await _onExtras(tester, 'stock');
    await h.tap(find.text(h.t('choices.stock.recipe')));
    await press(h, 'choice-recipe-0-add');
    await typeKeys(h, 'choice-recipe-0-qty-0', '<');
    await previewSettles(h);
    expect(canPress(h, 'choice-save'), isFalse);
    await typeKeys(h, 'choice-recipe-0-qty-0', '0.015');
    expect(_firstQuantity(await _saved(h)), 0.015);
  });

  for (final (least, most) in const [('1', '5'), ('1', '10'), ('0', '12')]) {
    testWidgets('"Between $least and $most" is saved as typed', (tester) async {
      final h = await _onExtras(tester, 'options');
      await h.tap(find.text(h.t('choices.options.between')));
      await typeKeys(h, 'choice-pick-min', '<$least');
      await typeKeys(h, 'choice-pick-max', '<$most');
      expect((await _saved(h))['pick'], {
        'min': int.parse(least),
        'max': int.parse(most),
      });
    });
  }
}
