/// Close till — count the drawer and end the till.
///
/// On the spec (docs/design/SPEC.md §15): pushed, full width. The expected
/// cash as a ledger — the float, what came in, what went out — adding up to
/// the figure the count is checked against; the count as a form (blank until
/// something is typed — a blank count is not a drawer short by the whole
/// float); the difference named in the core's words with a reason required
/// when it is off; and, once closed, the Z report offered before the page
/// goes. Wide pages lay the two side by side; narrower ones stack them.
///
/// State lives in [closeTillProvider].
///
/// Not here, on purpose: "Suggested safe drop" (no standard float on the
/// wire).
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_till/src/cash_spot_screen.dart';
import 'package:feature_till/src/held_orders_close_step.dart';
import 'package:feature_till/src/riders_close_step.dart';
import 'package:feature_till/src/till_closed_sheet.dart';
import 'package:feature_till/src/till_providers.dart';
import 'package:feature_till/src/till_report_sheet.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// The count column beside the ledger (SPEC §3's form width).
const double _countWidth = 560;

/// The ledger keeps at least this much beside the count; below it they stack.
const double _ledgerMinWidth = 360;

/// The end-of-day drawer count, pushed over the shell; the header's back
/// pops it via `Navigator.maybePop`.
class CloseTillScreen extends ConsumerStatefulWidget {
  /// Creates the close-till screen.
  const CloseTillScreen({super.key});

  @override
  ConsumerState<CloseTillScreen> createState() => _CloseTillScreenState();
}

class _CloseTillScreenState extends ConsumerState<CloseTillScreen> {
  /// Closing note / discrepancy-reason text — widget-local ephemera.
  final TextEditingController _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  /// Enter on a computer: the same close, asked first. Closing locks the
  /// till, and an Enter is easily pressed.
  Future<void> _closeFromKey() async {
    final bridge = ref.bridge;
    final go = await showMadarConfirm(
      context,
      title: bridge.tr(key: 'till.close_title'),
      body: bridge.tr(key: 'till.close_hint'),
      confirmLabel: bridge.tr(key: 'till.close_title'),
      cancelLabel: bridge.tr(key: 'common.cancel'),
    );
    if (go && mounted) await _close();
  }

