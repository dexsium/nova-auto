import Flutter
import UIKit
import MapKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "NovaPush") else { return }
    let address = FlutterMethodChannel(name: "nova/address", binaryMessenger: registrar.messenger())
    address.setMethodCallHandler { call, result in
      guard call.method == "lookup", let args = call.arguments as? [String: Double],
            let lat = args["lat"], let lon = args["lon"], abs(lat) <= 90, abs(lon) <= 180
      else { result(FlutterMethodNotImplemented); return }
      let location = CLLocation(latitude: lat, longitude: lon)
      let locale = Locale(identifier: "ru_RU")
      if #available(iOS 26.0, *) {
        guard let request = MKReverseGeocodingRequest(location: location) else { result(nil); return }
        request.preferredLocale = locale
        request.getMapItems { items, _ in
          result(items?.first?.address?.fullAddress)
        }
      } else {
        let geocoder = CLGeocoder()
        geocoder.reverseGeocodeLocation(location, preferredLocale: locale) { [geocoder] places, _ in
          _ = geocoder
          guard let place = places?.first else { result(nil); return }
          let street = [place.thoroughfare, place.subThoroughfare].compactMap { $0 }.joined(separator: ", ")
          let line = [place.locality, street.isEmpty ? place.name : street].compactMap { $0 }.joined(separator: ", ")
          result(line.isEmpty ? nil : line)
        }
      }
    }
    let channel = FlutterMethodChannel(name: "nova/push", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "register", let self = self else { result(FlutterMethodNotImplemented); return }
      self.pendingToken?(FlutterError(code: "replaced", message: nil, details: nil))
      self.pendingToken = result
      UIApplication.shared.registerForRemoteNotifications()
    }
  }

  private var pendingToken: FlutterResult?

  override func application(_ application: UIApplication,
                            didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
    pendingToken?(deviceToken.map { String(format: "%02x", $0) }.joined())
    pendingToken = nil
  }

  override func application(_ application: UIApplication,
                            didFailToRegisterForRemoteNotificationsWithError error: Error) {
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
    pendingToken?(FlutterError(code: "apns", message: nil, details: nil))
    pendingToken = nil
  }
}


