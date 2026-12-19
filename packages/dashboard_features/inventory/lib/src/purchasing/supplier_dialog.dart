/// The supplier dialog (INV-PUR-052…057, web `supplier-dialog.tsx`): New
/// supplier, or Edit supplier with the Active switch. Save is off while the
/// name is blank; the others are sent trimmed or null. An edit form follows
/// a background refresh of its row until the person types (SPEC 6.1).
library;

import 'dart:convert';

import 'package:dashboard_api/dashboard_api.dart'
    show
        CreateSupplierRequest,
        PaymentTerm,
        Supplier,
        UpdateSupplierRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import 'purchasing_d2_data.dart';
import 'purchasing_widgets.dart' show PoNumberInput;

/// Opens the dialog for [orgId]: a new supplier, or [supplier] to edit; true
/// once saved (inventory invalidated, toast shown).
Future<bool?> showSupplierDialog(
  BuildContext context, {
  required String orgId,
  Supplier? supplier,
}) => showDashDialog<bool>(
  context,
  builder: (_) => SupplierDialog(orgId: orgId, supplier: supplier),
);

class SupplierDialog extends ConsumerStatefulWidget {
  const SupplierDialog({required this.orgId, this.supplier, super.key});

  final String orgId;
  final Supplier? supplier;

  @override
  ConsumerState<SupplierDialog> createState() => _SupplierDialogState();
}

class _SupplierDialogState extends ConsumerState<SupplierDialog> {
  /// One `client_ref` per new supplier across tries (sweep T4): a save whose
  /// answer never came is that supplier, never a second one.
  final _keys = AttemptKeys();
  late String _name;
  late String _contact;
  late String _email;
  late String _phone;
  late bool _active;
  // The payables fields (shown only with the payables module on).
  late String _code;
  late String _taxId;
  late String _address;
  late String _lead;
  late String _bank;
  late String _notes;
  String? _termId;
  bool _busy = false;

  /// The row the form was filled from, and whether the person changed it.
  late String _seed = _fingerprint(widget.supplier);
  bool _edited = false;

  static String _fingerprint(Supplier? s) =>
      s == null ? '' : jsonEncode(s.toJson());

  @override
  void initState() {
    super.initState();
    _fill(widget.supplier);
  }

  void _fill(Supplier? s) {
    _name = s?.name ?? '';
    _contact = s?.contactName ?? '';
    _email = s?.email ?? '';
    _phone = s?.phone ?? '';
    _active = s?.isActive ?? true;
    _code = s?.code ?? '';
    _taxId = s?.taxId ?? '';
    _address = s?.address ?? '';
    _lead = s?.leadDays?.toString() ?? '';
    _bank = s?.bankDetails ?? '';
    _notes = s?.notes ?? '';
    _termId = s?.paymentTermId;
  }

  /// A change typed by the person: the form stops following refreshes.
  void _edit(VoidCallback change) => setState(() {
    _edited = true;
    change();
  });

  bool get _editing => widget.supplier != null;

  String? _orNull(String v) => v.trim().isEmpty ? null : v.trim();

