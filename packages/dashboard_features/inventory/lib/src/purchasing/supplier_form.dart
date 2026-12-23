/// A supplier's fields, the same on the New supplier dialog and on the
/// supplier's own page (web `supplier-form.tsx`): who they are, and, with
/// the payables module, what a bill, an order and a payment start from.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show CreateSupplierRequest, PaymentTerm, Supplier, UpdateSupplierRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/number_input.dart';
import 'purchasing_d2_data.dart';

/// What is typed, before it is sent. '' = empty; [termId] '' = no term.
@immutable
class SupplierValues {
  const SupplierValues({
    this.name = '',
    this.contact = '',
    this.email = '',
    this.phone = '',
    this.active = true,
    this.code = '',
    this.taxId = '',
    this.address = '',
    this.leadDays = '',
    this.termId = '',
    this.bank = '',
    this.notes = '',
  });

  factory SupplierValues.of(Supplier s) => SupplierValues(
    name: s.name,
    contact: s.contactName ?? '',
    email: s.email ?? '',
    phone: s.phone ?? '',
    active: s.isActive,
    code: s.code ?? '',
    taxId: s.taxId ?? '',
    address: s.address ?? '',
    leadDays: s.leadDays?.toString() ?? '',
    termId: s.paymentTermId ?? '',
    bank: s.bankDetails ?? '',
    notes: s.notes ?? '',
  );

  final String name;
  final String contact;
  final String email;
  final String phone;
  final bool active;
  final String code;
  final String taxId;
  final String address;
  final String leadDays;
  final String termId;
  final String bank;
  final String notes;

  SupplierValues copyWith({
    String? name,
    String? contact,
    String? email,
    String? phone,
    bool? active,
    String? code,
    String? taxId,
    String? address,
    String? leadDays,
    String? termId,
    String? bank,
    String? notes,
  }) => SupplierValues(
    name: name ?? this.name,
    contact: contact ?? this.contact,
    email: email ?? this.email,
    phone: phone ?? this.phone,
    active: active ?? this.active,
    code: code ?? this.code,
    taxId: taxId ?? this.taxId,
    address: address ?? this.address,
    leadDays: leadDays ?? this.leadDays,
    termId: termId ?? this.termId,
    bank: bank ?? this.bank,
    notes: notes ?? this.notes,
  );

  List<Object> get _all => [
    name,
    contact,
    email,
    phone,
    active,
    code,
    taxId,
    address,
    leadDays,
    termId,
    bank,
    notes,
  ];

  @override
  bool operator ==(Object other) =>
      other is SupplierValues && '${other._all}' == '$_all';

  @override
  int get hashCode => Object.hashAll(_all);

  bool get leadBad => leadDays.trim().isNotEmpty && parseDays(leadDays) == null;

  bool ready({required bool payables}) =>
      name.trim().isNotEmpty && !(payables && leadBad);
}

String? _orNull(String v) => v.trim().isEmpty ? null : v.trim();

/// The body of a new supplier; the payables fields only with the module on
/// (the server refuses them otherwise). [act] is what the save does, for its
/// key in [keys]; neither while [act] itself is worked out.
CreateSupplierRequest createSupplierBody(
  SupplierValues v, {
  required bool payables,
  AttemptKeys? keys,
  Object? act,
}) => CreateSupplierRequest(
  name: v.name.trim(),
  contactName: _orNull(v.contact),
  email: _orNull(v.email),
  phone: _orNull(v.phone),
  code: payables ? _orNull(v.code) : null,
  taxId: payables ? _orNull(v.taxId) : null,
  address: payables ? _orNull(v.address) : null,
  leadDays: payables ? parseDays(v.leadDays) : null,
  bankDetails: payables ? _orNull(v.bank) : null,
  notes: payables ? _orNull(v.notes) : null,
  paymentTermId: payables ? _orNull(v.termId) : null,
  clientRef: keys?.keyFor(act),
  explicitNulls: {
    if (_orNull(v.contact) == null) 'contact_name',
    if (_orNull(v.email) == null) 'email',
    if (_orNull(v.phone) == null) 'phone',
  },
);

/// The contact fields and whether they are active, and only the payables
/// fields that changed (one emptied is sent as null).
UpdateSupplierRequest updateSupplierBody(
  SupplierValues v,
  Supplier was, {
  required bool payables,
}) {
  final nulls = {
    if (_orNull(v.contact) == null) 'contact_name',
    if (_orNull(v.email) == null) 'email',
    if (_orNull(v.phone) == null) 'phone',
  };
  String? changed(String key, String now, String? before) {
    final value = _orNull(now);
    if (!payables || value == before) return null;
    if (value == null) nulls.add(key);
    return value;
  }

  final code = changed('code', v.code, was.code);
  final taxId = changed('tax_id', v.taxId, was.taxId);
  final address = changed('address', v.address, was.address);
  final lead = changed('lead_days', v.leadDays, was.leadDays?.toString());
  final bank = changed('bank_details', v.bank, was.bankDetails);
  final notes = changed('notes', v.notes, was.notes);
  final term = changed('payment_term_id', v.termId, was.paymentTermId);
  return UpdateSupplierRequest(
    name: v.name.trim(),
    contactName: _orNull(v.contact),
    email: _orNull(v.email),
    phone: _orNull(v.phone),
    isActive: v.active,
    code: code,
    taxId: taxId,
    address: address,
    leadDays: lead == null ? null : parseDays(lead),
    bankDetails: bank,
    notes: notes,
    paymentTermId: term,
    explicitNulls: nulls,
  );
}

