// Renders Settings, Sync and Me to PNG so they can be LOOKED at.
//
// There is no simulator on the machines this repo is usually worked on, and a
// refused outbox row is not something you review by reading its widget tree.
// Set MADAR_RENDER=true and the test writes `build/render/*.png`: Settings on
// the iPad (light and dark) and on a phone, the Sync screen with waiting,
// stuck and blocked rows, and the waiter's Me tab on both, the phone in
// Arabic so the mirroring is visible. Left unset it still builds every board
// and fails on any layout exception, which is the part CI cares about.
//
// The strings in here are fixture text, not app strings; the app's own words
// come through `bridge.tr`.

import 'dart:io';
import 'dart:typed_data' show ByteData;
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_settings/feature_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _render = bool.fromEnvironment('MADAR_RENDER');

/// The iPad, landscape — the primary target.
const Size _ipad = Size(1194, 834);

/// A phone — the real fallback.
const Size _phone = Size(390, 844);

// ── The core's words ───────────────────────────────────────────────────
//
// Read from the core's own tables (`i18n.rs`), so the pictures carry the
// words a device shows and a key the core lacks shows up as a raw key.

late final Map<String, String> _en;
late final Map<String, String> _ar;

Map<String, String> _words(String src, String fnSig) {
  final start = src.indexOf(fnSig);
  if (start < 0) return const {};
  var body = src.substring(start + fnSig.length);
  final end = body.indexOf('\nfn ');
  if (end >= 0) body = body.substring(0, end);
  final arm = RegExp(r'"([a-z0-9_.]+)"\s*=>\s*(?:\{\s*)?"((?:[^"\\]|\\.)*)"');
  return {
    for (final m in arm.allMatches(body))
      m.group(1)!: m.group(2)!.replaceAll(r'\"', '"').replaceAll(r'\n', '\n'),
  };
}

void _loadWords() {
  final src = File(
    '../../../rust-core/crates/madar-core/src/i18n.rs',
  ).readAsStringSync();
  _en = _words(src, "fn en(key: &str) -> Option<&'static str> {");
  _ar = _words(src, "fn ar(key: &str) -> Option<&'static str> {");
}

const _session = SessionSnapshot(
  userId: 'u1',
  displayName: 'Sara',
  role: 'teller',
  currencyCode: 'EGP',
  taxRate: 0.14,
  taxInclusive: true,
  serviceChargeRate: 0.12,
  serviceChargeTaxable: false,
  requireTableForOrders: true,
  online: true,
  permissionsLoaded: true,
);

const _manager = SessionSnapshot(
  userId: 'u3',
  displayName: 'Mona',
  role: 'branch_manager',
  currencyCode: 'EGP',
  taxRate: 0.14,
  taxInclusive: true,
  serviceChargeRate: 0.12,
  serviceChargeTaxable: false,
  requireTableForOrders: true,
  online: true,
  permissionsLoaded: true,
);

const _waiter = SessionSnapshot(
  userId: 'u2',
  displayName: 'Ahmed',
  role: 'waiter',
  currencyCode: 'EGP',
  taxRate: 0.14,
  taxInclusive: true,
  serviceChargeRate: 0.12,
  serviceChargeTaxable: false,
  requireTableForOrders: true,
  online: true,
  permissionsLoaded: true,
);

const _config = DeviceConfigView(
  branchId: 'b1',
  branchName: 'Zamalek St.',
  printerHost: '192.168.1.50',
  printerPort: 9100,
  printerBrand: 'epson',
  printerTransport: 'lan',
  reconfiguring: false,
  configured: true,
);

/// A teller's queue: two sales waiting, a cash-out mid-send, a charge the
/// server refused, and one sale stranded behind a dead till opening.
/// A refused void as the core hands it over: on an Arabic till each Latin part
/// keeps its own order.
OutboxItemView _refused({required bool arabic}) {
  String typed(String s) => arabic ? '\u2068$s\u2069' : s;
  final items = [
    '\u20662\u2069× ${typed('Latte')}',
    typed('Cheesecake'),
  ].join(arabic ? '، ' : ', ');
  return OutboxItemView(
    id: 'refused',
    opType: 'void_lines',
    status: 'dead',
    blocked: false,
    attempts: 3,
    lastError: 'Ticket T-0410 is already settled',
    eventAt: '2026-09-11T19:12:00Z',
    amountMinor: 18500,
    about: '\u2066#36B-12\u2069 · $items · ${typed('table by the door')}',
  );
}

const _tellerOutbox = [
  OutboxItemView(
    blocked: false,
    id: 'o1',
    opType: 'create_order',
    status: 'pending',
    attempts: 2,
    eventAt: '2026-09-11T19:38:00Z',
  ),
  OutboxItemView(
    blocked: false,
    id: 'o2',
    opType: 'cash_movement',
    status: 'inflight',
    attempts: 0,
    eventAt: '2026-09-11T19:40:00Z',
  ),
  OutboxItemView(
    blocked: false,
    id: 'o3',
    opType: 'settle_open_ticket',
    status: 'dead',
    attempts: 3,
    lastError: 'Ticket T-0410 is already settled',
    eventAt: '2026-09-11T19:12:00Z',
    amountMinor: 18500,
    about: '#36B-12 · 2× Latte, Cheesecake · table by the door',
  ),
];

/// The drawer that will not close: the shift opening was refused, so every
/// later op of that till is HELD — a sale, the drawer money, and the close
/// itself. The sync center used to count the sale alone, so the teller saw
/// "1 blocked" and no hint that the drawer could not finish.
const _wedgedTillOutbox = [
  OutboxItemView(
    blocked: false,
    id: 'sh1:open',
    opType: 'open_till',
    status: 'dead',
    attempts: 3,
    lastError: 'That drawer is already open on another device',
    eventAt: '2026-09-11T18:00:00Z',
  ),
  OutboxItemView(
    blocked: true,
    id: 'o9',
    opType: 'create_order',
    status: 'pending',
    attempts: 0,
    eventAt: '2026-09-11T18:20:00Z',
  ),
  OutboxItemView(
    blocked: true,
    id: 'c9',
    opType: 'cash_movement',
    status: 'pending',
    attempts: 0,
    eventAt: '2026-09-11T18:40:00Z',
  ),
  OutboxItemView(
    blocked: true,
    id: 'sh1:close',
    opType: 'close_till',
    status: 'pending',
    attempts: 0,
    eventAt: '2026-09-11T22:00:00Z',
  ),
];

