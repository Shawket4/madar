/// The choice-group editor (the web's
/// `features/menu/groups/group-editor-dialog.tsx`, MENU-GRP-023..049):
/// create or edit a group, its options and what each option deducts. Opened
/// from the groups page, the add-on dialog ("New group") and the studio's
/// modifiers ("New group").
///
/// - Seeded once per opening (a background refetch never wipes typing); an
///   old swap group without `swap_category_id` waits for the ingredient
///   categories behind a spinner.
/// - Save writes the group, then each option (delete / patch / create), then
///   each option's recipe replace-set where it changed; then the catalog is
///   invalidated and the group re-read and handed back to the caller.
/// - Read-only (no `menu.items.edit`): every control disabled, "Close", no
///   Save.
/// - Fields the form hides are not validated (divergence MENU-GRP-049).
/// - "Sold as an amount" (the dose, the web's `dose-section.tsx`): a switch
///   with the rule the till dials inside. Part of the one form: Save writes
///   the rule last (`PUT …/amount`) or removes it (`DELETE …/amount`);
///   switching a stored dose off asks first (its items lose their per-size
///   amounts), and so does a change of decimals when an item holds any.
///   The rule carries "Optional" (untouched sells none) and the
///   organisation's named stops (Sada, Mazboot…) and an optional Arabic unit
///   word ("معلقة", read on Arabic lines; Save always sends it, `""` when
///   empty); "Use the standard sugar levels" fills all of it from
///   `GET /dose-presets`, saved only by Save. Those three and the preset
///   show only when the server knows them (review S1: this dashboard may
///   ship before its backend): the stored rule came back with `stops`, or,
///   for a group that is not a dose yet, `GET /dose-presets` answered (a 404
///   is an older server). An older server is sent none of them.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        ApiException,
        CreateGroupRequest,
        CreateOptionRequest,
        GroupAmount,
        GroupOut,
        IngredientCategory,
        OptionRecipeLineInput,
        OrgIngredient,
        PatchGroupRequest,
        PatchOptionRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/ingredient_options.dart';
import '../shared/label_grid_editor.dart';
import '../shared/label_model.dart';
import '../shared/menu_providers.dart';
import '../shared/menu_queries.dart';
import '../shared/menu_text.dart';
import 'dose_model.dart';
import 'dose_stops_editor.dart';
import 'group_form.dart';
import 'group_model.dart';
import 'groups_providers.dart';

/// Opens the editor: [group] null = a new group. Resolves with the saved
/// group as re-read from the server (the caller selects or attaches it), or
/// null when closed without saving.
Future<GroupOut?> showGroupEditorDialog(
  BuildContext context, {
  required String orgId,
  GroupOut? group,
  int? usedOn,
  VoidCallback? onManageItems,
  ValueChanged<GroupOut>? onSaved,
  bool readOnly = false,
}) => showDashDialog<GroupOut>(
  context,
  width: GroupEditorDialog.width,
  builder: (_) => GroupEditorDialog(
    orgId: orgId,
    group: group,
    usedOn: usedOn,
    onManageItems: onManageItems,
    onSaved: onSaved,
    readOnly: readOnly,
  ),
);

class GroupEditorDialog extends ConsumerStatefulWidget {
  const GroupEditorDialog({
    required this.orgId,
    this.group,
    this.usedOn,
    this.onManageItems,
    this.onSaved,
    this.readOnly = false,
    super.key,
  });

  /// The web's 768 px dialog.
  static const double width = 768;

  final String orgId;

  /// Null = create a new group.
  final GroupOut? group;

  /// Items the group is attached to, when known ("Used on N items"); the
  /// live usage replaces it once loaded.
  final int? usedOn;

  /// "Manage…": opens the usage dialog on top (the row shows whenever this
  /// or [usedOn] is given).
  final VoidCallback? onManageItems;

  /// The web's `onSaved`: called once the save lands, even when the dialog
  /// was closed while it ran.
  final ValueChanged<GroupOut>? onSaved;

  /// Without the capability: every control disabled, no Save.
  final bool readOnly;

  @override
  ConsumerState<GroupEditorDialog> createState() => _GroupEditorDialogState();
}

class _GroupEditorDialogState extends ConsumerState<GroupEditorDialog> {
  /// One `client_ref` per new group and per new option across tries (sweep
  /// T4): a create whose answer never came is that group or option, never a
  /// second copy.
  final _attemptKeys = AttemptKeys();

  /// The new group's place and the old-till types taken, read from the list
  /// once, at the first try: the page reads the list again after a lost
  /// answer, and the group that landed would move them (another request,
  /// another key).
  ({int sort, List<String> taken})? _createBasis;

  /// The form, seeded once; null while seeding waits.
  GroupDraft? _draft;

  /// The same seed, untouched: what each option's recipe was.
  GroupDraft? _seeded;

  /// The group as it was when the form was seeded (the save's originals).
  GroupOut? _base;

  /// The person has changed something: a background refresh no longer
  /// re-seeds the form.
  bool _touched = false;
  bool _submitted = false;
  bool _busy = false;

  /// What this opening's save already wrote, so Save again after a partial
  /// failure resumes from it (FDASH-W2-4).
  final _progress = _SaveProgress();

  /// Where each message's field sits, to scroll a failed Save to the first.
  final Map<String, GlobalKey> _keys = {};

  GlobalKey _keyFor(String path) => _keys.putIfAbsent(path, GlobalKey.new);

  GroupsQuery get _groupsKey => (orgId: widget.orgId, includeInactive: false);

  GroupMessages _messages(Translator t) => GroupMessages(
    required: t('common.requiredField'),
    maxAtLeastOne: t('menu.groups.editor.maxAtLeastOne'),
    swapNeedsIngredient: t('menu.groups.editor.swapNeedsIngredient'),
    swapNeedsCategory: t('menu.groups.editor.swapNeedsCategory'),
    duplicateIngredient: t('menu.groups.editor.duplicateIngredient'),
    qtyPositive: t('menu.groups.editor.qtyPositive'),
    priceMin: t('menu.groups.editor.priceMin'),
    notANumber: t('menu.groups.editor.notANumber'),
    dose: doseMessages(t),
    stops: (dial) =>
        stopMessages(t, amountText(ref.read(formatProvider)), dial),
  );

