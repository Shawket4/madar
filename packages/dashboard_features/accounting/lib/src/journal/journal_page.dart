/// `/accounting/journal`: every journal entry of the books, newest first, by
/// date, source, kind, status, branch and a search over reference and memo,
/// paged on the server. A row opens its sheet ([showEntrySheet]). "New entry"
/// writes a manual one; the journal exports as a spreadsheet.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show EntryKind, EntryStatus, JournalEntry, JournalExportRow, SourceType;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../entry/manual_entry_dialog.dart';
import '../shared/accounting_data.dart';
import '../shared/accounting_export.dart';
import '../shared/accounting_format.dart';
import '../shared/accounting_widgets.dart';
import 'entry_sheet.dart';

final journalFromProvider = cellProvider<String?>(null);
final journalToProvider = cellProvider<String?>(null);
final journalSourceProvider = cellProvider<SourceType?>(null);
final journalKindProvider = cellProvider<EntryKind?>(null);
final journalStatusProvider = cellProvider<EntryStatus?>(null);
final journalBranchProvider = cellProvider<String?>(null);
final journalQueryProvider = cellProvider<String>('');
final journalPageProvider = cellProvider<int>(0);
final journalExportingProvider = cellProvider<bool>(false);

/// The journal opens on the last 30 days.
const int journalDefaultDays = 30;

/// Where an entry came from, in words: the document's reference or "Manual
/// entry".
String entrySourceText(Translator t, JournalEntry e) {
  final source = e.sourceType;
  if (source == null || source == SourceType.manual) {
    return t.a('accounting.sourceTypes.manual', 'Manual entry');
  }
  final ref = e.sourceRef;
  return ref == null || ref.isEmpty
      ? sourceLabel(t, source)
      : '${sourceLabel(t, source)} · $ref';
}

class JournalPage extends ConsumerWidget {
  const JournalPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return AccountingPage(
      title: t.a('nav.accJournal', 'Journal'),
      view: (context, ref, orgId, settings) {
        final can = ref.watch(authzProvider);
        final exporting = ref.watch(journalExportingProvider);
        return (
          tabs: null,
          actions: <Widget>[
            DashExportButton(
              key: const ValueKey('journal-export'),
              loading: exporting,
              enabled: can.can(Cap.accountingReportsRead),
              onExport: (_) => _export(context, ref, orgId),
            ),
            if (can.can(Cap.accountingEntriesCreate))
              DashButton(
                key: const ValueKey('journal-new-entry'),
                label: t.a('accounting.journal.newEntry', 'New entry'),
                icon: 'plus-circle',
                onPressed: () async {
                  final saved = await showManualEntryDialog(context);
                  if (saved != null) invalidateAccounting(ref);
                },
              ),
          ],
          body: JournalBody(
            orgId: orgId,
            postedThrough: settings.postedThrough,
          ),
        );
      },
    );
  }

  /// Every row of the filters' period, written as a spreadsheet.
  Future<void> _export(
    BuildContext context,
    WidgetRef ref,
    String orgId,
  ) async {
    final t = ref.read(tProvider);
    final today = context.dashFormats.today();
    final range = journalRange(
      ref.read(journalFromProvider),
      ref.read(journalToProvider),
      today,
    );
    ref.read(journalExportingProvider.notifier).set(true);
    try {
      final rows = await ref
          .read(apiProvider)
          .accounting
          .exportJournal(
            orgId: orgId,
            from: range.from,
            to: range.to,
            branchId: ref.read(journalBranchProvider),
          );
      if (!context.mounted) return;
      await accountingExportExcel(
        context,
        ref,
        journalExcel(
          t,
          rows,
          from: range.from,
          to: range.to,
          logoUrl: exportLogoUrl(ref.read(publicBrandProvider).value),
        ),
      );
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    } finally {
      ref.read(journalExportingProvider.notifier).set(false);
    }
  }
}

/// The period the filters show: what was picked, else the last
/// [journalDefaultDays] days to [today].
({String from, String to}) journalRange(
  String? from,
  String? to,
  DateTime today,
) {
  final end = to ?? ymd(today);
  return (from: from ?? addDays(end, -(journalDefaultDays - 1)), to: end);
}

