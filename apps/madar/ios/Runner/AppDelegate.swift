import Flutter
import Security
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Own the notification center before any plugin starts: iOS shows a
    // banner with the till open, and delivers a tap, only through it, and
    // Flutter passes both on to every plugin that asked (the live alerts'
    // local notifications and Firebase messaging). Without it the till's
    // banners never showed and a tapped one never reached the Queue.
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // Everything the till is told while it is open (a live order, a booking,
  // a push) shows as a banner, stays in the list and plays its sound. The
  // plugins still see each one first (firebase_messaging hands a push to
  // Dart's onMessage), but their answers are not the till's: Flutter asks
  // them all and iOS takes the first, and firebase_messaging, asked before
  // the local notifications, answers every notification with its own
  // foreground options (no banner, or nothing at all before Firebase has
  // started), which hid the live alerts' banners (E2E B-POS-4b).
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    super.userNotificationCenter(center, willPresent: notification) { _ in }
    completionHandler([.banner, .list, .sound, .badge])
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DiagnosticsLaunch") {
      DiagnosticsLaunch.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HubDevice") {
      HubDevice.register(messenger: registrar.messenger())
    }
  }
}

/// Diagnostics from the home screen (hold the icon, then Diagnostics), for a
/// till that will not get past its start. A cold start's ask is kept for Dart
/// to `take` at launch; a running app is told to `open`, both on
/// `madar/diagnostics_launch`. Scene events reach it as they reach plugins.
final class DiagnosticsLaunch: NSObject, FlutterPlugin, FlutterSceneLifeCycleDelegate {
  static let shortcutType = "com.madar.diagnostics"

  private var asked = false
  private var channel: FlutterMethodChannel?

  static func register(with registrar: FlutterPluginRegistrar) {
    let instance = DiagnosticsLaunch()
    let channel = FlutterMethodChannel(
      name: "madar/diagnostics_launch", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "take" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(instance.asked)
      instance.asked = false
    }
    instance.channel = channel
    registrar.addSceneDelegate(instance)
  }

  @objc(scene:willConnectToSession:options:)
  func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions?
  ) -> Bool {
    if connectionOptions?.shortcutItem?.type == Self.shortcutType { asked = true }
    return false  // Not handled: the other plugins still see the connection.
  }

  @objc(windowScene:performActionForShortcutItem:completionHandler:)
  func windowScene(
    _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
    completionHandler: @escaping (Bool) -> Void
  ) -> Bool {
    guard shortcutItem.type == Self.shortcutType else { return false }
    channel?.invokeMethod("open", arguments: nil)
    completionHandler(true)
    return true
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
      case "screenOn":
        // An iPad counts for the hub only while it is awake in front.
        UIApplication.shared.isIdleTimerDisabled = call.arguments as? Bool ?? false
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func failed(_ status: OSStatus) -> FlutterError {
    FlutterError(code: "keychain", message: "Keychain \(status)", details: nil)
  }
}
