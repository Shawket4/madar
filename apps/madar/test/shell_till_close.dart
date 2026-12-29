part of 'shell_render_test.dart';

// ── A close always says so ───────────────────────────────────────────────────
//
// Closing a till changes the core's `tills` row, and the shell can hear of it
// before the close call itself has answered. It then goes back to the Till
// tab's root, which takes the Close till page away. What a teller is owed
// after a close (the Z report, or their own count where the branch hides it)
// must not go with the page.

/// A core whose close answers when the test says so.
class _ClosingBridge extends _FakeBridge {
  _ClosingBridge({required this.rule, super.online});

  /// `show` or `hide`: what the person who closes sees after it.
  final String rule;

  /// The close in flight; null before it was asked for.
  Completer<CloseTillOutcomeView>? closing;

  /// The core's answer: closed, sent or waiting to be sent.
  void answer() => closing!.complete(
    CloseTillOutcomeView(queued: !online, reconciliation: const []),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName;
    if (name == #tillCloseReport) return rule;
    if (name == #closeTill) {
      return (closing = Completer<CloseTillOutcomeView>()).future;
    }
    return super.noSuchMethod(invocation);
  }
}

/// The Close till page, opened the way a teller opens it.
Future<void> _toCloseTill(WidgetTester tester) async {
  await _tab(tester, 'till');
  final button = find.widgetWithText(MadarButton, coreWord('till.close_title'));
  if (button.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      button,
      200,
      scrollable: find
          .descendant(
            of: find.byType(TillScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
  }
  await tester.ensureVisible(button.first);
  await tester.tap(button.first);
  await _settle(tester);
  expect(find.byType(CloseTillScreen), findsOneWidget);
}

/// Counts the drawer to what is expected and presses Close till.
Future<void> _countAndClose(WidgetTester tester) async {
  final count = find.descendant(
    of: find.byKey(const ValueKey('close-count')),
    matching: find.byType(EditableText),
  );
  await tester.ensureVisible(count);
  await tester.enterText(
    count,
    '${_report(fromServer: true).expectedCashMinor / 100}',
  );
  await _settle(tester);
  final close = find.descendant(
    of: find.byType(CloseTillScreen),
    matching: find.widgetWithText(MadarButton, coreWord('till.close_title')),
  );
  await tester.ensureVisible(close.last);
  await _settle(tester);
  await tester.tap(close.last);
  await _settle(tester);
}

void tillCloseMain() {
  for (final (device, size) in [('tablet', _ipad), ('phone', _phone)]) {
    for (final rule in ['show', 'hide']) {
      for (final online in [true, false]) {
        for (final heardFirst in [true, false]) {
          testWidgets('a close is said: $device, report $rule, '
              '${online ? 'sent' : 'queued offline'}, the shell hears '
              '${heardFirst ? 'first' : 'after'}', (tester) async {
            final bridge = _ClosingBridge(rule: rule, online: online);
            final container = await _mount(tester, bridge: bridge, size: size);
            await _toCloseTill(tester);
            await _countAndClose(tester);
            expect(bridge.closing, isNotNull, reason: 'the core was asked');

            void heard() {
              bridge.tillOpen = false;
              container.read(drawerTickProvider.notifier).bump();
            }

            if (heardFirst) {
              heard();
              await _settle(tester);
              expect(container.read(shellProvider).till, isNull);
              bridge.answer();
            } else {
              bridge.answer();
              await _settle(tester);
              heard();
            }
            await _settle(tester);

            expect(tester.takeException(), isNull);
            final said = rule == 'show' ? TillReportSheet : TillClosedSheet;
            expect(find.byType(said), findsOneWidget);
            if (rule == 'show') {
              final sheet = tester.widget<TillReportSheet>(find.byType(said));
              expect(sheet.tillId, 'sh-1', reason: "the closed till's own");
              expect(sheet.closed, isTrue);
            } else {
              expect(find.byType(TillReportSheet), findsNothing);
            }

            // Done goes back to where the next till is opened.
            await tester.tap(
              find.descendant(
                of: find.byType(said),
                matching: find.widgetWithText(
                  MadarButton,
                  coreWord('common.done'),
                ),
              ),
            );
            await _settle(tester);
            expect(find.byType(said), findsNothing);
            expect(find.byType(CloseTillScreen), findsNothing);
            expect(find.byType(OpenTillScreen), findsOneWidget);
            await tester.pumpWidget(const SizedBox.shrink());
          });
        }
      }
    }

    testWidgets('a till closed on another device leaves the close page, with '
        'nothing said here: $device', (tester) async {
      final bridge = _ClosingBridge(rule: 'show');
      final container = await _mount(tester, bridge: bridge, size: size);
      await _toCloseTill(tester);
      bridge.tillOpen = false;
      container.read(drawerTickProvider.notifier).bump();
      await _settle(tester);
      expect(bridge.closing, isNull, reason: 'nothing was closed here');
      expect(find.byType(CloseTillScreen), findsNothing);
      expect(find.byType(TillReportSheet), findsNothing);
      expect(find.byType(TillClosedSheet), findsNothing);
      expect(find.byType(OpenTillScreen), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
