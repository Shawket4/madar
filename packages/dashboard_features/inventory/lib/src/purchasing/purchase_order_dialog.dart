/// The New purchase order dialog (INV-PUR-028…042, -063, -067, -069…071;
/// web `purchase-order-dialog.tsx`), opened from Purchasing (empty, or a
/// Reorder group's "Create draft PO") and from Today's low-stock "Create PO"
/// (INV-TOD-013/028). Owned by the purchasing unit; Today calls
/// [showPurchaseOrderDialog] and nothing else.
///
/// Each line's TOTAL (EGP, as on the supplier's invoice) is what is typed
/// and sent; the unit cost is worked out from it and only shown. Until a
/// total is typed it follows the last price paid for the ingredient (the
/// chosen supplier's, else any supplier's) × the quantity, else the
/// catalog's estimate; a hint under the line says where the price came
/// from. A typed total is never overwritten; a new supplier re-defaults
/// only the untouched lines.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        Branch,
        BranchKind,
        CreatePurchaseOrderRequest,
        LastPrice,
        LastPriceSource,
        LinePriceSource,
        OrgIngredient,
        POLineInput,
        PoLineEdit,
        PriceSource,
        PurchaseOrderFull,
        SubmitPurchaseOrderRequest,
        Supplier,
        UpdatePurchaseOrderRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge_dashboard/rules.dart' as rules;

import '../shared/archive.dart';
import '../shared/inventory_data.dart';
import '../shared/inventory_lib.dart';
import 'purchasing_data.dart';
import 'purchasing_widgets.dart';

/// One prefilled line: the ingredient, the quantity in [purchaseUnit] (the
/// stock unit when null) — the total is estimated from the catalog cost.
class PurchaseOrderPrefillLine {
  const PurchaseOrderPrefillLine({
    required this.orgIngredientId,
    required this.quantity,
    this.purchaseUnit,
  });

  final String orgIngredientId;
  final double quantity;
  final String? purchaseUnit;
}

/// What the dialog opens with (Today's low-stock row, a Reorder group).
class PurchaseOrderPrefill {
  const PurchaseOrderPrefill({
    this.supplierId,
    this.branchId,
    this.lines = const [],
    this.alternativeOfId,
    this.alternativeOfRef,
  });

  /// Set when this is a competing quote for another draft order (payables):
  /// the new order joins that order's quote group.
  final String? alternativeOfId;
  final String? alternativeOfRef;

  /// Where it is delivered (a Reorder group's place); the dialog's `branchId`
  /// wins when it names one.
  final String? branchId;

  /// May name an inactive supplier: the picker then shows its placeholder
  /// while the id is still sent (INV-ALL-023).
  final String? supplierId;
  final List<PurchaseOrderPrefillLine> lines;
}

/// Opens the dialog; [edit] opens it on that draft (or waiting-for-approval)
/// order to change it (PATCH); [branchId] is where it is delivered by default (null
/// under All branches: the person chooses). True once an order was created
/// (the dialog has invalidated inventory and toasted by then).
Future<bool?> showPurchaseOrderDialog(
  BuildContext context, {
  String? branchId,
  PurchaseOrderPrefill? prefill,
  PurchaseOrderFull? edit,
}) => DashDialog.show<bool>(
  context,
  size: DashDialogSize.lg,
  builder: (_) => PurchaseOrderDialog(
    branchId: branchId ?? edit?.branchId,
    prefill: prefill,
    edit: edit,
  ),
);

/// The places a PO can be delivered to, grouped Factories, Warehouses, Branches; an empty group is not shown; inactive
/// places are left out.
List<DashOption<String>> deliverToOptions(Translator t, List<Branch> places) {
  String groupOf(Branch b) => b.kind == BranchKind.factory_
      ? 'factory'
      : b.kind == BranchKind.warehouse
      ? 'warehouse'
      : 'branch';
  return [
    for (final g in const ['factory', 'warehouse', 'branch'])
      for (final b in places)
        if (b.isActive && groupOf(b) == g)
          DashOption(
            value: b.id,
            label: b.name,
            group: t('inventory.purchasing.placeGroups.$g'),
          ),
  ];
}

/// The catalog estimate for a line bought in the item's named pack: the
/// pack's size in stock units × the quantity × the cost; null otherwise.
int? _packEstimate(OrgIngredient ing, double qty, String unit) {
  final size = ing.packSize;
  final pack = ing.packUnit;
  if (pack == null || size == null || size <= 0 || unit != pack) return null;
  return estimateLineTotal(ing.costPerUnit, qty * size, ing.unit, ing.unit);
}

/// Save it to change later, or place it with the supplier.
enum _Step { draft, place }

