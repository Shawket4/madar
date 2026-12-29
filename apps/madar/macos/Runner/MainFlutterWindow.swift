import Cocoa
import FlutterMacOS
import Security

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    // The launch flags reach Dart's main (`open -a "Madar Cashier" --args
    // --madar-diagnostics` opens the diagnostic screen instead of the till).
    let project = FlutterDartProject()
    project.dartEntrypointArguments = Array(CommandLine.arguments.dropFirst())
    let flutterViewController = FlutterViewController(project: project)
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    HubDevice.register(messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}

/// The branch hub's part of the system (`hub_device.dart`): the secret that
/// opens this device's key, in the Keychain of this device only.
/// `read` answers nil only when there is none; a Keychain that cannot be read
/// is an error, so that Dart never makes a new secret over a good one.
enum HubDevice {
  private static let item: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "app") + ".hub",
    kSecAttrAccount as String: "device-key",
  ]

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "madar/hub_device", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "read":
        var query = item
        query[kSecReturnData as String] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return result(nil) }
        guard status == errSecSuccess, let data = found as? Data,
          let text = String(data: data, encoding: .utf8)
        else { return result(failed(status)) }
        result(text)
      case "write":
        guard let text = call.arguments as? String else { return result(failed(errSecParam)) }
        SecItemDelete(item as CFDictionary)
        var new = item
        new[kSecValueData as String] = Data(text.utf8)
        new[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(new as CFDictionary, nil)
        result(status == errSecSuccess ? nil : failed(status))
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func failed(_ status: OSStatus) -> FlutterError {
    FlutterError(code: "keychain", message: "Keychain \(status)", details: nil)
  }
}
