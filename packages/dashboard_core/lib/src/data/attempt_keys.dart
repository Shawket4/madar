/// One idempotency key per ACT, kept until the act is known to have happened
/// (the web's `src/lib/attempt-key.ts`, FDASH-W2-11).
///
/// A save that moves money or creates a record may get no answer (a timeout,
/// a dropped connection) after the server did it. The dashboard then says it
/// could not confirm the save and reads the page again (`OfflineTransport`);
/// where the server takes a client-minted key (`client_ref`,
/// `idempotency_key`), the key is what makes pressing Save again safe: the
/// server answers a key it has seen with what that key did.
///
/// So, for every keyed request:
/// - the SAME act tried again (after a lost answer, a refusal, a second
///   press) carries the SAME key; never a fresh key per press or per
///   failure, or the server can never recognise the retry;
/// - a DIFFERENT act (another amount, another note) carries a NEW key;
///   reusing the old one would make the server answer with the old act;
/// - once the act is known to have happened (a success), its key is spent.
///
/// `act` names the act: what makes two requests the same save, and nothing
/// that may change between two tries of one: what the person typed, never
/// what a page read (it is read again after a lost answer). Where the request
/// also holds something read, [AttemptKeys.save] sends the first one again.
/// `apps/dashboard/test/
/// idempotency_keys_test.dart` holds every keyed request to this.
library;

import 'dart:convert';
import 'dart:math';

import 'package:dashboard_api/dashboard_api.dart' show ApiException;

/// A v4 UUID: the server parses the key as one.
String newAttemptKey([Random? random]) {
  final r = random ?? Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

/// [act] as text, map keys sorted, so the same act always names itself the
/// same way.
String actName(Object? act) {
  if (act is String) return act;
  Object? sorted(Object? v) => switch (v) {
    final Map<Object?, Object?> m => {
      for (final e
          in m.entries.toList()
            ..sort((a, b) => '${a.key}'.compareTo('${b.key}')))
        '${e.key}': sorted(e.value),
    },
    final List<Object?> l => [for (final x in l) sorted(x)],
    _ => v,
  };
  return jsonEncode(sorted(act));
}

/// The keys of the acts one form has tried (one per dialog opening).
class AttemptKeys {
  AttemptKeys({String Function()? mint}) : _mint = mint ?? newAttemptKey;

  final String Function() _mint;
  final Map<String, String> _keys = {};
  final Map<String, Object> _unanswered = {};

  /// The key for [act]: the one it was first tried with, else a new one.
  String keyFor(Object? act) => _keys.putIfAbsent(actName(act), _mint);

  /// Saves [act]: [body] makes the request, [send] sends it. While a try has
  /// no answer the next one sends that same request, whatever the pages read
  /// since: the server refuses a key it has seen with another body. A refusal
  /// is an answer: the next try asks [body] again.
  Future<T> save<B extends Object, T>(
    Object? act,
    B Function() body,
    Future<T> Function(B body) send,
  ) async {
    final name = actName(act);
    final request = (_unanswered[name] ??= body()) as B;
    try {
      final done = await send(request);
      _settle(name);
      return done;
    } on ApiException catch (e) {
      if (e.status >= 400 && e.status < 500) _unanswered.remove(name);
      rethrow;
    }
  }

  /// Whether [act] was sent and no answer came: it may be saved already, so a
  /// form lets it go out again even where what it read since would stop it.
  bool unanswered(Object? act) => _unanswered.containsKey(actName(act));

  /// [act] happened (the server said so): its key is spent.
  void settle(Object? act) => _settle(actName(act));

  void _settle(String name) {
    _keys.remove(name);
    _unanswered.remove(name);
  }

  /// Forget every pending act.
  void reset() {
    _keys.clear();
    _unanswered.clear();
  }
}
