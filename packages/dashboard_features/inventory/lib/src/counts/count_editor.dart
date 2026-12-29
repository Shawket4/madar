/// The count editor (INV-CNT-024…048, -055, -057, -060, -063…065; web
/// `count-editor.tsx`): every catalog ingredient in the open count's scope,
/// counted against LIVE book stock (polled every 30 s). Figures and reasons
/// are copied from the server once; an autosave runs 1.2 s after the last
/// change, one save at a time, and Finalize flushes it first so the server
/// judges the numbers on screen.
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart'
    show DashboardApi, OrgIngredient, StocktakeFull, UpsertItemsRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/archive.dart';
import '../shared/inventory_data.dart';
import '../shared/inventory_labels.dart';
import '../shared/inventory_lib.dart';
import 'count_table.dart';
import 'counts_data.dart';

class CountEditor extends ConsumerStatefulWidget {
  const CountEditor({
    required this.stocktakeId,
    required this.onFinalized,
    super.key,
  });

  final String stocktakeId;

  /// The count was finalized: the page opens its variance report.
  final ValueChanged<String> onFinalized;

  @override
  ConsumerState<CountEditor> createState() => _CountEditorState();
}

class _CountEditorState extends ConsumerState<CountEditor>
    with DashRememberedState {
  // ── memory: the open count's search and filters come back with the page
  // (one count, one branch: its own key), `DashRememberedState`. ──

  @override
  String get memoryKey => 'inventory.count.${widget.stocktakeId}';

  @override
  Map<String, Object?> get rememberedValues => {
    'search': _search,
    'category': _category,
    'filter': _filter.name,
  };

  @override
  void restoreRemembered(DashMemo m) {
    _search = m.getOr('search', '');
    _category = m.string('category');
    _filter = m.enumOr('filter', CountFilter.values, CountFilter.all);
  }

  Map<String, String> _counts = {};
  Map<String, String> _reasons = {};
  final List<CountRow> _extras = [];
  String _search = '';

  /// The category filter; null = All categories.
  String? _category;
  CountFilter _filter = CountFilter.all;
  bool _saving = false;
  bool _finalizing = false;

  bool _hydrated = false;

  /// Counting, finalizing and cancelling are stocktakes:update: without
  /// inventory.counts.edit the open count is shown read-only and nothing is
  /// sent (FDASH-W2-8). As of the last build.
  bool _canCount = false;

  bool _dirty = false;
  Future<bool>? _inFlight;
  Timer? _debounce;
  Timer? _poll;

  /// The rows' ids as last built: what a save sends.
  List<String> _rowIds = const [];

  /// The org's archived ingredients (their rows carry the badge).
  Set<String> _archivedIds = const {};

  /// Rows the server holds a figure for, as far as this screen has seeded
  /// or sent: clearing one un-counts it (B2).
  Set<String> _held = {};

  /// Rows changed here since the last save that landed: the only ones a save
  /// sends. Sending every row with a figure wrote this copy's stale figures
  /// over another device's on the same count (sweep FDASH-U2).
  final Set<String> _changedIds = {};

  /// The client of the last edit, for a save still due when the editor
  /// closes.
  DashboardApi? _api;

  final GlobalKey _contentKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    final p = stocktakeProvider(widget.stocktakeId);
    ref.listenManual<AsyncValue<StocktakeFull>>(p, (_, next) {
      final d = next.value;
      if (d == null) return;
      if (!_hydrated) {
        setState(() => _hydrate(d));
      } else if (!next.isLoading && _inFlight == null) {
        // Not while a save is on its way: a read answered before it lands
        // still has the old figure of the row being saved.
        setState(() => _seed(d));
      }
    });
    final now = ref.read(p).value;
    if (now != null) _hydrate(now);
    _poll = Timer.periodic(countPollEvery, (_) {
      if (mounted) ref.invalidate(stocktakeProvider(widget.stocktakeId));
    });
  }

  /// The server's figures and reasons when the count first loads. Nothing
  /// is saved: they were never typed here (the web's cc48724e; saving them
  /// back was a 403 toast on every open for a role without
  /// inventory.counts.edit, FDASH-W2-8).
  void _hydrate(StocktakeFull d) {
    _seed(d);
    _hydrated = true;
  }

  /// Copies the server's figures and reasons into the rows not changed here,
  /// so what someone else counted meanwhile shows, and is in the finalize
  /// question. A poll never overwrites what is typed (INV-CNT-026), and never
  /// saves.
  void _seed(StocktakeFull d) {
    _held = {
      for (final it in d.items)
        if (it.countedQty != null) it.orgIngredientId,
    };
    final counts = {..._counts};
    final reasons = {..._reasons};
    for (final it in d.items) {
      final id = it.orgIngredientId;
      if (_changedIds.contains(id)) continue;
      final typed = counts[id] ?? '';
      final mine = parseCount(typed);
      // The same number stays as it was typed; text that is no count was
      // never sent, and stays to be put right.
      if (mine != it.countedQty &&
          !(typed.trim().isNotEmpty && (mine == null || mine < 0))) {
        counts[id] = it.countedQty == null
            ? ''
            : countInputText(it.countedQty!);
      }
      if (it.countedQty != null) reasons[id] = it.varianceReason ?? '';
    }
    _counts = counts;
    _reasons = reasons;
  }

  /// A figure or a reason changed: save 1.2 s after the last change.
  void _changed() {
    if (!_hydrated || !_canCount) return;
    _dirty = true;
    _api = ref.read(apiProvider);
    _debounce?.cancel();
    _debounce = Timer(countSaveAfter, () => unawaited(_flush()));
  }

  /// Sends the latest figures. Never two saves at once: a save in flight is
  /// waited for first. Nothing counted sends nothing. A failed save toasts
  /// the server's words and stays due.
  Future<bool> _flush() async {
    final api = ref.read(apiProvider);
    final t = ref.read(tProvider);
    while (_inFlight != null) {
      await _inFlight;
    }
    // Read-only: nothing can be typed, nothing is sent.
    if (!_canCount) return true;
    if (!_dirty) return true;
    _dirty = false;
    final sending = {..._changedIds};
    _changedIds.clear();
    final items = buildCountPayload(
      [
        for (final id in _rowIds)
          if (sending.contains(id)) id,
      ],
      _counts,
      _reasons,
      _held,
    );
    if (items.isEmpty) return true;
    if (mounted) setState(() => _saving = true);
    final save = api.stocktakes
        .upsertItems(
          id: widget.stocktakeId,
          body: UpsertItemsRequest(items: items),
        )
        .then<bool>(
          (_) {
            for (final it in items) {
              it.countedQty == null
                  ? _held.remove(it.orgIngredientId)
                  : _held.add(it.orgIngredientId);
            }
            return true;
          },
          onError: (Object e) {
            // Still unsent: the next save carries them.
            _changedIds.addAll(sending);
            _dirty = true;
            if (mounted) DashToast.error(context, errorMessage(e, t));
            return false;
          },
        );
    _inFlight = save;
    final ok = await save;
    _inFlight = null;
    if (mounted) {
      // A read that left before this save has the old figures: ask again.
      ref.invalidate(stocktakeProvider(widget.stocktakeId));
      setState(() => _saving = false);
    }
    return ok;
  }

  void _setCount(String id, String v) {
    _changedIds.add(id);
    setState(() => _counts = {..._counts, id: v});
    _changed();
  }

  void _setReason(String id, String v) {
    _changedIds.add(id);
    setState(() => _reasons = {..._reasons, id: v});
    _changed();
  }

  Future<void> _finalize(
    List<String> missing,
    ({int net, int counted, int total}) stats,
  ) async {
    final t = ref.read(tProvider);
    if (missing.isNotEmpty) {
      DashToast.error(context, t('inventory.stocktakes.finalizeBlocked'));
      return;
    }
    if (_counts.values.any(dashAmountRefused)) {
      DashToast.error(context, t('inputs.unreadable'));
      return;
    }
    // The button says "Review", and book stock can't be put back afterwards.
    final sure = await dashConfirm(
      context,
      title: t('inventory.stocktakes.finalizeTitle'),
      text: [
        t(
          'inventory.stocktakes.finalizeReview',
          args: {
            'done': stats.counted,
            'total': stats.total,
            'net': ref.read(formatProvider).fmtMoney(stats.net, signed: true),
          },
        ),
        t('inventory.stocktakes.finalizeConsequence'),
      ].join(' '),
      verb: t('inventory.stocktakes.finalize'),
    );
    if (!sure || !mounted) return;
    final api = ref.read(apiProvider);
    final bus = ref.read(realtimeBusProvider);
    setState(() => _finalizing = true);
    try {
      _dirty = true;
      if (!await _flush()) return;
      await api.stocktakes.finalizeStocktake(id: widget.stocktakeId);
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
      return;
    } finally {
      if (mounted) setState(() => _finalizing = false);
    }
    bus.invalidate(inventoryPathFamilies);
    widget.onFinalized(widget.stocktakeId);
  }

  Future<void> _cancel() async {
    final t = ref.read(tProvider);
    final yes = await dashConfirm(
      context,
      title: t('inventory.stocktakes.cancelTitle'),
      text: t('inventory.stocktakes.cancelConsequence'),
      verb: t('inventory.stocktakes.discardCount'),
      danger: true,
    );
    if (!yes || !mounted) return;
    final api = ref.read(apiProvider);
    final bus = ref.read(realtimeBusProvider);
    try {
      await api.stocktakes.cancelStocktake(id: widget.stocktakeId);
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
      return;
    }
    // The figures are thrown away: nothing is left to save.
    _debounce?.cancel();
    _dirty = false;
    bus.invalidate(inventoryPathFamilies);
  }

  @override
  void dispose() {
    _poll?.cancel();
    // A save still due goes out (the web's does too since WEB-U10).
    if (_debounce?.isActive ?? false) {
      _debounce!.cancel();
      final items = buildCountPayload(
        [
          for (final id in _rowIds)
            if (_changedIds.contains(id)) id,
        ],
        _counts,
        _reasons,
        _held,
      );
      if (_dirty && items.isNotEmpty) {
        _api?.stocktakes
            .upsertItems(
              id: widget.stocktakeId,
              body: UpsertItemsRequest(items: items),
            )
            .ignore();
      }
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final phone = DashBreakpoints.isPhone(context);
    final pad = phone ? Space.lg : Space.xl;

    final q = ref.watch(stocktakeProvider(widget.stocktakeId));
    final data = q.value;
    final canCount = _canCount = ref.watch(
      authzProvider.select((a) => a.can(Cap.inventoryCountsEdit)),
    );
    final threshold = data?.varianceThresholdPct ?? 10;
    final scopeKind = stocktakeScopeKind(data?.scope);
    final orgId = ref.watch(orgIdProvider);
    // A whole-branch count lists the catalog as it was when it opened: an
    // ingredient added since is offered by "Add an item…" too (owner,
    // 2026-12-05), so every open count reads the catalog (INV-CNT-031).
    final catalog = orgId != null
        ? ref.watch(inventoryCatalogProvider(orgId)).value
        : null;

    final rows = countEditorRows(data?.items, _extras);
    _rowIds = [for (final r in rows) r.orgIngredientId];
    final categories = countRowCategories(rows);
    // A remembered category the count no longer holds: All again.
    if (data != null &&
        dashStale(_category, [for (final c in categories) c.$1])) {
      _category = null;
      rememberNow();
    }
    final visible = visibleCountRows(
      rows,
      search: _search,
      category: _category,
      filter: _filter,
      counts: _counts,
      threshold: threshold,
    );
    final stats = countStats(rows, _counts);
    final missing = missingReasons(
      [for (final r in rows) r.ref],
      _counts,
      _reasons,
      threshold,
    );
    final newCount = rows.where((r) => r.isNew).length;
    final present = _rowIds.toSet();
    // An archived (or inactive) ingredient is not offered to add.
    final addable = <OrgIngredient>[
      for (final i in catalog ?? const <OrgIngredient>[])
        if (!present.contains(i.id) && isPickable(i)) i,
    ];
    // The archived badge reads the same catalog.
    _archivedIds = orgId != null
        ? ref.watch(archivedIngredientIdsProvider(orgId))
        : const {};

    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: Space.sm,
              runSpacing: Space.xs,
              children: [
                Text(
                  t('inventory.stocktakes.openCount'),
                  style: DashType.bodyStrong.copyWith(color: c.textPrimary),
                ),
                DashStatusPill(
                  label: t('inventory.stocktakes.inProgress'),
                  tone: DashTone.accent,
                ),
                if (data != null)
                  Text(
                    f.fmtTime(data.startedAt),
                    style: DashType.body.copyWith(color: c.textSecondary),
                  ),
                if (_saving)
                  Text(
                    t('common.saving'),
                    key: const ValueKey('count-saving'),
                    style: DashType.small.copyWith(color: c.textSecondary),
                  ),
              ],
            ),
            Text(
              t(
                'inventory.stocktakes.progress',
                args: {'done': stats.counted, 'total': stats.total},
              ),
              key: const ValueKey('count-progress'),
              style: DashType.mono.copyWith(color: c.textSecondary),
            ),
          ],
        ),
        if (newCount > 0)
          Container(
            key: const ValueKey('count-new-here'),
            padding: const EdgeInsets.all(Space.sm + Space.xs / 2),
            decoration: BoxDecoration(
              color: DashTone.info.wash(c),
              borderRadius: BorderRadius.circular(Radii.xs),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.sm,
              children: [
                DashIcon(
                  'sparkles',
                  size: IconSize.xs,
                  color: DashTone.info.foreground(c),
                ),
                Expanded(
                  child: Text(
                    t(
                      'inventory.stocktakes.newHereHint',
                      args: {'count': newCount},
                    ),
                    style: DashType.small.copyWith(color: c.textPrimary),
                  ),
                ),
              ],
            ),
          ),
        LayoutBuilder(
          builder: (context, box) {
            final full = box.maxWidth < DashBreakpoints.sm;
            return Wrap(
              key: const ValueKey('count-toolbar'),
              spacing: Space.sm,
              runSpacing: Space.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: full
                      ? box.maxWidth
                      : DashMetrics.searchWidth - Space.xxl,
                  child: DashSearchInput(
                    key: const ValueKey('count-search'),
                    value: _search,
                    onChanged: (v) => setState(() => _search = v),
                    placeholder: t('common.search'),
                  ),
                ),
                if (categories.length > 1)
                  DashSelect<String?>(
                    key: const ValueKey('count-category'),
                    expand: false,
                    width: DashMetrics.menu - Space.xl * 2,
                    semanticLabel: t('inventory.catalog.category'),
                    value: _category,
                    onChanged: (v) => setState(() => _category = v),
                    options: [
                      DashOption(
                        value: null,
                        label: t('inventory.stocktakes.allCategories'),
                      ),
                      for (final (id, name) in categories)
                        DashOption(value: id, label: name),
                    ],
                  ),
                DashSegmentedControl<CountFilter>(
                  key: const ValueKey('count-filter'),
                  value: _filter,
                  onChanged: (v) => setState(() => _filter = v),
                  options: [
                    DashOption(value: CountFilter.all, label: t('common.all')),
                    DashOption(
                      value: CountFilter.uncounted,
                      label: t('inventory.stocktakes.filterUncounted'),
                    ),
                    DashOption(
                      value: CountFilter.counted,
                      label: t('inventory.stocktakes.filterCounted'),
                    ),
                    DashOption(
                      value: CountFilter.flagged,
                      label: t('inventory.stocktakes.filterFlagged'),
                    ),
                  ],
                ),
                if (canCount &&
                    data != null &&
                    (scopeKind != 'full' || addable.isNotEmpty))
                  SizedBox(
                    width: full ? box.maxWidth : DashMetrics.menu,
                    child: DashSelect<String>(
                      key: const ValueKey('count-add'),
                      placeholder: t('inventory.stocktakes.addItem'),
                      semanticLabel: t('inventory.stocktakes.addItem'),
                      searchable: true,
                      value: null,
                      onChanged: (id) {
                        final ing = addable
                            .where((i) => i.id == id)
                            .firstOrNull;
                        if (ing != null) {
                          setState(() => _extras.add(CountRow.found(ing)));
                        }
                      },
                      options: [
                        for (final i in addable)
                          DashOption(
                            value: i.id,
                            label: i.name,
                            hint: i.categoryName,
                          ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );

    final Widget body;
    if (q.failedFirst) {
      body = DashErrorState(
        key: const ValueKey('count-error'),
        title: t('inventory.stocktakes.loadFailed'),
        retryLabel: t('common.retry'),
        retrying: q.isLoading,
        onRetry: () => ref.invalidate(stocktakeProvider(widget.stocktakeId)),
      );
    } else if (data == null) {
      body = const _EditorSkeleton();
    } else if (rows.isEmpty) {
      body = DashEmptyState(
        key: const ValueKey('count-empty'),
        icon: 'clipboard-list',
        title: t('inventory.stocktakes.nothingToCount'),
        description: t('inventory.stocktakes.nothingToCountHint'),
        action: DashButton(
          label: t('inventory.catalog.newItem'),
          icon: 'plus',
          variant: DashButtonVariant.outline,
          size: DashButtonSize.compact,
          onPressed: () => GoRouter.of(context).go('/inventory/ingredients'),
          to: '/inventory/ingredients',
        ),
      );
    } else {
      body = _table(t, f, c, visible, rows.isNotEmpty, threshold);
    }

    final footer = Container(
      key: const ValueKey('count-footer'),
      padding: EdgeInsets.symmetric(horizontal: pad, vertical: Space.md),
      decoration: BoxDecoration(
        color: c.card,
        border: Border(top: BorderSide(color: c.hairline)),
        borderRadius: const BorderRadius.vertical(
          bottom: Radius.circular(Radii.card),
        ),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: Space.md,
        runSpacing: Space.md,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '${t('inventory.stocktakes.netDifference')} ',
                  style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                ),
                TextSpan(
                  text: f.fmtMoney(stats.net, signed: true),
                  style: DashType.monoStrong.copyWith(
                    fontSize: DashType.body.fontSize,
                    color: countDifferenceColor(c, stats.net) ?? c.textPrimary,
                  ),
                ),
                if (missing.isNotEmpty) ...[
                  const WidgetSpan(child: SizedBox(width: Space.md)),
                  TextSpan(
                    text: t(
                      'inventory.stocktakes.needReason',
                      args: {'count': missing.length},
                    ),
                    style: DashType.body.copyWith(
                      color: DashTone.warning.foreground(c),
                    ),
                  ),
                ],
              ],
            ),
            key: const ValueKey('count-net'),
          ),
          if (canCount)
            Wrap(
              spacing: Space.sm,
              runSpacing: Space.sm,
              children: [
                DashButton(
                  key: const ValueKey('count-cancel'),
                  label: t('inventory.stocktakes.cancel'),
                  variant: DashButtonVariant.outline,
                  onPressed: _cancel,
                ),
                DashButton(
                  key: const ValueKey('count-finalize'),
                  label: t('inventory.stocktakes.reviewFinalize'),
                  loading: _finalizing,
                  onPressed: missing.isNotEmpty || rows.isEmpty
                      ? null
                      : () => _finalize(missing, stats),
                ),
              ],
            ),
        ],
      ),
    );

    return DashCard(
      key: const ValueKey('count-editor'),
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(padding: EdgeInsets.all(pad), child: header),
          Column(
            key: _contentKey,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.md,
            children: [
              Padding(
                padding: EdgeInsets.symmetric(horizontal: pad),
                child: body,
              ),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: pad),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: Space.xs + Space.xs / 2,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: Space.xs / 2),
                      child: DashIcon(
                        'alert-triangle',
                        size: IconSize.xs,
                        color: c.textSecondary,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        t('inventory.stocktakes.salesWarning'),
                        style: DashType.small.copyWith(color: c.textSecondary),
                      ),
                    ),
                  ],
                ),
              ),
              _StickyFooter(boundsKey: _contentKey, child: footer),
            ],
          ),
        ],
      ),
    );
  }

  Widget _table(
    Translator t,
    DashFormat f,
    MadarColors c,
    List<CountRow> visible,
    bool any,
    num threshold,
  ) {
    final muted = DashType.body.copyWith(color: c.textSecondary);
    if (visible.isEmpty && any) {
      return DashEmptyState(
        key: const ValueKey('count-no-results'),
        icon: 'search',
        title: t('common.noResults'),
      );
    }
    return DashSheetTable(
      key: const ValueKey('count-table'),
      columns: [
        countColumn(t('inventory.stocktakes.ingredient')),
        countColumn(
          t('inventory.stocktakes.bookStock'),
          width: CountWidths.book,
          end: true,
        ),
        countColumn(
          t('inventory.stocktakes.counted'),
          width: CountWidths.input,
          end: true,
        ),
        countColumn(
          t('inventory.stocktakes.difference'),
          width: CountWidths.figure,
          end: true,
        ),
        countColumn(
          t('inventory.stocktakes.value'),
          width: CountWidths.value,
          end: true,
        ),
        countColumn(
          t('inventory.stocktakes.reason'),
          width: CountWidths.reason,
        ),
      ],
      rows: [for (final r in visible) _row(t, f, c, r, threshold, muted)],
    );
  }

  DashSheetRow _row(
    Translator t,
    DashFormat f,
    MadarColors c,
    CountRow r,
    num threshold,
    TextStyle muted,
  ) {
    final id = r.orgIngredientId;
    final counted = parseCount(_counts[id]);
    final diff = counted == null ? null : counted - r.bookQty;
    final value = diff != null && r.unitCost != null
        ? countRowValue(diff, r.unitCost!)
        : null;
    final flagged =
        counted != null && isVarianceFlagged(r.bookQty, counted, threshold);
    final needsReason = flagged && (_reasons[id] ?? '').isEmpty;
    return DashSheetRow([
      CountNameCell(
        key: ValueKey('count-row-$id'),
        name: r.ingredientName,
        category: r.categoryName,
        pills: [
          if (_archivedIds.contains(id)) const ArchivedBadge(),
          if (r.isNew)
            DashStatusPill(
              label: t('inventory.stocktakes.newHere'),
              tone: DashTone.info,
              icon: 'sparkles',
              small: true,
            ),
          if (flagged)
            DashStatusPill(
              label: t('inventory.flagged'),
              tone: DashTone.warning,
              small: true,
            ),
        ],
      ),
      CountBookCell(book: r.bookQty, opening: r.openingQty, unit: r.unit),
      DashFormField<String>(
        errorText: dashNumberProblem(context, _counts[id] ?? ''),
        builder: (context, invalid) => DashTextInput(
          invalid: invalid,
          key: ValueKey('count-input-$id'),
          value: _counts[id] ?? '',
          enabled: _canCount,
          onChanged: (v) => _setCount(id, v),
          semanticLabel:
              '${t('inventory.stocktakes.counted')} ${r.ingredientName}',
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: true,
          ),
          inputFormatters: dashAmountInput,
          textDirection: TextDirection.ltr,
          mono: true,
        ),
      ),
      diff == null
          ? Text(t('inventory.stocktakes.notCounted'), style: muted)
          : CountFigure(
              f.fmtNumber(
                diff,
                const NumberOptions(signDisplay: SignDisplay.exceptZero),
              ),
              color: countDifferenceColor(c, diff),
            ),
      CountFigure(value == null ? '—' : f.fmtMoney(value)),
      flagged
          ? DashSelect<String>(
              key: ValueKey('count-reason-$id'),
              placeholder: t('inventory.stocktakes.reason'),
              semanticLabel: t('inventory.stocktakes.reason'),
              value: _reasons[id],
              invalid: needsReason,
              enabled: _canCount,
              onChanged: (v) => _setReason(id, v),
              options: [
                for (final reason in varianceReasons)
                  DashOption(
                    value: reason,
                    label: varianceReasonLabel(t, reason),
                  ),
              ],
            )
          : Text('—', style: muted),
    ]);
  }
}

