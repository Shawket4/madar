// The class check behind the overflow tooltips: any text the app lets run off
// its box (an ellipsis, a fade, a clip) must be a `MadarClippedText`, so a
// tap, a long press or a resting mouse shows the whole of it. A bare `Text(`
// that carries `overflow: TextOverflow.ellipsis|fade|clip` is a hole in that
// promise and fails here.
//
// Pure file scanning (dart:io, no widgets): it walks every `lib/` under
// `packages/` and `apps/`, finds each `Text(`, `Text.rich(`, `RichText(` and
// `DefaultTextStyle(` call, matches its parentheses and reads its own
// arguments for the overflow. Money is never in this list: an amount scales
// down (a FittedBox with `BoxFit.scaleDown`) and never carries an overflow.
//
// A site that really must stay a bare Text goes in [_allowed] with the file,
// a short snippet of the call (so the entry survives line moves) and why.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// One allowed site: the repo-relative [file], a [snippet] that appears in
/// the call (whitespace collapsed to single spaces), and the [reason].
class _Allowed {
  const _Allowed(this.file, this.snippet, this.reason);

  final String file;
  final String snippet;
  final String reason;
}

const List<_Allowed> _allowed = [
  _Allowed(
    'packages/design_system/lib/src/gallery.dart',
    "name.startsWith('money') ? '1,234.56'",
    'type specimen in the design gallery (a fixed sample, never shipped UI)',
  ),
];

final RegExp _head = RegExp(
  r'(?<![A-Za-z0-9_$.])(Text\.rich|Text|RichText|DefaultTextStyle)\s*\(',
);
final RegExp _overflow = RegExp(
  r'\boverflow\s*:[^,]*TextOverflow\.(ellipsis|fade|clip)\b',
);
final RegExp _softWrapOff = RegExp(r'\bsoftWrap\s*:\s*false\b');
final RegExp _clip = RegExp(r'TextOverflow\.clip\b');

/// The repo root: the nearest directory up from the working directory that
/// holds both `packages/` and `apps/`.
Directory _repoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    if (Directory('${dir.path}/packages').existsSync() &&
        Directory('${dir.path}/apps').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError('repo root not found from ${Directory.current.path}');
}

bool _skipped(String rel) =>
    rel.contains('/generated/') ||
    rel.endsWith('.g.dart') ||
    rel.endsWith('.freezed.dart') ||
    rel.contains('frb_generated') ||
    rel.contains('/.dart_tool/') ||
    rel.contains('/build/') ||
    rel.contains('/.symlinks/') ||
    rel.contains('/node_modules/');

/// [src] with every comment and string body blanked (same length, newlines
/// kept), so parentheses and keywords inside them never count.
String _mask(String src) {
  final out = src.split('');
  final n = src.length;
  var i = 0;
  while (i < n) {
    final c = src[i];
    if (src.startsWith('//', i)) {
      var j = src.indexOf('\n', i);
      if (j < 0) j = n;
      for (var k = i; k < j; k++) {
        out[k] = ' ';
      }
      i = j;
    } else if (src.startsWith('/*', i)) {
      var j = src.indexOf('*/', i);
      j = j < 0 ? n : j + 2;
      for (var k = i; k < j; k++) {
        if (src[k] != '\n') out[k] = ' ';
      }
      i = j;
    } else if (c == "'" || c == '"') {
      final raw = i > 0 && src[i - 1] == 'r';
      final triple = src.startsWith(c * 3, i);
      final q = triple ? c * 3 : c;
      var j = i + q.length;
      while (j < n) {
        if (src[j] == r'\' && !raw) {
          j += 2;
          continue;
        }
        if (src.startsWith(q, j)) break;
        j++;
      }
      final end = j < n ? j : n;
      for (var k = i + 1; k < end; k++) {
        if (src[k] != '\n') out[k] = ' ';
      }
      i = end + q.length;
    } else {
      i++;
    }
  }
  return out.join();
}

/// One bare text call that truncates.
class _Site {
  const _Site(this.file, this.line, this.kind, this.call);

  final String file;
  final int line;
  final String kind;

  /// The call's source, whitespace collapsed.
  final String call;

  @override
  String toString() => '$file:$line  $kind(...)  ${_short(call)}';
}

String _short(String s) => s.length <= 110 ? s : '${s.substring(0, 110)}...';

/// Every truncating bare text call in [src] (the file at repo-relative [rel]).
List<_Site> _sitesIn(String rel, String src) {
  final masked = _mask(src);
  final found = <_Site>[];
  for (final h in _head.allMatches(masked)) {
    final open = h.end - 1;
    var depth = 0;
    var j = open;
    while (j < masked.length) {
      final ch = masked[j];
      if (ch == '(' || ch == '[' || ch == '{') depth++;
      if (ch == ')' || ch == ']' || ch == '}') {
        depth--;
        if (depth == 0) break;
      }
      j++;
    }
    // The call's own arguments only: nested widgets (a WidgetSpan's Text)
    // are found on their own.
    final own = StringBuffer();
    depth = 0;
    for (var k = open; k <= j && k < masked.length; k++) {
      final ch = masked[k];
      if (ch == '(' || ch == '[' || ch == '{') depth++;
      own.write(depth == 1 ? ch : ' ');
      if (ch == ')' || ch == ']' || ch == '}') depth--;
    }
    final ownText = own.toString();
    final cuts =
        _overflow.hasMatch(ownText) ||
        (_softWrapOff.hasMatch(ownText) &&
            _clip.hasMatch(masked.substring(open, j)));
    if (!cuts) continue;
    final line = '\n'.allMatches(src.substring(0, h.start)).length + 1;
    final call = src
        .substring(h.start, j + 1 > src.length ? src.length : j + 1)
        .replaceAll(RegExp(r'\s+'), ' ');
    found.add(_Site(rel, line, h.group(1)!, call));
  }
  return found;
}

