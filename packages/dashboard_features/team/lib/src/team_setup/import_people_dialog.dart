/// A spreadsheet of people (`dawam/add-employees.tsx` `ImportPeopleDialog`,
/// TEAM-EMP-050…056, 075): read the sheet, show every row and what is wrong
/// with it, then — only when asked — one create per row, one at a time, and
/// say row by row who was added and who wasn't.
library;

import 'dart:convert';

import 'package:dashboard_api/dashboard_api.dart'
    show Branch, CreateEmployeeRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/attendance_errors.dart';
import '../shared/staff_query.dart';
import 'import_people.dart';

/// Opens "Import from a spreadsheet"; [context] (the page) shows the run's
/// toast should the dialog be closed mid-run.
Future<void> showImportPeopleDialog(BuildContext context) =>
    DashDialog.show<void>(
      context,
      size: DashDialogSize.lg,
      builder: (_) => ImportPeopleDialog(host: context),
    );

/// The rows of an `.xlsx` (first sheet) or `.csv` (`readSheet`). A file that
/// is not a workbook is refused, as ExcelJS refuses it.
Future<List<List<Object?>>> readSheet(PickedFile file, ExportGateway x) async {
  if (file.name.toLowerCase().endsWith('.csv')) {
    // `File.text()`: UTF-8, a leading byte-order mark dropped.
    var text = utf8.decode(file.bytes, allowMalformed: true);
    if (text.startsWith('﻿')) text = text.substring(1);
    return readCsv(text);
  }
  if (!looksLikeXlsx(file.bytes)) {
    throw const FormatException('Not a spreadsheet');
  }
  final sheets = await x.readXlsx(file.bytes);
  return sheets.isEmpty ? const [] : sheets.first.rows;
}

typedef _Outcome = ({bool ok, String? message});

class ImportPeopleDialog extends ConsumerStatefulWidget {
  const ImportPeopleDialog({this.host, super.key});

  /// The opener, which toasts the run's result once the dialog is gone.
  final BuildContext? host;

  @override
  ConsumerState<ImportPeopleDialog> createState() => _ImportPeopleDialogState();
}

class _ImportPeopleDialogState extends ConsumerState<ImportPeopleDialog> {
  /// One `client_ref` per sheet row across runs (sweep T4): a row whose
  /// answer never came is not added twice when the import runs again.
  final _keys = AttemptKeys();
  ParsedPeople? _parsed;
  String? _fileName;
  Map<int, _Outcome> _outcomes = const {};
  bool _busy = false;

  Future<void> _pick(List<Branch> branches) async {
    final file = await ref
        .read(fileGatewayProvider)
        .pickFile(extensions: const ['xlsx', 'csv']);
    if (file == null) return;
    try {
      final rows = await readSheet(file, ref.read(exportGatewayProvider));
      if (!mounted) return;
      setState(() {
        _parsed = parsePeople(rows, [
          for (final b in branches) (id: b.id, name: b.name),
        ]);
        _fileName = file.name;
        _outcomes = const {};
      });
    } on Object catch (e) {
      if (!mounted) return;
      final t = ref.read(tProvider);
      DashToast.error(
        context,
        attendanceErrorText(e, t, ref.read(formatProvider)),
      );
    }
  }

  /// One at a time: a sheet of 40 people is not worth 40 parallel requests
  /// racing for the same phone-number check.
  Future<void> _run(bool canSetSalary) async {
    final parsed = _parsed;
    if (parsed == null) return;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider);
    final f = ref.read(formatProvider);
    final staff = ref.read(staffRevisionsProvider.notifier);
    final host = widget.host;
    setState(() => _busy = true);
    final done = Map<int, _Outcome>.of(_outcomes);
    for (final p in parsed.people) {
      if (done[p.row]?.ok ?? false) continue;
      try {
        // A sheet row is a staff-app person: a name, a number, a branch.
        final salary = canSetSalary ? p.salaryPiastres : null;
        final act = {
          'name': p.name,
          'phone': p.phone,
          'branch': p.branchId,
          'salary': salary,
        };
        await api.staff.createEmployee(
          body: CreateEmployeeRequest(
            name: p.name,
            phone: p.phone,
            appAccess: true,
            branchIds: [p.branchId],
            baseSalaryPiastres: salary,
            clientRef: _keys.keyFor(act),
          ),
        );
        done[p.row] = (ok: true, message: null);
      } on Object catch (e) {
        done[p.row] = (ok: false, message: attendanceErrorText(e, t, f));
      }
      if (mounted) setState(() => _outcomes = Map.of(done));
    }
    staff.invalidateStaff();
    if (mounted) setState(() => _busy = false);
    // Said even after the dialog closed mid-run (the web's toast is global).
    final at = mounted ? context : host;
    if (at == null || !at.mounted) return;
    final added = done.values.where((o) => o.ok).length;
    DashToast.success(
      at,
      t(
        'dawam.importDone',
        args: {'added': added, 'total': parsed.people.length},
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    // The server keeps a salary only from someone who may set pay.
    final canSetSalary = ref.watch(
      authzProvider.select((a) => a.canEverywhere(Cap.hrPayrollEdit)),
    );
    final branches = ref.watch(branchesProvider).value ?? const <Branch>[];
    final parsed = _parsed;
    final pending = parsed == null
        ? 0
        : parsed.people.where((p) => !(_outcomes[p.row]?.ok ?? false)).length;
    final salariesDropped =
        !canSetSalary &&
        (parsed?.people.any((p) => p.salaryPiastres != null) ?? false);

    return DashDialog(
      title: t('dawam.importTitle'),
      description: t('dawam.importHint'),
      actions: DashDialogActions(
        cancelLabel: t('common.close'),
        label: t('dawam.importRun', args: {'n': pending}),
        busy: _busy,
        onSave: pending == 0 ? null : () => _run(canSetSalary),
      ),
      children: [
        DashFormField<String>(
          label: t('dawam.importFile'),
          builder: (context, _) => Row(
            spacing: Space.md,
            children: [
              // The browser's file input: its button and the file's name.
              DashButton(
                label: t('teamEmployees.chooseFile'),
                icon: 'file-spreadsheet',
                variant: DashButtonVariant.outline,
                onPressed: () => _pick(branches),
              ),
              Expanded(
                child: MadarClippedText(
                  _fileName ?? t('teamEmployees.noFileChosen'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DashType.body.copyWith(color: c.textSecondary),
                ),
              ),
            ],
          ),
        ),
        if (salariesDropped)
          Semantics(
            liveRegion: true,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: Space.md,
                vertical: Space.sm,
              ),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Radii.sm),
                border: Border.all(color: c.hairline),
              ),
              child: Text(
                t('dawam.importNoSalaryRight'),
                style: DashType.body.copyWith(color: c.textSecondary),
              ),
            ),
          ),
        if (parsed != null)
          _Preview(
            parsed: parsed,
            outcomes: _outcomes,
            branches: branches,
            showSalary: canSetSalary,
          ),
      ],
    );
  }
}

