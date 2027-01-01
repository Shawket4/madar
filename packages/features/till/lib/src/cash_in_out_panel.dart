/// Cash in / out — the record form and this till's movements.
///
/// On the spec (docs/design/SPEC.md §7, §15): the kind as segments (Pay out ·
/// Pay in), the amount as the hero field, the note (required), a button that
/// names what it will record — then the till's movements as `.ledger` rows,
/// each named by what it IS (a safe drop and a pay-out both take cash out;
/// only one is spend). [CashLedger] is the same ledger on its own, for the
/// Till's recent movements.
///
/// State lives in [cashMovementsProvider]. Movements are OFFLINE-FIRST
/// (queued through the durable outbox, idempotent on a client_ref), so a
/// recorded row appears at once.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart'
    show MoneyGoesBack, moneyLegsText, moneyWaysProvider;
import 'package:feature_till/src/payout_fix_sheet.dart';
import 'package:feature_till/src/till_providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// The record form over the full ledger. [autofocusAmount] is for the
/// pushed page, where the amount is the one thing to do.
class CashInOutPanel extends ConsumerStatefulWidget {
  /// Creates the panel.
  const CashInOutPanel({super.key, this.autofocusAmount = false});

  /// Focus the amount once the route's entrance settles.
  final bool autofocusAmount;

  @override
  ConsumerState<CashInOutPanel> createState() => _CashInOutPanelState();
}

class _CashInOutPanelState extends ConsumerState<CashInOutPanel> {
  /// Note text — mirrored into the provider through `setNote` so the Record
  /// button's enablement is state-derived.
  final TextEditingController _note = TextEditingController();

