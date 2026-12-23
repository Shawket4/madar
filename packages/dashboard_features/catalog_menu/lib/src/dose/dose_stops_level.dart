/// A branch's or a drink's own named stops on one dose dial: the list it
/// shows now and where it comes from ("From the organisation", "This
/// branch", "This drink", "No named stops"), a way to give the level its own
/// list (seeded with what it shows), Cancel while there is a draft, and the
/// reset: "Reset to the organisation's" for a branch, "Remove this drink's
/// own stops" for a drink (it then follows a branch's own list where one
/// has it, so the organisation's is not promised).
///
/// The most specific level wins and replaces the whole list: a drink's own
/// list wins at every branch, a branch's over the organisation's. Saving
/// writes the whole list (`PUT …/stops`, `[]` names none); the reset deletes
/// the level's row. The form lives in [levelStopsProvider] (one per level,
/// owner and group), as long as the panel shows.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show DoseStop, DoseStopsInput, GroupAmount, MenuApi;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/menu_queries.dart';
import 'dose_model.dart';
import 'dose_stops_editor.dart';

/// The level a list belongs to below the organisation.
enum StopsLevel {
  /// A drink's own (`/menu-items/{id}/doses/{gid}/stops`).
  drink,

  /// A branch's own (`/branch-dose-stops/{bid}/{gid}`).
  branch;

  /// The `stops_source` that means "this level's own list".
  String get source => this == drink ? 'drink' : 'branch';
}

/// One panel's form: the level, the drink or branch, the dose group.
typedef LevelStopsKey = ({StopsLevel level, String ownerId, String groupId});

@immutable
class LevelStopsState {
  const LevelStopsState({
    this.draft,
    this.busy = false,
    this.submitted = false,
  });

  /// The list being edited; null = untouched (the level's own list shows in
  /// the editor as stored, or, without one, the list it follows reads).
  final List<StopDraft>? draft;
  final bool busy;

  /// Save was pressed: the complaints show, and go as they are fixed.
  final bool submitted;

  LevelStopsState copyWith({
    List<StopDraft>? draft,
    bool? busy,
    bool? submitted,
  }) => LevelStopsState(
    draft: draft ?? this.draft,
    busy: busy ?? this.busy,
    submitted: submitted ?? this.submitted,
  );
}

/// The form and its two writes.
class LevelStopsController extends Notifier<LevelStopsState> {
  LevelStopsController(this.key);

  final LevelStopsKey key;

  @override
  LevelStopsState build() => const LevelStopsState();

  /// "Give this drink (branch) its own stops": the editor opens with [seed]
  /// (what the level shows now).
  void open(List<StopDraft> seed) => state = LevelStopsState(draft: seed);

  void edit(List<StopDraft> next) => state = state.copyWith(draft: next);

  /// Back to what is stored.
  void cancel() => state = const LevelStopsState();

  /// Saves [stops] as the level's own list. Answers null when it is saved,
  /// '' when the form is wrong (the complaints show under the fields), else
  /// the server's refusal in words.
  Future<String?> save(
    List<StopDraft> stops,
    Dial dial,
    StopMessages messages,
  ) async {
    if (state.busy) return '';
    if (validateStops(dial, stops, messages).isNotEmpty) {
      state = state.copyWith(draft: stops, submitted: true);
      return '';
    }
    final body = DoseStopsInput(stops: stopsBody(stops));
    return _write(
      stops,
      (api) => key.level == StopsLevel.drink
          ? api.putMenuItemDoseStops(
              id: key.ownerId,
              gid: key.groupId,
              body: body,
            )
          : api.putBranchDoseStops(
              bid: key.ownerId,
              gid: key.groupId,
              body: body,
            ),
    );
  }

  /// The reset ("Reset to the organisation's", "Remove this drink's own
  /// stops"): the level's own list goes (a drink then follows the branch's
  /// or the organisation's).
  Future<String?> reset() async {
    if (state.busy) return '';
    return _write(
      state.draft,
      (api) => key.level == StopsLevel.drink
          ? api.deleteMenuItemDoseStops(id: key.ownerId, gid: key.groupId)
          : api.deleteBranchDoseStops(bid: key.ownerId, gid: key.groupId),
    );
  }

  Future<String?> _write(
    List<StopDraft>? draft,
    Future<Object?> Function(MenuApi api) call,
  ) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).menu;
    final invalidate = ref.menuInvalidate;
    state = LevelStopsState(draft: draft, busy: true, submitted: true);
    try {
      await call(api);
    } on Object catch (e) {
      if (ref.mounted) state = state.copyWith(busy: false);
      return errorMessage(e, t);
    }
    // The drink's doses, and every branch's view (a drink's own list is
    // counted there).
    invalidate.paths([
      if (key.level == StopsLevel.drink) MenuPaths.itemDoses(key.ownerId),
      MenuPaths.branchDoseStops,
    ]);
    if (ref.mounted) state = const LevelStopsState();
    return null;
  }
}

/// [LevelStopsController] by panel.
final levelStopsProvider = NotifierProvider.autoDispose
    .family<LevelStopsController, LevelStopsState, LevelStopsKey>(
      LevelStopsController.new,
    );