List<File> _libFiles(Directory root) {
  final files = <File>[];
  for (final top in ['packages', 'apps']) {
    final dir = Directory('${root.path}/$top');
    if (!dir.existsSync()) continue;
    for (final e in dir.listSync(recursive: true, followLinks: false)) {
      if (e is! File || !e.path.endsWith('.dart')) continue;
      final rel = e.path.substring(root.path.length + 1);
      if (!rel.contains('/lib/') || _skipped(rel)) continue;
      files.add(e);
    }
  }
  return files;
}

bool _isAllowed(_Site s) => _allowed.any(
  (a) => a.file == s.file && s.call.contains(a.snippet),
);

void main() {
  group('the scanner', () {
    test('finds a bare Text that ellipsises, however it is spread out', () {
      const src = '''
Widget a() => Text(
  title,
  maxLines: 1,
  overflow: TextOverflow.ellipsis,
);
''';
      final sites = _sitesIn('x.dart', src);
      expect(sites, hasLength(1));
      expect(sites.single.kind, 'Text');
      expect(sites.single.line, 1);
    });

    test('finds fade, clip, a conditional overflow, Text.rich, RichText', () {
      const src = '''
a() => Text(x, overflow: TextOverflow.fade);
b() => Text(x, overflow: TextOverflow.clip);
c() => Text(x, overflow: wrap ? null : TextOverflow.ellipsis);
d() => Text.rich(TextSpan(text: x), overflow: TextOverflow.ellipsis);
e() => RichText(text: TextSpan(text: x), overflow: TextOverflow.ellipsis);
f() => DefaultTextStyle(style: s, overflow: TextOverflow.ellipsis, child: w);
''';
      expect(_sitesIn('x.dart', src), hasLength(6));
    });

    test('leaves alone the texts that do not truncate', () {
      const src = '''
a() => MadarClippedText(x, overflow: TextOverflow.ellipsis);
b() => MadarClippedText.rich(s, overflow: TextOverflow.ellipsis);
c() => Text(x, maxLines: 2);
d() => Text(x, overflow: TextOverflow.visible);
e() => FittedBox(fit: BoxFit.scaleDown, child: Text(x, maxLines: 1, softWrap: false));
f() => Text('overflow: TextOverflow.ellipsis');
// g() => Text(x, overflow: TextOverflow.ellipsis);
h() => Text(x, style: s); final o = Other(overflow: TextOverflow.ellipsis);
''';
      expect(_sitesIn('x.dart', src), isEmpty);
    });

    test('softWrap false with a clip is a cut; without one it is not', () {
      const cut =
          'a() => Text(x, softWrap: false, overflow: TextOverflow.clip);';
      const fits = 'a() => Text(x, softWrap: false, maxLines: 1);';
      expect(_sitesIn('x.dart', cut), hasLength(1));
      expect(_sitesIn('x.dart', fits), isEmpty);
    });

    test('a truncating Text inside a WidgetSpan is its own site', () {
      const src = '''
a() => MadarClippedText.rich(
  TextSpan(children: [
    WidgetSpan(child: Text(x, overflow: TextOverflow.ellipsis)),
  ]),
);
''';
      expect(_sitesIn('x.dart', src), hasLength(1));
    });
  });

  group('the app', () {
    test('every text that may be cut goes through MadarClippedText', () {
      final root = _repoRoot();
      final failures = <String>[];
      for (final f in _libFiles(root)) {
        final rel = f.path.substring(root.path.length + 1);
        for (final s in _sitesIn(rel, f.readAsStringSync())) {
          if (!_isAllowed(s)) failures.add(s.toString());
        }
      }
      expect(
        failures,
        isEmpty,
        reason:
            'These texts truncate (ellipsis, fade or clip) but are a bare '
            'Text/RichText: swap Text( for MadarClippedText( (same '
            'parameters) so a tap, hold or hover shows the whole text. A '
            'MONEY amount is never cut: wrap it in FittedBox(fit: '
            'BoxFit.scaleDown) with softWrap: false instead.\n'
            '${failures.join('\n')}',
      );
    });

    test('every allow-list entry still matches a real site', () {
      final root = _repoRoot();
      final live = <_Site>[];
      for (final f in _libFiles(root)) {
        final rel = f.path.substring(root.path.length + 1);
        live.addAll(_sitesIn(rel, f.readAsStringSync()));
      }
      final stale = [
        for (final a in _allowed)
          if (!live.any((s) => s.file == a.file && s.call.contains(a.snippet)))
            '${a.file}: ${a.snippet}',
      ];
      expect(
        stale,
        isEmpty,
        reason: 'Remove allow-list entries whose site was migrated or moved.',
      );
    });
  });
}
