// A choice's price box is saved as typed, key by key as a keyboard sends it:
// a box emptied first, or a comma typed half way, is never refilled with
// 0.00 under the cursor, and Save waits while the box holds no amount.
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_catalog_menu/src/choices/choice_editor_dialog.dart';
import 'package:dashboard_core/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// Focuses the box [key] and types [chars] one key at a time at the cursor;
/// `<` is Backspace.
Future<void> _typeKeys(DashHarness h, String key, String chars) async {
  final editable = find.descendant(
    of: byKey(key),
    matching: find.byType(EditableText),
  );
  await h.tester.ensureVisible(editable);
  await h.tester.tap(editable);
  await h.tester.pump();
  var first = true;
  for (final ch in chars.split('')) {
    final v = h.tester
        .state<EditableTextState>(editable)
        .currentTextEditingValue;
    final sel = first || !v.selection.isValid
        ? TextSelection(baseOffset: 0, extentOffset: v.text.length)
        : v.selection;
    first = false;
    final back = ch == '<';
    final from = back && sel.isCollapsed
        ? (sel.start - 1).clamp(0, v.text.length)
        : sel.start;
    h.tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: v.text.replaceRange(from, sel.end, back ? '' : ch),
        selection: TextSelection.collapsed(offset: back ? from : sel.start + 1),
      ),
    );
    await h.tester.pump();
  }
}

Future<DashHarness> _onPrices(WidgetTester tester) async {
  final h = await pumpChoices(
    tester,
    path: '/menu/groups?edit=${MenuSeedIds.group('milk')}',
  );
  await press(h, 'choice-review-edit-prices');
  return h;
}

Future<int> _saved(DashHarness h) async {
  await h.tester.testTextInput.receiveAction(TextInputAction.done);
  await h.tester.pump();
  await previewSettles(h);
  await press(h, 'choice-save');
  final put = h.server.callsTo('/choices/{id}', method: 'PUT').single;
  await h.tester.pump(const Duration(seconds: 5));
  return (bodyOf(put)['options']! as List).cast<Map>().first['price'] as int;
}

void main() {
  testWidgets('a price typed key by key is saved as typed', (tester) async {
    final h = await _onPrices(tester);
    await _typeKeys(h, 'choice-price-0', '12.5');
    expect(await _saved(h), 1250);
  });

  testWidgets('a price box emptied, then typed, is saved as typed', (
    tester,
  ) async {
    final h = await _onPrices(tester);
    await _typeKeys(h, 'choice-price-0', '<15');
    expect(await _saved(h), 1500);
  });

  testWidgets('a comma typed half way is saved as the number', (tester) async {
    final h = await _onPrices(tester);
    await _typeKeys(h, 'choice-price-0', '1,250');
    expect(await _saved(h), 125000);
  });

  testWidgets('Save waits while a price box holds no amount', (tester) async {
    final h = await _onPrices(tester);
    await _typeKeys(h, 'choice-price-0', '<');
    await previewSettles(h);
    expect(canPress(h, 'choice-save'), isFalse);
    await _typeKeys(h, 'choice-price-0', '7');
    expect(await _saved(h), 700);
  });

  testWidgets('Save waits while "how many" or an amount cannot be read', (
    tester,
  ) async {
    final h = await pumpChoices(
      tester,
      path: '/menu/groups?edit=${MenuSeedIds.group('milk')}',
    );
    await press(h, 'choice-review-edit-options');
    await h.tap(find.text(h.t('choices.options.between')));
    for (final (box, typed) in [
      ('choice-pick-min', ''),
      ('choice-pick-max', 'two'),
    ]) {
      await typeIn(h, box, typed);
      await previewSettles(h);
      expect(canPress(h, 'choice-save'), isFalse, reason: box);
      expect(find.text(h.t('inputs.unreadable')), findsOneWidget);
      await typeIn(h, box, box == 'choice-pick-min' ? '1' : '2');
    }
    await previewSettles(h);
    await press(h, 'choice-save');
    final put = h.server.callsTo('/choices/{id}', method: 'PUT').single;
    expect(bodyOf(put)['pick'], {'min': 1, 'max': 2});
    await h.tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a start amount left empty is a dash on the other steps', (
    tester,
  ) async {
    final h = await pumpChoices(tester);
    await press(h, 'choice-template-sugar');
    await previewSettles(h);
    await press(h, 'choice-next');
    await previewSettles(h);
    await press(h, 'choice-next');
    expect(byKey('choice-price-costs'), findsOneWidget);
    await press(h, 'choice-rail-amount');
    await typeIn(h, 'choice-amount-start', '');
    expect(canPress(h, 'choice-next'), isFalse);
    await press(h, 'choice-rail-prices');
    expect(tester.takeException(), isNull);
    expect(
      find.descendant(
        of: find.byType(ChoiceEditorDialog),
        matching: find.textContaining('—'),
      ),
      findsWidgets,
    );
    expect(find.textContaining('NaN'), findsNothing);
  });
}
