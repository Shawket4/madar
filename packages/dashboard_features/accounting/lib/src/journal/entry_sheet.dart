/// A journal entry's sheet ([showEntrySheet]): its facts, its lines with the
/// totals, and the entries it reverses or is reversed by. The buttons follow
/// the entry's state and the person's capabilities:
///
/// * a manual draft: Edit, Delete, and Post;
/// * a posted manual or opening entry: Reverse (a reason and a date);
/// * an entry from a document: no buttons, it reads "From a document" (the
///   document is corrected instead, and the books follow).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        EntryStatus,
        JournalEntry,
        JournalLine,
        PostJournalEntry,
        ReverseJournalEntry;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../entry/manual_entry_dialog.dart';
import '../shared/accounting_data.dart';
import '../shared/accounting_format.dart';
import '../shared/accounting_widgets.dart';
import 'journal_page.dart' show entrySourceText, movedPastLock;
import 'reverse_dialog.dart';

/// Opens the sheet on the entry [entryId].
Future<void> showEntrySheet(BuildContext context, {required String entryId}) =>
    DashSidePanel.show<void>(
      context,
      width: 680,
      builder: (_) => EntrySheet(entryId: entryId),
    );

/// A step of the entry is running (its button spins, the others rest).
final entryBusyProvider = cellProvider<bool>(false);

class EntrySheet extends ConsumerWidget {
  const EntrySheet({required this.entryId, super.key});

  final String entryId;

  /// Runs one step of the entry (the server decides if it may), then
  /// refreshes everything the books show.
  Future<void> _act(
    BuildContext context,
    WidgetRef ref,
    Future<Object?> Function() call,
    String doneKey,
    String doneEnglish, {
    bool close = false,
  }) async {
    final t = ref.read(tProvider);
    final busy = ref.read(entryBusyProvider.notifier);
    busy.set(true);
    try {
      await call();
      invalidateAccounting(ref);
      if (!context.mounted) return;
      DashToast.success(context, t.a(doneKey, doneEnglish));
      busy.set(false);
      if (close) Navigator.of(context).pop();
    } on Object catch (e) {
      busy.set(false);
      if (!context.mounted) return;
      DashToast.error(context, errorMessage(e, t));
      if (isStaleRefusal(e)) invalidateAccounting(ref);
    }
  }

