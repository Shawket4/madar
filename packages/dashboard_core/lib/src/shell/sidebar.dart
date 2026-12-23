/// The ink sidebar (`app-sidebar.tsx`): Madar's mark, then every page this
/// person may open, group by group: the everyday ones in view, the rest behind
/// "N more" on the group's heading line (remembered on this device); the page
/// on screen always shows. On a wide window it folds to an icon rail; on a
/// phone it is the drawer behind "More".
library;

import 'package:dashboard_core/src/i18n/i18n_providers.dart';
import 'package:dashboard_core/src/routes/nav.dart';
import 'package:dashboard_core/src/shell/brand_mark.dart';
import 'package:dashboard_core/src/shell/footer.dart';
import 'package:dashboard_core/src/shell/prefetch.dart';
import 'package:dashboard_core/src/shell/shell_nav.dart';
import 'package:dashboard_core/src/shell/shell_prefs.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

/// The sidebar's widths: the web's 16rem, its phone sheet's 18rem, and an
/// icon rail that keeps every glyph a full tap target.
abstract final class SidebarMetrics {
  static const double width = 256;
  static const double drawerWidth = 288;
  static const double rail = DashMetrics.target + Space.md;

  /// A row's height: 28 under a mouse, so a full shop fits a laptop's screen;
  /// a full target under a finger.
  static double get row => _mouse ? 28 : DashMetrics.target;

  /// A group's heading line, "N more" on it.
  static double get heading => _mouse ? 24 : DashMetrics.target;

  static bool get _mouse => switch (defaultTargetPlatform) {
    TargetPlatform.macOS ||
    TargetPlatform.windows ||
    TargetPlatform.linux => true,
    _ => false,
  };
}

/// The sidebar's hairlines and washes, from the chrome tokens.
extension SidebarColors on MadarColors {
  Color get sidebarBorder => onChrome.withValues(alpha: 0.08);
}

class DashSidebar extends ConsumerStatefulWidget {
  const DashSidebar({
    required this.path,
    this.collapsed = false,
    this.drawer = false,
    this.onNavigate,
    super.key,
  });

  /// The current location's path.
  final String path;

  /// Folded to the icon rail (wide windows only).
  final bool collapsed;

  /// Drawn as the phone's drawer: full width, the foot included.
  final bool drawer;

  /// Called after a destination is chosen (the drawer closes).
  final VoidCallback? onNavigate;

  @override
  ConsumerState<DashSidebar> createState() => _DashSidebarState();
}

class _DashSidebarState extends ConsumerState<DashSidebar> {
  /// The active row, scrolled into view when the page changes (a deep link
  /// to a page low in the list never leaves its row out of sight).
  final GlobalKey _activeKey = GlobalKey();
  String? _revealed;

