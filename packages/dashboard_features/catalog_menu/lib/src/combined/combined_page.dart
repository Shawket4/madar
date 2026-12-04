/// `/menu/combined`: the POS's selling shortcuts (MENU-CMB-001..). A
/// combined category is one extra box on the till's category row that opens
/// several real categories at once; nothing else (the menu, receipts,
/// reports, the customer's pages) knows it exists.
/// Web: `features/menu/combined/combined-categories-page.tsx` and
/// `combined-list.tsx`.
///
/// The scope is the shell's branch picker. All branches: the organisation's
/// setup. A branch: which of the organisation's its tills show, and the ones
/// it has of its own.
///
/// Every order, the per-branch list, the hidden flag, each name and what the
/// till shows come from madar-shared (`combined_rule.dart`); this page only
/// lays them out.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show Category, CategoryImageKind;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/category_picture.dart';
import '../shared/menu_no_org.dart';
import '../shared/menu_providers.dart';
import '../shared/menu_queries.dart';
import '../shared/menu_text.dart';
import 'combined_dialog.dart';
import 'combined_providers.dart';
import 'combined_rule.dart';

/// A row's picture (`size-10`) and the drawing in it (`size-6`).
const double _tile = 40;
const double _tileArt = 24;

/// A loading row (`h-16`).
const double _skeleton = 64;

/// What every row draws from: the menu's categories and the catalogue of
/// pictures.
typedef _RowContext = ({
  String lang,
  List<Category> categories,
  List<CategoryImageKind> kinds,
});

class CombinedCategoriesPage extends ConsumerWidget {
  const CombinedCategoriesPage({super.key});

  /// The page's body, for tests (`data-testid="combined-categories-page"`).
  static const Key bodyKey = ValueKey('combined-categories-page');
  static const Key addKey = ValueKey('combined-add');
  static const Key addEmptyKey = ValueKey('combined-add-empty');
  static const Key loadingKey = ValueKey('combined-loading');
  static const Key orgListKey = ValueKey('combined-org-list');
  static const Key branchOrgListKey = ValueKey('combined-branch-org-list');
  static const Key branchOwnListKey = ValueKey('combined-branch-own-list');

  static Key rowKey(String id) => ValueKey('combined-row-$id');
  static Key notShownKey(String id) => ValueKey('combined-not-shown-$id');
  static Key hiddenCountKey(String id) => ValueKey('combined-hidden-count-$id');
  static Key tillLineKey(String id) => ValueKey('combined-till-line-$id');
  static Key switchKey(String id) => ValueKey('combined-show-switch-$id');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final orgId = ref.watch(orgIdProvider);
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    if (orgId == null) {
      return DashPageScaffold(
        title: t('menu.combined.title'),
        width: DashPageWidth.reading,
        body: const MenuNoOrgState(),
      );
    }
    final scope = (orgId: orgId, branchId: branchId);
    final combinedQ = ref.watch(combinedCategoriesProvider(orgId));
    final categoriesQ = ref.watch(menuCategoriesProvider(orgId));
    final itemsQ = ref.watch(combinedMenuItemsProvider(orgId));
    final kinds =
        ref.watch(categoryImageLibraryProvider).value?.kinds ?? const [];
    final lists = ref.watch(combinedListsProvider(scope));

    // The organisation's setup asks what the person holds; a branch's asks
    // what they hold AT that branch.
    final authz = branchId == null
        ? ref.watch(authzProvider)
        : ref.watch(authzAtProvider(branchId)).value ?? Authz.none;
    final canCreate = authz.can(Cap.menuCategoriesCreate);
    final canEdit = authz.can(Cap.menuCategoriesEdit);
    final canDelete = authz.can(Cap.menuCategoriesDelete);

    final reads = [combinedQ, categoriesQ, itemsQ];
    final failed = reads.where((q) => q.failedFirst).firstOrNull;
    final loading = failed == null && lists == null;

    void add() => showCombinedDialog(context, orgId: orgId, branchId: branchId);
    Widget? addButton(Key key) => canCreate
        ? DashButton(
            key: key,
            label: t(
              branchId == null ? 'menu.combined.add' : 'menu.combined.addHere',
            ),
            icon: 'plus',
            size: DashButtonSize.compact,
            onPressed: add,
          )
        : null;

