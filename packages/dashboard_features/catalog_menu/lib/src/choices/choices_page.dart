/// `/menu/groups` Choices & add-ons (the web's
/// `features/menu/choices/choices-page.tsx`): every choice the business has
/// (milk, beans, extras, sugar…) in the order the till asks for them, each
/// with its add-ons under it, their prices and their switches, and the only
/// place an add-on is made or changed. The search looks at add-on names too.
///
/// `?edit=<id>|new` opens the editor, so an item's page can link to it.
/// `menu.items.edit` changes things; without it the same editor opens to look.
library;

import 'dart:async';

import 'package:collection/collection.dart';
import 'package:dashboard_api/dashboard_api.dart'
    show GroupOptionOut, GroupOut, PatchGroupRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../dose/dose_badge.dart';
import '../shared/menu_no_org.dart';
import '../shared/menu_providers.dart';
import '../shared/menu_queries.dart';
import '../shared/menu_text.dart';
import '../shared/sortable.dart';
import 'choice_draft.dart' show DraftStep;
import 'choice_editor_dialog.dart';
import 'choice_wire.dart' show ChoiceSummaryRow;
import 'choices_list.dart';
import 'choices_providers.dart' show choicesListProvider;

/// The Choices page's address.
const String choicesPath = '/menu/groups';

class ChoicesPage extends ConsumerStatefulWidget {
  const ChoicesPage({this.edit, this.q, super.key});

  /// `?edit=<id>|new`: the editor to open.
  final String? edit;

  /// `?q=`: the search to open on.
  final String? q;

  @override
  ConsumerState<ChoicesPage> createState() => _ChoicesPageState();
}

