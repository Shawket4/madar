/// What every factory page shares: the page frame that resolves the factory
/// location (no org, loading, no factory yet with its switch), the number
/// input, and small figure widgets.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'factory_data.dart';
import 'factory_lib.dart';

/// What a page puts in the frame once the factory is known.
class FactoryView {
  const FactoryView({
    required this.child,
    this.description,
    this.primary,
    this.exportButton,
    this.more = const [],
    this.tabs,
    this.search,
    this.filters = const [],
    this.figures,
  });

  final Widget child;
  final String? description;
  final Widget? primary;
  final Widget? exportButton;
  final List<DashAct> more;
  final DashTabs<String>? tabs;
  final DashSearch? search;
  final List<Widget> filters;
  final Widget? figures;
}

/// The frame of a factory page: its title, then, by where the scope stands,
/// the "pick an organization" page, a loading or failed read, "no factory
/// yet", or the page's own [view]. [dates]: the page follows the period too.
class FactoryPage extends ConsumerWidget {
  const FactoryPage({
    required this.title,
    required this.view,
    this.dates = false,
    super.key,
  });

  final String title;
  final bool dates;
  final FactoryView Function(BuildContext context, WidgetRef ref, ReadyPlace p)
  view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final v = switch (ref.watch(factoryPlaceProvider)) {
      final ReadyPlace p => view(context, ref, p),
      final NoFactoryPlace p => FactoryView(child: NoFactory(place: p)),
      NoOrgPlace() => FactoryView(
        child: DashEmptyState(
          icon: 'factory',
          title: t.f(
            'inventory.pickOrg',
            'Select an organization to manage inventory',
          ),
        ),
      ),
      LoadingPlace(:final error?, retrying: false) => FactoryView(
        child: DashErrorState(
          message: errorMessage(error, t),
          onRetry: () {
            final orgId = ref.read(currentScopeProvider).orgId;
            if (orgId != null) {
              ref.invalidate(productionLocationsProvider(orgId));
            }
          },
        ),
      ),
      LoadingPlace() => const FactoryView(
        child: DashSkeleton(height: Space.xxl * 5, radius: Radii.card),
      ),
    };
    return DashPageScope(
      branch: true,
      dates: dates,
      child: DashListPage(
        title: title,
        description: v.description,
        primary: v.primary,
        exportButton: v.exportButton,
        more: v.more,
        tabs: v.tabs,
        search: v.search,
        filters: v.filters,
        figures: v.figures,
        child: v.child,
      ),
    );
  }
}

/// The empty state of a business with no factory: a link to Branches, where
/// a location of kind Factory is added.
class NoFactory extends ConsumerWidget {
  const NoFactory({required this.place, super.key});

  final NoFactoryPlace place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return DashEmptyState(
      key: const ValueKey('factory-none'),
      icon: 'factory',
      title: t.f('factory.location.noneTitle', 'No factory yet'),
      description: t.f(
        'factory.location.noneBody',
        'Add a location of kind Factory in Branches. It keeps its stock, counts and purchasing, and gains production orders.',
      ),
      action: !ref.watch(authzProvider.select((a) => a.can(Cap.branchesRead)))
          ? null
          : DashButton(
              key: const ValueKey('factory-to-branches'),
              label: t.f('nav.branches', 'Branches'),
              to: '/branches',
              variant: DashButtonVariant.outline,
              onPressed: () => context.go('/branches'),
            ),
    );
  }
}

/// The digits (Latin or Arabic-Indic) and one decimal sign.
final TextInputFormatter _numberChars = FilteringTextInputFormatter.allow(
  RegExp('[0-9٠-٩.٫]'),
);

/// A number typed as text, left to right and tabular; [onChanged] gets every
/// keystroke.
class FactoryNumberInput extends StatelessWidget {
  const FactoryNumberInput({
    required this.value,
    required this.onChanged,
    required this.semanticLabel,
    this.placeholder,
    this.enabled = true,
    this.invalid = false,
    super.key,
  });

  final String value;
  final ValueChanged<String> onChanged;
  final String semanticLabel;
  final String? placeholder;
  final bool enabled;
  final bool invalid;

  @override
  Widget build(BuildContext context) => DashTextInput(
    value: value,
    onChanged: onChanged,
    placeholder: placeholder,
    semanticLabel: semanticLabel,
    enabled: enabled,
    invalid: invalid,
    mono: true,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    textDirection: TextDirection.ltr,
    textAlign: Directionality.of(context) == TextDirection.rtl
        ? TextAlign.right
        : TextAlign.left,
    inputFormatters: [_numberChars],
  );
}

/// A figure as a table shows it: tabular, one line.
class FigureText extends StatelessWidget {
  const FigureText(this.text, {this.color, this.bold = false, super.key});

  final String text;
  final Color? color;
  final bool bold;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 1,
    softWrap: false,
    textDirection: dashFigureDirection(text),
    style: DashType.body.copyWith(
      color: color ?? context.madarColors.textPrimary,
      fontWeight: bold ? FontWeight.w600 : null,
      fontFeatures: const [FontFeature.tabularFigures()],
    ),
  );
}

/// A status as a pill, in its words and tone.
class OrderStatusPill extends ConsumerWidget {
  const OrderStatusPill(this.status, {super.key});

  final String status;

  @override
  Widget build(BuildContext context, WidgetRef ref) => DashStatusPill(
    label: statusLabel(ref.watch(tProvider), status),
    tone: statusTone(status),
    small: true,
  );
}

/// A muted second line under a cell's main text.
Widget twoLines(BuildContext context, String main, String? under) {
  final c = context.madarColors;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    spacing: DashMetrics.hair,
    children: [
      MadarClippedText(
        main,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
      ),
      if (under != null)
        MadarClippedText(
          under,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: DashType.small.copyWith(color: c.textMuted),
        ),
    ],
  );
}

/// A callout line in a tone's wash (a warning under a dialog's table).
class FactoryCallout extends StatelessWidget {
  const FactoryCallout({required this.tone, required this.text, super.key});

  final DashTone tone;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Container(
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: Space.md,
        vertical: Space.sm,
      ),
      decoration: BoxDecoration(
        color: tone.wash(c),
        borderRadius: BorderRadius.circular(Radii.sm),
      ),
      child: Text(text, style: DashType.small.copyWith(color: c.textPrimary)),
    );
  }
}
