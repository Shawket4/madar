/// Payables: the pure helpers every screen shares (the port of the web's
/// `features/payables/lib.ts`). No widgets, no network: the payment's
/// oldest-first preview, the match panel's sentences, the statement's
/// formula, the schedule's cash sum and the basis-point conversions live
/// here so they can be tested on their own.
///
/// Money is integer piastres. Percentages travel as basis points (bp, 100 =
/// 1%). Business dates are `YYYY-MM-DD` strings, never instants.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        BillControl,
        DocMatchLine,
        MatchWarning,
        MatchWarningDuplicateNumber,
        MatchWarningPriceOff,
        MatchWarningQtyOver,
        PaymentMethod,
        PriceAgainst;
import 'package:dashboard_core/dashboard_core.dart'
    show DashFormat, NumberOptions, Translator;
import 'package:dashboard_kit/dashboard_kit.dart' show dashParseNumber;

// ── Basis points ───────────────────────────────────────────────────────────

/// 270 bp reads "2.7%" ([digits] 1) and 200 bp "2%": up to [digits]
/// decimals, none when whole.
String fmtBp(DashFormat f, int bp, {int digits = 2}) =>
    '${f.fmtNumber(bp / 100, NumberOptions(maximumFractionDigits: digits))}%';

/// The percent a person typed ("2.5", Arabic digits too) as bp, or null when
/// it is not a percent from 0 to 100.
int? percentTextToBp(String text) {
  final n = dashParseNumber(text.trim());
  if (n == null || !n.isFinite) return null;
  final bp = (n * 100).round();
  return bp >= 0 && bp <= 10000 ? bp : null;
}

/// bp as the percent text to edit, exact and with no float noise (250 ->
/// "2.5", 200 -> "2").
String bpToPercentText(int bp) {
  final whole = bp ~/ 100;
  final frac = (bp.abs() % 100)
      .toString()
      .padLeft(2, '0')
      .replaceFirst(RegExp(r'0+$'), '');
  return frac.isEmpty ? '$whole' : '$whole.$frac';
}

/// A quantity as shown: up to three decimals, none when whole.
String fmtQty(DashFormat f, num n) =>
    f.fmtNumber(n, const NumberOptions(maximumFractionDigits: 3));

/// A unit price (piastres per unit, exact): two decimals, up to four when the
/// price has them.
String fmtUnitPrice(DashFormat f, num piastres) =>
    f.fmtMoney(piastres, fractionDigits: 2, maxFractionDigits: 4);

// ── Dates (`YYYY-MM-DD`) ───────────────────────────────────────────────────

String _two(int v) => v.toString().padLeft(2, '0');

/// A calendar day as `YYYY-MM-DD`.
String ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${_two(d.month)}-${_two(d.day)}';

/// `YYYY-MM-DD` as a calendar day (local midnight, as the kit's pickers).
DateTime parseYmd(String s) {
  final p = s.split('-').map(int.parse).toList();
  return DateTime(p[0], p[1], p[2]);
}

/// Whole days from [a] to [b] (both `YYYY-MM-DD`): calendar arithmetic in
/// UTC, so no zone moves it.
int daysBetween(String a, String b) {
  final x = a.split('-').map(int.parse).toList();
  final y = b.split('-').map(int.parse).toList();
  return DateTime.utc(
    y[0],
    y[1],
    y[2],
  ).difference(DateTime.utc(x[0], x[1], x[2])).inDays;
}

/// [s] moved by [days] (calendar days).
String addDays(String s, int days) {
  final p = s.split('-').map(int.parse).toList();
  return ymd(DateTime.utc(p[0], p[1], p[2] + days));
}

// ── Payment allocation preview ─────────────────────────────────────────────

/// One open installment a payment can be set against.
class OpenLine {
  const OpenLine({
    required this.installmentId,
    required this.docId,
    required this.ref,
    required this.dueDate,
    required this.residual,
  });

  final String installmentId;
  final String docId;
  final String ref;
  final String dueDate;

  /// Still open, piastres.
  final int residual;
}

/// An [OpenLine] with what the payment sets against it.
class AllocationRow {
  const AllocationRow(this.line, this.amount);

  final OpenLine line;

  /// Set against it, piastres.
  final int amount;

  /// Open after this payment.
  int get after => line.residual - amount;
}

/// The preview: rows (oldest due first) and what stays on account.
typedef AllocationPreview = ({List<AllocationRow> rows, int onAccount});

