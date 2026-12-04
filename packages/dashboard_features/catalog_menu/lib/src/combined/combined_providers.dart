/// The reads and the state of `/menu/combined` (the web's
/// `features/menu/combined/queries.ts` and the lists' own state):
///
/// | provider | web hook | path |
/// |---|---|---|
/// | [combinedCategoriesProvider] | `useListCombinedCategories` | `GET /combined-categories?org_id` |
/// | [combinedMenuItemsProvider] | `useListMenuItems` | `GET /menu-items?org_id` |
///
/// The categories and the picture library are the area's shared reads; the
/// branches and what the person holds at a branch are the core's.
library;

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/menu_providers.dart';
import '../shared/menu_queries.dart';
import '../shared/menu_text.dart';
import 'combined_rule.dart';

/// Every combined category of the organisation, its own and each branch's:
/// one list, one cache entry, whatever branch the page is on.
final combinedCategoriesProvider = FutureProvider.autoDispose
    .family<List<CombinedCategory>, String>((ref, orgId) {
      ref.webCache();
      watchMenuPath(ref, MenuPaths.combinedCategories);
      return ref.watch(apiProvider).menu.listCombinedCategories(orgId: orgId);
    });

/// The organisation's items: what the till preview is worked out from.
final combinedMenuItemsProvider = FutureProvider.autoDispose
    .family<List<MenuItem>, String>((ref, orgId) {
      ref.webCache();
      watchMenuPath(ref, MenuPaths.menuItems);
      return ref.watch(apiProvider).menu.listMenuItems(orgId: orgId);
    });

/// Sidebar/palette intent: warm Menu › Combined categories as the page will
/// open it (the web's `prefetchCombinedCategories`).
void prefetchCombined(DashPrefetcher warm, Scope s) {
  final org = s.orgId;
  if (org == null) return;
  warm(combinedCategoriesProvider(org));
  warm(menuCategoriesProvider(org));
  warm(combinedMenuItemsProvider(org));
  warm(categoryImageLibraryProvider);
  // A branch's setup is gated by what the person holds at that branch.
  if (s.branchId case final branch?) warm(authzAtProvider(branch));
}

/// Whose list: the organisation's ([branchId] null) or a branch's.
typedef CombinedScope = ({String orgId, String? branchId});

/// One combined category as the page lists it.
@immutable
class CombinedRow {
  const CombinedRow({required this.combined, required this.hidden, this.till});

  final CombinedCategory combined;

  /// The branch the page is on hides it (the rule's flag).
  final bool hidden;

  /// What a till shows for it (the rule's answer); none: a till does not
  /// show it, it has nothing to sell.
  final TillCombined? till;

  /// Its name for the reader: the rule's where a till shows it.
  String name(String lang) =>
      till?.name ??
      translatedName(combined.name, combined.nameTranslations, lang);
}

/// The page's lists, in the rule's order: the organisation's (all of them,
/// or as the branch sees them) and the branch's own.
typedef CombinedLists = ({
  List<CombinedRow> organisation,
  List<CombinedRow> own,
});

/// The rule's answers for [CombinedScope], once the three reads are in
/// (null before). Every order, the hidden flag, each name and what the till
/// shows come from madar-shared (`combined_rule.dart`).
final combinedListsProvider = Provider.autoDispose
    .family<CombinedLists?, CombinedScope>((ref, scope) {
      final all = ref.watch(combinedCategoriesProvider(scope.orgId)).value;
      final categories = ref.watch(menuCategoriesProvider(scope.orgId)).value;
      final items = ref.watch(combinedMenuItemsProvider(scope.orgId)).value;
      if (all == null || categories == null || items == null) return null;
      final lang = ref.watch(tProvider).lang;
      final inputs = [for (final c in all) c.toJson()];
      Map<String, TillCombined> tillOf(String? at) => {
        for (final s in tillCombined(inputs, at, categories, items, lang))
          s.id: s,
      };
      List<CombinedRow> rows(
        List<ListedCombined> listed,
        Map<String, TillCombined> till,
      ) => [
        for (final l in listed)
          CombinedRow(
            combined: l.combined,
            hidden: l.hidden,
            till: till[l.combined.id],
          ),
      ];
      // A branch with no setup of its own: the organisation's till.
      final organisationTill = tillOf(null);
      final branch = scope.branchId;
      if (branch == null) {
        return (
          organisation: rows(listedCombined(all, null, lang), organisationTill),
          own: const [],
        );
      }
      final listed = branchListedCombined(all, branch, lang);
      // One the branch hides is not on its tills at all, so "nothing to
      // sell" is asked of the organisation's till.
      return (
        organisation: rows(listed.fromOrganisation, organisationTill),
        own: rows(listed.own, tillOf(branch)),
      );
    });

/// What a list shows while its own write is out.
@immutable
class CombinedListState {
  const CombinedListState({this.order, this.going, this.busy = false});

  /// The order just dragged into, until the server's list lands.
  final List<String>? order;

  /// The switch that is moving, and where to.
  final ({String id, bool hidden})? going;

  final bool busy;
}

/// One scope's list writes: the optimistic reorder and the per-branch
/// show/hide. Each answers null when done, else the refusal's words.
class CombinedListController extends Notifier<CombinedListState> {
  CombinedListController(this.scope);

  final CombinedScope scope;

  @override
  CombinedListState build() {
    // A fresh list from the server replaces what was shown while saving.
    ref.listen(combinedCategoriesProvider(scope.orgId), (prev, next) {
      if (state.busy || !next.hasValue) return;
      if (identical(prev?.value, next.value)) return;
      state = const CombinedListState();
    });
    return const CombinedListState();
  }

  Future<String?> _write(
    CombinedListState during,
    Future<void> Function(MenuApi api) call,
  ) async {
    if (state.busy) return null;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).menu;
    final invalidate = ref.menuInvalidate;
    state = during;
    try {
      await call(api);
      // Shown as it stands until the list is read again (the listener).
      if (ref.mounted) {
        state = CombinedListState(order: during.order, going: during.going);
      }
      invalidate.paths(const [MenuPaths.combinedCategories]);
      return null;
    } on Object catch (e) {
      if (ref.mounted) state = const CombinedListState();
      return errorMessage(e, t);
    }
  }

  /// `PUT /combined-categories/order`: every id of the scope, in [next]'s
  /// order. A failed save puts the rows back.
  Future<String?> reorder(List<String> next) => _write(
    CombinedListState(order: next, busy: true),
    (api) => api.reorderCombinedCategories(
      body: ReorderCombinedCategoriesRequest(
        orgId: scope.orgId,
        branchId: scope.branchId,
        orderedIds: next,
      ),
    ),
  );

  /// Show or hide one of the organisation's on this branch's tills.
  Future<String?> setShown(String id, {required bool shown}) {
    final branch = scope.branchId!;
    return _write(
      CombinedListState(going: (id: id, hidden: !shown), busy: true),
      (api) => shown
          ? api.showCombinedCategory(id: id, branchId: branch)
          : api.hideCombinedCategory(id: id, branchId: branch),
    );
  }
}

/// [CombinedListController] by scope.
final combinedListControllerProvider = NotifierProvider.autoDispose
    .family<CombinedListController, CombinedListState, CombinedScope>(
      CombinedListController.new,
    );
