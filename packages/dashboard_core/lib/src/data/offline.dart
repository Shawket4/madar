/// Working with no network (the owner's requirement): even fully closed and
/// relaunched offline, the dashboard shows the latest data it has, says it
/// is offline and that the data may be out of date; with a network,
/// everything goes to the server as before.
///
/// All of it sits at the transport ([OfflineTransport]), so no page changes.
/// What is kept, under which key, and what a narrower range is are the
/// core's (madar-core `api_cache`, in its SQLite store, through
/// [OfflineCache]); this file only routes:
/// - every successful GET body is offered to the core, which keeps the ones
///   it may (keyed by the person, the org and branch in scope and the
///   request);
/// - online, a saved body is never shown in place of a live answer. The one
///   local answer online is a narrower date range the core derives exactly
///   from a wider answer read live less than [kQueryStaleTime] ago, as a
///   fresh cache hit;
/// - offline (the request never reached the server: [isOfflineError]), the
///   saved body for that request, or one derived from a saved wider range,
///   whichever was saved later, answers it, and the shell's banner shows
///   ([offlineProvider]); with nothing saved the offline error stands;
/// - a write that got no answer (status 0: no network, a timeout, a dropped
///   connection; the core cannot tell "never sent" from "sent, answer lost")
///   may have been done: it is never called "not saved", which invites the
///   retry that records it twice. It fails with [saveUnconfirmedCode] in
///   words that say so ("Couldn't confirm the save — checking…"), and the
///   open pages are read again so the person sees whether it landed. Nothing
///   is queued. A save that moves money or creates a record sends one key
///   per attempt where the server takes one (`AttemptKeys`), so pressing
///   Save again is the same save;
/// - the next answer from the server clears the banner and reads again
///   everything that was built on saved data.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/src/data/attempt_keys.dart' show actName;
import 'package:dashboard_core/src/data/query_cache.dart'
    show kQueryStaleTime, queryCacheProvider;
import 'package:dashboard_core/src/i18n/i18n_providers.dart';
import 'package:dashboard_core/src/scope/scope.dart';
import 'package:dashboard_core/src/session/session.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge_dashboard/rust_bridge_dashboard.dart'
    show ApiPair, CacheRequest, CacheScope, CachedAnswer, OfflineCache;

export 'package:rust_bridge_dashboard/rust_bridge_dashboard.dart'
    show CacheScope, OfflineCache;

/// The saved answers; null = nothing is saved and nothing is served from
/// disk (tests that do not ask for it). The boots open one: the core's own
/// store in real mode, one in memory in mock mode.
final offlineCacheProvider = Provider<OfflineCache?>((ref) => null);

/// [OfflineCache.inMemory] with the dashboard's stale time.
OfflineCache memoryOfflineCache() =>
    OfflineCache.inMemory(freshMs: kQueryStaleTime.inMilliseconds);

/// What the shell's banner reads.
class OfflineState {
  const OfflineState({this.savedAt, this.recoveries = 0});

  /// The oldest saved-at among the answers shown from disk since the server
  /// last answered; null while everything shown is live.
  final DateTime? savedAt;

  /// Bumps each time the server answers again after data came from disk:
  /// every read built on saved data is read again (`webCache` watches it).
  final int recoveries;

  bool get showing => savedAt != null;
}

class OfflineNotifier extends Notifier<OfflineState> {
  @override
  OfflineState build() {
    // A new person starts with nothing shown from disk.
    ref.watch(currentSessionProvider.select((s) => s?.user.id));
    return const OfflineState();
  }

  /// An answer from disk saved at [at] is being shown.
  void showedSaved(DateTime at) {
    final s = state.savedAt;
    if (s != null && !at.isBefore(s)) return;
    state = OfflineState(savedAt: at, recoveries: state.recoveries);
  }

  /// The server answered.
  void reachedServer() {
    if (!state.showing) return;
    state = OfflineState(recoveries: state.recoveries + 1);
  }
}

final offlineProvider = NotifierProvider<OfflineNotifier, OfflineState>(
  OfflineNotifier.new,
);

/// What [OfflineTransport] needs from the app.
abstract interface class OfflineHost {
  /// Who is asking, as far as the server's answer depends on it: the
  /// person, the org and the branch picked in the scope bar (null: every
  /// branch; the header the server reads is a function of it and the
  /// person, so this is never coarser). Null when nobody is signed in:
  /// nothing is saved or served.
  CacheScope? get scope;

