import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';

import 'data_text.dart';
import 'buttons.dart';
import 'controls.dart';
import 'display.dart';
import 'foundation/defer.dart';
import 'foundation/l10n.dart';
import 'foundation/popover.dart';
import 'foundation/press.dart';
import 'foundation/tokens.dart';
import 'kit/table_tools.dart';
import 'paging.dart';
import 'stats.dart' show DashEqualHeightRow;

/// Horizontal alignment of a column's header and cells.
enum DashAlign { start, center, end }

/// What a column becomes on the phone card.
enum DashPhoneRole {
  /// The first visible column leads the card, the rest go in its grid.
  auto,

  /// This column leads the card.
  title,

  /// Dropped from the card.
  hidden,
}

/// Where a column goes on a picture card ([DashDataTable.cards]).
enum DashCardRole {
  /// A line "Label: value".
  auto,

  /// A value that says itself (a price): no caption, a screen reader still
  /// gets one.
  plain,

  /// The one switch, at the end of the last value's line (it names itself).
  end,

  /// A further control on a line of its own, beside its label.
  control,

  /// Left out.
  hidden,
}

/// A table drawn as a grid of cards, for things people know by their picture
/// (menu items). One look per list: never a list/grid switch. The columns say
/// what goes where: [DashPhoneRole.title] is the card's name,
/// [DashColumn.card] the rest.
@immutable
class DashCards<T> {
  const DashCards({this.picture});

  /// The row's picture (a [DashCardPicture]); its place is kept from the first
  /// frame.
  final Widget Function(BuildContext context, T row)? picture;
}

/// The picture of a card: [image] fills the place the card keeps, and a thing
/// with none has a quiet glyph there. [dim]: what the card is about is off.
class DashCardPicture extends StatelessWidget {
  const DashCardPicture({
    required this.icon,
    this.image,
    this.dim = false,
    super.key,
  });

  /// A `MadarIcon` name.
  final String icon;
  final ImageProvider<Object>? image;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final glyph = Center(
      child: DashIcon(
        icon,
        size: Space.xxl,
        color: context.madarColors.textSecondary.withValues(alpha: 0.4),
      ),
    );
    final img = image;
    final child = img == null
        ? glyph
        : LayoutBuilder(
            builder: (context, box) => Image(
              image: ResizeImage.resizeIfNeeded(
                (box.maxWidth * MediaQuery.devicePixelRatioOf(context)).ceil(),
                null,
                img,
              ),
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => glyph,
            ),
          );
    if (!dim) return child;
    return Opacity(
      opacity: 0.45,
      child: ColorFiltered(
        // Grey by luminance: only what is drawn, never the empty ground.
        colorFilter: const ColorFilter.matrix(<double>[
          0.2126, 0.7152, 0.0722, 0, 0, //
          0.2126, 0.7152, 0.0722, 0, 0, //
          0.2126, 0.7152, 0.0722, 0, 0, //
          0, 0, 0, 1, 0, //
        ]),
        child: child,
      ),
    );
  }
}

/// A sort: which column, which way.
@immutable
class DashSort {
  const DashSort(this.columnId, {this.descending = false});
  final String columnId;
  final bool descending;

  /// The next sort after a header tap: none → ascending → descending →
  /// ascending (the web's `toggleSorting(sorted === "asc")`).
  static DashSort next(DashSort? current, String columnId) =>
      current?.columnId == columnId && !current!.descending
      ? DashSort(columnId, descending: true)
      : DashSort(columnId);

  @override
  bool operator ==(Object other) =>
      other is DashSort &&
      other.columnId == columnId &&
      other.descending == descending;

  @override
  int get hashCode => Object.hash(columnId, descending);
}

/// One column of a [DashDataTable] (a tanstack column def + the web's meta).
@immutable
class DashColumn<T> {
  const DashColumn({
    required this.id,
    required this.label,
    this.text,
    this.cell,
    this.figure,
    this.sortValue,
    this.sortable,
    this.numeric = false,
    this.align,
    this.width,
    this.flex = 1,
    this.minWidth = 120,
    this.hideable = true,
    this.initiallyHidden = false,
    this.phone = DashPhoneRole.auto,
    this.card = DashCardRole.auto,
    this.searchable = true,
  });

  /// Stable id (sort key, visibility, tests).
  final String id;

  /// Header label; also the column menu's and the phone card's label.
  final String label;

  /// The cell as text: the default cell, the search haystack, the sort key
  /// when [sortValue] is not given.
  final String Function(T row)? text;

  /// A custom cell.
  final Widget Function(BuildContext context, T row)? cell;

  /// The amount a custom [cell] writes on one line: the column is never
  /// narrower than the widest one shown. A [numeric] column without a [cell]
  /// keeps the room of its [text] by itself.
  final String Function(T row)? figure;

  /// The value to sort by (numbers, dates, strings).
  final Comparable<Object?>? Function(T row)? sortValue;

  /// Sortable: defaults to true when [sortValue] is given.
  final bool? sortable;

  /// Money, counts, refs, times: Plex Mono, tabular, end-aligned, LTR.
  final bool numeric;
  final DashAlign? align;

  /// A fixed width (padding included).
  final double? width;

  /// Share of the flexible width.
  final int flex;

  /// A flexible column's floor before the table scrolls sideways.
  final double minWidth;

  /// Listed in the Columns menu.
  final bool hideable;
  final bool initiallyHidden;
  final DashPhoneRole phone;

  /// On a picture card ([DashDataTable.cards]).
  final DashCardRole card;
  final bool searchable;

  bool get canSort => sortable ?? (sortValue != null);

  DashAlign get resolvedAlign =>
      align ?? (numeric ? DashAlign.end : DashAlign.start);

  Comparable<Object?>? _sortKey(T row) =>
      sortValue?.call(row) ?? text?.call(row);
}

