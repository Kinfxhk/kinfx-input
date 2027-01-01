import Cocoa
import InputMethodKit
import Carbon

@objc(KINFXInputController)
final class KINFXInputController: IMKInputController {
  private var session: UInt = 0
  private var lastMods: RimeKeys.Mods = []
  /// What the preedit showed last. Used only when the engine has already lost the
  /// composition by the time focus leaves (macOS can clear the marked text first),
  /// so an unfinished English run is not silently dropped on blur.
  private var pendingLetters: String = ""
  private var hasMarked = false
  private var lastMarkedText: String = ""
  private var lastMarkedCursor: Int = 0
  private var lastValidCaret: NSRect?
  private var chord = ModifierChord()
  private var leftShift = LeftShiftTracker()
  private weak var candidateClient: AnyObject?
  private var activeBundleID: String?
  private var menuGeneration: UInt64 = 0

  private var engine: Engine { AppDelegate.engine }

  // Per-app mode memory: terminals, launchers, and password managers default to
  // English on first visit; any manual mode toggle is remembered per bundle ID.
  private static let defaultEnglishApps: Set<String> = [
    "com.apple.Terminal",
    "com.googlecode.iterm2",
    "com.mitchellh.ghostty",
    "dev.warp.Warp-Stable",
    "net.kovidgoyal.kitty",
    "org.alacritty",
    "com.github.wez.wezterm",
    "com.apple.Spotlight",
    "com.raycast.macos",
    "com.runningwithcrayons.Alfred",
    "com.1password.1password",
    "com.agilebits.onepassword7",
    "com.apple.Passwords",
    "com.apple.keychainaccess",
  ]
  private static var appAsciiPreference: [String: Bool] = [:]

  private static let optionWordEditKeys: Set<UInt16> = [
    51, 117, 123, 124, 125, 126, 115, 119,
  ]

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

  private func hasActiveInteraction() -> Bool {
    if hasMarked || !pendingLetters.isEmpty || AppDelegate.panel.owns(ObjectIdentifier(self)) {
      return true
    }
    guard session != 0, engine.alive(session) else { return false }
    if engine.hasPending(session) { return true }
    if !engine.property(session, "kinfx_mode_hold").isEmpty { return true }
    if !engine.property(session, "kinfx_assoc_code").isEmpty { return true }
    return false
  }

  private func abortComposition(_ client: IMKTextInput) {
    menuGeneration &+= 1
    candidateClient = nil
    cancelLeftShift()
    chord.reset()
    pendingLetters = ""
    if session != 0 {
      engine.abort(session)
    }
    if hasMarked {
      setMarked(client, "", cursor: 0)
    }
    AppDelegate.panel.hide(owner: ObjectIdentifier(self))
  }