/// What a started line still lacks before it can go out.
enum _LineGap { ingredient, qty, total }

/// One line as typed (`LineState`).
class _Line {
  _Line(this.key);

  final int key;
  String? ingredientId;
  String purchaseUnit = '';
  String qty = '';
  String total = '';
  bool totalTouched = false;

  /// The order line being edited (edit mode), else null.
  String? id;

  /// Where the total came from: a price list ('auto') or typed by hand.
  LinePriceSource priceSource = LinePriceSource.typed;
  String? priceLineId;

  /// The price rule shown under the line ("From 20 kg"), null when typed.
  String? priceRule;

  /// What the price list was last asked about: asked once per question, and
  /// an older question's answer is dropped.
  String? quoteKey;

  /// A new item, quantity or unit: what the list said no longer holds.
  void forgetListPrice() {
    priceSource = LinePriceSource.typed;
    priceLineId = null;
    priceRule = null;
  }
}

class PurchaseOrderDialog extends ConsumerStatefulWidget {
  const PurchaseOrderDialog({
    this.branchId,
    this.prefill,
    this.edit,
    super.key,
  });

  final String? branchId;

  /// The order being changed; null creates one.
  final PurchaseOrderFull? edit;
  final PurchaseOrderPrefill? prefill;

  @override
  ConsumerState<PurchaseOrderDialog> createState() =>
      _PurchaseOrderDialogState();
}

class _PurchaseOrderDialogState extends ConsumerState<PurchaseOrderDialog> {
  /// One `client_ref` per order across tries (sweep T4): Save again after an
  /// answer that never came is the same order, never a second one.
  final _keys = AttemptKeys();
  var _nextKey = 0;
  String? _supplierId;

  /// Where it is delivered; null until chosen (All branches).
  String? _placeId;
  DateTime? _expected;
  String _reference = '';
  String _supplierRef = '';
  late List<_Line> _lines;
  /// Which button is saving; null when none is.
  _Step? _busy;

  /// The catalog as last built (read in callbacks; [build] watches it).
  List<OrgIngredient> _catalog = const [];

  /// The last price per ingredient for [_supplierId] (the previous
  /// supplier's until the new one's land, like the web's keepPreviousData).
  Map<String, LastPrice> _lastById = const {};
  ProviderSubscription<AsyncValue<List<LastPrice>>>? _lastSub;
  bool _initialised = false;

  String? get _orgId => ref.read(orgIdProvider);

