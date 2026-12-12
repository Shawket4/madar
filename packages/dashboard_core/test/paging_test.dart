// The device's rows per page (pageSizeProvider): one choice for every list,
// remembered in the preference store and read through madar-paging; and the
// export walk's progress and cancel (exportRunProvider).
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/mock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

ProviderContainer _container(MemoryPreferences prefs) {
  final c = ProviderContainer(
    overrides: [preferencesProvider.overrideWithValue(prefs)],
  );
  addTearDown(c.dispose);
  return c;
}

void main() {
  group('pageSizeProvider', () {
    test('25 where nobody chose; a pick is remembered for the next start', () {
      final prefs = MemoryPreferences();
      final c = _container(prefs);
      expect(c.read(pageSizeProvider), 25);
      c.read(pageSizeProvider.notifier).set(100);
      expect(c.read(pageSizeProvider), 100);
      expect(prefs.values[pageSizePrefKey], '100');
      // The app starts again over the same store.
      expect(_container(prefs).read(pageSizeProvider), 100);
    });

    test('a stored size that is not allowed, or junk, is the default', () {
      for (final stored in ['20', '0', '-5', '1000', 'abc', '']) {
        final c = _container(MemoryPreferences({pageSizePrefKey: stored}));
        expect(c.read(pageSizeProvider), 25, reason: stored);
      }
      final c = _container(MemoryPreferences());
      c.read(pageSizeProvider.notifier).set(33);
      expect(c.read(pageSizeProvider), 25);
    });
  });

  group('exportRunProvider', () {
    test('a walk reports each page and clears when it ends', () async {
      final c = _container(MemoryPreferences());
      final seen = <ExportProgress?>[];
      c.listen(exportRunProvider, (_, v) => seen.add(v));
      final all = await fetchAllPages<int>(
        idOf: (r) => r,
        run: c.read(exportRunProvider.notifier),
        (offset, limit) async => ExportPage([
          for (var i = offset; i < offset + limit && i < 1200; i++) i,
        ], total: 1200),
      );
      expect(all, hasLength(1200));
      expect(seen, [
        (rows: 0, total: null),
        (rows: 500, total: 1200),
        (rows: 1000, total: 1200),
        (rows: 1200, total: 1200),
        null,
      ]);
    });

    test('cancel stops the walk at its next page: ExportCancelled, nothing '
        'returned; the next export runs', () async {
      final c = _container(MemoryPreferences());
      final run = c.read(exportRunProvider.notifier);
      var calls = 0;
      Future<List<int>> walk() =>
          fetchAllPages<int>(idOf: (r) => r, run: run, (o, l) async {
            calls++;
            if (calls == 2) run.cancel();
            return ExportPage(List.generate(l, (i) => o + i));
          });
      await expectLater(walk(), throwsA(isA<ExportCancelled>()));
      expect(calls, 2);
      expect(c.read(exportRunProvider), isNull);
      expect(
        const ExportCancelled().message(Translator(Strings.empty(), 'en')),
        'Export cancelled. Nothing was saved.',
      );
      // A cancel with nothing running is not kept for the next export.
      run.cancel();
      calls = 10;
      final next = await fetchAllPages<int>(
        idOf: (r) => r,
        run: run,
        (o, l) async => ExportPage(o == 0 ? [1, 2, 3] : const []),
      );
      expect(next, [1, 2, 3]);
    });
  });
}
