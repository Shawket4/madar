/// Add or edit a combined category (MENU-CMB-020..): its name, the
/// categories in it in the order the till lays them out, and its picture.
/// Under the fields, what the till will open for it, from the same rule the
/// till runs (`rules.combinedShown` over the form as it stands).
/// Web: `features/menu/combined/combined-dialog.tsx`.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        Category,
        CombinedCategory,
        CreateCombinedCategoryRequest,
        UpdateCombinedCategoryRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/category_image_field.dart';
import '../shared/menu_bilingual_field.dart';
import '../shared/menu_providers.dart';
import '../shared/menu_queries.dart';
import '../shared/menu_text.dart';
import 'combined_page.dart' show CombinedDragHandle, CombinedPicture;
import 'combined_providers.dart';
import 'combined_rule.dart';

/// The server's own limit (`COMBINED_CATEGORY_NAME`).
const int combinedNameMax = 80;

/// The id the preview gives a combined category that is not saved yet.
const String _draftId = 'draft';

/// The dialog's picture tile (`size-16`) and the drawing in it (`size-10`).
const double _tile = 64;
const double _tileArt = 40;

/// The list of categories still to add (`max-h-40`).
const double _addableHeight = 160;

/// Opens the dialog: add one for [branchId] (none: the organisation) when
/// [combined] is null, else edit it.
Future<void> showCombinedDialog(
  BuildContext context, {
  required String orgId,
  required String? branchId,
  CombinedCategory? combined,
}) => showDashDialog<void>(
  context,
  width: DashMetrics.dialogWide,
  builder: (_) =>
      CombinedDialog(orgId: orgId, branchId: branchId, combined: combined),
);

/// Which form: where a new one is made, or the one being edited.
typedef CombinedFormKey = ({
  String orgId,
  String? branchId,
  CombinedCategory? combined,
});

/// The form as it stands.
@immutable
class CombinedFormState {
  const CombinedFormState({
    this.name = '',
    this.nameAr = '',
    this.memberIds = const [],
    this.pictureKey,
    this.picking = false,
    this.query = '',
    this.busy = false,
    this.submitted = false,
    this.touched = false,
  });

  factory CombinedFormState.of(CombinedCategory? c) => CombinedFormState(
    name: c?.name ?? '',
    nameAr: arOf(c?.nameTranslations),
    memberIds: c?.categoryIds ?? const [],
    pictureKey: c?.imageCatalogKey,
  );

  final String name;
  final String nameAr;

  /// The member categories, in the order the till lays them out.
  final List<String> memberIds;

  /// The manager's pick from the catalogue; none: automatic.
  final String? pictureKey;

  /// The picture library is open, and what its search box holds.
  final bool picking;
  final String query;

  final bool busy;

  /// Save was pressed once: the complaints show, and go as they are fixed.
  final bool submitted;

  /// The person has changed the form: fresh reads stop re-seeding it.
  final bool touched;

  /// What is wrong with the name (an i18n key), or null.
  String? get nameProblem => name.trim().isEmpty
      ? 'common.requiredField'
      : name.trim().runes.length > combinedNameMax
      ? 'menu.combined.nameTooLong'
      : null;

  bool get nameArTooLong => nameAr.trim().runes.length > combinedNameMax;

  bool get needsCategory => memberIds.isEmpty;

  bool get valid => nameProblem == null && !nameArTooLong && !needsCategory;

  /// The form as the rule reads it (a draft combined category).
  CombinedInput draft(String id) => {
    'id': id,
    'name': name.trim(),
    'name_translations': {if (nameAr.trim().isNotEmpty) 'ar': nameAr.trim()},
    'category_ids': memberIds,
    'image_catalog_key': pictureKey,
  };

  CombinedFormState copyWith({
    String? name,
    String? nameAr,
    List<String>? memberIds,
    (String?,)? pictureKey,
    bool? picking,
    String? query,
    bool? busy,
    bool? submitted,
    bool touched = true,
  }) => CombinedFormState(
    name: name ?? this.name,
    nameAr: nameAr ?? this.nameAr,
    memberIds: memberIds ?? this.memberIds,
    pictureKey: pictureKey == null ? this.pictureKey : pictureKey.$1,
    picking: picking ?? this.picking,
    query: query ?? this.query,
    busy: busy ?? this.busy,
    submitted: submitted ?? this.submitted,
    touched: touched || this.touched,
  );
}