/// Oldest due first; what falls due the same day stays in the server's order
/// (`GET /due`), which is the order it pays in. Each takes min(open, what is
/// left of the payment). Whatever is left stays on account.
AllocationPreview autoAllocate(List<OpenLine> lines, int amount) {
  // `sort` alone may shuffle equal days.
  final sorted = lines.indexed.toList()
    ..sort((a, b) {
      final d = a.$2.dueDate.compareTo(b.$2.dueDate);
      return d != 0 ? d : a.$1.compareTo(b.$1);
    });
  var left = amount < 0 ? 0 : amount;
  final rows = <AllocationRow>[];
  for (final (_, l) in sorted) {
    final take = l.residual < left ? l.residual : left;
    left -= take;
    rows.add(AllocationRow(l, take));
  }
  return (rows: rows, onAccount: left);
}

/// The preview once a person has edited some amounts: [edits] (installment
/// id -> piastres) override the automatic ones. [over] is true when the
/// lines add up to more than the payment; a line is never set above what it
/// has open.
({List<AllocationRow> rows, int onAccount, bool over}) withEdits(
  AllocationPreview auto,
  int amount,
  Map<String, int> edits,
) {
  final rows = [
    for (final r in auto.rows)
      if (edits[r.line.installmentId] case final raw?)
        AllocationRow(
          r.line,
          raw < 0
              ? 0
              : raw > r.line.residual
              ? r.line.residual
              : raw,
        )
      else
        r,
  ];
  final sum = rows.fold<int>(0, (s, r) => s + r.amount);
  return (
    rows: rows,
    onAccount: amount > sum ? amount - sum : 0,
    over: sum > amount,
  );
}

/// What goes to the server: only the lines with something set against them,
/// as (installment id, piastres).
List<({String installmentId, int amount})> allocationsPayload(
  List<AllocationRow> rows,
) => [
  for (final r in rows)
    if (r.amount > 0) (installmentId: r.line.installmentId, amount: r.amount),
];

/// A payment is posted when it is made (the server posts cash from a till at
/// once) or when the person may post it; otherwise it is only recorded, as a
/// draft the owner or an admin posts (a branch manager holds
/// `purchasing.payments.create` alone).
bool paymentPostsAtOnce({
  required bool canPost,
  required PaymentMethod method,
}) => method == PaymentMethod.tillCash || canPost;

/// The payment dialog's button: "Post payment" when it posts, "Record
/// payment" for someone who may only record it (a branch manager).
String paymentActionKey({
  required bool canPost,
  required PaymentMethod method,
}) => paymentPostsAtOnce(canPost: canPost, method: method)
    ? 'payables.action.postPayment'
    : 'payables.action.recordPayment';

// ── Match panel sentences ──────────────────────────────────────────────────

/// One sentence of the match panel: its i18n key and the figures in it.
class MatchSentence {
  const MatchSentence(this.key, this.args, {required this.warn});

  final String key;
  final Map<String, Object?> args;

  /// A warning (true) or a match (false).
  final bool warn;

  String text(Translator t) => t(key, args: args);

  @override
  String toString() => 'MatchSentence($key, $args, warn: $warn)';
}

/// The sentence a warning reads as; null for one this client does not know
/// (a newer server).
MatchSentence? warningSentence(
  DashFormat f,
  MatchWarning w, {
  required BillControl control,
  String supplier = '',
  String number = '',
}) => switch (w) {
  MatchWarningPriceOff() => MatchSentence(
    'payables.match.price'
    '${w.diffBp >= 0 ? 'Above' : 'Below'}'
    '${w.against == PriceAgainst.receipt ? 'Receipt' : 'Order'}',
    {
      'pct': fmtBp(f, w.diffBp.abs(), digits: 1),
      'tol': fmtBp(f, w.toleranceBp),
      'amount': f.fmtMoney(w.amount.abs()),
    },
    warn: true,
  ),
  MatchWarningQtyOver() => MatchSentence(
    control == BillControl.ordered
        ? 'payables.match.qtyOverOrdered'
        : 'payables.match.qtyOverReceived',
    {
      'over': fmtQty(f, w.overQty),
      'billed': fmtQty(f, w.billedQty),
      'base': fmtQty(f, w.baseQty),
    },
    warn: true,
  ),
  MatchWarningDuplicateNumber() => MatchSentence('payables.match.duplicate', {
    'number': number,
    'supplier': supplier,
    'ref': w.otherRef,
  }, warn: true),
  _ => null,
};

/// The sentences under a match line: its warnings, and "Quantity matches"
/// when none of them is about quantity.
List<MatchSentence> lineSentences(
  DashFormat f,
  DocMatchLine line, {
  required BillControl control,
  String supplier = '',
}) {
  final out = <MatchSentence>[
    for (final w in line.warnings)
      ?warningSentence(f, w, control: control, supplier: supplier),
  ];
  if (!line.warnings.any((w) => w is MatchWarningQtyOver)) {
    // Billed is net of debit notes: goods sent back are named, or the numbers
    // do not match.
    final returned = line.returnedQty > 0;
    out.add(
      MatchSentence(
        returned ? 'payables.match.qtyOkReturned' : 'payables.match.qtyOk',
        {
          'ordered': fmtQty(f, line.orderedQty),
          'received': fmtQty(f, line.receivedQty),
          if (returned) 'returned': fmtQty(f, line.returnedQty),
          'billed': fmtQty(f, line.billedQty),
        },
        warn: false,
      ),
    );
  }
  return out;
}

