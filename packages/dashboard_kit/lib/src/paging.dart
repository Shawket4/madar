import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:rust_bridge_dashboard/rules.dart' as rules;

import 'buttons.dart';
import 'controls.dart';
import 'foundation/l10n.dart';
import 'foundation/press.dart';
import 'foundation/tokens.dart';
import 'select.dart';

/// How every paged list in the dashboard pages. The rule is madar-shared's
/// (`madar-paging`, reached through the dashboard bridge: the same Rust the
/// web dashboard runs as WebAssembly); the kit only calls it:
///
/// * rows per page are 10 / 25 / 50 / 100 / 200, default 25, the same on
///   every list (tables and card grids alike);
/// * the choice is ONE for every list on this device ([DashPageSizeScope],
///   which dashboard_core fills from its remembered preference);
/// * exports, option windows, top-N reads and `perPage: 1` count probes are
///   not lists: they keep their own sizes and never read this.
abstract final class DashPaging {
  /// Cells the numbered window uses on a wide screen: `1 2 [3] 4 5 … 50`.
  static const int slots = 7;

  /// The rows-per-page choices.
  static List<int> get sizes => rules.pagingSizes().toList();

  /// Rows per page where nobody chose.
  static int get defaultSize => rules.pagingDefaultSize();

  /// A stored or requested size as an allowed one (anything else is the
  /// default).
  static int normalize(int? requested) =>
      rules.pagingNormalizeSize(requested: requested ?? 0);

  /// The page (1-based) that keeps the first visible row on screen when the
  /// size changes.
  static int resize(int page, int oldSize, int newSize) =>
      rules.pagingResize(page: page, oldSize: oldSize, newSize: newSize);

  /// What was typed into "Go to page", clamped into `1..=lastPage`; null
  /// when it is not a whole number (rejected).
  static int? goTo(String typed, int lastPage) =>
      rules.pagingGoTo(typed: typed, lastPage: lastPage);

  /// The pager for a list: the page (1-based) clamped, the range, the
  /// numbered window. [total] is the whole filtered list's row count, or
  /// null when the list cannot know it (then [shown], the rows on this page,
  /// and [hasMore], rows exist past it, stand in); with [hasMore] a [total]
  /// is only the rows held so far.
  static rules.PagingView view({
    required int page,
    required int size,
    int? total,
    int shown = 0,
    bool hasMore = false,
    int slots = DashPaging.slots,
  }) => rules.pagingView(
    page: page,
    size: size,
    total: total,
    shown: shown,
    hasMore: hasMore,
    slots: slots,
  );

  /// Whether a list shows its pager: when it has more than one page, or
  /// enough rows that another size would change what is on screen. A short
  /// list (the smallest size or fewer, on one page) carries no control.
  static bool shows(rules.PagingView view) =>
      view.page > 1 ||
      view.hasNext ||
      (view.total ?? view.to).toInt() > sizes.first;

  /// One page of a limit/offset endpoint that returns no total: one row
  /// more than the page is asked for, so the answer says whether a next
  /// page exists.
  static ({int limit, int offset}) window(int page, int size) =>
      (limit: size + 1, offset: (page < 1 ? 0 : page - 1) * size);

  /// The page's rows out of a [window] answer, and whether more follow.
  static ({List<T> rows, bool hasMore}) cut<T>(List<T>? rows, int size) => (
    rows: rows == null
        ? const []
        : (rows.length > size ? rows.sublist(0, size) : rows),
    hasMore: (rows?.length ?? 0) > size,
  );

  /// One page of a list held whole, for a page that pages its own rows and
  /// hands a table or grid the slice ([pageIndex] 0-based, clamped into the
  /// list; pass the list's length as the table's `total`).
  static ({List<T> rows, int pageIndex}) slice<T>(
    List<T> all, {
    required int pageIndex,
    required int size,
  }) {
    final v = view(page: pageIndex + 1, size: size, total: all.length);
    final from = v.from.toInt();
    return (
      rows: all.sublist(from > 0 ? from - 1 : 0, v.to.toInt()),
      pageIndex: v.page - 1,
    );
  }

