import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tayar/data/backend.dart';
import 'package:tayar/data/models.dart';
import 'package:url_launcher/url_launcher.dart';

/// The server. Boot (or a test) says which one.
final backendProvider = Provider<RiderBackend>(
  (_) => throw UnimplementedError('override backendProvider at boot'),
);

/// This build runs on invented orders.
final demoProvider = Provider<bool>((_) => false);

/// What the screens draw, following the server.
class RiderNotifier extends Notifier<RiderSnapshot> {
  @override
  RiderSnapshot build() {
    final backend = ref.watch(backendProvider);
    final sub = backend.changes.listen((next) => state = next);
    ref.onDispose(sub.cancel);
    return backend.snapshot;
  }
}

final riderProvider = NotifierProvider<RiderNotifier, RiderSnapshot>(
  RiderNotifier.new,
);

/// The branch's clock, once a second while something on screen counts down.
final tickProvider = StreamProvider.autoDispose<DateTime>((ref) async* {
  final backend = ref.watch(backendProvider);
  yield backend.now();
  yield* Stream.periodic(const Duration(seconds: 1), (_) => backend.now());
});

/// The actions waiting for an answer, by name, so a button shows it and a
/// second tap does nothing.
class ActionsNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  /// Runs [call]; null means it worked.
  Future<RiderError?> run(
    String name,
    Future<void> Function(RiderBackend) call,
  ) async {
    if (state.contains(name)) return null;
    state = {...state, name};
    try {
      await call(ref.read(backendProvider));
      return null;
    } on RiderError catch (e) {
      return e;
    } finally {
      state = {...state}..remove(name);
    }
  }
}

final actionsProvider = NotifierProvider<ActionsNotifier, Set<String>>(
  ActionsNotifier.new,
);

/// Where the sign-in form is: the number, then the code sent to it.
@immutable
class SignInState {
  const SignInState({this.phone, this.error});

  /// The number a code went to; null while it is still being typed.
  final String? phone;
  final RiderError? error;
}

class SignInNotifier extends Notifier<SignInState> {
  @override
  SignInState build() {
    // A sign-out starts the form over.
    ref.watch(riderProvider.select((s) => s.me == null));
    return const SignInState();
  }

  Future<void> sendCode(String phone) async {
    final error = await ref
        .read(actionsProvider.notifier)
        .run('signIn', (b) => b.requestCode(phone));
    state = error == null
        ? SignInState(phone: phone)
        : SignInState(error: error);
  }

  Future<void> verify(String code) async {
    final phone = state.phone!;
    final error = await ref
        .read(actionsProvider.notifier)
        .run('signIn', (b) => b.signIn(phone, code));
    if (error != null) state = SignInState(phone: phone, error: error);
  }

  void changeNumber() => state = const SignInState();
}

final signInProvider = NotifierProvider<SignInNotifier, SignInState>(
  SignInNotifier.new,
);

/// Keeps the language and theme across starts. Boot overrides them.
final localePersisterProvider = Provider<void Function(String)>((_) => (_) {});
final themePersisterProvider = Provider<void Function(ThemeChoice)>(
  (_) => (_) {},
);

class LocaleNotifier extends Notifier<String> {
  LocaleNotifier([this.initial = 'ar']);

  final String initial;

  @override
  String build() => initial;

  void set(String locale) {
    state = locale;
    ref.read(localePersisterProvider)(locale);
  }
}

final localeProvider = NotifierProvider<LocaleNotifier, String>(
  LocaleNotifier.new,
);

class ThemeNotifier extends Notifier<ThemeChoice> {
  ThemeNotifier([this.initial = ThemeChoice.light]);

  final ThemeChoice initial;

  @override
  ThemeChoice build() => initial;

  void set(ThemeChoice choice) {
    state = choice;
    ref.read(themePersisterProvider)(choice);
  }
}

final themeProvider = NotifierProvider<ThemeNotifier, ThemeChoice>(
  ThemeNotifier.new,
);

/// The one toast, over every screen.
class ToastNotifier extends Notifier<ToastData?> {
  Timer? _timer;
  VoidCallback? _action;
  int _id = 0;

  @override
  ToastData? build() {
    ref.onDispose(() => _timer?.cancel());
    return null;
  }

  void show(
    String text, {
    ChipTone tone = ChipTone.success,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    _action = onAction;
    state = ToastData(
      id: ++_id,
      text: text,
      tone: tone,
      actionLabel: actionLabel,
      icon: switch (tone) {
        ChipTone.danger => 'exclamationmark.triangle',
        ChipTone.info => 'bell',
        _ => 'checkmark',
      },
    );
    _timer?.cancel();
    _timer = Timer(
      Duration(milliseconds: onAction == null ? 2600 : 6000),
      dismiss,
    );
  }

  void act() {
    final action = _action;
    dismiss();
    action?.call();
  }

  void dismiss() {
    _timer?.cancel();
    _action = null;
    state = null;
  }
}

final toastProvider = NotifierProvider<ToastNotifier, ToastData?>(
  ToastNotifier.new,
);

/// Opens a link in the phone's own app; false when nothing can.
final linkOpenerProvider = Provider<Future<bool> Function(Uri)>(
  (_) => (uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Exception {
      return false;
    }
  },
);
