import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var secureTextField: UITextField?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "hostel/screen_security",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "setSecure" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let args = call.arguments as? [String: Any]
      let secure = (args?["secure"] as? Bool) ?? false
      DispatchQueue.main.async {
        self?.setScreenSecure(secure)
        result(nil)
      }
    }

    let reportsChannel = FlutterMethodChannel(
      name: "hostel/reports",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    reportsChannel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "save" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard
        let args = call.arguments as? [String: Any],
        let typedData = args["bytes"] as? FlutterStandardTypedData,
        let name = args["name"] as? String
      else {
        result(FlutterError(code: "args", message: "Missing report bytes or name", details: nil))
        return
      }
      DispatchQueue.main.async {
        self?.saveReport(bytes: typedData.data, name: name, result: result)
      }
    }
  }

  private func saveReport(bytes: Data, name: String, result: @escaping FlutterResult) {
    let tempUrl = FileManager.default.temporaryDirectory.appendingPathComponent(name)
    do {
      try bytes.write(to: tempUrl, options: .atomic)
      guard let rootVC = activeWindow()?.rootViewController else {
        result(FlutterError(code: "window", message: "No active view controller", details: nil))
        return
      }
      var topVC = rootVC
      while let presented = topVC.presentedViewController {
        topVC = presented
      }
      let activityVC = UIActivityViewController(activityItems: [tempUrl], applicationActivities: nil)
      activityVC.popoverPresentationController?.sourceView = topVC.view
      topVC.present(activityVC, animated: true)
      result(nil)
    } catch {
      result(FlutterError(code: "download", message: error.localizedDescription, details: nil))
    }
  }

  private func activeWindow() -> UIWindow? {
    if #available(iOS 13.0, *) {
      return UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .flatMap { $0.windows }
        .first { $0.isKeyWindow }
    }
    return window
  }

  private func setScreenSecure(_ secure: Bool) {
    guard let window = activeWindow() else { return }
    if secure {
      if secureTextField == nil {
        let field = UITextField()
        field.isUserInteractionEnabled = false
        window.addSubview(field)
        field.centerYAnchor.constraint(equalTo: window.centerYAnchor).isActive = true
        field.centerXAnchor.constraint(equalTo: window.centerXAnchor).isActive = true
        window.layer.superlayer?.addSublayer(field.layer)
        field.layer.sublayers?.last?.addSublayer(window.layer)
        secureTextField = field
      }
      secureTextField?.isSecureTextEntry = true
    } else {
      secureTextField?.isSecureTextEntry = false
    }
  }
}
