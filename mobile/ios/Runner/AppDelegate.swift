import Flutter
import UIKit
import UserNotifications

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
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "TramaBackground") else { return }
    let channel = FlutterMethodChannel(name: "app.trama/background", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      let center = UNUserNotificationCenter.current()
      switch call.method {
      case "start":
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
      case "message":
        let content = UNMutableNotificationContent()
        content.title = "Trama"
        content.body = "Você recebeu uma nova mensagem."
        content.sound = .default
        center.add(UNNotificationRequest(identifier: "trama.message", content: content, trigger: nil),
                   withCompletionHandler: nil)
      case "stop": break
      default:
        result(FlutterMethodNotImplemented)
        return
      }
      result(nil)
    }
  }
}
