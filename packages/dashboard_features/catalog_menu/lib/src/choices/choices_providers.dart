/// The choice editor's reads and its controller: the list, one choice, the
/// templates, the debounced preview and the editor state (draft, step,
/// problems, saving).
///
/// Reads watch their API path (`MenuPaths.choices`…) like the area's other
/// providers. A save is ONE `createChoice` or `putChoice` carrying the whole
/// document; a 422 `CHOICE_INVALID` puts its problems on the steps, a 409
/// `CHOICE_CHANGED` offers a reload.
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart'
    show ApiException, ChoiceDoc, CreateChoiceRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/menu_queries.dart';
import 'choice_draft.dart';
import 'choice_wire.dart';

/// `GET /choices?org_id[&item_id]`: every shared choice, plus [itemId]'s
/// private ones.
typedef ChoicesQuery = ({String orgId, String? itemId});

final choicesListProvider = FutureProvider.autoDispose
    .family<List<ChoiceSummaryRow>, ChoicesQuery>((ref, q) async {
      ref.webCache();
      watchMenuPath(ref, MenuPaths.choices);
      final rows = await ref
          .watch(apiProvider)
          .menu
          .listChoices(orgId: q.orgId, itemId: q.itemId);
      return [
        for (final r in rows)
          ChoiceSummaryRow.fromJson(r.toJson().cast<String, Object?>()),
      ];
    });

/// `GET /choices/{id}`: the document, revision and facts filled.
final choiceProvider = FutureProvider.autoDispose.family<ChoiceDraft, String>((
  ref,
  id,
) async {
  watchMenuPath(ref, '${MenuPaths.choices}/$id');
  final doc = await ref.watch(apiProvider).menu.getChoice(id: id);
  return ChoiceDraft.fromJson(doc.toJson().cast<String, Object?>());
});

/// `GET /choice-templates[?item_id]`: the starts, and why one does not fit.
final choiceTemplatesProvider = FutureProvider.autoDispose
    .family<List<TemplateOfferRow>, String?>((ref, itemId) async {
      watchMenuPath(ref, MenuPaths.choiceTemplates);
      final rows = await ref
          .watch(apiProvider)
          .menu
          .listChoiceTemplates(itemId: itemId);
      return [
        for (final r in rows)
          TemplateOfferRow.fromJson(r.toJson().cast<String, Object?>()),
      ];
    });

// ── The editor ──────────────────────────────────────────────────────────────

/// What one editor opening is about: [choiceId] null = a new choice;
/// [itemId] = opened from that drink (its templates, a private choice).
/// [isPrivate] makes a new choice private to that drink (`owner_item_id`);
/// otherwise it is shared and starts used on that drink. [opening] tells two
/// openings of the same choice apart. [addOption] opens an existing list with a
/// new, empty add-on to fill in ("New add-on").
typedef ChoiceEditorKey = ({
  String? choiceId,
  String? itemId,
  bool isPrivate,
  bool addOption,
  int opening,
});

/// The debounce of the preview.
const Duration choicePreviewDelay = Duration(milliseconds: 400);

/// The preview of the draft as it stands.
class ChoicePreviewState {
  const ChoicePreviewState({
    this.data,
    this.loading = false,
    this.failed = false,
  });

  final PreviewData? data;
  final bool loading;
  final bool failed;
}

/// `POST /choices/preview`, debounced: [request] after each edit; only the
/// last request's answer lands. Writes nothing on the server.
class ChoicePreviewController extends Notifier<ChoicePreviewState> {
  ChoicePreviewController(this.key);

  final ChoiceEditorKey key;
  Timer? _timer;
  int _seq = 0;

  @override
  ChoicePreviewState build() {
    ref.onDispose(() => _timer?.cancel());
    return const ChoicePreviewState();
  }

  void request(ChoiceDraft draft, String lang) {
    _timer?.cancel();
    final seq = ++_seq;
    state = ChoicePreviewState(data: state.data, loading: true);
    _timer = Timer(choicePreviewDelay, () => unawaited(_run(seq, draft, lang)));
  }