/// Six skeleton rows in the table's frame (INV-CNT-032).
class _EditorSkeleton extends StatelessWidget {
  const _EditorSkeleton();

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Container(
      key: const ValueKey('count-loading'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        border: Border.all(color: c.hairline),
        borderRadius: BorderRadius.circular(Radii.xs),
      ),
      child: Column(
        children: [
          for (var i = 0; i < 6; i++)
            Container(
              height: DashMetrics.tableRow,
              padding: const EdgeInsets.symmetric(horizontal: Space.lg),
              decoration: BoxDecoration(
                border: i == 5
                    ? null
                    : Border(bottom: BorderSide(color: c.hairline)),
              ),
              // Fixed bars that give way on a narrow screen (flex-shrink).
              child: LayoutBuilder(
                builder: (context, box) {
                  const fixed = Space.xxl * 7 + Space.lg * 2;
                  final room = box.maxWidth - Space.lg * 3 - Space.xxl;
                  final k = room >= fixed ? 1.0 : (room / fixed).clamp(0, 1);
                  return Row(
                    spacing: Space.lg,
                    children: [
                      const Expanded(child: DashSkeleton()),
                      DashSkeleton(width: (Space.xxl * 2 + Space.lg) * k),
                      DashSkeleton(
                        width: (Space.xxl * 3 + Space.lg) * k,
                        height: Space.xxl + Space.sm,
                      ),
                      DashSkeleton(width: Space.xxl * 2 * k),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// Keeps the footer at the bottom of the viewport while the editor's
/// content runs past it, never above the content's top (the web's
/// `sticky bottom-0` inside the card).
class _StickyFooter extends StatefulWidget {
  const _StickyFooter({required this.boundsKey, required this.child});

  final GlobalKey boundsKey;
  final Widget child;

  @override
  State<_StickyFooter> createState() => _StickyFooterState();
}

class _StickyFooterState extends State<_StickyFooter> {
  ScrollPosition? _position;
  double _lift = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final p = Scrollable.maybeOf(context, axis: Axis.vertical)?.position;
    if (p != _position) {
      _position?.removeListener(_schedule);
      _position = p?..addListener(_schedule);
    }
  }

  @override
  void dispose() {
    _position?.removeListener(_schedule);
    super.dispose();
  }

  void _schedule() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _measure());

  void _measure() {
    if (!mounted) return;
    final self = context.findRenderObject();
    final bounds = widget.boundsKey.currentContext?.findRenderObject();
    final scroll = Scrollable.maybeOf(
      context,
      axis: Axis.vertical,
    )?.context.findRenderObject();
    if (self is! RenderBox ||
        bounds is! RenderBox ||
        scroll is! RenderBox ||
        !self.hasSize ||
        !bounds.hasSize ||
        !scroll.hasSize) {
      return;
    }
    // The footer's own box is not moved by its transform: this is where it
    // sits naturally.
    final top = self.localToGlobal(Offset.zero).dy;
    final bottom = top + self.size.height;
    final viewBottom = scroll.localToGlobal(Offset(0, scroll.size.height)).dy;
    final floor = bounds.localToGlobal(Offset.zero).dy;
    final lift = (bottom - viewBottom).clamp(
      0.0,
      (top - floor).clamp(0.0, double.infinity),
    );
    if ((lift - _lift).abs() > 0.5) setState(() => _lift = lift);
  }

  @override
  Widget build(BuildContext context) {
    _schedule();
    return Transform.translate(offset: Offset(0, -_lift), child: widget.child);
  }
}
