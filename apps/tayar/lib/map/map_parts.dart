import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';

/// The edge that lifts a control off the streets under it.
class OnMap extends StatelessWidget {
  const OnMap({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      border: Border.all(color: context.madarColors.textMuted),
      borderRadius: BorderRadius.circular(Radii.control),
    ),
    child: child,
  );
}

/// Whose streets these are. OpenStreetMap asks for it on every map.
class MapCredit extends StatelessWidget {
  const MapCredit({super.key});

  @override
  Widget build(BuildContext context) => ColoredBox(
    // House numbers beside it would read as a part of it.
    color: context.madarColors.bg.withValues(alpha: .8),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Text(
        '© OpenStreetMap',
        textDirection: TextDirection.ltr,
        style: MadarType.labelSm.copyWith(
          color: context.madarColors.textSecondary,
        ),
      ),
    ),
  );
}
