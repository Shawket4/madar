/// `/settings/accounting` (web `features/accounting/settings`): set up the
/// books. Three parts: Books (start date, lock date, fiscal year start, the
/// poster's status and Post now), Account mapping (which account each
/// posting role uses) and Not posted (documents the poster could not book,
/// with the reason in words and Post again).
///
/// Rendered inside the settings shell. Saved by whoever holds
/// `accounting.settings.edit`; anyone else reads it. Until a start date is
/// saved only the "Start the books" card shows.
///
/// This package never imports the accounting area: it keeps its own small
/// account select.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        Account,
        AccountingSettings,
        MappingRow,
        PostNowRequest,
        PutAccountMapping,
        PutMappingRow,
        Role,
        UnpostedDocument,
        UpdateAccountingSettings;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/setup_note.dart';
import 'accounting_settings_logic.dart';

const List<String> _accountingFamilies = ['/accounting'];

/// `GET /accounting/orgs/{org_id}/settings` (getAccountingSettings).
final accountingSettingsProvider = FutureProvider.autoDispose
    .family<AccountingSettings, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/accounting/orgs/$orgId/settings'));
      return ref
          .watch(apiProvider)
          .accounting
          .getAccountingSettings(orgId: orgId);
    });

/// `GET /accounting/orgs/{org_id}/mapping` (getAccountMapping).
final accountingMappingProvider = FutureProvider.autoDispose
    .family<List<MappingRow>, String>((ref, orgId) async {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/accounting/orgs/$orgId/mapping'));
      final m = await ref
          .watch(apiProvider)
          .accounting
          .getAccountMapping(orgId: orgId);
      return m.rows;
    });

/// Every account, archived ones too (a mapped account may be archived).
final accountingMappingAccountsProvider = FutureProvider.autoDispose
    .family<List<Account>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/accounting/orgs/$orgId/accounts'));
      return ref
          .watch(apiProvider)
          .accounting
          .listAccounts(orgId: orgId, includeArchived: true);
    });

/// `GET /accounting/orgs/{org_id}/unposted` (listUnpostedDocuments).
final accountingUnpostedProvider = FutureProvider.autoDispose
    .family<List<UnpostedDocument>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/accounting/orgs/$orgId/unposted'));
      return ref
          .watch(apiProvider)
          .accounting
          .listUnpostedDocuments(orgId: orgId);
    });

final booksEditsProvider =
    NotifierProvider.autoDispose<SettingsCell<BooksEdits>, BooksEdits>(
      () => SettingsCell(() => const BooksEdits()),
    );

/// Mapping values changed since the server's, by [mappingKey]; `''` = default.
final mappingEditsProvider =
    NotifierProvider.autoDispose<
      SettingsCell<Map<String, String>>,
      Map<String, String>
    >(() => SettingsCell(() => const {}));

/// The mapping row a "not posted" reason pointed at (scrolled into view).
final mappingFocusProvider =
    NotifierProvider.autoDispose<SettingsCell<String?>, String?>(
      () => SettingsCell(() => null),
    );

typedef _Busy = ({bool mapping, bool poster, int? posted, int? unposted});

final _busyProvider = NotifierProvider.autoDispose<SettingsCell<_Busy>, _Busy>(
  () => SettingsCell(
    () => (mapping: false, poster: false, posted: null, unposted: null),
  ),
);

String _day(DashFormat f, String? ymd) =>
    ymd == null ? '—' : f.fmtDate('${ymd}T12:00:00Z');

class AccountingSettingsPage extends ConsumerWidget {
  const AccountingSettingsPage({super.key});

  static const String path = '/settings/accounting';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.accountingSettingsEdit)),
    );
    return DashPageScaffold(
      title: t('nav.settingsAccounting'),
      subtitle: canEdit
          ? t('nav.settingsAccountingDesc')
          : t('accounting.settings.readOnly'),
      width: DashPageWidth.reading,
      body: const AccountingSettingsForm(),
    );
  }
}

