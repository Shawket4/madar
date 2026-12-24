/// `/settings/payment-methods` (web `payment-methods-page.tsx`): the org's
/// payment methods with their active switch, search, export and the editor
/// (`?edit=<id>|new`), and By branch (`?tab=availability`): what one branch,
/// its tellers and its devices may take, as one form.
library;

import 'package:dashboard_api/dashboard_api.dart' show OrgPaymentMethod;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/page_query.dart';
import 'availability_tab.dart';
import 'payment_method_dialog.dart';
import 'pm_data.dart';

/// The page's two tabs, by their `?tab=`.
enum PmTab { methods, availability }

class PaymentMethodsPage extends ConsumerStatefulWidget {
  const PaymentMethodsPage({this.edit, super.key});

  /// `?edit=<id>|new` (SET-SHL-012, SET-PAY-012): the editor to open.
  final String? edit;

  @override
  ConsumerState<PaymentMethodsPage> createState() => _PaymentMethodsPageState();
}

class _PaymentMethodsPageState extends ConsumerState<PaymentMethodsPage>
    with DashRememberedState {
  /// The search; it comes back with the page (`DashRememberedState`).
  String _q = '';

  @override
  String get memoryKey => 'setup.paymentMethods';

  @override
  Map<String, Object?> get rememberedValues => {'q': _q};

  @override
  void restoreRemembered(DashMemo m) => _q = m.string('q') ?? '';

  bool _exporting = false;

  /// The editor is up (opened from `?edit`).
  bool _dialogOpen = false;

  void _setEdit(String? id) => context.setPageQuery({'edit': id});

  /// Opens the editor `?edit` names, once; closing it removes `?edit`. A
  /// deep link to a method waits for the list; an unknown id opens nothing.
  void _syncDialog(List<OrgPaymentMethod>? methods) {
    final editId = widget.edit;
    if (_dialogOpen || editId == null) return;
    if (editId == 'new' &&
        !ref.read(authzProvider).can(Cap.paymentMethodsCreate)) {
      return;
    }
    OrgPaymentMethod? editing;
    if (editId != 'new') {
      editing = methods?.where((m) => m.id == editId).firstOrNull;
      if (editing == null) return;
    }
    _dialogOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await showPaymentMethodDialog(
        context,
        editing,
        taken: [for (final m in methods ?? const <OrgPaymentMethod>[]) m.name],
      );
      _dialogOpen = false;
      if (mounted && context.pageQuery['edit'] != null) _setEdit(null);
    });
  }

  Future<void> _toggle(OrgPaymentMethod m) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).paymentMethods;
    final bus = ref.read(realtimeBusProvider);
    try {
      await (m.isActive
          ? api.deactivatePaymentMethod(id: m.id)
          : api.activatePaymentMethod(id: m.id));
      invalidatePaymentMethods(bus);
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  Future<void> _export(List<OrgPaymentMethod> methods) async {
    final t = ref.read(tProvider);
    final lang = ref.read(localeProvider);
    final brand = ref.read(publicBrandProvider).value;
    final title = t('settings.paymentMethods');
    setState(() => _exporting = true);
    final toast = DashToast.loading(context, t('excel.generating'));
    final outcome = await ref
        .read(exporterProvider)
        .exportFile(
          ExcelConfig(
            filename: 'Madar-PaymentMethods',
            logoUrl: exportLogoUrl(brand),
            sheets: [
              ExcelSheet<OrgPaymentMethod>(
                name: title,
                title: title,
                rows: methods,
                columns: [
                  ExcelColumn(
                    header: t('settings.pm.id'),
                    accessor: (m) => m.name,
                    type: ExcelColumnType.text,
                    width: 22,
                  ),
                  ExcelColumn(
                    header: t('common.name'),
                    accessor: (m) => labelOf(m, lang),
                    type: ExcelColumnType.text,
                    width: 28,
                  ),
                  ExcelColumn(
                    header: t('common.type'),
                    accessor: (m) => t(
                      m.isCash ? 'settings.pm.cashBase' : 'settings.pm.nonCash',
                    ),
                    type: ExcelColumnType.text,
                    width: 14,
                  ),
                  ExcelColumn(
                    header: t('common.status'),
                    accessor: (m) =>
                        t(m.isActive ? 'common.active' : 'common.inactive'),
                    type: ExcelColumnType.text,
                    width: 12,
                  ),
                ],
              ),
            ],
          ),
        );
    toast.update(
      outcome is ExportDone ? DashToastKind.success : DashToastKind.error,
      outcome.message(t),
    );
    if (mounted) setState(() => _exporting = false);
  }

  /// The Availability tab's reads, warmed on the tab's intent (the list is
  /// already held).
  void _warmTab(PmTab tab, String orgId) {
    if (tab != PmTab.availability) return;
    ref.warm(pmUsersProvider(orgId));
    final branchId = ref.read(currentScopeProvider).branchId;
    if (branchId == null) return;
    ref.warm(pmAvailabilityProvider(branchId));
    ref.warm(pmDevicesProvider(branchId));
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final title = t('nav.paymentMethods');
    final orgId = ref.watch(orgIdProvider);
    final authz = ref.watch(authzProvider);
    if (authz.ready && !authz.can(Cap.paymentMethodsEdit)) {
      return Restricted(title: title, who: t('servePick.noAccess'));
    }
    if (orgId == null) {
      return DashListPage(
        title: title,
        child: DashEmptyState(
          key: const ValueKey('pm-pick-org'),
          icon: 'credit-card',
          title: t('users.pickOrg'),
        ),
      );
    }
    final lang = ref.watch(localeProvider);
    // The export's logo (the shop's own on the branding tier).
    ref.watch(publicBrandProvider);
    final list = ref.watch(paymentMethodsProvider);
    final methods = offeredMethods(
      list.value ?? const [],
      free: !planHasFeature(ref.watch(planFeaturesProvider), 'online'),
    );
    final tab =
        PmTab.values.asNameMap()[context.pageQuery['tab']] ?? PmTab.methods;
    final byBranch = tab == PmTab.availability;
    if (!byBranch) _syncDialog(list.value);
    final q = _q.trim().toLowerCase();

    return DashPageScope(
      // Only the branch tab is about one branch.
      branch: byBranch,
      dates: false,
      child: DashListPage(
        title: title,
        description: t('settings.paymentMethodsDesc'),
        exportButton: byBranch
            ? null
            : DashExportButton(
                key: const ValueKey('pm-export'),
                onExport: (_) => _export(methods),
                loading: _exporting,
                enabled: methods.isNotEmpty,
                rowCount: methods.length,
              ),
        primary: byBranch || !authz.can(Cap.paymentMethodsCreate)
            ? null
            : DashButton(
                key: const ValueKey('pm-add'),
                label: t('settings.pm.add'),
                icon: 'plus',
                onPressed: () => _setEdit('new'),
              ),
        tabs: DashTabs<PmTab>(
          value: tab,
          onChange: (v) => context.setPageQuery({'tab': v.name}),
          onIntent: (v) => _warmTab(v, orgId),
          items: [
            DashTab(value: PmTab.methods, label: t('settings.pm.methods')),
            DashTab(
              value: PmTab.availability,
              label: t('settings.pm.byBranch'),
            ),
          ],
        ),
        search: byBranch
            ? null
            : DashSearch(
                value: _q,
                onChange: (v) => setState(() => _q = v),
                placeholder: t('common.search'),
                debounce: null,
              ),
        child: byBranch
            ? const AvailabilityTab()
            : _MethodsTable(
                methods: [
                  for (final m in methods)
                    if ('${m.name} ${labelOf(m, lang)}'.toLowerCase().contains(
                      q,
                    ))
                      m,
                ],
                // The skeleton through the automatic retries, then the
                // error, kept while a Retry runs: never "No results".
                loading: list.awaitingFirst,
                errorText: list.failedFirst
                    ? errorMessage(list.error, t)
                    : null,
                retrying: list.isLoading,
                onRetry: () => ref.invalidate(paymentMethodsProvider),
                onEdit: (m) => _setEdit(m.id),
                onToggle: _toggle,
              ),
      ),
    );
  }
}

