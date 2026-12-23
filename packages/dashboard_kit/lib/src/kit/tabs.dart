import 'package:flutter/widgets.dart';

import '../page.dart';

/// A page's row of tabs, whatever its values are.
abstract interface class DashTabRow {
  /// The strip, or null when fewer than two tabs show.
  Widget? strip();
}

/// A page's one row of tabs ([DashListPage.tabs], [DashRecordPage.tabs]). With
/// one tab to show there is nothing to choose, so there is no row.
@immutable
class DashTabs<T> implements DashTabRow {
  const DashTabs({
    required this.value,
    required this.onChange,
    required this.items,
    this.onIntent,
  });

  /// The open tab, normally the page's `?tab=`.
  final T value;
  final ValueChanged<T> onChange;
  final List<DashTab<T>> items;

  /// A tab is about to be pressed: warm the read it shows.
  final ValueChanged<T>? onIntent;

  @override
  Widget? strip() {
    final shown = [
      for (final t in items)
        if (!t.hidden) t,
    ];
    if (shown.length < 2) return null;
    return DashPageTabs<T>(
      tabs: shown,
      value: value,
      onChanged: onChange,
      onIntent: onIntent,
    );
  }
}