/// THE record table (the web's `DataTable`, POS SPEC §8):
///
/// * header — 11/600 tracked muted labels, 44 tall, a hairline under it,
///   sticky while the rows scroll (with [expand]);
/// * rows — 56 tall, hairlines, no zebra; the open row ([selectedRowKey]) is
///   an accent wash with an ink start rail;
/// * figures — `numeric` columns are mono, tabular, end-aligned, LTR;
/// * state is REQUIRED — [loading] draws skeleton rows in the table's own
///   grid, [errorMessage] the error state with Retry (a failed load is never
///   empty), no rows the [empty] state;
/// * sorting (client, or the server's through [onSortChanged]), pages (the
///   shared pager [DashPagination] at the device's rows per page
///   ([DashPageSizeScope]): client, the server's, or a widening window of
///   rows [more]), a global search, a Columns menu,
///   row selection with a bulk bar, expandable rows, trailing row actions;
/// * narrower than its columns it scrolls sideways; below 760 each row is a
///   card ([rowCardBuilder], or a stacked title + label/value grid).
class DashDataTable<T> extends StatefulWidget {
  const DashDataTable({
    required this.columns,
    required this.rows,
    required this.rowKey,
    this.loading = false,
    this.errorMessage,
    this.onRetry,
    this.retrying = false,
    this.empty,
    this.onRowTap,
    this.rowTappable,
    this.onRowIntent,
    this.rowTo,
    this.selectedRowKey,
    this.expandedBuilder,
    this.rowActions,
    this.rowActionsWidth = DashMetrics.target + Space.lg,
    this.toolbar,
    this.toolbarPadding,
    this.searchPlaceholder,
    this.rowCardBuilder,
    this.cards,
    this.pageIndex,
    this.total,
    this.hasMore = false,
    this.onPageChanged,
    this.onPageIntent,
    this.more,
    this.initialSort,
    this.sort,
    this.onSortChanged,
    this.selectable = false,
    this.selectedKeys,
    this.onSelectionChanged,
    this.bulkActions,
    this.hideViewOptions = false,
    this.framed = true,
    this.expand = false,
    this.phone,
    this.rowSemanticLabel,
    super.key,
  });

  final List<DashColumn<T>> columns;
  final List<T> rows;

  /// A stable identity per row: keeps selection and expansion on the right
  /// record across a refresh.
  final Object Function(T row) rowKey;

  final bool loading;

  /// A failed load, already in words (`ApiException.message`).
  final String? errorMessage;
  final VoidCallback? onRetry;

  /// A manual Retry is running: the error state stays, its Retry spins
  /// (never the skeleton, even while [loading]).
  final bool retrying;

  /// Shown for an empty list; defaults to "No results found".
  final Widget? empty;
  final ValueChanged<T>? onRowTap;

  /// Whether [row] opens on a tap ([onRowTap]); null: every row does. A row
  /// that does not is drawn and read as plain text: no hover, no button (the
  /// web's `isRowClickable`).
  final bool Function(T row)? rowTappable;

  /// A row is about to be pressed ([DashIntent]): warm the read its
  /// [onRowTap] opens (the detail sheet's, with the same key).
  final ValueChanged<T>? onRowIntent;

  /// The location a row's [onRowTap] opens (its detail page), warmed on
  /// intent ([DashIntent.to]); null for a row that opens no page.
  final String? Function(T row)? rowTo;

  /// The record open beside the table (split view, the open side panel).
  final Object? selectedRowKey;

  /// Content under an expanded row; null rows do not expand.
  final Widget? Function(BuildContext context, T row)? expandedBuilder;

  /// Trailing per-row actions (icon buttons, a ⋯ menu). Taps never open the row.
  final Widget Function(BuildContext context, T row)? rowActions;
  final double rowActionsWidth;

  /// Extra toolbar controls (filters) between the search and Columns.
  final Widget? toolbar;

  /// The toolbar's and the pager's inset (the web's `toolbarClassName`): a
  /// frameless table in a card puts its search, filters and pages on the
  /// card's gutter.
  final EdgeInsetsGeometry? toolbarPadding;

  /// A client-side search over the columns' text, with this placeholder.
  final String? searchPlaceholder;

  /// The phone card for a row (overrides the stacked card).
  final Widget Function(BuildContext context, T row)? rowCardBuilder;

  /// Draw the rows as a grid of picture cards, at every width.
  final DashCards<T>? cards;

  /// Server paging: the page shown (0-based) and the callback. With
  /// [onPageChanged] the table does not slice [rows]: they are ONE page of
  /// [DashPageSizeScope.sizeOf] rows (the list's read asks for that many).
  final int? pageIndex;

  /// Server paging: rows in the whole filtered list, when the endpoint
  /// counts them; else [hasMore] says rows exist past this page.
  final int? total;
  final bool hasMore;
  final ValueChanged<int>? onPageChanged;

  /// A pager button is about to be pressed: warm that page's read (0-based,
  /// the same filters).
  final ValueChanged<int>? onPageIntent;

  /// [rows] are a window from the newest, paged here: paging past it
  /// widens it.
  final DashRowWindow? more;

  final DashSort? initialSort;

  /// Server sorting: the sort in force and the callback. With
  /// [onSortChanged] the table does not reorder [rows].
  final DashSort? sort;
  final ValueChanged<DashSort>? onSortChanged;

  /// A checkbox column, a select-all in the header, a bulk bar.
  final bool selectable;

  /// Controlled selection (keys from [rowKey]).
  final Set<Object>? selectedKeys;
  final ValueChanged<Set<Object>>? onSelectionChanged;

  /// The bulk bar's actions for the selected rows.
  final Widget Function(
    BuildContext context,
    List<T> selected,
    VoidCallback clear,
  )?
  bulkActions;

  /// Hide the Columns menu.
  final bool hideViewOptions;

  /// Inside another card: no frame of its own.
  final bool framed;

  /// Fill the height and scroll the rows under a sticky header.
  final bool expand;

  /// Force the phone cards on or off; null decides by window width.
  final bool? phone;

  /// What a screen reader calls a tappable row (defaults to its first text).
  final String Function(T row)? rowSemanticLabel;

  @override
  State<DashDataTable<T>> createState() => _DashDataTableState<T>();
}

class _DashDataTableState<T> extends State<DashDataTable<T>> {
  late DashSort? _sort = widget.initialSort;
  late final Set<String> _hidden = {
    for (final c in widget.columns)
      if (c.initiallyHidden) c.id,
  };
  String _query = '';
  int _page = 0;
  final Set<Object> _expanded = {};
  final Set<Object> _ownSelection = {};

  /// A page restored from the page's memory, applied once rows arrive
  /// (the rows loading in would otherwise send it back to page 1).
  int? _pendingPage;

  /// A first screenful of rows at once, the rest a chunk a frame
  /// ([DashStager]): a first visit spreads the table's build.
  final DashStager _stager = DashStager();

