/// `/branches` (the web's `branches-page.tsx`): every branch, warehouse and
/// factory. A row opens its own page. `?new=branch|warehouse|factory` opens
/// the New dialog, `?versions=true` the App versions panel; `?tab=` is an old
/// address about one branch with none picked yet: the branch opened next opens
/// on it. A platform admin with no shop picked is asked for one.
library;

import 'package:dashboard_api/dashboard_api.dart' show Branch, BranchKind;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../devices/client_versions.dart';
import '../devices/devices_data.dart';
import '../shared/export.dart';
import '../shared/pick_org_state.dart';
import '../shared/query_overlay.dart';
import '../shared/url_params.dart';
import 'branch_details.dart';
import 'branch_kind.dart';
import 'branch_tabs.dart';
import 'branches_data.dart';
import 'new_branch_dialog.dart';

class BranchesPage extends ConsumerStatefulWidget {
  const BranchesPage({super.key});

  static const String path = '/branches';

  @override
  ConsumerState<BranchesPage> createState() => _BranchesPageState();
}

class _BranchesPageState extends ConsumerState<BranchesPage>
    with DashRememberedState {
  @override
  String get memoryKey => 'branches';

  @override
  Map<String, Object?> get rememberedValues => {'q': _query};

  @override
  void restoreRemembered(DashMemo memo) => _query = memo.string('q') ?? '';

  String _query = '';
  bool _exporting = false;

  /// [id]'s page, on [tab] when an old address asked for one.
  String _branch(String id, [String? tab]) => withQueryParams(
    Uri.parse(scopedLocation('/branches/$id', context.pageUri)),
    {'tab': tab},
  ).toString();

  Future<String?> _new(BuildContext context, String kind) async {
    final id = await showNewBranchDialog(context, switch (kind) {
      'warehouse' => BranchKind.warehouse,
      'factory' => BranchKind.factory_,
      _ => BranchKind.branch,
    });
    return id == null || !mounted ? null : _branch(id);
  }

  Future<void> _export(List<Branch> branches) async {
    final t = ref.read(tProvider);
    ExcelColumn<Branch> text(
      String header,
      String? Function(Branch) value,
      double width,
    ) => ExcelColumn(
      header: header,
      accessor: (b) => hasText(value(b)) ? value(b)! : '—',
      type: ExcelColumnType.text,
      width: width,
    );
    setState(() => _exporting = true);
    await exportSheets(
      context,
      ref,
      filename: 'Madar-Branches',
      sheets: [
        ExcelSheet<Branch>(
          name: t('branches.title'),
          title: t('branches.title'),
          rows: branches,
          columns: [
            text(t('common.name'), (b) => b.name, 28),
            text(t('branches.address'), (b) => b.address, 32),
            text(t('branches.phone'), (b) => b.phone, 18),
            text(t('branches.timezone'), (b) => b.timezone, 18),
            text(
              t('common.status'),
              (b) => t(b.isActive ? 'common.active' : 'common.inactive'),
              12,
            ),
          ],
        ),
      ],
    );
    if (mounted) setState(() => _exporting = false);
  }

  static int _rank(Branch b) => switch (b.kind) {
    BranchKind.warehouse => 1,
    BranchKind.factory_ => 2,
    _ => 0,
  };

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final title = t('branches.title');
    if (ref.watch(orgIdProvider) == null) {
      return PickOrgPage(
        title: title,
        icon: 'git-branch',
        message: t('branches.pickOrg'),
        description: t('branches.pickOrgDescription'),
      );
    }
    // The export's logo, in hand before the press.
    ref.watch(publicBrandProvider);
    final authz = ref.watch(authzProvider);
    final modules = ref.watch(orgModulesProvider);
    final canEdit = authz.can(Cap.branchesEdit);
    final seesDevices =
        modules.has(OrgModule.pos) &&
        authz.canAny(const [Cap.branchesEdit, Cap.tillOpen]);
    final list = ref.watch(branchesProvider);
    // Branches, then warehouses, then factories; each keeps the server's order.
    final held = list.value ?? const <Branch>[];
    final all = [
      for (var r = 0; r < 3; r++)
        for (final b in held)
          if (_rank(b) == r) b,
    ];
    final needle = _query.trim().toLowerCase();
    final shown = [
      for (final b in all)
        if (needle.isEmpty ||
            [
              b.name,
              b.address,
              b.phone,
            ].any((s) => s?.toLowerCase().contains(needle) ?? false))
          b,
    ];

    final tab = context.queryParam('tab');
    final closed = closedBranchTab(
      tab,
      modules,
      ref.watch(planFeaturesProvider),
    );
    // Straight to the only branch, when there is one to ask about.
    final only = tab == null || closed != null ? null : onlySellingBranch(held);
    if (only != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (this.context.mounted) this.context.go(_branch(only, tab));
      });
    }

    final add = !canEdit
        ? null
        : DashButton(
            key: const ValueKey('branches-new'),
            label: t('branches.new'),
            icon: 'plus',
            onPressed: () => context.setQueryParams({'new': 'branch'}),
          );
    return DashPageScope(
      branch: false,
      dates: false,
      child: QueryOverlay(
        param: 'new',
        enabled: canEdit,
        open: _new,
        child: QueryOverlay(
          param: 'versions',
          clears: const ['days', 'old'],
          enabled: seesDevices,
          open: (context, _) => showAppVersions(
            context,
            branchId: null,
            search: VersionsSearch.parse(context.pageUri.queryParameters),
            onChange: (s) => context.setQueryParams(s.toQuery()),
          ),
          child: closed != null
              ? DashListPage(title: title, child: BranchTabClosed(closed))
              : DashListPage(
                  title: title,
                  description: t('branches.subtitle'),
                  exportButton: DashExportButton(
                    onExport: (_) => _export(all),
                    loading: _exporting,
                    enabled: all.isNotEmpty,
                    rowCount: all.length,
                  ),
                  primary: add,
                  more: [
                    if (seesDevices)
                      DashAct(
                        label: t('devices.clients.title'),
                        icon: 'history',
                        run: () => context.setQueryParams({'versions': 'true'}),
                      ),
                  ],
                  search: DashSearch(
                    value: _query,
                    debounce: null,
                    placeholder: t('branches.search'),
                    onChange: (v) => setState(() => _query = v),
                  ),
                  child: DashDataTable<Branch>(
                    rows: shown,
                    rowKey: (b) => b.id,
                    loading: list.awaitingFirst,
                    errorMessage: list.failedFirst
                        ? branchErrorText(list.error, t)
                        : null,
                    retrying: list.isLoading,
                    onRetry: () => ref.invalidate(branchesProvider),
                    onRowTap: (b) => context.go(_branch(b.id, tab)),
                    rowTo: (b) => _branch(b.id, tab),
                    rowSemanticLabel: (b) => b.name,
                    empty: needle.isEmpty
                        ? DashEmptyState(
                            icon: 'git-branch',
                            title: t('branches.empty'),
                            action: add,
                          )
                        : null,
                    columns: _columns(context, t),
                  ),
                ),
        ),
      ),
    );
  }

  List<DashColumn<Branch>> _columns(BuildContext context, Translator t) => [
    DashColumn(
      id: 'name',
      label: t('common.name'),
      phone: DashPhoneRole.title,
      flex: 3,
      minWidth: 180,
      text: (b) => b.name,
      sortValue: (b) => b.name.toLowerCase(),
      cell: (context, b) => _NameCell(branch: b),
    ),
    DashColumn(
      id: 'phone',
      label: t('branches.phone'),
      numeric: true,
      align: DashAlign.start,
      flex: 2,
      minWidth: 150,
      text: (b) => hasText(b.phone) ? b.phone! : '—',
    ),
    DashColumn(
      id: 'status',
      label: t('common.status'),
      flex: 2,
      minWidth: 104,
      text: (b) => t(b.isActive ? 'common.active' : 'common.inactive'),
      sortValue: (b) => b.isActive ? 0 : 1,
      cell: (context, b) => DashStatusPill(
        label: t(b.isActive ? 'common.active' : 'common.inactive'),
        tone: b.isActive ? DashTone.success : DashTone.neutral,
      ),
    ),
  ];
}

/// A tile for what it is, the name (with its kind, when it isn't a branch),
/// the address under it.
class _NameCell extends ConsumerWidget {
  const _NameCell({required this.branch});

  final Branch branch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final t = ref.watch(tProvider);
    final kind = branch.kind;
    final address = branch.address;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: Space.md,
      children: [
        Container(
          width: Space.xxl + Space.xs,
          height: Space.xxl + Space.xs,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: c.muted,
            borderRadius: BorderRadius.circular(Radii.sm),
          ),
          child: DashIcon(branchKindIcon(kind), color: c.textSecondary),
        ),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // The pill drops under the name when both don't fit.
              Wrap(
                spacing: Space.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  MadarClippedText(
                    branch.name,
                    textDirection: dashTextDirectionOf(branch.name),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DashType.bodyStrong.copyWith(color: c.textPrimary),
                  ),
                  if (kind != BranchKind.branch)
                    DashStatusPill(
                      label: branchKindLabel(t, kind),
                      tone: DashTone.info,
                      small: true,
                    ),
                ],
              ),
              if (hasText(address))
                MadarClippedText(
                  address!,
                  textDirection: dashTextDirectionOf(address),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DashType.small.copyWith(color: c.textSecondary),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