  @override
  void initState() {
    super.initState();
    // The provider outlives this panel, so a half-typed note comes back.
    _note.text = ref.read(cashMovementsProvider).note;
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _record() async {
    final state = ref.read(cashMovementsProvider);
    if (!state.canRecord) return;
    final ways = ref.read(moneyWaysProvider(kPayOutWays));
    if (state.asksPayoutType && ways.methods.isNotEmpty && ways.legs == null) {
      return;
    }
    // The person is done typing: the keyboard makes room for the answer.
    if (!madarOnDesktop) FocusManager.instance.primaryFocus?.unfocus();
    // Money leaving the drawer is asked once, with the figure: a pay-out
    // mistyped by a zero is a real shortage at the close.
    if (!state.isIn) {
      final bridge = ref.read(bridgeProvider);
      final currency = bridge.currentSession()?.currencyCode ?? '';
      // Only cash is in the drawer: a card's part is named as a card's.
      final byWays =
          state.asksPayoutType && ways.methods.isNotEmpty && !ways.cashOnly;
      final cash = {
        for (final m in ways.methods)
          if (m.isCash) m.id,
      };
      final ok = await showMadarConfirm(
        context,
        title: bridge
            .tr(
              key: byWays
                  ? 'cash.confirm_pay_out_ways'
                  : 'cash.confirm_pay_out',
            )
            .replaceAll(
              '{amount}',
              bridge.formatMoney(
                minor: state.amountMinor,
                currency: currency,
                signed: false,
              ),
            ),
        body: [
          if (byWays)
            for (final leg in ways.legs ?? const <MoneyLeg>[])
              if (cash.contains(leg.method))
                bridge
                    .tr(key: 'cash.from_drawer')
                    .replaceAll('{way}', moneyLegsText(bridge, [leg], currency))
              else
                moneyLegsText(bridge, [leg], currency),
          state.note.trim(),
        ].join('\n'),
        confirmLabel: bridge.tr(key: 'cash.record_pay_out'),
        cancelLabel: bridge.tr(key: 'common.cancel'),
      );
      if (!ok || !mounted) return;
    }
    final ok = await ref.read(cashMovementsProvider.notifier).record();
    if (ok && mounted) _note.clear();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final currency = bridge.currentSession()?.currencyCode ?? '';
    // Narrow slices — amount keystrokes repaint the form, not the ledger.
    final isIn = ref.watch(cashMovementsProvider.select((s) => s.isIn));
    final amountMinor = ref.watch(
      cashMovementsProvider.select((s) => s.amountMinor),
    );
    final busy = ref.watch(cashMovementsProvider.select((s) => s.busy));
    // How it is paid: cash until the person says otherwise.
    final settled = ref.watch(
      moneyWaysProvider(
        kPayOutWays,
      ).select((s) => s.methods.isEmpty || s.legs != null),
    );
    final hasWays = ref.watch(
      moneyWaysProvider(kPayOutWays).select((s) => s.methods.length > 1),
    );
    final error = ref.watch(cashMovementsProvider.select((s) => s.error));
    final asksType = ref.watch(
      cashMovementsProvider.select((s) => s.asksPayoutType),
    );
    final canRecord =
        ref.watch(cashMovementsProvider.select((s) => s.canRecord)) &&
        (!asksType || settled);
    final payoutType = ref.watch(
      cashMovementsProvider.select((s) => s.payoutType),
    );
    final payoutItemName = ref.watch(
      cashMovementsProvider.select((s) => s.payoutItemName),
    );
    final notifier = ref.read(cashMovementsProvider.notifier);
    return MadarSplit(
      spacing: Space.xl,
      main: [
        // On a computer Enter records it, from the amount too.
        MadarEnterKey(
          onEnter: canRecord && !busy ? () => unawaited(_record()) : null,
          child: MadarCard.column(
            children: [
              // Pay out leads: it is the movement a till actually makes.
              MadarSegmented<bool>(
                items: [
                  MadarSegmentItem(
                    false,
                    t('cash.pay_out'),
                    glyph: MadarGlyph.arrowUpEnd,
                  ),
                  MadarSegmentItem(
                    true,
                    t('cash.pay_in'),
                    glyph: MadarGlyph.arrowDownStart,
                  ),
                ],
                value: isIn,
                onChanged: (v) => notifier.setDirection(isIn: v),
              ),
              MadarAmountField(
                amountMinor: amountMinor,
                onAmountMinor: notifier.setAmount,
                currencyCode: currency,
                autofocus: widget.autofocusAmount,
              ),
              if (asksType && hasWays)
                MoneyGoesBack(
                  sheet: kPayOutWays,
                  title: t('cash.paid_by'),
                  enabled: !busy,
                  onChanged: notifier.changed,
                ),
              // What it was for comes before the note: the chips say the
              // kind of spend, the note the detail.
              if (asksType)
                PayoutTypeChips(
                  picked: payoutType,
                  onPick: notifier.setPayoutType,
                ),
              if (!kEdition && asksType && payoutType == 'stock_purchase')
                PayoutItemPicker(
                  name: payoutItemName,
                  onPick: notifier.setPayoutItem,
                ),
              MadarField(
                controller: _note,
                placeholder: t('cash.note_hint'),
                kind: MadarFieldKind.note,
                glyph: MadarGlyph.note,
                onChanged: notifier.setNote,
                onSubmitted: (_) => unawaited(_record()),
                trailing: Text(
                  t('cash.note_required'),
                  style: MadarType.labelSm.copyWith(color: colors.textMuted),
                ),
              ),
              if (!kEdition && !isIn && tillDawamOn(ref.bridge))
                const _AdvanceToPicker(),
              if (error != null) MadarRefusal(error.of(bridge)),
              MadarButton(
                label: t(isIn ? 'cash.record_pay_in' : 'cash.record_pay_out'),
                loading: busy,
                enabled: canRecord,
                tooltip: canRecord
                    ? null
                    : asksType && payoutType == null
                    ? t('cash.payout_type_required')
                    : asksType && !settled
                    ? t('giveback.legs_sum')
                    : t('cash.note_hint'),
                onTap: () => unawaited(_record()),
              ),
            ],
          ),
        ),
      ],
      side: const [CashLedger()],
    );
  }
}

/// What a pay-out was for (owner, 2026-12-12): five chips, none picked until
/// the teller picks one, so the analytics never hold a guess. A label only:
/// the drawer figures do not read it.
class PayoutTypeChips extends ConsumerWidget {
  /// Creates the chips.
  const PayoutTypeChips({
    required this.picked,
    required this.onPick,
    super.key,
  });

  /// The picked type's key, or null.
  final String? picked;

  /// Told the tapped type's key.
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        MadarSectionHeader(text: bridge.tr(key: 'cash.payout_type')),
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            for (final type in bridge.payoutTypes())
              MadarChip(
                label: type.label,
                selected: type.key == picked,
                onTap: () => onPick(type.key),
              ),
          ],
        ),
      ],
    );
  }
}

/// Optional, for a stock purchase: which inventory item was bought (a
/// shipment paid at the door too). A label: nothing is added to stock.
class PayoutItemPicker extends ConsumerWidget {
  /// Creates the picker's row.
  const PayoutItemPicker({required this.name, required this.onPick, super.key});

  /// The picked item's name, or null.
  final String? name;

  /// Told the picked item, or nulls for "not named".
  final void Function(String? id, String? name) onPick;

