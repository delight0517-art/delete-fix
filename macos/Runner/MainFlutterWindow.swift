import Cocoa
import FlutterMacOS
import desktop_multi_window
import UserNotifications

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    SigningFailureNotificationPlugin.register(
      with: flutterViewController.registrar(forPlugin: "SigningFailureNotificationPlugin")
    )

    FlutterMultiWindowPlugin.setOnWindowCreatedCallback { controller in
      RegisterGeneratedPlugins(registry: controller)
    }

    super.awakeFromNib()
  }
}

private final class SigningFailureNotificationPlugin: NSObject, FlutterPlugin,
  UNUserNotificationCenterDelegate
{
  private static let channelName =
    "dev.rogan.deletefix/signing_failure_notification"
  private static var retainedInstance: SigningFailureNotificationPlugin?

  static func register(with registrar: FlutterPluginRegistrar) {
    let instance = SigningFailureNotificationPlugin()
    retainedInstance = instance
    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: registrar.messenger
    )
    registrar.addMethodCallDelegate(instance, channel: channel)
    UNUserNotificationCenter.current().delegate = instance
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "notify",
      let args = call.arguments as? [String: String],
      let jobId = args["jobId"],
      let title = args["title"],
      let body = args["body"]
    else {
      result(FlutterMethodNotImplemented)
      return
    }

    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { settings in
      switch settings.authorizationStatus {
      case .denied:
        result("permissionDenied")
      case .notDetermined:
        center.requestAuthorization(options: [.alert]) { granted, _ in
          guard granted else {
            result("permissionDenied")
            return
          }
          self.enqueue(title: title, body: body, jobId: jobId, center: center, result: result)
        }
      case .authorized, .provisional, .ephemeral:
        self.enqueue(title: title, body: body, jobId: jobId, center: center, result: result)
      @unknown default:
        result("permissionDenied")
      }
    }
  }

  private func enqueue(
    title: String,
    body: String,
    jobId: String,
    center: UNUserNotificationCenter,
    result: @escaping FlutterResult
  ) {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.sound = nil
    let request = UNNotificationRequest(
      identifier: "deletefix-signing-\(jobId)",
      content: content,
      trigger: nil
    )
    center.add(request) { error in
      DispatchQueue.main.async {
        if let error {
          result(FlutterError(
            code: "notification_schedule_failed",
            message: error.localizedDescription,
            details: nil
          ))
        } else {
          result("scheduled")
        }
      }
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list])
  }
}