  /// The dose switch. On: a dose deducts its option's recipe times the
  /// amount, so the group adds ingredients. Off, for a group that is a dose
  /// on the server: asked first, its items' per-size amounts go with it.
  Future<void> _toggleDose(bool on) async {
    final d = _draft;
    if (d == null || widget.readOnly) return;
    if (!on && _base?.amount != null) {
      final t = ref.read(tProvider);
      final ok = await showDashConfirm(
        context,
        title: t('menu.dose.offTitle', args: {'name': _base!.name}),
        description: t('menu.dose.offDesc'),
        confirmLabel: t('menu.dose.offConfirm'),
        cancelLabel: t('common.cancel'),
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    _edit(() {
      d.amount.on = on;
      if (on) d.effect = GroupEffect.adds;
    });
  }

  /// Whether any item holds a per-size starting amount, or a per-size most,
  /// for this dose group (a change of precision drops both).
  /// Read fresh, when the precision is about to change; a failed read counts
  /// as "yes", so the question is asked rather than amounts dropped
  /// unannounced.
  Future<bool> _hasSizeAmounts(String groupId) async {
    final api = ref.read(apiProvider).menu;
    try {
      final items = await api.getGroupUsage(gid: groupId);
      final doses = await Future.wait([
        for (final u in items) api.getMenuItemDoses(id: u.itemId),
      ]);
      return doses.any(
        (list) => list.any(
          (d) =>
              d.groupId == groupId &&
              (d.bySize.isNotEmpty || d.maxBySize.isNotEmpty),
        ),
      );
    } on Object {
      return true;
    }
  }

  void _edit(VoidCallback change) => setState(() {
    _touched = true;
    change();
  });

  /// Scrolls the first message's field into view (`name`, `up_to`,
  /// `swap_category_id`, an option, or one of its lines).
  void _reveal(String path) {
    final p = path.split('.');
    // The dose rule's fields and its stops sit in the dose section.
    final target = p.first == 'amount' || p.first == 'stops'
        ? DoseField.on
        : p.first != 'options'
        ? path
        : p.length >= 4 && p[2] == 'lines'
        ? p.take(4).join('.')
        : p.take(2).join('.');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _keys[target]?.currentContext;
      if (ctx != null && ctx.mounted) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.1,
          duration: DashMotion.of(ctx, DashMotion.base),
        );
      }
    });
  }

  Future<void> _save() async {
    final d = _draft;
    if (d == null || _busy || widget.readOnly) return;
    final t = ref.read(tProvider);
    setState(() => _submitted = true);
    final errors = validateGroup(d, _messages(t));
    if (errors.isNotEmpty) {
      _reveal(errors.keys.first);
      return;
    }
    // A dose's precision changing: the server drops the per-size starting
    // amounts that no longer fit (17.5 at whole numbers). Asked before
    // anything is written.
    final stored = _base?.amount;
    if (stored != null &&
        d.amount.on &&
        amountPlaces(stored) != d.amount.decimals) {
      setState(() => _busy = true);
      final held = await _hasSizeAmounts(_base!.id);
      if (!mounted) return;
      setState(() => _busy = false);
      if (held) {
        final ok = await showDashConfirm(
          context,
          title: t('menu.dose.decimalsTitle', args: {'name': _base!.name}),
          description: t('menu.dose.decimalsDesc'),
          confirmLabel: t('menu.dose.decimalsConfirm'),
          cancelLabel: t('common.cancel'),
          destructive: true,
        );
        if (!ok || !mounted) return;
      }
    }
    setState(() => _busy = true);
    final api = ref.read(apiProvider).menu;
    final invalidate = ref.menuInvalidate;
    final onSaved = widget.onSaved;
    // A server from before named stops is sent none of their fields (S1).
    final namedStops = serverNamesStops(
      _base?.amount,
      presetsRead: ref.read(dosePresetsProvider).hasValue,
    );
    final catalog = ref.read(ingredientCatalogProvider(widget.orgId)).value;
    final unitById = {for (final c in catalog ?? const []) c.id: c.unit};
    String? unitOf(String id) => unitById[id];
    final sel = pickRuleToSelection(d.pickRule);
    final effect = d.effect.name;
    final swaps = d.effect == GroupEffect.swaps;
    final name = d.name.trim();
    final group = _base;
    final progress = _progress;
    // The groups known before this attempt, to tell a group it made.
    final knownIds = {
      for (final inactive in [false, true])
        for (final g
            in ref
                    .read(
                      modifierGroupsProvider((
                        orgId: widget.orgId,
                        includeInactive: inactive,
                      )),
                    )
                    .value ??
                const <GroupOut>[])
          g.id,
    };
    try {
      GroupOut saved;
      // A group an earlier attempt of this save created is patched, never
      // created again.
      final existing = group ?? progress.group;
      if (existing != null) {
        saved = await api.patchGroup(
          gid: existing.id,
          body: PatchGroupRequest(
            name: name,
            nameTranslations: {
              ..._map(existing.nameTranslations),
              'ar': d.nameAr,
            },
            selectionType: sel.selectionType,
            minSelections: sel.minSelections,
            // `null` clears the limit ("any number").
            maxSelections: sel.maxSelections,
            isRequired: sel.isRequired,
            isActive: d.isActive,
            effect: effect,
            // The server derives `legacy_addon_type` from the effect.
            swapCategoryId: swaps ? d.swapCategoryId : null,
            explicitNulls: {
              if (sel.maxSelections == null) 'max_selections',
              if (!swaps) 'swap_category_id',
            },
          ),
        );
      } else {
        final listed = ref.read(modifierGroupsProvider(_groupsKey)).value;
        final basis = _createBasis ??= (
          sort: listed?.length ?? 0,
          taken: [
            for (final g in listed ?? const <GroupOut>[])
              if ((g.legacyAddonType ?? '').isNotEmpty) g.legacyAddonType!,
          ],
        );
        final legacy = swaps
            ? null
            : effectToLegacyType(d.effect, null, name, basis.taken);
        final act = {
          'name': name,
          'ar': d.nameAr,
          'selection': sel.selectionType.toString(),
          'min': sel.minSelections,
          'max': sel.maxSelections,
          'required': sel.isRequired,
          'sort': basis.sort,
          'effect': effect.toString(),
          'swap': swaps ? d.swapCategoryId : null,
          'legacy': legacy,
        };
        saved = await api.createGroup(
          body: CreateGroupRequest(
            name: name,
            nameTranslations: d.nameAr.isNotEmpty
                ? {'ar': d.nameAr}
                : const <String, Object?>{},
            selectionType: sel.selectionType,
            minSelections: sel.minSelections,
            maxSelections: sel.maxSelections,
            isRequired: sel.isRequired,
            sort: basis.sort,
            effect: effect,
            swapCategoryId: swaps ? d.swapCategoryId : null,
            // Swaps: derived server-side from the category. Others: a
            // name-derived type old tills show as its own section.
            legacyAddonType: legacy,
            clientRef: _attemptKeys.keyFor(act),
            explicitNulls: {
              if (sel.maxSelections == null) 'max_selections',
              if (!swaps) 'swap_category_id',
              if (swaps) 'legacy_addon_type',
            },
          ),
        );
        _attemptKeys.settle(act);
        progress.group = saved;
        if (!d.isActive) {
          saved = await api.patchGroup(
            gid: saved.id,
            body: const PatchGroupRequest(isActive: false),
          );
        }
      }

      final originals = {for (final o in group?.options ?? const []) o.id: o};
      final seededById = {
        for (final o in _seeded?.options ?? const <OptionDraft>[])
          if (o.id != null) o.id!: o,
      };
      // What the server holds for an option: what an earlier attempt of
      // this save wrote, else what the group was opened with.
      _OptionState? baseline(String id) {
        final w = progress.written[id];
        if (w != null) return w;
        final o = originals[id];
        if (o == null) return null;
        final before = seededById[id];
        return _OptionState(
          name: o.name,
          nameAr: arOf(o.nameTranslations),
          price: o.price,
          isActive: o.isActive,
          isDefault: o.isDefault,
          sort: o.sort,
          replaces: o.replacesIngredientId,
          removes: o.removesIngredientId,
          recipe: recipeSig(
            before == null
                ? const <OptionWireLine>[]
                : optionRecipeLines(
                    _seeded!.effect,
                    swapIngredientId: before.swapIngredientId,
                    lines: before.lines,
                    unitOf: unitOf,
                  ),
          ),
        );
      }

      // Gone from the form: the group's own options and any an earlier
      // attempt created.
      final kept = {for (final o in d.options) ?o.id};
      for (final id in {...originals.keys, ...progress.written.keys}) {
        if (kept.contains(id) || progress.deleted.contains(id)) continue;
        await api.deleteOption(oid: id);
        progress.deleted.add(id);
      }

      for (final (sort, o) in d.options.indexed) {
        final price = jsRound(jsNumber(o.price) * 100);
        final swapIng = swaps && o.swapIngredientId.isNotEmpty
            ? o.swapIngredientId
            : null;
        final optionName = o.name.trim();
        // Kept whatever the effect: a hidden value is not dropped.
        final removesIng = o.removesIngredientId.isEmpty
            ? null
            : o.removesIngredientId;
        final next = optionRecipeLines(
          d.effect,
          swapIngredientId: o.swapIngredientId,
          lines: o.lines,
          unitOf: unitOf,
        );
        final want = _OptionState(
          name: optionName,
          nameAr: o.nameAr,
          price: price,
          isActive: o.isActive,
          isDefault: o.isDefault,
          sort: sort,
          replaces: swapIng,
          removes: removesIng,
          recipe: recipeSig(next),
        );
        var optionId = o.id;
        _OptionState held;
        if (optionId == null) {
          final act = {
            'group': saved.id,
            'sort': sort,
            'name': optionName,
            'ar': o.nameAr,
            'price': price,
            'active': o.isActive,
            'replaces': swapIng,
            'removes': removesIng,
          };
          optionId = (await api.createOption(
            gid: saved.id,
            body: CreateOptionRequest(
              name: optionName,
              nameTranslations: o.nameAr.isNotEmpty
                  ? {'ar': o.nameAr}
                  : const <String, Object?>{},
              price: price,
              isActive: o.isActive,
              replacesIngredientId: swapIng,
              removesIngredientId: removesIng,
              clientRef: _attemptKeys.keyFor(act),
              explicitNulls: {if (swapIng == null) 'replaces_ingredient_id'},
            ),
          )).id;
          _attemptKeys.settle(act);
          // A retry patches it from here on, never creates it again.
          o.id = optionId;
          held = want.copyWith(sort: 0, isDefault: false, recipe: _noRecipe);
          progress.written[optionId] = held;
          // CreateOptionRequest has no sort/is_default: set them right after.
          await api.patchOption(
            oid: optionId,
            body: PatchOptionRequest(sort: sort, isDefault: o.isDefault),
          );
          held = held.copyWith(sort: sort, isDefault: o.isDefault);
          progress.written[optionId] = held;
        } else {
          final base = baseline(optionId);
          held = base ?? want.copyWith(recipe: _noRecipe);
          if (base == null || !base.sameFields(want)) {
            final prevTr = originals[optionId]?.nameTranslations;
            // Sent only when it changed (`null` clears it).
            final removesChanged = base == null
                ? removesIng != null
                : base.removes != removesIng;
            await api.patchOption(
              oid: optionId,
              body: PatchOptionRequest(
                name: optionName,
                nameTranslations: prevTr != null
                    ? {..._map(prevTr), 'ar': o.nameAr}
                    : o.nameAr.isNotEmpty
                    ? {'ar': o.nameAr}
                    : const <String, Object?>{},
                price: price,
                isActive: o.isActive,
                isDefault: o.isDefault,
                sort: sort,
                // `null` clears the swap link (the group stopped swapping).
                replacesIngredientId: swapIng,
                removesIngredientId: removesChanged ? removesIng : null,
                explicitNulls: {
                  if (swapIng == null) 'replaces_ingredient_id',
                  if (removesChanged && removesIng == null)
                    'removes_ingredient_id',
                },
              ),
            );
            held = want.copyWith(recipe: held.recipe);
            progress.written[optionId] = held;
          }
        }
        if (want.recipe != held.recipe) {
          await api.putOptionRecipe(
            oid: optionId,
            body: [
              for (final l in next)
                OptionRecipeLineInput(
                  ingredientId: l.ingredientId,
                  quantity: l.quantity,
                  unit: l.unit,
                  sizeLabel: l.sizeLabel,
                  explicitNulls: {if (l.sizeLabel == null) 'size_label'},
                ),
            ],
          );
          progress.written[optionId] = held.copyWith(recipe: want.recipe);
        }
      }

      // The dose rule, last: by now the group adds ingredients and its option
      // is saved. Switching a dose off also deletes its items' per-size
      // starting amounts. Measured against what an earlier attempt stored,
      // else the group as opened.
      final storedRule = progress.doseWritten ? progress.dose : group?.amount;
      if (d.amount.on) {
        final rule = doseBody(d.amount, namedStops: namedStops);
        if (storedRule == null || !sameRule(storedRule, rule)) {
          await api.putModifierGroupAmount(gid: saved.id, body: rule);
          progress
            ..doseWritten = true
            ..dose = rule;
        }
      } else if (storedRule != null) {
        await api.deleteModifierGroupAmount(gid: saved.id);
        progress
          ..doseWritten = true
          ..dose = null;
      }

      invalidate.catalog();
      // The branches' named stops follow the organisation's (and a new range
      // drops the overrides it no longer allows).
      invalidate.paths(const [MenuPaths.branchDoseStops]);
      // `saved` predates the option writes: hand back the group with them.
      final fresh = await api
          .listGroups(orgId: widget.orgId)
          .catchError((Object _) => const <GroupOut>[]);
      final result = fresh.where((g) => g.id == saved.id).firstOrNull ?? saved;
      onSaved?.call(result);
      if (!mounted) return;
      DashToast.success(context, t('common.savedChanges'));
      Navigator.of(context).pop(result);
    } on Object catch (e) {
      if (!mounted) return;
      final lostCreate =
          group == null &&
          progress.group == null &&
          e is ApiException &&
          e.code == saveUnconfirmedCode;
      DashToast.error(context, errorMessage(e, t));
      // The group's create got no answer: Save waits for the re-read, then
      // the group is looked for (review S2).
      if (lostCreate && await _foundCreated(name, effect, knownIds, e)) {
        if (!mounted) return;
        DashToast.success(context, t('shell.saveFoundSaved'));
        setState(() => _busy = false);
        return _save();
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  /// After a group create with no answer: once the re-read has landed, a
  /// group of this name and effect that was not there before this attempt
  /// is the one this save made; a retry patches it, and true. Not there,
  /// Save is free again; when the re-read could not reach the server, the
  /// next Save is asked once (the transport's hold).
  Future<bool> _foundCreated(
    String name,
    String effect,
    Set<String> knownIds,
    ApiException e,
  ) async {
    final saves = ref.read(unconfirmedSavesProvider);
    final api = ref.read(apiProvider).menu;
    if (!await saves.settled) return false;
    final List<GroupOut> groups;
    try {
      groups = await api.listGroups(orgId: widget.orgId, includeInactive: true);
    } on Object {
      return false;
    }
    saves.forget(saveSignatureOf(e));
    final found = groups
        .where(
          (g) =>
              g.name == name && g.effect == effect && !knownIds.contains(g.id),
        )
        .firstOrNull;
    if (found == null) return false;
    _progress.group = found;
    return true;
  }

  static Map<String, Object?> _map(Object? json) =>
      json is Map ? json.cast<String, Object?>() : const {};

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final opened = widget.group;
    // The group as listed now (the page's read, already in the cache): a
    // background refresh re-seeds the form until the person edits it.
    final group = opened == null
        ? null
        : ref
                  .watch(
                    modifierGroupsProvider((
                      orgId: widget.orgId,
                      includeInactive: true,
                    )),
                  )
                  .value
                  ?.where((g) => g.id == opened.id)
                  .firstOrNull ??
              opened;
    final catalogQ = ref.watch(ingredientCatalogProvider(widget.orgId));
    ref.watch(modifierGroupsProvider(_groupsKey));
    final categoriesQ = ref.watch(ingredientCategoriesProvider(widget.orgId));
    final sizeLabels = group == null
        ? const <String>[]
        : ref.watch(groupSizeLabelsProvider(group.id));
    final liveUsedOn = group == null
        ? null
        : ref.watch(groupUsageProvider(group.id)).value?.length;

    if (_draft == null || (!_touched && !identical(group, _base))) {
      final categories = categoriesQ.hasValue
          ? categoriesQ.requireValue
          : (categoriesQ.failedFirst ? const <IngredientCategory>[] : null);
      final seeded = seedGroupDraft(group, categories);
      if (seeded != null) {
        _draft = seeded;
        _seeded = seedGroupDraft(group, categories);
        _base = group;
      }
    }
    final d = _draft;
    // The server knows named stops, the optional dose and the unit's Arabic
    // word: its stored rule says so, else `GET /dose-presets` answered (S1).
    final namedStops = serverNamesStops(
      _base?.amount,
      presetsRead: ref.watch(dosePresetsProvider).hasValue,
    );

    return DashSurface(
      title: group == null
          ? t('menu.groups.editor.newTitle')
          : t('menu.groups.editor.editTitle'),
      description: t('menu.groups.editor.desc'),
      body: d == null
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: Space.xxl),
              child: Center(child: _Spinner()),
            )
          : _EditorBody(
              draft: d,
              editing: group != null,
              readOnly: widget.readOnly,
              errors: _submitted ? validateGroup(d, _messages(t)) : const {},
              catalog: catalogQ.value ?? const [],
              catalogSettled: !catalogQ.isLoading || catalogQ.hasValue,
              categories: categoriesQ.value ?? const [],
              itemSizeLabels: sizeLabels,
              usedOn:
                  group != null &&
                      (widget.usedOn != null || widget.onManageItems != null)
                  ? liveUsedOn ?? widget.usedOn
                  : null,
              onManageItems: widget.onManageItems,
              // "Manage" opens the usage dialog: its item list.
              onManageIntent: () =>
                  ref.warm(groupOrgItemsProvider(widget.orgId)),
              onEdit: _edit,
              onSubmit: _save,
              onDoseToggle: _toggleDose,
              namedStops: namedStops,
              newDose: _base?.amount == null,
              keyFor: _keyFor,
            ),
      actions: [
        DashButton(
          label: widget.readOnly ? t('common.close') : t('common.cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        if (!widget.readOnly)
          DashButton(
            label: t('common.save'),
            loading: _busy,
            onPressed: d == null ? null : _save,
          ),
      ],
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: IconSize.md,
    child: CircularProgressIndicator(
      strokeWidth: 2,
      color: context.madarColors.textMuted,
    ),
  );
}

/// The form itself: name, what choosing does, the pick rule, the options and
/// the usage line.
class _EditorBody extends ConsumerWidget {
  const _EditorBody({
    required this.draft,
    required this.editing,
    required this.readOnly,
    required this.errors,
    required this.catalog,
    required this.catalogSettled,
    required this.categories,
    required this.itemSizeLabels,
    required this.usedOn,
    required this.onManageItems,
    required this.onManageIntent,
    required this.onEdit,
    required this.onSubmit,
    required this.onDoseToggle,
    required this.namedStops,
    required this.newDose,
    required this.keyFor,
  });

  /// No dose rule is stored for this group yet (the sugar preset is offered).
  final bool newDose;

  /// The dose switch was pressed (the dialog asks before a stored dose goes).
  final ValueChanged<bool> onDoseToggle;

  /// The server knows named stops ([serverNamesStops]).
  final bool namedStops;

  final GroupDraft draft;
  final bool editing;
  final bool readOnly;
  final Map<String, String> errors;
  final List<OrgIngredient> catalog;

  /// The catalog read has answered (or failed): the "no ingredient to swap"
  /// note may show.
  final bool catalogSettled;
  final List<IngredientCategory> categories;
  final List<String> itemSizeLabels;
  final int? usedOn;
  final VoidCallback? onManageItems;
  final VoidCallback onManageIntent;
  final void Function(VoidCallback change) onEdit;
  final VoidCallback onSubmit;
  final GlobalKey Function(String path) keyFor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final d = draft;
    final enabled = !readOnly;
    final swaps = d.effect == GroupEffect.swaps;
    final catalogById = ingredientsById(catalog);
    final swapOptions = [
      for (final o in catalog)
        if (o.isActive && o.categoryId == d.swapCategoryId)
          DashOption<String>(
            value: o.id,
            label: o.name,
            hint: unitWord(t, o.unit),
          ),
    ];

    Widget legend(String text) =>
        Text(text, style: DashType.bodyMedium.copyWith(color: c.textPrimary));

    final nameLabel = t('common.name');
    final name = _Pair(
      first: DashTextField(
        label: nameLabel,
        value: d.name,
        enabled: enabled,
        errorText: errors[GroupField.name],
        onChanged: (v) => onEdit(() => d.name = v),
        onSubmitted: (_) => onSubmit(),
      ),
      second: DashTextField(
        label: t('menu.groups.editor.arabicName'),
        value: d.nameAr,
        enabled: enabled,
        textDirection: TextDirection.rtl,
        onChanged: (v) => onEdit(() => d.nameAr = v),
        onSubmitted: (_) => onSubmit(),
      ),
    );

    final dose = d.amount.on;
    Widget effectRow(GroupEffect value, String label, {Widget? inline}) {
      final on = d.effect == value;
      // A dose deducts its option's recipe: while it is one, the group adds
      // ingredients.
      final enabled = !readOnly && (!dose || value == GroupEffect.adds);
      return DashPressable(
        onTap: enabled ? () => onEdit(() => d.effect = value) : null,
        enabled: enabled,
        isButton: false,
        selected: on,
        checked: on,
        semanticLabel: label,
        excludeChildSemantics: inline == null,
        pressScale: false,
        builder: (context, s) => Container(
          constraints: const BoxConstraints(minHeight: DashMetrics.target),
          padding: const EdgeInsetsDirectional.symmetric(
            horizontal: Space.md,
            vertical: Space.sm,
          ),
          decoration: BoxDecoration(
            color: on ? c.accentBg : null,
            borderRadius: BorderRadius.circular(Radii.sm),
            border: Border.all(color: on ? c.accent : c.hairline),
          ),
          child: Row(
            spacing: Space.sm,
            children: [
              DashRadioDot(selected: on, enabled: enabled, focused: s.focused),
              Expanded(
                child:
                    inline ??
                    Text(
                      label,
                      style: DashType.body.copyWith(color: c.textPrimary),
                    ),
              ),
            ],
          ),
        ),
      );
    }

    final swapCategoryError = errors[GroupField.swapCategory];
    final effect = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        legend(t('menu.groups.editor.effectLabel')),
        effectRow(GroupEffect.none, t('menu.groups.effect.none')),
        effectRow(GroupEffect.adds, t('menu.groups.effect.adds')),
        effectRow(
          GroupEffect.swaps,
          '${t('menu.groups.effect.swapsPrefix')} '
          '${t('menu.groups.effect.swapsSuffix')}',
          inline: Wrap(
            spacing: Space.sm,
            runSpacing: Space.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                t('menu.groups.effect.swapsPrefix'),
                style: DashType.body.copyWith(color: c.textPrimary),
              ),
              SizedBox(
                width: _Metrics.categoryPicker,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DashSelect<String>(
                      options: [
                        for (final cat in categories)
                          DashOption(value: cat.id, label: cat.name),
                      ],
                      value: d.swapCategoryId.isEmpty ? null : d.swapCategoryId,
                      enabled: enabled && !dose,
                      searchable: true,
                      invalid: swapCategoryError != null,
                      placeholder: t('menu.groups.editor.swapCategoryPh'),
                      semanticLabel: t('menu.groups.editor.swapCategoryPh'),
                      searchPlaceholder: t('common.search'),
                      emptyText: t('common.noResults'),
                      onChanged: (id) => onEdit(() {
                        d
                          ..swapCategoryId = id
                          ..effect = GroupEffect.swaps;
                      }),
                    ),
                    if (swapCategoryError != null)
                      _FieldError(swapCategoryError),
                  ],
                ),
              ),
              Text(
                t('menu.groups.effect.swapsSuffix'),
                style: DashType.body.copyWith(color: c.textPrimary),
              ),
            ],
          ),
        ),
        if (d.effect == GroupEffect.none && editing)
          _Note(t('menu.groups.editor.noneClears')),
      ],
    );

    final upToError = errors[GroupField.upTo];
    final pick = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.sm,
      children: [
        legend(t('menu.groups.editor.pickLabel')),
        if (swaps)
          _Info(t('menu.groups.editor.swapExactlyOne'), small: false)
        else
          Wrap(
            spacing: Space.md,
            runSpacing: Space.sm,
            crossAxisAlignment: WrapCrossAlignment.start,
            children: [
              DashSegmentedControl<PickKind>(
                options: [
                  DashOption(
                    value: PickKind.exactlyOne,
                    label: t('menu.groups.pick.exactlyOne'),
                  ),
                  DashOption(
                    value: PickKind.upTo,
                    label: t('menu.groups.pick.upTo'),
                  ),
                  DashOption(
                    value: PickKind.any,
                    label: t('menu.groups.pick.any'),
                  ),
                ],
                value: d.pick,
                enabled: enabled,
                semanticLabel: t('menu.groups.editor.pickLabel'),
                onChanged: (v) => onEdit(() => d.pick = v),
              ),
              if (d.pick == PickKind.upTo)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: Space.sm,
                  children: [
                    SizedBox(
                      width: _Metrics.upTo,
                      child: DashTextInput(
                        value: d.upTo,
                        enabled: enabled,
                        mono: true,
                        invalid: upToError != null,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          dashLatinDigits,
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        semanticLabel: t('menu.groups.editor.upToCount'),
                        onChanged: (v) => onEdit(() => d.upTo = v),
                        onSubmitted: (_) => onSubmit(),
                      ),
                    ),
                    if (upToError != null) _FieldError(upToError),
                  ],
                ),
            ],
          ),
      ],
    );

    final options = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        legend(t('menu.groups.editor.optionsLabel')),
        _Info(switch (d.effect) {
          GroupEffect.swaps => t('menu.groups.editor.swapHelp'),
          GroupEffect.adds => t('menu.groups.editor.addsHelp'),
          GroupEffect.none => t('menu.groups.editor.noneHelp'),
        }),
        if (swaps && swapOptions.isEmpty && catalogSettled)
          Text(
            d.swapCategoryId.isNotEmpty
                ? t('menu.groups.editor.noSwapIngredients')
                : t('menu.groups.editor.swapPickCategory'),
            style: DashType.small.copyWith(color: c.danger),
          ),
        for (final (i, o) in d.options.indexed)
          KeyedSubtree(
            key: keyFor('options.$i'),
            child: _OptionCard(
              key: o.key,
              keyFor: keyFor,
              index: i,
              draft: d,
              option: o,
              enabled: enabled,
              errors: errors,
              catalogById: catalogById,
              ingredientOptions: ingredientOptions(catalog, t),
              swapOptions: swapOptions,
              itemSizeLabels: itemSizeLabels,
              onEdit: onEdit,
              onSubmit: onSubmit,
            ),
          ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: DashButton(
            label: t('menu.groups.editor.addOption'),
            icon: 'plus',
            variant: DashButtonVariant.outline,
            size: DashButtonSize.compact,
            onPressed: enabled
                ? () =>
                      onEdit(() => d.options.add(OptionDraft(key: UniqueKey())))
                : null,
          ),
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xl,
      children: [
        KeyedSubtree(key: keyFor(GroupField.name), child: name),
        // Off: the group is hidden on the till and the menu.
        Column(
          key: const ValueKey('group-active'),
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.xs,
          children: [
            _LabelledSwitch(
              label: t(
                'menu.groups.editor.activeLabel',
                defaultValue: 'Active',
              ),
              value: d.isActive,
              enabled: enabled,
              onChanged: (v) => onEdit(() => d.isActive = v),
            ),
            _SmallLabel(
              t(
                'menu.groups.editor.activeHelp',
                defaultValue:
                    'Off: the group stops being offered. It stays in this '
                    'list so you can turn it back on.',
              ),
            ),
          ],
        ),
        KeyedSubtree(key: keyFor(GroupField.swapCategory), child: effect),
        KeyedSubtree(
          key: keyFor(DoseField.on),
          child: _DoseSection(
            draft: d,
            enabled: enabled,
            errors: errors,
            onEdit: onEdit,
            onToggle: onDoseToggle,
            onSubmit: onSubmit,
            namedStops: namedStops,
            newDose: newDose,
          ),
        ),
        // "Customer must pick" is not asked of a dose: how many may be picked
        // means nothing for an amount, and the till shows a dial. The stored
        // rule is left as it was, so switching the dose off brings the
        // question back with its old answer.
        if (!dose) KeyedSubtree(key: keyFor(GroupField.upTo), child: pick),
        options,
        if (usedOn != null)
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: c.hairline)),
            ),
            child: Padding(
              padding: const EdgeInsets.only(top: Space.md),
              child: Wrap(
                spacing: Space.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    t('menu.groups.usedOn', count: usedOn),
                    style: DashType.body.copyWith(color: c.textPrimary),
                  ),
                  if (onManageItems != null)
                    DashButton(
                      label: t('menu.groups.manage'),
                      variant: DashButtonVariant.link,
                      size: DashButtonSize.compact,
                      onPressed: onManageItems,
                      onIntent: onManageIntent,
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// The dose rule's validation words, translated.
DoseMessages doseMessages(Translator t) => DoseMessages(
  required: t('menu.dose.errors.required'),
  whole: t('menu.dose.errors.whole'),
  oneDecimal: t('menu.dose.errors.oneDecimal'),
  minAtLeastZero: t('menu.dose.errors.minAtLeastZero'),
  maxAtLeastMin: t('menu.dose.errors.maxAtLeastMin'),
  maxTooLarge: t('menu.dose.errors.maxTooLarge'),
  stepAboveZero: t('menu.dose.errors.stepAboveZero'),
  defaultInRange: t('menu.dose.errors.defaultInRange'),
  unitTooLong: t('menu.dose.errors.unitTooLong'),
  swaps: t('menu.dose.swapsReason'),
);

/// "Sold as an amount": the group's one option is sold in an amount the
/// teller dials (a coffee dose in grams) instead of being ticked. The fields
/// are the rule the till dials inside; what ONE unit deducts is the option's
/// own recipe, edited below with every other option's.
class _DoseSection extends ConsumerWidget {
  const _DoseSection({
    required this.draft,
    required this.enabled,
    required this.errors,
    required this.onEdit,
    required this.onToggle,
    required this.onSubmit,
    required this.namedStops,
    required this.newDose,
  });

  /// No dose rule is stored for this group yet.
  final bool newDose;

  final GroupDraft draft;
  final bool enabled;
  final Map<String, String> errors;
  final void Function(VoidCallback change) onEdit;
  final ValueChanged<bool> onToggle;
  final VoidCallback onSubmit;

  /// The server knows named stops, the optional dose and the unit's Arabic
  /// word ([serverNamesStops]). Without them (a server from before them)
  /// their controls and the sugar preset are not offered: that server would
  /// drop what they set and answer "saved".
  final bool namedStops;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final a = draft.amount;
    final swaps = draft.effect == GroupEffect.swaps;
    final live = [
      for (final o in draft.options)
        if (o.isActive) o,
    ];
    final optionState = doseOptionState(draft.options.map((o) => o.isActive));
    // The standard sugar levels, once read (no button while it loads or
    // when the read fails).
    final sugar = ref
        .watch(dosePresetsProvider)
        .value
        ?.where((p) => p.key == 'sugar')
        .firstOrNull;

    Widget number(
      String field,
      String label,
      String value,
      ValueChanged<String> set,
    ) {
      final error = errors[field];
      return SizedBox(
        width: _Metrics.amount,
        child: DashTextField(
          label: label,
          value: value,
          enabled: enabled,
          mono: true,
          errorText: error,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          // One place is always typeable: a 0.5 in a whole-number dose is
          // refused in words, never rounded away.
          inputFormatters: [
            dashLatinDigits,
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
          ],
          onChanged: (v) => onEdit(() => set(v)),
          onSubmitted: (_) => onSubmit(),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.sm),
        border: Border.all(color: c.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _LabelledSwitch(
              label: t('menu.dose.switch'),
              value: a.on,
              // A swap group is never offered the switch.
              enabled: enabled && (a.on || !swaps),
              onChanged: onToggle,
            ),
          ),
          _Info(swaps ? t('menu.dose.swapsReason') : t('menu.dose.help')),
          if (errors[DoseField.on] case final e?) _FieldError(e),
          if (a.on &&
              namedStops &&
              sugar != null &&
              sugarPresetOffered(
                isNew: newDose,
                unit: a.unit,
                unitAr: a.unitAr,
              ))
            Wrap(
              spacing: Space.md,
              runSpacing: Space.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                DashButton(
                  key: const ValueKey('dose-preset-sugar'),
                  label: t('menu.dose.preset.sugar'),
                  variant: DashButtonVariant.outline,
                  size: DashButtonSize.compact,
                  onPressed: enabled
                      ? () => onEdit(() => applyPreset(a, sugar.rule))
                      : null,
                ),
                _SmallLabel(t('menu.dose.preset.sugarHelp')),
              ],
            ),
          if (a.on) ...[
            Wrap(
              spacing: Space.md,
              runSpacing: Space.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _SmallLabel(t('menu.dose.decimals'), strong: true),
                DashSegmentedControl<int>(
                  options: [
                    DashOption(value: 0, label: t('menu.dose.whole')),
                    DashOption(value: 1, label: t('menu.dose.oneDecimal')),
                  ],
                  value: a.decimals,
                  enabled: enabled,
                  semanticLabel: t('menu.dose.decimals'),
                  onChanged: (v) => onEdit(() => a.decimals = v),
                ),
              ],
            ),
            Wrap(
              spacing: Space.md,
              runSpacing: Space.md,
              crossAxisAlignment: WrapCrossAlignment.start,
              children: [
                number(
                  DoseField.min,
                  t('menu.dose.min'),
                  a.min,
                  (v) => a.min = v,
                ),
                number(
                  DoseField.max,
                  t('menu.dose.max'),
                  a.max,
                  (v) => a.max = v,
                ),
                number(
                  DoseField.step,
                  t('menu.dose.step'),
                  a.step,
                  (v) => a.step = v,
                ),
                number(
                  DoseField.start,
                  t('menu.dose.default'),
                  a.start,
                  (v) => a.start = v,
                ),
                SizedBox(
                  width: _Metrics.amount,
                  child: DashTextField(
                    label: t('menu.dose.unit'),
                    value: a.unit,
                    enabled: enabled,
                    placeholder: t('menu.dose.unitPh'),
                    errorText: errors[DoseField.unit],
                    onChanged: (v) => onEdit(() => a.unit = v),
                    onSubmitted: (_) => onSubmit(),
                  ),
                ),
                // Optional: Arabic lines read it in place of the unit word;
                // empty = the unit word in every language.
                if (namedStops)
                  SizedBox(
                    width: _Metrics.amount,
                    child: DashTextField(
                      key: const ValueKey('dose-unit-ar'),
                      label: t('menu.dose.unitAr'),
                      value: a.unitAr,
                      enabled: enabled,
                      placeholder: t('menu.dose.unitArPh'),
                      textDirection: TextDirection.rtl,
                      errorText: errors[DoseField.unitAr],
                      onChanged: (v) => onEdit(() => a.unitAr = v),
                      onSubmitted: (_) => onSubmit(),
                    ),
                  ),
              ],
            ),
            if (namedStops) _Info(t('menu.dose.unitArHelp')),
            // Optional: untouched sells none (the start is only where the
            // dial opens). An older till rings the start on an untouched
            // dial, so 0 is suggested, never forced.
            if (namedStops) ...[
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Space.xs,
                children: [
                  _LabelledSwitch(
                    label: t('menu.dose.optional'),
                    value: a.optional,
                    enabled: enabled,
                    onChanged: (v) => onEdit(() => a.optional = v),
                  ),
                  _Info(t('menu.dose.optionalHelp')),
                  if (optionalOpensAboveZero(a))
                    _Warn(t('menu.dose.optionalStartZero')),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.sm,
                children: [
                  _SmallLabel(t('menu.dose.stops.title'), strong: true),
                  _Info(t('menu.dose.stops.help')),
                  DoseStopsEditor(
                    stops: a.stops,
                    errors: errors,
                    enabled: enabled,
                    unit: unitIn(a.unit, a.unitAr, t.lang),
                    keyPrefix: 'dose-stops-org',
                    onChanged: (next) => onEdit(() => a.stops = next),
                    onSubmit: onSubmit,
                  ),
                ],
              ),
            ],
            if (optionState == DoseOptions.none)
              _Warn(t('menu.dose.noOption'))
            else if (optionState == DoseOptions.many)
              _Warn(
                t('menu.dose.manyOptions', args: {'name': live.first.name}),
              ),
          ],
        ],
      ),
    );
  }
}