  int _stage(List<T> shown, bool lazy) => _stager.count(
    shown.length,
    showing: !widget.loading && shown.isNotEmpty,
    staged: !lazy,
    // Not [setState]: nothing about the table's memory changed.
    grow: (fn) {
      if (mounted) super.setState(fn);
    },
  );

  bool get _manualPaging => widget.onPageChanged != null;

  /// The Columns button is there from this many columns.
  static const int columnsMenuFrom = 7;

  /// The page's place for this table's Columns button, when it has one.
  DashTableToolsController? _tools;

  /// A table in a dialog or a panel is not the page's.
  bool get _onPage => ModalRoute.of(context) is! PopupRoute;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tools = DashTableTools.maybeOf(context);
    if (tools == _tools) return;
    _tools?.ask(this, null);
    _tools = tools;
  }

  @override
  void dispose() {
    _tools?.ask(this, null);
    super.dispose();
  }

  // ── memory: the table's sort, search, page and hidden columns come back
  // with its page (the page's [PageStorage] bucket, `DashListMemory`). ──

  Object get _memoryId =>
      'dash.table:${widget.columns.map((c) => c.id).join(',')}';

  @override
  void initState() {
    super.initState();
    final saved = PageStorage.maybeOf(
      context,
    )?.readState(context, identifier: _memoryId);
    if (saved is! Map) return;
    if (widget.onSortChanged == null) {
      final col = saved['sort'];
      if (col is String && widget.columns.any((c) => c.id == col)) {
        _sort = DashSort(col, descending: saved['desc'] == true);
      }
    }
    final hidden = saved['hidden'];
    if (hidden is List) {
      _hidden
        ..clear()
        ..addAll(hidden.whereType<String>());
    }
    if (saved['query'] case final String q) _query = q;
    if (saved['page'] case final int p when p > 0 && !_manualPaging) {
      if (widget.rows.isEmpty) {
        _pendingPage = p;
      } else {
        _page = p;
      }
    }
  }

  void _remember() {
    PageStorage.maybeOf(context)?.writeState(context, {
      if (_sort case final s?) ...{'sort': s.columnId, 'desc': s.descending},
      'hidden': _hidden.toList(),
      'query': _query,
      'page': _pendingPage ?? _page,
    }, identifier: _memoryId);
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _remember();
  }

  Set<Object> get _selection => widget.selectedKeys ?? _ownSelection;

  List<DashColumn<T>> get _visible => [
    for (final c in widget.columns)
      if (!_hidden.contains(c.id)) c,
  ];

  DashSort? get _activeSort =>
      widget.onSortChanged != null ? widget.sort : _sort;

  List<T> get _processed {
    var rows = widget.rows;
    final q = _query.trim().toLowerCase();
    if (q.isNotEmpty) {
      rows = [
        for (final r in rows)
          if (widget.columns.any(
            (c) =>
                c.searchable &&
                (c.text?.call(r).toLowerCase().contains(q) ?? false),
          ))
            r,
      ];
    }
    final s = _sort;
    if (widget.onSortChanged == null && s != null) {
      final col = widget.columns.firstWhereOrNull((c) => c.id == s.columnId);
      if (col != null) {
        rows = [...rows]
          ..sort(
            (a, b) => _compare(col._sortKey(a), col._sortKey(b), s.descending),
          );
      }
    }
    return rows;
  }

  static int _compare(
    Comparable<Object?>? a,
    Comparable<Object?>? b,
    bool desc,
  ) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    final r = a is String && b is String
        ? compareAsciiLowerCaseNatural(a, b)
        : a.compareTo(b);
    return desc ? -r : r;
  }

  void _setSort(String columnId) {
    final next = DashSort.next(_activeSort, columnId);
    if (widget.onSortChanged != null) {
      widget.onSortChanged!(next);
    } else {
      setState(() {
        _sort = next;
        _page = 0;
      });
    }
  }

  void _setSelection(Set<Object> next) {
    if (widget.selectedKeys == null) {
      setState(() {
        _ownSelection
          ..clear()
          ..addAll(next);
      });
    }
    widget.onSelectionChanged?.call(next);
  }

  bool _sameRows(List<T> a, List<T> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (widget.rowKey(a[i]) != widget.rowKey(b[i])) return false;
    }
    return true;
  }

  /// [page] is the pager's, 1-based; [loadedPages] the pages the rows held
  /// fill. Paging past a window of rows widens it (the page waits there).
  void _goPage(int page, int loadedPages) {
    if (_manualPaging) {
      widget.onPageChanged!(page - 1);
      return;
    }
    final more = widget.more;
    if (more != null && more.hasMore && page > loadedPages) more.onMore();
    setState(() => _page = page - 1);
  }

  /// A window that only grew (the rows before are still its start).
  bool _widened(List<T> old, List<T> now) =>
      widget.more != null &&
      now.length > old.length &&
      _sameRows(old, now.sublist(0, old.length));

  @override
  void didUpdateWidget(DashDataTable<T> old) {
    super.didUpdateWidget(old);
    // The web's autoResetPageIndex: other rows (a filter, a search) start
    // on page 1; the same rows refreshed keep the page.
    if (_pendingPage != null && widget.rows.isNotEmpty) {
      // The rows a remembered page was waiting for.
      _page = _pendingPage!;
      _pendingPage = null;
    } else if (_page != 0 &&
        !_sameRows(old.rows, widget.rows) &&
        !_widened(old.rows, widget.rows)) {
      _page = 0;
      _remember();
    }
    // Drop selected keys whose rows are gone.
    if (widget.selectedKeys == null && _ownSelection.isNotEmpty) {
      final keys = {for (final r in widget.rows) widget.rowKey(r)};
      _ownSelection.removeWhere((k) => !keys.contains(k));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.dashStrings;
    final phone = widget.phone ?? DashBreakpoints.isPhone(context);
    final processed = _processed;
    // The pager is madar-paging's view; pages are 1-based there, 0-based
    // in this table's props and memory: converted here only.
    final size = DashPageSizeScope.sizeOf(context);
    final view = _manualPaging
        ? DashPaging.view(
            page: (widget.pageIndex ?? 0) + 1,
            size: size,
            total: widget.total,
            shown: processed.length,
            hasMore: widget.hasMore,
          )
        : DashPaging.view(
            page: _page + 1,
            size: size,
            total: processed.length,
            hasMore: widget.more?.hasMore ?? false,
          );
    final from = view.from.toInt();
    final shown = _manualPaging
        ? processed
        : processed.sublist(from > 0 ? from - 1 : 0, view.to.toInt());
    // A server page past the end (rows were deleted): the last real page,
    // once the read has settled with a known total.
    if (_manualPaging &&
        widget.total != null &&
        !widget.loading &&
        widget.errorMessage == null &&
        view.page != (widget.pageIndex ?? 0) + 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onPageChanged?.call(view.page - 1);
      });
    }

    final hideable = [
      for (final c in widget.columns)
        if (c.hideable && c.label.isNotEmpty) c,
    ];
    // From seven columns there is something to choose; not on a phone, not on
    // cards, not over an empty or failed table.
    final showColumns =
        widget.columns.length >= columnsMenuFrom &&
        hideable.isNotEmpty &&
        !phone &&
        widget.cards == null &&
        !widget.hideViewOptions &&
        widget.errorMessage == null &&
        (widget.loading || widget.rows.isNotEmpty);
    final ownTools = widget.searchPlaceholder != null || widget.toolbar != null;
    // Without a toolbar of its own, the button goes to the page's row.
    final tools = ownTools || !_onPage ? null : _tools;
    tools?.ask(
      this,
      showColumns ? (context) => _columnsMenu(context, hideable) : null,
    );
    final inPageRow = tools != null;
    final hasToolbar = ownTools || (showColumns && !inPageRow);

    Widget body;
    if (widget.errorMessage != null && (!widget.loading || widget.retrying)) {
      body = DashErrorState(
        message: widget.errorMessage,
        onRetry: widget.onRetry,
        retrying: widget.retrying,
        framed: widget.framed,
      );
    } else if (!widget.loading && shown.isEmpty) {
      body =
          widget.empty ??
          DashEmptyState(
            icon: 'search',
            title: t.noResults,
            framed: widget.framed,
          );
    } else if (widget.cards != null) {
      body = _cardGrid(context, shown);
    } else if (phone) {
      body = _phoneList(context, shown);
    } else {
      body = _grid(context, shown);
    }
    if (widget.expand &&
        !phone &&
        widget.cards == null &&
        widget.errorMessage == null &&
        (widget.loading || shown.isNotEmpty)) {
      body = Expanded(child: body);
    }

    final selectedRows = [
      for (final r in widget.rows)
        if (_selection.contains(widget.rowKey(r))) r,
    ];

    final children = <Widget>[
      if (hasToolbar)
        Padding(
          padding: widget.toolbarPadding ?? EdgeInsets.zero,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.sm,
            children: [
              Expanded(
                child: Wrap(
                  spacing: Space.sm,
                  runSpacing: Space.sm,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (widget.searchPlaceholder != null)
                      DashSearchInput(
                        value: _query,
                        width: phone
                            ? double.infinity
                            : DashMetrics.searchWidth,
                        placeholder: widget.searchPlaceholder!,
                        onChanged: (v) => setState(() {
                          _query = v;
                          _page = 0;
                        }),
                      ),
                    ?widget.toolbar,
                  ],
                ),
              ),
              if (showColumns && !inPageRow) _columnsMenu(context, hideable),
            ],
          ),
        ),
      if (widget.selectable &&
          widget.bulkActions != null &&
          selectedRows.isNotEmpty)
        _BulkBar(
          count: selectedRows.length,
          onClear: () => _setSelection({}),
          child: widget.bulkActions!(
            context,
            selectedRows,
            () => _setSelection({}),
          ),
        ),
      body,
      if (widget.errorMessage == null &&
          !(widget.loading && shown.isEmpty) &&
          DashPaging.shows(view))
        Padding(
          padding: widget.toolbarPadding ?? EdgeInsets.zero,
          child: DashPagination(
            view: view,
            onPageChanged: (p) =>
                _goPage(p, (processed.length / view.size).ceil()),
            onPageIntent: widget.onPageIntent == null
                ? null
                : (p) => widget.onPageIntent!(p - 1),
          ),
        ),
    ];
    return Semantics(
      container: true,
      liveRegion: widget.loading ? false : null,
      child: Column(
        mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: children,
      ),
    );
  }

  Widget _columnsMenu(BuildContext context, List<DashColumn<T>> hideable) {
    final t = context.dashStrings;
    return DashMenu(
      align: DashPopoverAlign.end,
      width: DashMetrics.menu - Space.xxl,
      items: [
        for (final c in hideable)
          DashMenuItem(
            label: c.label,
            checked: !_hidden.contains(c.id),
            keepOpen: true,
            onSelected: () => setState(() {
              if (!_hidden.remove(c.id)) _hidden.add(c.id);
            }),
          ),
      ],
      builder: (context, ctl) => DashButton(
        label: t.columns,
        icon: 'sliders-horizontal',
        variant: DashButtonVariant.outline,
        size: DashButtonSize.compact,
        onPressed: ctl.toggle,
      ),
    );
  }

  // ── Wide: the grid ───────────────────────────────────────────────────

  static const double _rowPad = Space.sm;
  static const double _cellPad = Space.md;
  static const double _selectWidth = DashMetrics.target;
  static const double _expandWidth = DashMetrics.target + Space.xs;

  /// The room each column of figures needs for its widest one in [shown], at
  /// the window's text size: money is never cut.
  Map<String, double> _figureRoom(
    BuildContext context,
    List<DashColumn<T>> cols,
    List<T> shown,
  ) {
    final style = DefaultTextStyle.of(context).style.merge(DashType.monoStrong);
    final tp = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    );
    final room = <String, double>{};
    for (final c in cols) {
      final read = c.figure ?? (c.numeric && c.cell == null ? c.text : null);
      if (read == null) continue;
      // Every digit is as wide as the next: the longest is the widest.
      var longest = '';
      for (final row in shown) {
        final s = read(row);
        if (s.length > longest.length) longest = s;
      }
      if (longest.isEmpty) continue;
      tp
        ..text = TextSpan(text: dashFigure(longest), style: style)
        ..layout();
      room[c.id] = tp.width.ceilToDouble() + _cellPad * 2;
    }
    tp.dispose();
    return room;
  }

  /// Column widths for [available]; the sum may exceed it (then it scrolls).
  List<double> _widths(
    List<DashColumn<T>> cols,
    double available,
    Map<String, double> room,
  ) {
    double atLeast(DashColumn<T> c, double w) => math.max(w, room[c.id] ?? 0);
    var fixed = _rowPad * 2;
    if (widget.selectable) fixed += _selectWidth;
    if (widget.rowActions != null) fixed += widget.rowActionsWidth;
    if (widget.expandedBuilder != null) fixed += _expandWidth;
    for (final c in cols) {
      if (c.width != null) fixed += atLeast(c, c.width!);
    }
    final flexCols = [
      for (final c in cols)
        if (c.width == null) c,
    ];
    final widths = <String, double>{
      for (final c in cols)
        if (c.width != null) c.id: atLeast(c, c.width!),
    };
    var remaining = available - fixed;
    var pool = [...flexCols];
    // Give each flexible column its share; one that falls under its floor
    // takes the floor and the rest share what is left.
    while (pool.isNotEmpty) {
      final totalFlex = pool.fold<int>(0, (a, c) => a + c.flex);
      final under = pool
          .where((c) => remaining * c.flex / totalFlex < atLeast(c, c.minWidth))
          .toList();
      if (under.isEmpty) {
        for (final c in pool) {
          widths[c.id] = remaining * c.flex / totalFlex;
        }
        break;
      }
      for (final c in under) {
        widths[c.id] = atLeast(c, c.minWidth);
        remaining -= widths[c.id]!;
      }
      pool = pool.where((c) => !under.contains(c)).toList();
    }
    return [for (final c in cols) widths[c.id]!];
  }

  Widget _grid(BuildContext context, List<T> shown) {
    final c = context.madarColors;
    final cols = _visible;
    final room = _figureRoom(context, cols, shown);
    return Container(
      clipBehavior: widget.framed ? Clip.antiAlias : Clip.none,
      decoration: widget.framed
          ? BoxDecoration(
              color: c.card,
              borderRadius: BorderRadius.circular(Radii.card),
              border: Border.all(color: c.hairline),
            )
          : null,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final avail = constraints.maxWidth;
          final widths = _widths(cols, avail, room);
          var extras = _rowPad * 2;
          if (widget.selectable) extras += _selectWidth;
          if (widget.rowActions != null) extras += widget.rowActionsWidth;
          if (widget.expandedBuilder != null) extras += _expandWidth;
          final total = widths.fold<double>(0, (a, w) => a + w) + extras;
          final overflows = total > avail + 0.5;
          final tableWidth = overflows ? total : avail;

          final header = _HeaderRow<T>(
            columns: cols,
            widths: widths,
            sort: _activeSort,
            onSort: _setSort,
            selectable: widget.selectable,
            selectAll: _pageSelectState(shown),
            onSelectAll: (v) {
              final keys = {for (final r in shown) widget.rowKey(r)};
              _setSelection(
                v
                    ? {..._selection, ...keys}
                    : ({..._selection}..removeAll(keys)),
              );
            },
            actionsWidth: widget.rowActions != null
                ? widget.rowActionsWidth
                : null,
            expandable: widget.expandedBuilder != null,
          );
          final lazy = widget.expand && constraints.hasBoundedHeight;
          final built = _stage(shown, lazy);
          final rowWidgets = widget.loading
              ? [
                  for (var i = 0; i < 6; i++)
                    _SkeletonRow(
                      widths: widths,
                      extras: extras,
                      last: i == 6 - 1,
                    ),
                ]
              : [
                  for (var i = 0; i < built; i++)
                    _row(
                      context,
                      shown[i],
                      cols,
                      widths,
                      i == shown.length - 1,
                    ),
                  if (built < shown.length)
                    SizedBox(
                      height:
                          (shown.length - built) * (DashMetrics.tableRow + 1),
                    ),
                ];

          Widget table;
          if (lazy) {
            table = SizedBox(
              width: tableWidth,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  header,
                  Expanded(
                    child: ListView(
                      padding: EdgeInsets.zero,
                      children: rowWidgets,
                    ),
                  ),
                ],
              ),
            );
          } else {
            table = SizedBox(
              width: tableWidth,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [header, ...rowWidgets],
              ),
            );
          }
          if (overflows) {
            table = Scrollbar(
              notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: table,
              ),
            );
          }
          return table;
        },
      ),
    );
  }

  bool? _pageSelectState(List<T> shown) {
    if (shown.isEmpty) return false;
    final n = shown.where((r) => _selection.contains(widget.rowKey(r))).length;
    if (n == 0) return false;
    if (n == shown.length) return true;
    return null;
  }

  Widget _row(
    BuildContext context,
    T row,
    List<DashColumn<T>> cols,
    List<double> widths,
    bool last,
  ) {
    final c = context.madarColors;
    final key = widget.rowKey(row);
    final selected =
        widget.selectedRowKey != null && widget.selectedRowKey == key;
    final expandedContent = widget.expandedBuilder?.call(context, row);
    final open =
        widget.expandedBuilder != null &&
        _expanded.contains(key) &&
        expandedContent != null;
    final checked = _selection.contains(key);
    final t = context.dashStrings;
    final tap = _tapOf(row);

    Widget rowFace(DashPressState s) => Container(
      constraints: const BoxConstraints(minHeight: DashMetrics.tableRow),
      padding: const EdgeInsets.symmetric(horizontal: _rowPad),
      // The rail is drawn over the row, so it never takes the cells' width.
      foregroundDecoration: selected
          ? BoxDecoration(
              border: BorderDirectional(
                start: BorderSide(color: c.accent, width: kMadarRailWidth),
              ),
            )
          : null,
      decoration: BoxDecoration(
        color: selected
            ? c.hover
            : (s.highlighted || s.focused) && tap != null
            ? c.hover.withValues(alpha: 0.5)
            : null,
      ),
      child: Row(
        children: [
          if (widget.selectable)
            SizedBox(
              width: _selectWidth,
              child: DashCheckbox(
                value: checked,
                semanticLabel: t.selectRow,
                onChanged: (v) => _setSelection(
                  v ? {..._selection, key} : ({..._selection}..remove(key)),
                ),
              ),
            ),
          for (var i = 0; i < cols.length; i++)
            SizedBox(
              width: widths[i],
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: _cellPad,
                  vertical: Space.sm,
                ),
                child: _Cell<T>(column: cols[i], row: row),
              ),
            ),
          if (widget.rowActions != null)
            SizedBox(
              width: widget.rowActionsWidth,
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: widget.rowActions!(context, row),
              ),
            ),
          if (widget.expandedBuilder != null)
            SizedBox(
              width: _expandWidth,
              child: expandedContent == null
                  ? null
                  : Center(
                      child: _ExpandButton(
                        open: open,
                        label: t.details,
                        onTap: () => setState(
                          () =>
                              open ? _expanded.remove(key) : _expanded.add(key),
                        ),
                      ),
                    ),
            ),
        ],
      ),
    );

    Widget face = tap == null
        ? rowFace(const DashPressState())
        : DashPressable(
            onTap: () => tap(row),
            onIntent: _rowIntent(row),
            to: widget.rowTo?.call(row),
            selected: selected,
            pressScale: false,
            semanticLabel:
                widget.rowSemanticLabel?.call(row) ?? _firstText(row),
            builder: (context, s) => rowFace(s),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        face,
        if (open)
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.card,
              vertical: Space.lg,
            ),
            decoration: BoxDecoration(
              color: c.bg.withValues(alpha: 0.6),
              border: Border(top: BorderSide(color: c.hairline)),
            ),
            child: expandedContent,
          ),
        if (!last) Divider(height: 1, thickness: 1, color: c.hairline),
      ],
    );
  }

  /// [DashDataTable.onRowTap] for [row], null when the row opens nothing.
  ValueChanged<T>? _tapOf(T row) {
    final f = widget.onRowTap;
    if (f == null || !(widget.rowTappable?.call(row) ?? true)) return null;
    return f;
  }

  VoidCallback? _rowIntent(T row) {
    final f = widget.onRowIntent;
    return f == null ? null : () => f(row);
  }

  String? _firstText(T row) {
    for (final col in widget.columns) {
      final v = col.text?.call(row);
      if (v != null && v.isNotEmpty) return v;
    }
    return null;
  }

  // ── Picture cards ──────────────────────────────────────────────────

  static const double _cardMin = 210;
  static const double _cardGap = Space.md;

  /// As many across as fit at 210 (five on a 1440 screen), never fewer than
  /// two: a phone's cards are narrower.
  Widget _cardGrid(BuildContext context, List<T> shown) => LayoutBuilder(
    builder: (context, box) {
      final across = math.max(
        2,
        ((box.maxWidth + _cardGap) / (_cardMin + _cardGap)).floor(),
      );
      final w = (box.maxWidth - _cardGap * (across - 1)) / across;
      final built = widget.loading ? across * 3 : _stage(shown, false);
      Widget card(int i) => widget.loading
          ? _skeletonCard(context, w)
          : _card(context, shown[i], w);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: _cardGap,
        children: [
          for (var i = 0; i < built; i += across)
            // A row's cards are as tall as its tallest.
            DashEqualHeightRow(
              slots: across,
              gap: _cardGap,
              textDirection: Directionality.of(context),
              children: [
                for (var j = i; j < math.min(i + across, built); j++) card(j),
              ],
            ),
          if (!widget.loading && built < shown.length)
            SizedBox(
              height: ((shown.length - built) / across).ceil() * (w / 2 + 96),
            ),
        ],
      );
    },
  );

  Widget _skeletonCard(BuildContext context, double w) => Container(
    decoration: BoxDecoration(
      color: context.madarColors.card,
      borderRadius: BorderRadius.circular(Radii.card),
      border: Border.all(color: context.madarColors.hairline),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.cards!.picture != null)
          DashSkeleton(height: w / 2, radius: Radii.card),
        Padding(
          padding: const EdgeInsets.all(Space.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.sm,
            children: [
              DashSkeleton(width: w * 0.6),
              DashSkeleton(width: w * 0.4, height: Space.md),
              DashSkeleton(width: w * 0.3),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _card(BuildContext context, T row, double w) {
    final c = context.madarColors;
    final key = widget.rowKey(row);
    final selected =
        widget.selectedRowKey != null && widget.selectedRowKey == key;
    final tap = _tapOf(row);
    final cols = [
      for (final col in _visible)
        if (col.card != DashCardRole.hidden) col,
    ];
    final title =
        cols.firstWhereOrNull((col) => col.phone == DashPhoneRole.title) ??
        cols.firstOrNull;
    final rest = [
      for (final col in cols)
        if (col != title) col,
    ];
    final ends = [
      for (final x in rest)
        if (x.card == DashCardRole.end) x,
    ];
    final controls = [
      for (final x in rest)
        if (x.card == DashCardRole.control) x,
    ];
    final facts = [
      for (final x in rest)
        if (x.card != DashCardRole.end && x.card != DashCardRole.control) x,
    ];
    final last = ends.isEmpty || facts.isEmpty ? null : facts.removeLast();

    Widget value(DashColumn<T> col) =>
        col.cell?.call(context, row) ??
        (col.numeric
            ? Text(
                dashFigure(col.text?.call(row) ?? ''),
                style: DashType.mono.copyWith(color: c.textPrimary),
              )
            : DashDataText(
                col.text?.call(row) ?? '',
                style: DashType.body.copyWith(color: c.textPrimary),
              ));
    Widget fact(DashColumn<T> col) => col.card == DashCardRole.plain
        ? Semantics(label: col.label, child: value(col))
        : Wrap(
            spacing: Space.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${col.label}:',
                style: DashType.small.copyWith(color: c.textSecondary),
              ),
              value(col),
            ],
          );

    final head = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.cards!.picture case final picture?)
          ClipRRect(
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(Radii.card - 1),
            ),
            child: ColoredBox(
              color: c.muted.withValues(alpha: 0.6),
              child: SizedBox(height: w / 2, child: picture(context, row)),
            ),
          ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            Space.md,
            Space.sm + DashMetrics.hair,
            Space.md,
            DashMetrics.hair,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: DashMetrics.hair,
            children: [
              // The ⋮ is taller than the name's line and must not make it
              // taller: it hangs over the card's corner (below).
              Padding(
                padding: EdgeInsetsDirectional.only(
                  end: widget.rowActions == null ? 0 : Space.xxl,
                ),
                child: title == null
                    ? null
                    : title.cell?.call(context, row) ??
                          DashDataText(
                            title.text?.call(row) ?? '',
                            style: DashType.bodyStrong.copyWith(
                              color: c.textPrimary,
                            ),
                          ),
              ),
              for (final col in facts) fact(col),
            ],
          ),
        ),
      ],
    );
    // A card as tall as its row's tallest keeps its price and its switch at
    // the foot, level with its neighbours'.
    final face = Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        head,
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            Space.md,
            0,
            Space.md,
            Space.sm + DashMetrics.hair,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: DashMetrics.hair,
            children: [
              if (ends.isNotEmpty)
                Row(
                  spacing: Space.sm,
                  children: [
                    Expanded(
                      child: last == null
                          ? const SizedBox.shrink()
                          : fact(last),
                    ),
                    for (final col in ends) value(col),
                  ],
                ),
              for (final col in controls)
                Row(
                  spacing: Space.sm,
                  children: [
                    Expanded(
                      child: ExcludeSemantics(
                        child: Text(
                          col.label,
                          style: DashType.small.copyWith(
                            color: c.textSecondary,
                          ),
                        ),
                      ),
                    ),
                    value(col),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
    final card = DashCard(
      key: ValueKey(key),
      selected: selected,
      padding: EdgeInsets.zero,
      onTap: tap == null ? null : () => tap(row),
      onIntent: tap == null ? null : _rowIntent(row),
      to: tap == null ? null : widget.rowTo?.call(row),
      semanticLabel: widget.rowSemanticLabel?.call(row) ?? _firstText(row),
      child: face,
    );
    final actions = widget.rowActions?.call(context, row);
    if (actions == null) return card;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        card,
        PositionedDirectional(
          top: widget.cards!.picture == null ? 0 : w / 2,
          end: 0,
          child: actions,
        ),
      ],
    );
  }

  // ── Phone: cards ─────────────────────────────────────────────────────

  Widget _phoneList(BuildContext context, List<T> shown) {
    final built = _stage(shown, false);
    if (widget.loading) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          for (var i = 0; i < 4; i++)
            const DashSkeleton(height: Space.xxl * 3, radius: Radii.card),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        for (final r in shown.take(built)) _phoneCard(context, r),
        if (built < shown.length)
          SizedBox(height: (shown.length - built) * (Space.xxl * 3 + Space.sm)),
      ],
    );
  }

  Widget _phoneCard(BuildContext context, T row) {
    final c = context.madarColors;
    final t = context.dashStrings;
    final key = widget.rowKey(row);
    final selected =
        widget.selectedRowKey != null && widget.selectedRowKey == key;
    final tap = _tapOf(row);
    if (widget.rowCardBuilder != null) {
      final card = widget.rowCardBuilder!(context, row);
      if (tap == null) return card;
      return DashPressable(
        onTap: () => tap(row),
        onIntent: _rowIntent(row),
        to: widget.rowTo?.call(row),
        selected: selected,
        semanticLabel: widget.rowSemanticLabel?.call(row) ?? _firstText(row),
        builder: (context, s) => card,
      );
    }
    final cols = [
      for (final col in _visible)
        if (col.phone != DashPhoneRole.hidden) col,
    ];
    final titleCol =
        cols.firstWhereOrNull((col) => col.phone == DashPhoneRole.title) ??
        cols.firstOrNull;
    final rest = [
      for (final col in cols)
        if (col != titleCol) col,
    ];
    final expandedContent = widget.expandedBuilder?.call(context, row);
    final open = expandedContent != null && _expanded.contains(key);

    final card = DashCard(
      selected: selected,
      onTap: tap == null ? null : () => tap(row),
      onIntent: tap == null ? null : _rowIntent(row),
      to: tap == null ? null : widget.rowTo?.call(row),
      semanticLabel: widget.rowSemanticLabel?.call(row) ?? _firstText(row),
      padding: const EdgeInsets.all(Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            spacing: Space.sm,
            children: [
              if (widget.selectable)
                SizedBox(
                  width: DashMetrics.checkbox + Space.xs,
                  height: DashMetrics.target,
                  child: OverflowBox(
                    maxWidth: DashMetrics.target,
                    maxHeight: DashMetrics.target,
                    alignment: AlignmentDirectional.centerStart,
                    child: DashCheckbox(
                      value: _selection.contains(key),
                      semanticLabel: t.selectRow,
                      alignStart: true,
                      onChanged: (v) => _setSelection(
                        v
                            ? {..._selection, key}
                            : ({..._selection}..remove(key)),
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: titleCol == null
                    ? const SizedBox.shrink()
                    : DefaultTextStyle.merge(
                        style: DashType.sectionTitle.copyWith(
                          color: c.textPrimary,
                        ),
                        child: _Cell<T>(
                          column: titleCol,
                          row: row,
                          title: true,
                        ),
                      ),
              ),
              if (widget.rowActions != null) widget.rowActions!(context, row),
              if (expandedContent != null)
                _ExpandButton(
                  open: open,
                  label: t.details,
                  onTap: () => setState(
                    () => open ? _expanded.remove(key) : _expanded.add(key),
                  ),
                ),
            ],
          ),
          if (rest.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Space.sm),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final w = (constraints.maxWidth - Space.lg) / 2;
                  return Wrap(
                    spacing: Space.lg,
                    runSpacing: Space.sm,
                    children: [
                      for (final col in rest)
                        SizedBox(
                          width: w,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                col.label,
                                style: DashType.small.copyWith(
                                  color: c.textSecondary,
                                ),
                              ),
                              const SizedBox(height: DashMetrics.hair),
                              _Cell<T>(column: col, row: row, phone: true),
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          if (open)
            Container(
              margin: const EdgeInsets.only(top: Space.md),
              padding: const EdgeInsets.only(top: Space.md),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: c.hairline)),
              ),
              child: expandedContent,
            ),
        ],
      ),
    );
    return card;
  }
}

