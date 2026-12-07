import Flutter
import UIKit

final class IosGlass {
  static func register(with registrar: FlutterApplicationRegistrar) {
    let messenger = registrar.messenger()
    let channel = FlutterMethodChannel(name: "xmgo/glass", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "isSupported" else {
        result(FlutterMethodNotImplemented)
        return
      }
      if #available(iOS 26.0, *) {
        result(true)
      } else {
        result(false)
      }
    }
    if #available(iOS 26.0, *) {
      registrar.register(GlassViewFactory(messenger: messenger), withId: "xmgo/glass")
    }
  }
}

@available(iOS 26.0, *)
private final class GlassViewFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?
  ) -> FlutterPlatformView {
    GlassView(frame: frame, id: viewId, arguments: args, messenger: messenger)
  }
}

@available(iOS 26.0, *)
private final class GlassView: NSObject, FlutterPlatformView {
  private let surface: UIVisualEffectView
  private let channel: FlutterMethodChannel
  private let glass = UIGlassEffect(style: .regular)

  init(frame: CGRect, id: Int64, arguments: Any?, messenger: FlutterBinaryMessenger) {
    surface = UIVisualEffectView(frame: frame)
    channel = FlutterMethodChannel(name: "xmgo/glass/\(id)", binaryMessenger: messenger)
    super.init()

    // Flutter owns touch, focus and accessibility for the controls above this view.
    surface.isUserInteractionEnabled = false
    surface.accessibilityElementsHidden = true
    update(arguments)
    surface.effect = glass
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "update" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.update(call.arguments)
      result(nil)
    }
  }

  deinit {
    channel.setMethodCallHandler(nil)
  }

  func view() -> UIView { surface }

  private func update(_ arguments: Any?) {
    guard let options = arguments as? [String: Any] else { return }
    surface.overrideUserInterfaceStyle = options["dark"] as? Bool == true ? .dark : .light
    let radius = (options["radius"] as? NSNumber)?.doubleValue ?? 24
    let rounded = UICornerRadius.fixed(max(0, radius))
    if options["edgeDrawer"] as? Bool == true {
      surface.cornerConfiguration = .uniformCorners(radius: .fixed(0))
    } else {
      surface.cornerConfiguration = .uniformCorners(radius: rounded)
    }
  }
}