/// A line of warning under the dose rule.
class _Warn extends StatelessWidget {
  const _Warn(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: DashType.small.copyWith(color: context.madarColors.warning),
  );
}

/// One option: name, Arabic name, price, Active, Default, remove; then what
/// it pours (swaps) or deducts (adds).
class _OptionCard extends ConsumerWidget {
  const _OptionCard({
    required this.keyFor,
    required this.index,
    required this.draft,
    required this.option,
    required this.enabled,
    required this.errors,
    required this.catalogById,
    required this.ingredientOptions,
    required this.swapOptions,
    required this.itemSizeLabels,
    required this.onEdit,
    required this.onSubmit,
    super.key,
  });

  final GlobalKey Function(String path) keyFor;
  final int index;
  final GroupDraft draft;
  final OptionDraft option;
  final bool enabled;
  final Map<String, String> errors;
  final Map<String, OrgIngredient> catalogById;
  final List<DashOption<String>> ingredientOptions;
  final List<DashOption<String>> swapOptions;
  final List<String> itemSizeLabels;
  final void Function(VoidCallback change) onEdit;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final o = option;
    final i = index;

    final nameField = DashTextField(
      label: t('common.name'),
      value: o.name,
      placeholder: t('menu.groups.editor.optionNamePh'),
      enabled: enabled,
      errorText: errors[GroupField.optionName(i)],
      onChanged: (v) => onEdit(() => o.name = v),
      onSubmitted: (_) => onSubmit(),
    );
    final arField = DashTextField(
      label: t('menu.groups.editor.arabicName'),
      value: o.nameAr,
      enabled: enabled,
      textDirection: TextDirection.rtl,
      onChanged: (v) => onEdit(() => o.nameAr = v),
      onSubmitted: (_) => onSubmit(),
    );
    final priceField = DashTextField(
      label: t('menu.groups.editor.priceAdds'),
      value: o.price,
      enabled: enabled,
      mono: true,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [_decimalInput(2)],
      errorText: errors[GroupField.optionPrice(i)],
      onChanged: (v) => onEdit(() => o.price = v),
      onSubmitted: (_) => onSubmit(),
    );
    final active = _LabelledSwitch(
      label: t('common.active'),
      value: o.isActive,
      enabled: enabled,
      onChanged: (v) => onEdit(() => o.isActive = v),
    );
    final isDefault = _LabelledSwitch(
      label: t('menu.groups.editor.isDefault'),
      value: o.isDefault,
      enabled: enabled,
      onChanged: (v) => onEdit(() => draft.setDefault(i, v)),
    );
    final remove = DashIconButton(
      icon: 'trash-2',
      color: c.danger,
      semanticLabel: t('menu.groups.editor.removeOption'),
      onPressed: enabled ? () => onEdit(() => draft.options.removeAt(i)) : null,
    );

