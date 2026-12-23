/// The New / Edit price dialog (web `price-line-dialog.tsx`): one supplier's
/// price for one item in one purchase unit, from a minimum quantity, with a
/// lead time, a priority and the dates it holds for.
///
/// The price is typed in EGP per purchase unit and sent as exact piastres
/// (1,500.00 → 150000, up to 8 decimals, never rounded to whole piastres).
/// The unit is the item's unit family or its pack; only a unit the item does
/// not know asks for the units per purchase unit (the server derives it for
/// any other). An edit sends only what changed; a cleared date, lead time or
/// code is sent as null. Supplier and item are fixed once a price exists.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        CreatePriceLineRequest,
        OrgIngredient,
        Supplier,
        SupplierPriceLine,
        UpdatePriceLineRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/archive.dart';
import '../shared/inventory_data.dart';
import '../shared/inventory_lib.dart' show jsNumberString;
import 'purchasing_d2_data.dart';
import 'purchasing_data.dart' show parseInputNumber, poUnitWord;
import 'purchasing_widgets.dart';

/// The unit picker's value for "a unit the item does not list".
const String otherUnitValue = '__other__';

/// Opens the dialog for [orgId]: a new price, or [line] to edit; true once
/// saved (inventory invalidated, toast shown).
Future<bool?> showPriceLineDialog(
  BuildContext context, {
  required String orgId,
  SupplierPriceLine? line,
  String? supplierId,
}) => showDashDialog<bool>(
  context,
  builder: (_) =>
      PriceLineDialog(orgId: orgId, line: line, supplierId: supplierId),
);

class PriceLineDialog extends ConsumerStatefulWidget {
  const PriceLineDialog({
    required this.orgId,
    this.line,
    this.supplierId,
    super.key,
  });

  /// Opened from this supplier's own page: a new price is theirs.
  final String? supplierId;
  final String orgId;
  final SupplierPriceLine? line;

  @override
  ConsumerState<PriceLineDialog> createState() => _PriceLineDialogState();
}

class _PriceLineDialogState extends ConsumerState<PriceLineDialog> {
  /// One `client_ref` per new price across tries (sweep T4).
  final _keys = AttemptKeys();
  late String? _supplierId = widget.supplierId;
  String? _ingredientId;

  /// The unit picked, or [otherUnitValue] while an unlisted one is typed.
  String _unit = '';
  String _otherUnit = '';
  String _unitsPer = '';
  String _minQty = '';
  String _price = '';
  String _lead = '';
  String _priority = '1';
  String _code = '';
  DateTime? _from;
  DateTime? _to;
  bool _active = true;
  bool _busy = false;

  bool get _editing => widget.line != null;
  SupplierPriceLine? get _seed => widget.line;

  @override
  void initState() {
    super.initState();
    final l = widget.line;
    if (l == null) return;
    _supplierId = l.supplierId;
    _ingredientId = l.orgIngredientId;
    _unit = l.purchaseUnit;
    _unitsPer = jsNumberString(l.unitsPerPurchaseUnit);
    _minQty = l.minQty == 0 ? '' : jsNumberString(l.minQty);
    _price = exactPiastresToEgp(l.priceExact);
    _lead = l.leadDays?.toString() ?? '';
    _priority = '${l.priority}';
    _code = l.supplierCode ?? '';
    _from = parseDateOnly(l.validFrom);
    _to = parseDateOnly(l.validTo);
    _active = l.isActive;
  }

  OrgIngredient? _ingredient(List<OrgIngredient> catalog) {
    for (final i in catalog) {
      if (i.id == _ingredientId) return i;
    }
    return null;
  }

  /// The unit as it will be sent.
  String get _unitValue =>
      (_unit == otherUnitValue ? _otherUnit : _unit).trim();

  double get _priceExact => exactPiastres(parseInputNumber(_price));

