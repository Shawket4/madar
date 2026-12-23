/// `/orgs` (the web's `orgs-page.tsx`): every shop on Madar. A row opens its
/// editor (`?edit=<id>`), New the wizard (`?edit=new`); the plan and how it
/// came to be filter in the address. Platform admins only (the route's gate).
library;

import 'package:collection/collection.dart';
import 'package:dashboard_api/dashboard_api.dart' show Org;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/export.dart';
import '../shared/org_errors.dart';
import '../shared/query_overlay.dart';
import '../shared/tax_rate.dart';
import '../shared/url_params.dart';
import 'org_dialog.dart';
import 'org_logo.dart';
import 'org_plan_box.dart';
import 'orgs_providers.dart';
import 'provision_wizard.dart';

class OrgsPage extends ConsumerStatefulWidget {
  const OrgsPage({super.key});

  static const String path = '/orgs';

  @override
  ConsumerState<OrgsPage> createState() => _OrgsPageState();
}

class _OrgsPageState extends ConsumerState<OrgsPage> with DashRememberedState {
  @override
  String get memoryKey => 'orgs';

  @override
  Map<String, Object?> get rememberedValues => {'q': _query};

  @override
  void restoreRemembered(DashMemo memo) => _query = memo.string('q') ?? '';

  String _query = '';
  bool _exporting = false;

  void _openEditor(String edit) => context.setQueryParams({'edit': edit});

  /// `?edit=new` opens the wizard, `?edit=<id>` that shop's editor.
  Future<String?> _edit(BuildContext context, String id) async {
    if (id == 'new') {
      await showProvisionWizard(context);
    } else {
      final org = _find(id);
      if (org != null) await showOrgDialog(context, org: org);
    }
    return null;
  }

  /// In the whole list, whatever the filters show.
  Org? _find(String id) =>
      ref.read(orgsProvider).value?.firstWhereOrNull((o) => o.id == id);

  // ── Actions ───────────────────────────────────────────────────────────

  Future<void> _delete(Org org) async {
    final t = ref.read(tProvider);
    final ok = await dashConfirm(
      context,
      title: t('orgs.deleteTitle', args: {'name': org.name}),
      text: t('orgs.deleteDescription'),
      verb: t('common.delete'),
      danger: true,
    );
    if (!ok || !mounted) return;
    final invalidate = orgsInvalidator(ref);
    try {
      await ref.read(apiProvider).orgs.deleteOrg(id: org.id);
    } on Object catch (e) {
      if (mounted) DashToast.error(context, orgErrorWords(e, t));
      return;
    }
    invalidate();
    if (mounted) DashToast.success(context, t('orgs.deletedToast'));
  }

  /// The editor's reads, warmed on the intent to open it: the timezones
  /// (the row is the list's own); the wizard adds its templates.
  void _warmEditor({bool wizard = false}) {
    ref.warm(orgTimezonesProvider);
    if (wizard) ref.warm(orgTemplatesProvider);
  }

  Future<void> _export(List<Org> orgs) async {
    final t = ref.read(tProvider);
    ExcelColumn<Org> text(
      String key,
      String? Function(Org) value,
      double width,
    ) => ExcelColumn(
      header: t(key),
      accessor: value,
      type: ExcelColumnType.text,
      width: width,
    );
    setState(() => _exporting = true);
    await exportSheets(
      context,
      ref,
      filename: 'Madar-Organizations',
      sheets: [
        ExcelSheet<Org>(
          name: t('orgs.title'),
          title: t('orgs.title'),
          rows: orgs,
          columns: [
            text('common.name', (o) => o.name, 28),
            text('orgs.slug', (o) => o.slug, 20),
            text('orgs.currency', (o) => o.currencyCode, 12),
            ExcelColumn(
              header: t('orgs.taxRate'),
              accessor: (o) => fractionToPercent(o.taxRate),
              type: ExcelColumnType.number,
              width: 12,
            ),
            text('orgs.plan', (o) => _plan(t, o), 10),
            text('orgs.source', (o) => _source(t, o), 12),
            text(
              'common.status',
              (o) => t(o.isActive ? 'common.active' : 'common.inactive'),
              12,
            ),
          ],
        ),
      ],
    );
    if (mounted) setState(() => _exporting = false);
  }

