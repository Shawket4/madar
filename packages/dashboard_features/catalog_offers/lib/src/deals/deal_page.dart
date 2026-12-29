/// `/offers/deals/:dealId` (`new` for a new one): its name, kind and numbers,
/// the items it counts (and, for buy X get Y, optionally a different list the
/// free item comes from), a cap per order, when it runs and which branches run
/// it. One Save (the web's `features/deals/deal-page.tsx`).
///
/// Without `menu.deals.edit` the page is read-only: every control disabled, no
/// Save, no menu.
///
/// Save checks the form on the fields first; then the deal call, then one
/// branch call per changed branch (PUTs, then DELETEs). Stopped part-way, what
/// did save is kept in mind: the next Save updates the deal it created and
/// writes only what is still to write.
library;

import 'dart:async';

import 'package:collection/collection.dart';
import 'package:dashboard_api/dashboard_api.dart'
    show DealBranchWrite, DealRule;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../offers/offers_tabs.dart';
import '../shared/form_parts.dart';
import '../shared/menu_options.dart';
import '../shared/offers_cache.dart';
import '../shared/offers_format.dart';
import '../shared/windows_editor.dart';
import 'deal_form.dart';
import 'deals_data.dart';
import 'deals_format.dart';
import 'pool_editor.dart';

/// A deal's page.
String dealLocation(String id) => '$offersPath/deals/$id';

class DealPage extends ConsumerStatefulWidget {
  const DealPage({required this.dealId, super.key});

  /// The deal's id, or `new`.
  final String dealId;

  @override
  ConsumerState<DealPage> createState() => _DealPageState();
}

class _DealPageState extends ConsumerState<DealPage> {
  bool get _isNew => widget.dealId == 'new';

  late DealDraft _v = DealDraft.empty();

  /// What "unsaved" is measured against.
  late DealDraft _base = _v;

  /// Seeded once per deal; a background refresh never clobbers an edit.
  bool _seeded = false;

  /// A new deal's `client_ref`, one per act across tries (sweep T4). Its sort
  /// is taken once, at the first try: the list is read again after a lost
  /// answer, and the deal that landed would move it.
  final _keys = AttemptKeys();
  int? _firstSort;

  /// The deal an earlier try of this save created.
  DealRule? _created;

  /// The branch rows as the server now holds them: as the deal was opened,
  /// then as each try of this save left them.
  Map<String, BranchState> _rows = const {};

  /// A save stopped part-way: what is on screen may match the deal as it was
  /// opened while the server holds a row in between, so Save stays offered.
  bool _halfSaved = false;

  /// Save was pressed: from now on every change re-checks the form.
  bool _submitted = false;
  bool _saving = false;

  void _seed(DealRule d) {
    _v = _base = DealDraft.fromWire(d);
    _rows = _base.branches;
    _halfSaved = false;
    _submitted = false;
    _seeded = true;
  }

  void _set(DealDraft next) => setState(() => _v = next);

  String _backPath() =>
      ref.dashBackTarget(dealLocation(widget.dealId), OfferTab.deals.location);

  /// Where a save's toasts go: the shell's navigator, which outlives this
  /// page, so a save finished after leaving still says how it went.
  BuildContext _toastContext() => Navigator.of(context).context;

