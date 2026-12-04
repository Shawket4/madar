/// "Who's serving?" as one Charge sheet holds it: the person picked for the
/// whole order, or — once "Split by item" is open — the teller's answer line
/// by line and the view the core makes of it.
///
/// This holds state and asks the core; it decides nothing. Who has which
/// units after a tap, what is still without a person, the tip by person and
/// whether the tender may open are all the core's answers
/// (`serve_split_*`, madar-shared's rule underneath).
library;

import 'package:app_core/app_core.dart';
import 'package:feature_checkout/src/charge_target.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

const ServeDraft _noDraft = ServeDraft(lines: [], tips: []);

@immutable
class WhoServingState {
  const WhoServingState({
    this.picked,
    this.showMore = false,
    this.split = false,
    this.lines = const [],
    this.draft = _noDraft,
    this.view,
    this.divided = const {},
    this.tipMinor = 0,
  });

  /// The person tapped in the strip. Not split: the person the whole order is
  /// credited to. Split: the ACTIVE person, who gets the lines tapped next.
  /// Never preselected, never carried to another sheet or sale.
  final String? picked;

  /// Focused: the rest of the people are shown.
  final bool showMore;

  /// "Split by item" is open.
  final bool split;

  /// The sale's lines, as the core listed them when the split opened.
  final List<ServeLine> lines;

  /// The teller's answer so far.
  final ServeDraft draft;

  /// What the core makes of [draft]; null until the split is open.
  final ServeSplitView? view;

  /// The lines whose Divide counters are open.
  final Set<String> divided;

  /// The sale's tip, as the tender holds it.
  final int tipMinor;

  /// The question is answered: one person picked, or a split the core calls
  /// ready (every unit has a person and a shown tip row adds up).
  bool get answered => split ? (view?.ready ?? false) : picked != null;

  /// Who the sale names as `sold_by`: the picked person, or a split's lead.
  String? get soldBy => split ? view?.lead : picked;

  /// The split the money call carries; null when the order is one person's.
  ServeDraft? get serveSplit => split ? draft : null;

  WhoServingState _copy({
    String? Function()? picked,
    bool? showMore,
    bool? split,
    List<ServeLine>? lines,
    ServeDraft? draft,
    ServeSplitView? Function()? view,
    Set<String>? divided,
    int? tipMinor,
  }) => WhoServingState(
    picked: picked == null ? this.picked : picked(),
    showMore: showMore ?? this.showMore,
    split: split ?? this.split,
    lines: lines ?? this.lines,
    draft: draft ?? this.draft,
    view: view == null ? this.view : view(),
    divided: divided ?? this.divided,
    tipMinor: tipMinor ?? this.tipMinor,
  );
}

class WhoServingNotifier extends Notifier<WhoServingState> {
  @override
  WhoServingState build() => const WhoServingState();

  MadarBridge get _bridge => ref.read(bridgeProvider);

  /// Tap a person: the pick for the whole order, or the active person of a
  /// split.
  void pick(String userId) => state = state._copy(picked: () => userId);

  void toggleMore() => state = state._copy(showMore: !state.showMore);

  /// The sale is done (or the sheet is gone): its person goes with it.
  void clear() => state = const WhoServingState();

  /// The tender's tip changed: the tip row follows it.
  void setTip(int tipMinor) {
    if (tipMinor == state.tipMinor) return;
    state = state._copy(tipMinor: tipMinor);
    if (state.split) _refresh(state.draft);
  }

  /// Open "Split by item" over [target]'s lines, with the tip the tender
  /// holds now. Whoever was already tapped stays the active person.
  void openSplit(ChargeTarget target, {required int tipMinor}) {
    final bridge = _bridge;
    final lines = switch (target) {
      CartChargeTarget(:final tableId) => bridge.serveLinesCart(
        tableId: tableId,
      ),
      BillChargeTarget(:final ticket) => bridge.serveLinesTicket(
        ticketId: ticket.id,
      ),
      OnlineChargeTarget(:final order) => bridge.serveLinesDelivery(
        id: order.id,
      ),
    };
    state = state._copy(
      split: true,
      lines: lines,
      draft: _noDraft,
      divided: const {},
      tipMinor: tipMinor,
    );
    _refresh(_noDraft);
  }

  /// Back to one person for the whole order (the person still tapped).
  void closeSplit() => state = state._copy(
    split: false,
    draft: _noDraft,
    view: () => null,
    divided: const {},
  );

  /// Tap a line: every unit of it goes to the active person.
  void paint(String key) {
    final active = state.picked;
    if (active == null) return;
    _refresh(
      _bridge.serveSplitPaint(
        lines: state.lines,
        draft: state.draft,
        key: key,
        userId: active,
      ),
    );
  }

  /// "Rest to" the active person: every unit still without a person.
  void restToActive() {
    final active = state.picked;
    if (active == null) return;
    _refresh(
      _bridge.serveSplitRest(
        lines: state.lines,
        draft: state.draft,
        userId: active,
      ),
    );
  }

  /// Open or close a line's Divide counters.
  void toggleDivide(String key) {
    final divided = {...state.divided};
    if (!divided.remove(key)) divided.add(key);
    state = state._copy(divided: divided);
  }

  /// A Divide counter moved.
  void setUnits(String key, String userId, int units) => _refresh(
    _bridge.serveSplitSetUnits(
      lines: state.lines,
      draft: state.draft,
      key: key,
      userId: userId,
      units: units,
    ),
  );

  /// Add the active person to a divided line, as a counter at zero.
  void addActiveTo(String key) {
    final active = state.picked;
    if (active == null) return;
    setUnits(key, active, 0);
  }

  /// Take a person off a divided line.
  void removePerson(String key, String userId) => _refresh(
    _bridge.serveSplitRemovePerson(
      lines: state.lines,
      draft: state.draft,
      key: key,
      userId: userId,
    ),
  );

  /// The tip row: one person's amount.
  void setTipFor(String userId, int amountMinor) => _refresh(
    _bridge.serveSplitSetTip(
      lines: state.lines,
      draft: state.draft,
      tipMinor: state.tipMinor,
      userId: userId,
      amountMinor: amountMinor,
    ),
  );

  void _refresh(ServeDraft draft) {
    final view = _bridge.serveSplitView(
      lines: state.lines,
      draft: draft,
      tipMinor: state.tipMinor,
    );
    state = state._copy(draft: draft, view: () => view);
  }
}

/// One Charge sheet's answer to "Who's serving?". Lives and dies with the
/// sheet that watches it.
final NotifierProvider<WhoServingNotifier, WhoServingState> whoServingProvider =
    NotifierProvider.autoDispose(WhoServingNotifier.new);