    final Widget body;
    if (failed != null) {
      body = DashErrorState(
        title: t('menu.combined.loadFailed'),
        message: errorMessage(failed.error, t),
        retrying: reads.any((q) => q.isLoading),
        onRetry: () => ref
          ..invalidate(combinedCategoriesProvider(orgId))
          ..invalidate(menuCategoriesProvider(orgId))
          ..invalidate(combinedMenuItemsProvider(orgId)),
      );
    } else if (lists == null) {
      body = Column(
        key: loadingKey,
        spacing: Space.sm,
        children: [
          for (var i = 0; i < 3; i++)
            const DashSkeleton(height: _skeleton, radius: Radii.control),
        ],
      );
    } else {
      final ctx = (
        lang: t.lang,
        categories: categoriesQ.value ?? const <Category>[],
        kinds: kinds,
      );
      final c = context.madarColors;
      if (branchId == null) {
        body = lists.organisation.isEmpty
            ? DashEmptyState(
                icon: 'combine',
                title: t('menu.combined.empty'),
                description: t('menu.combined.emptyDesc'),
                action: addButton(addEmptyKey),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.sm,
                children: [
                  Text(
                    t(
                      canEdit
                          ? 'menu.combined.orderHint'
                          : 'menu.combined.orderHintRead',
                    ),
                    style: DashType.body.copyWith(color: c.textSecondary),
                  ),
                  _ReorderList(
                    key: orgListKey,
                    scope: scope,
                    rows: lists.organisation,
                    ctx: ctx,
                    canEdit: canEdit,
                    canDelete: canDelete,
                  ),
                ],
              );
      } else {
        final branch = ref
            .watch(branchesProvider)
            .value
            ?.where((b) => b.id == branchId)
            .firstOrNull;
        body = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.xl,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.md,
              children: [
                DashSectionHeader(
                  title: t('menu.combined.fromOrg'),
                  description: t('menu.combined.fromOrgHint'),
                  count: lists.organisation.length,
                ),
                if (lists.organisation.isEmpty)
                  DashCard(
                    child: Text(
                      t('menu.combined.fromOrgEmpty'),
                      textAlign: TextAlign.center,
                      style: DashType.body.copyWith(color: c.textSecondary),
                    ),
                  )
                else
                  _OrganisationAtBranchList(
                    key: branchOrgListKey,
                    scope: scope,
                    rows: lists.organisation,
                    ctx: ctx,
                    canEdit: canEdit,
                  ),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.md,
              children: [
                DashSectionHeader(
                  title: branch == null
                      ? t('menu.combined.own')
                      : t(
                          'menu.combined.ownNamed',
                          args: {'branch': branch.name},
                        ),
                  description: t('menu.combined.ownHint'),
                  count: lists.own.length,
                ),
                if (lists.own.isEmpty)
                  DashEmptyState(
                    icon: 'combine',
                    title: t('menu.combined.ownEmpty'),
                    description: t('menu.combined.ownEmptyDesc'),
                    action: addButton(addEmptyKey),
                  )
                else
                  _ReorderList(
                    key: branchOwnListKey,
                    scope: scope,
                    rows: lists.own,
                    ctx: ctx,
                    canEdit: canEdit,
                    canDelete: canDelete,
                  ),
              ],
            ),
          ],
        );
      }
    }

    return DashPageScaffold(
      title: t('menu.combined.title'),
      subtitle: t('menu.combined.subtitle'),
      width: DashPageWidth.reading,
      actions: [if (!loading && failed == null) ?addButton(addKey)],
      body: KeyedSubtree(key: bodyKey, child: body),
    );
  }
}

/// The first letter of a name, as the till's monogram box writes it.
String _monogram(String name) {
  final s = name.trim();
  return s.isEmpty ? '' : String.fromCharCode(s.runes.first).toUpperCase();
}

/// The picture a till draws on a combined category's box, as the rule
/// resolved it ([picture]): the catalogue's art for the manager's pick or a
/// match of the name, a member category's own picture, else the name's first
/// letter. One a till does not show has no resolved picture: the manager's
/// pick ([pickedKey]) still shows, else the letter.
class CombinedPicture extends StatelessWidget {
  const CombinedPicture({
    required this.picture,
    required this.name,
    required this.kinds,
    required this.categories,
    this.pickedKey,
    this.size = _tile,
    this.artSize = _tileArt,
    this.bordered = false,
    super.key,
  });

