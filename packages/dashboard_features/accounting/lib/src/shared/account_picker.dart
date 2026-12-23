/// The account picker, grouped by account type. The journal entry dialog and
/// the settings pages reuse it.
library;

import 'package:dashboard_api/dashboard_api.dart' show Account, Subtype;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'accounting_format.dart';

/// A searchable select over [accounts] ("1110 · Cash in tills"), grouped by
/// the account's type and ordered by code. Archived accounts are left out
/// unless one is the current [value]. [allowed] keeps only those subtypes.
class AccountPicker extends ConsumerWidget {
  const AccountPicker({
    required this.accounts,
    required this.value,
    required this.onChanged,
    this.allowed,
    this.label,
    this.placeholder,
    this.errorText,
    this.enabled = true,
    super.key,
  });

  final List<Account> accounts;
  final String? value;
  final ValueChanged<Account?> onChanged;
  final Set<Subtype>? allowed;
  final String? label;
  final String? placeholder;
  final String? errorText;
  final bool enabled;

  /// The accounts the picker offers, in code order.
  List<Account> offered() {
    final rows = [
      for (final a in accounts)
        if ((a.isActive || a.id == value) &&
            (allowed == null || allowed!.contains(a.subtype)))
          a,
    ]..sort((x, y) => x.code.compareTo(y.code));
    return rows;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final rows = offered();
    return DashSelectField<String>(
      key: const ValueKey('account-picker'),
      label: label,
      placeholder:
          placeholder ??
          t.a('accounting.ledger.pickAccount', 'Pick an account'),
      searchable: true,
      searchPlaceholder: t.a(
        'accounting.ledger.searchAccount',
        'Search by code or name',
      ),
      errorText: errorText,
      enabled: enabled,
      options: [
        for (final a in rows)
          DashOption<String>(
            value: a.id,
            label: '${a.code} · ${a.name}',
            group: accountTypeLabel(t, a.type),
            keywords: '${a.nameEn} ${a.nameAr}',
          ),
      ],
      value: value,
      onChanged: (id) {
        final hit = rows.where((a) => a.id == id);
        onChanged(hit.isEmpty ? null : hit.first);
      },
    );
  }
}
