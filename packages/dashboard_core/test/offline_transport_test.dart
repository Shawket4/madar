// The offline seam below the pages: OfflineTransport over the core's saved
// answers (what is saved, what is served and when, the derivations online
// and offline, the refusal of a write). The cache itself (its owner, its size
// bound, the keys and the derivers) is tested in madar-core `api_cache`.
import 'dart:async';
import 'dart:convert';

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge_dashboard/rust_bridge_dashboard.dart'
    show ApiPair, CacheRequest;

class _Host implements OfflineHost {
  @override
  CacheScope? scope = const CacheScope(user: 'u1', org: 'o1');
  DateTime clock = DateTime.utc(2026, 10, 8, 7);
  final List<DateTime> shown = [];
  int reached = 0;
  int rechecks = 0;

  @override
  DateTime now() => clock;

  @override
  String? zoneFor(String? branchId) => 'Africa/Cairo';

  @override
  String get unconfirmedWords => "Couldn't confirm the save — checking…";

  @override
  String get maybeSavedWords =>
      'This may already be saved. Check the list, then press Save again '
      'to save it once more.';

  /// What a re-read does (reads through the transport, say); true = it
  /// reached the server.
  Future<bool> Function()? onRecheck;

  @override
  Future<bool> recheck() async {
    rechecks++;
    return await onRecheck?.call() ?? true;
  }

  @override
  void showedSaved(DateTime savedAt) => shown.add(savedAt);

  @override
  void reachedServer() => reached++;
}

ApiRequest _get(
  String path, {
  Map<String, List<String>> query = const {},
  Map<String, String> headers = const {},
}) => ApiRequest(method: 'GET', path: path, query: query, headers: headers);

Object? _json(ApiResponse r) => jsonDecode(utf8.decode(r.bodyBytes));

/// Tills opened every 6 hours from 1 Oct, Cairo time.
List<Map<String, Object?>> _tills() => [
  for (var h = 0; h < 8 * 24; h += 6)
    {
      'till_id': 't$h',
      'opened_at': DateTime.utc(
        2026,
        9,
        30,
        21,
      ).add(Duration(hours: h)).toIso8601String(),
    },
];

