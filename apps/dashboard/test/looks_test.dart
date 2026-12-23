// Every page of the assembled app at the sizes, themes and languages the
// areas' own tests do not cover: nothing may overflow or
// throw. For each page: the page, each tab, the main button's window, a row's
// menu, its last (dangerous) act's question and what a row opens.
//
// `FDASH_SHOTS=dir` writes the pictures (`dir/looks/<look>/<page>.png`);
// `FDASH_LOOKS=tablet-en-dark,...` walks only those looks (`all` = every
// one); `FDASH_ROUTES=/staff` only the pages under a prefix;
// `FDASH_TARGETS=1` also fails on what is under 44 px on touch.
import 'dart:io';

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madar_dashboard/areas.dart';

import 'route_prefetch_test.dart' show samples;
import 'shell/support.dart';

const sizes = {
  'desktop': Size(1440, 900),
  'tablet': Size(1024, 768),
  'upright': Size(820, 1180),
  'phone': Size(412, 860),
};

/// Walked with no FDASH_LOOKS: one of each size, both languages and themes.
const _everyRun = ['tablet-en-dark', 'upright-ar-light', 'phone-ar-dark'];

void main() {
  final env = Platform.environment;
  final shots = env['FDASH_SHOTS'];
  final all = [
    for (final s in sizes.keys)
      for (final l in ['en', 'ar'])
        for (final t in ['light', 'dark']) '$s-$l-$t',
  ];
  final looks = switch (env['FDASH_LOOKS']) {
    null || '' => _everyRun,
    'all' => all,
    final v => v.split(','),
  };
  final targets = env['FDASH_TARGETS'] != null;
  final only = env['FDASH_ROUTES']?.split(',');

  for (final look in looks) {
    final [size, lang, theme] = look.split('-');
    testWidgets('every page, $look', timeout: const Timeout.factor(20), (
      tester,
    ) async {
      final touch = size != 'desktop';
      debugDefaultTargetPlatformOverride = touch
          ? TargetPlatform.android
          : TargetPlatform.linux;
      final semantics = tester.ensureSemantics();
      final found = <String>[];
      final h = await pumpShell(
        tester,
        path: '/settings',
        size: size == 'phone' ? DashSize.phone : DashSize.desktop,
        locale: lang,
        dark: theme == 'dark',
      );
      h.allowUnmatched = true;
      tester.view.physicalSize = sizes[size]! * DashSize.pixelRatio;
      await h.settle();

      Future<void> look1(String name) async {
        for (
          Object? e = tester.takeException();
          e != null;
          e = tester.takeException()
        ) {
          found.add('$name: ${'$e'.split('\n').take(2).join(' ')}');
          if (shots != null && e is Error) debugPrint('$name\n${e.stackTrace}');
        }
        if (touch && targets) {
          found.addAll(_small(tester).map((s) => '$name: $s'));
        }
        if (shots != null) {
          await captureShot(tester, '$shots/looks/$look/$name.png');
        }
      }

      final done = <String>{};
      for (final (path, route) in flattenRoutes(dashboardAreas)) {
        if (route.builder == null) continue;
        if (only != null && !only.any(path.startsWith)) continue;
        final at = samples[path] ?? path;
        if (at.contains(':')) continue;
        final name = path == '/'
            ? 'home'
            : path.substring(1).replaceAll(RegExp('[/:]+'), '-');
        Future<void> open() async {
          // Whatever the last page opened closes first.
          h.container
              .read(dashRouterProvider)
              .routerDelegate
              .navigatorKey
              .currentState
              ?.popUntil((r) => r is! PopupRoute);
          await h.settle(rounds: 3);
          h.router.go('/settings');
          await h.settle(rounds: 3);
          h.router.go(at);
          await h.settle(rounds: 14);
        }

        await open();
        final landed = h.location.path;
        if (!done.add(landed)) continue;
        await look1(name);

        // Each tab of the page's own row.
        final tabs = find.byWidgetPredicate((w) => w is DashTabs);
        if (tabs.evaluate().isNotEmpty) {
          final w = tabs.evaluate().first.widget as dynamic;
          final items = [
            for (final i in w.items as List)
              if (!((i as dynamic).hidden as bool)) (i as dynamic).value,
          ];
          for (final v in items) {
            if (v == w.value || tabs.evaluate().isEmpty) continue;
            ((tabs.evaluate().first.widget as dynamic).onChange as Function)(v);
            await h.settle(rounds: 12);
            await look1('$name~tab-${'$v'.split('.').last}');
          }
          if (items.length > 1) await open();
        }

        // The main button's window.
        final page = find.byType(DashListPage);
        if (page.evaluate().isNotEmpty) {
          final primary =
              (page.evaluate().first.widget as DashListPage).primary;
          final b = primary == null
              ? find.byKey(const ValueKey('none'))
              : find.byWidget(primary);
          if (b.evaluate().isNotEmpty) {
            await tester.tap(b.first, warnIfMissed: false);
            await h.settle(rounds: 14);
            await look1('$name~new');
            await open();
          }
        }

        // A row's menu, then its last act's question.
        final menus = find.byType(DashRowMenu).hitTestable();
        if (menus.evaluate().isNotEmpty) {
          final acts = (menus.evaluate().first.widget as DashRowMenu).acts;
          await tester.tap(menus.first, warnIfMissed: false);
          await h.settle();
          await look1('$name~menu');
          if (acts.any((a) => a.danger && a.blockedBecause == null)) {
            final act = acts.lastWhere(
              (a) => a.danger && a.blockedBecause == null,
            );
            final row = find.text(act.label).hitTestable();
            if (row.evaluate().isNotEmpty) {
              await tester.tap(row.last, warnIfMissed: false);
              await h.settle(rounds: 12);
              await look1('$name~ask');
            }
          }
          await open();
        }

        // What a row opens.
        final table = find.byWidgetPredicate(
          (w) => w is DashDataTable && (w as dynamic).onRowTap != null,
        );
        if (table.evaluate().isNotEmpty) {
          final w = table.evaluate().first.widget as dynamic;
          final rows = w.rows as List?;
          if (rows != null && rows.isNotEmpty) {
            (w.onRowTap as Function)(rows.first);
            await h.settle(rounds: 14);
            await look1('$name~row');
          }
        }
      }
      semantics.dispose();
      debugDefaultTargetPlatformOverride = null;
      await h.flushTimers();
      final said = found.toSet().toList();
      if (shots != null && said.isNotEmpty) {
        File('$shots/looks/$look/found.txt')
          ..createSync(recursive: true)
          ..writeAsStringSync(said.join('\n'));
      }
      expect(said, isEmpty, reason: said.join('\n'));
    });
  }
}

