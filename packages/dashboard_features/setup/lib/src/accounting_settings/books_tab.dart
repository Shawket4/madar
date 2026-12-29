/// Settings › Accounting › Books (web `books-tab.tsx`): start and lock dates,
/// the fiscal year, and the poster (what has been booked, "Post now").
library;

import 'package:dashboard_api/dashboard_api.dart'
    show AccountingSettings, PostNowRequest, UpdateAccountingSettings;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../shared/ruled_list.dart' show RuleNote;
import 'accounting_settings_data.dart';

/// A date's box (the web's `w-56`), and one figure of the poster's row.
const double _dateField = 224;
const double _figure = 176;

/// The month's long name in the UI language.
String fiscalMonthName(int month, {required bool arabic}) {
  final locale = arabic ? 'ar' : 'en_GB';
  initializeDateFormatting(locale);
  return DateFormat('MMMM', locale).format(DateTime(2024, month));
}

/// The dates as edited.
typedef _Books = ({String? start, String? lock, int month});

class BooksTab extends ConsumerStatefulWidget {
  const BooksTab({required this.orgId, required this.settings, super.key});

  final String orgId;
  final AccountingSettings settings;

  @override
  ConsumerState<BooksTab> createState() => _BooksTabState();
}

class _BooksTabState extends ConsumerState<BooksTab> {
  /// Null = as saved.
  _Books? _draft;
  bool _busy = false;
  bool _posting = false;
  ({int posted, int unposted})? _result;

  _Books get _saved => (
    start: widget.settings.startDate,
    lock: widget.settings.lockDate,
    month: widget.settings.fiscalYearStartMonth,
  );

  _Books get _books => _draft ?? _saved;

  // While a save runs, back to what was there before it is a change too.
  void _set(_Books next) =>
      setState(() => _draft = !_busy && next == _saved ? null : next);

