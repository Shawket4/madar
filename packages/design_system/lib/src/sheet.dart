import 'dart:async';
import 'dart:math' as math;

import 'package:design_system/src/panel.dart';
import 'package:design_system/src/responsive.dart';
import 'package:design_system/src/scrim.dart';
import 'package:design_system/src/tokens/colors.dart';
import 'package:design_system/src/tokens/dimens.dart';
import 'package:design_system/src/tokens/elevation.dart';
import 'package:design_system/src/tokens/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

/// How tall the sheet card may grow — mirrors the natives' `SheetSize`
/// (MadarSheet.kt / MadarSheet.swift). Fractions are of the available
/// container height (minus the keyboard inset).
enum SheetSize {
  /// Fills ~88% of the container — the default for medium sheets.
  auto(0.88),

  /// Reaches ~94% — big sheets (checkout / tender).
  large(0.94),

  /// Hugs its content up to a 92% cap and scrolls only on overflow —
  /// item customize sheets that must not stretch into a tall empty
  /// void.
  hug(0.92);

  const SheetSize(this.heightFraction);

  /// Height cap as a fraction of the available container height.
  final double heightFraction;
}

/// Presents [builder] in the Madar modal bottom sheet — THE shared
/// presenter every sheet in the app uses.
///
/// Anatomy: a bottom-anchored surface card with [Radii.sheet] top corners,
/// a 1px `borderLight` border, the modal shadow, a centered width cap (600
/// on a tablet — the sheet never spans an iPad), and a drag handle; behind
/// it a black scrim at [Opacities.scrim]. On a phone the cap is moot and
/// the sheet is full width. The card slides in on the sheet spring while the
/// scrim fades in over [MotionSpec.standardDuration].
///
/// ON A TABLET AND ANYTHING BIGGER the same call opens a centred POP-UP
/// instead: the card floats in the middle of the window on all four round
/// corners, with no handle, fading and scaling in as the Charge pop-up does.
/// It hugs its content when the sheet does, and is otherwise as tall as the
/// window allows up to [popupMaxHeight]. A card rising from the bottom edge
/// is a phone's gesture; on a wide screen it lands far from the hand and
/// reads as a strip glued to the edge. Callers do not choose: the window
/// does ([MadarLayout]).
///
/// Dismissal — tap the scrim, drag the handle down past 28% of the
/// sheet height (a phone), press Escape or system back, or call
/// `Navigator.of(context).maybePop(result)` from the content — always
/// animates the card out first; the route only completes (and the
/// returned future resolves) after [MotionSpec.sheetDismissDelay], so
/// there is no hard cut.
///
/// The sheet is keyboard-aware: it rises above the view insets and its
/// height cap shrinks with them.
///
/// ```dart
/// final tender = await showMadarSheet<Tender>(
///   context,
///   size: SheetSize.large,
///   builder: (context) => const LoyaltyAwardSheet(),
/// );
/// ```
Future<T?> showMadarSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  SheetSize size = SheetSize.auto,
  double maxWidth = Responsive.sheetMaxWidth,
  MadarSheetTone tone = MadarSheetTone.surface,
}) {
  // Under a panel host (the Sell screen's Fast mode) the sheet opens in
  // the panel, in place of what it shows (panel.dart).
  final hosted = MadarPanelHost.maybeOf(
    context,
  )?.present<T>(context, builder: builder, tone: tone);
  if (hosted != null) return hosted;
  // A surface, not a page: the root navigator, over the whole window and
  // its chrome (tab_stack.dart).
  return Navigator.of(context, rootNavigator: true).push(
    MadarSheetRoute<T>(
      builder: builder,
      size: size,
      maxWidth: maxWidth,
      tone: tone,
    ),
  );
}

