// The choice editor dialog end to end on the mock backend: the walk through
// the steps ends in ONE create request, a template changes the steps, an
// existing choice opens on Review, a blocking problem stops Next, a refused
// save marks the right step, a stale save offers Reload, Arabic reads the
// `choices.*` words.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  testWidgets('a new list choice walks every step and saves with ONE create '
      'request carrying the whole document', (tester) async {
    final h = await pumpChoices(tester);
    expect(dialog, findsOneWidget);
    expect(find.text(h.t('choices.new')), findsWidgets);

    // 1. What kind: the name; Next waits for the name.
    await previewSettles(h);
    expect(canPress(tester, 'choice-next'), isFalse);
    await typeIn(h, 'choice-name', 'Syrups');
    await previewSettles(h);
    expect(canPress(tester, 'choice-next'), isTrue);
    await press(h, 'choice-next');

    // 2. The choices.
    await typeIn(h, 'choice-option-name-0', 'Vanilla');
    await previewSettles(h);
    await press(h, 'choice-next');
    // 3. Prices, 4. Stock, 5. Where it is used.
    await press(h, 'choice-next');
    await press(h, 'choice-next');
    await press(h, 'choice-next');
    // 6. Review, then Save.
    expect(byKey('choice-review-kind'), findsOneWidget);
    await press(h, 'choice-save');

    expect(posts(h), hasLength(1));
    expect(h.server.callsTo('/choices/{id}', method: 'PUT'), isEmpty);
    final body = bodyOf(posts(h).single);
    expect(body['name'], 'Syrups');
    expect(body['kind'], 'list');
    // The create's idempotency key (sweep T4): a lost answer pressed again is the same create.
    expect(body['client_ref'], isA<String>());
    expect(body['pick'], {'min': 1, 'max': 1});
    final options = (body['options']! as List).cast<Map>();
    expect(options.single['name'], 'Vanilla');
    expect(options.single['id'], isA<String>());
    expect(body, containsPair('stock', {'effect': 'none'}));
    expect(dialog, findsNothing);
    // Let the success toast time out.
    await h.tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the Sugar template turns the walk into the amount steps', (
    tester,
  ) async {
    final h = await pumpChoices(tester);
    await press(h, 'choice-template-sugar');
    expect(byKey('choice-rail-amount'), findsOneWidget);
    expect(byKey('choice-rail-options'), findsNothing);
    await previewSettles(h);
    await press(h, 'choice-next');
    expect(byKey('choice-unit'), findsOneWidget);
    expect(byKey('choice-untouched'), findsOneWidget);
    // "Sell none" with a start above zero warns about old tills; the
    // template starts at 0, so nothing yet.
    expect(
      find.text(
        h.t('choices.amount.oldTillWarning', args: {'amount': '1 tsp'}),
      ),
      findsNothing,
    );
  });

  testWidgets('an existing choice opens on Review with an Edit per section', (
    tester,
  ) async {
    final h = await pumpChoices(
      tester,
      path: '/menu/groups?edit=${MenuSeedIds.group('milk')}',
    );
    expect(dialog, findsOneWidget);
    expect(byKey('choice-review-kind'), findsOneWidget);
    expect(byKey('choice-review-edit-options'), findsOneWidget);
    expect(byKey('choice-review-edit-usedOn'), findsOneWidget);
    expect(find.text(h.t('choices.edit')), findsWidgets);
    // Nothing changed: no dots, Save waits for a change.
    expect(find.byWidgetPredicate(_isDot), findsNothing);
    expect(canPress(tester, 'choice-save'), isFalse);
    await press(h, 'choice-review-edit-kind');
    expect(byKey('choice-name'), findsOneWidget);
    await typeIn(h, 'choice-name', 'Milks');
    await previewSettles(h);
    expect(byKey('choice-dot-kind-changed'), findsOneWidget);
    expect(canPress(tester, 'choice-save'), isTrue);
  });

  testWidgets('Next is blocked by a blocking problem of the current step', (
    tester,
  ) async {
    final h = await pumpChoices(tester);
    await previewSettles(h);
    expect(byKey('choice-problem-name_required'), findsOneWidget);
    expect(canPress(tester, 'choice-next'), isFalse);
    await typeIn(h, 'choice-name', 'Toppings');
    await previewSettles(h);
    expect(byKey('choice-problem-name_required'), findsNothing);
    await press(h, 'choice-next');
    // The options step has its own blocking problem (a nameless row).
    await previewSettles(h);
    expect(byKey('choice-problem-option_name_required'), findsOneWidget);
    expect(canPress(tester, 'choice-next'), isFalse);
  });

  testWidgets('a refused save (422) puts the dot on the right step', (
    tester,
  ) async {
    final h = await pumpChoices(
      tester,
      path: '/menu/groups?edit=${MenuSeedIds.group('milk')}',
    );
    h.server.fail(
      'PUT',
      '/choices/{id}',
      MockResponse.unprocessable(
        'The choice needs fixing',
        code: 'CHOICE_INVALID',
        vars: {
          'problems': [
            {
              'step': 'prices',
              'field': 'options[0].price',
              'code': 'option_price_negative',
              'blocking': true,
            },
          ],
        },
      ),
    );
    await press(h, 'choice-review-edit-kind');
    await typeIn(h, 'choice-name', 'Milks');
    await previewSettles(h);
    await press(h, 'choice-save');
    expect(h.server.callsTo('/choices/{id}', method: 'PUT'), hasLength(1));
    expect(byKey('choice-dot-prices-problem'), findsOneWidget);
    // The editor goes to that step and says it in words.
    expect(byKey('choice-problem-option_price_negative'), findsOneWidget);
    expect(
      find.text(h.t('choices.problem.option_price_negative')),
      findsWidgets,
    );
  });

  testWidgets('a save over a newer one (409) offers Reload, which reads the '
      'choice again', (tester) async {
    final h = await pumpChoices(
      tester,
      path: '/menu/groups?edit=${MenuSeedIds.group('milk')}',
    );
    h.server.fail(
      'PUT',
      '/choices/{id}',
      MockResponse.conflict('Someone else saved', code: 'CHOICE_CHANGED'),
    );
    await press(h, 'choice-review-edit-kind');
    await typeIn(h, 'choice-name', 'Milks');
    await previewSettles(h);
    await press(h, 'choice-save');
    expect(byKey('choice-reload'), findsOneWidget);
    expect(find.text(h.t('choices.errors.CHOICE_CHANGED')), findsOneWidget);
    final reads = h.server.callsTo('/choices/{id}', method: 'GET').length;
    await press(h, 'choice-reload');
    expect(
      h.server.callsTo('/choices/{id}', method: 'GET').length,
      greaterThan(reads),
    );
    expect(byKey('choice-reload'), findsNothing);
  });

  testWidgets('closing with changes asks first', (tester) async {
    final h = await pumpChoices(tester);
    await typeIn(h, 'choice-name', 'Toppings');
    await previewSettles(h);
    await press(h, 'choice-cancel');
    expect(find.text(h.t('choices.actions.discardTitle')), findsOneWidget);
    await h.tap(find.text(h.t('choices.actions.keepEditing')));
    expect(dialog, findsOneWidget);
    await press(h, 'choice-cancel');
    await h.tap(find.text(h.t('choices.actions.discard')));
    expect(dialog, findsNothing);
  });

  testWidgets('Arabic reads the choices.* words', (tester) async {
    final h = await pumpChoices(tester, locale: 'ar');
    final title = h.t('choices.kind.title');
    expect(title, isNot('What kind of choice?'));
    expect(find.text(title), findsWidgets);
    expect(find.text(h.t('choices.actions.next')), findsOneWidget);
    expect(find.text(h.t('choices.steps.kind')), findsWidgets);
    await previewSettles(h);
    expect(find.text(h.t('choices.problem.name_required')), findsOneWidget);
  });
}

bool _isDot(Widget w) =>
    w is Container &&
    w.key is ValueKey &&
    (w.key! as ValueKey).value.toString().startsWith('choice-dot-');
