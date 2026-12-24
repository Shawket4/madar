// A till whose core cannot start: its page with "Retry" shows as soon as the
// start has failed, and nothing is tried again until somebody asks.

import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madar/app/boot.dart';
import 'package:madar/main.dart';

class _Broken extends BootNotifier {
  static int starts = 0;

  @override
  Future<BootData> build() async {
    starts++;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    throw const BootFailure(message: 'No core here', retryLabel: 'Retry');
  }
}

void main() {
  testWidgets('a till that cannot start says so at once', (tester) async {
    _Broken.starts = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [bootProvider.overrideWith(_Broken.new)],
        child: const MadarApp(),
      ),
    );
    final splash = find.byKey(const ValueKey('splash'));
    final page = find.text('No core here');
    Future<void> settle() async {
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.pump(MotionSpec.gentleDuration * 2);
    }

    expect(splash, findsOneWidget);
    await settle();
    expect(page, findsOneWidget);
    expect(splash, findsNothing);

    await tester.pump(const Duration(minutes: 2));
    expect(_Broken.starts, 1, reason: 'nobody asked for another start');

    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(splash, findsOneWidget, reason: 'the tap shows');
    await settle();
    expect(page, findsOneWidget);
    expect(_Broken.starts, 2);
  });
}
