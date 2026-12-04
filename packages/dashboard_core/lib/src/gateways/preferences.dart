/// Per-device preferences (the web's localStorage): the language, the scope
/// last used, the remembered authz answer.
library;

import 'dart:convert';

import 'package:dashboard_kit/dashboard_kit.dart' show DashPaging;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Reads are synchronous (the app loads the store once at boot); writes are
/// asynchronous and may fail quietly: a preference is a convenience, never
/// state that must survive.
abstract interface class PreferencesGateway {
  String? getString(String key);

  /// Stores [value]; null removes the key.
  Future<void> setString(String key, String? value);
}

extension PreferencesJson on PreferencesGateway {
  /// The JSON value under [key], or null when absent or unreadable.
  Object? getJson(String key) {
    final raw = getString(key);
    if (raw == null) return null;
    try {
      return json.decode(raw);
    } on FormatException {
      return null;
    }
  }

  Future<void> setJson(String key, Object? value) =>
      setString(key, value == null ? null : json.encode(value));
}

/// The device's preferences. The app overrides it (shared preferences); tests
/// use `MemoryPreferences` from package:dashboard_core/mock.dart.
final preferencesProvider = Provider<PreferencesGateway>(
  (ref) => throw StateError('preferencesProvider must be overridden at boot'),
);

/// Where the rows per page are kept (the web's localStorage key).
const String pageSizePrefKey = 'madar.list.pageSize';

/// Rows per page: ONE choice for every paged list on this device, read
/// through madar-paging (a stored 20 or junk is the default). Server-paged
/// lists send it as `per_page`; the kit's pager sets it (the shell's
/// `DashKitScope` puts it above every list). Exports, option reads, top-N
/// reads and count probes never read it.
class PageSizeNotifier extends Notifier<int> {
  @override
  int build() => DashPaging.normalize(
    int.tryParse(
      ref.watch(preferencesProvider).getString(pageSizePrefKey) ?? '',
    ),
  );

  Future<void> set(int size) async {
    state = DashPaging.normalize(size);
    await ref.read(preferencesProvider).setString(pageSizePrefKey, '$state');
  }
}

final pageSizeProvider = NotifierProvider<PageSizeNotifier, int>(
  PageSizeNotifier.new,
);
