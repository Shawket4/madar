/// The Settings sub-sheets: Printer, Station, Device, Diagnostics,
/// Legal. A Settings row shows the one-line summary; the sheet holds the
/// controls. Each is presented with `showMadarSheet` and built from the
/// kit — no control in here is this package's own.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_auth/feature_auth.dart' show showReconfigureSheet;
import 'package:feature_checkout/feature_checkout.dart' show PrintState;
import 'package:feature_settings/src/labels.dart';
import 'package:feature_settings/src/settings_provider.dart';
import 'package:flutter/material.dart' show SelectableText;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Diagonal-inch cutoff range between the phone (portrait-locked) and
/// tablet (landscape-locked) orientation behaviour. Half-inch steps; some
/// ~7" tablets under-report their density and land just under the default.
const double _thresholdStep = 0.5;
const double _thresholdMin = 5;
const double _thresholdMax = 10;

/// Recent warnings shown before the feed is cut.
const int _warningsShown = 15;

/// Public legal documents — a static site independent of the API, so the
/// address stays valid offline. Shown in full and copied on tap: a till
/// rarely has a browser. An edition's are at its own server's address.
const String _legalBase = kEdition ? '' : 'https://legal.madar-pos.cloud';

Future<void> showPrinterSheet(BuildContext context) => showMadarSheet<void>(
  context,
  size: SheetSize.large,
  builder: (_) => const _PrinterSheet(),
);

Future<void> showScanCameraSheet(BuildContext context) => showMadarSheet<void>(
  context,
  size: SheetSize.hug,
  builder: (_) => const _ScanCameraSheet(),
);

Future<void> showDeviceSheet(BuildContext context) => showMadarSheet<void>(
  context,
  size: SheetSize.large,
  builder: (_) => const _DeviceSheet(),
);

Future<void> showDiagnosticsSheet(BuildContext context) => showMadarSheet<void>(
  context,
  size: SheetSize.large,
  builder: (_) => const _DiagnosticsSheet(),
);

Future<void> showLegalSheet(BuildContext context) => showMadarSheet<void>(
  context,
  size: SheetSize.hug,
  builder: (_) => const _LegalSheet(),
);

/// The frame every sheet shares: an h2 title with a close tile, then the
/// content in its own scroll so a long feed never overflows the sheet.
class _SheetFrame extends ConsumerWidget {
  const _SheetFrame({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A write the core refused is said where it was made.
    final writeError = ref.watch(settingsProvider.select((s) => s.writeError));
    final layout = context.madarLayout;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        layout.gutter,
        Space.lg,
        layout.gutter,
        0,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MadarHeader(
            title: title,
            actions: [
              MadarHeaderAction(
                glyph: MadarGlyph.close,
                tooltip: ref.bridge.tr(key: 'common.close'),
                onTap: () => MadarSheet.close<void>(context),
              ),
            ],
          ),
          const SizedBox(height: Space.lg),
          if (writeError != null) ...[
            NoticeBanner(
              text: writeError.of(ref.bridge),
              tone: ChipTone.danger,
              icon: 'exclamationmark.triangle',
              onTap: ref.read(settingsProvider.notifier).clearWriteError,
            ),
            const SizedBox(height: Space.md),
          ],
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsetsDirectional.only(
                bottom: MediaQuery.viewPaddingOf(context).bottom + Space.xl,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.lg,
                children: children,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A labelled segment: the section word above a [MadarSegmented].
class _Choice<T> extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.items,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final String label;
  final List<MadarSegmentItem<T>> items;
  final T value;
  final ValueChanged<T> onChanged;

  /// False holds the choice where it is (the plan decides it).
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        MadarSectionHeader(text: label),
        MadarSegmented<T>(
          items: items,
          value: value,
          onChanged: onChanged,
          enabled: enabled,
        ),
      ],
    );
  }
}

/// A setting the plan holds: the lock, "Paid plan", and why, in the paid-plan
/// lock's words (the dashboard's `PaidFeatureLock`).
class _PlanLockNote extends StatelessWidget {
  const _PlanLockNote({required this.badge, required this.note, super.key});

