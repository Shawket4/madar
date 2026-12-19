/// Release D: "Send {ref}" (`transfers-dispatch` visual). Each line starts at
/// the accepted quantity; sending less needs a note, sending more is refused
/// (the server says 409 `DISPATCH_MORE_THAN_ACCEPTED` too). An optional
/// expected arrival. A plain dispatch (nothing changed, no arrival time) is
/// today's call with no body.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show DispatchTransferLine, DispatchTransferRequest, StockTransfer;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/archive.dart';
import '../shared/inventory_data.dart';
import '../shared/inventory_labels.dart';
import '../shared/inventory_lib.dart' show jsNumberString;
import '../shared/number_input.dart';
import 'transfers_rules.dart';

/// Opens the dialog on [tr]; the sent transfer, or null.
Future<StockTransfer?> showDispatchDialog(
  BuildContext context,
  StockTransfer tr,
) => showDashDialog<StockTransfer>(
  context,
  builder: (_) => DispatchDialog(transfer: tr),
);

/// How a typed quantity sits against the accepted one.
enum DispatchCheck { ok, more, lessNeedsNote, invalid }

/// The rule the dialog mirrors (`check_dispatch_line`): never more than
/// [planned]; less (down to 0) needs a [note].
DispatchCheck checkDispatch(double? sent, double planned, String note) {
  if (sent == null || !sent.isFinite || sent < 0) return DispatchCheck.invalid;
  final s = (sent * 1000).round(), p = (planned * 1000).round();
  if (s > p) return DispatchCheck.more;
  if (s < p && note.trim().isEmpty) return DispatchCheck.lessNeedsNote;
  return DispatchCheck.ok;
}

/// `HH:MM` as (hour, minute), null when unreadable.
(int, int)? parseHhmm(String s) {
  final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(s.trim());
  if (m == null) return null;
  final h = int.parse(m.group(1)!), mi = int.parse(m.group(2)!);
  return h < 24 && mi < 60 ? (h, mi) : null;
}

class DispatchDialog extends ConsumerStatefulWidget {
  const DispatchDialog({required this.transfer, super.key});

  final StockTransfer transfer;

  @override
  ConsumerState<DispatchDialog> createState() => _DispatchDialogState();
}

class _DispatchDialogState extends ConsumerState<DispatchDialog> {
  late final Map<String, String> _qty = {
    for (final l in widget.transfer.lines) l.id: jsNumberString(l.qtySent),
  };
  final Map<String, String> _notes = {};
  DateTime? _day;
  String _time = '';
  bool _busy = false;

  /// The expected arrival as an instant in the org's zone, or null.
  DateTime? _expected(String zone) {
    final day = _day;
    if (day == null) return null;
    final hm = parseHhmm(_time) ?? (12, 0);
    return wallClock(zone, day.year, day.month - 1, day.day, hm.$1, hm.$2);
  }

