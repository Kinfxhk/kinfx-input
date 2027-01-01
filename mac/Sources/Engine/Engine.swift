import Foundation

struct RimeView {
  var preedit = ""
  var cursorBytes = 0
  var pageSize = 0
  var pageNo = 0
  var isLastPage = true
  var highlighted = 0
  var candidates: [(text: String, comment: String)] = []

  init() {}

  init(raw: String) {
    let f = raw.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
    guard f.count >= 6 else { return }
    preedit = f[0]
    cursorBytes = Int(f[1]) ?? 0
    pageSize = Int(f[2]) ?? 0
    pageNo = Int(f[3]) ?? 0
    isLastPage = f[4] != "0"
    highlighted = Int(f[5]) ?? 0
    candidates = f.dropFirst(6).map { c in
      let p = c.split(separator: "\u{1e}", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
      return (p[0], p.count > 1 ? p[1] : "")
    }
  }

  // Rime reports the cursor in UTF-8 bytes; AppKit wants UTF-16 code units.
  // Computed in O(n) directly over UTF-8 bytes with zero heap allocation,
  // accurately counting 4-byte UTF-8 sequences (CJK Ext B+) as 2 UTF-16 units.
  var cursorUTF16: Int {
    let utf8 = preedit.utf8
    guard cursorBytes > 0, !utf8.isEmpty else { return 0 }
    var remaining = min(cursorBytes, utf8.count)
    var units = 0
    var idx = utf8.startIndex
    while remaining > 0 && idx < utf8.endIndex {
      let b = utf8[idx]
      let step: Int
      if b < 0x80 { step = 1 }
      else if b < 0xE0 { step = 2 }
      else if b < 0xF0 { step = 3 }
      else { step = 4 }
      if step > remaining { break }
      remaining -= step
      units += (step == 4) ? 2 : 1
      let dist = utf8.distance(from: idx, to: utf8.endIndex)
      utf8.formIndex(&idx, offsetBy: min(step, dist))
    }
    return units
  }
}

final class Engine {
  static let schema = "kinfx_quick"
  static let bundledTextFiles = ["kinfx_capture.txt", "kinfx_en_unsafe.txt", "kinfx_en_names.txt"]

  let sharedDir: String
  let userDir: String
  private(set) var started = false
  private(set) var settings = Settings.defaults()

  init(sharedDir: String, userDir: String) {
    self.sharedDir = sharedDir
    self.userDir = userDir
  }

  var settingsPath: String { userDir + "/settings.json" }
  var customPath: String { userDir + "/\(Engine.schema).custom.yaml" }

  static let settingsChangedDarwinName = "hk.kinfx.inputmethod.KINFXInput.settingsChanged" as CFString
  private var darwinRegistered = false

  // The Lua scripts read their word lists from the user data dir; keep that copy
  // equal to the bundle, and keep the Rime patch equal to settings.json.
  func prepareUserDir() throws {
    let fm = FileManager.default
    try fm.createDirectory(atPath: userDir + "/log", withIntermediateDirectories: true)
    let bundleVer = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.1.17"
    let verStampPath = userDir + "/.bundle-version"
    let prevVer = try? String(contentsOfFile: verStampPath, encoding: .utf8)
    let upgraded = (prevVer != bundleVer)
    if upgraded {
      // Clear stale compiled userDir/build artifacts across app upgrades so updated
      // schemas/tables take effect cleanly.
      try? fm.removeItem(atPath: userDir + "/build")
    }
    for name in Engine.bundledTextFiles {
      let src = sharedDir + "/" + name, dst = userDir + "/" + name
      if !upgraded, fm.fileExists(atPath: dst), fm.contentsEqual(atPath: src, andPath: dst) { continue }
      if fm.contentsEqual(atPath: src, andPath: dst) { continue }
      try? fm.removeItem(atPath: dst)
      try fm.copyItem(atPath: src, toPath: dst)
    }
    settings = Settings.load(settingsPath)
    try writeCustom(settings)
    // Cold-start acceleration: when settings match schema defaults and userDir/build
    // does not yet exist, pre-seed the compiled schema & prism from sharedDir/build
    // so librime skips recompiling on first launch (~66ms -> ~5ms).
    let userBuildDir = userDir + "/build"
    let userBuiltSchema = userBuildDir + "/\(Engine.schema).schema.yaml"
    let sharedBuiltSchema = sharedDir + "/build/\(Engine.schema).schema.yaml"
    let sharedBuiltPrism = sharedDir + "/build/\(Engine.schema).prism.bin"
    if !fm.fileExists(atPath: userBuiltSchema),
       Settings.rimeCustom(settings) == Settings.rimeCustom(Settings.defaults()),
       fm.fileExists(atPath: sharedBuiltSchema),
       fm.fileExists(atPath: sharedBuiltPrism) {
      try? fm.createDirectory(atPath: userBuildDir, withIntermediateDirectories: true)
      try? fm.copyItem(atPath: sharedBuiltSchema, toPath: userBuiltSchema)
      try? fm.copyItem(atPath: sharedBuiltPrism, toPath: userBuildDir + "/\(Engine.schema).prism.bin")
      let now = Date().addingTimeInterval(1)
      try? fm.setAttributes([.modificationDate: now], ofItemAtPath: userBuiltSchema)
      try? fm.setAttributes([.modificationDate: now], ofItemAtPath: userBuildDir + "/\(Engine.schema).prism.bin")
    }
    if upgraded {
      try? bundleVer.write(toFile: verStampPath, atomically: true, encoding: .utf8)
    }
  }