    final head = LayoutBuilder(
      builder: (context, box) => box.maxWidth >= _Metrics.optionOneLine
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: Space.sm,
              children: [
                Expanded(child: nameField),
                Expanded(child: arField),
                SizedBox(width: _Metrics.price, child: priceField),
                active,
                isDefault,
                remove,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.sm,
              children: [
                nameField,
                arField,
                priceField,
                Row(
                  spacing: Space.md,
                  children: [active, isDefault, const Spacer(), remove],
                ),
              ],
            ),
    );

    Widget? detail;
    switch (draft.effect) {
      case GroupEffect.swaps:
        final err = errors[GroupField.optionSwap(i)];
        detail = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.xs,
          children: [
            _SmallLabel(t('menu.groups.editor.usesIngredient')),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _Metrics.swapPicker),
              child: DashSelect<String>(
                options: swapOptions,
                value: o.swapIngredientId.isEmpty ? null : o.swapIngredientId,
                enabled: enabled,
                searchable: true,
                invalid: err != null,
                semanticLabel: t('menu.groups.editor.usesIngredient'),
                searchPlaceholder: t('common.search'),
                emptyText: t('common.noResults'),
                onChanged: (id) => onEdit(() => o.swapIngredientId = id),
              ),
            ),
            if (err != null) _FieldError(err),
          ],
        );
      case GroupEffect.adds:
        detail = _AddsBlock(
          keyFor: keyFor,
          index: i,
          option: o,
          enabled: enabled,
          errors: errors,
          catalogById: catalogById,
          ingredientOptions: ingredientOptions,
          itemSizeLabels: itemSizeLabels,
          cost: optionLinesCost(o.lines, (id) {
            final ing = catalogById[id];
            return ing == null
                ? null
                : (costPerUnit: ing.costPerUnit, unit: ing.unit);
          }),
          fmt: fmt,
          onEdit: onEdit,
          onSubmit: onSubmit,
        );
      case GroupEffect.none:
        detail = null;
    }

    // "Takes out": only for an organisation with stock (a catalog), and not
    // on a swap (it pours one ingredient instead).
    final takesOut =
        draft.effect == GroupEffect.swaps || ingredientOptions.isEmpty
        ? null
        : Column(
            key: ValueKey('takes-out-$i'),
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.xs,
            children: [
              _SmallLabel(t('menu.groups.editor.takesOut')),
              ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: _Metrics.swapPicker,
                ),
                child: DashSelect<String>(
                  options: [
                    DashOption<String>(
                      value: _takesNothing,
                      label: t(
                        'menu.groups.editor.takesNothing',
                        defaultValue: 'Nothing',
                      ),
                    ),
                    ...ingredientOptions,
                  ],
                  value: o.removesIngredientId.isEmpty
                      ? _takesNothing
                      : o.removesIngredientId,
                  enabled: enabled,
                  searchable: true,
                  semanticLabel: t('menu.groups.editor.takesOut'),
                  searchPlaceholder: t('common.search'),
                  emptyText: t('common.noResults'),
                  onChanged: (id) => onEdit(
                    () => o.removesIngredientId = id == _takesNothing ? '' : id,
                  ),
                ),
              ),
              _SmallLabel(t('menu.groups.editor.takesOutHelp')),
            ],
          );

    return Container(
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        border: Border.all(color: c.hairline),
        borderRadius: BorderRadius.circular(Radii.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [head, ?detail, ?takesOut],
      ),
    );
  }
}

