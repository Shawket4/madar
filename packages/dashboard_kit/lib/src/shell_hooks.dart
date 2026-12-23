/// What a page tells the frame around it, without the kit knowing the frame:
///
/// - [DashPageScope]: which of the top bar's pickers this page uses (the
///   web's `usePageScope`), read by the header through [DashPageScopeClaims];
/// - [DashLeaveGuard]: "leave without saving?", asked by the router, the
///   back gesture and a page's own tabs through [DashLeaveScope].
///
/// The frame (dashboard_core) installs [DashPageScopeHost] and, around each
/// page, a [DashLeaveScope]. Without them (a widget pumped alone) a page
/// scope says nothing and a guard answers only the back gesture.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

// ── The top bar's pickers ─────────────────────────────────────────────────

class _Claim {
  _Claim(this.branch, this.dates);
  bool branch;
  bool dates;
  bool onTop = true;
}

/// Every page scope on screen. A picker shows when any of the pages on top
/// uses it; a page that says nothing gets both. Hidden is not forgotten: the
/// branch and the period stay chosen for the next page that uses them.
class DashPageScopeClaims extends ChangeNotifier {
  final List<_Claim> _claims = [];
  bool _queued = false;
  bool _disposed = false;

  bool _any(bool Function(_Claim) uses) {
    if (_claims.isEmpty) return true;
    final top = _claims.where((c) => c.onTop);
    // A dialog over the page: what the pages under it said still holds.
    return (top.isEmpty ? _claims : top).any(uses);
  }

  /// The branch picker shows.
  bool get branch => _any((c) => c.branch);

  /// The dates picker shows.
  bool get dates => _any((c) => c.dates);