/// The dialog's form and its save, for one [CombinedFormKey]. It lives as
/// long as the dialog.
class CombinedFormController extends Notifier<CombinedFormState> {
  CombinedFormController(this.form);

  final CombinedFormKey form;

  @override
  CombinedFormState build() {
    final editing = form.combined;
    if (editing != null) {
      // The row came from the (possibly older) list: each fresh read of the
      // list re-seeds the form until the person edits it.
      ref.listen(combinedCategoriesProvider(form.orgId), (prev, next) {
        final list = next.value;
        if (list == null || state.touched || state.busy) return;
        if (identical(list, prev?.value)) return;
        final fresh = list.where((x) => x.id == editing.id).firstOrNull;
        if (fresh != null) state = CombinedFormState.of(fresh);
      });
    }
    return CombinedFormState.of(editing);
  }

  void setName(String v) => state = state.copyWith(name: v);
  void setNameAr(String v) => state = state.copyWith(nameAr: v);

  void addMember(String id) =>
      state = state.copyWith(memberIds: [...state.memberIds, id]);

  void removeMember(String id) => state = state.copyWith(
    memberIds: [
      for (final m in state.memberIds)
        if (m != id) m,
    ],
  );

  void moveMember(int from, int to) {
    final next = [...state.memberIds];
    if (to < 0 || to >= next.length || to == from) return;
    next.insert(to, next.removeAt(from));
    state = state.copyWith(memberIds: next);
  }

  /// Opens or closes the library; it opens with an empty search.
  void togglePicking() => state = state.copyWith(
    picking: !state.picking,
    query: '',
    touched: false,
  );

  void search(String q) => state = state.copyWith(query: q, touched: false);

  /// A catalogue [key], or null for automatic; the library closes.
  void setPicture(String? key) =>
      state = state.copyWith(pictureKey: (key,), picking: false, query: '');

  /// Saves. Answers `(true, null)` when it is done, `(false, words)` when
  /// the server refused, `(false, null)` when the form itself is wrong (the
  /// complaints show under the fields).
  Future<(bool, String?)> save() async {
    if (state.busy) return (false, null);
    if (!state.valid) {
      state = state.copyWith(submitted: true, touched: false);
      return (false, null);
    }
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).menu;
    final invalidate = ref.menuInvalidate;
    final v = state;
    final name = v.name.trim();
    final ar = v.nameAr.trim();
    state = state.copyWith(busy: true, submitted: true, touched: false);
    try {
      final editing = form.combined;
      if (editing != null) {
        await api.updateCombinedCategory(
          id: editing.id,
          body: UpdateCombinedCategoryRequest(
            name: name,
            // The whole object replaces what is stored, so an emptied
            // Arabic name is cleared.
            nameTranslations: {if (ar.isNotEmpty) 'ar': ar},
            categoryIds: v.memberIds,
            imageCatalogKey: v.pictureKey,
            // `null` goes back to the automatic picture.
            explicitNulls: {if (v.pictureKey == null) 'image_catalog_key'},
          ),
        );
      } else {
        await api.createCombinedCategory(
          body: CreateCombinedCategoryRequest(
            orgId: form.orgId,
            branchId: form.branchId,
            name: name,
            nameTranslations: ar.isEmpty ? null : {'ar': ar},
            categoryIds: v.memberIds,
            imageCatalogKey: v.pictureKey,
          ),
        );
      }
      invalidate.paths(const [MenuPaths.combinedCategories]);
      return (true, null);
    } on Object catch (e) {
      if (ref.mounted) state = state.copyWith(busy: false, touched: false);
      return (false, errorMessage(e, t));
    }
  }
}

/// [CombinedFormController] by form.
final combinedFormProvider = NotifierProvider.autoDispose
    .family<CombinedFormController, CombinedFormState, CombinedFormKey>(
      CombinedFormController.new,
    );