/// An "Adds ingredients" option's deductions: the per-size switch, then the
/// plain line list or the per-size grid.
class _AddsBlock extends ConsumerWidget {
  const _AddsBlock({
    required this.keyFor,
    required this.index,
    required this.option,
    required this.enabled,
    required this.errors,
    required this.catalogById,
    required this.ingredientOptions,
    required this.itemSizeLabels,
    required this.cost,
    required this.fmt,
    required this.onEdit,
    required this.onSubmit,
  });

  final GlobalKey Function(String path) keyFor;
  final int index;
  final OptionDraft option;
  final bool enabled;
  final Map<String, String> errors;
  final Map<String, OrgIngredient> catalogById;
  final List<DashOption<String>> ingredientOptions;
  final List<String> itemSizeLabels;
  final double? cost;
  final DashFormat fmt;
  final void Function(VoidCallback change) onEdit;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final o = option;
    final i = index;
    final allLabel = t('modeling.grid.allSizes');

    final Widget body;
    if (o.perSize) {
      final blocks = o.currentBlocks(itemSizeLabels, allLabel);
      final gridError = errors[GroupField.optionGrid(i)];
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          LabelGridEditor(
            blocks: blocks,
            enabled: enabled,
            catalogById: catalogById,
            ingredientOptions: ingredientOptions,
            onChanged: (next) => onEdit(() => o.setBlocks(next)),
            onAddColumn: (label) =>
                onEdit(() => o.setBlocks(addLabelColumn(blocks, label))),
            removableKeys: {
              for (final b in blocks)
                if (b.key != allSizes) b.key,
            },
            onRemoveColumn: (key) =>
                onEdit(() => o.setBlocks(removeLabelColumn(blocks, key))),
            onSubmit: onSubmit,
          ),
          if (gridError != null) _FieldError(gridError),
          Text(
            t('modeling.options.perSizeHint'),
            style: DashType.small.copyWith(color: c.textMuted),
          ),
        ],
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          for (final (j, l) in o.lines.indexed)
            KeyedSubtree(
              key: keyFor('options.$i.lines.$j'),
              child: _LineRow(
                key: ObjectKey(l),
                line: l,
                enabled: enabled,
                ingredientError: errors[GroupField.lineIngredient(i, j)],
                quantityError: errors[GroupField.lineQuantity(i, j)],
                ingredientOptions: ingredientOptions,
                onIngredient: (id) => onEdit(() {
                  o.lines[j] = OptionLineDraft(
                    ingredientId: id,
                    quantity: l.quantity,
                    unit: catalogById[id]?.unit ?? l.unit,
                    sizeLabel: l.sizeLabel,
                  );
                }),
                onQuantity: (v) =>
                    onEdit(() => o.lines[j] = o.lines[j].copyWith(quantity: v)),
                onRemove: () => onEdit(() => o.lines.removeAt(j)),
                onSubmit: onSubmit,
              ),
            ),
          Wrap(
            spacing: Space.md,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              DashButton(
                label: t('menu.groups.editor.addLine'),
                icon: 'plus',
                variant: DashButtonVariant.ghost,
                size: DashButtonSize.compact,
                onPressed: enabled
                    ? () => onEdit(
                        () => o.lines.add(
                          const OptionLineDraft(
                            ingredientId: '',
                            quantity: '',
                            unit: 'g',
                          ),
                        ),
                      )
                    : null,
              ),
              if (cost != null)
                Text(
                  '${t('menu.groups.editor.cost')} ${fmt.fmtMoney(cost)}',
                  style: DashType.small.copyWith(color: c.textMuted),
                ),
            ],
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        _SmallLabel(t('menu.groups.editor.deducts'), strong: true),
        _LabelledSwitch(
          label: t('modeling.options.perSize'),
          value: o.perSize,
          enabled: enabled,
          onChanged: (on) =>
              onEdit(() => o.togglePerSize(on, itemSizeLabels, allLabel)),
        ),
        body,
      ],
    );
  }
}

