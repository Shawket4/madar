import 'dart:async';

import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_kit/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Holds one value and rebuilds with it.
class _Hold<T> extends StatefulWidget {
  const _Hold(this.initial, this.builder);
  final T initial;
  final Widget Function(T value, ValueChanged<T> set) builder;

  @override
  State<_Hold<T>> createState() => _HoldState<T>();
}

class _HoldState<T> extends State<_Hold<T>> {
  late T value = widget.initial;

  @override
  Widget build(BuildContext context) =>
      widget.builder(value, (v) => setState(() => value = v));
}

DashColumn<String> _col(int i) => DashColumn<String>(
  id: 'c$i',
  label: 'Col $i',
  text: (r) => '$r$i',
  minWidth: 60,
);

DashDataTable<String> _table(int columns, {List<String> rows = const ['r']}) =>
    DashDataTable<String>(
      columns: [for (var i = 0; i < columns; i++) _col(i)],
      rows: rows,
      rowKey: (r) => r,
    );

DashBack _back(VoidCallback go) =>
    DashBack(to: '/branches', label: 'Branches', onBack: go);

void main() {
  group('tabs', () {
    testWidgets('one visible tab is no row; hidden ones are left out', (
      tester,
    ) async {
      await pumpDashApp(
        tester,
        Scaffold(
          body: _Hold<bool>(
            true,
            (hidden, set) => DashListPage(
              title: 'People',
              tabs: DashTabs(
                value: 'all',
                onChange: (v) => expect(v, 'roles'),
                items: [
                  const DashTab(value: 'all', label: 'Everyone'),
                  DashTab(value: 'roles', label: 'Roles', hidden: hidden),
                ],
              ),
              primary: DashButton(label: 'Flip', onPressed: () => set(!hidden)),
              child: const Text('body'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Everyone'), findsNothing);
      await tester.tap(find.text('Flip'));
      await tester.pumpAndSettle();
      expect(find.text('Everyone'), findsOneWidget);
      await tester.tap(find.text('Roles'));
    });
  });

  group('menus', () {
    testWidgets('a row menu: named, red acts last, a blocked one says why and '
        'does nothing, the row never opens', (tester) async {
      final did = <String>[];
      await pumpDashApp(
        tester,
        Scaffold(
          body: Center(
            child: DashPressable(
              onTap: () => did.add('row'),
              builder: (_, _) => DashRowMenu(
                name: 'Zamalek',
                acts: [
                  DashAct(
                    label: 'Delete',
                    danger: true,
                    run: () => did.add('delete'),
                  ),
                  DashAct(label: 'Edit', run: () => did.add('edit')),
                  const DashAct(
                    label: 'Archive',
                    blockedBecause: 'A till is open here.',
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      final button = find.bySemanticsLabel('Actions for Zamalek');
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(did, isEmpty);
      expect(
        tester.getTopLeft(find.text('Delete')).dy,
        greaterThan(tester.getTopLeft(find.text('Edit')).dy),
      );
      expect(find.text('A till is open here.'), findsOneWidget);
      await tester.tap(find.text('Archive'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(did, isEmpty);
      if (find.text('Delete').evaluate().isEmpty) {
        await tester.tap(button);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(did, ['delete']);
    });

    testWidgets('nothing the person may do: no menu', (tester) async {
      await pumpDashApp(
        tester,
        const Scaffold(
          body: DashRowMenu(name: 'X', acts: []),
        ),
      );
      expect(find.byType(DashIconButton), findsNothing);
    });

    for (final lang in ['en', 'ar']) {
      testWidgets('phone, $lang: a menu alone stays on the title row', (
        tester,
      ) async {
        await pumpDashApp(
          tester,
          Scaffold(
            body: DashListPage(
              title: 'T',
              more: [DashAct(label: 'Refresh', run: () {})],
              child: const SizedBox(),
            ),
          ),
          size: DashSize.phone,
          lang: lang,
        );
        await tester.pumpAndSettle();
        final menu = tester.getCenter(find.byType(DashIconButton));
        expect(menu.dy, closeTo(tester.getCenter(find.text('T')).dy, 6));
        expect(lang == 'ar' ? menu.dx < 60 : menu.dx > 330, isTrue);
      });
    }
  });

  testWidgets('Arabic: a Latin address keeps its order, at the page edge', (
    tester,
  ) async {
    await pumpDashApp(
      tester,
      const Scaffold(
        body: DashListPage(
          title: 'Zamalek',
          description: '26 July St, Zamalek',
          child: SizedBox(),
        ),
      ),
      size: DashSize.phone,
      lang: 'ar',
    );
    await tester.pumpAndSettle();
    final line = tester.widget<Text>(find.text('26 July St, Zamalek'));
    expect(line.textDirection, TextDirection.ltr);
    expect(tester.getTopRight(find.text('26 July St, Zamalek')).dx, 390 - 16);
  });

  testWidgets('a list page: its state beside the title, refresh before the ⋮', (
    tester,
  ) async {
    var reads = 0;
    await pumpDashApp(
      tester,
      Scaffold(
        body: DashListPage(
          title: 'Payroll',
          status: const DashStatusPill(label: 'Open'),
          onRefresh: () => reads++,
          more: [DashAct(label: 'History', run: () {})],
          child: const SizedBox(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(find.text('Open')).dy,
      closeTo(tester.getCenter(find.text('Payroll')).dy, 4),
    );
    await tester.tap(find.bySemanticsLabel('Refresh'));
    expect(reads, 1);
    expect(
      tester.getCenter(find.bySemanticsLabel('Refresh')).dx,
      lessThan(tester.getCenter(find.bySemanticsLabel('More actions')).dx),
    );
  });

  group('record page', () {
    testWidgets('loading and a failed load hide tabs, buttons and content; '
        'Back is named', (tester) async {
      var backs = 0;
      var retries = 0;
      Widget page({bool loading = false, Object? error}) => Scaffold(
        body: DashRecordPage(
          back: _back(() => backs++),
          title: loading || error != null ? '' : 'Zamalek',
          status: const DashStatusPill(label: 'Open'),
          primary: DashButton(label: 'Save it', onPressed: () {}),
          tabs: DashTabs(
            value: 1,
            onChange: (_) {},
            items: const [
              DashTab(value: 1, label: 'Details'),
              DashTab(value: 2, label: 'Devices'),
            ],
          ),
          loading: loading,
          error: error,
          onRetry: () => retries++,
          child: const Text('content'),
        ),
      );
      await pumpDashApp(tester, page(loading: true));
      await tester.pump(const Duration(seconds: 1));
      for (final w in ['content', 'Save it', 'Devices', 'Open']) {
        expect(find.text(w), findsNothing, reason: w);
      }
      await tester.pumpWidget(const SizedBox());
      await pumpDashApp(tester, page(error: 'No connection.'));
      await tester.pumpAndSettle();
      expect(find.text('No connection.'), findsOneWidget);
      expect(find.text('Branches'), findsOneWidget); // titled by its list
      expect(find.text('content'), findsNothing);
      await tester.tap(find.text('Retry'));
      expect(retries, 1);
      await tester.tap(find.bySemanticsLabel('Back to Branches'));
      expect(backs, 1);
      await tester.pumpWidget(const SizedBox());
      await pumpDashApp(tester, page());
      await tester.pumpAndSettle();
      for (final w in ['content', 'Save it', 'Devices', 'Open', 'Zamalek']) {
        expect(find.text(w), findsOneWidget, reason: w);
      }
    });
  });

  group('save bar', () {
    Widget form({
      required ValueChanged<String> log,
      String? error,
      bool isNew = false,
      bool busy = false,
      DashLeaveAsks? asks,
      bool acrossTabs = false,
    }) => Scaffold(
      body: DashLeaveScope(
        asks: asks ?? DashLeaveAsks(),
        child: _Hold<bool>(
          false,
          (dirty, set) => DashListPage(
            title: 'Rules',
            child: Column(
              children: [
                for (var i = 0; i < 30; i++)
                  SizedBox(height: 48, child: Text('field $i')),
                DashButton(label: 'Type', onPressed: () => set(true)),
                DashSaveBar(
                  dirty: dirty,
                  busy: busy,
                  isNew: isNew,
                  error: error,
                  acrossTabs: acrossTabs,
                  onSave: () => log('save'),
                  onDiscard: () {
                    log('discard');
                    set(false);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );

    testWidgets('shows once something changed, at the foot, over nothing', (
      tester,
    ) async {
      final log = <String>[];
      await pumpDashApp(
        tester,
        form(log: log.add, error: 'The name is taken'),
        size: DashSize.phone,
      );
      await tester.pumpAndSettle();
      expect(find.text('Save'), findsNothing);
      await tester.ensureVisible(find.text('Type'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Type'));
      await tester.pumpAndSettle();
      expect(find.text('The name is taken'), findsOneWidget);
      // The last thing in the page can stand clear of the bar.
      await tester.ensureVisible(find.text('Type'));
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(find.text('Type')).dy,
        lessThan(tester.getTopLeft(find.text('The name is taken')).dy),
      );
      await tester.tap(find.text('Save'));
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(log, ['save', 'discard']);
      expect(find.text('Save'), findsNothing);
    });

    testWidgets('a new record: from the start, with nothing to discard', (
      tester,
    ) async {
      await pumpDashApp(tester, form(log: (_) {}, isNew: true));
      await tester.pumpAndSettle();
      expect(find.text('Save'), findsOneWidget);
      expect(find.text('Discard'), findsNothing);
    });

    testWidgets('asks before another page or tab; stay stays, leave leaves; '
        'acrossTabs lets a tab go', (tester) async {
      for (final acrossTabs in [false, true]) {
        final asks = DashLeaveAsks();
        await tester.pumpWidget(const SizedBox());
        await pumpDashApp(
          tester,
          form(log: (_) {}, asks: asks, acrossTabs: acrossTabs),
        );
        await tester.pumpAndSettle();
        expect(asks.leave(DashLeaving.page), isTrue);
        await tester.ensureVisible(find.text('Type'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Type'));
        await tester.pumpAndSettle();

        final stay = Future.value(asks.leave(DashLeaving.page));
        await tester.pumpAndSettle();
        expect(find.text('Leave without saving?'), findsOneWidget);
        await tester.tap(find.text('Keep editing'));
        await tester.pumpAndSettle();
        expect(await stay, isFalse);

        final leave = Future.value(asks.leave(DashLeaving.branch));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Leave'));
        await tester.pumpAndSettle();
        expect(await leave, isTrue);

        final tab = asks.leave(DashLeaving.tab);
        if (acrossTabs) {
          expect(tab, isTrue);
        } else {
          await tester.pumpAndSettle();
          await tester.tap(find.text('Leave'));
          await tester.pumpAndSettle();
          expect(await tab, isTrue);
        }
      }
    });
  });

  group('branches that differ', () {
    const branches = [
      DashBranch(id: 'a', name: 'Zamalek'),
      DashBranch(id: 'b', name: 'Maadi'),
    ];
    for (final size in [DashSize.phone, DashSize.desktop]) {
      testWidgets('add, change, follow again at ${size.name}', (tester) async {
        Map<String, int> now = {};
        await pumpDashApp(
          tester,
          Scaffold(
            body: _Hold<Map<String, int>>(
              const {},
              (value, set) => DashBranchExceptions<int>(
                branches: branches,
                value: value,
                onChange: (v) => set(now = v),
                initial: (b) => 5,
                render: (v, change, b) => DashButton(
                  label: '${b.id}=$v',
                  onPressed: () => change(v + 1),
                ),
              ),
            ),
          ),
          size: size,
        );
        expect(
          find.text('None. Every branch follows the rule above.'),
          findsOneWidget,
        );
        await tester.tap(find.text('Add a branch'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Maadi'));
        await tester.pumpAndSettle();
        expect(now, {'b': 5});
        await tester.tap(find.text('b=5'));
        await tester.pumpAndSettle();
        expect(now, {'b': 6});
        await tester.tap(
          find.bySemanticsLabel('Maadi: follow the business again'),
        );
        await tester.pumpAndSettle();
        expect(now, isEmpty);
      });
    }
  });

  group('pick a branch', () {
    Future<void> pump(WidgetTester tester, DashBranchChoices choices) =>
        pumpDashApp(
          tester,
          Scaffold(
            body: DashPickBranch(
              title: "Which branch's floor?",
              choices: choices,
            ),
          ),
        );

    testWidgets('a button per branch sets it; never one by itself', (
      tester,
    ) async {
      final picked = <String>[];
      await pump(
        tester,
        DashBranchChoices(
          branches: const [DashBranch(id: 'a', name: 'Zamalek')],
          onPick: picked.add,
        ),
      );
      await tester.pumpAndSettle();
      expect(picked, isEmpty);
      await tester.tap(find.text('Zamalek'));
      expect(picked, ['a']);
    });

    testWidgets('no branch, and a failed list with Retry', (tester) async {
      await pump(tester, const DashBranchChoices());
      expect(find.text('There is no branch to pick yet.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      var retried = false;
      await pump(
        tester,
        DashBranchChoices(
          errorMessage: 'No connection.',
          onRetry: () => retried = true,
        ),
      );
      await tester.tap(find.text('Retry'));
      expect(retried, isTrue);
    });
  });

  testWidgets('the shell opens a menu link and Back, and offers its branches', (
    tester,
  ) async {
    final went = <String>[];
    await pumpDashApp(
      tester,
      DashKitHost(
        onOpen: (_, to) => went.add(to),
        branches: DashBranchChoices(
          branches: const [DashBranch(id: 'a', name: 'Zamalek')],
          onPick: went.add,
        ),
        child: const Scaffold(
          body: DashRecordPage(
            back: DashBack(to: '/people', label: 'People'),
            title: 'Mona',
            more: [DashAct(label: 'Her till', link: '/tills/1')],
            child: DashPickBranch(title: "Which branch's week?"),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Back to People'));
    await tester.tap(find.text('Zamalek'));
    await tester.tap(find.bySemanticsLabel('More actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Her till'));
    await tester.pumpAndSettle();
    expect(went, ['/people', 'a', '/tills/1']);
  });

  group('dialog', () {
    Future<void> open(WidgetTester tester, Widget dialog) async {
      await pumpDashApp(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => DashButton(
              label: 'Open',
              onPressed: () =>
                  DashDialog.show<void>(context, builder: (_) => dialog),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    testWidgets('Cancel, then the main button; Cancel closes', (tester) async {
      await open(
        tester,
        DashDialog(
          title: 'New branch',
          actions: DashDialogActions(onSave: () {}, label: 'Add'),
          children: const [Text('fields')],
        ),
      );
      expect(
        tester.getTopLeft(find.text('Cancel')).dx,
        lessThan(tester.getTopLeft(find.text('Add')).dx),
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('New branch'), findsNothing);
    });

    testWidgets('while it saves it cannot be closed', (tester) async {
      await pumpDashApp(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => DashButton(
              label: 'Open',
              onPressed: () => DashDialog.show<void>(
                context,
                builder: (_) => DashDialog(
                  title: 'New branch',
                  actions: DashDialogActions(onSave: () {}, busy: true),
                  children: const [],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Cancel'), warnIfMissed: false);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.tapAt(const Offset(4, 4));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('New branch'), findsOneWidget);
    });

    testWidgets('a slow save that ends and closes in one go does close', (
      tester,
    ) async {
      final done = Completer<void>();
      await open(tester, _SlowSave(done.future));
      await tester.tap(find.text('Save'));
      await tester.pump();
      // Asked while it saves: refused, and not remembered.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Slow'), findsOneWidget);
      done.complete();
      await tester.pumpAndSettle();
      expect(find.text('Slow'), findsNothing);
    });

    testWidgets('Enter in a one-line field saves once', (tester) async {
      var saves = 0;
      await open(
        tester,
        DashDialog(
          title: 'Rename',
          actions: DashDialogActions(onSave: () => saves++),
          children: [DashTextInput(value: 'x', onChanged: (_) {})],
        ),
      );
      await tester.tap(find.byType(EditableText));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(saves, 1);
    });

    testWidgets('dashConfirm answers with its verb', (tester) async {
      bool? r;
      await pumpDashApp(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => DashButton(
              label: 'Open',
              onPressed: () async => r = await dashConfirm(
                context,
                title: 'Delete Zamalek?',
                text: 'Its tills stop.',
                verb: 'Delete',
                danger: true,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(r, isTrue);
    });

    for (final size in [DashSize.phone, DashSize.desktop]) {
      testWidgets('a long text scrolls and the buttons stay (${size.name})', (
        tester,
      ) async {
        bool? r;
        await pumpDashApp(
          tester,
          Builder(
            builder: (context) => Center(
              child: DashButton(
                label: 'Open',
                onPressed: () async => r = await dashConfirm(
                  context,
                  title: 'Save these rules?',
                  text: [for (var i = 0; i < 80; i++) 'Change $i'].join('\n'),
                  verb: 'Save',
                ),
              ),
            ),
          ),
          size: size,
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.drag(
          find.textContaining('Change 79'),
          const Offset(0, -200),
          warnIfMissed: false,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(r, isTrue);
      });
    }
  });

  group('sheet table', () {
    testWidgets('a flagged row is washed, the others are not', (tester) async {
      await pumpDashApp(
        tester,
        const Scaffold(
          body: DashSheetTable(
            columns: [DashSheetColumn('Item')],
            rows: [
              DashSheetRow(['Milk'], tone: DashTone.warning),
              DashSheetRow(['Sugar']),
            ],
          ),
        ),
      );
      final rows = tester.widget<Table>(find.byType(Table)).children;
      Color? wash(int i) => (rows[i].decoration! as BoxDecoration).color;
      expect(wash(1)!.a, closeTo(0.08, 0.01));
      expect(wash(2), isNull);
    });

    for (final lang in ['en', 'ar']) {
      testWidgets('$lang, phone: groups, lines, totals; a row opens', (
        tester,
      ) async {
        var opened = 0;
        await pumpDashApp(
          tester,
          Scaffold(
            body: DashSheetTable(
              columns: const [
                DashSheetColumn('Item', minWidth: 120),
                DashSheetColumn('Debit', figures: true),
                DashSheetColumn('Credit', figures: true),
              ],
              rows: [
                const DashSheetRow.group('Sales'),
                DashSheetRow(
                  const ['Cash', '1,250.00', null],
                  indent: true,
                  onTap: () => opened++,
                ),
                const DashSheetRow.total(['Total', '1,250.00', '0.00']),
              ],
            ),
          ),
          size: DashSize.phone,
          lang: lang,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('ITEM'), findsOneWidget);
        await tester.tap(find.text('Cash'));
        await tester.tap(find.text('1,250.00').first);
        expect(opened, 2);
      });
    }

    testWidgets('wider than the page it slides, and cuts nothing', (
      tester,
    ) async {
      await pumpDashApp(
        tester,
        Scaffold(
          body: DashSheetTable(
            columns: [
              for (var i = 0; i < 8; i++)
                DashSheetColumn('C$i', figures: i > 0, minWidth: 110),
            ],
            rows: [
              DashSheetRow([for (var i = 0; i < 8; i++) '10,000,00$i']),
            ],
          ),
        ),
        size: DashSize.phone,
      );
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(DashSheetTable), const Offset(-900, 0));
      await tester.pumpAndSettle();
      expect(tester.getTopRight(find.text('10,000,007')).dx, lessThan(390));
    });
  });

  group('the Columns button', () {
    testWidgets('from seven columns, in the page row beside the search', (
      tester,
    ) async {
      Widget page(Widget child) => Scaffold(
        body: DashListPage(
          title: 'Orders',
          search: DashSearch(value: '', onChange: (_) {}),
          child: child,
        ),
      );
      await pumpDashApp(tester, page(_table(6)));
      await tester.pumpAndSettle();
      expect(find.text('Columns'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await pumpDashApp(tester, page(_table(7)));
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.text('Columns')).dy,
        closeTo(tester.getCenter(find.byType(DashSearchInput)).dy, 4),
      );
      await tester.tap(find.text('Columns'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Col 3').last);
      await tester.pumpAndSettle();
      expect(find.text('r3'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await pumpDashApp(tester, page(_table(7, rows: const [])));
      await tester.pumpAndSettle();
      expect(find.text('Columns'), findsNothing);
    });
  });

  group('picture cards', () {
    Widget cards({ValueChanged<String>? onTap, bool loading = false}) =>
        Scaffold(
          body: SingleChildScrollView(
            child: DashDataTable<String>(
              rows: const ['Latte', 'Mocha', 'Tea'],
              rowKey: (r) => r,
              loading: loading,
              onRowTap: onTap,
              cards: DashCards(
                picture: (_, r) =>
                    DashCardPicture(icon: 'coffee', dim: r == 'Tea'),
              ),
              rowActions: (_, r) => DashRowMenu(
                name: r,
                acts: [DashAct(label: 'Copy', run: () {})],
              ),
              columns: [
                DashColumn(
                  id: 'name',
                  label: 'Name',
                  text: (r) => r,
                  phone: DashPhoneRole.title,
                ),
                DashColumn(
                  id: 'price',
                  label: 'Price',
                  text: (_) => 'EGP 60.00',
                  numeric: true,
                  card: DashCardRole.plain,
                ),
                DashColumn(
                  id: 'on',
                  label: 'On sale',
                  card: DashCardRole.end,
                  cell: (_, r) => DashSwitch(
                    value: true,
                    onChanged: (_) {},
                    semanticLabel: 'On sale: $r',
                  ),
                ),
                DashColumn(
                  id: 'secret',
                  label: 'Secret',
                  text: (_) => 'hidden',
                  card: DashCardRole.hidden,
                ),
              ],
            ),
          ),
        );

    for (final (lang, size) in [
      ('en', DashSize.desktop),
      ('ar', DashSize.phone),
    ]) {
      testWidgets('$lang ${size.name}: at least two across, the card opens, '
          'its controls do not', (tester) async {
        final opened = <String>[];
        await pumpDashApp(
          tester,
          cards(onTap: opened.add),
          size: size,
          lang: lang,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          tester.getTopLeft(find.text('Latte')).dy,
          tester.getTopLeft(find.text('Mocha')).dy,
        );
        expect(find.text('hidden'), findsNothing);
        await tester.tap(find.byType(DashSwitch).first);
        await tester.tap(find.byType(DashIconButton).first);
        await tester.pumpAndSettle();
        expect(opened, isEmpty);
        await tester.tapAt(const Offset(8, 8));
        await tester.pumpAndSettle();
        opened.clear();
        await tester.tap(find.text('Mocha'));
        expect(opened, ['Mocha']);
      });
    }

    testWidgets('loading keeps the cards places', (tester) async {
      await pumpDashApp(tester, cards(loading: true));
      await tester.pump();
      expect(find.byType(DashSkeleton), findsWidgets);
      expect(find.text('Latte'), findsNothing);
    });
  });

  testWidgets('a form section names itself as a heading', (tester) async {
    await pumpDashApp(
      tester,
      const Scaffold(
        body: DashFormSection(
          title: 'Receipt',
          hint: 'What prints.',
          footer: Text('Foot'),
          children: [
            Text('a'),
            SizedBox(height: Space.sm),
          ],
        ),
      ),
    );
    expect(find.text('What prints.'), findsOneWidget);
    expect(find.text('Foot'), findsOneWidget);
  });
}

/// A dialog whose save takes its time, then closes itself with `maybePop`.
class _SlowSave extends StatefulWidget {
  const _SlowSave(this.answer);
  final Future<void> answer;

  @override
  State<_SlowSave> createState() => _SlowSaveState();
}

class _SlowSaveState extends State<_SlowSave> {
  bool _busy = false;

  Future<void> _save() async {
    setState(() => _busy = true);
    await widget.answer;
    if (!mounted) return;
    setState(() => _busy = false);
    unawaited(Navigator.of(context).maybePop());
  }

  @override
  Widget build(BuildContext context) => DashDialog(
    title: 'Slow',
    actions: DashDialogActions(onSave: _save, busy: _busy),
    children: const [],
  );
}