class CombinedDialog extends ConsumerWidget {
  const CombinedDialog({
    required this.orgId,
    required this.branchId,
    this.combined,
    super.key,
  });

  static const Key membersKey = ValueKey('combined-field-members');
  static const Key addableKey = ValueKey('combined-field-addable');
  static const Key pictureStateKey = ValueKey('combined-picture-state');
  static const Key pictureChooseKey = ValueKey('combined-picture-choose');
  static const Key pictureAutomaticKey = ValueKey('combined-picture-automatic');
  static const Key previewKey = ValueKey('combined-preview');
  static const Key previewNameKey = ValueKey('combined-preview-name');
  static const Key previewEmptyKey = ValueKey('combined-preview-empty');
  static const Key saveKey = ValueKey('combined-save');

  static Key memberKey(String id) => ValueKey('combined-member-$id');
  static Key memberAddKey(String id) => ValueKey('combined-member-add-$id');
  static Key memberRemoveKey(String id) =>
      ValueKey('combined-member-remove-$id');
  static Key previewSectionKey(String id) =>
      ValueKey('combined-preview-section-$id');

  final String orgId;

  /// Where a new one is made: none for the organisation, a branch for that
  /// branch's own.
  final String? branchId;

  /// The one being edited; none to add one.
  final CombinedCategory? combined;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final lang = t.lang;
    final key = (orgId: orgId, branchId: branchId, combined: combined);
    final form = ref.watch(combinedFormProvider(key));
    final ctl = ref.read(combinedFormProvider(key).notifier);
    final categories =
        ref.watch(menuCategoriesProvider(orgId)).value ?? const <Category>[];
    final items = ref.watch(combinedMenuItemsProvider(orgId)).value ?? const [];
    final kinds =
        ref.watch(categoryImageLibraryProvider).value?.kinds ?? const [];
    final editing = combined != null;

    Future<void> save() async {
      final (done, error) = await ctl.save();
      if (!context.mounted) return;
      if (done) {
        DashToast.success(context, t('common.savedChanges'));
        Navigator.of(context).pop();
      } else if (error != null) {
        DashToast.error(context, error);
      }
    }

    final byId = {for (final x in categories) x.id: x};
    // The categories still to add, in the order the server lists them (the
    // POS's order).
    final addable = [
      for (final x in categories)
        if (!form.memberIds.contains(x.id)) x,
    ];
    // What the till opens for the form as it stands (the rule's answer;
    // none: nothing to sell).
    final preview = tillCombined(
      [form.draft(combined?.id ?? _draftId)],
      null,
      categories,
      items,
      lang,
    ).firstOrNull;
    final sectionOf = {
      for (final s in preview?.sections ?? const []) s.categoryId: s,
    };
    String itemCount(int n) => t('menu.combined.itemCount', count: n);
    final shownName =
        preview?.name ??
        translatedName(form.name.trim(), {
          if (form.nameAr.trim().isNotEmpty) 'ar': form.nameAr.trim(),
        }, lang);
    final tooLong = t(
      'menu.combined.nameTooLong',
      args: {'max': combinedNameMax},
    );
    final small = DashType.small.copyWith(color: c.textSecondary);

