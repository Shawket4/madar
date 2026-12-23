/// Offers › Deals (the web's `features/deals/deals-tab.tsx`): mix and match
/// ("any 2 bites for 90") and buy X get Y ("buy 2 coffees, get a cookie"). A
/// deal is its own small rule over the cart, not a menu item. A row opens its
/// page.
///
/// - The tab needs `menu.items.read`; `menu.deals.edit` adds New deal and the
///   row's menu.
/// - The list is the whole of `GET /deals`, by `sort` then name, searched and
///   paged here; a change of the rows puts it back on page 1.
library;

import 'dart:convert';

import 'package:dashboard_api/dashboard_api.dart' show DealRule;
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
import 'deal_page.dart' show dealLocation;
import 'deals_data.dart';
import 'deals_format.dart';

class DealsTab extends ConsumerStatefulWidget {
  const DealsTab({required this.frame, super.key});

  final OffersFrame frame;

  @override
  ConsumerState<DealsTab> createState() => _DealsTabState();
}

class _DealsTabState extends ConsumerState<DealsTab> with DashRememberedState {
  String _q = '';
  OfferStatus _status = OfferStatus.all;
  int _page = 0;
  String? _rowsSeen;

  bool get _filtered => _q.trim().isNotEmpty || _status != OfferStatus.all;

  @override
  String get memoryKey => offersMemoryKey(OfferTab.deals);

  @override
  Map<String, Object?> get rememberedValues => {
    'q': _q,
    'status': _status.name,
    'page': _page,
  };

  @override
  void restoreRemembered(DashMemo m) {
    _q = m.getOr('q', '');
    _status = m.enumOr('status', OfferStatus.values, OfferStatus.all);
    _page = m.getOr('page', 0);
  }

  void _filter(void Function() change) => setState(() {
    change();
    _page = 0;
  });

  void _open(String id) {
    // Its Back returns here, with this list's filters (`DashListMemory`).
    ref.dashOpenedFrom(context, dealLocation(id));
    context.go(dealLocation(id));
  }

  void _toast(DashToastKind kind, String message) {
    if (!mounted) return;
    DashToast.show(context, message, kind: kind);
  }

  // ── Delete ───────────────────────────────────────────────────────────────

  Future<void> _remove(DealRule d) async {
    final t = ref.read(tProvider);
    final name = translatedName(
      d.name,
      d.nameTranslations,
      ref.read(localeProvider),
    );
    final ok = await showDashConfirm(
      context,
      title: t('deals.deleteTitle', args: {'name': name}),
      description: t('deals.deleteBody'),
      confirmLabel: t('common.delete'),
      destructive: true,
    );
    if (!ok || !mounted) return;
    // Captured first: the refresh happens even if the page is gone by then.
    final api = ref.read(apiProvider).menu;
    final bus = ref.read(realtimeBusProvider);
    try {
      await api.deleteDeal(id: d.id);
      bus.invalidate(combosInvalidationPrefixes);
      _toast(DashToastKind.success, t('deals.deleted'));
    } on Object catch (e) {
      _toast(DashToastKind.error, dealErrorText(e, t));
    }
  }

  // ── The table ────────────────────────────────────────────────────────────

  List<DashColumn<DealRule>> _columns(
    Translator t,
    DashFormat f,
    MenuOptions menu,
  ) {
    String rule(DealRule d) => dealRuleText(
      t,
      f,
      kind: d.kind,
      qty: d.qty,
      price: d.price,
      getQty: d.getQty,
      getPercent: d.getPercent,
    );
    String pool(DealRule d) {
      final counts = poolText(t, d.pool, menu);
      return d.rewardPool.isEmpty
          ? counts
          : '$counts → ${poolText(t, d.rewardPool, menu)}';
    }

    String when(DealRule d) {
      final w = d.windows;
      if (w.isEmpty) return t('combos.windows.always');
      if (w.length == 1) {
        return windowSummary(t, w.single, branchName: menu.branchName);
      }
      return t('deals.windowsCount', count: w.length);
    }

    // "Counts" is clamped to two lines (`line-clamp-2`); "When" is not.
    Widget muted(
      BuildContext context,
      String text, {
      int? maxLines = 2,
    }) => MadarClippedText(
      text,
      maxLines: maxLines,
      overflow: maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
      style: DashType.body.copyWith(color: context.madarColors.textSecondary),
    );

    return [
      DashColumn<DealRule>(
        id: 'name',
        label: t('deals.col.name'),
        text: (d) => d.name,
        cell: (context, d) => _DealName(deal: d),
        phone: DashPhoneRole.title,
        hideable: false,
        flex: 3,
        minWidth: 200,
      ),
      DashColumn<DealRule>(
        id: 'rule',
        label: t('deals.col.rule'),
        text: rule,
        // Not clamped, as on the web.
        cell: (context, d) => Text(
          rule(d),
          style: DashType.body.copyWith(color: context.madarColors.textPrimary),
        ),
        flex: 3,
        minWidth: 180,
      ),
      DashColumn<DealRule>(
        id: 'pool',
        label: t('deals.col.pool'),
        text: pool,
        cell: (context, d) => muted(context, pool(d)),
        flex: 3,
        minWidth: 180,
      ),
      DashColumn<DealRule>(
        id: 'when',
        label: t('deals.col.when'),
        text: when,
        cell: (context, d) => muted(context, when(d), maxLines: null),
        flex: 3,
        minWidth: 180,
      ),
      DashColumn<DealRule>(
        id: 'status',
        label: t('combos.col.status'),
        text: (d) => t(d.isActive ? 'common.active' : 'common.inactive'),
        cell: (context, d) => _DealStatus(deal: d),
        flex: 3,
        minWidth: 170,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.menuDealsEdit)),
    );
    final q = ref.watch(dealsProvider);
    final menu = ref.watch(menuOptionsProvider);