  DateTime now();

  /// The zone the server cuts days in for [branchId] (null: every branch,
  /// the org's); null when not known for certain.
  String? zoneFor(String? branchId);

  /// "Couldn't confirm the save — checking…"
  String get unconfirmedWords;

  /// "This may already be saved. Check the list, then press Save again to
  /// save it once more."
  String get maybeSavedWords;

  /// Read again what the open pages show; true when that reached the
  /// server.
  Future<bool> recheck();

  void showedSaved(DateTime savedAt);

  void reachedServer();
}

/// [OfflineHost] over the provider container. It reads through
/// `ref.container`: the scope and branches are built on the transport, so a
/// `ref.read` from the transport's own ref is a circular dependency.
class RefOfflineHost implements OfflineHost {
  const RefOfflineHost(this.ref);

  final Ref ref;

  @override
  CacheScope? get scope {
    final session = ref.container.read(currentSessionProvider);
    if (session == null) return null;
    return CacheScope(
      user: session.user.id,
      org: ref.container.read(orgIdProvider),
      branch: ref.container.read(scopeProvider).branchId,
    );
  }

  @override
  DateTime now() => ref.container.read(clockProvider)();

  @override
  String? zoneFor(String? branchId) {
    if (branchId == null) {
      return ref.container.read(currentOrgProvider).value?.timezone;
    }
    for (final b
        in ref.container.read(branchesProvider).value ?? const <Branch>[]) {
      // `Branch.timezone` is the effective zone (branch → org → Cairo), the
      // one the server buckets in.
      if (b.id == branchId) return b.timezone;
    }
    return null;
  }

  @override
  String get unconfirmedWords =>
      ref.container.read(tProvider)('shell.saveUnconfirmed');

  @override
  String get maybeSavedWords =>
      ref.container.read(tProvider)('shell.saveMaybeSaved');

  @override
  Future<bool> recheck() async =>
      await ref.container.read(queryCacheProvider).refetchActive() == null;

  @override
  void showedSaved(DateTime savedAt) =>
      ref.container.read(offlineProvider.notifier).showedSaved(savedAt);

  @override
  void reachedServer() =>
      ref.container.read(offlineProvider.notifier).reachedServer();
}

/// POST endpoints that READ: a preview, a price check, a report query, an
/// export's render, a lookup. They are never saves: a failure is the plain
/// error (no "couldn't confirm", nothing re-read), and they are not held
/// (review B1: re-reading the page re-sent a failing preview, which re-read
/// the page again, for as long as the network was down). `test/
/// offline_transport_test.dart` holds every read-shaped POST of the API to
/// this list.
const List<String> readPostTemplates = [
  '/ai/chat',
  '/ai/chat/stream',
  '/auth/resolve-branch',
  '/choices/preview',
  '/combos/economics',
  '/delivery-orders/quote',
  '/exports/pdf',
  '/loyalty/birthday-preview',
  '/loyalty/broadcasts/audience',
  '/loyalty/card-design/preview',
  '/loyalty/lookup',
  '/loyalty/members/query',
  '/menu-items/{id}/preview',
  '/metrics/query',
  '/orders/preview-recipe',
  '/production/orders/{id}/preview',
  '/public/branches/{id}/cart-quote',
  '/public/tables/{id}/cart-quote',
  '/sync/pull',
];

final List<RegExp> _readPosts = [
  for (final t in readPostTemplates)
    RegExp('^${t.replaceAll(RegExp(r'\{[^}]+\}'), '[^/]+')}\$'),
];

/// Whether [request] is a POST that reads ([readPostTemplates]).
bool isReadPost(ApiRequest request) =>
    request.method.toUpperCase() == 'POST' &&
    _readPosts.any((r) => r.hasMatch(request.path.split('?').first));

/// The code of a save refused once because the same save got no answer a
/// moment ago and its endpoint takes no client key: it may already be saved
/// (review S2). The next press goes through.
const String saveMaybeSavedCode = 'SAVE_MAYBE_SAVED';

