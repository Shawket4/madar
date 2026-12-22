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

import 'payables_logic.dart';

/// The expense categories a line without an item can carry (words
/// `payables.category.*`).
const List<String> expenseCategories = ['goods', 'freight', 'service', 'other'];

/// One line as it is typed. Held by the dialog's state and changed in
/// place; the editor reports every change through its `onChanged`.
class DocLineDraft {
  DocLineDraft({
    this.itemId,
    this.category = 'goods',
    this.description = '',
    this.qty = '1',
    this.subtotal,
    this.vatPercent = '0',
    this.unit,
    this.orderLineId,
    this.receiptLineId,
  });

  /// A saved line, to edit it.
  factory DocLineDraft.from(SupplierDocLine l) => DocLineDraft(
    itemId: l.orgIngredientId,
    category: l.expenseCategory ?? 'goods',
    description: l.description ?? '',
    qty: jsQty(l.quantity),
    subtotal: l.lineSubtotal,
    vatPercent: bpToPercentText(l.vatRateBp),
    unit: l.purchaseUnit,
    orderLineId: l.purchaseOrderLineId,
    receiptLineId: l.goodsReceiptLineId,
  );

  String? itemId;
  String category;
  String description;
  String qty;

  /// Before VAT, piastres.
  int? subtotal;
  String vatPercent;

  /// The unit a saved line was billed in, and the order line and delivery it
  /// bills (a bill made from orders): sent back on every save, or the server
  /// drops the link and stops checking the price.
  String? unit;
  String? orderLineId;
  String? receiptLineId;

  /// Puts [id] on the line. Another item is no longer the order's line.
  void pickItem(String? id) {
    if (id == itemId) return;
    itemId = id;
    unit = null;
    orderLineId = null;
    receiptLineId = null;
  }

  double? get quantity {
    final n = dashParseNumber(qty);
    return n != null && n.isFinite && n > 0 ? n : null;
  }

  int? get vatBp => percentTextToBp(vatPercent);

  /// Something to send: a total and a quantity.
  bool get valid => (subtotal ?? 0) != 0 && quantity != null && vatBp != null;

  int get vat => vatEstimate(subtotal ?? 0, vatBp ?? 0);

  /// The line as the server takes it.
  DocLineInput toInput() => DocLineInput(
    orgIngredientId: itemId,
    expenseCategory: itemId == null ? category : null,
    description: description.trim().isEmpty ? null : description.trim(),
    quantity: quantity,
    purchaseUnit: unit,
    purchaseOrderLineId: orderLineId,
    goodsReceiptLineId: receiptLineId,
    lineSubtotal: subtotal,
    vatRateBp: vatBp,
  );
}

/// `String(n)`: a whole quantity without `.0`.
String jsQty(num n) {
  final d = n.toDouble();
  return d == d.truncateToDouble() ? d.toInt().toString() : d.toString();
}

/// The lines' sum before VAT and its VAT, from what is typed (the server's
/// figures are the ones stored).
({int subtotal, int vat}) draftTotals(Iterable<DocLineDraft> lines) {
  var sub = 0;
  var vat = 0;
  for (final l in lines) {
    sub += l.subtotal ?? 0;
    vat += l.vat;
  }
  return (subtotal: sub, vat: vat);
}

/// The lines editor: a card per line (item or category, description,
/// quantity, total before VAT, VAT %) and "Add line".
class DocLinesEditor extends StatelessWidget {
  const DocLinesEditor({
    required this.lines,
    required this.items,
    required this.t,
    required this.onChanged,
    this.keyPrefix = 'doc-line',
    super.key,
  });

  final List<DocLineDraft> lines;
  final List<OrgIngredient> items;
  final Translator t;

  /// Something about the lines changed: the dialog rebuilds.
  final VoidCallback onChanged;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        for (final (i, l) in lines.indexed)
          Container(
            key: ValueKey('$keyPrefix-$i'),
            padding: const EdgeInsets.all(Space.md),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Radii.sm),
              border: Border.all(color: c.hairline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.sm,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  spacing: Space.sm,
                  children: [
                    Expanded(
                      child: DashSelectField<String?>(
                        key: ValueKey('$keyPrefix-$i-item'),
                        label: t('payables.field.item'),
                        searchable: true,
                        placeholder: t('payables.field.expenseCategory'),
                        options: [
                          DashOption<String?>(
                            value: null,
                            label: t('payables.field.expenseCategory'),
                          ),
                          for (final it in items)
                            DashOption<String?>(value: it.id, label: it.name),
                        ],
                        value: l.itemId,
                        onChanged: (v) {
                          l.pickItem(v);
                          onChanged();
                        },
                      ),
                    ),
                    if (l.itemId == null)
                      SizedBox(
                        width: 140,
                        child: DashSelectField<String>(
                          key: ValueKey('$keyPrefix-$i-category'),
                          label: t('payables.field.expenseCategory'),
                          options: [
                            for (final cat in expenseCategories)
                              DashOption(
                                value: cat,
                                label: t('payables.category.$cat'),
                              ),
                          ],
                          value: l.category,
                          onChanged: (v) {
                            l.category = v;
                            onChanged();
                          },
                        ),
                      ),
                    if (lines.length > 1)
                      DashIconButton(
                        key: ValueKey('$keyPrefix-$i-remove'),
                        icon: 'trash-2',
                        semanticLabel: t('payables.action.removeLine'),
                        onPressed: () {
                          lines.removeAt(i);
                          onChanged();
                        },
                      ),
                  ],
                ),
                DashTextField(
                  key: ValueKey('$keyPrefix-$i-description'),
                  label: t('payables.field.description'),
                  value: l.description,
                  onChanged: (v) {
                    l.description = v;
                    onChanged();
                  },
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: Space.sm,
                  children: [
                    Expanded(
                      child: DashTextField(
                        key: ValueKey('$keyPrefix-$i-qty'),
                        label: t('payables.field.quantity'),
                        value: l.qty,
                        mono: true,
                        textDirection: TextDirection.ltr,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        onChanged: (v) {
                          l.qty = v;
                          onChanged();
                        },
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: DashMoneyField(
                        key: ValueKey('$keyPrefix-$i-subtotal'),
                        label: t('payables.field.lineTotal'),
                        value: l.subtotal,
                        allowEmpty: true,
                        min: -1 << 40,
                        onChanged: (v) {
                          l.subtotal = v;
                          onChanged();
                        },
                      ),
                    ),
                    Expanded(
                      child: DashTextField(
                        key: ValueKey('$keyPrefix-$i-vat'),
                        label: '${t('payables.field.vatRate')} %',
                        value: l.vatPercent,
                        mono: true,
                        textDirection: TextDirection.ltr,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        onChanged: (v) {
                          l.vatPercent = v;
                          onChanged();
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: DashButton(
            key: ValueKey('$keyPrefix-add'),
            label: t('payables.action.addLine'),
            icon: 'plus-circle',
            variant: DashButtonVariant.outline,
            size: DashButtonSize.compact,
            onPressed: () {
              lines.add(DocLineDraft());
              onChanged();
            },
          ),
        ),
      ],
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
