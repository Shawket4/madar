/// What the Choices page works out from its list (the web's `choices-page.tsx`,
/// `choice-name.ts` and `pick-rule.tsx`): which choices it shows and in what
/// order, their names, how many a customer picks, the search over add-on
/// names, and an add-on's switch.
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart'
    show ChoiceDoc, GroupOptionOut, GroupOut;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:design_system/design_system.dart' show foldForSearch;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/menu_queries.dart';
import '../shared/menu_text.dart';
import 'choice_draft.dart';
import 'choice_widgets.dart' show problemWords;
import 'choice_wire.dart';

/// The choices the page lists, in the till's order. An item's own options from
/// before choices (`is_item_options`) are edited on that item's page.
List<GroupOut> listedChoices(Iterable<GroupOut> all) =>
    [
      for (final g in all)
        if (!(g.isItemOptions ?? false)) g,
    ]..sort((a, b) {
      final s = a.sort.compareTo(b.sort);
      return s != 0 ? s : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

/// What a choice is called. One made from the add-on types of before choices
/// and never named since still carries its code ("milk_type"): that reads as
/// the type's own words.
String choiceName(Translator t, GroupOut g) {
  final name = translatedName(g.name, g.nameTranslations, t.lang);
  final code = g.legacyAddonType;
  if (code == null || name != code) return name;
  return t('menu.addonTypes.$name', defaultValue: name);
}

/// How many a customer picks, from what is stored: "required" with a least of
/// 0 is a least of 1 (the till's own reading), so the rule says one thing once.
DraftPick pickOf({
  required num min,
  required num? max,
  required bool isRequired,
  bool typed = false,
}) => DraftPick(min: isRequired && min < 1 ? 1 : min, max: max, typed: typed);

/// The rule in words: "Exactly one", "1 to 3", "At least 2".
String pickText(Translator t, DraftPick p) => switch (p.preset) {
  PickPreset.exactlyOne => t('choices.options.exactlyOne'),
  PickPreset.oneAtMost => t('choices.options.oneAtMost'),
  PickPreset.any => t('choices.options.any'),
  PickPreset.between when p.max == null => t(
    'choices.options.atLeast',
    args: {'min': p.min},
  ),
  PickPreset.between when p.min == 0 => t(
    'choices.options.atMost',
    args: {'max': p.max},
  ),
  PickPreset.between => t(
    'choices.options.betweenShort',
    args: {'min': p.min, 'max': p.max},
  ),
};

/// A choice as the page lists it, with the add-ons a search [found] by their
/// own name (none when the choice's name matched).
typedef ChoiceRow = ({GroupOut choice, List<GroupOptionOut> found});

/// The rows a search for [query] leaves: a choice by either of its names, else
/// the ones with an add-on by that name.
List<ChoiceRow> searchChoices(
  Translator t,
  List<GroupOut> choices,
  String query,
) {
  final q = foldForSearch(query);
  if (q.isEmpty) return [for (final c in choices) (choice: c, found: const [])];
  bool hit(String name, Object? tr, [String shown = '']) =>
      foldForSearch('$name ${arOf(tr)} $shown').contains(q);
  final rows = <ChoiceRow>[];
  for (final c in choices) {
    if (hit(c.name, c.nameTranslations, choiceName(t, c))) {
      rows.add((choice: c, found: const []));
      continue;
    }
    final found = [
      for (final o in c.options)
        if (hit(o.name, o.nameTranslations)) o,
    ];
    if (found.isNotEmpty) rows.add((choice: c, found: found));
  }
  return rows;
}

/// Every list a saved choice shows in is read again.
void invalidateChoices(MenuInvalidator invalidate) => invalidate
  ..catalog()
  ..paths(const [
    MenuPaths.modifierGroups,
    MenuPaths.branchDoseStops,
    MenuPaths.choices,
    MenuPaths.choiceTemplates,
  ]);

/// The add-on switches on the Choices page: what each was just asked to be, by
/// add-on id, until the server's own answer is on screen.
///
/// A switch saves at once, the way the editor does (the whole choice, with the
/// revision just read), so it answers to the same rights and the same checks.
/// Two add-ons of one choice save in turn: side by side, the second would
/// carry a revision the first had just replaced.
class AddonSwitches extends Notifier<Map<String, bool>> {
  final Map<String, Future<void>> _queue = {};

  @override
  Map<String, bool> build() => const {};

  /// Completes with null when saved, else why it was not, in words.
  Future<String?> toggle({
    required String choiceId,
    required String addonId,
    required bool on,
    required Future<Object?> Function() reload,
  }) {
    state = {...state, addonId: on};
    final done = Completer<String?>();
    _queue[choiceId] = (_queue[choiceId] ?? Future<void>.value()).then((
      _,
    ) async {
      final t = ref.read(tProvider);
      String? words;
      try {
        await _write(choiceId, addonId, on);
        invalidateChoices(MenuInvalidator(ref.read(realtimeBusProvider)));
        await reload();
      } on _Refused catch (e) {
        words = e.words;
      } on Object catch (e) {
        words = errorMessage(e, t);
      }
      // What the server says shows again, unless it was switched once more.
      if (ref.mounted && state[addonId] == on) {
        state = {...state}..remove(addonId);
      }
      done.complete(words);
    });
    return done.future;
  }

  Future<void> _write(
    String choiceId,
    String addonId,
    bool on, {
    bool again = true,
  }) async {
    final api = ref.read(apiProvider).menu;
    final doc = await api.getChoice(id: choiceId);
    final read = ChoiceDraft.fromJson(doc.toJson().cast<String, Object?>());
    final next = read.copyWith(
      options: [
        for (final o in read.options)
          o.id == addonId ? o.copyWith(isActive: on) : o,
      ],
    );
    try {
      await api.putChoice(
        id: choiceId,
        body: ChoiceDoc.fromJson(next.toJson()),
      );
    } on Object catch (e) {
      // Someone saved it between the read and the write: read theirs and put
      // this on top, once.
      if (again && isChoiceChanged(e)) {
        return _write(choiceId, addonId, on, again: false);
      }
      final why = invalidProblemsOf(e)?.where((p) => p.blocking).firstOrNull;
      if (why == null) rethrow;
      throw _Refused(problemWords(ref.read(tProvider), why, next));
    }
  }
}

class _Refused implements Exception {
  const _Refused(this.words);
  final String words;
}

final addonSwitchesProvider =
    NotifierProvider.autoDispose<AddonSwitches, Map<String, bool>>(
      AddonSwitches.new,
    );