class _Cell<T> extends StatelessWidget {
  const _Cell({
    required this.column,
    required this.row,
    this.title = false,
    this.phone = false,
  });
  final DashColumn<T> column;
  final T row;
  final bool title;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final align = phone || title ? DashAlign.start : column.resolvedAlign;
    final alignment = switch (align) {
      DashAlign.start => AlignmentDirectional.centerStart,
      DashAlign.center => AlignmentDirectional.center,
      DashAlign.end => AlignmentDirectional.centerEnd,
    };
    final style = title
        ? DashType.sectionTitle.copyWith(color: c.textPrimary)
        : column.numeric
        ? DashType.mono.copyWith(color: c.textPrimary)
        : DashType.body.copyWith(color: c.textPrimary);
    Widget child;
    if (column.cell != null) {
      child = DefaultTextStyle.merge(
        style: style,
        // A cell of two lines reads from the column's edge on both.
        textAlign: align == DashAlign.end ? TextAlign.end : null,
        child: column.cell!(context, row),
      );
    } else {
      final v = column.text?.call(row) ?? '';
      child = column.numeric
          ? MadarClippedText(
              dashFigure(v),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
              textAlign: switch (align) {
                DashAlign.start => TextAlign.start,
                DashAlign.center => TextAlign.center,
                DashAlign.end => TextAlign.end,
              },
            )
          : DashDataText(v, maxLines: 1, align: alignment, style: style);
    }
    return Align(
      alignment: alignment,
      widthFactor: phone || title ? 1 : null,
      child: child,
    );
  }
}

