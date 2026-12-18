/// The Customers tab's state: the search, the rows on screen, the one open.
///
/// Every read is the core's local `customersPage` (no network), run off the
/// UI thread: the whole list this till holds, most recent first, narrowed by
/// the search, a page at a time (by offset, so every customer is reachable
/// however many there are). It is read again when the customers move
/// (`customersTickProvider`: one added or edited here or by a LAN peer, a feed
/// page, a sale) and when the language changes, but only while the tab is in
/// front: a hidden tab notes the change and reads once it is shown again. The
/// rows already shown stay shown while it reads; a read a newer one overtook
/// is dropped.
///
/// It belongs to the person signed in: a sign-out disposes it with the shell,
/// and a switch to another person starts it over, so nobody sees the last
/// person's rows, search or open customer (review U1, S8).
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Rows a page adds.
const int kCustomersPageSize = 60;

/// How long typing pauses before the search runs.
const Duration kCustomersSearchDebounce = Duration(milliseconds: 250);

@immutable
class CustomersState {
  const CustomersState({
    this.query = '',
    this.rows = const [],
    this.total = 0,
    this.hasMore = false,
    this.spendVisible = false,
    this.selectedId,
    this.error,
    this.loaded = false,
    this.loadingMore = false,
  });

  final String query;
  final List<CustomerRowView> rows;

  /// Customers matching the search in the whole list.
  final int total;
  final bool hasMore;

  /// The person may see what customers spend (`customers.view`): the Spent
  /// column shows only then.
  final bool spendVisible;

  /// The customer open beside the table (or pushed on a phone).
  final String? selectedId;

  /// The read failed (no permission, no session).
  final UiText? error;

  /// The first read has happened.
  final bool loaded;

  /// A next page is being read.
  final bool loadingMore;

  CustomersState copyWith({
    String? query,
    List<CustomerRowView>? rows,
    int? total,
    bool? hasMore,
    bool? spendVisible,
    String? Function()? selectedId,
    UiText? Function()? error,
    bool? loaded,
    bool? loadingMore,
  }) => CustomersState(
    query: query ?? this.query,
    rows: rows ?? this.rows,
    total: total ?? this.total,
    hasMore: hasMore ?? this.hasMore,
    spendVisible: spendVisible ?? this.spendVisible,
    selectedId: selectedId == null ? this.selectedId : selectedId(),
    error: error == null ? this.error : error(),
    loaded: loaded ?? this.loaded,
    loadingMore: loadingMore ?? this.loadingMore,
  );
}

class CustomersNotifier extends Notifier<CustomersState> {
  MadarBridge get _bridge => ref.read(bridgeProvider);

  Timer? _debounce;

  /// Bumped by every read; an answer for an older one is dropped.
  int _generation = 0;

  /// The tab is in front ([setShown]).
  bool _shown = true;

  /// The customers moved while the tab was hidden.
  bool _stale = false;

  @override
  CustomersState build() {
    // Another person, or nobody: start over.
    ref.watch(shellProvider.select((s) => s.session?.userId));
    ref
      ..listen(customersTickProvider, (_, _) => _moved())
      ..listen(localeProvider, (_, _) => _moved());
    ref.onDispose(() => _debounce?.cancel());
    _stale = false;
    scheduleMicrotask(() {
      if (ref.mounted) unawaited(_load());
    });
    return const CustomersState();
  }

  void _moved() {
    if (!_shown) {
      _stale = true;
      return;
    }
    unawaited(_load());
  }

  /// Read the rows: the first page again (as many rows as are shown, so a
  /// re-read keeps the place; one page for a [fresh] search), or with
  /// [append] the next page.
  Future<void> _load({bool append = false, bool fresh = false}) async {
    final gen = ++_generation;
    final from = state;
    final offset = append ? from.rows.length : 0;
    final limit = append || fresh
        ? kCustomersPageSize
        : math.max(kCustomersPageSize, from.rows.length);
    try {
      final page = await _bridge.customersPage(
        query: from.query,
        offset: offset,
        limit: limit,
      );
      if (!ref.mounted || gen != _generation) return;
      state = state.copyWith(
        rows: append ? [...state.rows, ...page.rows] : page.rows,
        total: page.total,
        hasMore: page.hasMore,
        spendVisible: page.spendVisible,
        error: () => null,
        loaded: true,
        loadingMore: false,
      );
    } on MadarError catch (e) {
      if (!ref.mounted || gen != _generation) return;
      state = state.copyWith(
        rows: append ? state.rows : const [],
        total: append ? state.total : 0,
        hasMore: false,
        error: () => UiText.error(e),
        loaded: true,
        loadingMore: false,
      );
    }
  }

  /// Read the rows again, as many as are shown now.
  Future<void> reload() => _load();

  /// Whether the tab is in front. A tab shown again after the customers
  /// moved reads once.
  void setShown({required bool shown}) {
    _shown = shown;
    if (shown && _stale) {
      _stale = false;
      unawaited(_load());
    }
  }

  /// A new search, once typing pauses, from the first page.
  void setSearch(String query) {
    _debounce?.cancel();
    _debounce = Timer(kCustomersSearchDebounce, () {
      if (!ref.mounted || query.trim() == state.query) return;
      state = state.copyWith(query: query.trim());
      unawaited(_load(fresh: true));
    });
  }

  /// One page more.
  void showMore() {
    if (!state.hasMore || state.loadingMore) return;
    state = state.copyWith(loadingMore: true);
    unawaited(_load(append: true));
  }

  void select(String id) => state = state.copyWith(selectedId: () => id);

  void clearSelection() => state = state.copyWith(selectedId: () => null);
}

final NotifierProvider<CustomersNotifier, CustomersState> customersProvider =
    NotifierProvider.autoDispose<CustomersNotifier, CustomersState>(
      CustomersNotifier.new,
    );
