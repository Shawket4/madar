/// Reads several of the sell pages make and no unit owns: the shop's payment
/// methods, money given back on an order, the loyalty card's tracks and a
/// member's wallets. Another area that owns one registers later and wins.
library;

import 'package:dashboard_api/mock.dart';

/// Rows the scenario or a test adds: `refunds` (`RefundFull` JSON) and
/// `member_wallets` (`MemberWallet` JSON, the member's id).
abstract final class SharedTables {
  static const String refunds = 'sell_refunds';
  static const String wallets = 'sell_member_wallets';
}

void registerSellSharedMocks(MockServer server, MockDb db) {
  server
    ..on('GET', '/payment-methods', (req) {
      req.requireCap('payment_methods.read');
      final at = req.now.toUtc().toIso8601String();
      return MockResponse.ok([
        for (final name in const [
          'cash',
          'card',
          'digital_wallet',
          'talabat_online',
          'talabat_cash',
        ])
          {
            'id': 'pm-$name',
            'org_id': req.persona.orgId ?? '',
            'name': name,
            'icon': name == 'cash' ? 'banknote' : 'credit-card',
            'color': 'teal',
            'is_cash': name.endsWith('cash'),
            'is_active': true,
            'label_translations': null,
            'visible_in_integrations': true,
            'created_at': at,
            'updated_at': at,
          },
      ]);
    })
    ..on('GET', '/refunds/order/{orderId}', (req) {
      req.requireCap('refunds.read');
      final id = req.param('orderId');
      final rows = [
        for (final r in db[SharedTables.refunds].rows)
          if (r['order_id'] == id) r,
      ];
      final back = rows.fold(0, (s, r) => s + (r['amount']! as int));
      return MockResponse.ok({
        'order_id': id,
        'order_status': 'completed',
        'refund_count': rows.length,
        'refunded_amount': back,
        'refunded_cash': 0,
        'refundable_remaining': 0,
        'total_amount': 0,
        'refunds': rows,
      });
    })
    ..on('GET', '/loyalty/tracks', (req) {
      req.requireCap('loyalty.read');
      return MockResponse.ok({
        'mode': 'points',
        'stamp_unit': 'order',
        'track_one_size': 10,
        'tracks': const <Object?>[],
      });
    })
    ..on('GET', '/loyalty/members/{id}/wallet', (req) {
      req.requireCap('loyalty.members.list');
      return MockResponse.ok(
        db[SharedTables.wallets].find(req.param('id')) ??
            const {
              'apple_devices': 0,
              'google_card': false,
              'marketing_opt_out': false,
              'messages_received': 0,
            },
      );
    });
}
