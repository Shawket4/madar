/// A delivery order taken by phone: the cart as it stands, plus who it is for
/// and where, as the customer says it. No map point; the zone the teller picks
/// sets the fee, and the rider gets the written address and the number.
///
/// The server prices it and gives it its number, so saving needs a connection;
/// the cart is emptied only once the server has the order.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_order/src/order_providers.dart';
import 'package:feature_order/src/words.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Online ordering is on the plan and this person may take phone orders.
bool mayTakePhoneOrders(WidgetRef ref) =>
    ref.watch(entitlementsProvider).has(PlanFeature.online) &&
    ref.bridge.can(cap: Cap.deliveryOrdersCreate);

/// One open phone order form.
@immutable
class PhoneOrderState {
  const PhoneOrderState({
    this.zones,
    this.zoneId,
    this.hint = 'cash',
    this.quote,
    this.saving = false,
    this.error,
  });

  /// Null until they are read.
  final List<PhoneZoneView>? zones;
  final String? zoneId;

  /// "cash" | "card".
  final String hint;

  /// The server's price to the picked zone; null while it is asked.
  final PhoneQuoteView? quote;
  final bool saving;
  final UiText? error;

  PhoneOrderState _with({
    List<PhoneZoneView>? zones,
    String? zoneId,
    String? hint,
    PhoneQuoteView? Function()? quote,
    bool? saving,
    UiText? Function()? error,
  }) => PhoneOrderState(
    zones: zones ?? this.zones,
    zoneId: zoneId ?? this.zoneId,
    hint: hint ?? this.hint,
    quote: quote == null ? this.quote : quote(),
    saving: saving ?? this.saving,
    error: error == null ? this.error : error(),
  );
}

class PhoneOrderNotifier extends Notifier<PhoneOrderState> {
  PhoneOrderNotifier(this.tableId);

  /// The cart being sent (null = takeaway).
  final String? tableId;

  MadarBridge get _bridge => ref.read(bridgeProvider);

  /// One per form: a save sent twice is one order.
  late String _key;

  @override
  PhoneOrderState build() {
    _key = _bridge.phoneOrderKey();
    unawaited(Future.microtask(loadZones));
    return const PhoneOrderState();
  }

  Future<void> loadZones() async {
    state = state._with(error: () => null);
    try {
      final zones = await _bridge.phoneOrderZones();
      if (!ref.mounted) return;
      state = state._with(zones: zones);
      if (zones.length == 1) await pickZone(zones.single.id);
    } on MadarError catch (e) {
      if (ref.mounted) state = state._with(error: () => UiText.error(e));
    }
  }

  void pickHint(String hint) => state = state._with(hint: hint);

  /// The fee is the zone's; the whole price is asked again.
  Future<void> pickZone(String id) async {
    state = state._with(zoneId: id, quote: () => null, error: () => null);
    try {
      final quote = await _bridge.phoneOrderQuote(
        tableId: tableId,
        zoneId: id,
      );
      // Another zone was tapped meanwhile: its own answer is coming.
      if (!ref.mounted || state.zoneId != id) return;
      state = state._with(quote: () => quote);
    } on MadarError catch (e) {
      if (!ref.mounted || state.zoneId != id) return;
      state = state._with(error: () => UiText.error(e));
    }
  }

  /// Save it. The order, or null when it was refused (the form says why).
  Future<DeliveryOrderView?> save({
    required String name,
    required String phone,
    required String address,
    required String landmark,
    required String notes,
  }) async {
    final zoneId = state.zoneId;
    if (zoneId == null || state.saving) return null;
    state = state._with(saving: true, error: () => null);
    try {
      final order = await _bridge.phoneOrderCreate(
        tableId: tableId,
        draft: PhoneOrderDraft(
          zoneId: zoneId,
          customerName: name,
          customerPhone: phone,
          address: address,
          landmark: landmark,
          notes: notes,
          paymentHint: state.hint,
          quotedTotalMinor: state.quote?.totalMinor,
          key: _key,
        ),
      );
      if (ref.mounted) state = state._with(saving: false);
      return order;
    } on MadarError catch (e) {
      if (!ref.mounted) return null;
      // The price moved since it was read out: show the new one.
      if (e is MadarError_Server && e.code == 'DELIVERY_TOTAL_CHANGED') {
        await pickZone(zoneId);
        if (!ref.mounted) return null;
      }
      state = state._with(saving: false, error: () => UiText.error(e));
      return null;
    }
  }
}

