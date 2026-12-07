import Cocoa
import InputMethodKit

@objc(KINFXInputController)
final class KINFXInputController: IMKInputController {
  private var session: UInt = 0
  private var lastMods: RimeKeys.Mods = []
  /// What the preedit showed last. Used only when the engine has already lost the
  /// composition by the time focus leaves (macOS can clear the marked text first),
  /// so an unfinished English run is not silently dropped on blur.
  private var pendingLetters: String = ""
  private var hasMarked = false
  private var chord = ModifierChord()
  private var leftShift = LeftShiftTracker()
  private weak var candidateClient: AnyObject?

  private var engine: Engine { AppDelegate.engine }

  private func ensureSession() -> Bool {
    if session == 0 || !engine.ownsSession(session) {
      session = engine.newSession()
      leftShift.reset()
      chord.reset()
    }
    return engine.alive(session)
  }

  // IMK Approach 3: recognizedEvents + handle(_:client:). Do not also implement
  // inputText(_:key:modifiers:client:) — when that exists, IMK never delivers
  // .flagsChanged, so a bare Left Shift tap cannot reach english_mix.lua.
  @objc(recognizedEvents:)
  override func recognizedEvents(_ sender: Any!) -> Int {
    Trace.log("recognizedEvents")
    return Int(NSEvent.EventTypeMask.keyDown.rawValue | NSEvent.EventTypeMask.flagsChanged.rawValue)
  }

  override init!(server: IMKServer!, delegate: Any!, client inputClient: Any!) {
    super.init(server: server, delegate: delegate, client: inputClient)
    Trace.log("controller init client=\(String(describing: inputClient))")
  }

  private static func mods(_ f: NSEvent.ModifierFlags) -> RimeKeys.Mods {
    var m: RimeKeys.Mods = []
    if f.contains(.shift) { m.insert(.shift) }
    if f.contains(.control) { m.insert(.control) }
    if f.contains(.option) { m.insert(.option) }
    if f.contains(.command) { m.insert(.command) }
    if f.contains(.capsLock) { m.insert(.capsLock) }
    return m
  }

  private static func held(_ keyCode: UInt16, _ mods: RimeKeys.Mods) -> Bool? {
    RimeKeys.held(keyCode, mods)
  }

  private static func bare(_ mods: RimeKeys.Mods) -> Bool {
    mods.isDisjoint(with: [.control, .option, .command])
  }

