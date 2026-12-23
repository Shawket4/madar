/// When a bill is paid. The first choice names what applies on its own (the
/// order's or the supplier's terms), so nobody picks "one payment" and gets
/// the supplier's thirty days (web `term-select.tsx`).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show PaymentTerm, SupplierDocFull;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'payables_data.dart';

/// Whatever the order or the supplier says.
const String termAuto = 'auto';

/// One payment, whatever they say.
const String termSingle = 'single';

/// A bill's own choice: [termAuto], [termSingle] or a term's id.
String termOf(SupplierDocFull? doc) => (doc?.singlePayment ?? false)
    ? termSingle
    : doc?.paymentTermId ?? termAuto;

/// What the choice sends: the term's id, "one payment" by `single_payment`,
/// and which are cleared. [was] = the draft's own choice, so [termAuto] can
/// undo a [termSingle].
({String? termId, bool? single, Set<String> nulls}) termBody(
  String choice, [
  String was = termAuto,
]) => switch (choice) {
  termSingle => (termId: null, single: true, nulls: const {}),
  termAuto when was == termAuto => (
    termId: null,
    single: null,
    nulls: const {'payment_term_id'},
  ),
  termAuto => (termId: null, single: false, nulls: const {}),
  _ => (termId: choice, single: null, nulls: const {}),
};

/// The server took the choice? An older one ignores "one payment" and keeps
/// the supplier's terms.
bool termTaken(String choice, SupplierDocFull saved) =>
    choice != termSingle || (saved.singlePayment ?? false);

/// The term that applies by itself, and whose it is.
typedef InheritedTerm = ({String id, bool fromOrder});

class TermSelect extends ConsumerWidget {
  const TermSelect({
    required this.orgId,
    required this.value,
    required this.onChanged,
    this.inherited,
    super.key,
  });

  final String orgId;
  final String value;
  final ValueChanged<String> onChanged;
  final InheritedTerm? inherited;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final terms =
        ref.watch(paymentTermsProvider(orgId)).value ?? const <PaymentTerm>[];
    final from = inherited;
    final own = from == null
        ? null
        : terms.where((x) => x.id == from.id).firstOrNull;
    final single = t('payables.field.noTerm');
    return DashSelectField<String>(
      key: const ValueKey('bill-term'),
      label: t('payables.field.paymentTerm'),
      options: [
        DashOption(
          value: termAuto,
          label: own == null
              ? single
              : t(
                  from!.fromOrder
                      ? 'payables.field.termFromOrder'
                      : 'payables.field.termFromSupplier',
                  args: {'term': own.name},
                ),
        ),
        if (own != null || value == termSingle)
          DashOption(value: termSingle, label: single),
        for (final x in terms)
          if ((x.isActive || x.id == value) && x.id != own?.id)
            DashOption(value: x.id, label: x.name),
      ],
      value: value,
      onChanged: onChanged,
    );
  }
}