  Future<void> _post(BuildContext context, WidgetRef ref, JournalEntry e) =>
      _act(
        context,
        ref,
        () => ref
            .read(apiProvider)
            .accounting
            .postJournalEntry(id: e.id, body: const PostJournalEntry()),
        'accounting.journal.toast.posted',
        'Entry posted.',
      );

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    JournalEntry e,
  ) async {
    final t = ref.read(tProvider);
    final ok = await dashConfirm(
      context,
      title: t.a(
        'accounting.journal.confirmDelete',
        'Delete the draft of {{amount}}?',
        args: {'amount': ref.read(formatProvider).fmtMoney(e.total)},
      ),
      text: t.a(
        'accounting.journal.confirmDeleteBody',
        'It was never posted, so the books don’t change.',
      ),
      verb: t.a('common.delete', 'Delete'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    await _act(
      context,
      ref,
      () => ref.read(apiProvider).accounting.deleteJournalEntry(id: e.id),
      'accounting.journal.toast.deleted',
      'Draft deleted.',
      close: true,
    );
  }

  /// Reverses the entry, then shows the reversal.
  Future<void> _reverse(
    BuildContext context,
    WidgetRef ref,
    JournalEntry e,
  ) async {
    final answer = await showReverseDialog(context, entryRef: e.ref ?? e.id);
    if (answer == null || !context.mounted) return;
    String? reversalId;
    await _act(
      context,
      ref,
      () async {
        final r = await ref
            .read(apiProvider)
            .accounting
            .reverseJournalEntry(
              id: e.id,
              body: ReverseJournalEntry(
                date: answer.date,
                reason: answer.reason,
              ),
            );
        reversalId = r.id;
        return r;
      },
      'accounting.journal.toast.reversed',
      'Entry reversed.',
    );
    final id = reversalId;
    if (id != null && context.mounted) {
      await showEntrySheet(context, entryId: id);
    }
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    JournalEntry e,
  ) async {
    final saved = await showManualEntryDialog(context, entry: e);
    if (saved != null) invalidateAccounting(ref);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final async = ref.watch(journalEntryProvider(entryId));
    final e = async.value;
    if (e == null) {
      return DashSurface(
        title: t.a('nav.accJournal', 'Journal'),
        body: async.hasError && !async.isLoading
            ? DashErrorState(
                message: errorMessage(async.error, t),
                onRetry: () => ref.invalidate(journalEntryProvider(entryId)),
                retrying: async.isLoading,
              )
            : const Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.md,
                children: [
                  DashSkeleton(height: Space.xxl),
                  DashSkeleton(height: Space.xxl * 4),
                ],
              ),
      );
    }

    final authz = ref.watch(authzProvider);
    final busy = ref.watch(entryBusyProvider);
    final fromDocument = isFromDocument(e.sourceType);
    final isDraft = e.status == EntryStatus.draft;
    final isPosted = e.status == EntryStatus.posted;
    // The books are the whole business's: the server refuses an entry from
    // someone held to some branches.
    final canEdit =
        isDraft &&
        !fromDocument &&
        authz.canEverywhere(Cap.accountingEntriesCreate);
    final canPost =
        isDraft &&
        !fromDocument &&
        authz.canEverywhere(Cap.accountingEntriesPost);
    final canReverse =
        isPosted &&
        isHandWritten(e.kind) &&
        e.reversedById == null &&
        authz.canEverywhere(Cap.accountingEntriesPost);
    final c = context.madarColors;

    final facts = <(String, Widget)>[
      if (e.createdByName != null)
        (
          t.a('accounting.journal.createdBy', 'Written by'),
          Text(e.createdByName!),
        ),
      if (e.postedByName != null)
        (
          t.a('accounting.journal.postedBy', 'Posted by'),
          Text(e.postedByName!),
        ),
      if (e.reversesId != null)
        (
          t.a('accounting.journal.reverses', 'Reverses'),
          _EntryLink(
            key: const ValueKey('entry-reverses'),
            text: e.reversesRef ?? e.reversesId!,
            onTap: () => showEntrySheet(context, entryId: e.reversesId!),
          ),
        ),
      if (e.reversedById != null)
        (
          t.a('accounting.journal.reversedBy', 'Reversed by'),
          _EntryLink(
            key: const ValueKey('entry-reversed-by'),
            text: e.reversedByRef ?? e.reversedById!,
            onTap: () => showEntrySheet(context, entryId: e.reversedById!),
          ),
        ),
    ];

    return DashSurface(
      title: e.ref ?? t.a('accounting.journal.draftRef', 'Draft'),
      titleTrailing: Wrap(
        spacing: Space.xs,
        children: [
          StatusPill(statusLabel(t, e.status), statusTone(e.status)),
          StatusPill(kindLabel(t, e.kind), kindTone(e.kind)),
        ],
      ),
      description: [
        f.fmtDate(e.date),
        for (final x in [entrySourceText(t, e), e.branchName ?? ''])
          if (x.isNotEmpty) x,
      ].join(' · '),
      wrapActions: true,
      actions: [
        if (canEdit)
          DashButton(
            key: const ValueKey('entry-delete'),
            label: t.a('common.delete', 'Delete'),
            variant: DashButtonVariant.outlineDanger,
            onPressed: busy ? null : () => _delete(context, ref, e),
          ),
        if (canEdit)
          DashButton(
            key: const ValueKey('entry-edit'),
            label: t.a('common.edit', 'Edit'),
            variant: DashButtonVariant.outline,
            onPressed: busy ? null : () => _edit(context, ref, e),
          ),
        if (canReverse)
          DashButton(
            key: const ValueKey('entry-reverse'),
            label: t.a('accounting.journal.reverse', 'Reverse'),
            variant: DashButtonVariant.outlineDanger,
            onPressed: busy ? null : () => _reverse(context, ref, e),
          ),
        if (canPost)
          DashButton(
            key: const ValueKey('entry-post'),
            label: t.a('accounting.journal.post', 'Post'),
            loading: busy,
            onPressed: () => _post(context, ref, e),
          ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          if ((e.memo ?? '').isNotEmpty)
            Text(e.memo!, style: DashType.body.copyWith(color: c.textPrimary)),
          if (movedPastLock(e))
            Text(
              key: const ValueKey('entry-moved-past-lock'),
              t.a(
                'accounting.journal.movedPastLockBody',
                'It happened on {{date}}, which is locked, so it is booked on {{booked}}.',
                args: {
                  'date': f.fmtDate(e.eventDate),
                  'booked': f.fmtDate(e.date),
                },
              ),
              style: DashType.small.copyWith(color: c.textSecondary),
            ),
          if (facts.isNotEmpty) _FactsGrid(entries: facts),
          EntryLines(entry: e),
          if (fromDocument)
            Text(
              key: const ValueKey('entry-from-document'),
              t.a(
                'accounting.journal.fromDocument',
                'From a document. It is posted automatically: correct the document, not this entry.',
              ),
              style: DashType.small.copyWith(color: c.textSecondary),
            ),
        ],
      ),
    );
  }
}

/// The entry's lines (account, branch, supplier, label, debit, credit) with
/// the totals. The branch and supplier columns show when a line has one.
class EntryLines extends ConsumerWidget {
  const EntryLines({required this.entry, super.key});

