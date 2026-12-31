/// Fix or cancel one pay-out (owner, 2026-12-22): a wrong amount is reversed
/// exactly and entered again in one step, a wrong type, item or note is
/// changed, one that never happened is cancelled with a reason. Nothing is
/// deleted, and who did it stays in the history shown here.
///
/// One sheet for every place the till lists pay-outs: the cash ledger and a
/// till's report. What the person may do is on the row, as the server said it;
/// it needs a connection, so with none the button is off and one line says why.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart'
    show MoneyGoesBack, moneyWaysProvider;
import 'package:feature_till/src/cash_in_out_panel.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// `NotifierProviderFamily` is not exported by flutter_riverpod itself.
import 'package:flutter_riverpod/misc.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// What a listed pay-out has to show beside itself.
extension PayoutOffer on PayoutStateView? {
  /// Fix, on or off for want of a connection.
  bool get offersFix => this?.offer == 'ready' || this?.offer == 'offline';

  /// Fix, or the history of one that can't be fixed.
  bool get hasButton => offersFix || (this?.edited ?? false);

  /// A line under the list says why it can't be fixed right now.
  bool get hasNote => this?.offer == 'offline' || this?.offer == 'unsent';
}

/// The row's button: Fix, or History for one that was fixed or cancelled.
class PayoutFixButton extends ConsumerWidget {
  const PayoutFixButton._(this.payout, {required this.tile, this.onDone});

  /// The button, or null when this row has none. [tile] is the 44 glyph tile
  /// of a table's action slot; [onDone] re-reads a list that does not follow
  /// the drawer by itself.
  static Widget? maybe(
    PayoutStateView? payout, {
    bool tile = false,
    Future<void> Function()? onDone,
  }) => payout.hasButton
      ? PayoutFixButton._(payout!, tile: tile, onDone: onDone)
      : null;

  /// The pay-out.
  final PayoutStateView payout;

  /// A glyph tile instead of a worded button.
  final bool tile;

  /// Told after a fix, or after a refusal that means the list is old.
  final Future<void> Function()? onDone;

  Future<void> _open(BuildContext context) async {
    final changed = await showMadarSheet<bool>(
      context,
      builder: (_) => PayoutFixSheet(payout: payout),
    );
    if (changed ?? false) await onDone?.call();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final fix = payout.offersFix;
    final on = payout.offer != 'offline';
    final label = bridge.tr(key: fix ? 'cash.fix.open' : 'cash.fix.history');
    final glyph = fix ? MadarGlyph.edit : MadarGlyph.clock;
    void open() => unawaited(_open(context));
    if (tile) {
      return MadarGlyphTile(
        glyph: glyph,
        semanticLabel: label,
        enabled: on,
        onTap: open,
      );
    }
    return MadarButton(
      label: label,
      variant: MadarButtonVariant.outline,
      size: MadarButtonSize.compact,
      enabled: on,
      tooltip: on ? null : bridge.tr(key: 'cash.fix.offline'),
      onTap: open,
    );
  }
}

/// Why a listed pay-out can't be fixed right now, once under the list.
class PayoutFixNote extends ConsumerWidget {
  /// Creates the note over the listed [payouts].
  const PayoutFixNote(this.payouts, {super.key});

  /// The list's pay-outs.
  final List<PayoutStateView> payouts;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    bool any(String offer) => payouts.any((p) => p.offer == offer);
    final lines = [
      if (any('offline')) bridge.tr(key: 'cash.fix.offline'),
      if (any('unsent')) bridge.tr(key: 'cash.fix.unsent'),
    ];
    if (lines.isEmpty) return const SizedBox.shrink();
    return Text(
      lines.join('\n'),
      style: MadarType.bodySm.copyWith(
        color: context.madarColors.textSecondary,
      ),
    );
  }
}

/// What the sheet is doing.
@immutable
class PayoutFixState {
  /// Creates the state.
  const PayoutFixState({
    required this.want,
    this.cancelling = false,
    this.reason = '',
    this.busy = false,
    this.error,
    this.history,
    this.historyError,
  });

  /// The pay-out as the person wants it.
  final PayoutFields want;

  /// The second step: cancel it, and why.
  final bool cancelling;

  /// Why it is cancelled.
  final String reason;

  /// Waiting for the server.
  final bool busy;

  /// Why the last press did nothing. Pressing again is the same act.
  final UiText? error;

  /// Who changed it before, oldest first; null while it loads.
  final List<PayoutEditView>? history;

  /// Why the history could not be read.
  final UiText? historyError;

