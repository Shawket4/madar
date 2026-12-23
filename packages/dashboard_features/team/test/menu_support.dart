// The ⋮ menus of a page and of a row, opened as a person does.
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_test/flutter_test.dart';

/// The page's ⋮.
final Finder pageMenu = find.byType(DashPageMenu);

/// The ⋮ of the row called [name].
Finder rowMenu(String name) =>
    find.byWidgetPredicate((w) => w is DashRowMenu && w.name == name);

Future<void> openMenu(DashHarness h, Finder menu) => h.tap(
  find.descendant(of: menu, matching: find.byType(DashIconButton)),
);

/// Chooses [label] in the page's ⋮.
Future<void> pageAct(DashHarness h, String label) async {
  await openMenu(h, pageMenu);
  await h.tap(find.text(label).last);
}

/// Chooses [label] in the ⋮ of the row called [name].
Future<void> rowAct(DashHarness h, String name, String label) async {
  await openMenu(h, rowMenu(name).first);
  await h.tap(find.text(label).last);
}

/// The page's Refresh.
Future<void> pageRefresh(DashHarness h) => pageAct(h, h.t('common.refresh'));
