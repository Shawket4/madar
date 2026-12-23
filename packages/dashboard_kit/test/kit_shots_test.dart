import 'dart:io';

import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_kit/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Saved only when MADAR_SHOTS_DIR is set.
Future<void> _shot(WidgetTester tester, String name) async {
  final dir = Platform.environment['MADAR_SHOTS_DIR'];
  if (dir == null || dir.isEmpty) return;
  await captureShot(tester, '$dir/kit/$name.png');
}

/// The kit's pages as pictures (MADAR_SHOTS_DIR), and proof that nothing
/// overflows on a phone or a desktop, in either language.
void main() {
  setUpAll(loadDashFonts);

  const branches = DashBranchChoices(
    branches: [
      DashBranch(id: 'a', name: 'Zamalek'),
      DashBranch(id: 'b', name: 'New Cairo'),
    ],
  );
  Widget host(Widget page) => DashKitHost(
    onOpen: (_, _) {},
    branches: branches,
    child: Scaffold(body: page),
  );
  DashTabs<int> tabs() => DashTabs(
    value: 0,
    onChange: (_) {},
    items: const [
      DashTab(value: 0, label: 'Details'),
      DashTab(value: 1, label: 'Devices'),
      DashTab(value: 2, label: 'Delivery'),
      DashTab(value: 3, label: 'Kitchen'),
    ],
  );
  final more = [
    DashAct(label: 'Edit', icon: 'pencil', run: () {}),
    DashAct(label: 'Delete', icon: 'trash-2', danger: true, run: () {}),
  ];

  final pages = <String, Widget Function()>{
    'list': () => DashListPage(
      title: 'Items',
      description: 'What you sell, in every branch.',
      exportButton: DashButton(
        label: 'Export',
        icon: 'download',
        variant: DashButtonVariant.outline,
        onPressed: () {},
      ),
      primary: DashButton(label: 'New item', icon: 'plus', onPressed: () {}),
      more: more,
      tabs: tabs(),
      search: DashSearch(value: '', onChange: (_) {}),
      child: DashDataTable<int>(
        rows: [for (var i = 0; i < 9; i++) i],
        rowKey: (i) => i,
        onRowTap: (_) {},
        cards: DashCards(
          picture: (_, i) => DashCardPicture(icon: 'coffee', dim: i == 3),
        ),
        rowActions: (_, i) => DashRowMenu(name: 'Item $i', acts: more),
        columns: [
          DashColumn(
            id: 'name',
            label: 'Name',
            text: (i) =>
                i == 1 ? 'Iced spanish latte with oat milk' : 'Item $i',
            phone: DashPhoneRole.title,
          ),
          DashColumn(id: 'cat', label: 'Category', text: (_) => 'Hot drinks'),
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
            cell: (_, i) => DashSwitch(
              value: i != 3,
              onChanged: (_) {},
              semanticLabel: 'On sale',
            ),
          ),
        ],
      ),
    ),
    'record': () => DashRecordPage(
      back: const DashBack(to: '/branches', label: 'Branches'),
      title: 'Zamalek',
      status: const DashStatusPill(label: 'Open', tone: DashTone.success),
      subtitle: '26 July St, Zamalek',
      more: more,
      tabs: tabs(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 24,
        children: [
          DashFormSection(
            title: 'Service charge',
            hint: 'Added to a dine-in bill.',
            footer: const Text('Applies from the next order.'),
            children: [
              DashTextInput(value: '12', onChanged: (_) {}),
              DashBranchExceptions<int>(
                branches: branches.branches,
                value: const {'b': 10},
                onChange: (_) {},
                initial: (_) => 12,
                render: (v, set, b) =>
                    DashTextInput(value: '$v', onChanged: (_) {}),
              ),
            ],
          ),
          DashSheetTable(
            columns: const [
              DashSheetColumn('Account', minWidth: 140),
              DashSheetColumn('Debit', figures: true),
              DashSheetColumn('Credit', figures: true),
            ],
            rows: [
              const DashSheetRow.group('Cash'),
              DashSheetRow(
                const ['Drawer', '12,500.00', null],
                indent: true,
                onTap: () {},
              ),
              const DashSheetRow(['Bank', null, '9,000.00'], indent: true),
              const DashSheetRow.total(['Total', '12,500.00', '9,000.00']),
            ],
          ),
          DashSaveBar(
            dirty: true,
            busy: false,
            error: 'The percent must be 100 or less.',
            onSave: () {},
            onDiscard: () {},
          ),
        ],
      ),
    ),
    'pick': () => const DashListPage(
      title: 'Floor',
      child: DashPickBranch(title: "Which branch's floor?"),
    ),
  };

  for (final MapEntry(key: name, value: page) in pages.entries) {
    for (final size in DashSize.values) {
      for (final lang in ['en', 'ar']) {
        testWidgets('$name ${size.name} $lang', (tester) async {
          await pumpDashApp(tester, host(page()), size: size, lang: lang);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await _shot(tester, '$name-${size.name}-$lang');
        });
      }
    }
  }

  for (final size in DashSize.values) {
    testWidgets('dialog ${size.name}', (tester) async {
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
                  description: 'It opens with your business rules.',
                  actions: DashDialogActions(
                    onSave: () {},
                    label: 'Add branch',
                    start: DashButton(
                      label: 'Delete',
                      variant: DashButtonVariant.outlineDanger,
                      onPressed: () {},
                    ),
                  ),
                  children: [
                    DashTextInput(value: 'Zamalek', onChanged: (_) {}),
                  ],
                ),
              ),
            ),
          ),
        ),
        size: size,
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _shot(tester, 'dialog-${size.name}');
    });
  }
}