class AccountingSettingsForm extends ConsumerWidget {
  const AccountingSettingsForm({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final orgId = ref.watch(orgIdProvider);
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.accountingSettingsEdit)),
    );
    if (orgId == null) {
      return DashEmptyState(icon: 'landmark', title: t('inventory.pickOrg'));
    }
    final async = ref.watch(accountingSettingsProvider(orgId));
    final data = async.value;
    if (data == null) {
      return async.hasError && !async.isLoading
          ? DashErrorState(
              key: const ValueKey('as-failed'),
              message: errorMessage(async.error, t),
              onRetry: () => ref.invalidate(accountingSettingsProvider(orgId)),
              retrying: async.isLoading,
            )
          : const DashSkeleton(
              key: ValueKey('as-loading'),
              height: Space.xxl * 6,
            );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        if (!canEdit)
          SetupNote(
            t('accounting.settings.readOnly'),
            key: const ValueKey('as-ro'),
          ),
        _BooksCard(orgId: orgId, settings: data, canEdit: canEdit),
        if (!data.setUp)
          SetupNote(
            t('accounting.settings.notSetUp'),
            key: const ValueKey('as-not-set-up'),
          )
        else ...[
          _MappingCard(orgId: orgId, canEdit: canEdit),
          _UnpostedCard(orgId: orgId, canEdit: canEdit),
        ],
      ],
    );
  }
}

// ── Books ───────────────────────────────────────────────────────────────

class _BooksCard extends ConsumerWidget {
  const _BooksCard({
    required this.orgId,
    required this.settings,
    required this.canEdit,
  });

  final String orgId;
  final AccountingSettings settings;
  final bool canEdit;

