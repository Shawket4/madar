/// What the pricing matrix computes in the browser, as pure rules
/// (`pricing-availability-page.tsx`: `resolveCell`, `pristineDraft`,
/// `isDirty`, `planCell`, `firstInvalid`, `fmtNumberPlaceholder`, the target
/// builders). MENU-PRC-014..018, -025..029 and the area's computation 17.
library;

import 'dart:convert';

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:rust_bridge_dashboard/rules.dart' as rules;

import '../choices/choice_draft.dart' show ChoiceDraft;
import '../shared/menu_text.dart';

/// The four delivery channels a `branch_channel` override can name.
const List<String> pricingChannels = [
  'in_mall',
  'outside',
  'umbrella',
  'pickup',
];

/// An editable scope column: In-store (`branch`, [channel] null) or one
/// delivery channel (`branch_channel`).
typedef PricingCol = ({String? channel});

/// What can be set, start to end: at one branch, In-store and its channels;
/// with All branches ([branchId] null) the channels only. In-store is then the
/// menu's own price, and a channel's row is the organisation's: what it charges
/// at every branch that sets nothing of its own.
List<PricingCol> editableCols(String? branchId) => [
  if (branchId != null) (channel: null),
  for (final ch in pricingChannels) (channel: ch),
];

/// The column header key (`menu.pricing.col_*`).
String pricingColKey(PricingCol col) =>
    'menu.pricing.col_${col.channel ?? 'in_store'}';

/// `colId`: `in_store` or `channel:<channel>`.
String pricingColId(PricingCol col) =>
    col.channel == null ? 'in_store' : 'channel:${col.channel}';

/// `cellKey`: one cell per target × editable scope across the whole page.
String pricingCellKey(PricingCol col, String targetId) =>
    '$targetId|${pricingColId(col)}';

/// What the server stores for a target at one scope.
typedef RawOverride = ({int? price, bool? isAvailable});

const RawOverride emptyRaw = (price: null, isAvailable: null);

/// One priceable target (a size or an add-on) with every row that says something
/// about it (`RowTarget`).
class PricingTarget {
  PricingTarget({
    required this.targetType,
    required this.targetId,
    required this.catalogPrice,
    int? inherited,
    required this.branch,
    required this.byChannel,
    this.allBranches = const {},
    this.isCombo = false,
    bool? branchAvailable,
  }) : inherited = inherited ?? catalogPrice,
       branchAvailable = branchAvailable ?? branch.isAvailable ?? true;

  /// `menu_item_size` or `modifier_option`.
  final String targetType;
  final String targetId;

  /// The catalog price in piastres (the size's price / the add-on's default).
  final int catalogPrice;

  /// What its cells inherit with no override here: a size's [unitPrice] (an
  /// inactive size falls back to the item's lowest, as on the till); else
  /// [catalogPrice].
  final int inherited;

  /// The branch's own row (nothing with All branches).
  final RawOverride branch;

  /// The rows this page edits per channel: the branch's, or with All branches
  /// the organisation's.
  final Map<String, RawOverride> byChannel;

  /// The organisation's row per channel, under a branch's (empty with All
  /// branches).
  final Map<String, RawOverride> allBranches;

  /// A combo has one price on every channel: no box for a channel's.
  final bool isCombo;

  /// Whether it sells at the branch: for a size, whether the ITEM does (any
  /// size off takes the item off, on the till and online); for an add-on,
  /// itself.
  final bool branchAvailable;

  /// Whether it has its own availability switch: an add-on does, a size's
  /// item has it.
  bool get ownSwitch => targetType == 'modifier_option';

  /// Whether [col] holds a price box.
  bool hasPrice(PricingCol col) => !isCombo || col.channel == null;

  ResolvedCell resolve(PricingCol col) => resolveCell(
    col,
    inherited,
    branch,
    byChannel[col.channel] ?? emptyRaw,
    // An item's channel switch for all branches is not something its menus
    // read yet; an add-on's is.
    all: switch (allBranches[col.channel]) {
      final a? when ownSwitch => a,
      final a? => (price: a.price, isAvailable: null),
      null => emptyRaw,
    },
    branchAvailable: branchAvailable,
  );
}

/// A size as `madar_catalog::price::unit_price` reads it (`PricedSize`).
typedef PricedSize = ({
  String label,
  int? price,
  bool isActive,
  int? branchPrice,
});

