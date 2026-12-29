import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_auth/feature_auth.dart';
import 'package:feature_customers/feature_customers.dart';
import 'package:feature_history/feature_history.dart';
import 'package:feature_incoming/feature_incoming.dart';
import 'package:feature_order/feature_order.dart';
import 'package:feature_settings/feature_settings.dart';
import 'package:feature_till/feature_till.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:madar/app/inactive_till.dart';
import 'package:madar/app/notifications.dart';
import 'package:madar/app/push.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// A device clock this far from the server's is worth a banner: chits and
/// receipts start carrying times nobody recognises.
const int _clockSkewBannerMinutes = 5;

// ── Chrome state: which realtime activity has been seen ────────────────────

/// Chrome-owned rendered state: the tick values already acknowledged by the
/// teller (the sticky new-order toast clears when the Queue is looked at,
/// not on a timer).
///
/// The toast itself is not kept here any more: it is the app's ONE toast
/// (`appToastProvider`), drawn above the navigator, so the chrome's words and
/// every screen's words show in the same place, over whatever is in front.
class ChromeState {
  const ChromeState({this.seenDelivery = 0, this.seenTicket = 0});

  final int seenDelivery;
  final int seenTicket;

  ChromeState copyWith({int? seenDelivery, int? seenTicket}) {
    return ChromeState(
      seenDelivery: seenDelivery ?? this.seenDelivery,
      seenTicket: seenTicket ?? this.seenTicket,
    );
  }
}

class ChromeNotifier extends Notifier<ChromeState> {
  /// The sticky new-order alert on screen, if any — so looking at the Queue
  /// takes down THAT toast and never a message a screen raised since.
  int? _alertId;

  @override
  ChromeState build() {
    // The alert's View belongs to the shell of whoever is signed in: signed
    // out, it opens nothing. The order stays on the Queue's badge.
    ref.listen(shellProvider.select((s) => s.route), (_, route) {
      if (route == AppRoute.login) dismissAlert();
    });
    return const ChromeState();
  }

  AppToastNotifier get _toast => ref.read(appToastProvider.notifier);

  /// Say [text] through the app's toast (the natives' 2.6s lifetime).
  void showToast(
    String text, {
    ChipTone tone = ChipTone.accent,
    String icon = 'bell',
  }) => _toast.show(text, tone: tone, icon: icon);

  /// The new-order alert: sticky until the Queue is looked at, with its
  /// View going there.
  void showAlert(
    String text, {
    required String actionLabel,
    required VoidCallback onView,
  }) {
    _alertId = _toast.show(
      text,
      tone: ChipTone.accent,
      icon: 'bell',
      actionLabel: actionLabel,
      action: onView,
      sticky: true,
    );
  }

  /// Stamp the current tick values as seen — the Queue was looked at.
  void markIncomingSeen() {
    state = state.copyWith(
      seenDelivery: ref.read(deliveryTickProvider),
      seenTicket: ref.read(ticketTickProvider),
    );
    dismissAlert();
  }

  void dismissAlert() {
    if (_alertId case final id?) _toast.dismiss(id);
    _alertId = null;
  }
}

final chromeProvider = NotifierProvider<ChromeNotifier, ChromeState>(
  ChromeNotifier.new,
);

// ── The outbox pill's truth ────────────────────────────────────────────────
//
// The pill, the avatar dot and the banners under the bar all read the till's
// ONE connection state (`tillConnectionProvider`, app_core). The shell keeps
// no copy and no timer of its own: the state re-reads the core on its own
// beat and on every change the core announces.

/// This device's code ("36B") for the top bar — a till is a person's
/// session, not the device's, so the device names itself by its code. Null
/// when no code is set and the top bar shows the branch alone.
final deviceCodeProvider = Provider<String?>((ref) {
  final bridge = ref.localizedBridge;
  // Re-read when the session moves or Settings writes the config.
  ref
    ..watch(shellProvider.select((s) => s.session?.userId))
    ..watch(settingsProvider.select((s) => s.config));
  final code = bridge.deviceCode();
  return code.isEmpty ? null : code;
});

// ── The shells ─────────────────────────────────────────────────────────────

/// Which of the three shells a person gets.
///
/// A waiter owns tables and never touches a drawer; a teller's day is
/// counter sales around the drawer; a manager is a teller whose Till sees
/// every drawer in the branch — so the manager gets the teller shell and
/// the widening happens inside the Till tab, by role, where the drawers
/// are. Nothing below the shell asks the role: the shell decides which
/// tabs exist and which side a shared screen is mounted on (`canCharge`).
enum ShellKind {
  waiter,
  teller;

