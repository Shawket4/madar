/// `/accounting/journal` (web `journal-page.tsx`): every entry of the books,
/// newest first, for the top bar's branch and period, with a search and the
/// source, kind and status filters (all in the address, paged on the
/// server); and on the second tab the documents that could not be posted. A
/// row opens the entry; "New entry" writes a manual one.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show AccountingSettings, EntryKind, EntryStatus, JournalEntry, SourceType;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../entry/manual_entry_dialog.dart';
import '../shared/accounting_data.dart';
import '../shared/accounting_export.dart';
import '../shared/accounting_exports.dart';
import '../shared/accounting_format.dart';
import '../shared/accounting_widgets.dart';
import '../shared/page_parts.dart';
import 'entry_sheet.dart';
import 'unposted_tab.dart';

/// Where an entry came from, in words: "Sales day · POS-2026-12-19".
String entrySourceText(Translator t, JournalEntry e) {
  final source = e.sourceType;
  if (source == null) return '';
  final ref = e.sourceRef ?? '';
  return [sourceLabel(t, source), if (ref.isNotEmpty) ref].join(' · ');
}

/// The poster moved the date past the lock date (it happened earlier).
bool movedPastLock(JournalEntry e) =>
    e.eventDate != null && e.eventDate != e.date;

/// The known value of an enum the address names; null for none.
T? _named<T>(Iterable<T> values, String? asked, String Function(T) name) =>
    values.where((v) => name(v) == asked).firstOrNull;

