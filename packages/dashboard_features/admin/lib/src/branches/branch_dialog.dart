/// The branch editor (ADM-BRA-020..038; web `features/branches/branch-dialog.tsx`):
/// a dialog on a wide screen, a full-screen sheet on a phone. Its Type
/// (Branch / Warehouse) hides the till settings, the printer and the tax
/// override for a warehouse.
///
/// What it sends (the web's `submit`):
/// - edit: one `PATCH /branches/{id}` with every field — name, address,
///   phone, timezone, the printer (explicit nulls with no model), the
///   location, the tax overrides (explicit nulls with the override off), the
///   till settings (`old_bill_hours`, `standard_float`, the order flow, and
///   `serve_pick`: the branch's own "Who's serving?" rule, an explicit null
///   for "Same as the business") and `is_active`;
/// - create: `POST /branches` (which takes no till settings), then
///   `PATCH /branches/{newId}` with the till settings (`serve_pick` only when
///   the branch has its own rule: a new branch already follows the
///   business) — and,
///   for a platform admin who switched the override on, the four tax
///   overrides (the create call drops them; see the divergence log). A
///   warehouse is the POST alone, with `kind`; an edit sends `kind` only
///   when the Type changed.
/// A branch the POST made is remembered, so pressing Create again after a
/// failed follow-up PATCH retries the PATCH instead of making a second
/// branch (ADM-BRA-036). The old `pick_teller_at_checkout` is never sent:
/// the server reads it only from older dashboards.
library;

import 'package:collection/collection.dart';
import 'package:dashboard_api/dashboard_api.dart'
    show
        Branch,
        BranchKind,
        CreateBranchRequest,
        Org,
        PrinterBrand,
        ServePick,
        UpdateBranchRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/tax_rate.dart';
import 'branches_data.dart';
import 'serve_pick.dart';

/// Opens the branch dialog: [branch] null = "New Branch" (create, Type
/// [kind]), else "Edit Branch". Resolves true when a branch was created or
/// saved, false when the dialog closed without one.
Future<bool> showBranchDialog(
  BuildContext context, {
  Branch? branch,
  BranchKind kind = BranchKind.branch,
}) async {
  final saved = await showDashDialog<bool>(
    context,
    builder: (_) => BranchDialog(branch: branch, kind: kind),
  );
  return saved ?? false;
}

/// The printer model choices (`printer_brand`; "none" = no printer).
const List<String> branchPrinterModels = ['none', 'star', 'epson'];

// The order flow's late threshold as madar-shared's `madar-flow` defines it
// (`late::{MIN,MAX,DEFAULT}_LATE_AFTER_MINUTES`), the same three numbers the
// web's dialog holds. The server enforces the range; these only say so before
// the round trip. Replace them with the bridge's rule once the dashboard
// bridge carries madar-flow (the first madar-shared tag with it).
const int _orderFlowLateMin = 1;
const int _orderFlowLateMax = 240;
const int _orderFlowLateDefault = 10;

class BranchDialog extends ConsumerStatefulWidget {
  const BranchDialog({this.branch, this.kind = BranchKind.branch, super.key});

  /// The branch being edited; null creates one.
  final Branch? branch;

  /// The Type a new location starts with (`?edit=new-warehouse`).
  final BranchKind kind;

  @override
  ConsumerState<BranchDialog> createState() => _BranchDialogState();
}

class _BranchDialogState extends ConsumerState<BranchDialog> {
  final _form = GlobalKey<FormState>();
  bool _busy = false;

  /// The branch the create call made, when its follow-up PATCH failed.
  Branch? _created;

  /// Changed since it opened: a background refresh no longer re-seeds it.
  bool _edited = false;

  /// The stored branch the fields were seeded from (the latest refresh until
  /// the form is changed).
  late Branch? _branch = widget.branch;

  late BranchKind _kind;
  late String _name;
  late String _phone;
  late String _address;
  late String _timezone;
  late bool _active;
  late String _printer;
  late String _printerIp;
  late double? _printerPort;
  late double? _latitude;
  late double? _longitude;
  late double? _radius;
  late bool _taxOverride;
  late double? _taxRate;
  late bool _taxInclusive;
  late double? _serviceCharge;
  late bool _serviceChargeTaxable;
  late double? _oldBillHours;
  late double? _standardFloat;