class _HeaderRow<T> extends StatelessWidget {
  const _HeaderRow({
    required this.columns,
    required this.widths,
    required this.sort,
    required this.onSort,
    required this.selectable,
    required this.selectAll,
    required this.onSelectAll,
    required this.actionsWidth,
    required this.expandable,
  });

  final List<DashColumn<T>> columns;
  final List<double> widths;
  final DashSort? sort;
  final ValueChanged<String> onSort;
  final bool selectable;
  final bool? selectAll;
  final ValueChanged<bool> onSelectAll;
  final double? actionsWidth;
  final bool expandable;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final t = context.dashStrings;
    return Container(
      height: DashMetrics.tableHeader,
      padding: const EdgeInsets.symmetric(
        horizontal: _DashDataTableState._rowPad,
      ),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.hairline)),
      ),
      child: Row(
        children: [
          if (selectable)
            SizedBox(
              width: _DashDataTableState._selectWidth,
              child: DashCheckbox(
                value: selectAll,
                semanticLabel: t.selectAll,
                onChanged: (v) => onSelectAll(selectAll != true),
              ),
            ),
          for (var i = 0; i < columns.length; i++)
            SizedBox(
              width: widths[i],
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: _DashDataTableState._cellPad,
                ),
                child: _HeaderCell<T>(
                  column: columns[i],
                  sorted: sort?.columnId == columns[i].id ? sort : null,
                  onSort: () => onSort(columns[i].id),
                ),
              ),
            ),
          if (actionsWidth != null)
            SizedBox(
              width: actionsWidth,
              child: Semantics(
                label: t.actions,
                child: const SizedBox.shrink(),
              ),
            ),
          if (expandable)
            const SizedBox(width: _DashDataTableState._expandWidth),
        ],
      ),
    );
  }
}

