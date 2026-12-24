import 'package:app_core/app_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// PIN length window: auto-submit at 6, reject below 4 (natives' maxPin /
/// submit guard). Shared by teller sign-in and mid-till re-auth.
const int _maxPin = 6;
const int _minPin = 4;

/// Sentinel for [AuthState.copyWith]'s nullable `error`.
const Object _unset = Object();

/// Device-setup is two steps: a manager authenticates, then picks the branch.
enum SetupPhase {
  /// Org email + password.
  credentials,

  /// Choose the branch to bind the till to.
  pickBranch,
}

/// The whole auth-flow surface: teller PIN entry (login + re-auth share the
/// buffer — they can never be on screen together) and the manager
/// device-setup stepper.
class AuthState {
  /// Creates an auth state (defaults = idle credentials phase).
  const AuthState({
    this.phase = SetupPhase.credentials,
    this.busy = false,
    this.error,
    this.pin = '',
    this.failCount = 0,
    this.pinWaitSeconds = 0,
    this.configVersion = 0,
    this.branches = const [],
  });

  /// Which device-setup step is showing.
  final SetupPhase phase;

  /// A bridge auth call is in flight (dims inputs, spins the CTA).
  final bool busy;

  /// Human-readable failure from the last auth call, if any.
  final UiText? error;

  /// Digits entered so far (drives the PIN dots).
  final String pin;

  /// Monotonic failure counter — bumped on EVERY rejected submit (including
  /// local short-PIN / empty-name guards that set no [error]) so the forms
  /// can `ref.listen` and run the shake + warning haptic exactly once per
  /// failure, like the natives' `fail()`.
  final int failCount;

  /// Seconds before this tablet may try a PIN again — the server's growing
  /// delay after wrong PINs (POS_SIGNIN_OVERHAUL §3.4). Above zero the keypad
  /// is disabled and the form counts down; it survives a restart because the
  /// core persists it.
  final int pinWaitSeconds;

  /// Bumped whenever a bridge call mutates `deviceConfig()` (reconfigure
  /// begin/cancel, branch bind) — screens that render from `deviceConfig()`
  /// watch this to re-read it.
  final int configVersion;

  /// Branches offered on [SetupPhase.pickBranch].
  final List<BranchView> branches;

  /// Copy with the given fields replaced ([error] supports null-out).
  AuthState copyWith({
    SetupPhase? phase,
    bool? busy,
    Object? error = _unset,
    String? pin,
    int? failCount,
    int? pinWaitSeconds,
    int? configVersion,
    List<BranchView>? branches,
  }) {
    return AuthState(
      phase: phase ?? this.phase,
      busy: busy ?? this.busy,
      error: identical(error, _unset) ? this.error : error as UiText?,
      pin: pin ?? this.pin,
      failCount: failCount ?? this.failCount,
      pinWaitSeconds: pinWaitSeconds ?? this.pinWaitSeconds,
      configVersion: configVersion ?? this.configVersion,
      branches: branches ?? this.branches,
    );
  }
}

/// The auth-flow notifier — every bridge auth mutation lives here and ends
/// with `shellProvider.notifier.refresh()` (the old `onStateChanged`).
class AuthNotifier extends Notifier<AuthState> {
  @override
  AuthState build() => const AuthState();

  MadarBridge get _bridge => ref.read(bridgeProvider);

  void _refreshShell() => ref.read(shellProvider.notifier).refresh();

  void _bumpFail() => state = state.copyWith(failCount: state.failCount + 1);

  /// Append a keypad digit. Returns true when the buffer just reached the
  /// auto-submit length — the caller then submits. Anything but a single
  /// ASCII digit is ignored (a hardware keyboard can send anything).
  bool pushDigit(String digit) {
    if (digit.length != 1 || !'0123456789'.contains(digit)) return false;
    if (state.busy || state.pinWaitSeconds > 0) return false;
    if (state.pin.length >= _maxPin) return false;
    state = state.copyWith(error: null, pin: state.pin + digit);
    return state.pin.length == _maxPin;
  }

  /// Re-read the growing-delay wait from the core. The PIN form calls it
  /// once a second; state only changes when the number does.
  void tickPinWait() {
    final left = _bridge.pinWaitSeconds();
    if (left != state.pinWaitSeconds) {
      state = state.copyWith(pinWaitSeconds: left);
    }
  }