/// The save [error] (an unconfirmed or held save) was, to hand to
/// [UnconfirmedSaves.forget]; null for anything else.
String? saveSignatureOf(Object? error) {
  if (error is! ApiException) return null;
  final d = error.details;
  return d is Map && d['signature'] is String ? d['signature'] as String : null;
}

/// After a write got no answer: the re-read of the open pages (one at a
/// time, never back to back) and the saves that may have landed, by what
/// they sent. A save of an endpoint that takes no client key sent again
/// before anyone looked is held until the re-read lands, then refused once
/// (review S2); a dialog that looked in the re-read list and did not find
/// its record [forget]s it so Save goes straight through.
class UnconfirmedSaves {
  final Set<String> _pending = {};
  Future<bool>? _check;
  DateTime? _checkedAt;

  /// The re-read in flight, once it has landed (true: it reached the
  /// server); at once when none runs.
  Future<bool> get settled => _check ?? Future<bool>.value(true);

  /// The save [signature] was looked for and is not there: send it again
  /// without asking.
  void forget(String? signature) {
    if (signature != null) _pending.remove(signature);
  }
}

/// The app's [UnconfirmedSaves] (the transport and the dialogs share it).
final unconfirmedSavesProvider = Provider<UnconfirmedSaves>(
  (ref) => UnconfirmedSaves(),
);

/// No second re-read sooner than this after one ends: a write that fails
/// again and again (an autosave with no network) cannot keep the pages
/// reading.
const Duration kRecheckCooldown = Duration(seconds: 2);

/// The code of a write that got no answer: it may have been done
/// (FDASH-W2-11). `errors.codes.SAVE_UNCONFIRMED` words it for every area's
/// error text.
const String saveUnconfirmedCode = 'SAVE_UNCONFIRMED';

/// A failure that never reached the Madar server: no network (the core's
/// `Offline`, status 0), a captive portal, or a 403 without the backend's
/// `{"error": …}` envelope (a firewall answering in its place).
bool isOfflineError(Object e) =>
    e is ApiException &&
    (e.status == 0 || (e.status == 403 && !_hasEnvelope(e.details)));

bool _hasEnvelope(Object? details) =>
    details is Map && details['error'] is String;

/// The offline seam over the network transport; see the library comment.
class OfflineTransport implements ApiTransport {
  OfflineTransport(
    this.inner, {
    required this.cache,
    required this.host,
    UnconfirmedSaves? saves,
  }) : saves = saves ?? UnconfirmedSaves();

  final UnconfirmedSaves saves;

  final ApiTransport inner;

  /// Null: a plain pass-through.
  final OfflineCache? cache;
  final OfflineHost host;

  /// What was read may have changed (a write, a realtime nudge): nothing
  /// held so far answers for another range.
  void forgetRecent() => cache?.forgetRecent();

  @override
  Stream<String> stream(ApiRequest request) => inner.stream(request);

  @override
  Future<ApiResponse> send(ApiRequest request) async {
    final cache = this.cache;
    final get = request.method.toUpperCase() == 'GET';
    // No saved answers: a read passes straight through (a write is still
    // checked, below).
    if (cache == null && get) return inner.send(request);
    // Never inside a provider's synchronous build: the host reads providers.
    await null;
    // A POST that reads: the plain error, never a save's (review B1).
    if (!get && isReadPost(request)) return _plain(request);
    if (!get || cache == null) return _write(request);
    final scope = host.scope;
    if (scope == null) return _plain(request);
    final call = _call(request);
    final derived = cache.recent(
      scope: scope,
      request: call,
      nowMs: host.now().millisecondsSinceEpoch,
      zone: _zone(request.path),
    );
    if (derived != null) return _json(derived);
    try {
      final res = await inner.send(request);
      host.reachedServer();
      if (res.ok) {
        try {
          cache.save(
            scope: scope,
            request: call,
            headers: _pairs(res.headers),
            body: Uint8List.fromList(res.bodyBytes),
            atMs: host.now().millisecondsSinceEpoch,
          );
        } on Object {
          // Not kept: the answer itself is fine.
        }
      }
      return res;
    } on Object catch (e) {
      if (!isOfflineError(e)) {
        if (e is ApiException) host.reachedServer();
        rethrow;
      }
      CachedAnswer? saved;
      try {
        saved = cache.saved(
          scope: scope,
          request: call,
          zone: _zone(request.path),
        );
      } on Object {
        saved = null; // An unreadable cache: the offline error stands.
      }
      if (saved == null) rethrow;
      host.showedSaved(
        DateTime.fromMillisecondsSinceEpoch(saved.savedAtMs, isUtc: true),
      );
      return _json(saved.body);
    }
  }