  final String badge;
  final String note;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return Semantics(
      container: true,
      label: '$badge: $note',
      child: ExcludeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.sm,
          children: [
            MadarGlyphIcon(
              MadarGlyph.lock,
              size: IconSize.sm,
              color: colors.textSecondary,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Space.xs,
                children: [
                  MadarTag(label: badge),
                  Text(
                    note,
                    style: MadarType.bodySm.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A caption under a field.
class _Caption extends StatelessWidget {
  const _Caption(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: MadarType.bodySm.copyWith(
        color: context.madarColors.textSecondary,
      ),
    );
  }
}

// ── Printer ──────────────────────────────────────────────────────────────

/// Transport (LAN / Bluetooth), the host or the paired device, paper width,
/// brand, the receipt's "Powered by madar" stub (and, while it's on, the
/// tagline and QR under it), and a test print that proves the whole path.
class _PrinterSheet extends ConsumerStatefulWidget {
  const _PrinterSheet();

  @override
  ConsumerState<_PrinterSheet> createState() => _PrinterSheetState();
}

class _PrinterSheetState extends ConsumerState<_PrinterSheet> {
  late final TextEditingController _host;

  @override
  void initState() {
    super.initState();
    final config = ref.read(bridgeProvider).deviceConfig();
    _host = TextEditingController(text: printerAddressOf(config));
    // Opening on USB: list the printers so the picker is ready.
    if (ref.read(printerServiceProvider).usbSupported &&
        config.printerTransport == 'usb') {
      unawaited(
        Future.microtask(() {
          if (mounted) {
            unawaited(ref.read(settingsProvider.notifier).loadUsbPrinters());
          }
        }),
      );
    }
  }

  @override
  void dispose() {
    _host.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final notifier = ref.read(settingsProvider.notifier);
    final config = ref.watch(settingsProvider.select((s) => s.config));
    final brand = ref.watch(settingsProvider.select((s) => s.brand));
    final printState = ref.watch(settingsProvider.select((s) => s.printState));
    // Linux has no Bluetooth printing: only the network printer is offered,
    // and a Bluetooth binding made elsewhere shows as the network one.
    final service = ref.read(printerServiceProvider);
    final canBluetooth = service.bluetoothSupported;
    final canUsb = service.usbSupported;
    final usb = canUsb && config.printerTransport == 'usb';
    final bluetooth =
        !usb &&
        canBluetooth &&
        (config.printerTransport ?? 'lan') == 'bluetooth';
    final usbFailure = ref.watch(settingsProvider.select((s) => s.usbFailure));
    final failureKey = printState == PrintState.failed
        ? usbFailureKey(usbFailure)
        : null;
    final status = switch (printState) {
      PrintState.idle => null,
      PrintState.printing => (t('receipt.printing'), colors.textSecondary),
      PrintState.printed => (t('receipt.printed'), colors.success),
      PrintState.failed => (t('receipt.print_failed'), colors.danger),
      PrintState.noPrinter => (t('receipt.no_printer'), colors.warning),
    };
    return _SheetFrame(
      title: t('settings.printer'),
      children: [
        if (canBluetooth || canUsb)
          _Choice<String>(
            label: t('settings.printer_transport'),
            items: [
              MadarSegmentItem(
                'lan',
                t('settings.printer_lan'),
                glyph: MadarGlyph.wifi,
              ),
              if (canBluetooth)
                MadarSegmentItem('bluetooth', t('settings.printer_bluetooth')),
              if (canUsb) MadarSegmentItem('usb', t('settings.printer_usb')),
            ],
            value: usb
                ? 'usb'
                : bluetooth
                ? 'bluetooth'
                : 'lan',
            onChanged: (kind) => unawaited(notifier.setTransport(kind)),
          ),
        if (service.usbNotOnThisDevice)
          _Caption(t('settings.printer_usb_not_on_ipad')),
        if (usb)
          _UsbPicker(config: config, usbFailure: usbFailure)
        else if (bluetooth)
          _BluetoothPicker(config: config)
        else
          MadarField(
            controller: _host,
            placeholder: t('settings.printer_hint'),
            kind: MadarFieldKind.url,
            glyph: MadarGlyph.printer,
            onChanged: (value) => unawaited(notifier.persistPrinter(value)),
          ),
        _Choice<int>(
          label: t('settings.printer_paper'),
          items: [
            MadarSegmentItem(paperDots58, t('settings.printer_paper_58')),
            MadarSegmentItem(paperDots80, t('settings.printer_paper_80')),
          ],
          value: effectivePaperDots(config),
          onChanged: (dots) => unawaited(notifier.setPaperDots(dots)),
        ),
        _Choice<PrinterBrand>(
          label: t('settings.printer_brand'),
          items: [
            MadarSegmentItem(PrinterBrand.epson, t('settings.printer_epson')),
            MadarSegmentItem(PrinterBrand.star, t('settings.printer_star')),
          ],
          value: brand,
          onChanged: (b) =>
              unawaited(notifier.persistPrinter(_host.text, brand: b)),
        ),
        if (!kEdition)
          _Choice<bool>(
            label: t('settings.printer_madar_stub'),
            items: [
              MadarSegmentItem(true, t('toggle.on')),
              MadarSegmentItem(false, t('toggle.off')),
            ],
            // On Free the core prints the footer whatever was chosen; the
            // view already reads both on, and the switches are held there.
            value: config.receiptStub,
            enabled: !config.receiptFooterLocked,
            onChanged: (on) => unawaited(notifier.setReceiptStub(on: on)),
          ),
        if (!kEdition && config.receiptStub)
          _Choice<bool>(
            label: t('settings.printer_get_madar'),
            items: [
              MadarSegmentItem(true, t('toggle.on')),
              MadarSegmentItem(false, t('toggle.off')),
            ],
            value: config.receiptGetMadar,
            enabled: !config.receiptFooterLocked,
            onChanged: (on) => unawaited(notifier.setReceiptGetMadar(on: on)),
          ),
        if (!kEdition) const _KitchenChitsChoice(),
        if (!kEdition && config.receiptFooterLocked)
          _PlanLockNote(
            key: const ValueKey('receipt-footer-locked'),
            badge: t('plan.lock_badge'),
            note: t('settings.printer_footer_locked'),
          ),
        MadarButton(
          label: t('settings.printer_test'),
          glyph: MadarGlyph.printer,
          variant: MadarButtonVariant.secondary,
          loading: printState == PrintState.printing,
          onTap: () => unawaited(notifier.testPrint()),
        ),
        if (status != null)
          Text(status.$1, style: MadarType.bodySm.copyWith(color: status.$2)),
        if (failureKey != null && usb)
          Text(
            t(failureKey),
            style: MadarType.bodySm.copyWith(color: colors.danger),
          ),
      ],
    );
  }
}

/// "Kitchen chits": follow the branch's rule, always print them after a sale,
/// or never (the Kitchen button still works). Saved on this till.
class _KitchenChitsChoice extends ConsumerWidget {
  const _KitchenChitsChoice();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    String t(String key) => ref.bridge.tr(key: key);
    final value = ref.watch(kitchenChitOverrideProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xs,
      children: [
        _Choice<String>(
          label: t('printing.kitchen_chits'),
          items: [
            MadarSegmentItem('follow', t('printing.kitchen_chits_follow')),
            MadarSegmentItem('always', t('printing.kitchen_chits_always')),
            MadarSegmentItem('never', t('printing.kitchen_chits_never')),
          ],
          value: value,
          onChanged: (v) =>
              unawaited(ref.read(kitchenChitOverrideProvider.notifier).set(v)),
        ),
        Text(
          t('printing.kitchen_chits_help'),
          style: MadarType.bodySm.copyWith(
            color: context.madarColors.textSecondary,
          ),
        ),
      ],
    );
  }
}

/// Paired-device picker for the Bluetooth transport. Pairing happens in the
/// OS settings (SPP, PIN 0000/1234); this lists ALREADY-paired devices and
/// binds the chosen one. The empty state points back to the OS to pair.
class _BluetoothPicker extends ConsumerWidget {
  const _BluetoothPicker({required this.config});

  final DeviceConfigView config;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final notifier = ref.read(settingsProvider.notifier);
    final devices = ref.watch(settingsProvider.select((s) => s.pairedDevices));
    final scanning = ref.watch(settingsProvider.select((s) => s.scanningBt));
    final selected = config.printerBtAddress;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        MadarButton(
          label: bridge.tr(key: 'settings.printer_bt_scan'),
          glyph: MadarGlyph.refresh,
          variant: MadarButtonVariant.secondary,
          size: MadarButtonSize.compact,
          loading: scanning,
          onTap: () => unawaited(notifier.loadPairedDevices()),
        ),
        if (devices.isEmpty && !scanning && selected == null)
          _Caption(bridge.tr(key: 'settings.printer_bt_none')),
        if (devices.isNotEmpty)
          MadarCard(
            flush: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, device) in devices.indexed) ...[
                  if (index > 0) const MadarHairline.row(),
                  MadarListRow.pick(
                    title: device.name,
                    selected: device.address == selected,
                    onTap: () => unawaited(notifier.selectBtDevice(device)),
                  ),
                ],
              ],
            ),
          ),
        // A bound device missing from the (unscanned / stale) list — still
        // name what is bound, so the binding is visible without a scan.
        if (selected != null && !devices.any((d) => d.address == selected))
          MadarSummaryLine(
            label: bridge.tr(key: 'settings.printer_bluetooth'),
            value: config.printerBtName ?? selected,
          ),
      ],
    );
  }
}