  Future<void> _close() async {
    // Capture the shell hand-off up front: a successful close pops this
    // route, which disposes this widget's ref.
    final shell = ref.read(shellProvider.notifier);
    final notifier = ref.read(closeTillProvider.notifier);
    final bridge = ref.bridge;
    // Held orders still parked on this device: say which, before anything else.
    if (!await confirmHeldOrdersBeforeClose(context, ref) || !mounted) return;
    // Riders still out: say who has what. Their money waits for the next till.
    if (!await confirmRidersOutBeforeClose(context, ref) || !mounted) return;
    // The branch's last open till: say what stays open behind it. It never
    // blocks — bills belong to the branch, and the next till settles them.
    final warning = ref.read(closeTillProvider).preview?.lastTillWarning;
    if (warning != null && ref.read(closeTillProvider).canClose) {
      final currency = bridge.currentSession()?.currencyCode ?? '';
      final amount = bridge.formatMoney(
        minor: warning.openBillsAmountMinor,
        currency: currency,
        signed: false,
      );
      final go = await showMadarConfirm(
        context,
        title: bridge.tr(key: 'till.last_till_title'),
        body: bridge
            .tr(key: 'till.last_till_body')
            .replaceAll('{bills}', MadarFormat.ltr('${warning.openBillsCount}'))
            .replaceAll('{amount}', amount)
            .replaceAll(
              '{tables}',
              MadarFormat.ltr('${warning.seatedTablesCount}'),
            ),
        confirmLabel: bridge.tr(key: 'till.close_anyway'),
        cancelLabel: bridge.tr(key: 'common.cancel'),
      );
      if (!go || !mounted) return;
    }
    // The rule and the count, read BEFORE the close: it ends the session's
    // till, and the person who closes decides what they see (Release D, A1).
    // The close needs a typed count, so there is always one to show.
    final hide = bridge.tillCloseReport() == 'hide';
    final counted = ref.read(closeTillProvider).countedMinor;
    final till = ref.read(shellProvider).till;
    // The close changes the core's till row, and the shell may hear of it, and
    // take this page away, before the close has answered. What the teller is
    // owed after it is shown over the app, so it does not need the page.
    final app = Navigator.of(context, rootNavigator: true);
    final ok = await notifier.close(note: _note.text, leaveHeldOpen: true);
    if (!ok || !app.mounted) return;
    if (hide && counted != null) {
      // Blind: "Till closed" and the teller's own count, never the expected
      // cash or the difference. The manager reads the full report on the
      // dashboard, and the till history is unchanged.
      await showMadarSheet<void>(
        app.context,
        size: SheetSize.hug,
        maxWidth: 480,
        builder: (_) => TillClosedSheet(countedMinor: counted, till: till),
      );
    } else if (till != null) {
      // The Z report is the close's paper trail: offer it — print or read —
      // before the page goes, from the CLOSED till's own report.
      await showMadarSheet<void>(
        app.context,
        size: SheetSize.large,
        maxWidth: TillReportSheet.width,
        builder: (_) => TillReportSheet(tillId: till.id, closed: true),
      );
    }
    // Dismiss the page first, then let the shell re-read `app_route()`.
    if (mounted) await Navigator.of(context).maybePop();
    shell.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    // The till being closed — the shell's, the one owner.
    final till = ref.watch(shellProvider.select((s) => s.till));
    final orderCount = ref.watch(closeTillProvider.select((s) => s.orderCount));

    final subtitle = [
      if (till?.deviceCode case final code?) MadarFormat.ltr(code),
      if (till != null) till.tellerName,
      if (till != null)
        '${t('till.open_since')} ${MadarFormat.isolate(bridge.formatStamp(rfc3339: till.openedAt))}',
      if (orderCount != null)
        '${MadarFormat.ltr('$orderCount')} ${t('till.orders')}',
    ].join(' · ');

    final expected = _Expected(
      onCashSpot: () => unawaited(openCashSpot(context, ref)),
      onShowFigures: () async {
        final notifier = ref.read(closeTillProvider.notifier);
        final figures = await unlockCloseFigures(context, ref);
        if (figures != null) notifier.showFigures(figures);
      },
    );
    // Money in this drawer that was taken twice: how much, and why. It never
    // holds the close up.
    final second = [
      for (final p in bridge.paidTwice())
        if (p.tillId == till?.id && p.certain && p.cashMinor > 0)
          NoticeBanner(
            key: ValueKey('close.second.${p.id}'),
            text: p.short,
            icon: 'exclamationmark.circle',
          ),
    ];
    final count = _Count(
      note: _note,
      onClose: () => unawaited(_close()),
      onEnter: () => unawaited(_closeFromKey()),
    );

    return MadarPageScaffold(
      title: t('till.close_title'),
      subtitle: subtitle.isEmpty ? null : subtitle,
      width: MadarContentWidth.full,
      body: LayoutBuilder(
        builder: (context, c) {
          final side =
              context.madarLayout.isTablet &&
              c.maxWidth - _countWidth - Space.lg >= _ledgerMinWidth;
          if (!side) {
            return ListView(
              padding: const EdgeInsetsDirectional.only(bottom: Space.xl),
              children: [
                for (final notice in second) ...[
                  notice,
                  const SizedBox(height: Space.md),
                ],
                expected,
                const SizedBox(height: Space.xl),
                count,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.lg,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsetsDirectional.only(bottom: Space.xl),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: Space.md,
                    children: [...second, expected],
                  ),
                ),
              ),
              SizedBox(
                width: _countWidth,
                child: SingleChildScrollView(
                  padding: const EdgeInsetsDirectional.only(bottom: Space.xl),
                  child: count,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The expected cash and how it was reached: the float and what came in
/// (+), what went out (−), adding up to the expected figure. Cash sales is
/// the core's remainder, so the lines always sum — offline too.
class _Expected extends ConsumerWidget {
  const _Expected({required this.onCashSpot, required this.onShowFigures});

  /// Opens Cash spot (a PIN first when needed).
  final VoidCallback onCashSpot;

  /// Blind close: a one-time PIN shows the expected figures before closing.
  final VoidCallback onShowFigures;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final currency = bridge.currentSession()?.currencyCode ?? '';
    final r = ref.watch(closeTillProvider.select((s) => s.report));
    final offline = ref.watch(
      tillConnectionProvider.select((c) => c.isOffline),
    );
    final loadError = ref.watch(closeTillProvider.select((s) => s.loadError));
    final notifier = ref.read(closeTillProvider.notifier);

    final blind = ref.watch(closeTillProvider.select((s) => s.blind));
    final figures = ref.watch(closeTillProvider.select((s) => s.figures));
    final cashSpot = MadarButton(
      label: t('spot.button'),
      glyph: MadarGlyph.wallet,
      variant: MadarButtonVariant.secondary,
      onTap: onCashSpot,
    );

    final Widget card;
    if (blind) {
      // Blind count: no expected figure until a PIN unlocks one look.
      card = MadarCard.column(
        children: [
          if (figures == null)
            Text(
              t('spot.blind_hint'),
              style: MadarType.body.copyWith(
                color: context.madarColors.textSecondary,
              ),
            )
          else
            for (final m in figures.methods)
              MadarSummaryLine(
                label: m.isCash ? t('till.expected_cash') : m.label,
                minor: m.systemTotalMinor,
                currency: currency,
                emphasis: m.isCash,
              ),
          Row(
            spacing: Space.md,
            children: [
              if (figures == null)
                Expanded(
                  child: MadarButton(
                    label: t('spot.show_figures'),
                    glyph: MadarGlyph.receipt,
                    variant: MadarButtonVariant.secondary,
                    onTap: onShowFigures,
                  ),
                ),
              Expanded(child: cashSpot),
            ],
          ),
        ],
      );
    } else if (r == null && loadError != null) {
      card = MadarCard(
        child: SizedBox(
          height: MadarTableMetrics.stateHeight,
          child: ErrorState(
            message: loadError.of(bridge),
            retryLabel: t('history.retry'),
            onRetry: () => unawaited(notifier.retry()),
          ),
        ),
      );
    } else if (r == null) {
      card = const MadarCard(
        flush: true,
        child: SkeletonScope(child: SkeletonList(count: 4)),
      );
    } else {
      final cashSales = bridge.tillCashSalesMinor(report: r);
      card = MadarCard.column(
        flush: true,
        children: [
          MadarListRow.ledger(
            title: t('till.opening_float'),
            minor: r.openingCashMinor,
            currency: currency,
          ),
          const MadarHairline.row(),
          MadarListRow.ledger(
            title: t('till.cash_sales'),
            minor: cashSales,
            currency: currency,
          ),
          if (r.cashTipsMinor > 0) ...[
            const MadarHairline.row(),
            MadarListRow.ledger(
              title: t('till.cash_tips'),
              minor: r.cashTipsMinor,
              currency: currency,
            ),
          ],
          if (r.cashInRefundedSalesMinor > 0) ...[
            const MadarHairline.row(),
            MadarListRow.ledger(
              title: t('till.cash_in_refunded'),
              minor: r.cashInRefundedSalesMinor,
              currency: currency,
            ),
          ],
          if (r.cashInMinor > 0) ...[
            const MadarHairline.row(),
            MadarListRow.ledger(
              title: t('till.paid_in'),
              minor: r.cashInMinor,
              currency: currency,
            ),
          ],
          if (r.cashOutMinor > 0) ...[
            const MadarHairline.row(),
            MadarListRow.ledger(
              title: t('till.paid_out'),
              minor: -r.cashOutMinor,
              currency: currency,
            ),
          ],
          if (r.refundsIssuedCashMinor > 0) ...[
            const MadarHairline.row(),
            MadarListRow.ledger(
              title: t('till.refunds_cash'),
              minor: -r.refundsIssuedCashMinor,
              currency: currency,
            ),
          ],
          if (r.voidsIssuedCashMinor > 0) ...[
            const MadarHairline.row(),
            MadarListRow.ledger(
              title: t('till.voids_by_line'),
              minor: -r.voidsIssuedCashMinor,
              currency: currency,
            ),
          ],
          const MadarHairline.row(),
          Padding(
            padding: const EdgeInsetsDirectional.symmetric(
              horizontal: Space.card,
              vertical: Space.sm,
            ),
            child: Column(
              children: [
                MadarSummaryLine(
                  label: t('till.expected_cash'),
                  minor: r.expectedCashMinor,
                  currency: currency,
                  emphasis: true,
                ),
                // Told, not taken off: a voided sale was never in the figure.
                if (r.voidedAmountMinor > 0)
                  MadarSummaryLine(
                    label: t('history.voided'),
                    minor: r.voidedAmountMinor,
                    currency: currency,
                    muted: true,
                  ),
              ],
            ),
          ),
          const MadarHairline.row(),
          Padding(
            padding: const EdgeInsetsDirectional.all(Space.card),
            child: cashSpot,
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        MadarSectionHeader(
          text: t('till.expected_cash'),
          trailing: r != null && !r.fromServer
              ? MadarStatusPill(
                  MadarStatus(
                    t(offline ? 'chrome.offline' : 'till.unconfirmed'),
                    tone: MadarTone.warning,
                  ),
                )
              : null,
        ),
        card,
      ],
    );
  }
}

/// The count: the amount (blank until typed), the difference in words, the
/// reason (required when off), what closing does, the error beside the
/// action, and the one red button.
class _Count extends ConsumerWidget {
  const _Count({
    required this.note,
    required this.onClose,
    required this.onEnter,
  });

  final TextEditingController note;
  final VoidCallback onClose;

  /// Enter on a computer: Close till, asked first.
  final VoidCallback onEnter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final currency = bridge.currentSession()?.currencyCode ?? '';
    final countedMinor = ref.watch(
      closeTillProvider.select((s) => s.countedMinor),
    );
    final expectedMinor = ref.watch(
      closeTillProvider.select((s) => s.report?.expectedCashMinor),
    );
    final busy = ref.watch(closeTillProvider.select((s) => s.busy));
    final error = ref.watch(closeTillProvider.select((s) => s.error));
    final canClose = ref.watch(closeTillProvider.select((s) => s.canClose));
    // What the count means is the core's: `pending` until a count is entered.
    final check = expectedMinor == null
        ? null
        : bridge.closeCountCheck(
            expectedMinor: expectedMinor,
            countedMinor: countedMinor,
          );
    final diff = check == null || !check.entered ? null : check.varianceMinor;
    final needsReason = check?.needsReason ?? false;

    final verdict = switch (diff) {
      null => null,
      0 => MadarStatus(t('till.drawer_matches'), tone: MadarTone.success),
      > 0 => MadarStatus(t('till.drawer_over'), tone: MadarTone.warning),
      _ => MadarStatus(t('till.drawer_short'), tone: MadarTone.danger),
    };

    // On a computer Enter closes the till, from the count too, asked first.
    return MadarEnterKey(
      onEnter: canClose && !busy ? onEnter : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          MadarSectionHeader(text: t('till.counted_cash')),
          MadarCard.column(
            children: [
              MadarAmountField(
                key: const ValueKey('close-count'),
                amountMinor: countedMinor,
                onAmount: (v) =>
                    ref.read(closeTillProvider.notifier).setCounted(v),
                currencyCode: currency,
                autofocus: true,
              ),
              if (verdict != null)
                Row(
                  spacing: Space.md,
                  children: [
                    MadarStatusPill(verdict),
                    if (diff != 0)
                      MoneyText(
                        diff!.abs(),
                        currency: currency,
                        style: MadarType.numMd,
                        color: verdict.tone.color(colors),
                      ),
                    const Spacer(),
                    // Gone once the reason is typed.
                    if (needsReason)
                      Flexible(
                        flex: 4,
                        child: ValueListenableBuilder(
                          valueListenable: note,
                          builder: (context, typed, _) => Visibility(
                            visible: typed.text.trim().isEmpty,
                            child: Text(
                              t('till.reason_required'),
                              textAlign: TextAlign.end,
                              style: MadarType.bodySm.copyWith(
                                color: verdict.tone.color(colors),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              MadarField(
                controller: note,
                onChanged: (_) =>
                    ref.read(closeTillProvider.notifier).changed(),
                kind: MadarFieldKind.note,
                placeholder: switch (diff) {
                  null || 0 => t('till.cash_note'),
                  < 0 => t('till.why_short'),
                  _ => t('till.why_over'),
                },
                glyph: needsReason ? MadarGlyph.alertCircle : MadarGlyph.note,
              ),
            ],
          ),
          const _MethodChecks(),
          MadarCard.column(
            children: [
              Text(
                t('till.close_hint'),
                style: MadarType.bodySm.copyWith(color: colors.textSecondary),
              ),
              if (error != null)
                NoticeBanner(
                  text: error.of(bridge),
                  tone: ChipTone.danger,
                  icon: 'exclamationmark.circle',
                ),
              MadarButton(
                label: t('till.close_title'),
                glyph: MadarGlyph.lock,
                variant: MadarButtonVariant.danger,
                loading: busy,
                enabled: canClose || busy,
                tooltip: expectedMinor == null
                    ? t('chrome.syncing')
                    : countedMinor == null
                    ? t('till.count_required')
                    : null,
                onTap: onClose,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Every non-cash method used on this till, each ticked Checked or given
/// the amount the teller sees and a note. The cash row is the count above.
class _MethodChecks extends ConsumerWidget {
  const _MethodChecks();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final methods = ref.watch(
      closeTillProvider.select((s) => s.methodsToCheck),
    );
    if (methods.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        const SizedBox(height: Space.sm),
        MadarSectionHeader(text: t('till.reconcile_title')),
        MadarCard.column(
          flush: true,
          children: [
            for (final (i, m) in methods.indexed) ...[
              if (i > 0) const MadarHairline.row(),
              _MethodCheckForm(method: m),
            ],
          ],
        ),
        const SizedBox(height: Space.sm),
      ],
    );
  }
}

class _MethodCheckForm extends ConsumerStatefulWidget {
  const _MethodCheckForm({required this.method});

  final CloseTillMethodView method;

  @override
  ConsumerState<_MethodCheckForm> createState() => _MethodCheckFormState();
}

class _MethodCheckFormState extends ConsumerState<_MethodCheckForm> {
  final TextEditingController _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final m = widget.method;
    final currency = bridge.currentSession()?.currencyCode ?? '';
    final check = ref.watch(
      closeTillProvider.select((s) => s.checkFor(m.method)),
    );
    final attempted = ref.watch(closeTillProvider.select((s) => s.attempted));
    final blind = ref.watch(closeTillProvider.select((s) => s.blind));
    final notifier = ref.read(closeTillProvider.notifier);
    final needsNote = attempted && (check.missingNote || check.missingAmount);

    return Semantics(
      container: true,
      label: m.label,
      child: Padding(
        padding: const EdgeInsetsDirectional.all(Space.card),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.md,
          children: [
            Row(
              spacing: Space.md,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MadarClippedText(
                        m.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MadarType.title.copyWith(
                          color: colors.textPrimary,
                        ),
                      ),
                      MadarClippedText(
                        // A blind count sees no figure and no count: the core
                        // zeroes both without `till.cash_spot_check`.
                        blind
                            ? t('till.reconcile_system')
                            : '${t('till.reconcile_system')} · '
                                  '${MadarFormat.ltr('${m.orderCount}')} '
                                  '${t('till.orders')}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MadarType.bodySm.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!blind)
                  MoneyText(
                    m.systemTotalMinor,
                    currency: currency,
                    style: MadarType.numMd,
                  ),
              ],
            ),
            if (blind)
              MadarAmountField(
                key: ValueKey('counted-${m.method}'),
                amountMinor: check.amountMinor,
                onAmount: (v) => notifier.countMethod(m.method, v),
                currencyCode: currency,
              )
            else
              MadarSegmented<String>(
                value: check.status ?? '',
                items: [
                  MadarSegmentItem('checked', t('till.reconcile_checked')),
                  MadarSegmentItem('disagreed', t('till.reconcile_disagree')),
                ],
                onChanged: (v) => v == 'checked'
                    ? notifier.markChecked(m.method)
                    : notifier.markDisagreed(m.method),
              ),
            if (check.disagrees) ...[
              MadarAmountField(
                key: ValueKey('declared-${m.method}'),
                amountMinor: check.amountMinor,
                onAmount: (v) => notifier.setDeclared(m.method, v),
                currencyCode: currency,
              ),
              MadarField(
                key: ValueKey('note-${m.method}'),
                controller: _note,
                placeholder: t('till.reconcile_note'),
                kind: MadarFieldKind.note,
                glyph: needsNote ? MadarGlyph.alertCircle : MadarGlyph.note,
                onChanged: (v) => notifier.setMethodNote(m.method, v),
              ),
            ],
            if (needsNote)
              Text(
                t('till.reconcile_note_required'),
                style: MadarType.bodySm.copyWith(color: colors.danger),
              ),
          ],
        ),
      ),
    );
  }
}
