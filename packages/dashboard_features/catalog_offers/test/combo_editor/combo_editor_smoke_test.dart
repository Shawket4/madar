// The combo editor mounts in the shell at /offers/combos/:comboId, on its own
// route (the list is not built under it).
import 'package:dashboard_catalog_offers/dashboard_catalog_offers.dart';
import 'package:dashboard_catalog_offers/src/area_seed.dart';
import 'package:dashboard_catalog_offers/src/combo_editor/combo_page.dart';
import 'package:dashboard_catalog_offers/src/combos/combos_tab.dart';
import 'package:dashboard_core/testing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('/offers/combos/new opens the editor in create mode', (
    tester,
  ) async {
    final h = await DashHarness.pump(
      tester,
      areas: const [catalogOffersArea],
      path: '/offers/combos/new',
    );
    final page = tester.widget<ComboPage>(find.byType(ComboPage));
    expect(page.comboId, 'new');
    expect(find.byType(CombosTab), findsNothing);
    expect(find.text(h.t('combos.new')), findsWidgets);
    await h.shot('combo-editor/scaffold');
  });

  testWidgets(
    '/offers/combos/<id> opens that combo; Back returns to the list',
    (tester) async {
      final id = OffersSeed.comboId('morning-croissant');
      final h = await DashHarness.pump(
        tester,
        areas: const [catalogOffersArea],
        path: '/offers/combos/$id',
      );
      final page = tester.widget<ComboPage>(find.byType(ComboPage));
      expect(page.comboId, id);
      await h.tapLabel(h.t('common.back'));
      expect(h.location.path, '/offers');
      expect(find.byType(CombosTab), findsOneWidget);
    },
  );
}