/// The workbook of the journal's rows, worded by [t].
ExcelConfig journalExcel(
  Translator t,
  List<JournalExportRow> rows, {
  required String from,
  required String to,
  String? logoUrl,
}) {
  ExcelColumn<JournalExportRow> col(
    String header,
    Object? Function(JournalExportRow r) v,
    ExcelColumnType type,
    double width, {
    bool total = false,
  }) => ExcelColumn<JournalExportRow>(
    header: header,
    accessor: v,
    type: type,
    width: width,
    total: total,
  );
  return ExcelConfig(
    filename: 'Madar-Journal',
    logoUrl: logoUrl,
    sheets: [
      ExcelSheet<JournalExportRow>(
        name: t.a('nav.accJournal', 'Journal'),
        title: t.a('nav.accJournal', 'Journal'),
        subtitle: '$from – $to',
        rows: rows,
        totals: true,
        columns: [
          col(
            t.a('accounting.common.date', 'Date'),
            (r) => r.date,
            ExcelColumnType.date,
            14,
          ),
          col(
            t.a('accounting.common.reference', 'Reference'),
            (r) => r.entryRef ?? '',
            ExcelColumnType.text,
            14,
          ),
          col(
            t.a('accounting.journal.col.kind', 'Kind'),
            (r) => kindLabel(t, r.kind),
            ExcelColumnType.text,
            16,
          ),
          col(
            t.a('accounting.common.source', 'Source'),
            (r) => r.sourceRef ?? '',
            ExcelColumnType.text,
            20,
          ),
          col(
            t.a('accounting.common.memo', 'Memo'),
            (r) => r.memo ?? '',
            ExcelColumnType.text,
            32,
          ),
          col(
            t.a('accounting.common.code', 'Code'),
            (r) => r.accountCode,
            ExcelColumnType.text,
            10,
          ),
          col(
            t.a('accounting.common.account', 'Account'),
            (r) => r.accountName,
            ExcelColumnType.text,
            30,
          ),
          col(
            t.a('accounting.common.branch', 'Branch'),
            (r) => r.branchName ?? '',
            ExcelColumnType.text,
            20,
          ),
          col(
            t.a('accounting.common.supplier', 'Supplier'),
            (r) => r.supplierName ?? '',
            ExcelColumnType.text,
            20,
          ),
          col(
            t.a('accounting.journal.col.label', 'Label'),
            (r) => r.label ?? '',
            ExcelColumnType.text,
            24,
          ),
          col(
            t.a('accounting.common.debit', 'Debit'),
            (r) => r.debit,
            ExcelColumnType.money,
            16,
            total: true,
          ),
          col(
            t.a('accounting.common.credit', 'Credit'),
            (r) => r.credit,
            ExcelColumnType.money,
            16,
            total: true,
          ),
        ],
      ),
    ],
  );
}

/// The filters, the table and the "posted through" line.
class JournalBody extends ConsumerWidget {
  const JournalBody({
    required this.orgId,
    required this.postedThrough,
    super.key,
  });

  final String orgId;
  final String? postedThrough;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final today = context.dashFormats.today();
    final from = ref.watch(journalFromProvider);
    final to = ref.watch(journalToProvider);
    final source = ref.watch(journalSourceProvider);
    final kind = ref.watch(journalKindProvider);
    final status = ref.watch(journalStatusProvider);
    final branchId = ref.watch(journalBranchProvider);
    final query = ref.watch(journalQueryProvider);
    final page = ref.watch(journalPageProvider);
    final branches = ref.watch(activeBranchesProvider) ?? const [];
    final size = DashPageSizeScope.sizeOf(context);
    final range = journalRange(from, to, today);

    EntriesKey keyFor(int p) => (
      orgId: orgId,
      from: range.from,
      to: range.to,
      sourceType: source,
      kind: kind,
      status: status,
      branchId: branchId,
      q: query.trim().isEmpty ? null : query.trim(),
      limit: size,
      offset: p * size,
    );

    final async = ref.watch(journalEntriesProvider(keyFor(page)));
    final rows = async.value?.items ?? const <JournalEntry>[];

    /// A filter changed: back to the first page.
    void reset(void Function() change) {
      change();
      ref.read(journalPageProvider.notifier).set(0);
    }