  OrgIngredient? _ingredient(String? id) {
    if (id == null) return null;
    for (final c in _catalog) {
      if (c.id == id) return c;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    final p = widget.prefill;
    _supplierId = p?.supplierId;
    final given = widget.branchId;
    _placeId = given != null && given != allBranchesId ? given : p?.branchId;
    final org = _orgId;
    _catalog = org == null
        ? const <OrgIngredient>[]
        : ref.read(inventoryCatalogProvider(org)).value ?? const [];
    final e = widget.edit;
    if (e != null) {
      _supplierId = e.supplierId;
      _placeId = e.branchId;
      _reference = e.reference ?? '';
      _supplierRef = e.supplierRef ?? '';
      final at = e.expectedAt;
      if (at != null) {
        final d = ref
            .read(formatProvider)
            .cairoParts(at.toUtc().toIso8601String());
        _expected = DateTime(d.y, d.m + 1, d.d);
      }
      _lines = [
        for (final l in e.lines)
          _Line(++_nextKey)
            ..id = l.id
            ..ingredientId = l.orgIngredientId
            ..purchaseUnit = l.purchaseUnit
            ..qty = jsNumberString(l.quantityOrdered)
            ..total = piastresToEgpFixed(l.lineCost)
            // What was saved is not re-defaulted behind the person's back.
            ..totalTouched = true
            ..priceSource = l.priceSource == 'auto'
                ? LinePriceSource.auto
                : LinePriceSource.typed
            ..priceLineId = l.priceLineId,
      ];
    } else if (p != null && p.lines.isNotEmpty) {
      final catalog = _catalog;
      _lines = [
        for (final l in p.lines)
          _withEstimate(
            _Line(++_nextKey)
              ..ingredientId = l.orgIngredientId
              ..purchaseUnit =
                  l.purchaseUnit ??
                  catalog
                      .where((c) => c.id == l.orgIngredientId)
                      .firstOrNull
                      ?.unit ??
                  ''
              ..qty = jsNumberString(l.quantity),
            catalog,
          ),
      ];
    } else {
      _lines = [_Line(++_nextKey)];
    }
    _listenLastPrices();
    _initialised = true;
    // The lines it opens with (a Reorder group's) ask the price list too, not
    // only the ones changed here.
    WidgetsBinding.instance.addPostFrameCallback((_) => _askPrices());
  }

  @override
  void dispose() {
    _lastSub?.close();
    super.dispose();
  }

  /// Follows the last prices for the chosen supplier: each answer (a cached
  /// one at once) re-defaults every line nobody typed a total on.
  void _listenLastPrices() {
    _lastSub?.close();
    _lastSub = null;
    final org = _orgId;
    if (org == null) return;
    _lastSub = ref.listenManual(
      lastPricesProvider((orgId: org, supplierId: _supplierId)),
      (_, next) {
        final list = next.value;
        if (list == null) return;
        void apply() {
          _lastById = {for (final p in list) p.orgIngredientId: p};
          for (final l in _lines) {
            _withEstimate(l);
          }
        }

        // A cached answer arrives inside initState, before the first build.
        _initialised ? setState(apply) : apply();
      },
      fireImmediately: true,
    );
  }

  void _setSupplier(String? id) {
    setState(() => _supplierId = id);
    _listenLastPrices();
    _askPrices();
  }

  bool get _payables => ref.read(poPayablesProvider);

  /// Asks for every line that still needs it.
  void _askPrices() {
    if (!mounted) return;
    for (final l in _lines) {
      _askPrice(l);
    }
  }

  /// With payables on: the price list's price for a line whose total nobody
  /// typed (the cheapest valid line of the supplier it picks). A typed total
  /// is never overwritten; with no list price the line stays as it was. An
  /// order being changed keeps what it says.
  Future<void> _askPrice(_Line l) async {
    final org = _orgId;
    if (!_payables || org == null || l.totalTouched || widget.edit != null) {
      return;
    }
    final qty = parseInputNumber(l.qty);
    final id = l.ingredientId;
    final unit = l.purchaseUnit;
    if (id == null || !(qty > 0) || unit.isEmpty) return;
    final key = '$id|$qty|$unit|${_supplierId ?? ''}';
    if (l.quoteKey == key) return;
    l.quoteKey = key;
    try {
      final q = await ref
          .read(apiProvider)
          .purchasing
          .getPurchasePrice(
            orgId: org,
            orgIngredientId: id,
            qty: qty,
            purchaseUnit: unit,
            supplierId: _supplierId,
          );
      if (!mounted || l.quoteKey != key || l.totalTouched) return;
      final item = _ingredient(id);
      final total = q.source == PriceSource.priceList && item != null
          ? quoteLineTotal(q, qty, unit, item)
          : null;
      setState(() {
        if (total == null) {
          l.forgetListPrice();
          _withEstimate(l);
          return;
        }
        l
          ..total = piastresToEgpFixed(total)
          ..priceSource = LinePriceSource.auto
          ..priceLineId = q.priceLineId
          ..priceRule = (q.minQty ?? 0) > 0
              ? _fromQty(q.minQty!, q.purchaseUnit ?? unit)
              : (q.supplierName ?? '');
      });
      // The list picks the supplier when none is chosen yet.
      if (total != null && _supplierId == null && q.supplierId != null) {
        _setSupplier(q.supplierId);
      }
    } on Object {
      // A failed price ask leaves the line as typed: it never blocks the order.
    }
  }

  /// "2 sack or more": counted in the price list's own unit.
  String _fromQty(double minQty, String unit) {
    final t = ref.read(tProvider);
    final qty = ref.read(formatProvider).fmtNumber(minQty);
    return t(
      'inventory.purchasing.fromQtyValue',
      args: {'qty': '$qty ${poUnitWord(t, unit)}'},
    );
  }

  /// "Price list · 20 kg or more", while the list's price stands; else null
  /// (the last price paid says where the total came from).
  String? _priceHint(Translator t, _Line l) =>
      !_payables || l.priceSource != LinePriceSource.auto || l.totalTouched
      ? null
      : t(
          'inventory.purchasing.priceFromList',
          args: {'rule': l.priceRule ?? ''},
        );

  /// Refills an untouched total: the last price paid × the quantity, else
  /// the catalog's cost for it. A total someone typed is left alone.
  _Line _withEstimate(_Line l, [List<OrgIngredient>? catalog]) {
    if (l.totalTouched || l.priceSource == LinePriceSource.auto) return l;
    final all = catalog ?? _catalog;
    final ing = l.ingredientId == null
        ? null
        : all.where((c) => c.id == l.ingredientId).firstOrNull;
    final qty = parseInputNumber(l.qty);
    final last = ing == null
        ? null
        : lastPriceIn(
            _lastById[ing.id],
            l.purchaseUnit.isNotEmpty ? l.purchaseUnit : ing.unit,
          );
    final est = ing == null
        ? null
        : last != null
        ? lastPriceLineTotal(last, qty)
        : _packEstimate(ing, qty, l.purchaseUnit) ??
              estimateLineTotal(ing.costPerUnit, qty, l.purchaseUnit, ing.unit);
    l.total = est == null ? '' : piastresToEgpFixed(est);
    return l;
  }

  void _setLine(_Line l, void Function(_Line l) patch) => setState(() {
    patch(l);
    _withEstimate(l);
  });

  /// The line's total in piastres; NaN unless a non-negative number.
  double _linePiastres(_Line l) {
    final egp = parseInputNumber(l.total);
    return egp.isFinite && egp >= 0
        ? egpToPiastres(egp).toDouble()
        : double.nan;
  }

  bool _valid(_Line l) =>
      l.ingredientId != null &&
      parseInputNumber(l.qty) > 0 &&
      _linePiastres(l).isFinite;

  /// What a started line still lacks, or null when it can go out. A blank
  /// line is not started (and is not sent).
  _LineGap? _gap(_Line l) {
    final started =
        l.ingredientId != null ||
        l.qty.trim().isNotEmpty ||
        l.total.trim().isNotEmpty;
    if (!started) return null;
    if (l.ingredientId == null) return _LineGap.ingredient;
    if (!(parseInputNumber(l.qty) > 0)) return _LineGap.qty;
    if (!_linePiastres(l).isFinite) return _LineGap.total;
    return null;
  }

  /// Every started line goes out, or none: a line without its total was
  /// once silently left off the order, and its supplier never asked
  /// (FDASH-W2-3, the web's WEB-18).
  bool get _canSubmit =>
      _placeId != null &&
      _lines.any(_valid) &&
      _lines.every((l) => _gap(l) == null);

  Future<void> _submit(_Step step) async {
    final place = _placeId;
    if (!_canSubmit || place == null) return;
    final valid = _lines.where(_valid).toList();
    final t = ref.read(tProvider);
    final f = ref.read(formatProvider);
    // Captured now: the lists refresh even if the dialog closes mid-save.
    final bus = ref.read(realtimeBusProvider);
    setState(() => _busy = step);
    try {
      final d = _expected;
      final expectedAt = d == null
          ? null
          : DateTime.parse(
              f.cairoDateISO(d.year, d.month - 1, d.day, endOfDay: true),
            );
      final reference = _reference.trim().isEmpty ? null : _reference.trim();
      final payables = ref.read(poPayablesProvider);
      final supplierRef = !payables || _supplierRef.trim().isEmpty
          ? null
          : _supplierRef.trim();
      final lines = [
        for (final l in valid)
          POLineInput(
            orgIngredientId: l.ingredientId!,
            // A real stock unit in the ingredient's measure; the
            // server derives the pack factor from it.
            purchaseUnit: l.purchaseUnit.isNotEmpty
                ? l.purchaseUnit
                : (_ingredient(l.ingredientId)?.unit ?? 'pcs'),
            quantityOrdered: parseInputNumber(l.qty),
            lineCost: _linePiastres(l).toInt(),
            // Payables only: where the total came from.
            priceSource: payables ? l.priceSource : null,
            priceLineId: payables ? l.priceLineId : null,
            explicitNulls: const {'units_per_purchase_unit'},
          ),
      ];
      final edit = widget.edit;
      if (edit != null) {
        // Saving sends a waiting order back to draft (the server's rule).
        await ref
            .read(apiProvider)
            .purchasing
            .updatePurchaseOrder(
              id: edit.id,
              body: UpdatePurchaseOrderRequest(
                supplierId: _supplierId,
                expectedAt: expectedAt,
                reference: reference,
                supplierRef: supplierRef,
                explicitNulls: {
                  if (_supplierId == null) 'supplier_id',
                  if (expectedAt == null) 'expected_at',
                  if (reference == null) 'reference',
                  if (supplierRef == null) 'supplier_ref',
                },
                lines: [
                  for (final l in valid)
                    PoLineEdit(
                      id: l.id,
                      orgIngredientId: l.ingredientId!,
                      purchaseUnit: l.purchaseUnit.isNotEmpty
                          ? l.purchaseUnit
                          : (_ingredient(l.ingredientId)?.unit ?? 'pcs'),
                      quantityOrdered: parseInputNumber(l.qty),
                      lineCost: _linePiastres(l).toInt(),
                      priceSource: l.priceSource,
                      priceLineId: l.priceLineId,
                      explicitNulls: {
                        'units_per_purchase_unit',
                        if (l.id == null) 'id',
                        if (l.priceLineId == null) 'price_line_id',
                      },
                    ),
                ],
              ),
            );
        bus.invalidate(inventoryPathFamilies);
        if (!mounted) return;
        DashToast.success(context, t('common.savedChanges'));
        Navigator.of(context).pop(true);
        return;
      }
      final alternativeOf = widget.prefill?.alternativeOfId;
      final act = {
        'branch': place,
        'supplier': _supplierId,
        'expected': '$expectedAt',
        'reference': reference,
        'supplier_ref': supplierRef,
        'alternative_of': alternativeOf,
        'lines': [for (final l in lines) l.toJson()],
      };
      final api = ref.read(apiProvider).purchasing;
      final created = await api.createPurchaseOrder(
            branchId: place,
            body: CreatePurchaseOrderRequest(
              supplierId: _supplierId,
              expectedAt: expectedAt,
              reference: reference,
              supplierRef: supplierRef,
              alternativeOf: payables ? alternativeOf : null,
              clientRef: _keys.keyFor(act),
              explicitNulls: {
                if (_supplierId == null) 'supplier_id',
                if (expectedAt == null) 'expected_at',
                if (reference == null) 'reference',
              },
              lines: lines,
            ),
          );
      _keys.settle(act);
      var said = t('inventory.purchasing.draftSaved');
      var placed = true;
      if (step == _Step.place) {
        try {
          final answer = await api.submitPurchaseOrder(
            id: created.id,
            body: const SubmitPurchaseOrderRequest(
              explicitNulls: {'cancel_alternatives_note'},
            ),
          );
          said = answer.status == 'to_approve'
              ? t('inventory.purchasing.sentForApproval')
              : t('inventory.purchasing.orderPlaced');
        } on Object catch (e) {
          // The order exists now: say it waits as a draft, and why it was
          // not placed.
          placed = false;
          said = t(
            'inventory.purchasing.savedNotPlaced',
            args: {'reason': errorMessage(e, t)},
          );
        }
      }
      bus.invalidate(inventoryPathFamilies);
      if (!mounted) return;
      if (placed) {
        DashToast.success(context, said);
      } else {
        DashToast.warning(context, said);
      }
      Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _busy = null);
      DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final org = ref.watch(orgIdProvider);
    if (org != null) {
      // The catalog landing (or refreshed) after the dialog opened: a line
      // with no unit takes its stock unit, an untouched total its estimate.
      ref.listen(inventoryCatalogProvider(org), (_, next) {
        final list = next.value;
        if (list == null || identical(list, _catalog)) return;
        setState(() {
          _catalog = list;
          for (final l in _lines) {
            if (l.purchaseUnit.isEmpty) {
              l.purchaseUnit = _ingredient(l.ingredientId)?.unit ?? '';
            }
            _withEstimate(l);
          }
        });
        _askPrices();
      });
    }
    final suppliers = org == null
        ? const <Supplier>[]
        : ref.watch(inventorySuppliersProvider(org)).value ?? const [];
    final catalog = _catalog = org == null
        ? const <OrgIngredient>[]
        : ref.watch(inventoryCatalogProvider(org)).value ?? const [];
    final total = _lines.fold<double>(0, (sum, l) {
      final p = _linePiastres(l);
      return p.isFinite ? sum + p : sum;
    });
    final canSubmit = _canSubmit;
    final now = f.cairoNow();

    final places = ref.watch(branchesProvider).value ?? const <Branch>[];
    final editing = widget.edit != null;
    final payables = ref.watch(poPayablesProvider);
    final deliverField = DashFormField<String?>(
      label: t('inventory.purchasing.deliverTo'),
      builder: (context, _) => DashSelect<String>(
        key: const ValueKey('po-deliver-to'),
        options: deliverToOptions(t, places),
        value: _placeId,
        onChanged: (id) => setState(() => _placeId = id),
        // An order's place is fixed once it is made.
        enabled: !editing,
        placeholder: t('inventory.purchasing.deliverToPick'),
        semanticLabel: t('inventory.purchasing.deliverTo'),
        searchable: true,
        searchPlaceholder: t('common.search'),
        emptyText: t('common.noResults'),
      ),
    );
    final supplierField = DashFormField<String?>(
      label: t('inventory.purchasing.supplier'),
      builder: (context, _) => DashSelect<String>(
        key: const ValueKey('po-supplier'),
        options: [
          for (final s in activeSuppliers(suppliers))
            DashOption(value: s.id, label: s.name),
        ],
        value: _supplierId,
        onChanged: _setSupplier,
        placeholder: t('inventory.purchasing.pickSupplier'),
        semanticLabel: t('inventory.purchasing.supplier'),
        searchable: true,
        searchPlaceholder: t('common.search'),
        emptyText: t('common.noResults'),
      ),
    );
    final expectedField = DashFormField<DateTime?>(
      label: t('inventory.purchasing.expectedAt'),
      builder: (context, _) => DashDateField(
        key: const ValueKey('po-expected'),
        value: _expected,
        onChanged: (d) => setState(() => _expected = d),
        placeholder: t('inventory.purchasing.expectedAt'),
        semanticLabel: t('inventory.purchasing.expectedAt'),
        today: DateTime(now.year, now.month, now.day),
        warnPast: true,
      ),
    );

    // Someone who may place it does so here; a quote that competes with
    // another waits as a draft beside it (comparing them places one).
    final mayPlace =
        !editing &&
        widget.prefill?.alternativeOfId == null &&
        ref.watch(
          authzProvider.select((a) => a.can(Cap.purchasingOrdersEdit)),
        );
    final main = mayPlace ? _Step.place : _Step.draft;
    final ready = canSubmit && _busy == null;

    return DashDialog(
      title: editing
          ? t('inventory.purchasing.editOrder')
          : t('inventory.purchasing.newOrder'),
      description: widget.prefill?.alternativeOfRef != null
          ? t(
              'inventory.purchasing.alternativeOf',
              args: {'ref': widget.prefill!.alternativeOfRef},
            )
          : editing
          ? poReference(id: widget.edit!.id, reference: widget.edit!.reference)
          : t('inventory.purchasing.newOrderHint'),
      actions: DashDialogActions(
        label: editing
            ? t('inventory.purchasing.saveChanges')
            : mayPlace
            ? t('inventory.purchasing.placeOrder')
            : t('inventory.purchasing.saveDraft'),
        busy: _busy == main,
        onSave: ready ? () => _submit(main) : null,
        second: !mayPlace
            ? null
            : DashButton(
                key: const ValueKey('po-save-draft'),
                label: t('inventory.purchasing.saveDraft'),
                variant: DashButtonVariant.outline,
                loading: _busy == _Step.draft,
                onPressed: ready ? () => _submit(_Step.draft) : null,
              ),
      ),
      children: [
          if (editing && widget.edit!.status == 'to_approve')
            Container(
              key: const ValueKey('po-edit-banner'),
              padding: const EdgeInsets.all(Space.md),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Radii.sm),
                color: DashTone.warning.wash(c),
              ),
              child: Text(
                t('inventory.purchasing.editBackToDraft'),
                style: DashType.body.copyWith(
                  color: DashTone.warning.foreground(c),
                ),
              ),
            ),
          deliverField,
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Expanded(child: supplierField),
              Expanded(child: expectedField),
            ],
          ),
          DashFormField<String>(
            label: t('inventory.purchasing.reference'),
            optionalText: '(${t('common.optional')})',
            builder: (context, _) => DashTextInput(
              key: const ValueKey('po-reference'),
              value: _reference,
              semanticLabel: t('inventory.purchasing.reference'),
              onChanged: (v) => setState(() => _reference = v),
            ),
          ),
          if (payables)
            DashFormField<String>(
              label: t('inventory.purchasing.supplierRef'),
              optionalText: '(${t('common.optional')})',
              builder: (context, _) => DashTextInput(
                key: const ValueKey('po-supplier-ref'),
                value: _supplierRef,
                semanticLabel: t('inventory.purchasing.supplierRef'),
                onChanged: (v) => setState(() => _supplierRef = v),
              ),
            ),
          Divider(height: 1, thickness: 1, color: c.hairline),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: Space.sm,
            children: [
              Text(
                t('inventory.purchasing.lines'),
                style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              ),
              for (var i = 0; i < _lines.length; i++)
                _LineBox(
                  key: ValueKey('po-line-${_lines[i].key}'),
                  index: i,
                  line: _lines[i],
                  catalog: catalog,
                  ingredient: _ingredient(_lines[i].ingredientId),
                  last: _lastById[_lines[i].ingredientId],
                  otherSupplier: _supplierId != null,
                  linePiastres: _linePiastres(_lines[i]),
                  gap: _gap(_lines[i]),
                  onPick: (id) {
                    _setLine(_lines[i], (l) {
                      l
                        ..ingredientId = id
                        ..purchaseUnit = _ingredient(id)?.unit ?? ''
                        ..forgetListPrice();
                    });
                    _askPrice(_lines[i]);
                  },
                  onUnit: (u) {
                    _setLine(
                      _lines[i],
                      (l) => l
                        ..purchaseUnit = u
                        ..forgetListPrice(),
                    );
                    _askPrice(_lines[i]);
                  },
                  onQty: (v) {
                    _setLine(
                      _lines[i],
                      (l) => l
                        ..qty = v
                        ..forgetListPrice(),
                    );
                    _askPrice(_lines[i]);
                  },
                  onTotal: (v) => _setLine(_lines[i], (l) {
                    l
                      ..total = v
                      ..totalTouched = true
                      // Typed by hand: never overwritten, never "auto".
                      ..forgetListPrice();
                  }),
                  priceHint: _priceHint(t, _lines[i]),
                  onRemove: () {
                    final key = _lines[i].key;
                    setState(() => _lines.removeWhere((x) => x.key == key));
                  },
                ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: DashButton(
                  key: const ValueKey('po-add-line'),
                  label: t('inventory.purchasing.addLine'),
                  icon: 'plus',
                  variant: DashButtonVariant.outline,
                  size: DashButtonSize.compact,
                  onPressed: () =>
                      setState(() => _lines.add(_Line(++_nextKey))),
                ),
              ),
            ],
          ),
          Container(
            padding: const EdgeInsets.only(top: Space.md),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: c.hairline)),
            ),
            child: DashSummaryLine(
              key: const ValueKey('po-total'),
              label: t('inventory.purchasing.grandTotal'),
              value: f.fmtMoney(total),
              emphasis: true,
            ),
          ),
      ],
    );
  }
}