class JournalPage extends ConsumerWidget {
  const JournalPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return AccountingPage(
      title: t.a('accounting.journal.title', 'Journal'),
      view: (context, ref, orgId, settings) {
        final f = ref.watch(formatProvider);
        // Posting a document again is a setting of the books: someone who
        // can't has nothing to do there.
        final canUnposted = ref.watch(
          authzProvider.select((a) => a.can(Cap.accountingSettingsEdit)),
        );
        final unposted = canUnposted && context.pageParam('tab') == 'unposted';
        final v = unposted
            ? unpostedView(context, ref, orgId)
            : _entries(context, ref, orgId, settings);
        final waiting = settings.unpostedCount;
        final notPosted = t.a('accounting.settings.tabUnposted', 'Not posted');
        return AccountingView(
          scoped: v.scoped,
          description: v.description,
          primary: v.primary,
          exportButton: v.exportButton,
          search: v.search,
          filters: v.filters,
          tabs: DashTabs<String>(
            value: unposted ? 'unposted' : 'entries',
            onChange: (x) =>
                context.setPageParams({'tab': x == 'unposted' ? x : null}),
            onIntent: (x) {
              if (x == 'unposted') ref.warm(unpostedDocumentsProvider(orgId));
            },
            items: [
              DashTab(
                value: 'entries',
                label: t.a('accounting.journal.entries', 'Entries'),
              ),
              DashTab(
                value: 'unposted',
                label: waiting > 0
                    ? '$notPosted (${f.fmtNumber(waiting)})'
                    : notPosted,
                hidden: !canUnposted,
              ),
            ],
          ),
          child: v.child,
        );
      },
    );
  }

  AccountingView _entries(
    BuildContext context,
    WidgetRef ref,
    String orgId,
    AccountingSettings settings,
  ) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final days = ref.watch(scopeDaysProvider);
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final query = context.pageParam('q') ?? '';
    final source = _named(
      SourceType.values.where((s) => s.isKnown),
      context.pageParam('source'),
      (s) => s.value,
    );
    final kind = _named(
      EntryKind.values.where((k) => k.isKnown),
      context.pageParam('kind'),
      (k) => k.value,
    );
    final status = _named(
      EntryStatus.values.where((s) => s.isKnown),
      context.pageParam('status'),
      (s) => s.value,
    );
    final page = (int.tryParse(context.pageParam('page') ?? '') ?? 1) - 1;
    final size = DashPageSizeScope.sizeOf(context);

    EntriesKey keyFor(int p) => (
      orgId: orgId,
      from: days.from,
      to: days.to,
      sourceType: source,
      kind: kind,
      status: status,
      branchId: branchId,
      q: query.trim().isEmpty ? null : query.trim(),
      limit: size,
      offset: p * size,
    );
    final read = ref.watch(journalEntriesProvider(keyFor(page)));

    return AccountingView(
      description: postedThrough(t, f, settings.postedThrough),
      exportButton: DashExportButton(
        key: const ValueKey('journal-export'),
        rowCount: read.value?.total,
        onExport: (_) =>
            accountingExportRead(context, ref, (t, f, logoUrl) async {
              final rows = await ref
                  .read(apiProvider)
                  .accounting
                  .exportJournal(
                    orgId: orgId,
                    from: days.from,
                    to: days.to,
                    branchId: branchId,
                    sourceType: source,
                    kind: kind,
                    status: status,
                    q: query.trim().isEmpty ? null : query.trim(),
                  );
              return journalExcel(
                t,
                f,
                rows,
                from: days.from,
                to: days.to,
                logoUrl: logoUrl,
              );
            }),
      ),
      primary:
          ref.watch(
            authzProvider.select(
              (a) => a.canEverywhere(Cap.accountingEntriesCreate),
            ),
          )
          ? DashButton(
              key: const ValueKey('journal-new-entry'),
              label: t.a('accounting.journal.newEntry', 'New entry'),
              icon: 'plus',
              onPressed: () async {
                final saved = await showManualEntryDialog(context);
                if (saved != null && context.mounted) invalidateAccounting(ref);
              },
            )
          : null,
      search: DashSearch(
        value: query,
        onChange: (v) => context.setPageParams({'q': v}),
        placeholder: t.a(
          'accounting.journal.search',
          'Search ref, memo or source',
        ),
        debounce: const Duration(milliseconds: 300),
      ),
      filters: [
        DashFilterSelect<SourceType>(
          key: const ValueKey('journal-source'),
          label: t.a('accounting.common.source', 'Source'),
          allLabel: t.a('accounting.journal.allSources', 'All sources'),
          options: [
            for (final s in SourceType.values)
              if (s.isKnown) DashOption(value: s, label: sourceLabel(t, s)),
          ],
          value: source,
          onChanged: (v) => context.setPageParams({'source': v?.value}),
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
          onChanged: (v) => context.setPageParams({'kind': v?.value}),
        ),
        DashFilterSelect<EntryStatus>(
          key: const ValueKey('journal-status'),
          label: t.a('accounting.journal.col.status', 'Status'),
          allLabel: t.a('accounting.journal.allStatuses', 'All statuses'),
          options: [
            for (final s in EntryStatus.values)
              if (s.isKnown) DashOption(value: s, label: statusLabel(t, s)),
          ],
          value: status,
          onChanged: (v) => context.setPageParams({'status': v?.value}),
        ),
      ],
      child: DashDataTable<JournalEntry>(
        key: const ValueKey('journal-table'),
        columns: [
          DashColumn(
            id: 'ref',
            label: t.a('accounting.journal.col.ref', 'Entry'),
            text: (e) => e.ref ?? t.a('accounting.journal.draftRef', 'Draft'),
            phone: DashPhoneRole.title,
            minWidth: Space.xxl * 3,
          ),
          DashColumn(
            id: 'date',
            label: t.a('accounting.common.date', 'Date'),
            text: (e) => f.fmtDate(e.date),
            cell: (context, e) => _DateCell(entry: e),
            minWidth: Space.xxl * 4,
          ),
          DashColumn(
            id: 'source',
            label: t.a('accounting.common.source', 'Source'),
            text: (e) {
              final words = entrySourceText(t, e);
              return words.isEmpty ? '—' : words;
            },
            minWidth: Space.xxl * 6,
          ),
          DashColumn(
            id: 'memo',
            label: t.a('accounting.common.memo', 'Memo'),
            text: (e) => (e.memo ?? '').isEmpty ? '—' : e.memo!,
            minWidth: Space.xxl * 5,
          ),
          DashColumn(
            id: 'total',
            label: t.a('accounting.common.total', 'Total'),
            text: (e) => f.fmtMoney(e.total),
            numeric: true,
            minWidth: Space.xxl * 4,
          ),
          DashColumn(
            id: 'kind',
            label: t.a('accounting.journal.col.kind', 'Kind'),
            text: (e) => kindLabel(t, e.kind),
            cell: (context, e) =>
                StatusPill(kindLabel(t, e.kind), kindTone(e.kind)),
            minWidth: Space.xxl * 3 + Space.lg,
          ),
          DashColumn(
            id: 'status',
            label: t.a('accounting.journal.col.status', 'Status'),
            text: (e) => statusLabel(t, e.status),
            cell: (context, e) =>
                StatusPill(statusLabel(t, e.status), statusTone(e.status)),
            minWidth: Space.xxl * 3 + Space.lg,
          ),
        ],
        rows: read.value?.items ?? const [],
        rowKey: (e) => e.id,
        loading: read.awaitingFirst,
        errorMessage: read.hasError && !read.isLoading
            ? errorMessage(read.error, t)
            : null,
        onRetry: () => ref.invalidate(journalEntriesProvider(keyFor(page))),
        retrying: read.isLoading,
        onRowTap: (e) => showEntrySheet(context, entryId: e.id),
        onRowIntent: (e) => ref.warm(journalEntryProvider(e.id)),
        pageIndex: page,
        total: read.value?.total,
        onPageChanged: (i) =>
            context.setPageParams({'page': i == 0 ? null : '${i + 1}'}),
        onPageIntent: (i) => ref.warm(journalEntriesProvider(keyFor(i))),
        empty: DashEmptyState(
          key: const ValueKey('journal-empty'),
          icon: 'book-open',
          title: t.a(
            'accounting.journal.empty',
            'No entries in this range yet. Documents are posted every few minutes.',
          ),
        ),
      ),
    );
  }
}

/// The date booked, and that it was moved past the lock date.
class _DateCell extends ConsumerWidget {
  const _DateCell({required this.entry});

  final JournalEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xs,
      children: [
        Text(ref.watch(formatProvider).fmtDate(entry.date)),
        if (movedPastLock(entry))
          StatusPill(
            t.a('accounting.journal.movedPastLock', 'Moved past the lock date'),
            DashTone.warning,
          ),
      ],
    );
  }
}