/// What one unit costs at [label] as the server and the till price it:
/// madar-catalog's `unit_price` over the sizes as its `ItemView`. Null when
/// no active size has a price.
int? unitPrice(List<PricedSize> sizes, String? label, [int? itemBranchPrice]) =>
    rules.unitPrice(
      itemJson: jsonEncode({
        'id': '',
        'branch_price': itemBranchPrice,
        'sizes': [
          for (final s in sizes)
            {
              'label': s.label,
              'price': s.price,
              'is_active': s.isActive,
              'branch_price': s.branchPrice,
            },
        ],
      }),
      sizeLabel: label,
    );

/// Where a price comes from when its own place sets none.
enum PriceFrom {
  branch('menu.pricing.branchPrice'),
  all('menu.pricing.allBranchesPrice'),
  catalog('menu.pricing.catalogPrice');

  const PriceFrom(this.labelKey);

  final String labelKey;
}

/// One editable cell resolved (`ResolvedCell`).
class ResolvedCell {
  const ResolvedCell({
    required this.effectivePrice,
    required this.priceExplicit,
    required this.priceFrom,
    required this.availEffective,
    required this.availExplicit,
    required this.hadOverride,
    required this.availInherited,
  });

  /// Piastres; always resolves.
  final int effectivePrice;

  /// This scope sets the price.
  final bool priceExplicit;

  /// Whose price it follows with none here.
  final PriceFrom priceFrom;
  final bool availEffective;
  final bool availExplicit;

  /// Any row exists at this scope (Save deletes it when cleared).
  final bool hadOverride;

  /// What the cell would show with no row at this scope: the branch's for a
  /// channel, available for In-store. What the switch is compared with, so
  /// "show" on a channel the branch hides is written (MENU-PRC-029).
  final bool availInherited;
}

/// `resolveCell`, in the server's order: branch and channel, then branch, then
/// the channel at all branches ([all]), then the menu's own price; price and
/// availability independently.
ResolvedCell resolveCell(
  PricingCol col,
  int catalog,
  RawOverride branch,
  RawOverride channel, {
  RawOverride all = emptyRaw,
  bool? branchAvailable,
}) {
  if (col.channel == null) {
    return ResolvedCell(
      effectivePrice: branch.price ?? catalog,
      priceExplicit: branch.price != null,
      priceFrom: PriceFrom.catalog,
      availEffective: branch.isAvailable ?? true,
      availExplicit: branch.isAvailable != null,
      hadOverride: branch.price != null || branch.isAvailable != null,
      availInherited: true,
    );
  }
  final sells =
      (branchAvailable ?? true) &&
      (branch.isAvailable ?? all.isAvailable ?? true);
  return ResolvedCell(
    effectivePrice: channel.price ?? branch.price ?? all.price ?? catalog,
    priceExplicit: channel.price != null,
    priceFrom: branch.price != null
        ? PriceFrom.branch
        : all.price != null
        ? PriceFrom.all
        : PriceFrom.catalog,
    availEffective: channel.isAvailable ?? sells,
    availExplicit: channel.isAvailable != null,
    hadOverride: channel.price != null || channel.isAvailable != null,
    availInherited: sells,
  );
}

/// A cell's unsaved edit: the price as typed in pounds ("" = inherit) and
/// the availability toggle.
typedef DraftCell = ({String price, bool available});

/// `pristineDraft`: the typed price only when explicit here (`String(egp)`),
/// the effective availability.
DraftCell pristineDraft(ResolvedCell r) => (
  price: r.priceExplicit ? jsNumberText(piastresToEgp(r.effectivePrice)) : '',
  available: r.availEffective,
);

/// `isDirty`: the draft differs from what the server resolves.
bool isDirtyCell(DraftCell d, ResolvedCell r) {
  final base = pristineDraft(r);
  return d.price.trim() != base.price.trim() || d.available != base.available;
}

/// What "Remove override" (the × on a price) stages: the price goes back to
/// inherited, and an add-on's switch with it (a size's switch is its item's).
/// Save then deletes the row, unless the size is still hidden there.
DraftCell clearedDraft(PricingTarget t, ResolvedCell r, DraftCell now) =>
    (price: '', available: t.ownSwitch ? r.availInherited : now.available);

/// `fmtNumberPlaceholder`: the effective price in pounds, an integer or up to
/// two decimals with trailing zeros dropped.
String pricePlaceholder(int piastres) {
  final egp = piastresToEgp(piastres);
  if (egp == egp.truncateToDouble()) return egp.toInt().toString();
  return egp.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
}

/// The pounds typed, or NaN when not a number (`parseFloat`).
double typedEgp(String price) => jsParseFloat(price.trim());