  Future<void> _save(BuildContext context, WidgetRef ref, BooksChange c) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).accounting;
    final bus = ref.read(realtimeBusProvider);
    final cell = ref.read(booksEditsProvider.notifier);
    cell.update((s) => s.copyWith(busy: true));
    try {
      await api.putAccountingSettings(
        orgId: orgId,
        body: UpdateAccountingSettings(
          startDate: c.start,
          lockDate: c.lock,
          fiscalYearStartMonth: c.fiscalMonth,
          explicitNulls: {if (c.clearLock) 'lock_date'},
        ),
      );
      bus.invalidate(_accountingFamilies);
      cell.set(const BooksEdits());
      if (!context.mounted) return;
      DashToast.success(
        context,
        t(
          settings.setUp
              ? 'accounting.settings.saved'
              : 'accounting.settings.started',
        ),
      );
    } on Object catch (e) {
      cell.update((s) => s.copyWith(busy: false));
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  Future<void> _postNow(BuildContext context, WidgetRef ref) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).accounting;
    final bus = ref.read(realtimeBusProvider);
    final cell = ref.read(_busyProvider.notifier);
    cell.update(
      (s) => (mapping: s.mapping, poster: true, posted: null, unposted: null),
    );
    try {
      final r = await api.runAccountingPoster(
        orgId: orgId,
        body: const PostNowRequest(),
      );
      bus.invalidate(_accountingFamilies);
      cell.update(
        (s) => (
          mapping: s.mapping,
          poster: false,
          posted: r.entriesPosted,
          unposted: r.unposted,
        ),
      );
    } on Object catch (e) {
      cell.update(
        (s) =>
            (mapping: s.mapping, poster: false, posted: null, unposted: null),
      );
      // ACC_POSTER_BUSY and the rest come worded.
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final edits = ref.watch(booksEditsProvider);
    final cell = ref.read(booksEditsProvider.notifier);
    final busy = ref.watch(_busyProvider);
    final s = settings;
    final today = f.businessDate();
    final change = booksChange(
      edits,
      serverStart: s.startDate,
      serverLock: s.lockDate,
      serverFiscalMonth: s.fiscalYearStartMonth,
    );
    final start = edits.start ?? s.startDate;
    final lock = edits.lockCleared ? null : (edits.lock ?? s.lockDate);

    if (!s.setUp) {
      return DashCard(
        key: const ValueKey('as-start-card'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.md,
          children: [
            Text(
              t('accounting.settings.startTitle'),
              style: DashType.bodyMedium.copyWith(color: c.textPrimary),
            ),
            Text(
              t('accounting.settings.startExplainer'),
              style: DashType.body.copyWith(color: c.textSecondary),
            ),
            DashDateFormField(
              key: const ValueKey('as-start'),
              label: t('accounting.settings.startDate'),
              value: dashParseYmd(edits.start),
              today: dashParseYmd(today),
              enabled: canEdit,
              onChanged: (d) =>
                  cell.update((e) => e.copyWith(start: dashYmd(d))),
            ),
            if (canEdit)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: DashButton(
                  key: const ValueKey('as-start-save'),
                  label: t('accounting.settings.startButton'),
                  loading: edits.busy,
                  onPressed: validYmd(edits.start)
                      ? () => _save(context, ref, change)
                      : null,
                ),
              ),
          ],
        ),
      );
    }

    return DashCard(
      key: const ValueKey('as-books-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          Text(
            t('accounting.settings.booksTitle'),
            style: DashType.bodyMedium.copyWith(color: c.textPrimary),
          ),
          DashDateFormField(
            key: const ValueKey('as-start'),
            label: t('accounting.settings.startDate'),
            description: t('accounting.settings.startNote'),
            value: dashParseYmd(start),
            today: dashParseYmd(today),
            enabled: canEdit,
            onChanged: (d) => cell.update((e) => e.copyWith(start: dashYmd(d))),
          ),
          DashDateFormField(
            key: const ValueKey('as-lock'),
            label: t('accounting.settings.lockDate'),
            description: t('accounting.settings.lockExplainer'),
            value: dashParseYmd(lock),
            today: dashParseYmd(today),
            disableFuture: true,
            enabled: canEdit,
            onChanged: (d) => cell.update((e) => e.withLock(dashYmd(d))),
            onCleared: lock == null
                ? null
                : () => cell.update((e) => e.withLockCleared()),
          ),
          DashSelectField<int>(
            key: const ValueKey('as-fiscal'),
            label: t('accounting.settings.fiscalMonth'),
            description: t('accounting.settings.fiscalNote'),
            enabled: canEdit,
            value: edits.fiscalMonth ?? s.fiscalYearStartMonth,
            options: [
              for (var m = 1; m <= 12; m++)
                DashOption<int>(
                  value: m,
                  label: t('accounting.settings.month.$m'),
                ),
            ],
            onChanged: (v) => cell.update((e) => e.copyWith(fiscalMonth: v)),
          ),
          if (canEdit)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: DashButton(
                key: const ValueKey('as-save'),
                label: t('common.save'),
                loading: edits.busy,
                onPressed: hasBooksChange(change)
                    ? () => _save(context, ref, change)
                    : null,
              ),
            ),
          Divider(height: 1, color: c.border),
          Text(
            t('accounting.settings.posterTitle'),
            style: DashType.bodyMedium.copyWith(color: c.textPrimary),
          ),
          Column(
            key: const ValueKey('as-poster'),
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.xs,
            children: [
              Text(
                t(
                  'accounting.settings.lastRunAt',
                  args: {
                    'when': s.lastRunAt == null
                        ? t('accounting.settings.never')
                        : f.fmtDateTime(s.lastRunAt!.toUtc().toIso8601String()),
                  },
                ),
                style: DashType.body.copyWith(color: c.textSecondary),
              ),
              Text(
                s.postedThrough == null
                    ? t('accounting.settings.notPostedYet')
                    : t(
                        'accounting.common.postedThrough',
                        args: {'date': _day(f, s.postedThrough)},
                      ),
                style: DashType.body.copyWith(color: c.textSecondary),
              ),
              Text(
                t(
                  'accounting.settings.entriesInBooks',
                  args: {'count': f.fmtNumber(s.entriesCount)},
                ),
                style: DashType.body.copyWith(color: c.textSecondary),
              ),
              if (s.lastError != null && s.lastError!.isNotEmpty)
                Text(
                  t(
                    'accounting.settings.lastProblem',
                    args: {'error': s.lastError},
                  ),
                  key: const ValueKey('as-last-error'),
                  style: DashType.body.copyWith(color: c.danger),
                ),
              if (busy.posted != null)
                Text(
                  t(
                    'accounting.settings.runResult',
                    args: {
                      'posted': f.fmtNumber(busy.posted),
                      'unposted': f.fmtNumber(busy.unposted ?? 0),
                    },
                  ),
                  key: const ValueKey('as-run-result'),
                  style: DashType.body.copyWith(color: c.textPrimary),
                ),
            ],
          ),
          if (canEdit)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DashButton(
                key: const ValueKey('as-post-now'),
                label: t('accounting.settings.postNow'),
                variant: DashButtonVariant.outline,
                loading: busy.poster,
                onPressed: () => _postNow(context, ref),
              ),
            ),
        ],
      ),
    );
  }
}

// ── Account mapping ──────────────────────────────────────────────────────

class _MappingCard extends ConsumerWidget {
  const _MappingCard({required this.orgId, required this.canEdit});

  final String orgId;
  final bool canEdit;