  /// Whether an export of [rows] rows is large: confirmed first, never
  /// refused.
  static bool isLargeExport(int rows) => rules.isLargeExport(rows: rows);

  /// The row count a large export starts at (madar-paging's; never a
  /// number written here).
  static int get largeExportRows => rules.largeExportRows();
}

/// The rows per page every list under it shows and sets: one choice for the
/// whole dashboard, remembered on the device (dashboard_core fills it from
/// its `pageSizeProvider`). Without one a list pages at the default.
class DashPageSizeScope extends InheritedWidget {
  const DashPageSizeScope({
    required this.size,
    required this.onChanged,
    required super.child,
    super.key,
  });

  /// Rows per page, one of [DashPaging.sizes].
  final int size;
  final ValueChanged<int> onChanged;

  static DashPageSizeScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DashPageSizeScope>();

  /// Rows per page here: the scope's, or the default.
  static int sizeOf(BuildContext context) =>
      maybeOf(context)?.size ?? DashPaging.defaultSize;

  @override
  bool updateShouldNotify(DashPageSizeScope oldWidget) =>
      size != oldWidget.size || onChanged != oldWidget.onChanged;
}

/// A [DashPageSizeScope] that keeps the choice itself, for a subtree with no
/// preference store above it (a kit test, a gallery): every list under it
/// follows one pick.
class DashPageSizeHost extends StatefulWidget {
  const DashPageSizeHost({required this.child, this.initial, super.key});

  final Widget child;
  final int? initial;

  @override
  State<DashPageSizeHost> createState() => _DashPageSizeHostState();
}

class _DashPageSizeHostState extends State<DashPageSizeHost> {
  late int _size = DashPaging.normalize(
    widget.initial ?? DashPaging.defaultSize,
  );

  @override
  Widget build(BuildContext context) => DashPageSizeScope(
    size: _size,
    onChanged: (s) => setState(() => _size = DashPaging.normalize(s)),
    child: widget.child,
  );
}

/// The list holds a window of rows from the newest and pages them here (its
/// search and sort run over the rows it holds): rows exist past the window
/// while [hasMore], and paging past it calls [onMore] to widen it.
@immutable
class DashRowWindow {
  const DashRowWindow({required this.hasMore, required this.onMore});
  final bool hasMore;
  final VoidCallback onMore;
}

/// A figure that keeps its own direction inside Arabic text (LRI, PDI).
String _ltr(String s) => '\u2066$s\u2069';

/// THE pager under every paged list (the web's `Pager`), drawn from
/// madar-paging's [view]. It computes nothing itself.
///
/// * Wide: rows per page, the range ("26–50 of 1,240"), numbered pages with
///   gaps (`‹ 1 2 [3] 4 5 … 50 ›`) and a "Go to page" field.
/// * Narrow (a phone, or a row too tight for the numbers): rows per page,
///   "Page 3 of 50", Previous and Next.
///
/// Figures are Western digits in both languages, each kept whole in Arabic;
/// the arrows point the reading way.
class DashPagination extends StatefulWidget {
  const DashPagination({
    required this.view,
    required this.onPageChanged,
    this.onPageIntent,
    this.narrow,
    super.key,
  });

  final rules.PagingView view;

  /// 1-based.
  final ValueChanged<int> onPageChanged;

  /// A page is about to be asked for ([DashIntent]): warm its read (1-based).
  final ValueChanged<int>? onPageIntent;

  /// Force the layout. Default: narrow on a phone, or when the row itself is
  /// narrower than [wideMin].
  final bool? narrow;

  /// Below this width the row is too tight for numbers and a field.
  static const double wideMin = 640;

  @override
  State<DashPagination> createState() => _DashPaginationState();
}

class _DashPaginationState extends State<DashPagination> {
  String _typed = '';
  bool _rejected = false;

  void _go(int page) {
    if (page != widget.view.page) widget.onPageChanged(page);
  }