void main() {
  late _Host host;
  late MockServer server;
  late OfflineCache cache;
  late OfflineTransport t;
  late UnconfirmedSaves saves;
  var items = <String>['a', 'b'];

  setUp(() async {
    host = _Host();
    server = MockServer();
    items = ['a', 'b'];
    server
      ..on('GET', '/probe', (req) => MockResponse.ok(items))
      ..on('POST', '/probe', (req) => MockResponse.created(items))
      ..on('GET', '/auth/me', (req) => MockResponse.ok({'user': 'x'}))
      ..on('GET', '/gone', (req) => MockResponse.notFound())
      ..on('GET', '/reports/branches/{id}/tills', (req) {
        final from = req.qDateTime('from')!;
        final to = req.qDateTime('to')!;
        return MockResponse.ok([
          for (final r in _tills().reversed)
            if (!DateTime.parse(r['opened_at']! as String).isBefore(from) &&
                !DateTime.parse(r['opened_at']! as String).isAfter(to))
              r,
        ]);
      })
      ..onStream('GET', '/stream', (req) => Stream.value('x'));
    cache = memoryOfflineCache()..claim(userId: 'u1');
    saves = UnconfirmedSaves();
    t = OfflineTransport(server, cache: cache, host: host, saves: saves);
  });

  /// Whether an answer to [path] is saved for u1.
  bool kept(String path) =>
      cache.saved(
        scope: const CacheScope(user: 'u1', org: 'o1'),
        request: CacheRequest(
          method: 'GET',
          path: path,
          query: const <ApiPair>[],
          headers: const <ApiPair>[],
        ),
      ) !=
      null;

  group('the transport', () {
    test('online: every GET answer is saved, never served instead', () async {
      expect(_json(await t.send(_get('/probe'))), ['a', 'b']);
      expect(kept('/probe'), isTrue);
      items = ['c'];
      // The saved answer is older; online, the server's answer stands.
      expect(_json(await t.send(_get('/probe'))), ['c']);
      expect(server.callsTo('/probe'), hasLength(2));
      expect(host.shown, isEmpty);
      expect(host.reached, 2);
    });

    test('offline: the saved answer, with when it was saved', () async {
      final savedAt = host.clock;
      await t.send(_get('/probe'));
      host.clock = host.clock.add(const Duration(hours: 2));
      server.offline = true;
      expect(_json(await t.send(_get('/probe'))), ['a', 'b']);
      expect(host.shown, [savedAt]);
      // Nothing saved for this one: the offline error stands.
      await expectLater(
        t.send(
          _get(
            '/probe',
            query: {
              'q': ['x'],
            },
          ),
        ),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 0)),
      );
    });

    test('a 403 without the envelope is offline; with it, a refusal', () async {
      await t.send(_get('/probe'));
      server.fail('GET', '/probe', const MockResponse(403));
      expect(_json(await t.send(_get('/probe'))), ['a', 'b']);
      expect(host.shown, hasLength(1));
      server.fail('GET', '/probe', MockResponse.forbidden('No'));
      await expectLater(
        t.send(_get('/probe')),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 403)),
      );
      expect(host.shown, hasLength(1));
    });

    test(
      'exports, sign-in, streams, writes and refusals are never saved',
      () async {
        await t.send(_get('/probe', headers: {'X-Madar-Export': '1'}));
        await t.send(_get('/auth/me'));
        await t.stream(_get('/stream')).toList();
        await t.send(const ApiRequest(method: 'POST', path: '/probe'));
        await expectLater(t.send(_get('/gone')), throwsA(isA<ApiException>()));
        for (final p in ['/probe', '/auth/me', '/stream', '/gone']) {
          expect(kept(p), isFalse, reason: p);
        }
        // And signed out, nothing either.
        host.scope = null;
        await t.send(_get('/probe'));
        expect(kept('/probe'), isFalse);
      },
    );

    // FDASH-W2-11: a write that got no answer may have been done (a
    // timeout, a dropped connection after it was sent: the core cannot tell
    // these from "never sent", all are status 0). It is never called "not
    // saved", which invites the retry that records it twice; the pages on
    // screen are read again so the person sees whether it landed.
    test('a write whose answer is lost: not confirmed, and checked', () async {
      server.loseAnswer('POST', '/probe');
      await expectLater(
        t.send(const ApiRequest(method: 'POST', path: '/probe')),
        throwsA(
          isA<ApiException>()
              .having((e) => e.status, 'status', 0)
              .having((e) => e.code, 'code', saveUnconfirmedCode)
              .having(
                (e) => e.message,
                'message',
                "Couldn't confirm the save — checking…",
              ),
        ),
      );
      // The server did it.
      expect(server.callsTo('/probe'), hasLength(1));
      expect(host.rechecks, 1);
    });

    test('a write with no network says the same: it cannot be told apart, '
        'and nothing claims it was not saved', () async {
      server.offline = true;
      await expectLater(
        t.send(const ApiRequest(method: 'POST', path: '/probe')),
        throwsA(
          isA<ApiException>()
              .having((e) => e.status, 'status', 0)
              .having((e) => e.code, 'code', saveUnconfirmedCode)
              .having((e) => e.message, 'message', isNot(contains("can't"))),
        ),
      );
      expect(server.calls, isEmpty);
      expect(host.rechecks, 1);
    });

    test('with no saved answers kept, a write is still checked', () async {
      final plain = OfflineTransport(server, cache: null, host: host);
      server.loseAnswer('PUT', '/probe');
      server.on('PUT', '/probe', (req) => MockResponse.ok(items));
      await expectLater(
        plain.send(const ApiRequest(method: 'PUT', path: '/probe')),
        throwsA(
          isA<ApiException>().having(
            (e) => e.code,
            'code',
            saveUnconfirmedCode,
          ),
        ),
      );
      expect(host.rechecks, 1);
    });

    test('a refusal is the server\'s answer: no check', () async {
      server.fail('POST', '/probe', MockResponse.forbidden('No'));
      await expectLater(
        t.send(const ApiRequest(method: 'POST', path: '/probe')),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 403)),
      );
      expect(host.rechecks, 0);
    });

    // Review B1: a POST that READS (a preview, a price check, a report
    // query, an export, a lookup) is never a save. It keeps the plain error
    // and re-reads nothing: re-reading the page re-sent it, which failed
    // again and re-read again, for as long as the network was down.
    group('a POST that reads', () {
      for (final path in [
        '/menu-items/m1/preview',
        '/combos/economics',
        '/metrics/query',
        '/ai/chat',
        '/exports/pdf',
        '/loyalty/lookup',
      ]) {
        test('$path: the plain error, nothing re-read', () async {
          server.offline = true;
          await expectLater(
            t.send(ApiRequest(method: 'POST', path: path)),
            throwsA(
              isA<ApiException>()
                  .having((e) => e.status, 'status', 0)
                  .having((e) => e.code, 'code', isNot(saveUnconfirmedCode)),
            ),
          );
          expect(host.rechecks, 0);
        });
      }

      // The class: every POST whose operation reads by its name is on the
      // read list (and every entry of the list is a POST the API has).
      test('every read-shaped POST of the API is a read', () {
        final readShaped = RegExp(
          '(^|_)(preview|quote|economics|query|lookup|audience|pull|chat|'
          'pdf|search|count|resolve)(_|\$)',
        );
        // POSTs whose name says read but that change something.
        const writesAnyway = <String>{
          // Settles a transfer difference: moves stock at the source or
          // makes a follow-up transfer (Release D transfers).
          'resolve_transfer_difference',
        };
        final posts = [
          for (final op in apiOperations)
            if (op.method == 'POST') op,
        ];
        final missing = [
          for (final op in posts)
            if (readShaped.hasMatch(op.id) &&
                !writesAnyway.contains(op.id) &&
                !isReadPost(
                  ApiRequest(
                    method: 'POST',
                    path: op.path.replaceAllMapped(
                      RegExp(r'\{[^}]+\}'),
                      (_) => 'x1',
                    ),
                  ),
                ))
              '${op.id} ${op.path}',
        ];
        expect(missing, isEmpty, reason: missing.join('\n'));
        for (final template in readPostTemplates) {
          expect(
            posts.any((op) => op.path == template),
            isTrue,
            reason: '$template is not a POST of the API',
          );
        }
      });
    });

    group('the re-read after a write with no answer', () {
      test('a failing re-read never fires another', () async {
        server.offline = true;
        host.onRecheck = () async {
          // What a re-read does: the open pages read again, GETs and POST
          // reads, and here they fail too.
          for (final r in [
            _get('/probe'),
            const ApiRequest(method: 'POST', path: '/metrics/query'),
            const ApiRequest(method: 'POST', path: '/menu-items/m1/preview'),
          ]) {
            await t.send(r).then<void>((_) {}, onError: (Object _) {});
          }
          return false;
        };
        await expectLater(
          t.send(const ApiRequest(method: 'POST', path: '/probe')),
          throwsA(isA<ApiException>()),
        );
        await saves.settled;
        await Future<void>.delayed(Duration.zero);
        expect(host.rechecks, 1);
      });

      test('writes failing while one runs share it', () async {
        server.offline = true;
        final gate = Completer<bool>();
        host.onRecheck = () => gate.future;
        for (final p in ['/a', '/b', '/c']) {
          server.on('POST', p, (req) => MockResponse.created(items));
          await expectLater(
            t.send(ApiRequest(method: 'POST', path: p)),
            throwsA(isA<ApiException>()),
          );
        }
        expect(host.rechecks, 1);
        gate.complete(false);
        await saves.settled;
      });
    });

    // Review S2: after "Couldn't confirm", the same save of an endpoint
    // that takes no client key is held until the re-read lands and then
    // refused once in words that say why; the next press goes through.
    group('the same save again after no answer', () {
      const save = ApiRequest(
        method: 'POST',
        path: '/probe',
        body: {'name': 'Syrups'},
      );

      test('held until the re-read lands, then refused once', () async {
        server.loseAnswer('POST', '/probe');
        final gate = Completer<bool>();
        host.onRecheck = () => gate.future;
        await expectLater(t.send(save), throwsA(isA<ApiException>()));
        expect(server.callsTo('/probe'), hasLength(1));
        var settled = false;
        final again = t
            .send(save)
            .then<Object?>((_) => null, onError: (Object e) => e);
        unawaited(again.whenComplete(() => settled = true));
        await Future<void>.delayed(Duration.zero);
        expect(settled, isFalse, reason: 'held while the re-read runs');
        gate.complete(true);
        final e = await again;
        expect(
          e,
          isA<ApiException>()
              .having((x) => x.code, 'code', saveMaybeSavedCode)
              .having((x) => x.message, 'message', host.maybeSavedWords),
        );
        expect(server.callsTo('/probe'), hasLength(1), reason: 'not sent');
        // Asked once: the next press saves.
        await t.send(save);
        expect(server.callsTo('/probe'), hasLength(2));
      });

      test('a dialog that looked can let it through', () async {
        server.loseAnswer('POST', '/probe');
        Object? first;
        try {
          await t.send(save);
        } on ApiException catch (e) {
          first = e;
        }
        saves.forget(saveSignatureOf(first));
        await t.send(save);
        expect(server.callsTo('/probe'), hasLength(2));
      });

      test('another save, a keyed save or an upload is never held', () async {
        server
          ..loseAnswer('POST', '/probe')
          ..on('POST', '/keyed', (req) => MockResponse.created(items));
        await expectLater(t.send(save), throwsA(isA<ApiException>()));
        await t.send(
          const ApiRequest(
            method: 'POST',
            path: '/probe',
            body: {'name': 'Hazelnut'},
          ),
        );
        server.loseAnswer('POST', '/keyed');
        const keyed = ApiRequest(
          method: 'POST',
          path: '/keyed',
          body: {'amount': 5, 'client_ref': 'k1'},
        );
        await expectLater(t.send(keyed), throwsA(isA<ApiException>()));
        await t.send(keyed);
        expect(server.callsTo('/keyed'), hasLength(2));
      });

      test(
        'waste is keyed by its id: pressing again goes out at once',
        () async {
          server.on(
            'POST',
            '/inventory/waste',
            (_) => MockResponse.created({}),
          );
          const waste = ApiRequest(
            method: 'POST',
            path: '/inventory/waste',
            body: {'id': 'w1', 'quantity': 2},
          );
          server.loseAnswer('POST', '/inventory/waste');
          await expectLater(t.send(waste), throwsA(isA<ApiException>()));
          await t.send(waste);
          expect(server.callsTo('/inventory/waste'), hasLength(2));
          // A customer too.
          server.on('POST', '/customers', (_) => MockResponse.created({}));
          const customer = ApiRequest(
            method: 'POST',
            path: '/customers',
            body: {'id': 'c1', 'name': 'Nour'},
          );
          server.loseAnswer('POST', '/customers');
          await expectLater(t.send(customer), throwsA(isA<ApiException>()));
          await t.send(customer);
          expect(server.callsTo('/customers'), hasLength(2));
          // An `id` elsewhere is no key.
          const other = ApiRequest(
            method: 'POST',
            path: '/probe',
            body: {'id': 'w1'},
          );
          server.loseAnswer('POST', '/probe');
          await expectLater(t.send(other), throwsA(isA<ApiException>()));
          await expectLater(
            t.send(other),
            throwsA(
              isA<ApiException>().having(
                (e) => e.code,
                'code',
                saveMaybeSavedCode,
              ),
            ),
          );
        },
      );
    });

    group('a narrower range', () {
      const path = '/reports/branches/b1/tills';
      Map<String, List<String>> range(DateTime from, DateTime to) => {
        'from': [from.toIso8601String()],
        'to': [to.toIso8601String()],
      };
      final wide = range(
        DateTime.utc(2026, 9, 30, 21),
        DateTime.utc(2026, 10, 8, 21),
      );
      final narrow = range(
        DateTime.utc(2026, 10, 2, 21),
        DateTime.utc(2026, 10, 3, 20, 59),
      );

      test(
        'online: from a wide answer read under 30 s ago, as a hit',
        () async {
          await t.send(_get(path, query: wide));
          final live = server.callsTo('/reports/branches/{id}/tills').length;
          host.clock = host.clock.add(const Duration(seconds: 20));
          final derived = _json(await t.send(_get(path, query: narrow)));
          expect(
            server.callsTo('/reports/branches/{id}/tills'),
            hasLength(live),
          );
          server.offline = false;
          // What the server itself says for the narrow range.
          final t2 = OfflineTransport(server, cache: null, host: host);
          expect(derived, _json(await t2.send(_get(path, query: narrow))));
          expect(derived, hasLength(4));
          expect(host.shown, isEmpty);
        },
      );

      test(
        'online: never from an answer 30 s old, after a write, or twice',
        () async {
          int calls() => server.callsTo('/reports/branches/{id}/tills').length;
          await t.send(_get(path, query: wide));
          host.clock = host.clock.add(const Duration(seconds: 30));
          await t.send(_get(path, query: narrow));
          expect(calls(), 2);
          // Fresh wide again; a write in between: what was read may differ.
          await t.send(_get(path, query: wide));
          await t.send(const ApiRequest(method: 'POST', path: '/probe'));
          await t.send(_get(path, query: narrow));
          expect(calls(), 4);
          // Derived once; asked again inside 30 s it is a refetch: live.
          await t.send(_get(path, query: wide));
          await t.send(_get(path, query: narrow));
          expect(calls(), 5);
          await t.send(_get(path, query: narrow));
          expect(calls(), 6);
          // A realtime nudge forgets too.
          await t.send(_get(path, query: wide));
          t.forgetRecent();
          await t.send(
            _get(
              path,
              query: range(
                DateTime.utc(2026, 10, 1),
                DateTime.utc(2026, 10, 2),
              ),
            ),
          );
          expect(calls(), 8);
        },
      );

      test('offline: from a saved wide answer, the later saved wins', () async {
        final wideAt = host.clock;
        await t.send(_get(path, query: wide));
        server.offline = true;
        host.clock = host.clock.add(const Duration(hours: 1));
        final derived = _json(await t.send(_get(path, query: narrow)));
        expect(derived, hasLength(4));
        expect(host.shown, [wideAt]);
        // The narrow one saved later (online again) wins over the wide one.
        server.offline = false;
        host.clock = host.clock.add(const Duration(hours: 1));
        await t.send(_get(path, query: narrow));
        final narrowAt = host.clock;
        server.offline = true;
        await t.send(_get(path, query: narrow));
        expect(host.shown.last, narrowAt);
        // ...until a later wide one.
        server.offline = false;
        host.clock = host.clock.add(const Duration(hours: 1));
        final laterWideAt = host.clock;
        await t.send(_get(path, query: wide));
        // Past 30 s, so the narrow one is not a fresh hit on the wide one.
        host.clock = host.clock.add(const Duration(minutes: 1));
        server.offline = true;
        await t.send(_get(path, query: narrow));
        expect(host.shown.last, laterWideAt);
      });
    });
  });
}
