import Cocoa
import InputMethodKit
import Carbon

// Input method entry. The process is launched by the system when the user picks
// KINFX Input; started by hand with --settings it opens only the settings window.
final class AppDelegate: NSObject, NSApplicationDelegate {
  static var engine: Engine!
  static var server: IMKServer?
  static let panel = CandidatePanel()
  var settingsWindow: SettingsWindow?
  private var lockFd: Int32 = -1
  private var memoryPressureSource: DispatchSourceMemoryPressure?
  private var sigtermSource: DispatchSourceSignal?
  private var sleepObserver: NSObjectProtocol?

  func applicationDidFinishLaunching(_ n: Notification) {
    if CommandLine.arguments.contains("--register") {  // pkg postinstall
      // Makes the bundle known to Text Input Sources. postinstall rewrites the
      // enabled-source lists after this returns, so an enable here cannot leave
      // a second KINFX row behind.
      let url = Bundle.main.bundleURL as CFURL
      print("register", TISRegisterInputSource(url))
      let f = [kTISPropertyInputSourceID as String: "hk.kinfx.inputmethod.KINFXInput.Hant"] as CFDictionary
      if let s = (TISCreateInputSourceList(f, true)?.takeRetainedValue() as? [TISInputSource])?.first {
        print("enable", TISEnableInputSource(s))
      }
      exit(0)
    }
    let fm = FileManager.default
    let shared = Bundle.main.resourcePath! + "/data"
    // Sandboxed: this resolves inside the app container. Direct build: ~/Library/Application Support.
    let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("KINFX Input").path
    AppDelegate.engine = Engine(sharedDir: shared, userDir: support)
    Trace.dir = support + "/log"
    Trace.log("launch args=\(CommandLine.arguments) support=\(support)")

    if CommandLine.arguments.contains("--settings") {
      // Settings only: write settings.json; the running input method rebuilds on its
      // next activation or Darwin notification. Never run a second librime on the
      // same user dir, and never take the server lock.
      showSettings()
      return
    }
    if !acquireServerLock(supportDir: support) {
      // Another live input method server already holds the lock: open settings only.
      showSettings()
      return
    }
    // Register IMKServer first so macOS sees our Mach connection immediately on cold boot,
    // then start librime (fast pre-seeded path ~5ms).
    let name = Bundle.main.infoDictionary?["InputMethodConnectionName"] as? String ?? ""
    AppDelegate.server = IMKServer(name: name, bundleIdentifier: Bundle.main.bundleIdentifier)
    do { try AppDelegate.engine.start() } catch { NSLog("KINFX Input: engine start failed: \(error)") }
    installLifecycleHooks()
    Trace.log("server \(name) -> \(AppDelegate.server == nil ? "FAILED" : "ok"), engine started=\(AppDelegate.engine.started)")
  }

  private func installLifecycleHooks() {
    let mp = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
    mp.setEventHandler { [weak self] in
      AppDelegate.engine?.reclaimMemory()
      AppDelegate.panel.trimMemory()
      if self?.settingsWindow?.isVisible == false { self?.settingsWindow = nil }
    }
    mp.resume()
    memoryPressureSource = mp

    // Flush batched win_quick history cleanly on SIGTERM (installer upgrade / logout).
    signal(SIGTERM, SIG_IGN)
    let sig = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    sig.setEventHandler {
      AppDelegate.engine?.flushAll()
      exit(0)
    }
    sig.resume()
    sigtermSource = sig

    sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
      AppDelegate.engine?.flushAll()
    }
  }

  func applicationWillTerminate(_ notification: Notification) {
    AppDelegate.engine?.flushAll()
    if let obs = sleepObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(obs)
      sleepObserver = nil
    }
  }

  /// Acquires an exclusive non-blocking flock on `userDir/server.lock` for the
  /// lifetime of the server process so a `--settings` window never blocks IMK startup.
  private func acquireServerLock(supportDir: String) -> Bool {
    try? FileManager.default.createDirectory(atPath: supportDir, withIntermediateDirectories: true)
    let fd = open(supportDir + "/server.lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    guard fd >= 0 else {
      Trace.log("server.lock open failed errno=\(errno)")
      return false
    }
    while flock(fd, LOCK_EX | LOCK_NB) != 0 {
      if errno == EINTR { continue }
      Trace.log("server.lock busy errno=\(errno)")
      close(fd)
      return false
    }
    lockFd = fd
    return true
  }

  @objc func showSettings() {
    if settingsWindow == nil { settingsWindow = SettingsWindow(engine: AppDelegate.engine) }
    NSApp.setActivationPolicy(.accessory)
    settingsWindow?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag { showSettings() }
    return true
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool {
    AppDelegate.server == nil
  }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