  /// The letter, for tests (`combined-picture-monogram`).
  static const Key monogramKey = ValueKey('combined-picture-monogram');

  final TillPicture? picture;
  final String? pickedKey;
  final String name;

  /// The catalogue of pictures (`GET /category-images`).
  final List<CategoryImageKind> kinds;
  final List<Category> categories;
  final double size;
  final double artSize;
  final bool bordered;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final letter = ExcludeSemantics(
      child: Text(
        _monogram(name),
        key: monogramKey,
        style: DashType.bodyStrong.copyWith(color: c.textSecondary),
      ),
    );
    final key = picture == null ? pickedKey : picture!.catalogKey;
    final art = key == null
        ? null
        : kinds.where((k) => k.key == key).firstOrNull;
    final lenderId = picture?.categoryId;
    final lender = lenderId == null
        ? null
        : categories.where((x) => x.id == lenderId).firstOrNull;
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.muted,
        borderRadius: BorderRadius.circular(Radii.control),
        border: bordered ? Border.all(color: c.border) : null,
      ),
      child: art != null
          ? Center(
              child: CategoryArt(
                art: (key: art.key, url: art.imageUrl),
                size: artSize,
                color: c.textPrimary,
                fallback: letter,
              ),
            )
          : lender != null
          ? CategoryPicture(
              image: lender.resolvedImage,
              artSize: artSize,
              decodeExtent: size,
              fallback: letter,
            )
          : Center(child: letter),
    );
  }
}

/// "12 items in 3 categories": what the till opens, counted from the rule's
/// sections.
String combinedTillLine(Translator t, TillCombined till) => t(
  'menu.combined.tillLine',
  args: {
    'items': t('menu.combined.itemCount', count: till.itemCount),
    'categories': t('menu.combined.categoryCount', count: till.sections.length),
  },
);

/// The name, the member categories in order, and what the till makes of it.
class _RowBody extends StatelessWidget {
  const _RowBody({
    required this.row,
    required this.ctx,
    required this.showHiddenCount,
  });

  final CombinedRow row;
  final _RowContext ctx;
  final bool showHiddenCount;

  @override
  Widget build(BuildContext context) {
    final t = context.translator;
    final c = context.madarColors;
    final combined = row.combined;
    final till = row.till;
    final id = combined.id;
    final hiddenAt = combined.hiddenBranchIds.length;
    final members = [
      for (final m in combined.categoryIds)
        ?ctx.categories.where((x) => x.id == m).firstOrNull,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.xs,
      children: [
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            MadarClippedText(
              row.name(ctx.lang),
              maxLines: 1,
              style: DashType.bodyMedium.copyWith(color: c.textPrimary),
            ),
            if (till == null)
              DashStatusPill(
                key: CombinedCategoriesPage.notShownKey(id),
                label: t('menu.combined.notShown'),
                tone: DashTone.warning,
                small: true,
              ),
            if (showHiddenCount && hiddenAt > 0)
              DashBadge(
                key: CombinedCategoriesPage.hiddenCountKey(id),
                t('menu.combined.hiddenAt', count: hiddenAt),
                outline: true,
              ),
          ],
        ),
        if (members.isNotEmpty)
          Semantics(
            container: true,
            label: t('menu.combined.members'),
            child: Wrap(
              spacing: Space.xs + DashMetrics.hair,
              runSpacing: Space.xs,
              children: [
                for (final m in members)
                  DashBadge(() {
                    final label = translatedName(
                      m.name,
                      m.nameTranslations,
                      ctx.lang,
                    );
                    return m.isActive
                        ? label
                        : t('menu.combined.memberOff', args: {'name': label});
                  }()),
              ],
            ),
          ),
        Text(
          key: CombinedCategoriesPage.tillLineKey(id),
          till != null
              ? combinedTillLine(t, till)
              : combined.categoryIds.isEmpty
              ? t('menu.combined.notShownEmpty')
              : t('menu.combined.notShownNothing'),
          style: DashType.small.copyWith(color: c.textSecondary),
        ),
      ],
    );
  }
}