    final lang = ref.watch(localeProvider);
    final deals = [
      for (final d in sortedDeals(q.value ?? const []))
        if (matchesOffer(
          name: d.name,
          translations: d.nameTranslations,
          isActive: d.isActive,
          query: _q,
          status: _status,
        ))
          d,
    ];
    // The skeleton until the first answer (its automatic retry included);
    // the error once the retries are spent, staying while Retry runs. A
    // failed refetch replaces the rows it had too (OFFR-ALL-012), so the
    // error is `failedFirst` widened to a read that had rows.
    final loading = q.awaitingFirst;
    final error = q.hasError && !q.retrying ? q.error : null;

    // Any change of the rows puts the table back on page 1.
    final seen = jsonEncode([
      for (final d in q.value ?? const <DealRule>[]) d.toJson(),
    ]);
    if (_rowsSeen != null && seen != _rowsSeen) _page = 0;
    _rowsSeen = seen;
    final (rows: shown, pageIndex: page) = DashPaging.slice(
      deals,
      pageIndex: _page,
      size: ref.watch(pageSizeProvider),
    );

    Widget newDeal() => DashButton(
      label: t('deals.new'),
      icon: 'plus',
      onPressed: () => _open('new'),
      to: dealLocation('new'),
    );

    final frame = widget.frame;
    return DashListPage(
      title: frame.title,
      description: frame.description,
      tabs: frame.tabs,
      primary: canEdit ? newDeal() : null,
      search: DashSearch(
        value: _q,
        onChange: (v) => _filter(() => _q = v),
        placeholder: t('deals.searchPlaceholder'),
      ),
      filters: [
        OfferStatusFilter(
          value: _status,
          onChanged: (v) => _filter(() => _status = v),
        ),
      ],
      figures: const SoldOnPanel(),
      child: DashDataTable<DealRule>(
        columns: _columns(t, f, menu),
        rows: shown,
        rowKey: (d) => d.id,
        loading: loading,
        errorMessage: error == null ? null : errorMessage(error, t),
        onRetry: () => ref.invalidate(dealsProvider),
        onRowTap: (d) => _open(d.id),
        rowTo: (d) => dealLocation(d.id),
        rowSemanticLabel: (d) => d.name,
        rowActions: canEdit
            ? (context, d) => DashRowMenu(
                name: translatedName(d.name, d.nameTranslations, lang),
                acts: [
                  DashAct(
                    label: t('common.open'),
                    icon: 'pencil',
                    run: () => _open(d.id),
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
        total: deals.length,
        onPageChanged: (p) => setState(() => _page = p),
        empty: DashEmptyState(
          icon: 'badge-percent',
          title: t(_filtered ? 'deals.emptyFiltered' : 'deals.empty'),
          description: _filtered ? null : t('deals.emptyHint'),
          action: canEdit && !_filtered ? newDeal() : null,
        ),
      ),
    );
  }
}

/// The "Deal" cell: the English name, and the Arabic one right to left
/// under it when there is one (neither is translated: both are shown).
class _DealName extends StatelessWidget {
  const _DealName({required this.deal});

  final DealRule deal;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final ar = arabicOf(deal.nameTranslations);
    final phone = DashBreakpoints.isPhone(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        MadarClippedText(
          deal.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textDirection: dashTextDirectionOf(deal.name),
          style: (phone ? DashType.sectionTitle : DashType.bodyStrong).copyWith(
            color: c.textPrimary,
          ),
        ),
        if (ar != null)
          MadarClippedText(
            ar,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textDirection: TextDirection.rtl,
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
      ],
    );
  }
}

/// "Active" / "Inactive", and how many branches are set apart from it.
class _DealStatus extends ConsumerWidget {
  const _DealStatus({required this.deal});

  final DealRule deal;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final exceptions = deal.branchOverrides.length;
    return Wrap(
      spacing: Space.xs + DashMetrics.hair,
      runSpacing: Space.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        DashStatusPill(
          label: t(deal.isActive ? 'common.active' : 'common.inactive'),
          tone: deal.isActive ? DashTone.success : DashTone.neutral,
        ),
        if (exceptions > 0)
          DashStatusPill(
            label: t('deals.branchExceptions', count: exceptions),
            tone: DashTone.info,
            small: true,
          ),
      ],
    );
  }
}
