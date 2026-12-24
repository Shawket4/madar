import AudioToolbox
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    keepOutOfBackups()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// The core's file holds customers' names, numbers and addresses while their
  /// orders are with the rider: no iCloud backup takes them. What is made in
  /// the folder later follows it.
  private func keepOutOfBackups() {
    guard
      var home = try? FileManager.default.url(
        for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    else { return }
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? home.setResourceValues(values)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // lib/platform/phone.dart
    FlutterMethodChannel(
      name: "tayar/phone",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    ).setMethodCallHandler { call, result in
      switch call.method {
      case "awake":
        UIApplication.shared.isIdleTimerDisabled = call.arguments as? Bool ?? false
        result(nil)
      case "ring":
        // The sound and the buzz of a message.
        AudioServicesPlayAlertSound(1007)
        result(nil)
      case "about":
        result([
          "model": UIDevice.current.model,
          "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
        ])
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
