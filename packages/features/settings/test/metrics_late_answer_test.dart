// Metrics, two answers on their way at once: the period picked last is the one
// shown, whichever answer lands last.

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:feature_settings/src/metrics_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

class _Metrics implements PosMetricsView {
  _Metrics(this.preset);
  @override
  final String preset;
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Bridge implements MadarBridge {
  final asked = <String, Completer<PosMetricsView>>{};

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #posMetrics) {
      final preset = invocation.namedArguments[#preset] as String;
      return (asked[preset] = Completer<PosMetricsView>()).future;
    }
    return fakeConnectionInvocation(invocation);
  }
}

Future<(String, String?)> _shown(List<String> answers) async {
  final bridge = _Bridge();
  final c = ProviderContainer(
    overrides: [bridgeProvider.overrideWithValue(bridge)],
  );
  addTearDown(c.dispose);
  c.listen(metricsProvider, (_, _) {});
  final n = c.read(metricsProvider.notifier);
  unawaited(n.load()); // the screen opens on today
  unawaited(n.load(preset: 'this_month')); // the person picks this month
  for (final a in answers) {
    bridge.asked[a]!.complete(_Metrics(a));
    await Future<void>.delayed(Duration.zero);
  }
  final s = c.read(metricsProvider);
  return (s.preset, s.view?.preset);
}

void main() {
  test('control: answered in order, this month is shown', () async {
    expect(await _shown(['today', 'this_month']), ('this_month', 'this_month'));
  });

  test("today's late answer does not replace this month's", () async {
    expect(await _shown(['this_month', 'today']), ('this_month', 'this_month'));
  });
}
