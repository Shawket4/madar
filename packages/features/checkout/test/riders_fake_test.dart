// The screens are tested on a hand-written copy of the core's rules. This holds
// that copy to the core's own table of how a count opens (`riders_door_tests.rs`
// reads the same file), so a rule that changes there fails here instead of
// passing on a core that no longer exists.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

import 'riders_fake.dart';

/// The table's names, as this shop calls them.
String? _method(Object? name) => switch (name) {
  'cash' => 'Cash',
  'instapay' => 'InstaPay',
  _ => name as String?,
};

String _inShort(CountLine l) => [
  l.outcome,
  ?l.method?.toLowerCase(),
  if (l.cashMinor case final c?) '$c',
].join(' ');

void main() {
  final table =
      jsonDecode(
            File(
              '../../../rust-core/crates/madar-core/tests/fixtures/rider_counts.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;

  for (final raw in table['cases'] as List) {
    final kase = raw as Map<String, dynamic>;
    test('the fake opens a count as the core does: ${kase['name']}', () {
      final core = RidersCore(orders: const [], people: {'a': 'Ahmed'});
      for (final (i, raw) in (kase['orders'] as List).indexed) {
        final o = raw as Map<String, dynamic>;
        core.orders = [
          ...core.orders,
          streetOrder(
            '$i',
            status: 'out_for_delivery',
            rider: 'a',
            total: o['total'] as int? ?? 24000,
            hint: _method(o['hint']),
            prepaid: _method(o['prepaid']),
            minutesOut: o['out'] as int,
          ),
        ];
        if (o['door'] case final Map<String, dynamic> d) {
          core.doors['$i'] = DoorWord(
            outcome: d['outcome'] as String,
            method: _method(d['method']),
            cash: d['cash'] as int?,
            reason: d['reason'] as String?,
            ago: d['ago'] as int? ?? 1,
            by: d['by'] as String?,
          );
        }
      }
      final v = core.riderCount(riderId: 'a', lines: const [])!;
      expect([for (final r in v.rows) _inShort(r.line)], kase['opens']);
      expect(v.expectedMinor, kase['expected']);
      expect({
        'cash': v.rider.cashMinor,
        'done': v.rider.done,
        'coming_back': v.rider.comingBack,
      }, kase['strip']);
    });
  }
}
