import Flutter
import GoogleMaps
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// From maps.xcconfig, through Info.plist; empty when the build has none.
  private static let mapsKey =
    Bundle.main.object(forInfoDictionaryKey: "MapsApiKey") as? String ?? ""

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if !Self.mapsKey.isEmpty {
      GMSServices.provideAPIKey(Self.mapsKey)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    FlutterMethodChannel(
      name: "tayar/maps",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    ).setMethodCallHandler { call, result in
      switch call.method {
      case "key":
        // A key locked to this app wants its bundle id beside it.
        result(
          Self.mapsKey.isEmpty
            ? nil
            : [
              "X-Goog-Api-Key": Self.mapsKey,
              "X-Ios-Bundle-Identifier": Bundle.main.bundleIdentifier ?? "",
            ])
      case "routes":
        let key = Bundle.main.object(forInfoDictionaryKey: "RoutesApiKey") as? String ?? ""
        result(key.isEmpty ? nil : key)
      case "awake":
        UIApplication.shared.isIdleTimerDisabled = call.arguments as? Bool ?? false
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