  Future<void> _pick(BuildContext context) async {
    final picked = await showMadarSheet<PayoutItemView?>(
      context,
      builder: (context) => const _PayoutItemSheet(),
    );
    // Dismissed: keep what was there. "Not named" pops an empty id.
    if (picked == null) return;
    onPick(
      picked.id.isEmpty ? null : picked.id,
      picked.id.isEmpty ? null : picked.name,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    return LayoutBuilder(
      builder: (context, box) => MadarRow(
        title: bridge.tr(key: 'cash.payout_item'),
        subtitle: bridge.tr(key: 'cash.payout_item_hint'),
        glyph: MadarGlyph.bag,
        value: _PickedName(
          name ?? bridge.tr(key: 'cash.payout_item_none'),
          rowWidth: box.maxWidth,
        ),
        onTap: () => unawaited(_pick(context)),
      ),
    );
  }
}

/// A picked name at a row's end. A row's figure takes the width it needs,
/// so a long name is held to part of the row, on two lines, and cut with
/// its hint: the row's label and chevron keep their room.
class _PickedName extends StatelessWidget {
  const _PickedName(this.name, {required this.rowWidth});

  final String name;
  final double rowWidth;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: rowWidth * 0.4),
    child: MadarClippedText(
      name,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.end,
    ),
  );
}

/// The inventory items to pick from, searchable (the branch feed's rows, so
/// it works offline).
class _PayoutItemSheet extends ConsumerStatefulWidget {
  const _PayoutItemSheet();

  @override
  ConsumerState<_PayoutItemSheet> createState() => _PayoutItemSheetState();
}

