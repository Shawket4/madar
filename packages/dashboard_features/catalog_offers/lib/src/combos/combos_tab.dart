/// Offers › Combos (the web's `features/combos/combos-tab.tsx`): every combo (a
/// menu item of kind `combo`) with what an owner checks at a glance: price,
/// slots, whether it is a fixed bundle, whether it can be sold now, and its
/// default margin with a warning chip when the server has something to say.
///
/// - `menu.items.read` shows the list; somebody who may only read where combos
///   are sold gets that and no list. `menu.combos.edit` adds New combo and the
///   row's menu.
/// - The list is the server's (`GET /combos`); search (300 ms debounce),
///   category and status go to the server and return to page 1. They come back
///   with the page (`DashListMemory`).
library;

import 'dart:math' as math;

import 'package:dashboard_api/dashboard_api.dart' show Category, ComboSummary;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../offers/offers_page.dart' show OffersFrame;
import '../offers/offers_tabs.dart';
import '../offers/sold_on.dart';
import '../shared/menu_options.dart';
import '../shared/offers_cache.dart';
import '../shared/offers_format.dart';
import 'combos_providers.dart';

/// The combo's thumbnail tile (`size-10`).
const double _thumb = Space.xxl + Space.sm;

/// The Category select's floor (`min-w-40`).
const double _categorySelect = Space.xxl * 5;

/// A combo's page.
String comboLocation(String id) => '/offers/combos/$id';

class CombosTab extends ConsumerWidget {
  const CombosTab({required this.frame, super.key});

  final OffersFrame frame;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canList = ref.watch(
      authzProvider.select((a) => a.can(Cap.menuItemsRead)),
    );
    return canList
        ? _CombosList(frame: frame)
        : DashListPage(
            title: frame.title,
            description: frame.description,
            tabs: frame.tabs,
            child: const SoldOnPanel(),
          );
  }
}

class _CombosList extends ConsumerStatefulWidget {
  const _CombosList({required this.frame});

  final OffersFrame frame;

  @override
  ConsumerState<_CombosList> createState() => _CombosListState();
}

