/// The notices around opening a till: the person's till is still open on
/// another device (blocking, with a manager's force close), and bills left
/// open at the branch since the last till closed (informing, never blocking).
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// "Your till is open on another device — close it on 36B first." Opening
/// here stays off while this shows. A manager gets Force close it, behind a
/// confirm (it ends that person's till on a device they may still hold).
class TillElsewherePanel extends ConsumerWidget {
  /// Creates the panel.
  const TillElsewherePanel({
    required this.elsewhere,
    required this.canForceClose,
    required this.forceClosing,
    required this.onForceClose,
    this.action,
    super.key,
  });

  /// The way out for this person (Switch teller), in the same card.
  final Widget? action;

  /// Where the till is open.
  final TillElsewhereView elsewhere;

  /// The signed-in person is a manager.
  final bool canForceClose;

  /// A force close is running.
  final bool forceClosing;

  /// Force close it, with the reason for the record.
  final ValueChanged<String> onForceClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final device =
        elsewhere.deviceLabel ?? elsewhere.deviceCode ?? t('till.z_device');
    final since = bridge.formatStamp(rfc3339: elsewhere.openedAt);
    final deviceWords = [
      MadarFormat.isolate(device),
      if (elsewhere.deviceLabel != null && elsewhere.deviceCode != null)
        MadarFormat.ltr(elsewhere.deviceCode!),
    ].join(' · ');

    Future<void> confirm() async {
      final yes = await showMadarConfirm(
        context,
        title: t('till.force_close_elsewhere'),
        body: t('till.open_elsewhere_title'),
        confirmLabel: t('till.force_close_elsewhere'),
        cancelLabel: t('common.cancel'),
      );
      if (yes) onForceClose(t('till.open_elsewhere_title'));
    }

    return MadarCard.column(
      spacing: Space.xl,
      padding: tillCardPadding(context),
      children: [
        TillCardHead(
          glyph: MadarGlyph.alertTriangle,
          tone: MadarTone.warning,
          title: t('till.open_elsewhere_title'),
          body: t(
            'till.open_elsewhere_body',
          ).replaceAll('{device}', deviceWords),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.bg,
            borderRadius: BorderRadius.circular(Radii.control),
          ),
          child: MadarRow(
            glyph: MadarGlyph.wallet,
            title: deviceWords,
            subtitle: '${t('till.open_since')} ${MadarFormat.isolate(since)}',
            subtitleLines: 2,
          ),
        ),
        if (canForceClose)
          MadarButton(
            label: t('till.force_close_elsewhere'),
            glyph: MadarGlyph.lock,
            variant: MadarButtonVariant.danger,
            loading: forceClosing,
            onTap: () => unawaited(confirm()),
          ),
        ?action,
      ],
    );
  }
}

/// "3 bills left open since 23:10 · 1 older than 3h". Bills belong to the
/// branch and outlive a till; the next person to open one is told, and the
/// old ones are called out in the warning tone.
class OpenBillsNoticeBanner extends ConsumerWidget {
  /// Creates the banner.
  const OpenBillsNoticeBanner({required this.notice, super.key});

  /// The branch's open bills.
  final OpenBillsNoticeView notice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final at = notice.since ?? notice.oldestOpenedAt;
    final since = at == null
        ? '—'
        : MadarFormat.isolate(bridge.formatStamp(rfc3339: at));
    final words = [
      bridge
          .trCount(key: 'till.open_bills_notice', n: notice.openBillsCount)
          .replaceAll('{count}', MadarFormat.ltr('${notice.openBillsCount}'))
          .replaceAll('{since}', since),
      if (notice.oldBillsCount > 0)
        t('till.old_bills')
            .replaceAll('{count}', MadarFormat.ltr('${notice.oldBillsCount}'))
            .replaceAll('{hours}', MadarFormat.ltr('${notice.oldBillHours}')),
    ].join(' · ');
    return NoticeBanner(
      text: words,
      tone: notice.oldBillsCount > 0 ? ChipTone.warning : ChipTone.info,
      icon: 'doc.text',
    );
  }
}

/// "Open the till to start the day" — the words the locked device shows.
///
/// The text is the core's (`till_lock()`): the reason this device is walled
/// to the open-till screen and what to do next, already localized. The shell
/// never writes its own sentence for a refusal, so EN and AR say the same
/// thing and a new reason needs no Dart change.
class TillLockNotice extends ConsumerWidget {
  /// Creates the notice.
  const TillLockNotice({required this.lock, this.action, super.key});

  /// The way out for this person, in the same card.
  final Widget? action;

  /// The core's lock state.
  final TillLockView lock;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A refusal this person cannot clear is the loud one; "count the drawer
    // and open" is just the start of the day.
    final refusal = !lock.canOpen;
    return MadarCard.column(
      key: const ValueKey('till.lock_notice'),
      spacing: Space.xl,
      padding: tillCardPadding(context),
      children: [
        TillCardHead(
          glyph: refusal ? MadarGlyph.alertTriangle : MadarGlyph.lock,
          tone: refusal ? MadarTone.warning : MadarTone.neutral,
          title: lock.title,
          body: lock.body,
        ),
        ?action,
      ],
    );
  }
}

/// The inset of the Till's leading card: roomier on a tablet.
EdgeInsetsGeometry tillCardPadding(BuildContext context) =>
    EdgeInsetsDirectional.all(
      context.madarLayout.pick(phone: Space.card, tablet: Space.xl),
    );

/// The head of the Till's leading card: what it is about in a tile, then what
/// to do and why.
class TillCardHead extends StatelessWidget {
  /// Creates the head.
  const TillCardHead({
    required this.glyph,
    required this.title,
    required this.body,
    this.tone = MadarTone.neutral,
    super.key,
  });

  /// The tile's glyph.
  final MadarGlyph glyph;

  /// The tile's tone.
  final MadarTone tone;

  /// What to do, or what is in the way.
  final String title;

  /// Why, in a sentence.
  final String body;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.lg,
      children: [
        MadarIconTile(glyph, tone: tone, large: true),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.xs,
            children: [
              Text(
                title,
                style: MadarType.h2.copyWith(color: colors.textPrimary),
              ),
              Text(
                body,
                style: MadarType.body.copyWith(color: colors.textSecondary),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