/// USB printer picker: lists what the OS shows, binds the chosen one (asking
/// Android's permission first), the baud for a serial printer, and on Linux
/// the commands that grant device access.
class _UsbPicker extends ConsumerWidget {
  const _UsbPicker({required this.config, required this.usbFailure});

  final DeviceConfigView config;
  final String? usbFailure;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final notifier = ref.read(settingsProvider.notifier);
    final service = ref.read(printerServiceProvider);
    final printers = ref.watch(settingsProvider.select((s) => s.usbPrinters));
    final scanning = ref.watch(settingsProvider.select((s) => s.scanningUsb));
    final selected = config.printerUsbId;
    final bound = printers.where((p) => p.id == selected).firstOrNull;
    // The printer an "Allow access" tap retries: the bound one, else the
    // first listed one still waiting on the user's permission.
    final retry = bound ?? printers.where((p) => p.needsPermission).firstOrNull;
    final needsGrant = bound?.needsPermission ?? false;
    final linuxHelp =
        service.usbNeedsLinuxHelp && (needsGrant || usbFailure == 'permission');
    String kindWord(UsbPrinterInfo p) => switch (p.kind) {
      'serial' => t('settings.printer_usb_kind_serial'),
      'queue' => t('settings.printer_usb_kind_queue'),
      _ => t('settings.printer_usb_kind_printer'),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        MadarButton(
          label: t('settings.printer_usb_scan'),
          glyph: MadarGlyph.refresh,
          variant: MadarButtonVariant.secondary,
          size: MadarButtonSize.compact,
          loading: scanning,
          onTap: () => unawaited(notifier.loadUsbPrinters()),
        ),
        if (printers.isEmpty && !scanning && selected == null)
          _Caption(t('settings.printer_usb_none')),
        if (printers.isNotEmpty)
          MadarCard(
            flush: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, printer) in printers.indexed) ...[
                  if (index > 0) const MadarHairline.row(),
                  MadarListRow.pick(
                    title: printer.name,
                    meta: kindWord(printer),
                    selected: printer.id == selected,
                    onTap: () => unawaited(notifier.selectUsbPrinter(printer)),
                  ),
                ],
              ],
            ),
          ),
        // A bound printer missing from the (unscanned / stale) list: still
        // name what is bound.
        if (selected != null && bound == null)
          MadarSummaryLine(
            label: t('settings.printer_usb'),
            value: config.printerUsbName ?? selected,
          ),
        if (usbFailure == 'permission' && !linuxHelp) ...[
          _Caption(t('settings.printer_usb_needs_permission')),
          if (service.asksUsbPermission && retry != null)
            MadarButton(
              label: t('settings.printer_usb_allow'),
              variant: MadarButtonVariant.secondary,
              size: MadarButtonSize.compact,
              onTap: () => unawaited(notifier.selectUsbPrinter(retry)),
            ),
        ],
        if (bound != null && bound.isSerial)
          _Choice<int>(
            label: t('settings.printer_usb_baud'),
            items: [
              for (final baud in const [9600, 19200, 38400, 115200])
                MadarSegmentItem(baud, '$baud'),
            ],
            value: config.printerUsbBaud ?? kDefaultUsbBaud,
            onChanged: (baud) => unawaited(notifier.setUsbBaud(baud)),
          ),
        // A device node (/dev/usb/lp*, a tty) opens to the lp / dialout
        // groups; a printer written straight over USB (/dev/bus/usb, no
        // group owns it) opens only through the device rule.
        if (linuxHelp && (bound?.path ?? '/dev/').startsWith('/dev/')) ...[
          _Caption(t('settings.printer_usb_linux_fix')),
          const _Command(kLinuxUsbGroupCommand),
          _Caption(t('settings.printer_usb_linux_udev')),
          _Command(
            linuxUsbUdevCommand(
              vendorId: bound?.vendorId,
              productId: bound?.productId,
            ),
          ),
        ] else if (linuxHelp) ...[
          _Caption(t('settings.printer_usb_linux_rule')),
          _Command(
            linuxUsbUdevCommand(
              vendorId: bound?.vendorId,
              productId: bound?.productId,
            ),
          ),
        ],
      ],
    );
  }
}