class _MethodsTable extends ConsumerWidget {
  const _MethodsTable({
    required this.methods,
    required this.loading,
    required this.errorText,
    required this.retrying,
    required this.onRetry,
    required this.onEdit,
    required this.onToggle,
  });

  final List<OrgPaymentMethod> methods;
  final bool loading;
  final String? errorText;
  final bool retrying;
  final VoidCallback onRetry;
  final ValueChanged<OrgPaymentMethod> onEdit;
  final ValueChanged<OrgPaymentMethod> onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final lang = ref.watch(localeProvider);
    final c = context.madarColors;
    // Partner sharing is a paid-plan setting: Free has no such column.
    final partners = planHasFeature(ref.watch(planFeaturesProvider), 'online');
    return DashDataTable<OrgPaymentMethod>(
      key: const ValueKey('pm-table'),
      rows: methods,
      rowKey: (m) => m.id,
      loading: loading,
      errorMessage: errorText,
      retrying: retrying,
      onRetry: onRetry,
      onRowTap: onEdit,
      rowSemanticLabel: (m) => labelOf(m, lang),
      empty: DashEmptyState(icon: 'credit-card', title: t('common.noResults')),
      columns: [
        DashColumn<OrgPaymentMethod>(
          id: 'name',
          label: t('common.name'),
          phone: DashPhoneRole.title,
          flex: 3,
          minWidth: 200,
          text: (m) => m.name,
          cell: (context, m) => PmNameCell(method: m),
        ),
        DashColumn<OrgPaymentMethod>(
          id: 'is_cash',
          label: t('common.type'),
          searchable: false,
          cell: (context, m) => Align(
            alignment: AlignmentDirectional.centerStart,
            child: DashBadge(
              t(m.isCash ? 'settings.pm.cashBase' : 'settings.pm.nonCash'),
            ),
          ),
        ),
        if (partners)
          DashColumn<OrgPaymentMethod>(
            id: 'visible_in_integrations',
            label: t('settings.pm.partners'),
            searchable: false,
            cell: (context, m) => Align(
              alignment: AlignmentDirectional.centerStart,
              child: m.visibleInIntegrations
                  ? Text(
                      '—',
                      style: DashType.small.copyWith(color: c.textSecondary),
                    )
                  : DashStatusPill(
                      key: ValueKey('pm-hidden-${m.id}'),
                      label: t('settings.pm.hiddenFromPartners'),
                      icon: 'eye-off',
                      small: true,
                    ),
            ),
          ),
        DashColumn<OrgPaymentMethod>(
          id: 'is_active',
          label: t('common.status'),
          searchable: false,
          minWidth: 100,
          cell: (context, m) => Align(
            alignment: AlignmentDirectional.centerStart,
            child: DashSwitch(
              key: ValueKey('pm-active-${m.id}'),
              value: m.isActive,
              semanticLabel: labelOf(m, lang),
              onChanged: (_) => onToggle(m),
            ),
          ),
        ),
      ],
    );
  }
}