  Future<void> _save() async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).accounting;
    final bus = ref.read(realtimeBusProvider);
    final container = ProviderScope.containerOf(context, listen: false);
    final firstTime = !widget.settings.setUp;
    final (was, now) = (_saved, _books);
    setState(() => _busy = true);
    try {
      await api.putAccountingSettings(
        orgId: widget.orgId,
        body: UpdateAccountingSettings(
          startDate: now.start == was.start ? null : now.start,
          lockDate: now.lock == was.lock ? null : now.lock,
          fiscalYearStartMonth: now.month == was.month ? null : now.month,
          // null clears the lock; leaving it out keeps it.
          explicitNulls: {
            if (was.lock != null && now.lock == null) 'lock_date',
          },
        ),
      );
    } on Object catch (e) {
      // A refused lock has posted what it could: show what is left.
      bus.invalidate(accountingPaths);
      if (!mounted) return;
      setState(() => _busy = false);
      DashToast.error(context, errorMessage(e, t));
      return;
    }
    bus.invalidate(accountingPaths);
    await container
        .read(accountingSettingsProvider(widget.orgId).future)
        .then((_) {}, onError: (_) {});
    if (!mounted) return;
    setState(() {
      _busy = false;
      // One changed while the save ran stays, still to be saved.
      if (_books == now) _draft = null;
    });
    DashToast.success(
      context,
      t(firstTime ? 'accounting.settings.started' : 'accounting.toast.saved'),
    );
  }

  Future<void> _postNow() async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).accounting;
    final bus = ref.read(realtimeBusProvider);
    setState(() => _posting = true);
    try {
      final r = await api.runAccountingPoster(
        orgId: widget.orgId,
        body: const PostNowRequest(),
      );
      bus.invalidate(accountingPaths);
      if (!mounted) return;
      setState(() => _result = (posted: r.entriesPosted, unposted: r.unposted));
      DashToast.success(context, _resultText(t));
    } on Object catch (e) {
      // ACC_POSTER_BUSY and the rest come worded.
      if (mounted) DashToast.error(context, errorMessage(e, t));
    } finally {
      if (mounted) setState(() => _posting = false);
    }
  }

  String _resultText(Translator t) {
    final f = ref.read(formatProvider);
    return t(
      'accounting.settings.postResult',
      args: {
        'posted': f.fmtNumber(_result!.posted),
        'unposted': f.fmtNumber(_result!.unposted),
      },
    );
  }

  Widget _box(Widget field) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _dateField),
      child: field,
    ),
  );

  /// A field with what it does right under it, as wide as the card.
  Widget _noted(Widget field, String note) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: Space.xs,
    children: [field, RuleNote(note)],
  );

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final b = _books;
    final today = dashParseYmd(f.businessDate());
    final startField = _box(
      DashDateFormField(
        key: const ValueKey('as-start'),
        label: t('accounting.settings.startDate'),
        value: dashParseYmd(b.start),
        today: today,
        onChanged: (d) =>
            _set((start: dashYmd(d), lock: b.lock, month: b.month)),
      ),
    );

    if (!widget.settings.setUp) {
      return DashAskBeforeLeaving(
        when: _draft != null && !_busy,
        child: DashFormSection(
          key: const ValueKey('as-start-card'),
          title: t('accounting.settings.startBooks'),
          hint: t('accounting.settings.startExplain'),
          children: [
            startField,
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: DashButton(
                key: const ValueKey('as-start-save'),
                label: t('accounting.settings.startBooks'),
                loading: _busy,
                onPressed: b.start == null ? null : _save,
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xl,
      children: [
        DashFormSection(
          key: const ValueKey('as-books-card'),
          title: t('accounting.settings.tabBooks'),
          children: [
            _noted(startField, t('accounting.settings.startMoveHint')),
            _noted(
              _box(
                DashDateFormField(
                  key: const ValueKey('as-lock'),
                  label: t('accounting.settings.lockDate'),
                  value: dashParseYmd(b.lock),
                  today: today,
                  disableFuture: true,
                  onChanged: (d) =>
                      _set((start: b.start, lock: dashYmd(d), month: b.month)),
                  onCleared: b.lock == null
                      ? null
                      : () =>
                            _set((start: b.start, lock: null, month: b.month)),
                ),
              ),
              t('accounting.settings.lockExplain'),
            ),
            _box(
              DashSelectField<int>(
                key: const ValueKey('as-fiscal'),
                label: t('accounting.settings.fiscalMonth'),
                value: b.month,
                options: [
                  for (var m = 1; m <= 12; m++)
                    DashOption(
                      value: m,
                      label: fiscalMonthName(m, arabic: f.isArabic),
                    ),
                ],
                onChanged: (v) =>
                    _set((start: b.start, lock: b.lock, month: v)),
              ),
            ),
          ],
        ),
        _poster(t, f),
        DashSaveBar(
          dirty: _draft != null,
          busy: _busy,
          onSave: _save,
          onDiscard: () => setState(() => _draft = null),
        ),
      ],
    );
  }

  Widget _poster(Translator t, DashFormat f) {
    final c = context.madarColors;
    final s = widget.settings;
    final figures = [
      (
        'accounting.settings.lastRun',
        s.lastRunAt == null
            ? t('accounting.settings.never')
            : f.fmtDateTime(s.lastRunAt!.toUtc().toIso8601String()),
      ),
      (
        'accounting.settings.postedThrough',
        s.postedThrough == null
            ? '—'
            : f.fmtDate('${s.postedThrough}T12:00:00Z'),
      ),
      ('accounting.settings.entriesCount', f.fmtNumber(s.entriesCount)),
      ('accounting.settings.unpostedCount', f.fmtNumber(s.unpostedCount)),
    ];
    return DashFormSection(
      key: const ValueKey('as-poster'),
      title: t('accounting.settings.poster'),
      hint: t('accounting.settings.posterDesc'),
      trailing: DashButton(
        key: const ValueKey('as-post-now'),
        label: t('accounting.settings.postNow'),
        variant: DashButtonVariant.outline,
        loading: _posting,
        onPressed: _postNow,
      ),
      children: [
        Wrap(
          spacing: Space.lg,
          runSpacing: Space.md,
          children: [
            for (final (label, value) in figures)
              SizedBox(
                width: _figure,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t(label),
                      style: DashType.small.copyWith(color: c.textSecondary),
                    ),
                    Text(
                      value,
                      style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                    ),
                  ],
                ),
              ),
          ],
        ),
        if (s.lastError case final error? when error.isNotEmpty)
          Text(
            '${t('accounting.settings.lastError')}: $error',
            key: const ValueKey('as-last-error'),
            style: DashType.body.copyWith(color: c.errorText),
          ),
        if (_result != null)
          Semantics(
            liveRegion: true,
            child: Text(
              _resultText(t),
              key: const ValueKey('as-run-result'),
              style: DashType.body.copyWith(color: c.textPrimary),
            ),
          ),
      ],
    );
  }
}
