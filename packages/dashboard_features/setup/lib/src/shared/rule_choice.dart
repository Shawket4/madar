import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';

/// One rule of the business, each answer a card with a line saying what it
/// does (web `settings/rule-choice.tsx`). The section's title says what is
/// asked: [label] names the group for a screen reader.
class RuleChoice<T extends Object> extends StatelessWidget {
  const RuleChoice({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.enabled = true,
    super.key,
  });

  final String label;

  /// Null = not known here: nothing is chosen.
  final T? value;
  final List<DashOption<T>> options;
  final ValueChanged<T> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: true,
    label: label,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.sm,
      children: [for (final o in options) _card(context, o)],
    ),
  );

  Widget _card(BuildContext context, DashOption<T> o) {
    final c = context.madarColors;
    final chosen = o.value == value;
    final shape = BorderRadius.circular(Radii.control);
    return DashPressable(
      onTap: enabled ? () => onChanged(o.value) : null,
      enabled: enabled,
      isButton: false,
      selected: chosen,
      checked: chosen,
      semanticLabel: o.hint == null ? o.label : '${o.label}. ${o.hint}',
      excludeChildSemantics: true,
      pressScale: false,
      builder: (context, s) => Opacity(
        opacity: enabled ? 1 : 0.6,
        child: Container(
          constraints: const BoxConstraints(minHeight: DashMetrics.target),
          padding: const EdgeInsets.all(Space.md),
          foregroundDecoration: dashFocusRing(context, s, shape),
          decoration: BoxDecoration(
            color: chosen
                ? c.accent.withValues(alpha: 0.05)
                : s.hovered
                ? c.hover
                : null,
            border: Border.all(color: chosen ? c.accent : c.border),
            borderRadius: shape,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                o.label,
                style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              ),
              if (o.hint != null)
                Text(
                  o.hint!,
                  style: DashType.small.copyWith(color: c.textSecondary),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