  /// "Who's serving?": the branch's own rule (a [ServePick] value), or
  /// [kServePickInherit] to follow the business's.
  late String _servePick;

  /// The order flow (paid, preparing, ready, handed over): the branch's
  /// switch, the receipt's tracking QR under it, and the minutes before a
  /// waiting order shows as late (blank: the default).
  late bool _orderFlow;
  late bool _orderFlowQr;
  late double? _orderFlowLate;

  /// The edited branch left the list; the editor is closing.
  bool _gone = false;

  bool get _editing => widget.branch != null;

  /// A warehouse or a factory: stock only, no till settings.
  bool get _warehouse =>
      _kind == BranchKind.warehouse || _kind == BranchKind.factory_;

  bool get _factoryModule =>
      ref.read(orgModulesProvider).has(OrgModule.factory) ||
      _kind == BranchKind.factory_;

  @override
  void initState() {
    super.initState();
    _seed(_branch);
  }

  /// The web's `form.reset(...)` on open: from the branch, or the defaults.
  void _seed(Branch? b) {
    _kind = b?.kind ?? widget.kind;
    _name = b?.name ?? '';
    _phone = b?.phone ?? '';
    _address = b?.address ?? '';
    // A branch with no zone of its own (`timezone_own` null) follows the
    // business: "Same as the business" (FDASH-U7).
    _timezone = b == null
        ? appTimezone
        : (b.timezoneOwn == null
              ? DashTimezoneSelect.inheritValue
              : b.timezone);
    _active = b?.isActive ?? true;
    final brand = b?.printerBrand?.toJson();
    _printer = branchPrinterModels.contains(brand) ? brand! : 'none';
    _printerIp = b?.printerIp ?? '';
    _printerPort = (b?.printerPort ?? 9100).toDouble();
    _latitude = b?.latitude;
    _longitude = b?.longitude;
    _radius = (b?.geoRadiusMeters ?? 200).toDouble();
    // Any override present means this branch has opted out of the org's
    // policy; the switch reflects that rather than being stored separately.
    _taxOverride =
        b?.taxRate != null ||
        b?.taxInclusive != null ||
        b?.serviceChargeRate != null ||
        b?.serviceChargeTaxable != null;
    _taxRate = fractionToPercent(b?.taxRate);
    _taxInclusive = b?.taxInclusive ?? false;
    _serviceCharge = fractionToPercent(b?.serviceChargeRate);
    _serviceChargeTaxable = b?.serviceChargeTaxable ?? true;
    _taxFromOrg(ref.read(currentOrgProvider).value);
    _oldBillHours = (b?.oldBillHours ?? 3).toDouble();
    final float = b?.standardFloat;
    _standardFloat = float == null ? null : float / 100;
    _servePick = b?.servePick?.value ?? kServePickInherit;
    _orderFlow = b?.orderFlowEnabled ?? false;
    _orderFlowQr = b?.orderFlowReceiptQr ?? false;
    _orderFlowLate = b?.orderFlowLateMinutes?.toDouble();
  }

  /// A change by the person: from here on a refresh leaves the form alone.
  /// The server's override is per field (COALESCE(branch, org) each): the
  /// parts the branch leaves to the business show the business's figures, so
  /// turning the override on, or saving one that is partly set, keeps them
  /// instead of "exclusive, no service charge" (sweep WEB-U9). Never after an
  /// edit, so a late-loading organisation does not overwrite typing.
  void _taxFromOrg(Org? org) {
    if (org == null || _edited) return;
    final b = _branch;
    if (b?.taxRate == null) _taxRate = fractionToPercent(org.taxRate);
    if (b?.taxInclusive == null) _taxInclusive = org.taxInclusive;
    if (b?.serviceChargeRate == null) {
      _serviceCharge = fractionToPercent(org.serviceChargeRate);
    }
    if (b?.serviceChargeTaxable == null) {
      _serviceChargeTaxable = org.serviceChargeTaxable;
    }
  }

  void _set(VoidCallback change) => setState(() {
    _edited = true;
    change();
  });

  bool get _platform => ref.read(currentSessionProvider)?.isPlatform ?? false;

  // ── validation (the web's zod schema, in the kit's words) ──────────────

  String? _required(String v) =>
      v.isEmpty ? ref.read(tProvider)('common.requiredField') : null;