  Future<void> _run(int seq, ChoiceDraft draft, String lang) async {
    try {
      final out = await ref
          .read(apiProvider)
          .menu
          .previewChoice(lang: lang, body: ChoiceDoc.fromJson(draft.toJson()));
      if (!ref.mounted || seq != _seq) return;
      state = ChoicePreviewState(
        data: PreviewData.fromJson(out.toJson().cast<String, Object?>()),
      );
    } on Object {
      if (!ref.mounted || seq != _seq) return;
      state = ChoicePreviewState(data: state.data, failed: true);
    }
  }
}

final choicePreviewProvider = NotifierProvider.autoDispose
    .family<ChoicePreviewController, ChoicePreviewState, ChoiceEditorKey>(
      ChoicePreviewController.new,
    );

/// The editor's state.
class ChoiceEditorState {
  const ChoiceEditorState({
    this.loading = true,
    this.loadFailed = false,
    this.base,
    this.draft,
    this.step = DraftStep.kind,
    this.problems = const [],
    this.visited = const {DraftStep.kind},
    this.saving = false,
    this.saveError,
    this.changedElsewhere = false,
    this.saved,
    this.unread = const {},
  });

  /// Reading the choice.
  final bool loading;
  final bool loadFailed;

  /// The document as it was opened (for the changed dots).
  final ChoiceDraft? base;

  /// The document being edited.
  final ChoiceDraft? draft;
  final DraftStep step;

  /// From the preview, or a refused save.
  final List<DraftProblem> problems;

  /// Steps the person has been on.
  final Set<DraftStep> visited;
  final bool saving;

  /// The words of a failed save that is not a problem list.
  final String? saveError;

  /// A 409: someone else saved first.
  final bool changedElsewhere;

  /// The document the server answered a save with.
  final ChoiceDraft? saved;

  /// Price boxes holding no readable amount ([ChoiceEditorController.unread]):
  /// Next and Save wait for them.
  final Set<String> unread;

  bool get ready => draft != null;

  Set<DraftStep> get changed =>
      draft == null || base == null ? const {} : draft!.changedSteps(base!);

  /// Whether the person has changed anything (a new choice that has typed a
  /// name counts).
  bool get dirty {
    final d = draft;
    final b = base;
    if (d == null || b == null) return false;
    return d.differsFrom(b);
  }

  ChoiceEditorState copyWith({
    bool? loading,
    bool? loadFailed,
    ChoiceDraft? base,
    ChoiceDraft? draft,
    DraftStep? step,
    List<DraftProblem>? problems,
    Set<DraftStep>? visited,
    bool? saving,
    Object? saveError = _keepError,
    bool? changedElsewhere,
    ChoiceDraft? saved,
    Set<String>? unread,
  }) => ChoiceEditorState(
    loading: loading ?? this.loading,
    loadFailed: loadFailed ?? this.loadFailed,
    base: base ?? this.base,
    draft: draft ?? this.draft,
    step: step ?? this.step,
    problems: problems ?? this.problems,
    visited: visited ?? this.visited,
    saving: saving ?? this.saving,
    saveError: identical(saveError, _keepError)
        ? this.saveError
        : saveError as String?,
    changedElsewhere: changedElsewhere ?? this.changedElsewhere,
    saved: saved ?? this.saved,
    unread: unread ?? this.unread,
  );
}

const Object _keepError = Object();

/// The draft, the step, the problems and the save of one opening.
class ChoiceEditorController extends Notifier<ChoiceEditorState> {
  ChoiceEditorController(this.key);

  final ChoiceEditorKey key;

  /// One key per create, kept across its retries while this editor is open
  /// (the controller lives as long as the dialog): a create whose answer was
  /// lost and is pressed again is answered with the first, never a second
  /// choice (sweep T4). An edited document is another act.
  final AttemptKeys _keys = AttemptKeys();

  /// The empty add-on this opening started with: typed into at once.
  String? newOption;