  void _reveal() {
    final path = widget.path;
    if (_revealed == path) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _activeKey.currentContext;
      // Not shown yet (the org's modules still loading hide a module row):
      // the next build tries again.
      if (!mounted || ctx == null || _revealed == path) return;
      _revealed = path;
      // "nearest" (the web's scrollIntoView): a row in view stays put, one
      // out of sight comes in at the nearer edge.
      for (final policy in [
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ]) {
        Scrollable.ensureVisible(ctx, alignmentPolicy: policy);
      }
    });
  }

  void _go(String to) {
    widget.onNavigate?.call();
    context.go(to);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final t = ref.watch(tProvider);
    final groups = ref.watch(visibleNavProvider).groups;
    final rail = widget.collapsed && !widget.drawer;
    _reveal();
    final width = widget.drawer
        ? SidebarMetrics.drawerWidth
        : rail
        ? SidebarMetrics.rail
        : SidebarMetrics.width;
    // The phone's drawer is the web's mobile sidebar sheet, named and
    // described for screen readers (its sr-only SheetHeader).
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: widget.drawer ? t('ui.sidebar.title') : t('shell.navigation'),
      hint: widget.drawer ? t('ui.sidebar.description') : null,
      child: Container(
        width: width,
        decoration: BoxDecoration(
          color: c.chrome,
          border: widget.drawer
              ? null
              : BorderDirectional(end: BorderSide(color: c.sidebarBorder)),
        ),
        child: SafeArea(
          right: false,
          left: false,
          bottom: widget.drawer,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!rail) _SidebarBrand(onTap: () => _go('/')),
              if (rail) const SizedBox(height: Space.sm),
              Expanded(
                // Every row built (a few dozen): a lazy list never builds a
                // row below the fold, so the active one could not be revealed.
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(Space.sm),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final g in groups) _group(context, g, rail),
                    ],
                  ),
                ),
              ),
              if (widget.drawer) const _DrawerFoot(),
            ],
          ),
        ),
      ),
    );
  }

  /// A heading with "N more" on its line, the everyday pages, and the folded
  /// ones below them.
  Widget _group(BuildContext context, NavGroup g, bool rail) {
    final t = ref.read(tProvider);
    final c = context.madarColors;
    final (:rows, :folded, :more) = sidebarSection(g, widget.path);
    final open = ref.watch(navOpenProvider).contains(g.labelKey);
    final name = t(g.labelKey, defaultValue: g.fallback);
    final heading = Padding(
      padding: const EdgeInsetsDirectional.only(start: Space.sm),
      child: Semantics(
        header: true,
        child: MadarClippedText(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: DashType.smallMedium.copyWith(color: c.onChromeMuted),
        ),
      ),
    );
    final button = more == 0
        ? null
        : _MoreButton(
            group: name,
            label: open
                ? t('nav.showLess', defaultValue: 'Show less')
                : t(
                    'nav.showMoreCount',
                    count: more,
                    defaultValue: '{{count}} more',
                  ),
            open: open,
            rail: rail,
            onTap: () => ref.read(navOpenProvider.notifier).toggle(g.labelKey),
          );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DashMetrics.hair),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!g.bare)
            SizedBox(
              height: rail && button == null
                  ? Space.sm
                  : SidebarMetrics.heading,
              child: rail
                  ? button
                  : Row(
                      children: [
                        Expanded(child: heading),
                        ?button,
                      ],
                    ),
            ),
          for (final l in rows) _entry(l, rail),
          if (folded.isNotEmpty)
            _Unfold(
              children: [
                for (final l in folded)
                  if (open || more == 0 || navActive(l.to, widget.path))
                    _entry(l, rail),
              ],
            ),
        ],
      ),
    );
  }

  Widget _entry(NavLeaf l, bool rail) {
    final active = navActive(l.to, widget.path);
    final site = l.site != null;
    final row = _NavRow(
      key: active ? _activeKey : null,
      icon: l.icon,
      label: ref.read(tProvider)(l.labelKey, defaultValue: l.fallback),
      rail: rail,
      active: active,
      external: site,
      onTap: () => openLeaf(ref, l, _go),
    );
    return site
        ? row
        : PrefetchOnIntent(key: ValueKey(l.to), to: l.to, child: row);
  }
}

/// The folded rows, sliding in and out; at once under reduced motion (an
/// [AnimatedSize] of no duration dirties itself while it lays out).
class _Unfold extends StatelessWidget {
  const _Unfold({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final rows = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
    final d = DashMotion.of(context, DashMotion.base);
    if (d == Duration.zero) return rows;
    return AnimatedSize(
      duration: d,
      alignment: AlignmentDirectional.topStart,
      child: rows,
    );
  }
}

/// "N more" / "Show less", on its group's heading line; the chevron alone on
/// the rail. Named with its group for a screen reader.
class _MoreButton extends StatelessWidget {
  const _MoreButton({
    required this.group,
    required this.label,
    required this.open,
    required this.rail,
    required this.onTap,
  });

