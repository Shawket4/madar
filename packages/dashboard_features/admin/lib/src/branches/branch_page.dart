/// `/branches/:branchId` (the web's `branch-page.tsx`): one branch, warehouse
/// or factory; its details, its devices, its kitchen and its delivery.
library;

import 'package:collection/collection.dart';
import 'package:dashboard_api/dashboard_api.dart' show Branch, BranchKind;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../delivery/delivery_tab.dart';
import '../devices/activation_codes.dart';
import '../devices/client_versions.dart';
import '../devices/devices_data.dart';
import '../devices/devices_tab.dart';
import '../kitchen/kitchen_tab.dart';
import '../shared/query_overlay.dart';
import '../shared/url_params.dart';
import 'branch_kind.dart';
import 'branch_tabs.dart';
import 'branches_data.dart';
import 'details_tab.dart';

class BranchPage extends ConsumerWidget {
  const BranchPage({required this.branchId, super.key});

  static const String path = '/branches/:branchId';

  final String branchId;

  Future<void> _delete(BuildContext context, WidgetRef ref, Branch b) async {
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    final ok = await dashConfirm(
      context,
      title: t('branches.deleteTitle', args: {'name': b.name}),
      text: t('branches.deleteDescription'),
      verb: t('common.delete'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    try {
      await ref.read(apiProvider).branches.deleteBranch(id: b.id);
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, branchErrorText(e, t));
      return;
    }
    if (context.mounted) {
      DashToast.success(context, t('branches.deletedToast'));
      // Leave first: this page of a branch that is gone would read as an
      // error for a moment.
      final uri = context.pageUri;
      final list = Uri.parse(scopedLocation('/branches', uri));
      context.go(
        uri.queryParameters['branchId'] == b.id
            ? withQueryParams(list, {'branchId': null}).toString()
            : list.toString(),
      );
    }
    invalidateBranches(bus);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final authz = ref.watch(authzProvider);
    final modules = ref.watch(orgModulesProvider);
    final plan = ref.watch(planFeaturesProvider);
    // The list, not `GET /branches/{id}`: it is already held from the page
    // before and the top bar.
    final list = ref.watch(branchesProvider);
    final branch = list.value?.firstWhereOrNull((b) => b.id == branchId);

    final tabs = branch == null
        ? const <BranchTab>[]
        : branchTabs(branch, authz, modules, plan);
    final asked = context.queryParam('tab');
    final closed = branch == null
        ? null
        : closedBranchTab(asked, modules, plan);
    final tab =
        tabs.firstWhereOrNull((x) => x.name == asked) ?? BranchTab.details;
    final canEdit = authz.can(Cap.branchesEdit);
    // The versions read asks for the branch editor's right.
    final seesVersions = canEdit && tabs.contains(BranchTab.devices);
    final gone = list.hasValue && branch == null;

    return DashPageScope(
      branch: false,
      dates: false,
      child: QueryOverlay(
        param: 'versions',
        clears: const ['days', 'old'],
        enabled: seesVersions,
        open: (context, _) => showAppVersions(
          context,
          branchId: branchId,
          search: VersionsSearch.parse(context.pageUri.queryParameters),
          onChange: (s) => context.setQueryParams(s.toQuery()),
        ),
        child: DashRecordPage(
          back: DashBack(
            to: '/branches',
            label: t('branches.title'),
            onBack: () =>
                context.go(scopedLocation('/branches', context.pageUri)),
          ),
          title: branch?.name ?? '',
          status: branch == null ? null : _status(t, branch),
          subtitle: hasText(branch?.address) ? branch!.address : null,
          primary: closed == null && tab == BranchTab.devices && canEdit
              ? NewCodeButton(branchId: branchId)
              : null,
          more: [
            if (seesVersions)
              DashAct(
                label: t('devices.clients.title'),
                icon: 'history',
                run: () => context.setQueryParams({'versions': 'true'}),
              ),
            if (branch != null && authz.can(Cap.branchesDelete))
              DashAct(
                label: t('common.delete'),
                icon: 'trash-2',
                danger: true,
                run: () => _delete(context, ref, branch),
              ),
          ],
          tabs: DashTabs<BranchTab?>(
            value: closed == null ? tab : null,
            onChange: (v) => context.setQueryParams({
              'tab': v == BranchTab.details ? null : v?.name,
            }),
            items: [
              for (final x in tabs) DashTab(value: x, label: t(x.labelKey)),
            ],
          ),
          loading:
              list.awaitingFirst || (!modules.known && modules.error == null),
          error: list.failedFirst
              ? branchErrorText(list.error, t)
              : !modules.known && modules.error != null
              ? branchErrorText(modules.error, t)
              : gone
              ? t('branches.gone')
              : null,
          retrying: list.isLoading,
          onRetry: () {
            ref.invalidate(branchesProvider);
            if (modules.error != null) retryOrgModules(ref);
          },
          child: closed != null
              ? BranchTabClosed(closed)
              : branch == null
              ? const SizedBox.shrink()
              // Another branch is another form.
              : KeyedSubtree(
                  key: ValueKey((branch.id, tab)),
                  child: switch (tab) {
                    BranchTab.devices => DevicesTab(branchId: branch.id),
                    BranchTab.kitchen => KitchenTab(
                      branchId: branch.id,
                      addScreen: canEdit
                          ? NewCodeButton(branchId: branch.id, compact: true)
                          : null,
                    ),
                    BranchTab.delivery => DeliveryTab(branchId: branch.id),
                    BranchTab.details => BranchDetailsTab(branch: branch),
                  },
                ),
        ),
      ),
    );
  }

  static Widget? _status(Translator t, Branch b) {
    final kind = b.kind;
    if (kind == BranchKind.branch && b.isActive) return null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: Space.sm,
      children: [
        if (kind != BranchKind.branch)
          DashStatusPill(label: branchKindLabel(t, kind), tone: DashTone.info),
        if (!b.isActive) DashStatusPill(label: t('common.inactive')),
      ],
    );
  }
}
