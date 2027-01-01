/// How money goes back to a guest, or out of the shop: the Charge sheet's own
/// tiles and its own split, with nothing about taking money (no amount
/// received, no Exact, no change). The void, refund and pay-out sheets all use
/// this one.
library;

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/src/charge_strings.dart';
import 'package:feature_checkout/src/payment_ways.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// `NotifierProviderFamily` is not exported by flutter_riverpod itself.
import 'package:flutter_riverpod/misc.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// "InstaPay EGP 300.00 · Cash EGP 200.00": the ways money went, in words.
String moneyLegsText(MadarBridge bridge, List<MoneyLeg> legs, String currency) {
  String one(MoneyLeg l) {
    final way = bridge.paymentMethodLabel(code: l.method);
    final money = bridge.formatMoney(
      minor: l.amountMinor,
      currency: currency,
      signed: false,
    );
    // Each way keeps to itself: two with English names, side by side in an
    // Arabic line, ran together backwards.
    return MadarFormat.isolate('$way ${MadarFormat.isolate(money)}');
  }

  return legs.map(one).join(' · ');
}

/// The ways offered, and how [amountMinor] goes by them.
@immutable
class MoneyWays {
  /// Creates the state.
  const MoneyWays({
    this.methods = const [],
    this.amountMinor = 0,
    this.picked,
    this.split = false,
    this.amounts = const {},
    this.currency = '',
  });

  /// As the Charge sheet offers them; a method's id is its name on the wire.
  final List<PaymentMethodView> methods;

  /// All of it.
  final int amountMinor;

  /// The one way it goes; null while none is picked.
  final String? picked;
  final bool split;

  /// By the way's id, in a split.
  final Map<String, int> amounts;
  final String currency;

  /// What no way has yet, in a split.
  int get remaining =>
      amountMinor - amounts.values.fold<int>(0, (sum, a) => sum + a);

  /// The ways and what goes by each, or null while that is not settled.
  List<MoneyLeg>? get legs {
    if (amountMinor <= 0) return const [];
    if (split) {
      if (remaining != 0) return null;
      return [
        for (final m in methods)
          if ((amounts[m.id] ?? 0) > 0)
            MoneyLeg(method: m.id, amountMinor: amounts[m.id]!),
      ];
    }
    final one = picked;
    return one == null
        ? null
        : [MoneyLeg(method: one, amountMinor: amountMinor)];
  }

  /// Only cash leaves.
  bool get cashOnly =>
      legs?.every((l) => methods.any((m) => m.id == l.method && m.isCash)) ??
      false;

  MoneyWays _with({
    List<PaymentMethodView>? methods,
    int? amountMinor,
    String? Function()? picked,
    bool? split,
    Map<String, int>? amounts,
  }) => MoneyWays(
    methods: methods ?? this.methods,
    amountMinor: amountMinor ?? this.amountMinor,
    picked: picked == null ? this.picked : picked(),
    split: split ?? this.split,
    amounts: amounts ?? this.amounts,
    currency: currency,
  );
}

/// The ways one sheet gives money back by. Keyed by the sheet, so two never
/// share a pick.
class MoneyWaysNotifier extends Notifier<MoneyWays> {
  /// Creates the notifier.
  MoneyWaysNotifier(this.sheet);

  /// The sheet's own key.
  final String sheet;

  late final SplitLegs _legs = SplitLegs(() => ref.read(bridgeProvider));

  /// The person chose: what is suggested later no longer replaces it.
  bool _chosen = false;

  @override
  MoneyWays build() {
    // The language changed: the same ways, by their names in it. What was
    // picked and typed stays.
    ref.listen(localeGenerationProvider, (_, _) {
      if (state.methods.isEmpty) return;
      state = state._with(
        methods: _ways([
          for (final m in state.methods) MoneyLeg(method: m.id, amountMinor: 0),
        ]),
      );
    });
    return const MoneyWays();
  }

  List<String> get _ids => [for (final m in state.methods) m.id];

  /// Opens with [legs], the way the guest paid (or cash, for a pay-out). [used]
  /// names ways that are offered though switched off since: the sale's own.
  void start(List<MoneyLeg> legs, {List<String> used = const []}) {
    _chosen = false;
    _used = used;
    _act = null;
    state = MoneyWays(
      methods: _ways(legs),
      currency: ref.read(bridgeProvider).currentSession()?.currencyCode ?? '',
    );
    _take(legs);
  }

  /// Opens with the shop's cash.
  void startWithCash(int amountMinor) {
    start(const []);
    // A courier's cash is cash too: only the one the core marks is the shop's.
    bool ours(PaymentMethodView m) => m.shopCash ?? false;
    if (!state.methods.any(ours)) _offer(const ['cash']);
    final cash = state.methods.where(ours).firstOrNull;
    state = state._with(amountMinor: amountMinor, picked: () => cash?.id);
  }

  List<String> _used = const [];

  List<PaymentMethodView> _ways(List<MoneyLeg> legs) {
    try {
      return ref
          .read(bridgeProvider)
          .moneyWays(used: {..._used, for (final l in legs) l.method}.toList());
    } on MadarError {
      // None on this device: nothing is offered, and the sheet cannot send.
      return const [];
    }
  }

  void _offer(List<String> also) {
    _used = [..._used, ...also];
    state = state._with(methods: _ways(const []));
  }

  (String, String)? _act;

  /// The name of this press. The same one while [what] and the ways are the
  /// same, so a press again after a lost answer is one act; another once
  /// anything changed.
  String act(Object what) {
    final ways = [
      for (final l in state.legs ?? const <MoneyLeg>[])
        '${l.method}=${l.amountMinor}',
    ];
    final of = '$what|$ways';
    final had = _act;
    if (had != null && had.$1 == of) return had.$2;
    final act = ref.read(bridgeProvider).newAct();
    _act = (of, act);
    return act;
  }

