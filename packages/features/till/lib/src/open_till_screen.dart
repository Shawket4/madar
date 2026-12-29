/// Open-till — the continuation of login: login confirms WHO you are, this
/// confirms WHAT'S in the drawer. A name-first greeting, one isolated hero
/// count field (auto-focused), one loud primary. Wide screens split into the
/// same BrandPanel as login; narrow shows one calm centered column. A
/// pixel-and-behavior port of the Kotlin OpenTillScreen.kt.
///
/// State lives in [openTillProvider] (prefill, heartbeat, busy/error and the
/// connectivity chrome); the screen renders and forwards intents. Auth-flow
/// split-brand screen → keeps its own chrome (no MadarHeader). As the Till
/// tab's no-till home (`embedded`) the shell already carries the
/// connectivity chrome, so the pinned banners stay off and the tab can hang
/// something under the card (a manager's drawers).
///
/// The form is NEVER on screen while a till is open (owner report
/// 2026-09-25). Whether one is comes from the shell — the one owner of the
/// till — and three layers hold it:
/// * the way in: the Till tab renders this only with no till, and
///   `openTillPage` refuses to push [OpenTillPage] over an open one;
/// * the screen: over an open till it renders nothing, and [OpenTillPage]
///   takes itself off the stack the moment a till opens, wherever it opened;
/// * the action: submit never asks the core for a second till, and the core
///   answers `already_open` rather than minting one; either way the shell's
///   chrome says so (`tillAlreadyOpenProvider`).
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart'
    show HubWayOn, askManagerWith;
import 'package:feature_till/src/brand_panel.dart';
import 'package:feature_till/src/till_notices.dart';
import 'package:feature_till/src/till_providers.dart';
import 'package:feature_till/src/till_sync_strip.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Form column vertical inset (natives: 48.dp).
const double _formVPad = 48;

/// Narrow-layout logo mark size (natives: MadarMark(56.dp)).
const double _logoSize = 56;

/// Greeting name type (natives: 28.sp black, -0.5 tracking; Plex Sans Arabic
/// tops out at Bold, so `MadarType.heaviest` stands in for the natives'
/// Black).
const double _greetingSize = 28;
const double _greetingTracking = -0.5;

/// Opening-cash entry. Bridges through [bridgeProvider]; every call that can
/// move `app_route()`/session (open till, sign out, till adoption) hands
/// off to the shell inside [OpenTillNotifier].
class OpenTillScreen extends ConsumerStatefulWidget {
  /// Creates the open-till screen.
  const OpenTillScreen({super.key, this.embedded = false, this.below});

  /// Rendered inside the Till tab: the shell owns the offline / auth-paused
  /// banners, so this screen paints none of its own.
  final bool embedded;

  /// A block under the form column (the manager's drawers on the Till tab).
  final Widget? below;

  @override
  ConsumerState<OpenTillScreen> createState() => _OpenTillScreenState();
}

