/// The one way back to a filtered staff list's full view (the web's
/// `ClearFiltersButton`).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class ClearFilters extends ConsumerWidget {
  const ClearFilters({required this.onClear, super.key});

  final VoidCallback onClear;

  @override
  Widget build(BuildContext context, WidgetRef ref) => DashButton(
    label: ref.watch(tProvider)('common.clearFilters'),
    icon: 'x',
    variant: DashButtonVariant.ghost,
    onPressed: onClear,
  );
}