  private func writeCustom(_ s: [String: String]) throws {
    let text = Settings.rimeCustom(s)
    if (try? String(contentsOfFile: customPath, encoding: .utf8)) == text { return }
    try text.write(toFile: customPath, atomically: true, encoding: .utf8)
  }

  func start() throws {
    try prepareUserDir()
    let ver = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.1.17"
    kx_set_version(ver)
    kx_set_min_log_level(Trace.isEnabled ? 1 : 2)
    started = kx_start(sharedDir, userDir, userDir + "/log", 0) != 0
    settingsStamp = stamp()
    loadFullShapeState()
    registerSettingsDarwinObserver()
    pruneOldLogs()
  }

  private func pruneOldLogs() {
    let logDir = userDir + "/log"
    DispatchQueue.global(qos: .utility).async {
      let fm = FileManager.default
      guard let names = try? fm.contentsOfDirectory(atPath: logDir) else { return }
      let cutoff = Date().addingTimeInterval(-7 * 86400)
      var dated: [(path: String, date: Date)] = []
      for name in names where name.hasPrefix("rime.") && name.hasSuffix(".log") {
        let p = logDir + "/" + name
        if let attrs = try? fm.attributesOfItem(atPath: p),
           let mod = attrs[.modificationDate] as? Date {
          dated.append((p, mod))
        }
      }
      dated.sort { $0.date > $1.date }
      for (idx, item) in dated.enumerated() where idx >= 10 || item.date < cutoff {
        try? fm.removeItem(atPath: item.path)
      }
    }
  }

  private func registerSettingsDarwinObserver() {
    guard !darwinRegistered else { return }
    darwinRegistered = true
    let center = CFNotificationCenterGetDarwinNotifyCenter()
    let observer = Unmanaged.passUnretained(self).toOpaque()
    CFNotificationCenterAddObserver(
      center, observer,
      { _, obs, _, _, _ in
        guard let obs = obs else { return }
        let eng = Unmanaged<Engine>.fromOpaque(obs).takeUnretainedValue()
        DispatchQueue.main.async { eng.reloadIfSettingsChanged() }
      },
      Self.settingsChangedDarwinName, nil, .deliverImmediately
    )
  }

  private func notifySettingsChangedCrossProcess() {
    CFNotificationCenterPostNotification(
      CFNotificationCenterGetDarwinNotifyCenter(),
      CFNotificationName(Self.settingsChangedDarwinName),
      nil, nil, true
    )
  }

  deinit {
    if darwinRegistered {
      CFNotificationCenterRemoveEveryObserver(
        CFNotificationCenterGetDarwinNotifyCenter(),
        Unmanaged.passUnretained(self).toOpaque()
      )
    }
  }

