/// The Reverse dialog: why, and the date the reversal is booked on (today by
/// default). It returns both; the sheet makes the call.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/accounting_data.dart';
import '../shared/accounting_format.dart';

/// What the dialog answers: a reason and a `YYYY-MM-DD` date.
typedef ReverseAnswer = ({String reason, String date});

final reverseReasonProvider = cellProvider<String>('');
final reverseDateProvider = cellProvider<DateTime?>(null);

/// Asks for the reason and the date of reversing [entryRef]; null when
/// cancelled.
Future<ReverseAnswer?> showReverseDialog(
  BuildContext context, {
  required String entryRef,
}) => showDashDialog<ReverseAnswer>(
  context,
  builder: (_) => ReverseDialog(entryRef: entryRef),
);

class ReverseDialog extends ConsumerWidget {
  const ReverseDialog({required this.entryRef, super.key});

  final String entryRef;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final reason = ref.watch(reverseReasonProvider);
    final today = context.dashFormats.today();
    final date = ref.watch(reverseDateProvider) ?? today;
    return DashSurface(
      title: t.a(
        'accounting.reverse.title',
        'Reverse {{ref}}',
        args: {'ref': entryRef},
      ),
      description: t.a(
        'accounting.reverse.body',
        'A new entry with every debit and credit swapped is booked on the date below. This entry stays in the books, marked reversed.',
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          DashTextField(
            key: const ValueKey('reverse-reason'),
            label: t.a('accounting.reverse.reason', 'Reason'),
            value: reason,
            autofocus: true,
            onChanged: (v) => ref.read(reverseReasonProvider.notifier).set(v),
          ),
          DashFormField<DateTime>(
            label: t.a('accounting.reverse.date', 'Reversal date'),
            value: date,
            builder: (context, invalid) => DashDateField(
              key: const ValueKey('reverse-date'),
              value: date,
              semanticLabel: t.a('accounting.reverse.date', 'Reversal date'),
              onChanged: (d) => ref.read(reverseDateProvider.notifier).set(d),
            ),
          ),
        ],
      ),
      actions: [
        DashButton(
          label: t.a('common.cancel', 'Cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(),
        ),
        DashButton(
          key: const ValueKey('reverse-confirm'),
          label: t.a('accounting.entry.reverse', 'Reverse'),
          variant: DashButtonVariant.destructive,
          onPressed: reason.trim().isEmpty
              ? null
              : () => Navigator.of(
                  context,
                ).pop((reason: reason.trim(), date: ymd(date))),
        ),
      ],
    );
  }
}
