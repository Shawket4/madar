/// The inspector: what is selected and what can be changed about it — the
/// web's `properties-panel.tsx` and `table-history.tsx` (SELL-FLR-057 –
/// 072, -084).
///
/// Blueprint only: label, seats, shape, rotation. Live status belongs to the
/// POS, so there is no status setter here; the one READING beside the table
/// is who sits there now and what it has done in the last 30 days.
library;

import 'package:dashboard_api/dashboard_api.dart' hide Column;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/customer_link.dart';
import '../shared/invalidate.dart';
import 'floor_dialogs.dart' show parseSeats;
import 'floor_providers.dart';
import 'floor_util.dart';
import '../shared/error_text.dart';

class FloorInspector extends ConsumerWidget {
  const FloorInspector({
    required this.tables,
    required this.all,
    required this.sections,
    required this.editable,
    this.canEdit = true,
    required this.geoOf,
    required this.onRotate,
    required this.adoptToken,
    this.sittingNow,
    super.key,
  });

  /// The selected tables visible in the current area.
  final List<FloorTable> tables;

  /// Every table of the branch, whatever its area.
  final List<FloorTable> all;
  final List<FloorSection> sections;
  final bool editable;

  /// Whether they may unlock at all (`floor.layout.edit`).
  final bool canEdit;
  final GeoItem Function(FloorTable) geoOf;

  /// Rotate every selected table by a step (one undo step, autosaved).
  final ValueChanged<double> onRotate;

  /// Hands a PATCH's new `updated_at` to the layout autosave's guard.
  final void Function(String id, DateTime updatedAt) adoptToken;

  /// The open bill at the one selected table that names its customer.
  final OpenTicketView? sittingNow;