/// What posting a bill takes: nothing special, an approver (this person is
/// one), or an approver this person is not.
enum PostMode { post, approve, blocked }

PostMode postMode({required bool blocksPosting, required bool canApprove}) =>
    !blocksPosting
    ? PostMode.post
    : canApprove
    ? PostMode.approve
    : PostMode.blocked;

// ── Statement ──────────────────────────────────────────────────────────────

/// The statement's totals, with the formula worked out again from them.
class StatementTotals {
  const StatementTotals({
    required this.opening,
    required this.debit,
    required this.credit,
    required this.closing,
  });

  final int opening;
  final int debit;
  final int credit;
  final int closing;

  /// Closing = opening + credits - debits, worked out from the figures.
  bool get consistent => opening + credit - debit == closing;
}

StatementTotals statementTotals({
  required int openingBalance,
  required int totalDebit,
  required int totalCredit,
  required int closingBalance,
}) => StatementTotals(
  opening: openingBalance,
  debit: totalDebit,
  credit: totalCredit,
  closing: closingBalance,
);

/// "Closing balance = opening + credits − debits: 0 + 40,560.00 − 19,560.00
/// = 21,000.00." Figures carry no currency, as the visual.
Map<String, Object?> formulaArgs(DashFormat f, StatementTotals s) => {
  'opening': f.fmtMoney(s.opening, currency: false),
  'credit': f.fmtMoney(s.credit, currency: false),
  'debit': f.fmtMoney(s.debit, currency: false),
  'closing': f.fmtMoney(s.closing, currency: false),
};

// ── Schedule ───────────────────────────────────────────────────────────────

/// The cash the selected lines need: the sum of (open − already scheduled)
/// of the ticked installments.
int selectedCash(
  Iterable<({String installmentId, int residual, int scheduled})> lines,
  Set<String> selected,
) {
  var sum = 0;
  for (final l in lines) {
    if (!selected.contains(l.installmentId)) continue;
    final open = l.residual - l.scheduled;
    if (open > 0) sum += open;
  }
  return sum;
}

// ── Document totals while typing ───────────────────────────────────────────

/// VAT on [subtotal] at [rateBp], whole piastres, half away from zero: an
/// estimate for the screen (the server's figure is the one stored).
int vatEstimate(int subtotal, int rateBp) {
  final n = subtotal * rateBp;
  final half = n.abs() + 5000;
  final v = half ~/ 10000;
  return n < 0 ? -v : v;
}

// ── Changing what a payment or credit is set against ───────────────────────

/// One current (active) allocation, as the editor needs it.
typedef CurrentAllocation = ({
  String installmentId,
  String docId,
  String ref,
  String dueDate,
  int amount,
});

/// The lines the editor offers: the supplier's open installments, each with
/// what the current allocations already hold added back when the open figure
/// is net of them ([countsAlready]: a POSTED payment or credit; a draft's
/// plans do not count), and with [countsAlready] any current line that is no
/// longer open (fully settled by this very payment; a draft's was paid another
/// way).
List<OpenLine> editableLines({
  required List<OpenLine> open,
  required List<CurrentAllocation> current,
  required bool countsAlready,
}) {
  final held = {for (final a in current) a.installmentId: a};
  final out = <OpenLine>[
    for (final l in open)
      OpenLine(
        installmentId: l.installmentId,
        docId: l.docId,
        ref: l.ref,
        dueDate: l.dueDate,
        residual:
            l.residual +
            (countsAlready ? (held[l.installmentId]?.amount ?? 0) : 0),
      ),
  ];
  final seen = {for (final l in out) l.installmentId};
  for (final a in current) {
    if (!countsAlready || seen.contains(a.installmentId)) continue;
    out.add(
      OpenLine(
        installmentId: a.installmentId,
        docId: a.docId,
        ref: a.ref,
        dueDate: a.dueDate,
        residual: a.amount,
      ),
    );
  }
  return out;
}

/// The editor's starting point: every line set to what it holds now, and
/// what stays on account out of [capacity] (the payment's amount, or the
/// credit's size).
({List<AllocationRow> rows, int onAccount, bool over}) allocationEditPreview({
  required List<OpenLine> lines,
  required List<CurrentAllocation> current,
  required int capacity,
  Map<String, int> edits = const {},
}) {
  final prefill = {for (final a in current) a.installmentId: a.amount};
  return withEdits(autoAllocate(lines, 0), capacity, {...prefill, ...edits});
}
