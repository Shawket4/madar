/// The shop's ways of paying as tiles, and the split that puts an amount on
/// each: one copy for every place money moves. Charge takes money with them;
/// a void, a refund and a pay-out give it back or out (`money_back.dart`).
library;

import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// A method tile's width band inside the [Wrap] — wide enough that "Cash"
/// doesn't read as a stray chip, capped so one very long or Arabic name
/// wraps its OWN text with an ellipsis rather than stretching the tile (and
/// the row) past what should just flow to a second line.
const double _methodTileMinWidth = 132;
const double _methodTileMaxWidth = 208;

// ── Methods ──────────────────────────────────────────────────────────────

/// The branch's methods as self-sizing tiles in a [Wrap] — never a fixed
/// row of equal-width buttons. That was the old shape (one `Expanded` row
/// on a tablet, two per row on a phone), and it divided the row by COUNT: a
/// shop with five or six methods, or one Arabic name that reads wider than
/// its English counterpart, squeezed every tile under a legible width at
/// once. A [Wrap] hands each tile only the width its name needs and drops
/// the rest to a new line instead of shrinking all of them; a horizontal
/// scroll was the other option and was rejected — a method that only
/// appears after a swipe a teller doesn't know to try is worse than one
/// that's merely a row down (the sheet already scrolls vertically). The
/// Split chip rides in the same [Wrap], at the end, only where the bridge
/// carries splits.
class PaymentWays extends StatelessWidget {
  /// Creates the row.
  const PaymentWays({
    required this.methods,
    required this.selected,
    required this.split,
    required this.canSplit,
    required this.tr,
    required this.onSelect,
    required this.onToggleSplit,
    super.key,
  });

  final List<PaymentMethodView> methods;

  /// The picked one's id, or null.
  final String? selected;
  final bool split;
  final bool canSplit;
  final String Function(String) tr;
  final ValueChanged<String> onSelect;
  final VoidCallback onToggleSplit;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: Space.sm + 2,
      runSpacing: Space.sm + 2,
      children: [
        // In a split the allocator below names every method with its own
        // amount; the tiles above it were the same list twice.
        if (!split)
          for (final (i, m) in methods.indexed)
            _MethodTile(
              method: m,
              keys: 'F${i + 1}',
              tr: tr,
              selected: m.id == selected,
              onTap: () => onSelect(m.id),
            ),
        if (canSplit)
          SizedBox(
            width: double.infinity,
            child: MadarSegmented<bool>(
              items: [
                MadarSegmentItem(false, tr('toggle.single_payment')),
                MadarSegmentItem(
                  true,
                  tr('order.split_payment'),
                  glyph: MadarGlyph.split,
                ),
              ],
              value: split,
              onChanged: (_) => onToggleSplit(),
            ),
          ),
      ],
    );
  }
}

/// One payment method. The org's own colour and icon are SUPPORT for its
/// NAME, never a replacement for it — a custom method with a generic icon
/// used to be identifiable only by that icon, indistinguishable from any
/// other custom method that happened to share it. The muted line under the
/// name flags what the method actually IS — cash, a card, a wallet, or the
/// shop's own — so a branded name like "InstaPay" still reads as a wallet
/// at a glance, not only by its colour (which a washed-out brand colour, or
/// a colourblind teller, can't be relied on alone to carry).
class _MethodTile extends StatelessWidget {
  const _MethodTile({
    required this.method,
    required this.keys,
    required this.tr,
    required this.selected,
    required this.onTap,
  });

  final PaymentMethodView method;

  /// The key that picks it, on a computer.
  final String keys;
  final String Function(String) tr;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final brand = hexColor(method.color);
    final glyph = paymentGlyph(method.icon);
    final fg = selected ? colors.textOnAccent : colors.textPrimary;
    final kind = _kindLabel(method, tr);
    // Skip the caption when the org just named the method after its own
    // kind — "Cash" over a caption reading "Cash" repeats itself. It earns
    // its place only when it tells the teller something the name doesn't.
    final showKind = kind.toLowerCase() != method.name.trim().toLowerCase();