    final toolbar = Wrap(
      spacing: Space.sm,
      runSpacing: Space.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 220,
          child: DashTextInput(
            key: const ValueKey('journal-search'),
            value: query,
            placeholder: t.a(
              'accounting.journal.searchPlaceholder',
              'Reference, memo or document',
            ),
            semanticLabel: t.a('common.search', 'Search'),
            leadingIcon: 'search',
            clearable: true,
            onChanged: (v) =>
                reset(() => ref.read(journalQueryProvider.notifier).set(v)),
          ),
        ),
        DashFilterSelect<SourceType>(
          key: const ValueKey('journal-source'),
          label: t.a('accounting.common.source', 'Source'),
          allLabel: t.a('accounting.journal.allSources', 'All sources'),
          options: [
            for (final s in SourceType.values)
              if (s.isKnown) DashOption(value: s, label: sourceLabel(t, s)),
          ],
          value: source,
          onChanged: (v) =>
              reset(() => ref.read(journalSourceProvider.notifier).set(v)),
        ),
        DashFilterSelect<EntryKind>(
          key: const ValueKey('journal-kind'),
          label: t.a('accounting.journal.col.kind', 'Kind'),
          allLabel: t.a('accounting.journal.allKinds', 'All kinds'),
          options: [
            for (final k in EntryKind.values)
              if (k.isKnown) DashOption(value: k, label: kindLabel(t, k)),
          ],
          value: kind,
          onChanged: (v) =>
              reset(() => ref.read(journalKindProvider.notifier).set(v)),
        ),
        DashFilterSelect<EntryStatus>(
          key: const ValueKey('journal-status'),
          label: t.a('common.status', 'Status'),
          allLabel: t.a('accounting.journal.allStatuses', 'All statuses'),
          options: [
            for (final s in EntryStatus.values)
              if (s.isKnown) DashOption(value: s, label: statusLabel(t, s)),
          ],
          value: status,
          onChanged: (v) =>
              reset(() => ref.read(journalStatusProvider.notifier).set(v)),
        ),
        if (branches.length > 1)
          DashFilterSelect<String>(
            key: const ValueKey('journal-branch'),
            label: t.a('accounting.common.branch', 'Branch'),
            allLabel: t.a('accounting.common.allBranches', 'All branches'),
            options: [
              for (final b in branches) DashOption(value: b.id, label: b.name),
            ],
            value: branchId,
            onChanged: (v) =>
                reset(() => ref.read(journalBranchProvider.notifier).set(v)),
          ),
        DashDateRangeField(
          key: const ValueKey('journal-range'),
          from: parseYmd(range.from),
          to: parseYmd(range.to),
          fromLabel: t.a('common.from', 'From'),
          toLabel: t.a('common.to', 'To'),
          onChanged: (a, b) => reset(() {
            if (a != null) ref.read(journalFromProvider.notifier).set(ymd(a));
            if (b != null) ref.read(journalToProvider.notifier).set(ymd(b));
          }),
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        PostedThroughLine(postedThrough),
        DashDataTable<JournalEntry>(
          key: const ValueKey('journal-table'),
          toolbar: toolbar,
          columns: [
            DashColumn<JournalEntry>(
              id: 'date',
              label: t.a('accounting.common.date', 'Date'),
              text: (e) => e.date,
              cell: (context, e) => Text(f.fmtDate(e.date)),
              searchable: false,
              minWidth: 120,
            ),
            DashColumn<JournalEntry>(
              id: 'ref',
              label: t.a('accounting.common.reference', 'Reference'),
              text: (e) => e.ref ?? '',
              cell: (context, e) => Text(
                e.ref ?? t.a('accounting.journal.draftRef', 'Draft'),
                style: DashType.mono.copyWith(
                  color: context.madarColors.textPrimary,
                ),
                textDirection: TextDirection.ltr,
              ),
              minWidth: 96,
            ),
            DashColumn<JournalEntry>(
              id: 'what',
              label: t.a('accounting.journal.col.entry', 'Entry'),
              text: (e) => '${e.memo ?? ''} ${entrySourceText(t, e)}',
              cell: (context, e) => _EntryCell(entry: e, t: t),
              phone: DashPhoneRole.title,
              minWidth: 240,
            ),
            DashColumn<JournalEntry>(
              id: 'kind',
              label: t.a('accounting.journal.col.kind', 'Kind'),
              text: (e) => kindLabel(t, e.kind),
              cell: (context, e) =>
                  StatusPill(kindLabel(t, e.kind), kindTone(e.kind)),
              searchable: false,
              minWidth: 120,
            ),
            DashColumn<JournalEntry>(
              id: 'status',
              label: t.a('common.status', 'Status'),
              text: (e) => statusLabel(t, e.status),
              cell: (context, e) =>
                  StatusPill(statusLabel(t, e.status), statusTone(e.status)),
              searchable: false,
              minWidth: 110,
            ),
            DashColumn<JournalEntry>(
              id: 'total',
              label: t.a('accounting.common.total', 'Total'),
              text: (e) => '${e.total}',
              cell: (context, e) => MoneyFigure(e.total),
              numeric: true,
              searchable: false,
              minWidth: 130,
            ),
          ],
          rows: rows,
          rowKey: (e) => e.id,
          loading: async.awaitingFirst,
          errorMessage: async.hasError && !async.isLoading
              ? errorMessage(async.error, t)
              : null,
          onRetry: () => ref.invalidate(journalEntriesProvider(keyFor(page))),
          retrying: async.isLoading,
          onRowTap: (e) => showEntrySheet(context, entryId: e.id),
          onRowIntent: (e) => ref.warm(journalEntryProvider(e.id)),
          pageIndex: page,
          total: async.value?.total,
          onPageChanged: (i) => ref.read(journalPageProvider.notifier).set(i),
          onPageIntent: (i) => ref.warm(journalEntriesProvider(keyFor(i))),
          empty: DashEmptyState(
            key: const ValueKey('journal-empty'),
            icon: 'book-open',
            title: t.a('accounting.journal.empty', 'No entries match.'),
          ),
        ),
      ],
    );
  }
}

/// An entry's first line: its memo or where it came from; below it the
/// document and the branch.
class _EntryCell extends StatelessWidget {
  const _EntryCell({required this.entry, required this.t});

  final JournalEntry entry;
  final Translator t;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final memo = entry.memo;
    final title = memo != null && memo.isNotEmpty
        ? memo
        : entrySourceText(t, entry);
    final sub = [
      if (memo != null && memo.isNotEmpty) entrySourceText(t, entry),
      if (entry.branchName != null) entry.branchName!,
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        MadarClippedText(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: DashType.bodyMedium.copyWith(color: c.textPrimary),
        ),
        if (sub.isNotEmpty)
          MadarClippedText(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
      ],
    );
  }
}