/// A shell command the user copies: selectable, monospaced.
class _Command extends StatelessWidget {
  const _Command(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return SelectableText(
      text,
      style: MadarType.num.copyWith(color: context.madarColors.textPrimary),
    );
  }
}

// ── Station ──────────────────────────────────────────────────────────────

/// The camera the loyalty scanner (points and rewards) opens on. Saved on
/// this device like the printer; the scanner's own flip is for one scan.
class _ScanCameraSheet extends ConsumerWidget {
  const _ScanCameraSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final facing = ref.watch(
      settingsProvider.select((s) => s.config.scanCamera ?? 'back'),
    );
    return _SheetFrame(
      title: t('settings.scan_camera'),
      children: [
        MadarSegmented<String>(
          items: [
            MadarSegmentItem('back', t('settings.scan_camera_back')),
            MadarSegmentItem('front', t('settings.scan_camera_front')),
          ],
          value: facing,
          onChanged: (f) =>
              unawaited(ref.read(settingsProvider.notifier).setScanCamera(f)),
        ),
      ],
    );
  }
}

// ── Device ───────────────────────────────────────────────────────────────

/// The till's identity: the device code (the `<DEVICE>` segment of every
/// order ref), the branch it is bound to, the LAN hub, and re-provisioning
/// (guarded by an open drawer).
class _DeviceSheet extends ConsumerStatefulWidget {
  const _DeviceSheet();

