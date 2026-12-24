import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:staff_core/src/data.dart';
import 'package:staff_core/src/format.dart';
import 'package:staff_core/src/providers.dart';

/// Runs a core call and WAITS for the server's answer (B1). A refusal
/// (geofence, window, cap, "needs a connection"…) comes back as a toast in
/// the core's words and `false`, so the sheet that asked stays open with what
/// was typed; [ok] confirms a success only once the server has accepted it.
///
/// The [SaveArea] around [ref] waits with it: a second press there is not a
/// second bonus. [alone] is false only for an act that cannot be a second
/// press (another shift dragged while the last drag still saves).
Future<bool> attempt(
  WidgetRef ref,
  Future<void> Function() call, {
  String? ok,
  bool alone = true,
}) async {
  final toast = ref.read(toastProvider.notifier);
  final area = alone
      ? ref.context.findAncestorStateOfType<_SaveAreaState>()
      : null;
  assert(!alone || area != null, 'attempt() outside a SaveArea');
  if (area?._saving ?? false) return false;
  area?._wait(true);
  try {
    await runZoned(call, zoneValues: {DawamStore.awaitAnswerKey: true});
    if (ok != null) toast.show(ok, tone: ChipTone.success);
    return true;
  } on DawamError catch (e) {
    toast.show(loc(e), tone: ChipTone.danger);
    return false;
  } finally {
    area?._wait(false);
  }
}

/// Where one save runs at a time: a sheet, a card, a tab. While [attempt]
/// waits for the answer, everything in it is dimmed under a spinner and
/// takes no press.
class SaveArea extends StatefulWidget {
  const SaveArea({required this.child, super.key});

  final Widget child;

  @override
  State<SaveArea> createState() => _SaveAreaState();
}

class _SaveAreaState extends State<SaveArea> {
  bool _saving = false;

  void _wait(bool on) {
    if (mounted) setState(() => _saving = on);
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    children: [
      AbsorbPointer(
        absorbing: _saving,
        child: Opacity(
          opacity: _saving ? Opacities.disabled : 1,
          child: widget.child,
        ),
      ),
      if (_saving)
        const Positioned.fill(
          child: Center(child: CircularProgressIndicator()),
        ),
    ],
  );
}

/// The kit's sheet with a title and a close tile, following the core while
/// it is open so what it shows never goes stale. A [refreshable] sheet (a
/// list: the inbox, the payslips) is pulled to refresh like a tab.
Future<T?> showDawamSheet<T>(
  BuildContext context, {
  required String title,
  required Widget Function(BuildContext, WidgetRef, DawamStore) builder,
  SheetSize size = SheetSize.hug,
  bool refreshable = false,
}) => showMadarSheet<T>(
  context,
  size: size,
  builder: (ctx) {
    final sheet = SingleChildScrollView(
      physics: refreshable ? MadarRefresh.physics : null,
      padding: const EdgeInsetsDirectional.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: MadarType.h3)),
              MadarGlyphTile(
                glyph: MadarGlyph.close,
                semanticLabel: tr('common.close'),
                onTap: () => Navigator.of(ctx).maybePop(),
              ),
            ],
          ),
          // The close tile stays outside: a slow save locks nobody in.
          SaveArea(
            child: Consumer(
              builder: (ctx, ref, _) =>
                  builder(ctx, ref, ref.watch(dawamProvider)),
            ),
          ),
        ],
      ),
    );
    return refreshable ? DawamRefresh(child: sheet) : sheet;
  },
);

/// Pull to refresh on Dawam: the kit's [MadarRefresh] over
/// [DawamStore.pull] — the queue goes, then the whole picture comes back
/// from the server. The shell wraps every tab in one (so each tab's lists,
/// at whatever depth, pull); a list sheet wraps its own.
class DawamRefresh extends ConsumerWidget {
  const DawamRefresh({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) => MadarRefresh(
    nested: true,
    onRefresh: () => ref.read(dawamProvider).pull(),
    child: child,
  );
}

/// A tab's page: the kit's content frame (gutters, a readable width on a
/// tablet) around a scrolling column with the kit's section rhythm. It
/// always scrolls, so a short page still pulls to refresh.
class DawamPage extends StatelessWidget {
  const DawamPage({
    required this.children,
    this.width = MadarContentWidth.reading,
    super.key,
  });

