/// Where combos and deals are sold, on the page that lists them: one strip
/// that says it (channels, the margin that warns, how many branches differ)
/// and one dialog that changes it, with one Save for the business and its
/// branches (the web's `features/offers/sold-on.tsx`).
///
/// The switches are the whole business's, for every combo and deal at once;
/// none is per combo. The margin only ever warns in the combo page; it never
/// stops a save.
library;

import 'package:dashboard_api/dashboard_api.dart' show ComboSettings;
import 'package:dashboard_core/dashboard_core.dart' hide rateOf;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/form_parts.dart';
import '../shared/menu_options.dart' show sellingBranchesProvider;
import '../shared/offers_cache.dart';
import '../shared/offers_format.dart';
import 'offers_tabs.dart' show canReadSoldOn;
import 'sold_on_form.dart';

/// The strip while it loads (`h-16`).
const double _stripHeight = Space.xxl * 2;

/// "Warn when a combo's margin is under" (`w-36`).
const double _marginWidth = 144;

class SoldOnPanel extends ConsumerWidget {
  const SoldOnPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final authz = ref.watch(authzProvider);
    final org = ref.watch(orgIdProvider);
    if (org == null || !canReadSoldOn(authz.can)) {
      return const SizedBox.shrink();
    }
    final q = ref.watch(comboSettingsProvider(org));
    final settings = q.value;
    if (settings == null) {
      if (!q.hasError || q.retrying) {
        return const DashSkeleton(height: _stripHeight, radius: Radii.card);
      }
      return DashErrorState(
        title: t('offers.soldOn.loadFailed'),
        message: errorMessage(q.error, t),
        onRetry: () => ref.invalidate(comboSettingsProvider(org)),
        retrying: q.isLoading,
      );
    }
    final canEdit = authz.can(Cap.menuCombosEdit);
    final v = SoldOnForm.from(settings);
    final on = [
      for (final c in SoldOnChannel.values)
        if (v.sell[c]!) t(c.labelKey),
    ];
    // Only branches this person can open are counted.
    final differ = ref
        .watch(sellingBranchesProvider)
        .where((b) => v.branches.containsKey(b.id))
        .length;
    final facts = [
      if (on.isEmpty)
        t('offers.soldOn.nowhere')
      else
        on.join(t('combos.listSeparator')),
      if (v.minMargin.isEmpty)
        t('offers.soldOn.noWarning')
      else
        t(
          'offers.soldOn.warnsUnder',
          args: {'margin': ltr(fmtRate(f, settings.minMargin))},
        ),
      if (differ == 0)
        t('offers.soldOn.sameEverywhere')
      else
        t('offers.soldOn.branchesDiffer', count: differ),
    ];
    final c = context.madarColors;
    final title = t('offers.soldOn.title');
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        key: const ValueKey('sold-on-panel'),
        padding: const EdgeInsets.symmetric(
          horizontal: Space.lg,
          vertical: Space.md,
        ),
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(Radii.card),
          border: Border.all(color: c.hairline),
        ),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: Space.xl,
          runSpacing: Space.sm,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: DashMetrics.hair,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: DashType.sectionTitle.copyWith(color: c.textPrimary),
                  ),
                ),
                Wrap(
                  spacing: Space.lg,
                  runSpacing: DashMetrics.hair,
                  children: [
                    for (final fact in facts)
                      Text(
                        fact,
                        style: DashType.body.copyWith(color: c.textSecondary),
                      ),
                  ],
                ),
              ],
            ),
            DashButton(
              label: t(canEdit ? 'offers.soldOn.change' : 'offers.soldOn.see'),
              variant: DashButtonVariant.outline,
              size: DashButtonSize.compact,
              onPressed: () => DashDialog.show<void>(
                context,
                size: DashDialogSize.lg,
                builder: (_) => SoldOnDialog(orgId: org, canEdit: canEdit),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SoldOnDialog extends ConsumerStatefulWidget {
  const SoldOnDialog({required this.orgId, required this.canEdit, super.key});

  final String orgId;
  final bool canEdit;

  @override
  ConsumerState<SoldOnDialog> createState() => _SoldOnDialogState();
}

class _SoldOnDialogState extends ConsumerState<SoldOnDialog> {
  /// What the server holds now: a Save is measured against it, so a
  /// half-saved change sends only the rest.
  late ComboSettings _saved = ref
      .read(comboSettingsProvider(widget.orgId))
      .requireValue;

  /// One opening is one form: a refetch behind it never clobbers an edit.
  late SoldOnForm _v = SoldOnForm.from(_saved);
  bool _submitted = false;
  bool _saving = false;

  void _set(SoldOnForm next) => setState(() => _v = next);

  Future<void> _save() async {
    if (_saving || !soldOnWrites(_saved, _v).any) return;
    setState(() => _submitted = true);
    if (!marginOk(_v.minMargin)) return;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).menu;
    final bus = ref.read(realtimeBusProvider);
    final container = ProviderScope.containerOf(context, listen: false);
    final writes = soldOnWrites(_saved, _v);
    setState(() => _saving = true);
    try {
      if (writes.settings case final body?) await api.putSettings(body: body);
      for (final b in writes.put) {
        await api.putBranchChannels(branchId: b.branchId, body: b.sell);
      }
      for (final id in writes.clear) {
        await api.deleteBranchChannels(branchId: id);
      }
      bus.invalidate(combosInvalidationPrefixes);
      if (!mounted) return;
      DashToast.success(context, t('common.savedChanges'));
      Navigator.of(context).pop();
    } on Object catch (e) {
      // The dialog stays as typed; what did save is read back, so Save sends
      // only the rest.
      bus.invalidate(combosInvalidationPrefixes);
      if (mounted) DashToast.error(context, errorMessage(e, t));
      try {
        final now = await container.refresh(
          comboSettingsProvider(widget.orgId).future,
        );
        if (mounted) _saved = now;
      } on Object {
        // Still what it was: the next Save sends it all again.
      }
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final canEdit = widget.canEdit;
    final v = _v;
    final branches = ref.watch(sellingBranchesProvider);
    // One branch has nothing to differ from, unless it already does.
    final showBranches =
        branches.length > 1 ||
        branches.any((b) => v.branches.containsKey(b.id));
    final marginError = _submitted && !marginOk(v.minMargin);

    Widget channel(SoldOnChannel ch) => Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.md,
        vertical: Space.sm,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        spacing: Space.md,
        children: [
          DashIcon(ch.icon, size: IconSize.sm, color: c.textSecondary),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  t(ch.labelKey),
                  style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                ),
                HintLine(t(ch.hintKey)),
              ],
            ),
          ),
          DashSwitch(
            value: v.sell[ch]!,
            semanticLabel: t(ch.labelKey),
            enabled: canEdit,
            onChanged: (on) => _set(v.copyWith(sell: {...v.sell, ch: on})),
          ),
        ],
      ),
    );

    return DashDialog(
      title: t('offers.soldOn.title'),
      description: t(
        canEdit ? 'offers.soldOn.hint' : 'combos.settings.readOnly',
      ),
      actions: canEdit
          ? DashDialogActions(
              onSave: soldOnWrites(_saved, v).any ? _save : null,
              busy: _saving,
            )
          : const DashDialogActions.close(),
      children: [
        DividedBox(
          children: [for (final ch in SoldOnChannel.values) channel(ch)],
        ),
        LabelledField(
          label: t('offers.soldOn.minMargin'),
          error: marginError ? t('combos.errors.percent') : null,
          hint: t('offers.soldOn.minMarginHint'),
          child: Row(
            spacing: Space.sm,
            children: [
              SizedBox(
                width: _marginWidth,
                child: DashTextInput(
                  value: v.minMargin,
                  onChanged: (s) => _set(v.copyWith(minMargin: s)),
                  semanticLabel: t('offers.soldOn.minMargin'),
                  placeholder: t('combos.settings.noWarning'),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: const [NumberText()],
                  textDirection: TextDirection.ltr,
                  mono: true,
                  invalid: marginError,
                  enabled: canEdit,
                ),
              ),
              Text('%', style: DashType.body.copyWith(color: c.textSecondary)),
            ],
          ),
        ),
        if (showBranches)
          DashBranchExceptions<BranchSoldOn>(
            branches: branches,
            value: v.branches,
            onChange: (next) => _set(v.copyWith(branches: next)),
            // It follows the business until a switch is moved.
            initial: (_) => const {},
            enabled: canEdit,
            render: (own, onChange, branch) => Wrap(
              spacing: Space.xl,
              runSpacing: Space.sm,
              children: [
                for (final ch in SoldOnChannel.values)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: Space.sm,
                    children: [
                      DashSwitch(
                        value: own[ch] ?? v.sell[ch]!,
                        semanticLabel: t(
                          'combos.settings.branchChannel',
                          args: {
                            'branch': branch.name,
                            'channel': t(ch.labelKey),
                          },
                        ),
                        enabled: canEdit,
                        onChanged: (on) =>
                            onChange(setBranchChannel(own, v.sell, ch, on)),
                      ),
                      ExcludeSemantics(
                        child: Text(
                          t(ch.labelKey),
                          style: DashType.body.copyWith(color: c.textPrimary),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