/// One deducted line: the ingredient, the amount and its unit, remove.
class _LineRow extends ConsumerWidget {
  const _LineRow({
    required this.line,
    required this.enabled,
    required this.ingredientError,
    required this.quantityError,
    required this.ingredientOptions,
    required this.onIngredient,
    required this.onQuantity,
    required this.onRemove,
    required this.onSubmit,
    super.key,
  });

  final OptionLineDraft line;
  final bool enabled;
  final String? ingredientError;
  final String? quantityError;
  final List<DashOption<String>> ingredientOptions;
  final ValueChanged<String> onIngredient;
  final ValueChanged<String> onQuantity;
  final VoidCallback onRemove;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final picker = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        DashSelect<String>(
          options: ingredientOptions,
          value: line.ingredientId.isEmpty ? null : line.ingredientId,
          enabled: enabled,
          searchable: true,
          invalid: ingredientError != null,
          semanticLabel: t('recipes.ingredient'),
          searchPlaceholder: t('common.search'),
          emptyText: t('common.noResults'),
          onChanged: onIngredient,
        ),
        if (ingredientError != null) _FieldError(ingredientError!),
      ],
    );
    final rest = [
      SizedBox(
        width: _Metrics.amount,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            DashTextInput(
              value: line.quantity,
              enabled: enabled,
              mono: true,
              invalid: quantityError != null,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: [_decimalInput(null)],
              semanticLabel: t('menu.groups.editor.amount'),
              onChanged: onQuantity,
              onSubmitted: (_) => onSubmit(),
            ),
            if (quantityError != null) _FieldError(quantityError!),
          ],
        ),
      ),
      SizedBox(
        width: _Metrics.unit,
        height: DashMetrics.control,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            unitWord(t, line.unit),
            style: DashType.small.copyWith(color: c.textMuted),
          ),
        ),
      ),
      DashIconButton(
        icon: 'trash-2',
        semanticLabel: t('menu.groups.editor.removeLine'),
        onPressed: enabled ? onRemove : null,
      ),
    ];
    // The web's `flex-wrap` with a `min-w-48` picker: below that the amount
    // goes under the picker.
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth >= _Metrics.lineOneLine
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.sm,
              children: [
                Expanded(child: picker),
                ...rest,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.sm,
              children: [
                picker,
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: Space.sm,
                  children: rest,
                ),
              ],
            ),
    );
  }
}

