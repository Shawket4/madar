// The pay-out's "Expense advance to" picker lists the branch's people. On
// the till (E2E posnotif, iPad) it opened while the amount's keyboard was up,
// in a sheet shorter than the list: the rows overflowed and the last people
// could not be reached. The list scrolls.
import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_till/feature_till.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

class _Bridge implements MadarBridge {
  _Bridge({this.dawamOn = true});

  /// The org has Dawam switched on (minor #40).
  final bool dawamOn;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName;
    final args = invocation.namedArguments;
    // Nobody here may fix a pay-out (an older server says nothing).
    if (name == #refreshPayoutFixes) return Future<bool>.value(false);
    if (name == #currentTill) return Future<TillView?>.value();
    if (name == #tr) return args[#key];
    if (name == #listCashMovements) {
      return Future<List<CashMovementView>>.value(const []);
    }
    final none = fakeNoHubInvocation(invocation);
    if (none != null) return none;
    if (name == #tillFiguresVisible) return true;
    if (name == #tillDawamOn) return dawamOn;
    if (name == #formatMoney) return '${args[#minor]}';
    if (name == #payoutTypes) {
      return const [
        PayoutTypeView(key: 'expense', label: 'Expense'),
        PayoutTypeView(key: 'stock_purchase', label: 'Stock purchase'),
      ];
    }
    if (name == #branchPeople) {
      return Future<List<BranchPersonView>>.value([
        for (var i = 1; i <= 14; i++)
          BranchPersonView(employeeId: 'e$i', name: 'Person $i'),
      ]);
    }
    return null;
  }
}

void main() {
  testWidgets('a long branch list scrolls in the picker, nothing overflows', (
    tester,
  ) async {
    // A short window: the till's sheet with the keyboard up.
    tester.view
      ..physicalSize = const Size(1000, 640)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [bridgeProvider.overrideWithValue(_Bridge())],
        child: MaterialApp(
          theme: MadarTheme.light(),
          home: const Scaffold(
            body: SingleChildScrollView(child: CashInOutPanel()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('cash.expense_advance'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Person 1'), findsOneWidget);
    // The last person is reachable and can be picked.
    await tester.scrollUntilVisible(
      find.text('Person 14'),
      100,
      // The picker's own list: the newest Scrollable, on top of the panel.
      scrollable: find.byType(Scrollable).last,
    );
    // Built is not yet in view: the list builds a little past its edge.
    await tester.ensureVisible(find.text('Person 14'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Person 14'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      find.text('Person 14'),
      findsOneWidget,
      reason: 'picked: shown as the value',
    );

    // Looked at again and closed without a choice: still theirs.
    await tester.tap(find.text('cash.expense_advance'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Person 14'), findsOneWidget);

    // None takes them off.
    await tester.tap(find.text('cash.expense_advance'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('cash.expense_advance_none'));
    await tester.pumpAndSettle();
    expect(find.text('Person 14'), findsNothing);
    expect(find.text('cash.expense_advance_none'), findsOneWidget);
  });

  // Minor #40: with Dawam off a pay-out still offered "Expense advance to",
  // and the server refused the tag. Off, the picker is gone.
  testWidgets('with Dawam off a pay-out has no Expense advance to', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [bridgeProvider.overrideWithValue(_Bridge(dawamOn: false))],
        child: MaterialApp(
          theme: MadarTheme.light(),
          home: const Scaffold(
            body: SingleChildScrollView(child: CashInOutPanel()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('cash.pay_out'), findsWidgets, reason: 'the form is up');
    expect(find.text('cash.expense_advance'), findsNothing);
  });
}
