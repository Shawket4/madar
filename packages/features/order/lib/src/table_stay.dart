// How long a party has its table: until when, how far past it, who needs it
// next, and "Staying longer".
//
// The core works all of it out (`madar_stay`, the same rule on the server and
// every till); this file shows the answer and sends what staff say. A longer
// stay moves and cancels nothing: it only makes the estimate honest.
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// "Until 10:20 PM", "Over by 10 min", "Needed by 08:00 PM", and the button.
class TableStayCard extends StatelessWidget {
  const TableStayCard({
    required this.table,
    required this.word,
    required this.onLonger,
    this.timeOf,
    super.key,
  });

  final FloorTableStateView table;
  final String Function(String key) word;
  final String Function(String rfc3339)? timeOf;
  final VoidCallback onLonger;

  @override
  Widget build(BuildContext context) {
    final t = table;
    final until = t.plannedEndAt == null ? null : timeOf?.call(t.plannedEndAt!);
    return MadarCard(
      key: const ValueKey('floor.stay'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (until != null)
                Text(
                  word('tables.until').replaceAll('{time}', until),
                  style: MadarType.body.copyWith(
                    color: context.madarColors.textPrimary,
                  ),
                ),
              if (t.overBy case final s?)
                MadarStatusPill(
                  MadarStatus(
                    s,
                    tone: MadarTone.warning,
                    glyph: MadarGlyph.clock,
                  ),
                ),
              if (t.neededBy case final s?)
                MadarStatusPill(
                  MadarStatus(
                    s,
                    tone: MadarTone.warning,
                    glyph: MadarGlyph.calendar,
                  ),
                ),
            ],
          ),
          MadarButton(
            key: const ValueKey('floor.action.stay'),
            label: word('tables.stay_longer'),
            glyph: MadarGlyph.clock,
            variant: MadarButtonVariant.secondary,
            onTap: onLonger,
          ),
        ],
      ),
    );
  }
}

/// What staff said about how long a party stays.
sealed class StayAnswer {
  const StayAnswer();
}

/// So many minutes more than expected.
class StayMinutes extends StayAnswer {
  const StayMinutes(this.minutes);
  final int minutes;
}

/// Until this instant, one of the core's `stayTimes`.
class StayUntil extends StayAnswer {
  const StayUntil(this.at);
  final String at;
}

/// Back to the usual estimate.
class StayUsual extends StayAnswer {
  const StayUsual();
}

/// Asks how much longer they stay. Null: closed, nothing said.
Future<StayAnswer?> showStaySheet(
  BuildContext context, {
  required FloorTableStateView table,
  required List<StayTimeView> times,
  required String Function(String key) word,
}) => showMadarSheet<StayAnswer>(
  context,
  size: SheetSize.hug,
  maxWidth: Responsive.sheetCompactMaxWidth,
  builder: (sheet) {
    void say(StayAnswer a) => Navigator.of(sheet).maybePop(a);
    return SingleChildScrollView(
      padding: const EdgeInsetsDirectional.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Text(
            '${word('tables.stay_longer')} · ${MadarFormat.isolate(table.label)}',
            style: MadarType.h2.copyWith(color: sheet.madarColors.textPrimary),
          ),
          MadarButton(
            key: const ValueKey('stay.30'),
            label: word('tables.stay_30'),
            onTap: () => say(const StayMinutes(30)),
          ),
          MadarButton(
            key: const ValueKey('stay.60'),
            label: word('tables.stay_60'),
            variant: MadarButtonVariant.secondary,
            onTap: () => say(const StayMinutes(60)),
          ),
          if (times.isNotEmpty) ...[
            MadarSectionHeader(text: word('tables.stay_set_time')),
            Wrap(
              spacing: Space.sm,
              runSpacing: Space.sm,
              children: [
                for (final t in times)
                  MadarChip(
                    key: ValueKey('stay.at.${t.at}'),
                    label: t.label,
                    onTap: () => say(StayUntil(t.at)),
                  ),
              ],
            ),
          ],
          if (table.staySetAt != null)
            MadarButton(
              key: const ValueKey('stay.usual'),
              label: word('tables.stay_usual'),
              variant: MadarButtonVariant.ghost,
              onTap: () => say(const StayUsual()),
            ),
        ],
      ),
    );
  },
);