  final List<Widget> children;
  final MadarContentWidth width;

  @override
  Widget build(BuildContext context) => MadarContentFrame(
    width: width,
    child: ListView(
      physics: MadarRefresh.physics,
      padding: const EdgeInsetsDirectional.only(
        top: Space.lg,
        bottom: Space.xxl,
      ),
      children: [
        for (final (i, c) in children.indexed) ...[
          if (i > 0) const SizedBox(height: Space.xl),
          c,
        ],
      ],
    ),
  );
}

/// A labelled group of rows in one flush card — the POS settings pattern.
class DawamSection extends StatelessWidget {
  const DawamSection(
    this.title, {
    required this.children,
    this.trailing,
    this.empty,
    super.key,
  });

  final String title;
  final List<Widget> children;
  final Widget? trailing;

  /// Shown instead of the card when there is nothing to list.
  final String? empty;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: Space.sm,
    children: [
      MadarSectionHeader(text: title, trailing: trailing),
      if (children.isEmpty)
        MadarCard(
          child: Text(
            empty ?? tr('staff.nothing_here'),
            style: MadarType.bodySm.copyWith(
              color: context.madarColors.textMuted,
            ),
          ),
        )
      else
        MadarCard.column(
          flush: true,
          clip: true,
          spacing: 0,
          children: [
            for (final (i, c) in children.indexed) ...[
              if (i > 0) const MadarHairline.row(),
              c,
            ],
          ],
        ),
    ],
  );
}

/// A tappable "label · value" line that opens a picker.
class DawamPickField extends StatelessWidget {
  const DawamPickField({
    required this.label,
    required this.value,
    required this.onTap,
    this.glyph = MadarGlyph.calendar,
    super.key,
  });

  final String label;
  final String value;
  final VoidCallback onTap;
  final MadarGlyph glyph;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return MadarCard(
      onTap: onTap,
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: Space.lg,
        vertical: Space.md,
      ),
      child: Row(
        spacing: Space.md,
        children: [
          MadarGlyphIcon(glyph, color: c.textSecondary),
          Expanded(
            child: Text(
              label,
              style: MadarType.bodySm.copyWith(color: c.textSecondary),
            ),
          ),
          Text(value, style: timeStyle),
        ],
      ),
    );
  }
}

