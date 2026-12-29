/// A branch's Details tab (the web's `details-tab.tsx`): what it is, where it
/// is, and for Madar its tax; one Save for all of it.
library;

import 'package:dashboard_api/dashboard_api.dart' show Branch, BranchKind;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/field_pair.dart';
import '../shared/form_draft.dart';
import '../shared/linked_text.dart';
import '../shared/tax_rate.dart';
import 'branch_details.dart';
import 'branch_kind.dart';
import 'branches_data.dart';

class BranchDetailsTab extends ConsumerStatefulWidget {
  const BranchDetailsTab({required this.branch, super.key});
  final Branch branch;

  @override
  ConsumerState<BranchDetailsTab> createState() => _BranchDetailsTabState();
}

class _BranchDetailsTabState extends ConsumerState<BranchDetailsTab> {
  final _form = GlobalKey<FormState>();
  late final FormDraft _d = FormDraft(
    branchDetailsOf(widget.branch, ref.read(currentOrgProvider).value),
  );
  bool _busy = false;
  String? _failed;

  @override
  void didUpdateWidget(BranchDetailsTab old) {
    super.didUpdateWidget(old);
    if (old.branch != widget.branch) _follow();
  }

  void _follow() => _d.follow(
    branchDetailsOf(widget.branch, ref.read(currentOrgProvider).value),
  );

  void _set(String field, Object? v) => setState(() {
    _d.set(field, v);
    _failed = null;
  });

  Future<void> _save({required bool withTax}) async {
    if (_busy || !_d.dirty) return;
    // A number settles when its box is left.
    FocusManager.instance.primaryFocus?.unfocus();
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final t = ref.read(tProvider);
    if (!_form.currentState!.validate()) {
      setState(() => _failed = t('branches.fixFields'));
      return;
    }
    final bus = ref.read(realtimeBusProvider);
    final sent = _d.sent;
    setState(() {
      _busy = true;
      _failed = null;
    });
    try {
      await ref
          .read(apiProvider)
          .branches
          .patchBranch(
            id: widget.branch.id,
            body: branchPatch(_d, widget.branch, withTax: withTax),
          );
      invalidateBranches(bus);
      if (!mounted) return;
      _d.saved(sent);
      DashToast.success(context, t('common.saved'));
    } on Object catch (e) {
      _failed = branchErrorText(e, t);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _range(double? v, num min, num max, {bool required = false}) {
    if (v == null) {
      return required ? ref.read(tProvider)('common.requiredField') : null;
    }
    if (!v.isNaN && v >= min && v <= max) return null;
    final f = context.dashFormats;
    return context.dashStrings.between(f.figure(min), f.figure(max), '');
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final b = widget.branch;
    // The business's tax may land after the branch.
    ref.listen(currentOrgProvider, (_, next) {
      if (next.hasValue) setState(_follow);
    });
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.branchesEdit)),
    );
    final platform = ref.watch(authzProvider.select((a) => a.platform));
    final modules = ref.watch(orgModulesProvider);
    final org = ref.watch(currentOrgProvider).value;
    final zones = ref.watch(branchTimezonesProvider).value ?? const <String>[];
    final kind = _d.get<BranchKind>('kind');
    final sells = kind == BranchKind.branch;
    // Without the business's own figures a partly set branch would be sent 0% tax.
    final withTax = platform && sells && org != null;
    final businessZone = b.timezoneOwn == null ? b.timezone : org?.timezone;