class _OpenTillScreenState extends ConsumerState<OpenTillScreen> {
  /// Discrepancy-reason text — widget-local ephemera; visible state flows
  /// from [openTillProvider].
  final TextEditingController _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Never over an open till, whoever hosts this: nothing to count and
    // nothing to submit. The host moves on in the same frame (the Till tab
    // shows the drawer, [OpenTillPage] leaves the stack).
    if (ref.watch(shellProvider.select((s) => s.tillOpen))) {
      return const SizedBox.shrink();
    }
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    // Narrow slices of the one connection state.
    final offline = ref.watch(
      tillConnectionProvider.select((c) => c.isOffline),
    );
    final authPaused = ref.watch(
      tillConnectionProvider.select((c) => c.authPaused),
    );
    // The page shell, so the banners pinned at top: 0 below sit under the
    // status bar rather than behind the clock. `embedded` means the tab
    // shell is above us and has already paid that inset.
    final page = ResponsiveBuilder(
      builder: (context, info) {
        final form = SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _FormColumn(
                width: info.width,
                showLogo: !info.isWide,
                reason: _reason,
              ),
              if (widget.below case final below?)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: Responsive.formWidth(info.width),
                  ),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: Space.xxl,
                      end: Space.xxl,
                      bottom: _formVPad,
                    ),
                    child: below,
                  ),
                ),
            ],
          ),
        );
        return Stack(
          children: [
            if (info.isWide)
              Row(
                children: [
                  Expanded(
                    child: SizedBox.expand(
                      child: BrandPanel(
                        tr: t,
                        arabic: bridge.locale().startsWith('ar'),
                      ),
                    ),
                  ),
                  Expanded(child: Center(child: form)),
                ],
              )
            else
              Center(child: form),
            // Top-pinned chrome so a teller WAITING here still sees +
            // recovers connectivity / a genuine session expiry — not only on
            // the order screen. Off when the shell above carries it.
            if (!widget.embedded)
              PositionedDirectional(
                top: 0,
                start: 0,
                end: 0,
                child: Padding(
                  padding: const EdgeInsetsDirectional.symmetric(
                    horizontal: Space.lg,
                    vertical: Space.sm,
                  ),
                  child: Column(
                    spacing: Space.sm,
                    children: [
                      if (offline)
                        NoticeBanner(
                          text: t('chrome.offline_banner'),
                          icon: 'wifi.slash',
                        ),
                      if (authPaused)
                        NoticeBanner(
                          text: t('chrome.auth_paused'),
                          tone: ChipTone.danger,
                          icon: 'lock',
                          trailing: BannerActionPill(
                            label: t('chrome.auth_paused_action'),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
    // Embedded, the Till tab's page shell is the page and its header: none of
    // the sign-in's branding, since the teller is already in.
    if (widget.embedded) {
      return _EmbeddedOpening(reason: _reason, below: widget.below);
    }
    return MadarPageScaffold(body: page);
  }
}

class _FormColumn extends ConsumerWidget {
  const _FormColumn({
    required this.width,
    required this.showLogo,
    required this.reason,
  });

  final double width;
  final bool showLogo;
  final TextEditingController reason;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    // Narrow slices — the count keystrokes must not repaint the chrome
    // banners above, and the heartbeat must not repaint this form.
    final openingMinor = ref.watch(
      openTillProvider.select((s) => s.openingMinor),
    );
    final suggestedMinor = ref.watch(
      openTillProvider.select((s) => s.suggestedMinor),
    );
    final needsReason = ref.watch(
      openTillProvider.select((s) => s.needsReason),
    );
    final busy = ref.watch(openTillProvider.select((s) => s.busy));
    final error = ref.watch(openTillProvider.select((s) => s.error));
    final blocked = ref.watch(
      openTillProvider.select((s) => s.elsewhere != null),
    );
    final session = bridge.currentSession();
    final currency = session?.currencyCode ?? '';
    final branchName = bridge.deviceConfig().branchName ?? '';

    // On a computer Enter opens the till, from the cash field too (owner,
    // 2026-12-05: "enter doesn't work for like the open till button").
    return MadarEnterKey(
      onEnter: busy || blocked
          ? null
          : () => unawaited(
              ref.read(openTillProvider.notifier).submit(reason: reason.text),
            ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: Responsive.formWidth(width)),
        child: Padding(
          padding: const EdgeInsetsDirectional.symmetric(
            horizontal: Space.xxl,
            vertical: _formVPad,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showLogo) ...[
                const Center(child: MadarSymbol(size: _logoSize)),
                const SizedBox(height: Space.xl),
              ],
              // ── Greeting (the teller's name IS the hero) ──────────────────
              Text(
                t('till.welcome'),
                textAlign: TextAlign.center,
                style: MadarType.title.copyWith(
                  fontWeight: FontWeight.w500,
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: Space.xs),
              Text(
                session?.displayName ?? t('till.open_title'),
                textAlign: TextAlign.center,
                style: MadarType.h1.copyWith(
                  fontSize: _greetingSize,
                  letterSpacing: _greetingTracking,
                  color: colors.textPrimary,
                ),
              ),
              if (branchName.isNotEmpty) ...[
                const SizedBox(height: Space.sm),
                Center(
                  child: StatusChip(
                    label: branchName,
                    tone: ChipTone.info,
                    icon: 'building.2',
                  ),
                ),
              ],
              const SizedBox(height: Space.xxl),
              if (ref.watch(shellProvider.select((s) => s.lock)) case final lock
                  when lock.locked) ...[
                TillLockNotice(lock: lock),
                const SizedBox(height: Space.lg),
              ],
              const _OpenNotices(),
              // ── Hero count field (the one thing the teller must do) ───────
              MadarCard.column(
                children: [
                  MadarSectionHeader(
                    text: t('till.opening_cash'),
                    icon: 'banknote',
                  ),
                  // Keyed on the suggestion: the carry-over lands a beat after
                  // the field mounts, and the kit's field only syncs a value
                  // it has already seen once (its `late _lastEmitted` is first
                  // read inside didUpdateWidget, against the NEW widget). A
                  // fresh mount takes the prefill as its initial text.
                  MadarAmountField(
                    key: ValueKey(suggestedMinor),
                    amountMinor: openingMinor,
                    onAmountMinor: (v) =>
                        ref.read(openTillProvider.notifier).setAmount(v),
                    currencyCode: currency,
                    autofocus: true,
                  ),
                  // Carried-over suggestion (previous declared closing).
                  if (suggestedMinor > 0)
                    MadarSummaryLine(
                      label: t('till.suggested_from_close'),
                      minor: suggestedMinor,
                      currency: currency,
                      tone: MadarTone.accent,
                    ),
                  // Discrepancy reason — only when the count deviates.
                  if (needsReason)
                    MadarField(
                      controller: reason,
                      placeholder: t('till.opening_reason_label'),
                      kind: MadarFieldKind.note,
                      icon: 'exclamationmark.bubble',
                    ),
                  Text(
                    needsReason
                        ? t('till.opening_reason_hint')
                        : t('till.opening_hint'),
                    textAlign: TextAlign.center,
                    style: MadarType.label.copyWith(
                      fontWeight: FontWeight.w400,
                      color: colors.textMuted,
                    ),
                  ),
                ],
              ),
              // ── Error (next to the action that triggers it) ────────────────
              if (error != null) ...[
                const SizedBox(height: Space.xl),
                NoticeBanner(
                  text: error.of(ref.bridge),
                  tone: ChipTone.danger,
                  icon: 'exclamationmark.circle',
                ),
                const SizedBox(height: Space.md),
                HubWayOn(
                  code: ref.watch(openTillProvider.select((s) => s.hubCode)),
                  onDone: () => unawaited(
                    ref
                        .read(openTillProvider.notifier)
                        .submit(reason: reason.text),
                  ),
                ),
              ] else
                const SizedBox(height: Space.xl),
              // ── Primary action ────────────────────────────────────────────
              MadarButton(
                label: t('till.open_button'),
                icon: 'lock.open',
                loading: busy,
                enabled: !blocked,
                onTap: () => unawaited(
                  ref
                      .read(openTillProvider.notifier)
                      .submit(reason: reason.text),
                ),
              ),
              const SizedBox(height: Space.sm),
              // ── Recessive exit ────────────────────────────────────────────
              MadarButton(
                label: t('till.switch_teller'),
                variant: MadarButtonVariant.ghost,
                onTap: () =>
                    unawaited(ref.read(openTillProvider.notifier).signOut()),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opening a till on the Till tab. Two panes on a tablet: the count (the one
/// thing to do) leads, and beside it who is opening and what the branch has
/// waiting. One column on a phone, in the order they are needed.
class _EmbeddedOpening extends ConsumerWidget {
  const _EmbeddedOpening({required this.reason, this.below});

  final TextEditingController reason;
  final Widget? below;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The core's ONE answer on the lock: why the device is walled here and
    // what to do next. A refusal it cannot satisfy (no permission) drops the
    // counting form: a field nobody may submit is a dead end.
    final lock = ref.watch(shellProvider.select((s) => s.lock));
    final elsewhere = ref.watch(
      openTillProvider.select((s) => s.elsewhere != null),
    );
    final bills = ref.watch(
      openTillProvider.select((s) => (s.notice?.openBillsCount ?? 0) > 0),
    );
    final showForm = lock.canOpen || !lock.locked;
    // The panel names the device and carries the way out, so the lock's own
    // "open on another device" would only say the same thing twice.
    final showRefusal =
        !showForm && !(elsewhere && lock.reason == 'open_elsewhere');

    final person = _OpeningPerson(canSwitch: showForm);
    final count = <Widget>[
      // No form: the way out sits in the last card that says why.
      if (elsewhere)
        _ElsewhereNotice(
          action: showForm || showRefusal ? null : const _SwitchPersonOnly(),
        ),
      if (showRefusal)
        TillLockNotice(lock: lock, action: const _SwitchPersonOnly()),
      if (showForm)
        _OpeningForm(reason: reason, lock: lock.locked ? lock : null),
    ];
    final around = <Widget>[
      if (bills) const _BillsNotice(),
      const TillSyncStrip(asCard: true),
    ];

    return SingleChildScrollView(
      // The Till tab pulls to refresh, with no drawer open too.
      physics: MadarRefresh.physics,
      padding: const EdgeInsetsDirectional.only(bottom: Space.xl),
      child: MadarSplit(
        main: count,
        side: [person, ...around, ?below],
        narrow: [person, ...count, ...around, ?below],
      ),
    );
  }
}

/// Whose till this will be, and where. The drawer is theirs from here on, so
/// the way out for the wrong person sits beside the name.
class _OpeningPerson extends ConsumerWidget {
  const _OpeningPerson({required this.canSwitch});

  /// Off when switching is the screen's main action ([_SwitchPersonOnly]).
  final bool canSwitch;

  /// The room, at normal letters, a name and the button need side by side.
  static const double _besideRoom = 280;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    final name = bridge.currentSession()?.displayName ?? '';
    final branch = bridge.deviceConfig().branchName ?? '';
    final online = ref.watch(tillConnectionProvider.select((c) => c.isOnline));
    final who = Row(
      spacing: Space.md,
      children: [
        MadarAvatar(
          person: MadarPerson(
            name: name,
            initial: name.isEmpty ? '' : name.characters.first.toUpperCase(),
            online: online,
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              MadarClippedText(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MadarType.title.copyWith(color: colors.textPrimary),
              ),
              if (branch.isNotEmpty)
                MadarClippedText(
                  branch,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MadarType.bodySm.copyWith(color: colors.textSecondary),
                ),
            ],
          ),
        ),
      ],
    );
    if (!canSwitch) return MadarCard(child: who);
    final change = MadarButton(
      label: bridge.tr(key: 'till.switch_teller'),
      variant: MadarButtonVariant.secondary,
      size: MadarButtonSize.compact,
      onTap: () => unawaited(ref.read(openTillProvider.notifier).signOut()),
    );
    return MadarCard(
      child: LayoutBuilder(
        builder: (context, c) {
          // On a small phone, or with large letters, the button would leave
          // the name no room: it goes under it.
          if (c.maxWidth <
              MediaQuery.textScalerOf(context).scale(_besideRoom)) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.md,
              children: [who, change],
            );
          }
          return Row(
            spacing: Space.md,
            children: [
              Expanded(child: who),
              change,
            ],
          );
        },
      ),
    );
  }
}

/// The opening count on the Till tab: what to do, the amount (prefilled from
/// the last close), the reason when it differs, the error beside the action,
/// and Open till.
class _OpeningForm extends ConsumerWidget {
  const _OpeningForm({required this.reason, this.lock});

  final TextEditingController reason;

  /// The core's words for a device waiting on this count, when it is locked.
  final TillLockView? lock;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final openingMinor = ref.watch(
      openTillProvider.select((s) => s.openingMinor),
    );
    final suggestedMinor = ref.watch(
      openTillProvider.select((s) => s.suggestedMinor),
    );
    final needsReason = ref.watch(
      openTillProvider.select((s) => s.needsReason),
    );
    final busy = ref.watch(openTillProvider.select((s) => s.busy));
    final error = ref.watch(openTillProvider.select((s) => s.error));
    final blocked = ref.watch(
      openTillProvider.select((s) => s.elsewhere != null),
    );
    final currency = bridge.currentSession()?.currencyCode ?? '';
    final notifier = ref.read(openTillProvider.notifier);
    // Enter opens the till, from the cash field too (see [_FormColumn]).
    return MadarEnterKey(
      onEnter: busy || blocked
          ? null
          : () => unawaited(notifier.submit(reason: reason.text)),
      child: MadarCard.column(
        spacing: Space.xl,
        padding: tillCardPadding(context),
        children: [
          TillCardHead(
            key: lock == null ? null : const ValueKey('till.lock_notice'),
            glyph: MadarGlyph.wallet,
            title: lock?.title ?? t('till.open_title'),
            body: lock?.body ?? t('till.opening_desc'),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.md,
            children: [
              MadarSectionHeader(
                text: t('till.opening_cash'),
                glyph: MadarGlyph.banknote,
              ),
              // Keyed on the suggestion: the carry-over lands a beat after the
              // field mounts, and a fresh mount takes it as its initial text.
              MadarAmountField(
                key: ValueKey(suggestedMinor),
                amountMinor: openingMinor,
                onAmountMinor: notifier.setAmount,
                currencyCode: currency,
                autofocus: true,
              ),
              if (suggestedMinor > 0)
                Row(
                  spacing: Space.md,
                  children: [
                    Expanded(
                      child: MadarSummaryLine(
                        label: t('till.suggested_from_close'),
                        minor: suggestedMinor,
                        currency: currency,
                      ),
                    ),
                    // Counted the same: a tick. Counted something else: one
                    // tap puts the last close back.
                    SizedBox.square(
                      dimension: Metrics.glyphTile,
                      child: openingMinor == suggestedMinor
                          ? Center(
                              child: MadarGlyphIcon(
                                MadarGlyph.checkCircle,
                                color: colors.success,
                              ),
                            )
                          : MadarGlyphTile(
                              glyph: MadarGlyph.undo,
                              semanticLabel: t('till.suggested_from_close'),
                              onTap: () => notifier.setAmount(suggestedMinor),
                            ),
                    ),
                  ],
                ),
              if (needsReason) ...[
                MadarField(
                  controller: reason,
                  placeholder: t('till.opening_reason_label'),
                  kind: MadarFieldKind.note,
                  glyph: MadarGlyph.alertCircle,
                ),
                Text(
                  t('till.opening_reason_hint'),
                  style: MadarType.bodySm.copyWith(color: colors.textSecondary),
                ),
              ],
            ],
          ),
          if (error != null)
            NoticeBanner(
              text: error.of(bridge),
              tone: ChipTone.danger,
              icon: 'exclamationmark.circle',
            ),
          if (error != null)
            HubWayOn(
              code: ref.watch(openTillProvider.select((s) => s.hubCode)),
              onDone: () => unawaited(notifier.submit(reason: reason.text)),
            ),
          MadarButton(
            label: t('till.open_button'),
            glyph: MadarGlyph.wallet,
            loading: busy,
            enabled: !blocked,
            onTap: () => unawaited(notifier.submit(reason: reason.text)),
          ),
        ],
      ),
    );
  }
}

/// The till still open on another device: it blocks opening here, and a
/// manager may force-close it. Nothing when none is.
class _ElsewhereNotice extends ConsumerWidget {
  const _ElsewhereNotice({this.action});

  final Widget? action;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final elsewhere = ref.watch(openTillProvider.select((s) => s.elsewhere));
    final isManager = ref.watch(openTillProvider.select((s) => s.isManager));
    final forceClosing = ref.watch(
      openTillProvider.select((s) => s.forceClosing),
    );
    if (elsewhere == null) return const SizedBox.shrink();
    final bridge = ref.bridge;
    return TillElsewherePanel(
      elsewhere: elsewhere,
      canForceClose: isManager || mayForceClose(bridge),
      forceClosing: forceClosing,
      action: action,
      onForceClose: (reason) => unawaited(
        ref
            .read(openTillProvider.notifier)
            .forceCloseElsewhere(
              reason,
              askManager: (why) => askManagerWith(
                context,
                reason: why,
                approve: (pin) => bridge.approveAct(
                  approverPin: pin,
                  capKey: Cap.tillForceClose,
                ),
              ),
            ),
      ),
    );
  }
}

/// The bills left open at the branch. Informs, never blocks.
class _BillsNotice extends ConsumerWidget {
  const _BillsNotice();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notice = ref.watch(openTillProvider.select((s) => s.notice));
    if (notice == null || notice.openBillsCount <= 0) {
      return const SizedBox.shrink();
    }
    return OpenBillsNoticeBanner(notice: notice);
  }
}

/// What stands around opening on the page of its own: the till open
/// elsewhere, the bills left open, and how the sync is going.
class _OpenNotices extends StatelessWidget {
  const _OpenNotices();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsetsDirectional.only(bottom: Space.lg),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [_ElsewhereNotice(), _BillsNotice(), TillSyncStrip()],
    ),
  );
}

/// When the person may not open a till at all, the only way forward is to
/// let the right person in. Never a dead end, never a bare error.
class _SwitchPersonOnly extends ConsumerWidget {
  const _SwitchPersonOnly();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    return MadarButton(
      label: bridge.tr(key: 'till.switch_teller'),
      glyph: MadarGlyph.signOut,
      onTap: () => unawaited(ref.read(openTillProvider.notifier).signOut()),
    );
  }
}

// ─── The form as a page of its own ──────────────────────────────────────────

/// Push the opening form as a page over the tab [context] sits in — but only
/// while NO till is open. With one open there is nothing to open: the page is
/// not pushed, and the shell's chrome says the till is already open.
///
/// The one way into [OpenTillPage]: the route-level half of the guard.
Future<void> openTillPage(BuildContext context, WidgetRef ref) async {
  final alreadyOpen = ref.read(tillAlreadyOpenProvider.notifier);
  // The one owner, re-read against the core first: the frame that offered
  // the way in may be a beat older than the till.
  await ref.read(shellProvider.notifier).reconcileTill();
  if (!context.mounted) return;
  if (ref.read(shellProvider).tillOpen) {
    alreadyOpen.bump();
    return;
  }
  await MadarPages.push<void>(context, (_) => const OpenTillPage());
}

/// The opening form pushed over another tab (Sell's "Open till"), reached
/// only through [openTillPage].
///
/// It is never on screen with a till open: the push is refused over an open
/// till, and a page already up when a till opens — through this form, on the
/// Till tab, or by a pull from another device — takes itself off the stack
/// the moment the shell says so.
class OpenTillPage extends ConsumerStatefulWidget {
  /// Creates the page. Use [openTillPage] to show it.
  const OpenTillPage({super.key});

  @override
  ConsumerState<OpenTillPage> createState() => _OpenTillPageState();
}

class _OpenTillPageState extends ConsumerState<OpenTillPage> {
  bool _left = false;

  @override
  void initState() {
    super.initState();
    // Already open by the time the page mounted (a race with the way in):
    // leave at once.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ref.read(shellProvider).tillOpen) _leave();
    });
  }

  /// Take THIS page off its stack — never whatever happens to be on top.
  void _leave() {
    if (_left || !mounted) return;
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    _left = true;
    final nav = Navigator.of(context);
    if (route.isCurrent) {
      nav.pop();
    } else {
      nav.removeRoute(route);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    ref.listen(shellProvider.select((s) => s.tillOpen), (_, open) {
      if (open) _leave();
    });
    return MadarPageScaffold(
      width: MadarContentWidth.full,
      title: bridge.tr(key: 'sell.open_till'),
      body: const OpenTillScreen(embedded: true),
    );
  }
}