  private func loadFullShapeState() {
    globalFullShape = 0
    fullShapeError = nil
    guard FileManager.default.fileExists(atPath: fullShapeStatePath) else { return } // first run
    guard let data = FileManager.default.contents(atPath: fullShapeStatePath),
          let text = String(data: data, encoding: .ascii) else {
      fullShapeError = "unreadable"; return
    }
    let v = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if v == "1" { globalFullShape = 1 }
    else if v == "0" { globalFullShape = 0 }
    else { fullShapeError = "invalid" }
  }

  @discardableResult
  private func persistFullShape(_ v: Int32) -> Bool {
    do {
      try (v == 1 ? "1" : "0").write(toFile: fullShapeStatePath, atomically: true, encoding: .ascii)
      fullShapeError = nil
      return true
    } catch {
      fullShapeError = "unwritable"
      return false
    }
  }

  private func broadcastFullShape(_ v: Int32, excluding origin: UInt = 0) {
    for (_, sid) in sessions where sid != origin && kx_alive(sid) != 0 {
      if kx_option(sid, "full_shape") != v {
        kx_set_option(sid, "full_shape", v)
      }
    }
    for (handle, var rt) in retryRuntime {
      rt.options[1] = v
      retryRuntime[handle] = rt
    }
    for (handle, var rt) in parkedSessions {
      rt.options[1] = v
      parkedSessions[handle] = rt
    }
  }

  /// Explicit menu/hotkey full_shape toggle that broadcasts and persists cleanly.
  func setGlobalFullShape(_ full: Bool) {
    let v: Int32 = full ? 1 : 0
    globalFullShape = v
    broadcastFullShape(v)
    persistFullShape(v)
  }

  private var settingsStamp: Date?
  private func stamp() -> Date? {
    (try? FileManager.default.attributesOfItem(atPath: settingsPath))?[.modificationDate] as? Date
  }

  // A settings window in another process (opened from Finder) only writes settings.json.
  func reloadIfSettingsChanged() {
    let now = stamp()
    guard started, now != settingsStamp else { return }
    do { try apply(Settings.load(settingsPath)) }
    catch { settingsState = .failed }
  }

  static let settingsStateChanged = Notification.Name("KINFXSettingsStateChanged")
  enum SettingsState: Equatable { case unchanged, applied, deferred, savedForActivation, failed }
  private(set) var settingsState: SettingsState = .unchanged {
    didSet { NotificationCenter.default.post(name: Self.settingsStateChanged, object: self) }
  }
  // Stable controller handles survive a native rebuild. No text is copied or
  // replayed: rebuilding is allowed only when EVERY live session is empty and
  // every possible native commit has been read by its controller.
  private var sessions: [UInt: UInt] = [:]
  private var nextSession: UInt = 0
  private var undrained = Set<UInt>()
  // A failed rebuild has no input session. Keep only the already-proven-idle
  // switches and script category under the original controller handle for retry.
  private struct IdleRuntime { var options: [Int32]; let tail: Int32; let digitTail: Int32 }
  private var retryRuntime: [UInt: IdleRuntime] = [:]
  // Idle native sessions evicted under long-uptime LRU / memory pressure. Kept
  // separate from retryRuntime and transparently revived on next key/activation.
  private var parkedSessions: [UInt: IdleRuntime] = [:]
  private var lastUsed: [UInt: TimeInterval] = [:]
  private static let maxLiveSessions = 8
  private static let idleEvictSeconds: TimeInterval = 60
  // App-side fallback (the host app inserts an unhandled printable key literally,
  // e.g. the fallback2 '2'): per-owner marker so clear()/blur() of a failed owner
  // keeps its latin/digit tail (half-width punctuation) instead of revoking it.
  private var appFallback: [UInt: Bool] = [:]  // handle -> inserted character was an ASCII digit
  // UI failure also covers persistence I/O before native sessions are touched.
  // Only a failed rebuild blocks new owners, even when no old owners existed.
  private var nativeRebuildFailed = false
  private var reloadPending = false
  private static let switches = ["ascii_mode", "full_shape", "simplification", "ascii_punct"]
  // Authoritative global full_shape. librime's Shift+Space toggle is a per-context
  // option, so the width would otherwise be lost on a window/app switch. The engine
  // keeps the global width here, restores it on every new owner at creation and
  // broadcasts it to every live owner after a toggle (bidirectional follow).
  // fullShapeError is the fail-closed marker: nil = healthy, else "invalid"/
  // "unreadable"/"unwritable". A missing state file is a legitimate first run.
  private(set) var globalFullShape: Int32 = 0
  private(set) var fullShapeError: String? = nil
  var fullShapeStatePath: String { userDir + "/kinfx_full_shape.state" }
  // Engine handles are controller-owned, not raw RimeSessionIds. Native-only
  // QA probes must resolve them immediately before calling the C test API.
  func nativeSession(_ s: UInt) -> UInt { sessions[s] ?? 0 }
  private func native(_ s: UInt) -> UInt { nativeSession(s) }