  @objc(handleEvent:client:)
  override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
    Trace.log("handle type=\(event?.type.rawValue ?? 0) key=\(event?.keyCode ?? 0) chars=\((event?.type == .keyDown || event?.type == .keyUp) ? (event?.characters ?? "") : "") flags=\(String(event?.modifierFlags.rawValue ?? 0, radix: 16))")
    guard let event = event, let client = sender as? IMKTextInput else { return false }
    let mods = Self.mods(event.modifierFlags)
    switch event.type {
    case .flagsChanged:
      guard ensureSession() else { return false }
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
      let prevAscii = engine.option(session, "ascii_mode")
      let prevFull = engine.globalFullShape
      if let handled = applyFlags(event.keyCode, down: now, mods: mods, timestamp: event.timestamp) {
        update(client)
        notifyModeChangeIfNeeded(client: client, prevAscii: prevAscii, prevFull: prevFull)
        Trace.log("  -> sent rime handled=\(handled)")
        return handled
      }
      return false
    case .keyDown:
      chord.noteKey()
      // Self-heal if RDP/VM/Universal Control dropped a Shift release flagsChanged.
      if session != 0, engine.alive(session), leftShift.healIfShiftReleased(mods: mods) {
        let release = ShiftEnglish.leftShift(down: false)
        _ = engine.key(session, release.0, release.1)
      }
      // characters and charactersIgnoringModifiers are different under Control/Option/Command.
      // Passing the same string twice made Ctrl+V look like a literal.
      return keyDown(event.keyCode, event.characters ?? "", event.charactersIgnoringModifiers ?? "", mods, sender)
    default:
      return false
    }
  }

  /// nil: this flagsChanged was not sent to the engine (bare Shift press is only armed).
  private func applyFlags(_ keyCode: UInt16, down: Bool, mods: RimeKeys.Mods, timestamp: TimeInterval) -> Bool? {
    let chordHit = chord.noteModifier(keyCode: keyCode, down: down, mods: mods)
    let bare = Self.bare(mods) && Self.bare(lastMods)
    let step = leftShift.flags(keyCode: keyCode, down: down, bare: bare, chordCompleted: chordHit, timestamp: timestamp)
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
    guard let client = sender as? IMKTextInput else { return false }

    // Command shortcuts belong to macOS / the host app, never to Rime:
    // - Idle: zero-overhead immediate passthrough.
    // - Cmd+Enter while composing: confirm/blur first so chat/mail sends complete text.
    // - Cmd+C/X/V/A/Z/W/S/F/Backspace/etc. while composing: cleanly abort without
    //   dumping unconfirmed delayed top-outs (e.g. "hel" + Cmd+C must NEVER type "反").
    if mods.contains(.command) {
      _ = leftShift.consumeKey(plain: false)
      if hasActiveInteraction() {
        if keyCode == 36 || keyCode == 76 {
          blur(client)
        } else {
          abortComposition(client)
        }
      }
      return false
    }

    // Option word-editing shortcuts (Opt+Backspace, Opt+Delete, Opt+Arrows) while
    // composing: cleanly cancel so the app never deletes behind a ghost preedit.
    if mods.contains(.option), !mods.contains(.control), Self.optionWordEditKeys.contains(keyCode) {
      _ = leftShift.consumeKey(plain: false)
      if hasActiveInteraction() {
        abortComposition(client)
      }
      return false
    }

    // Full-size keyboard Numpad arithmetic/decimal operators pass straight through
    // as crisp half-width ASCII when idle.
    if RimeKeys.numpadOperators.contains(keyCode), !hasActiveInteraction() {
      _ = leftShift.consumeKey(plain: false)
      return false
    }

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
    guard ensureSession(),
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
    let prevAscii = engine.option(session, "ascii_mode")
    let prevFull = engine.globalFullShape
    // Shifted keys, including uppercase letters, go to the engine. A bare Left
    // Shift tap is flagsChanged (ShiftEnglish.leftShift), not a keyDown intercept.
    Trace.log("  key k=\(String(k, radix: 16)) m=\(String(m, radix: 16))")
    let handled = engine.key(session, k, m)
    update(client)
    notifyModeChangeIfNeeded(client: client, prevAscii: prevAscii, prevFull: prevFull)
    Trace.log("  -> sent rime handled=\(handled)")
    return handled
  }

  private func notifyModeChangeIfNeeded(client: IMKTextInput, prevAscii: Bool, prevFull: Int32) {
    guard session != 0, engine.alive(session) else { return }
    let nowAscii = engine.option(session, "ascii_mode")
    let nowFull = engine.globalFullShape
    if nowAscii != prevAscii {
      if let bid = activeBundleID ?? Self.bundleID(of: client) {
        Self.appAsciiPreference[bid] = nowAscii
      }
      ModeBadgeHUD.shared.show(nowAscii ? "英" : "中", near: resolveCaret(for: client))
    } else if nowFull != prevFull {
      ModeBadgeHUD.shared.show(nowFull == 1 ? "全形標點" : "半形標點", near: resolveCaret(for: client))
    }
  }

  private func cancelLeftShift() {
    if leftShift.cancel() {
      let release = ShiftEnglish.leftShift(down: false)
      _ = engine.key(session, release.0, release.1)
    }
  }

  private func setMarked(_ client: IMKTextInput, _ text: String, cursor: Int) {
    let utf16Len = text.utf16.count
    let clampedCursor = utf16Len == 0 ? 0 : min(max(cursor, 0), utf16Len)
    if text == lastMarkedText && clampedCursor == lastMarkedCursor && hasMarked == (utf16Len > 0) {
      return
    }
    if utf16Len == 0 {
      client.setMarkedText("", selectionRange: NSRange(location: 0, length: 0),
                           replacementRange: NSRange(location: NSNotFound, length: 0))
    } else {
      // Use kTSMHiliteNoHilite with the exact UTF-16 range so clients receive a
      // valid NSMarkedClauseSegment without a forced underline attribute. Browsers
      // on dark-mode sites (e.g. X.com) can paint composition underlines across
      // the bottom of Latin glyphs when NSUnderlineStyle/NSUnderlineColor are set,
      // while passing the exact fullRange keeps the composition caret cleanly at
      // the end of the marked text.
      let fullRange = NSRange(location: 0, length: utf16Len)
      let attrs = mark(forStyle: kTSMHiliteNoHilite, at: fullRange) as? [NSAttributedString.Key: Any] ?? [:]
      let pre = NSAttributedString(string: text, attributes: attrs)
      client.setMarkedText(pre, selectionRange: NSRange(location: clampedCursor, length: 0),
                           replacementRange: NSRange(location: NSNotFound, length: 0))
    }
    hasMarked = utf16Len > 0
    lastMarkedText = text
    lastMarkedCursor = clampedCursor
  }

  /// Minimum vertical exclusion height for the active text line so above-line
  /// candidate panels never cover text when a client reports a 0pt or tiny
  /// (e.g. 1–12pt) caret/baseline rectangle.
  static let minimumCaretLineHeight: CGFloat = 24

  private static func isUsableRawCaret(_ r: NSRect) -> Bool {
    guard r.origin.x.isFinite && r.origin.y.isFinite &&
          r.size.width.isFinite && r.size.height.isFinite &&
          r.size.width >= 0 && r.size.height >= 0 else { return false }
    return r.size.height > 0 || r.origin != .zero
  }

  private static func fontLineHeight(from attrs: [AnyHashable: Any]?) -> CGFloat? {
    guard let attrs else { return nil }
    let font = (attrs[NSAttributedString.Key.font] as? NSFont) ?? (attrs["NSFont"] as? NSFont)
    guard let font else { return nil }
    let h = ceil(font.ascender - font.descender + font.leading)
    return (h.isFinite && h > 0) ? min(h, 120) : nil
  }

  static func normalizeCaretRect(_ rect: NSRect, fontLineHeight: CGFloat? = nil, screens: [NSRect]) -> NSRect {
    guard rect.origin.x.isFinite && rect.origin.y.isFinite &&
          rect.size.width.isFinite && rect.size.height.isFinite &&
          rect.size.width >= 0 && rect.size.height >= 0 else { return rect }
    let fontFloor: CGFloat = {
      guard let h = fontLineHeight, h.isFinite, h > 0 else { return 0 }
      return min(ceil(h), 120)
    }()
    let minHeight = max(minimumCaretLineHeight, fontFloor)
    // Some custom/Terminal/Electron/Qt/Web clients return a valid on-screen
    // point with height 0, or a tiny 1–12pt baseline/underline rect. Expand
    // upward while preserving minY so below-line placement stays exact and
    // above-line placement always clears the entire text line.
    if rect.size.height == 0 {
      guard rect.origin != .zero else { return rect }
      let normalized = NSRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: minHeight)
      if screens.contains(where: { $0.intersects(normalized.insetBy(dx: -2, dy: -2)) }) {
        return normalized
      }
      return rect
    }
    if rect.size.height < minHeight {
      return NSRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: minHeight)
    }
    return rect
  }

  /// Resolves a usable caret rectangle even when preedit is empty (association
  /// menu) or when a client transiently returns a zero-/tiny-height or wrapped rect.
  func resolveCaret(for client: IMKTextInput) -> NSRect {
    var rect = NSRect.zero
    var attrs: [AnyHashable: Any]?
    if hasMarked {
      attrs = client.attributes(forCharacterIndex: 0, lineHeightRectangle: &rect)
      let utf16Len = lastMarkedText.utf16.count
      if utf16Len > 1 {
        let cursorEnd = lastMarkedCursor > 0 ? min(lastMarkedCursor, utf16Len) - 1 : utf16Len - 1
        if cursorEnd > 0 {
          var endRect = NSRect.zero
          let endAttrs = client.attributes(forCharacterIndex: cursorEnd, lineHeightRectangle: &endRect)
          if Self.isUsableRawCaret(endRect) {
            if !Self.isUsableRawCaret(rect) {
              rect = endRect
              attrs = endAttrs
            } else if abs(endRect.minY - rect.minY) > 8 {
              // Marked text wrapped to another line: anchor on the active cursor's line
              // so a below-caret panel never covers the wrapped line being typed.
              rect = endRect
              attrs = endAttrs
            } else {
              // Same line: keep stable start X, union vertical span (recovering full height
              // if char 0 returned a collapsed 1pt rect while endRect returned line height),
              // and span horizontal width so side-placement fallback clears the whole preedit.
              let minY = min(rect.minY, endRect.minY)
              let maxY = max(rect.maxY, endRect.maxY)
              let spanW: CGFloat = (endRect.minX >= rect.minX && endRect.maxX - rect.minX <= 600)
                ? max(rect.width, endRect.maxX - rect.minX)
                : max(0, rect.width)
              rect = NSRect(x: rect.minX, y: minY, width: spanW, height: max(0, maxY - minY))
              if Self.fontLineHeight(from: attrs) == nil { attrs = endAttrs }
            }
          }
        }
      }
    } else {
      // Per IMKTextInput contract, when there is no inline session index 0
      // queries the current selection. Fall back to selectedRange().location
      // only for clients that return .zero for index 0.
      attrs = client.attributes(forCharacterIndex: 0, lineHeightRectangle: &rect)
      if !Self.isUsableRawCaret(rect) {
        let sel = client.selectedRange()
        if sel.location != NSNotFound && sel.location > 0 {
          var selRect = NSRect.zero
          let selAttrs = client.attributes(forCharacterIndex: sel.location, lineHeightRectangle: &selRect)
          if Self.isUsableRawCaret(selRect) {
            rect = selRect
            attrs = selAttrs
          }
        }
      }
    }
    let rawRect = rect
    let screens = NSScreen.screens.map(\.visibleFrame)
    rect = Self.normalizeCaretRect(rect, fontLineHeight: Self.fontLineHeight(from: attrs), screens: screens)
    Trace.log("  caret raw=\(rawRect) resolved=\(rect)")
    if rect.size.height > 0 && rect.origin.x.isFinite && rect.origin.y.isFinite {
      lastValidCaret = rect
      return rect
    }
    if let fallback = lastValidCaret {
      return fallback
    }
    return rect
  }

  private func pickCandidate(_ index: Int, generation: UInt64) {
    guard generation == menuGeneration,
          AppDelegate.panel.owns(ObjectIdentifier(self)),
          session != 0, engine.alive(session) else { return }
    cancelLeftShift()
    guard let client = (candidateClient as? IMKTextInput) ?? self.client(),
          engine.selectCandidate(session, index) else { return }
    update(client)
  }

  private func pageCandidates(_ down: Bool, generation: UInt64) {
    guard generation == menuGeneration,
          AppDelegate.panel.owns(ObjectIdentifier(self)),
          session != 0, engine.alive(session) else { return }
    cancelLeftShift()
    guard let client = (candidateClient as? IMKTextInput) ?? self.client() else { return }
    // XK_Page_Up / XK_Page_Down. Same keys the keyboard pager already sends.
    _ = engine.key(session, down ? 0xff56 : 0xff55, 0)
    update(client)
  }

  private static func isShadowTokenChar(_ ch: Character) -> Bool {
    guard ch.isASCII else { return false }
    if ch.isLetter || ch.isNumber { return true }
    return ch == "." || ch == "_" || ch == "-" || ch == "'"
  }

  // Push commit text, preedit and candidates to the client after every key.
  private func update(_ client: IMKTextInput) {
    menuGeneration &+= 1
    let gen = menuGeneration
    if let text = engine.takeCommit(session) {
      Trace.log("  commit [\(text)]")
      client.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
      // insertText replaces any active marked range on IMK clients.
      hasMarked = false
      lastMarkedText = ""
      lastMarkedCursor = 0
    }
    let view = engine.view(session)
    let token = view.preedit.trimmingCharacters(in: .whitespaces)
    pendingLetters = (1...64).contains(token.count) && token.allSatisfy(Self.isShadowTokenChar) ? token : ""
    if !view.candidates.isEmpty { Trace.log("  view page=\(view.pageSize) n=\(view.candidates.count) layout=\(engine.settings["candidate_layout"] ?? "vertical")") }
    if !view.preedit.isEmpty || hasMarked {
      setMarked(client, view.preedit, cursor: view.preedit.isEmpty ? 0 : view.cursorUTF16)
    }
    if view.candidates.isEmpty {
      candidateClient = nil
      AppDelegate.panel.hide(owner: ObjectIdentifier(self))
    } else {
      candidateClient = client as AnyObject
      let rect = resolveCaret(for: client)
      AppDelegate.panel.show(view, below: rect, vertical: engine.settings["candidate_layout"] != "horizontal",
                             owner: ObjectIdentifier(self), refreshCaret: { [weak self] in
        guard let self = self,
              let client = (self.candidateClient as? IMKTextInput) ?? self.client() else { return nil }
        return self.resolveCaret(for: client)
      }, onSelect: { [weak self] index in
        self?.pickCandidate(index, generation: gen)
      }, onPage: { [weak self] down in
        self?.pageCandidates(down, generation: gen)
      })
    }
  }

  override func commitComposition(_ sender: Any!) {
    guard session != 0, let client = sender as? IMKTextInput else { return }
    blur(client)
  }

  override func mouseDown(onCharacterIndex index: Int, coordinate point: NSPoint,
                          withModifier flags: Int, continueTracking keepTracking: UnsafeMutablePointer<ObjCBool>!,
                          client sender: Any!) -> Bool {
    lastValidCaret = nil
    if let client = sender as? IMKTextInput, hasActiveInteraction() {
      blur(client)
    }
    return false
  }

  override func inputControllerWillClose() {
    candidateClient = nil
    lastValidCaret = nil
    AppDelegate.panel.hide(owner: ObjectIdentifier(self))
    if session != 0 { engine.flush(session) }
    super.inputControllerWillClose()
  }

  private func blur(_ client: IMKTextInput) {
    menuGeneration &+= 1
    candidateClient = nil
    cancelLeftShift()
    chord.reset()
    let committed = engine.blur(session) ?? ""
    // The engine keeps the run normally; if focus loss already cleared it, fall back
    // to the letters the preedit showed so an unfinished English run survives (unless
    // short_blur == commit for 1-2 char codes).
    let allowShadow = engine.settings["short_blur"] != "commit" || pendingLetters.count > 2
    let text = committed.isEmpty ? (allowShadow ? pendingLetters : "") : committed
    Trace.log("  blur commit [\(text)] engine=[\(committed)] shadow=[\(pendingLetters)]")
    pendingLetters = ""
    if !text.isEmpty {
      client.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
      hasMarked = false
      lastMarkedText = ""
      lastMarkedCursor = 0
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

  private static func bundleID(of sender: Any?) -> String? {
    if let client = sender as? IMKTextInput, let bid = client.bundleIdentifier(), !bid.isEmpty {
      return bid
    }
    return nil
  }

  private func applyPerAppAsciiPolicy(for sender: Any?) {
    guard let bid = Self.bundleID(of: sender) else { return }
    activeBundleID = bid
    let wantAscii: Bool?
    if let remembered = Self.appAsciiPreference[bid] {
      wantAscii = remembered
    } else if Self.defaultEnglishApps.contains(bid) {
      wantAscii = true
    } else {
      wantAscii = nil
    }
    if let want = wantAscii, ensureSession() {
      engine.setOption(session, "ascii_mode", want)
    }
  }

  override func activateServer(_ sender: Any!) {
    Trace.log("activateServer \(String(describing: sender))")
    leftShift.reset()
    lastValidCaret = nil
    resyncModifiers()
    super.activateServer(sender)
    engine.reloadIfSettingsChanged()
    applyPerAppAsciiPolicy(for: sender)
  }

  override func deactivateServer(_ sender: Any!) {
    menuGeneration &+= 1
    candidateClient = nil
    lastValidCaret = nil
    if session != 0, let client = sender as? IMKTextInput {
      blur(client)
      engine.flush(session)
    } else {
      _ = leftShift.cancel()
      pendingLetters = ""
      hasMarked = false
      lastMarkedText = ""
      lastMarkedCursor = 0
      if session != 0 {
        // There is no client to receive a commit. Do not carry input across focus.
        engine.abort(session)
        engine.flush(session)
      }
    }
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

    let full = engine.globalFullShape == 1
    let punct = NSMenuItem(title: full ? "標點：全形中文（Shift+空白）" : "標點：半形預設（Shift+空白）",
                           action: #selector(togglePunctWidth(_:)), keyEquivalent: "")
    punct.state = full ? .on : .off
    punct.target = self
    m.addItem(punct)

    m.addItem(.separator())
    let resetItem = NSMenuItem(title: "重設輸入狀態", action: #selector(resetInputState(_:)), keyEquivalent: "")
    resetItem.target = self
    m.addItem(resetItem)
    m.addItem(.separator())
    var infoItems: [(String, Selector)] = [
      ("KINFX Input 設定…", #selector(openSettings(_:))),
      ("說明", #selector(openHelp(_:))),
      ("關於 KINFX Input", #selector(openAbout(_:))),
    ]
    #if !KINFX_STORE
    infoItems.append(("支持…", #selector(openDonate(_:))))
    #endif
    for (title, sel) in infoItems {
      let item = NSMenuItem(title: title, action: sel, keyEquivalent: "")
      item.target = self
      m.addItem(item)
    }
    return m
  }

  @objc func toggleLanguage(_ sender: Any?) {
    guard ensureSession() else { return }
    let prevAscii = engine.option(session, "ascii_mode")
    let prevFull = engine.globalFullShape
    confirmBeforeModeSwitch()
    _ = engine.key(session, 0x20, RimeKeys.control)
    if let client = self.client() {
      update(client)
      notifyModeChangeIfNeeded(client: client, prevAscii: prevAscii, prevFull: prevFull)
    }
  }

  @objc func togglePunctWidth(_ sender: Any?) {
    guard ensureSession() else { return }
    let nextFull = engine.globalFullShape == 0
    if nextFull {
      engine.setOption(session, "ascii_punct", false)
    }
    engine.setGlobalFullShape(nextFull)
    if let client = self.client() {
      ModeBadgeHUD.shared.show(nextFull ? "全形標點" : "半形標點", near: resolveCaret(for: client))
    }
  }

  @objc func resetInputState(_ sender: Any?) {
    leftShift.reset()
    chord.reset()
    lastValidCaret = nil
    if let client = self.client() {
      abortComposition(client)
    } else {
      if session != 0 { engine.abort(session) }
      AppDelegate.panel.hide(owner: ObjectIdentifier(self))
    }
    ModeBadgeHUD.shared.show("已重設", near: .zero)
  }

  @objc func openHelp(_ sender: Any?) { NSApp.activate(ignoringOtherApps: true); AppInfo.showHelp() }
  @objc func openAbout(_ sender: Any?) { NSApp.activate(ignoringOtherApps: true); AppInfo.showAbout() }
  #if !KINFX_STORE
  @objc func openDonate(_ sender: Any?) { AppInfo.openDonate() }
  #endif

  @objc func openSettings(_ sender: Any?) {
    (NSApp.delegate as? AppDelegate)?.showSettings()
  }

  deinit {
    if session != 0 { engine.destroy(session) }
  }
}

/// Ultra-lightweight, non-activating, click-through vibrancy HUD badge near the
/// caret showing instant feedback on 中/英 and 半形/全形 toggles. Auto-hides in
/// 0.65s with zero standby CPU and stays disabled in headless test processes.
private final class ModeBadgeHUD {
  static let shared = ModeBadgeHUD()
  private var panel: NSPanel?
  private var label: NSTextField?
  private var hideWork: DispatchWorkItem?

  func show(_ text: String, near caret: NSRect) {
    // Headless unit tests set .prohibited; never create extra NSWindows there.
    guard NSApp.activationPolicy() != .prohibited else { return }
    let screen = screenFor(caret) ?? NSScreen.main?.visibleFrame
    guard let visible = screen else { return }

    let win = ensureWindow()
    guard let lbl = label else { return }
    lbl.stringValue = text
    let textSize = lbl.fittingSize
    let size = NSSize(width: ceil(textSize.width) + 20, height: ceil(textSize.height) + 10)
    lbl.frame = NSRect(x: 10, y: 5, width: ceil(textSize.width), height: ceil(textSize.height))
    win.contentView?.frame = NSRect(origin: .zero, size: size)

    let origin: NSPoint
    if caret.size.height > 0 && caret.origin.x.isFinite && caret.origin.y.isFinite {
      let x = min(max(caret.minX, visible.minX + 8), visible.maxX - size.width - 8)
      let belowY = caret.minY - 6 - size.height
      let aboveY = caret.maxY + 6
      let y = belowY >= visible.minY + 4 ? belowY : min(aboveY, visible.maxY - size.height - 4)
      origin = NSPoint(x: x, y: y)
    } else {
      origin = NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 80)
    }

    hideWork?.cancel()
    win.setFrame(NSRect(origin: origin, size: size), display: true)
    win.alphaValue = 1
    win.orderFront(nil)

    let work = DispatchWorkItem { [weak self] in
      guard let self = self, let w = self.panel else { return }
      NSAnimationContext.runAnimationGroup({ ctx in
        ctx.duration = 0.18
        w.animator().alphaValue = 0
      }, completionHandler: {
        if w.alphaValue <= 0.01 { w.orderOut(nil) }
      })
    }
    hideWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: work)
  }

  private func screenFor(_ caret: NSRect) -> NSRect? {
    guard caret.size.height > 0, caret.origin.x.isFinite, caret.origin.y.isFinite else { return nil }
    return NSScreen.screens.map(\.visibleFrame).first { $0.intersects(caret.insetBy(dx: -2, dy: -2)) }
  }

  private func ensureWindow() -> NSPanel {
    if let existing = panel { return existing }
    let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 64, height: 28),
                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    w.level = .popUpMenu
    w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
    w.ignoresMouseEvents = true
    w.hidesOnDeactivate = false
    w.hasShadow = true
    w.isOpaque = false
    w.backgroundColor = .clear

    let effect = NSVisualEffectView(frame: w.contentView?.bounds ?? .zero)
    effect.material = .hudWindow
    effect.blendingMode = .behindWindow
    effect.state = .active
    effect.wantsLayer = true
    effect.layer?.cornerRadius = 8
    effect.layer?.masksToBounds = true
    effect.layer?.borderWidth = 0.5
    effect.layer?.borderColor = NSColor.separatorColor.cgColor

    let lbl = NSTextField(labelWithString: "")
    lbl.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
    lbl.textColor = .labelColor
    lbl.alignment = .center
    effect.addSubview(lbl)
    w.contentView = effect

    self.panel = w
    self.label = lbl
    return w
  }
}