  /// A rows-per-page pick: remembered for every list (the scope), and the
  /// list moves to the page that keeps its first row on screen.
  void _resize(int size) {
    final view = widget.view;
    if (size == view.size) return;
    DashPageSizeScope.maybeOf(context)?.onChanged(size);
    _go(DashPaging.resize(view.page, view.size, size));
  }

  void _submitGoTo() {
    final page = DashPaging.goTo(_typed, widget.view.lastPage);
    if (page == null) {
      // Not a whole number: rejected, and the list stays where it is.
      setState(() => _rejected = true);
      return;
    }
    setState(() {
      _rejected = false;
      _typed = '';
    });
    _go(page);
  }

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: context.dashStrings.pagerLabel,
    child: LayoutBuilder(
      builder: (context, box) {
        final narrow =
            widget.narrow ??
            (DashBreakpoints.isPhone(context) ||
                (box.maxWidth.isFinite &&
                    box.maxWidth < DashPagination.wideMin));
        return narrow ? _narrow(context) : _wide(context);
      },
    ),
  );

  TextStyle _muted(BuildContext context) => DashType.body.copyWith(
    color: context.madarColors.textSecondary,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  Widget _sizePicker(BuildContext context, {required bool withLabel}) {
    final t = context.dashStrings;
    final f = context.dashFormats;
    final view = widget.view;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: Space.sm,
      children: [
        if (withLabel)
          ExcludeSemantics(
            child: Text(t.pagerRowsPerPage, style: _muted(context)),
          ),
        DashSelect<int>(
          key: const ValueKey('pager-size'),
          options: [
            for (final s in DashPaging.sizes)
              DashOption(value: s, label: f.number(s)),
          ],
          value: view.size,
          onChanged: _resize,
          semanticLabel: t.pagerRowsPerPage,
          expand: false,
        ),
      ],
    );
  }

  Widget _previous(BuildContext context) {
    final view = widget.view;
    return DashIconButton(
      icon: DashIcon.backward(context),
      semanticLabel: context.dashStrings.previous,
      variant: DashButtonVariant.outline,
      onPressed: view.hasPrev ? () => _go(view.page - 1) : null,
      onIntent: widget.onPageIntent == null || !view.hasPrev
          ? null
          : () => widget.onPageIntent!(view.page - 1),
    );
  }

  Widget _next(BuildContext context) {
    final view = widget.view;
    return DashIconButton(
      icon: DashIcon.forward(context),
      semanticLabel: context.dashStrings.next,
      variant: DashButtonVariant.outline,
      onPressed: view.hasNext ? () => _go(view.page + 1) : null,
      onIntent: widget.onPageIntent == null || !view.hasNext
          ? null
          : () => widget.onPageIntent!(view.page + 1),
    );
  }

  Widget _narrow(BuildContext context) {
    final t = context.dashStrings;
    final f = context.dashFormats;
    final view = widget.view;
    final label = view.pageCount == null
        ? t.pagerPageOnly(_ltr(f.number(view.page)))
        : t.page(_ltr(f.number(view.page)), _ltr(f.number(view.pageCount!)));
    return Row(
      key: const ValueKey('pager-narrow'),
      spacing: Space.sm,
      children: [
        _sizePicker(context, withLabel: false),
        Expanded(
          child: MadarClippedText(
            label,
            key: const ValueKey('pager-range'),
            style: _muted(context),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        _previous(context),
        _next(context),
      ],
    );
  }

  Widget _wide(BuildContext context) {
    final t = context.dashStrings;
    final f = context.dashFormats;
    final c = context.madarColors;
    final view = widget.view;
    final range = _ltr(
      '${f.number(view.from.toInt())}–${f.number(view.to.toInt())}',
    );
    final rangeLabel = view.total == null
        ? range
        : t.pagerRange(range, _ltr(f.number(view.total!.toInt())));
    return Wrap(
      key: const ValueKey('pager-wide'),
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: Space.lg,
      runSpacing: Space.sm,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: Space.lg,
          children: [
            _sizePicker(context, withLabel: true),
            Text(
              rangeLabel,
              key: const ValueKey('pager-range'),
              style: _muted(context),
            ),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: Space.xs,
          children: [
            _previous(context),
            for (final (i, slot) in view.window.indexed)
              if (slot == 0)
                // A gap: pages left out (never fewer than two).
                ExcludeSemantics(
                  key: ValueKey('pager-gap-$i'),
                  child: SizedBox(
                    width: DashMetrics.target * 0.75,
                    child: Text(
                      '…',
                      textAlign: TextAlign.center,
                      style: DashType.body.copyWith(color: c.textSecondary),
                    ),
                  ),
                )
              else
                Semantics(
                  selected: slot == view.page,
                  child: DashButton(
                    key: ValueKey('pager-page-$slot'),
                    label: f.number(slot),
                    semanticLabel: t.pagerPageOnly(f.number(slot)),
                    variant: slot == view.page
                        ? DashButtonVariant.primary
                        : DashButtonVariant.ghost,
                    size: DashButtonSize.compact,
                    onPressed: () => _go(slot),
                    onIntent: widget.onPageIntent == null || slot == view.page
                        ? null
                        : () => widget.onPageIntent!(slot),
                  ),
                ),
            _next(context),
            if (view.lastPage > 1) ...[
              const SizedBox(width: Space.md),
              ExcludeSemantics(
                child: Text(t.pagerGoTo, style: _muted(context)),
              ),
              const SizedBox(width: Space.xs),
              SizedBox(
                width: 72,
                child: DashTextInput(
                  key: const ValueKey('pager-goto'),
                  value: _typed,
                  onChanged: (v) => setState(() {
                    _typed = v;
                    _rejected = false;
                  }),
                  onSubmitted: (_) => _submitGoTo(),
                  semanticLabel: _rejected
                      ? '${t.pagerGoTo}. ${t.pagerGoToInvalid}'
                      : t.pagerGoTo,
                  invalid: _rejected,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.go,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.center,
                  mono: true,
                ),
              ),
              if (_rejected) ...[
                const SizedBox(width: Space.sm),
                Text(
                  t.pagerGoToInvalid,
                  key: const ValueKey('pager-goto-error'),
                  style: DashType.body.copyWith(
                    color: DashTone.danger.foreground(c),
                  ),
                ),
              ],
            ],
          ],
        ),
      ],
    );
  }
}