/// Closing a sheet (or drawer) from its content, ALWAYS with the slide-out.
///
/// `Navigator.of(context).pop()` removes a Madar sheet route with no exit
/// animation (its route transition is zero-length; the page drives the
/// springs). Use [MadarSheet.close] instead — it runs the same dismissal as a
/// scrim tap and resolves the presenter's future with `result` once the card
/// is off-screen. Outside a Madar surface it falls back to `maybePop`.
abstract final class MadarSheet {
  /// Animates the nearest enclosing sheet / drawer out, then pops [result].
  static void close<T>(BuildContext context, [T? result]) {
    DismissibleSurface? surface;
    context.visitAncestorElements((element) {
      if (element is StatefulElement && element.state is DismissibleSurface) {
        surface = element.state as DismissibleSurface;
        return false;
      }
      return true;
    });
    if (surface case final s?) {
      s.dismissWith(result);
    } else {
      // The caller's own route, not whatever was opened over it meanwhile.
      final route = ModalRoute.of(context);
      if (route == null || route.isCurrent) {
        Navigator.of(context).maybePop(result);
      } else if (route.isActive) {
        route.navigator?.removeRoute(route, result);
      }
    }
  }
}

/// The tallest a pop-up that does not hug its content may stand.
const double popupMaxHeight = 760;

/// The clear margin a pop-up keeps from every edge of the window.
const double _popupMargin = Space.xl;

/// What a sheet's card is filled with: the raised [surface] (default), or
/// the page [ground] for content that is itself laid out like a page (the
/// phone's cart).
enum MadarSheetTone { surface, ground }

/// A surface page that knows how to animate itself out — see [MadarSheet].
abstract interface class DismissibleSurface {
  /// Plays the exit and pops the route with [result].
  void dismissWith(Object? result);
}

/// The custom [ModalRoute] behind [showMadarSheet].
///
/// It owns its springs: the route's own transitions are zero-length and
/// the page drives the slide with [MotionSpec.sheet] simulations, which
/// is why this is not built on `showModalBottomSheet`.
class MadarSheetRoute<T> extends ModalRoute<T> {
  /// Creates the sheet route. Prefer [showMadarSheet].
  MadarSheetRoute({
    required this.builder,
    this.size = SheetSize.auto,
    this.maxWidth = Responsive.sheetMaxWidth,
    this.tone = MadarSheetTone.surface,
    super.settings,
  });

  /// The card's fill — the handle strip included, so it never shows a band
  /// of a different colour above content painted on the page ground.
  final MadarSheetTone tone;

  /// Builds the sheet content, laid out below the drag handle.
  final WidgetBuilder builder;

  /// Height behavior of the card.
  final SheetSize size;

  /// Centered width cap of the card.
  final double maxWidth;

  /// This sheet's stake in the shared dim (scrim.dart). Taken when the route
  /// is installed, given back the moment it starts to leave.
  ScrimClaim get scrimClaim => _scrimClaim ??= ScrimClaim.claim();
  ScrimClaim? _scrimClaim;

  @override
  void install() {
    _scrimClaim ??= ScrimClaim.claim(); // Before the first frame.
    super.install();
  }

  @override
  bool didPop(T? result) {
    // A bare Navigator.pop lands here without the page's own dismiss — the
    // dim must still be handed on before the caller's future resolves.
    scrimClaim.release();
    return super.didPop(result);
  }

  @override
  void dispose() {
    scrimClaim.dispose();
    super.dispose();
  }

  @override
  Color? get barrierColor => null; // The page draws its own scrim.

  @override
  bool get barrierDismissible => false;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  bool get opaque => false;

  @override
  Duration get transitionDuration => Duration.zero;

  /// The card leaves on its own springs BEFORE the pop; what this carries is
  /// the dim's fade AFTER it. The dim stays down until the route is popped,
  /// so the surface pushed the instant this one's future resolves takes it
  /// over at full strength (scrim.dart) — no undimmed flash between two
  /// sheets. With nothing following, it fades out over this.
  @override
  Duration get reverseTransitionDuration => MotionSpec.standardDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return _MadarSheetPage<T>(route: this);
  }
}

/// Drag distance (fraction of the sheet height) past which release
/// dismisses instead of springing back — the natives' 0.28.
const double _dragDismissFraction = 0.28;

/// Extra hidden-translation margin so the raised shadow clears the
/// bottom edge too — the natives' `+ 80f`.
const double _shadowClearance = 80;