  Future<void> _save(
    BuildContext context,
    WidgetRef ref,
    List<MappingRow> rows,
  ) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).accounting;
    final bus = ref.read(realtimeBusProvider);
    final edits = ref.read(mappingEditsProvider);
    final busy = ref.read(_busyProvider.notifier);
    final changed = changedMappings<MappingRow>(
      rows,
      roleOf: (r) => r.role.value,
      refOf: (r) => r.ref ?? '',
      accountIdOf: (r) => r.accountId,
      edits: edits,
    );
    if (changed.isEmpty) return;
    busy.update(
      (s) => (
        mapping: true,
        poster: s.poster,
        posted: s.posted,
        unposted: s.unposted,
      ),
    );
    try {
      await api.putAccountMapping(
        orgId: orgId,
        body: PutAccountMapping(
          rows: [
            for (final c in changed)
              PutMappingRow(
                role: Role.fromJson(c.role),
                ref: c.ref.isEmpty ? null : c.ref,
                accountId: c.accountId,
                explicitNulls: {if (c.accountId == null) 'account_id'},
              ),
          ],
        ),
      );
      bus.invalidate(_accountingFamilies);
      ref.read(mappingEditsProvider.notifier).set(const {});
      if (context.mounted) {
        DashToast.success(context, t('accounting.mapping.saved'));
      }
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    } finally {
      busy.update(
        (s) => (
          mapping: false,
          poster: s.poster,
          posted: s.posted,
          unposted: s.unposted,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final rowsAsync = ref.watch(accountingMappingProvider(orgId));
    final accountsAsync = ref.watch(accountingMappingAccountsProvider(orgId));
    final edits = ref.watch(mappingEditsProvider);
    final busy = ref.watch(_busyProvider);
    final rows = rowsAsync.value;
    final accounts = accountsAsync.value;
    final Widget body;
    if (rows == null || accounts == null) {
      final err = rowsAsync.hasError ? rowsAsync.error : accountsAsync.error;
      body =
          (rowsAsync.hasError || accountsAsync.hasError) && !rowsAsync.isLoading
          ? DashErrorState(
              key: const ValueKey('am-failed'),
              framed: false,
              message: errorMessage(err, t),
              onRetry: () {
                ref.invalidate(accountingMappingProvider(orgId));
                ref.invalidate(accountingMappingAccountsProvider(orgId));
              },
            )
          : const DashSkeleton(
              key: ValueKey('am-loading'),
              height: Space.xxl * 4,
            );
    } else {
      final changed = changedMappings<MappingRow>(
        rows,
        roleOf: (r) => r.role.value,
        refOf: (r) => r.ref ?? '',
        accountIdOf: (r) => r.accountId,
        edits: edits,
      );
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          for (final g in groupMappingRows<MappingRow>(
            rows,
            (r) => r.role.value,
          ))
            Column(
              key: ValueKey('am-family-${g.family}'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.md,
              children: [
                Text(
                  t('accounting.mapping.family.${g.family}'),
                  style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                ),
                for (final r in g.rows)
                  _MappingRowTile(
                    key: ValueKey(
                      'am-row-${mappingKey(r.role.value, r.ref ?? '')}',
                    ),
                    row: r,
                    accounts: accounts,
                    canEdit: canEdit,
                  ),
              ],
            ),
          if (canEdit)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: DashButton(
                key: const ValueKey('am-save'),
                label: t('accounting.mapping.save'),
                loading: busy.mapping,
                onPressed: changed.isEmpty
                    ? null
                    : () => _save(context, ref, rows),
              ),
            ),
        ],
      );
    }
    return DashCard(
      key: const ValueKey('am-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Text(
            t('accounting.mapping.title'),
            style: DashType.bodyMedium.copyWith(color: c.textPrimary),
          ),
          Text(
            t('accounting.mapping.desc'),
            style: DashType.body.copyWith(color: c.textSecondary),
          ),
          body,
        ],
      ),
    );
  }
}

String _accountLabel(Account a) => '${a.code} · ${a.name}';

class _MappingRowTile extends ConsumerWidget {
  const _MappingRowTile({
    required this.row,
    required this.accounts,
    required this.canEdit,
    super.key,
  });