  String _between(num min, num max) {
    final f = context.dashFormats;
    return context.dashStrings.between(f.figure(min), f.figure(max), '');
  }

  String? _hours(double? v) =>
      v == null || v.isNaN || v < 1 || v > 168 || v != v.roundToDouble()
      ? _between(1, 168)
      : null;

  String? _lateMinutes(double? v) =>
      v != null &&
          (v.isNaN ||
              v < _orderFlowLateMin ||
              v > _orderFlowLateMax ||
              v != v.roundToDouble())
      ? _between(_orderFlowLateMin, _orderFlowLateMax)
      : null;

  String? _rate(double? v) => v != null && (v.isNaN || v < 0 || v > kMaxPercent)
      ? _between(0, kMaxPercent)
      : null;

  String? _atLeastZero(double? v) => v != null && (v.isNaN || v < 0)
      ? context.dashStrings.atLeast(context.dashFormats.figure(0), '')
      : null;

  String? _coordinate(double? v, num limit) =>
      v != null && (v.isNaN || v < -limit || v > limit)
      ? _between(-limit, limit)
      : null;

  // ── the payloads ───────────────────────────────────────────────────────

  static double? _num(double? v) => v == null || v.isNaN ? null : v;
  static int? _int(double? v) => _num(v)?.round();

  /// A text box left blank: null on a new branch; on an edit, an empty string
  /// when the branch had a value (the server keeps a null, so only an empty
  /// string clears it; see the divergence log), else null.
  String? _blank(String v, String? stored) {
    if (v.isNotEmpty) return v;
    return _editing && hasText(stored) ? '' : null;
  }

  bool get _hasPrinter => _printer != 'none';

  PrinterBrand? get _printerBrand =>
      _hasPrinter ? PrinterBrand.fromJson(_printer) : null;

  /// The four tax overrides as this save sends them: the form's (platform
  /// admin, switch on), explicit nulls (platform admin, switch off), or the
  /// stored values exactly (anyone else, who never sees the block).
  ({double? rate, bool? inclusive, double? service, bool? serviceTaxable})
  get _tax {
    if (!_platform) {
      final b = _branch;
      return (
        rate: b?.taxRate,
        inclusive: b?.taxInclusive,
        service: b?.serviceChargeRate,
        serviceTaxable: b?.serviceChargeTaxable,
      );
    }
    if (!_taxOverride) {
      return (rate: null, inclusive: null, service: null, serviceTaxable: null);
    }
    return (
      rate: percentToFraction(_num(_taxRate) ?? 0),
      inclusive: _taxInclusive,
      service: percentToFraction(_num(_serviceCharge) ?? 0),
      serviceTaxable: _serviceChargeTaxable,
    );
  }

  /// The branch's own rule as sent; null follows the business.
  ServePick? get _ownServePick =>
      _servePick == kServePickInherit ? null : ServePick.fromJson(_servePick);

  int? get _floatPiastres {
    final v = _num(_standardFloat);
    return v == null ? null : (v * 100).round();
  }

  /// Every field, as the edit's PATCH (and a create's retried PATCH) sends.
  UpdateBranchRequest _fullUpdate() {
    final b = _branch;
    final tax = _tax;
    final body = UpdateBranchRequest(
      name: _name,
      address: _blank(_address, b?.address),
      phone: _blank(_phone, b?.phone),
      // `Branch.timezone` is the EFFECTIVE zone (the business's for a branch
      // that follows it): sent back on every save it pinned the business's
      // zone on such a branch. Only a change is sent: a zone of its own, or
      // an explicit null (below) to follow the business again; absent leaves
      // it as it is (sweep FDASH-U7).
      timezone: _zoneToSend,
      printerBrand: _printerBrand,
      printerIp: _hasPrinter && _printerIp.isNotEmpty ? _printerIp : null,
      printerPort: _hasPrinter ? _int(_printerPort) : null,
      latitude: _num(_latitude),
      longitude: _num(_longitude),
      geoRadiusMeters: _int(_radius),
      taxRate: tax.rate,
      taxInclusive: tax.inclusive,
      serviceChargeRate: tax.service,
      serviceChargeTaxable: tax.serviceTaxable,
      oldBillHours: _int(_oldBillHours),
      standardFloat: _floatPiastres,
      servePick: _ownServePick,
      orderFlowEnabled: _orderFlow,
      orderFlowReceiptQr: _orderFlowQr,
      orderFlowLateMinutes: _int(_orderFlowLate),
      isActive: _editing ? _active : null,
      kind: _kind != (_branch ?? _created)?.kind ? _kind : null,
    );
    return _withNulls(body.toJson(), {
      'address',
      'phone',
      'printer_brand',
      'printer_ip',
      'printer_port',
      'latitude',
      'longitude',
      'geo_radius_meters',
      'tax_rate',
      'tax_inclusive',
      'service_charge_rate',
      'service_charge_taxable',
      'standard_float',
      'order_flow_late_minutes',
      // An explicit null puts the branch back on the business's rule.
      'serve_pick',
      // ... and on the business's zone, when that was just chosen.
      if (_zoneGoesBack) 'timezone',
    });
  }

