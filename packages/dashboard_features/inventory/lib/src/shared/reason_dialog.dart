/// One note, then one step: "Send back", "Close short", "Cancel order",
/// "Reverse", "Put on hold".
library;

import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';

/// Asks for a note ([label]) and runs [onConfirm] with it. [required] keeps
/// the button off until something is typed. The dialog stays open when the
/// step is refused (the note is not lost); true once done.
Future<bool> showReasonDialog(
  BuildContext context, {
  required String title,
  required String label,
  required String confirmLabel,
  required Future<bool> Function(String note) onConfirm,
  String? description,
  bool required = false,
  bool destructive = false,
}) async =>
    await DashDialog.show<bool>(
      context,
      size: DashDialogSize.sm,
      builder: (_) => _ReasonDialog(
        title: title,
        label: label,
        confirmLabel: confirmLabel,
        onConfirm: onConfirm,
        description: description,
        required: required,
        destructive: destructive,
      ),
    ) ??
    false;

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({
    required this.title,
    required this.label,
    required this.confirmLabel,
    required this.onConfirm,
    required this.required,
    required this.destructive,
    this.description,
  });

  final String title;
  final String label;
  final String confirmLabel;
  final Future<bool> Function(String note) onConfirm;
  final String? description;
  final bool required;
  final bool destructive;

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  String _note = '';
  bool _busy = false;

  Future<void> _confirm() async {
    setState(() => _busy = true);
    final done = await widget.onConfirm(_note.trim());
    if (!mounted) return;
    if (done) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => DashDialog(
    title: widget.title,
    description: widget.description,
    actions: DashDialogActions(
      label: widget.confirmLabel,
      destructive: widget.destructive,
      busy: _busy,
      onSave: widget.required && _note.trim().isEmpty ? null : _confirm,
    ),
    children: [
      DashTextAreaField(
        key: const ValueKey('reason-note'),
        label: widget.label,
        value: _note,
        minLines: 3,
        maxLines: 5,
        onChanged: (v) => setState(() => _note = v),
      ),
    ],
  );
}