/// Keeps digits and one dot (a comma reads as a dot), at most [decimals]
/// after it: what the web's `type=number` inputs let through (no minus).
TextInputFormatter _decimalInput(int? decimals) =>
    TextInputFormatter.withFunction((old, next) {
      final clean = cleanDecimal(next.text);
      final dot = clean.indexOf('.');
      if (decimals != null && dot != -1 && clean.length - dot - 1 > decimals) {
        return old;
      }
      return clean == next.text
          ? next
          : TextEditingValue(
              text: clean,
              selection: TextSelection.collapsed(offset: clean.length),
            );
    });

/// The two name inputs, side by side once there is room (the web's
/// `BilingualField`).
class _Pair extends StatelessWidget {
  const _Pair({required this.first, required this.second});

  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => box.maxWidth >= _Metrics.pairSideBySide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Expanded(child: first),
              Expanded(child: second),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.md,
            children: [first, second],
          ),
  );
}

/// The switch, then its words (a tap on the words toggles it too).
class _LabelledSwitch extends StatelessWidget {
  const _LabelledSwitch({
    required this.label,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      DashSwitch(
        value: value,
        enabled: enabled,
        semanticLabel: label,
        onChanged: onChanged,
      ),
      GestureDetector(
        onTap: enabled ? () => onChanged(!value) : null,
        child: ExcludeSemantics(
          child: Text(
            label,
            style: DashType.small.copyWith(
              color: context.madarColors.textSecondary,
            ),
          ),
        ),
      ),
    ],
  );
}

