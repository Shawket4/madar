// The choice editor is the only editor: "New choice" on the Choices page and on
// an item, and any choice that exists, open it; without the right to edit it
// opens to look.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/choices/choice_editor_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dashboard_catalog_menu/src/area_seed.dart';
import '../studio/support.dart' as studio;
import 'support.dart';

final String _milk = MenuSeedIds.group('milk');

void main() {
  group('the groups page', () {
    testWidgets('?edit=new opens the choice editor', (tester) async {
      final h = await pumpChoices(tester);
      expect(find.byType(ChoiceEditorDialog), findsOneWidget);
      await previewSettles(h);
    });

    testWidgets('an existing group opens in the choice editor', (tester) async {
      final h = await pumpChoices(tester, path: '/menu/groups?edit=$_milk');
      expect(find.byType(ChoiceEditorDialog), findsOneWidget);
      await previewSettles(h);
    });

    testWidgets('rendering the page asks `/choice-templates` nothing', (
      tester,
    ) async {
      final h = await pumpChoices(tester, path: '/menu/groups');
      expect(find.byType(ChoiceEditorDialog), findsNothing);
      expect(h.server.callsTo('/choice-templates'), isEmpty);
    });

    testWidgets('a person who may not edit opens it to look: Close, no Save', (
      tester,
    ) async {
      final h = await pumpChoices(
        tester,
        path: '/menu/groups?edit=$_milk',
        persona: Persona.limited,
      );
      expect(find.byType(ChoiceEditorDialog), findsOneWidget);
      expect(find.text(h.t('common.close')), findsOneWidget);
      expect(find.text(h.t('choices.actions.save')), findsNothing);
      await previewSettles(h);
    });
  });

  group('Studio', () {
    testWidgets('"New choice" opens the choice editor on the drink', (
      tester,
    ) async {
      final h = await studio.pumpStudio(tester);
      await h.tap(studio.studioText(h.t('choices.new')));
      expect(find.byType(ChoiceEditorDialog), findsOneWidget);
      // Opened from a drink: the templates are asked for that drink.
      expect(
        h.server
            .callsTo('/choice-templates')
            .any(
              (c) =>
                  c.query['item_id']?.contains(studio.item('latte')) ?? false,
            ),
        isTrue,
      );
      await previewSettles(h);
    });
  });
}