/// The Name cell: the method's colour disc with its glyph, the label in the
/// active language, and "System" under a built-in method.
class PmNameCell extends ConsumerWidget {
  const PmNameCell({required this.method, super.key});

  final OrgPaymentMethod method;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final lang = ref.watch(localeProvider);
    final c = context.madarColors;
    return Row(
      spacing: Space.md,
      children: [
        PmDisc(method: method),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              MadarClippedText(
                labelOf(method, lang),
                textDirection: dashTextDirectionOf(labelOf(method, lang)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DashType.bodyMedium.copyWith(
                  color: c.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (isSystemMethod(method))
                Text(
                  t('settings.pm.system'),
                  style: DashType.small.copyWith(color: c.textSecondary),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A method's round swatch (32, `size-8`) with its glyph: the method's own
/// hex colour, or the third chart colour when it is not a hex.
class PmDisc extends StatelessWidget {
  const PmDisc({required this.method, super.key});

  final OrgPaymentMethod method;

  static const double size = Space.xxl;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: method.color.startsWith('#')
          ? hexColor(method.color)
          : dashSeriesColor(context, 2),
    ),
    alignment: Alignment.center,
    // Identity colours stay the same in both themes, so the glyph is white.
    child: DashIcon(pmGlyph(method.icon), size: 14, color: Colors.white),
  );
}
