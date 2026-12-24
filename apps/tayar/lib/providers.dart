import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderFamily;
import 'package:tayar/core/tayar_core.dart';
import 'package:tayar/platform/links.dart';

/// The core. Boot, or a test, says which one.
final tayarCoreProvider = Provider<TayarCore>(
  (_) => throw UnimplementedError('override tayarCoreProvider at boot'),
);

/// The language on screen. The core keeps it.
class LangNotifier extends Notifier<String> {
  @override
  String build() => ref.watch(tayarCoreProvider).lang;

  void set(String lang) {
    ref.read(tayarCoreProvider).setLang(lang);
    state = lang;
  }
}

final langProvider = NotifierProvider<LangNotifier, String>(LangNotifier.new);

typedef Words = String Function(String key, [Map<String, String> args]);

/// The core's words. A new function for a new language, so whoever watches it
/// draws again.
final wordsProvider = Provider<Words>((ref) {
  ref.watch(langProvider);
  final core = ref.watch(tayarCoreProvider);
  String say(String key, [Map<String, String> args = const {}]) =>
      core.tr(key, args);
  return say;
});

extension WordsX on WidgetRef {
  /// A word, while building. In a callback: `ref.read(wordsProvider)`.
  String tr(String key, [Map<String, String> args = const {}]) =>
      watch(wordsProvider)(key, args);
}

/// Everything the screens draw, as the core has it now.
class PictureNotifier extends Notifier<Picture> {
  late TayarCore _core;

  @override
  Picture build() {
    ref.watch(langProvider); // Its labels are words too.
    _core = ref.watch(tayarCoreProvider);
    final sub = _core.changes.listen((_) => state = _core.picture());
    ref.onDispose(sub.cancel);
    return _core.picture();
  }

  /// Asks the server. Without signal the picture says so.
  Future<void> refresh() => _core.refresh();

  /// What the rider said at the door. The list has it at once.
  Future<void> say(String orderId, DoorWord word) async {
    await _core.say(orderId, word);
    state = _core.picture();
  }

  Future<void> unsay(String orderId) async {
    await _core.unsay(orderId);
    state = _core.picture();
  }
}

final pictureProvider = NotifierProvider<PictureNotifier, Picture>(
  PictureNotifier.new,
);

/// One order, or null once it is no longer with this rider.
final ProviderFamily<Stop?, String> stopProvider = Provider.autoDispose.family(
  (ref, id) =>
      ref.watch(pictureProvider).stops.where((s) => s.id == id).firstOrNull,
);

/// Asks the server while the app is in front: on opening, on coming back, and
/// every 15 seconds. A push is quicker, and may never come.
class Beat extends Notifier<void> {
  static const every = Duration(seconds: 15);

  Timer? _timer;

  @override
  void build() {
    final connected = ref.watch(pictureProvider.select((p) => p.connected));
    final life = AppLifecycleListener(onShow: _start, onHide: _stop);
    ref.onDispose(() {
      _stop();
      life.dispose();
    });
    if (connected) scheduleMicrotask(_start);
  }

  void _start() {
    _stop();
    if (!ref.mounted || !ref.read(pictureProvider).connected) return;
    _ask();
    _timer = Timer.periodic(every, (_) => _ask());
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }

  void _ask() => unawaited(ref.read(pictureProvider.notifier).refresh());
}

final beatProvider = NotifierProvider<Beat, void>(Beat.new);

/// Remembers the theme across starts. Boot says where.
final themeKeeperProvider = Provider<void Function(ThemeChoice)>((_) => (_) {});

class ThemeNotifier extends Notifier<ThemeChoice> {
  ThemeNotifier([this.kept = ThemeChoice.light]);

  final ThemeChoice kept;

  @override
  ThemeChoice build() => kept;

  void set(ThemeChoice choice) {
    state = choice;
    ref.read(themeKeeperProvider)(choice);
  }
}

final themeProvider = NotifierProvider<ThemeNotifier, ThemeChoice>(
  ThemeNotifier.new,
);

/// May this phone ring when the bag changes? The platform answers.
abstract interface class Ringer {
  /// Null: this phone has no way to (no Google services, a build without
  /// Firebase).
  Future<bool?> rings();

  /// Asks for it, or opens the phone's settings once it was refused.
  Future<void> allow();
}

class _NoRinger implements Ringer {
  const _NoRinger();

  @override
  Future<bool?> rings() async => null;

  @override
  Future<void> allow() async {}
}

final ringerProvider = Provider<Ringer>((_) => const _NoRinger());

/// The answer, asked again each time Settings opens and when the rider comes
/// back from the phone's own settings.
final FutureProvider<bool?> ringsProvider = FutureProvider.autoDispose((ref) {
  final life = AppLifecycleListener(onShow: ref.invalidateSelf);
  ref.onDispose(life.dispose);
  return ref.watch(ringerProvider).rings();
});

/// Opens a call, WhatsApp or Google Maps; false when nothing on the phone can.
final linkOpenerProvider = Provider<Future<bool> Function(Uri)>(
  (_) => openLink,
);

/// The one toast, over every screen.
class ToastNotifier extends Notifier<ToastData?> {
  VoidCallback? _action;
  Timer? _timer;
  int _id = 0;

  @override
  ToastData? build() {
    ref.onDispose(() => _timer?.cancel());
    return null;
  }

  void show(
    String text, {
    ChipTone tone = ChipTone.success,
    String? icon,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    _action = onAction;
    state = ToastData(
      id: ++_id,
      text: text,
      tone: tone,
      icon:
          icon ??
          switch (tone) {
            ChipTone.danger || ChipTone.warning => 'exclamationmark.triangle',
            ChipTone.info => 'bell',
            _ => 'checkmark',
          },
      actionLabel: actionLabel,
    );
    _timer?.cancel();
    // Long enough to read; longer when there is something to reach for.
    _timer = Timer(Duration(seconds: onAction == null ? 5 : 8), dismiss);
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
