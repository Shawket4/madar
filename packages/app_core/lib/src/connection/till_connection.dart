import 'package:design_system/design_system.dart' show OutboxState;
import 'package:flutter/foundation.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Can this till reach the server right now?
///
/// The ONE reachability fact on the till. Only [offline] may be worded
/// "offline"; [unknown] is said as "checking".
enum ServerReach {
  /// No evidence yet: the app just started or woke from sleep and the first
  /// check has not answered, or nobody is signed in.
  unknown,

  /// The core confirmed the server answers (one success is enough).
  online,

  /// The core confirmed the server cannot be reached (two failures in a row).
  offline,
}

/// The live stream (realtime) as the till sees it.
enum RealtimeLink {
  /// No subscription: signed out, in the background, or a plan without the
  /// live stream (Free).
  off,

  /// Subscribed, the first connection not made yet.
  connecting,

  /// Connected: changes arrive as they happen.
  live,

  /// Subscribed but the connection dropped; the core is reconnecting.
  down,
}

/// What is wrong, when something is: the words a screen picks from.
enum ConnectionProblem {
  /// Nothing.
  none,

  /// The server cannot be reached (no network, or the server is down hard).
  network,

  /// The server answers but fails (a 5xx): reachable, NOT offline.
  server,

  /// The outbox is parked on a refused sign-in: someone must sign in again.
  auth,
}

/// The shop's local network, as this till's relay sees it. Needs no internet,
/// so it is never gated on [TillConnection.server].
@immutable
class LanLink {
  /// Creates the LAN facts.
  const LanLink({
    this.running = false,
    this.peers = 0,
    this.lastError,
    this.peerSkewMinutes = 0,
    this.status,
  });

  /// The relay is up.
  final bool running;

  /// Live peers (other tills on the same network).
  final int peers;

  /// Why the relay is not up, in the core's words.
  final String? lastError;

  /// The largest clock difference a peer's catch-up frame showed.
  final int peerSkewMinutes;

  /// The core's full view (port, discovery paths), for the device sheet.
  final LanStatusView? status;

  @override
  bool operator ==(Object other) =>
      other is LanLink &&
      other.running == running &&
      other.peers == peers &&
      other.lastError == lastError &&
      other.peerSkewMinutes == peerSkewMinutes &&
      other.status == status;

  @override
  int get hashCode =>
      Object.hash(running, peers, lastError, peerSkewMinutes, status);
}

/// THE till's connection state: one value every screen reads, kept by
/// `tillConnectionProvider` (see `connection_provider.dart`).
///
/// Screens used to keep their own copy of "online", with their own defaults
/// and their own moments of re-reading, and so contradicted each other (the
/// top bar said Online while Settings said Offline). Now there is this one.
/// It mirrors what the core knows; it decides nothing about syncing.
@immutable
class TillConnection {
  /// Creates the state (tests build one directly).
  const TillConnection({
    this.signedIn = false,
    this.server = ServerReach.unknown,
    this.realtime = RealtimeLink.off,
    this.lan = const LanLink(),
    this.pending = 0,
    this.dead = 0,
    this.blocked = 0,
    this.blockedClose = false,
    this.authPaused = false,
    this.lastSyncAt,
    this.checkedAt,
    this.clockSkewMinutes = 0,
    this.freshnessBanner,
    this.problem = ConnectionProblem.none,
    this.reconnects = 0,
    this.sync,
  });

  /// A person is signed in on this till. Signed out, [server] is unknown.
  final bool signedIn;

  /// Can the till reach the server right now.
  final ServerReach server;

  /// The live stream.
  final RealtimeLink realtime;

  /// The local network.
  final LanLink lan;

  /// Outbox commands waiting to go (queued or being sent). Not a
  /// reachability fact: a till with a backlog can be perfectly online.
  final int pending;

  /// Outbox commands the server refused: someone has to act.
  final int dead;

  /// Commands of any kind held behind a refused one.
  final int blocked;

  /// The drawer's own close is among the held commands.
  final bool blockedClose;

  /// The outbox is parked until someone signs in again.
  final bool authPaused;

  /// When the last pull from the server completed (null = never).
  final DateTime? lastSyncAt;

  /// When the last connection check finished (null = none since start).
  final DateTime? checkedAt;

  /// Server minus device clock, in minutes.
  final int clockSkewMinutes;

