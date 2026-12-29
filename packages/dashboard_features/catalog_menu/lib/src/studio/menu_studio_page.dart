/// `/menu/items/:itemId`: one page for everything about an item (details, sizes
/// and recipe, how it's made, its choices, the meal it joins), one store of
/// drafts and ONE Save (the web's `features/menu/studio/menu-studio-page.tsx`).
/// Nothing on the page writes by itself but a cost fixed on an ingredient.
///
/// Save runs in an order that matters: item (and image), the recipe link, sizes,
/// each size's base and own lines, steps, choices, doses, the item's own
/// add-ons, the meal. Each part is no longer "changed" only once ITS write
/// succeeds; one that fails says which part it was and stops, what was saved
/// stands, and Save again runs only what is still left.
///
/// Prices and availability per branch and channel live on Pricing &
/// availability; the page's menu links there. The recipe parts are the paid
/// plan's inventory: on Free they show locked and their endpoints are never
/// called.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:dashboard_api/dashboard_api.dart'
    show
        ApiFilePart,
        GroupOut,
        ItemDose,
        MealLinkWrite,
        MenuItemFull,
        OrgIngredient,
        PutSizeBaseRequest,
        RecipeStepPreset,
        StudioAggregate,
        UploadImageMultipart;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../dose/dose_model.dart' show amountText;
import '../items/items_data.dart' show duplicateSwitchedOff;
import '../items/items_widgets.dart' show PriceTaxHint;
import '../shared/grid_model.dart';
import '../shared/menu_providers.dart';
import '../shared/menu_queries.dart';
import '../shared/menu_text.dart';
import 'studio_grid.dart';
import 'studio_choices.dart';
import 'studio_dose.dart';
import 'studio_item_section.dart';
import 'studio_meal.dart';
import 'studio_model.dart';
import 'studio_options.dart';
import 'studio_preview.dart';
import 'studio_providers.dart';
import 'studio_steps.dart';
import 'studio_widgets.dart';

class MenuStudioPage extends ConsumerStatefulWidget {
  const MenuStudioPage({required this.itemId, this.tab, super.key});

  final String itemId;

  /// `?tab=` (old deep links): the section to scroll to once loaded.
  final String? tab;

  @override
  ConsumerState<MenuStudioPage> createState() => _MenuStudioPageState();
}

class _MenuStudioPageState extends ConsumerState<MenuStudioPage> {
  // ── the single dirty store ──────────────────────────────────────────────
  ItemDraft _item = const ItemDraft();
  DashPickedFile? _pendingImage;
  Uint8List? _pendingBytes;
  bool _imageRemoved = false;
  int _imageEpoch = 0;
  List<SizeBlock> _blocks = const [];
  List<AttachDraft> _attached = const [];
  List<OptionRow> _rows = const [];

  /// What was typed on each dose, by its choice id.
  Map<String, DoseDraft> _doses = const {};
  MealDraft _meal = noMeal;

  /// The recipe stops following another item's when saved.
  bool _unlinking = false;

  /// The link is gone but a later part failed: Save again must not drop it
  /// twice.
  bool _linkGone = false;

  /// A save was tried: say what is wrong beside the fields.
  bool _tried = false;
  List<StepDraft> _steps = const [];
  Pristine _pristine = const Pristine();
  bool _saving = false;

  /// The item the drafts were seeded from (null until the first seed).
  String? _seededFor;
  bool _scrolled = false;
  ProviderSubscription<AsyncValue<StudioAggregate>>? _sub;

  /// The item's own read: what the aggregate leaves out (the Arabic
  /// description, the kind and the meal).
  MenuItemFull? _detail;

  /// Whether it had answered when the item's fields were filled: an Arabic
  /// description that was not read is not an emptied one.
  bool _descriptionArRead = false;
  ProviderSubscription<AsyncValue<MenuItemFull>>? _detailSub;

  /// The step library, to tell a preset step's own note from the library's.
  List<RecipeStepPreset> _presets = const [];
  ProviderSubscription<AsyncValue<List<RecipeStepPreset>>>? _presetsSub;

