/// What the bill and debit-note dialogs share: the line drafts, the lines
/// editor and the supplier / branch / date pickers. A line is typed as its
/// invoice total (the truth, in piastres, before VAT): the unit price is
/// worked out by the server and never rounds a total.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show Branch, DocLineInput, OrgIngredient, SupplierDocLine;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../purchasing/purchasing_data.dart' show poUnitWord;
import '../shared/archive.dart';

/// What a line is: an item, or a cost that is not one (words
/// `payables.category.*`).
const List<String> costKinds = ['freight', 'service', 'other'];

/// One line as it is typed. Held by the dialog's state and changed in
/// place; the editor reports every change through its `onChanged`.
class DocLineDraft {
  DocLineDraft.item() : kind = 'item';

  DocLineDraft.cost() : kind = 'freight';

  /// A saved line, to edit it or to send it back as it was.
  DocLineDraft.from(SupplierDocLine l)
    : kind = l.orgIngredientId != null ? 'item' : l.expenseCategory ?? 'other',
      itemId = l.orgIngredientId,
      name = l.itemName ?? '',
      description = l.description ?? '',
      qty = jsQty(l.quantity),
      subtotal = l.lineSubtotal,
      vat = l.vat,
      unit = l.purchaseUnit,
      orderLineId = l.purchaseOrderLineId,
      receiptLineId = l.goodsReceiptLineId;

  String kind;
  String? itemId;

  /// The order's item, as the server names it.
  String name = '';
  String description = '';
  String qty = '1';

  /// Before VAT, piastres; and its VAT.
  int? subtotal;
  int? vat;

  /// The unit it is billed in, and the order line and delivery it bills (a
  /// bill made from orders): sent back on every save, or the server drops the
  /// link and stops checking the price.
  String? unit;
  String? orderLineId;
  String? receiptLineId;

  bool get isItem => kind == 'item';
  bool get ofOrder => orderLineId != null;

  /// Puts [item] on the line, in its own unit. Another item is no longer the
  /// order's line.
  void pickItem(OrgIngredient item) {
    if (item.id == itemId) return;
    itemId = item.id;
    unit = item.unit;
    orderLineId = null;
    receiptLineId = null;
  }

  double? get quantity {
    final n = dashParseNumber(qty);
    return n != null && n.isFinite && n > 0 ? n : null;
  }

  /// Something was typed on it: a line nobody touched is not sent.
  bool get started =>
      subtotal != null || itemId != null || description.trim().isNotEmpty;

  /// Only an item has a quantity; a cost needs its amount alone.
  bool get ready =>
      subtotal != null &&
      subtotal! >= 0 &&
      (!isItem || (itemId != null && quantity != null));

  /// The line as the server takes it; a cost with no words of its own reads
  /// as its kind.
  DocLineInput toInput(Translator t) => DocLineInput(
    orgIngredientId: isItem ? itemId : null,
    expenseCategory: isItem ? null : kind,
    description: isItem
        ? null
        : description.trim().isEmpty
        ? t('payables.category.$kind')
        : description.trim(),
    quantity: isItem ? quantity : 1,
    purchaseUnit: isItem ? unit : null,
    purchaseOrderLineId: orderLineId,
    goodsReceiptLineId: receiptLineId,
    lineSubtotal: subtotal ?? 0,
    vat: vat ?? 0,
  );

  /// What makes this attempt this attempt (`AttemptKeys`).
  Object get act => [
    kind,
    itemId,
    description.trim(),
    qty,
    subtotal,
    vat,
    orderLineId,
  ];
}

/// `String(n)`: a whole quantity without `.0`.
String jsQty(num n) {
  final d = n.toDouble();
  return d == d.truncateToDouble() ? d.toInt().toString() : d.toString();
}

/// What the lines add up to: before VAT, VAT, and both.
({int subtotal, int vat, int total}) draftTotals(Iterable<DocLineDraft> lines) {
  var sub = 0;
  var vat = 0;
  for (final l in lines) {
    sub += l.subtotal ?? 0;
    vat += l.vat ?? 0;
  }
  return (subtotal: sub, vat: vat, total: sub + vat);
}

/// The lines editor: a box per line. [addsItems]: a debit note, which names
/// items; on a bill the items come from its orders and only costs are added.
/// An order's line keeps its item: its quantity, total and VAT are what the
/// invoice says.
class DocLinesEditor extends StatelessWidget {
  const DocLinesEditor({
    required this.lines,
    required this.t,
    required this.onChanged,
    this.items = const [],
    this.addsItems = false,
    super.key,
  });

  final List<DocLineDraft> lines;
  final List<OrgIngredient> items;
  final Translator t;
  final bool addsItems;