  Future<void> _submit(DealRule? deal) async {
    if (_saving) return;
    final t = ref.read(tProvider);
    setState(() => _submitted = true);
    if (!validateDeal(_v).isEmpty) {
      // Say it, and take the owner to it: a Save that silently does nothing is
      // the worst outcome.
      DashToast.error(context, t('combos.fixErrors'));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) scrollToFirstInvalid(context);
      });
      return;
    }
    final api = ref.read(apiProvider).menu;
    final container = ProviderScope.containerOf(context, listen: false);
    final bus = ref.read(realtimeBusProvider);
    final router = GoRouter.of(context);
    final toast = _toastContext();
    final v = _v;
    final existing = deal ?? _created;
    final listed = ref.read(dealsProvider).value?.length ?? 0;
    setState(() => _saving = true);
    try {
      final DealRule saved;
      if (existing == null) {
        saved = await api.createDeal(
          body: v.toWire(sort: _firstSort ??= listed, keys: _keys),
        );
        _created = saved;
      } else {
        saved = await api.updateDeal(
          id: existing.id,
          body: v.toWire(sort: existing.sort),
        );
      }
      for (final call in branchChanges(_rows, v.branches)) {
        final id = call.branchId;
        if (call.isActive case final on?) {
          await api.putDealBranch(
            id: saved.id,
            branchId: id,
            body: DealBranchWrite(isActive: on),
          );
          _rows = {..._rows, id: on ? BranchState.on : BranchState.off};
        } else {
          await api.deleteDealBranch(id: saved.id, branchId: id);
          _rows = {..._rows}..remove(id);
        }
      }
      // The list is read again first, so the new deal's page finds it.
      bus.invalidate(combosInvalidationPrefixes);
      try {
        await container.read(dealsProvider.future);
      } on Object {
        // Saved all the same; the page says the read failed by itself.
      }
      if (toast.mounted) {
        DashToast.success(
          toast,
          t(_isNew ? 'deals.created' : 'common.savedChanges'),
        );
      }
      if (!mounted) return;
      setState(() {
        _base = v;
        _halfSaved = false;
        _submitted = false;
      });
      if (_isNew) {
        // Drawn saved first, so leaving asks nothing.
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
        final to = dealLocation(saved.id);
        ref.dashOpenedFrom(context, to);
        router.go(to);
      }
    } on Object catch (e) {
      bus.invalidate(combosInvalidationPrefixes);
      // DEAL_INVALID {field} names the field in the page's own words.
      if (toast.mounted) DashToast.error(toast, dealErrorText(e, t));
      if (mounted) setState(() => _halfSaved = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _remove(DealRule deal) async {
    final t = ref.read(tProvider);
    final ok = await dashConfirm(
      context,
      title: t('deals.deleteTitle', args: {'name': deal.name}),
      text: t('deals.deleteBody'),
      verb: t('common.delete'),
      danger: true,
    );
    if (!ok || !mounted) return;
    final api = ref.read(apiProvider).menu;
    final bus = ref.read(realtimeBusProvider);
    final toast = _toastContext();
    final router = GoRouter.of(context);
    try {
      await api.deleteDeal(id: deal.id);
      if (toast.mounted) DashToast.success(toast, t('deals.deleted'));
      if (mounted) {
        // The record is gone: nothing left to warn about losing.
        setState(() {
          _base = _v;
          _halfSaved = false;
        });
        await WidgetsBinding.instance.endOfFrame;
        if (mounted) router.go(_backPath());
      }
      bus.invalidate(combosInvalidationPrefixes);
    } on Object catch (e) {
      if (toast.mounted) DashToast.error(toast, dealErrorText(e, t));
    }
  }

  void _discard(DealRule? deal) => setState(() {
    if (deal != null) {
      _seed(deal);
      return;
    }
    _v = _base = DealDraft.empty();
    _created = null;
    _rows = const {};
    _halfSaved = false;
    _submitted = false;
  });

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.menuDealsEdit)),
    );
    final menu = ref.watch(menuOptionsProvider);
    final q = ref.watch(dealsProvider);
    final deal = _isNew
        ? null
        : q.value?.firstWhereOrNull((d) => d.id == widget.dealId);
    if (deal != null && !_seeded) _seed(deal);
    // The list answered and this deal is not on it: deleted, or an old link.
    final missing = !_isNew && q.hasValue && !q.isLoading && deal == null;
    final error = _isNew || deal != null
        ? null
        : missing
        ? t('deals.gone')
        : (q.failedFirst ? q.error : null);

    final v = _v;
    final e = _submitted ? validateDeal(v) : const DealErrors();
    final nFor = v.isNForPrice;
    final ro = !canEdit;
    final dirty = _halfSaved || v.fingerprint() != _base.fingerprint();
    void submit() => unawaited(_submit(deal));

    // The rule as the list will read it (`Number(x) || fallback`).
    final preview = dealRuleText(
      t,
      f,
      kind: v.kind,
      qty: _numberOr(v.qty, 0),
      price: moneyIn(v.price) ?? 0,
      getQty: _numberOr(v.getQty, 1),
      getPercent: _numberOr(v.getPercent, 100),
    );

    Widget input({
      required String label,
      required String value,
      required ValueChanged<String> onChanged,
      String? error,
      String? hint,
      String? placeholder,
      bool number = false,
      bool money = false,
      bool rtl = false,
    }) => LabelledField(
      label: label,
      error: error == null ? null : t(error),
      hint: hint,
      child: DashTextInput(
        value: value,
        onChanged: onChanged,
        semanticLabel: label,
        placeholder: placeholder,
        keyboardType: number
            ? const TextInputType.numberWithOptions(decimal: true)
            : null,
        inputFormatters: number && !money ? dashAmountInput : null,
        textDirection: rtl
            ? TextDirection.rtl
            : (number ? TextDirection.ltr : null),
        mono: number,
        invalid: error != null,
        enabled: canEdit,
        textInputAction: TextInputAction.done,
        onSubmitted: canEdit ? (_) => submit() : null,
      ),
    );

    final rule = DashFormSection(
      title: t('deals.sections.deal'),
      hint: t('deals.dialogHint'),
      children: [
        FieldGrid(
          children: [
            input(
              label: t('deals.fields.name'),
              value: v.name,
              error: e.name,
              placeholder: t('deals.namePlaceholder'),
              onChanged: (s) => _set(_v.copyWith(name: s)),
            ),
            input(
              label: t('deals.fields.nameAr'),
              value: v.nameAr,
              rtl: true,
              onChanged: (s) => _set(_v.copyWith(nameAr: s)),
            ),
          ],
        ),
        LabelledField(
          label: t('deals.fields.kind'),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            heightFactor: 1,
            child: DashSegmentedControl<String>(
              options: [
                DashOption(
                  value: DealKind.nForPrice,
                  label: t('deals.kind.nForPrice'),
                ),
                DashOption(
                  value: DealKind.buyGet,
                  label: t('deals.kind.buyGet'),
                ),
              ],
              value: v.kind,
              semanticLabel: t('deals.fields.kind'),
              enabled: canEdit,
              onChanged: (k) => _set(_v.copyWith(kind: k)),
            ),
          ),
        ),
        FieldGrid(
          children: [
            input(
              label: t(nFor ? 'deals.fields.qtyN' : 'deals.fields.qtyBuy'),
              value: v.qty,
              error: e.qty,
              number: true,
              onChanged: (s) => _set(_v.copyWith(qty: s)),
            ),
            if (nFor)
              input(
                label: t('deals.fields.price'),
                value: v.price,
                error: e.price,
                number: true,
                money: true,
                onChanged: (s) => _set(_v.copyWith(price: s)),
              )
            else ...[
              input(
                label: t('deals.fields.get'),
                value: v.getQty,
                error: e.getQty,
                number: true,
                onChanged: (s) => _set(_v.copyWith(getQty: s)),
              ),
              input(
                label: t('deals.fields.getPercent'),
                value: v.getPercent,
                error: e.getPercent,
                hint: t('deals.fields.percentHint'),
                number: true,
                onChanged: (s) => _set(_v.copyWith(getPercent: s)),
              ),
            ],
          ],
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _maxFieldWidth),
            child: input(
              label: t('deals.fields.maxPerOrder'),
              value: v.maxPerOrder,
              error: e.maxPerOrder,
              hint: t('deals.fields.maxHint'),
              number: true,
              onChanged: (s) => _set(_v.copyWith(maxPerOrder: s)),
            ),
          ),
        ),
        BoxedField(
          child: SwitchLine(
            label: t('deals.fields.active'),
            value: v.isActive,
            enabled: canEdit,
            onChanged: (on) => _set(_v.copyWith(isActive: on)),
          ),
        ),
      ],
    );

    final pool = DashFormSection(
      title: t('deals.fields.pool'),
      hint: t('deals.pool.hint'),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: Space.sm,
          children: [
            InvalidOr(
              invalid: e.poolEntries.any((x) => x != null),
              child: PoolEditor(
                label: t('deals.fields.pool'),
                value: v.pool,
                onChanged: (p) => _set(_v.copyWith(pool: p)),
                menu: menu,
                errors: e.poolEntries,
                enabled: canEdit,
              ),
            ),
            if (e.pool != null) ErrorLine(t(e.pool!)),
          ],
        ),
        if (!nFor)
          BoxedField(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: Space.sm,
              children: [
                SwitchLine(
                  label: t('deals.fields.rewardPool'),
                  hint: t('deals.reward.hint'),
                  value: v.useRewardPool,
                  enabled: canEdit,
                  onChanged: (on) => _set(_v.copyWith(useRewardPool: on)),
                ),
                if (v.useRewardPool) ...[
                  InvalidOr(
                    invalid: e.rewardEntries.any((x) => x != null),
                    child: PoolEditor(
                      label: t('deals.fields.rewardPool'),
                      value: v.rewardPool,
                      onChanged: (p) => _set(_v.copyWith(rewardPool: p)),
                      menu: menu,
                      errors: e.rewardEntries,
                      enabled: canEdit,
                    ),
                  ),
                  if (e.rewardPool != null) ErrorLine(t(e.rewardPool!)),
                ],
              ],
            ),
          ),
      ],
    );

    final availability = DashFormSection(
      title: t('combos.sections.availability'),
      hint: t('combos.sections.availabilityDesc'),
      children: [
        InvalidOr(
          invalid: e.windows.any((w) => w != null && !w.isEmpty),
          child: WindowsEditor(
            value: v.windows,
            onChanged: (w) => _set(_v.copyWith(windows: w)),
            branches: [for (final b in menu.branches) (id: b.id, name: b.name)],
            errors: e.windows,
            enabled: canEdit,
          ),
        ),
      ],
    );

    final branches = DashFormSection(
      title: t('deals.fields.branches'),
      hint: t('deals.branchesHint'),
      children: [
        DividedBox(
          children: [
            for (final b in menu.branches)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: Space.md,
                  vertical: Space.xs,
                ),
                // On follows the deal: a branch can only be left out, never
                // sell a deal that is off.
                child: SwitchLine(
                  label: b.name,
                  value: v.branch(b.id) != BranchState.off,
                  enabled: canEdit,
                  onChanged: (on) => _set(
                    _v.copyWith(
                      branches: {
                        ..._v.branches,
                        b.id: on ? BranchState.inherit : BranchState.off,
                      },
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );

    final name = v.name.trim();
    return DashPageScope(
      branch: false,
      dates: false,
      child: DashRecordPage(
        back: DashBack(
          to: _backPath(),
          label: t('offers.tabs.deals'),
          onBack: () => context.go(_backPath()),
        ),
        title: name.isNotEmpty
            ? name
            : t(_isNew ? 'deals.new' : 'offers.tabs.deals'),
        status: v.isActive && !ro
            ? null
            : Wrap(
                spacing: Space.xs,
                runSpacing: Space.xs,
                children: [
                  if (!v.isActive)
                    DashStatusPill(label: t('common.inactive'), small: true),
                  if (ro)
                    DashStatusPill(label: t('combos.readOnly'), small: true),
                ],
              ),
        // A price not typed yet would read as "for 0.00".
        subtitle: nFor && v.price.trim().isEmpty ? null : preview,
        more: [
          if (deal != null && canEdit)
            DashAct(
              label: t('common.delete'),
              icon: 'trash-2',
              danger: true,
              run: () => unawaited(_remove(deal)),
            ),
        ],
        loading: !_isNew && deal == null && !missing,
        error: error,
        onRetry: () => ref.invalidate(dealsProvider),
        retrying: q.isLoading,
        // A new deal goes on to its own page once saved: nothing typed
        // meanwhile could be kept.
        child: ExcludeFocus(
          excluding: _isNew && _saving,
          child: AbsorbPointer(
            absorbing: _isNew && _saving,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: Space.xl,
              children: [
                rule,
                pool,
                availability,
                if (menu.branches.isNotEmpty) branches,
                if (canEdit)
                  DashSaveBar(
                    dirty: dirty,
                    busy: _saving,
                    onSave: submit,
                    onDiscard: () => _discard(deal),
                    isNew: _isNew,
                    label: _isNew ? t('deals.create') : null,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// "Most times per order" (`sm:max-w-48`).
  static const double _maxFieldWidth = 192;
}

/// `Number(text) || fallback`: 0, blank and junk read [fallback].
num _numberOr(String text, num fallback) {
  final n = jsNumber(text);
  return n.isFinite && n != 0 ? n : fallback;
}