  final Map<String, GlobalKey> _sections = {
    for (final s in const ['item', 'sizes', 'steps', 'choices'])
      s: GlobalKey(debugLabel: 'studio-section-$s'),
  };

  @override
  void initState() {
    super.initState();
    _presetsSub = ref.listenManual<AsyncValue<List<RecipeStepPreset>>>(
      stepPresetsProvider,
      (prev, next) {
        final p = next.value;
        if (p == null || identical(prev?.value, p) || !mounted) return;
        _presets = p;
        // A library that answers after the item re-seeds the untouched steps.
        final s = ref.read(menuStudioProvider(widget.itemId)).value;
        if (s != null && _loaded) setState(() => _seed(s, force: false));
      },
      fireImmediately: true,
    );
    _subscribe();
  }

  @override
  void dispose() {
    _sub?.close();
    _detailSub?.close();
    _presetsSub?.close();
    super.dispose();
  }

  void _subscribe() {
    _detailSub?.close();
    _detail = null;
    _detailSub = ref.listenManual<AsyncValue<MenuItemFull>>(
      studioMenuItemProvider(widget.itemId),
      (prev, next) {
        final d = next.value;
        if (d == null || identical(d, _detail) || !mounted) return;
        _detail = d;
        // It answered after the aggregate: the untouched parts follow it.
        final s = ref.read(menuStudioProvider(widget.itemId)).value;
        if (s != null && _loaded) setState(() => _seed(s, force: false));
      },
      fireImmediately: true,
    );
    _sub?.close();
    _sub = ref.listenManual<AsyncValue<StudioAggregate>>(
      menuStudioProvider(widget.itemId),
      (prev, next) {
        final s = next.value;
        // A refetch in flight keeps the same aggregate: nothing new to seed.
        if (s == null || identical(prev?.value, s) || !mounted) return;
        setState(() => _seed(s, force: _seededFor != s.id));
        _scrollToTab(s.id);
      },
      fireImmediately: true,
    );
  }

  // ── dirty flags (signature against pristine, per section) ───────────────

  bool get _loaded => _seededFor != null;
  bool get _itemFieldsDirty => _loaded && _item.sig != _pristine.item;
  bool get _imageDirty => _pendingImage != null || _imageRemoved;
  bool get _itemDirty => _loaded && (_itemFieldsDirty || _imageDirty);
  bool get _sizesDirty => _loaded && sizesSig(_blocks) != _pristine.sizes;
  Set<String> get _recipeDirtyKeys =>
      _loaded ? changedSizeKeys(_blocks, _pristine.recipes) : const {};
  bool get _basesDirty => _loaded && basesSig(_blocks) != _pristine.bases;
  bool get _recipeDirty =>
      _sizesDirty || _basesDirty || _unlinking || _recipeDirtyKeys.isNotEmpty;
  bool get _stepsDirty => _loaded && stepsSig(_steps) != _pristine.steps;
  bool get _modifiersDirty =>
      _loaded && modifiersSig(_attached) != _pristine.modifiers;
  bool get _optionsDirty => _loaded && optionsSig(_rows) != _pristine.options;

  bool get _mealDirty => _loaded && _meal != _pristine.meal;

  /// The item's saved, active size labels, in menu order: a dose's starting
  /// amount is kept per saved size label.
  List<String> _savedSizes(StudioAggregate? s) => [
    for (final z in [...?s?.sizes]..sort((a, b) => a.sort - b.sort))
      if (z.isActive) z.label,
  ];

  /// The item's saved doses with what was typed on them, by choice id.
  Map<String, DoseEdit> _doseEdits() {
    final sizes = _savedSizes(
      ref.read(menuStudioProvider(widget.itemId)).value,
    );
    return {
      for (final d
          in ref.read(itemDosesProvider(widget.itemId)).value ??
              const <ItemDose>[])
        d.groupId: DoseEdit(d, _doses[d.groupId] ?? const DoseDraft(), sizes),
    };
  }