  @objc(handleEvent:client:)
  override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
    Trace.log("handle type=\(event?.type.rawValue ?? 0) key=\(event?.keyCode ?? 0) chars=\((event?.type == .keyDown || event?.type == .keyUp) ? (event?.characters ?? "") : "") flags=\(String(event?.modifierFlags.rawValue ?? 0, radix: 16))")
    guard let event = event, let client = sender as? IMKTextInput, ensureSession() else { return false }
    let mods = Self.mods(event.modifierFlags)
    switch event.type {
    case .flagsChanged:
      defer { lastMods = mods }
      guard mods != lastMods else { return false }
      let now = Self.held(event.keyCode, mods)
      let was = Self.held(event.keyCode, lastMods)
      // Caps Lock (57) and a coalesced flagsChanged name only one key. Still
      // rewrite ModifierChord.down from the live flags, or a dropped bit sticks
      // and the next Ctrl+Shift cannot switch back.
      guard let now, let was, now != was else {
        _ = chord.noteModifier(keyCode: event.keyCode, down: false, mods: mods)
        return false
      }
      if let handled = applyFlags(event.keyCode, down: now, mods: mods) {
        update(client)
        Trace.log("  -> sent rime handled=\(handled)")
        return handled
      }
      return false
    case .keyDown:
      chord.noteKey()
      // characters and charactersIgnoringModifiers are different under Control/Option/Command.
      // Passing the same string twice made Ctrl+V look like a literal.
      return keyDown(event.keyCode, event.characters ?? "", event.charactersIgnoringModifiers ?? "", mods, sender)
    default:
      return false
    }
  }

  /// nil: this flagsChanged was not sent to the engine (bare Shift press is only armed).
  private func applyFlags(_ keyCode: UInt16, down: Bool, mods: RimeKeys.Mods) -> Bool? {
    let chordHit = chord.noteModifier(keyCode: keyCode, down: down, mods: mods)
    let bare = Self.bare(mods) && Self.bare(lastMods)
    let step = leftShift.flags(keyCode: keyCode, down: down, bare: bare, chordCompleted: chordHit)
    var handled = false
    var sent = false
    switch step {
    case .arm:
      Trace.log("  left-shift armed")
      return nil
    case .tap:
      let press = ShiftEnglish.leftShift(down: true)
      let release = ShiftEnglish.leftShift(down: false)
      _ = engine.key(session, press.0, press.1)
      handled = engine.key(session, release.0, release.1)
      sent = true
      Trace.log("  left-shift tap \(String(press.0, radix: 16))/\(String(press.1, radix: 16)) \(String(release.0, radix: 16))/\(String(release.1, radix: 16))")
    case .release:
      let release = ShiftEnglish.leftShift(down: false)
      handled = engine.key(session, release.0, release.1)
      sent = true
      Trace.log("  left-shift release \(String(release.1, radix: 16))")
    case .drop, .idle:
      break
    }
    if chordHit {
      confirmBeforeModeSwitch()
      handled = engine.key(session, 0x20, RimeKeys.control)
      Trace.log("  mode chord -> Control+space handled=\(handled)")
      return handled
    }
    if sent { return handled }
    // Left Shift is only the native tap above. Right Shift is never forwarded:
    // ascii_composer would treat a bare tap as commit_text and flip ascii_mode.
    if !ShiftEnglish.forwardsModifier(keyCode: keyCode) { return nil }
    guard let (k, m) = RimeKeys.flagsChanged(keyCode: keyCode, mods: mods) else { return nil }
    Trace.log("  flags k=\(String(k, radix: 16)) m=\(String(m, radix: 16))")
    return engine.key(session, k, m)
  }

  /// Visible preedit is confirmed with Return. A hidden Lua hold (digit tail,
  /// latin token, tracked run with an empty preedit) is committed with F35.
  /// Association-only stays unconfirmed. Skipping the hold left librime in
  /// ascii_mode && IsComposing(), which swallowed the next letters.
  private func confirmBeforeModeSwitch() {
    let view = engine.view(session)
    if let key = ModeSwitch.confirmKey(preedit: view.preedit, modeHold: engine.property(session, "kinfx_mode_hold")) {
      _ = engine.key(session, key, 0)
    }
  }

  private func keyDown(_ keyCode: UInt16, _ chars: String?, _ bare: String?, _ mods: RimeKeys.Mods, _ sender: Any!) -> Bool {
    // A printable letter/digit the engine cannot consume is inserted by the host
    // app (fallback2 contract). Detect it up front so an unhandled key during a
    // failed rebuild still records the app-side fallback for tail preservation.
    let appFallbackDigit: Bool? = {
      // A shortcut (Control/Option/Command) is never a literal app-side fallback:
      // Ctrl+C inserts no 'c', so such keys must not create the routing marker
      // (mirrors the linux kinfx-ibus NOT_LITERAL guard). Plain and Shift keys
      // stay eligible — Shift+A still inserts 'A' literally.
      if !mods.isDisjoint(with: [.control, .option, .command]) { return nil }
      guard let u = chars?.unicodeScalars, u.count == 1, let c = u.first else { return nil }
      if (0x30...0x39).contains(c.value) { return true }
      if (0x41...0x5a).contains(c.value) || (0x61...0x7a).contains(c.value) { return false }
      return nil
    }()
    guard let client = sender as? IMKTextInput, ensureSession(),
          let (k, m) = RimeKeys.keyDown(keyCode: keyCode, chars: chars, bare: bare, mods: mods) else {
      // Disarm any pending bare Left Shift tap without forwarding an unmatched Shift_L press.
      _ = leftShift.consumeKey(plain: false)
      if let d = appFallbackDigit, session != 0 { engine.noteAppFallback(session, isAsciiDigit: d) }
      return false
    }
    if leftShift.consumeKey(plain: Self.bare(mods)) {
      let down = ShiftEnglish.leftShift(down: true)
      _ = engine.key(session, down.0, down.1)
    }
    // Shifted keys, including uppercase letters, go to the engine. A bare Left
    // Shift tap is flagsChanged (ShiftEnglish.leftShift), not a keyDown intercept.
    Trace.log("  key k=\(String(k, radix: 16)) m=\(String(m, radix: 16))")
    let handled = engine.key(session, k, m)
    update(client)
    Trace.log("  -> sent rime handled=\(handled)")
    return handled
  }

  private func cancelLeftShift() {
    if leftShift.cancel() {
      let release = ShiftEnglish.leftShift(down: false)
      _ = engine.key(session, release.0, release.1)
    }
  }

  private func setMarked(_ client: IMKTextInput, _ text: String, cursor: Int) {
    let attrs = mark(forStyle: kTSMHiliteSelectedRawText, at: NSRange(location: 0, length: 0)) as? [NSAttributedString.Key: Any] ?? [:]
    let pre = NSAttributedString(string: text, attributes: attrs)
    client.setMarkedText(pre, selectionRange: NSRange(location: cursor, length: 0),
                         replacementRange: NSRange(location: NSNotFound, length: 0))
    hasMarked = !text.isEmpty
  }

  private func pickCandidate(_ index: Int) {
    guard AppDelegate.panel.owns(ObjectIdentifier(self)),
          session != 0, engine.alive(session) else { return }
    cancelLeftShift()
    guard let client = (candidateClient as? IMKTextInput) ?? self.client(),
          engine.selectCandidate(session, index) else { return }
    update(client)
  }

  private func pageCandidates(_ down: Bool) {
    guard AppDelegate.panel.owns(ObjectIdentifier(self)),
          session != 0, engine.alive(session) else { return }
    cancelLeftShift()
    guard let client = (candidateClient as? IMKTextInput) ?? self.client() else { return }
    // XK_Page_Up / XK_Page_Down. Same keys the keyboard pager already sends.
    _ = engine.key(session, down ? 0xff56 : 0xff55, 0)
    update(client)
  }

  // Push commit text, preedit and candidates to the client after every key.
  private func update(_ client: IMKTextInput) {
    if let text = engine.takeCommit(session) {
      Trace.log("  commit [\(text)]")
      client.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }
    let view = engine.view(session)
    let letters = view.preedit.trimmingCharacters(in: .whitespaces)
    pendingLetters = (1...8).contains(letters.count) && letters.allSatisfy { $0.isASCII && $0.isLetter } ? letters : ""
    if !view.candidates.isEmpty { Trace.log("  view page=\(view.pageSize) n=\(view.candidates.count) layout=\(engine.settings["candidate_layout"] ?? "vertical")") }
    if !view.preedit.isEmpty || hasMarked {
      setMarked(client, view.preedit, cursor: view.preedit.isEmpty ? 0 : view.cursorUTF16)
    }
    if view.candidates.isEmpty {
      candidateClient = nil
      AppDelegate.panel.hide(owner: ObjectIdentifier(self))
    } else {
      candidateClient = client as AnyObject
      var rect = NSRect.zero
      client.attributes(forCharacterIndex: 0, lineHeightRectangle: &rect)
      AppDelegate.panel.show(view, below: rect, vertical: engine.settings["candidate_layout"] != "horizontal",
                             owner: ObjectIdentifier(self), refreshCaret: { [weak self] in
        guard let client = (self?.candidateClient as? IMKTextInput) ?? self?.client() else { return nil }
        var rect = NSRect.zero
        client.attributes(forCharacterIndex: 0, lineHeightRectangle: &rect)
        return rect
      }, onSelect: { [weak self] index in
        self?.pickCandidate(index)
      }, onPage: { [weak self] down in
        self?.pageCandidates(down)
      })
    }
  }

  override func commitComposition(_ sender: Any!) {
    guard session != 0, let client = sender as? IMKTextInput else { return }
    blur(client)
  }

  private func blur(_ client: IMKTextInput) {
    candidateClient = nil
    cancelLeftShift()
    chord.reset()
    let committed = engine.blur(session) ?? ""
    // The engine keeps the run normally; if focus loss already cleared it, fall back
    // to the letters the preedit showed so an unfinished English run survives.
    let text = committed.isEmpty ? pendingLetters : committed
    Trace.log("  blur commit [\(text)] engine=[\(committed)] shadow=[\(pendingLetters)]")
    pendingLetters = ""
    if !text.isEmpty {
      client.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }
    if hasMarked {
      setMarked(client, "", cursor: 0)
    }
    AppDelegate.panel.hide(owner: ObjectIdentifier(self))
  }

  private func resyncModifiers() {
    let mods = Self.mods(NSEvent.modifierFlags)
    lastMods = mods
    chord.sync(mods)
  }

  override func activateServer(_ sender: Any!) {
    Trace.log("activateServer \(String(describing: sender))")
    leftShift.reset()
    resyncModifiers()
    super.activateServer(sender)
    engine.reloadIfSettingsChanged()
  }

  override func deactivateServer(_ sender: Any!) {
    candidateClient = nil
    if session != 0, let client = sender as? IMKTextInput { blur(client) }
    else { _ = leftShift.cancel(); hasMarked = false }
    resyncModifiers()
    AppDelegate.panel.hide(owner: ObjectIdentifier(self))
    super.deactivateServer(sender)
  }

  override func menu() -> NSMenu! {
    let m = NSMenu()
    let ascii = session != 0 && engine.alive(session) && engine.option(session, "ascii_mode")
    let mode = NSMenuItem(title: ascii ? "中/英：英文" : "中/英：中文", action: #selector(toggleLanguage(_:)), keyEquivalent: "")
    mode.state = ascii ? .on : .off
    mode.target = self
    m.addItem(mode)
    m.addItem(.separator())
    for (title, sel) in [("KINFX Input 設定…", #selector(openSettings(_:))), ("說明", #selector(openHelp(_:))),
                         ("關於 KINFX Input", #selector(openAbout(_:))), ("支持…", #selector(openDonate(_:)))] {
      let item = NSMenuItem(title: title, action: sel, keyEquivalent: "")
      item.target = self
      m.addItem(item)
    }
    return m
  }

  @objc func toggleLanguage(_ sender: Any?) {
    guard ensureSession() else { return }
    confirmBeforeModeSwitch()
    _ = engine.key(session, 0x20, RimeKeys.control)
    if let client = self.client() { update(client) }
  }

  @objc func openHelp(_ sender: Any?) { NSApp.activate(ignoringOtherApps: true); AppInfo.showHelp() }
  @objc func openAbout(_ sender: Any?) { NSApp.activate(ignoringOtherApps: true); AppInfo.showAbout() }
  @objc func openDonate(_ sender: Any?) { AppInfo.openDonate() }

  @objc func openSettings(_ sender: Any?) {
    (NSApp.delegate as? AppDelegate)?.showSettings()
  }

  deinit {
    if session != 0 { engine.destroy(session) }
  }
}
