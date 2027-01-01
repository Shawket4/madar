/// THE shared control kit — system v2.
///
/// One button, one field, one card, one row, one chip, one segment, for the
/// whole app. Flat ink primary on a paper surface; an ink-tinted (sunk)
/// secondary; a filled danger. No gradients, no glows, no hairline-outline
/// buttons — the old kit had all three and they are gone. Four heights carry
/// everything: 44 for small things, 52–56 for the things you press all day,
/// 64 for a row or the money bar, 72 for the amount you are about to take.
///
/// Every string a control shows arrives ALREADY LOCALISED. Translation is
/// `bridge.tr`, which this package cannot see; nothing in here carries a
/// user-visible literal.
///
/// Compatibility. The old kit's names still compile — `MadarButtonVariant
/// .outline` draws the new secondary, `MadarButtonSize.compact` is the 44
/// small button, `MadarSectionHeader.tick` is accepted and ignored — so the
/// feature packages keep building while they migrate screen by screen.
///
/// A control that is genuinely one screen's own — a PIN pad, a floor-plan
/// table — still belongs to that feature. Only the things every screen needs
/// live here.
///
/// Text that may not fit is `MadarClippedText` (clipped_text.dart), never a
/// bare ellipsised `Text`: a cut label shows its whole self on a long press.
/// Every label, title and chip in this file already is one, and a glyph tile
/// says its [MadarGlyphTile.semanticLabel] the same way.
library;

import 'dart:async';

import 'package:design_system/src/clipped_text.dart';
import 'package:design_system/src/focus.dart';
import 'package:design_system/src/format.dart';
import 'package:design_system/src/glyphs.dart';
import 'package:design_system/src/icons.dart';
import 'package:design_system/src/input.dart';
import 'package:design_system/src/key_hints.dart';
import 'package:design_system/src/money.dart';
import 'package:design_system/src/tokens/colors.dart';
import 'package:design_system/src/tokens/dimens.dart';
import 'package:design_system/src/tokens/elevation.dart';
import 'package:design_system/src/tokens/motion.dart';
import 'package:design_system/src/tokens/typography.dart';
import 'package:design_system/src/touch.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// When a focused field checks whether the keyboard hides it, after it took
/// the focus: at once, once the keyboard has had time to rise, and once a
/// page that eases up over the keys has had time to settle.
const List<Duration> _keyboardNudges = [
  Duration.zero,
  Duration(milliseconds: 220),
  Duration(milliseconds: 520),
];

/// Is this field actually hidden behind the software keyboard?
///
/// Only then is it worth scrolling. Scrolling regardless drags the page under
/// whatever chrome sits above it — the close-till header went under the
/// status bar — for a field that was already in plain sight.
///
/// The keyboard's height is the WINDOW's ([MadarKeyboardDone.keyboardIn]),
/// not the ambient [MediaQuery]'s: read from there the keyboard was "not up"
/// inside any page, so a field in the Sell screen's panel (the cash amount,
/// an item's note) stayed under the keys.
bool _hiddenByKeyboard(BuildContext context) {
  final inset = MadarKeyboardDone.keyboardIn(context);
  if (inset <= 0) return false; // no software keyboard: nothing covers it
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.hasSize || !box.attached) return false;
  final top = box.localToGlobal(Offset.zero).dy;
  final bottom = top + box.size.height;
  // The Done bar a number pad wears sits on the keyboard: under it is hidden
  // too.
  final clear =
      MediaQuery.sizeOf(context).height -
      inset -
      MadarKeyboardDone.heightOver(inset);
  if (bottom > clear) return true;
  // Or cut by the page it scrolls in: the keyboard shortened the page, and
  // whatever is pinned at its foot (Charge's bar) rose over the field.
  final page = Scrollable.maybeOf(context)?.context.findRenderObject();
  if (page is RenderBox && page.hasSize && page.attached) {
    final pageTop = page.localToGlobal(Offset.zero).dy;
    if (top < pageTop - 0.5 || bottom > pageTop + page.size.height + 0.5) {
      return true;
    }
  }
  return false;
}

/// Loading spinner diameter / stroke.
const double _spinnerSize = 20;
const double _spinnerStroke = 2.5;

/// The focus ring's spread.
const double _focusRing = 3;

/// A segmented control's inner padding and its thumb's radius.

/// The state bar at the start of a row ("▌T5").
const double _rowBarWidth = 4;

