/// `/settings/accounting` (web `features/accounting/settings/
/// accounting-settings-page.tsx`): the books' dates and the poster, and the
/// account mapping. Until a start date is saved, only the "Start the books"
/// form shows. Documents that could not be posted are in the Journal, which
/// links here to the row that is missing (`?tab=mapping&role=…&ref=…`).
library;

import 'package:dashboard_api/dashboard_api.dart' show AccountingSettings;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/page_query.dart';
import '../shared/rules_read.dart';
import 'accounting_settings_data.dart';
import 'accounting_settings_logic.dart' show mappingKey;
import 'books_tab.dart';
import 'mapping_tab.dart';

enum AccountingSettingsTab { books, mapping }

class AccountingSettingsPage extends ConsumerWidget {
  const AccountingSettingsPage({super.key});

  static const String path = '/settings/accounting';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final authz = ref.watch(authzProvider);
    final orgId = ref.watch(orgIdProvider);
    final title = t('nav.settingsAccounting');
    if (authz.ready && !authz.can(Cap.accountingSettingsEdit)) {
      return Restricted(title: title, who: t('servePick.noAccess'));
    }
    if (orgId == null) {
      return DashListPage(
        title: title,
        child: DashEmptyState(icon: 'landmark', title: t('users.pickOrg')),
      );
    }
    final setUp =
        ref.watch(accountingSettingsProvider(orgId)).value?.setUp ?? false;
    final query = context.pageQuery;
    final mapping = setUp && query['tab'] == AccountingSettingsTab.mapping.name;
    final role = query['role'];
    return DashPageScope(
      branch: false,
      dates: false,
      child: DashListPage(
        title: title,
        description: t('accounting.settings.subtitle'),
        tabs: DashTabs<AccountingSettingsTab>(
          value: mapping
              ? AccountingSettingsTab.mapping
              : AccountingSettingsTab.books,
          onChange: (v) =>
              context.setPageQuery({'tab': v.name, 'role': null, 'ref': null}),
          onIntent: (_) => ref.warm(accountingMappingProvider(orgId)),
          items: [
            DashTab(
              value: AccountingSettingsTab.books,
              label: t('accounting.settings.tabBooks'),
            ),
            DashTab(
              value: AccountingSettingsTab.mapping,
              label: t('accounting.settings.tabMapping'),
              hidden: !setUp,
            ),
          ],
        ),
        child: mapping
            ? MappingTab(
                orgId: orgId,
                focus: role == null
                    ? null
                    : mappingKey(role, query['ref'] ?? ''),
              )
            : RulesRead<AccountingSettings>(
                provider: accountingSettingsProvider(orgId),
                builder: (context, settings) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Space.xl,
                  children: [
                    if (!settings.setUp) const _NotSetUp(),
                    BooksTab(
                      key: ValueKey(orgId),
                      orgId: orgId,
                      settings: settings,
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _NotSetUp extends ConsumerWidget {
  const _NotSetUp();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    return Container(
      key: const ValueKey('as-not-set-up'),
      padding: const EdgeInsets.all(Space.lg),
      decoration: BoxDecoration(
        color: c.muted.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(Radii.control),
        border: Border.all(color: c.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t('accounting.common.notSetUp'),
            style: DashType.bodyMedium.copyWith(color: c.textPrimary),
          ),
          Text(
            t('accounting.settings.notSetUpHere'),
            style: DashType.body.copyWith(color: c.textSecondary),
          ),
        ],
      ),
    );
  }
}