  /// Copies with the given overrides (nullables clear through the sentinel).
  PayoutFixState copyWith({
    PayoutFields? want,
    bool? cancelling,
    String? reason,
    bool? busy,
    Object? error = _unset,
    List<PayoutEditView>? history,
    Object? historyError = _unset,
  }) => PayoutFixState(
    want: want ?? this.want,
    cancelling: cancelling ?? this.cancelling,
    reason: reason ?? this.reason,
    busy: busy ?? this.busy,
    error: error == _unset ? this.error : error as UiText?,
    history: history ?? this.history,
    historyError: historyError == _unset
        ? this.historyError
        : historyError as UiText?,
  );
}

const Object _unset = Object();

/// The sheet's controller: the draft, the one press, the history.
class PayoutFixNotifier extends Notifier<PayoutFixState> {
  /// Creates the notifier for one [payout].
  PayoutFixNotifier(this.payout);

  /// The pay-out as the list showed it.
  final PayoutStateView payout;

  bool _disposed = false;
  late MadarBridge _bridge;

  @override
  PayoutFixState build() {
    _bridge = ref.read(bridgeProvider);
    ref.onDispose(() => _disposed = true);
    if (payout.edited) unawaited(Future<void>.microtask(loadHistory));
    return PayoutFixState(want: payout.fields);
  }

  void _want({
    int? amountMinor,
    String? payoutType,
    (String?, String?)? item,
    String? note,
    List<MoneyLeg>? legs,
  }) {
    final w = state.want;
    state = state.copyWith(
      error: null,
      want: PayoutFields(
        amountMinor: amountMinor ?? w.amountMinor,
        payoutType: payoutType ?? w.payoutType,
        payoutItemId: item == null ? w.payoutItemId : item.$1,
        payoutItemName: item == null ? w.payoutItemName : item.$2,
        note: note ?? w.note,
        legs: legs ?? w.legs,
      ),
    );
  }

  /// How it was paid; none is all cash.
  void setLegs(List<MoneyLeg> legs) => _want(legs: legs);

  /// The cash that really left.
  void setAmount(int minor) => _want(amountMinor: minor);

  /// What it was for.
  void setType(String type) => _want(payoutType: type);

  /// The item a stock purchase bought, or none.
  void setItem(String? id, String? name) => _want(item: (id, name));

  /// The note.
  void setNote(String note) => _want(note: note);

  /// To the cancel step and back.
  void setCancelling({required bool on}) =>
      state = state.copyWith(cancelling: on, error: null);

  /// Why it is cancelled.
  void setReason(String reason) =>
      state = state.copyWith(reason: reason, error: null);

  /// Read who changed it before.
  Future<void> loadHistory() async {
    state = state.copyWith(historyError: null);
    try {
      final edits = await _bridge.payoutHistory(
        tillId: payout.tillId,
        movementId: payout.movementId,
      );
      if (!_disposed) state = state.copyWith(history: edits);
    } on MadarError catch (e) {
      if (!_disposed) state = state.copyWith(historyError: UiText.error(e));
    } on Exception catch (_) {
      if (!_disposed) {
        state = state.copyWith(historyError: const UiText.key('err.generic'));
      }
    }
  }

  /// Save, or cancel it. True when the sheet is finished with: done, or the
  /// list it was opened from is old (the toast says which).
  Future<bool> send() async {
    if (state.busy) return false;
    state = state.copyWith(busy: true, error: null);
    final toast = ref.read(appToastProvider.notifier);
    final shell = ref.read(shellProvider.notifier);
    final drawer = ref.read(drawerTickProvider.notifier);
    try {
      final out = state.cancelling
          ? await _bridge.cancelPayout(
              tillId: payout.tillId,
              movementId: payout.movementId,
              reason: state.reason.trim(),
            )
          : await _bridge.fixPayout(
              tillId: payout.tillId,
              movementId: payout.movementId,
              seen: payout.fields,
              want: state.want,
            );
      toast.show(
        out.message,
        tone: out.done ? ChipTone.success : ChipTone.warning,
        icon: out.done ? 'checkmark.circle' : 'exclamationmark.triangle',
      );
      // The drawer's expected cash follows: every figure of it re-reads.
      shell.refresh();
      drawer.bump();
      return true;
    } on MadarError catch (e) {
      if (!_disposed) {
        state = state.copyWith(busy: false, error: UiText.error(e));
      }
    } on Exception catch (_) {
      if (!_disposed) {
        state = state.copyWith(
          busy: false,
          error: const UiText.key('err.generic'),
        );
      }
    }
    return false;
  }
}

