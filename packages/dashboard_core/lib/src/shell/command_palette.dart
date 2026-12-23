/// The command palette (`command-palette.tsx`): Ctrl/Cmd+K anywhere in the
/// frame (or the search action), a search field, and every place this person
/// may go: the pages under the sidebar's headings, their tabs by name, what
/// they add, the settings panes. Typing narrows and ranks them, the arrows
/// move, Enter opens.
library;

import 'package:dashboard_core/src/i18n/i18n_providers.dart';
import 'package:dashboard_core/src/routes/nav.dart' show NavLeaf;
import 'package:dashboard_core/src/shell/prefetch.dart';
import 'package:dashboard_core/src/shell/shell_nav.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

/// One place to jump to: a page, a tab of a page under its own name, what a
/// page adds, or a settings pane.
class PaletteItem {
  const PaletteItem({
    required this.to,
    required this.label,
    required this.icon,
    this.site,
    this.within,
    this.words = '',
  });

  /// The address, its tab included.
  final String to;
  final String label;
  final String icon;

  /// Another of Madar's web apps, opened outside this one.
  final NavLeaf? site;

  /// The page a tab belongs to, said beside it.
  final String? within;

  /// Other words people look for it by.
  final String words;

  String get rest => '${within ?? ''} $words $to';
}

/// Every place this person may go, under the sidebar's own headings: each
/// page, what it adds, its tabs when their name is not the page's own, then
/// the settings panes (`placesOf`).
List<(String, List<PaletteItem>)> palettePlaces(VisibleNav nav, Translator t) {
  String of(({String key, String fallback}) w) =>
      t(w.key, defaultValue: w.fallback);
  return [
    for (final g in nav.groups)
      (
        t(g.labelKey, defaultValue: g.fallback),
        [
          for (final l in g.entries) ...[
            if (t(l.labelKey, defaultValue: l.fallback) case final label) ...[
              PaletteItem(
                to: l.to,
                label: label,
                icon: l.icon,
                site: l.site == null ? null : l,
                words: l.words == null ? '' : of(l.words!),
              ),
              if (l.add case final add? when nav.mayAdd(l))
                PaletteItem(
                  to: add.to,
                  label: t(add.labelKey, defaultValue: add.fallback),
                  within: label,
                  icon: 'plus',
                ),
              for (final tab in nav.tabsOf(l))
                if (t(tab.labelKey, defaultValue: tab.fallback) case final name
                    when name != label)
                  PaletteItem(
                    to: '${l.to}?tab=${tab.value}',
                    label: name,
                    within: label,
                    icon: l.icon,
                  ),
            ],
          ],
        ],
      ),
    // "Settings" itself is a page above.
    if ([
          for (final p in nav.settings.expand((g) => g.items))
            if (p.to != '/settings')
              PaletteItem(
                to: p.to,
                label: t(p.labelKey, defaultValue: p.fallback),
                icon: p.icon,
              ),
        ]
        case final panes when panes.isNotEmpty)
      (t('nav.settings', defaultValue: 'Settings'), panes),
  ];
}

/// The palette's groups for [query]: everything without one; with one, only
/// what matches, best first, the groups ordered by their best match.
List<(String, List<PaletteItem>)> paletteGroups(
  List<(String, List<PaletteItem>)> places,
  String query,
) {
  if (query.trim().isEmpty) return places;
  final out = <(String, List<PaletteItem>, double)>[];
  for (final (heading, items) in places) {
    final scored = [
      for (final i in items)
        if (matchPlace(i.label, i.rest, query) case final score when score > 0)
          (i, score),
    ];
    if (scored.isEmpty) continue;
    mergeSort(scored, compare: (a, b) => b.$2.compareTo(a.$2));
    out.add((heading, [for (final s in scored) s.$1], scored.first.$2));
  }
  mergeSort(out, compare: (a, b) => b.$3.compareTo(a.$3));
  return [for (final g in out) (g.$1, g.$2)];
}

/// The palette list's cap on a wide window (cmdk's `max-h-[300px]` plus
/// the 44-point rows).
const double paletteListMaxHeight = 360;

/// Whether the platform's command key is ⌘ (Apple) rather than Ctrl.
bool get _apple =>
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.iOS;

/// The shortcut's face (`⌘K` / `Ctrl K`).
String get paletteShortcutLabel => _apple ? '⌘K' : 'Ctrl K';

/// Whether [event] is the palette's shortcut (Ctrl+K or Cmd+K).
bool isPaletteShortcut(KeyEvent event) {
  if (event is! KeyDownEvent) return false;
  if (event.logicalKey != LogicalKeyboardKey.keyK) return false;
  final k = HardwareKeyboard.instance;
  return k.isMetaPressed || k.isControlPressed;
}

/// The open palette's token: one palette at a time, whoever opened it (the
/// search action, the phone's search, Ctrl/Cmd+K).
Object? _openPalette;

/// Whether a palette is open now.
bool get dashPaletteOpen => _openPalette != null;

/// Opens the palette over [context]; resolves when it closes. Does nothing
/// while one is already open.
Future<void> showDashCommandPalette(BuildContext context) async {
  if (dashPaletteOpen) return;
  final token = _openPalette = Object();
  try {
    await showDashDialog<void>(
      context,
      width: DashMetrics.dialog,
      builder: (context) => const DashCommandPalette(),
    );
  } finally {
    if (identical(_openPalette, token)) _openPalette = null;
  }
}

/// The palette's body.
class DashCommandPalette extends ConsumerStatefulWidget {
  const DashCommandPalette({super.key});