  Future<void> _submit(bool changed) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).inventory;
    final bus = ref.read(realtimeBusProvider);
    final tr = widget.transfer;
    final expected = _expected(ref.read(formatProvider).timezone);
    setState(() => _busy = true);
    try {
      final body = !changed && expected == null
          ? null
          : DispatchTransferRequest(
              lines: changed
                  ? [
                      for (final l in tr.lines)
                        DispatchTransferLine(
                          lineId: l.id,
                          qty: dashParseNumber(_qty[l.id] ?? '')!,
                          note: (_notes[l.id] ?? '').trim().isEmpty
                              ? null
                              : _notes[l.id]!.trim(),
                        ),
                    ]
                  : null,
              expectedAt: expected,
            );
      final next = await api.dispatchTransfer(id: tr.id, body: body);
      bus.invalidate(inventoryPathFamilies);
      if (!mounted) return;
      DashToast.success(context, t('inventory.transfers.dispatchedToast'));
      Navigator.of(context).pop(next);
    } on Object catch (e) {
      if (isStaleRefusal(e)) bus.invalidate(inventoryPathFamilies);
      if (!mounted) return;
      setState(() => _busy = false);
      DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final tr = widget.transfer;
    final muted = DashType.small.copyWith(color: c.textMuted);
    final warn = DashType.small.copyWith(
      color: Color.lerp(c.danger, c.textPrimary, 0.5),
    );
    final rows = [
      for (final l in tr.lines)
        (
          l: l,
          q: dashParseNumber(_qty[l.id] ?? ''),
          check: checkDispatch(
            dashParseNumber(_qty[l.id] ?? ''),
            l.qtySent,
            _notes[l.id] ?? '',
          ),
        ),
    ];
    final changed = rows.any(
      (r) => r.q != null && (r.q! * 1000).round() != (r.l.qtySent * 1000).round(),
    );
    final anySent = rows.any((r) => (r.q ?? 0) > 0);
    final valid = rows.every((r) => r.check == DispatchCheck.ok) && anySent;
    return DashSurface(
      key: const ValueKey('transfer-dispatch'),
      title: t('inventory.transfers.sendTitle', args: {'ref': tr.reference}),
      description: t(
        'inventory.transfers.dispatchConsequence',
        args: {'from': tr.sourceBranchName},
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          Text(t('inventory.transfers.sendLessHint'), style: muted),
          for (final r in rows)
            Container(
              key: ValueKey('dispatch-line-${r.l.id}'),
              padding: const EdgeInsets.all(Space.md),
              decoration: BoxDecoration(
                border: Border.all(color: c.border),
                borderRadius: BorderRadius.circular(Radii.md),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.sm,
                children: [
                  Row(
                    spacing: Space.md,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            WithArchivedBadge(
                              ingredientId: r.l.orgIngredientId,
                              child: MadarClippedText(
                                r.l.ingredientName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: DashType.bodyMedium.copyWith(
                                  color: c.textPrimary,
                                ),
                              ),
                            ),
                            Text(
                              r.l.sourceOnHand == null
                                  ? t(
                                      'inventory.transfers.sentQty',
                                      args: {
                                        'qty': qtyWithUnit(
                                          f,
                                          r.l.qtySent,
                                          r.l.unit,
                                        ),
                                      },
                                    )
                                  : t(
                                      'inventory.transfers.acceptedOnHand',
                                      args: {
                                        'qty': qtyWithUnit(
                                          f,
                                          r.l.qtySent,
                                          r.l.unit,
                                        ),
                                        'onHand': qtyWithUnit(
                                          f,
                                          r.l.sourceOnHand,
                                          r.l.unit,
                                        ),
                                      },
                                    ),
                              key: ValueKey('dispatch-caption-${r.l.id}'),
                              style: muted,
                            ),
                          ],
                        ),
                      ),
                      SizedBox(
                        width: Space.xxl * 3 + Space.lg,
                        child: PoNumberInput(
                          key: ValueKey('dispatch-qty-${r.l.id}'),
                          value: _qty[r.l.id] ?? '',
                          semanticLabel: t('inventory.transfers.sent'),
                          invalid:
                              r.check == DispatchCheck.more ||
                              r.check == DispatchCheck.invalid,
                          onChanged: (v) => setState(() => _qty[r.l.id] = v),
                        ),
                      ),
                    ],
                  ),
                  if (r.check == DispatchCheck.more)
                    Text(
                      t('inventory.transfers.errors.dispatchMore'),
                      key: ValueKey('dispatch-more-${r.l.id}'),
                      style: warn,
                    ),
                  if (r.check == DispatchCheck.lessNeedsNote ||
                      (r.q != null &&
                          (r.q! * 1000).round() <
                              (r.l.qtySent * 1000).round()))
                    DashTextInput(
                      key: ValueKey('dispatch-note-${r.l.id}'),
                      value: _notes[r.l.id] ?? '',
                      placeholder: t('inventory.transfers.lessNote'),
                      semanticLabel: t('inventory.transfers.lessNote'),
                      invalid: r.check == DispatchCheck.lessNeedsNote,
                      onChanged: (v) => setState(() => _notes[r.l.id] = v),
                    ),
                ],
              ),
            ),
          DashFormField<String>(
            label: t('inventory.transfers.expectedArrival'),
            optionalText: '(${t('common.optional')})',
            builder: (context, _) => Row(
              spacing: Space.sm,
              children: [
                Expanded(
                  child: DashDateField(
                    key: const ValueKey('dispatch-expected-day'),
                    value: _day,
                    semanticLabel: t('inventory.transfers.expectedArrival'),
                    disablePast: true,
                    onChanged: (d) => setState(() => _day = d),
                    onCleared: () => setState(() => _day = null),
                  ),
                ),
                Expanded(
                  child: DashTimeField(
                    key: const ValueKey('dispatch-expected-time'),
                    value: _time,
                    enabled: _day != null,
                    semanticLabel: t('inventory.transfers.expectedArrival'),
                    onChanged: (v) => setState(() => _time = v),
                  ),
                ),
              ],
            ),
          ),
          if (tr.value != null && !changed)
            Row(
              key: const ValueKey('dispatch-value'),
              children: [
                Expanded(
                  child: Text(
                    t('inventory.transfers.valueAtCost'),
                    style: DashType.body.copyWith(color: c.textSecondary),
                  ),
                ),
                Text(
                  f.fmtMoney(tr.value),
                  style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                ),
              ],
            ),
        ],
      ),
      actions: [
        DashButton(
          key: const ValueKey('dispatch-cancel'),
          label: t('common.cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(),
        ),
        DashButton(
          key: const ValueKey('dispatch-submit'),
          label: t('inventory.transfers.sendNow'),
          loading: _busy,
          onPressed: valid ? () => _submit(changed) : null,
        ),
      ],
    );
  }
}
