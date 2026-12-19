/// Batch labels of a done order: the server renders them as a PDF (one label
/// a row, `copies` of them), and the system print dialog takes the bytes
/// (`printing`, as the QR sheet does).
library;

import 'dart:typed_data';

import 'package:dashboard_api/dashboard_api.dart'
    show ApiException, ApiRequest, ProductionOrder;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';

import '../shared/factory_data.dart';
import '../shared/factory_lib.dart';
import '../shared/factory_widgets.dart';

/// Hands a PDF to the system print dialog. A seam the tests replace.
@visibleForTesting
Future<void> Function(Uint8List pdf, String name) printLabelsPdf =
    (pdf, name) => Printing.layoutPdf(onLayout: (_) async => pdf, name: name);

/// The number of copies a done order starts at: the good quantity rounded up
/// (at least one, at most 500, as the server).
int defaultCopies(ProductionOrder o) =>
    ((o.goodQty ?? 1).ceil()).clamp(1, 500);

/// `GET /production/orders/{id}/labels` (getProductionLabels): the PDF's bytes.
Future<Uint8List> fetchLabels(
  WidgetRef ref, {
  required String orderId,
  required String lang,
  required int copies,
}) async {
  final response = await ref
      .read(transportProvider)
      .send(
        ApiRequest(
          method: 'GET',
          path: '/production/orders/$orderId/labels',
          query: {
            'lang': [lang],
            'copies': ['$copies'],
          },
        ),
      );
  if (!response.ok) {
    throw ApiException(status: response.status, message: 'labels');
  }
  return Uint8List.fromList(response.bodyBytes);
}

typedef LabelsForm = ({String copies, bool busy});

final labelsFormProvider = NotifierProvider.autoDispose
    .family<FormCell<LabelsForm>, LabelsForm, ({String id, int copies})>(
      (k) => FormCell(() => (copies: '${k.copies}', busy: false)),
    );

Future<void> showLabelsDialog(
  BuildContext context, {
  required ProductionOrder order,
}) => showDashDialog<void>(context, builder: (_) => LabelsDialog(order: order));

class LabelsDialog extends ConsumerWidget {
  const LabelsDialog({required this.order, super.key});

  final ProductionOrder order;

  Future<void> _print(
    BuildContext context,
    WidgetRef ref,
    FormCell<LabelsForm> cell,
    int copies,
  ) async {
    final t = ref.read(tProvider);
    cell.update((s) => (copies: s.copies, busy: true));
    try {
      final pdf = await fetchLabels(
        ref,
        orderId: order.id,
        lang: t.isRtl ? 'ar' : 'en',
        copies: copies,
      );
      await printLabelsPdf(pdf, 'Madar-${order.reference}-labels');
      if (context.mounted) Navigator.of(context).pop();
    } on Object catch (e) {
      cell.update((s) => (copies: s.copies, busy: false));
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final key = (id: order.id, copies: defaultCopies(order));
    final form = ref.watch(labelsFormProvider(key));
    final cell = ref.read(labelsFormProvider(key).notifier);
    final copies = parseQty(form.copies)?.round();
    final ok = copies != null && copies >= 1 && copies <= 500;
    return DashSurface(
      title: t.f('factory.labels.title', 'Batch labels'),
      description: '${order.outputName} · ${order.reference}',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          DashSummaryLine(
            label: t.f('factory.labels.madeOn', 'Made on'),
            value: dayLabel(f, order.madeOn),
          ),
          DashSummaryLine(
            label: t.f('factory.labels.useBy', 'Use by'),
            value: dayLabel(f, order.expiresOn),
          ),
          DashFormField<String>(
            label: t.f('factory.labels.copies', 'Copies'),
            builder: (context, invalid) => FactoryNumberInput(
              key: const ValueKey('labels-copies'),
              value: form.copies,
              invalid: !ok,
              semanticLabel: t.f('factory.labels.copies', 'Copies'),
              onChanged: (v) => cell.update((s) => (copies: v, busy: s.busy)),
            ),
          ),
        ],
      ),
      actions: [
        DashButton(
          key: const ValueKey('labels-cancel'),
          label: t.f('factory.create.cancel', 'Cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(),
        ),
        DashButton(
          key: const ValueKey('labels-print'),
          label: t.f('factory.labels.print', 'Print labels'),
          icon: 'printer',
          loading: form.busy,
          onPressed: ok ? () => _print(context, ref, cell, copies) : null,
        ),
      ],
    );
  }
}
