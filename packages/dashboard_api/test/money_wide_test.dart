// Money widening W4: a money figure above 2^31 (3_000_000_000 piastres =
// 30,000,000.00 EGP) survives the client's decode and encode unchanged.
// Dart `int` is 64-bit either way, so this holds before and after the
// int32 -> int64 spec change.
import 'dart:convert';

import 'package:dashboard_api/dashboard_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const big = 3000000000;
  const justOver = 2147483648;

  test('PaymentLeg keeps an amount above 2^31 through JSON', () {
    for (final v in [big, justOver]) {
      final wire =
          jsonDecode('{"method":"card","amount":$v}') as Map<String, Object?>;
      final leg = PaymentLeg.fromJson(wire);
      expect(leg.amount, v);
      expect(leg.toJson()['amount'], v);
      expect(jsonEncode(leg.toJson()), contains('"amount":$v'));
      expect(PaymentLeg.fromJson(leg.toJson()).amount, v);
    }
  });

  test('SettleOpenTicketRequest keeps nullable money fields above 2^31', () {
    final r = SettleOpenTicketRequest.fromJson(
      jsonDecode(
            '{"payment_method":"cash","till_id":"t1",'
            '"amount_tendered":$big,"change_given":$justOver}',
          )
          as Map<String, Object?>,
    );
    expect(r.amountTendered, big);
    expect(r.changeGiven, justOver);
    final out = r.toJson();
    expect(out['amount_tendered'], big);
    expect(out['change_given'], justOver);
  });
}
