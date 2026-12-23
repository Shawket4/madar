/// `/accounting/accounts`: the chart of accounts, grouped by type in code
/// order, with each one's signed balance and where it is used. Anyone with `accounting.read` reads;
/// `accounting.settings.edit` adds, edits, archives and deletes.
library;

import 'package:dashboard_api/dashboard_api.dart' show Account, UpdateAccount;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'account_dialog.dart';
import '../shared/accounting_format.dart';
import '../shared/accounting_widgets.dart';
import '../shared/page_parts.dart';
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
    final archived = context.pageParam('show') == 'all';
    final query = context.pageParam('q') ?? '';
    return DashPageScope(
      branch: false,
      dates: false,
      child: DashListPage(
        title: t.a('nav.accAccounts', 'Chart of accounts'),
        description: t.a(
          'accounting.accounts.subtitle',
          'The accounts the books are kept in, with what each holds now.',
        ),
        primary: canEdit
            ? DashButton(
                key: const ValueKey('acc-new'),
                label: t.a('accounting.accounts.new', 'New account'),
                icon: 'plus',
                onPressed: () => showAccountDialog(context),
              )
            : null,
        search: DashSearch(
          value: query,
          onChange: (v) => context.setPageParams({'q': v}),
          placeholder: t.a(
            'accounting.ledger.searchAccount',
            'Search by code or name',
          ),
        ),
        filters: [
          DashSegmentedControl<bool>(
            key: const ValueKey('acc-show'),
            semanticLabel: t.a('common.status', 'Status'),
            options: [
              DashOption(
                value: false,
                label: t.a('accounting.accounts.activeOnly', 'In use'),
              ),
              DashOption(
                value: true,
                label: t.a('accounting.accounts.withArchived', 'With archived'),
              ),
            ],
            value: archived,
            onChanged: (v) => context.setPageParams({'show': v ? 'all' : null}),
          ),
        ],
        child: AccountsList(archived: archived, query: query),
      ),
    );
  }
}

/// The accounts by type, in code order, whose code or names have [query].
class AccountsList extends ConsumerWidget {
  const AccountsList({required this.archived, required this.query, super.key});

  final bool archived;
  final String query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final orgId = ref.watch(orgIdProvider);
    if (orgId == null) {
      return DashEmptyState(icon: 'landmark', title: t('inventory.pickOrg'));
    }
    final key = (orgId: orgId, archived: archived);
    return ReadOf<List<Account>>(
      read: ref.watch(accountsListProvider(key)),
      retry: () => ref.invalidate(accountsListProvider(key)),
      builder: (all) {
        final wanted = query.trim().toLowerCase();
        final groups = groupByType<Account>(
          [
            for (final a in all)
              if ('${a.code} ${a.nameEn} ${a.nameAr}'.toLowerCase().contains(
                wanted,
              ))
                a,
          ],
          typeOf: (a) => a.type.value,
          codeOf: (a) => a.code,
        );
        if (groups.isEmpty) {
          return DashEmptyState(
            key: const ValueKey('acc-empty'),
            icon: 'landmark',
            title: all.isEmpty
                ? t.a('accounting.accounts.empty', 'No accounts yet.')
                : t.a('common.noResults', 'No results found'),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.xl,
          children: [
            for (final g in groups) _TypeGroup(type: g.type, accounts: g.items),
          ],
        );
      },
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
    final f = ref.watch(formatProvider);
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.accountingSettingsEdit)),
    );
    final c = context.madarColors;
    Widget words(Account a, String text) => Text(
      text,
      style: DashType.body.copyWith(
        color: a.isActive ? c.textPrimary : c.textMuted,
      ),
    );
    return Column(
      key: ValueKey('acc-group-$type'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        DashSectionHeader(title: t.a('accounting.accountTypes.$type', type)),
        DashSheetTable(
          columns: [
            DashSheetColumn(
              t.a('accounting.common.code', 'Code'),
              width: Space.xxl * 3,
            ),
            DashSheetColumn(
              t.a('accounting.accounts.name', 'Name'),
              minWidth: Space.xxl * 6,
            ),
            DashSheetColumn(
              t.a('accounting.accounts.subtype', 'Kind'),
              minWidth: Space.xxl * 4,
            ),
            DashSheetColumn(
              t.a('accounting.common.balance', 'Balance'),
              figures: true,
              minWidth: Space.xxl * 4,
            ),
            DashSheetColumn(
              t.a('accounting.accounts.usedIn', 'Used in'),
              minWidth: Space.xxl * 6,
            ),
            if (canEdit) const DashSheetColumn('', width: Space.xxl * 2),
          ],
          rows: [
            for (final a in accounts)
              DashSheetRow(
                [
                  words(a, a.code),
                  Wrap(
                    key: ValueKey('acc-row-${a.code}'),
                    spacing: Space.sm,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      words(a, a.name),
                      if (!a.isActive)
                        DashBadge(
                          t.a('accounting.accounts.archived', 'Archived'),
                        ),
                    ],
                  ),
                  subtypeLabel(t, a.subtype),
                  f.fmtMoney(a.balance),
                  Wrap(
                    spacing: Space.xs,
                    runSpacing: Space.xs,
                    children: [
                      if (a.used)
                        DashBadge(t.a('accounting.accounts.used', 'Used')),
                      if (a.mappedRoles.isNotEmpty)
                        DashBadge(
                          t.a(
                            'accounting.accounts.mappedTo',
                            'Mapped to: {{roles}}',
                            args: {
                              'roles': a.mappedRoles
                                  .map((r) => t.a('accounting.roles.$r', r))
                                  .join(t.a('common.listSeparator', ', ')),
                            },
                          ),
                          outline: true,
                        ),
                    ],
                  ),
                  if (canEdit) AccountMenu(account: a),
                ],
                onTap: canEdit
                    ? () => showAccountDialog(context, account: a)
                    : null,
                semanticLabel: '${a.code} ${a.name}',
              ),
          ],
        ),
      ],
    );
  }
}