/// Drag-handle pill size — the natives' 40 × 5.
const double _handleWidth = 40;
const double _handleHeight = 5;

/// System v2: a sheet's top corners are the sheet radius, 20.
const BorderRadius _cardRadius = BorderRadius.vertical(
  top: Radius.circular(Radii.sheet),
);

/// A pop-up floats: all four corners.
const BorderRadius _popupRadius = BorderRadius.all(
  Radius.circular(Radii.sheet),
);

class _MadarSheetPage<T> extends StatefulWidget {
  const _MadarSheetPage({required this.route});

  final MadarSheetRoute<T> route;

  @override
  State<_MadarSheetPage<T>> createState() => _MadarSheetPageState<T>();
}

class _MadarSheetPageState<T> extends State<_MadarSheetPage<T>>
    with TickerProviderStateMixin
    implements DismissibleSurface {
  @override
  void dismissWith(Object? result) => _dismiss(result: result as T?);

  /// Base slide, in fractions of the hidden extent: 1 = off-screen,
  /// 0 = shown. Spring-driven both ways.
  late final AnimationController _slide;

  /// The user's live drag offset in pixels (>= 0), kept separate so a
  /// released-but-not-dismissed drag springs back on its own.
  late final AnimationController _drag;

  late final AnimationController _scrim;
  late final CurvedAnimation _scrimOpacity;

  /// The route's own exit fade — see [MadarSheetRoute.reverseTransitionDuration].
  late final CurvedAnimation _routeFade;

  /// What is actually painted: faded in by [_scrimOpacity], out by the route.
  late final Animation<double> _scrimVisible;

  Timer? _popTimer;
  bool _dismissing = false;

  /// The inset last applied while this sheet was on top. A sheet covered by
  /// another keeps it, so a keyboard raised for the sheet ABOVE does not
  /// reflow (jump) the one beneath.
  double _ownInset = 0;

  // Captured during layout for the gesture + dismiss math.
  double _sheetHeight = 0;
  double _hiddenExtent = 0;

  @override
  void initState() {
    super.initState();
    _slide = AnimationController.unbounded(vsync: this, value: 1);
    _drag = AnimationController.unbounded(vsync: this);
    _scrim = AnimationController(
      vsync: this,
      duration: MotionSpec.standardDuration,
      reverseDuration: MotionSpec.standardDuration,
    );
    _scrimOpacity = CurvedAnimation(
      parent: _scrim,
      curve: MotionSpec.standardCurve,
      reverseCurve: MotionSpec.standardCurve,
    );
    final claim = widget.route.scrimClaim
      ..visibleOpacity = () => _scrimVisible.value;
    // Taking over from a surface still fading out: pick up its dim where it
    // is, so the handoff never flashes the page undimmed.
    _scrim.value = claim.startOpacity;
    _routeFade = CurvedAnimation(
      parent: widget.route.animation!,
      curve: MotionSpec.standardCurve,
    )..addStatusListener(_onRouteStatus);
    _scrimVisible = AnimationMin<double>(_scrimOpacity, _routeFade);
    // Slide in on the sheet spring, fade the scrim in alongside.
    _slide.animateWith(SpringSimulation(MotionSpec.sheet, 1, 0, 0));
    _scrim.forward();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  /// Escape closes the surface on top, as a tap on the scrim would. A
  /// keyboard handler and not a shortcut: nothing in the card need hold the
  /// focus for it to work.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        _dismissing ||
        !widget.route.isCurrent) {
      return false;
    }
    _dismiss();
    return true;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _popTimer?.cancel();
    _routeFade
      ..removeStatusListener(_onRouteStatus)
      ..dispose();
    _scrimOpacity.dispose();
    _scrim.dispose();
    _drag.dispose();
    _slide.dispose();
    super.dispose();
  }

  /// A bare `Navigator.pop` skipped [_dismiss]: send the card away while
  /// the route's exit fade runs, rather than leaving it standing.
  void _onRouteStatus(AnimationStatus status) {
    if (status != AnimationStatus.reverse || _dismissing) return;
    _dismissing = true;
    _slide.animateWith(SpringSimulation(MotionSpec.sheet, _slide.value, 1, 0));
  }

  /// Animates out, THEN completes the route — the caller's future only
  /// resolves once the card is off-screen (no hard cut).
  void _dismiss({T? result, double velocity = 0}) {
    if (_dismissing) return;
    _dismissing = true;
    widget.route.scrimClaim.release();
    _slide.animateWith(
      SpringSimulation(MotionSpec.sheet, _slide.value, 1, velocity),
    );
    _popTimer = Timer(MotionSpec.sheetDismissDelay, () {
      if (!mounted) return;
      // Complete THIS route, not whatever is on top. The caller may already
      // have pushed its next screen the instant it asked to close (a sheet
      // button that pops then pushes): a bare `pop` here would take that
      // screen down and leave this card off-screen under a live, dismissed
      // (so un-tappable) scrim — the app frozen.
      final route = widget.route;
      if (route.isCurrent) {
        Navigator.of(context).pop(result);
      } else if (route.isActive) {
        route.navigator?.removeRoute(route, result);
      }
    });
  }

  void _handleScrimTap() => _dismiss();

  void _handleDragUpdate(DragUpdateDetails details) {
    if (_dismissing) return;
    _drag.value = math.max(0, _drag.value + details.delta.dy);
  }

  void _handleDragEnd(DragEndDetails details) {
    if (_dismissing) return;
    final velocity = details.primaryVelocity ?? 0;
    if (_drag.value > _sheetHeight * _dragDismissFraction) {
      _dismiss(velocity: _hiddenExtent > 0 ? velocity / _hiddenExtent : 0);
    } else {
      _drag.animateWith(
        SpringSimulation(MotionSpec.sheet, _drag.value, 0, velocity),
      );
    }
  }

  void _handleDragCancel() {
    if (_dismissing) return;
    _drag.animateWith(SpringSimulation(MotionSpec.sheet, _drag.value, 0, 0));
  }

  Widget _buildCard(
    BuildContext context,
    MadarColors colors, {
    required bool popup,
  }) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final hug = widget.route.size == SheetSize.hug;
    final radius = popup ? _popupRadius : _cardRadius;

    final card = DecoratedBox(
      decoration: BoxDecoration(
        color: switch (widget.route.tone) {
          MadarSheetTone.surface => colors.surface,
          MadarSheetTone.ground => colors.bg,
        },
        borderRadius: radius,
        border: Border.all(color: colors.borderLight),
        boxShadow: MadarElevation.raised.shadows(colors, dark: dark),
      ),
      child: ClipRRect(
        borderRadius: radius,
        // Material ancestor for the sheet's content — the route lives outside
        // any Scaffold, and sheet bodies contain TextFields/ink effects.
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: hug ? MainAxisSize.min : MainAxisSize.max,
            children: [
              // Grab handle — full-width drag strip. A pop-up has none:
              // there is nowhere to drag it to.
              if (!popup)
                GestureDetector(
                  key: const ValueKey('sheet-handle'),
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragUpdate: _handleDragUpdate,
                  onVerticalDragEnd: _handleDragEnd,
                  onVerticalDragCancel: _handleDragCancel,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.only(
                        top: Space.md,
                        bottom: Space.sm,
                      ),
                      child: SizedBox(
                        width: _handleWidth,
                        height: _handleHeight,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.border,
                            borderRadius: const BorderRadius.all(
                              Radius.circular(Radii.pill),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              // What stood under the handle was laid out with its strip
              // above it: a pop-up keeps a little of that air.
              if (popup) const SizedBox(height: Space.md),
              if (hug)
                Flexible(child: Builder(builder: widget.route.builder))
              else
                Expanded(child: Builder(builder: widget.route.builder)),
            ],
          ),
        ),
      ),
    );

    final sized = hug
        ? ConstrainedBox(
            constraints: BoxConstraints(maxHeight: _sheetHeight),
            child: card,
          )
        : SizedBox(height: _sheetHeight, child: card);

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: widget.route.maxWidth),
      child: SizedBox(width: double.infinity, child: sized),
    );
  }

  /// The tablet presentation: the card centred in what the keyboard and the
  /// safe area leave of the window, [_popupMargin] clear of every edge. It
  /// fades and scales in on the same spring that slides the phone's sheet,
  /// so presenting, dismissing and the dim's handoff are one code path.
  Widget _buildPopup(
    BuildContext context,
    MadarColors colors,
    BoxConstraints constraints,
    String? dismissLabel,
  ) {
    final safe = MediaQuery.viewPaddingOf(context);
    final bottom = math.max(_ownInset, safe.bottom);
    final room = math.max<double>(
      0,
      constraints.maxHeight - safe.top - bottom - _popupMargin * 2,
    );
    _sheetHeight = widget.route.size == SheetSize.hug
        ? room
        : math.min(room, popupMaxHeight);
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _handleScrimTap,
            child: Semantics(
              label: dismissLabel,
              child: StackScrim(
                claim: widget.route.scrimClaim,
                opacity: _scrimVisible,
              ),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.only(
            top: safe.top + _popupMargin,
            bottom: bottom + _popupMargin,
            left: _popupMargin,
            right: _popupMargin,
          ),
          child: Center(
            child: AnimatedBuilder(
              animation: _slide,
              builder: (context, child) {
                final away = _slide.value.clamp(0.0, 1.0);
                return Opacity(
                  opacity: 1 - away,
                  child: Transform.scale(scale: 1 - 0.04 * away, child: child),
                );
              },
              // The card stands clear of the notch and the home indicator
              // already: content that pads itself for them must not again.
              child: MediaQuery.removeViewPadding(
                context: context,
                removeTop: true,
                removeBottom: true,
                child: MediaQuery.removePadding(
                  context: context,
                  removeTop: true,
                  removeBottom: true,
                  child: Builder(
                    builder: (context) =>
                        _buildCard(context, colors, popup: true),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final route = ModalRoute.of(context);
    if (route == null || route.isCurrent) {
      _ownInset = MediaQuery.viewInsetsOf(context).bottom;
    }
    final bottomInset = _ownInset;
    final dismissLabel = Localizations.of<MaterialLocalizations>(
      context,
      MaterialLocalizations,
    )?.modalBarrierDismissLabel;

    return PopScope<T>(
      // System back and `Navigator.maybePop(result)` land here so the
      // route only truly pops after the slide-out.
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _dismiss(result: result);
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (MadarLayout.of(context).isTablet) {
            return _buildPopup(context, colors, constraints, dismissLabel);
          }
          _sheetHeight =
              math.max(0, constraints.maxHeight - bottomInset) *
              widget.route.size.heightFraction;
          // Fully-hidden translation: the whole container height plus a
          // margin so the shadow clears the bottom edge too.
          _hiddenExtent = constraints.maxHeight + _shadowClearance;
          final hiddenExtent = _hiddenExtent;

          return Stack(
            children: [
              // Scrim — tap to dismiss. Sits below the card.
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _handleScrimTap,
                  child: Semantics(
                    label: dismissLabel,
                    // Still full-bleed and still tappable when it paints
                    // nothing — the dim is suppressed, never the tap.
                    child: StackScrim(
                      claim: widget.route.scrimClaim,
                      opacity: _scrimVisible,
                    ),
                  ),
                ),
              ),
              // The card — base spring offset + live drag offset.
              Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: EdgeInsets.only(bottom: bottomInset),
                  child: AnimatedBuilder(
                    animation: Listenable.merge([_slide, _drag]),
                    // Clamped at 0: the sheet spring is underdamped (.9), and
                    // an overshoot past rest would lift the bottom-anchored
                    // card off the screen edge, flashing the screen behind
                    // through the gap (visible on drag-release spring-back).
                    builder: (context, child) => Transform.translate(
                      offset: Offset(
                        0,
                        math.max(0, _slide.value * hiddenExtent + _drag.value),
                      ),
                      child: child,
                    ),
                    child: _buildCard(context, colors, popup: false),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
