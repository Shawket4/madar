/// `/settings/links-qr` (web `features/links-qr/links-qr-page.tsx`): the only
/// home of the shop's links, web addresses and every code that opens them.
/// Three tabs, in the order a shop sets them up: the links page (paid; shown
/// locked on Free), the menu without prices (every plan), and the codes under
/// one set of output switches. Each tab locks what the plan lacks; the codes'
/// tab is the only one about a branch (its tables).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../links/links_page.dart';
import '../links/menu_display_section.dart';
import '../qr/codes_section.dart';
import '../shared/page_query.dart';

/// The page's tabs, by their `?tab=`.
enum LinksQrTab {
  links,
  menu,
  codes;

  /// `?tab=`, or the `?section=` older links carry; anything else is the
  /// first tab.
  static LinksQrTab of(Map<String, String> query) =>
      values.asNameMap()[query['tab'] ?? query['section']] ?? links;
}

class LinksQrPage extends ConsumerWidget {
  const LinksQrPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final orgId = ref.watch(orgIdProvider);
    // The links page and the menu are the business's settings; the codes are
    // anyone's to print.
    final settings = ref.watch(
      authzProvider.select((a) => a.can(Cap.orgSettingsRead)),
    );
    final tab = settings ? LinksQrTab.of(context.pageQuery) : LinksQrTab.codes;
    final title = t('linksQr.title');
    if (orgId == null) {
      return DashListPage(
        title: title,
        child: DashEmptyState(icon: 'qr-code', title: t('branches.pickOrg')),
      );
    }
    return DashPageScope(
      branch: tab == LinksQrTab.codes,
      dates: false,
      child: DashListPage(
        key: const ValueKey('links-qr-page'),
        title: title,
        description: t('linksQr.desc'),
        tabs: DashTabs<LinksQrTab>(
          value: tab,
          onChange: (v) =>
              context.setPageQuery({'tab': v.name, 'section': null}),
          items: [
            DashTab(
              value: LinksQrTab.links,
              label: t('linksQr.jump.links'),
              hidden: !settings,
            ),
            DashTab(
              value: LinksQrTab.menu,
              label: t('linksQr.jump.menu'),
              hidden: !settings,
            ),
            DashTab(value: LinksQrTab.codes, label: t('linksQr.jump.codes')),
          ],
        ),
        child: switch (tab) {
          LinksQrTab.links => const LinksPageSection(
            key: ValueKey('links-qr-links'),
          ),
          LinksQrTab.menu => MenuDisplaySection(
            key: const ValueKey('links-qr-menu'),
            orgId: orgId,
          ),
          LinksQrTab.codes => QrCodesSection(
            key: const ValueKey('links-qr-codes'),
            orgId: orgId,
          ),
        },
      ),
    );
  }
}
