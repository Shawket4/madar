import Flutter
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
