/// Small label helpers shared by Settings and Me: the role word, and the
/// one-line printer summary a row shows before you open the sheet. Both
/// read the core's i18n; nothing here is a user-visible literal.
library;

import 'package:rust_bridge/rust_bridge.dart';

/// Raster widths the core prints at: 58 mm portables (the Bluetooth
/// default) and 80 mm desktop rolls.
const int paperDots58 = 384;
const int paperDots80 = 576;

/// The wire role (`super_admin` | `org_admin` | `branch_manager` | `teller`
/// | `waiter` | `kitchen`) as a word. An unknown role shows humanised, not
/// raw.
String roleLabel(MadarBridge bridge, String role) {
  final key = switch (role) {
    'waiter' => 'role.waiter',
    'teller' => 'role.teller',
    'branch_manager' => 'role.branch_manager',
    'org_admin' => 'role.org_admin',
    'super_admin' => 'role.super_admin',
    'kitchen' when !kEdition => 'role.kitchen',
    _ => null,
  };
  if (key == null) return role.replaceAll('_', ' ');
  return bridge.tr(key: key);
}

/// Effective paper width in dots — the core's own default (Bluetooth →
/// 58 mm, LAN → 80 mm) until the user pins one.
int effectivePaperDots(DeviceConfigView config) {
  final bluetooth = (config.printerTransport ?? 'lan') == 'bluetooth';
  // USB prints on 80 mm rolls unless the paper choice pinned one.
  return config.printerPaperDots ?? (bluetooth ? paperDots58 : paperDots80);
}

/// True when a printer is actually reachable by configuration: a LAN host
/// or a bound Bluetooth device. The Done card's "Not printed — no printer"
/// and the Printer row's summary agree on this.
bool printerBound(DeviceConfigView config) {
  if (config.printerTransport == 'usb') return config.printerUsbId != null;
  final bluetooth = (config.printerTransport ?? 'lan') == 'bluetooth';
  if (bluetooth) return config.printerBtAddress != null;
  return (config.printerHost?.trim() ?? '').isNotEmpty;
}

/// "Epson · LAN · 80 mm" / "Star · Bluetooth · 58 mm" / "No printer".
String printerSummary(MadarBridge bridge, DeviceConfigView config) {
  if (!printerBound(config)) return bridge.tr(key: 'settings.printer_none');
  final bluetooth = (config.printerTransport ?? 'lan') == 'bluetooth';
  final brand = bridge.tr(
    key: config.printerBrand == 'star'
        ? 'settings.printer_star'
        : 'settings.printer_epson',
  );
  final usb = config.printerTransport == 'usb';
  final transport = bridge.tr(
    key: usb
        ? 'settings.printer_usb'
        : bluetooth
        ? 'settings.printer_bluetooth'
        : 'settings.printer_lan',
  );
  final paper = bridge.tr(
    key: effectivePaperDots(config) == paperDots58
        ? 'settings.printer_paper_58'
        : 'settings.printer_paper_80',
  );
  return '$brand · $transport · $paper';
}

/// Adds the signed-in user to the groups that own printer device nodes on
/// Linux (needs a sign-out to take effect).
const String kLinuxUsbGroupCommand = r'sudo usermod -aG lp,dialout $USER';

/// The one-line udev rule that opens a USB printer to every user on Linux
/// (no sign-out needed). With the printer's vendor/product id it opens just
/// that device; without them, the generic printer/serial nodes.
String linuxUsbUdevCommand({int? vendorId, int? productId}) {
  final String rule;
  if (vendorId != null && productId != null) {
    final vid = vendorId.toRadixString(16).padLeft(4, '0');
    final pid = productId.toRadixString(16).padLeft(4, '0');
    rule =
        'SUBSYSTEMS=="usb", ATTRS{idVendor}=="$vid", '
        'ATTRS{idProduct}=="$pid", MODE="0666"';
  } else {
    rule = 'KERNEL=="lp[0-9]*|ttyUSB[0-9]*|ttyACM[0-9]*", MODE="0666"';
  }
  return "echo '$rule' | sudo tee /etc/udev/rules.d/60-madar-printer.rules "
      '&& sudo udevadm control --reload-rules && sudo udevadm trigger';
}

/// The i18n key for a USB failure reason, or null when it has no plain line.
String? usbFailureKey(String? reason) => switch (reason) {
  'unplugged' => 'settings.printer_usb_unplugged',
  'busy' => 'settings.printer_usb_busy',
  'timeout' => 'settings.printer_usb_timeout',
  'permission' => 'settings.printer_usb_needs_permission',
  _ => null,
};