/// A row's frame (`rounded-lg border bg-card p-2.5`): [leading], the body,
/// then [trailing]; on a phone the trailing controls sit under the body
/// (the web's `flex-wrap`).
class _RowFrame extends StatelessWidget {
  const _RowFrame({
    required this.body,
    required this.trailing,
    this.leading = const [],
  });

  final List<Widget> leading;
  final Widget body;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final phone = DashBreakpoints.isPhone(context);
    final main = Row(
      spacing: Space.md,
      children: [
        ...leading,
        Expanded(child: body),
        if (!phone) trailing,
      ],
    );
    return Container(
      padding: const EdgeInsets.all(Space.sm + DashMetrics.hair),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(Radii.control),
        border: Border.all(color: c.hairline),
      ),
      child: phone
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.xs,
              children: [
                main,
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: trailing,
                ),
              ],
            )
          : main,
    );
  }
}

/// The handle a row is dragged by.
class CombinedDragHandle extends StatelessWidget {
  const CombinedDragHandle({
    required this.index,
    required this.name,
    super.key,
  });

  final int index;
  final String name;

  @override
  Widget build(BuildContext context) => ReorderableDragStartListener(
    index: index,
    child: Semantics(
      container: true,
      button: true,
      label: context.t('menu.combined.dragToReorder', args: {'name': name}),
      child: SizedBox.square(
        dimension: DashMetrics.target,
        child: Center(
          child: DashIcon(
            'grip-vertical',
            size: IconSize.sm,
            color: context.madarColors.textMuted,
          ),
        ),
      ),
    ),
  );
}

/// The combined categories of one scope, in the order the till shows them.
/// Reordering is optimistic, as the category order is: the rows move at
/// once, `PUT /combined-categories/order` persists every id of the scope,
/// and a failed save puts the rows back and says why.
class _ReorderList extends ConsumerWidget {
  const _ReorderList({
    required this.scope,
    required this.rows,
    required this.ctx,
    required this.canEdit,
    required this.canDelete,
    super.key,
  });

  /// Whose list this is: the organisation's, or a branch's own.
  final CombinedScope scope;

  /// In the rule's order.
  final List<CombinedRow> rows;
  final _RowContext ctx;
  final bool canEdit;
  final bool canDelete;

  Future<void> _commit(
    BuildContext context,
    WidgetRef ref,
    List<String> next,
  ) async {
    final t = ref.read(tProvider);
    final error = await ref
        .read(combinedListControllerProvider(scope).notifier)
        .reorder(next);
    if (!context.mounted) return;
    if (error == null) {
      DashToast.success(context, t('common.savedChanges'));
    } else {
      DashToast.error(context, error);
    }
  }