/// One line's box: the ingredient picker and ✕, the three small fields,
/// the locked unit cost.
class _LineBox extends ConsumerWidget {
  const _LineBox({
    required this.index,
    required this.line,
    required this.catalog,
    required this.ingredient,
    required this.last,
    required this.otherSupplier,
    required this.linePiastres,
    required this.gap,
    required this.priceHint,
    required this.onPick,
    required this.onUnit,
    required this.onQty,
    required this.onTotal,
    required this.onRemove,
    super.key,
  });

  final int index;
  final _Line line;
  final List<OrgIngredient> catalog;
  final OrgIngredient? ingredient;

  /// The last price paid for the ingredient, if any.
  final LastPrice? last;

  /// A supplier is chosen: a fallback price is marked "from another
  /// supplier".
  final bool otherSupplier;
  final double linePiastres;

  /// What the line still lacks; said under it.
  final _LineGap? gap;

  /// Where the price came from (a price list rule, or typed); null without
  /// payables.
  final String? priceHint;
  final ValueChanged<String> onPick;
  final ValueChanged<String> onUnit;
  final ValueChanged<String> onQty;
  final ValueChanged<String> onTotal;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final ing = ingredient;
    final baseUnits = ing == null
        ? const <String>[]
        : rules.unitsOf(base: ing.unit);
    // The item's pack (a Reorder draft is ordered in packs) is a unit too.
    final units = <String>{
      ...baseUnits,
      for (final u in [ing?.packUnit, line.purchaseUnit])
        if (u != null && u.isNotEmpty && !baseUnits.contains(u)) u,
    }.toList();
    final unitCost = unitCostFromTotal(
      linePiastres,
      parseInputNumber(line.qty),
    );
    final unitWord = line.purchaseUnit.isNotEmpty
        ? poUnitWord(t, line.purchaseUnit)
        : t('inventory.purchasing.unitCostUnit');
    final lastUnit = line.purchaseUnit.isNotEmpty
        ? line.purchaseUnit
        : (ing?.unit ?? '');
    final last = this.last;
    final lastPrice = ing == null ? null : lastPriceIn(last, lastUnit);

