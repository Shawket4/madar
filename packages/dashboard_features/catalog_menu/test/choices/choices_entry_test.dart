// The choice editor is the only editor an editor reaches: "New group" on the
// groups page and in Studio, and an existing group on the page, open it with
// no question asked first (no `GET /choice-templates` probe, no old-editor
// fallback). The old editor is left for the read-only viewer and the add-on
// dialog.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/choices/choice_editor_dialog.dart';
import 'package:dashboard_catalog_menu/src/groups/group_editor_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../groups/support.dart' as groups;
import '../studio/support.dart' as studio;
import 'support.dart';

void main() {
  group('the groups page', () {
    testWidgets('?edit=new opens the choice editor', (tester) async {
      final h = await pumpChoices(tester);
      expect(find.byType(ChoiceEditorDialog), findsOneWidget);
      expect(find.byType(GroupEditorDialog), findsNothing);
      await previewSettles(h);
    });

    testWidgets('an existing group opens in the choice editor', (
      tester,
    ) async {
      final h = await pumpChoices(
        tester,
        path: '/menu/groups?edit=${groups.milkId}',
      );
      expect(find.byType(ChoiceEditorDialog), findsOneWidget);
      expect(find.byType(GroupEditorDialog), findsNothing);
      await previewSettles(h);
    });

    testWidgets('rendering the page asks `/choice-templates` nothing', (
      tester,
    ) async {
      final h = await pumpChoices(tester, path: '/menu/groups');
      expect(find.byType(ChoiceEditorDialog), findsNothing);
      expect(h.server.callsTo('/choice-templates'), isEmpty);
    });

    testWidgets('a person who may not edit reads the old editor, read-only', (
      tester,
    ) async {
      await pumpChoices(
        tester,
        path: '/menu/groups?edit=${groups.milkId}',
        persona: Persona.limited,
      );
      expect(find.byType(GroupEditorDialog), findsOneWidget);
      expect(find.byType(ChoiceEditorDialog), findsNothing);
    });
  });

  group('Studio', () {
    testWidgets('"New group" opens the choice editor on the drink', (
      tester,
    ) async {
      final h = await studio.pumpStudio(tester);
      await h.tap(studio.studioText(h.t('menu.groups.new')));
      expect(find.byType(ChoiceEditorDialog), findsOneWidget);
      expect(find.byType(GroupEditorDialog), findsNothing);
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
