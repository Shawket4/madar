// The `combined` unit's screenshot matrix: `/menu/combined` (All branches)
// at {phone, tablet, desktop} x {en light, ar dark}; and every other state
// (a branch, empty, loading, failed, read-only, the dialog, its library, the
// delete confirm) at desktop-en-light and phone-ar-light. Written only with
// FDASH_SHOTS set; the pages still render (and must not overflow) without.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/combined/combined_dialog.dart';
import 'package:dashboard_catalog_menu/src/combined/combined_page.dart';
import 'package:dashboard_catalog_menu/src/mock/combined_mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const _states = [
  (DashSize.desktop, 'en', false),
  (DashSize.phone, 'ar', false),
];

void main() {
  for (final size in DashSize.values) {
    for (final (lang, dark) in [('en', false), ('ar', true)]) {
      testWidgets('default, ${size.name} $lang', (tester) async {
        final h = await pumpCombined(
          tester,
          size: size,
          locale: lang,
          dark: dark,
        );
        await shootPage(h, 'combined/default');
      });
    }
  }

  for (final (size, lang, dark) in _states) {
    final tag = '${size.name} $lang';

    testWidgets('a branch, $tag', (tester) async {
      final h = await pumpCombined(
        tester,
        size: size,
        locale: lang,
        dark: dark,
        branchId: SeedIds.zamalek,
      );
      await shootPage(h, 'combined/branch');
    });

    testWidgets('a branch with none of its own, $tag', (tester) async {
      final h = await pumpCombined(
        tester,
        size: size,
        locale: lang,
        dark: dark,
        branchId: SeedIds.newCairo,
      );
      await shootPage(h, 'combined/branch-none');
    });

    testWidgets('empty, $tag', (tester) async {
      final s = combinedServer();
      s.db[combinedTable].clear();
      final h = await pumpCombined(
        tester,
        size: size,
        locale: lang,
        dark: dark,
        seeded: s,
      );
      await h.shot('combined/empty');
    });

    testWidgets('loading, $tag', (tester) async {
      final s = combinedServer();
      final gate = s.server.hold('GET', listRoute);
      final h = await pumpCombined(
        tester,
        size: size,
        locale: lang,
        dark: dark,
        seeded: s,
      );
      await h.shot('combined/loading');
      gate.release();
      await h.settle();
    });

    testWidgets('failed, $tag', (tester) async {
      final s = combinedServer();
      s.server.fail(
        'GET',
        listRoute,
        MockResponse.error(500, 'boom'),
        times: null,
      );
      final h = await pumpCombined(
        tester,
        size: size,
        locale: lang,
        dark: dark,
        seeded: s,
      );
      await h.shot('combined/failed');
    });

    testWidgets('read-only, $tag', (tester) async {
      final h = await pumpCombined(
        tester,
        size: size,
        locale: lang,
        dark: dark,
        persona: Persona.limited,
      );
      await h.shot('combined/read-only');
    });

    testWidgets('the dialog: new, edit, the library, $tag', (tester) async {
      final h = await pumpCombined(
        tester,
        size: size,
        locale: lang,
        dark: dark,
      );
      await h.tap(find.byKey(CombinedCategoriesPage.addKey));
      await h.shot('combined/dialog-new');
      await h.tap(find.byKey(CombinedDialog.saveKey));
      await h.shot('combined/dialog-new-refused');
      await h.tap(inDialog(find.text(h.t('common.cancel'))));

      await h.tap(
        labelIn(
          rowOf(drinks),
          h.t(
            'menu.combined.editNamed',
            args: {'name': lang == 'ar' ? 'مشروبات' : 'Drinks'},
          ),
        ),
      );
      await h.shot('combined/dialog-edit');
      await tester.ensureVisible(find.byKey(CombinedDialog.pictureChooseKey));
      await h.tap(find.byKey(CombinedDialog.pictureChooseKey));
      await tester.ensureVisible(find.byKey(CombinedDialog.previewKey));
      await h.settle();
      await h.shot('combined/dialog-library');
    });

    testWidgets('the delete confirm, $tag', (tester) async {
      final h = await pumpCombined(
        tester,
        size: size,
        locale: lang,
        dark: dark,
      );
      await h.tap(
        labelIn(
          rowOf(bites),
          h.t(
            'menu.combined.deleteNamed',
            args: {'name': lang == 'ar' ? 'وجبات خفيفة' : 'Quick bites'},
          ),
        ),
      );
      await h.shot('combined/delete-confirm');
    });
  }
}
