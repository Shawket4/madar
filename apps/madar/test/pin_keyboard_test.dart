// Every PIN in the app types from a computer's keyboard, whatever happened on
// the screen before (owner, 2026-12-12: "Typing in the pin on a computer
// still doesn't work sometimes keyboard input is what I mean").
//
// The 0.22.0 fix made the sign-in pad and the re-sign-in sheet listen to the
// keyboard itself. The PIN FIELDS (Ask a manager, the review batch, a
// clock-in at the till) still typed only through the focus, and on a
// computer the focus leaves a field: a click anywhere outside it, and the
// field turning itself off while a wrong PIN is checked. After either, the
// manager's digits went nowhere. Every PIN entry now goes through the one
// PIN keyboard handler (`MadarPinKeys`).
//
// Each test runs every PIN entry, on Windows. `_key` delivers a key the way
// the desktop engine does: to the app's key handlers first, and only a key
// nobody handled reaches a focused text field, as text (Enter as its
// Return). So a field that has the focus types here exactly as it does on
// the till, and one that lost it does not.

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_auth/feature_auth.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:feature_till/feature_till.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

final _onAComputer = TargetPlatformVariant.only(TargetPlatform.windows);

/// Refuses every PIN, the way the core does a wrong one.
class _Bridge implements MadarBridge {
  int submits = 0;

  /// Someone is signed in: the re-sign-in sheet only exists over a session,
  /// and since P1 it closes itself when a refusal leaves no session behind
  /// (the account was removed).
  bool signedIn = false;

  static const _session = SessionSnapshot(
    userId: 'u-1',
    displayName: 'Sara',
    role: 'teller',
    currencyCode: 'EGP',
    taxRate: 0.14,
    taxInclusive: true,
    serviceChargeRate: 0,
    serviceChargeTaxable: false,
    requireTableForOrders: false,
    online: true,
    permissionsLoaded: true,
  );

  static const _wrong = MadarError.forbidden(
    action: 'That PIN is not right.',
    resource: 'pin',
  );

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final can = fakeCanInvocation(invocation, () => null);
    if (can != null) return can;
    final name = invocation.memberName;
    if (name == #tr) return invocation.namedArguments[#key];
    if (name == #appRoute) return AppRoute.login;
    if (name == #currentSession) return signedIn ? _session : null;
    if (name == #pinWaitSeconds) return 0;
    if (name == #ownOpenTill) return null;
    if (name == #tillLock) throw StateError('no lock in this test');
    if (name == #deviceConfig) {
      return const DeviceConfigView(
        reconfiguring: false,
        configured: true,
        branchId: 'br-1',
        branchName: 'Zamalek',
      );
    }
    if (name == #signIn || name == #login) {
      submits++;
      return Future<SessionSnapshot>.error(_wrong);
    }
    if (name == #tillPunch) {
      submits++;
      return Future<TillPunchView>.error(_wrong);
    }
    return null;
  }
}

/// One PIN entry: how it opens, a line of text on it to click, and whether
/// the PIN sits in a field (else in the sign-in state, behind a pad).
class _Entry {
  const _Entry(this.name, {required this.open, required this.text});

  final String name;
  final void Function(BuildContext context, _Bridge bridge)? open;
  final String text;

  bool get isPad => name.contains('sign-in');
}

final _entries = <_Entry>[
  const _Entry('the sign-in pad', open: null, text: 'login.welcome_back'),
  _Entry(
    'the re-sign-in sheet',
    open: (context, bridge) {
      bridge.signedIn = true;
      unawaited(showReauthSheet(context));
    },
    text: 'chrome.reauth_title',
  ),
  _Entry(
    'Ask a manager',
    open: (context, bridge) => askManagerWith(
      context,
      reason: 'Void the latte',
      approve: (_) {
        bridge.submits++;
        return Future<ApprovalView>.error(_Bridge._wrong);
      },
    ),
    text: 'approval.desc',
  ),
  _Entry(
    'the review batch',
    open: (context, bridge) => askManagerBatch(
      context,
      reason: 'Clear 3 stuck sales',
      authorize: (_) {
        bridge.submits++;
        return Future<BatchAuthorizeView>.error(_Bridge._wrong);
      },
    ),
    text: 'Clear 3 stuck sales',
  ),
  _Entry(
    'a clock-in at the till',
    open: (context, _) => showTillPunch(context),
    text: 'staff.till_punch_hint',
  ),
];

/// What the test holds of the entry on screen.
class _Open {
  _Open(this.bridge, this.container);

  final _Bridge bridge;
  final ProviderContainer container;
}

Future<_Open> _mount(WidgetTester tester, _Entry entry) async {
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final bridge = _Bridge();
  final container = ProviderContainer(
    overrides: [bridgeProvider.overrideWithValue(bridge)],
  );
  addTearDown(container.dispose);
  late BuildContext host;
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: MadarTheme.light(),
        home: entry.open == null
            ? const LoginScreen()
            : Scaffold(
                body: Builder(
                  builder: (context) {
                    host = context;
                    return const SizedBox.expand();
                  },
                ),
              ),
      ),
    ),
  );
  entry.open?.call(host, bridge);
  await tester.pumpAndSettle();
  return _Open(bridge, container);
}

/// Unmounts it (the sign-in screen keeps a one-second clock).
Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
}

/// The PIN typed so far.
String _typed(WidgetTester tester, _Entry entry, _Open open) {
  if (entry.isPad) return open.container.read(authProvider).pin;
  return tester.widget<TextField>(find.byType(TextField)).controller!.text;
}

EditableTextState? _focusedField(WidgetTester tester) {
  final primary = FocusManager.instance.primaryFocus;
  for (final state in tester.stateList<EditableTextState>(
    find.byType(EditableText),
  )) {
    if (state.widget.focusNode == primary) return state;
  }
  return null;
}

/// What the desktop engine does with a key no handler took: a focused field
/// gets its character, or its Return for Enter. Nothing else does.
Future<void> _engine(
  WidgetTester tester,
  LogicalKeyboardKey key,
  String? character,
) async {
  final field = _focusedField(tester);
  if (field == null) return;
  if (key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter) {
    await tester.testTextInput.receiveAction(TextInputAction.done);
    return;
  }
  if (character == null) return;
  final value = field.textEditingValue;
  final at = value.selection.isValid
      ? value.selection
      : TextSelection.collapsed(offset: value.text.length);
  tester.testTextInput.updateEditingValue(
    TextEditingValue(
      text: value.text.replaceRange(at.start, at.end, character),
      selection: TextSelection.collapsed(offset: at.start + character.length),
    ),
  );
}

Future<void> _key(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  String? character,
  PhysicalKeyboardKey? physicalKey,
  String? platform,
}) async {
  final handled = await tester.sendKeyEvent(
    key,
    character: character,
    physicalKey: physicalKey,
    platform: platform,
  );
  if (!handled) await _engine(tester, key, character);
  await tester.pump();
}