  /// The zone a save sends: a zone of its own that differs from the stored
  /// one; nothing for "Same as the business" or an untouched zone.
  String? get _zoneToSend {
    if (_timezone == DashTimezoneSelect.inheritValue) return null;
    return _timezone == _branch?.timezoneOwn ? null : _timezone;
  }

  /// "Same as the business" picked on a branch that has a zone of its own:
  /// the save sends `timezone: null`.
  bool get _zoneGoesBack =>
      _timezone == DashTimezoneSelect.inheritValue &&
      _branch?.timezoneOwn != null;

  /// `Same as the business (<zone>)`: the business's zone is the branch's own
  /// effective one when it follows it, else the organisation's when known.
  String _zoneInheritLabel(Translator t) {
    final b = _branch;
    final zone = b != null && b.timezoneOwn == null
        ? b.timezone
        : ref.watch(currentOrgProvider).value?.timezone;
    return zone == null
        ? t('branches.zoneInherit')
        : t('branches.zoneInheritNamed', args: {'zone': zone});
  }

  /// The create's follow-up PATCH: the till settings, and a platform
  /// admin's tax overrides when the switch is on.
  UpdateBranchRequest _tillsUpdate() {
    final tax = _platform && _taxOverride ? _tax : null;
    final body = UpdateBranchRequest(
      oldBillHours: _int(_oldBillHours),
      standardFloat: _floatPiastres,
      // Absent while it follows the business, which a new branch does.
      servePick: _ownServePick,
      orderFlowEnabled: _orderFlow,
      orderFlowReceiptQr: _orderFlowQr,
      orderFlowLateMinutes: _int(_orderFlowLate),
      taxRate: tax?.rate,
      taxInclusive: tax?.inclusive,
      serviceChargeRate: tax?.service,
      serviceChargeTaxable: tax?.serviceTaxable,
    );
    return _withNulls(body.toJson(), {
      'standard_float',
      'order_flow_late_minutes',
    });
  }

  /// [json] as a request that also sends each of [nullable] that is unset
  /// as an explicit null (the web's `null`s).
  static UpdateBranchRequest _withNulls(
    Map<String, Object?> json,
    Set<String> nullable,
  ) {
    final r = UpdateBranchRequest.fromJson(json);
    return UpdateBranchRequest(
      address: r.address,
      geoRadiusMeters: r.geoRadiusMeters,
      isActive: r.isActive,
      kind: r.kind,
      latitude: r.latitude,
      longitude: r.longitude,
      name: r.name,
      oldBillHours: r.oldBillHours,
      orderFlowEnabled: r.orderFlowEnabled,
      orderFlowLateMinutes: r.orderFlowLateMinutes,
      orderFlowReceiptQr: r.orderFlowReceiptQr,
      phone: r.phone,
      printerBrand: r.printerBrand,
      printerIp: r.printerIp,
      printerPort: r.printerPort,
      servePick: r.servePick,
      serviceChargeRate: r.serviceChargeRate,
      serviceChargeTaxable: r.serviceChargeTaxable,
      standardFloat: r.standardFloat,
      taxInclusive: r.taxInclusive,
      taxRate: r.taxRate,
      timezone: r.timezone,
      explicitNulls: {
        for (final k in nullable)
          if (json[k] == null) k,
      },
    );
  }

