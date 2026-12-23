/// New supplier (INV-PUR-052…057). Only the name is needed; an existing one
/// is edited on its own page, with the same fields (`supplier_form.dart`).
library;

import 'package:dashboard_api/dashboard_api.dart' show Supplier;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import 'purchasing_d2_data.dart';
import 'supplier_form.dart';

/// The new supplier once saved, null when closed without one.
Future<Supplier?> showSupplierDialog(
  BuildContext context, {
  required String orgId,
}) => DashDialog.show<Supplier>(
  context,
  builder: (_) => SupplierDialog(orgId: orgId),
);

class SupplierDialog extends ConsumerStatefulWidget {
  const SupplierDialog({required this.orgId, super.key});

  final String orgId;

  @override
  ConsumerState<SupplierDialog> createState() => _SupplierDialogState();
}

class _SupplierDialogState extends ConsumerState<SupplierDialog> {
  /// One `client_ref` per new supplier across tries (sweep T4): a save whose
  /// answer never came is that supplier, never a second one.
  final _keys = AttemptKeys();
  SupplierValues _values = const SupplierValues();
  bool _busy = false;

  Future<void> _submit() async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).purchasing;
    // Captured now: the lists refresh even if the dialog closes mid-save.
    final bus = ref.read(realtimeBusProvider);
    final payables = ref.read(payablesOnProvider);
    setState(() => _busy = true);
    try {
      final act = {
        'org': widget.orgId,
        ...createSupplierBody(_values, payables: payables).toJson(),
      };
      final created = await api.createSupplier(
        orgId: widget.orgId,
        body: createSupplierBody(
          _values,
          payables: payables,
          keys: _keys,
          act: act,
        ),
      );
      _keys.settle(act);
      bus.invalidate(inventoryPathFamilies);
      if (!mounted) return;
      DashToast.success(context, t('common.savedChanges'));
      Navigator.of(context).pop(created);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final payables = ref.watch(payablesOnProvider);
    void change(SupplierValues v) => setState(() => _values = v);
    return DashDialog(
      title: t('inventory.purchasing.newSupplier'),
      description: t('inventory.purchasing.newSupplierHint'),
      actions: DashDialogActions(
        onSave: _values.ready(payables: payables) ? _submit : null,
        busy: _busy,
      ),
      children: [
        SupplierContactFields(
          values: _values,
          onChange: change,
          autofocus: true,
        ),
        if (payables)
          SupplierBillingFields(
            orgId: widget.orgId,
            values: _values,
            onChange: change,
          ),
      ],
    );
  }
}