/// Digits typed on the number row.
Future<void> _type(WidgetTester tester, String digits) async {
  for (final d in digits.split('')) {
    await _key(tester, LogicalKeyboardKey(0x30 + int.parse(d)), character: d);
  }
}

/// A digit held down long enough to repeat.
Future<void> _hold(WidgetTester tester, String d) async {
  final key = LogicalKeyboardKey(0x30 + int.parse(d));
  if (!await tester.sendKeyDownEvent(key, character: d)) {
    await _engine(tester, key, d);
  }
  for (var i = 0; i < 2; i++) {
    if (!await tester.sendKeyRepeatEvent(key, character: d)) {
      await _engine(tester, key, d);
    }
  }
  await tester.sendKeyUpEvent(key);
  await tester.pump();
}

/// A wrong PIN: four digits and Enter, and the refusal settles.
Future<void> _wrongPin(WidgetTester tester, _Entry entry, _Open open) async {
  final before = open.bridge.submits;
  await _type(tester, '1234');
  await _key(tester, LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
  expect(open.bridge.submits, before + 1, reason: '${entry.name}: submitted');
  expect(_typed(tester, entry, open), '', reason: '${entry.name}: cleared');
}

/// A click with the mouse on the entry's own words, as anyone at a computer
/// does without thinking.
Future<void> _click(WidgetTester tester, _Entry entry) async {
  await tester.tap(find.text(entry.text), kind: PointerDeviceKind.mouse);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'every PIN entry: the number row, the keypad with Num Lock on and off, '
    'Arabic digits, a held key, Backspace, Enter and the keypad Enter',
    (tester) async {
      for (final entry in _entries) {
        final open = await _mount(tester, entry);
        await _key(tester, LogicalKeyboardKey.digit1, character: '1');
        await _key(tester, LogicalKeyboardKey.numpad2, character: '2');
        // Num Lock off: the keypad's 3 arrives as Page Down.
        await _key(
          tester,
          LogicalKeyboardKey.pageDown,
          physicalKey: PhysicalKeyboardKey.numpad3,
        );
        // An Arabic keyboard's digit row.
        await _key(tester, LogicalKeyboardKey.digit4, character: '٤');
        expect(_typed(tester, entry, open), '1234', reason: entry.name);

        // Held down a moment too long: one digit, not a run of them that
        // fills the PIN and submits it wrong.
        await _hold(tester, '5');
        expect(_typed(tester, entry, open), '12345', reason: entry.name);

        await _key(tester, LogicalKeyboardKey.backspace);
        expect(_typed(tester, entry, open), '1234', reason: entry.name);

        await _key(tester, LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(open.bridge.submits, 1, reason: '${entry.name}: Enter');

        await _type(tester, '9876');
        await _key(tester, LogicalKeyboardKey.numpadEnter, platform: 'linux');
        await tester.pumpAndSettle();
        expect(open.bridge.submits, 2, reason: '${entry.name}: keypad Enter');
        await _close(tester);
      }
    },
    variant: _onAComputer,
  );

  testWidgets('every PIN entry keeps the keyboard after a wrong PIN', (
    tester,
  ) async {
    for (final entry in _entries) {
      final open = await _mount(tester, entry);
      await _wrongPin(tester, entry, open);
      await _type(tester, '56');
      expect(_typed(tester, entry, open), '56', reason: entry.name);
      if (!entry.isPad) {
        // And the field shows it has the keyboard again.
        expect(
          _focusedField(tester),
          isNotNull,
          reason: '${entry.name}: the field took its focus back',
        );
      }
      await _close(tester);
    }
  }, variant: _onAComputer);

  testWidgets(
    'every PIN entry keeps the keyboard after a click anywhere on it, '
    'Delete included',
    (tester) async {
      for (final entry in _entries) {
        final open = await _mount(tester, entry);
        await _click(tester, entry);
        await _type(tester, '123');
        expect(_typed(tester, entry, open), '123', reason: entry.name);
        await _key(tester, LogicalKeyboardKey.delete);
        expect(_typed(tester, entry, open), '12', reason: entry.name);
        await _key(tester, LogicalKeyboardKey.backspace);
        expect(_typed(tester, entry, open), '1', reason: entry.name);
        await _close(tester);
      }
    },
    variant: _onAComputer,
  );

  // On their own, a dialog, a sheet and a window switch gave the old code's
  // focus back. The mouse is in use at a computer, though: each of these
  // starts with a click on the entry, as a person's would.

  testWidgets(
    'every PIN entry keeps the keyboard after a dialog opened and closed '
    'over it, and does not type under it',
    (tester) async {
      for (final entry in _entries) {
        final open = await _mount(tester, entry);
        await _click(tester, entry);
        final asked = showMadarConfirm(
          tester.element(find.text(entry.text)),
          title: 'Print the receipt?',
          confirmLabel: 'Print',
          cancelLabel: 'Not now',
        );
        await tester.pumpAndSettle();
        await _type(tester, '9');
        expect(_typed(tester, entry, open), '', reason: '${entry.name}: under');
        await tester.tap(find.text('Not now'), kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        expect(await asked, isFalse);
        await _type(tester, '12');
        expect(_typed(tester, entry, open), '12', reason: entry.name);
        await _close(tester);
      }
    },
    variant: _onAComputer,
  );

  testWidgets(
    'every PIN entry keeps the keyboard after a sheet opened and closed '
    'over it, and does not type under it',
    (tester) async {
      for (final entry in _entries) {
        final open = await _mount(tester, entry);
        await _click(tester, entry);
        final sheet = showMadarSheet<void>(
          tester.element(find.text(entry.text)),
          size: SheetSize.hug,
          builder: (_) => const SizedBox(height: 120, child: Text('Notes')),
        );
        await tester.pumpAndSettle();
        await _type(tester, '9');
        expect(_typed(tester, entry, open), '', reason: '${entry.name}: under');
        await _key(tester, LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await sheet;
        await _type(tester, '12');
        expect(_typed(tester, entry, open), '12', reason: entry.name);
        await _close(tester);
      }
    },
    variant: _onAComputer,
  );

  testWidgets(
    'every PIN entry keeps the keyboard after the app is paused and resumed '
    '(another window, Alt+Tab)',
    (tester) async {
      for (final entry in _entries) {
        final open = await _mount(tester, entry);
        await _click(tester, entry);
        for (final state in const [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
          await tester.pump();
        }
        await _type(tester, '12');
        expect(_typed(tester, entry, open), '12', reason: entry.name);
        await _close(tester);
      }
    },
    variant: _onAComputer,
  );
}
