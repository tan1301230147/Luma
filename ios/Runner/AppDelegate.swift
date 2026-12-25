import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "LumaDocuments") else { return }
    let channel = FlutterMethodChannel(name: "luma/files", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "shareMarkdown" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let args = call.arguments as? [String: Any],
            let name = args["name"] as? String,
            name == (name as NSString).lastPathComponent, name.hasSuffix(".md"),
            let bytes = args["bytes"] as? FlutterStandardTypedData,
            let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
              .first(where: { $0.activationState == .foregroundActive }),
            var host = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
        result(FlutterError(code: "invalid", message: "Cannot present document", details: nil))
        return
      }
      while let next = host.presentedViewController { host = next }
      let files = FileManager.default
      let dir = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
      do {
        try files.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(name)
        try bytes.data.write(to: file, options: .atomic)
        let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        if let popover = share.popoverPresentationController {
          popover.sourceView = host.view
          let bounds = host.view.bounds
          popover.sourceRect = CGRect(x: bounds.midX, y: bounds.midY, width: 1, height: 1)
          popover.permittedArrowDirections = []
        }
        share.completionWithItemsHandler = { _, completed, _, error in
          try? files.removeItem(at: dir)
          if error != nil {
            result(FlutterError(code: "share", message: "Cannot share document", details: nil))
          } else {
            result(completed)
          }
        }
        host.present(share, animated: true)
      } catch {
        try? files.removeItem(at: dir)
        result(FlutterError(code: "write", message: "Cannot save document", details: nil))
      }
    }
  }
}