  CreateBranchRequest _create(String orgId) {
    final body = CreateBranchRequest(
      orgId: orgId,
      name: _name,
      address: _address.isEmpty ? null : _address,
      phone: _phone.isEmpty ? null : _phone,
      // A new branch that follows the business sends no zone.
      timezone: _timezone == DashTimezoneSelect.inheritValue ? null : _timezone,
      printerBrand: _printerBrand,
      printerIp: _hasPrinter && _printerIp.isNotEmpty ? _printerIp : null,
      printerPort: _hasPrinter ? _int(_printerPort) : null,
      latitude: _num(_latitude),
      longitude: _num(_longitude),
      geoRadiusMeters: _int(_radius),
      kind: _kind,
      explicitNulls: const {
        'address',
        'phone',
        'printer_brand',
        'printer_ip',
        'printer_port',
        'latitude',
        'longitude',
        'geo_radius_meters',
      },
    );
    return body;
  }

  Future<void> _submit() async {
    if (_busy) return;
    // A number typed but not settled yet (fields settle on blur) counts, as
    // on the web, where pressing Save blurs the field first.
    FocusManager.instance.primaryFocus?.unfocus();
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || _busy) return;
    if (!(_form.currentState?.validate() ?? false)) return;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).branches;
    final bus = ref.read(realtimeBusProvider);
    final orgId = ref.read(orgIdProvider);
    final b = _branch;
    final warehouse = _warehouse;
    setState(() => _busy = true);
    try {
      if (b != null) {
        await api.patchBranch(id: b.id, body: _fullUpdate());
      } else if (_created case final made?) {
        await api.patchBranch(id: made.id, body: _fullUpdate());
      } else {
        if (orgId == null) return;
        final made = await api.createBranch(body: _create(orgId));
        // The branch exists from here on, whatever the next call does.
        invalidateBranches(bus);
        // A warehouse has no till settings: its create is one call.
        if (!warehouse) {
          _created = made;
          await api.patchBranch(id: made.id, body: _tillsUpdate());
        }
      }
      invalidateBranches(bus);
      if (!mounted) return;
      DashToast.success(
        context,
        t(
          _editing
              ? 'branches.updatedToast'
              : warehouse
              ? 'branches.warehouseCreatedToast'
              : 'branches.createdToast',
        ),
      );
      Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (mounted) DashToast.error(context, branchErrorText(e, t));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── the form ───────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final platform =
        ref.watch(currentSessionProvider.select((s) => s?.isPlatform)) ?? false;
    final zones = ref.watch(branchTimezonesProvider).value ?? const <String>[];
    // Seeded from the cached list: a refresh that lands re-seeds the fields
    // until they are changed, so Save never writes back stale values.
    final fresh = _editing
        ? ref
              .watch(branchesProvider)
              .value
              ?.firstWhereOrNull((b) => b.id == widget.branch!.id)
        : null;
    // A refresh without the branch (deleted elsewhere) closes the editor, as
    // the web's dialog unmounts once `branches.find` comes back empty.
    ref.listen(currentOrgProvider, (_, next) {
      if (next.value != null) setState(() => _taxFromOrg(next.value));
    });
    if (_editing) {
      ref.listen(branchesProvider, (_, next) {
        final list = next.value;
        if (_gone || list == null) return;
        if (list.any((b) => b.id == widget.branch!.id)) return;
        _gone = true;
        Navigator.of(context).pop(false);
      });
    }
    if (fresh != null && !_edited && !identical(fresh, _branch)) {
      _branch = fresh;
      _seed(fresh);
    }
    // One column on a phone (the web's `sm:grid-cols-2`).
    final wide = !DashBreakpoints.isPhone(context);

    Widget pair(Widget a, Widget b) => wide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: Space.md,
            children: [
              Expanded(child: a),
              Expanded(child: b),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.lg,
            children: [a, b],
          );

    Widget box(String icon, String title, List<Widget> children) => Container(
      padding: const EdgeInsets.all(Space.lg),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.control),
        border: Border.all(color: c.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Row(
            spacing: Space.sm,
            children: [
              DashIcon(icon, size: IconSize.xs, color: c.textSecondary),
              Expanded(
                child: Text(
                  title,
                  style: DashType.bodyStrong.copyWith(color: c.textPrimary),
                ),
              ),
            ],
          ),
          ...children,
        ],
      ),
    );

    Widget muted(Widget child) => Container(
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        color: c.muted,
        borderRadius: BorderRadius.circular(Radii.control),
      ),
      child: child,
    );

    final stored = _branch?.kind;
    final type = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.sm,
      children: [
        DashFormField<BranchKind>(
          label: t('branches.kind'),
          value: _kind,
          builder: (context, _) => Align(
            alignment: AlignmentDirectional.centerStart,
            child: DashSegmentedControl<BranchKind>(
              key: const ValueKey('branch-kind'),
              semanticLabel: t('branches.kind'),
              value: _kind,
              options: [
                DashOption(
                  value: BranchKind.branch,
                  label: t('branches.kindBranch'),
                  icon: 'store',
                ),
                DashOption(
                  value: BranchKind.warehouse,
                  label: t('branches.kindWarehouse'),
                  icon: 'warehouse',
                ),
                // Offered only when the org has the factory module.
                if (_factoryModule)
                  DashOption(
                    value: BranchKind.factory_,
                    label: t('branches.kindFactory', defaultValue: 'Factory'),
                    icon: 'factory',
                  ),
              ],
              onChanged: (v) => _set(() => _kind = v),
            ),
          ),
        ),
        Text(
          t(
            _warehouse
                ? 'branches.kindWarehouseHint'
                : 'branches.kindBranchHint',
          ),
          style: DashType.small.copyWith(color: c.textSecondary),
        ),
        if (stored != null && stored != _kind)
          Text(
            t(
              _warehouse ? 'branches.toWarehouseHint' : 'branches.toBranchHint',
            ),
            style: DashType.small.copyWith(
              color: DashTone.warning.foreground(c),
            ),
          ),
      ],
    );
    final name = DashTextField(
      key: const ValueKey('branch-name'),
      label: t(_warehouse ? 'branches.warehouseName' : 'branches.branchName'),
      value: _name,
      onChanged: (v) => _set(() => _name = v),
      validator: _required,
      onSubmitted: (_) => _submit(),
    );
    final phone = DashTextField(
      key: const ValueKey('branch-phone'),
      label: t('branches.phone'),
      value: _phone,
      keyboardType: TextInputType.phone,
      textDirection: TextDirection.ltr,
      onChanged: (v) => _set(() => _phone = v),
      onSubmitted: (_) => _submit(),
    );
    final timezone = DashTimezoneSelect(
      key: const ValueKey('branch-timezone'),
      label: t('branches.timezone'),
      zones: zones,
      value: _timezone,
      inheritLabel: _zoneInheritLabel(t),
      onChanged: (v) => _set(() => _timezone = v),
    );
    final hours = DashNumberField(
      key: const ValueKey('branch-old-bill-hours'),
      label: t('branches.oldBillHours'),
      value: _oldBillHours,
      min: 1,
      max: 168,
      decimals: 0,
      onChanged: (v) => _set(() => _oldBillHours = v),
      validator: _hours,
      onSubmitted: (_) => _submit(),
    );
    final float = DashNumberField(
      key: const ValueKey('branch-standard-float'),
      label: t('branches.standardFloat'),
      value: _standardFloat,
      step: 0.01,
      decimals: 2,
      allowEmpty: true,
      onChanged: (v) => _set(() => _standardFloat = v),
      validator: _atLeastZero,
      onSubmitted: (_) => _submit(),
    );
    // Dawam's sentence only where Dawam's own pages show (`ModuleGate`): the
    // plan has the feature (or an add-on does) and the module is switched on.
    final dawamOn =
        planHasFeature(ref.watch(planFeaturesProvider), 'dawam') &&
        ref.watch(orgModulesProvider).has(OrgModule.dawam);
    // "Who's serving?": the branch's own rule or the business's, named when
    // it is known (the org when this person may read it, else what a branch
    // that follows it resolves to). The hint is what the rule that applies
    // does; At handover with the order flow off asks at Charge, said in
    // amber; Dawam's sentence whenever anyone is asked.
    final businessRule = businessServePick(
      ref.watch(currentOrgProvider).value,
      _branch,
    );
    final ownRule = _ownServePick;
    final effectiveRule = ownRule ?? businessRule;
    final servePickHint = [
      if (effectiveRule != null)
        servePickHintText(t, effectiveRule)
      else
        t('servePick.inheritUnknownHint'),
      if (dawamOn && effectiveRule != null && effectiveRule != ServePick.off)
        t('servePick.dawam'),
    ].join(' ');
    final servePick = muted(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          DashSelectField<String>(
            key: const ValueKey('branch-serve-pick'),
            label: t('servePick.title'),
            value: _servePick,
            description: servePickHint,
            options: [
              DashOption(
                value: kServePickInherit,
                label: businessRule == null
                    ? t('servePick.inheritPlain')
                    : t(
                        'servePick.inherit',
                        args: {'rule': servePickLabel(t, businessRule)},
                      ),
              ),
              for (final v in ServePick.values)
                DashOption(value: v.value, label: servePickLabel(t, v)),
            ],
            onChanged: (v) => _set(() => _servePick = v),
          ),
          if (effectiveRule == ServePick.atHandover && !_orderFlow)
            Text(
              t('servePick.flowOff'),
              key: const ValueKey('branch-serve-pick-flow-off'),
              style: DashType.small.copyWith(
                color: DashTone.warning.foreground(c),
              ),
            ),
        ],
      ),
    );
    // The order flow: its switch, then (only while it is on) the receipt's
    // tracking QR and the late threshold.
    final orderFlow = muted(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          DashSwitchField(
            key: const ValueKey('branch-order-flow'),
            label: t('branches.orderFlow'),
            description: t('branches.orderFlowHint'),
            value: _orderFlow,
            onChanged: (v) => _set(() => _orderFlow = v),
          ),
          if (_orderFlow) ...[
            DashSwitchField(
              key: const ValueKey('branch-order-flow-qr'),
              label: t('branches.orderFlowQr'),
              description: t('branches.orderFlowQrHint'),
              value: _orderFlowQr,
              onChanged: (v) => _set(() => _orderFlowQr = v),
            ),
            DashNumberField(
              key: const ValueKey('branch-order-flow-late'),
              label: t('branches.orderFlowLate'),
              description: t(
                'branches.orderFlowLateHint',
                args: {'minutes': _orderFlowLateDefault},
              ),
              value: _orderFlowLate,
              min: _orderFlowLateMin.toDouble(),
              max: _orderFlowLateMax.toDouble(),
              decimals: 0,
              allowEmpty: true,
              onChanged: (v) => _set(() => _orderFlowLate = v),
              validator: _lateMinutes,
              onSubmitted: (_) => _submit(),
            ),
          ],
        ],
      ),
    );
    final address = DashTextField(
      key: const ValueKey('branch-address'),
      label: t('branches.address'),
      value: _address,
      onChanged: (v) => _set(() => _address = v),
      onSubmitted: (_) => _submit(),
    );

    final printer = box('printer', t('branches.printerConfig'), [
      DashSelectField<String>(
        key: const ValueKey('branch-printer-model'),
        label: t('branches.printerBrand'),
        value: _printer,
        options: [
          for (final m in branchPrinterModels)
            DashOption(value: m, label: t('branches.brands.$m')),
        ],
        onChanged: (v) => _set(() => _printer = v),
      ),
      if (_hasPrinter)
        pair(
          DashTextField(
            key: const ValueKey('branch-printer-ip'),
            label: t('branches.printerIp'),
            value: _printerIp,
            placeholder: '192.168.1.100',
            mono: true,
            textDirection: TextDirection.ltr,
            onChanged: (v) => _set(() => _printerIp = v),
            onSubmitted: (_) => _submit(),
          ),
          // A port is an address, not an amount: digits as typed, never
          // grouped ("9100", not "9,100").
          DashTextField(
            key: const ValueKey('branch-printer-port'),
            label: t('branches.printerPort'),
            value: _printerPort?.round().toString() ?? '',
            mono: true,
            keyboardType: TextInputType.number,
            textDirection: TextDirection.ltr,
            inputFormatters: [
              dashLatinDigits,
              FilteringTextInputFormatter.digitsOnly,
            ],
            onChanged: (v) => _set(() => _printerPort = double.tryParse(v)),
            onSubmitted: (_) => _submit(),
          ),
        ),
    ]);

    final latitude = DashNumberField(
      key: const ValueKey('branch-latitude'),
      label: t('branches.latitude'),
      value: _latitude,
      min: -90,
      max: 90,
      decimals: 7,
      allowEmpty: true,
      onChanged: (v) => _set(() => _latitude = v),
      validator: (v) => _coordinate(v, 90),
      onSubmitted: (_) => _submit(),
    );
    final longitude = DashNumberField(
      key: const ValueKey('branch-longitude'),
      label: t('branches.longitude'),
      value: _longitude,
      min: -180,
      max: 180,
      decimals: 7,
      allowEmpty: true,
      onChanged: (v) => _set(() => _longitude = v),
      validator: (v) => _coordinate(v, 180),
      onSubmitted: (_) => _submit(),
    );
    final radius = DashNumberField(
      key: const ValueKey('branch-radius'),
      label: t('branches.geoRadius'),
      value: _radius,
      decimals: 0,
      // Required: a blank radius would send null, which the server's
      // COALESCE keeps as the old value (ADM-BRA-037).
      onChanged: (v) => _set(() => _radius = v),
      validator: _atLeastZero,
      onSubmitted: (_) => _submit(),
    );
    final location = box('map-pin', t('branches.location'), [
      Text(
        t('branches.geoHint'),
        style: DashType.small.copyWith(color: c.textSecondary),
      ),
      if (wide)
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: Space.md,
          children: [
            Expanded(child: latitude),
            Expanded(child: longitude),
            Expanded(child: radius),
          ],
        )
      else
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.lg,
          children: [latitude, longitude, radius],
        ),
    ]);

    final tax = platform && !_warehouse
        ? [
            muted(
              DashSwitchField(
                key: const ValueKey('branch-tax-override'),
                label: t('branches.taxOverride'),
                description: t('branches.taxOverrideHint'),
                value: _taxOverride,
                onChanged: (v) => _set(() => _taxOverride = v),
              ),
            ),
            if (_taxOverride)
              Container(
                padding: const EdgeInsets.all(Space.md),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(Radii.control),
                  border: Border.all(color: c.hairline),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Space.lg,
                  children: [
                    pair(
                      DashNumberField(
                        key: const ValueKey('branch-tax-rate'),
                        label: t('orgs.taxRate'),
                        value: _taxRate,
                        max: kMaxPercent,
                        step: 0.1,
                        decimals: 4,
                        allowEmpty: true,
                        onChanged: (v) => _set(() => _taxRate = v),
                        validator: _rate,
                        onSubmitted: (_) => _submit(),
                      ),
                      DashNumberField(
                        key: const ValueKey('branch-service-charge'),
                        label: t('orgs.serviceCharge'),
                        value: _serviceCharge,
                        max: kMaxPercent,
                        step: 0.1,
                        decimals: 4,
                        allowEmpty: true,
                        onChanged: (v) => _set(() => _serviceCharge = v),
                        validator: _rate,
                        onSubmitted: (_) => _submit(),
                      ),
                    ),
                    DashSwitchField(
                      key: const ValueKey('branch-tax-inclusive'),
                      label: t('orgs.taxInclusive'),
                      value: _taxInclusive,
                      onChanged: (v) => _set(() => _taxInclusive = v),
                    ),
                    DashSwitchField(
                      key: const ValueKey('branch-service-taxable'),
                      label: t('orgs.serviceChargeTaxable'),
                      value: _serviceChargeTaxable,
                      onChanged: (v) => _set(() => _serviceChargeTaxable = v),
                    ),
                  ],
                ),
              ),
          ]
        : const <Widget>[];

    final active = _editing
        ? muted(
            DashSwitchField(
              key: const ValueKey('branch-active'),
              label: t('common.active'),
              description: t('branches.activeHint'),
              value: _active,
              onChanged: (v) => _set(() => _active = v),
            ),
          )
        : null;

    return DashSurface(
      title: t(switch ((_editing, _warehouse)) {
        (true, true) => 'branches.editWarehouseTitle',
        (true, false) => 'branches.editTitle',
        (false, true) => 'branches.newWarehouseTitle',
        (false, false) => 'branches.newTitle',
      }),
      description: t('branches.subtitle'),
      body: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.lg,
          children: [
            type,
            name,
            pair(phone, timezone),
            if (!_warehouse) pair(hours, float),
            if (!_warehouse) servePick,
            if (!_warehouse) orderFlow,
            address,
            if (!_warehouse) printer,
            location,
            ...tax,
            ?active,
          ],
        ),
      ),
      actions: [
        DashButton(
          label: t('common.cancel'),
          variant: DashButtonVariant.outline,
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
        ),
        DashButton(
          key: const ValueKey('branch-submit'),
          label: t(_editing ? 'common.save' : 'common.create'),
          loading: _busy,
          onPressed: _submit,
        ),
      ],
    );
  }
}