  /// The doses with something to write. One taken off the item has nothing.
  List<DoseEdit> _changedDoses() => [
    for (final e in _doseEdits().values)
      if (e.changed && _attached.any((a) => a.groupId == e.dose.groupId)) e,
  ];

  /// Seeds the drafts from the aggregate. A background refetch never
  /// clobbers a section with unsaved edits; [force] (a new item, Discard)
  /// re-seeds everything.
  void _seed(StudioAggregate s, {required bool force}) {
    final keepItem = !force && _itemFieldsDirty;
    final keepImage = !force && _imageDirty;
    final keepSizes = !force && _recipeDirty;
    final keepSteps = !force && _stepsDirty;
    final keepModifiers = !force && _modifiersDirty;
    final keepOptions = !force && _optionsDirty;
    final keepMeal = !force && _mealDirty;

    final detail = _detail;
    final item = toItemDraft(
      s,
      descriptionTranslations: detail?.descriptionTranslations,
    );
    final meal = detail?.meal == null
        ? noMeal
        : (comboId: detail!.meal!.comboId, slotId: detail.meal!.slotId);
    final blocks = toSizeBlocks(s);
    final steps = toStepDrafts(s, _presets);
    final attached = toAttachDrafts(s);
    final rows = toOptionRows(s);

    if (!keepItem) {
      _item = item;
      _descriptionArRead = detail != null;
    }
    if (!keepImage) {
      if (_imageDirty) _imageEpoch++;
      _pendingImage = null;
      _pendingBytes = null;
      _imageRemoved = false;
    }
    if (!keepSizes) {
      _blocks = blocks;
      _unlinking = false;
      _linkGone = false;
    }
    if (!keepSteps) _steps = steps;
    if (!keepModifiers) _attached = attached;
    if (!keepOptions) _rows = rows;
    if (!keepMeal) _meal = meal;
    if (force) {
      _doses = const {};
      _tried = false;
    }
    _pristine = _pristine.copyWith(
      item: keepItem ? null : item.sig,
      sizes: keepSizes ? null : sizesSig(blocks),
      bases: keepSizes ? null : basesSig(blocks),
      recipes: keepSizes
          ? null
          : {for (final b in blocks) b.key: ownRecipeSig(b.lines)},
      steps: keepSteps ? null : stepsSig(steps),
      modifiers: keepModifiers ? null : modifiersSig(attached),
      options: keepOptions ? null : optionsSig(rows),
      meal: keepMeal ? null : meal,
    );
    _seededFor = s.id;
  }

