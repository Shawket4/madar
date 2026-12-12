/// The Customers tab's state: the search, the rows on screen, the one open.
///
/// Every read is the core's local `customersPage` (no network): the whole
/// list this till holds, most recent first, narrowed by the search. It is
/// re-read whenever the customers move (`customersTickProvider`: one added or
/// edited here or by a LAN peer, a feed page, a sale) and when the language
/// changes; the rows already shown stay shown while it reads again.
library;

import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Rows a page adds.
const int kCustomersPageSize = 60;

@immutable
class CustomersState {
  const CustomersState({
    this.query = '',
    this.rows = const [],
    this.total = 0,
    this.hasMore = false,
    this.limit = kCustomersPageSize,
    this.selectedId,
    this.error,
    this.loaded = false,
  });

  final String query;
  final List<CustomerRowView> rows;

  /// Customers matching the search in the whole list.
  final int total;
  final bool hasMore;

  /// How many rows are asked for (a page more on every "Show more").
  final int limit;

  /// The customer open beside the table (or pushed on a phone).
  final String? selectedId;

  /// The read failed (no permission, no session).
  final UiText? error;

  /// The first read has happened.
  final bool loaded;

  CustomersState copyWith({
    String? query,
    List<CustomerRowView>? rows,
    int? total,
    bool? hasMore,
    int? limit,
    String? Function()? selectedId,
    UiText? Function()? error,
    bool? loaded,
  }) => CustomersState(
    query: query ?? this.query,
    rows: rows ?? this.rows,
    total: total ?? this.total,
    hasMore: hasMore ?? this.hasMore,
    limit: limit ?? this.limit,
    selectedId: selectedId == null ? this.selectedId : selectedId(),
    error: error == null ? this.error : error(),
    loaded: loaded ?? this.loaded,
  );
}

class CustomersNotifier extends Notifier<CustomersState> {
  MadarBridge get _bridge => ref.read(bridgeProvider);

  @override
  CustomersState build() {
    ref
      ..listen(customersTickProvider, (_, _) => reload())
      ..listen(localeProvider, (_, _) => reload());
    return _read(const CustomersState());
  }

  CustomersState _read(CustomersState from) {
    try {
      final page = _bridge.customersPage(
        query: from.query,
        offset: 0,
        limit: from.limit,
      );
      return from.copyWith(
        rows: page.rows,
        total: page.total,
        hasMore: page.hasMore,
        error: () => null,
        loaded: true,
      );
    } on MadarError catch (e) {
      return from.copyWith(
        rows: const [],
        total: 0,
        hasMore: false,
        error: () => UiText.error(e),
        loaded: true,
      );
    }
  }

  /// Read the rows again, as many as are shown now.
  void reload() {
    if (!ref.mounted) return;
    state = _read(state);
  }

  /// A new search starts from the first page.
  void setSearch(String query) {
    if (query.trim() == state.query.trim()) return;
    state = _read(
      state.copyWith(query: query.trim(), limit: kCustomersPageSize),
    );
  }

  /// One page more.
  void showMore() {
    if (!state.hasMore) return;
    state = _read(state.copyWith(limit: state.limit + kCustomersPageSize));
  }

  void select(String id) => state = state.copyWith(selectedId: () => id);

  void clearSelection() => state = state.copyWith(selectedId: () => null);
}

final customersProvider = NotifierProvider<CustomersNotifier, CustomersState>(
  CustomersNotifier.new,
);