  private func reloadWhenIdle() {
    guard started, reloadPending, settingsState != .failed else { return }
    for (handle, sid) in sessions where kx_alive(sid) == 0 {
      sessions.removeValue(forKey: handle); undrained.remove(handle)
    }
    guard undrained.isEmpty,
          sessions.values.allSatisfy({ kx_has_pending($0) == 0 }) else { return }
    var runtime = retryRuntime
    for (handle, saved) in parkedSessions {
      runtime[handle] = saved
    }
    for (handle, sid) in sessions {
      let tail = kx_idle_punct_tail(sid)
      let digitTail = kx_idle_digit_tail(sid)
      guard tail >= 0, digitTail >= 0 else { return }
      runtime[handle] = IdleRuntime(options: Self.switches.map { kx_option(sid, $0) }, tail: tail, digitTail: digitTail)
    }
    // From here every owner is idle and drained. A failed deploy/reopen must not
    // manufacture an unknown session which would block its own explicit retry.
    retryRuntime = runtime
    parkedSessions.removeAll()
    sessions.removeAll()
    var restored: [UInt: UInt] = [:]
    var ok = kx_redeploy() != 0
    if ok {
      for (handle, saved) in runtime {
        let sid = UInt(kx_session(Self.schema))
        guard sid != 0 else { ok = false; break }
        restored[handle] = sid
        for (key, value) in zip(Self.switches, saved.options) { kx_set_option(sid, key, value) }
        if kx_restore_idle_punct_tail(sid, saved.tail) == 0 { ok = false; break }
        if kx_restore_idle_digit_tail(sid, saved.digitTail) == 0 { ok = false; break }
      }
    }
    if ok {
      sessions = restored
      retryRuntime.removeAll()
      appFallback.removeAll()
    } else {
      for sid in restored.values { kx_destroy(sid) }
    }
    reloadPending = !ok
    nativeRebuildFailed = !ok
    settingsState = ok ? .applied : .failed
  }

  func apply(_ s: [String: String]) throws {
    let oldSettings = settings
    let oldCustom = Settings.rimeCustom(oldSettings)
    try FileManager.default.createDirectory(atPath: userDir, withIntermediateDirectories: true)
    try Settings.save(s, to: settingsPath)
    settings = Settings.load(settingsPath)
    // Normalize through the same validated settings used by the UI/runtime.
    try writeCustom(settings)
    settingsStamp = stamp()
    notifySettingsChangedCrossProcess()
    guard started else { settingsState = .savedForActivation; return }
    // Pure shell-only settings (e.g., candidate_layout) need zero librime redeploy.
    let newCustom = Settings.rimeCustom(settings)
    if settingsState != .failed && !reloadPending && newCustom == oldCustom && settings != oldSettings {
      settingsState = .applied
      return
    }
    // Rime's mtime resolution is seconds, so force the requested rebuild.
    let built = userDir + "/build/\(Engine.schema).schema.yaml"
    if FileManager.default.fileExists(atPath: built) { try FileManager.default.removeItem(atPath: built) }
    reloadPending = true
    settingsState = .deferred
    reloadWhenIdle()
  }

  func newSession() -> UInt {
    reloadWhenIdle()
    guard started, !nativeRebuildFailed else { return 0 }
    evictIdleSessionsIfNeeded()
    let sid = UInt(kx_session(Self.schema))
    guard sid != 0 else { return 0 }
    nextSession += 1; sessions[nextSession] = sid
    lastUsed[nextSession] = ProcessInfo.processInfo.systemUptime
    // A new owner starts from the schema default (half-width); adopt the global
    // width at creation so it follows the last toggle even before its first key.
    kx_set_option(sid, "full_shape", globalFullShape)
    return nextSession
  }

