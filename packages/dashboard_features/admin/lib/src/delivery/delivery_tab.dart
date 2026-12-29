/// A branch's Delivery tab (the web's `delivery-tab.tsx`): how customers can
/// get an order, when and for how much, and whether the till takes phone
/// orders (one Save); and the delivery zones.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show BranchDeliverySettings, Discount;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/field_pair.dart';
import '../shared/form_draft.dart';
import '../shared/org_errors.dart';
import 'delivery_data.dart';
import 'zones_section.dart';

class DeliveryTab extends ConsumerWidget {
  const DeliveryTab({required this.branchId, super.key});
  final String branchId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final q = ref.watch(deliverySettingsProvider(branchId));
    final settings = q.value;
    if (settings != null) {
      return _DeliveryForm(branchId: branchId, settings: settings);
    }
    if (q.hasError) {
      return DashErrorState(
        title: t('delivery.settingsLoadFailed'),
        message: orgErrorWords(q.error, t),
        retrying: q.isLoading,
        onRetry: () => ref.invalidate(deliverySettingsProvider(branchId)),
      );
    }
    return Semantics(
      label: t('common.loading'),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          DashSkeleton(height: 320, radius: Radii.card),
          DashSkeleton(height: 160, radius: Radii.card),
        ],
      ),
    );
  }
}

class _DeliveryForm extends ConsumerStatefulWidget {
  const _DeliveryForm({required this.branchId, required this.settings});
  final String branchId;
  final BranchDeliverySettings settings;

  @override
  ConsumerState<_DeliveryForm> createState() => _DeliveryFormState();
}

class _DeliveryFormState extends ConsumerState<_DeliveryForm> {
  final _form = GlobalKey<FormState>();
  late final FormDraft _d = FormDraft(deliveryOf(widget.settings));
  bool _busy = false;
  String? _failed;

  /// Numbers as typed, kept until they read as one: the draft holds whole
  /// piastres, metres and minutes.
  final Set<String> _unreadable = {};

  @override
  void didUpdateWidget(_DeliveryForm old) {
    super.didUpdateWidget(old);
    if (old.settings != widget.settings) _d.follow(deliveryOf(widget.settings));
  }

  void _set(String field, Object? v) => setState(() {
    _d.set(field, v);
    _failed = null;
  });

  void _number(String field, double? v, num scale) {
    final bad = v != null && v.isNaN;
    bad ? _unreadable.add(field) : _unreadable.remove(field);
    _set(field, v == null || bad ? null : (v * scale).round());
  }