  Future<ApiResponse> _plain(ApiRequest request) async {
    try {
      final res = await inner.send(request);
      host.reachedServer();
      return res;
    } on ApiException catch (e) {
      if (!isOfflineError(e)) host.reachedServer();
      rethrow;
    }
  }

  Future<ApiResponse> _write(ApiRequest request) async {
    final sig = _signature(request);
    if (sig != null && saves._pending.contains(sig)) {
      // The same save got no answer a moment ago: wait for the re-read,
      // then ask once (review S2).
      await saves.settled;
      if (saves._pending.remove(sig)) {
        throw ApiException(
          status: 0,
          code: saveMaybeSavedCode,
          message: host.maybeSavedWords,
          details: {'signature': sig},
        );
      }
    }
    forgetRecent();
    try {
      final res = await inner.send(request);
      host.reachedServer();
      if (sig != null) saves._pending.remove(sig);
      return res;
    } on ApiException catch (e) {
      if (!isOfflineError(e)) {
        host.reachedServer();
        rethrow;
      }
      if (sig != null) saves._pending.add(sig);
      unawaited(_recheck());
      final details = e.details;
      throw ApiException(
        status: 0,
        code: saveUnconfirmedCode,
        message: host.unconfirmedWords,
        details: {
          if (details is Map) ...details.cast<String, Object?>(),
          'signature': ?sig,
        },
      );
    }
  }

  /// The open pages read again after a write with no answer: one re-read
  /// at a time (a write failing meanwhile shares it), none sooner than
  /// [kRecheckCooldown] after the last. Reads never start one, so a
  /// failing re-read cannot fire another.
  Future<bool> _recheck() {
    final running = saves._check;
    if (running != null) return running;
    final last = saves._checkedAt;
    if (last != null && host.now().difference(last) < kRecheckCooldown) {
      return Future<bool>.value(true);
    }
    final check = Future<bool>.sync(host.recheck)
        .catchError((Object _) => false)
        .whenComplete(() {
          saves
            .._check = null
            .._checkedAt = host.now();
        });
    return saves._check = check;
  }

  /// What a save sent, for a POST whose endpoint takes no client key (a
  /// PUT, PATCH or DELETE says what the record is, so sending it again is
  /// the same; a keyed POST is answered by the server; an upload replaces).
  static String? _signature(ApiRequest r) {
    if (r.method.toUpperCase() != 'POST' || r.files.isNotEmpty) return null;
    final body = r.body;
    if (body is Map &&
        (body['client_ref'] != null || body['idempotency_key'] != null)) {
      return null;
    }
    // Waste and a customer carry their key as `id`: the server answers a
    // repeat with the one it already recorded.
    if ((r.path == '/inventory/waste' || r.path == '/customers') &&
        body is Map &&
        body['id'] != null) {
      return null;
    }
    if (r.headers.keys.any((k) => k.toLowerCase() == 'idempotency-key')) {
      return null;
    }
    try {
      return '${r.path} ${actName(body)}';
    } on Object {
      return '${r.path} $body';
    }
  }

  /// The zone the core asks for to cut [path]'s days (null: none needed or
  /// not known for certain).
  String? _zone(String path) {
    final need = OfflineCache.zoneOf(path: path);
    return need == null ? null : host.zoneFor(need.branchId);
  }

  static List<ApiPair> _pairs(Map<String, String> m) => [
    for (final e in m.entries) ApiPair(key: e.key, value: e.value),
  ];

  static CacheRequest _call(ApiRequest r) => CacheRequest(
    method: r.method.toUpperCase(),
    path: r.path,
    query: [
      for (final e in r.query.entries)
        for (final v in e.value) ApiPair(key: e.key, value: v),
    ],
    headers: _pairs(r.headers),
  );

  static ApiResponse _json(List<int> body) => ApiResponse(
    status: 200,
    headers: const {'content-type': 'application/json'},
    bodyBytes: body,
  );
}
