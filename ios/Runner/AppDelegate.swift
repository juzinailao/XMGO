import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var audio: IosAudio?
  private var files: IosFiles?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    IosGlass.register(with: engineBridge.applicationRegistrar)
    let messenger = engineBridge.applicationRegistrar.messenger()
    audio = IosAudio(messenger: messenger)
    files = IosFiles(messenger: messenger)
  }
}