  @override
  ChoiceEditorState build() {
    ref.listen<ChoicePreviewState>(choicePreviewProvider(key), (prev, next) {
      final p = next.data?.problems;
      if (p != null && !identical(prev?.data, next.data)) {
        state = state.copyWith(problems: p);
      }
    });
    final id = key.choiceId;
    if (id == null) {
      final item = key.itemId;
      final empty = ChoiceDraft.empty(
        DraftKind.list,
        ownerItemId: key.isPrivate ? item : null,
      ).copyWith(usedOn: [if (item != null) DraftUsedOn(itemId: item)]);
      // The first preview carries the problems of the empty form (a name is
      // required), so Next is blocked from the start.
      unawaited(Future.microtask(_preview));
      // A new choice has typed nothing yet: its base is the empty document.
      return ChoiceEditorState(loading: false, base: empty, draft: empty);
    }
    unawaited(Future.microtask(load));
    return const ChoiceEditorState();
  }

  String get _lang => ref.read(tProvider).lang;

  /// Reads the stored choice (again): an existing choice opens on Review.
  Future<void> load() async {
    final id = key.choiceId;
    if (id == null) return;
    state = state.copyWith(
      loading: true,
      loadFailed: false,
      changedElsewhere: false,
      saveError: null,
    );
    try {
      final doc = await ref.read(apiProvider).menu.getChoice(id: id);
      if (!ref.mounted) return;
      final read = ChoiceDraft.fromJson(doc.toJson().cast<String, Object?>());
      // The empty line is part of the start: leaving it untouched asks
      // nothing.
      final blank = key.addOption && read.kind == DraftKind.list
          ? DraftOption.blank()
          : null;
      newOption = blank?.id;
      final d = blank == null
          ? read
          : read.copyWith(options: [...read.options, blank]);
      state = ChoiceEditorState(
        loading: false,
        base: d,
        draft: d,
        step: DraftStep.review,
        visited: {DraftStep.review},
      );
      _preview();
    } on Object {
      if (!ref.mounted) return;
      state = state.copyWith(loading: false, loadFailed: true);
    }
  }

  void _preview() {
    final d = state.draft;
    if (d == null || !d.readable) return;
    ref.read(choicePreviewProvider(key).notifier).request(d, _lang);
  }

  /// Replaces the draft through [change] and asks for a new preview.
  void edit(ChoiceDraft Function(ChoiceDraft d) change) {
    final d = state.draft;
    if (d == null || state.saving) return;
    state = state.copyWith(draft: change(d), saveError: null);
    _preview();
  }

  /// The [ChoiceEditorState.unread] name of the price-per-unit box; an
  /// option's box goes by the option's id.
  static const String perUnitBox = 'price-per-unit';

  /// A price box that holds no readable amount (empty, or text that is no
  /// number): the draft keeps its last price, and the box keeps the text.
  void unread(String box, bool unread) {
    if (state.unread.contains(box) == unread) return;
    state = state.copyWith(
      unread: unread
          ? {...state.unread, box}
          : ({...state.unread}..remove(box)),
    );
  }

  /// Applies a template (or a copy) as the start of a new choice.
  void start(ChoiceDraft Function(ChoiceDraft d) change) => edit(change);

  /// The steps this draft walks (Stock left out without inventory).
  List<DraftStep> steps() {
    final features = ref.read(planFeaturesProvider);
    final inventory = features == null || features.contains('inventory');
    return state.draft?.steps(inventory: inventory) ?? const [DraftStep.kind];
  }

  void goTo(DraftStep step) =>
      state = state.copyWith(step: step, visited: {...state.visited, step});

  /// Whether Next is blocked: a blocking problem of the current step.
  bool get nextBlocked =>
      anyBlocking(state.problems, state.step) ||
      unreadable ||
      (state.step == DraftStep.prices && _unreadShown);

  /// An unread price box of the draft as it is now (a removed option's box
  /// is gone with it).
  bool get _unreadShown {
    final d = state.draft;
    if (d == null) return false;
    return state.unread.any(
      (b) => b == perUnitBox
          ? d.isAmount
          : !d.isAmount && d.options.any((o) => o.id == b),
    );
  }