class _HeaderCell<T> extends StatelessWidget {
  const _HeaderCell({
    required this.column,
    required this.sorted,
    required this.onSort,
  });
  final DashColumn<T> column;
  final DashSort? sorted;
  final VoidCallback onSort;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final alignment = switch (column.resolvedAlign) {
      DashAlign.start => AlignmentDirectional.centerStart,
      DashAlign.center => AlignmentDirectional.center,
      DashAlign.end => AlignmentDirectional.centerEnd,
    };
    final label = column.label.toUpperCase();
    if (!column.canSort) {
      return Align(
        alignment: alignment,
        child: MadarClippedText(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: DashType.tableHeader.copyWith(color: c.textSecondary),
        ),
      );
    }
    final icon = sorted == null
        ? 'chevrons-up-down'
        : sorted!.descending
        ? 'arrow-down'
        : 'arrow-up';
    return Align(
      alignment: alignment,
      child: DashPressable(
        onTap: onSort,
        pressScale: false,
        semanticLabel: column.label,
        excludeChildSemantics: true,
        selected: sorted != null,
        builder: (context, s) {
          final fg = sorted != null || s.hovered
              ? c.textPrimary
              : c.textSecondary;
          return Container(
            height: DashMetrics.tableHeader,
            foregroundDecoration: dashFocusRing(
              context,
              s,
              BorderRadius.circular(Radii.xs),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: Space.xs,
              children: [
                Flexible(
                  child: MadarClippedText(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: DashType.tableHeader.copyWith(color: fg),
                  ),
                ),
                Opacity(
                  opacity: sorted == null ? 0.5 : 1,
                  child: DashIcon(icon, size: IconSize.xs, color: fg),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SkeletonRow extends StatelessWidget {
  const _SkeletonRow({
    required this.widths,
    required this.extras,
    required this.last,
  });
  final List<double> widths;
  final double extras;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Container(
      height: DashMetrics.tableRow,
      padding: const EdgeInsets.symmetric(
        horizontal: _DashDataTableState._rowPad,
      ),
      decoration: BoxDecoration(
        border: last ? null : Border(bottom: BorderSide(color: c.hairline)),
      ),
      child: ExcludeSemantics(
        child: Row(
          children: [
            for (var i = 0; i < widths.length; i++)
              SizedBox(
                width: widths[i],
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: _DashDataTableState._cellPad,
                  ),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: DashSkeleton(
                      width: math.min(
                        160,
                        (widths[i] - _DashDataTableState._cellPad * 2) *
                            (i == 0 ? 0.75 : 0.5),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ExpandButton extends StatelessWidget {
  const _ExpandButton({
    required this.open,
    required this.label,
    required this.onTap,
  });
  final bool open;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return DashPressable(
      onTap: onTap,
      semanticLabel: label,
      excludeChildSemantics: true,
      pressScale: false,
      builder: (context, s) => Container(
        width: DashMetrics.target,
        height: DashMetrics.target,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: s.highlighted ? c.hover : null,
          borderRadius: BorderRadius.circular(Radii.sm),
        ),
        child: AnimatedRotation(
          turns: open ? 0.5 : 0,
          duration: DashMotion.of(context, DashMotion.base),
          child: DashIcon(
            'chevron-down',
            size: IconSize.sm,
            color: c.textPrimary,
          ),
        ),
      ),
    );
  }
}

class _BulkBar extends StatelessWidget {
  const _BulkBar({
    required this.count,
    required this.onClear,
    required this.child,
  });
  final int count;
  final VoidCallback onClear;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final t = context.dashStrings;
    return Container(
      padding: const EdgeInsetsDirectional.only(start: Space.md, end: Space.xs),
      decoration: BoxDecoration(
        color: c.muted.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(Radii.control),
        border: Border.all(color: c.hairline),
      ),
      child: Row(
        spacing: Space.md,
        children: [
          DashBadge(t.selectedCount(count)),
          Expanded(
            child: Wrap(
              spacing: Space.sm,
              runSpacing: Space.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [child],
            ),
          ),
          DashIconButton(
            icon: 'x',
            semanticLabel: t.clearAll,
            onPressed: onClear,
            iconSize: IconSize.xs,
          ),
        ],
      ),
    );
  }
}
