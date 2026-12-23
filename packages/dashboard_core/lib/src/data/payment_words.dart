/// The shop's payment methods, by the words the shop gave them (the web's
/// `use-payment-methods.ts`), the ones switched off since included: old sales
/// were paid with them. Someone who may not read them gets the built-in ones.
library;

import 'package:dashboard_api/dashboard_api.dart' show OrgPaymentMethod;
import 'package:dashboard_core/src/api_provider.dart';
import 'package:dashboard_core/src/authz/authz_providers.dart';
import 'package:dashboard_core/src/data/async_state.dart';
import 'package:dashboard_core/src/data/query_cache.dart';
import 'package:dashboard_core/src/generated/capabilities.dart';
import 'package:dashboard_core/src/i18n/i18n_providers.dart';
import 'package:dashboard_core/src/providers.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// `PAYMENT_METHODS` (`data/config/constants.ts`): the built-in ones.
const List<String> builtInPaymentMethods = [
  'cash',
  'card',
  'digital_wallet',
  splitPayment,
  'talabat_online',
  'talabat_cash',
];

/// A split sale's own word on the order (its legs name the real methods).
const String splitPayment = 'mixed';

/// `GET /payment-methods`: the shop's own.
final shopPaymentMethodsProvider =
    FutureProvider.autoDispose<List<OrgPaymentMethod>>((ref) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/payment-methods'));
      return ref.watch(apiProvider).paymentMethods.listPaymentMethods();
    });

final _ownMethodsProvider =
    Provider.autoDispose<AsyncValue<List<OrgPaymentMethod>>?>(
      (ref) =>
          ref.watch(
            authzStateProvider.select((a) => a.can(Cap.paymentMethodsRead)),
          )
          ? ref.watch(shopPaymentMethodsProvider)
          : null,
    );

/// The methods the orders filter offers; null while the shop's are loading.
final paymentNamesProvider = Provider.autoDispose<List<String>?>((ref) {
  final own = ref.watch(_ownMethodsProvider);
  if (own == null || own.failedFirst) return builtInPaymentMethods;
  final names = own.value?.map((m) => m.name).toList();
  if (names == null || names.contains(splitPayment)) return names;
  return [...names, splitPayment];
});

/// [tProvider], with `payments.<method>` in the shop's own words for it.
final paymentTProvider = Provider.autoDispose<Translator>((ref) {
  final t = ref.watch(tProvider);
  final own = ref.watch(_ownMethodsProvider)?.value;
  if (own == null) return t;
  return _PaymentTranslator(t.strings, t.lang, {
    for (final m in own) ?_key(m): ?_wordOf(m, t.lang),
  });
});

String? _key(OrgPaymentMethod m) => m.name.isEmpty ? null : m.name;

/// `labelOf`: this language's word, else English, else Arabic; null when the
/// shop gave none.
String? _wordOf(OrgPaymentMethod m, String lang) {
  final tr = m.labelTranslations;
  if (tr is! Map) return null;
  for (final l in [lang, 'en', 'ar']) {
    final v = tr[l];
    if (v is String && v.isNotEmpty) return v;
  }
  return null;
}

class _PaymentTranslator extends Translator {
  const _PaymentTranslator(super.strings, super.lang, this.own);

  final Map<String, String> own;

  static const _prefix = 'payments.';

  String? _own(String key) =>
      key.startsWith(_prefix) ? own[key.substring(_prefix.length)] : null;

  @override
  String call(
    String key, {
    Map<String, Object?>? args,
    num? count,
    String? defaultValue,
    Map<String, String>? defaultValues,
  }) =>
      _own(key) ??
      super.call(
        key,
        args: args,
        count: count,
        defaultValue: defaultValue,
        defaultValues: defaultValues,
      );

  @override
  bool exists(String key, {num? count}) =>
      _own(key) != null || super.exists(key, count: count);

  @override
  bool operator ==(Object other) =>
      other is _PaymentTranslator &&
      super == other &&
      mapEquals(other.own, own);

  @override
  int get hashCode => Object.hash(super.hashCode, own.length);
}
