/// Release D: "Settle the difference" (`transfers-settle` visual). A short
/// line is settled as Lost on the way (charged to the sender, the receiver
/// or the driver), Send it again, or Never left the sender; an over line as
/// the Sender's count or Keep, flagged. `POST /inventory/transfer-lines/
/// {line_id}/resolve` (resolveTransferDifference), needing the approver
/// right at the sending side.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        ChargedTo,
        DifferenceResolution,
        ResolveDifferenceRequest,
        TransferDifference;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import '../shared/inventory_labels.dart';
import 'transfers_reports.dart' show resolutionKey;
import 'transfers_rules.dart';

/// The ways a short line can be settled, and an over line.
const List<String> shortResolutions = ['loss', 'resend', 'not_sent'];
const List<String> overResolutions = ['sender_correction', 'keep'];

/// The resolutions that fit [d] (short-only vs over-only).
List<String> resolutionsFor(num difference) =>
    difference < 0 ? shortResolutions : overResolutions;

/// Opens the dialog on [d]; the settled difference, or null.
Future<TransferDifference?> showSettleDialog(
  BuildContext context,
  TransferDifference d,
) => showDashDialog<TransferDifference>(
  context,
  builder: (_) => SettleDialog(difference: d),
);

class SettleDialog extends ConsumerStatefulWidget {
  const SettleDialog({required this.difference, super.key});

  final TransferDifference difference;

  @override
  ConsumerState<SettleDialog> createState() => _SettleDialogState();
}

class _SettleDialogState extends ConsumerState<SettleDialog> {
  String? _res;
  String? _charged;
  String _note = '';
  bool _busy = false;

  bool get _valid => _res != null && (_res != 'loss' || _charged != null);

  Future<void> _submit() async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).inventory;
    final bus = ref.read(realtimeBusProvider);
    final note = _note.trim();
    setState(() => _busy = true);
    try {
      final next = await api.resolveTransferDifference(
        lineId: widget.difference.lineId,
        body: ResolveDifferenceRequest(
          resolution: DifferenceResolution.fromJson(_res!),
          chargedTo: _res == 'loss' ? ChargedTo.fromJson(_charged!) : null,
          note: note.isEmpty ? null : note,
        ),
      );
      bus.invalidate(inventoryPathFamilies);
      if (!mounted) return;
      DashToast.success(context, t('inventory.transfers.settledToast'));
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
    final d = widget.difference;
    final muted = DashType.small.copyWith(color: c.textMuted);
    final cost = d.unitCost == null ? '—' : f.fmtMoney(d.unitCost);
    String title(String r) => t(
      'inventory.transfers.resolution.${resolutionKey(r)}',
      args: {'from': d.sourceBranchName},
    );
    String hint(String r) => t(
      'inventory.transfers.resolution.${resolutionKey(r)}Hint',
      args: {
        'from': d.sourceBranchName,
        'qty': qtyWithUnit(f, d.difference.abs(), d.unit),
        'cost': cost,
      },
    );
    return DashSurface(
      key: const ValueKey('transfer-settle'),
      title: t('inventory.transfers.settleTitle'),
      description: t(
        'inventory.transfers.settleContext',
        args: {
          'ref': d.reference,
          'from': d.sourceBranchName,
          'to': d.destinationBranchName,
          // The receiving place closed it (the receiver closes a part-received
          // transfer); the wire carries the time, not a name.
          'name': d.destinationBranchName,
          'time': f.fmtDateTime(d.closedAt),
        },
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          Container(
            key: const ValueKey('settle-line'),
            padding: const EdgeInsets.all(Space.md),
            decoration: BoxDecoration(
              color: c.surfaceAlt,
              borderRadius: BorderRadius.circular(Radii.md),
            ),
            child: Row(
              spacing: Space.md,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        d.ingredientName,
                        style: DashType.bodyMedium.copyWith(
                          color: c.textPrimary,
                        ),
                      ),
                      Text(
                        t(
                          'inventory.transfers.sentReceived',
                          args: {
                            'sent': qtyWithUnit(f, d.qtySent, d.unit),
                            'received': qtyWithUnit(f, d.qtyReceived, d.unit),
                          },
                        ),
                        style: muted,
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      signedQty(d.difference, (q) => qtyWithUnit(f, q, d.unit)),
                      style: DashType.bodyMedium.copyWith(
                        color: Color.lerp(
                          d.difference < 0 ? c.danger : c.warning,
                          c.textPrimary,
                          0.5,
                        ),
                      ),
                    ),
                    if (d.value != null)
                      Text(f.fmtMoney(d.value, signed: true), style: muted),
                  ],
                ),
              ],
            ),
          ),
          DashRadioGroup<String>(
            key: const ValueKey('settle-resolution'),
            value: _res,
            options: [
              for (final r in resolutionsFor(d.difference))
                DashOption(value: r, label: title(r)),
            ],
            onChanged: (v) => setState(() {
              _res = v;
              if (v != 'loss') _charged = null;
            }),
          ),
          if (_res != null)
            Text(
              hint(_res!),
              key: const ValueKey('settle-hint'),
              style: muted,
            ),
          if (_res == 'loss')
            DashFormField<String>(
              label: t('inventory.transfers.chargedToLabel'),
              builder: (context, _) => DashRadioGroup<String>(
                key: const ValueKey('settle-charged'),
                horizontal: true,
                value: _charged,
                options: [
                  for (final w in const ['source', 'destination', 'carrier'])
                    DashOption(
                      value: w,
                      label: t('inventory.transfers.chargedTo.$w'),
                    ),
                ],
                onChanged: (v) => setState(() => _charged = v),
              ),
            ),
          DashFormField<String>(
            label: t('inventory.transfers.note'),
            optionalText: '(${t('common.optional')})',
            builder: (context, _) => DashTextInput(
              key: const ValueKey('settle-note'),
              value: _note,
              semanticLabel: t('inventory.transfers.note'),
              minLines: 2,
              maxLines: 4,
              onChanged: (v) => setState(() => _note = v),
            ),
          ),
          Text(t('inventory.transfers.needsApproverRight'), style: muted),
        ],
      ),
      actions: [
        DashButton(
          key: const ValueKey('settle-cancel'),
          label: t('common.cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(),
        ),
        DashButton(
          key: const ValueKey('settle-submit'),
          label: t('inventory.transfers.settleButton'),
          loading: _busy,
          onPressed: _valid ? _submit : null,
        ),
      ],
    );
  }
}