  /// A box of the draft holds a number it could not read: Next and Save wait
  /// for it.
  bool get unreadable => !(state.draft?.readable ?? true);

  /// Whether Save is possible from here: nothing blocks anywhere.
  bool get canSave =>
      state.ready &&
      !state.saving &&
      !_unreadShown &&
      !unreadable &&
      !anyBlocking(state.problems);

  void next() {
    final s = steps();
    final i = s.indexOf(state.step);
    if (i < 0 || i + 1 >= s.length || nextBlocked) return;
    goTo(s[i + 1]);
  }

  void back() {
    final s = steps();
    final i = s.indexOf(state.step);
    if (i > 0) goTo(s[i - 1]);
  }

  /// ONE request with the whole document. Resolves true when saved (the
  /// result is in [ChoiceEditorState.saved]).
  Future<bool> save() async {
    final d = state.draft;
    if (d == null || state.saving) return false;
    state = state.copyWith(saving: true, saveError: null);
    final api = ref.read(apiProvider).menu;
    final invalidate = MenuInvalidator(ref.read(realtimeBusProvider));
    try {
      final json = d.toJson();
      final ChoiceDoc out;
      if (d.id == null) {
        out = await api.createChoice(
          body: CreateChoiceRequest.fromJson({
            ...json,
            'client_ref': _keys.keyFor(json),
          }),
        );
        _keys.settle(json);
      } else {
        out = await api.putChoice(id: d.id!, body: ChoiceDoc.fromJson(json));
      }
      final saved = ChoiceDraft.fromJson(out.toJson().cast<String, Object?>());
      // What the old editor refreshes after a save, and the choice reads.
      invalidate
        ..catalog()
        ..paths(const [
          MenuPaths.modifierGroups,
          MenuPaths.branchDoseStops,
          MenuPaths.choices,
          MenuPaths.choiceTemplates,
        ]);
      if (!ref.mounted) return true;
      state = state.copyWith(
        saving: false,
        saved: saved,
        base: saved,
        draft: saved,
      );
      return true;
    } on Object catch (e) {
      if (!ref.mounted) return false;
      final problems = invalidProblemsOf(e);
      if (problems != null) {
        state = state.copyWith(
          saving: false,
          problems: problems,
          step: _firstStepOf(problems) ?? state.step,
          saveError: ref.read(tProvider)('choices.errors.CHOICE_INVALID'),
        );
      } else if (isChoiceChanged(e)) {
        state = state.copyWith(
          saving: false,
          changedElsewhere: true,
          saveError: ref.read(tProvider)('choices.errors.CHOICE_CHANGED'),
        );
      } else {
        // Any other refusal (a 400 with the server's words, a network
        // error): the generic line, plus what the server said.
        final words = ref.read(tProvider)('choices.errors.saveFailed');
        final said = e is ApiException && e.status == 400 ? e.message : '';
        state = state.copyWith(
          saving: false,
          saveError: said.isEmpty ? words : '$words $said',
        );
      }
      return false;
    }
  }

  /// The first step (in walking order) that has a blocking problem.
  DraftStep? _firstStepOf(List<DraftProblem> problems) {
    for (final s in steps()) {
      if (anyBlocking(problems, s)) return s;
    }
    return null;
  }
}

final choiceEditorProvider = NotifierProvider.autoDispose
    .family<ChoiceEditorController, ChoiceEditorState, ChoiceEditorKey>(
      ChoiceEditorController.new,
    );

/// A fresh number for each opening of the editor.
int _openings = 0;

/// The key of a new opening.
ChoiceEditorKey newChoiceEditorKey({
  String? choiceId,
  String? itemId,
  bool isPrivate = false,
  bool addOption = false,
}) => (
  choiceId: choiceId,
  itemId: itemId,
  isPrivate: isPrivate,
  addOption: addOption,
  opening: ++_openings,
);