/// A waiter's queue: two rounds waiting and one the server refused.
const _waiterOutbox = [
  OutboxItemView(
    blocked: false,
    id: 'w1',
    opType: 'ticket_add_round',
    status: 'pending',
    attempts: 0,
    eventAt: '2026-09-11T19:20:00Z',
  ),
  OutboxItemView(
    blocked: false,
    id: 'w2',
    opType: 'open_ticket',
    status: 'pending',
    attempts: 1,
    eventAt: '2026-09-11T18:47:00Z',
  ),
  OutboxItemView(
    blocked: false,
    id: 'w3',
    opType: 'ticket_add_round',
    status: 'dead',
    attempts: 2,
    lastError: 'Table T5 has no open ticket',
    eventAt: '2026-09-11T18:30:00Z',
  ),
];

TicketLineView _line(String name, int qty, int minor, int round) =>
    TicketLineView(
      isCombo: false,
      id: '$name-$round',
      name: name,
      qty: qty,
      modifiers: const [],
      lineTotalMinor: minor,
      voided: false,
      roundNumber: round,
      roundFiredAt: '2026-09-11T19:02:00Z',
    );

final _bills = <TicketView>[
  TicketView(
    ready: true,
    id: 'tk-1',
    ticketRef: 'T-0412',
    tableId: 't5',
    status: 'ready',
    customerName: 'Omar',
    guestCount: 4,
    waiterName: 'Ahmed',
    subtotalMinor: 23500,
    openedAt: '2026-09-11T18:40:00Z',
    queuedOffline: false,
    lines: [_line('Coke', 2, 5000, 1), _line('Grill', 2, 18500, 3)],
  ),
  TicketView(
    ready: false,
    id: 'tk-2',
    ticketRef: 'T-0415',
    tableId: 't8',
    status: 'open',
    guestCount: 2,
    waiterName: 'Ahmed',
    subtotalMinor: 14500,
    openedAt: '2026-09-11T19:05:00Z',
    queuedOffline: true,
    lines: [_line('Tea', 2, 3000, 1), _line('Cake', 1, 11500, 2)],
  ),
  TicketView(
    ready: false,
    id: 'tk-3',
    ticketRef: 'T-0409',
    tableId: 't2',
    status: 'open',
    guestCount: 3,
    waiterName: 'Hany',
    subtotalMinor: 41000,
    openedAt: '2026-09-11T18:10:00Z',
    queuedOffline: false,
    lines: [_line('Pizza', 3, 41000, 1)],
  ),
];

SyncStatusView _status() => SyncStatusView(
  repairedTypes: const [],
  catalogFreshness: const FreshnessView(state: 'fresh'),
  blockedClose: false,
  pendingOutbox: 2,
  deadOutbox: 1,
  blocked: 1,
  freshness: const FreshnessView(state: 'fresh'),
  online: true,
  authPaused: false,
  phase: 'idle',
  assets: AssetSyncView(
    needed: 0,
    missing: 0,
    downloading: false,
    bytesDone: BigInt.zero,
    bytesTotal: BigInt.zero,
  ),
);

PaidTwiceView _second(String words, String who) => PaidTwiceView(
  id: 'o3',
  tillId: 's1',
  certain: true,
  amountMinor: 17100,
  cashMinor: 17100,
  words: words,
  short: words,
  who: who,
);

class _FakeBridge implements MadarBridge {
  _FakeBridge({
    this.lang = 'en',
    this.session = _session,
    this.outbox = _tellerOutbox,
    SyncStatusView? status,
    this.tillOpen = true,
  }) : status = status ?? _status();

  /// Recorded full re-downloads (long-press Sync).
  int fullSyncs = 0;

  /// The server will not serve this tablet's offline list until a manager
  /// keys it.
  bool offlineNeedsManager = false;

  /// The core refuses the discard with this (N1), when set.
  MadarError? discardError;

  /// The core's words for what becomes of a row thrown away.
  String discardKey = 'sync.discard_body';

  /// Money taken for a bill that was paid already, and what was said of it.
  List<PaidTwiceView> twice = const [];
  final List<String> closed = [];

  /// The core finds nothing to clear under that id.
  bool gone = false;

  /// What the core says about throwing a refused op away (CORE-W2-3).
  ActDecisionView discardDecision = const ActDecisionView(
    outcome: 'allow',
    reason: '',
  );

  /// Metrics loads.
  int metricsCalls = 0;

  /// The open bills as the local store holds them now; manual syncs asked
  /// for (a person's pull) and what landing one does to the local rows.
  List<TicketView> bills = _bills;
  int syncs = 0;
  void Function()? onSync;

  final String lang;
  final SessionSnapshot session;
  final List<OutboxItemView> outbox;
  final SyncStatusView status;
  final bool tillOpen;