  /// From capabilities: someone who takes money gets the teller shell.
  static ShellKind of(CanFn can) =>
      takesMoney(can) ? ShellKind.teller : ShellKind.waiter;
}

/// The tabs, by key. Bodies are built on first visit and kept alive after,
/// so switching tabs keeps a half-built cart and a chosen floor section.
enum _Tab {
  sell('nav.sell', MadarGlyph.bag),
  floor('nav.floor', MadarGlyph.grid),
  queue('nav.queue', MadarGlyph.inbox),
  orders('nav.orders', MadarGlyph.list),

  /// Every customer, most recent first, and their profile (feature_customers).
  customers('nav.customers', MadarGlyph.users),
  till('nav.till', MadarGlyph.wallet),
  bills('nav.bills', MadarGlyph.receipt),
  me('nav.me', MadarGlyph.user),

  /// Off the rail: the teller's Settings (and Sync under it), owned by the
  /// person button. While it is in front no rail tab is lit — the rail
  /// never claims a page belongs to Sell when it does not.
  settings('settings.title', MadarGlyph.settings);

  const _Tab(this.labelKey, this.glyph);

  final String labelKey;
  final MadarGlyph glyph;
}

/// The signed-in person's shell: the dark rail (tablet) or bottom bar
/// (phone) with the role's tabs, the top bar with branch · till · the one
/// outbox pill, the banners that need a person (auth paused, clock skew),
/// the app-level alert toast + chime, and the routing that binds the
/// feature packages together.
///
/// Waiter: Floor · Bills · Customers · Me. Teller and manager: Sell · Floor ·
/// Queue · Orders · Customers · Till. Customers needs `customers.view` or
/// `customers.attach`. Floor exists only where a floor is authored. The home
/// tab follows the shop: a teller with no till lands on Till (the open-till
/// card is there), otherwise Floor when every sale goes on a table, else
/// Sell.
class RoleShell extends ConsumerStatefulWidget {
  const RoleShell({super.key});

  @override
  ConsumerState<RoleShell> createState() => _RoleShellState();
}

class _RoleShellState extends ConsumerState<RoleShell> {
  /// Created on the first chime, not at mount: the platform player is a
  /// channel call, and a shell that renders in a test host has no channel.
  AudioPlayer? _player;
  NotificationService? _notifications;
  PosPush? _fcm;

  /// Bodies already visited, kept alive in the stack.
  final Map<_Tab, Widget> _bodies = {};

  /// Each tab's own page stack. A page pushed from a tab renders inside the
  /// content area, so the rail, the top bar and the phone's tab bar stand
  /// around every screen (design_system `tab_stack.dart`).
  final Map<_Tab, GlobalKey<NavigatorState>> _stacks = {
    for (final tab in _Tab.values)
      tab: GlobalKey<NavigatorState>(debugLabel: 'tab.${tab.name}'),
  };

  /// The tab in front, as last built.
  _Tab? _current;

  /// The tab the person chose; null follows the home tab.
  _Tab? _chosen;

  /// Which Queue segment to open on first build — the new-order toast's
  /// *View* lands on Online, the tab itself on Bills.
  QueueSegment _queueInitial = QueueSegment.bills;

  bool _reauthShowing = false;

  /// The plan switched this till off (see `InactiveTillScreen`).
  bool _inactive = false;

  ShellKind get _kind {
    final bridge = ref.read(bridgeProvider);
    return ShellKind.of((c) => bridge.can(cap: c));
  }

  @override
  void initState() {
    super.initState();
    // OS notifications for the realtime channel. Async init — the in-app
    // toast + chime work immediately; a notification that arrives before
    // init just skips.
    unawaited(
      NotificationService.initialize(
        channelName: _t('notif.channel'),
        // A tapped banner goes where the in-app alert's View goes.
        onTap: (tag) {
          if (mounted) _viewAlert(tag);
        },
      ).then((s) {
        if (mounted) _notifications = s;
      }),
    );
    // Push (APP-6): the server decides what to send; here the token goes up,
    // a push with the app open draws the same banner as a realtime alert,
    // and a tapped one lands on the Queue.
    if (!kEdition && PosPush.supported) {
      final push = PosPush(
        bridge: ref.read(bridgeProvider),
        post: ({required title, required body, required tag}) async {
          await _notifications?.post(title: title, body: body, tag: tag);
        },
        openQueue: () {
          if (mounted) _viewIncoming();
        },
        locale: ref.read(localeProvider).locale,
      );
      _fcm = push;
      unawaited(push.start());
    }
    HardwareKeyboard.instance.addHandler(_onKey);
    // Post-frame: notifier writes during initState land mid-build. The
    // shared order truth (catalog, floor, open bills) is what the tabs and
    // their badges read, so it loads whichever tab is first; the teller's
    // Queue badge needs its feeds before the Queue is ever visited.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(orderProvider.notifier).ensureInit());
      if (_kind == ShellKind.teller) {
        final queue = ref.read(incomingProvider.notifier);
        unawaited(queue.loadOpenTickets());
        unawaited(queue.loadDeliveryOrders());
      }
      ref.read(tillConnectionProvider.notifier).sample();
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    unawaited(_fcm?.dispose());
    final player = _player;
    if (player != null) unawaited(player.dispose());
    super.dispose();
  }