  /// Confirm, delete, refresh the list (and nothing else), toast.
  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    CombinedRow row,
  ) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider);
    final invalidate = ref.menuInvalidate;
    final ok = await showDashConfirm(
      context,
      title: t('menu.combined.deleteTitle', args: {'name': row.name(t.lang)}),
      description: t('menu.combined.deleteConsequence'),
      confirmLabel: t('common.delete'),
      destructive: true,
    );
    if (!ok) return;
    try {
      await api.menu.deleteCombinedCategory(id: row.combined.id);
      invalidate.paths(const [MenuPaths.combinedCategories]);
      if (!context.mounted) return;
      DashToast.success(context, t('common.savedChanges'));
    } on Object catch (e) {
      if (!context.mounted) return;
      DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final state = ref.watch(combinedListControllerProvider(scope));
    final byId = {for (final r in rows) r.combined.id: r};
    // The order on screen: the rule's, or the one just dragged into while
    // it saves.
    final shown = [for (final id in state.order ?? byId.keys) ?byId[id]];
    final ids = [for (final r in shown) r.combined.id];
    void move(int from, int to) {
      if (to < 0 || to >= ids.length || to == from) return;
      final next = [...ids];
      next.insert(to, next.removeAt(from));
      _commit(context, ref, next);
    }

    return ReorderableListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      proxyDecorator: (child, _, _) => Material(
        type: MaterialType.transparency,
        child: Opacity(opacity: 0.7, child: child),
      ),
      onReorderItem: move,
      children: [
        for (final (i, row) in shown.indexed)
          Padding(
            key: CombinedCategoriesPage.rowKey(row.combined.id),
            padding: const EdgeInsets.only(bottom: Space.sm),
            child: () {
              final name = row.name(ctx.lang);
              return _RowFrame(
                leading: [
                  if (canEdit) CombinedDragHandle(index: i, name: name),
                  CombinedPicture(
                    picture: row.till?.picture,
                    pickedKey: row.combined.imageCatalogKey,
                    name: name,
                    kinds: ctx.kinds,
                    categories: ctx.categories,
                  ),
                ],
                body: _RowBody(
                  row: row,
                  ctx: ctx,
                  showHiddenCount: scope.branchId == null,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (canEdit) ...[
                      DashIconButton(
                        icon: 'arrow-up',
                        semanticLabel: t('menu.studio.steps.moveUp'),
                        onPressed: state.busy || i == 0
                            ? null
                            : () => move(i, i - 1),
                      ),
                      DashIconButton(
                        icon: 'arrow-down',
                        semanticLabel: t('menu.studio.steps.moveDown'),
                        onPressed: state.busy || i == shown.length - 1
                            ? null
                            : () => move(i, i + 1),
                      ),
                      DashIconButton(
                        icon: 'pencil',
                        semanticLabel: t(
                          'menu.combined.editNamed',
                          args: {'name': name},
                        ),
                        onPressed: () => showCombinedDialog(
                          context,
                          orgId: scope.orgId,
                          branchId: scope.branchId,
                          combined: row.combined,
                        ),
                      ),
                    ],
                    if (canDelete)
                      DashIconButton(
                        icon: 'trash-2',
                        color: context.madarColors.danger,
                        semanticLabel: t(
                          'menu.combined.deleteNamed',
                          args: {'name': name},
                        ),
                        onPressed: () => _delete(context, ref, row),
                      ),
                  ],
                ),
              );
            }(),
          ),
      ],
    );
  }
}

/// The organisation's combined categories as one branch sees them: read
/// where they stand (they are edited under All branches), each with the one
/// thing a branch decides, whether its tills show it.
class _OrganisationAtBranchList extends ConsumerWidget {
  const _OrganisationAtBranchList({
    required this.scope,
    required this.rows,
    required this.ctx,
    required this.canEdit,
    super.key,
  });

  final CombinedScope scope;
  final List<CombinedRow> rows;
  final _RowContext ctx;
  final bool canEdit;

  Future<void> _setShown(
    BuildContext context,
    WidgetRef ref,
    String id,
    bool shown,
  ) async {
    final t = ref.read(tProvider);
    final error = await ref
        .read(combinedListControllerProvider(scope).notifier)
        .setShown(id, shown: shown);
    if (!context.mounted) return;
    if (error == null) {
      DashToast.success(context, t('common.savedChanges'));
    } else {
      DashToast.error(context, error);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final state = ref.watch(combinedListControllerProvider(scope));
    final going = state.going;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        for (final row in rows)
          KeyedSubtree(
            key: CombinedCategoriesPage.rowKey(row.combined.id),
            child: () {
              final id = row.combined.id;
              final name = row.name(ctx.lang);
              // The switch shows where it is going while the request is out.
              final hidden = going?.id == id ? going!.hidden : row.hidden;
              return _RowFrame(
                leading: [
                  CombinedPicture(
                    picture: row.till?.picture,
                    pickedKey: row.combined.imageCatalogKey,
                    name: name,
                    kinds: ctx.kinds,
                    categories: ctx.categories,
                  ),
                ],
                body: _RowBody(row: row, ctx: ctx, showHiddenCount: false),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: Space.sm,
                  children: [
                    ExcludeSemantics(
                      child: Text(
                        t('menu.combined.showHere'),
                        style: DashType.small.copyWith(color: c.textSecondary),
                      ),
                    ),
                    DashSwitch(
                      key: CombinedCategoriesPage.switchKey(id),
                      value: !hidden,
                      enabled: canEdit && !state.busy && going == null,
                      semanticLabel: t(
                        'menu.combined.showHereNamed',
                        args: {'name': name},
                      ),
                      onChanged: (on) => _setShown(context, ref, id, on),
                    ),
                  ],
                ),
              );
            }(),
          ),
      ],
    );
  }
}