class _ChoicesPageState extends ConsumerState<ChoicesPage>
    with DashRememberedState {
  String _q = '';

  /// The order shown while a move saves (and until the list is read again).
  List<GroupOut>? _order;
  bool _saving = false;

  /// The `?edit` value whose editor is up, and the one whose editor just
  /// closed (its removal is on its way).
  String? _openFor;
  String? _closedFor;

  /// How the next editor opens.
  DraftStep? _startOn;
  bool _addOption = false;

  @override
  String get memoryKey => 'menu.choices';

  @override
  Map<String, Object?> get rememberedValues => {'q': _q};

  @override
  void restoreRemembered(DashMemo m) => _q = widget.q ?? m.getOr('q', '');

  GroupsQuery _key(String orgId) => (orgId: orgId, includeInactive: true);

  // ── the editor ────────────────────────────────────────────────────────

  void _setEdit(String? edit) {
    final current = GoRouterState.of(context).uri;
    final q = {...current.queryParameters}..remove('edit');
    if (edit != null) q['edit'] = edit;
    context.go(
      Uri(path: current.path, queryParameters: q.isEmpty ? null : q).toString(),
    );
  }

  void _open(String id, {DraftStep? startOn, bool addOption = false}) {
    _startOn = startOn;
    _addOption = addOption;
    _setEdit(id);
  }

  void _syncEditor(List<GroupOut>? choices, bool canEdit) {
    final edit = widget.edit;
    if (edit != _closedFor) _closedFor = null;
    if (_openFor != null || edit == null || edit == _closedFor) return;
    final isNew = edit == 'new';
    if (isNew ? !canEdit : !(choices?.any((g) => g.id == edit) ?? false)) {
      return;
    }
    _openFor = edit;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await showChoiceEditorDialog(
        context,
        choiceId: isNew ? null : edit,
        startOn: _startOn,
        addOption: _addOption,
        readOnly: !canEdit,
      );
      if (!mounted) return;
      _openFor = null;
      _closedFor = edit;
      _startOn = null;
      _addOption = false;
      if (GoRouterState.of(context).uri.queryParameters['edit'] != null) {
        _setEdit(null);
      }
    });
  }

  /// "New add-on": an add-on belongs to a choice, so which one? Then that
  /// choice's editor opens on a new line.
  Future<void> _newAddon(List<GroupOut> lists) async {
    final picked = lists.isEmpty
        ? ''
        : await DashDialog.show<String>(
            context,
            builder: (_) => NewAddonDialog(choices: lists),
          );
    if (picked == null || !mounted) return;
    if (picked.isEmpty) {
      _open('new');
    } else {
      _open(picked, startOn: DraftStep.options, addOption: true);
    }
  }

  // ── writes ────────────────────────────────────────────────────────────

  /// Persists the new order: `sort` on every choice whose position moved.
  Future<void> _move(
    String orgId,
    List<GroupOut> from,
    int index,
    int to,
  ) async {
    if (to < 0 || to >= from.length || to == index) return;
    final next = [...from];
    next.insert(to, next.removeAt(index));
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).menu;
    final invalidate = ref.menuInvalidate;
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _order = next;
      _saving = true;
    });
    Object? failure;
    try {
      for (final (i, g) in next.indexed) {
        if (g.sort != i) {
          await api.patchGroup(
            gid: g.id,
            body: PatchGroupRequest(sort: i),
          );
        }
      }
    } on Object catch (e) {
      failure = e;
    }
    invalidateChoices(invalidate);
    if (mounted) {
      if (failure == null) {
        DashToast.success(context, t('common.savedChanges'));
      } else {
        setState(() => _order = null);
        DashToast.error(context, errorMessage(failure, t));
      }
    }
    try {
      await container.read(modifierGroupsProvider(_key(orgId)).future);
    } on Object {
      // The list says that by itself.
    }
    if (mounted) {
      setState(() {
        _saving = false;
        _order = null;
      });
    }
  }

  Future<void> _remove(GroupOut g) async {
    final t = ref.read(tProvider);
    final ok = await dashConfirm(
      context,
      title: t('menu.groups.deleteTitle', args: {'name': choiceName(t, g)}),
      text: t('menu.groups.deleteConsequence'),
      verb: t('common.delete'),
      danger: true,
    );
    if (!ok || !mounted) return;
    final invalidate = ref.menuInvalidate;
    try {
      await ref.read(apiProvider).menu.deleteGroup(gid: g.id);
      invalidateChoices(invalidate);
      if (mounted) DashToast.success(context, t('common.savedChanges'));
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  Future<void> _switch(
    String orgId,
    GroupOut g,
    GroupOptionOut o,
    bool on,
  ) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final words = await ref
        .read(addonSwitchesProvider.notifier)
        .toggle(
          choiceId: g.id,
          addonId: o.id,
          on: on,
          reload: () =>
              container.read(modifierGroupsProvider(_key(orgId)).future),
        );
    if (!mounted) return;
    if (words == null) {
      DashToast.success(context, ref.read(tProvider)('common.savedChanges'));
    } else {
      DashToast.error(context, words);
    }
  }

  // ── build ─────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final orgId = ref.watch(orgIdProvider);
    return DashPageScope(
      branch: false,
      dates: false,
      child: orgId == null
          ? DashListPage(
              title: t('menu.groups.title'),
              child: const MenuNoOrgState(),
            )
          : _page(t, orgId),
    );
  }

  Widget _page(Translator t, String orgId) {
    final canEdit = ref.watch(
      authzProvider.select((a) => a.canEverywhere(Cap.menuItemsEdit)),
    );
    final provider = modifierGroupsProvider(_key(orgId));
    final q = ref.watch(provider);
    final all = q.value;
    final choices = all == null ? null : _order ?? listedChoices(all);
    _syncEditor(choices, canEdit);
    // Where each is used; a choice this list leaves out is private to one
    // item.
    final summaries = ref
        .watch(choicesListProvider((orgId: orgId, itemId: null)))
        .value;
    final byId = summaries == null
        ? null
        : {for (final s in summaries) s.id: s};
    final asked = ref.watch(addonSwitchesProvider);
    // The ones that list add-ons: an amount on a dial has none.
    final lists = [
      for (final g in choices ?? const <GroupOut>[])
        if (g.amount == null) g,
    ];
    final searching = _q.trim().isNotEmpty;
    final rows = searchChoices(t, choices ?? const [], _q);

    final Widget body;
    if (q.failedFirst) {
      body = DashErrorState(
        title: t('menu.groups.loadError'),
        message: errorMessage(q.error, t),
        onRetry: () => ref.invalidate(provider),
        retrying: q.isLoading,
      );
    } else if (choices == null) {
      body = Column(
        spacing: Space.sm,
        children: [
          for (var i = 0; i < 4; i++)
            const DashSkeleton(height: _rowSkeleton, radius: Radii.control),
        ],
      );
    } else if (rows.isEmpty) {
      body = DashEmptyState(
        icon: 'layers',
        title: t(searching ? 'menu.groups.noMatch' : 'menu.groups.empty'),
      );
    } else {
      void move(int from, int to) => unawaited(_move(orgId, choices, from, to));
      body = MenuSortableList(
        onMove: move,
        children: [
          for (final (i, r) in rows.indexed)
            _ChoiceRow(
              key: ValueKey('choice-${r.choice.id}'),
              choice: r.choice,
              found: r.found,
              known: byId != null,
              summary: byId?[r.choice.id],
              asked: asked,
              canEdit: canEdit,
              // A search shows some of them, so it cannot say where one goes
              // among all.
              sortable: canEdit && !searching
                  ? MenuSortable(
                      index: i,
                      count: rows.length,
                      busy: _saving,
                      onMove: move,
                    )
                  : null,
              onOpen: (step) => _open(r.choice.id, startOn: step),
              onRemove: () => unawaited(_remove(r.choice)),
              onSwitch: (o, on) => unawaited(_switch(orgId, r.choice, o, on)),
            ),
        ],
      );
    }

    return DashListPage(
      title: t('menu.groups.title'),
      description: t('menu.groups.subtitle'),
      primary: canEdit
          ? Wrap(
              spacing: Space.sm,
              runSpacing: Space.sm,
              children: [
                DashButton(
                  label: t('menu.groups.newAddon'),
                  icon: 'plus',
                  variant: DashButtonVariant.outline,
                  onPressed: choices == null ? null : () => _newAddon(lists),
                ),
                DashButton(
                  label: t('choices.new'),
                  icon: 'plus',
                  onPressed: () => _open('new'),
                  onIntent: () => warmChoiceEditor(ref),
                ),
              ],
            )
          : null,
      search: DashSearch(
        value: _q,
        onChange: (v) => setState(() => _q = v),
        placeholder: t('menu.groups.search'),
        debounce: null,
      ),
      child: body,
    );
  }
}