  final MappingRow row;
  final List<Account> accounts;
  final bool canEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final role = row.role.value;
    final key = mappingKey(role, row.ref ?? '');
    final edits = ref.watch(mappingEditsProvider);
    final focused = ref.watch(mappingFocusProvider) == key;
    ref.listen<String?>(mappingFocusProvider, (prev, next) {
      if (next == key) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) {
            Scrollable.ensureVisible(
              context,
              duration: const Duration(milliseconds: 250),
            );
          }
        });
      }
    });
    final value = mappingValue(row.accountId, edits[key]);
    final allowed = allowedAccounts<Account>(
      accounts,
      allowed: [for (final s in row.allowed) s.value],
      subtypeOf: (a) => a.subtype.value,
      activeOf: (a) => a.isActive,
      idOf: (a) => a.id,
      keepId: value.isEmpty ? null : value,
    );
    Account? byId(String? id) {
      for (final a in accounts) {
        if (a.id == id) return a;
      }
      return null;
    }

    final def = byId(row.defaultAccountId);
    final ref0 = refDisplay(
      role: role,
      ref: row.ref ?? '',
      refLabel: row.refLabel,
      exists: t.exists,
      t: (k, {args}) => t(k, args: args),
    );
    final needsOne = row.required_ && value.isEmpty && def == null;
    return Container(
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        color: focused ? c.accentBg : null,
        border: Border.all(color: focused ? c.accent : c.border),
        borderRadius: BorderRadius.circular(Radii.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          Row(
            spacing: Space.sm,
            children: [
              Expanded(
                child: Text(
                  ref0.isEmpty
                      ? t('accounting.roles.$role')
                      : '${t('accounting.roles.$role')} · $ref0',
                  style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                ),
              ),
              if (row.required_)
                DashBadge(
                  t(
                    needsOne
                        ? 'accounting.mapping.requiredMissing'
                        : 'accounting.mapping.required',
                  ),
                  tone: needsOne ? DashTone.danger : DashTone.neutral,
                  outline: true,
                ),
            ],
          ),
          DashSelectField<String>(
            key: ValueKey('am-select-$key'),
            placeholder: t('accounting.mapping.pick'),
            searchable: true,
            searchPlaceholder: t('common.search'),
            enabled: canEdit,
            value: value,
            options: [
              DashOption<String>(
                value: '',
                label: def == null
                    ? t('accounting.mapping.useDefaultNone')
                    : t(
                        'accounting.mapping.useDefaultNamed',
                        args: {'name': _accountLabel(def)},
                      ),
              ),
              for (final a in allowed)
                DashOption<String>(
                  value: a.id,
                  label:
                      _accountLabel(a) +
                      (a.isActive
                          ? ''
                          : ' (${t('accounting.accounts.archivedBadge')})'),
                ),
            ],
            onChanged: (v) => ref
                .read(mappingEditsProvider.notifier)
                .update((m) => {...m, key: v}),
          ),
          if (def != null)
            Text(
              t(
                'accounting.mapping.defaultNamedHint',
                args: {'name': _accountLabel(def)},
              ),
              style: DashType.small.copyWith(color: c.textMuted),
            ),
        ],
      ),
    );
  }
}

// ── Not posted ───────────────────────────────────────────────────────────

class _UnpostedCard extends ConsumerWidget {
  const _UnpostedCard({required this.orgId, required this.canEdit});

  final String orgId;
  final bool canEdit;