  /// The header listens while pages build: it is told after the frame.
  void _changed() {
    if (_queued) return;
    _queued = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _queued = false;
        if (!_disposed) notifyListeners();
      })
      ..ensureVisualUpdate();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Puts [claims] over the pages below (the frame's).
class DashPageScopeHost extends InheritedWidget {
  const DashPageScopeHost({
    required this.claims,
    required super.child,
    super.key,
  });

  final DashPageScopeClaims claims;

  static DashPageScopeClaims? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DashPageScopeHost>()?.claims;

  @override
  bool updateShouldNotify(DashPageScopeHost old) => claims != old.claims;
}

/// What the top bar shows on this page. Said once, in full, around the page:
///
/// ```dart
/// DashPageScope(branch: true, dates: false, child: DashListPage(...))
/// ```
///
/// Several at once (a settings pane inside the settings frame): a picker
/// shows when any of them uses it.
class DashPageScope extends StatefulWidget {
  const DashPageScope({
    required this.branch,
    required this.dates,
    required this.child,
    super.key,
  });

  final bool branch;
  final bool dates;
  final Widget child;

  @override
  State<DashPageScope> createState() => _DashPageScopeState();
}

class _DashPageScopeState extends State<DashPageScope> {
  late final _Claim _claim = _Claim(widget.branch, widget.dates);
  DashPageScopeClaims? _host;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final host = DashPageScopeHost.maybeOf(context);
    // A page kept under the one opened from it does not speak.
    final onTop = ModalRoute.isCurrentOf(context) ?? true;
    if (host != _host) {
      _leave();
      _host = host;
      _claim.onTop = onTop;
      host?._claims.add(_claim);
      host?._changed();
    } else if (_claim.onTop != onTop) {
      _claim.onTop = onTop;
      host?._changed();
    }
  }

  @override
  void didUpdateWidget(DashPageScope old) {
    super.didUpdateWidget(old);
    if (_claim.branch == widget.branch && _claim.dates == widget.dates) return;
    _claim
      ..branch = widget.branch
      ..dates = widget.dates;
    _host?._changed();
  }

  void _leave() {
    if (_host == null || _host!._disposed) return;
    _host!._claims.remove(_claim);
    _host!._changed();
  }

  @override
  void dispose() {
    _leave();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

// ── "Leave without saving?" ───────────────────────────────────────────────

/// What the person is about to change.
enum DashLeaving {
  /// Another page (or back).
  page,

  /// The branch in the top bar, under the same page.
  branch,

  /// Another `?tab=` of the same page.
  tab,
}

/// One guard's answer to [DashLeaving]; true may go.
typedef DashLeaveAsk = FutureOr<bool> Function(DashLeaving leaving);

/// The prompts of one page. The shell asks [leave] before another page,
/// branch or tab would lose what was typed.
class DashLeaveAsks {
  final List<DashLeaveAsk> _asks = [];

  /// Whether everything here may be left: true at once with nothing to lose
  /// (the navigation stays synchronous), else each prompt's answer in turn;
  /// one "stay" stays.
  FutureOr<bool> leave(DashLeaving leaving) {
    for (var i = 0; i < _asks.length; i++) {
      final r = _asks[i](leaving);
      if (r is Future<bool>) return _rest(r, _asks.sublist(i + 1), leaving);
      if (!r) return false;
    }
    return true;
  }

  static Future<bool> _rest(
    Future<bool> first,
    List<DashLeaveAsk> others,
    DashLeaving leaving,
  ) async {
    if (!await first) return false;
    for (final ask in others) {
      if (!await ask(leaving)) return false;
    }
    return true;
  }
}

/// Puts a page's [asks] over it (the frame's, one per page).
class DashLeaveScope extends InheritedWidget {
  const DashLeaveScope({required this.asks, required super.child, super.key});

  final DashLeaveAsks asks;

  static DashLeaveAsks? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DashLeaveScope>()?.asks;

  @override
  bool updateShouldNotify(DashLeaveScope old) => asks != old.asks;
}

/// Asks [ask] before what was typed is lost ([when] is true and it is not
/// being saved, [busy]), whichever way the person goes: the sidebar, the
/// palette, any in-app link, another branch or tab, a back/pop. Signing out
/// never asks.
///
/// ```dart
/// DashLeaveGuard(when: _dirty, busy: _saving, ask: _confirm, child: editor)
/// ```
class DashLeaveGuard extends StatefulWidget {
  const DashLeaveGuard({
    required this.when,
    required this.ask,
    required this.child,
    this.busy,
    this.acrossTabs = false,
    super.key,
  });

  /// Whether leaving would lose something (unsaved changes).
  final ValueListenable<bool> when;

  /// The save is running: a page that leaves once it has saved is not asked.
  final ValueListenable<bool>? busy;

  /// One form behind all the page's tabs: another tab loses nothing.
  final bool acrossTabs;

  /// The prompt; true leaves.
  final Future<bool> Function() ask;

  final Widget child;

  @override
  State<DashLeaveGuard> createState() => _DashLeaveGuardState();
}

class _DashLeaveGuardState extends State<DashLeaveGuard> {
  DashLeaveAsks? _asks;

  /// A pop the person agreed to is let through.
  bool _released = false;

  bool get _guarded => widget.when.value && !(widget.busy?.value ?? false);

  FutureOr<bool> _leave(DashLeaving leaving) {
    if (!_guarded) return true;
    if (leaving == DashLeaving.tab && widget.acrossTabs) return true;
    return widget.ask();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final asks = DashLeaveScope.maybeOf(context);
    if (asks == _asks) return;
    _asks?._asks.remove(_leave);
    _asks = asks?.._asks.add(_leave);
  }

  @override
  void dispose() {
    _asks?._asks.remove(_leave);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.when, widget.busy]),
    builder: (context, child) => PopScope(
      canPop: !_guarded || _released,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final nav = Navigator.of(context);
        if (!await widget.ask() || !mounted) return;
        setState(() => _released = true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          nav.maybePop();
          if (mounted) _released = false;
        });
      },
      child: child!,
    ),
    child: widget.child,
  );
}