  /// Something about the lines changed: the dialog rebuilds.
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: Space.sm,
    children: [
      for (final (i, l) in lines.indexed)
        KeyedSubtree(key: ObjectKey(l), child: _line(context, i, l)),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: DashButton(
          key: const ValueKey('doc-line-add'),
          label: t(
            addsItems ? 'payables.action.addLine' : 'payables.action.addCost',
          ),
          icon: 'plus',
          variant: DashButtonVariant.outline,
          size: DashButtonSize.compact,
          onPressed: () {
            lines.add(addsItems ? DocLineDraft.item() : DocLineDraft.cost());
            onChanged();
          },
        ),
      ),
    ],
  );

  Widget _line(BuildContext context, int i, DocLineDraft l) {
    final c = context.madarColors;
    void set(VoidCallback change) {
      change();
      onChanged();
    }

    final head = l.ofOrder
        ? [
            Expanded(
              child: Text.rich(
                TextSpan(
                  text: l.name,
                  children: [
                    TextSpan(
                      text: ' · ${t('payables.field.fromOrder')}',
                      style: TextStyle(color: c.textSecondary),
                    ),
                  ],
                ),
                style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              ),
            ),
          ]
        : [
            SizedBox(
              width: Space.xxl * 4,
              child: DashSelect<String>(
                key: ValueKey('doc-line-$i-kind'),
                semanticLabel: t('payables.field.costKind'),
                options: [
                  // A draft typed the old way keeps its items.
                  if (addsItems || l.isItem)
                    DashOption(value: 'item', label: t('payables.field.item')),
                  for (final k in {...costKinds, if (!l.isItem) l.kind})
                    DashOption(
                      value: k,
                      label: t('payables.category.$k', defaultValue: k),
                    ),
                ],
                value: l.kind,
                onChanged: (k) => set(() => l.kind = k),
              ),
            ),
            Expanded(
              child: l.isItem
                  ? DashSelect<String>(
                      key: ValueKey('doc-line-$i-item'),
                      semanticLabel: t('payables.field.item'),
                      placeholder: t('payables.field.item'),
                      searchable: true,
                      searchPlaceholder: t('common.search'),
                      emptyText: t('common.noResults'),
                      options: [
                        for (final it in pickableOrChosen(items, [l.itemId]))
                          DashOption(value: it.id, label: it.name),
                      ],
                      value: l.itemId,
                      onChanged: (id) => set(
                        () => l.pickItem(items.firstWhere((x) => x.id == id)),
                      ),
                    )
                  : DashTextInput(
                      key: ValueKey('doc-line-$i-description'),
                      value: l.description,
                      placeholder: t(
                        'payables.category.${l.kind}',
                        defaultValue: l.kind,
                      ),
                      semanticLabel: t('payables.field.description'),
                      onChanged: (v) => set(() => l.description = v),
                    ),
            ),
          ];

    return Container(
      key: ValueKey('doc-line-$i'),
      padding: const EdgeInsets.all(Space.sm),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.sm),
        border: Border.all(color: c.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.sm,
        children: [
          Row(
            spacing: Space.sm,
            children: [
              ...head,
              DashIconButton(
                key: ValueKey('doc-line-$i-remove'),
                icon: 'x',
                semanticLabel: t('payables.action.removeLine'),
                onPressed: () => set(() => lines.removeAt(i)),
              ),
            ],
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.sm,
            children: [
              if (l.isItem)
                Expanded(
                  child: DashTextField(
                    key: ValueKey('doc-line-$i-qty'),
                    label: [
                      t('payables.field.quantity'),
                      if (l.unit != null && l.unit!.isNotEmpty)
                        '(${poUnitWord(t, l.unit!)})',
                    ].join(' '),
                    value: l.qty,
                    mono: true,
                    textDirection: TextDirection.ltr,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (v) => set(() => l.qty = v),
                  ),
                ),
              Expanded(
                child: DashMoneyField(
                  key: ValueKey('doc-line-$i-subtotal'),
                  label: l.isItem
                      ? t('payables.field.lineTotal')
                      : t('payables.field.amount'),
                  value: l.subtotal,
                  allowEmpty: true,
                  onChanged: (v) => set(() => l.subtotal = v),
                ),
              ),
              Expanded(
                child: DashMoneyField(
                  key: ValueKey('doc-line-$i-vat'),
                  label: t('payables.field.vat'),
                  value: l.vat,
                  allowEmpty: true,
                  onChanged: (v) => set(() => l.vat = v),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Whoever sees the whole business: the owner, a platform admin or an
/// org admin. Anyone else works at some branches and must tag one of them.
bool isOrgWide(Authz a) =>
    a.owner || a.platform || a.roleKinds.contains('org_admin');

/// The branch a new document or payment starts with: nothing (Central) for
/// an org-wide caller who has not picked one; for anyone else the
/// dashboard's current branch, else the first branch of the picker.
String? defaultBranchTag({
  required bool orgWide,
  required String? scopeBranchId,
  required List<String> branchIds,
}) {
  if (scopeBranchId != null) return scopeBranchId;
  if (orgWide) return null;
  return branchIds.isEmpty ? null : branchIds.first;
}

/// The branch tag a document can carry: "Central" only for an org-wide
/// caller (the server refuses a branch-scoped one without a branch), and the
/// active locations.
List<DashOption<String?>> branchTagOptions(
  Translator t,
  List<Branch> branches, {
  required bool orgWide,
}) => [
  if (orgWide)
    DashOption<String?>(value: null, label: t('payables.field.central')),
  for (final b in branches) DashOption<String?>(value: b.id, label: b.name),
];

/// A refusal shown in the dialog, above its buttons.
class DialogRefusal extends StatelessWidget {
  const DialogRefusal(this.message, {super.key});

  final String? message;

  @override
  Widget build(BuildContext context) {
    final m = message;
    if (m == null) return const SizedBox.shrink();
    return Text(
      m,
      key: const ValueKey('dialog-refusal'),
      style: DashType.body.copyWith(color: context.madarColors.danger),
    );
  }
}

/// Where a document belongs: Central (no branch) for who sees the whole
/// business, or one branch.
class BranchTagField extends ConsumerWidget {
  const BranchTagField({
    required this.branches,
    required this.orgWide,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final List<Branch> branches;
  final bool orgWide;
  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return DashSelectField<String?>(
      key: const ValueKey('doc-branch'),
      label: t('payables.field.branch'),
      options: branchTagOptions(t, branches, orgWide: orgWide),
      value: value,
      onChanged: onChanged,
    );
  }
}
