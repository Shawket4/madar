// An item is on or off as a whole: the till, the shop's page and the delivery
// channels all hide the item when ANY of its sizes is off. The page used to
// show an eye per size, so hiding Large took Regular off sale too (web
// `pricing-item-availability.test.tsx`).
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_catalog_menu/src/shared/unsaved_bar.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const _item = 'Iced Latte';
final String _regular = sizeId('iced_latte', 'Regular');
final String _large = sizeId('iced_latte', 'Large');
const _places = ['In-store', 'In-mall', 'Outside', 'Umbrella', 'Pickup'];

/// A server whose Iced Latte has only these overrides at Zamalek.
({MockServer server, MockDb db}) _with(
  List<({String size, String? channel, int? price, bool? available})> rows,
) {
  final s = pricingServer();
  final t = s.db[MenuTables.priceOverrides];
  for (final o in [...t.rows]) {
    if (o['target_id'] == _regular || o['target_id'] == _large) {
      t.delete(o['id']! as String);
    }
  }
  for (final r in rows) {
    t.insert({
      'scope': r.channel == null ? 'branch' : 'branch_channel',
      'branch_id': SeedIds.zamalek,
      'channel': r.channel,
      'target_type': 'menu_item_size',
      'target_id': r.size,
      'price': r.price,
      'is_available': r.available,
    });
  }
  return s;
}

List<List<Object?>> _sent(DashHarness h, String method) => [
  for (final c in h.server.callsTo(overrideT, method: method))
    if (c.body case final Map<Object?, Object?> b)
      [b['target_id'], b['channel'], b['price'], b['is_available']],
];

Future<void> _save(DashHarness h) async {
  await h.tap(
    find.descendant(
      of: find.byType(MenuUnsavedBar),
      matching: find.text('Save'),
    ),
  );
  await h.flushTimers();
  expect(find.byType(MenuUnsavedBar), findsNothing);
}

const _hiddenInStore = [null];

void main() {
  for (final size in [DashSize.desktop, DashSize.phone]) {
    group('item availability (${size.name})', () {
      Future<DashHarness> open(
        WidgetTester tester, [
        List<({String size, String? channel, int? price, bool? available})>
            rows =
            const [],
      ]) async {
        final h = await pumpPricing(tester, seeded: _with(rows), size: size);
        await expand(h, _item);
        return h;
      }

      List<({String size, String? channel, int? price, bool? available})>
      hidden(List<String?> channels) => [
        for (final c in channels)
          for (final s in [_regular, _large])
            (size: s, channel: c, price: null, available: false),
      ];

      testWidgets('one switch per place for the item, none on a size', (
        tester,
      ) async {
        await open(tester);
        for (final p in _places) {
          expect(itemSwitch(_item, p), findsOneWidget, reason: p);
          expect(itemShown(tester, _item, p), isTrue, reason: p);
        }
        for (final s in [_regular, _large]) {
          expect(cellOf(s, 'in_store'), findsOneWidget);
          expect(toggleOf(s, 'in_store'), findsNothing);
        }
      });

      testWidgets('hiding the item writes every size', (tester) async {
        final h = await open(tester);
        await toggleItem(h, _item, 'In-store');
        expect(itemShown(tester, _item, 'In-store'), isFalse);
        await _save(h);
        expect(
          _sent(h, 'PUT'),
          unorderedEquals([
            [_regular, null, null, false],
            [_large, null, null, false],
          ]),
        );
        // A channel follows the branch until it says otherwise.
        expect(itemShown(tester, _item, 'Pickup'), isFalse);
      });

      testWidgets('one size hidden reads as hidden everywhere (that is what '
          'sells); showing the item clears it', (tester) async {
        final h = await open(tester, [
          (size: _large, channel: null, price: null, available: false),
        ]);
        expect(itemShown(tester, _item, 'In-store'), isFalse);
        expect(itemShown(tester, _item, 'Pickup'), isFalse);
        await toggleItem(h, _item, 'In-store');
        await _save(h);
        expect(_sent(h, 'PUT'), isEmpty);
        expect(_sent(h, 'DELETE'), [
          [_large, null, null, null],
        ]);
      });

      testWidgets('hidden in-store, shown on Pickup only: the choice is '
          'written, not just said', (tester) async {
        final h = await open(tester, hidden(_hiddenInStore));
        expect(itemShown(tester, _item, 'Pickup'), isFalse);
        await toggleItem(h, _item, 'Pickup');
        await _save(h);
        expect(
          _sent(h, 'PUT'),
          unorderedEquals([
            [_regular, 'pickup', null, true],
            [_large, 'pickup', null, true],
          ]),
        );
        expect(itemShown(tester, _item, 'Pickup'), isTrue);
        expect(itemShown(tester, _item, 'In-store'), isFalse);
      });

      testWidgets('back to what the branch does removes the channel\'s own '
          'setting', (tester) async {
        final h = await open(tester, hidden(['pickup']));
        await toggleItem(h, _item, 'Pickup');
        await _save(h);
        expect(_sent(h, 'PUT'), isEmpty);
        expect(
          _sent(h, 'DELETE'),
          unorderedEquals([
            [_regular, 'pickup', null, null],
            [_large, 'pickup', null, null],
          ]),
        );
      });

      testWidgets('a price keeps the item hidden where it was, and adds no '
          'setting where it follows the branch', (tester) async {
        final h = await open(tester, hidden(_hiddenInStore));
        await typePrice(h, _regular, 'in_store', '55');
        await typePrice(h, _regular, 'pickup', '60');
        await _save(h);
        expect(
          _sent(h, 'PUT'),
          unorderedEquals([
            [_regular, null, 5500, false],
            [_regular, 'pickup', 6000, null],
          ]),
        );
      });

      testWidgets('removing a size\'s own price keeps the item hidden there', (
        tester,
      ) async {
        final h = await open(tester, [
          (size: _regular, channel: 'pickup', price: 6000, available: false),
          (size: _large, channel: 'pickup', price: null, available: false),
        ]);
        await reveal(h, clearOf(_regular, 'pickup'));
        await h.tap(clearOf(_regular, 'pickup'));
        await _save(h);
        expect(_sent(h, 'DELETE'), isEmpty);
        expect(_sent(h, 'PUT'), [
          [_regular, 'pickup', null, false],
        ]);
      });
    });
  }
}