/// The pager of a server-paged list that draws its own rows (a card list, a
/// matrix; [DashDataTable] and [DashEditableCardGrid] do this themselves):
/// what the endpoint counted becomes the shared view at the device's rows
/// per page. Nothing is drawn for a short single page. Pages are 0-based
/// here, as in the table's props. Draw it once the read has settled: a page
/// past the end (rows were deleted) is then written back as the last one.
class DashListPager extends StatelessWidget {
  const DashListPager({
    required this.pageIndex,
    required this.shown,
    required this.onPageChanged,
    this.total,
    this.hasMore = false,
    this.onPageIntent,
    super.key,
  });

  final int pageIndex;

  /// Rows on this page.
  final int shown;

  /// Rows in the whole filtered list, when the endpoint counts them; else
  /// [hasMore] says rows exist past this page.
  final int? total;
  final bool hasMore;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<int>? onPageIntent;

  @override
  Widget build(BuildContext context) {
    final view = DashPaging.view(
      page: pageIndex + 1,
      size: DashPageSizeScope.sizeOf(context),
      total: total,
      shown: shown,
      hasMore: hasMore,
    );
    if (total != null && view.page != pageIndex + 1) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => onPageChanged(view.page - 1),
      );
    }
    if (!DashPaging.shows(view)) return const SizedBox.shrink();
    return DashPagination(
      view: view,
      onPageChanged: (p) => onPageChanged(p - 1),
      onPageIntent: onPageIntent == null ? null : (p) => onPageIntent!(p - 1),
    );
  }
}