/// A row while it loads (`h-14`).
const double _rowSkeleton = 56;

/// One choice: its name and how many add-ons, how many a customer picks, where
/// it is used, and its add-ons under it.
class _ChoiceRow extends ConsumerWidget {
  const _ChoiceRow({
    required this.choice,
    required this.found,
    required this.known,
    required this.summary,
    required this.asked,
    required this.canEdit,
    required this.sortable,
    required this.onOpen,
    required this.onRemove,
    required this.onSwitch,
    super.key,
  });

  final GroupOut choice;
  final List<GroupOptionOut> found;

  /// Where each choice is used has been read.
  final bool known;
  final ChoiceSummaryRow? summary;
  final Map<String, bool> asked;
  final bool canEdit;
  final MenuSortable? sortable;

  /// Opens the editor, on a step when given.
  final void Function(DraftStep? step) onOpen;
  final VoidCallback onRemove;
  final void Function(GroupOptionOut addon, bool on) onSwitch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final g = choice;
    final name = choiceName(t, g);
    final off = g.options.where((o) => !(asked[o.id] ?? o.isActive)).length;
    final wide = MediaQuery.sizeOf(context).width >= DashBreakpoints.lg;
    final used = summary?.usedOnCount;

    final facts = Wrap(
      spacing: Space.xs + DashMetrics.hair,
      runSpacing: Space.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (!g.isActive) DashBadge(t('menu.off'), outline: true),
        if (g.amount case final rule?)
          DoseBadge(rule, details: true)
        else
          DashBadge(
            pickText(
              t,
              pickOf(
                min: g.minSelections,
                max: g.maxSelections,
                isRequired: g.isRequired,
              ),
            ),
            outline: true,
          ),
        if (g.effect == 'swaps') DashBadge(t('menu.groups.effect.swaps')),
        if (known && summary == null)
          DashBadge(t('menu.groups.private'))
        else
          DashButton(
            label: used == null ? '…' : t('menu.groups.usedOn', count: used),
            variant: DashButtonVariant.link,
            size: DashButtonSize.compact,
            onPressed: used == null ? null : () => onOpen(DraftStep.usedOn),
          ),
      ],
    );

    return MenuSortableRow(
      name: name,
      sortable: sortable,
      onOpen: () => onOpen(null),
      onIntent: () => warmChoiceEditor(ref),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          MadarClippedText(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: DashType.bodyStrong.copyWith(color: c.textPrimary),
          ),
          Text(
            g.amount != null
                ? t('menu.groups.amountLine')
                : [
                    t('menu.groups.addonCount', count: g.options.length),
                    if (off > 0) t('menu.groups.addonsOff', count: off),
                  ].join(' · '),
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
          if (!wide) ...[const SizedBox(height: Space.xs), facts],
        ],
      ),
      trailing: wide ? facts : null,
      acts: [
        if (canEdit) ...[
          DashAct(
            label: t('common.edit'),
            icon: 'pencil',
            run: () => onOpen(null),
          ),
          DashAct(
            label: t('common.delete'),
            icon: 'trash-2',
            danger: true,
            run: onRemove,
          ),
        ],
      ],
      below: g.amount != null || g.options.isEmpty
          ? null
          : AddonList(
              // What a search found is its own short list, folded again.
              key: ValueKey(found.isEmpty ? 'all' : 'found'),
              choice: name,
              addons: g.options,
              found: found,
              asked: asked,
              canEdit: canEdit,
              onSwitch: onSwitch,
              onOpen: () => onOpen(DraftStep.prices),
            ),
    );
  }
}