  final JournalEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final lines = entry.lines;
    final showBranch = lines.any((l) => (l.branchName ?? '').isNotEmpty);
    final showSupplier = lines.any((l) => (l.supplierName ?? '').isNotEmpty);
    // Of the lines shown: someone limited to some branches reads a part of
    // the entry, which need not balance.
    final debitTotal = lines.fold<int>(0, (n, l) => n + l.debit);
    final creditTotal = lines.fold<int>(0, (n, l) => n + l.credit);
    DashSheetColumn figures(String label) =>
        DashSheetColumn(label, figures: true, minWidth: Space.xxl * 3);
    final debit = t.a('accounting.common.debit', 'Debit');
    final credits = t.a('accounting.common.credit', 'Credit');
    // Two money columns don't fit a phone: there the debits come first, then
    // the credits, each with its total and the rest under its account.
    if (DashBreakpoints.isPhone(context)) {
      List<DashSheetRow> group(
        String name,
        int total,
        int Function(JournalLine l) of,
      ) => [
        DashSheetRow.group(name),
        for (final l in lines)
          if (of(l) != 0)
            DashSheetRow([
              _TwoLineAccount(
                '${l.accountCode} ${l.accountName}',
                [
                  l.branchName,
                  l.supplierName,
                  l.label,
                ].nonNulls.where((w) => w.isNotEmpty).join(' · '),
              ),
              f.fmtMoney(of(l)),
            ]),
        DashSheetRow.total([
          t.a('accounting.common.total', 'Total'),
          f.fmtMoney(total),
        ]),
      ];
      return DashSheetTable(
        key: const ValueKey('entry-lines'),
        compact: true,
        columns: [
          DashSheetColumn(t.a('accounting.common.account', 'Account')),
          figures(t.a('accounting.statements.amount', 'Amount')),
        ],
        rows: [
          ...group(debit, debitTotal, (l) => l.debit),
          ...group(credits, creditTotal, (l) => l.credit),
        ],
      );
    }
    return DashSheetTable(
      key: const ValueKey('entry-lines'),
      compact: true,
      columns: [
        DashSheetColumn(
          t.a('accounting.common.account', 'Account'),
          minWidth: Space.xxl * 5,
        ),
        if (showBranch)
          DashSheetColumn(
            t.a('accounting.common.branch', 'Branch'),
            minWidth: Space.xxl * 3 + Space.lg,
          ),
        if (showSupplier)
          DashSheetColumn(
            t.a('accounting.common.supplier', 'Supplier'),
            minWidth: Space.xxl * 3 + Space.lg,
          ),
        DashSheetColumn(t.a('accounting.journal.col.label', 'Label')),
        figures(debit),
        figures(credits),
      ],
      rows: [
        for (final l in lines)
          DashSheetRow([
            '${l.accountCode} ${l.accountName}',
            if (showBranch) l.branchName ?? '',
            if (showSupplier) l.supplierName ?? '',
            l.label ?? '',
            side(f, l.debit),
            side(f, l.credit),
          ]),
        DashSheetRow.total([
          t.a('accounting.common.total', 'Total'),
          if (showBranch) null,
          if (showSupplier) null,
          null,
          f.fmtMoney(debitTotal),
          f.fmtMoney(creditTotal),
        ]),
      ],
    );
  }
}

/// An account, and under it where the line belongs.
class _TwoLineAccount extends StatelessWidget {
  const _TwoLineAccount(this.account, this.under);

  final String account;
  final String under;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        DashDataText(
          account,
          style: DashType.body.copyWith(color: c.textPrimary),
        ),
        if (under.isNotEmpty)
          DashDataText(
            under,
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
      ],
    );
  }
}

/// Label over value, two to a line.
class _FactsGrid extends StatelessWidget {
  const _FactsGrid({required this.entries});

  final List<(String, Widget)> entries;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return LayoutBuilder(
      builder: (context, box) {
        final w = (box.maxWidth - Space.lg) / 2;
        return Wrap(
          spacing: Space.lg,
          runSpacing: Space.sm,
          children: [
            for (final (label, value) in entries)
              SizedBox(
                width: w,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: DashType.small.copyWith(color: c.textSecondary),
                    ),
                    DefaultTextStyle.merge(
                      style: DashType.body.copyWith(color: c.textPrimary),
                      child: value,
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The reference of another entry, as a link that opens its sheet.
class _EntryLink extends StatelessWidget {
  const _EntryLink({required this.text, required this.onTap, super.key});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Text(
      text,
      style: DashType.mono.copyWith(
        color: context.madarColors.accent,
        decoration: TextDecoration.underline,
      ),
      textDirection: TextDirection.ltr,
    ),
  );
}