  static String _plan(Translator t, Org o) =>
      t(o.plan == 'free' ? 'plan.free' : 'plan.paid');

  static String _source(Translator t, Org o) =>
      t(o.signupSource == 'self' ? 'orgs.sourceSelf' : 'orgs.sourceAdmin');

  // ── The page ──────────────────────────────────────────────────────────

  /// [tax]: left out where the row's menu would be pushed off screen (a tablet;
  /// it is in the editor).
  List<DashColumn<Org>> _columns(Translator t, {required bool tax}) => [
    DashColumn<Org>(
      id: 'name',
      label: t('common.name'),
      text: (o) => o.name,
      cell: (context, o) => _NameCell(org: o),
      phone: DashPhoneRole.title,
      flex: 3,
      // The floors sit near the web's content widths, so the row actions
      // stay on screen at 1024 wide (ADM-ORG-019, 020).
      minWidth: 168,
    ),
    DashColumn<Org>(
      id: 'plan',
      label: t('orgs.plan'),
      minWidth: 104,
      text: (o) => _plan(t, o),
      cell: (context, o) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.xs / 2,
        children: [
          DashStatusPill(
            label: _plan(t, o),
            tone: o.plan == 'free' ? DashTone.info : DashTone.success,
          ),
          if (o.signupSource == 'self')
            Text(
              t('orgs.sourceSelf'),
              style: DashType.small.copyWith(
                color: context.madarColors.textSecondary,
              ),
            ),
        ],
      ),
    ),
    DashColumn<Org>(
      id: 'currency',
      label: t('orgs.currency'),
      text: (o) => o.currencyCode,
      minWidth: 96,
      cell: (context, o) => DashBadge(o.currencyCode, mono: true),
    ),
    if (tax)
      DashColumn<Org>(
        id: 'tax',
        label: t('orgs.taxRate'),
        text: (o) => jsNumber(o.taxRate),
        numeric: true,
        minWidth: 104,
        cell: (context, o) => Text(
          dashFigure(formatRate(o.taxRate)),
          textDirection: TextDirection.ltr,
        ),
      ),
    DashColumn<Org>(
      id: 'branding',
      label: t('orgs.customBranding'),
      searchable: false,
      minWidth: 130,
      cell: (context, o) => o.customBranding
          ? DashStatusPill(label: t('common.on'), tone: DashTone.info)
          : Text(
              t('common.off'),
              style: DashType.small.copyWith(
                color: context.madarColors.textSecondary,
              ),
            ),
    ),
    DashColumn<Org>(
      id: 'status',
      label: t('common.status'),
      searchable: false,
      // Fits the "Inactive" pill whole.
      minWidth: 116,
      cell: (context, o) => o.isActive
          ? DashStatusPill(label: t('common.active'), tone: DashTone.success)
          : DashStatusPill(label: t('common.inactive')),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    // The export's logo, in hand before the press.
    ref.watch(publicBrandProvider);
    String? param(String name, List<String> known) {
      final v = context.queryParam(name);
      return known.contains(v) ? v : null;
    }

    final plan = param('plan', const ['free', 'paid']);
    final source = param('source', const ['self', 'admin']);
    final list = ref.watch(orgsListProvider((plan: plan, source: source)));
    final orgs = list.value ?? const <Org>[];
    // The editor's row may be one the filters hide.
    final edit = context.queryParam('edit');
    final everyone = edit == null ? null : ref.watch(orgsProvider).value;
    final needle = _query.trim().toLowerCase();
    final shown = [
      for (final o in orgs)
        if (needle.isEmpty ||
            [
              o.name,
              o.slug,
              o.currencyCode,
            ].any((s) => s?.toLowerCase().contains(needle) ?? false))
          o,
    ];

    return DashPageScope(
      branch: false,
      dates: false,
      child: QueryOverlay(
        param: 'edit',
        enabled: edit == 'new' || (everyone?.any((o) => o.id == edit) ?? false),
        open: _edit,
        child: DashListPage(
          title: t('orgs.title'),
          description: t('orgs.subtitle'),
          exportButton: DashExportButton(
            onExport: (_) => _export(orgs),
            loading: _exporting,
            enabled: orgs.isNotEmpty,
            rowCount: orgs.length,
          ),
          primary: DashButton(
            key: const ValueKey('orgs-new'),
            label: t('orgs.new'),
            icon: 'plus',
            onPressed: () => _openEditor('new'),
            onIntent: () => _warmEditor(wizard: true),
          ),
          search: DashSearch(
            value: _query,
            debounce: null,
            placeholder: t('common.search'),
            onChange: (v) => setState(() => _query = v),
          ),
          filters: [
            DashFilterSelect<String>(
              key: const ValueKey('orgs-plan'),
              label: t('orgs.plan'),
              allLabel: t('orgs.anyPlan'),
              value: plan,
              options: [
                for (final p in const ['free', 'paid'])
                  DashOption(value: p, label: t('plan.$p')),
              ],
              onChanged: (v) => context.setQueryParams({'plan': v}),
            ),
            DashFilterSelect<String>(
              key: const ValueKey('orgs-source'),
              label: t('orgs.source'),
              allLabel: t('orgs.anySource'),
              value: source,
              options: [
                DashOption(value: 'self', label: t('orgs.sourceSelf')),
                DashOption(value: 'admin', label: t('orgs.sourceAdmin')),
              ],
              onChanged: (v) => context.setQueryParams({'source': v}),
            ),
            if (plan != null || source != null)
              DashButton(
                key: const ValueKey('orgs-clear'),
                label: t('common.clear'),
                icon: 'x',
                variant: DashButtonVariant.ghost,
                size: DashButtonSize.compact,
                onPressed: () => context.setQueryParams(const {
                  'plan': null,
                  'source': null,
                }),
              ),
          ],
          child: DashDataTable<Org>(
            key: const ValueKey('orgs-table'),
            columns: _columns(
              t,
              tax:
                  DashBreakpoints.isPhone(context) ||
                  MediaQuery.sizeOf(context).width >= DashBreakpoints.xl,
            ),
            rows: shown,
            rowKey: (o) => o.id,
            loading: list.awaitingFirst,
            errorMessage: list.failedFirst
                ? orgErrorWords(list.error, t)
                : null,
            retrying: list.isLoading,
            onRetry: () => ref
              ..invalidate(orgsProvider)
              ..invalidate(orgsListProvider),
            onRowTap: (o) => _openEditor(o.id),
            onRowIntent: (o) {
              _warmEditor();
              if (o.plan == 'free') ref.warm(orgPlanStateProvider(o.id));
            },
            rowSemanticLabel: (o) => o.name,
            rowActions: (context, o) => DashRowMenu(
              name: o.name,
              acts: [
                DashAct(
                  label: t('common.edit'),
                  icon: 'pencil',
                  run: () => _openEditor(o.id),
                ),
                DashAct(
                  label: t('common.delete'),
                  icon: 'trash-2',
                  danger: true,
                  run: () => _delete(o),
                ),
              ],
            ),
            empty: needle.isEmpty
                ? DashEmptyState(icon: 'building-2', title: t('orgs.empty'))
                : null,
          ),
        ),
      ),
    );
  }
}

/// The Name cell (and the phone card's title): the mark, the name in bold,
/// the slug in mono under it.
class _NameCell extends StatelessWidget {
  const _NameCell({required this.org});

  final Org org;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final slug = org.slug;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: Space.md,
      children: [
        OrgLogoTile(name: org.name, logoUrl: org.logoUrl),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              DashDataText(
                org.name,
                maxLines: 1,
                style: DashType.bodyStrong.copyWith(color: c.textPrimary),
              ),
              if (slug != null && slug.isNotEmpty)
                MadarClippedText(
                  slug,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  style: DashType.mono.copyWith(
                    fontSize: DashType.small.fontSize,
                    color: c.textSecondary,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