  /// Delete the last keypad digit.
  void popDigit() {
    if (state.pin.isEmpty) return;
    state = state.copyWith(pin: state.pin.substring(0, state.pin.length - 1));
  }

  /// Counts the entries, so an answer that lands after its sheet was closed
  /// says nothing to whoever types next.
  int _entry = 0;

  /// Clear the PIN buffer + error/busy — called when the re-auth sheet opens
  /// and when it closes, so nobody inherits leftovers from a previous entry.
  void resetEntry() {
    if (!ref.mounted) return;
    _entry++;
    state = state.copyWith(pin: '', error: null, busy: false);
  }

  /// Shared PIN sign-in tail (teller login and mid-till re-auth). Returns
  /// true on success, bumps [AuthState.failCount] on failure, and clears the
  /// PIN either way.
  Future<bool> _signInPin(String? name) async {
    state = state.copyWith(busy: true, error: null);
    UiText? failure;
    try {
      await _bridge.signIn(
        req: LoginRequest(
          mode: LoginMode.pin,
          name: name,
          pin: state.pin,
          branchId: _bridge.deviceConfig().branchId,
        ),
      );
    } on MadarError catch (e) {
      failure = UiText.error(e);
    } on Exception catch (_) {
      failure = const UiText.key('err.generic');
    }
    _refreshShell();
    // A refusal for too many wrong PINs is shown as the live countdown, not
    // as a banner with a bare number in it.
    final wait = _bridge.pinWaitSeconds();
    state = state.copyWith(
      busy: false,
      error: wait > 0 ? null : failure,
      pinWaitSeconds: wait,
      // Answered either way: a PIN left here is the next person's sign-in.
      pin: '',
      failCount: failure != null ? state.failCount + 1 : state.failCount,
    );
    return failure == null;
  }

  /// Daily PIN sign-in. The PIN alone identifies the person (PIN-only
  /// sign-in, POS_SIGNIN_OVERHAUL §8.5); [name] is optional and only narrows
  /// the lookup when a caller has one. Rejects a short PIN locally (fail bump
  /// → shake), otherwise hits the bridge.
  Future<void> signInTeller({String? name}) async {
    final trimmed = name?.trim();
    if (state.pin.length < _minPin) {
      state = state.copyWith(
        error: const UiText.key('login.pin_too_short'),
        failCount: state.failCount + 1,
      );
      return;
    }
    await _signInPin(trimmed == null || trimmed.isEmpty ? null : trimmed);
  }

  /// Re-authenticate the SAME teller who owns the open till (no handover) —
  /// the natives' `reauth(pin)`. ONLINE-ONLY by design: this sheet exists to
  /// mint a fresh JWT from the server (an expired bearer parked the outbox),
  /// so the combined sign-in's offline PIN fallback would "succeed" locally
  /// without un-parking anything. A transport failure surfaces as the
  /// localized offline error and the sheet stays up. Returns true when sync
  /// actually resumed.
  Future<bool> reauthenticate() async {
    if (state.pin.length < _minPin) {
      _bumpFail();
      return false;
    }
    final name = _bridge.currentSession()?.displayName ?? '';
    final entry = _entry;
    state = state.copyWith(busy: true, error: null);
    UiText? failure;
    try {
      await _bridge.login(
        req: LoginRequest(
          mode: LoginMode.pin,
          name: name,
          pin: state.pin,
          branchId: _bridge.deviceConfig().branchId,
        ),
      );
    } on MadarError catch (e) {
      failure = UiText.error(e);
    } on Exception catch (_) {
      failure = const UiText.key('err.generic');
    }
    _refreshShell();
    if (entry != _entry) return failure == null;
    state = state.copyWith(
      busy: false,
      error: failure,
      pin: '',
      failCount: failure != null ? state.failCount + 1 : state.failCount,
    );
    return failure == null;
  }

  /// Best-effort logout — setup auth failures must never strand a session.
  Future<void> _quietLogout() async {
    try {
      await _bridge.logout(wipeOutbox: false);
    } on Exception catch (_) {}
  }

