import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../buttons.dart';
import '../foundation/l10n.dart';
import '../overlays.dart';

/// How wide a dialog is.
enum DashDialogSize {
  /// A question.
  sm(448),

  /// A short form.
  md(512),

  /// A form with lines.
  lg(672),

  /// A grid.
  xl(1024);

  const DashDialogSize(this.width);
  final double width;
}

/// The foot of a [DashDialog]: Cancel, a second act if any, then the one main
/// button, at the end.
@immutable
class DashDialogActions {
  const DashDialogActions({
    required this.onSave,
    this.label,
    this.busy = false,
    this.destructive = false,
    this.onCancel,
    this.cancelLabel,
    this.start,
    this.second,
    this.saveKey,
  }) : saves = true;

  /// Nothing to save, only a way out ("Close").
  const DashDialogActions.close({
    this.onCancel,
    this.cancelLabel,
    this.start,
    this.second,
  }) : saves = false,
       saveKey = null,
       onSave = null,
       label = null,
       busy = false,
       destructive = false;

  /// Null: it can't be saved yet.
  final VoidCallback? onSave;

  /// The main button's word when it isn't "Save": what it does ("Void order").
  final String? label;

  /// It is saving: the main button spins, and the dialog can't be closed.
  final bool busy;

  /// It deletes, voids or cancels something: red.
  final bool destructive;

  /// Closes the dialog; override to go back a step.
  final VoidCallback? onCancel;

  /// Its word when it isn't "Cancel": "Back".
  final String? cancelLabel;

  /// On the other side, away from the main button: a delete, or a note.
  final Widget? start;

  /// A second act, between Cancel and the main button ("Save draft").
  final Widget? second;
  final bool saves;

  /// Finds the main button in a test.
  final Key? saveKey;
}

/// A short record's form, or a question with a field: a title, one line, the
/// fields, and the foot every dialog has. It scrolls itself. Enter in a
/// one-line field saves.
///
/// ```dart
/// DashDialog.show(context, builder: (context) => DashDialog(
///   title: 'New branch', children: [...], actions: DashDialogActions(onSave: save, busy: busy)));
/// ```
class DashDialog extends StatelessWidget {
  const DashDialog({
    required this.title,
    required this.children,
    this.description,
    this.actions,
    this.titleTrailing,
    super.key,
  });

  /// Opens [builder]'s dialog (a [DashDialog], or a widget that holds its
  /// state and builds one).
  static Future<T?> show<T>(
    BuildContext context, {
    required WidgetBuilder builder,
    DashDialogSize size = DashDialogSize.md,
    double? width,
    bool barrierDismissible = true,
  }) => showDashDialog<T>(
    context,
    builder: builder,
    width: width ?? size.width,
    barrierDismissible: barrierDismissible,
  );

  final String title;
  final String? description;

  /// Right after the title (a status pill).
  final Widget? titleTrailing;
  final List<Widget> children;
  final DashDialogActions? actions;

  @override
  Widget build(BuildContext context) {
    final t = context.dashStrings;
    final a = actions;
    final busy = a?.busy ?? false;
    void close() => Navigator.of(context).maybePop();
    return PopScope(
      // The save closes it with pop; a tap outside and Escape ask first.
      canPop: !busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _closeOnceDone(context);
      },
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onKeyEvent: (_, e) => _enter(e, a),
        child: DashSurface(
          title: title,
          description: description,
          titleTrailing: titleTrailing,
          onClose: busy ? () {} : close,
          footerLeading: a?.start,
          actions: a == null
              ? const []
              : [
                  DashButton(
                    label: a.cancelLabel ?? (a.saves ? t.cancel : t.close),
                    variant: DashButtonVariant.outline,
                    onPressed: busy ? null : a.onCancel ?? close,
                  ),
                  ?a.second,
                  if (a.saves)
                    DashButton(
                      key: a.saveKey,
                      label: a.label ?? t.save,
                      variant: a.destructive
                          ? DashButtonVariant.destructive
                          : DashButtonVariant.primary,
                      loading: busy,
                      onPressed: a.onSave,
                    ),
                ],
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: Space.lg,
            children: children,
          ),
        ),
      ),
    );
  }

  /// A save that says it is done and closes in one go
  /// (`setState(() => busy = false); Navigator.maybePop()`) asks before this
  /// dialog is drawn again, while it still refuses: it closes with that frame.
  /// One still busy then stays, as it must.
  static void _closeOnceDone(BuildContext context) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        final busy = (context.widget as DashDialog).actions?.busy ?? false;
        if (busy || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
        Navigator.of(context).maybePop();
      });

  /// Enter in a one-line field is the main button (a form's submit).
  static KeyEventResult _enter(KeyEvent e, DashDialogActions? a) {
    if (e is! KeyDownEvent ||
        a == null ||
        a.busy ||
        a.onSave == null ||
        a.destructive ||
        (e.logicalKey != LogicalKeyboardKey.enter &&
            e.logicalKey != LogicalKeyboardKey.numpadEnter)) {
      return KeyEventResult.ignored;
    }
    final field = FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<EditableText>();
    if (field == null || field.maxLines != 1) return KeyEventResult.ignored;
    a.onSave!();
    return KeyEventResult.handled;
  }
}

/// Asks before something is lost. [title] is a question that NAMES it ("Delete
/// Zamalek?"), [text] says what follows, [verb] is the button ("Delete").
Future<bool> dashConfirm(
  BuildContext context, {
  required String title,
  required String verb,
  String? text,
  bool danger = false,
  String? cancelLabel,
}) => showDashConfirm(
  context,
  title: title,
  description: text,
  confirmLabel: verb,
  cancelLabel: cancelLabel,
  destructive: danger,
);