  /// For callbacks (alerts, taps) — they run at the moment of the event, in
  /// the language in force then. The build reads [BridgeRef.bridge] instead,
  /// which is what re-renders the chrome when the language changes.
  String _t(String key) => ref.read(bridgeProvider).tr(key: key);

  // ── navigation ─────────────────────────────────────────────────────────────

  /// Where a global page lives. Till and cash pages belong to the Till;
  /// Settings and Sync to the person — the waiter's Me tab, the teller's
  /// off-rail Settings stack. They used to be pushed onto whichever tab was
  /// in front, so the rail said Sell over Settings, and coming back to Sell
  /// showed Settings instead of the counter.
  _Tab _ownerOf(_OwnedPage page) => switch (page) {
    _OwnedPage.orders => _Tab.orders,
    _OwnedPage.closeTill => _Tab.till,
    _OwnedPage.settings ||
    _OwnedPage.sync => _kind == ShellKind.waiter ? _Tab.me : _Tab.settings,
  };

  /// Open [page] in its owning tab: bring that tab to the front, then show
  /// the page on its stack. A page already on the stack is returned to
  /// rather than pushed again, so a double tap never stacks two copies.
  void _openOwned(_OwnedPage page) {
    final owner = _ownerOf(page);
    // The teller's Settings stack's ROOT is Settings itself.
    final isRoot = owner == _Tab.settings && page == _OwnedPage.settings;
    if (_current != owner) {
      setState(() => _chosen = owner);
    }
    void show() {
      if (!mounted) return;
      final stack = _stacks[owner]!.currentState;
      if (stack == null) return;
      if (isRoot) {
        stack.popUntil((r) => r.isFirst);
        return;
      }
      var present = false;
      stack.popUntil((r) {
        if (r.settings.name == page.name) present = true;
        return present || r.isFirst;
      });
      if (present) return;
      stack.push(
        MaterialPageRoute<void>(
          settings: RouteSettings(name: page.name),
          builder: (_) => page.build(),
        ),
      );
    }

    // The owner's stack may not exist until the frame that mounts it.
    if (_stacks[owner]!.currentState == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => show());
    } else {
      show();
    }
  }

  /// Debug-only pushes that belong to no tab.
  void _push(Widget Function() build) {
    unawaited(MadarPages.push<void>(context, (_) => build()));
  }

  /// The page stack of the tab in front.
  NavigatorState? get _activeStack =>
      _current == null ? null : _stacks[_current]!.currentState;

  /// A stack moved: system back's answer (pop the stack, or leave the app)
  /// follows it.
  void _onStackChanged() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  /// Escape backs out of a page the way the back tile does — the active
  /// tab's stack first — unless a surface (a sheet, a modal) is over the
  /// shell, which answers Escape itself.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !mounted) {
      return false;
    }
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    final stack = _activeStack;
    if (stack == null || !stack.canPop()) return false;
    stack.maybePop();
    return true;
  }

  /// Bumped by every incoming-order alert; the rung tab reads it as its
  /// [MadarTab.ring]. A counter rather than a flag, because two orders
  /// thirty seconds apart have to ring twice.
  int _ring = 0;

  /// The tab an incoming-order alert points at — the same choice
  /// [_viewIncoming] makes, so the ring and the toast's View agree.
  _Tab get _ringTab => _kind == ShellKind.waiter ? _Tab.bills : _Tab.queue;

  /// The last alert was a booking's: the Floor rings, not [_ringTab].
  bool _bookingRang = false;

  /// The booking an alert is about, from its tag ("booking.arriving:the-id",
  /// `alert_tag` in the core); null for every other alert.
  static String? _bookingOf(String? tag) {
    if (tag == null || !tag.startsWith('booking.')) return null;
    final id = tag.substring(tag.indexOf(':') + 1);
    return id.isEmpty || id == tag ? null : id;
  }

  void _select(_Tab tab) {
    // Where the alert points has been looked at, whichever way it was opened.
    if (tab == _Tab.queue || tab == _ringTab) {
      ref.read(chromeProvider.notifier).markIncomingSeen();
    }
    if (tab == _Tab.floor && _bookingRang) {
      ref.read(chromeProvider.notifier).dismissAlert();
    }
    final stack = _stacks[tab]!.currentState;
    final reselect = tab == _current;
    // Tapping the tab already in front takes its stack back to its root.
    if (reselect) stack?.popUntil((r) => r.isFirst);
    if (reselect) return;
    // Nothing is re-aimed: the Sell tab's screen reads the takeaway cart and
    // a table's screen its table's, whichever tab is in front.
    setState(() => _chosen = tab);
  }

  /// A Queue › Bills row opens the Bill, on the teller's side.
  Future<void> _openBill(BuildContext context, TicketView ticket) async {
    await MadarPages.push<void>(
      context,
      (_) => BillScreen(ticketId: ticket.id, canCharge: true),
    );
  }

  /// An alert's *View*, in the app or on the device's own notification: a
  /// booking's opens that booking on the Floor, the rest go to their list.
  void _viewAlert(String? tag) {
    final booking = _bookingOf(tag);
    if (booking == null) return _viewIncoming();
    ref.read(chromeProvider.notifier).dismissAlert();
    // Back to the room itself, from a bill or a table's order over it.
    _stacks[_Tab.floor]!.currentState?.popUntil((r) => r.isFirst);
    _select(_Tab.floor);
    ref.read(floorBookingProvider.notifier).open(booking);
  }

  /// The sticky alert's *View*: a teller lands on Queue › Online, a waiter
  /// on Bills (a `ticket.ready` is what rings a waiter's phone).
  void _viewIncoming() {
    if (_kind == ShellKind.waiter) {
      _select(_Tab.bills);
      return;
    }
    if (kEdition) {
      _select(_Tab.queue);
      return;
    }
    if (_bodies.containsKey(_Tab.queue)) {
      ref.read(incomingProvider.notifier).setSegment(QueueSegment.online);
    } else {
      _queueInitial = QueueSegment.online;
    }
    _select(_Tab.queue);
  }

  Widget _body(_Tab tab) {
    final teller = _kind == ShellKind.teller;
    return switch (tab) {
      _Tab.sell =>
        !kEdition && _inactive
            ? const InactiveTillScreen()
            : const TakeawaySellScreen(),
      // canCharge is the one place a role reaches a shared screen, and it is
      // decided HERE, by which shell mounted it — never by a flag below.
      _Tab.floor => FloorScreen(canCharge: teller),
      _Tab.queue => QueueScreen(
        initialSegment: _queueInitial,
        onOpenBill: _openBill,
      ),
      // Orders is its own rail tab now; the Till's "orders this till" row
      // switches to it instead of pushing a page over the Till.
      _Tab.orders => const OrderHistoryScreen(),
      // A teller starts the counter's order for a customer from here (their
      // usual on it, when asked); a waiter's orders start at a table.
      _Tab.customers => CustomersScreen(
        onStartOrder: teller ? _startOrderFor : null,
      ),
      _Tab.till => TillScreen(
        onOpenOrders: () => _select(_Tab.orders),
        onOpenSync: () => _openOwned(_OwnedPage.sync),
      ),
      _Tab.bills => const BillsScreen(canCharge: false),
      _Tab.me => const MeScreen(),
      _Tab.settings => const SettingsScreen(),
    };
  }

  /// From the Customers tab: the counter's order for [customer], with
  /// [lines] on it, and the teller taken to Sell where it is.
  Future<void> _startOrderFor(
    CustomerView customer,
    List<ProfileLineView> lines,
  ) async {
    await startOrderFor(ref, customer, lines: lines);
    if (mounted) _select(_Tab.sell);
  }

  // ── the name sheet ─────────────────────────────────────────────────────────

  /// Tapping the signed-in person is the whole of "More". A waiter's Me tab
  /// already is that sheet, so theirs just goes there.
  Future<void> _openPerson() async {
    if (_kind == ShellKind.waiter) {
      _select(_Tab.me);
      return;
    }
    await showMadarSheet<void>(
      context,
      size: SheetSize.hug,
      maxWidth: Responsive.sheetCompactMaxWidth,
      builder: (sheetContext) => _PersonSheet(
        onSettings: () {
          MadarSheet.close<void>(sheetContext);
          _openOwned(_OwnedPage.settings);
        },
        onSignOut: () {
          MadarSheet.close<void>(sheetContext);
          unawaited(_confirmThenSignOut());
        },
      ),
    );
  }

  /// The person sheet's Sign out asks the same question Settings and Me do.
  Future<void> _confirmThenSignOut() async {
    if (!mounted) return;
    if (!await confirmSignOut(context, ref)) return;
    await _signOut();
  }

  Future<void> _signOut() async {
    // Nobody signs out mid-till — the drawer has to be counted first. THE
    // till is the shell's, the one owner.
    final bridge = ref.read(bridgeProvider);
    if (ref.read(shellProvider).tillOpen) {
      ref
          .read(chromeProvider.notifier)
          .showToast(
            _t('settings.sign_out_shift_open'),
            tone: ChipTone.danger,
            icon: 'lock',
          );
      return;
    }
    bridge.unsubscribeRealtime();
    // Hand the push token back before the session goes: a till that changes
    // hands must stop ringing for whoever just left (APP-6).
    await _fcm?.forget();
    try {
      await bridge.lanStop();
    } on Exception catch (_) {}
    try {
      await bridge.logout(wipeOutbox: false);
    } on Exception catch (_) {}
    ref.read(shellProvider.notifier).refresh();
  }

  // ── alerts, re-auth ────────────────────────────────────────────────────────

  /// Core-raised alert: localized text decided in Rust; the shell renders
  /// an in-app toast + chime + haptic AND posts an OS notification for
  /// notify (so it surfaces when the app is backgrounded); chime-only for
  /// ping, haptic-only for haptic.
  void _onAlert(AlertCommand cmd) {
    switch (cmd) {
      case AlertCommand_Notify(:final title, :final body, :final tag):
        // The chime is not enough on a floor: half these rooms are loud, and
        // a tablet on a stand with the sound down is normal. Ring the tab the
        // alert's own View would take you to, so the glance that follows the
        // toast lands on the right place even after the toast is gone.
        if (mounted) {
          setState(() {
            _ring += 1;
            _bookingRang = _bookingOf(tag) != null;
          });
        }
        // Sticky: a new order deserves attention until someone actually
        // looks — it clears on markIncomingSeen, not on a timer.
        ref
            .read(chromeProvider.notifier)
            .showAlert(
              body.isEmpty ? title : '$title — $body',
              actionLabel: _t('chrome.view'),
              onView: () => _viewAlert(tag),
            );
        _chime();
        MadarHaptics.impact();
        unawaited(_notifications?.post(title: title, body: body, tag: tag));
      case AlertCommand_Ping():
        _chime();
      case AlertCommand_Haptic():
        MadarHaptics.success();
    }
  }

  void _chime() {
    // Prefix cleared: AssetSource prepends 'assets/' by default, which broke
    // the design_system package path (silent chime). The bundled key is
    // 'packages/design_system/assets/sounds/new_order.wav' verbatim.
    final player = _player ??= AudioPlayer()
      ..audioCache = AudioCache(prefix: '');
    unawaited(
      player.play(
        AssetSource('packages/design_system/assets/sounds/new_order.wav'),
      ),
    );
  }

  /// A bridge call 401'd with a live session — present the re-auth sheet
  /// once per request; the guard clears when the flow completes so a later
  /// request re-presents. Online only: re-auth mints a token from the
  /// server, so offline the prompt would be a dead end; the pill tells that
  /// story and the reconnect re-raises the request.
  void _onReauthRequest() {
    if (_reauthShowing || !mounted) return;
    if (!ref.read(tillConnectionProvider).isOnline) return;
    _reauthShowing = true;
    unawaited(_handleAuthPaused().whenComplete(() => _reauthShowing = false));
  }

  Future<void> _handleAuthPaused() async {
    final outcome = await showReauthSheet(context);
    if (!mounted || outcome == null) return;
    switch (outcome) {
      case ReauthOutcome.resumed:
        ref.read(tillConnectionProvider.notifier).sample();
        ref
            .read(chromeProvider.notifier)
            .showToast(
              _t('chrome.sync_resumed'),
              tone: ChipTone.success,
              icon: 'checkmark.circle',
            );
      case ReauthOutcome.signedOut:
        // The core signed them out (a manager removed their account): the
        // shell lands on sign-in, which says so.
        ref.read(shellProvider.notifier).refresh();
      case ReauthOutcome.switchTeller:
        // A different person signs in: the drawer closes first when one is
        // open (the close screen routes onward); a waiter has none to close.
        if (ref.read(shellProvider).tillOpen) {
          _openOwned(_OwnedPage.closeTill);
        } else {
          await _signOut();
        }
    }
  }

  // ── build ──────────────────────────────────────────────────────────────────

  /// The rail's tabs. [locked] is the core's one answer (`till_lock()`): a
  /// cashier device with no open drawer sells nothing, so the rail carries
  /// the Till alone. Settings, sync, sign out and the manager-actions list
  /// stay reachable — they are off the rail (the person button, the outbox
  /// pill, the Till tab's own body), which is why they survive this.
  ///
  /// Waiters and kitchen devices hold no drawer and are never locked; the
  /// core decides that, not this list.
  ///
  /// [hasQueue] is the plan's: the Queue holds bills (floor), online orders
  /// and the kitchen board; Free has the bills, so the tab is there. [inactive] is a till the Free plan switched off: the Sell tab
  /// alone, and it shows the "not active" screen.
  List<_Tab> _tabsFor(
    ShellKind kind, {
    required bool hasFloor,
    required bool locked,
    required bool hasQueue,
    required bool inactive,
    required bool hasCustomers,
  }) => switch (kind) {
    ShellKind.waiter => [
      if (hasFloor) _Tab.floor,
      _Tab.bills,
      if (hasCustomers) _Tab.customers,
      _Tab.me,
    ],
    ShellKind.teller when inactive => [_Tab.sell],
    ShellKind.teller when locked => [_Tab.till],
    ShellKind.teller => [
      _Tab.sell,
      if (hasFloor) _Tab.floor,
      if (hasQueue) _Tab.queue,
      _Tab.orders,
      if (hasCustomers) _Tab.customers,
      _Tab.till,
    ],
  };

  /// Where the shell opens: the room for a waiter, the drawer for a teller
  /// with no till, the room where every sale goes on a table, else Sell.
  _Tab _homeFor(
    ShellKind kind, {
    required bool hasFloor,
    required bool requireTable,
    required bool noTill,
  }) => switch (kind) {
    ShellKind.waiter => hasFloor ? _Tab.floor : _Tab.bills,
    ShellKind.teller =>
      noTill ? _Tab.till : (requireTable && hasFloor ? _Tab.floor : _Tab.sell),
  };

  @override
  Widget build(BuildContext context) {
    ref
      ..listen(alertProvider, (_, next) {
        // The notifier pairs each command with a sequence counter so
        // identical consecutive commands still fire — only the command
        // matters here.
        final cmd = next?.$2;
        if (cmd != null) _onAlert(cmd);
      })
      ..listen(reauthRequestProvider, (_, _) => _onReauthRequest())
      // The Android channel's name is shown in the OS's notification
      // settings; it follows the app's language like every other word.
      ..listen(localeProvider, (prev, next) {
        unawaited(_notifications?.rename(_t('notif.channel')));
        _fcm?.language(next.locale);
      })
      // Realtime ticks keep the badges honest whichever tab is showing: the
      // waiter's Bills count and the teller's Queue count read providers the
      // hidden tabs are not reloading.
      ..listen(ticketTickProvider, (_, _) {
        unawaited(ref.read(orderProvider.notifier).loadOpenTickets());
        if (_kind == ShellKind.teller) {
          unawaited(ref.read(incomingProvider.notifier).loadOpenTickets());
        }
      })
      ..listen(deliveryTickProvider, (_, _) {
        if (_kind == ShellKind.teller) {
          unawaited(ref.read(incomingProvider.notifier).loadDeliveryOrders());
        }
      })
      // The drawer closed under the teller (a force-close, a reconcile):
      // the Till is where the open-till card is.
      ..listen(shellProvider.select((s) => s.route), (prev, next) {
        if (next == AppRoute.openTill && prev != AppRoute.openTill) {
          _select(_Tab.till);
        }
      })
      // An open met a till that was already open here: nothing new was
      // opened, and the teller is told so over whichever tab they land on.
      ..listen(tillAlreadyOpenProvider, (_, _) {
        ref
            .read(chromeProvider.notifier)
            .showToast(
              _t('till.already_open'),
              tone: ChipTone.info,
              icon: 'lock.open',
            );
      });
    // Locale switches must re-resolve every chrome string.
    ref.watch(localeProvider);
    final bridge = ref.bridge;
    final session = ref.watch(shellProvider.select((s) => s.session));
    final route = ref.watch(shellProvider.select((s) => s.route));
    final kind = ShellKind.of((c) => bridge.can(cap: c));
    final hasFloor = ref.watch(orderProvider.select((s) => s.hasFloor));
    // The lock, decided in the core and read here ONCE: the shell asks no
    // screen and no role what is reachable.
    final locked = ref.watch(shellProvider.select((s) => s.locked));
    // The plan, from the core: what Free hides, and whether the plan
    // switched THIS till off. Unknown is Paid, so a paying shop loses nothing.
    final plan = ref.watch(entitlementsProvider);
    final inactive = !kEdition && plan.tillInactive && kind == ShellKind.teller;
    if (inactive != _inactive) {
      // The kept bodies belong to the other state: build them again.
      _inactive = inactive;
      _bodies.clear();
      _chosen = null;
    }
    final hasQueue =
        plan.has(PlanFeature.floor) ||
        plan.has(PlanFeature.online) ||
        plan.has(PlanFeature.kitchen);
    // The Customers tab is for whoever may find a customer: attach one to a
    // sale, or see the list (capabilities, never the role).
    final hasCustomers =
        bridge.can(cap: Cap.customersView) ||
        bridge.can(cap: Cap.customersAttach);
    final tabs = _tabsFor(
      kind,
      hasFloor: hasFloor,
      locked: locked,
      hasQueue: hasQueue,
      inactive: inactive,
      hasCustomers: hasCustomers,
    );
    final home = _homeFor(
      kind,
      hasFloor: hasFloor,
      requireTable: session?.requireTableForOrders ?? false,
      noTill: !inactive && (locked || route == AppRoute.openTill),
    );
    // Every stack the shell keeps: the rail's tabs plus the teller's
    // off-rail Settings owner.
    final stackTabs = [...tabs, if (kind == ShellKind.teller) _Tab.settings];
    var current = _chosen ?? home;
    if (!stackTabs.contains(current)) current = home;
    _bodies.putIfAbsent(current, () => _body(current));
    _current = current;
    final stackCanPop = _stacks[current]!.currentState?.canPop() ?? false;

    final billsReady = ref.watch(
      orderProvider.select((s) => s.openTickets.where((t) => t.ready).length),
    );
    final queueBadge = ref.watch(incomingProvider.select((s) => s.queueBadge));
    final pill = ref.watch(
      tillConnectionProvider.select(
        (c) => (c.pill, c.pillCount, c.pillWordKey),
      ),
    );
    final online = ref.watch(tillConnectionProvider.select((c) => c.isOnline));
    final authPaused = ref.watch(
      tillConnectionProvider.select((c) => c.authPaused),
    );
    final clockSkewMinutes = ref.watch(
      tillConnectionProvider.select((c) => c.clockSkewMinutes),
    );
    final freshnessBanner = ref.watch(
      tillConnectionProvider.select((c) => c.freshnessBanner),
    );
    final deviceCode = ref.watch(deviceCodeProvider);
    final colors = context.madarColors;
    final layout = context.madarLayout;

    final name = session?.displayName ?? '';
    final person = MadarPerson(
      name: name,
      initial: name.isEmpty ? '·' : name.characters.first.toUpperCase(),
      online: online,
    );
    final (pillState, pillCount, pillWordKey) = pill;
    final pillWord = bridge.tr(key: pillWordKey);

    final banners = <Widget>[
      if (authPaused)
        NoticeBanner(
          text: bridge.tr(key: 'chrome.auth_paused'),
          icon: 'lock',
          onTap: _onReauthRequest,
          trailing: Text(
            bridge.tr(key: 'chrome.auth_paused_action'),
            style: MadarType.label.copyWith(color: colors.warning),
          ),
        ),
      if (clockSkewMinutes.abs() >= _clockSkewBannerMinutes)
        NoticeBanner(
          text: bridge.tr(key: 'chrome.clock_skew'),
          icon: 'clock',
        ),
      if (freshnessBanner case final key?)
        FreshnessBanner(text: bridge.tr(key: key)),
    ];

    // The top bar took the status-bar inset and, on a phone, the tab bar
    // takes the home indicator; the bodies must not pad for either again.
    final body = MediaQuery.removePadding(
      context: context,
      removeTop: true,
      removeBottom: layout.isPhone,
      child: Column(
        children: [
          if (banners.isNotEmpty)
            Padding(
              padding: EdgeInsetsDirectional.only(
                start: layout.gutter,
                end: layout.gutter,
                top: Space.sm,
              ),
              child: Column(spacing: Space.sm, children: banners),
            ),
          Expanded(
            child: IndexedStack(
              index: stackTabs.indexOf(current),
              children: [
                for (final tab in stackTabs)
                  KeyedSubtree(
                    key: ValueKey(tab),
                    child: _bodies[tab] == null
                        ? const SizedBox.shrink()
                        : MadarTabStack(
                            navigatorKey: _stacks[tab]!,
                            active: tab == current,
                            onStackChanged: _onStackChanged,
                            child: _bodies[tab]!,
                          ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );

    // System back pops the tab in front's page stack first; only at its
    // root does back leave the shell.
    return PopScope<Object?>(
      canPop: !stackCanPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _activeStack?.maybePop();
      },
      child: Material(
        color: colors.chrome,
        child: MadarShellScaffold(
          tabs: [
            for (final tab in tabs)
              MadarTab(
                key: tab.name,
                label: bridge.tr(key: tab.labelKey),
                glyph: tab.glyph,
                badge: switch (tab) {
                  _Tab.bills => billsReady,
                  _Tab.queue => queueBadge,
                  _ => 0,
                },
                // Only the tab you are NOT on: ringing the screen already
                // in front of the teller is noise.
                ring:
                    tab == (_bookingRang ? _Tab.floor : _ringTab) &&
                        tab != current
                    ? _ring
                    : 0,
              ),
          ],
          selectedIndex: tabs.indexOf(current),
          onSelect: (i) => _select(tabs[i]),
          person: person,
          onPersonTap: () => unawaited(_openPerson()),
          // The kit's own board, for whoever is building on it. Debug
          // builds only; it is not a row anybody sells from.
          onMarkTap: kDebugMode ? () => _push(GalleryScreen.new) : null,
          topBar: MadarTopBar(
            title: _branchName(bridge, session),
            subtitle: deviceCode,
            pill: MadarOutboxPill(
              state: pillState,
              label: pillWord,
              count: pillCount,
              onTap: () => _openOwned(_OwnedPage.sync),
            ),
          ),
          // A booked table that is not free is said on every tab. Always around
          // the body: a wrapper that came and went would remount the tabs.
          body: ClashWatch(on: stackTabs.contains(_Tab.floor), child: body),
        ),
      ),
    );
  }

  /// The branch the device is bound to; the session's name is the fallback
  /// on a device whose binding lost its label.
  String _branchName(MadarBridge bridge, SessionSnapshot? session) {
    try {
      final bound = bridge.deviceConfig().branchName?.trim();
      if (bound != null && bound.isNotEmpty) return bound;
    } on Object catch (_) {}
    // Never the raw id: a UUID is not a place anybody works.
    return bridge.tr(key: 'login.branch');
  }
}

/// A page the shell opens from outside any tab, with the tab that owns it.
enum _OwnedPage {
  settings,
  sync,
  orders,
  closeTill;

  Widget build() => switch (this) {
    _OwnedPage.settings => const SettingsScreen(),
    _OwnedPage.sync => const SyncScreen(),
    _OwnedPage.orders => const OrderHistoryScreen(),
    _OwnedPage.closeTill => const CloseTillScreen(),
  };
}

/// The name sheet: who is signed in, Language, Settings, Sign out. That is
/// the whole of "More" — the rail, the drawer and the More sheet are gone.
class _PersonSheet extends ConsumerWidget {
  const _PersonSheet({required this.onSettings, required this.onSignOut});

  final VoidCallback onSettings;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    final session = ref.watch(shellProvider.select((s) => s.session));
    final online = ref.watch(tillConnectionProvider.select((c) => c.isOnline));
    final tillOpen = ref.watch(shellProvider.select((s) => s.tillOpen));
    final name = session?.displayName ?? '';
    final role = session?.role ?? '';
    final roleWord = bridge.tr(key: 'role.$role');
    final person = MadarPerson(
      name: name,
      initial: name.isEmpty ? '·' : name.characters.first.toUpperCase(),
      online: online,
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsetsDirectional.all(Space.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.lg,
          children: [
            Row(
              spacing: Space.md,
              children: [
                MadarAvatar(person: person),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MadarClippedText(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MadarType.h2.copyWith(color: colors.textPrimary),
                      ),
                      // The role word only once the core knows it; a raw
                      // key is not a job title.
                      if (roleWord != 'role.$role')
                        Text(
                          roleWord,
                          style: MadarType.bodySm.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.sm,
              children: [
                MadarSectionHeader(text: bridge.tr(key: 'settings.language')),
                const LanguageSegment(),
              ],
            ),
            MadarCard(
              flush: true,
              child: MadarRow(
                title: bridge.tr(key: 'settings.title'),
                glyph: MadarGlyph.settings,
                dense: true,
                onTap: onSettings,
              ),
            ),
            MadarButton(
              label: bridge.tr(key: 'settings.sign_out'),
              glyph: MadarGlyph.signOut,
              variant: MadarButtonVariant.danger,
              enabled: !tillOpen,
              tooltip: tillOpen
                  ? bridge.tr(key: 'settings.sign_out_shift_open')
                  : null,
              onTap: onSignOut,
            ),
          ],
        ),
      ),
    );
  }
}