    Widget small(String label, Widget control) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xs,
      children: [
        MadarClippedText(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: DashType.smallMedium.copyWith(color: c.textPrimary),
        ),
        control,
      ],
    );

    return Container(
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
              Expanded(
                child: DashSelect<String>(
                  key: ValueKey('po-line-ingredient-$index'),
                  // An archived ingredient is not offered, but a line that
                  // already has one keeps its name.
                  options: [
                    for (final i in pickableOrChosen(catalog, [
                      line.ingredientId,
                    ]))
                      DashOption(value: i.id, label: i.name),
                  ],
                  value: line.ingredientId,
                  onChanged: onPick,
                  placeholder: t('inventory.purchasing.pickIngredient'),
                  semanticLabel: t('inventory.purchasing.pickIngredient'),
                  searchable: true,
                  searchPlaceholder: t('common.search'),
                  emptyText: t('common.noResults'),
                ),
              ),
              DashIconButton(
                key: ValueKey('po-line-remove-$index'),
                icon: 'x',
                semanticLabel: t('common.remove'),
                onPressed: onRemove,
              ),
            ],
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.sm,
            children: [
              Expanded(
                child: small(
                  t('inventory.purchasing.purchaseUnit'),
                  DashSelect<String>(
                    key: ValueKey('po-line-unit-$index'),
                    options: [
                      for (final u in units)
                        DashOption(value: u, label: poUnitWord(t, u)),
                    ],
                    value: line.purchaseUnit.isEmpty ? null : line.purchaseUnit,
                    onChanged: onUnit,
                    placeholder: '—',
                    semanticLabel: t('inventory.purchasing.purchaseUnit'),
                    enabled: ing != null,
                  ),
                ),
              ),
              Expanded(
                child: small(
                  t('inventory.purchasing.qtyOrdered'),
                  PoNumberInput(
                    key: ValueKey('po-line-qty-$index'),
                    value: line.qty,
                    onChanged: onQty,
                    semanticLabel: t('inventory.purchasing.qtyOrdered'),
                  ),
                ),
              ),
              Expanded(
                child: small(
                  t('inventory.purchasing.lineTotal'),
                  PoNumberInput(
                    key: ValueKey('po-line-total-$index'),
                    value: line.total,
                    onChanged: onTotal,
                    semanticLabel: t('inventory.purchasing.lineTotal'),
                    invalid: gap == _LineGap.total,
                  ),
                ),
              ),
            ],
          ),
          // Locked: nothing types here. It is the line total ÷ the
          // quantity, recomputed as either changes.
          Tooltip(
            message: t('inventory.purchasing.unitCostLockedHint'),
            child: Semantics(
              readOnly: true,
              label: t(
                'inventory.purchasing.unitCostLocked',
                args: {'unit': unitWord},
              ),
              child: DashedFrame(
                child: Row(
                  spacing: Space.md,
                  children: [
                    Expanded(
                      child: Row(
                        spacing: Space.xs + DashMetrics.hair,
                        children: [
                          DashIcon(
                            'lock',
                            size: IconSize.xs,
                            color: c.textSecondary,
                          ),
                          Flexible(
                            child: MadarClippedText(
                              t(
                                'inventory.purchasing.unitCostLocked',
                                args: {'unit': unitWord},
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: DashType.small.copyWith(
                                color: c.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: DashAnimatedFigure(
                        unitCost != null ? formatUnitCost(f, unitCost) : '—',
                        key: ValueKey('po-line-unit-cost-$index'),
                        style: DashType.monoMedium.copyWith(
                          fontSize: 14,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (priceHint != null)
            Text(
              priceHint!,
              key: ValueKey('po-line-price-hint-$index'),
              style: DashType.small.copyWith(color: c.textSecondary),
            ),
          if (gap case final gap?)
            Semantics(
              liveRegion: true,
              child: Text(
                t(switch (gap) {
                  _LineGap.ingredient =>
                    'inventory.purchasing.lineNeedsIngredient',
                  _LineGap.qty => 'inventory.purchasing.lineNeedsQty',
                  _LineGap.total => 'inventory.purchasing.lineNeedsTotal',
                }),
                key: ValueKey('po-line-gap-$index'),
                style: DashType.small.copyWith(
                  color: DashTone.warning.foreground(c),
                ),
              ),
            ),
          if (last != null && lastPrice != null)
            _LastPriceHint(
              key: ValueKey('po-line-last-price-$index'),
              last: last,
              price: lastPrice,
              unit: lastUnit,
              otherSupplier:
                  otherSupplier && last.source == LastPriceSource.any,
            ),
        ],
      ),
    );
  }
}

/// Where a line's default came from: "Last: EGP 45.00 / kg · 12 Oct 2026",
/// plus "from another supplier" when the chosen one never sold it.
class _LastPriceHint extends ConsumerWidget {
  const _LastPriceHint({
    required this.last,
    required this.price,
    required this.unit,
    required this.otherSupplier,
    super.key,
  });

  final LastPrice last;
  final double price;
  final String unit;
  final bool otherSupplier;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final text = t(
      'inventory.purchasing.lastPrice',
      args: {
        'price': f.fmtMoney(price, maxFractionDigits: 6),
        'unit': poUnitWord(t, unit),
        'date': f.fmtDate(last.receivedAt ?? last.orderedAt),
      },
    );
    return Row(
      spacing: Space.xs + DashMetrics.hair,
      children: [
        DashIcon('history', size: IconSize.xs, color: c.textSecondary),
        Flexible(
          child: MadarClippedText(
            otherSupplier
                ? '$text · ${t('inventory.purchasing.lastPriceOtherSupplier')}'
                : text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
        ),
      ],
    );
  }
}