/// What can be pressed, is on screen and is under 44 px either way.
List<String> _small(WidgetTester tester) {
  final out = <String>[];
  final view = tester.view.physicalSize / tester.view.devicePixelRatio;
  void visit(SemanticsNode n, Matrix4 to) {
    final m = to.multiplied(n.transform ?? Matrix4.identity());
    final d = n.getSemanticsData();
    final r = MatrixUtils.transformRect(m, n.rect);
    if (d.hasAction(SemanticsAction.tap) &&
        !d.flagsCollection.isHidden &&
        !d.flagsCollection.isLink &&
        r.left >= 0 &&
        r.top >= 1 &&
        r.right <= view.width &&
        r.bottom <= view.height - 1 &&
        (r.width < 43.9 || r.height < 43.9)) {
      out.add(
        'small ${r.width.toStringAsFixed(0)}x${r.height.toStringAsFixed(0)} '
        '"${d.label.split('\n').first}${d.value.isEmpty ? '' : ' = ${d.value}'}" '
        'at ${r.left.toInt()},${r.top.toInt()}',
      );
    }
    if (n.mergeAllDescendantsIntoThisNode) return;
    n.visitChildren((c) {
      visit(c, m);
      return true;
    });
  }

  final root = tester
      .binding
      .renderViews
      .first
      .owner!
      .semanticsOwner!
      .rootSemanticsNode!;
  final dpr = tester.view.devicePixelRatio;
  visit(root, Matrix4.diagonal3Values(1 / dpr, 1 / dpr, 1));
  return out;
}
