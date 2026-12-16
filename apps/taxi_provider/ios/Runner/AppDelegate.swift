import Flutter
import UIKit
import GoogleMaps
import CoreLocation

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var mapsKeyConfigured = false

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if let key = Bundle.main.object(forInfoDictionaryKey: "GMSApiKey") as? String,
       !key.isEmpty, !key.hasPrefix("$(") {
      GMSServices.provideAPIKey(key)
      mapsKeyConfigured = true
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // Tells the map widget whether a Maps SDK key was provided above. A
    // GoogleMap created without one crashes on iOS, so the widget shows a
    // placeholder instead.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "KarryamMaps") {
      let configured = mapsKeyConfigured
      FlutterMethodChannel(name: "karryam/maps", binaryMessenger: registrar.messenger())
        .setMethodCallHandler { call, result in
          switch call.method {
          case "isConfigured":
            result(configured)
          case "reverseGeocode":
            // A short street address from the system geocoder (no API key).
            guard let args = call.arguments as? [String: Any],
                  let lat = args["lat"] as? Double,
                  let lng = args["lng"] as? Double else {
              result(nil)
              return
            }
            CLGeocoder().reverseGeocodeLocation(
              CLLocation(latitude: lat, longitude: lng)
            ) { placemarks, _ in
              guard let p = placemarks?.first else {
                result(nil)
                return
              }
              let street = [p.subThoroughfare, p.thoroughfare]
                .compactMap { $0 }.joined(separator: " ")
              let parts = [street.isEmpty ? p.name : street, p.subLocality ?? p.locality]
                .compactMap { $0 }.filter { !$0.isEmpty }
              result(parts.isEmpty ? nil : parts.joined(separator: ", "))
            }
          default:
            result(FlutterMethodNotImplemented)
          }
        }
    }
  }
}
