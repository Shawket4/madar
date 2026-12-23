// Where combos and deals are sold: the form and what its one Save sends (the
// web's `sold-on-form.test.ts`).
import 'package:dashboard_api/dashboard_api.dart' show ComboSettings;
import 'package:dashboard_catalog_offers/src/offers/sold_on_form.dart';
import 'package:flutter_test/flutter_test.dart';

const _all = {'pos': true, 'qr': true, 'online': true, 'delivery': true};
final ComboSettings _saved = ComboSettings.fromJson({
  'min_margin': '0.5500',
  'channels': {'pos': true, 'qr': true, 'online': false, 'delivery': false},
  'branch_overrides': [
    {
      'branch_id': 'b-1',
      'sell': {'qr': false},
      'effective': _all,
    },
    // Only the hidden "delivery apps" switch: not a branch that differs.
    {
      'branch_id': 'b-3',
      'sell': {'delivery': false},
      'effective': _all,
    },
  ],
});

void main() {
  final form = SoldOnForm.from(_saved);

  test('shows the margin as a percent and only the branches that differ', () {
    expect(form.minMargin, '55');
    expect(form.sell, {
      SoldOnChannel.pos: true,
      SoldOnChannel.qr: true,
      SoldOnChannel.online: false,
    });
    expect(form.branches, {
      'b-1': {SoldOnChannel.qr: false},
    });
  });

  test('sends nothing when nothing changed', () {
    expect(soldOnWrites(_saved, form).any, isFalse);
  });

  test('keeps the stored delivery-apps answer when the business changes', () {
    final w = soldOnWrites(
      _saved,
      form.copyWith(
        minMargin: '60',
        sell: {...form.sell, SoldOnChannel.online: true},
      ),
    );
    expect(w.settings!.toJson(), {
      'min_margin': '0.6000',
      'channels': {'pos': true, 'qr': true, 'online': true, 'delivery': false},
    });
    final none = soldOnWrites(_saved, form.copyWith(minMargin: '')).settings!;
    expect(none.toJson()['min_margin'], isNull);
    expect(none.toJson().containsKey('min_margin'), isTrue);
  });

  test("writes a branch's whole override, and only that branch", () {
    final w = soldOnWrites(
      _saved,
      form.copyWith(
        branches: {
          'b-1': setBranchChannel(
            form.branches['b-1']!,
            form.sell,
            SoldOnChannel.online,
            true,
          ),
          for (final id in ['b-2', 'b-3'])
            id: setBranchChannel({}, form.sell, SoldOnChannel.pos, false),
        },
      ),
    );
    expect(w.settings, isNull);
    expect(w.clear, isEmpty);
    expect(
      {for (final p in w.put) p.branchId: p.sell.toJson()},
      {
        'b-1': {'pos': null, 'qr': false, 'online': true, 'delivery': null},
        'b-3': {'pos': false, 'qr': null, 'online': null, 'delivery': false},
        'b-2': {'pos': false, 'qr': null, 'online': null, 'delivery': null},
      },
    );
  });

  test('taken off the list, or set back, a branch follows again', () {
    expect(soldOnWrites(_saved, form.copyWith(branches: {})).clear, ['b-1']);
    final back = setBranchChannel(
      form.branches['b-1']!,
      form.sell,
      SoldOnChannel.qr,
      true,
    );
    expect(soldOnWrites(_saved, form.copyWith(branches: {'b-1': back})).clear, [
      'b-1',
    ]);
  });

  test('a branch added and left alone writes nothing', () {
    final w = soldOnWrites(
      _saved,
      form.copyWith(branches: {...form.branches, 'b-2': {}}),
    );
    expect(w.any, isFalse);
  });

  test('refuses a margin that is not 0 to under 100', () {
    for (final bad in ['-1', '100', 'abc']) {
      expect(marginOk(bad), isFalse, reason: bad);
    }
    for (final ok in ['', '0', '55.5']) {
      expect(marginOk(ok), isTrue, reason: ok);
    }
  });
}