class _PayoutItemSheetState extends ConsumerState<_PayoutItemSheet> {
  final TextEditingController _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        MadarField(
          controller: _search,
          placeholder: t('cash.payout_item_search'),
          glyph: MadarGlyph.search,
        ),
        Flexible(
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: _search,
            builder: (context, value, _) {
              List<PayoutItemView> items;
              try {
                items = bridge.payoutItems(query: value.text);
              } on MadarError {
                items = const [];
              }
              return ListView(
                shrinkWrap: true,
                children: [
                  MadarRow(
                    title: t('cash.payout_item_none'),
                    onTap: () => Navigator.of(
                      context,
                    ).pop(const PayoutItemView(id: '', name: '', unit: '')),
                    chevron: false,
                  ),
                  if (items.isEmpty)
                    MadarRow(title: t('cash.payout_item_empty'), chevron: false)
                  else
                    for (final i in items)
                      MadarRow(
                        title: i.name,
                        glyph: MadarGlyph.bag,
                        onTap: () => Navigator.of(context).pop(i),
                        chevron: false,
                      ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Optional: the pay-out is cash handed to an employee for shop purchases,
/// logged for them in Dawam as an expense advance (AV-8).
class _AdvanceToPicker extends ConsumerWidget {
  const _AdvanceToPicker();

  Future<void> _pick(BuildContext context, WidgetRef ref) async {
    final bridge = ref.read(bridgeProvider);
    final notifier = ref.read(cashMovementsProvider.notifier);
    List<BranchPersonView> people;
    try {
      people = await bridge.branchPeople();
    } on MadarError catch (e) {
      notifier.fail(UiText.error(e));
      return;
    }
    if (!context.mounted) return;
    // A list, not a column: a branch can have more people than the sheet
    // has room for, and the amount's keyboard can still be up.
    final picked = await showMadarSheet<BranchPersonView?>(
      context,
      builder: (context) => ListView(
        shrinkWrap: true,
        children: [
          MadarRow(
            title: bridge.tr(key: 'cash.expense_advance_none'),
            onTap: () => Navigator.of(
              context,
            ).pop(const BranchPersonView(employeeId: '', name: '')),
            chevron: false,
          ),
          for (final p in people)
            MadarRow(
              title: p.name,
              glyph: MadarGlyph.user,
              onTap: () => Navigator.of(context).pop(p),
              chevron: false,
            ),
        ],
      ),
    );
    // Dismissed: keep who was there. "None" pops an empty id.
    if (picked == null) return;
    notifier.setAdvanceTo(
      picked.employeeId.isEmpty ? null : picked.employeeId,
      picked.employeeId.isEmpty ? null : picked.name,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final name = ref.watch(
      cashMovementsProvider.select((s) => s.advanceToName),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final picked = name ?? bridge.tr(key: 'cash.expense_advance_none');
        // On a phone set to large text the two do not fit side by side.
        final beside =
            box.maxWidth >= MediaQuery.textScalerOf(context).scale(300);
        return MadarRow(
          title: bridge.tr(key: 'cash.expense_advance'),
          subtitle: bridge.tr(key: 'cash.expense_advance_hint'),
          subtitleLines: beside ? 1 : 6,
          glyph: beside ? MadarGlyph.user : null,
          value: beside ? _PickedName(picked, rowWidth: box.maxWidth) : null,
          below: beside
              ? null
              : Text(
                  picked,
                  style: MadarType.title.copyWith(
                    color: context.madarColors.textPrimary,
                  ),
                ),
          onTap: () => unawaited(_pick(context, ref)),
        );
      },
    );
  }
}

/// A movement's name: what it is, then what it was for.
String cashMovementTitle(MadarBridge bridge, CashMovementView m) {
  final kind = bridge.tr(
    key: switch (m.kind) {
      'safe_drop' => 'cash.kind.safe_drop',
      'correction' => 'cash.kind.correction',
      'pay_in' => 'cash.pay_in',
      'pay_out' => 'cash.pay_out',
      _ => m.amountMinor >= 0 ? 'cash.pay_in' : 'cash.pay_out',
    },
  );
  final note = m.note.trim();
  // A pay-out that says what it was for leads with that (and its item): the
  // core's one rule, as the Z report prints it.
  if (m.payoutType != null) {
    final label = bridge.cashLineLabel(
      payoutType: m.payoutType,
      item: m.payoutItemName,
      note: m.note,
      movedByName: '',
    );
    return '$kind · $label';
  }
  return note.isEmpty ? kind : '$kind · $note';
}

/// This till's movements as ledger rows under a section header that
/// carries the count and the net. [maxRows] caps it (the Till's recent
/// movements) with [onSeeAll] as the header's way to the rest.
class CashLedger extends ConsumerWidget {
  /// Creates the ledger.
  const CashLedger({super.key, this.title, this.maxRows, this.onSeeAll});

  /// The section's name; this till by default.
  final String? title;

  final int? maxRows;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final currency = bridge.currentSession()?.currencyCode ?? '';
    final movements = ref.watch(
      cashMovementsProvider.select((s) => s.movements),
    );
    final loading = ref.watch(cashMovementsProvider.select((s) => s.loading));
    final loadError = ref.watch(
      cashMovementsProvider.select((s) => s.loadError),
    );
    // The net is a sum for the header line, not a business figure — the
    // report's cash in / out are the ones that count. It is still a drawer
    // aggregate, so it goes with the rest without `till.cash_spot_check`.
    final showNet = bridge.tillFiguresVisible();
    var net = 0;
    for (final m in movements) {
      net += m.cashMinor;
    }
    final cap = maxRows;
    final shown = cap == null || movements.length <= cap
        ? movements
        : movements.sublist(0, cap);

    final Widget body;
    if (loadError != null && movements.isEmpty && !loading) {
      body = MadarCard(
        child: SizedBox(
          height: MadarTableMetrics.stateHeight,
          child: ErrorState(
            message: loadError.of(bridge),
            retryLabel: t('history.retry'),
            onRetry: () =>
                unawaited(ref.read(cashMovementsProvider.notifier).load()),
          ),
        ),
      );
    } else if (loading && movements.isEmpty) {
      body = const MadarCard(
        flush: true,
        child: SkeletonScope(child: SkeletonList(count: 2)),
      );
    } else if (movements.isEmpty) {
      body = MadarCard(
        child: EmptyState(
          icon: 'banknote',
          title: t('cash.empty'),
          message: t('cash.empty_message'),
        ),
      );
    } else {
      body = MadarCard.column(
        flush: true,
        children: [
          for (final (i, m) in shown.indexed) ...[
            if (i > 0) const MadarHairline.row(),
            MadarListRow.ledger(
              title: cashMovementTitle(bridge, m),
              meta: [
                if (m.legs.isNotEmpty) moneyLegsText(bridge, m.legs, currency),
                ?m.payout?.status,
                m.movedByName,
                MadarFormat.isolate(bridge.formatStamp(rfc3339: m.createdAt)),
              ].join(' · '),
              // Beside the form the list is narrow: what it was for
              // and what became of it, whole, also beside Fix or History.
              titleLines: 5,
              metaLines: 6,
              minor: m.amountMinor,
              currency: currency,
              struck: m.payout?.struck ?? false,
              trailing: PayoutFixButton.maybe(m.payout),
            ),
          ],
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        MadarSectionHeader(
          text: title ?? t('till.this_shift'),
          trailing: movements.isEmpty
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: Space.sm,
                  children: [
                    Text(
                      showNet
                          ? '${MadarFormat.ltr('${movements.length}')} · '
                                '${t('cash.net')}'
                          : MadarFormat.ltr('${movements.length}'),
                      style: MadarType.bodySm.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                    if (showNet)
                      MoneyText(
                        net,
                        currency: currency,
                        signed: true,
                        style: MadarType.num,
                        color: net < 0 ? colors.danger : colors.success,
                      ),
                    if (onSeeAll != null && movements.length > shown.length)
                      MadarButton(
                        label: t('chrome.see_all'),
                        variant: MadarButtonVariant.ghost,
                        size: MadarButtonSize.compact,
                        onTap: onSeeAll!,
                      ),
                  ],
                ),
        ),
        body,
        PayoutFixNote([for (final m in shown) ?m.payout]),
      ],
    );
  }
}
