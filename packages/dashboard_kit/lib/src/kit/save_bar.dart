import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';

import '../buttons.dart';
import '../foundation/l10n.dart';
import '../foundation/tokens.dart';
import '../overlays.dart';
import '../shell_hooks.dart';
import 'foot.dart';

/// Asks "Leave without saving?" before what was typed is lost ([when]): another
/// page, another branch, another tab. [DashSaveBar] uses it; a form with a
/// button of its own (a message to send) wraps itself in one. Never beside a
/// save bar.
class DashAskBeforeLeaving extends StatefulWidget {
  const DashAskBeforeLeaving({
    required this.when,
    required this.child,
    this.acrossTabs = false,
    super.key,
  });

  /// Something typed would be lost, and it is not being saved.
  final bool when;

  /// One form behind all the page's tabs: another tab loses nothing.
  final bool acrossTabs;
  final Widget child;

  @override
  State<DashAskBeforeLeaving> createState() => _DashAskBeforeLeavingState();
}

class _DashAskBeforeLeavingState extends State<DashAskBeforeLeaving> {
  late final ValueNotifier<bool> _when = ValueNotifier(widget.when);

  @override
  void didUpdateWidget(DashAskBeforeLeaving oldWidget) {
    super.didUpdateWidget(oldWidget);
    _when.value = widget.when;
  }

  @override
  void dispose() {
    _when.dispose();
    super.dispose();
  }

  Future<bool> _ask() async {
    if (!mounted) return true;
    final t = context.dashStrings;
    return showDashConfirm(
      context,
      title: t.leaveTitle,
      description: t.leaveBody,
      confirmLabel: t.leave,
      cancelLabel: t.stay,
      destructive: true,
    );
  }

  @override
  Widget build(BuildContext context) => DashLeaveGuard(
    when: _when,
    ask: _ask,
    acrossTabs: widget.acrossTabs,
    child: widget.child,
  );
}

/// The one Save of a form page: at the foot of the page, shown once something
/// changed ([isNew]: from the start). It asks before the changes are lost:
/// another page, another branch, another tab ([acrossTabs]: one form behind
/// all the tabs, so tabs don't ask). It never asks while [busy]: leave from
/// the save itself, or clear the form first.
///
/// Write it anywhere in the page's content. It draws nothing there: the page
/// keeps its place under what scrolls, so it never covers a field.
class DashSaveBar extends StatefulWidget {
  const DashSaveBar({
    required this.dirty,
    required this.busy,
    required this.onSave,
    required this.onDiscard,
    this.label,
    this.error,
    this.isNew = false,
    this.acrossTabs = false,
    super.key,
  });

  final bool dirty;
  final bool busy;

  /// Null: it can't be saved now ([error] says why).
  final VoidCallback? onSave;
  final VoidCallback onDiscard;

  /// The button's word when it isn't "Save" ("Add person").
  final String? label;

  /// Why it can't be saved, or why the last try failed.
  final String? error;

  /// A new record: the bar shows before anything is typed.
  final bool isNew;
  final bool acrossTabs;

  @override
  State<DashSaveBar> createState() => _DashSaveBarState();
}

class _DashSaveBarState extends State<DashSaveBar> {
  DashFootController? _foot;

  bool get _shown => widget.dirty || widget.busy || widget.isNew;

  void _place() => _foot?.show(
    this,
    _shown
        ? (_) => _Bar(
            bar: widget,
            // Read at the press: the form may have changed since.
            onSave: () => widget.onSave?.call(),
            onDiscard: () => widget.onDiscard(),
          )
        : null,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final foot = DashFootHost.maybeOf(context);
    if (foot == _foot) return;
    _foot?.show(this, null);
    _foot = foot;
    _place();
  }

  @override
  void didUpdateWidget(DashSaveBar old) {
    super.didUpdateWidget(old);
    if (old.dirty != widget.dirty ||
        old.busy != widget.busy ||
        old.label != widget.label ||
        old.error != widget.error ||
        old.isNew != widget.isNew ||
        (old.onSave == null) != (widget.onSave == null)) {
      _place();
    }
  }

  @override
  void dispose() {
    _foot?.show(this, null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DashAskBeforeLeaving(
    when: widget.dirty && !widget.busy,
    acrossTabs: widget.acrossTabs,
    child: _foot != null || !_shown
        ? const SizedBox.shrink()
        : _Bar(
            bar: widget,
            onSave: () => widget.onSave?.call(),
            onDiscard: widget.onDiscard,
          ),
  );
}

class _Bar extends StatelessWidget {
  const _Bar({
    required this.bar,
    required this.onSave,
    required this.onDiscard,
  });
  final DashSaveBar bar;
  final VoidCallback onSave;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final t = context.dashStrings;
    final error = bar.error;
    final words = error != null
        ? Semantics(
            liveRegion: true,
            child: Text(
              error,
              style: DashType.body.copyWith(color: c.errorText),
            ),
          )
        : bar.dirty
        ? Text(
            t.unsavedChanges,
            style: DashType.body.copyWith(color: c.textSecondary),
          )
        : null;
    final buttons = Wrap(
      spacing: Space.sm,
      runSpacing: Space.sm,
      alignment: WrapAlignment.end,
      children: [
        if (bar.dirty)
          DashButton(
            label: t.discard,
            variant: DashButtonVariant.outline,
            onPressed: bar.busy ? null : onDiscard,
          ),
        DashButton(
          label: bar.label ?? t.save,
          loading: bar.busy,
          onPressed: bar.onSave == null ? null : onSave,
        ),
      ],
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: t.unsavedChanges,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: Space.lg,
          vertical: Space.md,
        ),
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(Radii.card),
          border: Border.all(color: c.hairline),
          boxShadow: DashShadows.modal(context),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // A long reason on a narrow page takes a line of its own.
            final stacked =
                error != null && constraints.maxWidth < DashMetrics.pageForm;
            if (stacked) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                spacing: Space.sm,
                children: [
                  words!,
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: buttons,
                  ),
                ],
              );
            }
            return Row(
              spacing: Space.lg,
              children: [
                Expanded(child: words ?? const SizedBox.shrink()),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * 0.75,
                  ),
                  child: buttons,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