/// A typed price Save refuses: not a number, or below zero.
bool invalidPrice(String price) {
  final s = price.trim();
  if (s.isEmpty) return false;
  final egp = typedEgp(s);
  return !egp.isFinite || egp < 0;
}

/// One dirty cell ready for Save (`PendingCell`).
class PendingCell {
  const PendingCell({
    required this.key,
    required this.col,
    required this.target,
    required this.draft,
    required this.resolved,
    required this.label,
  });

  final String key;
  final PricingCol col;
  final PricingTarget target;
  final DraftCell draft;
  final ResolvedCell resolved;

  /// The item or add-on name, for the invalid-price toast.
  final String label;
}

/// `firstInvalid`: the label of the first cell with a bad price.
String? firstInvalidLabel(Iterable<PendingCell> cells) {
  for (final c in cells) {
    if (invalidPrice(c.draft.price)) return c.label;
  }
  return null;
}

/// The write one pending cell needs (`planCell`): PUT the row, DELETE it,
/// or nothing.
typedef CellPlan = ({bool put, PriceOverrideRequest body});

/// `planCell`, with the null convention: a blank price is null, else piastres;
/// availability is null where it is what the cell inherits, else the value
/// itself (hidden here, or shown here though the branch hides it). PUT when a
/// price or an availability is set; else DELETE when a row existed; else
/// nothing.
///
/// [branchId] null = All branches: the organisation's `channel` row.
CellPlan? planCell(PendingCell cell, String? branchId) {
  final inStore = cell.col.channel == null;
  final s = cell.draft.price.trim();
  int? price;
  if (s.isNotEmpty) {
    final egp = typedEgp(s);
    if (!egp.isFinite || egp < 0) return null;
    price = egpToPiastres(egp);
  }
  final shown = cell.draft.available;
  final available = shown == cell.resolved.availInherited ? null : shown;
  PriceOverrideRequest body(int? p, bool? a) => PriceOverrideRequest(
    scope: branchId == null
        ? 'channel'
        : inStore
        ? 'branch'
        : 'branch_channel',
    branchId: branchId,
    channel: cell.col.channel,
    targetType: cell.target.targetType,
    targetId: cell.target.targetId,
    price: p,
    isAvailable: a,
    explicitNulls: const {'price', 'is_available', 'channel', 'branch_id'},
  );
  if (price != null || available != null) {
    return (put: true, body: body(price, available));
  }
  if (cell.resolved.hadOverride) return (put: false, body: body(null, null));
  return null;
}

/// The size targets of one item at [branchId] (null = for all branches), from
/// its studio aggregate (`useItemSizeTargets`): every size by `sort`, inactive
/// ones too (MENU-PRC-033).
List<(SizeOut, PricingTarget)> sizeTargets(
  StudioAggregate studio,
  String? branchId, {
  bool isCombo = false,
}) {
  final sizes = [...studio.sizes]..sort((a, b) => a.sort - b.sort);
  final branch = studio.availability.branches
      .where((b) => b.branchId == branchId)
      .firstOrNull;
  final org = studio.availability.channels;
  final branchBySize = {for (final r in branch?.sizes ?? []) r.sizeId: r};
  Map<String, RawOverride> perChannel(
    List<ChannelOverrideOut>? rows,
    String sizeId,
  ) => {
    for (final ch in rows ?? const <ChannelOverrideOut>[])
      if (pricingChannels.contains(ch.channel))
        for (final r in ch.sizes)
          if (r.sizeId == sizeId)
            ch.channel: (price: r.price, isAvailable: r.isAvailable),
  };
  final sells = !sizes.any((s) => branchBySize[s.id]?.isAvailable == false);
  final priced = [
    for (final s in sizes)
      (label: s.label, price: s.price, isActive: s.isActive, branchPrice: null),
  ];
  return [
    for (final size in sizes)
      (
        size,
        PricingTarget(
          targetType: 'menu_item_size',
          targetId: size.id,
          catalogPrice: size.price,
          inherited: unitPrice(priced, size.label) ?? size.price,
          branch: (
            price: branchBySize[size.id]?.price,
            isAvailable: branchBySize[size.id]?.isAvailable,
          ),
          branchAvailable: sells,
          byChannel: perChannel(
            branchId == null ? org : branch?.channels,
            size.id,
          ),
          allBranches: branchId == null ? const {} : perChannel(org, size.id),
          isCombo: isCombo,
        ),
      ),
  ];
}

/// Channel → add-on id → a row.
typedef ChannelRows = Map<String, Map<String, RawOverride>>;