  /// The core's i18n key for the data-freshness banner, when one is due.
  final String? freshnessBanner;

  /// What is wrong, if anything.
  final ConnectionProblem problem;

  /// Bumped every time the till comes back online after being offline. Work
  /// that must happen on a reconnect (reconcile the till, re-run a search)
  /// listens to this, so every screen sees the same edge.
  final int reconnects;

  /// The core's full sync view, for the sync center's detail rows.
  final SyncStatusView? sync;

  /// The server answers.
  bool get isOnline => server == ServerReach.online;

  /// The server is confirmed unreachable.
  bool get isOffline => server == ServerReach.offline;

  /// There is work waiting: queued or refused.
  bool get hasQueuedWork => pending > 0 || dead > 0;

  /// The top bar's pill. Refused work outranks everything (it needs a
  /// person); offline is a supported mode, not an error.
  OutboxState get pill {
    if (dead > 0) return OutboxState.stuck;
    return switch (server) {
      ServerReach.offline => OutboxState.offline,
      ServerReach.unknown => OutboxState.checking,
      ServerReach.online =>
        pending > 0 ? OutboxState.queued : OutboxState.synced,
    };
  }

  /// The count beside the pill's word: refused rows when stuck, else queued.
  int get pillCount => dead > 0 ? dead : pending;

  /// The pill's word, as a core i18n key.
  String get pillWordKey => switch (pill) {
    OutboxState.synced => 'chrome.online',
    OutboxState.queued => 'chrome.queued',
    OutboxState.offline => 'chrome.offline',
    OutboxState.stuck => 'chrome.stuck',
    OutboxState.checking => 'chrome.checking',
  };

  /// Copy with fields replaced.
  TillConnection copyWith({
    bool? signedIn,
    ServerReach? server,
    RealtimeLink? realtime,
    LanLink? lan,
    int? pending,
    int? dead,
    int? blocked,
    bool? blockedClose,
    bool? authPaused,
    DateTime? lastSyncAt,
    DateTime? checkedAt,
    int? clockSkewMinutes,
    String? freshnessBanner,
    bool clearFreshnessBanner = false,
    ConnectionProblem? problem,
    int? reconnects,
    SyncStatusView? sync,
  }) {
    return TillConnection(
      signedIn: signedIn ?? this.signedIn,
      server: server ?? this.server,
      realtime: realtime ?? this.realtime,
      lan: lan ?? this.lan,
      pending: pending ?? this.pending,
      dead: dead ?? this.dead,
      blocked: blocked ?? this.blocked,
      blockedClose: blockedClose ?? this.blockedClose,
      authPaused: authPaused ?? this.authPaused,
      lastSyncAt: lastSyncAt ?? this.lastSyncAt,
      checkedAt: checkedAt ?? this.checkedAt,
      clockSkewMinutes: clockSkewMinutes ?? this.clockSkewMinutes,
      freshnessBanner: clearFreshnessBanner
          ? null
          : (freshnessBanner ?? this.freshnessBanner),
      problem: problem ?? this.problem,
      reconnects: reconnects ?? this.reconnects,
      sync: sync ?? this.sync,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TillConnection &&
      other.signedIn == signedIn &&
      other.server == server &&
      other.realtime == realtime &&
      other.lan == lan &&
      other.pending == pending &&
      other.dead == dead &&
      other.blocked == blocked &&
      other.blockedClose == blockedClose &&
      other.authPaused == authPaused &&
      other.lastSyncAt == lastSyncAt &&
      other.checkedAt == checkedAt &&
      other.clockSkewMinutes == clockSkewMinutes &&
      other.freshnessBanner == freshnessBanner &&
      other.problem == problem &&
      other.reconnects == reconnects &&
      other.sync == sync;

  @override
  int get hashCode => Object.hash(
    signedIn,
    server,
    realtime,
    lan,
    pending,
    dead,
    blocked,
    blockedClose,
    authPaused,
    lastSyncAt,
    checkedAt,
    clockSkewMinutes,
    freshnessBanner,
    problem,
    reconnects,
    sync,
  );

  @override
  String toString() =>
      'TillConnection(server: ${server.name}, realtime: ${realtime.name}, '
      'pending: $pending, dead: $dead, authPaused: $authPaused, '
      'problem: ${problem.name}, reconnects: $reconnects, '
      'lan: ${lan.running ? lan.peers : '-'})';
}