class _SmallLabel extends StatelessWidget {
  const _SmallLabel(this.text, {this.strong = false});

  final String text;
  final bool strong;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: (strong ? DashType.smallMedium : DashType.small).copyWith(
      color: context.madarColors.textSecondary,
    ),
  );
}

/// An info glyph and a muted line.
class _Info extends StatelessWidget {
  const _Info(this.text, {this.small = true});

  final String text;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.sm,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: DashMetrics.hair),
          child: DashIcon('info', size: IconSize.sm, color: c.textMuted),
        ),
        Expanded(
          child: Text(
            text,
            style: (small ? DashType.small : DashType.body).copyWith(
              color: c.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: DashType.small.copyWith(color: context.madarColors.textSecondary),
  );
}

class _FieldError extends StatelessWidget {
  const _FieldError(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Space.xs),
    child: Text(
      text,
      style: DashType.small.copyWith(color: context.madarColors.danger),
    ),
  );
}

/// The web's fixed widths: `w-48` category picker, `w-20` count, `7rem`
/// price, `sm:w-72` swap picker, `w-24` amount, `w-8` unit; the `sm:` grid
/// of an option row and the `sm:` side-by-side names.
abstract final class _Metrics {
  static const double categoryPicker = Space.xxl * 6;
  static const double upTo = Space.xxl * 2.5;
  static const double price = Space.xxl * 3.5;
  static const double swapPicker = Space.xxl * 9;
  static const double amount = Space.xxl * 3;
  static const double unit = Space.xl + Space.sm;
  static const double optionOneLine = Space.xxl * 17;
  static const double lineOneLine = Space.xxl * 12;
  static const double pairSideBySide = Space.xxl * 14;
}

/// The "Takes out" picker's "nothing" row (a select needs a value).
const String _takesNothing = '__nothing__';

/// [recipeSig] of no lines.
final String _noRecipe = recipeSig(const <OptionWireLine>[]);

/// One option as the server holds it, for comparing what a save wants with
/// what is there.
class _OptionState {
  const _OptionState({
    required this.name,
    required this.nameAr,
    required this.price,
    required this.isActive,
    required this.isDefault,
    required this.sort,
    required this.replaces,
    required this.removes,
    required this.recipe,
  });

  final String name;
  final String nameAr;
  final int price;
  final bool isActive;
  final bool isDefault;
  final int sort;
  final String? replaces;
  final String? removes;

  /// [recipeSig] of its recipe lines.
  final String recipe;

  bool sameFields(_OptionState o) =>
      name == o.name &&
      nameAr == o.nameAr &&
      price == o.price &&
      isActive == o.isActive &&
      isDefault == o.isDefault &&
      sort == o.sort &&
      replaces == o.replaces &&
      removes == o.removes;

  _OptionState copyWith({int? sort, bool? isDefault, String? recipe}) =>
      _OptionState(
        name: name,
        nameAr: nameAr,
        price: price,
        isActive: isActive,
        isDefault: isDefault ?? this.isDefault,
        sort: sort ?? this.sort,
        replaces: replaces,
        removes: removes,
        recipe: recipe ?? this.recipe,
      );
}

/// One opening's record of what its save already WROTE: the group it
/// created, each option it created or changed (as written), the options it
/// deleted and the dose rule it stored or cleared. A retry after a partial
/// failure resumes from it and is measured against it, not against the
/// group as it was opened, so what the manager undid in between is undone
/// on the server too (the web's `saveProgress`, WEB-19 / FDASH-W2-4).
class _SaveProgress {
  GroupOut? group;
  final Set<String> deleted = {};
  final Map<String, _OptionState> written = {};

  /// Whether an attempt stored or cleared the rule; [dose] is what it left.
  bool doseWritten = false;
  GroupAmount? dose;
}