// The provider's type is the family's, not worth spelling out.
// ignore: specify_nonobvious_property_types
final phoneOrderProvider = NotifierProvider.autoDispose
    .family<PhoneOrderNotifier, PhoneOrderState, String?>(
      PhoneOrderNotifier.new,
    );

/// Open the form over the cart [tableId]; the cart re-reads once it is sent.
Future<void> showPhoneOrder(
  BuildContext context,
  WidgetRef ref,
  String? tableId,
) async {
  final cart = ref.read(cartProvider(tableId).notifier);
  final toast = ref.read(appToastProvider.notifier);
  final saved = ref.read(bridgeProvider).tr(key: 'phone_order.saved');
  final order = await showMadarSheet<DeliveryOrderView>(
    context,
    size: SheetSize.large,
    maxWidth: Responsive.listMaxWidth,
    builder: (_) => PhoneOrderSheet(tableId: tableId),
  );
  if (order == null) return;
  toast.show(
    [saved, ?order.orderRef].join(' · '),
    tone: ChipTone.success,
    icon: 'checkmark.circle',
  );
  await cart.load();
}

class PhoneOrderSheet extends ConsumerStatefulWidget {
  const PhoneOrderSheet({required this.tableId, super.key});

  final String? tableId;

  @override
  ConsumerState<PhoneOrderSheet> createState() => _PhoneOrderSheetState();
}