  @override
  ConsumerState<_DeviceSheet> createState() => _DeviceSheetState();
}

class _DeviceSheetState extends ConsumerState<_DeviceSheet> {
  late final TextEditingController _code;
  late final TextEditingController _hub;

  @override
  void initState() {
    super.initState();
    final bridge = ref.read(bridgeProvider);
    _code = TextEditingController(text: bridge.deviceCode());
    _hub = TextEditingController(text: bridge.deviceConfig().lanHub ?? '');
  }

  @override
  void dispose() {
    _code.dispose();
    _hub.dispose();
    super.dispose();
  }

  /// The gated fresh install: the reconfigure sheet shows every blocker and
  /// wipes only once the core allows it.
  Future<void> _reconfigure() => showReconfigureSheet(context);

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final notifier = ref.read(settingsProvider.notifier);
    final config = ref.watch(settingsProvider.select((s) => s.config));
    final error = ref.watch(settingsProvider.select((s) => s.error));
    // The connection state re-reads the LAN on its own beat, so peers found
    // and a retry that succeeded show up without reopening the sheet.
    final link = ref.watch(tillConnectionProvider.select((c) => c.lan));
    final lan = link.status;
    final lanActive = link.running;
    final lanError = link.lastError;
    final discovery = [
      if (lan?.nativeDiscoveryActive ?? false) t('settings.lan_disc_bonjour'),
      if (lan?.mdnsActive ?? false) t('settings.lan_disc_mdns'),
      if (lan?.beaconActive ?? false) t('settings.lan_disc_beacon'),
      if ((lan?.manualHubCount ?? 0) > 0) t('settings.lan_disc_manual'),
    ];
    return _SheetFrame(
      title: t('settings.device'),
      children: [
        if (error != null)
          NoticeBanner(
            text: error.of(ref.bridge),
            icon: 'exclamationmark.circle',
          ),
        MadarSectionHeader(text: t('settings.device_code')),
        MadarField(
          controller: _code,
          placeholder: t('settings.device_code_hint'),
          kind: MadarFieldKind.code,
          glyph: MadarGlyph.tag,
          onChanged: notifier.setDeviceCode,
        ),
        _Caption(t('settings.device_code_caption')),
        MadarSummaryLine(
          label: t('login.branch'),
          value: config.branchName ?? '—',
        ),
        MadarSectionHeader(text: t('settings.lan')),
        MadarField(
          controller: _hub,
          placeholder: t('settings.lan_hub_hint'),
          kind: MadarFieldKind.url,
          glyph: MadarGlyph.wifi,
          keyboardType: TextInputType.url,
          onChanged: (value) => unawaited(notifier.setLanHub(value)),
        ),
        _Caption(t('settings.lan_caption')),
        MadarSummaryLine(
          label: t(lanActive ? 'settings.lan_active' : 'settings.lan_offline'),
          value: lanActive ? '${link.peers} ${t('settings.lan_peers')}' : '—',
          tone: lanActive ? MadarTone.success : null,
        ),
        if (lanActive) ...[
          MadarSummaryLine(
            label: t('settings.lan_port'),
            value: '${lan?.tcpPort ?? '—'}',
          ),
          MadarSummaryLine(
            label: t('settings.lan_discovery'),
            value: discovery.isEmpty
                ? t('settings.lan_discovery_none')
                : discovery.join(' · '),
            muted: discovery.isEmpty,
          ),
        ],
        if (!lanActive && lanError != null) ...[
          MadarSummaryLine(
            label: t('settings.lan_last_error'),
            value: lanError,
            tone: MadarTone.warning,
          ),
          _Caption(t('settings.lan_retrying')),
        ],
        MadarButton(
          label: t('settings.reconfigure'),
          glyph: MadarGlyph.settings,
          variant: MadarButtonVariant.secondary,
          onTap: () => unawaited(_reconfigure()),
        ),
      ],
    );
  }
}