  /// Old `?tab=` deep links scroll to their section once per item.
  void _scrollToTab(String itemId) {
    if (_scrolled) return;
    _scrolled = true;
    final section = tabToSection[widget.tab];
    if (section == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _sections[section]?.currentContext;
      if (ctx != null && ctx.mounted) {
        Scrollable.ensureVisible(ctx, duration: Duration.zero);
      }
    });
  }

  // ── actions ─────────────────────────────────────────────────────────────

  /// Back returns to the page the item was opened from (the menu, filters and
  /// all, `DashListMemory`), else the menu.
  String _backPath() =>
      ref.dashBackTarget('/menu/items/${widget.itemId}', '/menu/items');

  Future<void> _duplicate() async {
    final t = ref.read(tProvider);
    final ok = await dashConfirm(
      context,
      title: t('menu.studio.duplicateTitle'),
      text: t('menu.studio.duplicateDesc'),
      verb: t('menu.grid.duplicate'),
    );
    if (!ok || !mounted) return;
    final invalidate = ref.menuInvalidate;
    try {
      final copy = await duplicateSwitchedOff(
        ref.read(apiProvider),
        widget.itemId,
      );
      invalidate.catalog();
      if (!mounted) return;
      DashToast.success(context, t('menu.studio.duplicated'));
      final to = '/menu/items/$copy';
      ref.dashOpenedFrom(context, to);
      context.go(to);
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  void _discard() {
    final s = ref.read(menuStudioProvider(widget.itemId)).value;
    if (s != null) setState(() => _seed(s, force: true));
    // Not read since a save that stopped half way: ask again, and the page
    // follows the answer.
    if (ref.read(menuStudioProvider(widget.itemId)).hasError) {
      ref.menuInvalidate.studio(widget.itemId);
    }
  }

  /// The attached groups that are doses (they hide Required / Min / Max, so
  /// those are not validated).
  Set<String> _doseGroupIds() {
    final org = ref.read(orgIdProvider);
    final groups = org == null
        ? const <GroupOut>[]
        : ref
                  .read(
                    modifierGroupsProvider((
                      orgId: org,
                      includeInactive: false,
                    )),
                  )
                  .value ??
              const <GroupOut>[];
    return {
      for (final d
          in ref.read(itemDosesProvider(widget.itemId)).value ??
              const <ItemDose>[])
        d.groupId,
      for (final g in groups)
        if (g.amount != null) g.id,
    };
  }

  Future<void> _save() async {
    final s = ref.read(menuStudioProvider(widget.itemId)).value;
    if (s == null || _saving) return;
    setState(() => _tried = true);
    final t = ref.read(tProvider);
    final item = _item;
    final blocks = _blocks;
    final steps = _steps;
    final attached = _attached;
    final rows = _rows;

    if (attached.any(attachUnreadable)) {
      DashToast.error(context, t('inputs.unreadable'));
      return;
    }
    if (studioMinOverMax(attached, _doseGroupIds())) {
      DashToast.error(context, t('choices.problem.pick_min_above_max'));
      return;
    }
    // One already stored like this is asked about only when the choices are
    // saved.
    final offersNone = _modifiersDirty
        ? attached.where(attachOffersNone).firstOrNull
        : null;
    if (offersNone != null) {
      DashToast.error(
        context,
        t('menu.studio.validate.offersNone', args: {'name': offersNone.name}),
      );
      return;
    }
    final changedDoses = _changedDoses();
    final sentDoses = _doses;
    final fmt = amountText(ref.read(formatProvider));
    final badDose = changedDoses.where((d) => !d.holds(t, fmt)).firstOrNull;
    if (badDose != null) {
      DashToast.error(
        context,
        t('menu.studio.validate.dose', args: {'name': badDose.dose.groupName}),
      );
      return;
    }
    final meal = _meal;
    final mealDirty = _mealDirty;
    if (mealDirty && meal.comboId.isNotEmpty && meal.slotId.isEmpty) {
      DashToast.error(context, t('combos.meal.pickSlot'));
      return;
    }

    final problem = validateStudio(
      item: item,
      blocks: blocks,
      steps: steps,
      rows: rows,
    );
    if (problem != null) {
      DashToast.error(context, t(problem.key, args: problem.args));
      return;
    }

    final itemFieldsDirty = _itemFieldsDirty;
    final itemDirty = _itemDirty;
    final imageRemoved = _imageRemoved;
    final pending = _pendingImage;
    final recipeChanged = _recipeDirty;
    final unlinking = _unlinking;
    final recipeDirty = _recipeDirtyKeys;
    final stepsDirty = _stepsDirty;
    final modifiersDirty = _modifiersDirty;
    final optionsDirty = _optionsDirty;
    final canEditSteps = ref.read(authzProvider).can(Cap.recipesEdit);
    // Item-only options save through PUT /menu-items/{id}/options.
    final canEditOptions = ref
        .read(authzProvider)
        .canEverywhere(Cap.menuItemsEdit);
    final canEditMeal = ref
        .read(authzProvider)
        .canEverywhere(Cap.menuCombosEdit);
    final hasRecipes = planHasFeature(
      ref.read(planFeaturesProvider),
      'inventory',
    );
    final descriptionArRead = _descriptionArRead;
    final sourceItemId = unlinking ? null : s.recipeSourceItemId;
    final api = ref.read(apiProvider);
    // Captured before the first await: the web's refresh runs even when the
    // page is left mid-save.
    final invalidate = ref.menuInvalidate;
    final id = widget.itemId;

    // The rest of the save runs on after the page closes (as the web's does);
    // only what the page shows waits for it to be there.
    void update(VoidCallback fn) {
      if (mounted) setState(fn);
    }

    void fail(String section, Object e) {
      if (!mounted) return;
      DashToast.error(
        context,
        t(
          'menu.studio.saveFailedIn',
          args: {'section': section, 'error': errorMessage(e, t)},
        ),
      );
    }

    // The doses are written by size name: what was typed goes to the name each
    // size has once the sizes are saved.
    String? nameNow(String label) {
      if (!recipeChanged) return label;
      final old = s.sizes
          .where((z) => z.isActive && z.label == label)
          .firstOrNull;
      return old == null
          ? label
          : blocks.where((b) => b.id == old.id).firstOrNull?.label.trim();
    }

    var saved = false;
    setState(() => _saving = true);
    try {
      // 1 · Item details (+ the staged image upload or removal).
      if (itemDirty) {
        try {
          if (itemFieldsDirty || imageRemoved) {
            await api.menu.updateMenuItem(
              id: id,
              body: itemPayload(
                item,
                imageRemoved: imageRemoved,
                descriptionArRead: descriptionArRead,
              ),
            );
          }
          if (pending != null) {
            await api.uploads.uploadMenuItemImage(
              menuItemId: id,
              body: UploadImageMultipart(
                image: ApiFilePart(
                  field: 'image',
                  filename: pending.name,
                  bytes: pending.bytes,
                  contentType: pending.mimeType,
                ),
              ),
            );
          }
        } on Object catch (e) {
          fail(t('menu.studio.basics.title'), e);
          return;
        }
        update(() {
          _pristine = _pristine.copyWith(item: item.sig);
          if (_imageDirty) _imageEpoch++;
          _pendingImage = null;
          _pendingBytes = null;
          _imageRemoved = false;
        });
      }

      // 2 · The link goes first: a copy's sizes take no recipe of their own
      // while it follows (409).
      if (unlinking && !_linkGone) {
        try {
          await api.menu.deleteRecipeLink(id: id);
        } on Object catch (e) {
          fail(t('menu.studio.sections.sizesTitle'), e);
          return;
        }
        update(() => _linkGone = true);
      }

      // 3 · Sizes, whenever anything of the recipe changed: the aggregate it
      // answers is the only source of the ids it is written to.
      if (recipeChanged) {
        final StudioAggregate agg;
        try {
          agg = await api.menu.putSizes(id: id, body: sizesPayload(blocks));
        } on Object catch (e) {
          fail(t('menu.studio.sections.sizesTitle'), e);
          return;
        }
        final rowOf = {for (final z in agg.sizes) z.label: z};
        final idByLabel = {for (final z in agg.sizes) z.label: z.id};
        // The columns now on another row than before this save: new ones,
        // and renamed ones (`putSizes` upserts by label, so a renamed size,
        // or one renamed back, is a new row with no recipe and the row it
        // held is gone or deactivated).
        final moved = {
          for (final b in blocks)
            if (idByLabel[b.label.trim()] case final id? when id != b.id) b.key,
        };
        update(() {
          _pristine = _pristine.copyWith(
            sizes: sizesSig(blocks),
            // A moved column's recipe is unsaved until its write lands: a
            // failed write leaves the page with it to save (review S1).
            recipes: sourceItemId != null
                ? null
                : {
                    for (final e in _pristine.recipes.entries)
                      if (!moved.contains(e.key)) e.key: e.value,
                  },
          );
          // Every column adopts the id of its CURRENT label, so a retry
          // writes to the row the server holds now.
          _blocks = [
            for (final b in _blocks)
              switch (idByLabel[b.label.trim()]) {
                final id? when id != b.id => b.copyWith(id: id),
                _ => b,
              },
          ];
          _doses = {
            for (final e in _doses.entries) e.key: e.value.renamed(nameNow),
          };
        });

        // Recipes: each changed column's base, then its own lines, and every column now
        // on another row (FDASH-W2-1, the web's WEB-16; review S1: decided
        // by the row, not by the label it was seeded with, so renaming back
        // writes too).
        for (final b in blocks) {
          // A linked copy's recipe belongs to its source (the server 409s).
          if (sourceItemId != null || !hasRecipes) break;
          final row = rowOf[b.label.trim()];
          if (row == null) continue;
          final linesToo =
              unlinking || moved.contains(b.key) || recipeDirty.contains(b.key);
          try {
            if (row.baseId != b.baseId) {
              await api.menu.putSizeBase(
                sizeId: row.id,
                body: PutSizeBaseRequest(
                  baseId: b.baseId,
                  explicitNulls: const {'base_id'},
                ),
              );
            }
            if (!linesToo) continue;
            // Only its own lines: a base's and a rule's are expanded by the
            // server.
            await api.menu.putSizeRecipe(
              sizeId: row.id,
              body: recipePayload(b.lines),
            );
          } on Object catch (e) {
            fail(
              t(
                'menu.studio.sectionRecipeFor',
                args: {'label': b.label.trim()},
              ),
              e,
            );
            return;
          }
          update(
            () => _pristine = _pristine.copyWith(
              recipes: {..._pristine.recipes, b.key: ownRecipeSig(b.lines)},
            ),
          );
        }
        update(() {
          _pristine = _pristine.copyWith(bases: basesSig(blocks));
          _unlinking = false;
        });
      }

      // 4 · Steps (part of the recipe: recipes.edit).
      if (stepsDirty && canEditSteps && hasRecipes) {
        try {
          await api.recipes.putRecipeSteps(
            menuItemId: id,
            body: stepsPayload(steps),
          );
        } on Object catch (e) {
          fail(t('menu.studio.sectionSteps'), e);
          return;
        }
        update(() => _pristine = _pristine.copyWith(steps: stepsSig(steps)));
      }

      // 5 · Modifier attachments.
      if (modifiersDirty) {
        try {
          await api.menu.putModifierGroups(
            id: id,
            body: modifiersPayload(attached),
          );
        } on Object catch (e) {
          fail(t('menu.studio.tabs.modifiers'), e);
          return;
        }
        update(
          () =>
              _pristine = _pristine.copyWith(modifiers: modifiersSig(attached)),
        );
      }

      // 6 · Doses: where each dial starts per size, and the drink's own stops.
      for (final d in changedDoses) {
        try {
          await d.write(api.menu, id, nameNow);
        } on Object catch (e) {
          fail(d.dose.groupName, e);
          return;
        }
      }
      if (changedDoses.isNotEmpty) {
        // Every branch's "N drinks keep their own stops" counts this drink.
        invalidate.paths([MenuPaths.itemDoses(id), MenuPaths.branchDoseStops]);
      }
      // A dose changed while this ran is still to be saved.
      update(
        () => _doses = {
          for (final MapEntry(:key, :value) in _doses.entries)
            if (!identical(value, sentDoses[key])) key: value,
        },
      );

      // 7 · Item-only options (menu.items.edit).
      if (optionsDirty && canEditOptions) {
        try {
          await api.menu.putItemOptions(id: id, body: optionsPayload(rows));
        } on Object catch (e) {
          fail(t('menu.studio.options.title'), e);
          return;
        }
        update(() => _pristine = _pristine.copyWith(options: optionsSig(rows)));
      }

      // 8 · The meal it joins (menu.combos.edit).
      if (mealDirty && canEditMeal) {
        try {
          await api.menu.putMeal(
            id: id,
            body: meal.comboId.isEmpty
                ? const MealLinkWrite(explicitNulls: {'combo_id', 'slot_id'})
                : MealLinkWrite(comboId: meal.comboId, slotId: meal.slotId),
          );
        } on Object catch (e) {
          fail(t('combos.meal.title'), e);
          return;
        }
        update(() => _pristine = _pristine.copyWith(meal: meal));
      }

      // 9 · Refresh + one toast; the refetch re-baselines every section.
      saved = true;
      update(() => _tried = false);
      invalidate
        ..studio(id)
        ..catalog();
      if (mounted) DashToast.success(context, t('common.savedChanges'));
    } finally {
      if (!saved) {
        // What was saved before the part that failed is read again, so that
        // Discard and the next Save start from what the server holds.
        invalidate
          ..studio(id)
          ..catalog();
        if (mounted) {
          try {
            await Future.wait([
              ref.read(menuStudioProvider(id).future),
              ref.read(studioMenuItemProvider(id).future),
              ref.read(itemDosesProvider(id).future),
            ]).timeout(const Duration(seconds: 10));
          } on Object {
            // Could not be read: Discard asks again.
          }
        }
      }
      update(() => _saving = false);
    }
  }

  // ── build ───────────────────────────────────────────────────────────────

  void _showSection(String section) {
    final ctx = _sections[section]?.currentContext;
    if (ctx != null && ctx.mounted) {
      Scrollable.ensureVisible(
        ctx,
        duration: DashMotion.of(ctx, DashMotion.base),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final q = ref.watch(menuStudioProvider(widget.itemId));
    final studio = q.value;
    final lang = ref.watch(localeProvider);
    final authz = ref.watch(authzProvider);
    final canEdit = authz.canEverywhere(Cap.menuItemsEdit);
    final name = studio == null
        ? ''
        : translatedName(studio.name, studio.nameTranslations, lang);
    // Watched so the Save state follows a dose read landing.
    ref.watch(itemDosesProvider(widget.itemId));
    final isCombo = _detail?.kind == 'combo';

    return DashPageScope(
      branch: false,
      dates: false,
      child: DashRecordPage(
        back: DashBack(
          to: _backPath(),
          label: t('nav.items'),
          onBack: () => context.go(_backPath()),
        ),
        title: name.isEmpty ? t('menu.studio.itemTitle') : name,
        status: studio == null
            ? null
            : DashStatusPill(
                label: t(studio.isActive ? 'menu.onSale' : 'menu.offSale'),
                tone: studio.isActive ? DashTone.success : DashTone.neutral,
                small: true,
              ),
        more: [
          if (canEdit) ...[
            DashAct(
              label: t('menu.studio.pricingLink'),
              icon: 'sliders-horizontal',
              link: '/menu/pricing',
            ),
            if (!isCombo)
              DashAct(
                label: t('menu.grid.duplicate'),
                icon: 'copy',
                run: () => unawaited(_duplicate()),
              ),
          ],
        ],
        loading: studio == null,
        error: studio == null && q.failedFirst ? q.error : null,
        onRetry: () => ref.invalidate(menuStudioProvider(widget.itemId)),
        retrying: q.isLoading,
        child: studio == null
            ? const SizedBox.shrink()
            : _editor(t, studio, authz),
      ),
    );
  }

  Widget _editor(Translator t, StudioAggregate studio, Authz authz) {
    final orgId = ref.watch(orgIdProvider);
    final canEdit = authz.canEverywhere(Cap.menuItemsEdit);
    final hasRecipes = planHasFeature(
      ref.watch(planFeaturesProvider),
      'inventory',
    );
    final catalog = orgId == null || !hasRecipes
        ? const <OrgIngredient>[]
        : ref.watch(ingredientCatalogProvider(orgId)).value ??
              const <OrgIngredient>[];
    final serverImage = studioImageUrl(studio);
    // Any server picture counts, a processing one too.
    final hasRemovable =
        _pendingImage != null ||
        ((serverImage != null || studio.image != null) && !_imageRemoved);
    final dirty =
        _itemDirty ||
        _recipeDirty ||
        _stepsDirty ||
        _modifiersDirty ||
        _optionsDirty ||
        _mealDirty ||
        _changedDoses().isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xl,
      children: [
        DashFormSection(
          key: _sections['item'],
          title: t('menu.studio.basics.title'),
          hint: t('menu.studio.basics.desc'),
          children: [
            StudioItemSection(
              orgId: orgId,
              item: _item,
              readOnly: !canEdit,
              onChanged: (v) => setState(() => _item = v),
              imageUrl: _imageRemoved ? null : serverImage,
              processing: !_imageRemoved && studioImageProcessing(studio),
              pendingBytes: _pendingBytes,
              uploaderKey: ValueKey('studio-image-$_imageEpoch'),
              onPickImage: (f) => setState(() {
                _pendingImage = f;
                _pendingBytes = f.bytes;
                _imageRemoved = false;
              }),
              onRemoveImage: hasRemovable
                  ? () => setState(() {
                      if (_pendingImage != null) {
                        _pendingImage = null;
                        _pendingBytes = null;
                      } else {
                        _imageRemoved = true;
                      }
                      _imageEpoch++;
                    })
                  : null,
            ),
          ],
        ),
        DashFormSection(
          key: _sections['sizes'],
          title: t('menu.studio.sections.sizesTitle'),
          hint: t('menu.studio.sections.sizesDesc'),
          children: [
            const PriceTaxHint(),
            StudioSizesSection(
              itemId: widget.itemId,
              orgId: orgId,
              studio: studio,
              blocks: _blocks,
              recipeDirtyKeys: _recipeDirtyKeys,
              catalog: catalog,
              unlinking: _unlinking,
              onUnlink: () => setState(() {
                _unlinking = true;
                _blocks = unlinked(_blocks);
              }),
              onChanged: (v) => setState(() => _blocks = v),
            ),
          ],
        ),
        // The steps are the recipe's: "No steps yet" would be wrong for
        // someone who may not see them.
        if (authz.can(Cap.recipesRead))
          DashFormSection(
            key: _sections['steps'],
            title: t('menu.studio.sections.stepsTitle'),
            hint: t('menu.studio.sections.stepsDesc'),
            children: [
              PaidFeatureLock(
                feature: 'inventory',
                title: t('menu.studio.sections.stepsTitle'),
                child: StudioStepsSection(
                  steps: _steps,
                  readOnly: !authz.can(Cap.recipesEdit),
                  onChanged: (v) => setState(() => _steps = v),
                ),
              ),
            ],
          ),
        DashFormSection(
          key: _sections['choices'],
          title: t('menu.studio.tabs.modifiers'),
          hint: t('menu.studio.choices.hint'),
          children: [
            StudioChoicesSection(
              orgId: orgId,
              itemId: widget.itemId,
              attached: _attached,
              onChanged: (v) => setState(() => _attached = v),
              doses: _doseEdits(),
              onDose: (id, d) => setState(() => _doses = {..._doses, id: d}),
              showIssues: _tried,
              onGoToRecipe: () => _showSection('sizes'),
              ownOptions: _rows.isEmpty && !_optionsDirty
                  ? null
                  : StudioOptionsSection(
                      rows: _rows,
                      catalog: catalog,
                      readOnly: !canEdit,
                      onChanged: (v) => setState(() => _rows = v),
                    ),
            ),
          ],
        ),
        DashFormSection(
          title: t('combos.meal.title'),
          hint: t('combos.meal.desc'),
          children: [
            StudioMealSection(
              itemId: widget.itemId,
              categoryId: studio.categoryId,
              value: _meal,
              onChanged: (v) {
                if (mounted) setState(() => _meal = v);
              },
            ),
          ],
        ),
        if (authz.can(Cap.menuItemsRead))
          DashFormSection(
            title: t('modeling.preview.title'),
            hint: t('modeling.preview.desc'),
            children: [StudioPreviewPanel(studio: studio)],
          ),
        DashSaveBar(
          acrossTabs: true,
          dirty: dirty,
          busy: _saving,
          onSave: () => unawaited(_save()),
          onDiscard: _discard,
        ),
      ],
    );
  }
}