  /// Blueprint patch — label / seats / shape / joins. Not geometry, never
  /// status. False when it was refused (said).
  Future<bool> _patch(
    BuildContext context,
    WidgetRef ref,
    FloorTable table,
    UpdateFloorTableRequest body,
  ) async {
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    try {
      final row = await ref
          .read(apiProvider)
          .reservations
          .updateFloorTable(id: table.id, body: body);
      adoptToken(row.id, row.updatedAt);
      bus.invalidate(SellInvalidate.floor);
      return true;
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, sellErrorText(e, t));
      return false;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final meta = DashType.meta.copyWith(color: c.textSecondary);
    if (tables.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(Space.lg),
        child: Text(
          t(
            editable
                ? 'floor.selectHint'
                : canEdit
                ? 'floor.lockedHint'
                : 'floor.lockedReadOnly',
          ),
          style: meta,
        ),
      );
    }
    final single = tables.length == 1 ? tables.single : null;
    final seatsTotal = tables.fold<int>(0, (s, tb) => s + tb.seats);
    final g = single == null ? null : geoOf(single);
    final hairline = BorderSide(color: c.hairline);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(Space.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.md,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                spacing: Space.sm,
                children: [
                  Expanded(
                    child: MadarClippedText(
                      single?.label ??
                          t('floor.selectedCount', count: tables.length),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DashType.bodyStrong.copyWith(color: c.textPrimary),
                    ),
                  ),
                  Text(t('floor.seatsTotal', count: seatsTotal), style: meta),
                ],
              ),
              if (single != null && g != null) ...[
                _LabelSeatsRow(
                  key: ValueKey('floor-label-seats-${single.id}'),
                  table: single,
                  enabled: editable,
                  onPatch: (body) => _patch(context, ref, single, body),
                ),
                _Labelled(
                  label: t('floor.shape'),
                  child: DashSegmentedControl<String>(
                    semanticLabel: t('floor.shape'),
                    expand: true,
                    enabled: editable,
                    value: single.shape,
                    options: [
                      DashOption(value: 'rect', label: t('floor.shapeRect')),
                      DashOption(
                        value: 'circle',
                        label: t('floor.shapeCircle'),
                      ),
                    ],
                    onChanged: (s) {
                      if (s == single.shape) return;
                      _patch(
                        context,
                        ref,
                        single,
                        UpdateFloorTableRequest(shape: s),
                      );
                    },
                  ),
                ),
                _JoinsField(
                  key: ValueKey('floor-joins-${single.id}'),
                  table: single,
                  all: all,
                  enabled: editable,
                  onSave: (ids) => _patch(
                    context,
                    ref,
                    single,
                    UpdateFloorTableRequest(joinsWith: ids),
                  ),
                ),
                Text(
                  '${jsRoundInt(g.x)}, ${jsRoundInt(g.y)} · '
                  '${jsRoundInt(g.w)}×${jsRoundInt(g.h)}',
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.start,
                  style: meta.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                // Which area a table belongs to is shown, not chosen.
                Text(
                  sections
                          .where((s) => s.id == single.sectionId)
                          .firstOrNull
                          ?.name ??
                      t('floor.unassigned'),
                  style: meta,
                ),
              ] else
                Text(t('floor.multiHint'), style: meta),
              DecoratedBox(
                decoration: BoxDecoration(border: Border(top: hairline)),
                child: Padding(
                  padding: const EdgeInsets.only(top: Space.md),
                  child: Row(
                    children: [
                      Expanded(child: Text(t('floor.rotation'), style: meta)),
                      DashIconButton(
                        icon: 'rotate-ccw',
                        semanticLabel: t('floor.rotateCcw'),
                        variant: DashButtonVariant.outline,
                        iconSize: IconSize.xs,
                        onPressed: editable
                            ? () => onRotate(-kRotationStep)
                            : null,
                      ),
                      SizedBox(
                        width: Space.xxl + Space.sm,
                        child: Text(
                          g == null
                              ? '—'
                              : '${jsRoundInt(normalizeAngle(g.rot))}°',
                          textAlign: TextAlign.center,
                          textDirection: TextDirection.ltr,
                          style: meta.copyWith(color: c.textPrimary),
                        ),
                      ),
                      DashIconButton(
                        icon: 'rotate-cw',
                        semanticLabel: t('floor.rotateCw'),
                        variant: DashButtonVariant.outline,
                        iconSize: IconSize.xs,
                        onPressed: editable
                            ? () => onRotate(kRotationStep)
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        if (single != null)
          if (sittingNow?.customerName case final name? when name.isNotEmpty)
            DecoratedBox(
              decoration: BoxDecoration(border: Border(top: hairline)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.lg),
                child: Row(
                  spacing: Space.md,
                  children: [
                    Text(
                      t('floor.sittingNow'),
                      style: DashType.body.copyWith(color: c.textSecondary),
                    ),
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: CustomerLink(
                          name: name,
                          customerId: sittingNow?.customerId,
                          style: DashType.bodyMedium.copyWith(
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        if (single != null)
          DecoratedBox(
            decoration: BoxDecoration(border: Border(top: hairline)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.only(
                    start: Space.lg,
                    end: Space.lg,
                    top: Space.md,
                  ),
                  child: Text(
                    t('floor.history.title'),
                    style: DashType.bodyStrong.copyWith(color: c.textPrimary),
                  ),
                ),
                TableHistoryPanel(tableId: single.id),
              ],
            ),
          ),
      ],
    );
  }
}

/// The Seats field's width (`grid-cols-[1fr_72px]`).
const double _seatsWidth = Space.xxl * 2 + Space.sm;

class _Labelled extends StatelessWidget {
  const _Labelled({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: Space.xs,
    children: [
      ExcludeSemantics(
        child: Text(
          label,
          style: DashType.meta.copyWith(
            color: context.madarColors.textSecondary,
          ),
        ),
      ),
      child,
    ],
  );
}

/// Which tables can be pushed together with this one for a big party. Saved on
/// each tap, on both tables. Until the branch lists any pair the best fit
/// still joins any two tables of an area, and the host is told to check.
class _JoinsField extends ConsumerStatefulWidget {
  const _JoinsField({
    required this.table,
    required this.all,
    required this.enabled,
    required this.onSave,
    super.key,
  });

  final FloorTable table;
  final List<FloorTable> all;
  final bool enabled;
  final Future<bool> Function(List<String> ids) onSave;

  @override
  ConsumerState<_JoinsField> createState() => _JoinsFieldState();
}

class _JoinsFieldState extends ConsumerState<_JoinsField> {
  late List<String> _picked = _saved(widget);

  static List<String> _saved(_JoinsField w) => [
    for (final id in w.table.joinsWith ?? const <String>[])
      if (w.all.any((x) => x.id == id)) id,
  ];

  @override
  void didUpdateWidget(_JoinsField old) {
    super.didUpdateWidget(old);
    // The floor was read again: what the branch has wins.
    if (_saved(old).join(',') != _saved(widget).join(',')) {
      _picked = _saved(widget);
    }
  }

  Future<void> _save(Set<String> ids) async {
    final next = [...ids];
    setState(() => _picked = next);
    final kept = await widget.onSave(next);
    if (!kept && mounted) setState(() => _picked = _saved(widget));
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final others = [
      for (final x in widget.all)
        if (x.isActive && x.id != widget.table.id) x,
    ];
    if (others.isEmpty) return const SizedBox.shrink();
    // This area's own first: those stand nearest.
    final near = [
      for (final x in others)
        if (x.sectionId == widget.table.sectionId) x,
    ];
    final ordered = [...near, ...others.where((x) => !near.contains(x))];
    final note = DashType.meta.copyWith(
      color: context.madarColors.textSecondary,
    );
    final unlisted = widget.all.every((x) => x.joinsWith?.isEmpty ?? true);
    return _Labelled(
      label: t('floor.joins'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.xs,
        children: [
          // One row however many tables the branch has: who sits here now and
          // the last 30 days stay in view under it.
          DashMultiSelect<String>(
            key: ValueKey('floor-joins-pick-${widget.table.id}'),
            semanticLabel: t('floor.joins'),
            placeholder: '—',
            enabled: widget.enabled,
            options: [
              for (final x in ordered) DashOption(value: x.id, label: x.label),
            ],
            values: _picked.toSet(),
            onChanged: _save,
          ),
          if (unlisted) Text(t('floor.joinsNone'), style: note),
        ],
      ),
    );
  }
}

/// The label and Seats row. Seats takes a whole number from 0 to 99: anything
/// else (blank included) stays in the box, marked invalid, with
/// `floor.errSeats` under the row (the seats column is too narrow for a
/// sentence), and nothing is sent. Typing clears it (SELL-FLR-060).
class _LabelSeatsRow extends ConsumerStatefulWidget {
  const _LabelSeatsRow({
    required this.table,
    required this.enabled,
    required this.onPatch,
    super.key,
  });

  final FloorTable table;

  /// Locked means locked: neither changes.
  final bool enabled;
  final ValueChanged<UpdateFloorTableRequest> onPatch;

  @override
  ConsumerState<_LabelSeatsRow> createState() => _LabelSeatsRowState();
}

class _LabelSeatsRowState extends ConsumerState<_LabelSeatsRow> {
  bool _seatsInvalid = false;

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final table = widget.table;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xs,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.sm,
          children: [
            Expanded(
              child: _Labelled(
                label: t('floor.tableLabel'),
                child: _CommitInput(
                  key: ValueKey('floor-label-${table.id}'),
                  value: table.label,
                  semanticLabel: t('floor.tableLabel'),
                  enabled: widget.enabled,
                  onCommit: (v) {
                    if (v.trim().isEmpty) return;
                    widget.onPatch(UpdateFloorTableRequest(label: v.trim()));
                  },
                ),
              ),
            ),
            SizedBox(
              width: _seatsWidth,
              child: _Labelled(
                label: t('floor.seats'),
                child: _CommitInput(
                  key: ValueKey('floor-seats-${table.id}'),
                  value: '${table.seats}',
                  semanticLabel: t('floor.seats'),
                  enabled: widget.enabled,
                  number: true,
                  invalid: _seatsInvalid,
                  onDraft: () {
                    if (_seatsInvalid) setState(() => _seatsInvalid = false);
                  },
                  onCommit: (v) {
                    // Blank is not 0 here (the add form's zod reads it so).
                    final n = v.trim().isEmpty ? null : parseSeats(v);
                    setState(() => _seatsInvalid = n == null);
                    if (n != null) {
                      widget.onPatch(UpdateFloorTableRequest(seats: n));
                    }
                  },
                ),
              ),
            ),
          ],
        ),
        if (_seatsInvalid)
          Semantics(
            liveRegion: true,
            child: Text(
              t('floor.errSeats'),
              style: DashType.meta.copyWith(
                color: context.madarColors.errorText,
              ),
            ),
          ),
      ],
    );
  }
}

/// A field that keeps its own draft and commits on blur or Enter, when
/// changed (`CommitInput`). A new [value] from the server replaces the draft.
class _CommitInput extends StatefulWidget {
  const _CommitInput({
    required this.value,
    required this.onCommit,
    required this.semanticLabel,
    this.enabled = true,
    this.number = false,
    this.invalid = false,
    this.onDraft,
    super.key,
  });

  final String value;
  final ValueChanged<String> onCommit;
  final String semanticLabel;
  final bool enabled;
  final bool number;
  final bool invalid;

  /// Every keystroke (e.g. to clear an error).
  final VoidCallback? onDraft;

  @override
  State<_CommitInput> createState() => _CommitInputState();
}

class _CommitInputState extends State<_CommitInput> {
  late String _draft = widget.value;

  /// What was last committed: Enter also blurs the field here, and that
  /// blur must not send the same draft twice.
  String? _sent;

  @override
  void didUpdateWidget(_CommitInput old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) {
      _draft = widget.value;
      _sent = null;
    }
  }

  void _commit() {
    if (_draft == widget.value || _draft == _sent) return;
    _sent = _draft;
    widget.onCommit(_draft);
  }

  @override
  Widget build(BuildContext context) => DashTextInput(
    value: _draft,
    semanticLabel: widget.semanticLabel,
    enabled: widget.enabled,
    invalid: widget.invalid,
    keyboardType: widget.number ? TextInputType.number : null,
    textDirection: widget.number ? TextDirection.ltr : null,
    onChanged: (v) {
      setState(() => _draft = v);
      widget.onDraft?.call();
    },
    onSubmitted: (_) => _commit(),
    onFocusChange: (focused) {
      // Back in the field: a failed save may be sent again.
      if (focused) _sent = null;
      if (!focused) _commit();
    },
  );
}

/// A stay, not a timestamp: `42m` · `1h 05m`; "—" under a minute.
String _stay(DashFormat fmt, int minutes) =>
    minutes < 1 ? '—' : fmt.fmtElapsedMs(minutes * 60000);

/// A table's figures, then what happened — the last 30 days
/// (`TableHistory`, SELL-FLR-067 – 072).
class TableHistoryPanel extends ConsumerWidget {
  const TableHistoryPanel({required this.tableId, super.key});

  final String tableId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final q = ref.watch(floorTableHistoryProvider(tableId));
    final quiet = DashType.meta.copyWith(color: c.textSecondary);
    if (q.awaitingFirst) {
      return const Padding(
        padding: EdgeInsets.all(Space.lg),
        child: Column(
          spacing: Space.sm,
          children: [
            DashSkeleton(height: _figureHeight),
            DashSkeleton(height: _figureHeight),
          ],
        ),
      );
    }
    final data = q.value;
    if (data == null || (q.hasError && !q.retrying)) {
      return Padding(
        padding: const EdgeInsets.all(Space.lg),
        child: Text(t('floor.history.failed'), style: quiet),
      );
    }
    if (data.sittings.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(Space.lg),
        child: Text(t('floor.history.empty'), style: quiet),
      );
    }
    // Turns ride the wire ×100; one decimal is as far as one is read.
    final turns = fmt.fmtNumber(
      data.turnsPerDayX100 / 100,
      const NumberOptions(minimumFractionDigits: 1, maximumFractionDigits: 1),
    );
    Widget figure(String label, String value) => Expanded(
      child: Container(
        padding: const EdgeInsets.all(Space.md),
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(Radii.md),
          border: Border.all(color: c.hairline),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.xs,
          children: [
            Text(label, style: quiet),
            // A long sum shrinks to fit rather than being cut.
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                value,
                maxLines: 1,
                style: DashType.monoStrong.copyWith(
                  fontSize: 18,
                  color: c.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.all(Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          Column(
            spacing: Space.sm,
            children: [
              Row(
                spacing: Space.sm,
                children: [
                  figure(
                    t('floor.history.takings'),
                    fmt.fmtMoney(data.totalMinor),
                  ),
                  figure(
                    t('floor.history.avgBill'),
                    fmt.fmtMoney(data.averageBillMinor),
                  ),
                ],
              ),
              Row(
                spacing: Space.sm,
                children: [
                  figure(
                    t('floor.history.avgStay'),
                    _stay(fmt, data.averageMinutes),
                  ),
                  figure(t('floor.history.turns'), turns),
                ],
              ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: Space.xs),
                child: Text(
                  t('floor.history.bills'),
                  style: DashType.bodyStrong.copyWith(color: c.textPrimary),
                ),
              ),
              for (final (i, s) in data.sittings.indexed)
                _SittingRow(sitting: s, last: i == data.sittings.length - 1),
            ],
          ),
        ],
      ),
    );
  }
}

/// A figure tile's height while loading (`h-16`).
const double _figureHeight = Space.xxl * 2;

class _SittingRow extends ConsumerWidget {
  const _SittingRow({required this.sitting, required this.last});