  /// The device view the core answers (Settings › Printer reads it).
  DeviceConfigView config = _config;
  int footerWrites = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #offlineSignInNeedsManager) {
      return offlineNeedsManager;
    }
    final can = fakeCanInvocation(invocation, () => currentSession()?.role);
    if (can != null) return can;
    final usb = fakeUsbInvocation(invocation);
    if (usb != null) return usb;
    final name = invocation.memberName;
    if (name == #tr) {
      final key = invocation.namedArguments[#key] as String? ?? '';
      return (lang == 'ar' ? _ar[key] : _en[key]) ?? key;
    }
    if (name == #locale) return lang;
    if (name == #formatMoney) {
      final a = invocation.namedArguments;
      return MadarFormat.money(
        a[#minor] as int,
        currency: a[#currency] as String,
        signed: a[#signed] as bool,
        locale: lang,
      );
    }
    if (name == #formatStamp) {
      final at = DateTime.parse(invocation.namedArguments[#rfc3339] as String);
      return MadarFormat.stamp(
        at,
        DateTime(at.year, at.month, at.day),
        locale: lang,
      );
    }
    if (name == #datePickerChrome) {
      return fakeDatePickerChrome(arabic: lang == 'ar');
    }
    if (name == #posMetricsPresets) {
      return [
        for (final k in [
          'today',
          'yesterday',
          'this_week',
          'this_month',
          'last_7_days',
          'custom',
        ])
          MetricsPresetView(
            key: k,
            label: (lang == 'ar' ? _ar : _en)['metrics.preset.$k'] ?? k,
          ),
      ];
    }
    if (name == #posMetrics) {
      metricsCalls += 1;
      return Future<PosMetricsView>.value(_metrics(lang));
    }
    if (name == #isRtl) return lang == 'ar';
    if (name == #currentSession) return session;
    if (name == #appRoute) return AppRoute.order;
    if (name == #deviceConfig) return config;
    // This till's say on automatic kitchen chits (Settings > Printer).
    if (name == #kitchenChitOverride) return 'follow';
    if (name == #setKitchenChitOverride) return Future<void>.value();
    if (name == #setDeviceReceiptStub || name == #setDeviceReceiptGetMadar) {
      footerWrites++;
      return Future<void>.value();
    }
    if (name == #deviceCode) return 'T1';
    if (name == #refreshConnectivity) return Future<bool>.value(true);
    if (name == #refreshCatalog) return Future<void>.value();
    if (name == #syncNow) {
      syncs++;
      onSync?.call();
      return Future<SyncStatusView>.value(status);
    }
    if (name == #syncFull) {
      fullSyncs += 1;
      return Future<SyncStatusView>.value(status);
    }
    // The one owner's sync read: this person's OWN open till, or none.
    if (name == #ownOpenTill) {
      final t = tillOpen
          ? const TillView(
              id: 's1',
              branchId: 'b1',
              tellerId: 'u1',
              tellerName: 'Sara',
              openingCashMinor: 50000,
              openedAt: '2026-09-11T09:00:00Z',
              status: 'open',
              isOpen: true,
              verification: 'server',
              openedWhileAnotherOpen: false,
            )
          : null;
      return (t?.isOpen ?? false) ? t : null;
    }
    if (name == #currentTill) {
      return Future<TillView?>.value(
        tillOpen
            ? const TillView(
                id: 's1',
                branchId: 'b1',
                tellerId: 'u1',
                tellerName: 'Sara',
                openingCashMinor: 50000,
                openedAt: '2026-09-11T09:00:00Z',
                status: 'open',
                isOpen: true,
                verification: 'server',
                openedWhileAnotherOpen: false,
              )
            : null,
      );
    }
    if (name == #kdsListStations) {
      return Future<List<KdsStationView>>.value(const []);
    }
    if (name == #pendingOutboxCount) return Future<int>.value(outbox.length);
    if (name == #recentLogs) {
      return Future<List<DiagLogView>>.value(const [
        DiagLogView(
          at: '2026-09-11T19:12:04Z',
          level: 'warn',
          message: 'settle_open_ticket refused: already settled',
        ),
      ]);
    }
    if (name == #floorLayout) {
      return Future<FloorLayoutView>.value(
        const FloorLayoutView(sections: [], tables: []),
      );
    }
    if (name == #listOutbox) return Future<List<OutboxItemView>>.value(outbox);
    if (name == #syncStatus) return status;
    if (name == #formatTime) {
      final at = invocation.namedArguments[#rfc3339] as String? ?? '';
      return at.length >= 16 ? at.substring(11, 16) : at;
    }
    if (name == #isRealtimeSubscribed) return true;
    if (name == #paidTwice) return twice;
    if (name == #closeSecondPayment) {
      final a = invocation.namedArguments;
      closed.add('${a[#id]} kept=${a[#inDrawer]}');
      return Future<bool>.value(!gone);
    }
    if (name == #decideDiscard) return discardDecision;
    if (name == #discardQuestion) {
      return (lang == 'ar' ? _ar : _en)[discardKey];
    }
    if (name == #discardOutboxItem && discardError != null) {
      return Future<bool>.error(discardError!);
    }
    // The branch routes to the till, so Diagnostics names the mode.
    if (name == #kitchenRoutingMode) return Future<String?>.value('till');
    if (name == #lanActive) return true;
    if (name == #lanStatus) {
      return const LanStatusView(
        peerSkewMinutes: 0,
        running: true,
        peerCount: 2,
        manualHubCount: 0,
        tcpPort: 47600,
        beaconActive: true,
        mdnsActive: true,
        nativeDiscoveryActive: true,
      );
    }
    if (name == #lanPeerCount) return 2;
    if (name == #clockSkewMinutes) return 0;
    if (name == #baseUrl) return 'https://api.madar-pos.cloud';
    if (name == #version) return '0.5.1';
    if (name == #environment) return 'prod';
    if (name == #listOpenTickets) return Future<List<TicketView>>.value(bills);
    if (name == #setLocale) return null;
    return null;
  }
}

Future<void> _shoot(
  WidgetTester tester, {
  required Size size,
  required ThemeData theme,
  required Widget home,
  required _FakeBridge bridge,
  required String name,
  bool rtl = false,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey('shot'),
      child: ProviderScope(
        overrides: [bridgeProvider.overrideWithValue(bridge)],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme,
          locale: Locale(rtl ? 'ar' : 'en'),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Directionality(
            textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
            child: home,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  expect(tester.takeException(), isNull, reason: '$name laid out cleanly');

  await _save(tester, name);
}

/// Rasterise the shot boundary to `build/render/<name>.png`. The engine
/// completes `toImage` on a real thread, so it runs under `runAsync` — the
/// fake-async test clock never advances a real future on its own.
Future<void> _save(WidgetTester tester, String name) async {
  if (!_render) return;
  final boundary =
      tester.renderObject(find.byKey(const ValueKey('shot')))
          as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final dir = Directory('build/render')..createSync(recursive: true);
    File('${dir.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// The real Plex faces, so the picture shows what a person would read.
/// Without this the test binding substitutes its block font.
Future<void> _loadFonts() async {
  const cuts = ['Regular', 'Medium', 'SemiBold', 'Bold'];
  const dir = '../../design_system/assets/fonts';
  for (final family in [MadarType.fontFamily, MadarType.monoFamily]) {
    final loader = FontLoader('packages/${MadarType.fontPackage}/$family');
    for (final cut in cuts) {
      final file = File('$dir/$family-$cut.ttf');
      if (!file.existsSync()) return;
      loader.addFont(file.readAsBytes().then(ByteData.sublistView));
    }
    await loader.load();
  }
}

/// An offline day's metrics, as the core would answer.
PosMetricsView _metrics(String lang) => PosMetricsView(
  preset: 'today',
  fromDate: '2026-09-17',
  toDate: '2026-09-17',
  rangeLabel: 'Sep 17',
  source: 'device',
  offlineNote: (lang == 'ar' ? _ar : _en)['metrics.offline_note']!
      .replaceAll('{days}', '2')
      .replaceAll('{since}', 'Sep 15, 11:00 AM'),
  itemsNote: (lang == 'ar' ? _ar : _en)['metrics.items_missing']!.replaceAll(
    '{count}',
    '1',
  ),
  currencyCode: 'EGP',
  netSalesMinor: 254000,
  grossSalesMinor: 260000,
  refundedAmountMinor: 6000,
  orderCount: 23,
  averageTicketMinor: 11043,
  tenders: const [
    MetricsTenderView(
      method: 'cash',
      label: 'Cash',
      amountMinor: 180000,
      orderCount: 17,
      share: 0.69,
    ),
    MetricsTenderView(
      method: 'card',
      label: 'Card',
      amountMinor: 80000,
      orderCount: 6,
      share: 0.31,
    ),
  ],
  voidedCount: 1,
  voidedAmountMinor: 4500,
  refundedOrdersCount: 0,
  refundsIssuedCount: 2,
  refundsIssuedAmountMinor: 6000,
  topItems: const [
    MetricsItemView(name: 'Latte', quantity: 14, revenueMinor: 91000, share: 1),
    MetricsItemView(
      name: 'Croissant with a very long name indeed',
      quantity: 9,
      revenueMinor: 40500,
      share: 0.64,
    ),
  ],
  hourly: [
    for (var h = 0; h < 24; h++)
      MetricsHourView(
        hour: h,
        label: h.toString().padLeft(2, '0'),
        orderCount: h >= 8 && h <= 20 ? 2 : 0,
        netSalesMinor: h >= 8 && h <= 20 ? 20000 : 0,
        share: h >= 8 && h <= 20 ? (h == 13 ? 1 : 0.5) : 0,
      ),
  ],
);

void main() {
  setUpAll(() async {
    _loadWords();
    await _loadFonts();
  });

  testWidgets('settings on the iPad', (tester) async {
    await _shoot(
      tester,
      size: _ipad,
      theme: MadarTheme.light(),
      home: const SettingsScreen(),
      bridge: _FakeBridge(),
      name: 'settings-tablet',
    );
    // The refusal is on the page, in the server's words, with its answer.
    expect(find.text('Ticket T-0410 is already settled'), findsOneWidget);
    expect(find.text('Discard'), findsOneWidget);
    expect(find.text('Retry all'), findsOneWidget);
    // Sign out is on the page but says why it is off.
    expect(find.text(_en['settings.sign_out_shift_open']!), findsOneWidget);
  });

  testWidgets('the Animations setting switches and persists', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = _ipad;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final saved = <MotionChoice>[];
    final container = ProviderContainer(
      overrides: [
        bridgeProvider.overrideWithValue(_FakeBridge()),
        motionChoicePersisterProvider.overrideWithValue(saved.add),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: MadarTheme.light(),
          home: const Scaffold(body: Center(child: MotionSegment())),
        ),
      ),
    );
    expect(container.read(motionChoiceProvider), MotionChoice.full);
    await tester.tap(find.text('Reduced'));
    await tester.pump();
    expect(container.read(motionChoiceProvider), MotionChoice.reduced);
    await tester.tap(find.text('System'));
    await tester.pump();
    expect(saved, [MotionChoice.reduced, MotionChoice.system]);
    expect(MotionChoice.parse('nonsense'), MotionChoice.full);
  });

  // Owner, 2026-12-05: the keys on the buttons shown all the time, as a
  // setting that is on by default.
  Future<void> pumpAppearance(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = _ipad;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      MadarKeyLegend.always.value = true;
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [bridgeProvider.overrideWithValue(_FakeBridge())],
        child: MaterialApp(
          theme: MadarTheme.light(),
          home: const Scaffold(
            body: SingleChildScrollView(child: AppearanceCard()),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('Keyboard keys: Always shown by default on a computer; Hold Alt '
      'switches it', (tester) async {
    await pumpAppearance(tester);
    expect(find.text('Keyboard keys'), findsOneWidget);
    expect(MadarKeyLegend.always.value, isTrue);
    await tester.tap(find.text('Hold Alt'));
    await tester.pump();
    expect(MadarKeyLegend.always.value, isFalse);
    await tester.tap(find.text('Always shown'));
    await tester.pump();
    expect(MadarKeyLegend.always.value, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Keyboard keys is not offered on a tablet', (tester) async {
    await pumpAppearance(tester);
    expect(find.text('Keyboard keys'), findsNothing);
    expect(find.text('Animations'), findsOneWidget);
  });

  group('the Sell layout setting', () {
    Future<(ProviderContainer, List<SellLayout>)> pump(
      WidgetTester tester,
      Size size,
      Widget home,
    ) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final saved = <SellLayout>[];
      final container = ProviderContainer(
        overrides: [
          bridgeProvider.overrideWithValue(_FakeBridge()),
          sellLayoutPersisterProvider.overrideWithValue(saved.add),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(theme: MadarTheme.light(), home: home),
        ),
      );
      await tester.pump();
      return (container, saved);
    }

    testWidgets('switches to Fast mode and back, and persists each pick', (
      tester,
    ) async {
      final (container, saved) = await pump(
        tester,
        _ipad,
        const Scaffold(body: Center(child: SellLayoutSection())),
      );
      expect(container.read(sellLayoutProvider), SellLayout.standard);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is MadarSectionHeader && w.text == _en['settings.sell_layout'],
        ),
        findsOneWidget,
      );
      expect(find.text(_en['settings.sell_layout_body']!), findsOneWidget);
      // The Fast mode note shows only while it is on.
      expect(find.text(_en['settings.sell_layout_hint']!), findsNothing);
      await tester.tap(find.text(_en['settings.sell_layout_fast']!));
      await tester.pump();
      expect(container.read(sellLayoutProvider), SellLayout.fast);
      expect(find.text(_en['settings.sell_layout_hint']!), findsOneWidget);
      await tester.tap(find.text(_en['settings.sell_layout_standard']!));
      await tester.pump();
      expect(saved, [SellLayout.fast, SellLayout.standard]);
      expect(SellLayout.parse('nonsense'), SellLayout.standard);
      expect(SellLayout.parse('fast'), SellLayout.fast);
      expect(SellLayout.parse('legacy'), SellLayout.fast);
    });

    testWidgets('is offered on the iPad settings page, to anyone', (
      tester,
    ) async {
      await pump(tester, _ipad, const SettingsScreen());
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(SellLayoutSection), findsOneWidget);
      expect(find.byKey(const ValueKey('sell-layout')), findsOneWidget);
    });

    testWidgets('is not offered on a phone, which always sells standard', (
      tester,
    ) async {
      await pump(
        tester,
        _phone,
        const Scaffold(body: Center(child: SellLayoutSection())),
      );
      expect(find.byKey(const ValueKey('sell-layout')), findsNothing);
    });
  });

  testWidgets('settings on the iPad, dark', (tester) async {
    await _shoot(
      tester,
      size: _ipad,
      theme: MadarTheme.dark(),
      home: const SettingsScreen(),
      bridge: _FakeBridge(),
      name: 'settings-dark',
    );
  });

  testWidgets('settings on a phone', (tester) async {
    await _shoot(
      tester,
      size: _phone,
      theme: MadarTheme.light(),
      home: const SettingsScreen(),
      bridge: _FakeBridge(),
      name: 'settings-phone',
    );
    expect(find.textContaining('Epson'), findsOneWidget);
  });

  testWidgets('sync on a phone', (tester) async {
    await _shoot(
      tester,
      size: _phone,
      theme: MadarTheme.light(),
      home: const SyncScreen(),
      bridge: _FakeBridge(),
      name: 'sync-phone',
    );
    // A refused settle holds nothing, so there is no stranded-sales recovery
    // to offer here — the row above is the whole story.
    expect(find.text('Recover stranded sales'), findsNothing);
  });

  /// Everything held behind a dead shift opening is named, the drawer's own
  /// close included, and the section says what to do about it.
  testWidgets('sync when a dead shift opening wedged the drawer', (
    tester,
  ) async {
    await _shoot(
      tester,
      size: _phone,
      theme: MadarTheme.light(),
      home: const SyncScreen(),
      bridge: _FakeBridge(outbox: _wedgedTillOutbox),
      name: 'sync-wedged-till',
    );
    expect(find.text('Held up'), findsOneWidget);
    // The count is every held op, not the sale alone.
    expect(find.text('3'), findsWidgets);
    // Each one is named — including the close, which used to be invisible.
    expect(find.text('Sale'), findsWidgets);
    expect(find.text('Close till'), findsWidgets);
    expect(
      find.textContaining('its close is waiting'),
      findsOneWidget,
      reason: 'the drawer cannot finish, and the section says so',
    );
    expect(find.text('Recover stranded sales'), findsOneWidget);
  });

  testWidgets('sync when everything is clear', (tester) async {
    await _shoot(
      tester,
      size: _phone,
      theme: MadarTheme.light(),
      home: const SyncScreen(),
      bridge: _FakeBridge(
        outbox: const [],
        status: SyncStatusView(
          repairedTypes: const [],
          catalogFreshness: const FreshnessView(state: 'fresh'),
          blockedClose: false,
          pendingOutbox: 0,
          deadOutbox: 0,
          blocked: 0,
          freshness: const FreshnessView(state: 'fresh'),
          online: true,
          authPaused: false,
          phase: 'idle',
          assets: AssetSyncView(
            needed: 0,
            missing: 0,
            downloading: false,
            bytesDone: BigInt.zero,
            bytesTotal: BigInt.zero,
          ),
        ),
      ),
      name: 'sync-clear',
    );
    expect(find.text("Everything's synced."), findsOneWidget);
    expect(find.text('Waiting'), findsNothing);
  });

  testWidgets('me on the iPad', (tester) async {
    await _shoot(
      tester,
      size: _ipad,
      theme: MadarTheme.light(),
      home: const MeScreen(),
      bridge: _FakeBridge(
        session: _waiter,
        outbox: _waiterOutbox,
        tillOpen: false,
        status: SyncStatusView(
          repairedTypes: const [],
          catalogFreshness: const FreshnessView(state: 'fresh'),
          blockedClose: false,
          pendingOutbox: 2,
          deadOutbox: 1,
          blocked: 0,
          freshness: const FreshnessView(state: 'fresh'),
          online: true,
          authPaused: false,
          phase: 'idle',
          assets: AssetSyncView(
            needed: 0,
            missing: 0,
            downloading: false,
            bytesDone: BigInt.zero,
            bytesTotal: BigInt.zero,
          ),
        ),
      ),
      name: 'me-tablet',
    );
    // MINE only: Hany's bill is not on Ahmed's tab.
    expect(find.text('Omar'), findsOneWidget);
    expect(find.text('T-0415'), findsOneWidget);
    expect(find.text('T-0409'), findsNothing);
    expect(find.text('Table T5 has no open ticket'), findsOneWidget);
  });

  // Pull to refresh: the manual sync, then my bills re-read, so a bill I
  // opened on another tablet shows without waiting for a tick.
  testWidgets('a pull on Me syncs and shows my bills', (tester) async {
    final bridge = _FakeBridge(
      session: _waiter,
      outbox: _waiterOutbox,
      tillOpen: false,
    )..bills = const [];
    await _shoot(
      tester,
      size: _phone,
      theme: MadarTheme.light(),
      home: const MeScreen(),
      bridge: bridge,
      name: 'me-pull',
    );
    expect(find.text('T-0415'), findsNothing);
    bridge.onSync = () => bridge.bills = _bills;

    final box = tester.getRect(find.byType(RefreshIndicator).first);
    await tester.flingFrom(
      Offset(box.center.dx, box.top + 24),
      const Offset(0, 400),
      1200,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(bridge.syncs, 1, reason: 'one manual sync per pull');
    expect(find.text('T-0415'), findsOneWidget, reason: 'my bill shows');
  });

  testWidgets('me on a phone, in Arabic', (tester) async {
    await _shoot(
      tester,
      size: _phone,
      theme: MadarTheme.light(),
      home: const MeScreen(),
      bridge: _FakeBridge(
        lang: 'ar',
        session: _waiter,
        outbox: _waiterOutbox,
        tillOpen: false,
        status: SyncStatusView(
          repairedTypes: const [],
          catalogFreshness: const FreshnessView(state: 'fresh'),
          blockedClose: false,
          pendingOutbox: 2,
          deadOutbox: 1,
          blocked: 0,
          freshness: const FreshnessView(state: 'fresh'),
          online: true,
          authPaused: false,
          phase: 'idle',
          assets: AssetSyncView(
            needed: 0,
            missing: 0,
            downloading: false,
            bytesDone: BigInt.zero,
            bytesTotal: BigInt.zero,
          ),
        ),
      ),
      name: 'me-phone-ar',
      rtl: true,
    );
  });

  testWidgets('the sheets a settings row opens', (tester) async {
    await _shoot(
      tester,
      size: _ipad,
      theme: MadarTheme.light(),
      home: const SettingsScreen(),
      bridge: _FakeBridge(),
      name: 'settings-sheets-base',
    );
    Future<void> open(String row, String expectText, String shot) async {
      // The device rows sit under the Sell layout and Appearance cards now.
      await tester.ensureVisible(find.text(row));
      await tester.pump();
      await tester.tap(find.text(row));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(tester.takeException(), isNull, reason: '$row sheet laid out');
      expect(find.text(expectText), findsOneWidget);
      await _save(tester, shot);
      await tester.tap(find.byType(MadarGlyphTile).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 900));
      expect(tester.takeException(), isNull, reason: '$row sheet closed');
    }

    await open('Printer', 'Test print', 'sheet-printer');
    await open('Diagnostics', 'Environment', 'sheet-diagnostics');
    await open('Device', 'Reconfigure device', 'sheet-device');
    await open('Legal', 'Privacy Policy', 'sheet-legal');
  });

  testWidgets('on Free the receipt footer switches are locked on', (
    tester,
  ) async {
    final bridge = _FakeBridge()
      ..config = const DeviceConfigView(
        branchId: 'b1',
        printerTransport: 'lan',
        reconfiguring: false,
        configured: true,
        receiptFooterLocked: true,
      );
    await _shoot(
      tester,
      size: _ipad,
      theme: MadarTheme.light(),
      home: const SettingsScreen(),
      bridge: bridge,
      name: 'settings-free-footer-base',
    );
    await tester.ensureVisible(find.text('Printer'));
    await tester.pump();
    await tester.tap(find.text('Printer'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(tester.takeException(), isNull);
    final note = find.byKey(const ValueKey('receipt-footer-locked'));
    await tester.ensureVisible(note);
    await tester.pump();
    expect(note, findsOneWidget);
    expect(find.text(coreWord('plan.lock_badge')), findsOneWidget);
    await _save(tester, 'sheet-printer-free');
    // Both switches read On, and Off is disabled: a tap writes nothing.
    final on = coreWord('toggle.on');
    final off = coreWord('toggle.off');
    MadarButton button(String label) => tester.widget<MadarButton>(
      find.widgetWithText(MadarButton, label).first,
    );
    expect(find.widgetWithText(MadarButton, off), findsNWidgets(2));
    for (final b in tester.widgetList<MadarButton>(
      find.widgetWithText(MadarButton, off),
    )) {
      expect(b.enabled, isFalse);
    }
    expect(button(on).variant, MadarButtonVariant.primary);
    await tester.tap(find.widgetWithText(MadarButton, off).first);
    await tester.pump();
    expect(bridge.footerWrites, 0);
  });

  testWidgets("on Paid the receipt footer switches are the device's", (
    tester,
  ) async {
    final bridge = _FakeBridge();
    await _shoot(
      tester,
      size: _ipad,
      theme: MadarTheme.light(),
      home: const SettingsScreen(),
      bridge: bridge,
      name: 'settings-paid-footer-base',
    );
    await tester.ensureVisible(find.text('Printer'));
    await tester.pump();
    await tester.tap(find.text('Printer'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.byKey(const ValueKey('receipt-footer-locked')), findsNothing);
    final off = find.widgetWithText(MadarButton, coreWord('toggle.off'));
    await tester.ensureVisible(off.first);
    await tester.pump();
    for (final b in tester.widgetList<MadarButton>(off)) {
      expect(b.enabled, isTrue);
    }
  });

  testWidgets('settings_has_no_till_picker', (tester) async {
    // A till is a person's session now, not a drawer the device is bound
    // to: Settings offers no till to pick.
    await _shoot(
      tester,
      size: _ipad,
      theme: MadarTheme.light(),
      home: const SettingsScreen(),
      bridge: _FakeBridge(),
      name: 'settings-no-till-picker',
    );
    expect(find.text(_en['settings.till'] ?? 'settings.till'), findsNothing);
    expect(find.text('Printer'), findsOneWidget);
  });

  testWidgets('settings_long_press_full_sync_confirms', (tester) async {
    final bridge = _FakeBridge(session: _manager);
    await _shoot(
      tester,
      size: _phone,
      theme: MadarTheme.light(),
      home: const SyncScreen(),
      bridge: bridge,
      name: 'sync-full-confirm-base',
    );
    final button = find.widgetWithText(MadarButton, _en['sync.push']!);
    await tester.longPress(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(_en['sync.full_confirm_title']!), findsOneWidget);
    expect(find.text(_en['sync.full_confirm_body']!), findsOneWidget);
    await _save(tester, 'sync-full-confirm');
    // Nothing downloads until the manager says yes.
    expect(bridge.fullSyncs, 0);
    await tester.tap(find.text(_en['sync.push']!).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(bridge.fullSyncs, 1);
  });

  // Nobody signs in to the POS with a manager role (managers only set the
  // device up), so the full download must reach a teller too — the old role
  // gate left the long press dead for everyone. The confirm still guards it.
  testWidgets('a teller long-pressing Sync is asked, then downloads', (
    tester,
  ) async {
    final bridge = _FakeBridge();
    await _shoot(
      tester,
      size: _phone,
      theme: MadarTheme.light(),
      home: const SyncScreen(),
      bridge: bridge,
      name: 'sync-teller-longpress',
    );
    await tester.longPress(find.widgetWithText(MadarButton, _en['sync.push']!));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(_en['sync.full_confirm_title']!), findsOneWidget);
    expect(bridge.fullSyncs, 0);
    await tester.tap(find.text(_en['sync.push']!).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(bridge.fullSyncs, 1);
  });

  testWidgets('discarding a refused action asks first', (tester) async {
    await _shoot(
      tester,
      size: _phone,
      theme: MadarTheme.light(),
      home: const SyncScreen(),
      bridge: _FakeBridge(),
      name: 'sync-discard-base',
    );
    await tester.tap(find.text('Discard'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    expect(find.text('Discard this action?'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    await _save(tester, 'sync-discard');
  });

  // Nobody throws money away blind: the row, and the question after it, say
  // how much it is, which sale, and its note.
  for (final arabic in [false, true]) {
    for (final size in [_phone, const Size(1280, 720)]) {
      testWidgets('a refused row says its money and what it was for, '
          '${size.width}, arabic $arabic', (tester) async {
        await _shoot(
          tester,
          size: size,
          theme: MadarTheme.light(),
          home: const SyncScreen(),
          bridge: _FakeBridge(
            lang: arabic ? 'ar' : 'en',
            outbox: [_refused(arabic: arabic)],
          ),
          rtl: arabic,
          name: 'sync-about-${size.width.round()}-$arabic',
        );
        final row = find.byWidgetPredicate(
          (w) => w is MadarListRow && w.minor == 18500,
        );
        final what = find.textContaining('table by the door');
        expect(find.descendant(of: row, matching: what), findsOneWidget);
        expect(find.textContaining('185'), findsOneWidget);
        final words = arabic ? _ar : _en;
        await tester.tap(find.text(words['sync.discard']!));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull);
        expect(what, findsNWidgets(2));
        expect(find.textContaining('185'), findsNWidgets(2));
        // Read in the till's direction: the money, the sale, its items, the
        // note, whatever script each of them is in.
        final ask = find.byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText().contains('185'),
        );
        final said = tester.renderObject<RenderParagraph>(ask.last);
        final text = said.text.toPlainText();
        final at = [
          for (final part in ['185', '36B', 'Latte', 'Cheesecake', 'table'])
            said
                .getBoxesForSelection(
                  TextSelection(
                    baseOffset: text.indexOf(part),
                    extentOffset: text.indexOf(part) + 1,
                  ),
                )
                .single,
        ];
        for (final (i, next) in at.skip(1).indexed) {
          if (next.top > at[i].top + 4) continue; // the next line
          expect(
            arabic ? next.left < at[i].left : next.left > at[i].left,
            isTrue,
            reason: '$at',
          );
        }
        await _save(tester, 'sync-about-ask-${size.width.round()}-$arabic');
      });
    }
  }

  // One question for every kind of row: what goes, then what becomes of it,
  // with both answers on the screen, a long note included.
  for (final (kind, op, key) in [
    ('ordinary', 'open_ticket', 'sync.discard_body'),
    ('money', 'refund_order', 'sync.discard_kept_body'),
    ('vouched', 'settle_open_ticket', 'sync.discard_word_body'),
  ]) {
    for (final lang in ['en', 'ar']) {
      for (final size in [_phone, const Size(1280, 720)]) {
        for (final long in [false, true]) {
          final shot = 'sync-ask-$kind-${size.width.round()}-$lang';
          testWidgets('$shot, long note $long', (tester) async {
            final ar = lang == 'ar';
            final words = ar ? _ar : _en;
            String typed(String s) => ar ? '\u2068$s\u2069' : s;
            final note = long
                ? 'table by the door ' * 200
                : 'table by the door';
            final way = typed(ar ? 'بطاقة' : 'Card');
            final about = switch (kind) {
              'ordinary' => null,
              'money' =>
                '\u2066#36B-12\u2069 · ${typed('Latte')} · $way · ${typed(note)}',
              _ =>
                '\u2066T-BR-260625-0001\u2069 · $way${long ? ' · $note' : ''}',
            };
            final only = words['sync.word_only_here']!;
            final why = kind == 'ordinary'
                ? words['sync.err_bill_not_open']!
                : words['sync.err_kept_money']!;
            await _shoot(
              tester,
              size: size,
              theme: MadarTheme.light(),
              home: const SyncScreen(),
              bridge: _FakeBridge(
                lang: lang,
                outbox: [
                  OutboxItemView(
                    id: 'refused',
                    opType: op,
                    status: 'dead',
                    blocked: false,
                    attempts: 1,
                    lastError: kind == 'vouched' ? '$why $only' : why,
                    eventAt: '2026-09-11T19:12:00Z',
                    amountMinor: kind == 'ordinary' ? null : 18500,
                    about: about,
                  ),
                ],
              )..discardKey = key,
              rtl: ar,
              name: '$shot-row',
            );
            expect(
              find.textContaining(only),
              kind == 'vouched' ? findsOneWidget : findsNothing,
            );
            await tester.tap(find.text(words['sync.discard']!));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));
            expect(tester.takeException(), isNull);
            final body = find.descendant(
              of: find.byType(MadarModalBody),
              matching: find.textContaining(words[key]!),
            );
            expect(body, findsOneWidget);
            final said = tester.widget<Text>(body).data!;
            final what = said.split('\n').first;
            expect(what, contains(words['sync.op_$op']));
            expect(said, endsWith('\n${words[key]}'));
            if (about != null) {
              expect(what, allOf(contains('185'), contains(about)));
            }
            for (final answer in ['common.cancel', 'sync.discard']) {
              final button = find.descendant(
                of: find.byType(MadarModalBody),
                matching: find.text(words[answer]!),
              );
              final at = tester.getRect(button);
              expect((Offset.zero & size).contains(at.topLeft), isTrue);
              expect((Offset.zero & size).contains(at.bottomRight), isTrue);
              expect(button.hitTestable(), findsOneWidget);
            }
            // With a note of a usual length nothing is out of sight.
            final scroll = tester.state<ScrollableState>(
              find.descendant(
                of: find.byType(MadarModalBody),
                matching: find.byType(Scrollable),
              ),
            );
            expect(scroll.position.maxScrollExtent > 0, long && about != null);
            if (!long) await _save(tester, shot);
          });
        }
      }
    }
  }

  // Money taken twice: the two ways to settle it, whose PIN it takes, and no
  // plain Discard.
  for (final lang in ['en', 'ar']) {
    testWidgets('a bill paid twice, in $lang', (tester) async {
      final words = lang == 'ar' ? _ar : _en;
      final said = words['bill.paid_twice']!
          .replaceAll('{amount}', 'EGP 171.00')
          .replaceAll('{method}', words['pay.cash'] ?? 'Cash');
      final bridge = _FakeBridge(
        lang: lang,
        outbox: [
          const OutboxItemView(
            blocked: false,
            id: 'o3',
            opType: 'settle_open_ticket',
            status: 'dead',
            attempts: 1,
            // Written when it was found, in the language of then.
            lastError: 'stored',
            eventAt: '2026-09-11T19:12:00Z',
          ),
        ],
      )..twice = [_second(said, words['bill.manager_clears']!)];
      await _shoot(
        tester,
        size: _phone,
        theme: MadarTheme.light(),
        home: const SyncScreen(),
        bridge: bridge,
        name: 'sync-paid-twice-$lang',
      );
      expect(find.text(said), findsOneWidget);
      expect(find.text(words['bill.manager_clears']!), findsOneWidget);
      expect(find.text(words['sync.discard']!), findsNothing);
      expect(
        find.text(words['sync.retry_all']!),
        findsNothing,
        reason: 'there is nothing to send again',
      );
      await tester.tap(find.text(words['bill.guest_left']!));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(bridge.closed, ['o3 kept=true']);
      await tester.tap(find.text(words['bill.money_returned']!));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(bridge.closed.last, 'o3 kept=false');
      final toast = ProviderScope.containerOf(
        tester.element(find.byType(SyncScreen)),
      );
      expect(toast.read(appToastProvider), isNull);
      bridge.gone = true;
      await tester.tap(find.text(words['bill.money_returned']!));
      await tester.pump();
      expect(toast.read(appToastProvider)?.text, words['bill.second_gone']);
      expect(tester.takeException(), isNull);
    });
  }

  // Nobody types a PIN in vain: the sheet says whose it takes.
  for (final (lang, device, size) in const [
    ('en', 'phone', _phone),
    ('ar', 'phone', _phone),
    ('en', 'tablet', Size(1194, 834)),
    ('ar', 'tablet', Size(1194, 834)),
  ]) {
    testWidgets('settling it asks for the right PIN, $lang $device', (
      tester,
    ) async {
      final words = lang == 'ar' ? _ar : _en;
      final said = words['bill.paid_twice']!
          .replaceAll('{amount}', 'EGP 171.00')
          .replaceAll('{method}', words['pay.cash'] ?? 'Cash');
      final who = words['bill.manager_clears']!;
      final bridge =
          _FakeBridge(
              lang: lang,
              outbox: [
                OutboxItemView(
                  blocked: false,
                  id: 'o3',
                  opType: 'settle_open_ticket',
                  status: 'dead',
                  attempts: 1,
                  lastError: said,
                  eventAt: '2026-09-11T19:12:00Z',
                ),
              ],
            )
            ..twice = [_second(said, who)]
            ..discardDecision = const ActDecisionView(
              outcome: 'needs_approval',
              reason: 'A manager has to approve this',
            );
      await _shoot(
        tester,
        size: size,
        rtl: lang == 'ar',
        theme: MadarTheme.light(),
        home: const SyncScreen(),
        bridge: bridge,
        name: 'sync-paid-twice-pin-base-$device-$lang',
      );
      await tester.tap(find.text(words['bill.money_returned']!));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(who), findsNWidgets(2));
      expect(find.text(said), findsNWidgets(2));
      expect(find.text('A manager has to approve this'), findsNothing);
      expect(
        find.text(words['approval.title'] ?? 'Ask a manager'),
        findsNothing,
      );
      await _save(tester, 'sync-paid-twice-pin-$device-$lang');
      expect(tester.takeException(), isNull);
    });
  }

  // CORE-W2-3: a refused sale is money the server never booked — after the
  // confirm, a manager's PIN is asked for before it is thrown away.
  testWidgets('throwing a refused sale away asks a manager', (tester) async {
    final bridge = _FakeBridge()
      ..discardDecision = const ActDecisionView(
        outcome: 'needs_approval',
        reason: 'A manager has to approve this',
      );
    await _shoot(
      tester,
      size: _phone,
      theme: MadarTheme.light(),
      home: const SyncScreen(),
      bridge: bridge,
      name: 'sync-discard-manager-base',
    );
    await tester.tap(find.text('Discard'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Discard').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    expect(find.text('A manager has to approve this'), findsOneWidget);
  });

  // N1: a refused discard is said, not swallowed (the row just stayed).
  testWidgets('a refused discard says why', (tester) async {
    final bridge = _FakeBridge()
      ..discardError = const MadarError.forbidden(
        resource: 'DISCARD_NEEDS_MANAGER',
        action: 'Throwing away a refused sale needs a manager.',
      );
    final c = ProviderContainer(
      overrides: [bridgeProvider.overrideWithValue(bridge)],
    );
    addTearDown(c.dispose);
    await c.read(syncProvider.notifier).discard('dead-1');
    expect(
      c.read(appToastProvider)?.text,
      'Throwing away a refused sale needs a manager.',
    );
  });

  // The server booked it meanwhile: the till says so, and nothing is recorded.
  testWidgets('money that is booked already is said so', (tester) async {
    const words =
        "The server has booked this already, at EGP 105.00. Don't record it again.";
    final bridge = _FakeBridge()
      ..discardError = const MadarError.validation(
        field: 'already_booked',
        detail: words,
      );
    final c = ProviderContainer(
      overrides: [bridgeProvider.overrideWithValue(bridge)],
    );
    addTearDown(c.dispose);
    await c.read(syncProvider.notifier).discard('dead-1');
    expect(c.read(appToastProvider)?.text, words);
  });

  testWidgets('a tablet that needs a manager for offline sign-in says so', (
    tester,
  ) async {
    final bridge = _FakeBridge()..offlineNeedsManager = true;
    await _shoot(
      tester,
      size: _phone,
      theme: MadarTheme.light(),
      home: const SyncScreen(),
      bridge: bridge,
      name: 'sync-offline-needs-manager',
    );
    expect(
      find.textContaining('until a manager signs in on it once'),
      findsOneWidget,
    );
  });

  testWidgets('metrics offline on a phone, in Arabic', (tester) async {
    final ar = _FakeBridge(lang: 'ar');
    await _shoot(
      tester,
      size: _phone,
      theme: MadarTheme.light(),
      home: const MetricsScreen(),
      bridge: ar,
      name: 'metrics_phone_ar',
      rtl: true,
    );
    expect(ar.metricsCalls, 1, reason: 'one load when the screen opens');
  });

  testWidgets('metrics on the small iPad, both ways, in Arabic', (
    tester,
  ) async {
    for (final (name, size) in const [
      ('metrics_ipad9_ar', Size(1080, 810)),
      ('metrics_ipad9p_ar', Size(810, 1080)),
      ('metrics_lenovo_ar', Size(1280, 800)),
    ]) {
      await _shoot(
        tester,
        size: size,
        theme: MadarTheme.light(),
        home: const MetricsScreen(),
        bridge: _FakeBridge(lang: 'ar'),
        name: name,
        rtl: true,
      );
      expect(find.text('Latte'), findsOneWidget);
    }
  });

  testWidgets('metrics offline on the iPad', (tester) async {
    final en = _FakeBridge();
    await _shoot(
      tester,
      size: _ipad,
      theme: MadarTheme.light(),
      home: const MetricsScreen(),
      bridge: en,
      name: 'metrics_ipad',
    );
    expect(
      find.textContaining(
        'Offline: showing the last 2 days',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(find.text('Latte'), findsOneWidget);
  });

  testWidgets('the Metrics row shows only with reports.pos_metrics', (
    tester,
  ) async {
    await _shoot(
      tester,
      size: _ipad,
      theme: MadarTheme.light(),
      home: const SettingsScreen(),
      bridge: _FakeBridge(),
      name: 'settings_teller_no_metrics',
    );
    expect(
      find.text('Metrics'),
      findsNothing,
      reason: 'a teller does not hold it',
    );
  });

  testWidgets('a manager sees the Metrics row', (tester) async {
    const manager = SessionSnapshot(
      userId: 'u2',
      displayName: 'Mona',
      role: 'branch_manager',
      currencyCode: 'EGP',
      taxRate: 0.14,
      taxInclusive: true,
      serviceChargeRate: 0.12,
      serviceChargeTaxable: false,
      requireTableForOrders: true,
      online: true,
      permissionsLoaded: true,
    );
    await _shoot(
      tester,
      size: _ipad,
      theme: MadarTheme.light(),
      home: const SettingsScreen(),
      bridge: _FakeBridge(session: manager),
      name: 'settings_manager_metrics',
    );
    expect(find.text('Metrics'), findsOneWidget);
  });
}
