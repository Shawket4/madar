/// `/accounting/accounts`: the chart of accounts, grouped by type in code
/// order. Each row: code, name (the other language beneath), subtype, signed
/// balance and the used / mapped chips. Anyone with `accounting.read` reads;
/// `accounting.settings.edit` adds, edits, archives and deletes.
library;

import 'package:dashboard_api/dashboard_api.dart' show Account, UpdateAccount;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'account_dialog.dart';
import 'accounts_data.dart';
import 'accounts_logic.dart';

class AccountsPage extends ConsumerWidget {
  const AccountsPage({super.key});

  static const String path = '/accounting/accounts';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.accountingSettingsEdit)),
    );
    final archived = ref.watch(showArchivedProvider);
    return DashPageScaffold(
      title: t('nav.accAccounts'),
      subtitle: t('accounting.accounts.desc'),
      actions: [
        if (canEdit)
          DashButton(
            key: const ValueKey('acc-new'),
            label: t('accounting.accounts.new'),
            icon: 'plus',
            onPressed: () => showAccountDialog(context),
          ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          DashCheckboxField(
            key: const ValueKey('acc-show-archived'),
            label: t('accounting.accounts.showArchived'),
            value: archived,
            onChanged: (v) => ref.read(showArchivedProvider.notifier).set(v),
          ),
          const AccountsList(),
        ],
      ),
    );
  }
}

class AccountsList extends ConsumerWidget {
  const AccountsList({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final orgId = ref.watch(orgIdProvider);
    final archived = ref.watch(showArchivedProvider);
    if (orgId == null) {
      return DashEmptyState(icon: 'landmark', title: t('inventory.pickOrg'));
    }
    final key = (orgId: orgId, archived: archived);
    final async = ref.watch(accountsListProvider(key));
    final data = async.value;
    if (data == null) {
      return async.hasError && !async.isLoading
          ? DashErrorState(
              key: const ValueKey('acc-failed'),
              message: errorMessage(async.error, t),
              onRetry: () => ref.invalidate(accountsListProvider(key)),
              retrying: async.isLoading,
            )
          : const DashSkeleton(
              key: ValueKey('acc-loading'),
              height: Space.xxl * 6,
            );
    }
    if (data.isEmpty) {
      return DashEmptyState(
        key: const ValueKey('acc-empty'),
        icon: 'landmark',
        title: t('accounting.accounts.empty'),
      );
    }
    final groups = groupByType<Account>(
      data,
      typeOf: (a) => a.type.value,
      codeOf: (a) => a.code,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        for (final g in groups) _TypeGroup(type: g.type, accounts: g.items),
      ],
    );
  }
}

class _TypeGroup extends ConsumerWidget {
  const _TypeGroup({required this.type, required this.accounts});

