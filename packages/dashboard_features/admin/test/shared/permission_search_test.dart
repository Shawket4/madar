// Typing to find a permission: the pure matcher and the shared list.
import 'package:dashboard_admin/src/shared/capability_catalog.dart';
import 'package:dashboard_admin/src/shared/capability_groups.dart';
import 'package:dashboard_admin/src/shared/permission_search.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:design_system/design_system.dart' show foldForSearch;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _page(BuildContext context, dynamic state) => Scaffold(
  body: SingleChildScrollView(
    child: CapabilityGroupsList(control: (context, meta) => const SizedBox()),
  ),
);

const _area = DashArea(
  key: 'admin',
  routes: [DashRoute(path: '/perm-list', builder: _page)],
  i18nSupplements: [
    'packages/dashboard_admin/assets/i18n/en.json',
    'packages/dashboard_admin/assets/i18n/ar.json',
  ],
);

CapabilityMeta _meta(String key) =>
    capabilityRegistry.firstWhere((c) => c.key == key);

bool _hit(String key, String q) =>
    capabilityMatchesQuery(_meta(key), searchWords(q));

void main() {
  group('foldForSearch', () {
    test('folds case, tashkeel, tatweel and Arabic letters', () {
      expect(foldForSearch('Refund'), 'refund');
      expect(foldForSearch('مُحَمَّد'), 'محمد');
      expect(foldForSearch('كـــتاب'), 'كتاب');
      expect(foldForSearch('أإآ'), 'ااا');
      expect(foldForSearch('مدرسة'), 'مدرسه');
      expect(foldForSearch('على'), 'علي');
      expect(foldForSearch('١٢٣'), '123');
      expect(foldForSearch('۴۵۶'), '456');
    });

    test('searchWords splits on whitespace and drops blanks', () {
      expect(searchWords('  Edit   Customers '), ['edit', 'customers']);
      expect(searchWords('   '), isEmpty);
    });
  });

  group('capabilityMatches', () {
    final meta = _meta('customers.edit');
    test('matches English, Arabic, group and key', () {
      expect(_hit('customers.edit', 'EDIT cust'), isTrue);
      expect(_hit('customers.edit', 'customers.edit'), isTrue);
      expect(_hit('customers.edit', 'تعديل'), isTrue);
      expect(_hit('customers.edit', 'تعدِيل العملاء'), isTrue);
      expect(_hit('customers.edit', 'تعديل ٧٧٧'), isFalse);
    });

    test('every word must match somewhere', () {
      expect(_hit('customers.edit', 'edit zzzzqq'), isFalse);
      expect(
        capabilityMatches(
          meta,
          searchWords('edit grp'),
          groupEn: 'Grp',
          groupAr: '',
        ),
        isTrue,
      );
    });

    test('hints are searched in both languages', () {
      final m = capabilityRegistry.firstWhere((c) => c.hintEn != null);
      final word = m.hintEn!.split(' ').last;
      expect(
        capabilityMatches(m, searchWords(word), groupEn: '', groupAr: ''),
        isTrue,
      );
      final a = capabilityRegistry.firstWhere((c) => c.hintAr != null);
      expect(
        capabilityMatches(
          a,
          searchWords(a.hintAr!.split(' ').first),
          groupEn: '',
          groupAr: '',
        ),
        isTrue,
      );
    });
  });

  group('the shared list', () {
    final groups = catalogGroups();
    final advanced = groups.expand((g) => g.advanced).first;
    final main = groups.expand((g) => g.main).first;

    Future<DashHarness> pump(WidgetTester tester) =>
        DashHarness.pump(tester, areas: const [_area], path: '/perm-list');

    testWidgets('filters, expands Advanced, shows empty and clears', (
      tester,
    ) async {
      final h = await pump(tester);
      final field = find.byKey(const ValueKey('permission-search'));
      expect(field, findsOneWidget);
      expect(
        find.byKey(const ValueKey('permission-search-count')),
        findsNothing,
      );
      expect(find.text(advanced.en), findsNothing);
      expect(find.text(main.en), findsWidgets);

      // An advanced permission by its key: Advanced opens by itself.
      await h.enterText(field, advanced.key);
      expect(find.text(advanced.en), findsWidgets);
      expect(find.text(main.en), findsNothing);
      expect(
        find.byKey(const ValueKey('permission-search-count')),
        findsOneWidget,
      );

      await h.enterText(field, 'zzzzqqxx');
      expect(
        find.byKey(const ValueKey('permission-search-empty')),
        findsOneWidget,
      );
      expect(find.textContaining('zzzzqqxx'), findsWidgets);

      // The × clears, and the normal view is back with Advanced closed.
      await h.tap(find.bySemanticsLabel('Clear'));
      expect(
        find.byKey(const ValueKey('permission-search-empty')),
        findsNothing,
      );
      expect(find.text(main.en), findsWidgets);
      expect(find.text(advanced.en), findsNothing);
    });
  });
}