  Future<void> _submit() async {
    if (_name.trim().isEmpty) return;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).purchasing;
    // Captured now: the lists refresh even if the dialog closes mid-save.
    final bus = ref.read(realtimeBusProvider);
    final payables = ref.read(payablesOnProvider);
    final seed = widget.supplier;
    final lead = _lead.trim().isEmpty ? null : parseDays(_lead);
    setState(() => _busy = true);
    final nulls = {
      if (_orNull(_contact) == null) 'contact_name',
      if (_orNull(_email) == null) 'email',
      if (_orNull(_phone) == null) 'phone',
      // Edit, payables on: only a field the person emptied is cleared.
      if (payables && _editing) ...{
        if (_orNull(_code) == null && seed!.code != null) 'code',
        if (_orNull(_taxId) == null && seed.taxId != null) 'tax_id',
        if (_orNull(_address) == null && seed.address != null) 'address',
        if (lead == null && seed.leadDays != null) 'lead_days',
        if (_orNull(_bank) == null && seed.bankDetails != null) 'bank_details',
        if (_orNull(_notes) == null && seed.notes != null) 'notes',
        if (_termId == null && seed.paymentTermId != null) 'payment_term_id',
      },
    };
    // Edit sends only what changed among the new fields.
    String? chg(String v, String? was) =>
        _orNull(v) != null && _orNull(v) != was ? _orNull(v) : null;
    try {
      if (_editing) {
        await api.updateSupplier(
          id: widget.supplier!.id,
          body: UpdateSupplierRequest(
            name: _name.trim(),
            contactName: _orNull(_contact),
            email: _orNull(_email),
            phone: _orNull(_phone),
            isActive: _active,
            code: payables ? chg(_code, seed!.code) : null,
            taxId: payables ? chg(_taxId, seed!.taxId) : null,
            address: payables ? chg(_address, seed!.address) : null,
            leadDays: payables && lead != null && lead != seed!.leadDays
                ? lead
                : null,
            bankDetails: payables ? chg(_bank, seed!.bankDetails) : null,
            notes: payables ? chg(_notes, seed!.notes) : null,
            paymentTermId: payables && _termId != null && _termId != seed!.paymentTermId
                ? _termId
                : null,
            explicitNulls: nulls,
          ),
        );
      } else {
        final act = {
          'org': widget.orgId,
          'name': _name.trim(),
          'contact': _orNull(_contact),
          'email': _orNull(_email),
          'phone': _orNull(_phone),
          if (payables) ...{
            'code': _orNull(_code),
            'tax': _orNull(_taxId),
            'address': _orNull(_address),
            'lead': lead,
            'bank': _orNull(_bank),
            'notes': _orNull(_notes),
            'term': _termId,
          },
        };
        await api.createSupplier(
          orgId: widget.orgId,
          body: CreateSupplierRequest(
            name: _name.trim(),
            contactName: _orNull(_contact),
            email: _orNull(_email),
            phone: _orNull(_phone),
            code: payables ? _orNull(_code) : null,
            taxId: payables ? _orNull(_taxId) : null,
            address: payables ? _orNull(_address) : null,
            leadDays: payables ? lead : null,
            bankDetails: payables ? _orNull(_bank) : null,
            notes: payables ? _orNull(_notes) : null,
            paymentTermId: payables ? _termId : null,
            clientRef: _keys.keyFor(act),
            explicitNulls: nulls,
          ),
        );
        _keys.settle(act);
      }
      bus.invalidate(inventoryPathFamilies);
      if (!mounted) return;
      DashToast.success(context, t('common.savedChanges'));
      Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final payables = ref.watch(payablesOnProvider);
    final terms = payables
        ? ref.watch(paymentTermsProvider(widget.orgId)).value ?? const []
        : const <PaymentTerm>[];
    final leadBad = _lead.trim().isNotEmpty && parseDays(_lead) == null;
    final id = widget.supplier?.id;
    if (id != null) {
      ref.listen(inventorySuppliersProvider(widget.orgId), (_, next) {
        final row = next.value?.where((s) => s.id == id).firstOrNull;
        if (_edited || next.isLoading || row == null) return;
        final seed = _fingerprint(row);
        if (seed == _seed) return;
        setState(() {
          _seed = seed;
          _fill(row);
        });
      });
    }
    return DashSurface(
      title: _editing
          ? t('inventory.purchasing.editSupplier')
          : t('inventory.purchasing.newSupplier'),
      description: t('inventory.purchasing.suppliers'),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          DashTextField(
            key: const ValueKey('supplier-name'),
            label: t('inventory.purchasing.supplier'),
            value: _name,
            autofocus: true,
            onChanged: (v) => _edit(() => _name = v),
          ),
          DashTextField(
            key: const ValueKey('supplier-contact'),
            label: t('inventory.purchasing.contactName'),
            value: _contact,
            onChanged: (v) => _edit(() => _contact = v),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Expanded(
                child: DashTextField(
                  key: const ValueKey('supplier-email'),
                  label: t('inventory.purchasing.email'),
                  value: _email,
                  keyboardType: TextInputType.emailAddress,
                  textDirection: TextDirection.ltr,
                  onChanged: (v) => _edit(() => _email = v),
                ),
              ),
              Expanded(
                child: DashTextField(
                  key: const ValueKey('supplier-phone'),
                  label: t('inventory.purchasing.phone'),
                  value: _phone,
                  keyboardType: TextInputType.phone,
                  textDirection: TextDirection.ltr,
                  onChanged: (v) => _edit(() => _phone = v),
                ),
              ),
            ],
          ),
          if (payables) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.md,
              children: [
                Expanded(
                  child: DashTextField(
                    key: const ValueKey('supplier-code'),
                    label: t('inventory.purchasing.supplierCode'),
                    value: _code,
                    textDirection: TextDirection.ltr,
                    onChanged: (v) => _edit(() => _code = v),
                  ),
                ),
                Expanded(
                  child: DashTextField(
                    key: const ValueKey('supplier-tax-id'),
                    label: t('inventory.purchasing.taxId'),
                    value: _taxId,
                    textDirection: TextDirection.ltr,
                    onChanged: (v) => _edit(() => _taxId = v),
                  ),
                ),
              ],
            ),
            DashFormField<String>(
              label: t('inventory.purchasing.address'),
              builder: (context, _) => DashTextInput(
                key: const ValueKey('supplier-address'),
                value: _address,
                maxLines: 3,
                minLines: 2,
                semanticLabel: t('inventory.purchasing.address'),
                onChanged: (v) => _edit(() => _address = v),
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.md,
              children: [
                Expanded(
                  child: DashFormField<String>(
                    label: t('inventory.purchasing.leadDays'),
                    builder: (context, _) => PoNumberInput(
                      key: const ValueKey('supplier-lead'),
                      value: _lead,
                      decimals: false,
                      invalid: leadBad,
                      semanticLabel: t('inventory.purchasing.leadDays'),
                      onChanged: (v) => _edit(() => _lead = v),
                    ),
                  ),
                ),
                Expanded(
                  child: DashFormField<String>(
                    label: t('inventory.purchasing.paymentTerms'),
                    builder: (context, _) => DashSelect<String>(
                      key: const ValueKey('supplier-terms'),
                      options: [
                        DashOption(
                          value: '',
                          label: t('inventory.purchasing.noPaymentTerms'),
                        ),
                        for (final p in terms)
                          if (p.isActive || p.id == _termId)
                            DashOption(value: p.id, label: p.name),
                      ],
                      value: _termId ?? '',
                      onChanged: (v) =>
                          _edit(() => _termId = v.isEmpty ? null : v),
                      semanticLabel: t('inventory.purchasing.paymentTerms'),
                    ),
                  ),
                ),
              ],
            ),
            DashFormField<String>(
              label: t('inventory.purchasing.bankDetails'),
              builder: (context, _) => DashTextInput(
                key: const ValueKey('supplier-bank'),
                value: _bank,
                maxLines: 3,
                minLines: 2,
                semanticLabel: t('inventory.purchasing.bankDetails'),
                onChanged: (v) => _edit(() => _bank = v),
              ),
            ),
            DashFormField<String>(
              label: t('inventory.purchasing.notes'),
              builder: (context, _) => DashTextInput(
                key: const ValueKey('supplier-notes'),
                value: _notes,
                maxLines: 3,
                minLines: 2,
                semanticLabel: t('inventory.purchasing.notes'),
                onChanged: (v) => _edit(() => _notes = v),
              ),
            ),
          ],
          if (_editing)
            Container(
              padding: const EdgeInsets.all(Space.md),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Radii.sm),
                border: Border.all(color: c.hairline),
              ),
              child: DashSwitchField(
                key: const ValueKey('supplier-active'),
                label: t('inventory.purchasing.supplierActive'),
                value: _active,
                onChanged: (v) => _edit(() => _active = v),
              ),
            ),
        ],
      ),
      actions: [
        DashButton(
          label: t('common.cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        DashButton(
          key: const ValueKey('supplier-save'),
          label: t('common.save'),
          loading: _busy,
          onPressed: _name.trim().isEmpty || leadBad ? null : _submit,
        ),
      ],
    );
  }
}