bool _isDark(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark;

/// Shadow list for [level] resolved against the current theme.
List<BoxShadow> elevationShadows(BuildContext context, MadarElevation level) =>
    level.shadows(context.madarColors, dark: _isDark(context));

/// A colour role for a tag, a chip's count, a row's state bar.
enum MadarTone { neutral, accent, success, warning, danger }

extension MadarToneX on MadarTone {
  /// The solid colour.
  Color color(MadarColors c) => switch (this) {
    MadarTone.neutral => c.textSecondary,
    MadarTone.accent => c.accent,
    MadarTone.success => c.success,
    MadarTone.warning => c.warning,
    MadarTone.danger => c.danger,
  };

  /// Words on [tint]: the tone pulled toward the text, so small type on a
  /// wash keeps its contrast.
  Color onTint(MadarColors c) => this == MadarTone.neutral
      ? c.textSecondary
      : Color.lerp(color(c), c.textPrimary, 0.4)!;

  /// The wash behind it.
  Color tint(MadarColors c) => switch (this) {
    MadarTone.neutral => c.surfaceAlt,
    MadarTone.accent => c.accentBg,
    MadarTone.success => c.successBg,
    MadarTone.warning => c.warningBg,
    MadarTone.danger => c.dangerBg,
  };
}

/// The edge of a control that is not the primary: one hairline on the card
/// white, so a quiet button reads as a button on the paper and in a card.
/// Painted OVER the box (a foreground decoration), so it takes no room.
BoxDecoration _quietEdge(MadarColors colors, double radius) => BoxDecoration(
  borderRadius: BorderRadius.circular(radius),
  border: Border.all(color: colors.border),
);

/// The faint lift under a quiet control. None in the dark, where a shadow
/// is not seen.
List<BoxShadow>? _quietLift(BuildContext context, MadarColors colors) =>
    _isDark(context)
    ? null
    : [
        BoxShadow(
          color: colors.chrome.withValues(alpha: 0.05),
          offset: const Offset(0, 1),
          blurRadius: 2,
        ),
      ];

// ── Button ───────────────────────────────────────────────────────────────

/// Emphasis of a [MadarButton].
enum MadarButtonVariant {
  /// The one terminal action on the surface: flat ink. At most one per
  /// screen or sheet.
  primary,

  /// The alternative to the primary: card white, one hairline, ink text (the
  /// dashboard's outline button). Quiet on
  /// purpose — two ink buttons side by side make the reader stop and choose,
  /// which is exactly what a secondary action must not do.
  secondary,

  /// Legacy name for [secondary]; the two draw the same.
  outline,

  /// A link-weight action: no fill, ink text. "Add tip", "Not now".
  ghost,

  /// Destructive confirm. Reads as loud as primary, on purpose.
  danger,

  /// An ink fill — the chrome's own button, for a dark surface (the done
  /// card's "New sale").
  ink,
}

/// Height of a [MadarButton].
/// The ink variant's fill. Light: the chrome's own ink, a dark button on
/// paper. Dark: the RAISED ink — the plain chrome is within a shade of the
/// dark page ground and a button painted in it disappears (the Till's
/// "Close shift" did).
Color _inkFill(BuildContext context, MadarColors colors) =>
    Theme.of(context).brightness == Brightness.dark
    ? colors.chromeRaised
    : colors.chromeAlt;

enum MadarButtonSize {
  /// 56 — every full-width action and every sheet's confirm.
  regular,

  /// 44 — a dense row where several buttons stand shoulder to shoulder (a
  /// card's Accept / Decline, a row's Retry / Discard).
  compact,

  /// 36 — a cart line's labelled tools, three to an ~80-wide slot beside its
  /// 36 dense tiles. Tight padding and a 13 label: at the compact size the
  /// padding and the glyph left a word 22 points, so "Kitchen" showed as "…".
  dense,

  /// 48 — a toolbar's button, the height of a segment track (the cart's
  /// Send to kitchen and its note tiles). A trailing figure sits beside the
  /// label, not at the far end: it is a count, not a total.
  tool,

  /// 60 — the cart's terminal row: Park beside Charge.
  bar,
}

/// A full-size button's word: the dashboard's weight, not a headline's.
final TextStyle _buttonLabel = MadarType.button.copyWith(
  fontSize: 16,
  fontWeight: FontWeight.w600,
);

/// The geometry of each [MadarButtonSize]: height, corner, label, glyph,
/// side padding and the gap between glyph and label.
({
  double height,
  double radius,
  TextStyle label,
  double glyph,
  double pad,
  double gap,
})
_sizeSpec(MadarButtonSize size) => switch (size) {
  MadarButtonSize.regular => (
    height: Metrics.buttonHeight,
    radius: Radii.control,
    label: _buttonLabel,
    glyph: IconSize.lg,
    pad: 22,
    gap: 10,
  ),
  MadarButtonSize.compact => (
    height: Metrics.buttonSmallHeight,
    radius: Radii.sm,
    label: MadarType.buttonSm,
    glyph: IconSize.md,
    pad: Space.lg,
    gap: Space.sm,
  ),
  MadarButtonSize.dense => (
    height: Metrics.glyphTileDense,
    radius: Radii.sm,
    label: MadarType.bodySm.copyWith(fontWeight: FontWeight.w600),
    glyph: IconSize.sm,
    pad: Space.xs,
    gap: Space.xs,
  ),
  MadarButtonSize.tool => (
    height: Metrics.toolHeight,
    radius: Radii.control,
    label: MadarType.buttonSm,
    glyph: IconSize.lg,
    pad: Space.lg,
    gap: Space.sm,
  ),
  MadarButtonSize.bar => (
    height: Metrics.barHeight,
    radius: Radii.bar,
    label: _buttonLabel,
    glyph: IconSize.lg,
    pad: 18,
    gap: 10,
  ),
};

/// THE button. Flat fill, 12px corners, a 16-semibold label, a tactile press
/// scale and an impact haptic; a spinner (at 40%) while [loading]; one neutral
/// well with muted text when disabled, whatever the variant.
///
/// Width adapts to the parent: it fills and ellipsizes when the parent bounds
/// it (a stretched Column, an `Expanded`) and shrink-wraps when it does not
/// (a bare child of a Row or a Wrap).
class MadarButton extends StatelessWidget {
  const MadarButton({
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.variant = MadarButtonVariant.primary,
    this.size = MadarButtonSize.regular,
    this.glyph,
    this.icon,
    this.trailing,
    this.loading = false,
    this.enabled = true,
    this.tooltip,
    this.muted = false,
    super.key,
  });

  /// A segment of a [MadarSegmented]: its count sits beside the word, and a
  /// [MadarButtonVariant.ghost] (the choice not taken) is in the secondary
  /// text colour.
  final bool muted;

  /// Already-localized label. Empty for a glyph-only square.
  final String label;

  /// Tap handler; fires after the impact haptic.
  final VoidCallback onTap;

  /// Optional long press — the preview behind an action whose tap commits.
  /// A print button prints on tap and shows the paper on long press; the
  /// tap must still do the whole thing on its own, because a long press is
  /// not discoverable and nothing may hide behind it.
  final VoidCallback? onLongPress;

  final MadarButtonVariant variant;
  final MadarButtonSize size;

  /// Leading glyph from the v2 set.
  final MadarGlyph? glyph;

  /// Legacy leading icon by SF-Symbol name. Prefer [glyph].
  final String? icon;

  /// An end-aligned figure or glyph — a count, an amount.
  final Widget? trailing;

  /// Replaces the label with a spinner and blocks taps.
  final bool loading;

  /// Dims the fill and blocks taps when false.
  final bool enabled;

  /// When set, a long press (or a resting mouse) shows it in the kit's hold
  /// hint ([MadarHoldHint]) — use it to say WHY a disabled button is
  /// disabled, which is the only honest way to disable one, or to give a
  /// glyph-only button (an empty or bare-figure [label]) the word it dropped
  /// for room. It speaks for the whole button, so a cut [label] under it
  /// hints nothing of its own; with [onLongPress] set, the long press stays
  /// the button's and the tooltip answers a mouse only.
  final String? tooltip;

  /// The width a button needs to say [label] whole, for a row that works out
  /// what fits beside what before it lays out (two buttons side by side, or
  /// one over the other): the label at the text scale in [context], the
  /// leading glyph when there is one ([leading]), the insets.
  static double widthFor(
    BuildContext context,
    String label, {
    bool leading = false,
    MadarButtonSize size = MadarButtonSize.regular,
  }) {
    final spec = _sizeSpec(size);
    final painter = TextPainter(
      // As the button's own Text resolves it: the ambient style under the
      // label's (Material's adds tracking the label does not set).
      text: TextSpan(
        text: label,
        style: DefaultTextStyle.of(context).style.merge(spec.label),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final words = painter.width;
    painter.dispose();
    return words.ceilToDouble() +
        spec.pad * 2 +
        (leading ? spec.glyph + spec.gap : 0);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final active = enabled && !loading;

    var (Color? fill, Color fg) = switch (variant) {
      MadarButtonVariant.primary => (colors.accent, colors.textOnAccent),
      MadarButtonVariant.secondary ||
      MadarButtonVariant.outline => (colors.surface, colors.textPrimary),
      MadarButtonVariant.ghost => (
        null,
        muted ? colors.textSecondary : colors.accent,
      ),
      MadarButtonVariant.danger => (colors.danger, Colors.white),
      MadarButtonVariant.ink => (_inkFill(context, colors), Colors.white),
    };
    // ONE disabled look for every variant: a quiet neutral well with muted
    // text — clear that it is off, never a washed-out brand or danger tint
    // (a 40% red read as a pink alarm). A ghost stays unfilled.
    if (!enabled) {
      fill = variant == MadarButtonVariant.ghost ? null : colors.surfaceAlt;
      fg = colors.textMuted;
    }

    final quiet =
        enabled &&
        (variant == MadarButtonVariant.secondary ||
            variant == MadarButtonVariant.outline);

    final spec = _sizeSpec(size);
    final labelStyle = spec.label.copyWith(color: fg);
    final glyphSize = spec.glyph;
    final hPad =
        size != MadarButtonSize.dense && variant == MadarButtonVariant.ghost
        ? Space.md
        : spec.pad;

    Widget button = Container(
      height: spec.height,
      constraints: BoxConstraints(minWidth: spec.height),
      padding: EdgeInsetsDirectional.symmetric(
        horizontal: label.isEmpty ? 0 : hPad,
      ),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(spec.radius),
        boxShadow: quiet ? _quietLift(context, colors) : null,
      ),
      foregroundDecoration: quiet ? _quietEdge(colors, spec.radius) : null,
      // NO `alignment:` here. A Container with an alignment wraps its child
      // in an Align, which EXPANDS to fill loose constraints — which turned a
      // toolbar of four compact buttons into four full-width bars stacked
      // down the page. The Row below does the centring instead.
      child: LayoutBuilder(
        builder: (context, constraints) {
          // TIGHT, not merely bounded. A button fills its line only when the
          // parent actually dictates the width — `Expanded`, a stretched
          // Column, a `SizedBox(width:)`. A `Wrap` or a bare `Row` child
          // hands down LOOSE constraints, and filling those turns a row of
          // buttons into a stack of bars.
          final fillLine = constraints.hasTightWidth;
          // Ellipsis needs a bound; a `Flexible` under an UNBOUNDED width is
          // illegal and its assertion blanks the whole subtree.
          final bounded = constraints.hasBoundedWidth;
          // The Container above sets a TIGHT height, but a tight constraint
          // still yields to whatever an ancestor allows — an `Expanded`
          // losing a flex fight, a fixed-height Row a few px short — and
          // Flutter clamps rather than errors, so the button just renders
          // shorter than its nominal height with nothing in the log. That
          // silence is exactly how "a lot of buttons have very low height"
          // shipped unnoticed. Assert here, where the clamped value has
          // already reached us, so the NEXT one fails loudly in debug
          // instead of quietly on a tablet.
          assert(() {
            final want = spec.height;
            if ((constraints.maxHeight - want).abs() > 0.5) {
              throw FlutterError(
                'MadarButton "$label" got '
                '${constraints.maxHeight.toStringAsFixed(1)}px of height '
                'instead of the fixed ${want.toStringAsFixed(0)}px the '
                '${size.name} size defines. Something '
                'upstream is squeezing (or stretching) its slot — an '
                '`Expanded` losing a flex fight, a fixed-height Row — give '
                'it a slot that is exactly ${want.toStringAsFixed(0)}px tall '
                'instead.',
              );
            }
            return true;
          }(), 'MadarButton height mismatch — see the thrown FlutterError.');
          if (loading) {
            return Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: fillLine ? MainAxisSize.max : MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: _spinnerSize,
                  child: CircularProgressIndicator(
                    color: fg,
                    strokeWidth: _spinnerStroke,
                  ),
                ),
              ],
            );
          }
          // A few points short, the label steps down a size before it is
          // cut ([_ButtonLabel]); cut for room, it shows itself on a long
          // press.
          final text = bounded
              ? _ButtonLabel(label, style: labelStyle)
              : MadarClippedText(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: labelStyle,
                );
          return Row(
            mainAxisAlignment:
                trailing == null || muted || size == MadarButtonSize.tool
                ? MainAxisAlignment.center
                : MainAxisAlignment.spaceBetween,
            mainAxisSize: fillLine ? MainAxisSize.max : MainAxisSize.min,
            spacing: spec.gap,
            children: [
              if (glyph != null)
                MadarGlyphIcon(glyph!, size: glyphSize, color: fg)
              else if (icon != null)
                MadarIcon(icon, tint: fg, size: glyphSize),
              if (label.isNotEmpty)
                if (bounded) Flexible(child: text) else text,
              if (trailing != null)
                DefaultTextStyle.merge(
                  style: labelStyle,
                  child: IconTheme.merge(
                    data: IconThemeData(color: fg),
                    child: trailing!,
                  ),
                ),
            ],
          );
        },
      ),
    );

    if (loading) {
      button = Opacity(opacity: Opacities.disabled, child: button);
    } else if (active) {
      button = TactileScale(
        haptic: false,
        onTap: () {
          MadarHaptics.impact();
          onTap();
        },
        onLongPress: onLongPress == null
            ? null
            : () {
                MadarHaptics.impact();
                onLongPress!();
              },
        child: button,
      );
    }
    final tip = tooltip;
    if (tip != null) {
      button = MadarHoldHint(
        message: tip,
        hold: onLongPress == null || !active,
        semantics: true,
        child: MadarHoldHints.off(child: button),
      );
    }
    return Semantics(button: true, enabled: active, child: button);
  }
}