/// The sheet's state, per pay-out shown (gone with the sheet).
final NotifierProviderFamily<PayoutFixNotifier, PayoutFixState, PayoutStateView>
payoutFixProvider = NotifierProvider.autoDispose
    .family<PayoutFixNotifier, PayoutFixState, PayoutStateView>(
      PayoutFixNotifier.new,
    );

/// Below this height the title, one field and the buttons do not fit at once.
const double _shortSheet = 340;

/// The sheet: amount, type, item and note with one Save, "Cancel this
/// pay-out", and the history. Pops true when the list should be read again.
class PayoutFixSheet extends ConsumerStatefulWidget {
  /// Creates the sheet for [payout].
  const PayoutFixSheet({required this.payout, super.key});

  /// The pay-out as the list showed it.
  final PayoutStateView payout;

  @override
  ConsumerState<PayoutFixSheet> createState() => _PayoutFixSheetState();
}

class _PayoutFixSheetState extends ConsumerState<PayoutFixSheet> {
  late final TextEditingController _note = TextEditingController(
    text: widget.payout.fields.note,
  );
  final TextEditingController _reason = TextEditingController();

  String get _ways => 'pay-out:${widget.payout.movementId}';

  @override
  void initState() {
    super.initState();
    if (!widget.payout.canFixAmount) return;
    unawaited(
      Future<void>.microtask(() {
        if (!mounted) return;
        final was = widget.payout.fields;
        final ways = ref.read(moneyWaysProvider(_ways).notifier);
        was.legs.isEmpty
            ? ways.startWithCash(was.amountMinor)
            : ways.start(was.legs);
      }),
    );
  }

  @override
  void dispose() {
    _note.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final done = await ref
        .read(payoutFixProvider(widget.payout).notifier)
        .send();
    if (done && mounted) MadarSheet.close<bool>(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final payout = widget.payout;
    final state = ref.watch(payoutFixProvider(payout));
    final notifier = ref.read(payoutFixProvider(payout).notifier);
    final currency = bridge.currentSession()?.currencyCode ?? '';
    final amount = bridge.formatMoney(
      minor: payout.fields.amountMinor,
      currency: currency,
      signed: false,
    );
    final fixing = payout.offer == 'ready';
    final cancelling = state.cancelling;
    final ways = ref.watch(moneyWaysProvider(_ways));
    ref
      ..listen(
        payoutFixProvider(payout).select((s) => s.want.amountMinor),
        (_, minor) =>
            ref.read(moneyWaysProvider(_ways).notifier).setAmount(minor),
      )
      ..listen(moneyWaysProvider(_ways), (_, now) {
        final legs = now.legs;
        // Opened, not changed: nothing to save yet.
        if (legs == null || now.amountMinor <= 0) return;
        notifier.setLegs(now.cashOnly ? const [] : legs);
      });
    final ready = cancelling
        ? state.reason.trim().isNotEmpty
        : (!payout.canFixAmount || ways.methods.isEmpty || ways.legs != null) &&
              bridge.payoutFixReady(seen: payout.fields, want: state.want);

    final form = <Widget>[
      if (cancelling)
        MadarField(
          key: const ValueKey('reason'),
          controller: _reason,
          placeholder: t('cash.fix.reason'),
          kind: MadarFieldKind.note,
          autofocus: true,
          onChanged: notifier.setReason,
        )
      else if (fixing) ...[
        if (payout.canFixAmount)
          MadarAmountField(
            amountMinor: state.want.amountMinor,
            onAmountMinor: notifier.setAmount,
            currencyCode: currency,
          )
        else ...[
          MadarRow(
            title: t('cash.amount'),
            value: MoneyText(
              payout.fields.amountMinor,
              currency: currency,
              color: colors.textPrimary,
            ),
          ),
          if (payout.amountLock case final why?)
            Text(
              why,
              style: MadarType.bodySm.copyWith(color: colors.textSecondary),
            ),
        ],
        if (payout.canFixAmount && ways.methods.length > 1)
          MoneyGoesBack(
            sheet: _ways,
            title: t('cash.paid_by'),
            enabled: !state.busy,
          ),
        if (payout.canFixLabels) ...[
          PayoutTypeChips(
            picked: state.want.payoutType,
            onPick: notifier.setType,
          ),
          if (!kEdition && state.want.payoutType == 'stock_purchase')
            PayoutItemPicker(
              name: state.want.payoutItemName,
              onPick: notifier.setItem,
            ),
          MadarSectionHeader(text: t('cash.note')),
          MadarField(
            key: const ValueKey('note'),
            controller: _note,
            placeholder: t('cash.note_hint'),
            kind: MadarFieldKind.note,
            glyph: MadarGlyph.note,
            onChanged: notifier.setNote,
          ),
        ],
      ] else ...[
        Text(
          amount,
          style: MadarType.money.struck.copyWith(color: colors.textMuted),
        ),
        if (payout.status case final status?)
          Text(
            status,
            style: MadarType.body.copyWith(color: colors.textPrimary),
          ),
      ],
      if (payout.edited && !cancelling)
        _History(state: state, onRetry: notifier.loadHistory),
      if (state.error case final error?)
        NoticeBanner(
          text: error.of(bridge),
          tone: ChipTone.danger,
          icon: 'exclamationmark.circle',
        ),
    ];

    final fields = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: form,
    );
    Widget sheet({required bool short}) => Padding(
      padding: const EdgeInsetsDirectional.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          Text(
            cancelling
                ? t('cash.fix.cancel_title').replaceAll('{amount}', amount)
                : t(fixing ? 'cash.fix.title' : 'cash.fix.history'),
            style: MadarType.h3.copyWith(color: colors.textPrimary),
          ),
          if (fixing)
            Text(
              t(cancelling ? 'cash.fix.cancel_hint' : 'cash.fix.hint'),
              style: MadarType.body.copyWith(color: colors.textSecondary),
            ),
          if (short)
            fields
          else
            Flexible(child: SingleChildScrollView(child: fields)),
          if (fixing)
            MadarButton(
              label: t(cancelling ? 'cash.fix.cancel' : 'common.save'),
              variant: cancelling
                  ? MadarButtonVariant.danger
                  : MadarButtonVariant.primary,
              loading: state.busy,
              enabled: ready,
              onTap: () => unawaited(_send()),
            ),
          if (cancelling)
            MadarButton(
              label: t('common.back'),
              variant: MadarButtonVariant.outline,
              enabled: !state.busy,
              onTap: () => notifier.setCancelling(on: false),
            )
          else if (fixing && payout.canFixAmount)
            MadarButton(
              label: t('cash.fix.cancel'),
              variant: MadarButtonVariant.ghost,
              enabled: !state.busy,
              onTap: () => notifier.setCancelling(on: true),
            ),
        ],
      ),
    );
    // The form scrolls between its title and its buttons, so Save stays in
    // reach. With the keyboard up on a small till there is no room for that:
    // the whole sheet scrolls.
    return LayoutBuilder(
      builder: (context, box) => box.maxHeight < _shortSheet
          ? SingleChildScrollView(child: sheet(short: true))
          : sheet(short: false),
    );
  }
}

