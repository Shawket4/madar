// The Queue's Orders list says what each order holds (the core's `items`):
// the number alone does not say which cups to hand over. On a phone the items
// take a line of their own under the row; on a tablet, their own column.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_incoming/src/orders_segment.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _items = '1× Milkshake Sash (Classic), 1× Matcha Sash (Glass Cup)';

FlowUnitView _unit(String id, String number, {String? items}) => FlowUnitView(
  id: id,
  kind: 'counter',
  step: 'preparing',
  displayNumber: number,
  startedAtMs: 0,
  onTheWay: false,
  waitedSeconds: 120,
  late_: false,
  canHandOver: true,
  canReopen: false,
  queued: false,
  needsServePick: false,
  items: items,
  lines: const [],
);

class _Fake implements MadarBridge {
  @override
  Future<List<RideView>> deliveryRides() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName;
    if (name == #tr) {
      return coreWord(invocation.namedArguments[#key] as String);
    }
    if (name == #orderFlowSettings) {
      return const FlowSettings(
        enabled: true,
        receiptQr: false,
        lateAfterMinutes: 10,
        undoToastSeconds: 6,
      );
    }
    if (name == #orderFlowUnits) {
      return [_unit('u1', '0DE-1', items: _items), _unit('u2', '0DE-2')];
    }
    return null;
  }
}

Future<void> _pump(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [bridgeProvider.overrideWithValue(_Fake())],
      child: MaterialApp(
        theme: MadarTheme.light(),
        home: const Scaffold(
          body: RepaintBoundary(key: ValueKey('shot'), child: OrdersSegment()),
        ),
      ),
    ),
  );
  await tester.pump();
}

/// With `--dart-define=MADAR_RENDER=true`, the screen as a PNG under
/// `build/render/`.
Future<void> _capture(WidgetTester tester, String name) async {
  if (!const bool.fromEnvironment('MADAR_RENDER')) return;
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory('build/render')..createSync(recursive: true);
    File('${dir.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<void> _loadFonts() async {
  const cuts = ['Regular', 'Medium', 'SemiBold', 'Bold'];
  for (final family in [MadarType.fontFamily, MadarType.monoFamily]) {
    final loader = FontLoader('packages/${MadarType.fontPackage}/$family');
    for (final cut in cuts) {
      final file = File('../../design_system/assets/fonts/$family-$cut.ttf');
      loader.addFont(file.readAsBytes().then(ByteData.sublistView));
    }
    await loader.load();
  }
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('a phone row lists the items on a line as wide as the row', (
    tester,
  ) async {
    await _pump(tester, const Size(390, 844));
    final items = find.text(_items);
    expect(items, findsOneWidget);
    // Under the number, the pill and the action, not squeezed beside them.
    final action = find.byKey(const ValueKey('flow-hand-over:u1'));
    expect(
      tester.getTopLeft(items).dy,
      greaterThan(tester.getBottomLeft(find.text('#0DE-1')).dy),
    );
    expect(
      tester.getSize(items).width,
      greaterThan(tester.getTopLeft(action).dx),
      reason: 'it runs under the action, the row wide',
    );
    // An order whose lines this till does not hold keeps its plain row.
    expect(find.text('#0DE-2'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'orders-segment-phone');
  });

  testWidgets('a tablet shows the items in their own column', (tester) async {
    await _pump(tester, const Size(1194, 834));
    expect(
      find.text(coreWord('queue.col_items').toUpperCase()),
      findsOneWidget,
    );
    expect(find.text(_items), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'orders-segment-tablet');
  });
}