    Widget number(
      String field,
      String label, {
      required String? Function(double?) check,
      double min = 0,
      double? max,
      int? decimals,
      String? suffix,
      bool allowEmpty = true,
    }) => DashNumberField(
      key: ValueKey('branch-$field'),
      label: label,
      value: _d.get<double?>(field),
      min: min,
      max: max,
      decimals: decimals,
      suffix: suffix,
      allowEmpty: allowEmpty,
      enabled: canEdit,
      validator: (_) => check(_d.get<double?>(field)),
      onChanged: (v) => _set(field, v),
      onSubmitted: (_) => _save(withTax: withTax),
    );
    Widget toggle(String field, String label, [String? hint]) =>
        DashSwitchField(
          key: ValueKey('branch-$field'),
          label: label,
          description: hint,
          value: _d.get<bool>(field),
          enabled: canEdit,
          onChanged: (v) => _set(field, v),
        );

    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.xl,
        children: [
          DashFormSection(
            title: t('branches.aboutTitle'),
            hint: canEdit ? null : t('branches.readOnly'),
            children: [
              DashTextField(
                key: const ValueKey('branch-name'),
                label: t('common.name'),
                value: _d.get('name'),
                enabled: canEdit,
                validator: (v) =>
                    v.trim().isEmpty ? t('common.requiredField') : null,
                onChanged: (v) => _set('name', v),
                onSubmitted: (_) => _save(withTax: withTax),
              ),
              FieldPair([
                DashTextField(
                  key: const ValueKey('branch-phone'),
                  label: t('branches.phone'),
                  value: _d.get('phone'),
                  enabled: canEdit,
                  keyboardType: TextInputType.phone,
                  textDirection: TextDirection.ltr,
                  // A number saved before this was checked never blocks a
                  // save of something else.
                  validator: (v) =>
                      v.trim() == b.phone?.trim() || isBranchPhone(v)
                      ? null
                      : t('dawam.badPhone'),
                  onChanged: (v) => _set('phone', v),
                  onSubmitted: (_) => _save(withTax: withTax),
                ),
                DashTimezoneSelect(
                  key: const ValueKey('branch-timezone'),
                  label: t('branches.timezone'),
                  zones: zones,
                  value: _d.get('timezone'),
                  enabled: canEdit,
                  inheritLabel: businessZone == null
                      ? t('branches.zoneInherit')
                      : t(
                          'branches.zoneInheritNamed',
                          args: {'zone': businessZone},
                        ),
                  onChanged: (v) => _set('timezone', v),
                ),
              ]),
              DashSelectField<BranchKind>(
                key: const ValueKey('branch-kind'),
                label: t('branches.kind'),
                value: kind,
                enabled: canEdit,
                options: branchKindOptions(t, modules, b.kind),
                description: kind == (b.kind)
                    ? branchKindHint(t, kind)
                    : sells
                    ? t('branches.toBranchHint')
                    : t('branches.toWarehouseHint'),
                onChanged: (v) => _set('kind', v),
              ),
              toggle('is_active', t('common.active'), t('branches.activeHint')),
            ],
          ),
          DashFormSection(
            title: t('branches.location'),
            hint: t('branches.geoHint'),
            children: [
              DashTextField(
                key: const ValueKey('branch-address'),
                label: t('branches.address'),
                value: _d.get('address'),
                enabled: canEdit,
                onChanged: (v) => _set('address', v),
                onSubmitted: (_) => _save(withTax: withTax),
              ),
              FieldPair([
                number(
                  'latitude',
                  t('branches.latitude'),
                  min: -90,
                  max: 90,
                  decimals: 7,
                  check: (v) => _range(v, -90, 90),
                ),
                number(
                  'longitude',
                  t('branches.longitude'),
                  min: -180,
                  max: 180,
                  decimals: 7,
                  check: (v) => _range(v, -180, 180),
                ),
                number(
                  'geo_radius_meters',
                  t('branches.geoRadius'),
                  suffix: t('branches.metres'),
                  allowEmpty: false,
                  // The server never clears a radius: an empty one is refused.
                  check: (v) => v == null
                      ? t('common.requiredField')
                      : v.isNaN || v < 0
                      ? context.dashStrings.atLeast(
                          context.dashFormats.figure(0),
                          '',
                        )
                      : null,
                ),
              ]),
            ],
          ),
          if (sells && modules.has(OrgModule.pos))
            DashFormSection(
              title: t('branches.tillsTitle'),
              children: [
                LinkedText(t('branches.tillRules'), to: '/settings/till-rules'),
              ],
            ),
          // Tax is a legal fact, not the shop's to choose: Madar only. Off,
          // the branch follows its organisation.
          if (withTax)
            DashFormSection(
              title: t('branches.taxTitle'),
              children: [
                toggle(
                  'tax_override',
                  t('branches.taxOverride'),
                  t('branches.taxOverrideHint'),
                ),
                if (_d.get<bool>('tax_override')) ...[
                  FieldPair([
                    for (final (field, label) in [
                      ('tax_rate', t('orgs.taxRate')),
                      ('service_charge_rate', t('orgs.serviceCharge')),
                    ])
                      number(
                        field,
                        label,
                        max: kMaxPercent,
                        decimals: 2,
                        suffix: '%',
                        allowEmpty: false,
                        check: (v) => _range(v, 0, kMaxPercent, required: true),
                      ),
                  ]),
                  toggle('tax_inclusive', t('orgs.taxInclusive')),
                  toggle(
                    'service_charge_taxable',
                    t('orgs.serviceChargeTaxable'),
                  ),
                ],
              ],
            ),
          DashSaveBar(
            dirty: _d.dirty,
            busy: _busy,
            error: _failed,
            onSave: () => _save(withTax: withTax),
            onDiscard: () => setState(() {
              _d.discard();
              _failed = null;
              _form.currentState?.reset();
            }),
          ),
        ],
      ),
    );
  }
}