/// The least a button's label steps down to before it is cut: 85% of its
/// size (a regular button's 16 to 13.5).
const double _buttonLabelFloor = 0.85;

/// A button's word in the width it is given: at its own size where it fits,
/// a little smaller (never under [_buttonLabelFloor]) where it is a few points
/// short, and cut with an ellipsis only past that.
///
/// "Send whole cart to kitchen" is two points wider than a 320 panel's
/// button, and at its full size read "Send whole cart to kitch…". The tile
/// names step down the same way (`SellTileName`).
class _ButtonLabel extends StatelessWidget {
  const _ButtonLabel(this.label, {required this.style});

  final String label;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        var fitted = style;
        final size = style.fontSize;
        if (box.maxWidth.isFinite && size != null) {
          final painter = TextPainter(
            text: TextSpan(
              text: label,
              style: DefaultTextStyle.of(context).style.merge(style),
            ),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 1,
          )..layout();
          final need = painter.width;
          painter.dispose();
          if (need > box.maxWidth && need > 0) {
            final step = (box.maxWidth / need).clamp(_buttonLabelFloor, 1.0);
            // Half points, rounded down: the paragraph must fit, not nearly.
            fitted = style.copyWith(
              fontSize: (size * step * 2).floorToDouble() / 2,
            );
          }
        }
        return MadarClippedText(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: fitted,
        );
      },
    );
  }
}

/// THE money bar — the 64px primary that carries an amount: *Charge ·
/// EGP 196.00*, *Record · 60.00*. The verb sits at the start, the figure at
/// the end in Plex Mono, an LTR island in both scripts.
///
/// The one control on a screen that is allowed to be taller than a button,
/// because it is the one that takes money. When [enabled] is false pass
/// [reason] — "Open the shift first" — and it is shown in place of the
/// figure, which is the only honest way to disable it.
class MadarMoneyBar extends StatelessWidget {
  const MadarMoneyBar({
    required this.label,
    required this.amountMinor,
    required this.onTap,
    this.currency = '',
    this.enabled = true,
    this.loading = false,
    this.reason,
    this.variant = MadarButtonVariant.primary,
    this.size = MadarButtonSize.regular,
    super.key,
  });

  /// [MadarButtonSize.regular] is the 64 bar; [MadarButtonSize.bar] the
  /// cart's 60, its currency code quiet beside the figure.
  final MadarButtonSize size;

  final String label;
  final int amountMinor;
  final VoidCallback onTap;

  /// ISO code shown before the figure; empty hides it.
  final String currency;
  final bool enabled;
  final bool loading;

  /// Why the bar is disabled, already localised. Shown instead of the figure.
  final String? reason;

  /// [MadarButtonVariant.primary] or [MadarButtonVariant.danger] (a refund).
  final MadarButtonVariant variant;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final active = enabled && !loading;
    var (Color fill, Color fg) = switch (variant) {
      MadarButtonVariant.danger => (colors.danger, Colors.white),
      MadarButtonVariant.ink => (_inkFill(context, colors), Colors.white),
      MadarButtonVariant.secondary ||
      MadarButtonVariant.outline => (colors.surface, colors.textPrimary),
      _ => (colors.accent, colors.textOnAccent),
    };
    if (!enabled) {
      // MadarButton's disabled look: a neutral well, muted text.
      fill = colors.surfaceAlt;
      fg = colors.textMuted;
    }
    final showReason = !enabled && reason != null;
    final cart = size == MadarButtonSize.bar;
    final radius = cart ? Radii.bar : Radii.control;
    final quiet =
        enabled &&
        (variant == MadarButtonVariant.secondary ||
            variant == MadarButtonVariant.outline);

    Widget bar = Container(
      height: cart ? Metrics.barHeight : Metrics.moneyBarHeight,
      padding: EdgeInsetsDirectional.symmetric(
        horizontal: cart ? _sizeSpec(size).pad : Space.xl,
      ),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(radius),
        boxShadow: quiet ? _quietLift(context, colors) : null,
      ),
      foregroundDecoration: quiet ? _quietEdge(colors, radius) : null,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Same rule as the button: fill a dictated width, shrink-wrap a
          // loose one, and never put a Flexible under an unbounded one.
          final bounded = constraints.hasBoundedWidth;
          final text = MadarClippedText(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: cart
                ? _buttonLabel.copyWith(color: fg)
                : _buttonLabel.copyWith(fontSize: 18, color: fg),
          );
          // The verb is never cut — the figure scales down first if the two
          // do not fit: the cart's bar (Park beside it, a 300 column), and
          // Charge's own in its 340 figures column, where a four-figure
          // total or larger text used to leave "Ch…".
          if (bounded && !loading && !showReason) {
            return Row(
              spacing: cart ? Space.sm : Space.lg,
              children: [
                text,
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerEnd,
                    child: AnimatedMoneyText(
                      amountMinor,
                      currency: currency,
                      style: MadarType.moneyMd,
                      color: fg,
                      quietCurrency: cart,
                    ),
                  ),
                ),
              ],
            );
          }
          // Why it is dimmed, in the figure's place: the verb keeps its
          // width and the sentence takes the rest, on two lines if it must —
          // a reason cut to "Pick how they are pa…" is not a reason.
          if (bounded && !loading && showReason) {
            return Row(
              spacing: Space.lg,
              children: [
                text,
                Expanded(
                  child: MadarClippedText(
                    reason!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: MadarType.bodySm.copyWith(color: fg),
                  ),
                ),
              ],
            );
          }
          return Row(
            mainAxisSize: bounded ? MainAxisSize.max : MainAxisSize.min,
            spacing: Space.lg,
            children: [
              if (bounded) Expanded(child: text) else text,
              if (loading)
                SizedBox.square(
                  dimension: _spinnerSize,
                  child: CircularProgressIndicator(
                    color: fg,
                    strokeWidth: _spinnerStroke,
                  ),
                )
              else if (showReason)
                Flexible(
                  child: MadarClippedText(
                    reason!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MadarType.bodySm.copyWith(color: fg),
                  ),
                )
              else
                AnimatedMoneyText(
                  amountMinor,
                  currency: currency,
                  style: MadarType.moneyMd,
                  color: fg,
                  quietCurrency: cart,
                ),
            ],
          );
        },
      ),
    );
    if (loading) {
      bar = Opacity(opacity: Opacities.disabled, child: bar);
    } else if (active) {
      bar = TactileScale(
        haptic: false,
        onTap: () {
          MadarHaptics.impact();
          onTap();
        },
        child: bar,
      );
    }
    return Semantics(button: true, enabled: active, child: bar);
  }
}

/// A square glyph tile — a verb with no room for a word: the header's back
/// tile, a row's ⋯, a field's clear. 44 square on the sunk grey; 56 beside
/// a regular button so the pair lines up.
///
/// The word it has no room for is its [semanticLabel]: a long press (or a
/// resting mouse) shows it in the hold hint, unless the tile's own
/// [onLongPress] does something — then the press stays the tile's.
class MadarGlyphTile extends StatelessWidget {
  const MadarGlyphTile({
    required this.onTap,
    this.onLongPress,
    this.glyph,
    this.icon,
    this.tint,
    this.background,
    this.semanticLabel,
    this.size = MadarButtonSize.compact,
    this.dense = false,
    this.enabled = true,
    this.caption,
    this.tooltip,
    super.key,
  }) : assert(glyph != null || icon != null, 'a tile needs a glyph');

  /// A short word under the glyph ("Park") — a [MadarButtonSize.bar] tile.
  final String? caption;

  /// Hold to read: the tile's word, shown on a long press (a tile with its
  /// own [onLongPress] keeps that instead). Usually its [semanticLabel].
  final String? tooltip;

  /// The v2 glyph.
  final MadarGlyph? glyph;

  /// Legacy SF-Symbol name. Prefer [glyph].
  final String? icon;

  /// Tap handler; fires after the impact haptic.
  final VoidCallback onTap;

  /// Optional long press — the preview behind a tile whose tap commits, the
  /// same contract as [MadarButton.onLongPress]: a print tile prints on tap
  /// and shows the paper on long press.
  final VoidCallback? onLongPress;

  /// Glyph colour. Defaults to the primary text.
  final Color? tint;

  /// Tile fill. Defaults to card white with a hairline, like a secondary
  /// button; a fill of its own draws no edge.
  final Color? background;

  /// What the tile does, for a screen reader — and, on a long press, for
  /// everyone else. A glyph alone says nothing.
  final String? semanticLabel;

  /// [MadarButtonSize.compact] is 44, [MadarButtonSize.tool] 48,
  /// [MadarButtonSize.regular] 56 and [MadarButtonSize.bar] 60.
  final MadarButtonSize size;