/// What the organisation says for each add-on at every branch, by channel: its
/// choices hold it (`prices`).
ChannelRows allBranchesRows(Iterable<ChoiceDraft> choices) {
  final out = {for (final ch in pricingChannels) ch: <String, RawOverride>{}};
  for (final c in choices) {
    for (final p in c.prices) {
      if (p.branchId != null) continue;
      out[p.channel]?[p.optionId] = (
        price: p.price,
        isAvailable: p.isAvailable,
      );
    }
  }
  return out;
}

/// The target of the add-on [id] at the menu price [price]: at a branch its
/// [branch] row and its channel rows ([here]) over the organisation's
/// ([everywhere]); with All branches ([branchId] null) the organisation's.
PricingTarget optionTarget(
  String id,
  int price, {
  required String? branchId,
  required Map<String, RawOverride> branch,
  required ChannelRows here,
  required ChannelRows everywhere,
}) {
  Map<String, RawOverride> of(ChannelRows rows) => {
    for (final ch in pricingChannels) ch: ?rows[ch]?[id],
  };
  return PricingTarget(
    targetType: 'modifier_option',
    targetId: id,
    catalogPrice: price,
    branch: branchId == null ? emptyRaw : branch[id] ?? emptyRaw,
    byChannel: of(branchId == null ? everywhere : here),
    allBranches: branchId == null ? const {} : of(everywhere),
  );
}

/// One option row of the By choice view: the name as shown and its
/// catalogue price in piastres.
typedef ByChoiceOption = ({String id, String name, int price});

/// A choice's heading and its options; [key] is the choice id, or `other`.
typedef ByChoiceGroup = ({
  String key,
  String name,
  List<ByChoiceOption> options,
});

/// The key of the last group, for options that belong to no choice.
const String byChoiceOtherKey = 'other';

/// Pure grouping: [choices] in their order (each with its options in theirs),
/// then the catalogue's options no choice holds under [otherLabel]. A
/// catalogue entry gives the option's name and price (the flat list's), else
/// the choice's own; a switched-off option the catalogue does not list is
/// dropped; a choice left with none is not shown.
List<ByChoiceGroup> groupByChoice(
  List<ChoiceDraft> choices,
  List<({String id, String name, int price})> catalog,
  String lang,
  String otherLabel,
) {
  final ar = lang.startsWith('ar');
  final byId = {for (final c in catalog) c.id: c};
  final seen = <String>{};
  final groups = <ByChoiceGroup>[];
  for (final c in choices) {
    final options = <ByChoiceOption>[];
    for (final o in c.options) {
      final listed = byId[o.id];
      if (listed == null && !o.isActive) continue;
      if (!seen.add(o.id)) continue;
      final own = ar && (o.nameAr?.isNotEmpty ?? false) ? o.nameAr! : o.name;
      options.add((
        id: o.id,
        name: listed?.name ?? own,
        price: listed?.price ?? o.price,
      ));
    }
    if (options.isEmpty) continue;
    groups.add((
      key: c.id ?? c.name,
      name: ar && (c.nameAr?.isNotEmpty ?? false) ? c.nameAr! : c.name,
      options: options,
    ));
  }
  final rest = [
    for (final c in catalog)
      if (!seen.contains(c.id)) (id: c.id, name: c.name, price: c.price),
  ];
  if (rest.isNotEmpty) {
    groups.add((key: byChoiceOtherKey, name: otherLabel, options: rest));
  }
  return groups;
}

/// The groups whose name, or whose options' names, hold [q] (the search box).
List<ByChoiceGroup> filterByChoice(List<ByChoiceGroup> groups, String q) {
  final needle = q.trim().toLowerCase();
  if (needle.isEmpty) return groups;
  return [
    for (final g in groups)
      if (g.name.toLowerCase().contains(needle))
        g
      else if ([
            for (final o in g.options)
              if (o.name.toLowerCase().contains(needle)) o,
          ]
          case final hit when hit.isNotEmpty)
        (key: g.key, name: g.name, options: hit),
  ];
}

/// The dirty cells of [targets] (`collectPending`).
List<PendingCell> collectPending(
  Iterable<PricingTarget> targets,
  String label,
  Map<String, DraftCell> drafts,
  List<PricingCol> cols,
) => [
  for (final t in targets)
    for (final col in cols)
      if (drafts[pricingCellKey(col, t.targetId)] case final d?)
        if (isDirtyCell(d, t.resolve(col)))
          PendingCell(
            key: pricingCellKey(col, t.targetId),
            col: col,
            target: t,
            draft: d,
            resolved: t.resolve(col),
            label: label,
          ),
];
