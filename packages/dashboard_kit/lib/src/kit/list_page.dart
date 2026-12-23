import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';

import '../buttons.dart';
import '../controls.dart';
import '../foundation/l10n.dart';
import '../foundation/tokens.dart';
import '../page.dart';
import 'acts.dart';
import 'table_tools.dart';
import 'tabs.dart';

/// A list page's search box. It waits until typing pauses.
@immutable
class DashSearch {
  const DashSearch({
    required this.value,
    required this.onChange,
    this.placeholder,
    this.debounce = DashSearchInput.listDelay,
  });

  final String value;
  final ValueChanged<String> onChange;
  final String? placeholder;

  /// Null: every letter (a list held in memory).
  final Duration? debounce;
}

/// A page that lists things (or, without search, any page with a title): the
/// title, one line, Export, the one main button and the ⋮ menu, always in
/// that order; one row of tabs; the figures; search and filters; the content.
/// The table in it owns loading, empty, error + Retry and the pager.
class DashListPage extends StatelessWidget {
  const DashListPage({
    required this.title,
    required this.child,
    this.description,
    this.status,
    this.primary,
    this.exportButton,
    this.more = const [],
    this.moreBusy = false,
    this.onRefresh,
    this.refreshing = false,
    this.tabs,
    this.search,
    this.filters = const [],
    this.figures,
    this.width = DashPageWidth.full,
    this.fillBody = false,
    this.scrollController,
    super.key,
  });

  final String title;

  /// One line: what the page is for.
  final String? description;

  /// Beside the title, for a page about one thing in one state (a pay period).
  final Widget? status;

  /// The page's one main button.
  final Widget? primary;
  final Widget? exportButton;

  /// The ⋮ menu's rare acts.
  final List<DashAct> more;
  final bool moreBusy;

  /// Reads the page again, for one that changes by itself: a button before the
  /// ⋮, spinning while [refreshing].
  final VoidCallback? onRefresh;
  final bool refreshing;
  final DashTabRow? tabs;
  final DashSearch? search;

  /// Beside the search: pills or a select. They only filter.
  final List<Widget> filters;

  /// A [DashFigures], on pages about numbers.
  final Widget? figures;
  final DashPageWidth width;

  /// The content takes the rest of the height (a board, a canvas).
  final bool fillBody;
  final ScrollController? scrollController;
  final Widget child;

  Widget? _menu(BuildContext context) {
    final acts = more.isEmpty ? null : DashPageMenu(acts: more, busy: moreBusy);
    if (onRefresh == null) return acts;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: Space.sm,
      children: [
        DashIconButton(
          icon: 'refresh-cw',
          semanticLabel: context.dashStrings.refresh,
          variant: DashButtonVariant.outline,
          loading: refreshing,
          onPressed: onRefresh,
        ),
        ?acts,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final searching = search != null || filters.isNotEmpty;
    return DashTableTools(
      offered: searching,
      child: DashPageScaffold(
        title: title,
        subtitle: description,
        status: status,
        actions: [?exportButton, ?primary],
        menu: _menu(context),
        tabs: tabs?.strip(),
        width: width,
        fillBody: fillBody,
        scrollController: scrollController,
        body: figures == null && !searching
            ? child
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: fillBody ? MainAxisSize.max : MainAxisSize.min,
                spacing: Space.lg,
                children: [
                  ?figures,
                  if (searching) _SearchRow(search: search, filters: filters),
                  if (fillBody) Expanded(child: child) else child,
                ],
              ),
      ),
    );
  }
}

class _SearchRow extends StatelessWidget {
  const _SearchRow({required this.search, required this.filters});
  final DashSearch? search;
  final List<Widget> filters;

  @override
  Widget build(BuildContext context) {
    final phone = DashBreakpoints.isPhone(context);
    final s = search;
    final box = s == null
        ? null
        : DashSearchInput(
            value: s.value,
            onChanged: s.onChange,
            placeholder: s.placeholder ?? context.dashStrings.searchPlaceholder,
            debounce: s.debounce,
            width: phone ? null : DashMetrics.searchWidth,
          );
    final row = Wrap(
      spacing: Space.sm,
      runSpacing: Space.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [if (!phone) ?box, ...filters],
    );
    if (phone) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.sm,
        children: [?box, if (filters.isNotEmpty) row],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.sm,
      children: [
        Expanded(child: row),
        const DashTableToolsSlot(),
      ],
    );
  }
}