  /// 36 square with a smaller glyph, beside a dense [MadarStepper] on a cart
  /// line. Overrides [size].
  final bool dense;

  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final (double side, double radius, double glyphSize) = dense
        ? (Metrics.glyphTileDense, Radii.sm, IconSize.md)
        : switch (size) {
            MadarButtonSize.compact => (
              Metrics.glyphTile,
              Radii.sm,
              IconSize.xl,
            ),
            MadarButtonSize.dense => (
              Metrics.glyphTileDense,
              Radii.sm,
              IconSize.md,
            ),
            MadarButtonSize.tool => (
              Metrics.toolHeight,
              Radii.control,
              IconSize.lg,
            ),
            MadarButtonSize.regular => (
              Metrics.glyphTileLarge,
              Radii.control,
              IconSize.xl,
            ),
            MadarButtonSize.bar => (Metrics.barHeight, Radii.bar, IconSize.md),
          };
    final fg = tint ?? colors.textPrimary;
    final mark = glyph != null
        ? MadarGlyphIcon(glyph!, size: glyphSize, color: fg)
        : MadarIcon(icon, tint: fg, size: glyphSize);
    final word = caption;
    Widget tile = Container(
      width: side,
      height: side,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: background ?? colors.surface,
        borderRadius: BorderRadius.circular(radius),
        boxShadow: background == null ? _quietLift(context, colors) : null,
      ),
      foregroundDecoration: background == null
          ? _quietEdge(colors, radius)
          : null,
      child: word == null
          ? mark
          : Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 2,
              children: [
                mark,
                Padding(
                  padding: const EdgeInsetsDirectional.symmetric(
                    horizontal: Space.xs,
                  ),
                  child: MadarClippedText(
                    word,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: MadarType.labelSm.copyWith(color: fg),
                  ),
                ),
              ],
            ),
    );
    if (!enabled) {
      tile = Opacity(opacity: Opacities.disabled, child: tile);
    } else {
      tile = TactileScale(
        haptic: false,
        onTap: () {
          MadarHaptics.impact();
          onTap();
        },
        onLongPress: onLongPress == null
            ? null
            : () {
                MadarHaptics.impact();
                onLongPress!();
              },
        child: tile,
      );
    }
    final hint = tooltip ?? semanticLabel;
    if (hint != null) {
      // The word the glyph stands in for. The Semantics below already reads
      // it, so the bubble adds no second reading.
      tile = MadarHoldHint(
        message: hint,
        hold: onLongPress == null || !enabled,
        child: tile,
      );
    }
    return Semantics(
      button: true,
      enabled: enabled,
      label: semanticLabel,
      child: tile,
    );
  }
}

// ── Text field ───────────────────────────────────────────────────────────

/// THE text field: 52 tall on the surface with a 1px edge; focused, the
/// edge turns ink and a 3px ink-wash ring sits outside it. A leading
/// glyph tints ink while focused.
///
/// The ring repaints off the [FocusNode] through a [ListenableBuilder], never
/// `setState`: focus changes on every keystroke's worth of caret work and
/// rebuilding the enclosing screen for a border colour is how a POS starts
/// dropping frames on a cheap tablet.
class MadarField extends StatefulWidget {
  const MadarField({
    required this.controller,
    required this.placeholder,
    this.kind = MadarFieldKind.text,
    this.glyph,
    this.icon,
    this.onChanged,
    this.onSubmitted,
    this.enabled = true,
    this.obscure,
    this.autofocus = false,
    this.keyboardType,
    this.textInputAction,
    this.maxLines = 1,
    this.maxLength,
    this.trailing,
    this.focusNode,
    this.nextFocus,
    this.selectAllOnFocus,
    super.key,
  });

  final TextEditingController controller;

  /// Already-localized placeholder.
  final String placeholder;

  /// Leading v2 glyph.
  final MadarGlyph? glyph;

  /// Legacy leading icon by SF-Symbol name. Prefer [glyph].
  final String? icon;

  /// What this field is FOR. It decides the keyboard, the corrections, the
  /// capitalisation, the accepted characters, the text direction, whether the
  /// text may be pasted and whether the app must draw a Done bar over a
  /// keyboard that has no return key. See `input.dart` — a screen says what
  /// the field is, never how the keyboard should behave.
  final MadarFieldKind kind;

  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool enabled;

  /// Masks the text. Defaults to the [kind]'s own answer (a PIN and a
  /// password mask; nothing else does).
  final bool? obscure;

  /// Focuses once the enclosing route's entrance animation settles. NEVER
  /// raw `autofocus: true` — see [EntranceFocus].
  final bool autofocus;

  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;

  /// Lines; `null` grows without bound. A multi-line field grows past 52.
  final int? maxLines;

  /// Optional trailing affordance (a clear button, a unit).
  final Widget? trailing;

  /// An external focus node, for a screen that moves focus itself.
  final FocusNode? focusNode;

  /// The next field in a form. Given one, the return key reads "next" and
  /// moves there — what a hardware or Bluetooth keyboard's Tab does anyway,
  /// and what the software keyboard has no way to do without being told.
  final FocusNode? nextFocus;

  /// A hard cap on the length (a PIN, a code). `null` for no cap.
  final int? maxLength;

  /// Whether taking the focus selects the text (on a computer it does, by
  /// default). False where the screen puts a first keystroke in the field
  /// and then focuses it, or the next keystroke replaces it (owner,
  /// 2026-12-05: typing "sa" searched for "a").
  final bool? selectAllOnFocus;

  @override
  State<MadarField> createState() => _MadarFieldState();
}