  final String type;
  final List<Account> accounts;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    return Column(
      key: ValueKey('acc-group-$type'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        Text(
          t('accounting.accountTypes.$type'),
          style: DashType.bodyMedium.copyWith(color: c.textPrimary),
        ),
        DashCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (var i = 0; i < accounts.length; i++) ...[
                if (i > 0) Divider(height: 1, color: c.border),
                AccountRow(account: accounts[i]),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class AccountRow extends ConsumerWidget {
  const AccountRow({required this.account, super.key});

  final Account account;

  Future<void> _archive(
    BuildContext context,
    WidgetRef ref,
    bool active,
  ) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).accounting;
    final bus = ref.read(realtimeBusProvider);
    final blocker = active
        ? archiveBlocker(mappedRoles: account.mappedRoles)
        : null;
    if (blocker != null) {
      DashToast.error(context, t('errors.codes.$blocker'));
      return;
    }
    try {
      await api.updateAccount(
        id: account.id,
        body: UpdateAccount(isActive: active ? false : true),
      );
      bus.invalidate(accountingPathFamilies);
      if (!context.mounted) return;
      DashToast.success(
        context,
        t(
          active
              ? 'accounting.accounts.archivedToast'
              : 'accounting.accounts.restoredToast',
        ),
      );
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).accounting;
    final bus = ref.read(realtimeBusProvider);
    final blocker = deleteBlocker(
      used: account.used,
      mappedRoles: account.mappedRoles,
    );
    if (blocker != null) {
      // Explained, not offered: the words of the server's own refusal.
      DashToast.error(context, t('errors.codes.$blocker'));
      return;
    }
    final ok = await showDashConfirm(
      context,
      title: t('accounting.accounts.deleteTitleNamed'),
      description: t(
        'accounting.accounts.deleteBodyChart',
        args: {'name': '${account.code} ${account.name}'},
      ),
      confirmLabel: t('accounting.accounts.delete'),
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    try {
      await api.deleteAccount(id: account.id);
      bus.invalidate(accountingPathFamilies);
      if (!context.mounted) return;
      DashToast.success(context, t('accounting.accounts.deletedToast'));
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.accountingSettingsEdit)),
    );
    final a = account;
    final other = t.lang == 'ar' ? a.nameEn : a.nameAr;
    return Padding(
      key: ValueKey('acc-row-${a.code}'),
      padding: const EdgeInsets.symmetric(
        horizontal: Space.card,
        vertical: Space.md,
      ),
      child: Row(
        spacing: Space.md,
        children: [
          SizedBox(
            width: 64,
            child: Text(
              a.code,
              textDirection: TextDirection.ltr,
              style: DashType.mono.copyWith(color: c.textSecondary),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.xs,
              children: [
                Text(
                  a.name,
                  style: DashType.bodyMedium.copyWith(
                    color: a.isActive ? c.textPrimary : c.textMuted,
                  ),
                ),
                Text(other, style: DashType.small.copyWith(color: c.textMuted)),
                Wrap(
                  spacing: Space.xs,
                  runSpacing: Space.xs,
                  children: [
                    DashBadge(
                      t('accounting.subtypes.${a.subtype.value}'),
                      outline: true,
                    ),
                    if (!a.isActive)
                      DashBadge(
                        t('accounting.accounts.archivedBadge'),
                        tone: DashTone.warning,
                      ),
                    if (a.used)
                      DashBadge(
                        t('accounting.accounts.used'),
                        tone: DashTone.info,
                      ),
                    if (a.mappedRoles.isNotEmpty)
                      DashBadge(
                        t(
                          'accounting.accounts.mappedTo',
                          args: {
                            'roles': a.mappedRoles
                                .map((r) => t('accounting.roles.$r'))
                                .join('، '),
                          },
                        ),
                        tone: DashTone.accent,
                      ),
                  ],
                ),
              ],
            ),
          ),
          Text(
            f.fmtMoney(a.balance),
            textDirection: TextDirection.ltr,
            style: DashType.mono.copyWith(
              color: balanceIsAbnormal(a.balance) ? c.danger : c.textPrimary,
            ),
          ),
          if (canEdit)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                DashIconButton(
                  key: ValueKey('acc-edit-${a.code}'),
                  icon: 'pencil',
                  semanticLabel: t('accounting.accounts.edit'),
                  onPressed: () => showAccountDialog(context, account: a),
                ),
                DashIconButton(
                  key: ValueKey('acc-archive-${a.code}'),
                  icon: a.isActive ? 'archive' : 'archive-restore',
                  semanticLabel: t(
                    a.isActive
                        ? 'accounting.accounts.archive'
                        : 'accounting.accounts.unarchive',
                  ),
                  onPressed: () => _archive(context, ref, a.isActive),
                ),
                DashIconButton(
                  key: ValueKey('acc-delete-${a.code}'),
                  icon: 'trash-2',
                  semanticLabel: t('accounting.accounts.delete'),
                  onPressed: () => _delete(context, ref),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