    return DashSurface(
      title: t(editing ? 'menu.combined.editTitle' : 'menu.combined.newTitle'),
      description: t(
        branchId != null && !editing
            ? 'menu.combined.dialogDescBranch'
            : 'menu.combined.dialogDesc',
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.xs,
            children: [
              MenuBilingualField(
                label: t('common.name'),
                en: form.name,
                ar: form.nameAr,
                enError: !form.submitted || form.nameProblem == null
                    ? null
                    : form.nameProblem == 'menu.combined.nameTooLong'
                    ? tooLong
                    : t(form.nameProblem!),
                onEnChanged: ctl.setName,
                onArChanged: ctl.setNameAr,
                onSubmit: save,
              ),
              if (form.submitted && form.nameArTooLong)
                Text(tooLong, style: small.copyWith(color: c.danger)),
            ],
          ),

          // ── the categories in it ─────────────────────────────────────
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.sm,
            children: [
              Text(
                t('menu.combined.members'),
                style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              ),
              Text(t('menu.combined.membersHint'), style: small),
              if (form.memberIds.isNotEmpty)
                ReorderableListView(
                  key: membersKey,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  proxyDecorator: (child, _, _) => Material(
                    type: MaterialType.transparency,
                    child: Opacity(opacity: 0.7, child: child),
                  ),
                  onReorderItem: ctl.moveMember,
                  children: [
                    for (final (i, id) in form.memberIds.indexed)
                      Padding(
                        key: memberKey(id),
                        padding: const EdgeInsets.only(bottom: Space.xs),
                        child: _MemberRow(
                          index: i,
                          count: form.memberIds.length,
                          category: byId[id],
                          label: byId[id] == null
                              ? t('menu.combined.unknownCategory')
                              : translatedName(
                                  byId[id]!.name,
                                  byId[id]!.nameTranslations,
                                  lang,
                                ),
                          line: sectionOf[id] == null
                              ? t('menu.combined.memberNothing')
                              : itemCount(sectionOf[id]!.itemIds.length),
                          onMove: ctl.moveMember,
                          onRemove: () => ctl.removeMember(id),
                          removeKey: memberRemoveKey(id),
                        ),
                      ),
                  ],
                ),
              if (addable.isNotEmpty) ...[
                Text(
                  t('menu.combined.addCategories'),
                  style: DashType.smallMedium.copyWith(color: c.textSecondary),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: _addableHeight),
                  child: SingleChildScrollView(
                    primary: false,
                    child: Wrap(
                      key: addableKey,
                      spacing: Space.xs + DashMetrics.hair,
                      runSpacing: Space.xs + DashMetrics.hair,
                      children: [
                        for (final x in addable)
                          () {
                            final label = translatedName(
                              x.name,
                              x.nameTranslations,
                              lang,
                            );
                            return DashButton(
                              key: memberAddKey(x.id),
                              label: x.isActive
                                  ? label
                                  : t(
                                      'menu.combined.memberOff',
                                      args: {'name': label},
                                    ),
                              semanticLabel: t(
                                'menu.combined.addNamed',
                                args: {'name': label},
                              ),
                              icon: 'plus',
                              variant: DashButtonVariant.outline,
                              size: DashButtonSize.compact,
                              onPressed: () => ctl.addMember(x.id),
                            );
                          }(),
                      ],
                    ),
                  ),
                ),
              ] else if (categories.isEmpty)
                Text(
                  t('menu.combined.noCategories'),
                  style: DashType.body.copyWith(color: c.textSecondary),
                ),
              if (form.submitted && form.needsCategory)
                Text(
                  t('menu.combined.needsCategory'),
                  style: small.copyWith(color: c.danger),
                ),
            ],
          ),

          // ── the picture ──────────────────────────────────────────────
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.sm,
            children: [
              Text(
                t('menu.categoryImage.title'),
                style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              ),
              Row(
                spacing: Space.md,
                children: [
                  CombinedPicture(
                    picture: preview?.picture,
                    pickedKey: form.pictureKey,
                    name: shownName,
                    kinds: kinds,
                    categories: categories,
                    size: _tile,
                    artSize: _tileArt,
                    bordered: true,
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: Space.xs / 2,
                      children: [
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            key: pictureStateKey,
                            t(
                              form.pictureKey != null
                                  ? 'menu.categoryImage.chosen'
                                  : 'menu.combined.pictureAutomatic',
                            ),
                            style: DashType.body.copyWith(color: c.textPrimary),
                          ),
                        ),
                        Text(t('menu.combined.pictureHint'), style: small),
                      ],
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: Space.sm,
                runSpacing: Space.sm,
                children: [
                  DashButton(
                    key: pictureChooseKey,
                    label: t('menu.categoryImage.choose'),
                    icon: 'image',
                    variant: DashButtonVariant.outline,
                    size: DashButtonSize.compact,
                    onPressed: ctl.togglePicking,
                  ),
                  if (form.pictureKey != null)
                    DashButton(
                      key: pictureAutomaticKey,
                      label: t('menu.categoryImage.automatic'),
                      icon: 'rotate-ccw',
                      variant: DashButtonVariant.ghost,
                      size: DashButtonSize.compact,
                      onPressed: () => ctl.setPicture(null),
                    ),
                ],
              ),
              if (form.picking)
                CategoryImageLibrary(
                  query: form.query,
                  onQuery: ctl.search,
                  selectedKey: form.pictureKey,
                  busy: false,
                  onPick: (kind) => ctl.setPicture(kind.key),
                ),
            ],
          ),

          // ── what the till opens ──────────────────────────────────────
          Semantics(
            container: true,
            label: t('menu.combined.previewTitle'),
            child: Container(
              key: previewKey,
              padding: const EdgeInsets.all(Space.md),
              decoration: BoxDecoration(
                color: c.muted,
                borderRadius: BorderRadius.circular(Radii.control),
                border: Border.all(color: c.hairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.sm,
                children: [
                  ExcludeSemantics(
                    child: Text(
                      t('menu.combined.previewTitle'),
                      style: DashType.smallMedium.copyWith(
                        color: c.textSecondary,
                      ),
                    ),
                  ),
                  if (preview == null)
                    Text(
                      key: previewEmptyKey,
                      t(
                        form.memberIds.isEmpty
                            ? 'menu.combined.previewPick'
                            : 'menu.combined.previewNothing',
                      ),
                      style: DashType.body.copyWith(color: c.textSecondary),
                    )
                  else ...[
                    Text(
                      key: previewNameKey,
                      preview.name,
                      style: DashType.bodyStrong.copyWith(color: c.textPrimary),
                    ),
                    for (final s in preview.sections)
                      Row(
                        key: previewSectionKey(s.categoryId),
                        spacing: Space.md,
                        children: [
                          Expanded(
                            child: MadarClippedText(
                              s.name,
                              maxLines: 1,
                              style: DashType.body.copyWith(
                                color: c.textPrimary,
                              ),
                            ),
                          ),
                          Text(itemCount(s.itemIds.length), style: small),
                        ],
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
      actions: [
        DashButton(
          label: t('common.cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        DashButton(
          key: saveKey,
          label: t('common.save'),
          loading: form.busy,
          onPressed: save,
        ),
      ],
    );
  }
}

/// One member category in the form: the handle, its name and what the till
/// makes of it, the arrows and Remove.
class _MemberRow extends StatelessWidget {
  const _MemberRow({
    required this.index,
    required this.count,
    required this.category,
    required this.label,
    required this.line,
    required this.onMove,
    required this.onRemove,
    required this.removeKey,
  });

  final int index;
  final int count;

  /// None: a category that is gone.
  final Category? category;
  final String label;
  final String line;
  final void Function(int from, int to) onMove;
  final VoidCallback onRemove;
  final Key removeKey;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final t = context.translator;
    return Container(
      padding: const EdgeInsets.all(Space.xs + DashMetrics.hair),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(Radii.control),
        border: Border.all(color: c.hairline),
      ),
      child: Row(
        spacing: Space.sm,
        children: [
          CombinedDragHandle(index: index, name: label),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: Space.sm,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    MadarClippedText(
                      label,
                      maxLines: 1,
                      style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                    ),
                    if (category != null && !category!.isActive)
                      DashBadge(t('common.inactive'), outline: true),
                  ],
                ),
                Text(
                  line,
                  style: DashType.small.copyWith(color: c.textSecondary),
                ),
              ],
            ),
          ),
          DashIconButton(
            icon: 'arrow-up',
            semanticLabel: t('menu.studio.steps.moveUp'),
            onPressed: index == 0 ? null : () => onMove(index, index - 1),
          ),
          DashIconButton(
            icon: 'arrow-down',
            semanticLabel: t('menu.studio.steps.moveDown'),
            onPressed: index == count - 1
                ? null
                : () => onMove(index, index + 1),
          ),
          DashIconButton(
            key: removeKey,
            icon: 'x',
            semanticLabel: t(
              'menu.combined.removeNamed',
              args: {'name': label},
            ),
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}
