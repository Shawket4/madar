/// A page's "leave?" (the web's `useBlocker` and unsaved-changes prompt) for
/// the router: each open page's [DashLeaveAsks], filled by the kit's
/// [DashLeaveGuard]s on it and asked by every page route's `onExit`, by the
/// router's redirect when only the tab or the branch of the address changes,
/// and by the top bar's branch picker.
library;

import 'dart:async';

import 'package:dashboard_core/src/routes/nav.dart' show normalizePath;
import 'package:dashboard_core/src/scope/scope.dart' show scopeProvider;
import 'package:dashboard_kit/dashboard_kit.dart'
    show DashLeaveAsks, DashLeaveScope, DashLeaving;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:dashboard_kit/dashboard_kit.dart'
    show DashLeaveGuard, DashLeaving;

/// The open pages' prompts, by the page's route key.
class DashLeaveGuards {
  final Map<LocalKey, DashLeaveAsks> _pages = {};

  /// Whether the page with [pageKey] may be left: true at once without a
  /// guard (the navigation stays synchronous), else its prompts' answer.
  FutureOr<bool> leave(LocalKey pageKey) =>
      _pages[pageKey]?.leave(DashLeaving.page) ?? true;

  /// Whether the open pages may lose their tab or their branch: true at once
  /// with nothing to lose.
  FutureOr<bool> change(DashLeaving leaving) =>
      _all(_pages.values.toList(), leaving);

  static FutureOr<bool> _all(List<DashLeaveAsks> pages, DashLeaving leaving) {
    for (var i = 0; i < pages.length; i++) {
      final r = pages[i].leave(leaving);
      if (r is Future<bool>) {
        return r.then((go) => go ? _all(pages.sublist(i + 1), leaving) : go);
      }
      if (!r) return false;
    }
    return true;
  }
}

/// What going from [from] to [to] changes under the same page: its branch, its
/// tab, or nothing a form would lose. Another page is its `onExit`'s.
DashLeaving? changedUnderPage(Uri from, Uri to, {String? branchId}) {
  if (normalizePath(from.path) != normalizePath(to.path)) return null;
  final q = to.queryParameters;
  if (q.containsKey('branchId') && q['branchId'] != (branchId ?? '')) {
    return DashLeaving.branch;
  }
  final a = from.queryParameters['tab'] ?? '';
  return a == (q['tab'] ?? '') ? null : DashLeaving.tab;
}

final dashLeaveGuardsProvider = Provider<DashLeaveGuards>(
  (_) => DashLeaveGuards(),
);

/// Gives the page at [pageKey] its [DashLeaveScope] (around every page).
class DashLeavePage extends ConsumerStatefulWidget {
  const DashLeavePage({required this.pageKey, required this.child, super.key});

  final LocalKey pageKey;
  final Widget child;

  @override
  ConsumerState<DashLeavePage> createState() => _DashLeavePageState();
}

class _DashLeavePageState extends ConsumerState<DashLeavePage> {
  final _asks = DashLeaveAsks();
  late final DashLeaveGuards _guards = ref.read(dashLeaveGuardsProvider);

  @override
  void initState() {
    super.initState();
    _guards._pages[widget.pageKey] = _asks;
  }

  @override
  void didUpdateWidget(DashLeavePage old) {
    super.didUpdateWidget(old);
    if (old.pageKey == widget.pageKey) return;
    _forget(old.pageKey);
    _guards._pages[widget.pageKey] = _asks;
  }

  void _forget(LocalKey key) {
    if (_guards._pages[key] == _asks) _guards._pages.remove(key);
  }

  @override
  void dispose() {
    _forget(widget.pageKey);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      DashLeaveScope(asks: _asks, child: widget.child);
}

extension DashPickScope on WidgetRef {
  /// Changes the top bar's branch (null = all), after the open page's
  /// "leave without saving?". Every branch picker goes through here; true
  /// when it changed.
  Future<bool> pickBranch(String? branchId) async {
    if (read(scopeProvider).branchId == branchId) return true;
    final guards = read(dashLeaveGuardsProvider);
    final scope = read(scopeProvider.notifier);
    if (!await guards.change(DashLeaving.branch)) return false;
    await scope.setBranch(branchId);
    return true;
  }
}