  final TableSitting sitting;
  final bool last;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final s = sitting;
    final name = s.customerName?.trim();
    final who = (name == null || name.isEmpty) ? (s.ticketRef ?? '—') : name;
    final covers = s.guestCount ?? 0;
    final line = [
      _stay(fmt, s.minutes),
      if (covers > 0) t('floor.history.covers', count: covers),
    ].join(' · ');
    final total = s.totalAmount;
    // A live bill is still open (a bill marked ready is live too); any other
    // bill without money was voided.
    final live = s.status == 'open' || s.status == 'ready';
    return Container(
      padding: const EdgeInsets.symmetric(vertical: Space.sm),
      decoration: BoxDecoration(
        border: last ? null : Border(bottom: BorderSide(color: c.hairline)),
      ),
      child: Row(
        spacing: Space.md,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (name != null && name.isNotEmpty)
                  CustomerLink(name: name, customerId: s.customerId)
                else
                  MadarClippedText(
                    who,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DashType.body.copyWith(color: c.textPrimary),
                  ),
                Text(
                  line,
                  style: DashType.meta.copyWith(color: c.textSecondary),
                ),
              ],
            ),
          ),
          if (total == null)
            DashStatusPill(
              label: t(
                live ? 'floor.history.stillOpen' : 'floor.history.voided',
              ),
              tone: live ? DashTone.accent : DashTone.danger,
              small: true,
            )
          else
            Text(
              fmt.fmtMoney(total),
              style: DashType.mono.copyWith(color: c.textPrimary),
            ),
        ],
      ),
    );
  }
}