/// Who changed it, when, and from what to what: oldest first.
class _History extends ConsumerWidget {
  const _History({required this.state, required this.onRetry});

  final PayoutFixState state;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final edits = state.history;
    final error = state.historyError;
    final quiet = MadarType.bodySm.copyWith(color: colors.textSecondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        MadarSectionHeader(text: t('cash.fix.history')),
        if (error != null)
          Row(
            spacing: Space.md,
            children: [
              Expanded(child: Text(error.of(bridge), style: quiet)),
              MadarButton(
                label: t('history.retry'),
                variant: MadarButtonVariant.ghost,
                size: MadarButtonSize.compact,
                onTap: () => unawaited(onRetry()),
              ),
            ],
          )
        else if (edits == null)
          const SkeletonScope(child: SkeletonList(count: 1))
        else
          for (final e in edits)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.xs,
              children: [
                Text(
                  '${e.editedByName} · '
                  '${MadarFormat.isolate(bridge.formatStamp(rfc3339: e.editedAt))}',
                  style: quiet,
                ),
                if (e.cancelled case final words?)
                  Text(
                    words,
                    style: MadarType.body.copyWith(color: colors.textPrimary),
                  ),
                for (final c in e.changes)
                  Text.rich(
                    TextSpan(
                      style: MadarType.body.copyWith(color: colors.textPrimary),
                      children: [
                        TextSpan(text: '${c.label}: ', style: quiet),
                        TextSpan(
                          text: MadarFormat.isolate(c.from),
                          style: TextStyle(color: colors.textMuted).struck,
                        ),
                        TextSpan(text: ' ${t('cash.fix.to')} ', style: quiet),
                        TextSpan(text: MadarFormat.isolate(c.to)),
                      ],
                    ),
                  ),
              ],
            ),
      ],
    );
  }
}
