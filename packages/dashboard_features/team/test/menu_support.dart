// The ⋮ menus of a page and of a row, opened as a person does.
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_test/flutter_test.dart';

/// The page's ⋮.
final Finder pageMenu = find.byType(DashPageMenu);

/// The ⋮ of the row called [name].
Finder rowMenu(String name) =>
    find.byWidgetPredicate((w) => w is DashRowMenu && w.name == name);

Future<void> openMenu(DashHarness h, Finder menu) =>
    h.tap(find.descendant(of: menu, matching: find.byType(DashIconButton)));

/// The open menu's item reading [label].
Finder menuEntry(String label) => find.descendant(
  of: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_MenuList'),
  matching: find.text(label),
);

/// Chooses [label] in the page's ⋮.
Future<void> pageAct(DashHarness h, String label) async {
  await openMenu(h, pageMenu);
  await h.tap(menuEntry(label));
}

/// Chooses [label] in the ⋮ of the row called [name].
Future<void> rowAct(DashHarness h, String name, String label) async {
  await openMenu(h, rowMenu(name).first);
  await h.tap(menuEntry(label));
}

/// The page's Refresh button, before the ⋮.
final Finder refreshButton = find.byWidgetPredicate(
  (w) => w is DashIconButton && w.icon == 'refresh-cw',
);

Future<void> pageRefresh(DashHarness h) => h.tap(refreshButton);