/// The panel: [stops] and [source] are what the level shows now (the
/// server's `stops`, `stops_source`), [rule] the dial they sit on.
class LevelStopsPanel extends ConsumerWidget {
  const LevelStopsPanel({
    required this.level,
    required this.ownerId,
    required this.groupId,
    required this.rule,
    required this.stops,
    required this.source,
    required this.readOnly,
    this.title,
    this.help,
    this.note,
    super.key,
  });

  final StopsLevel level;
  final String ownerId;
  final String groupId;
  final GroupAmount rule;
  final List<DoseStop> stops;
  final String source;
  final bool readOnly;

  /// The heading; "Named stops" when left out.
  final String? title;

  /// A quiet line under the heading.
  final String? help;

  /// A further line ("2 drinks keep their own stops, at this branch too").
  final String? note;

  String get _prefix => 'dose-stops-${level.name}-$ownerId-$groupId';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final fmt = amountText(ref.watch(formatProvider));
    final key = (level: level, ownerId: ownerId, groupId: groupId);
    final form = ref.watch(levelStopsProvider(key));
    final ctrl = ref.read(levelStopsProvider(key).notifier);
    final dial = dialOf(rule);
    final messages = stopMessages(t, fmt, dial);
    final own = source == level.source;
    final places = amountPlaces(rule);
    // Stable keys for the stored rows, so a field keeps its focus across a
    // refresh before anything is typed.
    final stored = [
      for (final (i, s) in stopDraftsOf(stops, places).indexed)
        StopDraft(
          key: ValueKey('$_prefix-row-$i'),
          label: s.label,
          labelAr: s.labelAr,
          amount: s.amount,
        ),
    ];
    final editing = !readOnly && (own || form.draft != null);
    final shown = form.draft ?? stored;
    final dirty = form.draft != null && !_sameTexts(form.draft!, stored);
    final errors = form.submitted
        ? validateStops(dial, shown, messages)
        : const <String, String>{};

    Future<void> run(Future<String?> Function() write) async {
      final said = await write();
      if (!context.mounted) return;
      if (said == null) {
        DashToast.success(context, t('common.savedChanges'));
      } else if (said.isNotEmpty) {
        DashToast.error(context, said);
      }
    }

    void save() => run(() => ctrl.save(shown, dial, messages));

    return Column(
      key: ValueKey(_prefix),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              title ?? t('menu.dose.stops.title'),
              style: DashType.bodyMedium.copyWith(color: c.textPrimary),
            ),
            DashBadge(
              key: ValueKey('$_prefix-source'),
              t(stopsSourceKey(source)),
              outline: true,
            ),
          ],
        ),
        if (help case final h?)
          Text(h, style: DashType.small.copyWith(color: c.textSecondary)),
        if (note case final n?)
          Text(n, style: DashType.small.copyWith(color: c.textSecondary)),
        if (editing)
          DoseStopsEditor(
            stops: shown,
            errors: errors,
            enabled: !form.busy,
            unit: ruleUnitIn(rule, t.lang),
            keyPrefix: _prefix,
            onChanged: ctrl.edit,
            onSubmit: save,
          )
        else if (source != 'none' || stops.isNotEmpty)
          DoseStopChips(stops: stops, rule: rule),
        if (!readOnly)
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (editing)
                DashButton(
                  key: ValueKey('$_prefix-save'),
                  label: t('menu.dose.stops.save'),
                  variant: DashButtonVariant.outline,
                  size: DashButtonSize.compact,
                  loading: form.busy,
                  // Making the level's own list saves even an unchanged
                  // copy: it stops following the next level.
                  onPressed: !own || dirty ? save : null,
                )
              else
                DashButton(
                  key: ValueKey('$_prefix-own'),
                  label: level == StopsLevel.drink
                      ? t('menu.dose.stops.ownDrink')
                      : t('menu.dose.stops.ownBranch'),
                  variant: DashButtonVariant.outline,
                  size: DashButtonSize.compact,
                  onPressed: () => ctrl.open(stored),
                ),
              // Any draft, the level's own list's too: back to what is
              // stored without a write.
              if (form.draft != null)
                DashButton(
                  key: ValueKey('$_prefix-cancel'),
                  label: t('common.cancel'),
                  variant: DashButtonVariant.ghost,
                  size: DashButtonSize.compact,
                  onPressed: form.busy ? null : ctrl.cancel,
                ),
              if (own)
                DashButton(
                  key: ValueKey('$_prefix-reset'),
                  label: level == StopsLevel.drink
                      ? t('menu.dose.stops.resetDrink')
                      : t('menu.dose.stops.reset'),
                  variant: DashButtonVariant.ghost,
                  size: DashButtonSize.compact,
                  onPressed: form.busy ? null : () => run(ctrl.reset),
                ),
            ],
          ),
        // Where a drink's dial goes once its own list is removed.
        if (!readOnly && own && level == StopsLevel.drink)
          Text(
            t('menu.dose.stops.resetDrinkHelp'),
            key: ValueKey('$_prefix-reset-help'),
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
      ],
    );
  }
}

/// Two lists as typed say the same (names and amounts trimmed).
bool _sameTexts(List<StopDraft> a, List<StopDraft> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].label.trim() != b[i].label.trim() ||
        a[i].labelAr.trim() != b[i].labelAr.trim() ||
        a[i].amount.trim() != b[i].amount.trim()) {
      return false;
    }
  }
  return true;
}