class _MadarFieldState extends State<MadarField>
    with EntranceFocus<MadarField> {
  FocusNode? _own;
  FocusNode get _focus => widget.focusNode ?? (_own ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChanged);
    if (widget.autofocus) focusAfterEntrance(_focus);
  }

  @override
  void dispose() {
    _cancelNudges();
    _focus.removeListener(_onFocusChanged);
    MadarKeyboardDone.release(_focus);
    _own?.dispose();
    super.dispose();
  }

  /// A PIN field disabled while it held the focus (the PIN being checked):
  /// a disabled field gives its focus up, so it takes it back once enabled,
  /// for the PIN typed again after a wrong one.
  bool _regainFocus = false;

  @override
  void didUpdateWidget(MadarField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.kind != MadarFieldKind.pin) return;
    if (oldWidget.enabled && !widget.enabled) {
      // Still focused here: the inner field lets go after this.
      _regainFocus = _focus.hasFocus;
    } else if (!oldWidget.enabled && widget.enabled && _regainFocus) {
      _regainFocus = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // Not over something opened meanwhile, nor from someone typing
        // elsewhere.
        if (!mounted ||
            !widget.enabled ||
            _focus.hasFocus ||
            madarTyping() ||
            !madarKeysReach(context, _focus)) {
          return;
        }
        _focus.requestFocus();
      });
    }
  }

  /// A digit from the keyboard ([MadarPinKeys]), on the end: a PIN is a row
  /// of digits, not text edited at a caret.
  void _pinDigit(String digit) {
    final text = widget.controller.text;
    final cap = widget.maxLength;
    if (cap != null && text.length >= cap) return;
    final next = text + digit;
    widget.controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    widget.onChanged?.call(next);
  }

  /// Backspace or Delete from the keyboard: the last digit.
  void _pinBackspace() {
    final text = widget.controller.text;
    if (text.isEmpty) return;
    final next = text.substring(0, text.length - 1);
    widget.controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    widget.onChanged?.call(next);
  }

  /// Two things happen when a field takes focus on a tablet, and both of them
  /// are about the keyboard that is on its way up.
  void _onFocusChanged() {
    if (!mounted) return;
    if (!_focus.hasFocus) {
      _cancelNudges();
      MadarKeyboardDone.release(_focus);
      return;
    }
    // 1. A number / decimal / phone pad has NO return key, so the app owes
    //    this field a Done bar of its own.
    if (widget.kind.needsDoneBar) MadarKeyboardDone.claim(_focus);
    // 2. The keyboard is about to cover the lower third of the screen. Bring
    //    the field into view AFTER the inset has landed — asking before it
    //    does scrolls against a viewport that has not shrunk yet, which is
    //    how a field ends up half under the keys.
    _scrollIntoViewAfterTheKeyboard();
  }

  /// Pending nudges, held so they can be cancelled: a field disposed while
  /// one is in flight must not leave a timer behind (nor scroll a tree that
  /// is gone).
  final List<Timer> _nudges = [];

  void _scrollIntoViewAfterTheKeyboard() {
    // The inset animates in; one frame is not enough, and there is no
    // "keyboard settled" callback. Nudging twice covers both the quick
    // hardware-keyboard case (no inset at all) and the software one; a third
    // time for a page that itself eases up over the keys
    // (`MadarKeyboardInset`: asked while it was still moving, the field came
    // to rest 7 points under them). Each is a no-op for a field in view.
    for (final delay in _keyboardNudges) {
      _nudges.add(
        Timer(delay, () {
          if (!mounted || !_focus.hasFocus) return;
          if (Scrollable.maybeOf(context) == null) return;
          if (!_hiddenByKeyboard(context)) return;
          Scrollable.ensureVisible(
            context,
            // Centre it: a field pinned to the very top of the viewport reads
            // as though the form above it is gone.
            alignment: 0.5,
            duration: MotionSpec.standardDuration,
            curve: MotionSpec.standardCurve,
          );
        }),
      );
    }
  }

  void _cancelNudges() {
    for (final t in _nudges) {
      t.cancel();
    }
    _nudges.clear();
  }

  /// The return key. A caller's choice wins; otherwise a field with a next
  /// one says "next", and the kind decides the rest.
  TextInputAction? get _action =>
      widget.textInputAction ??
      (widget.nextFocus != null
          ? TextInputAction.next
          : widget.kind.defaultAction);

  List<TextInputFormatter> get _formatters => [
    ...widget.kind.inputFormatters,
    if (widget.maxLength != null)
      LengthLimitingTextInputFormatter(widget.maxLength),
  ];

  /// Return pressed: hand on to the caller, then move to the next field if
  /// there is one and the caller did not take over.
  void _submit(String value) {
    widget.onSubmitted?.call(value);
    final next = widget.nextFocus;
    if (widget.onSubmitted != null) return;
    if (next != null) {
      next.requestFocus();
    } else {
      // On a computer, the main action of the form around it ([MadarEnterKey]).
      MadarEnterKey.of(context)?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final field = _buildField(context);
    // A PIN is typed through the one PIN keyboard handler, focused or not:
    // on a computer a click anywhere else takes the focus out of the field.
    if (widget.kind != MadarFieldKind.pin) return field;
    return MadarPinKeys(
      field: _focus,
      enabled: widget.enabled,
      onDigit: _pinDigit,
      onBackspace: _pinBackspace,
      onEnter: () => _submit(widget.controller.text),
      // On a computer the field leaves its caret and delete keys to it.
      child: madarOnDesktop
          ? Shortcuts(shortcuts: madarPinFieldKeys, child: field)
          : field,
    );
  }

  Widget _buildField(BuildContext context) {
    final colors = context.madarColors;
    final obscure = widget.obscure ?? widget.kind.obscures;
    final single = obscure || widget.maxLines == 1;
    // The whole box is the field: a tap on the currency or the glyph beside
    // the text, or on the padding, focuses it too, not only the figure.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: widget.enabled ? _focus.requestFocus : null,
      child: ListenableBuilder(
        listenable: _focus,
        builder: (context, _) {
          final focused = _focus.hasFocus && widget.enabled;
          final textStyle = MadarType.title.copyWith(
            fontWeight: FontWeight.w500,
            color: widget.enabled ? colors.textPrimary : colors.textMuted,
          );
          return AnimatedContainer(
            duration: MotionSpec.standardDuration,
            curve: MotionSpec.standardCurve,
            constraints: BoxConstraints(
              minHeight: Metrics.inputHeight,
              maxHeight: single ? Metrics.inputHeight : double.infinity,
            ),
            padding: EdgeInsetsDirectional.symmetric(
              horizontal: Space.lg,
              vertical: single ? 0 : Space.md,
            ),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(Radii.control),
              border: Border.all(
                color: focused ? colors.accent : colors.border,
              ),
              // A hard ring, not a glow: zero blur, a 3px spread of the wash.
              boxShadow: focused
                  ? [
                      BoxShadow(
                        color: colors.accentBg,
                        spreadRadius: _focusRing,
                      ),
                    ]
                  : null,
            ),
            child: Row(
              crossAxisAlignment: single
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              spacing: Space.md,
              children: [
                if (widget.glyph != null)
                  MadarGlyphIcon(
                    widget.glyph!,
                    color: focused ? colors.accent : colors.textMuted,
                  )
                else if (widget.icon != null)
                  MadarIcon(
                    widget.icon,
                    tint: focused ? colors.accent : colors.textMuted,
                    size: IconSize.lg,
                  ),
                Expanded(
                  child: Material(
                    type: MaterialType.transparency,
                    child: TextField(
                      controller: widget.controller,
                      focusNode: _focus,
                      selectAllOnFocus: widget.selectAllOnFocus,
                      enabled: widget.enabled,
                      onChanged: widget.onChanged,
                      onSubmitted: _submit,
                      obscureText: obscure,
                      // The kind answers unless the caller overrode it.
                      keyboardType:
                          widget.keyboardType ?? widget.kind.keyboardType,
                      textInputAction: _action,
                      autocorrect: widget.kind.autocorrect,
                      enableSuggestions: widget.kind.enableSuggestions,
                      textCapitalization: widget.kind.textCapitalization,
                      enableInteractiveSelection: widget.kind.allowsPaste,
                      inputFormatters: _formatters,
                      // A figure or a code is an LTR island whatever the script
                      // around it: "12.50" reorders in an Arabic line otherwise.
                      textDirection: widget.kind.forcesLtr
                          ? TextDirection.ltr
                          : null,
                      maxLines: single ? 1 : widget.maxLines,
                      cursorColor: colors.accent,
                      style: textStyle,
                      decoration: InputDecoration.collapsed(
                        hintText: widget.placeholder,
                        hintStyle: textStyle.copyWith(color: colors.textMuted),
                      ),
                    ),
                  ),
                ),
                ?widget.trailing,
              ],
            ),
          );
        },
      ),
    );
  }
}

/// THE amount field: 72 tall, the currency code set quietly ahead of a large
/// tabular figure. Same edge and ring as [MadarField].
class MadarAmountField extends StatefulWidget {
  const MadarAmountField({
    required this.amountMinor,
    required this.currencyCode,
    this.onAmountMinor,
    this.onAmount,
    this.autofocus = false,
    this.onSubmitted,
    this.focusNode,
    this.selectAllOnFocus,
    this.enabled = true,
    super.key,
  });

  /// Off, the figure is read and not typed: what it says is on its way.
  final bool enabled;

  /// See [MadarField.selectAllOnFocus]: false where a key typed outside the
  /// field starts the figure in it.
  final bool? selectAllOnFocus;

  /// The field's focus, when its owner moves it (a key that starts typing an
  /// amount). The field makes its own otherwise.
  final FocusNode? focusNode;

  /// Current value in minor units; null (or 0) shows the blank field.
  final int? amountMinor;

  /// Emitted on every edit, in minor units — a blank field is 0.
  final ValueChanged<int>? onAmountMinor;

  /// Emitted on every edit — a blank field is NULL, not 0. For a figure where
  /// "nothing typed yet" and "zero" mean different things (a drawer count).
  final ValueChanged<int?>? onAmount;

  /// ISO code shown ahead of the figure.
  final String currencyCode;

  /// Focuses once the route's entrance settles (never raw `autofocus`).
  final bool autofocus;

  /// The keyboard's done key.
  final ValueChanged<int>? onSubmitted;

  @override
  State<MadarAmountField> createState() => _MadarAmountFieldState();
}