/// Edit, Archive (or Unarchive) and Delete of one account. What the server
/// would refuse is off, with its reason.
class AccountMenu extends ConsumerWidget {
  const AccountMenu({required this.account, super.key});

  final Account account;

  Future<void> _archive(
    BuildContext context,
    WidgetRef ref,
    bool active,
  ) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).accounting;
    final bus = ref.read(realtimeBusProvider);
    try {
      await api.updateAccount(
        id: account.id,
        body: UpdateAccount(isActive: active ? false : true),
      );
      bus.invalidate(accountingPathFamilies);
      if (!context.mounted) return;
      DashToast.success(context, t.a('accounting.toast.saved', 'Saved.'));
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).accounting;
    final bus = ref.read(realtimeBusProvider);
    final ok = await dashConfirm(
      context,
      title: t.a(
        'accounting.accounts.deleteTitle',
        'Delete {{name}}?',
        args: {'name': account.name},
      ),
      text: t.a(
        'accounting.accounts.deleteBody',
        'Nothing has been booked to it. This cannot be undone.',
      ),
      verb: t.a('common.delete', 'Delete'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    try {
      await api.deleteAccount(id: account.id);
      bus.invalidate(accountingPathFamilies);
      if (!context.mounted) return;
      DashToast.success(context, t.a('accounting.toast.deleted', 'Deleted.'));
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final a = account;
    String? why(String? code) => code == null ? null : t('errors.codes.$code');
    return DashRowMenu(
      name: a.name,
      acts: [
        DashAct(
          label: t.a('common.edit', 'Edit'),
          icon: 'pencil',
          run: () => showAccountDialog(context, account: a),
        ),
        DashAct(
          label: a.isActive
              ? t.a('accounting.accounts.archive', 'Archive')
              : t.a('accounting.accounts.unarchive', 'Unarchive'),
          icon: a.isActive ? 'archive' : 'archive-restore',
          blockedBecause: a.isActive
              ? why(archiveBlocker(mappedRoles: a.mappedRoles))
              : null,
          run: () => _archive(context, ref, a.isActive),
        ),
        DashAct(
          label: t.a('common.delete', 'Delete'),
          icon: 'trash-2',
          danger: true,
          blockedBecause: why(
            deleteBlocker(used: a.used, mappedRoles: a.mappedRoles),
          ),
          run: () => _delete(context, ref),
        ),
      ],
    );
  }
}
