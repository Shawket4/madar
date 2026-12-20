/// Payables' words and small shared widgets: the labels codes read as, the
/// status pills, a document's "who and where" second line, and the money
/// cells the tables share.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        DocKind,
        DocStatus,
        DueGroup,
        LedgerKind,
        PayState,
        PaymentMethod,
        PaymentStatus,
        PoRef,
        SupplierDoc;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';

import '../purchasing/purchasing_data.dart' show poReference;

// ── Words ──────────────────────────────────────────────────────────────────

String payStateLabel(Translator t, PayState s) =>
    t('payables.payState.${s.value}', defaultValue: s.value);

String docStatusLabel(Translator t, DocStatus s) =>
    t('payables.status.${s.value}', defaultValue: s.value);

String paymentStatusLabel(Translator t, PaymentStatus s) =>
    t('payables.status.${s.value}', defaultValue: s.value);

String docKindLabel(Translator t, DocKind k) =>
    t('payables.kind.${k.value}', defaultValue: k.value);

String ledgerKindLabel(Translator t, LedgerKind k) =>
    t('payables.kind.${k.value}', defaultValue: k.value);

String methodLabel(Translator t, PaymentMethod m) =>
    t('payables.method.${m.value}', defaultValue: m.value);

String dueGroupLabel(Translator t, DueGroup g) => switch (g) {
  DueGroup.overdue => t('payables.schedule.overdue'),
  DueGroup.thisWeek => t('payables.schedule.thisWeek'),
  DueGroup.nextWeek => t('payables.schedule.nextWeek'),
  DueGroup.later => t('payables.schedule.later'),
  _ => g.value,
};

// ── Tones ──────────────────────────────────────────────────────────────────

DashTone payStateTone(PayState s) => switch (s) {
  PayState.notPaid => DashTone.warning,
  PayState.partial => DashTone.accent,
  PayState.paid => DashTone.success,
  _ => DashTone.neutral,
};

DashTone docStatusTone(DocStatus s) => switch (s) {
  DocStatus.posted => DashTone.success,
  DocStatus.reversed => DashTone.danger,
  _ => DashTone.neutral,
};

DashTone paymentStatusTone(PaymentStatus s) => switch (s) {
  PaymentStatus.posted => DashTone.success,
  PaymentStatus.reversed => DashTone.danger,
  _ => DashTone.neutral,
};

// ── Pills ──────────────────────────────────────────────────────────────────

/// A document's state as one pill: its pay state once it is posted (bills
/// and positive openings), else its status.
class DocStatePill extends StatelessWidget {
  const DocStatePill({
    required this.status,
    required this.payState,
    required this.t,
    super.key,
  });

  final DocStatus status;
  final PayState? payState;
  final Translator t;

  @override
  Widget build(BuildContext context) {
    final p = payState;
    if (status == DocStatus.posted && p != null) {
      return DashStatusPill(label: payStateLabel(t, p), tone: payStateTone(p));
    }
    return DashStatusPill(
      label: docStatusLabel(t, status),
      tone: docStatusTone(status),
    );
  }
}

/// The "On hold" pill.
class OnHoldPill extends StatelessWidget {
  const OnHoldPill({required this.t, super.key});

  final Translator t;

  @override
  Widget build(BuildContext context) => DashStatusPill(
    label: t('payables.onHold'),
    tone: DashTone.warning,
    icon: 'pause-circle',
  );
}

// ── Cells ──────────────────────────────────────────────────────────────────

/// A reference as the tables show it (BL-124): mono, ink.
class RefCell extends StatelessWidget {
  const RefCell(this.value, {super.key});

  final String value;

  @override
  Widget build(BuildContext context) => MadarClippedText(
    value,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: DashType.mono.copyWith(color: context.madarColors.textPrimary),
  );
}

/// A name with a muted second line (the supplier and where it was
/// delivered).
class TwoLineCell extends StatelessWidget {
  const TwoLineCell(this.title, this.sub, {super.key});

  final String title;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        MadarClippedText(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textDirection: dashTextDirectionOf(title),
          style: DashType.bodyMedium.copyWith(color: c.textPrimary),
        ),
        if (sub != null && sub!.isNotEmpty)
          MadarClippedText(
            sub!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
      ],
    );
  }
}

/// A money figure in a table cell: mono, tabular, a muted dash for none.
class MoneyCell extends StatelessWidget {
  const MoneyCell(this.piastres, this.f, {this.strong = false, super.key});

  final int? piastres;
  final DashFormat f;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Text(
      piastres == null ? '—' : f.fmtMoney(piastres),
      maxLines: 1,
      softWrap: false,
      style: (strong ? DashType.monoMedium : DashType.mono).copyWith(
        color: piastres == null ? c.textSecondary : c.textPrimary,
      ),
    );
  }
}

// ── Second lines ───────────────────────────────────────────────────────────

/// "PO-230 · Factory", "7 orders · Branch A – Zamalek", or just where it was
/// delivered.
String docSubLine(Translator t, List<PoRef> orders, List<String> deliveredTo) {
  final first = orders.length == 1
      ? poReference(id: orders.single.id, reference: orders.single.reference)
      : orders.length > 1
      ? t('payables.ordersCount', args: {'count': orders.length})
      : null;
  final where = deliveredTo.join(', ');
  return [?first, if (where.isNotEmpty) where].join(' · ');
}

/// A document row's second line under the supplier.
String docRowSub(Translator t, SupplierDoc d) =>
    docSubLine(t, d.purchaseOrders, d.deliveredTo);
