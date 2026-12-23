/// Rows pasted from a spreadsheet (the web's `paste-rows-dialog.tsx`): map the
/// columns, see what is wrong with each row, create the good ones.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';

/// A field a pasted column may fill.
typedef PasteField = ({String key, String header});

/// The value of a column that fills nothing.
const String _ignore = '__ignore__';

Future<void> showPasteRowsDialog(
  BuildContext context, {
  required List<PasteField> fields,
  required String? Function(Map<String, String> row) validate,
  required Future<void> Function(List<Map<String, String>> rows) onPasteRows,
}) => DashDialog.show<void>(
  context,
  size: DashDialogSize.lg,
  builder: (_) => PasteRowsDialog(
    fields: fields,
    validate: validate,
    onPasteRows: onPasteRows,
  ),
);

/// Tab- or comma-separated rows (`parseClipboardTable`).
List<List<String>> parsePastedTable(String text) {
  final lines = text
      .replaceAll('\r', '')
      .split('\n')
      .where((l) => l.trim().isNotEmpty)
      .toList();
  final delim = lines.any((l) => l.contains('\t')) ? '\t' : ',';
  return [
    for (final l in lines) [for (final cell in l.split(delim)) cell.trim()],
  ];
}

class PasteRowsDialog extends StatefulWidget {
  const PasteRowsDialog({
    required this.fields,
    required this.validate,
    required this.onPasteRows,
    super.key,
  });

  final List<PasteField> fields;

  /// Why a row can't be created, in words, or null.
  final String? Function(Map<String, String> row) validate;
  final Future<void> Function(List<Map<String, String>> rows) onPasteRows;

  @override
  State<PasteRowsDialog> createState() => _PasteRowsDialogState();
}

class _PasteRowsDialogState extends State<PasteRowsDialog> {
  String _raw = '';

  /// Each pasted column's field; null while pasting.
  List<String>? _map;
  bool _creating = false;

  Future<void> _create(List<Map<String, String>> rows) async {
    setState(() => _creating = true);
    try {
      await widget.onPasteRows(rows);
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.translator;
    final c = context.madarColors;
    final table = parsePastedTable(_raw);
    final map = _map;
    if (map == null) {
      return DashDialog(
        title: t('grid.pasteTitle'),
        description: t('grid.pasteHint'),
        actions: DashDialogActions(
          label: t('common.next'),
          onSave: table.isEmpty
              ? null
              : () => setState(
                  () => _map = [
                    for (var i = 0; i < table.first.length; i++)
                      i < widget.fields.length ? widget.fields[i].key : _ignore,
                  ],
                ),
        ),
        children: [
          DashTextInput(
            value: _raw,
            onChanged: (v) => setState(() => _raw = v),
            minLines: 8,
            maxLines: 12,
            mono: true,
            semanticLabel: t('grid.pasteTitle'),
            placeholder: 'Latte\t45\nCappuccino\t40',
          ),
        ],
      );
    }
    final rows = [
      for (final cells in table)
        {
          for (var i = 0; i < map.length && i < cells.length; i++)
            if (map[i] != _ignore) map[i]: cells[i],
        },
    ];
    final errors = [for (final r in rows) widget.validate(r)];
    final good = [
      for (final (i, r) in rows.indexed)
        if (errors[i] == null) r,
    ];
    return DashDialog(
      title: t('grid.pasteTitle'),
      description: t('grid.pasteHint'),
      actions: DashDialogActions(
        label: t('grid.createN', count: good.length),
        busy: _creating,
        onSave: good.isEmpty ? null : () => _create(good),
      ),
      children: [
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            for (var i = 0; i < map.length; i++)
              SizedBox(
                width: _mapWidth,
                child: DashSelectField<String>(
                  label: t('grid.column', args: {'n': i + 1}),
                  options: [
                    DashOption(value: _ignore, label: t('grid.ignore')),
                    for (final f in widget.fields)
                      DashOption(value: f.key, label: f.header),
                  ],
                  value: map[i],
                  onChanged: (v) => setState(() => map[i] = v),
                ),
              ),
          ],
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: _previewHeight),
          child: SingleChildScrollView(
            child: DashSheetTable(
              compact: true,
              columns: [
                const DashSheetColumn('#', width: Space.xxl),
                for (var i = 0; i < map.length; i++)
                  DashSheetColumn(
                    widget.fields
                            .where((f) => f.key == map[i])
                            .firstOrNull
                            ?.header ??
                        t('grid.ignore'),
                  ),
                if (good.length < rows.length) const DashSheetColumn(''),
              ],
              rows: [
                for (final (r, cells) in table.indexed)
                  DashSheetRow([
                    '${r + 1}',
                    for (var i = 0; i < map.length; i++)
                      i < cells.length
                          ? MadarClippedText(
                              cells[i],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: DashType.small.copyWith(
                                color: map[i] == _ignore
                                    ? c.textMuted
                                    : c.textPrimary,
                                decoration: map[i] == _ignore
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                            )
                          : null,
                    if (good.length < rows.length)
                      errors[r] == null
                          ? null
                          : Text(
                              errors[r]!,
                              style: DashType.small.copyWith(
                                color: c.errorText,
                              ),
                            ),
                  ]),
              ],
            ),
          ),
        ),
        Text(
          t(
            'grid.pasteSummary',
            args: {'valid': good.length, 'total': rows.length},
          ),
          style: DashType.small.copyWith(color: c.textSecondary),
        ),
      ],
    );
  }

  static const double _mapWidth = 160;
  static const double _previewHeight = 256;
}