  /// Transparently revives a parked idle session on demand (< 1ms).
  @discardableResult
  private func reviveIfParked(_ s: UInt) -> Bool {
    guard sessions[s] == nil, let saved = parkedSessions[s], started, !nativeRebuildFailed else {
      return false
    }
    let sid = UInt(kx_session(Self.schema))
    guard sid != 0 else { return false }
    for (key, value) in zip(Self.switches, saved.options) {
      kx_set_option(sid, key, key == "full_shape" ? globalFullShape : value)
    }
    guard kx_restore_idle_punct_tail(sid, saved.tail) != 0,
          kx_restore_idle_digit_tail(sid, saved.digitTail) != 0 else {
      kx_destroy(sid)
      return false
    }
    parkedSessions.removeValue(forKey: s)
    sessions[s] = sid
    lastUsed[s] = ProcessInfo.processInfo.systemUptime
    return true
  }

  private func evictIdleSessionsIfNeeded(forceAll: Bool = false, keeping active: UInt = 0) {
    guard forceAll || sessions.count >= Self.maxLiveSessions else { return }
    let now = ProcessInfo.processInfo.systemUptime
    let candidates = sessions.keys
      .filter { $0 != active && !undrained.contains($0) }
      .sorted { (lastUsed[$0] ?? 0) < (lastUsed[$1] ?? 0) }
    for handle in candidates {
      if !forceAll && sessions.count < Self.maxLiveSessions { break }
      let age = now - (lastUsed[handle] ?? 0)
      if !forceAll && age < Self.idleEvictSeconds { break }
      guard let sid = sessions[handle], kx_alive(sid) != 0, kx_has_pending(sid) == 0 else { continue }
      let tail = kx_idle_punct_tail(sid)
      let digitTail = kx_idle_digit_tail(sid)
      guard tail >= 0, digitTail >= 0 else { continue }
      kx_flush(sid)
      let opts = Self.switches.map { kx_option(sid, $0) }
      parkedSessions[handle] = IdleRuntime(options: opts, tail: tail, digitTail: digitTail)
      kx_destroy(sid)
      sessions.removeValue(forKey: handle)
    }
  }

  /// Reclaims idle native Rime sessions under system memory pressure.
  func reclaimMemory(keeping active: UInt = 0) {
    evictIdleSessionsIfNeeded(forceAll: true, keeping: active)
  }

