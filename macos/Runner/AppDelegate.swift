import Cocoa
import Darwin
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private static var instanceLockFileDescriptor: Int32 = -1

  override func applicationDidFinishLaunching(_ notification: Notification) {
    guard let applicationSupport = FileManager.default.urls(
      for: .applicationSupportDirectory,
      in: .userDomainMask
    ).first else {
      NSApp.terminate(nil)
      return
    }
    let support = applicationSupport.appendingPathComponent(
      "dev.rogan.deletefix",
      isDirectory: true
    )

    do {
      try FileManager.default.createDirectory(
        at: support,
        withIntermediateDirectories: true
      )
    } catch {
      if !terminateDuplicateIfPresent() { NSApp.terminate(nil) }
      return
    }

    let lockFd = open(
      support.appendingPathComponent("instance.lock").path,
      O_CREAT | O_RDWR | O_CLOEXEC,
      S_IRUSR | S_IWUSR
    )
    if lockFd < 0 || flock(lockFd, LOCK_EX | LOCK_NB) != 0 {
      if lockFd >= 0 { close(lockFd) }
      if !terminateDuplicateIfPresent() { NSApp.terminate(nil) }
      return
    }
    // Keep the descriptor open; the OS releases flock when this process exits.
    Self.instanceLockFileDescriptor = lockFd
    super.applicationDidFinishLaunching(notification)
  }

  @discardableResult
  private func terminateDuplicateIfPresent() -> Bool {
    let currentPid = ProcessInfo.processInfo.processIdentifier
    let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
    let existingApp = NSWorkspace.shared.runningApplications.first {
      $0.processIdentifier != currentPid && $0.localizedName == appName
    }
    if let existingApp {
      existingApp.activate(options: [.activateAllWindows])
      NSApp.terminate(nil)
      return true
    }
    return false
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