  Future<void> _post(
    BuildContext context,
    WidgetRef ref,
    List<String>? ids,
  ) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).accounting;
    final bus = ref.read(realtimeBusProvider);
    final cell = ref.read(_busyProvider.notifier);
    cell.update(
      (s) => (
        mapping: s.mapping,
        poster: true,
        posted: s.posted,
        unposted: s.unposted,
      ),
    );
    try {
      final r = await api.runAccountingPoster(
        orgId: orgId,
        body: PostNowRequest(sourceIds: ids),
      );
      bus.invalidate(_accountingFamilies);
      cell.update(
        (s) => (
          mapping: s.mapping,
          poster: false,
          posted: r.entriesPosted,
          unposted: r.unposted,
        ),
      );
      if (context.mounted) {
        final f = ref.read(formatProvider);
        DashToast.success(
          context,
          t(
            'accounting.settings.runResult',
            args: {
              'posted': f.fmtNumber(r.entriesPosted),
              'unposted': f.fmtNumber(r.unposted),
            },
          ),
        );
      }
    } on Object catch (e) {
      cell.update(
        (s) => (
          mapping: s.mapping,
          poster: false,
          posted: s.posted,
          unposted: s.unposted,
        ),
      );
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final async = ref.watch(accountingUnpostedProvider(orgId));
    final rowsMap = ref.watch(accountingMappingProvider(orgId)).value;
    final busy = ref.watch(_busyProvider);
    final rows = async.value;

    String refLabelOf(String role, String ref) {
      for (final r in rowsMap ?? const <MappingRow>[]) {
        if (r.role.value == role && (r.ref ?? '') == ref) {
          return refDisplay(
            role: role,
            ref: ref,
            refLabel: r.refLabel,
            exists: t.exists,
            t: (k, {args}) => t(k, args: args),
          );
        }
      }
      return ref;
    }

    final Widget body;
    if (rows == null) {
      body = async.hasError && !async.isLoading
          ? DashErrorState(
              key: const ValueKey('au-failed'),
              framed: false,
              message: errorMessage(async.error, t),
              onRetry: () => ref.invalidate(accountingUnpostedProvider(orgId)),
            )
          : const DashSkeleton(
              key: ValueKey('au-loading'),
              height: Space.xxl * 3,
            );
    } else if (rows.isEmpty) {
      body = Text(
        t('accounting.unposted.none'),
        key: const ValueKey('au-none'),
        style: DashType.body.copyWith(color: c.textSecondary),
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          for (final d in rows)
            _UnpostedRow(
              key: ValueKey('au-row-${d.sourceId}'),
              doc: d,
              canEdit: canEdit,
              busy: busy.poster,
              reason: unpostedReason(
                d.reasonCode,
                d.reasonVars.cast<String, Object?>(),
                t: (k, {args}) => t(k, args: args),
                exists: t.exists,
                refLabelOf: refLabelOf,
              ),
              day: d.businessDate == null ? null : _day(f, d.businessDate),
              onPostAgain: () => _post(context, ref, [d.sourceId]),
            ),
          if (canEdit)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: DashButton(
                key: const ValueKey('au-post-all'),
                label: t('accounting.unposted.postAll'),
                variant: DashButtonVariant.outline,
                loading: busy.poster,
                onPressed: () =>
                    _post(context, ref, [for (final d in rows) d.sourceId]),
              ),
            ),
        ],
      );
    }
    return DashCard(
      key: const ValueKey('au-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Text(
            t('accounting.unposted.title'),
            style: DashType.bodyMedium.copyWith(color: c.textPrimary),
          ),
          Text(
            t('accounting.unposted.desc'),
            style: DashType.body.copyWith(color: c.textSecondary),
          ),
          body,
        ],
      ),
    );
  }
}

class _UnpostedRow extends ConsumerWidget {
  const _UnpostedRow({
    required this.doc,
    required this.canEdit,
    required this.busy,
    required this.reason,
    required this.day,
    required this.onPostAgain,
    super.key,
  });

  final UnpostedDocument doc;
  final bool canEdit;
  final bool busy;
  final UnpostedWords reason;
  final String? day;
  final VoidCallback onPostAgain;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    return Container(
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Radii.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.xs,
        children: [
          Row(
            spacing: Space.sm,
            children: [
              DashBadge(
                t('accounting.sourceTypes.${doc.sourceType.value}'),
                outline: true,
              ),
              Expanded(
                child: Text(
                  doc.sourceRef,
                  style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                ),
              ),
            ],
          ),
          Text(
            [?doc.branchName, ?day].join(' · '),
            style: DashType.small.copyWith(color: c.textMuted),
          ),
          Text(
            reason.text,
            key: ValueKey('au-reason-${doc.sourceId}'),
            style: DashType.body.copyWith(color: c.textPrimary),
          ),
          Text(
            t(
              'accounting.unposted.attemptsTried',
              args: {'count': doc.attempts},
            ),
            style: DashType.small.copyWith(color: c.textMuted),
          ),
          if (canEdit || reason.targetKey != null)
            Wrap(
              spacing: Space.sm,
              children: [
                if (reason.targetKey != null)
                  DashButton(
                    key: ValueKey('au-open-mapping-${doc.sourceId}'),
                    label: t('accounting.unposted.openMapping'),
                    variant: DashButtonVariant.ghost,
                    size: DashButtonSize.compact,
                    onPressed: () => ref
                        .read(mappingFocusProvider.notifier)
                        .set(reason.targetKey),
                  ),
                if (canEdit)
                  DashButton(
                    key: ValueKey('au-post-${doc.sourceId}'),
                    label: t('accounting.unposted.postAgain'),
                    variant: DashButtonVariant.outline,
                    size: DashButtonSize.compact,
                    loading: busy,
                    onPressed: onPostAgain,
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