  bool _valid(OrgIngredient? ing) {
    if (_supplierId == null || ing == null) return false;
    if (_unitValue.isEmpty || !_priceExact.isFinite) return false;
    if (needsUnitsPer(ing, _unitValue) && !(parseInputNumber(_unitsPer) > 0)) {
      return false;
    }
    if (_minQty.trim().isNotEmpty) {
      final m = parseInputNumber(_minQty);
      if (!(m.isFinite && m >= 0)) return false;
    }
    if (_lead.trim().isNotEmpty && parseDays(_lead) == null) return false;
    final p = int.tryParse(_priority.trim());
    if (p == null || p < 1) return false;
    if (_from != null && _to != null && _to!.isBefore(_from!)) return false;
    return true;
  }

  String? _orNull(String v) => v.trim().isEmpty ? null : v.trim();

  Future<void> _submit(OrgIngredient ing) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).purchasing;
    final bus = ref.read(realtimeBusProvider);
    final unit = _unitValue;
    final asksUnitsPer = needsUnitsPer(ing, unit);
    final unitsPer = asksUnitsPer ? parseInputNumber(_unitsPer) : null;
    final minQty = _minQty.trim().isEmpty ? 0.0 : parseInputNumber(_minQty);
    final lead = _lead.trim().isEmpty ? null : parseDays(_lead);
    final priority = int.parse(_priority.trim());
    setState(() => _busy = true);
    try {
      if (_editing) {
        final s = _seed!;
        final price = _priceExact;
        final nulls = <String>{
          if (_from == null && s.validFrom != null) 'valid_from',
          if (_to == null && s.validTo != null) 'valid_to',
          if (lead == null && s.leadDays != null) 'lead_days',
          if (_orNull(_code) == null && s.supplierCode != null) 'supplier_code',
        };
        final fromIso = _from == null ? null : dateOnlyIso(_from!);
        final toIso = _to == null ? null : dateOnlyIso(_to!);
        await api.updatePriceLine(
          id: s.id,
          body: UpdatePriceLineRequest(
            purchaseUnit: unit != s.purchaseUnit ? unit : null,
            unitsPerPurchaseUnit:
                unitsPer != null && unitsPer != s.unitsPerPurchaseUnit
                ? unitsPer
                : null,
            minQty: minQty != s.minQty ? minQty : null,
            priceExact: price != s.priceExact ? price : null,
            validFrom: fromIso != null && fromIso != s.validFrom
                ? fromIso
                : null,
            validTo: toIso != null && toIso != s.validTo ? toIso : null,
            leadDays: lead != null && lead != s.leadDays ? lead : null,
            priority: priority != s.priority ? priority : null,
            supplierCode:
                _orNull(_code) != null && _orNull(_code) != s.supplierCode
                ? _orNull(_code)
                : null,
            isActive: _active != s.isActive ? _active : null,
            explicitNulls: nulls,
          ),
        );
      } else {
        final act = {
          'org': widget.orgId,
          'supplier': _supplierId,
          'item': _ingredientId,
          'unit': unit,
          'unitsPer': unitsPer,
          'min': minQty,
          'price': _priceExact,
          'from': _from?.toIso8601String(),
          'to': _to?.toIso8601String(),
          'lead': lead,
          'priority': priority,
          'code': _orNull(_code),
        };
        await api.createPriceLine(
          orgId: widget.orgId,
          body: CreatePriceLineRequest(
            supplierId: _supplierId!,
            orgIngredientId: ing.id,
            purchaseUnit: unit,
            unitsPerPurchaseUnit: unitsPer,
            minQty: minQty,
            priceExact: _priceExact,
            validFrom: _from == null ? null : dateOnlyIso(_from!),
            validTo: _to == null ? null : dateOnlyIso(_to!),
            leadDays: lead,
            priority: priority,
            supplierCode: _orNull(_code),
            clientRef: _keys.keyFor(act),
          ),
        );
        _keys.settle(act);
      }
      bus.invalidate(inventoryPathFamilies);
      if (!mounted) return;
      DashToast.success(context, t('common.savedChanges'));
      Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      DashToast.error(context, codedErrorText(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final suppliers =
        ref.watch(inventorySuppliersProvider(widget.orgId)).value ?? const [];
    final catalog =
        ref.watch(inventoryCatalogProvider(widget.orgId)).value ?? const [];
    final ing = _ingredient(catalog);
    final units = purchaseUnitsFor(ing);
    // An edited price keeps its own unit even when the item no longer lists it.
    final shownUnits = [
      ...units,
      if (_unit.isNotEmpty && _unit != otherUnitValue && !units.contains(_unit))
        _unit,
    ];
    final asksUnitsPer = needsUnitsPer(ing, _unitValue);
    final now = f.cairoNow();
    final today = DateTime(now.year, now.month, now.day);
    final unitWord = _unitValue.isEmpty
        ? t('inventory.purchasing.purchaseUnit')
        : poUnitWord(t, _unitValue);

    Widget field(String label, Widget child, {String? optional}) =>
        DashFormField<String>(
          label: label,
          optionalText: optional,
          builder: (context, _) => child,
        );

    return DashSurface(
      title: _editing
          ? t('inventory.purchasing.editPriceLine')
          : t('inventory.purchasing.newPriceLine'),
      description: t('inventory.purchasing.priceLists'),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          field(
            t('inventory.purchasing.supplier'),
            DashSelect<String>(
              key: const ValueKey('price-supplier'),
              options: [
                for (final s in _supplierOptions(suppliers))
                  DashOption(value: s.id, label: s.name),
              ],
              value: _supplierId,
              onChanged: (v) => setState(() => _supplierId = v),
              placeholder: t('inventory.purchasing.pickSupplier'),
              semanticLabel: t('inventory.purchasing.supplier'),
              searchable: true,
              searchPlaceholder: t('common.search'),
              emptyText: t('common.noResults'),
              enabled: !_editing,
            ),
          ),
          field(
            t('inventory.purchasing.item'),
            DashSelect<String>(
              key: const ValueKey('price-item'),
              options: [
                for (final i in pickableOrChosen(catalog, [_ingredientId]))
                  DashOption(value: i.id, label: i.name),
              ],
              value: _ingredientId,
              onChanged: (v) => setState(() {
                _ingredientId = v;
                _unit = '';
                _otherUnit = '';
                // The item's own unit is the natural first quote.
                final unit = _ingredient(catalog)?.unit;
                if (unit != null) _unit = unit;
              }),
              placeholder: t('inventory.purchasing.pickIngredient'),
              semanticLabel: t('inventory.purchasing.item'),
              searchable: true,
              searchPlaceholder: t('common.search'),
              emptyText: t('common.noResults'),
              enabled: !_editing,
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Expanded(
                child: field(
                  t('inventory.purchasing.purchaseUnit'),
                  DashSelect<String>(
                    key: const ValueKey('price-unit'),
                    options: [
                      for (final u in shownUnits)
                        DashOption(value: u, label: poUnitWord(t, u)),
                      DashOption(
                        value: otherUnitValue,
                        label: t('inventory.purchasing.otherUnit'),
                      ),
                    ],
                    value: _unit.isEmpty ? null : _unit,
                    onChanged: (v) => setState(() => _unit = v),
                    placeholder: '—',
                    semanticLabel: t('inventory.purchasing.purchaseUnit'),
                    enabled: ing != null,
                  ),
                ),
              ),
              Expanded(
                child: field(
                  t('inventory.purchasing.minQty'),
                  PoNumberInput(
                    key: const ValueKey('price-min-qty'),
                    value: _minQty,
                    onChanged: (v) => setState(() => _minQty = v),
                    semanticLabel: t('inventory.purchasing.minQty'),
                    placeholder: '0',
                  ),
                ),
              ),
            ],
          ),
          if (_unit == otherUnitValue)
            field(
              t('inventory.purchasing.unitName'),
              DashTextInput(
                key: const ValueKey('price-other-unit'),
                value: _otherUnit,
                onChanged: (v) => setState(() => _otherUnit = v),
                semanticLabel: t('inventory.purchasing.unitName'),
              ),
            ),
          if (asksUnitsPer)
            field(
              t('inventory.purchasing.unitsPerPurchaseUnit'),
              PoNumberInput(
                key: const ValueKey('price-units-per'),
                value: _unitsPer,
                onChanged: (v) => setState(() => _unitsPer = v),
                semanticLabel: t('inventory.purchasing.unitsPerPurchaseUnit'),
              ),
            ),
          field(
            t('inventory.purchasing.pricePerUnit', args: {'unit': unitWord}),
            PoNumberInput(
              key: const ValueKey('price-price'),
              value: _price,
              onChanged: (v) => setState(() => _price = v),
              semanticLabel: t('inventory.purchasing.price'),
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Expanded(
                child: field(
                  t('inventory.purchasing.leadDays'),
                  PoNumberInput(
                    key: const ValueKey('price-lead'),
                    value: _lead,
                    onChanged: (v) => setState(() => _lead = v),
                    semanticLabel: t('inventory.purchasing.leadDays'),
                    decimals: false,
                  ),
                  optional: '(${t('common.optional')})',
                ),
              ),
              Expanded(
                child: field(
                  t('inventory.purchasing.priority'),
                  PoNumberInput(
                    key: const ValueKey('price-priority'),
                    value: _priority,
                    onChanged: (v) => setState(() => _priority = v),
                    semanticLabel: t('inventory.purchasing.priority'),
                    decimals: false,
                  ),
                ),
              ),
            ],
          ),
          Text(
            t('inventory.purchasing.priorityHint'),
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Expanded(
                child: field(
                  t('inventory.purchasing.validFrom'),
                  DashDateField(
                    key: const ValueKey('price-valid-from'),
                    value: _from,
                    onChanged: (d) => setState(() => _from = d),
                    onCleared: () => setState(() => _from = null),
                    placeholder: t('inventory.purchasing.validFrom'),
                    semanticLabel: t('inventory.purchasing.validFrom'),
                    today: today,
                  ),
                  optional: '(${t('common.optional')})',
                ),
              ),
              Expanded(
                child: field(
                  t('inventory.purchasing.validTo'),
                  DashDateField(
                    key: const ValueKey('price-valid-to'),
                    value: _to,
                    onChanged: (d) => setState(() => _to = d),
                    onCleared: () => setState(() => _to = null),
                    placeholder: t('inventory.purchasing.validTo'),
                    semanticLabel: t('inventory.purchasing.validTo'),
                    today: today,
                  ),
                  optional: '(${t('common.optional')})',
                ),
              ),
            ],
          ),
          field(
            t('inventory.purchasing.supplierItemCode'),
            DashTextInput(
              key: const ValueKey('price-code'),
              value: _code,
              onChanged: (v) => setState(() => _code = v),
              semanticLabel: t('inventory.purchasing.supplierItemCode'),
              textDirection: TextDirection.ltr,
            ),
            optional: '(${t('common.optional')})',
          ),
          if (_editing)
            Container(
              padding: const EdgeInsets.all(Space.md),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Radii.sm),
                border: Border.all(color: c.hairline),
              ),
              child: DashSwitchField(
                key: const ValueKey('price-active'),
                label: t('inventory.purchasing.supplierActive'),
                value: _active,
                onChanged: (v) => setState(() => _active = v),
              ),
            ),
        ],
      ),
      actions: [
        DashButton(
          label: t('common.cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        DashButton(
          key: const ValueKey('price-save'),
          label: t('common.save'),
          loading: _busy,
          onPressed: _valid(ing) ? () => _submit(ing!) : null,
        ),
      ],
    );
  }

  /// Active suppliers, plus the one an edited price already names.
  List<Supplier> _supplierOptions(List<Supplier> all) => [
    for (final s in all)
      if (s.isActive || s.id == _supplierId) s,
  ];
}
