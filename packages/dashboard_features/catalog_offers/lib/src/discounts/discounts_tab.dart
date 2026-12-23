/// Offers › Discounts (the web's `features/discounts/discounts-tab.tsx`): the
/// list, its export and the discount dialog (`?edit=<id>|new`).
///
/// - `discounts.create`, `.edit` and `.delete` each open only their own act.
///   Who can't edit reads the state as a pill, never a switch.
/// - The list is the whole of `GET /discounts` in the server's order (by name),
///   searched and paged here; Export writes the ones the filters show.
library;

import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:dashboard_api/dashboard_api.dart'
    show Discount, UpdateDiscountRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../offers/offers_page.dart' show OffersFrame;
import '../offers/offers_tabs.dart';
import '../shared/offers_cache.dart';
import '../shared/offers_format.dart' show translatedName;
import 'discount_dialog.dart';
import 'discounts_data.dart';

class DiscountsTab extends ConsumerStatefulWidget {
  const DiscountsTab({required this.frame, this.edit, super.key});

  final OffersFrame frame;

  /// The `edit` search param: a discount id, `new`, or null.
  final String? edit;

  @override
  ConsumerState<DiscountsTab> createState() => _DiscountsTabState();
}

class _DiscountsTabState extends ConsumerState<DiscountsTab>
    with DashRememberedState {
  String _query = '';
  OfferStatus _status = OfferStatus.all;
  int _page = 0;

  // ── memory: the search and the page come back with the page (the
  // `?edit` dialog does not: it is not a filter), `DashRememberedState`. ──

  @override
  String get memoryKey => offersMemoryKey(OfferTab.discounts);

  @override
  Map<String, Object?> get rememberedValues => {
    'query': _query,
    'status': _status.name,
    'page': _page,
  };

  @override
  void restoreRemembered(DashMemo m) {
    _query = m.getOr('query', '');
    _status = m.enumOr('status', OfferStatus.values, OfferStatus.all);
    _page = m.getOr('page', 0);
  }

  String? _rowsSeen;

  /// Discounts whose status toggle is on its way.
  final Set<String> _toggling = {};
  bool _exporting = false;

  /// The dialog `?edit` opened is up, and for which value.
  String? _dialogFor;
  ValueNotifier<bool>? _dialogOpen;

  /// The `?edit` value whose dialog just closed: not opened again while the
  /// URL still carries it (its removal is on its way).
  String? _closedFor;

  @override
  void dispose() {
    _dialogOpen?.dispose();
    super.dispose();
  }

  // ── The URL ──────────────────────────────────────────────────────────────

  /// `usePageSearch().update`: [edit] set (or removed, when null) on the
  /// current location, in place.
  void _setEdit(String? edit) {
    final current = GoRouterState.of(context).uri;
    final q = Map<String, String>.of(current.queryParameters);
    if (edit == null) {
      q.remove('edit');
    } else {
      q['edit'] = edit;
    }
    GoRouter.of(context).go(
      Uri(path: current.path, queryParameters: q.isEmpty ? null : q).toString(),
    );
  }

  /// Opens (or closes) the dialog `?edit` names (`dlgOpen = edit === "new"
  /// || !!editing`): `new` for who may create, an id for who may edit once the list holds it.
  void _syncDialog(String orgId, String? edit, List<Discount>? discounts) {
    final authz = ref.read(authzProvider);
    if (edit != _closedFor) _closedFor = null;
    final open = _dialogFor;
    if (open != null) {
      final stillListed =
          open == 'new' ||
          discounts == null ||
          discounts.any((d) => d.id == open);
      if (edit != open || !stillListed) {
        final signal = _dialogOpen;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (signal != null && identical(signal, _dialogOpen)) {
            signal.value = false;
          }
        });
      }
      return;
    }
    if (edit == null || edit == _closedFor) return;
    final Discount? discount;
    if (edit == 'new') {
      if (!authz.can(Cap.discountsCreate)) return;
      discount = null;
    } else {
      if (!authz.can(Cap.discountsEdit)) return;
      discount = discounts?.firstWhereOrNull((d) => d.id == edit);
      if (discount == null) return;
    }
    _dialogFor = edit;
    _dialogOpen?.dispose();
    final signal = _dialogOpen = ValueNotifier(true);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await showDiscountDialog(
        context,
        orgId: orgId,
        discount: discount,
        toast: _toast,
        open: signal,
      );
      if (!mounted) return;
      _dialogFor = null;
      _closedFor = edit;
      if (GoRouterState.of(context).uri.queryParameters['edit'] != null) {
        _setEdit(null);
      }
    });
  }

  void _toast(DashToastKind kind, String message) {
    if (!mounted) return;
    DashToast.show(context, message, kind: kind);
  }

  String _name(Discount d) =>
      translatedName(d.name, d.nameTranslations, ref.read(localeProvider));

  // ── Actions ──────────────────────────────────────────────────────────────

  /// OFFR-DSC-013: flips `is_active` at once; no confirm, no success toast.
  Future<void> _toggle(Discount d) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).discounts;
    final bus = ref.read(realtimeBusProvider);
    setState(() => _toggling.add(d.id));
    try {
      await api.updateDiscount(
        id: d.id,
        body: UpdateDiscountRequest(isActive: !d.isActive),
      );
      bus.invalidate(const [OffersPaths.discounts]);
    } on Object catch (e) {
      _toast(DashToastKind.error, discountErrorText(e, t));
    } finally {
      if (mounted) setState(() => _toggling.remove(d.id));
    }
  }

  /// OFFR-DSC-016/017: confirm, delete, refresh, toast.
  Future<void> _remove(Discount d) async {
    final t = ref.read(tProvider);
    final ok = await showDashConfirm(
      context,
      title: t('common.confirmDelete', args: {'name': _name(d)}),
      description: t('discounts.deleteConsequence'),
      confirmLabel: t('common.delete'),
      destructive: true,
    );
    if (!ok || !mounted) return;
    // Captured first: the list refreshes even if the page closes mid-delete.
    final bus = ref.read(realtimeBusProvider);
    try {
      await ref.read(apiProvider).discounts.deleteDiscount(id: d.id);
      bus.invalidate(const [OffersPaths.discounts]);
      _toast(DashToastKind.success, t('discounts.deletedToast'));
    } on Object catch (e) {
      _toast(DashToastKind.error, discountErrorText(e, t));
    }
  }

  /// The discounts the filters show, in list order.
  Future<void> _export(List<Discount> discounts) async {
    final t = ref.read(tProvider);
    String type(Discount d) => d.dtype == DiscountType.percentage
        ? t('discounts.percentage')
        : t('discounts.fixed');
    setState(() => _exporting = true);
    final toast = DashToast.loading(context, t('excel.generating'));
    ExportOutcome outcome;
    try {
      final brand = await ref.read(publicBrandProvider.future);
      // `useExportLogo`: the shop's own on the branding tier; blank = Madar's.
      final url = brand?.logoUrl?.trim() ?? '';
      final logo = brand != null && brand.customBranding && url.isNotEmpty
          ? url
          : null;
      outcome = await ref
          .read(exporterProvider)
          .exportFile(
            ExcelConfig(
              filename: 'Madar-Discounts',
              logoUrl: logo,
              sheets: [
                ExcelSheet<Discount>(
                  name: t('discounts.title'),
                  title: t('discounts.title'),
                  rows: discounts,
                  columns: [
                    ExcelColumn<Discount>(
                      header: t('discounts.discountName'),
                      accessor: _name,
                      type: ExcelColumnType.text,
                      width: 28,
                    ),
                    ExcelColumn<Discount>(
                      header: t('common.type'),
                      accessor: type,
                      type: ExcelColumnType.text,
                      width: 16,
                    ),
                    ExcelColumn<Discount>(
                      header: t('discounts.value'),
                      accessor: discountExportValue,
                      type: ExcelColumnType.number,
                      width: 14,
                    ),
                    ExcelColumn<Discount>(
                      header: t('common.status'),
                      accessor: (d) => d.isActive
                          ? t('common.active')
                          : t('common.inactive'),
                      type: ExcelColumnType.text,
                      width: 12,
                    ),
                  ],
                ),
              ],
            ),
          );
    } on Object catch (e) {
      outcome = ExportFailed(e);
    }
    toast.update(
      outcome is ExportDone ? DashToastKind.success : DashToastKind.error,
      outcome.message(t),
    );
    if (mounted) setState(() => _exporting = false);
  }

  // ── The table ────────────────────────────────────────────────────────────

  List<DashColumn<Discount>> _columns(
    Translator t,
    DashFormat f, {
    required bool canEdit,
  }) => [
    DashColumn<Discount>(
      id: 'name',
      label: t('discounts.discountName'),
      // The search reads the raw English name (OFFR-DSC-041).
      text: (d) => d.name,
      cell: (context, d) => _DiscountName(discount: d, name: _name(d)),
      phone: DashPhoneRole.title,
      hideable: false,
      flex: 3,
      minWidth: 220,
    ),
    DashColumn<Discount>(
      id: 'dtype',
      label: t('common.type'),
      text: (d) => d.dtype,
      cell: (context, d) => DashBadge(
        d.dtype == DiscountType.percentage
            ? t('discounts.percentage')
            : t('discounts.fixed'),
        outline: true,
      ),
      hideable: false,
      flex: 2,
      minWidth: 140,
    ),
    DashColumn<Discount>(
      id: 'value',
      label: t('discounts.value'),
      text: (d) => '${d.value}',
      cell: (context, d) => MadarClippedText(
        discountValueLabel(d, f),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: DashType.monoMedium.copyWith(
          color: context.madarColors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
      ),
      numeric: true,
      flex: 2,
      minWidth: 120,
    ),
    DashColumn<Discount>(
      id: 'status',
      label: t('common.status'),
      text: (d) => t(d.isActive ? 'common.active' : 'common.inactive'),
      // One sign of the state: the switch, or the pill for who can't move it.
      cell: (context, d) => canEdit
          ? DashSwitch(
              value: d.isActive,
              enabled: !_toggling.contains(d.id),
              semanticLabel: t('discounts.onOff', args: {'name': _name(d)}),
              onChanged: (_) => _toggle(d),
            )
          : DashStatusPill(
              label: t(d.isActive ? 'common.active' : 'common.inactive'),
              tone: d.isActive ? DashTone.success : DashTone.neutral,
            ),
      hideable: false,
      searchable: false,
      flex: 2,
      minWidth: 120,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final orgId = ref.watch(orgIdProvider);
    final frame = widget.frame;
    if (orgId == null) {
      return DashListPage(
        title: frame.title,
        description: frame.description,
        tabs: frame.tabs,
        child: DashEmptyState(icon: 'tag', title: t('discounts.pickOrg')),
      );
    }
    final authz = ref.watch(authzProvider);
    final canCreate = authz.can(Cap.discountsCreate);
    final canEdit = authz.can(Cap.discountsEdit);
    final canDelete = authz.can(Cap.discountsDelete);

    final q = ref.watch(discountsProvider(orgId));
    void warmList() => ref.warm(discountsProvider(orgId));
    final discounts = q.value ?? const <Discount>[];
    // The skeleton through the automatic retries; a failed refetch replaces
    // the rows it had (OFFR-ALL-012), staying while Retry runs.
    final loading = q.awaitingFirst;
    final error = q.hasError && !q.retrying ? q.error : null;

    // Any change of the rows puts the table back on page 1.
    final seen = jsonEncode([for (final d in discounts) d.toJson()]);
    if (_rowsSeen != null && seen != _rowsSeen) _page = 0;
    _rowsSeen = seen;
    final matching = [
      for (final d in discounts)
        if (matchesOffer(
          name: d.name,
          translations: d.nameTranslations,
          isActive: d.isActive,
          query: _query,
          status: _status,
        ))
          d,
    ];
    final (rows: shown, pageIndex: page) = DashPaging.slice(
      matching,
      pageIndex: _page,
      size: ref.watch(pageSizeProvider),
    );

    _syncDialog(orgId, widget.edit, q.hasValue ? discounts : null);

    final filtered = _query.trim().isNotEmpty || _status != OfferStatus.all;
    Widget newDiscount() => DashButton(
      label: t('discounts.new'),
      icon: 'plus',
      onPressed: () => _setEdit('new'),
    );

    return DashListPage(
      title: frame.title,
      description: frame.description,
      tabs: frame.tabs,
      primary: canCreate ? newDiscount() : null,
      exportButton: DashIntent(
        // The export reads the brand for its header logo.
        onIntent: () => ref.warm(publicBrandProvider),
        child: DashExportButton(
          onExport: (_) => _export(matching),
          loading: _exporting,
          enabled: matching.isNotEmpty,
          rowCount: matching.length,
        ),
      ),
      search: DashSearch(
        value: _query,
        onChange: (v) => setState(() {
          _query = v;
          _page = 0;
        }),
        placeholder: t('discounts.searchPlaceholder'),
      ),
      filters: [
        OfferStatusFilter(
          value: _status,
          onChanged: (v) => setState(() {
            _status = v;
            _page = 0;
          }),
        ),
      ],
      child: DashDataTable<Discount>(
        columns: _columns(t, f, canEdit: canEdit),
        rows: shown,
        rowKey: (d) => d.id,
        loading: loading,
        errorMessage: error == null ? null : discountErrorText(error, t),
        onRetry: () => ref.invalidate(discountsProvider(orgId)),
        retrying: q.isLoading,
        onRowTap: canEdit ? (d) => _setEdit(d.id) : null,
        // The dialog listens to the list: warm it so a stale one refetches now.
        onRowIntent: canEdit ? (_) => warmList() : null,
        rowSemanticLabel: _name,
        rowActions: canDelete
            ? (context, d) => DashRowMenu(
                name: _name(d),
                acts: [
                  if (canEdit)
                    DashAct(
                      label: t('common.edit'),
                      icon: 'pencil',
                      run: () => _setEdit(d.id),
                      onIntent: warmList,
                    ),
                  DashAct(
                    label: t('common.delete'),
                    icon: 'trash-2',
                    danger: true,
                    run: () => _remove(d),
                  ),
                ],
              )
            : null,
        pageIndex: page,
        total: matching.length,
        onPageChanged: (p) => setState(() => _page = p),
        empty: DashEmptyState(
          icon: 'tag',
          title: t(filtered ? 'discounts.emptyFiltered' : 'discounts.empty'),
          description: filtered ? null : t('discounts.emptyHint'),
          action: canCreate && !filtered ? newDiscount() : null,
        ),
      ),
    );
  }
}

/// The name cell: a 32 tile with the type's glyph, then the name (Arabic
/// when the UI is Arabic and one exists).
class _DiscountName extends StatelessWidget {
  const _DiscountName({required this.discount, required this.name});

  final Discount discount;
  final String name;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final phone = DashBreakpoints.isPhone(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: Space.md,
      children: [
        ExcludeSemantics(
          child: Container(
            width: Space.xxl,
            height: Space.xxl,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: c.muted,
              borderRadius: BorderRadius.circular(Radii.sm),
            ),
            child: MadarIcon(
              discount.dtype == DiscountType.percentage
                  ? 'percent'
                  : 'banknote',
              size: IconSize.xs,
              tint: c.textSecondary,
            ),
          ),
        ),
        Flexible(
          child: MadarClippedText(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textDirection: dashTextDirectionOf(name),
            style: (phone ? DashType.sectionTitle : DashType.bodyStrong)
                .copyWith(color: c.textPrimary),
          ),
        ),
      ],
    );
  }
}