  @override
  ConsumerState<DashCommandPalette> createState() => _PaletteState();
}

class _PaletteState extends ConsumerState<DashCommandPalette> {
  String _query = '';
  int _cursor = 0;
  final _scroll = ScrollController();
  final _cursorKey = GlobalKey();

  /// A palette torn down without closing (its navigator gone) never resolves
  /// its dialog's future: it frees the flag itself.
  final Object? _token = _openPalette;

  @override
  void dispose() {
    if (identical(_openPalette, _token)) _openPalette = null;
    _scroll.dispose();
    super.dispose();
  }

  /// Moves the highlight by [step] and keeps its row in sight (cmdk scrolls
  /// the selected item into view).
  void _move(int step, int count) {
    if (count == 0) return;
    setState(() => _cursor = (_cursor + step).clamp(0, count - 1));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _cursorKey.currentContext;
      if (row == null) return;
      Scrollable.ensureVisible(
        row,
        alignmentPolicy: step > 0
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    });
  }

  void _open(PaletteItem item) {
    final router = GoRouter.of(context);
    Navigator.of(context).pop();
    if (item.site case final leaf?) {
      openLeaf(ref, leaf, router.go);
    } else {
      router.go(item.to);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final groups = paletteGroups(
      palettePlaces(ref.watch(visibleNavProvider), t),
      _query,
    );
    final flat = [for (final g in groups) ...g.$2];
    if (_cursor >= flat.length) _cursor = flat.isEmpty ? 0 : flat.length - 1;
    final phone = DashBreakpoints.isPhone(context);
    var index = 0;
    final list = flat.isEmpty
        ? Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.xl),
            child: Center(
              child: Text(
                t('common.noResults', defaultValue: 'No results found'),
                style: DashType.body.copyWith(color: c.textSecondary),
              ),
            ),
          )
        // Every row built (a few dozen): a lazy list never builds the row
        // below the fold, so the highlight could not be scrolled to.
        : SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.all(Space.xs),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final g in groups) ...[
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      Space.sm,
                      Space.sm,
                      Space.sm,
                      Space.xs,
                    ),
                    child: Semantics(
                      header: true,
                      child: Text(
                        g.$1,
                        style: DashType.smallMedium.copyWith(
                          color: c.textSecondary,
                        ),
                      ),
                    ),
                  ),
                  for (final item in g.$2)
                    PrefetchOnIntent(
                      to: item.to,
                      child: _PaletteRow(
                        key: index == _cursor ? _cursorKey : null,
                        item: item,
                        selected: index++ == _cursor,
                        onTap: () => _open(item),
                      ),
                    ),
                ],
              ],
            ),
          );
    // The title and the hint are for screen readers only, as on the web
    // (`DialogHeader className="sr-only"`); the close × sits beside the field.
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: t('common.search', defaultValue: 'Search…'),
      hint: t('commandPalette.hint', defaultValue: 'Jump to any page'),
      child: Padding(
        padding: const EdgeInsets.all(Space.sm),
        child: Column(
          mainAxisSize: phone ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              spacing: Space.xs,
              children: [
                Expanded(child: _input(t, flat)),
                DashIconButton(
                  icon: 'x',
                  semanticLabel: context.dashStrings.close,
                  color: c.textSecondary,
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
            const SizedBox(height: Space.sm),
            if (phone)
              Expanded(child: list)
            else
              ConstrainedBox(
                constraints: const BoxConstraints(
                  maxHeight: paletteListMaxHeight,
                ),
                child: list,
              ),
          ],
        ),
      ),
    );
  }

  Widget _input(Translator t, List<PaletteItem> flat) => DashTextInput(
    value: _query,
    autofocus: true,
    leadingIcon: 'search',
    placeholder: t('common.searchPlaceholder', defaultValue: 'Search…'),
    semanticLabel: t('common.search', defaultValue: 'Search…'),
    textInputAction: TextInputAction.go,
    onChanged: (v) => setState(() {
      _query = v;
      _cursor = 0;
    }),
    onSubmitted: (_) {
      if (flat.isNotEmpty) _open(flat[_cursor]);
    },
    onKeyEvent: (node, event) {
      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
        return KeyEventResult.ignored;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        _move(1, flat.length);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
        _move(-1, flat.length);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.enter && flat.isNotEmpty) {
        _open(flat[_cursor]);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
  );
}

class _PaletteRow extends StatelessWidget {
  const _PaletteRow({
    super.key,
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final PaletteItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return DashPressable(
      onTap: onTap,
      selected: selected,
      pressScale: false,
      semanticLabel: item.within == null
          ? item.label
          : '${item.label}, ${item.within}',
      excludeChildSemantics: true,
      builder: (context, s) => Container(
        constraints: const BoxConstraints(minHeight: DashMetrics.target),
        padding: const EdgeInsetsDirectional.symmetric(horizontal: Space.sm),
        decoration: BoxDecoration(
          color: selected || s.highlighted ? c.hover : null,
          borderRadius: BorderRadius.circular(Radii.xs),
        ),
        child: Row(
          spacing: Space.sm,
          children: [
            DashIcon(item.icon, size: IconSize.sm, color: c.textSecondary),
            Expanded(
              child: MadarClippedText(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DashType.body.copyWith(color: c.textPrimary),
              ),
            ),
            if (item.within case final within?)
              ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: DashMetrics.menu / 2,
                ),
                child: MadarClippedText(
                  within,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DashType.small.copyWith(color: c.textSecondary),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