class _MadarAmountFieldState extends State<MadarAmountField>
    with EntranceFocus<MadarAmountField> {
  /// An amount is a decimal figure: the decimal pad, digits and one
  /// separator, Arabic-Indic digits folded to ASCII, LTR — and, because that
  /// keyboard has no return key, a Done bar.
  static const MadarFieldKind _kind = MadarFieldKind.decimal;

  late final TextEditingController _controller = TextEditingController(
    text: _textFor(widget.amountMinor),
  );

  static String _textFor(int? minor) =>
      minor == null || minor == 0 ? '' : minorToText(minor);
  // The owner's node when it gave one (kept for the field's life), else ours.
  late final FocusNode _focus = widget.focusNode ?? FocusNode();

  /// The last amount this field and its owner agreed on. Set in initState,
  /// never lazily: a `late` initialiser here is first evaluated inside
  /// didUpdateWidget, where `widget` is already the NEW widget, so a value
  /// that arrives after mount (the open-shift carry-over) compares equal to
  /// itself and never reaches the text.
  late int? _lastEmitted;

  @override
  void initState() {
    super.initState();
    _lastEmitted = widget.amountMinor;
    _focus.addListener(_onFocusChanged);
    // Never raw `autofocus: true` — on iPad it races the route transition and
    // wedges the text-input connection, after which EVERY later tap on ANY
    // field does nothing.
    if (widget.autofocus) focusAfterEntrance(_focus);
  }

  /// The decimal pad has no return key, so this field owes the person a Done
  /// bar, and the keyboard it raises will cover the Charge / Save button
  /// under it unless the field is scrolled into view once the inset lands.
  void _onFocusChanged() {
    if (!mounted) return;
    if (!_focus.hasFocus) {
      _cancelNudges();
      MadarKeyboardDone.release(_focus);
      return;
    }
    MadarKeyboardDone.claim(_focus);
    for (final delay in _keyboardNudges) {
      _nudges.add(
        Timer(delay, () {
          if (!mounted || !_focus.hasFocus) return;
          if (Scrollable.maybeOf(context) == null) return;
          if (!_hiddenByKeyboard(context)) return;
          Scrollable.ensureVisible(
            context,
            alignment: 0.5,
            duration: MotionSpec.standardDuration,
            curve: MotionSpec.standardCurve,
          );
        }),
      );
    }
  }

  /// Pending nudges, cancelled on dispose — see `_MadarFieldState._nudges`.
  final List<Timer> _nudges = [];

  void _cancelNudges() {
    for (final t in _nudges) {
      t.cancel();
    }
    _nudges.clear();
  }

  @override
  void didUpdateWidget(MadarAmountField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.amountMinor != _lastEmitted) {
      final text = _textFor(widget.amountMinor);
      // The caret after the figure: an amount started from outside (a digit
      // key pressed with the field not yet focused) is typed on from its end.
      _controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      _lastEmitted = widget.amountMinor;
    }
  }

  @override
  void dispose() {
    _cancelNudges();
    _focus.removeListener(_onFocusChanged);
    MadarKeyboardDone.release(_focus);
    _controller.dispose();
    if (widget.focusNode == null) _focus.dispose();
    super.dispose();
  }

  void _changed(String value) {
    final minor = amountTextToMinor(value);
    // What the owner is told and hands back: a lone point is 0 to it, and must
    // not read as a new amount that empties the field.
    _lastEmitted = widget.onAmount == null ? (minor ?? 0) : minor;
    widget.onAmount?.call(minor);
    widget.onAmountMinor?.call(minor ?? 0);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    // The whole box is the field: a tap on the currency or the glyph beside
    // the text, or on the padding, focuses it too, not only the figure.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: _focus.requestFocus,
      child: ListenableBuilder(
        listenable: _focus,
        builder: (context, _) {
          final focused = _focus.hasFocus;
          return AnimatedContainer(
            duration: MotionSpec.standardDuration,
            curve: MotionSpec.standardCurve,
            height: Metrics.amountFieldHeight,
            padding: const EdgeInsetsDirectional.symmetric(
              horizontal: Space.card,
            ),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: focused ? colors.accent : colors.border,
              ),
              boxShadow: focused
                  ? [
                      BoxShadow(
                        color: colors.accentBg,
                        spreadRadius: _focusRing,
                      ),
                    ]
                  : null,
            ),
            child: Row(
              spacing: Space.md,
              children: [
                Text(
                  MadarFormat.currencyLabel(
                    widget.currencyCode,
                    locale: MadarFormat.localeOf(context),
                  ),
                  style: MadarType.title.copyWith(color: colors.textMuted),
                ),
                Expanded(
                  child: Material(
                    type: MaterialType.transparency,
                    child: TextField(
                      controller: _controller,
                      focusNode: _focus,
                      readOnly: !widget.enabled,
                      selectAllOnFocus: widget.selectAllOnFocus,
                      onChanged: _changed,
                      onSubmitted: (v) {
                        final submitted = widget.onSubmitted;
                        if (submitted != null) {
                          submitted(textToMinor(v));
                        } else {
                          // On a computer, the form's main action.
                          MadarEnterKey.of(context)?.call();
                        }
                      },
                      cursorColor: colors.accent,
                      // Figures are LTR islands, whatever the script around them.
                      textDirection: TextDirection.ltr,
                      keyboardType: _kind.keyboardType,
                      // Folds ٠-٩ / ۰-۹ to ASCII as they are typed and keeps
                      // one separator: an amount entered on an Arabic iPad used
                      // to parse as nothing and leave the field silently empty.
                      inputFormatters: _kind.inputFormatters,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: MadarType.moneyDisplay.copyWith(
                        fontSize: 28,
                        color: colors.textPrimary,
                      ),
                      decoration: InputDecoration.collapsed(
                        hintText: '0.00',
                        hintStyle: MadarType.moneyDisplay.copyWith(
                          fontSize: 28,
                          color: colors.textMuted,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Typed major-unit text to minor units. Tolerates whatever a keyboard hands
/// over — grouping marks, a stray currency glyph — by keeping only digits and
/// the decimal point (a lone comma is one: [MadarDigitsFormatter.commaAsDecimal]).
int textToMinor(String s) {
  final cleaned = String.fromCharCodes(
    MadarDigitsFormatter.commaAsDecimal(
      s,
    ).codeUnits.where((u) => (u >= 0x30 && u <= 0x39) || u == 0x2E),
  );
  final major = double.tryParse(cleaned) ?? 0;
  return (major * 100).round();
}

/// Like [textToMinor], but a field with no digits in it is null — blank is
/// not zero.
int? amountTextToMinor(String s) =>
    s.codeUnits.any((u) => u >= 0x30 && u <= 0x39) ? textToMinor(s) : null;

/// Minor units to the editable major-unit text ("12.50", whole "12").
String minorToText(int minor) {
  if (minor % 100 == 0) return '${minor ~/ 100}';
  return (minor / 100).toStringAsFixed(2);
}

// ── Card, row, section header, hairline ──────────────────────────────────

/// THE card: surface fill, a 1px light edge, 16px corners, a 20px inset. No
/// shadow — the edge does the work.
///
/// Takes either a single [child] or a stacked [children] list. Pass [flush]
/// for a zero-inset card whose children own their own padding — a list of
/// [MadarRow]s whose hairlines must reach the edge — which also clips them to
/// the corner radius so a row's fill cannot square off the card.
class MadarCard extends StatelessWidget {
  const MadarCard({
    required Widget this.child,
    this.padding,
    this.flush = false,
    this.clip = false,
    this.onTap,
    this.selected = false,
    super.key,
  }) : children = null,
       spacing = 0;

  const MadarCard.column({
    required List<Widget> this.children,
    this.spacing = Space.md,
    this.padding,
    this.flush = false,
    this.clip = false,
    this.onTap,
    this.selected = false,
    super.key,
  }) : child = null;

  final Widget? child;
  final List<Widget>? children;

  /// Gap between [children]. Ignored when [flush].
  final double spacing;

  /// Inset override. Defaults to [Space.card], or zero when [flush].
  final EdgeInsetsGeometry? padding;

  /// Zero inset, zero spacing, clipped — the children own both.
  final bool flush;

  /// Clip the content to the corner radius (implied by [flush]).
  final bool clip;

  /// Makes the whole card a press target (a queue card, a menu tile).
  final VoidCallback? onTap;

  /// A 2px ink edge — the tile that is in the cart, the method that is
  /// chosen.
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final radius = BorderRadius.circular(Radii.card);
    final list = children;
    var content = list == null
        ? child!
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: flush ? 0 : spacing,
            children: list,
          );
    final inset =
        padding ??
        (flush
            ? EdgeInsetsDirectional.zero
            : const EdgeInsetsDirectional.all(Space.card));
    if (inset != EdgeInsetsDirectional.zero) {
      content = Padding(padding: inset, child: content);
    }
    if (flush || clip) {
      content = ClipRRect(borderRadius: radius, child: content);
    }
    Widget card = DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: radius,
        border: Border.all(
          color: selected ? colors.accent : colors.borderLight,
          width: selected ? 2 : 1,
        ),
      ),
      child: content,
    );
    if (onTap != null) {
      card = TactileScale(onTap: onTap, child: card);
    }
    return card;
  }
}

/// A pressed row's scale — shallower than a card's.
const double _rowPressScale = 0.985;

/// THE row: 64 tall, a title with an optional second line, an optional
/// leading glyph or state bar, an optional trailing figure and a disclosure
/// chevron when it goes somewhere. Rows stack inside a flush [MadarCard]
/// with a [MadarHairline] between them.
///
/// The [bar] is the 4px stripe at the start edge that carries a table's or
/// a bill's state ("▌T5") — the row's colour lives there and nowhere else,
/// so a list of twenty rows is not twenty tinted cards.
class MadarRow extends StatelessWidget {
  const MadarRow({
    required this.title,
    this.subtitle,
    this.subtitleLines = 1,
    this.glyph,
    this.leading,
    this.bar,
    this.value,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.chevron,
    this.dense = false,
    this.titleStyle,
    this.below,
    super.key,
  });

  /// Already-localised. Ellipsised on one line.
  final String title;

  /// Meta under the title — who, when, how much.
  final String? subtitle;

  /// How many lines [subtitle] may take before it is cut.
  final int subtitleLines;

  /// Anything under the second line, never cut (a booked guest's own notes).
  final Widget? below;

  /// A leading glyph in the secondary text colour.
  final MadarGlyph? glyph;

  /// Any leading widget (an avatar, a count disc) when a glyph is not it.
  final Widget? leading;

  /// The state stripe's colour. `null` draws none.
  final Color? bar;

  /// A figure at the end — an amount, a time — set as given. Use [MoneyText]
  /// for money.
  final Widget? value;

  /// Anything else at the end (a chip, a small button). After [value].
  final Widget? trailing;

  /// Makes the row a press target. A tappable row shows a chevron unless
  /// [chevron] says otherwise.
  final VoidCallback? onTap;

  /// Optional long press — the preview behind a row whose tap commits.
  /// The tap must still stand alone; nothing may live only behind this.
  final VoidCallback? onLongPress;

  /// Force the disclosure chevron on or off.
  final bool? chevron;

  /// 56 tall instead of 64 — a settings list, a receipt's lines.
  final bool dense;

  /// Override the title style (a mono ref, a struck-through voided line).
  final TextStyle? titleStyle;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final showChevron = chevron ?? onTap != null;
    Widget row = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: dense ? Metrics.tableRowHeight : Metrics.rowHeight,
      ),
      child: Row(
        children: [
          // The stripe itself is painted by the Stack below so it spans the
          // row's full height without an IntrinsicHeight — which a row
          // holding a MadarButton (a LayoutBuilder) cannot answer.
          SizedBox(width: bar != null ? Space.lg : Space.card),
          if (glyph != null) ...[
            MadarIconTile(glyph!),
            const SizedBox(width: Space.md),
          ] else if (leading != null) ...[
            leading!,
            const SizedBox(width: Space.lg),
          ],
          Expanded(
            child: Padding(
              padding: const EdgeInsetsDirectional.symmetric(
                vertical: Space.sm,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MadarClippedText(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        titleStyle ??
                        MadarType.title.copyWith(color: colors.textPrimary),
                  ),
                  if (subtitle != null)
                    MadarClippedText(
                      subtitle!,
                      maxLines: subtitleLines,
                      overflow: TextOverflow.ellipsis,
                      style: MadarType.bodySm.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  if (below != null)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(top: Space.xs),
                      child: below,
                    ),
                ],
              ),
            ),
          ),
          if (value != null) ...[
            const SizedBox(width: Space.lg),
            DefaultTextStyle.merge(
              style: MadarType.money.copyWith(color: colors.textPrimary),
              child: value!,
            ),
          ],
          if (trailing != null) ...[const SizedBox(width: Space.lg), trailing!],
          if (showChevron) ...[
            const SizedBox(width: Space.md),
            MadarGlyphIcon(
              MadarGlyph.chevronForward,
              size: IconSize.md,
              color: colors.textMuted,
            ),
          ],
          const SizedBox(width: Space.card),
        ],
      ),
    );
    if (bar != null) {
      row = Stack(
        children: [
          PositionedDirectional(
            start: 0,
            top: 0,
            bottom: 0,
            child: SizedBox(
              width: _rowBarWidth,
              child: ColoredBox(color: bar!),
            ),
          ),
          row,
        ],
      );
    }
    if (onTap == null && onLongPress == null) return row;
    // The row's own long press is spoken for: a cut title under it must not
    // take the press for its hint.
    if (onLongPress != null) row = MadarHoldHints.off(child: row);
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap == null
            ? null
            : () {
                MadarHaptics.selection();
                onTap!();
              },
        onLongPress: onLongPress == null
            ? null
            : () {
                MadarHaptics.impact();
                onLongPress!();
              },
        // The press the pre-rebuild settings, sync and incoming rows had —
        // shallow, because a full-width row at the card's 0.97 lurches.
        child: MadarTapOwned(
          child: TactileScale(scale: _rowPressScale, haptic: false, child: row),
        ),
      ),
    );
  }
}

