// The buttons at the foot of the open dialog, as the kit draws them, and a
// record page's Back.
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_test/flutter_test.dart';

/// Save, or what the dialog does ("Receive", "Void order"). A phone puts it
/// on top, so it is found by what it is, not by its place.
Finder get dialogSave => find
    .descendant(
      of: find.byType(DashDialog).last,
      matching: find.byWidgetPredicate(
        (w) =>
            w is DashButton &&
            const {
              DashButtonVariant.primary,
              DashButtonVariant.destructive,
            }.contains(w.variant),
      ),
    )
    .last;

/// Cancel, or Close where nothing is saved.
Finder get dialogCancel => find.descendant(
  of: find.byType(DashDialog).last,
  matching: find.byWidgetPredicate(
    (w) =>
        w is DashButton && const {'Cancel', 'Close', 'Back'}.contains(w.label),
  ),
);

/// Back on a record's page, read as "Back to [list]".
Finder backTo(String list) => find.bySemanticsLabel('Back to $list');
