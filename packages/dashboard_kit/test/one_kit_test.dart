import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// One kit: every page of the dashboard is built from this package's page
/// parts (the web's `one-kit.class-check.test.ts`). A feature that draws its
/// own version of one fails here.
///
/// What may stay is in the package's own `test/one_kit.txt`, a line each:
///
///     rule | lib/src/file.dart | why it may
///
/// `PENDING` as the reason: made by hand before the kit, its area still has to
/// port it. A line whose file no longer needs it fails too: take it out.
class _Rule {
  const _Rule(this.name, this.finds, this.instead, {this.unless});
  final String name;
  final String finds;
  final String instead;

  /// With this in the file, [finds] is the right part.
  final String? unless;

  bool hits(String code) =>
      RegExp(finds).hasMatch(code) &&
      (unless == null || !RegExp(unless!).hasMatch(code));
}

const _rules = [
  _Rule(
    'frame',
    r'\b(DashPageScaffold|DashPageHeader|DashPageTabs|DashTabStrip|DashSectionTabs)\b[<(]',
    'DashListPage or DashRecordPage, with DashTabs',
  ),
  _Rule(
    'table',
    r'(?<![\w.])(Table|DataTable|PaginatedDataTable|TableView)(\.\w+)?\(',
    "DashDataTable for records; DashSheetTable for a statement, an order's "
        'lines or figures typed row by row',
  ),
  _Rule(
    'dialog',
    r'\b(showDashDialog|showDashSheet|showDashWindow|showDialog|showGeneralDialog|showModalBottomSheet|DashSheet\.show|AlertDialog)\b',
    'DashDialog.show with a DashDialog',
  ),
  _Rule(
    'dialog layout',
    r'\bDashSurface\(',
    'DashDialog with DashDialogActions; a DashSurface only in a side panel',
    unless: r'\b(showDashSidePanel|DashSidePanel\.show)\b',
  ),
  _Rule(
    'confirm',
    r'\b(showDashConfirm|DashConfirmDialog)\b|class \w*ConfirmDialog\b',
    'dashConfirm: the title names what is lost, the text says what follows',
  ),
  _Rule(
    'menu',
    r"\b(DashMenu|PopupMenuButton)\b[<(]|'more-(horizontal|vertical)'",
    'DashRowMenu on a row, `more:` on a page',
  ),
  _Rule(
    'save bar',
    r'\bDashLeaveGuard\(|class \w*SaveBar\b',
    'DashSaveBar, one per form page',
  ),
  _Rule(
    'search row',
    r'\b(DashFilterBar|DashPeopleList)\b[<(]',
    "DashListPage's `search` and `filters`",
  ),
  _Rule(
    'branch picker',
    r'class _?\w*Branch(Select|Picker|Chooser)\b',
    'the top bar, or DashPickBranch for what the page shows',
  ),
];

/// The code without its comments: a rule is about what is drawn.
String _code(String s) => s
    .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
    .replaceAll(RegExp(r'^\s*//.*$', multiLine: true), '');

/// `packages/dashboard_features`, from this package or the workspace root.
Directory _features() {
  for (var dir = Directory.current.absolute; ; dir = dir.parent) {
    final d = Directory('${dir.path}/packages/dashboard_features');
    if (d.existsSync()) return d;
    if (dir.parent.path == dir.path) fail('packages/dashboard_features?');
  }
}

String _name(FileSystemEntity e) =>
    e.uri.pathSegments.lastWhere((s) => s.isNotEmpty);

void main() {
  final areas = _features().listSync().whereType<Directory>().toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  test('every area is checked', () => expect(areas.length, greaterThan(5)));

  for (final area in areas) {
    test('${_name(area)} is built from the kit', () {
      final found = <String, String>{};
      for (final f
          in Directory('${area.path}/lib')
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))) {
        final path = f.path
            .substring(area.path.length + 1)
            .replaceAll(r'\', '/');
        final code = _code(f.readAsStringSync());
        expect(
          !path.contains('/mock/') &&
              RegExp(r'\.toLowerCase\(\)\s*\.contains\(').hasMatch(code),
          isFalse,
          reason: '$path: searchFinds reads Arabic however it is typed',
        );
        for (final r in _rules) {
          if (r.hits(code)) found['${r.name} | $path'] = r.instead;
        }
      }

      final list = File('${area.path}/test/one_kit.txt');
      if (Platform.environment['ONE_KIT_LIST'] == 'write') {
        // Once, to begin with: today's hand-made files. Never to pass the test.
        final lines = [for (final k in found.keys) '$k | PENDING']..sort();
        list.writeAsStringSync(lines.map((l) => '$l\n').join());
        return;
      }
      final allowed = <String>{};
      if (list.existsSync()) {
        for (final line in list.readAsLinesSync()) {
          if (line.trim().isEmpty || line.startsWith('#')) continue;
          final parts = line.split('|').map((p) => p.trim()).toList();
          expect(
            parts.length == 3 && parts.every((p) => p.isNotEmpty),
            isTrue,
            reason: 'one_kit.txt: "rule | file | reason", not "$line"',
          );
          allowed.add('${parts[0]} | ${parts[1]}');
        }
      }
      expect(
        [
          for (final e in found.entries)
            if (!allowed.contains(e.key)) '${e.key}: use ${e.value}',
        ],
        isEmpty,
        reason: 'made by hand; the kit has it',
      );
      expect(
        [
          for (final a in allowed)
            if (!found.containsKey(a)) a,
        ],
        isEmpty,
        reason: 'no longer needed: take these out of test/one_kit.txt',
      );
    });
  }

  // No list to be excused by: Flutter's own windows close their own way, the
  // kit's all drop away alike (`foundation/window_motion.dart`).
  test("no window but the kit's, in the areas and the shell", () {
    final raw = RegExp(
      r'\b(showDialog|showGeneralDialog|showModalBottomSheet)\b\s*[<(]',
    );
    final root = _features().parent;
    expect(
      [
        for (final dir in [...areas, Directory('${root.path}/dashboard_core')])
          for (final f
              in Directory('${dir.path}/lib')
                  .listSync(recursive: true)
                  .whereType<File>()
                  .where((f) => f.path.endsWith('.dart')))
            if (raw.hasMatch(_code(f.readAsStringSync())))
              f.path.substring(root.path.length + 1),
      ],
      isEmpty,
      reason: 'showDashWindow, or DashDialog.show',
    );
  });
}