  func alive(_ s: UInt) -> Bool {
    if kx_alive(native(s)) != 0 { return true }
    if parkedSessions[s] != nil { return reviveIfParked(s) }
    return false
  }
  // Ownership can outlive a failed native rebuild or idle parking; it is not input readiness.
  func ownsSession(_ s: UInt) -> Bool { alive(s) || retryRuntime[s] != nil || parkedSessions[s] != nil }
  func destroy(_ s: UInt) {
    if let sid = sessions[s], kx_alive(sid) != 0 { kx_flush(sid) }
    kx_destroy(native(s)); sessions.removeValue(forKey: s); retryRuntime.removeValue(forKey: s)
    parkedSessions.removeValue(forKey: s); lastUsed.removeValue(forKey: s)
    appFallback.removeValue(forKey: s)
    undrained.remove(s); reloadWhenIdle()
  }
  func abort(_ s: UInt) {
    guard alive(s) else { revokeRouting(s); return }
    kx_abort(native(s))
    undrained.remove(s)
    reloadWhenIdle()
  }
  func flush(_ s: UInt) {
    if let sid = sessions[s], kx_alive(sid) != 0 { kx_flush(sid) }
  }
  func flushAll() {
    for sid in sessions.values where kx_alive(sid) != 0 { kx_flush(sid) }
  }
  func setOption(_ s: UInt, _ key: String, _ value: Bool) {
    guard alive(s) else { return }
    kx_set_option(native(s), key, value ? 1 : 0)
  }
  func hasPending(_ s: UInt) -> Bool {
    guard let sid = sessions[s], kx_alive(sid) != 0 else { return false }
    return kx_has_pending(sid) != 0
  }
  // Record that the host app inserted a literal character for an unhandled key
  // (fallback2 contract). The engine never saw that text, so a later clear/blur
  // must keep — not revoke — this owner's tail so a following period stays
  // half-width. `isAsciiDigit` marks a digit-led run (e.g. the '2' in "hello2").
  func noteAppFallback(_ s: UInt, isAsciiDigit: Bool) {
    appFallback[s] = isAsciiDigit
  }
  // Same-owner explicit finalization while the native runtime is unavailable:
  // empty only this owner's routing metadata (script tail + digit tail). The
  // logical owner and its four runtime switches stay, so a later explicit retry
  // still restores width under the same controller handle (C transition).
  private func revokeRouting(_ s: UInt) {
    guard let saved = retryRuntime[s] else { return }
    if let isDigit = appFallback[s] {
      // The app inserted text the engine never saw: keep the script tail so the
      // next punctuation stays half-width, and mark a digit-led run for a digit.
      retryRuntime[s] = IdleRuntime(options: saved.options, tail: saved.tail,
                                    digitTail: isDigit ? 1 : saved.digitTail)
      return
    }
    retryRuntime[s] = IdleRuntime(options: saved.options, tail: 0, digitTail: 0)
  }
  func clear(_ s: UInt) {
    guard alive(s) else { revokeRouting(s); return }
    // Clear notifiers can commit a held prefix; only takeCommit proves its queue drained.
    undrained.insert(s); kx_clear(native(s)); reloadWhenIdle()
  }
  @discardableResult
  func selectCandidate(_ s: UInt, _ index: Int) -> Bool {
    guard alive(s), index >= 0, index <= Int(Int32.max),
          kx_select_candidate_on_current_page(native(s), Int32(index)) != 0 else { return false }
    undrained.insert(s)
    return true
  }
  func option(_ s: UInt, _ key: String) -> Bool {
    alive(s) && kx_option(native(s), key) != 0
  }
  func property(_ s: UInt, _ key: String) -> String {
    guard alive(s), let p = kx_property(native(s), key) else { return "" }
    defer { free(p) }
    return String(cString: p)
  }
  func key(_ s: UInt, _ code: Int32, _ mask: Int32) -> Bool {
    guard alive(s) else { return false }
    lastUsed[s] = ProcessInfo.processInfo.systemUptime
    undrained.insert(s)
    let sid = native(s)
    let pre = kx_option(sid, "full_shape")
    let handled = kx_key(sid, code, mask) != 0
    let post = kx_option(sid, "full_shape")
    // Only the Shift+Space key_binder toggle changes full_shape inside a single
    // key (the formatter's width_internal bypass restores it before returning).
    // A change here is the toggle signal: adopt it, broadcast to every live
    // owner and persist (fail-closed). Shortcut chords (Ctrl/Alt/Super) and
    // modifier releases never flip the option, so they can never persist.
    if post != pre {
      globalFullShape = post
      broadcastFullShape(post, excluding: sid)
      persistFullShape(post)
    }
    return handled
  }
  // 0.1.4 focus left (click elsewhere, app switch): F35 makes english_mix.lua commit what was typed
  // (English letters as typed, Sucheng as Return gives), then Rime is cleared.
  func blur(_ s: UInt) -> String? {
    // A terminal commit while the native runtime is unavailable revokes that
    // owner's routing continuity the same way an explicit clear does.
    guard alive(s) else { revokeRouting(s); return nil }
    // Keep the terminal transaction under one native session. It has already
    // drained the F35 queue; do not reload between that drain and the final clear.
    _ = key(s, 0xffe0, 0)
    let p = kx_take_commit(native(s))
    let text = p.map { String(cString: $0) }
    if let p = p { free(p) }
    kx_clear(native(s))
    // Clear notifiers may enqueue retained prefixes. Read them before the barrier.
    let suffix = takeCommit(s)
    let combined = (text ?? "") + (suffix ?? "")
    return combined.isEmpty ? nil : combined
  }

  func takeCommit(_ s: UInt) -> String? {
    defer { undrained.remove(s); reloadWhenIdle() }
    guard let p = kx_take_commit(native(s)) else { return nil }
    defer { free(p) }
    return String(cString: p)
  }

  func view(_ s: UInt) -> RimeView {
    guard let p = kx_context(native(s)) else { return RimeView() }
    defer { free(p) }
    return RimeView(raw: String(cString: p))
  }
}
