import LocalAuthentication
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
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AegisBiometrics") else { return }
    let channel = FlutterMethodChannel(name: "org.aegischat.aegis/biometrics", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      let context = LAContext()
      let available = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
      switch call.method {
      case "available":
        result(available)
      case "authenticate":
        guard available else { result(false); return }
        context.localizedFallbackTitle = ""
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                               localizedReason: call.arguments as? String ?? "Aegis") { success, _ in
          DispatchQueue.main.async { result(success) }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
