// Every save the server can de-duplicate keeps ONE key per attempt across
// its retries (FDASH-W2-11; the web's src/lib/idempotency-keys.test.ts).
//
// A save whose answer is lost (a timeout, a dropped connection) may have
// been done. The dashboard says it could not confirm it and reads the page
// again (`OfflineTransport`); the person may press Save again. Where the
// request carries a client-minted key (`client_ref`, `idempotency_key`, a
// field the spec calls the idempotency key), that key is what makes the
// second press the same save instead of a second advance, pay-out or order.
//
// This reads the keyed request models from the generated client (so a key
// the server adds to a request later is held here at once), then walks the
// dashboard's own code (not generated code, mocks or tests):
// - every construction of a keyed request sets its key from
//   `AttemptKeys.keyFor(act)`, never a uuid minted in place or none;
// - every file that calls an endpoint taking a keyed request builds that
//   request (with its key) itself.
// Each dialog has its own behavioural test of a retry
// (sell tills_actions_test.dart "FDASH-W2-11 …").
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final root = _workspaceRoot();
  final generated = Directory(
    '${root.path}/packages/dashboard_api/lib/src/generated',
  );

  test('the keyed requests are found in the generated client', () {
    final keyed = _keyedModels(generated);
    // The spec's keyed requests as of this writing; more may come.
    expect(keyed['CashMovementRequest'], 'clientRef');
    expect(keyed['CreateRefundRequest'], 'clientRef');
    expect(keyed['CounterStampRequest'], 'idempotencyKey');
    expect(keyed['RecordWasteRequest'], 'id');
    // Sweep T4: every create and money move the dashboard sends takes a
    // client_ref (a new customer, its id).
    for (final model in [
      'RecordAdvance',
      'NewAdjustment',
      'NewExpenseAdvance',
      'AdjustRequest',
      'CreatePurchaseOrderRequest',
      'ReceivePurchaseOrderRequest',
      'CreateWasteRequest',
      'CreateTransferRequest',
      'CreateMenuItemRequest',
      'CreateGroupRequest',
      'CreateOptionRequest',
      'CreateCatalogItemRequest',
      'CreateSupplierRequest',
      'DealWrite',
      'CreateDiscountRequest',
      'CreateEmployeeRequest',
      'CreateUserRequest',
      'CreateBookingRequest',
      'ManualRecordRequest',
    ]) {
      expect(keyed[model], 'clientRef', reason: model);
    }
    expect(keyed['CreateCustomerRequest'], 'id');
  });

  test('every keyed request the dashboard sends carries an attempt key', () {
    final keyed = _keyedModels(generated);
    final endpoints = _endpointsTaking(generated, keyed.keys.toSet());
    final bad = <String>[];
    var constructions = 0;
    for (final (rel, src) in _productSources(root)) {
      final code = _stripComments(src);
      // A form keeps its own keys, one set per opening: held by the app, the
      // key of a save with no answer waits for the next one like it, which the
      // server then answers with the first and never does.
      if (code.contains('Provider<AttemptKeys>')) {
        bad.add('$rel: AttemptKeys shared by the app, not one form');
      }
      for (final MapEntry(key: model, value: field) in keyed.entries) {
        for (final args in _calls(code, model)) {
          constructions++;
          final value = _argument(args, field);
          if (value == null || !value.contains('.keyFor(')) {
            bad.add(
              '$rel: $model(...) sends ${value == null ? 'no $field' : '$field: $value'}'
              ' (use AttemptKeys.keyFor(act))',
            );
          }
        }
        // Built from a JSON map (a whole document, as the choice editor
        // sends): the map's wire key holds the attempt key.
        final wire = "'${_snake(field)}'";
        for (final args in _calls(code, '$model.fromJson')) {
          constructions++;
          final value = _argument(args, wire);
          if (value == null || !value.contains('.keyFor(')) {
            bad.add(
              '$rel: $model.fromJson(...) sends ${value == null ? 'no $wire' : '$wire: $value'}'
              ' (use AttemptKeys.keyFor(act))',
            );
          }
        }
      }
      for (final MapEntry(key: method, value: model) in endpoints.entries) {
        if (!RegExp('\\.$method\\(').hasMatch(code)) continue;
        if (_calls(code, model).isEmpty &&
            _calls(code, '$model.fromJson').isEmpty &&
            !_builtBy.containsKey(rel)) {
          bad.add('$rel: calls $method without building its keyed $model');
        }
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
    // The walk saw the till's cash movement at least.
    expect(constructions, greaterThan(0));
  });
}

/// A dialog whose keyed request is built by a helper it hands its
/// `AttemptKeys` to (the web's WRAPS): dialog -> the file that builds it.
/// That file's constructions are held to `keyFor` like any other.
const _builtBy = {
  'packages/dashboard_features/catalog_offers/lib/src/deals/deal_page.dart':
      'packages/dashboard_features/catalog_offers/lib/src/deals/deal_form.dart',
  'packages/dashboard_features/inventory/lib/src/purchasing/supplier_dialog.dart':
      'packages/dashboard_features/inventory/lib/src/purchasing/supplier_form.dart',
};

/// A Dart field's wire name (`clientRef` -> `client_ref`).
String _snake(String field) =>
    field.replaceAllMapped(RegExp('[A-Z]'), (m) => '_${m[0]!.toLowerCase()}');

Directory _workspaceRoot() {
  for (var d = Directory.current.absolute; ; d = d.parent) {
    if (Directory('${d.path}/packages/dashboard_api').existsSync()) return d;
    if (d.parent.path == d.path) throw StateError('no workspace root');
  }
}

/// Request models with a client-minted key: model -> the key's Dart field.
Map<String, String> _keyedModels(Directory generated) {
  final out = <String, String>{};
  final models = Directory('${generated.path}/models');
  final field = RegExp(r'^\s*final\s+[\w<>?]+\s+(\w+);');
  final cls = RegExp(r'^class\s+(\w+)\s');
  for (final f in models.listSync().whereType<File>()) {
    final lines = f.readAsLinesSync();
    String? model;
    var doc = <String>[];
    for (final line in lines) {
      final c = cls.firstMatch(line);
      if (c != null) model = c.group(1);
      final t = line.trim();
      if (t.startsWith('///')) {
        doc.add(t);
        continue;
      }
      final m = field.firstMatch(line);
      if (m != null && model != null) {
        final name = m.group(1)!;
        final documented = doc
            .join(' ')
            .toLowerCase()
            .contains('idempotency key');
        if (name == 'clientRef' || name == 'idempotencyKey' || documented) {
          out.putIfAbsent(model, () => name);
        }
      }
      if (t.isNotEmpty) doc = [];
    }
  }
  // Only requests (a response row also has a `client_ref`).
  final bodies = _bodyTypes(generated);
  out.removeWhere((model, _) => !bodies.contains(model));
  return out;
}

/// Every request type an endpoint takes as its body.
Set<String> _bodyTypes(Directory generated) => {
  for (final f in Directory('${generated.path}/apis').listSync())
    if (f is File)
      for (final m in RegExp(
        r'required\s+(\w+)\s+body\b',
      ).allMatches(f.readAsStringSync()))
        m.group(1)!,
};

/// Endpoint method -> the keyed request it takes.
Map<String, String> _endpointsTaking(Directory generated, Set<String> keyed) {
  final out = <String, String>{};
  final sig = RegExp(r'Future<[^>]*>+\s+(\w+)\(\{([^}]*)\}\)');
  for (final f in Directory('${generated.path}/apis').listSync()) {
    if (f is! File) continue;
    for (final m in sig.allMatches(f.readAsStringSync())) {
      final body = RegExp(r'required\s+(\w+)\s+body\b').firstMatch(m.group(2)!);
      if (body != null && keyed.contains(body.group(1))) {
        out[m.group(1)!] = body.group(1)!;
      }
    }
  }
  return out;
}

/// The dashboard's own Dart: its app, core, kit and areas; no mocks.
Iterable<(String, String)> _productSources(Directory root) sync* {
  final dirs = [
    'apps/dashboard/lib',
    'packages/dashboard_core/lib',
    'packages/dashboard_kit/lib',
    for (final d in Directory(
      '${root.path}/packages/dashboard_features',
    ).listSync().whereType<Directory>())
      '${d.path.substring(root.path.length + 1)}/lib',
  ];
  for (final dir in dirs) {
    final d = Directory('${root.path}/$dir');
    if (!d.existsSync()) continue;
    for (final f in d.listSync(recursive: true).whereType<File>()) {
      final rel = f.path.substring(root.path.length + 1);
      if (!rel.endsWith('.dart')) continue;
      if (rel.contains('/mock/') || rel.endsWith('_mock.dart')) continue;
      if (rel.contains('/generated/')) continue;
      yield (rel, f.readAsStringSync());
    }
  }
}

String _stripComments(String src) => src
    .split('\n')
    .map((l) {
      final i = l.indexOf('//');
      return i < 0 ? l : l.substring(0, i);
    })
    .join('\n');

/// The argument text of every `name(` call or construction in [code].
List<String> _calls(String code, String name) {
  final out = <String>[];
  final escaped = RegExp.escape(name);
  for (final m in RegExp('(?<![\\w.])$escaped\\(').allMatches(code)) {
    var depth = 1;
    var i = m.end;
    for (; i < code.length && depth > 0; i++) {
      final ch = code[i];
      if (ch == '(' || ch == '[' || ch == '{') depth++;
      if (ch == ')' || ch == ']' || ch == '}') depth--;
    }
    out.add(code.substring(m.end, i - 1));
  }
  return out;
}

/// The value of the named argument [field] at the top level of [args].
String? _argument(String args, String field) {
  final m = RegExp('(?<![\\w.])$field:').firstMatch(args);
  if (m == null) return null;
  var depth = 0;
  var i = m.end;
  for (; i < args.length; i++) {
    final ch = args[i];
    if (ch == '(' || ch == '[' || ch == '{') depth++;
    if (ch == ')' || ch == ']' || ch == '}') depth--;
    if (ch == ',' && depth == 0) break;
  }
  return args.substring(m.end, i).trim();
}