class _CombosListState extends ConsumerState<_CombosList>
    with DashRememberedState {
  // ── memory: search, category, status and page come back with the page
  // (from a combo's editor, anywhere), `DashRememberedState`. ──

  @override
  String get memoryKey => offersMemoryKey(OfferTab.combos);

  @override
  Map<String, Object?> get rememberedValues => {
    'q': _q,
    'category': _category,
    'status': _status.name,
    'page': _page,
  };

  @override
  void restoreRemembered(DashMemo m) {
    _q = m.getOr('q', '');
    _category = m.string('category');
    _status = m.enumOr('status', OfferStatus.values, OfferStatus.all);
    _page = m.getOr('page', 0);
  }

  /// The debounced search (trimmed; empty = none).
  String _q = '';
  String? _category;
  OfferStatus _status = OfferStatus.all;

  /// 0-based.
  int _page = 0;

  bool get _filtered =>
      _q.isNotEmpty || _category != null || _status != OfferStatus.all;

  CombosQuery get _key => (
    q: _q.isEmpty ? null : _q,
    categoryId: _category,
    isActive: _status.isActive,
    page: _page + 1,
  );

  /// Any change of the search, the category or the status returns to page 1.
  void _filter(void Function() change) => setState(() {
    change();
    _page = 0;
  });

  void _open(String id) {
    // Its Back returns here, with this page's filters (`DashListMemory`).
    ref.dashOpenedFrom(context, comboLocation(id));
    context.go(comboLocation(id));
  }

  Future<void> _remove(ComboSummary c) async {
    final t = ref.read(tProvider);
    final name = translatedName(
      c.name,
      c.nameTranslations,
      ref.read(localeProvider),
    );
    final ok = await dashConfirm(
      context,
      title: t('combos.deleteTitle', args: {'name': name}),
      text: t('combos.deleteBody'),
      verb: t('common.delete'),
      danger: true,
    );
    if (!ok || !mounted) return;
    final api = ref.read(apiProvider);
    final bus = ref.read(realtimeBusProvider);
    try {
      // A combo is a menu item: it is deleted through the item endpoint.
      await api.menu.deleteMenuItem(id: c.id);
      if (mounted) DashToast.success(context, t('combos.deleted'));
      bus.invalidate(combosInvalidationPrefixes);
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final lang = ref.watch(localeProvider);
    final orgId = ref.watch(orgIdProvider);
    final canEdit = ref.watch(
      authzProvider.select((a) => a.canEverywhere(Cap.menuCombosEdit)),
    );
    // A combo is deleted as a menu item.
    final canDelete =
        canEdit &&
        ref.watch(
          authzProvider.select((a) => a.canEverywhere(Cap.menuItemsDelete)),
        );

    final catsQ = orgId == null ? null : ref.watch(offersCategoriesProvider);
    // A remembered category that is gone is dropped once the list says so.
    if (catsQ != null &&
        catsQ.hasValue &&
        dashStale(_category, catsQ.value!.map((c) => c.id))) {
      _category = null;
      _page = 0;
      rememberNow();
    }
    // Asked only with an org in scope (the page itself needs the right).
    final key = _key;
    final list = orgId == null ? null : ref.watch(combosListProvider(key));
    final cats = catsQ?.value ?? const <Category>[];
    final names = {
      for (final c in cats)
        c.id: translatedName(c.name, c.nameTranslations, lang),
    };
    String categoryName(String? id) => id == null ? '—' : (names[id] ?? '—');

    final page = list?.value;
    // A skeleton only while there is nothing to show (the automatic retries
    // included); a failure (kept while its Retry runs) replaces the rows it
    // had (OFFR-ALL-012).
    final error = list != null && list.hasError && !list.retrying
        ? list.error
        : null;
    // A delete that empties the last page steps back to the new last page
    // (OFFR-CMB-036); meanwhile it reads as loading, never as empty.
    final steppingBack =
        page != null &&
        !list!.isLoading &&
        error == null &&
        page.data.isEmpty &&
        page.total > 0 &&
        _page > 0;
    if (steppingBack) {
      final last = math.max(0, page.totalPages - 1);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _page > last) setState(() => _page = last);
      });
    }
    final loading = steppingBack || (list?.awaitingFirst ?? false);

    // The page a filter option or the pager would show, with the rest kept.
    void warmList({String? category, bool? active, int page = 1}) => ref.warm(
      combosListProvider((
        q: key.q,
        categoryId: category,
        isActive: active,
        page: page,
      )),
    );

    Widget newCombo() => DashButton(
      label: t('combos.new'),
      icon: 'plus',
      onPressed: () => _open('new'),
      to: comboLocation('new'),
    );

    final frame = widget.frame;
    return DashListPage(
      title: frame.title,
      description: frame.description,
      tabs: frame.tabs,
      primary: canEdit ? newCombo() : null,
      search: DashSearch(
        value: _q,
        onChange: (v) => _filter(() => _q = v.trim()),
        placeholder: t('combos.searchPlaceholder'),
      ),
      filters: [
        OfferStatusFilter(
          value: _status,
          onChanged: (v) => _filter(() => _status = v),
        ),
        DashFilterSelect<String>(
          label: t('combos.col.category'),
          allLabel: t('combos.allCategories'),
          options: [
            for (final c in cats)
              DashOption(value: c.id, label: names[c.id] ?? c.name),
          ],
          value: _category,
          onChanged: (v) => _filter(() => _category = v),
          onOptionIntent: (v) =>
              warmList(category: v, active: _status.isActive),
          minWidth: _categorySelect,
        ),
      ],
      figures: const SoldOnPanel(),
      child: DashDataTable<ComboSummary>(
        columns: _columns(t, f, categoryName),
        rows: error == null ? page?.data ?? const [] : const [],
        rowKey: (c) => c.id,
        loading: loading,
        errorMessage: error == null ? null : errorMessage(error, t),
        onRetry: () => ref.invalidate(combosListProvider(key)),
        retrying: list?.isLoading ?? false,
        onRowTap: (c) => _open(c.id),
        rowTo: (c) => comboLocation(c.id),
        rowSemanticLabel: (c) => c.name,
        rowActions: canEdit || canDelete
            ? (context, c) => DashRowMenu(
                name: translatedName(c.name, c.nameTranslations, lang),
                acts: [
                  DashAct(
                    label: t('common.open'),
                    icon: 'pencil',
                    run: () => _open(c.id),
                  ),
                  if (canDelete)
                    DashAct(
                      label: t('common.delete'),
                      icon: 'trash-2',
                      danger: true,
                      run: () => _remove(c),
                    ),
                ],
              )
            : null,
        pageIndex: _page,
        total: steppingBack ? null : page?.total,
        onPageChanged: (p) => setState(() => _page = p),
        onPageIntent: (p) => warmList(
          category: _category,
          active: _status.isActive,
          page: p + 1,
        ),
        empty: DashEmptyState(
          icon: 'utensils-crossed',
          title: t(_filtered ? 'combos.emptyFiltered' : 'combos.empty'),
          description: _filtered ? null : t('combos.emptyHint'),
          action: canEdit && !_filtered ? newCombo() : null,
        ),
      ),
    );
  }

  static List<DashColumn<ComboSummary>> _columns(
    Translator t,
    DashFormat f,
    String Function(String? id) categoryName,
  ) => [
    DashColumn<ComboSummary>(
      id: 'name',
      label: t('combos.col.name'),
      text: (c) => c.name,
      cell: (context, c) => ComboNameCell(combo: c),
      phone: DashPhoneRole.title,
      hideable: false,
      flex: 5,
      minWidth: 300,
    ),
    DashColumn<ComboSummary>(
      id: 'category',
      label: t('combos.col.category'),
      text: (c) => categoryName(c.categoryId),
      cell: (context, c) => MadarClippedText(
        categoryName(c.categoryId),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textDirection: dashTextDirectionOf(categoryName(c.categoryId)),
        style: DashType.body.copyWith(color: context.madarColors.textSecondary),
      ),
      flex: 2,
      minWidth: 140,
    ),
    DashColumn<ComboSummary>(
      id: 'price',
      label: t('combos.col.price'),
      numeric: true,
      text: (c) => f.fmtMoney(c.price),
      figure: (c) => f.fmtMoney(c.price),
      cell: (context, c) => Text(
        dashFigure(f.fmtMoney(c.price)),
        maxLines: 1,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      flex: 2,
      minWidth: 130,
    ),
    DashColumn<ComboSummary>(
      id: 'slots',
      label: t('combos.col.slots'),
      numeric: true,
      text: (c) => '${c.slotCount}',
      flex: 1,
      minWidth: 80,
    ),
    DashColumn<ComboSummary>(
      id: 'margin',
      label: t('combos.col.margin'),
      numeric: true,
      text: (c) => fmtRate(f, c.marginDefault),
      cell: (context, c) => Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: Space.xs + DashMetrics.hair,
        runSpacing: Space.xs,
        children: [
          if (c.warningCount > 0)
            DashStatusPill(
              label: t('combos.warningCount', count: c.warningCount),
              tone: DashTone.warning,
              icon: 'alert-triangle',
              small: true,
            ),
          Text(dashFigure(fmtRate(f, c.marginDefault))),
        ],
      ),
      flex: 3,
      minWidth: 180,
    ),
    DashColumn<ComboSummary>(
      id: 'status',
      label: t('combos.col.status'),
      text: (c) => _statusWord(t, c).$1,
      cell: (context, c) {
        final (label, tone) = _statusWord(t, c);
        return DashStatusPill(label: label, tone: tone);
      },
      flex: 2,
      minWidth: 170,
    ),
  ];
}