class _PhoneOrderSheetState extends ConsumerState<PhoneOrderSheet> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  final _landmark = TextEditingController();
  final _notes = TextEditingController();
  final _phoneFocus = FocusNode();
  final _addressFocus = FocusNode();
  final _landmarkFocus = FocusNode();
  final _notesFocus = FocusNode();

  @override
  void dispose() {
    for (final c in [_name, _phone, _address, _landmark, _notes]) {
      c.dispose();
    }
    for (final f in [
      _phoneFocus,
      _addressFocus,
      _landmarkFocus,
      _notesFocus,
    ]) {
      f.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final order = await ref
        .read(phoneOrderProvider(widget.tableId).notifier)
        .save(
          name: _name.text,
          phone: _phone.text,
          address: _address.text,
          landmark: _landmark.text,
          notes: _notes.text,
        );
    if (order == null || !mounted) return;
    MadarSheet.close(context, order);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    final s = ref.watch(phoneOrderProvider(widget.tableId));
    final notifier = ref.read(phoneOrderProvider(widget.tableId).notifier);
    final currency = ref.watch(
      shellProvider.select((s) => s.session?.currencyCode ?? ''),
    );
    String t(String key) => orderWord(bridge, key);
    final locale = MadarFormat.localeOf(context);
    String money(int minor) =>
        MadarFormat.money(minor, currency: currency, locale: locale);
    final zones = s.zones;
    final quote = s.quote;
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsetsDirectional.all(Space.card),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.md,
              children: [
                Text(
                  t('phone_order.title'),
                  style: MadarType.h2.copyWith(color: colors.textPrimary),
                ),
                MadarField(
                  key: const ValueKey('phone-order-name'),
                  controller: _name,
                  kind: MadarFieldKind.name,
                  placeholder: t('phone_order.name'),
                  autofocus: true,
                  nextFocus: _phoneFocus,
                ),
                MadarField(
                  key: const ValueKey('phone-order-phone'),
                  controller: _phone,
                  kind: MadarFieldKind.phone,
                  placeholder: t('phone_order.phone'),
                  glyph: MadarGlyph.phone,
                  focusNode: _phoneFocus,
                  nextFocus: _addressFocus,
                ),
                MadarField(
                  key: const ValueKey('phone-order-address'),
                  controller: _address,
                  kind: MadarFieldKind.note,
                  placeholder: t('phone_order.address'),
                  maxLines: 3,
                  focusNode: _addressFocus,
                ),
                MadarField(
                  controller: _landmark,
                  placeholder: t('phone_order.landmark'),
                  focusNode: _landmarkFocus,
                  nextFocus: _notesFocus,
                ),
                MadarField(
                  controller: _notes,
                  kind: MadarFieldKind.note,
                  placeholder: t('phone_order.notes'),
                  glyph: MadarGlyph.note,
                  focusNode: _notesFocus,
                ),
                MadarSectionHeader(text: t('phone_order.zone')),
                if (zones == null && s.error == null)
                  const SkeletonBlock(height: Metrics.chipHeight)
                else if (zones != null && zones.isEmpty)
                  NoticeBanner(text: t('phone_order.no_zones'))
                else if (zones != null)
                  Wrap(
                    spacing: Space.sm,
                    runSpacing: Space.sm,
                    children: [
                      for (final z in zones)
                        MadarChip.tile(
                          key: ValueKey('zone-${z.id}'),
                          label: '${z.name} · ${money(z.feeMinor)}',
                          selected: s.zoneId == z.id,
                          onTap: () => unawaited(notifier.pickZone(z.id)),
                        ),
                    ],
                  ),
                MadarSectionHeader(text: t('phone_order.pays_with')),
                MadarSegmented<String>(
                  items: [
                    MadarSegmentItem('cash', t('phone_order.cash')),
                    MadarSegmentItem('card', t('phone_order.card')),
                  ],
                  value: s.hint,
                  onChanged: notifier.pickHint,
                ),
                if (quote != null)
                  Column(
                    spacing: Space.xs,
                    children: [
                      _Figure(
                        bridge.tr(key: 'order.subtotal'),
                        money(quote.subtotalMinor),
                      ),
                      if (quote.discountMinor > 0)
                        _Figure(
                          bridge.tr(key: 'order.discount'),
                          money(-quote.discountMinor),
                        ),
                      _Figure(
                        bridge.tr(key: 'receipt.delivery_fee'),
                        money(quote.deliveryFeeMinor),
                      ),
                      if (quote.taxMinor > 0)
                        _Figure(
                          bridge.tr(
                            key: quote.taxInclusive
                                ? 'charge.vat_included'
                                : 'order.tax',
                          ),
                          money(quote.taxMinor),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.all(Space.card),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.sm,
            children: [
              if (s.error case final error?)
                NoticeBanner(
                  text: error.of(bridge),
                  tone: ChipTone.danger,
                  icon: 'exclamationmark.circle',
                  // Nothing was read yet: a tap asks again.
                  onTap: zones == null
                      ? () => unawaited(notifier.loadZones())
                      : null,
                ),
              ListenableBuilder(
                listenable: Listenable.merge([_name, _phone, _address]),
                builder: (_, _) => MadarMoneyBar(
                  key: const ValueKey('phone-order-save'),
                  label: t('phone_order.save'),
                  amountMinor: quote?.totalMinor ?? 0,
                  currency: currency,
                  loading: s.saving,
                  enabled:
                      quote != null &&
                      _name.text.trim().isNotEmpty &&
                      _phone.text.trim().isNotEmpty &&
                      _address.text.trim().isNotEmpty,
                  onTap: () => unawaited(_save()),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: MadarType.bodySm.copyWith(color: colors.textSecondary),
          ),
        ),
        Text(
          value,
          style: MadarType.num.copyWith(color: colors.textPrimary),
        ),
      ],
    );
  }
}