// ── Diagnostics ──────────────────────────────────────────────────────────

/// Versions, server, clock, channels, the floor gate, the orientation
/// knobs (moved here from Appearance — nobody flips a screen daily), and
/// the recent-warnings feed.
class _DiagnosticsSheet extends ConsumerWidget {
  const _DiagnosticsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final pending = ref.watch(tillConnectionProvider.select((c) => c.pending));
    final floorAuthored = ref.watch(
      settingsProvider.select((s) => s.floorAuthored),
    );
    final diagnostics = ref.watch(
      settingsProvider.select((s) => s.diagnostics),
    );
    final live = ref.watch(
      tillConnectionProvider.select((c) => c.realtime == RealtimeLink.live),
    );
    final skew = ref.watch(
      tillConnectionProvider.select((c) => c.clockSkewMinutes),
    );
    final lan = ref.watch(tillConnectionProvider.select((c) => c.lan));
    final lanActive = lan.running;
    // Null until this device has reached the server once — then the row is
    // simply absent rather than claiming a mode.
    final routing = ref.watch(kitchenRoutingModeProvider);
    return _SheetFrame(
      title: t('settings.diagnostics'),
      children: [
        if (!floorAuthored)
          NoticeBanner(text: t('settings.no_floor_hint'), icon: 'tablecells'),
        MadarCard.column(
          spacing: 0,
          children: [
            MadarSummaryLine(
              label: t('settings.version'),
              value: bridge.version(),
            ),
            MadarSummaryLine(
              label: t('settings.server'),
              value: bridge.baseUrl(),
            ),
            MadarSummaryLine(
              label: t('settings.environment'),
              value: bridge.environment(),
            ),
            MadarSummaryLine(
              label: t('settings.clock'),
              value: skew == 0
                  ? t('settings.clock_ok')
                  : '${skew.abs()} ${t('settings.minutes_off')}',
              tone: skew.abs() >= 5 ? MadarTone.warning : null,
            ),
            MadarSummaryLine(
              label: t('settings.realtime'),
              value: t(live ? 'settings.realtime_on' : 'settings.realtime_off'),
              tone: live ? MadarTone.success : null,
            ),
            MadarSummaryLine(
              label: t('settings.lan'),
              value: lanActive
                  ? '${lan.peers} ${t('settings.lan_peers')}'
                  : t('settings.lan_offline'),
              tone: lanActive ? MadarTone.success : null,
            ),
            // Why there is (or is not) a Kitchen segment on the Queue — the
            // exact question this sheet exists to answer. Read-only: the mode
            // belongs to the branch, and the dashboard owns it.
            if (!kEdition && routing != null)
              MadarSummaryLine(
                label: t('settings.kitchen_routing'),
                value: t('settings.routing_$routing'),
                muted: routing == 'off',
              ),
            MadarSummaryLine(label: t('settings.pending'), value: '$pending'),
          ],
        ),
        // Follow the device class (default), or force one orientation — the
        // explicit choice persists and wins over the device-class guess.
        // Tablets/an explicit landscape lock get the flip between the two
        // landscape sides; a portrait lock (or a phone under "device") hides
        // it.
        MadarCard.column(
          children: [
            const _OrientationModeSegment(),
            if (OrientationController.instance.canFlip)
              const _OrientationFlip(),
            const _TabletThreshold(),
          ],
        ),
        if (diagnostics.isNotEmpty) ...[
          MadarSectionHeader(
            text: t('settings.recent_warnings'),
            trailing: MadarButton(
              label: t('settings.clear'),
              variant: MadarButtonVariant.ghost,
              size: MadarButtonSize.compact,
              onTap: () => unawaited(
                ref.read(settingsProvider.notifier).clearDiagnostics(),
              ),
            ),
          ),
          MadarCard.column(
            children: [
              for (final entry in diagnostics.take(_warningsShown))
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      entry.message,
                      style: MadarType.bodySm.copyWith(
                        color: entry.level == 'error'
                            ? colors.danger
                            : colors.warning,
                      ),
                    ),
                    Text(
                      entry.at,
                      textDirection: TextDirection.ltr,
                      style: MadarType.num.copyWith(color: colors.textMuted),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Follow-device / Portrait / Landscape — the explicit override. Rebuilds on
/// every controller change so it reflects a live device-class re-evaluation
/// too (e.g. the tablet-threshold stepper below it).
class _OrientationModeSegment extends ConsumerWidget {
  const _OrientationModeSegment();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    return ListenableBuilder(
      listenable: OrientationController.instance,
      builder: (context, _) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.sm,
          children: [
            Text(
              bridge.tr(key: 'settings.orientation'),
              style: MadarType.body.copyWith(color: colors.textSecondary),
            ),
            MadarSegmented<OrientationMode>(
              items: [
                MadarSegmentItem(
                  OrientationMode.device,
                  bridge.tr(key: 'settings.orientation_follow'),
                ),
                MadarSegmentItem(
                  OrientationMode.portrait,
                  bridge.tr(key: 'settings.orientation_portrait'),
                ),
                MadarSegmentItem(
                  OrientationMode.landscape,
                  bridge.tr(key: 'settings.orientation_landscape'),
                ),
              ],
              value: OrientationController.instance.mode,
              onChanged: OrientationController.instance.setMode,
            ),
          ],
        );
      },
    );
  }
}

/// Flips the locked landscape orientation on tablets.
class _OrientationFlip extends ConsumerWidget {
  const _OrientationFlip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    return ListenableBuilder(
      listenable: OrientationController.instance,
      builder: (context, _) {
        return Row(
          children: [
            Expanded(
              child: Text(
                bridge.tr(key: 'settings.flip_screen_hint'),
                style: MadarType.body.copyWith(color: colors.textSecondary),
              ),
            ),
            MadarButton(
              label: bridge.tr(key: 'settings.flip_screen'),
              glyph: MadarGlyph.refresh,
              variant: MadarButtonVariant.secondary,
              size: MadarButtonSize.compact,
              onTap: OrientationController.instance.flip,
            ),
          ],
        );
      },
    );
  }
}

/// Diagonal-inch cutoff between phone and tablet orientation behaviour.
/// Two keys around the inch figure; half-inch steps.
class _TabletThreshold extends ConsumerWidget {
  const _TabletThreshold();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    return ListenableBuilder(
      listenable: OrientationController.instance,
      builder: (context, _) {
        final controller = OrientationController.instance;
        final inches = controller.tabletThresholdInches;
        void step(double delta) => controller.setTabletThresholdInches(
          (inches + delta).clamp(_thresholdMin, _thresholdMax),
        );
        return Row(
          spacing: Space.sm,
          children: [
            Expanded(
              child: Text(
                bridge.tr(key: 'settings.tablet_threshold'),
                style: MadarType.body.copyWith(color: colors.textSecondary),
              ),
            ),
            MadarButton(
              label: '',
              glyph: MadarGlyph.minus,
              variant: MadarButtonVariant.secondary,
              size: MadarButtonSize.compact,
              enabled: inches > _thresholdMin,
              onTap: () => step(-_thresholdStep),
            ),
            SizedBox(
              width: Metrics.glyphTileLarge,
              child: Text(
                '${inches.toStringAsFixed(1)}"',
                textAlign: TextAlign.center,
                textDirection: TextDirection.ltr,
                style: MadarType.numMd.copyWith(color: colors.textPrimary),
              ),
            ),
            MadarButton(
              label: '',
              glyph: MadarGlyph.plus,
              variant: MadarButtonVariant.secondary,
              size: MadarButtonSize.compact,
              enabled: inches < _thresholdMax,
              onTap: () => step(_thresholdStep),
            ),
          ],
        );
      },
    );
  }
}

// ── Legal ────────────────────────────────────────────────────────────────

/// The privacy policy and terms. Tapping a row copies its address.
class _LegalSheet extends ConsumerWidget {
  const _LegalSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final base = kEdition ? Uri.parse(bridge.baseUrl()).origin : _legalBase;
    Widget row(String labelKey, String url) => MadarRow(
      title: bridge.tr(key: labelKey),
      subtitle: url.replaceFirst('https://', ''),
      glyph: MadarGlyph.note,
      chevron: false,
      onTap: () => unawaited(Clipboard.setData(ClipboardData(text: url))),
    );
    return _SheetFrame(
      title: bridge.tr(key: 'settings.legal'),
      children: [
        MadarCard(
          flush: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              row('settings.legal_privacy', '$base/privacy-policy.html'),
              if (!kEdition) ...[
                const MadarHairline.row(),
                row('settings.legal_terms', '$base/terms-of-service.html'),
              ],
            ],
          ),
        ),
        _Caption(bridge.tr(key: 'settings.legal_hint')),
      ],
    );
  }
}
