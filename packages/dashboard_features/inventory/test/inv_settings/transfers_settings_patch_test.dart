// Release D: the Transfers settings Save sends only what changed, plus the
// current variance percent (the PUT requires it).
import 'package:dashboard_api/dashboard_api.dart' show OrgInventorySettings;
import 'package:dashboard_inventory/src/inv_settings/transfers_settings_card.dart';
import 'package:flutter_test/flutter_test.dart';

OrgInventorySettings _server({
  String rule = 'open',
  int? approve,
  bool partial = false,
  bool review = false,
  String pricing = 'cost',
  int markup = 0,
  int overdue = 24,
}) => OrgInventorySettings.fromJson({
  'stocktake_variance_threshold_pct': 7.5,
  'transfer_rule': rule,
  'transfer_approve_over': approve,
  'transfer_partial_receive': partial,
  'transfer_difference_review': review,
  'transfer_pricing': pricing,
  'transfer_markup_bp': markup,
  'transfer_overdue_hours': overdue,
  'transfer_location_markups': <Object>[],
});

Map<String, Object?> _patch(
  OrgInventorySettings s, {
  String rule = 'open',
  String approve = '',
  bool partial = false,
  bool review = false,
  String pricing = 'cost',
  String markup = '0',
  String overdue = '24',
}) => buildTransferSettingsPatch(
  server: s,
  rule: rule,
  approveOver: approve,
  partial: partial,
  review: review,
  pricing: pricing,
  markup: markup,
  overdue: overdue,
  locationMarkups: const {},
).toJson();

void main() {
  test('nothing changed: only the current variance percent goes', () {
    expect(_patch(_server()), {'stocktake_variance_threshold_pct': 7.5});
  });

  test('a changed rule and a partial switch go, nothing else does', () {
    expect(_patch(_server(), rule: 'request_accept', partial: true), {
      'stocktake_variance_threshold_pct': 7.5,
      'transfer_rule': 'request_accept',
      'transfer_partial_receive': true,
    });
  });

  test('the approval limit is pounds on screen, piastres on the wire, and '
      'clearing it says null', () {
    expect(_patch(_server(), approve: '500')['transfer_approve_over'], 50000);
    final cleared = _patch(_server(approve: 50000));
    expect(cleared.containsKey('transfer_approve_over'), isTrue);
    expect(cleared['transfer_approve_over'], isNull);
  });

  test('markup is basis points (20% = 2000)', () {
    final p = _patch(_server(), pricing: 'cost_plus', markup: '20');
    expect(p['transfer_pricing'], 'cost_plus');
    expect(p['transfer_markup_bp'], 2000);
    expect(basisPoints('12.5'), 1250);
    expect(percentText(2000), '20');
    expect(piastresText(50000), '500');
  });
}
