// The buttons at the foot of the open dialog, as the kit draws them: Cancel,
// then the main one last.
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_test/flutter_test.dart';

Finder get _buttons => find.descendant(
  of: find.byType(DashDialog).last,
  matching: find.byType(DashButton),
);

/// Save, or what the dialog does ("Receive", "Void order").
Finder get dialogSave => _buttons.last;

/// Cancel, or Close where nothing is saved.
Finder get dialogCancel => find.descendant(
  of: find.byType(DashDialog).last,
  matching: find.byWidgetPredicate(
    (w) =>
        w is DashButton && const {'Cancel', 'Close', 'Back'}.contains(w.label),
  ),
);