/// The still tile a row's or a heading's glyph sits in: 36 square on the sunk
/// grey. It names what the row is about; it is not pressed (that is
/// [MadarGlyphTile]).
class MadarIconTile extends StatelessWidget {
  const MadarIconTile(
    this.glyph, {
    this.tone = MadarTone.neutral,
    this.large = false,
    super.key,
  });

  final MadarGlyph glyph;

  /// Tints the tile where the glyph carries a state.
  final MadarTone tone;

  /// 48 with a bigger glyph, at the head of a card.
  final bool large;

  /// The tile's side in a row.
  static const double side = 36;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return Container(
      width: large ? Metrics.toolHeight : side,
      height: large ? Metrics.toolHeight : side,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: tone.tint(colors),
        borderRadius: BorderRadius.circular(large ? Radii.control : Radii.sm),
      ),
      child: MadarGlyphIcon(
        glyph,
        size: large ? IconSize.xl : IconSize.md,
        color: tone.color(colors),
      ),
    );
  }
}

/// THE section header: a 16-semibold line in the primary text, sentence case,
/// with a small muted glyph and an optional end-aligned affordance.
class MadarSectionHeader extends StatelessWidget {
  const MadarSectionHeader({
    required this.text,
    this.icon,
    this.glyph,
    this.trailing,
    this.tick = true,
    super.key,
  });

  /// Label, as written.
  final String text;

  /// Legacy SF-Symbol glyph ahead of the label.
  final String? icon;

  /// A small glyph ahead of the label.
  final MadarGlyph? glyph;

  /// Optional end-aligned affordance (a count, a "see all").
  final Widget? trailing;

  /// Accepted for compatibility; the v2 header draws no tick.
  final bool tick;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    // A FLOOR, not a fixed height. This was SizedBox(height: 20), sized for
    // the label alone — so every section header carrying a [trailing] action
    // clamped that control to 20px. A 44pt compact button came out 20 tall
    // and under a finger it read as broken, which is exactly what it was.
    // The label still never renders shorter than 24, so headers with no
    // action all space alike.
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 24),
      child: Row(
        spacing: 10,
        children: [
          if (glyph != null)
            MadarGlyphIcon(glyph!, size: IconSize.md, color: colors.textMuted)
          else if (icon != null)
            MadarIcon(icon, tint: colors.textMuted),
          Expanded(
            child: MadarClippedText(
              labelCase(text),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MadarType.title.copyWith(color: colors.textPrimary),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// THE hairline: a one-pixel rule. [MadarHairline.row] is the light one
/// between rows inside a card; the default is the full border weight between
/// blocks on the paper.
class MadarHairline extends StatelessWidget {
  const MadarHairline({this.inset = 0, this.light = false, super.key});

  /// The light rule between two [MadarRow]s in a flush card.
  const MadarHairline.row({this.inset = 0, super.key}) : light = true;

  /// Start/end inset, for a rule that stops short of a card's edge.
  final double inset;

  /// The quieter `borderLight` tone — separating rows INSIDE a card, where
  /// the full border weight would out-shout the card's own edge.
  final bool light;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsetsDirectional.symmetric(horizontal: inset),
      child: ColoredBox(
        color: light
            ? context.madarColors.borderLight
            : context.madarColors.border,
        child: const SizedBox(height: 1, width: double.infinity),
      ),
    );
  }
}

// ── Chip, segment, tag, stepper ──────────────────────────────────────────

/// THE chip: a 44 pill, card white with a hairline; on, it fills with ink. A category,
/// a filter, a reason. [MadarChip.tile] is the squarer 52 version that
/// carries a figure — a party size, a minute count — and fills INK when on,
/// because choosing a number is choosing, not filtering.
class MadarChip extends StatelessWidget {
  const MadarChip({
    required this.label,
    required this.onTap,
    this.selected = false,
    this.glyph,
    this.count,
    this.enabled = true,
    super.key,
  }) : _tile = false;

  const MadarChip.tile({
    required this.label,
    required this.onTap,
    this.selected = false,
    this.enabled = true,
    super.key,
  }) : glyph = null,
       count = null,
       _tile = true;

  final String label;
  final VoidCallback onTap;
  final bool selected;

  /// Leading glyph (a bag on "Parked").
  final MadarGlyph? glyph;

  /// A trailing figure, mono ("Parked 2").
  final int? count;
  final bool enabled;
  final bool _tile;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final (Color fill, Color fg) = _tile
        ? (
            selected ? colors.accent : colors.surface,
            selected ? colors.textOnAccent : colors.textSecondary,
          )
        : (
            selected ? _inkFill(context, colors) : colors.surface,
            selected ? Colors.white : colors.textSecondary,
          );
    final style = _tile
        ? MadarType.numLg.copyWith(fontSize: 17, color: fg)
        : MadarType.buttonSm.copyWith(color: fg);

    Widget chip = AnimatedContainer(
      duration: MotionSpec.standardDuration,
      curve: MotionSpec.standardCurve,
      height: _tile ? Metrics.chipTileHeight : Metrics.chipHeight,
      constraints: BoxConstraints(
        minWidth: _tile ? Metrics.chipTileMinWidth : 0,
      ),
      padding: EdgeInsetsDirectional.symmetric(horizontal: _tile ? 14 : 18),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(_tile ? Radii.control : Radii.pill),
      ),
      foregroundDecoration: selected
          ? null
          : _quietEdge(colors, _tile ? Radii.control : Radii.pill),
      // The label gives way (ellipsis) where the chip's box is bounded — a
      // note chip in a 300-wide cart — and takes its natural width where it
      // is not (a horizontal strip). A Flexible under an unbounded width
      // would throw, so the box decides.
      child: LayoutBuilder(
        builder: (context, c) {
          final text = MadarClippedText(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          );
          return Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: Space.sm,
            children: [
              if (glyph != null)
                MadarGlyphIcon(glyph!, size: IconSize.md, color: fg),
              if (c.hasBoundedWidth) Flexible(child: text) else text,
              if (count != null)
                Text(
                  '$count',
                  textDirection: TextDirection.ltr,
                  style: MadarType.numMd.copyWith(color: fg),
                ),
            ],
          );
        },
      ),
    );
    if (!enabled) {
      chip = Opacity(opacity: Opacities.disabled, child: chip);
    } else {
      chip = TactileScale(onTap: onTap, child: chip);
    }
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      child: chip,
    );
  }
}

/// One option in a [MadarSegmented].
@immutable
class MadarSegmentItem<T> {
  const MadarSegmentItem(
    this.value,
    this.label, {
    this.count,
    this.glyph,
    this.key,
  });

  final T value;
  final String label;

  /// The segment's own key (a test finds one segment by it).
  final Key? key;

  /// A count in the label ("Bills 3"), mono.
  final int? count;
  final MadarGlyph? glyph;
}

