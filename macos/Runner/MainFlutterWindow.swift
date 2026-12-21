import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    var windowFrame = self.frame
    if let area = (screen ?? NSScreen.main)?.visibleFrame {
      let width = min(1200, area.width)
      let height = min(800, area.height)
      windowFrame = NSRect(x: area.midX - width / 2, y: area.midY - height / 2,
                           width: width, height: height)
    }
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    let links = FlutterMethodChannel(
      name: "luma/project", binaryMessenger: flutterViewController.engine.binaryMessenger)
    links.setMethodCallHandler { call, result in
      guard call.method == "open" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let address = call.arguments as? String,
            address.hasPrefix("https://github.com/tan1301230147"),
            let url = URL(string: address) else {
        result(false)
        return
      }
      result(NSWorkspace.shared.open(url))
    }

    super.awakeFromNib()
  }
}
