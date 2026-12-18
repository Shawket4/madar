// The probe decides which editor opens: `GET /choice-templates` answering
// opens the choice editor, a 404 (a backend from before the choice API)
// leaves the old group editor, from the groups page and from Studio.
import 'package:dashboard_catalog_menu/src/choices/choice_editor_dialog.dart';
import 'package:dashboard_catalog_menu/src/groups/group_editor_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../studio/support.dart' as studio;
import 'support.dart';

void main() {
  group('the groups page', () {
    testWidgets('probe 200: New opens the choice editor', (tester) async {
      final h = await pumpChoices(tester);
      expect(find.byType(ChoiceEditorDialog), findsOneWidget);
      expect(find.byType(GroupEditorDialog), findsNothing);
      expect(h.server.callsTo('/choice-templates'), isNotEmpty);
      await previewSettles(h);
    });

    testWidgets('probe 404: New opens the old group editor', (tester) async {
      final h = await pumpChoices(
        tester,
        seeded: choicesServer(choiceApi: false),
      );
      expect(find.byType(GroupEditorDialog), findsOneWidget);
      expect(find.byType(ChoiceEditorDialog), findsNothing);
      expect(h.server.callsTo('/choice-templates'), isNotEmpty);
    });

    testWidgets('probe 404 from a real 404 route answer, not a missing mock', (
      tester,
    ) async {
      final s = choicesServer(choiceApi: false);
      final h = await pumpChoices(tester, seeded: s);
      final probe = h.server.callsTo('/choice-templates').first;
      expect(probe.method, 'GET');
      expect(find.byType(GroupEditorDialog), findsOneWidget);
    });
  });

  group('Studio', () {
    testWidgets('probe 200: "New group" opens the choice editor on the drink', (
      tester,
    ) async {
      final h = await studio.pumpStudio(tester, seeded: choicesServer());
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

    testWidgets('probe 404: "New group" opens the old group editor', (
      tester,
    ) async {
      final h = await studio.pumpStudio(
        tester,
        seeded: choicesServer(choiceApi: false),
      );
      await h.tap(studio.studioText(h.t('menu.groups.new')));
      expect(find.byType(GroupEditorDialog), findsOneWidget);
      expect(find.byType(ChoiceEditorDialog), findsNothing);
    });
  });
}
