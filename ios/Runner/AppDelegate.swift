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
    // وضع شاشة العميل (TAS-3445): الشاشة لا تنطفئ ما دام الوضع مفتوحًا. والفتح بعد التشغيل من «وضع التطبيق الواحد» في Apple Configurator
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "LfeenKiosk") {
      FlutterMethodChannel(name: "lfeen/kiosk", binaryMessenger: registrar.messenger()).setMethodCallHandler { call, result in
        if call.method == "keepOn" {
          UIApplication.shared.isIdleTimerDisabled = (call.arguments as? Bool) ?? false
          result(nil)
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }
}
