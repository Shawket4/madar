// The branch as a form, and the form as a save (the web's details.test.ts).
import 'package:dashboard_admin/src/branches/branch_details.dart';
import 'package:dashboard_admin/src/shared/form_draft.dart';
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_test/flutter_test.dart';

Branch _branch([Map<String, Object?> over = const {}]) => Branch.fromJson({
  'id': 'b1',
  'org_id': 'o1',
  'code': 'ZAM',
  'name': 'Zamalek',
  'kind': 'branch',
  'is_active': true,
  'timezone': 'Africa/Cairo',
  'timezone_own': 'Africa/Cairo',
  'geo_radius_meters': 200,
  'old_bill_hours': 3,
  'order_flow_enabled': false,
  'order_flow_receipt_qr': false,
  'pick_teller_at_checkout': false,
  'serve_pick_effective': 'off',
  'created_at': '2026-01-04T08:00:00Z',
  'updated_at': '2026-01-04T08:00:00Z',
  ...over,
});

/// The save of [b] opened and left as it is, but for [edit].
Map<String, Object?> _saved(
  Branch b, [
  Map<String, Object?> edit = const {},
  bool withTax = false,
]) {
  final d = FormDraft(branchDetailsOf(b, null));
  edit.forEach(d.set);
  return branchPatch(d, b, withTax: withTax).toJson();
}

void main() {
  group(
    'the zone: `timezone` is the effective one, so only a change is sent',
    () {
      test('untouched, it is not sent', () {
        expect(_saved(_branch(), {'name': 'Z2'})['name'], 'Z2');
        expect(_saved(_branch(), {'name': 'Z2'}), isNot(contains('timezone')));
      });

      test(
        'a branch that follows the business shows it and keeps following',
        () {
          final b = _branch({'timezone': 'Asia/Riyadh', 'timezone_own': null});
          expect(
            branchDetailsOf(b, null)['timezone'],
            DashTimezoneSelect.inheritValue,
          );
          expect(_saved(b), isNot(contains('timezone')));
          expect(
            _saved(b, {'timezone': 'Asia/Dubai'})['timezone'],
            'Asia/Dubai',
          );
        },
      );

      test('going back to the business is an explicit null', () {
        final sent = _saved(
          _branch({
            'timezone': 'Europe/London',
            'timezone_own': 'Europe/London',
          }),
          {'timezone': DashTimezoneSelect.inheritValue},
        );
        expect(sent, containsPair('timezone', null));
      });
    },
  );

  test('till rules have one home, Settings: a save here never sends them', () {
    final sent = _saved(
      _branch({
        'serve_pick': 'off',
        'order_flow_enabled': true,
        'standard_float': 5000,
      }),
      {'name': 'Z2'},
    );
    for (final k in [
      'serve_pick',
      'order_flow_enabled',
      'order_flow_receipt_qr',
      'order_flow_late_minutes',
      'standard_float',
      'old_bill_hours',
      'printer_brand',
      'printer_ip',
      'printer_port',
    ]) {
      expect(sent, isNot(contains(k)));
    }
  });

  group('tax: Madar only, per field', () {
    const fields = [
      'tax_rate',
      'tax_inclusive',
      'service_charge_rate',
      'service_charge_taxable',
    ];
    final partly = _branch({'tax_rate': 0.05});

    test('never written by someone who does not see it', () {
      for (final k in fields) {
        expect(_saved(partly), isNot(contains(k)));
      }
    });

    test('a partly set override is kept whole', () {
      expect(_saved(partly, const {}, true), containsPair('tax_rate', 0.05));
    });

    test('switched off, every part goes back to the business', () {
      final sent = _saved(partly, {'tax_override': false}, true);
      for (final k in fields) {
        expect(sent, containsPair(k, null));
      }
    });
  });

  test('the type only when changed; a phone taken off is an empty string, the '
      'one thing the server clears it on', () {
    expect(_saved(_branch()), isNot(contains('kind')));
    expect(
      _saved(_branch(), {'kind': BranchKind.warehouse})['kind'],
      'warehouse',
    );
    expect(_saved(_branch({'phone': '0100'}), {'phone': ' '})['phone'], '');
    expect(_saved(_branch()), isNot(containsPair('phone', '')));
  });

  test('phones: landlines and hotlines are fine, a stub is not', () {
    for (final ok in [
      '',
      '  ',
      '01001234567',
      '+20 2 2222 3333',
      '19123',
      '١٩١٢٣',
    ]) {
      expect(isBranchPhone(ok), isTrue, reason: ok);
    }
    expect(isBranchPhone('12'), isFalse);
    expect(isBranchPhone('0100'), isFalse);
  });

  test('a draft keeps typing and follows everything else', () {
    final d = FormDraft({'name': 'A', 'phone': '1'})..set('name', 'A2');
    d.follow({'name': 'B', 'phone': '2'});
    expect((d.get<String>('name'), d.get<String>('phone')), ('A2', '2'));
    d.set('name', 'B');
    expect(d.dirty, isFalse);
    d.set('phone', '3');
    final sent = d.sent;
    d.saved(sent);
    expect((d.dirty, d.get<String>('phone')), (false, '3'));
  });

  test('what is typed while a save runs is still to be saved', () {
    final d = FormDraft({'name': 'A', 'phone': '1'})..set('name', 'B');
    final sent = d.sent;
    d
      ..set('name', 'C')
      ..set('phone', '2')
      ..saved(sent);
    expect((d.touched('name'), d.touched('phone')), (true, true));
    expect((d.get<String>('name'), d.get<String>('phone')), ('C', '2'));
    d.set('name', 'B');
    expect(d.touched('name'), isFalse);
  });
}