/// Inactive; else on sale now or not (outside its windows, nothing to sell).
(String, DashTone) _statusWord(Translator t, ComboSummary c) {
  if (!c.isActive) return (t('common.inactive'), DashTone.neutral);
  return c.availableNow
      ? (t('combos.availableNow'), DashTone.success)
      : (t('combos.notNow'), DashTone.accent);
}

/// The "Combo" cell (and the phone card's title): the thumbnail, the English
/// name (never translated) with "Fixed" for a fixed bundle, and the Arabic
/// name right to left under it when there is one.
class ComboNameCell extends ConsumerWidget {
  const ComboNameCell({required this.combo, super.key});

  final ComboSummary combo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final ar = arabicOf(combo.nameTranslations);
    // The name reads in its own direction (an English name stays left to
    // right, its "…" following the text in Arabic too).
    final name = MadarClippedText(
      combo.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textDirection: dashTextDirectionOf(combo.name) ?? TextDirection.ltr,
      style: DashType.bodyStrong.copyWith(color: c.textPrimary),
    );
    final badge = combo.isFixed ? DashBadge(t('combos.fixed')) : null;
    // A phone card lets "Fixed" drop under a long name (the web's
    // `flex-wrap`); a table row keeps one line. The gap is padding, not
    // `spacing`, so IntrinsicWidth measures it.
    final line = DashBreakpoints.isPhone(context)
        ? Wrap(
            runSpacing: DashMetrics.hair,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              name,
              if (badge != null)
                Padding(
                  padding: const EdgeInsetsDirectional.only(
                    start: Space.xs + DashMetrics.hair,
                  ),
                  child: badge,
                ),
            ],
          )
        : Row(
            spacing: Space.xs + DashMetrics.hair,
            children: [
              Flexible(child: name),
              ?badge,
            ],
          );
    return Row(
      spacing: Space.md,
      children: [
        ComboThumb(url: combo.imageUrl),
        Flexible(
          child: IntrinsicWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                line,
                if (ar != null)
                  DashDataText(
                    ar,
                    maxLines: 1,
                    style: DashType.small.copyWith(color: c.textSecondary),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// The 40 tile: the combo's image, or a muted fork-and-knife.
class ComboThumb extends StatelessWidget {
  const ComboThumb({required this.url, super.key});

  final String? url;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final glyph = Center(
      child: DashIcon(
        'utensils-crossed',
        size: IconSize.sm,
        color: c.textSecondary,
      ),
    );
    return Container(
      width: _thumb,
      height: _thumb,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.muted,
        borderRadius: BorderRadius.circular(Radii.control),
      ),
      child: url == null || url!.isEmpty
          ? glyph
          : Image.network(
              url!,
              fit: BoxFit.cover,
              cacheWidth: dashThumbDecodeWidth(context, _thumb),
              errorBuilder: (_, _, _) => glyph,
            ),
    );
  }
}
