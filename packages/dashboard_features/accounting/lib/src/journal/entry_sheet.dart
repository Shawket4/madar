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
        EntryKind,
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
import 'journal_page.dart' show entrySourceText;
import 'reverse_dialog.dart';

/// Opens the sheet on the entry [entryId].
Future<void> showEntrySheet(BuildContext context, {required String entryId}) =>
    showDashSidePanel<void>(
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
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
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
        'accounting.entry.posted',
        'Entry posted.',
      );

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    JournalEntry e,
  ) async {
    final t = ref.read(tProvider);
    final ok = await showDashConfirm(
      context,
      title: t.a('accounting.entry.deleteTitle', 'Delete this draft?'),
      description: t.a(
        'accounting.entry.deleteBody',
        'The draft is removed. Nothing was booked.',
      ),
      confirmLabel: t.a('common.delete', 'Delete'),
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    await _act(
      context,
      ref,
      () => ref.read(apiProvider).accounting.deleteJournalEntry(id: e.id),
      'accounting.entry.deleted',
      'Draft deleted.',
      close: true,
    );
  }

  Future<void> _reverse(
    BuildContext context,
    WidgetRef ref,
    JournalEntry e,
  ) async {
    final answer = await showReverseDialog(context, entryRef: e.ref ?? e.id);
    if (answer == null || !context.mounted) return;
    await _act(
      context,
      ref,
      () => ref
          .read(apiProvider)
          .accounting
          .reverseJournalEntry(
            id: e.id,
            body: ReverseJournalEntry(date: answer.date, reason: answer.reason),
          ),
      'accounting.entry.reversed',
      'Entry reversed.',
    );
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
    final canEdit =
        isDraft && !fromDocument && authz.can(Cap.accountingEntriesCreate);
    final canPost =
        isDraft && !fromDocument && authz.can(Cap.accountingEntriesPost);
    final canReverse =
        isPosted &&
        isHandWritten(e.kind) &&
        e.reversedById == null &&
        authz.can(Cap.accountingEntriesPost);
    final c = context.madarColors;

    final debit = e.lines.fold<int>(0, (n, l) => n + l.debit);
    final credit = e.lines.fold<int>(0, (n, l) => n + l.credit);

    final facts = <(String, Widget)>[
      (t.a('accounting.common.date', 'Date'), Text(f.fmtDate(e.date))),
      if (e.eventDate != null && e.eventDate != e.date)
        (
          t.a('accounting.entry.eventDate', 'Business date'),
          Text(f.fmtDate(e.eventDate)),
        ),
      (t.a('accounting.common.source', 'Source'), Text(entrySourceText(t, e))),
      if (e.branchName != null)
        (t.a('accounting.common.branch', 'Branch'), Text(e.branchName!)),
      if (e.createdByName != null)
        (
          t.a('accounting.entry.createdBy', 'Written by'),
          Text(e.createdByName!),
        ),
      if (e.postedAt != null)
        (
          t.a('accounting.entry.postedOn', 'Posted'),
          Text(
            [
              f.fmtDateTime(e.postedAt),
              if (e.postedByName != null) e.postedByName!,
            ].join(' · '),
          ),
        ),
      if (e.reversesId != null)
        (
          t.a('accounting.entry.reverses', 'Reverses'),
          _EntryLink(
            key: const ValueKey('entry-reverses'),
            text: e.reversesRef ?? e.reversesId!,
            onTap: () => showEntrySheet(context, entryId: e.reversesId!),
          ),
        ),
      if (e.reversedById != null)
        (
          t.a('accounting.entry.reversedBy', 'Reversed by'),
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
      description: e.memo,
      wrapActions: true,
      footerLeading: fromDocument
          ? Text(
              key: const ValueKey('entry-from-document'),
              t.a('accounting.entry.fromDocument', 'From a document'),
              style: DashType.small.copyWith(color: c.textSecondary),
            )
          : null,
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
            label: t.a('accounting.entry.reverse', 'Reverse'),
            variant: DashButtonVariant.outlineDanger,
            onPressed: busy ? null : () => _reverse(context, ref, e),
          ),
        if (canPost)
          DashButton(
            key: const ValueKey('entry-post'),
            label: t.a('accounting.entry.post', 'Post'),
            loading: busy,
            onPressed: () => _post(context, ref, e),
          ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          _FactsGrid(entries: facts),
          _LinesTable(lines: e.lines, t: t),
          DashCard(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.lg,
              vertical: Space.sm,
            ),
            child: Column(
              children: [
                DashSummaryLine(
                  key: const ValueKey('entry-total-debit'),
                  label: t.a('accounting.entry.totalDebit', 'Total debit'),
                  value: f.fmtMoney(debit),
                ),
                DashSummaryLine(
                  key: const ValueKey('entry-total-credit'),
                  label: t.a('accounting.entry.totalCredit', 'Total credit'),
                  value: f.fmtMoney(credit),
                ),
                Divider(height: 1, color: c.borderLight),
                DashSummaryLine(
                  key: const ValueKey('entry-balanced'),
                  label: debit == credit
                      ? t.a('accounting.entry.balanced', 'Debits equal credits')
                      : t.a('accounting.entry.difference', 'Difference'),
                  value: f.fmtMoney((debit - credit).abs()),
                  emphasis: true,
                ),
              ],
            ),
          ),
          if (e.kind == EntryKind.reversal && e.memo == null)
            const SizedBox.shrink(),
        ],
      ),
    );
  }
}

/// The entry's lines: account, what it is about, debit and credit.
class _LinesTable extends ConsumerWidget {
  const _LinesTable({required this.lines, required this.t});

  final List<JournalLine> lines;
  final Translator t;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    Widget head(String text, {bool end = false}) => Align(
      alignment: end
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: Text(
        text,
        style: DashType.small.copyWith(
          color: c.textSecondary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    Widget row(JournalLine l) {
      final sub = [
        if (l.label != null && l.label!.isNotEmpty) l.label!,
        if (l.branchName != null) l.branchName!,
        if (l.supplierName != null) l.supplierName!,
      ].join(' · ');
      return Container(
        key: ValueKey('entry-line-${l.id}'),
        padding: const EdgeInsets.symmetric(vertical: Space.sm),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.borderLight)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 4,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${l.accountCode} · ${l.accountName}',
                    style: DashType.body.copyWith(color: c.textPrimary),
                  ),
                  if (sub.isNotEmpty)
                    Text(
                      sub,
                      style: DashType.small.copyWith(color: c.textSecondary),
                    ),
                ],
              ),
            ),
            Expanded(
              flex: 2,
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: MoneyFigure(l.debit, dashZero: true),
              ),
            ),
            Expanded(
              flex: 2,
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: MoneyFigure(l.credit, dashZero: true),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.only(bottom: Space.xs),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: c.border)),
          ),
          child: Row(
            children: [
              Expanded(
                flex: 4,
                child: head(t.a('accounting.common.account', 'Account')),
              ),
              Expanded(
                flex: 2,
                child: head(t.a('accounting.common.debit', 'Debit'), end: true),
              ),
              Expanded(
                flex: 2,
                child: head(
                  t.a('accounting.common.credit', 'Credit'),
                  end: true,
                ),
              ),
            ],
          ),
        ),
        for (final l in lines) row(l),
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