/// Requests and approvals need a connection and say so (APP-8).
class OfflineNotice extends ConsumerWidget {
  const OfflineNotice({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      ref.watch(dawamProvider).offline
      ? NoticeBanner(text: tr('staff.you_re_offline_requests_and_approvals'))
      : const SizedBox.shrink();
}

/// Times carry ص/م in Arabic, which the mono figure face lacks: the sans
/// face with tabular figures.
final TextStyle timeStyle = MadarType.title.copyWith(
  fontFeatures: const [FontFeature.tabularFigures()],
);

Widget personAvatar(Emp e, {double size = 40}) => MadarAvatar(
  person: MadarPerson(name: name(e), initial: initialOf(name(e))),
  size: size,
);

String name(Emp e) => loc(e);
String firstName(Emp e) => name(e).split(' ').first;
String branchName(DawamStore store, String id) {
  final b = store.branches[id];
  return b == null ? '—' : loc(b);
}

String tplName(Tpl p) => loc(p);
String shiftWindow(Shift s) => '${hm(s.startAt)} – ${hm(s.endAt)}';

String kindLabel(ReqKind k) => switch (k) {
  ReqKind.leave => tr('staff.kind_leave'),
  ReqKind.lateArrival => tr('staff.kind_late_arrival'),
  ReqKind.earlyDeparture => tr('staff.kind_early_departure'),
  ReqKind.excuse => tr('staff.kind_excuse'),
  ReqKind.mission => tr('staff.kind_mission'),
  ReqKind.correction => tr('staff.kind_correction'),
  ReqKind.salaryAdvance => tr('staff.kind_salary_advance'),
  ReqKind.cover => tr('staff.kind_cover'),
  ReqKind.swap => tr('staff.kind_swap'),
  ReqKind.openShift => tr('staff.kind_open_shift'),
  ReqKind.overtime => tr('staff.kind_overtime'),
};

/// What a claim's filer is told: a manager's claim goes to the owner
/// (RQ-5, addendum 2), anyone else's to their manager.
String claimSentWords(Role role) => role == Role.manager
    ? tr('staff.claimed_waiting_for_the_owner')
    : tr('staff.claimed_waiting_for_the_manager');

MadarStatus statusOf(ReqStatus s) => switch (s) {
  ReqStatus.awaitingPeer => MadarStatus(
    tr('staff.waiting_for_colleague'),
    tone: MadarTone.warning,
  ),
  ReqStatus.pending => MadarStatus(
    tr('staff.pending'),
    tone: MadarTone.warning,
  ),
  ReqStatus.approved => MadarStatus(
    tr('staff.approved'),
    tone: MadarTone.success,
  ),
  ReqStatus.rejected => MadarStatus(
    tr('staff.declined'),
    tone: MadarTone.danger,
  ),
  ReqStatus.cancelled => MadarStatus(tr('staff.cancelled')),
  ReqStatus.withdrawn => MadarStatus(tr('staff.withdrawn')),
};

String methodLabel(Method m) => switch (m) {
  Method.app => tr('staff.app'),
  Method.offline => tr('staff.app_offline'),
  Method.manager => tr('staff.by_manager'),
  Method.till => tr('staff.till'),
  Method.kiosk => tr('staff.kiosk'),
  Method.auto => tr('staff.auto_closed'),
  Method.correction => tr('staff.correction'),
  Method.cover => tr('staff.cover_tag'),
};

({String label, MadarTone tone, MadarGlyph glyph}) flagInfo(FlagKind k) =>
    switch (k) {
      FlagKind.leftMidShift => (
        label: tr('staff.left_mid_shift'),
        tone: MadarTone.danger,
        glyph: MadarGlyph.signOut,
      ),
      FlagKind.suspicious => (
        label: tr('staff.location_suspicious'),
        tone: MadarTone.danger,
        glyph: MadarGlyph.globe,
      ),
      FlagKind.trackingOff => (
        label: tr('staff.tracking_off'),
        tone: MadarTone.warning,
        glyph: MadarGlyph.wifiOff,
      ),
      FlagKind.timeUnverified => (
        label: tr('staff.time_unverified'),
        tone: MadarTone.warning,
        glyph: MadarGlyph.clock,
      ),
      FlagKind.newPhone => (
        label: tr('staff.new_phone'),
        tone: MadarTone.neutral,
        glyph: MadarGlyph.phone,
      ),
      FlagKind.cover => (
        label: tr('staff.cover_tag'),
        tone: MadarTone.accent,
        glyph: MadarGlyph.users,
      ),
      FlagKind.phoneDied => (
        label: tr('staff.phone_died'),
        tone: MadarTone.neutral,
        glyph: MadarGlyph.phone,
      ),
    };

String payMethod(PayMethod m) => switch (m) {
  PayMethod.cash => tr('staff.cash'),
  PayMethod.bank => tr('staff.bank'),
  PayMethod.wallet => tr('staff.wallet'),
};

/// A number as typed on either keyboard (APP-4): Arabic-Indic (٠-٩) and
/// Persian (۰-۹) digits, the Arabic decimal mark (٫) and thousands
/// separators (٬ or ,) are all read. Null when it isn't a number.
double? readNumber(String text) {
  final b = StringBuffer();
  for (final r in text.trim().runes) {
    if (r >= 0x0660 && r <= 0x0669) {
      b.writeCharCode(0x30 + r - 0x0660);
    } else if (r >= 0x06F0 && r <= 0x06F9) {
      b.writeCharCode(0x30 + r - 0x06F0);
    } else if (r == 0x066B) {
      b.write('.');
    } else if (r == 0x066C || r == 0x2C) {
      // a thousands separator: dropped
    } else {
      b.writeCharCode(r);
    }
  }
  return double.tryParse(b.toString());
}

/// A money field's pounds as piastres; null when empty or not positive.
int? readMoney(TextEditingController c) {
  final v = readNumber(c.text);
  return v == null || v <= 0 ? null : (v * 100).round();
}

Future<DateTime?> pickDate(
  BuildContext context,
  DawamStore store, {
  DateTime? initial,
  DateTime? first,
}) => showDatePicker(
  context: context,
  initialDate: initial ?? store.today,
  firstDate: first ?? store.period.start,
  lastDate: store.today.add(const Duration(days: 60)),
);

Future<int?> pickTime(BuildContext context, int initial) async {
  final r = await showTimePicker(
    context: context,
    initialTime: TimeOfDay(hour: initial ~/ 60, minute: initial % 60),
  );
  return r == null ? null : r.hour * 60 + r.minute;
}

/// The first letter of a name for an avatar; an empty name never crashes.
String initialOf(String name) {
  final n = name.trim().characters;
  return n.isEmpty ? '·' : n.first;
}

/// What [emp] owes against the advance cap. The owner reads the cap's
/// figure; anyone who may not see it (it gives the salary away) reads only
/// "within cap" or "over cap: only the owner can approve" (decision #7),
/// from [within] (an advance's own word) or the person's.
String advanceCapLine(DawamStore store, String emp, {bool? within}) {
  final owed = egp(store.outstandingAdvances(emp));
  final cap = store.advanceCap(emp);
  if (cap != null) {
    return tr('staff.outstanding_cap', {'amount': owed, 'amount2': egp(cap)});
  }
  return switch (within ?? store.advanceWithin(emp)) {
    true => tr('staff.outstanding_within_cap', {'amount': owed}),
    false => tr('staff.outstanding_over_cap', {'amount': owed}),
    null => tr('staff.outstanding_cap', {'amount': owed, 'amount2': '—'}),
  };
}

/// A line waits for the owner: over my [limit], when I have one.
String waitsForOwnerWords(int? limit) => limit == null
    ? tr('staff.waits_for_owner')
    : tr('staff.over_waits_for_the_owner_before', {'amount': egp(limit)});

/// " · half day", with its half when the server says which (RQ-8).
String halfSuffix(String? half) => switch (half) {
  'first' => tr('staff.half_day_first_suffix'),
  'second' => tr('staff.half_day_second_suffix'),
  _ => tr('staff.half_day_suffix'),
};

/// Declining a pay line or an advance says why (AD-9, decision #8): a
/// sheet asks for the reason and sends it; an empty one is not sent.
Future<void> declineWithReason(
  BuildContext context,
  Future<void> Function(String why) no,
) {
  final reason = TextEditingController();
  return showDawamSheet<void>(
    context,
    title: tr('staff.why_decline'),
    builder: (ctx, ref, store) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        MadarField(
          controller: reason,
          placeholder: tr('staff.reason_required'),
          kind: MadarFieldKind.note,
          autofocus: true,
        ),
        MadarButton(
          label: tr('staff.decline'),
          variant: MadarButtonVariant.danger,
          onTap: () async {
            final why = reason.text.trim();
            if (why.isEmpty) {
              ref
                  .read(toastProvider.notifier)
                  .show(tr('staff.say_why_you_decline'), tone: ChipTone.danger);
              return;
            }
            final done = await attempt(
              ref,
              () => no(why),
              ok: tr('staff.declined'),
            );
            if (done && ctx.mounted) Navigator.of(ctx).maybePop();
          },
        ),
      ],
    ),
  );
}
