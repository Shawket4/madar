/// A branch's or a drink's own named stops on one dose dial, over the level
/// above it: where the dial's stops come from in words, a way to give the level
/// its own list (seeded with what it shows), and the reset that drops it (the
/// web's `StopsOverride`).
///
/// The most specific level wins and replaces the whole list: a drink's own list
/// wins at every branch, a branch's over the organisation's. Nothing is written
/// here: the draft is the page's, and the page's one Save writes it
/// ([writeStops]).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show DoseStop, DoseStopsInput, GroupAmount, MenuApi;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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

/// What a level will have once saved: [own] null = no list of its own, else its
/// own list. No draft at all (null) = as it is stored.
@immutable
class StopsDraft {
  const StopsDraft(this.own);

  final List<StopDraft>? own;
}

/// What the server holds for a level: the [stops] its dial shows, and whether
/// they are its [own] list or the level above's.
typedef StoredStops = ({List<DoseStop> stops, bool own});

/// The stored stops as rows, with stable keys, so a field keeps its focus
/// across a refresh before anything is typed.
List<StopDraft> _rowsOf(StoredStops stored, GroupAmount rule) => [
  for (final (i, s) in stopDraftsOf(stored.stops, amountPlaces(rule)).indexed)
    StopDraft(
      key: ValueKey('stored-stop-$i'),
      label: s.label,
      labelAr: s.labelAr,
      amount: s.amount,
    ),
];

/// The own list a level shows for [draft]; null when it follows the level
/// above.
List<StopDraft>? ownStops(
  StopsDraft? draft,
  StoredStops stored,
  GroupAmount rule,
) => draft == null ? (stored.own ? _rowsOf(stored, rule) : null) : draft.own;

/// The draft says something the server does not hold yet.
bool stopsChanged(StopsDraft? draft, StoredStops stored, GroupAmount rule) {
  if (draft == null) return false;
  final own = draft.own;
  if (own == null) return stored.own;
  // Making the level's own list is a change even when it is an unchanged copy:
  // it stops following the next level.
  return !stored.own || !_sameTexts(own, _rowsOf(stored, rule));
}

/// The server would take [draft] (the fields say what is wrong with it).
bool stopsHold(StopsDraft? draft, GroupAmount rule, StopMessages messages) {
  final own = draft?.own;
  return own == null || validateStops(dialOf(rule), own, messages).isEmpty;
}

/// Writes [draft]: the whole list (`PUT …/stops`, `[]` names none), or its
/// removal.
Future<void> writeStops(
  MenuApi api, {
  required StopsLevel level,
  required String ownerId,
  required String groupId,
  required StopsDraft draft,
}) async {
  final own = draft.own;
  final drink = level == StopsLevel.drink;
  if (own == null) {
    await (drink
        ? api.deleteMenuItemDoseStops(id: ownerId, gid: groupId)
        : api.deleteBranchDoseStops(bid: ownerId, gid: groupId));
    return;
  }
  final body = DoseStopsInput(stops: stopsBody(own));
  await (drink
      ? api.putMenuItemDoseStops(id: ownerId, gid: groupId, body: body)
      : api.putBranchDoseStops(bid: ownerId, gid: groupId, body: body));
}

/// The panel: [stored] is what the level shows now, [source] the server's
/// `stops_source`, [rule] the dial they sit on.
class StopsOverride extends ConsumerWidget {
  const StopsOverride({
    required this.level,
    required this.id,
    required this.rule,
    required this.stored,
    required this.source,
    required this.draft,
    required this.onDraft,
    this.showIssues = false,
    this.readOnly = false,
    this.note,
    super.key,
  });

  final StopsLevel level;

  /// Tells two panels on one page apart (the dose's choice).
  final String id;
  final GroupAmount rule;
  final StoredStops stored;
  final String source;
  final StopsDraft? draft;
  final ValueChanged<StopsDraft?> onDraft;

  /// Say what is wrong beside each field (a save was tried).
  final bool showIssues;
  final bool readOnly;

  /// A line under the list ("2 drinks keep their own stops, at this branch
  /// too").
  final String? note;

  String get _prefix => 'dose-stops-${level.name}-$id';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final fmt = amountText(ref.watch(formatProvider));
    final drink = level == StopsLevel.drink;
    final dial = dialOf(rule);
    final own = stored.own;
    final editing = ownStops(draft, stored, rule);
    final quiet = DashType.small.copyWith(color: c.textSecondary);

    Widget act(
      String key,
      String label,
      VoidCallback run, {
      bool main = false,
    }) => Align(
      alignment: AlignmentDirectional.centerStart,
      child: DashButton(
        key: ValueKey('$_prefix-$key'),
        label: label,
        variant: main ? DashButtonVariant.outline : DashButtonVariant.ghost,
        size: DashButtonSize.compact,
        onPressed: run,
      ),
    );

    return Column(
      key: ValueKey(_prefix),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.sm,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: Space.sm,
          runSpacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              t('menu.dose.stops.title'),
              style: DashType.bodyMedium.copyWith(color: c.textPrimary),
            ),
            Text(
              t(stopsSourceKey(source)),
              key: ValueKey('$_prefix-source'),
              style: quiet,
            ),
          ],
        ),
        Text(
          t(drink ? 'menu.dose.stops.drinkHelp' : 'menu.dose.stops.branchHelp'),
          style: quiet,
        ),
        if (editing != null) ...[
          DoseStopsEditor(
            stops: editing,
            errors: showIssues
                ? validateStops(dial, editing, stopMessages(t, fmt, dial))
                : const {},
            enabled: !readOnly,
            unit: ruleUnitIn(rule, t.lang),
            keyPrefix: _prefix,
            onChanged: (rows) => onDraft(StopsDraft(rows)),
          ),
          if (!readOnly && !own)
            act('cancel', t('common.cancel'), () => onDraft(null)),
          if (!readOnly && own)
            act(
              'reset',
              t(drink ? 'menu.dose.stops.resetDrink' : 'menu.dose.stops.reset'),
              () => onDraft(const StopsDraft(null)),
            ),
          // Where a drink's dial goes once its own list is removed.
          if (!readOnly && own && drink)
            Text(t('menu.dose.stops.resetDrinkHelp'), style: quiet),
        ] else ...[
          // Dropped but not saved: the list above it is not known here until
          // Save.
          if (own)
            Text(t('menu.dose.stops.dropped'), style: quiet)
          else if (stored.stops.isNotEmpty)
            DoseStopChips(stops: stored.stops, rule: rule),
          if (!readOnly && own)
            act(
              'keep',
              t('menu.dose.stops.keep'),
              () => onDraft(null),
              main: true,
            ),
          if (!readOnly && !own)
            act(
              'own',
              t(
                drink
                    ? 'menu.dose.stops.ownDrink'
                    : 'menu.dose.stops.ownBranch',
              ),
              () => onDraft(StopsDraft(_rowsOf(stored, rule))),
              main: true,
            ),
        ],
        if (note != null) Text(note!, style: quiet),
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