/// Two fields side by side; under each other on a phone.
class FieldPair extends StatelessWidget {
  const FieldPair(this.a, this.b, {super.key});

  final Widget a;
  final Widget b;

  @override
  Widget build(BuildContext context) => DashBreakpoints.isPhone(context)
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: Space.md,
          children: [a, b],
        )
      : Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.md,
          children: [
            Expanded(child: a),
            Expanded(child: b),
          ],
        );
}

/// Name, contact, email, phone.
class SupplierContactFields extends ConsumerWidget {
  const SupplierContactFields({
    required this.values,
    required this.onChange,
    this.enabled = true,
    this.autofocus = false,
    super.key,
  });

  final SupplierValues values;
  final ValueChanged<SupplierValues> onChange;
  final bool enabled;
  final bool autofocus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final v = values;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.md,
      children: [
        DashTextField(
          key: const ValueKey('supplier-name'),
          label: t('inventory.purchasing.supplierName'),
          value: v.name,
          enabled: enabled,
          autofocus: autofocus,
          onChanged: (x) => onChange(v.copyWith(name: x)),
        ),
        DashTextField(
          key: const ValueKey('supplier-contact'),
          label: t('inventory.purchasing.contactName'),
          value: v.contact,
          enabled: enabled,
          onChanged: (x) => onChange(v.copyWith(contact: x)),
        ),
        FieldPair(
          DashTextField(
            key: const ValueKey('supplier-email'),
            label: t('inventory.purchasing.email'),
            value: v.email,
            enabled: enabled,
            keyboardType: TextInputType.emailAddress,
            textDirection: TextDirection.ltr,
            onChanged: (x) => onChange(v.copyWith(email: x)),
          ),
          DashTextField(
            key: const ValueKey('supplier-phone'),
            label: t('inventory.purchasing.phone'),
            value: v.phone,
            enabled: enabled,
            keyboardType: TextInputType.phone,
            textDirection: TextDirection.ltr,
            onChanged: (x) => onChange(v.copyWith(phone: x)),
          ),
        ),
      ],
    );
  }
}

/// Bills and payments: what a bill, an order and a payment to this supplier
/// use. Only with the payables module on.
class SupplierBillingFields extends ConsumerWidget {
  const SupplierBillingFields({
    required this.orgId,
    required this.values,
    required this.onChange,
    this.enabled = true,
    super.key,
  });

  final String orgId;
  final SupplierValues values;
  final ValueChanged<SupplierValues> onChange;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final v = values;
    final terms =
        ref.watch(paymentTermsProvider(orgId)).value ?? const <PaymentTerm>[];
    Widget long(
      String key,
      String label,
      String value,
      ValueChanged<String> onChanged,
    ) => DashTextAreaField(
      key: ValueKey(key),
      label: label,
      value: value,
      enabled: enabled,
      minLines: 2,
      maxLines: 4,
      onChanged: onChanged,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.md,
      children: [
        FieldPair(
          DashFormField<String>(
            label: t('inventory.purchasing.leadDays'),
            builder: (context, _) => PoNumberInput(
              key: const ValueKey('supplier-lead'),
              value: v.leadDays,
              decimals: false,
              enabled: enabled,
              invalid: v.leadBad,
              semanticLabel: t('inventory.purchasing.leadDays'),
              onChanged: (x) => onChange(v.copyWith(leadDays: x)),
            ),
          ),
          DashSelectField<String>(
            key: const ValueKey('supplier-terms'),
            label: t('inventory.purchasing.paymentTerms'),
            enabled: enabled,
            options: [
              DashOption(
                value: '',
                label: t('inventory.purchasing.noPaymentTerms'),
              ),
              for (final p in terms)
                if (p.isActive || p.id == v.termId)
                  DashOption(value: p.id, label: p.name),
            ],
            value: v.termId,
            onChanged: (x) => onChange(v.copyWith(termId: x)),
          ),
        ),
        FieldPair(
          DashTextField(
            key: const ValueKey('supplier-code'),
            label: t('inventory.purchasing.supplierCode'),
            value: v.code,
            enabled: enabled,
            textDirection: TextDirection.ltr,
            onChanged: (x) => onChange(v.copyWith(code: x)),
          ),
          DashTextField(
            key: const ValueKey('supplier-tax-id'),
            label: t('inventory.purchasing.taxId'),
            value: v.taxId,
            enabled: enabled,
            textDirection: TextDirection.ltr,
            onChanged: (x) => onChange(v.copyWith(taxId: x)),
          ),
        ),
        DashTextField(
          key: const ValueKey('supplier-address'),
          label: t('inventory.purchasing.address'),
          value: v.address,
          enabled: enabled,
          onChanged: (x) => onChange(v.copyWith(address: x)),
        ),
        long(
          'supplier-bank',
          t('inventory.purchasing.bankDetails'),
          v.bank,
          (x) => onChange(v.copyWith(bank: x)),
        ),
        long(
          'supplier-notes',
          t('inventory.purchasing.notes'),
          v.notes,
          (x) => onChange(v.copyWith(notes: x)),
        ),
      ],
    );
  }
}
