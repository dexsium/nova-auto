import Flutter
import UIKit
import MapKit
import PhotosUI
import ImageIO
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, PHPickerViewControllerDelegate, UIDocumentPickerDelegate {
  private var fileReply: FlutterResult?
  private var exportURL: URL?
  private func finishFile(_ value: Any?) {
    if let url = exportURL { try? FileManager.default.removeItem(at: url) }
    exportURL = nil
    let finish = fileReply
    fileReply = nil
    finish?(value)
  }

  private func photoURL() throws -> URL {
    let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                           appropriateFor: nil, create: true)
    return dir.appendingPathComponent("nova-car.jpg")
  }

  private func handleFiles(_ call: FlutterMethodCall, reply: @escaping FlutterResult) {
    guard fileReply == nil else { reply(FlutterError(code: "busy", message: nil, details: nil)); return }
    fileReply = reply
    do {
      switch call.method {
      case "about":
        let d = Bundle.main.infoDictionary ?? [:]
        finishFile(["version": d["CFBundleShortVersionString"] as? String ?? "—",
                    "build": d["CFBundleVersion"] as? String ?? "—",
                    "sdk": d["DTSDKName"] as? String ?? "—"])
      case "read":
        let url = try photoURL()
        if FileManager.default.fileExists(atPath: url.path) {
          finishFile(FlutterStandardTypedData(bytes: try Data(contentsOf: url)))
        } else { finishFile(nil) }
      case "remove":
        let url = try photoURL()
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        finishFile(true)
      case "pick", "export":
        guard var root = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
          .first(where: { $0.activationState == .foregroundActive })?.windows
          .first(where: { $0.isKeyWindow })?.rootViewController else {
            finishFile(FlutterError(code: "scene", message: nil, details: nil)); return
          }
        while let next = root.presentedViewController { root = next }
        if call.method == "pick" {
          var config = PHPickerConfiguration()
          config.filter = .images
          config.selectionLimit = 1
          let picker = PHPickerViewController(configuration: config)
          picker.delegate = self
          picker.modalPresentationStyle = .fullScreen
          root.present(picker, animated: true)
        } else if let text = call.arguments as? String {
          let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Nova-Auto-\(Int(Date().timeIntervalSince1970)).json")
          exportURL = url
          try Data(text.utf8).write(to: url, options: [.atomic, .completeFileProtection])
          let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
          picker.delegate = self
          picker.modalPresentationStyle = .fullScreen
          root.present(picker, animated: true)
        } else { finishFile(FlutterMethodNotImplemented) }
      default: finishFile(FlutterMethodNotImplemented)
      }
    } catch { finishFile(FlutterError(code: "file", message: nil, details: nil)) }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finishFile(false) }
  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    finishFile(!urls.isEmpty)
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    guard let provider = results.first?.itemProvider else { finishFile(nil); return }
    provider.loadFileRepresentation(forTypeIdentifier: "public.image") { [weak self] url, _ in
      let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                    kCGImageSourceCreateThumbnailWithTransform: true,
                                    kCGImageSourceThumbnailMaxPixelSize: 1600]
      let data: Data? = autoreleasepool {
        guard let sourceURL = url,
              let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.88)
      }
      DispatchQueue.main.async {
        guard let host = self else { return }
        guard let bytes = data else {
          host.finishFile(FlutterError(code: "image", message: nil, details: nil)); return
        }
        do {
          var dest = try host.photoURL()
          try bytes.write(to: dest, options: [.atomic, .completeFileProtection])
          var flags = URLResourceValues()
          flags.isExcludedFromBackup = true
          try dest.setResourceValues(flags)
          host.finishFile(FlutterStandardTypedData(bytes: bytes))
        } catch { host.finishFile(FlutterError(code: "file", message: nil, details: nil)) }
      }
    }
  }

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
    let files = FlutterMethodChannel(name: "nova/files", binaryMessenger: registrar.messenger())
    files.setMethodCallHandler { [weak self] call, result in
      self?.handleFiles(call, reply: result)
    }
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