  void _take(List<MoneyLeg> legs) {
    final missing = [
      for (final l in legs)
        if (!state.methods.any((m) => m.id == l.method)) l.method,
    ];
    if (missing.isNotEmpty) _offer(missing);
    final total = legs.fold<int>(0, (sum, l) => sum + l.amountMinor);
    final many = legs.length > 1;
    _legs.startWith([
      if (many)
        for (final l in legs) l.method,
    ]);
    state = state._with(
      amountMinor: total,
      split: many,
      picked: () => legs.length == 1 ? legs.single.method : state.picked,
      amounts: {
        if (many)
          for (final l in legs) l.method: l.amountMinor,
      },
    );
  }

  /// The amount changed, and [legs] is the way the guest paid for it. A person
  /// who chose keeps their choice: one way takes the new amount, a split's
  /// "rest" follows it.
  void suggest(List<MoneyLeg> legs) {
    if (!_chosen) return _take(legs);
    setAmount(legs.fold<int>(0, (sum, l) => sum + l.amountMinor));
  }

  /// The amount changed.
  void setAmount(int minor) {
    state = state._with(amountMinor: minor);
    if (!state.split) return;
    state = state._with(
      amounts: _legs.refill(ids: _ids, amounts: state.amounts, due: minor),
    );
  }

  /// All of it by [id].
  void pick(String id) {
    _chosen = true;
    state = state._with(picked: () => id);
  }

  /// One way, or several.
  void toggleSplit() {
    _chosen = true;
    _legs.clear();
    state = state._with(split: !state.split, amounts: const {});
  }

  /// [minor] by [id]; the one way still open takes the rest.
  void type(String id, int minor) {
    _chosen = true;
    state = state._with(
      amounts: _legs.typed(
        id,
        minor,
        ids: _ids,
        amounts: state.amounts,
        due: state.amountMinor,
      ),
    );
  }

  /// "Rest here".
  void restHere(String id) {
    _chosen = true;
    state = state._with(
      amounts: _legs.restHere(
        id,
        ids: _ids,
        amounts: state.amounts,
        due: state.amountMinor,
      ),
    );
  }
}

/// The ways of each sheet that gives money back or out.
final NotifierProviderFamily<MoneyWaysNotifier, MoneyWays, String>
moneyWaysProvider = NotifierProvider.autoDispose
    .family<MoneyWaysNotifier, MoneyWays, String>(MoneyWaysNotifier.new);

/// The tiles and the split. The sheet around it owns the amount and what is
/// done with it ([moneyWaysProvider] of the same [sheet]).
class MoneyGoesBack extends ConsumerStatefulWidget {
  /// Creates the block.
  const MoneyGoesBack({
    required this.sheet,
    required this.title,
    this.enabled = true,
    this.canSplit = true,
    this.onChanged,
    super.key,
  });

  /// The key of the sheet it is on.
  final String sheet;

  /// "How the money goes back", "Paid by".
  final String title;
  final bool enabled;

  /// Off where only one way is taken.
  final bool canSplit;

  /// Told that the person changed how the money goes.
  final VoidCallback? onChanged;

  @override
  ConsumerState<MoneyGoesBack> createState() => _MoneyGoesBackState();
}

class _MoneyGoesBackState extends ConsumerState<MoneyGoesBack> {
  /// Tells which surface this is ([madarKeysAreFor]); never takes the focus.
  final FocusNode _own = FocusNode(
    debugLabel: 'MoneyGoesBack',
    canRequestFocus: false,
    skipTraversal: true,
  );

  MoneyWaysNotifier get _ways =>
      ref.read(moneyWaysProvider(widget.sheet).notifier);

  @override
  void initState() {
    super.initState();
    if (madarOnDesktop) HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _own.dispose();
    super.dispose();
  }

  /// F1…: the ways, in the order their tiles stand, as on Charge.
  bool _onKey(KeyEvent event) {
    final n = madarFunctionKeyOf(event);
    if (n == null ||
        event is! KeyDownEvent ||
        !mounted ||
        !widget.enabled ||
        !madarKeysAreFor(context, _own)) {
      return false;
    }
    final s = ref.read(moneyWaysProvider(widget.sheet));
    if (!s.split && s.amountMinor > 0 && n <= s.methods.length) {
      _ways.pick(s.methods[n - 1].id);
      widget.onChanged?.call();
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    final s = ref.watch(moneyWaysProvider(widget.sheet));
    String t(String key) => chargeTr(bridge, key);
    return Focus(
      focusNode: _own,
      canRequestFocus: false,
      skipTraversal: true,
      child: IgnorePointer(
        ignoring: !widget.enabled,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.md,
          children: [
            MadarSectionHeader(text: widget.title),
            PaymentWays(
              methods: s.methods,
              selected: s.picked,
              split: s.split,
              canSplit: widget.canSplit && s.methods.length >= 2,
              tr: t,
              onSelect: (id) {
                _ways.pick(id);
                widget.onChanged?.call();
              },
              onToggleSplit: () {
                _ways.toggleSplit();
                widget.onChanged?.call();
              },
            ),
            if (s.split)
              SplitAllocator(
                methods: s.methods,
                amounts: s.amounts,
                remaining: s.remaining,
                currency: s.currency,
                remainingLabel: bridge.tr(key: 'order.split_remaining'),
                restLabel: t('charge.rest_here'),
                onAmount: (id, minor) {
                  _ways.type(id, minor);
                  widget.onChanged?.call();
                },
                onRest: (id) {
                  _ways.restHere(id);
                  widget.onChanged?.call();
                },
              ),
          ],
        ),
      ),
    );
  }
}