    return Semantics(
      button: true,
      selected: selected,
      child: TactileScale(
        onTap: onTap,
        child: Container(
          // At least a button's height, not exactly: a name over its kind
          // ("InstaPay" over "Wallet") is taller than 56 at larger text.
          constraints: BoxConstraints(
            minHeight: Metrics.buttonHeight,
            minWidth: _methodTileMinWidth,
            // Large text gets the room its words take.
            maxWidth: math.max(
              _methodTileMaxWidth,
              MediaQuery.textScalerOf(context).scale(_methodTileMaxWidth),
            ),
          ),
          padding: const EdgeInsetsDirectional.symmetric(horizontal: Space.md),
          decoration: BoxDecoration(
            color: selected ? brand : colors.surface,
            borderRadius: BorderRadius.circular(Radii.control),
            border: Border.all(color: selected ? brand : colors.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: Space.sm,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: (selected ? colors.textOnAccent : brand).withValues(
                    alpha: Opacities.subtle,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(Space.xs),
                  child: MadarGlyphIcon(
                    glyph,
                    size: IconSize.md,
                    color: selected ? colors.textOnAccent : brand,
                  ),
                ),
              ),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MadarClippedText(
                      method.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: MadarType.buttonSm.copyWith(color: fg),
                    ),
                    if (showKind)
                      MadarClippedText(
                        kind,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MadarType.labelSm.copyWith(
                          color: selected
                              ? colors.textOnAccent.withValues(alpha: 0.8)
                              : colors.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
              // Beside the name, never over it.
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                spacing: 2,
                children: [
                  MadarInlineKey(keys),
                  if (selected)
                    MadarGlyphIcon(
                      MadarGlyph.check,
                      size: IconSize.md,
                      color: colors.textOnAccent,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Cash vs card vs wallet vs the shop's own — the four ways a teller reads
/// a method at a glance. `isCash` is authoritative for cash (it also gates
/// the cash-tender section below, so the caption must never disagree with
/// it); everything else follows the same icon family [paymentGlyph]
/// resolves, so the caption never contradicts the glyph beside it. A token
/// [paymentGlyph] doesn't recognise — an org's own, invented for a method
/// it defined itself — falls to "the shop's own" rather than guessing Cash
/// or Card.
String _kindLabel(PaymentMethodView m, String Function(String) tr) {
  if (m.isCash) return tr('charge.kind_cash');
  return switch (m.icon.toLowerCase()) {
    'credit_card' ||
    'card' ||
    'creditcard' ||
    'visa' ||
    'mastercard' ||
    'debit' => tr('charge.kind_card'),
    'wallet' ||
    'ewallet' ||
    'e_wallet' ||
    'qr_code' ||
    'qr' ||
    'smartphone' ||
    'phone' ||
    'mobile' ||
    'vodafone' ||
    'instapay' => tr('charge.kind_wallet'),
    _ => tr('charge.kind_custom'),
  };
}

/// Map a backend payment-icon token to a glyph — the natives' payGlyph.
/// Unknown tokens (an org's own custom method) fall to [MadarGlyph.tag], not
/// [MadarGlyph.banknote] — the old default made every custom method LOOK
/// like cash, which is the exact confusion this screen exists to fix.
MadarGlyph paymentGlyph(String icon) => switch (icon.toLowerCase()) {
  'money' || 'cash' || 'banknote' => MadarGlyph.banknote,
  'credit_card' ||
  'card' ||
  'creditcard' ||
  'visa' ||
  'mastercard' ||
  'debit' => MadarGlyph.card,
  'wallet' || 'ewallet' || 'e_wallet' => MadarGlyph.wallet,
  'qr_code' || 'qr' => MadarGlyph.scan,
  'smartphone' ||
  'phone' ||
  'mobile' ||
  'vodafone' ||
  'instapay' => MadarGlyph.phone,
  'delivery' => MadarGlyph.bike,
  'gift_card' => MadarGlyph.star,
  'link' => MadarGlyph.globe,
  _ => MadarGlyph.tag,
};

// ── Split ────────────────────────────────────────────────────────────────

/// The narrowest split column that keeps a method's name, its amount field
/// and "Rest here" on one line with room for a four-figure amount.
const double kSplitRowOneLineMinWidth = 460;

/// The narrowest amount field that shows a four-figure amount, at the usual
/// text size.
const double _kAmountMinWidth = 170;

/// The names' column where they are all short.
const double _kNameMinWidth = 96;

/// Per-method amount entry + a live remaining indicator (must reach 0).
class SplitAllocator extends StatelessWidget {
  /// Creates the allocator.
  const SplitAllocator({
    required this.methods,
    required this.amounts,
    required this.remaining,
    required this.currency,
    required this.remainingLabel,
    required this.restLabel,
    required this.onAmount,
    required this.onRest,
    super.key,
  });

  final List<PaymentMethodView> methods;

  /// Each method's amount, by its id.
  final Map<String, int> amounts;

  /// What no method has yet.
  final int remaining;
  final String currency;
  final String remainingLabel;

  /// "Rest here" — the compact action that puts what is left on one method.
  final String restLabel;
  final void Function(String id, int minor) onAmount;
  final ValueChanged<String> onRest;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final settled = remaining == 0;
    final scaler = MediaQuery.textScalerOf(context);
    final nameStyle = MadarType.title.copyWith(color: colors.textPrimary);
    // The names share one column, as wide as the longest of them.
    final nameWidth = methods.fold<double>(_kNameMinWidth, (widest, m) {
      final said = TextPainter(
        text: TextSpan(text: m.name, style: nameStyle),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final width = said.width.ceilToDouble() + 1;
      said.dispose();
      return math.max(widest, width);
    });
    final restWidth = MadarButton.widthFor(
      context,
      restLabel,
      size: MadarButtonSize.compact,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        for (final m in methods)
          LayoutBuilder(
            builder: (context, box) {
              final name = MadarClippedText(
                m.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: nameStyle,
              );
              final field = Expanded(
                child: MadarAmountField(
                  amountMinor: amounts[m.id] ?? 0,
                  onAmountMinor: (minor) => onAmount(m.id, minor),
                  currencyCode: currency,
                ),
              );
              final rest = MadarButton(
                label: restLabel,
                variant: MadarButtonVariant.secondary,
                size: MadarButtonSize.compact,
                enabled: remaining > 0,
                onTap: () => onRest(m.id),
              );
              // Name, field and "Rest here" on one line need room for a
              // four-figure amount in the field. A narrower column (an iPad
              // 9th gen in portrait) puts the name above, so the field is
              // never squeezed to "EGP 0.…". A long name, or large text, asks
              // for more.
              if (box.maxWidth >= kSplitRowOneLineMinWidth &&
                  box.maxWidth - nameWidth - restWidth - 2 * Space.md >=
                      scaler.scale(_kAmountMinWidth)) {
                return Row(
                  spacing: Space.md,
                  children: [
                    SizedBox(width: nameWidth, child: name),
                    field,
                    rest,
                  ],
                );
              }
              // On a phone set to large text the two do not fit either: the
              // button goes beside the name, and the field has the line.
              final beside =
                  box.maxWidth - Space.md - restWidth >=
                  scaler.scale(_kAmountMinWidth);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.xs,
                children: beside
                    ? [
                        name,
                        Row(spacing: Space.md, children: [field, rest]),
                      ]
                    : [
                        Row(
                          spacing: Space.md,
                          children: [
                            Expanded(child: name),
                            rest,
                          ],
                        ),
                        Row(children: [field]),
                      ],
              );
            },
          ),
        Container(
          height: Metrics.chipHeight,
          padding: const EdgeInsetsDirectional.symmetric(horizontal: Space.lg),
          decoration: BoxDecoration(
            color: settled ? colors.successBg : colors.warningBg,
            borderRadius: BorderRadius.circular(Radii.control),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  remainingLabel,
                  style: MadarType.label.copyWith(
                    color: settled ? colors.success : colors.warning,
                  ),
                ),
              ),
              AnimatedMoneyText(
                remaining,
                currency: currency,
                style: MadarType.money,
                color: settled ? colors.success : colors.warning,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The legs of a split while a person types them. The core does the sums; this
/// remembers which legs are the person's own and which holds "the rest".
class SplitLegs {
  /// Creates an untouched split.
  SplitLegs(this._bridge);

  final MadarBridge Function() _bridge;

  /// The legs a person has typed into; every other leg is the core's to
  /// fill while it is the only one left open.
  final Set<String> _typed = {};

  /// The leg that holds "the rest" — filled by the core, by auto-fill or
  /// "Rest here". When the due moves (a discount, a reward, the service
  /// charge) it is the one re-filled, so the legs keep adding up to what the
  /// settle books.
  String? _rest;

  /// Whether some leg holds the rest.
  bool get hasRest => _rest != null;

  /// Forget what was typed.
  void clear() {
    _typed.clear();
    _rest = null;
  }

  /// Start from legs somebody else worked out, the last holding the rest.
  void startWith(List<String> ids) {
    clear();
    _typed.addAll(ids);
    _rest = ids.lastOrNull;
  }

  List<CheckoutSplit> _all(List<String> ids, Map<String, int> amounts) => [
    for (final id in ids)
      CheckoutSplit(paymentMethodId: id, amountMinor: amounts[id] ?? 0),
  ];

  /// A typed leg. The core names the one open leg (if any) that takes what
  /// remains, so a two-way split is one amount typed instead of two.
  Map<String, int> typed(
    String id,
    int minor, {
    required List<String> ids,
    required Map<String, int> amounts,
    required int due,
  }) {
    _typed.add(id);
    // A person typed over the leg that held the rest: it is theirs now, and a
    // later due change must not overwrite what they typed.
    if (_rest == id) _rest = null;
    final now = {...amounts, id: minor};
    final fill = _bridge().splitAutoFill(
      dueMinor: due,
      legs: _all(ids, now),
      typed: _typed.toList(),
      typedId: id,
    );
    if (fill == null) return now;
    _rest = fill.paymentMethodId;
    return {...now, fill.paymentMethodId: fill.amountMinor};
  }

  /// "Rest here": the core's rest for [id]'s leg.
  Map<String, int> restHere(
    String id, {
    required List<String> ids,
    required Map<String, int> amounts,
    required int due,
  }) {
    _typed.add(id);
    _rest = id;
    return refill(ids: ids, amounts: amounts, due: due);
  }

  /// The due just moved: the leg the core fills from the rest follows it, so
  /// a split never stays on the old figure.
  Map<String, int> refill({
    required List<String> ids,
    required Map<String, int> amounts,
    required int due,
  }) {
    final rest = _rest;
    if (rest == null) return amounts;
    return {
      ...amounts,
      rest: _bridge().splitRestHere(
        dueMinor: due,
        legs: _all(ids, amounts),
        target: rest,
      ),
    };
  }
}