/// How many add-ons a long choice shows at first, and from how many it is
/// long: never "show all" for one or two more.
const int _first = 9;
const int _long = 12;

/// A choice's add-ons, each with its price and its switch. A long list shows
/// the first few; a search shows the ones it [found].
class AddonList extends ConsumerStatefulWidget {
  const AddonList({
    required this.choice,
    required this.addons,
    required this.found,
    required this.asked,
    required this.canEdit,
    required this.onSwitch,
    required this.onOpen,
    super.key,
  });

  /// The choice's name.
  final String choice;
  final List<GroupOptionOut> addons;
  final List<GroupOptionOut> found;
  final Map<String, bool> asked;
  final bool canEdit;
  final void Function(GroupOptionOut addon, bool on) onSwitch;

  /// An add-on's name opens the choice's editor.
  final VoidCallback onOpen;

  @override
  ConsumerState<AddonList> createState() => _AddonListState();
}

class _AddonListState extends ConsumerState<AddonList> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final addons = widget.addons;
    final few = widget.found.isNotEmpty
        ? widget.found
        : addons.length > _long
        ? addons.sublist(0, _first)
        : addons;
    final shown = _all ? addons : few;

    Widget addon(GroupOptionOut o) {
      final name = translatedName(o.name, o.nameTranslations, t.lang);
      final on = widget.asked[o.id] ?? o.isActive;
      final price = o.price > 0
          ? dashFigure(f.fmtMoney(o.price))
          : t('menu.groups.free');
      return Row(
        key: ValueKey('addon-${o.id}'),
        spacing: Space.sm,
        children: [
          Expanded(
            child: DashPressable(
              onTap: widget.onOpen,
              semanticLabel: '$name, $price',
              excludeChildSemantics: true,
              pressScale: false,
              builder: (context, s) => ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: DashMetrics.target,
                ),
                child: Row(
                  spacing: Space.md,
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        style: DashType.body.copyWith(
                          color: on ? c.textPrimary : c.textSecondary,
                          decoration: s.hovered
                              ? TextDecoration.underline
                              : null,
                        ),
                      ),
                    ),
                    Text(
                      price,
                      style: DashType.body.copyWith(color: c.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
          ),
          DashSwitch(
            value: on,
            enabled: widget.canEdit,
            semanticLabel: t('menu.onSaleNamed', args: {'name': name}),
            onChanged: (v) => widget.onSwitch(o, v),
          ),
        ],
      );
    }

    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: t('menu.groups.addonsOf', args: {'name': widget.choice}),
      child: LayoutBuilder(
        builder: (context, box) {
          final cols = box.maxWidth >= _threeUp
              ? 3
              : (box.maxWidth >= _twoUp ? 2 : 1);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final line in shown.slices(cols))
                Row(
                  spacing: Space.xxl,
                  children: [
                    for (var i = 0; i < cols; i++)
                      Expanded(
                        child: i < line.length
                            ? addon(line[i])
                            : const SizedBox.shrink(),
                      ),
                  ],
                ),
              if (few.length < addons.length)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: DashButton(
                    label: _all
                        ? t('menu.groups.showFewer')
                        : t('menu.groups.showAll', count: addons.length),
                    trailingIcon: _all ? 'chevron-up' : 'chevron-down',
                    variant: DashButtonVariant.ghost,
                    size: DashButtonSize.compact,
                    onPressed: () => setState(() => _all = !_all),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  /// Two and three add-ons to a line from these widths.
  static const double _twoUp = 600;
  static const double _threeUp = 1000;
}

/// "Which choice does it belong to?" Pops the choice's id, or '' for a new one.
class NewAddonDialog extends ConsumerWidget {
  const NewAddonDialog({required this.choices, super.key});

  /// The ones that list add-ons.
  final List<GroupOut> choices;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;

    Widget row(String id, String label, {String? hint, String? leading}) {
      final radius = BorderRadius.circular(Radii.control);
      return DashPressable(
        key: ValueKey('new-addon-in-$id'),
        onTap: () => Navigator.of(context).pop(id),
        semanticLabel: hint == null ? label : '$label, $hint',
        excludeChildSemantics: true,
        builder: (context, s) => Container(
          constraints: const BoxConstraints(minHeight: Space.xxl * 1.5),
          padding: const EdgeInsets.symmetric(
            horizontal: Space.md,
            vertical: Space.sm,
          ),
          foregroundDecoration: dashFocusRing(context, s, radius),
          decoration: BoxDecoration(
            color: s.highlighted ? c.hover : c.card,
            borderRadius: radius,
            border: Border.all(color: c.hairline),
          ),
          child: Row(
            spacing: Space.md,
            children: [
              if (leading != null)
                DashIcon(leading, size: IconSize.sm, color: c.textPrimary),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                    ),
                    if (hint != null)
                      Text(
                        hint,
                        style: DashType.small.copyWith(color: c.textSecondary),
                      ),
                  ],
                ),
              ),
              if (leading == null)
                DashIcon(
                  DashIcon.arrowForward(context),
                  size: IconSize.sm,
                  color: c.textSecondary,
                ),
            ],
          ),
        ),
      );
    }

    return DashDialog(
      title: t('menu.groups.newAddon'),
      description: t('menu.groups.newAddonWhere'),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: Space.sm,
          children: [
            for (final g in choices)
              row(
                g.id,
                choiceName(t, g),
                hint: t('menu.groups.addonCount', count: g.options.length),
              ),
            row('', t('menu.groups.newAddonNewChoice'), leading: 'plus'),
          ],
        ),
      ],
    );
  }
}