  final String group;
  final String label;
  final bool open;
  final bool rail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return DashPressable(
      onTap: onTap,
      expanded: open,
      pressScale: false,
      semanticLabel: '$group: $label',
      tooltip: rail ? '$group: $label' : null,
      excludeChildSemantics: true,
      builder: (context, s) => Container(
        padding: const EdgeInsetsDirectional.symmetric(horizontal: Space.sm),
        decoration: BoxDecoration(
          color: s.highlighted ? c.chromeAlt : null,
          borderRadius: BorderRadius.circular(Radii.xs),
          border: s.focused
              ? Border.all(color: c.onChromeMuted, width: 2)
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: Space.xs,
          children: [
            if (!rail)
              Text(
                label,
                style: DashType.small.copyWith(color: c.onChromeMuted),
              ),
            AnimatedRotation(
              turns: open ? 0.5 : 0,
              duration: DashMotion.of(context, DashMotion.base),
              child: DashIcon(
                'chevron-down',
                size: IconSize.xs,
                color: c.onChromeMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One row of the sidebar (`SidebarMenuButton`): a glyph and a label, the
/// raised patch when active, a wash under the pointer.
class _NavRow extends StatelessWidget {
  const _NavRow({
    required this.icon,
    super.key,
    required this.label,
    required this.rail,
    required this.onTap,
    this.active = false,
    this.external = false,
  });

  final String icon;
  final String label;
  final bool rail;
  final bool active;

  /// Opens outside this app.
  final bool external;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return DashPressable(
      onTap: onTap,
      selected: active,
      pressScale: false,
      semanticLabel: label,
      tooltip: rail ? label : null,
      excludeChildSemantics: true,
      builder: (context, s) {
        final bg = active
            ? c.chromeRaised
            : s.highlighted
            ? c.chromeAlt
            : null;
        final glyph = DashIcon(
          icon,
          size: IconSize.sm,
          color: active ? MadarColors.dark.brand : c.onChrome,
        );
        return Container(
          height: SidebarMetrics.row,
          padding: EdgeInsetsDirectional.symmetric(
            horizontal: rail ? 0 : Space.sm,
          ),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(Radii.xs),
            border: s.focused
                ? Border.all(color: c.onChromeMuted, width: 2)
                : null,
          ),
          child: rail
              ? Center(child: glyph)
              : Row(
                  spacing: Space.sm,
                  children: [
                    glyph,
                    Expanded(
                      child: MadarClippedText(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: DashType.body.copyWith(
                          color: c.onChrome,
                          fontWeight: active
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }
}

/// Off by the owner's call (2026-10-10): the sidebar always shows Madar's
/// mark. Flip to bring back a shop's own logo on the branding tier.
const bool kShopLogoInSidebar = false;

/// The sidebar's head: the shop's own logo on the branding tier, Madar's
/// living mark and wordmark otherwise; a tap goes home.
class _SidebarBrand extends ConsumerWidget {
  const _SidebarBrand({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final brand = ref.watch(publicBrandProvider).value;
    final logo = brand?.logoUrl?.trim();
    final own =
        kShopLogoInSidebar &&
        (brand?.customBranding ?? false) &&
        logo != null &&
        logo.isNotEmpty;
    const madar = ShellWordmark(
      height: Space.xxl - Space.xs,
      reversed: true,
      animated: true,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.sm, Space.sm, Space.sm, 0),
      child: DashPressable(
        onTap: onTap,
        to: '/',
        pressScale: false,
        semanticLabel: own ? brand!.name : t('app.name'),
        excludeChildSemantics: true,
        builder: (context, s) => Container(
          height: Metrics.buttonHeight - Space.sm,
          padding: const EdgeInsetsDirectional.symmetric(horizontal: Space.sm),
          alignment: AlignmentDirectional.centerStart,
          child: own
              ? Image.network(
                  logo,
                  height: Space.xxl - Space.xs,
                  // Decoded at the height it shows, not the upload's.
                  cacheHeight:
                      ((Space.xxl - Space.xs) *
                              MediaQuery.devicePixelRatioOf(context))
                          .ceil(),
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => madar,
                )
              : madar,
        ),
      ),
    );
  }
}

/// The drawer's foot on a phone (the wide frame's footer).
class _DrawerFoot extends ConsumerWidget {
  const _DrawerFoot();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final style = DashType.small.copyWith(color: c.onChromeMuted);
    return Container(
      padding: const EdgeInsets.fromLTRB(
        Space.lg,
        Space.sm,
        Space.lg,
        Space.sm,
      ),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.sidebarBorder)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(copyrightLine(ref), textAlign: TextAlign.center, style: style),
          if (ref.watch(publicBrandProvider).value?.customBranding ?? false)
            PoweredByMadar(style: style, hoverColor: c.onChrome),
          DashLegalLinks(color: c.onChromeMuted),
        ],
      ),
    );
  }
}