/// THE toggle: a sunk track holding the choices, the chosen one a filled ink
/// pill (the dashboard's segmented control). Plan / List; Bills / Online /
/// Kitchen. Each choice is a whole 44 button, so the track is a full touch
/// target however narrow the row.
class MadarSegmented<T> extends StatelessWidget {
  const MadarSegmented({
    required this.items,
    required this.value,
    required this.onChanged,
    this.glyphOnly = false,
    this.style = MadarSegmentStyle.buttons,
    this.enabled = true,
    super.key,
  });

  final List<MadarSegmentItem<T>> items;
  final T value;
  final ValueChanged<T> onChanged;

  /// False locks the choice: the chosen segment still reads chosen, the
  /// others dim and no tap changes it (a setting the plan holds fixed).
  final bool enabled;

  /// An ink pill on the track (the default), or a white thumb.
  final MadarSegmentStyle style;

  /// Glyphs only, for a toggle that must fit a narrow column (the cart's
  /// Pickup / Dine in under 320). Each segment's label becomes its tooltip,
  /// and so what a screen reader says; a segment with no glyph keeps its
  /// label.
  final bool glyphOnly;

  @override
  Widget build(BuildContext context) {
    if (style == MadarSegmentStyle.track) return _track(context);
    return Container(
      height: Metrics.segmentHeight,
      padding: const EdgeInsets.all(_pillInset),
      decoration: BoxDecoration(
        color: context.madarColors.surfaceAlt,
        borderRadius: BorderRadius.circular(Radii.control),
      ),
      child: Row(
        spacing: _pillInset,
        children: [
          for (final item in items)
            Expanded(
              key: item.key,
              child: Semantics(
                selected: item.value == value,
                child: MadarButton(
                  label: glyphOnly && item.glyph != null ? '' : item.label,
                  tooltip: glyphOnly && item.glyph != null ? item.label : null,
                  glyph: item.glyph,
                  // The count rides the button's own trailing slot rather than
                  // being glued onto the label — it stays mono, and the label
                  // stays the label for anything reading the screen.
                  trailing: item.count == null
                      ? null
                      : Text('${item.count}', style: MadarType.numMd),
                  variant: item.value == value
                      ? MadarButtonVariant.primary
                      : MadarButtonVariant.ghost,
                  muted: true,
                  size: MadarButtonSize.compact,
                  enabled: enabled || item.value == value,
                  onTap: () {
                    if (!enabled || item.value == value) return;
                    onTap(item.value);
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }

  void onTap(T v) => onChanged(v);

  /// The sunk track: 48 tall, the chosen segment a white thumb with a soft
  /// shadow and ink words, the others quiet. No fill shouts which is on —
  /// the cart's Pickup / Dine in is a setting, not an action.
  Widget _track(BuildContext context) {
    final colors = context.madarColors;
    final shadow = colors.chrome;
    return Container(
      height: Metrics.segmentHeight,
      padding: const EdgeInsetsDirectional.all(Space.xs),
      decoration: BoxDecoration(
        color: colors.surfaceAlt,
        borderRadius: BorderRadius.circular(Radii.control),
      ),
      child: Row(
        spacing: Space.xs,
        children: [
          for (final item in items)
            Expanded(
              key: item.key,
              child: Builder(
                builder: (context) {
                  final on = item.value == value;
                  final fg = on
                      ? colors.accent
                      : enabled
                      ? colors.textSecondary
                      : colors.textMuted;
                  final words = !glyphOnly || item.glyph == null;
                  Widget face = AnimatedContainer(
                    duration: MotionSpec.standardDuration,
                    curve: MotionSpec.standardCurve,
                    alignment: Alignment.center,
                    padding: const EdgeInsetsDirectional.symmetric(
                      horizontal: Space.xs,
                    ),
                    decoration: BoxDecoration(
                      color: on
                          ? colors.surface
                          : colors.surface.withValues(alpha: 0),
                      borderRadius: BorderRadius.circular(_thumbRadius),
                      boxShadow: on
                          ? [
                              BoxShadow(
                                color: shadow.withValues(alpha: 0.14),
                                offset: const Offset(0, 1),
                                blurRadius: 2,
                              ),
                              BoxShadow(
                                color: shadow.withValues(alpha: 0.06),
                                offset: const Offset(0, 1),
                                blurRadius: 1,
                              ),
                            ]
                          : null,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: Space.sm,
                      children: [
                        if (item.glyph case final g?)
                          MadarGlyphIcon(g, size: IconSize.md, color: fg),
                        if (words)
                          Flexible(
                            child: MadarClippedText(
                              item.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MadarType.buttonSm.copyWith(color: fg),
                            ),
                          ),
                      ],
                    ),
                  );
                  face = GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: on || !enabled
                        ? null
                        : () {
                            MadarHaptics.selection();
                            onTap(item.value);
                          },
                    child: MadarTapOwned(child: face),
                  );
                  if (!words) {
                    // Hold to read: a glyph-only segment says its word.
                    face = Tooltip(
                      message: item.label,
                      triggerMode: TooltipTriggerMode.longPress,
                      excludeFromSemantics: true,
                      child: face,
                    );
                  }
                  return Semantics(
                    button: true,
                    selected: on,
                    label: words ? null : item.label,
                    child: face,
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// The ink pill's inset in its track: a compact button in a
/// [Metrics.segmentHeight] track.
const double _pillInset = 2;

/// The track's thumb sits [Space.xs] inside a [Radii.control] track, one
/// point rounder than the inset would give, so it reads soft.
const double _thumbRadius = Radii.control - Space.xs + 1;

/// How a [MadarSegmented] is drawn.
enum MadarSegmentStyle {
  /// The chosen segment a filled ink pill.
  buttons,

  /// A sunk track with a white thumb under the chosen segment.
  track,
}

/// THE tag: a 26px pill, a state word on its tone's wash — New, Ready,
/// Queued, Voided — with an optional glyph. It names a state; it is not
/// pressed.
class MadarTag extends StatelessWidget {
  const MadarTag({
    required this.label,
    this.tone = MadarTone.neutral,
    this.glyph,
    super.key,
  });

  final String label;
  final MadarTone tone;
  final MadarGlyph? glyph;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final fg = tone.onTint(colors);
    return Container(
      height: Metrics.tagHeight,
      padding: const EdgeInsetsDirectional.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: tone.tint(colors),
        borderRadius: BorderRadius.circular(Radii.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          if (glyph != null)
            MadarGlyphIcon(glyph!, size: IconSize.xs, color: fg),
          // Flexible, because a tag is a LABEL and a label has no say in how
          // much room the column it lands in can spare. "OFFLINE PRICE" in a
          // 144px column wanted 172 and overflowed the sale panel — the tag
          // is not the thing that should win that argument, and clipping a
          // word beats a black-and-yellow stripe across a real screen.
          Flexible(
            child: MadarClippedText(
              labelCase(label),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              softWrap: false,
              style: MadarType.label.copyWith(
                color: fg,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// THE stepper: − figure + on a 40 sunk track. A line's quantity.
class MadarStepper extends StatelessWidget {
  const MadarStepper({
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max,
    this.decrementLabel,
    this.incrementLabel,
    this.dense = false,
    super.key,
  });

  final int value;
  final ValueChanged<int> onChanged;
  final int min;
  final int? max;

  /// 36 tall with narrower keys — a cart line, where the name needs the
  /// width more than the keys do.
  final bool dense;

  /// Screen-reader labels for the two keys, already localised.
  final String? decrementLabel;
  final String? incrementLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final canDown = value > min;
    final canUp = max == null || value < max!;
    final side = dense ? Metrics.stepperDense : Metrics.stepper;
    Widget key(
      MadarGlyph glyph, {
      required bool enabled,
      required VoidCallback onTap,
      String? label,
    }) {
      final face = SizedBox(
        width: dense ? Metrics.stepperDenseKey : side,
        height: side,
        child: Center(
          child: MadarGlyphIcon(
            glyph,
            size: dense ? IconSize.sm : IconSize.md,
            color: enabled ? colors.textPrimary : colors.textMuted,
          ),
        ),
      );
      return Semantics(
        button: true,
        enabled: enabled,
        label: label,
        // The deeper key press, like the PIN pad. This is the control a
        // teller taps most often while building a round and it was the one
        // that shipped with no press feedback at all — the old StepButton it
        // replaced had it, and the replacement quietly did not.
        child: enabled
            ? TactileScale(
                scale: MotionSpec.pressScaleKey,
                haptic: false,
                onTap: () {
                  MadarHaptics.selection();
                  onTap();
                },
                child: face,
              )
            : face,
      );
    }

    return Container(
      height: side,
      decoration: BoxDecoration(
        color: colors.surfaceAlt,
        borderRadius: BorderRadius.circular(Radii.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          key(
            MadarGlyph.minus,
            enabled: canDown,
            onTap: () => onChanged(value - 1),
            label: decrementLabel,
          ),
          SizedBox(
            width: dense ? Metrics.stepperDenseValue : 32,
            // A three-figure count scales down in place: the stepper keeps
            // its width, so a line's row never reflows under the thumb.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '$value',
                textAlign: TextAlign.center,
                textDirection: TextDirection.ltr,
                style: (dense ? MadarType.num : MadarType.numLg).copyWith(
                  color: colors.textPrimary,
                ),
              ),
            ),
          ),
          key(
            MadarGlyph.plus,
            enabled: canUp,
            onTap: () => onChanged(value + 1),
            label: incrementLabel,
          ),
        ],
      ),
    );
  }
}
