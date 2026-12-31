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
        guard let arguments = call.arguments as? [String: String],
              let id = arguments["id"], let room = arguments["room"],
              let sender = arguments["sender"], let body = arguments["body"] else {
          result(FlutterError(code: "message", message: "Notificação inválida.", details: nil))
          return
        }
        let content = UNMutableNotificationContent()
        content.title = sender
        content.subtitle = arguments["group"] ?? ""
        content.body = body
        content.threadIdentifier = room
        content.sound = .default
        center.add(UNNotificationRequest(identifier: "trama.message.\(id)", content: content, trigger: nil),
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