  Future<void> _save() async {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || (!_d.dirty && _unreadable.isEmpty)) return;
    final t = ref.read(tProvider);
    // Checked whole: a wrong value in a channel switched off would be refused
    // too, and its field isn't on the page to say so.
    if (!_form.currentState!.validate() || _unreadable.isNotEmpty) {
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
          .delivery
          .putBranchSettings(body: deliveryInput(_d, widget.settings));
      invalidateBranchSettings(bus);
      if (!mounted) return;
      _d.saved(sent);
      DashToast.success(context, t('common.saved'));
    } on Object catch (e) {
      _failed = orgErrorWords(e, t);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.deliverySettingsEdit)),
    );
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.xl,
        children: [
          DashFormSection(
            title: t('delivery.waysTitle'),
            hint: t(canEdit ? 'delivery.waysHint' : 'branches.readOnly'),
            children: [
              for (final (i, ch) in DeliveryChannel.values.indexed) ...[
                if (i > 0) Divider(height: 1, thickness: 1, color: c.hairline),
                _channel(t, ch, canEdit),
              ],
            ],
          ),
          DashFormSection(
            title: t('delivery.phoneTitle'),
            children: [
              _toggle(
                'phone_orders_enabled',
                t('delivery.phoneOrders'),
                t('delivery.phoneOrdersHint'),
                canEdit,
              ),
            ],
          ),
          DashFormSection(
            title: t('delivery.everyOrder'),
            children: [
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 240),
                  child: DashNumberField(
                    key: const ValueKey('dlv-prep'),
                    label: t('delivery.prepTime'),
                    description: t('delivery.prepTimeHint'),
                    suffix: t('branches.minutes'),
                    decimals: 0,
                    enabled: canEdit,
                    value: _shown('prep_time_minutes', 1),
                    validator: (_) =>
                        _numberProblem('prep_time_minutes', 'errPrepNonNeg'),
                    onChanged: (v) => _number('prep_time_minutes', v, 1),
                    onSubmitted: (_) => _save(),
                  ),
                ),
              ),
              _toggle(
                'otp_required',
                t('delivery.otpRequired'),
                t('delivery.otpRequiredHint'),
                canEdit,
              ),
            ],
          ),
          // A zone is a record of its own, saved in its own dialog.
          ZonesSection(
            branchId: widget.branchId,
            outsideOn: _d.get<bool>('outside_enabled'),
            phoneOn: _d.get<bool>('phone_orders_enabled'),
          ),
          DashSaveBar(
            dirty: _d.dirty || _unreadable.isNotEmpty,
            busy: _busy,
            error: _failed,
            onSave: _save,
            onDiscard: () => setState(() {
              _d.discard();
              _unreadable.clear();
              _failed = null;
              _form.currentState?.reset();
            }),
          ),
        ],
      ),
    );
  }

  double? _shown(String field, num scale) {
    if (_unreadable.contains(field)) return double.nan;
    final v = _d.get<int?>(field);
    return v == null ? null : v / scale;
  }

  /// Empty needs a value, unreadable or below zero says so ([key] of
  /// `delivery.*`).
  String? _numberProblem(
    String field,
    String key, {
    bool empty = false,
    bool aboveZero = false,
  }) {
    final t = ref.read(tProvider);
    if (_unreadable.contains(field)) return t('delivery.$key');
    final v = _d.get<int?>(field);
    if (v == null) return empty ? null : t('common.requiredField');
    return v < 0 || (aboveZero && v == 0) ? t('delivery.$key') : null;
  }

  Widget _toggle(String field, String label, String hint, bool canEdit) =>
      DashSwitchField(
        key: ValueKey('dlv-$field'),
        label: label,
        description: hint,
        value: _d.get<bool>(field),
        enabled: canEdit,
        onChanged: (v) => _set(field, v),
      );

  Widget _channel(Translator t, DeliveryChannel ch, bool canEdit) {
    final w = ch.name;
    final name = t(ch.labelKey);
    final on = _d.get<bool>('${w}_enabled');
    final top = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.md,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: Space.md),
          child: DashIcon(ch.icon, color: context.madarColors.textSecondary),
        ),
        Expanded(child: _toggle('${w}_enabled', name, t(ch.hintKey), canEdit)),
      ],
    );
    if (!on) return top;

    Widget time(String end, String label) => DashTimeFormField(
      key: ValueKey('dlv-${w}_${end}_time'),
      label: label,
      value: _d.get<String?>('${w}_${end}_time'),
      clearable: true,
      enabled: canEdit,
      onChanged: (v) => _set('${w}_${end}_time', timeFromField(v)),
    );
    final price = ch.hasFee
        ? DashMoneyField(
            key: ValueKey('dlv-${w}_fee'),
            label: t('delivery.fee'),
            value: _d.get<int?>('${w}_fee'),
            stepMajor: 5,
            allowEmpty: true,
            enabled: canEdit,
            validator: (_) => _numberProblem('${w}_fee', 'errFeeNonNeg'),
            onChanged: (v) => _set('${w}_fee', v),
            onSubmitted: (_) => _save(),
          )
        // Stored in metres; zones and people speak kilometres.
        : DashNumberField(
            key: const ValueKey('dlv-distance'),
            label: t('delivery.maxRoadDistance'),
            value: _shown('max_road_distance_meters', 1000),
            decimals: 3,
            suffix: t('delivery.kmUnit'),
            allowEmpty: true,
            enabled: canEdit,
            validator: (_) => _numberProblem(
              'max_road_distance_meters',
              'errDistancePositive',
              empty: true,
              aboveZero: true,
            ),
            onChanged: (v) => _number('max_road_distance_meters', v, 1000),
            onSubmitted: (_) => _save(),
          );
    final wide = MediaQuery.sizeOf(context).width >= DashBreakpoints.sm;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        top,
        Semantics(
          container: true,
          explicitChildNodes: true,
          label: name,
          child: Padding(
            padding: EdgeInsetsDirectional.only(
              start: wide ? IconSize.sm + Space.md : 0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.lg,
              children: [
                FieldPair([
                  time('open', t('delivery.openTime')),
                  time('close', t('delivery.closeTime')),
                ]),
                FieldPair([price, _discount(t, w, canEdit)]),
                if (ch == DeliveryChannel.in_mall)
                  _toggle(
                    'in_mall_require_location',
                    t('delivery.inMallRequireLocation'),
                    t('delivery.inMallRequireLocationHint'),
                    canEdit,
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _discount(Translator t, String w, bool canEdit) {
    final orgId = ref.watch(orgIdProvider);
    final lang = ref.watch(localeProvider);
    final fmt = ref.watch(formatProvider);
    final all = orgId == null
        ? const <Discount>[]
        : ref.watch(deliveryDiscountsProvider(orgId)).value ??
              const <Discount>[];
    final value = _d.get<String?>('${w}_discount_id');
    return DashSelectField<String?>(
      key: ValueKey('dlv-${w}_discount'),
      label: t('delivery.channelDiscount'),
      value: value,
      enabled: canEdit,
      description: value == null ? null : t('delivery.channelDiscountHint'),
      options: [
        DashOption(value: null, label: t('delivery.noDiscount')),
        for (final d in all)
          DashOption(value: d.id, label: discountLabel(d, lang, fmt)),
      ],
      onChanged: (v) => _set('${w}_discount_id', v),
    );
  }
}