  /// Manager credentials → branch list (natives' `authenticateManager`).
  Future<void> authenticateManager({
    required String email,
    required String password,
  }) async {
    state = state.copyWith(busy: true, error: null);
    UiText? failure;
    var branches = const <BranchView>[];
    try {
      await _bridge.login(
        req: LoginRequest(
          mode: LoginMode.email,
          email: email.trim(),
          password: password,
        ),
      );
      branches = await _bridge.listBranches();
    } on MadarError catch (e) {
      failure = UiText.error(e);
      await _quietLogout();
    } on Exception catch (_) {
      failure = const UiText.key('err.generic');
      await _quietLogout();
    }
    _refreshShell();
    state = state.copyWith(
      busy: false,
      error: failure,
      phase: failure == null ? SetupPhase.pickBranch : state.phase,
      branches: failure == null ? branches : state.branches,
    );
  }

  /// Bind this device with a dashboard activation code — no manager login
  /// (POS_SIGNIN_OVERHAUL §4). On success the device is configured and the
  /// login screen moves to the PIN form; a refusal stays on the form with the
  /// reason.
  Future<void> activateDevice(String code) async {
    if (state.busy) return;
    final was = _bridge.deviceConfig().branchId;
    state = state.copyWith(busy: true, error: null);
    UiText? failure;
    try {
      await _bridge.activateDevice(code: code);
    } on MadarError catch (e) {
      failure = UiText.error(e);
    } on Exception catch (_) {
      failure = const UiText.key('err.generic');
    }
    if (failure != null) {
      state = state.copyWith(
        busy: false,
        error: failure,
        failCount: state.failCount + 1,
      );
      return;
    }
    state = state.copyWith(busy: false);
    _resetSetup();
    _leaveBranch(was);
  }

  /// Set up at another branch than [was], the core let go of everything it held
  /// of that one, so the app starts over too: no cart, menu or shift of the old
  /// branch stays on a screen.
  void _leaveBranch(String? was) {
    final moved =
        was != null && was.isNotEmpty && was != _bridge.deviceConfig().branchId;
    moved ? ref.read(deviceResetProvider.notifier).reset() : _refreshShell();
  }

  /// Reset the setup stepper to credentials and invalidate config-derived UI.
  void _resetSetup() {
    state = state.copyWith(
      phase: SetupPhase.credentials,
      branches: const [],
      error: null,
      configVersion: state.configVersion + 1,
    );
  }

  /// Bind the till to [branch], then sign the manager out so tellers sign in
  /// (natives' `bindBranch`).
  ///
  /// A failed bind stays on the branch list with the reason. It used to be
  /// swallowed and followed by the logout and the reset, so the manager
  /// landed back on an empty credentials form with the device still unbound
  /// and no word about why.
  Future<void> bindBranch(BranchView branch) async {
    if (state.busy) return;
    final was = _bridge.deviceConfig().branchId;
    state = state.copyWith(busy: true, error: null);
    UiText? failure;
    try {
      await _bridge.setDeviceBranch(
        branchId: branch.id,
        branchName: branch.name,
      );
    } on MadarError catch (e) {
      failure = UiText.error(e);
    } on Exception catch (_) {
      failure = const UiText.key('err.generic');
    }
    if (failure != null) {
      state = state.copyWith(busy: false, error: failure);
      return;
    }
    state = state.copyWith(busy: false);
    await _quietLogout();
    _resetSetup();
    _leaveBranch(was);
  }

  /// Re-confirm the existing branch to drop the reconfigure flag (natives'
  /// `cancelReconfigure`). A failure keeps the form up with the reason —
  /// resetting anyway would leave the device half-reconfigured.
  Future<void> cancelReconfigure() async {
    final config = _bridge.deviceConfig();
    final branchId = config.branchId;
    if (branchId != null && branchId.isNotEmpty) {
      UiText? failure;
      try {
        await _bridge.setDeviceBranch(
          branchId: branchId,
          branchName: config.branchName,
        );
      } on MadarError catch (e) {
        failure = UiText.error(e);
      } on Exception catch (_) {
        failure = const UiText.key('err.generic');
      }
      if (failure != null) {
        state = state.copyWith(error: failure);
        return;
      }
    }
    await _quietLogout();
    _resetSetup();
    _refreshShell();
  }

  /// Tear down the session (natives' `signOut`) — routing falls back to
  /// login. The shell owns the realtime/LAN lifecycles and reacts to the
  /// route change.
  Future<void> signOut() async {
    try {
      _bridge.unsubscribeRealtime();
    } on Exception catch (_) {}
    await _quietLogout();
    _refreshShell();
  }
}

/// The auth-flow state — teller PIN, device setup, re-auth.
final authProvider = NotifierProvider<AuthNotifier, AuthState>(
  AuthNotifier.new,
);