/// One preview row: a person, or the problem that skips it.
typedef _Row = ({int row, NewPerson? person, RowError? error});

class _Preview extends ConsumerWidget {
  const _Preview({
    required this.parsed,
    required this.outcomes,
    required this.branches,
    required this.showSalary,
  });

  final ParsedPeople parsed;
  final Map<int, _Outcome> outcomes;
  final List<Branch> branches;
  final bool showSalary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final branchName = {for (final b in branches) b.id: b.name};
    final rows = <_Row>[
      for (final p in parsed.people) (row: p.row, person: p, error: null),
      for (final e in parsed.errors) (row: e.row, person: null, error: e),
    ]..sort((a, b) => a.row.compareTo(b.row));

    String problem(RowError e) =>
        t('dawam.${e.key}', args: {'value': e.value ?? ''});
    String salaryOf(NewPerson p) => !showSalary || p.salaryPiastres == null
        ? '—'
        : f.fmtMoney(p.salaryPiastres);

    Widget result(_Row r) {
      final out = outcomes[r.row];
      if (out != null && out.ok) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          spacing: Space.xs,
          children: [
            DashIcon('check-circle-2', color: c.success),
            Text(
              t('dawam.importAdded'),
              style: DashType.body.copyWith(color: c.success),
            ),
          ],
        );
      }
      if (out != null) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          spacing: Space.xs,
          children: [
            DashIcon('circle-alert', color: c.danger),
            Flexible(
              child: Text(
                out.message ?? '',
                style: DashType.body.copyWith(color: c.errorText),
              ),
            ),
          ],
        );
      }
      if (r.error != null) {
        return Text(
          t('dawam.importSkipped'),
          style: DashType.small.copyWith(color: c.textSecondary),
        );
      }
      return const SizedBox.shrink();
    }

    final body = DashType.body.copyWith(color: c.textPrimary);
    final mono = DashType.mono.copyWith(color: c.textPrimary);

    if (DashBreakpoints.isPhone(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          for (final r in rows)
            DashCard(
              key: ValueKey('import-row-${r.row}'),
              padding: const EdgeInsets.all(Space.md),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Space.md,
                children: [
                  Text(ltr('${r.row}'), style: mono),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: Space.xs,
                      children: [
                        if (r.person case final p?) ...[
                          Text(p.name, style: DashType.bodyMedium),
                          Text(
                            phoneCell(p.phone),
                            textDirection: TextDirection.ltr,
                            style: mono,
                          ),
                          Text(branchName[p.branchId] ?? '', style: body),
                          Text(salaryOf(p), style: mono),
                        ] else
                          Text(
                            problem(r.error!),
                            style: DashType.body.copyWith(color: c.errorText),
                          ),
                        result(r),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    }

    return DashSheetTable(
      compact: true,
      columns: [
        const DashSheetColumn('#', width: 48),
        DashSheetColumn(t('staff.name'), minWidth: 120),
        DashSheetColumn(t('dawam.whatsapp'), width: 150),
        DashSheetColumn(t('dawam.branch'), minWidth: 90),
        DashSheetColumn(t('dawam.salary'), figures: true),
        const DashSheetColumn('', minWidth: 90),
      ],
      rows: [
        for (final r in rows)
          DashSheetRow(key: ValueKey('import-row-${r.row}'), [
            ltr('${r.row}'),
            if (r.person case final p?) ...[
              p.name,
              Text(
                phoneCell(p.phone),
                textDirection: TextDirection.ltr,
                style: mono,
              ),
              branchName[p.branchId] ?? '',
              salaryOf(p),
            ] else ...[
              Text(
                problem(r.error!),
                style: DashType.body.copyWith(color: c.errorText),
              ),
              null,
              null,
              null,
            ],
            result(r),
          ]),
      ],
    );
  }
}
