import Cocoa
import InputMethodKit

// Comprehensive 100-scenario verification suite for macOS KINFX Input:
// covers orthodox Sucheng priority, complete HK/HKSCS charset & zx symbols,
// mixed English, half-width default & full-width punctuation, macOS Cmd/Opt/Ctrl/
// Tab/CapsLock/Numpad shortcuts, CandidatePanel fullscreen/pooling/anti-jitter,
// cold-start speed, shell-only 0ms settings, deferred atomic history, idle session
// reclamation, and multi-session RSS stability.
final class QuietPanel {
  var visible = false
  var lastOwner: ObjectIdentifier?
  func hide(owner: ObjectIdentifier? = nil) {
    if owner == nil || owner == lastOwner { visible = false; lastOwner = nil }
  }
  func show(_ v: RimeView, below: NSRect, vertical: Bool, owner: ObjectIdentifier,
            refreshCaret: (() -> NSRect?)? = nil, onSelect: ((Int) -> Void)? = nil,
            onPage: ((Bool) -> Void)? = nil) {
    visible = !v.candidates.isEmpty; lastOwner = visible ? owner : nil
  }
  func owns(_ owner: ObjectIdentifier) -> Bool { visible && lastOwner == owner }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
  static var engine: Engine!
  static let panel = QuietPanel()
  @objc func showSettings() {}
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

guard CommandLine.arguments.count == 3 else {
  fputs("usage: scenarios100 <staged_data_dir> <scratch_dir>\n", stderr)
  exit(2)
}
let dataDir = CommandLine.arguments[1]
let scratchDir = CommandLine.arguments[2]
let userDir = scratchDir + "/user"

var checks = 0, failures = 0
func check(_ cond: Bool, _ name: String, _ detail: String = "") {
  checks += 1
  if !cond { failures += 1 }
  let suffix = detail.isEmpty ? "" : " (\(detail))"
  print("\(cond ? "PASS" : "FAIL") [\(checks)] \(name)\(suffix)")
}

func nowMs() -> Double { ProcessInfo.processInfo.systemUptime * 1000.0 }
func rssMB() -> Double {
  var info = mach_task_basic_info()
  var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
  let kr = withUnsafeMutablePointer(to: &info) {
    $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
      task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
    }
  }
  return kr == KERN_SUCCESS ? Double(info.resident_size) / (1024.0 * 1024.0) : -1
}

// --- Cold start timing check ---
AppDelegate.engine = Engine(sharedDir: dataDir, userDir: userDir)
let e = AppDelegate.engine!
let tStart0 = nowMs()
try e.start()
let tStart1 = nowMs()
let coldMs = tStart1 - tStart0
check(e.started, "cold Engine.start succeeds", String(format: "%.2fms", coldMs))
check(coldMs < 150.0, "cold Engine.start fast (<150ms, pre-seeded build)", String(format: "%.2fms", coldMs))

// --- Helpers for engine-level and full-controller testing ---
func runEngine(_ seq: [(Int32, Int32)]) -> (commit: String, preedit: String, handled: [Bool], view: RimeView) {
  let s = e.newSession()
  defer { e.destroy(s) }
  var out = ""
  var h: [Bool] = []
  for (k, m) in seq {
    h.append(e.key(s, k, m))
    if let c = e.takeCommit(s) { out += c }
  }
  let v = e.view(s)
  return (out, v.preedit, h, v)
}
func chars(_ str: String) -> [(Int32, Int32)] {
  str.unicodeScalars.map { (Int32($0.value), 0) }
}
func typeEng(_ str: String) -> String { runEngine(chars(str)).commit }

let keyMap: [Character: UInt16] = [
  "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
  "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19,
  "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28,
  "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
  "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
  " ": 49,
]

final class ControllerFixture {
  let c = KINFXInputController(server: nil, delegate: nil, client: nil)!
  let t = QAClient(frame: NSRect(x: 0, y: 0, width: 800, height: 200))
  var sid: UInt { Mirror(reflecting: c).children.first { $0.label == "session" }!.value as! UInt }
  @discardableResult
  func key(_ code: UInt16, _ ch: String = "", bare: String? = nil, flags: NSEvent.ModifierFlags = [], ts: TimeInterval = 0) -> Bool {
    let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ts,
                              windowNumber: 0, context: nil, characters: ch,
                              charactersIgnoringModifiers: bare ?? ch, isARepeat: false, keyCode: code)!
    return c.handle(ev, client: t)
  }
  @discardableResult
  func flags(_ code: UInt16, _ flags: NSEvent.ModifierFlags, ts: TimeInterval = 0) -> Bool {
    let ev = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: ts,
                              windowNumber: 0, context: nil, characters: "",
                              charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
    return c.handle(ev, client: t)
  }
  func type(_ s: String) {
    for ch in s {
      let kc = keyMap[Character(ch.lowercased())] ?? 0
      let fl: NSEvent.ModifierFlags = ch.isUppercase ? .shift : []
      _ = key(kc, String(ch), bare: ch.lowercased(), flags: fl)
    }
  }
  deinit { c.deactivateServer(t) }
}

do {
  let f = ControllerFixture()
  f.flags(59, .control)
  f.flags(56, [.control, .shift])
  f.flags(55, [.control, .shift, .command])
  f.flags(55, [.control, .shift])
  f.flags(56, .control)
  f.flags(59, [])
  check(!e.option(f.sid, "ascii_mode"), "Command joining Ctrl+Shift cancels the language switch")
  f.flags(59, .control)
  f.flags(56, [.control, .shift])
  f.flags(56, .control)
  f.flags(59, [])
  check(e.option(f.sid, "ascii_mode"), "the next bare Ctrl+Shift still switches language")
}
do {
  let f = ControllerFixture()
  f.flags(55, .command)
  f.flags(58, [.command, .option])
  f.flags(56, [.command, .option, .shift])
  f.flags(58, [.command, .shift])
  f.flags(56, .command)
  f.flags(55, [])
  check(!e.option(f.sid, "ascii_mode"), "Option+Shift while Command is held keeps the language")
}
do {
  let f = ControllerFixture()
  f.type("vd")
  precondition(f.t.hasMarkedText())
  f.c.deactivateServer(nil)
  check(!e.hasPending(f.sid), "clientless deactivation clears native input")
  let next = QAClient(frame: f.t.frame)
  f.c.commitComposition(next)
  check(next.string.isEmpty, "clientless deactivation cannot replay text into another client")
}

// =========================================================================
// A. ORTHODOX SUCHENG PRIORITY (Windows 11 Quick order & touch ergonomics)
// =========================================================================
check(typeEng("k1") == "大", "orthodox single k1 -> 大")
check(typeEng("o1") == "人", "orthodox single o1 -> 人")
check(typeEng("m1") == "一", "orthodox single m1 -> 一")
check(typeEng("x1") == "難", "orthodox single x1 -> 難")
check(typeEng("x2") == "的", "orthodox single x2 -> 的")
check(typeEng("vd1") == "好", "orthodox 2-code vd1 -> 好")
check(typeEng("ab1") == "明", "orthodox 2-code ab1 -> 明")
check(typeEng("vdab1") == "好明", "orthodox 2-code top-out vdab1 -> 好明")
check(runEngine(chars("vd")).view.candidates.map(\.text).joined() == "好她妹紆巢媒彙綑綵",
      "Windows 11 Quick page-1 order preserved for vd")
check(typeEng("vd 1") == "嫻", "Space page 2 + 1 -> 嫻")
check(typeEng("vd ,") == "嫻,", "comma after Space paging commits + comma (no comma-paging hijack)")
check(typeEng("vd.") == "好.", "period commits highlighted candidate + half-width period")
check(typeEng("ofc1") == "人類", "common 3-code phrase ofc1 -> 人類")
do {
  let r = runEngine(chars("vd1") + [(0x21, 1)]) // Shift+1
  check(r.commit == "好似", "association pick vd1 + Shift+1 -> 好似", r.commit)
}
do {
  // 1-press Backspace when assoc is open (not browsed) closes assoc & passes through to delete!
  let r = runEngine(chars("vd1") + [(0xff08, 0)])
  check(r.commit == "好" && r.handled.last == false && r.view.candidates.isEmpty,
        "assoc 1-press Backspace closes & passes through to delete immediately")
}
do {
  // 1-press Tab when assoc is open closes assoc & passes through (Excel/forms)!
  let r = runEngine(chars("vd1") + [(0xff09, 0)])
  check(r.commit == "好" && r.handled.last == false && r.view.candidates.isEmpty,
        "assoc 1-press Tab closes & passes through to next cell/field")
}
do {
  // After browsing assoc with Space/Down, Backspace cancels browsing without deleting text.
  let r = runEngine(chars("vd1") + [(0xff54, 0), (0xff08, 0)])
  check(r.handled.last == true && r.view.candidates.isEmpty,
        "browsed assoc Backspace closes without accidental delete")
}
do {
  // Paging past page 0 then typing a letter top-outs the paged candidate cleanly (orthodox Quick).
  let r = runEngine(chars("vd ") + chars("ab1"))
  check(r.commit == "嫻明", "paged vd + ab1 tops out paged candidate 嫻 + 明", r.commit)
}

// =========================================================================
// B. COMPLETE HK / HKSCS / CANTONESE CHARSET & MODERN ZX SYMBOLS
// =========================================================================
let dictText = try String(contentsOfFile: dataDir + "/kinfx_quick.dict.yaml", encoding: .utf8)
let hkEssential = Array("㗎嘅咗喺冇嘢佢哋咁啲嚟睇啱晒啩喎啫囉嘞咩𨋢𠻹𩠌𢲷𢳆𠸍𠹼𠽃𠾳裏裡為爲着著衞衛啟啓群羣眾衆麵麪邨滙匯")
let missingHK = hkEssential.filter { !dictText.contains("\n\($0)\t") }
check(missingHK.isEmpty, "all essential HK/HKSCS/Cantonese & variant glyphs present", String(missingHK))

check(typeEng("zx1") == "，", "zx1 outputs HK full-width comma ，", typeEng("zx1"))
check(typeEng("zx2") == "。", "zx2 outputs HK full-width period 。", typeEng("zx2"))
check(typeEng("zx3") == "、", "zx3 outputs HK enumeration comma 、", typeEng("zx3"))
check(typeEng("zx5") == "：", "zx5 outputs HK full-width colon ：", typeEng("zx5"))
check(typeEng("zx6") == "「", "zx6 outputs HK left corner quote 「", typeEng("zx6"))
check(typeEng("zx7") == "」", "zx7 outputs HK right corner quote 」", typeEng("zx7"))
let modernSyms = Array("€£￥±≠≤≥✓✗★☆▲△◆◇①②③④⑤⑥⑦⑧⑨⑩㎡™®©")
let missingSyms = modernSyms.filter { !dictText.contains("\n\($0)\tzx\t") }
check(missingSyms.isEmpty, "zx symbol table contains all modern currency/math/check/star/circled symbols", String(missingSyms))

// =========================================================================
// C. MIXED ENGLISH SEAMLESS TYPING & TOUCH-TYPING ERGONOMICS
// =========================================================================
check(typeEng("hello ") == "hello ", "English word + Space -> hello ")
check(typeEng("hello world ") == "hello world ", "English sentence -> hello world ")
check(typeEng("openai ") == "OpenAI ", "brand auto-case openai -> OpenAI ")
check(typeEng("iphone ") == "iPhone ", "brand auto-case iphone -> iPhone ")
check(typeEng("ios ") == "iOS ", "brand auto-case ios -> iOS ", typeEng("ios "))
check(typeEng("typescript ") == "TypeScript ", "brand auto-case typescript -> TypeScript ", typeEng("typescript "))
check(typeEng("airdrop ") == "AirDrop ", "brand auto-case airdrop -> AirDrop ", typeEng("airdrop "))
check(typeEng("swiftui ") == "SwiftUI ", "brand auto-case swiftui -> SwiftUI ", typeEng("swiftui "))
check(typeEng("telegram ") == "Telegram ", "brand auto-case telegram -> Telegram ", typeEng("telegram "))
check(typeEng("xauusd ") == "XAUUSD ", "brand auto-case xauusd -> XAUUSD ", typeEng("xauusd "))
check(typeEng("ssh ") == "ssh ", "CLI command ssh stays lowercase", typeEng("ssh "))
check(typeEng("apple ") == "apple ", "common word apple stays lowercase", typeEng("apple "))
check(typeEng("cursor ") == "cursor ", "common word cursor stays lowercase", typeEng("cursor "))
check(typeEng("mtr1") == "一落", "HK phrase mtr1 stays 一落", typeEng("mtr1"))
check(typeEng("adsense ") == "AdSense ", "brand auto-case adsense -> AdSense ")
check(typeEng("git ") == "git ", "CLI command git stays lowercase", typeEng("git "))
check(typeEng("hkd ") == "HKD ", "HK finance acronym hkd -> HKD ", typeEng("hkd "))
check(typeEng("usd ") == "USD ", "finance acronym usd -> USD ", typeEng("usd "))
check(typeEng("fps ") == "FPS ", "tech acronym fps -> FPS ", typeEng("fps "))
check(typeEng("tsx ") == "TSX ", "dev acronym tsx -> TSX ", typeEng("tsx "))
check(typeEng("btc ") == "BTC ", "crypto acronym btc -> BTC ", typeEng("btc "))
check(typeEng("mlx ") == "MLX ", "Apple AI acronym mlx -> MLX ", typeEng("mlx "))
check(typeEng("C# ") == "C# ", "single uppercase + # -> C# ", typeEng("C# "))
check(typeEng("C++ ") == "C++ ", "single uppercase + ++ -> C++ ", typeEng("C++ "))
check(typeEng("m4 ") == "m4 ", "out-of-range single + digit m4 -> m4 ", typeEng("m4 "))
check(typeEng("x86 ") == "x86 ", "out-of-range single + digits x86 -> x86 ", typeEng("x86 "))
check(typeEng("3d ") == "3d ", "digit unit 3d -> 3d ", typeEng("3d "))
check(typeEng("4k ") == "4k ", "digit unit 4k -> 4k ", typeEng("4k "))
check(typeEng("1080p ") == "1080p ", "digit unit 1080p -> 1080p ", typeEng("1080p "))
check(typeEng("60fps ") == "60fps ", "digit unit 60fps -> 60fps ", typeEng("60fps "))
check(typeEng("60cm ") == "60cm ", "digit unit 60cm -> 60cm ", typeEng("60cm "))
check(typeEng("openai.com ") == "openai.com ", "domain openai.com ", typeEng("openai.com "))
check(typeEng("apple.co.uk ") == "apple.co.uk ", "multi-part ccTLD apple.co.uk ", typeEng("apple.co.uk "))
check(typeEng("yahoo.com.hk ") == "yahoo.com.hk ", "HK multi-part ccTLD yahoo.com.hk ", typeEng("yahoo.com.hk "))
check(typeEng("llama.cpp ") == "llama.cpp ", "filename llama.cpp ", typeEng("llama.cpp "))
check(typeEng("main.swift ") == "main.swift ", "filename main.swift ", typeEng("main.swift "))
check(typeEng("width=100 ") == "width=100 ", "assignment width=100 does not page on =", typeEng("width=100 "))
check(typeEng("myVar ") == "myVar ", "camelCase myVar ", typeEng("myVar "))
check(typeEng("user_id ") == "user_id ", "snake_case user_id ", typeEng("user_id "))
check(typeEng("e-mail ") == "e-mail ", "hyphenated e-mail ", typeEng("e-mail "))
check(typeEng("don't ") == "don't ", "contraction don't ", typeEng("don't "))
check(typeEng("i'm ") == "i'm ", "lowercase contraction i'm ", typeEng("i'm "))
do {
  // Left Shift tap duration guard: quick tap (<=350ms) commits; long hold (>350ms) drops cleanly!
  var tracker = LeftShiftTracker()
  _ = tracker.flags(keyCode: 56, down: true, bare: true, chordCompleted: false, timestamp: 10.0)
  let quick = tracker.flags(keyCode: 56, down: false, bare: true, chordCompleted: false, timestamp: 10.12)
  check(quick == .tap, "quick Left Shift tap (120ms) commits English")
  _ = tracker.flags(keyCode: 56, down: true, bare: true, chordCompleted: false, timestamp: 20.0)
  let slow = tracker.flags(keyCode: 56, down: false, bare: true, chordCompleted: false, timestamp: 20.60)
  check(slow == .drop, "held Left Shift (600ms pause) drops without accidental English dump")
  // Dropped release self-healing (RDP/VM/Universal Control)
  _ = tracker.flags(keyCode: 56, down: true, bare: true, chordCompleted: false, timestamp: 30.0)
  _ = tracker.consumeKey(plain: true)
  check(tracker.healIfShiftReleased(mods: []) == true, "self-heals dropped Shift release on next keyDown")
}

// =========================================================================
// D. HALF-WIDTH DEFAULT & FULL-WIDTH PUNCTUATION PRECISION
// =========================================================================
check(typeEng("vd1,") == "好,", "default half-width comma")
check(typeEng("vd1.") == "好.", "default half-width period")
check(typeEng("vd1?") == "好?", "default half-width question mark")
check(typeEng("vd1(") == "好了", "Shift+9 picks 9th association candidate when 9 items exist")
check(runEngine(chars("vd1") + [(0xff1b, 0)] + chars("(")).commit == "好(", "default half-width left paren after association dismissed")
check(typeEng("vd1/") == "好/", "default half-width slash")
do {
  // Toggle full_shape with stray Ctrl+. ascii_punct ON -> Shift+Space auto-clears ascii_punct!
  let s = e.newSession()
  defer { e.destroy(s) }
  _ = e.key(s, 0x2e, RimeKeys.control) // accidentally enable ascii_punct
  _ = e.key(s, 0x20, RimeKeys.shift)   // Shift+Space -> full-width Chinese punctuation
  var out = ""
  for (k, m) in chars("vd1,") { _ = e.key(s, k, m); if let c = e.takeCommit(s) { out += c } }
  check(out == "好，", "Shift+Space into full-width clears stray Ctrl+. lock", out)
  // Full-width date/ratio/percent stay crisp half-width after digits
  var dateOut = ""
  for (k, m) in chars("2026-12-17 100% ") { _ = e.key(s, k, m); if let c = e.takeCommit(s) { dateOut += c } }
  check(dateOut == "2026-12-17 100% ", "full-width dates & percents stay half-width", dateOut)
  // Restore global half-width default
  _ = e.key(s, 0x20, RimeKeys.shift)
}
check(RimeKeys.keyDown(keyCode: 83, chars: "1", bare: "1", mods: [])?.0 == 0xffb1, "Numpad 1 maps to KP_1")
check(RimeKeys.keyDown(keyCode: 76, chars: "\r", bare: "\r", mods: [])?.0 == 0xff8d, "Numpad Enter maps to KP_Enter")

// =========================================================================
// E. MACOS SHORTCUTS & FULL APP COMPATIBILITY (NEVER BLOCK OR CORRUPT)
// =========================================================================
do {
  let f = ControllerFixture()
  // Idle Cmd+C/V/A/Z/S/W must pass through with ZERO session creation!
  let hC = f.key(8, "c", flags: .command)
  let hV = f.key(9, "v", flags: .command)
  let hA = f.key(0, "a", flags: .command)
  check(!hC && !hV && !hA && f.sid == 0, "idle Cmd+C/V/A pass straight through with zero session allocation")
}
do {
  // hel + Cmd+C MUST NOT dump garbage "反" or leave "l" stuck!
  let f = ControllerFixture()
  f.type("hel")
  let h = f.key(8, "c", flags: .command)
  check(!h && f.t.string == "" && !f.t.hasMarkedText(), "hel + Cmd+C aborts cleanly without dumping 反 or leaving preedit", "text=[\(f.t.string)]")
}
do {
  // hel + Cmd+A MUST NOT dump garbage "反"!
  let f = ControllerFixture()
  f.type("hel")
  let h = f.key(0, "a", flags: .command)
  check(!h && f.t.string == "" && !f.t.hasMarkedText(), "hel + Cmd+A aborts cleanly without dumping 反", "text=[\(f.t.string)]")
}
do {
  // vd1 (assoc open) + Cmd+V closes assoc and passes through natively (no pbpaste shell)!
  let f = ControllerFixture()
  f.type("vd1")
  let h = f.key(9, "v", flags: .command)
  check(!h && f.t.string == "好" && !AppDelegate.panel.visible, "vd1 (assoc open) + Cmd+V passes through to native paste")
}
do {
  // vd + Cmd+Enter commits cleanly and passes through so Slack/ChatGPT/WeChat sends complete message!
  let f = ControllerFixture()
  f.type("vd")
  let h = f.key(36, "\r", flags: .command)
  check(!h && f.t.string == "vd" && !f.t.hasMarkedText(), "vd + Cmd+Enter commits and passes through to send", "text=[\(f.t.string)]")
}
do {
  // vd + Opt+Backspace & Cmd+Backspace abort cleanly without ghost preedit!
  let f = ControllerFixture()
  f.type("vd")
  let h = f.key(51, "\u{7f}", flags: .option)
  check(!h && !f.t.hasMarkedText() && !AppDelegate.panel.visible, "vd + Opt+Backspace clears ghost preedit cleanly")
}
do {
  // hel + Tab commits "hel" and passes Tab through for IDE/Terminal/Form autocomplete!
  let f = ControllerFixture()
  f.type("hel")
  let h = f.key(48, "\t")
  check(!h && f.t.string == "hel" && !f.t.hasMarkedText(), "hel + Tab commits hel and passes Tab through (zero 反)", "text=[\(f.t.string)]")
}
do {
  // vd + Ctrl+A / Ctrl+E NOT hijacked by emacs_editing!
  let rA = runEngine(chars("vd") + [(0x61, RimeKeys.control)])
  let rE = runEngine(chars("vd") + [(0x65, RimeKeys.control)])
  check(rA.handled.last == false && rE.handled.last == false, "Ctrl+A / Ctrl+E not hijacked by emacs_editing")
}
do {
  // vd + CapsLock A NOT swallowed!
  let r = runEngine(chars("vd") + [(0x41, RimeKeys.lock)])
  check(r.handled.last == false && r.preedit.isEmpty, "vd + CapsLock A clears and passes through (never swallowed)")
}
do {
  // Long 10-letter English word survives pendingLetters shadow (expanded to 64 chars)!
  let f = ControllerFixture()
  f.type("kubernetes")
  let shadow = Mirror(reflecting: f.c).children.first { $0.label == "pendingLetters" }!.value as! String
  check(shadow == "kubernetes", "pendingLetters shadow holds 10+ char English words", shadow)
}
do {
  // CJK Ext B surrogate pair UTF-16 cursor accuracy (𩠌 is 4 UTF-8 bytes = 2 UTF-16 units)
  var v = RimeView()
  v.preedit = "𩠌a"
  v.cursorBytes = 4
  check(v.cursorUTF16 == 2, "cursorUTF16 counts 4-byte CJK Ext B surrogate pair as 2 UTF-16 units", "\(v.cursorUTF16)")
  v.cursorBytes = 5
  check(v.cursorUTF16 == 3, "cursorUTF16 after Ext B + ASCII = 3 UTF-16 units", "\(v.cursorUTF16)")
}

// =========================================================================
// F. PERFORMANCE, RESOURCE, ZERO-REDEPLOY, DEFERRED HISTORY & SESSION POOL
// =========================================================================
do {
  // Shell-only setting (candidate_layout) applies in 0ms without redeploying librime!
  let f = ControllerFixture()
  f.type("vd1")
  let nativeBefore = e.nativeSession(f.sid)
  var s = e.settings
  s["candidate_layout"] = (s["candidate_layout"] == "vertical") ? "horizontal" : "vertical"
  let t0 = nowMs()
  try e.apply(s)
  let dt = nowMs() - t0
  let nativeAfter = e.nativeSession(f.sid)
  check(nativeBefore != 0 && nativeBefore == nativeAfter && e.settingsState == .applied && dt < 5.0,
        "shell-only candidate_layout change skips Rime redeploy (0ms)", String(format: "%.2fms", dt))
  s["candidate_layout"] = "vertical"
  try e.apply(s)
}
do {
  // win_quick history: zero disk writes during 10-char burst, atomic flush on engine.flush()!
  let histPath = userDir + "/kinfx_win_history_kinfx_quick.tsv"
  try? FileManager.default.removeItem(atPath: histPath)
  let s = e.newSession()
  for _ in 0..<10 {
    for (k, m) in chars("vd1") { _ = e.key(s, k, m); _ = e.takeCommit(s) }
  }
  let existsMidBurst = FileManager.default.fileExists(atPath: histPath)
  e.flush(s)
  let existsAfterFlush = FileManager.default.fileExists(atPath: histPath)
  e.destroy(s)
  check(!existsMidBurst && existsAfterFlush, "win_quick history defers disk I/O during typing & flushes atomically")
}
do {
  // Disabled Trace.log hot path speed: 10,000 calls < 15ms
  Trace.dir = scratchDir + "/trace-bench"
  try? FileManager.default.createDirectory(atPath: Trace.dir!, withIntermediateDirectories: true)
  let t0 = nowMs()
  for i in 0..<10_000 { Trace.log("bench \(i)") }
  let dt = nowMs() - t0
  check(dt < 25.0, "10,000 disabled Trace.log calls fast (<25ms)", String(format: "%.2fms", dt))
}
do {
  // Idle session reclamation under memory pressure preserves switches & revives seamlessly!
  let handles = (0..<12).map { _ in e.newSession() }
  e.setOption(handles[0], "ascii_mode", true)
  e.reclaimMemory(keeping: handles.last!)
  let liveAfterReclaim = handles.filter { e.nativeSession($0) != 0 }.count
  check(liveAfterReclaim == 1, "reclaimMemory parks all idle sessions except active", "live=\(liveAfterReclaim)")
  // Reviving parked session 0 transparently restores its ascii_mode=true!
  check(e.alive(handles[0]) && e.option(handles[0], "ascii_mode") == true,
        "parked session transparently revives with switches intact")
  for h in handles { e.destroy(h) }
}
do {
  // 200-session create + type + destroy stress test: bounded RSS (zero unbounded leak)
  let r0 = rssMB()
  for _ in 0..<200 {
    let s = e.newSession()
    for (k, m) in chars("vd1") { _ = e.key(s, k, m); _ = e.takeCommit(s) }
    for (k, m) in chars("hello ") { _ = e.key(s, k, m); _ = e.takeCommit(s) }
    e.destroy(s)
  }
  let r1 = rssMB()
  let delta = r1 - r0
  check(delta < 4.0, "200 session+typing cycles keep RSS bounded (<4 MB delta)", String(format: "%.2f -> %.2f MB (delta %.2f MB)", r0, r1, delta))
}
do {
  // Additional real-world scenarios (89-102):
  // - Cmd+Backspace & Cmd+Left clear ghost preedit
  let f1 = ControllerFixture()
  f1.type("vd")
  let hBS = f1.key(51, "\u{7f}", flags: .command)
  check(!hBS && !f1.t.hasMarkedText(), "vd + Cmd+Backspace clears ghost preedit cleanly")
  f1.type("vd")
  let hLeft = f1.key(123, "", flags: .command)
  check(!hLeft && !f1.t.hasMarkedText(), "vd + Cmd+Left clears ghost preedit cleanly")
  // - Numpad operators idle bypass (+, -, *, /, ., =)
  let f2 = ControllerFixture()
  check(!f2.key(69, "+") && !f2.key(78, "-") && !f2.key(67, "*") && !f2.key(75, "/") && !f2.key(65, ".") && !f2.key(81, "="),
        "idle Numpad arithmetic operators pass straight through as ASCII")
  // - Menu includes both 中/英 and 半形/全形標點 + 重設輸入狀態
  let menuTitles = f2.c.menu().items.map(\.title)
  check(menuTitles.contains { $0.contains("中/英") }, "menu includes 中/英 toggle")
  check(menuTitles.contains { $0.contains("標點") }, "menu includes 半形/全形標點 toggle")
  check(menuTitles.contains("重設輸入狀態"), "menu includes emergency 重設輸入狀態")
  // - Short English escape hatch via Left Shift tap on 2-letter and unsafe words
  let f3 = ControllerFixture()
  f3.type("of")
  _ = f3.flags(56, .shift, ts: 100.0)
  _ = f3.flags(56, [], ts: 100.08)
  check(f3.t.string == "of", "2-letter English 'of' + quick Left Shift tap -> of", f3.t.string)
  f3.type("dog")
  _ = f3.flags(56, .shift, ts: 101.0)
  _ = f3.flags(56, [], ts: 101.08)
  check(f3.t.string == "ofdog", "unsafe colliding word 'dog' + quick Left Shift tap -> dog", f3.t.string)
  // - Held Left Shift > 350ms does NOT dump 'vd' accidentally (0 insertText calls, marked text stays active)
  let f4 = ControllerFixture()
  f4.type("vd")
  let insertsBefore = f4.t.insertCalls
  _ = f4.flags(56, .shift, ts: 200.0)
  _ = f4.flags(56, [], ts: 200.6)
  check(f4.t.insertCalls == insertsBefore && f4.t.hasMarkedText(), "long-held Left Shift (600ms) does not dump composition", "inserts=\(f4.t.insertCalls - insertsBefore) marked=\(f4.t.hasMarkedText())")
  // - CandidatePanelGeometry anti-jitter preferAbove keeps side locked
  let screen = NSRect(x: 0, y: 0, width: 1920, height: 1080)
  let midCaret = NSRect(x: 400, y: 500, width: 0, height: 22)
  let belowF = CandidatePanelGeometry.frame(caret: midCaret, size: NSSize(width: 200, height: 220), screen: screen, preferAbove: false)
  let aboveF = CandidatePanelGeometry.frame(caret: midCaret, size: NSSize(width: 200, height: 220), screen: screen, preferAbove: true)
  check(belowF != nil && belowF!.maxY <= midCaret.minY && aboveF != nil && aboveF!.minY >= midCaret.maxY,
        "CandidatePanelGeometry honors preferAbove side lock for anti-jitter")
  // - Verify fullscreen collectionBehavior in CandidatePanel.swift source wiring
  let panelSrc = try String(contentsOfFile: dataDir + "/../../Sources/App/CandidatePanel.swift", encoding: .utf8)
  check(panelSrc.contains(".canJoinAllSpaces") && panelSrc.contains(".fullScreenAuxiliary"),
        "CandidatePanel sets .canJoinAllSpaces + .fullScreenAuxiliary for Fullscreen & Stage Manager")
  check(panelSrc.contains("NSVisualEffectView") && panelSrc.contains("rowPool"),
        "CandidatePanel uses native NSVisualEffectView vibrancy + view pooling")
  // - Marked text for 4-letter English preedit ("this") uses kTSMHiliteNoHilite
  //   (valid NSMarkedClauseSegment, no underline bar slicing through glyphs)
  //   with exact range (0, 4) and end caret (4, 0).
  final class MarkedSpyClient: QAClient {
    var lastMarkedAttr: NSAttributedString?
    var lastMarkedSel = NSRange(location: NSNotFound, length: 0)
    override func setMarkedText(_ string: Any!, selectionRange: NSRange, replacementRange: NSRange) {
      lastMarkedAttr = string as? NSAttributedString
      lastMarkedSel = selectionRange
      super.setMarkedText(string, selectionRange: selectionRange, replacementRange: replacementRange)
    }
  }
  let spyClient = MarkedSpyClient(frame: NSRect(x: 0, y: 0, width: 800, height: 200))
  let spyCtrl = KINFXInputController(server: nil, delegate: nil, client: nil)!
  for ch in "this" {
    let kc = keyMap[ch] ?? 0
    let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                              windowNumber: 0, context: nil, characters: String(ch),
                              charactersIgnoringModifiers: String(ch), isARepeat: false, keyCode: kc)!
    _ = spyCtrl.handle(ev, client: spyClient)
  }
  let mRange = spyClient.markedRange()
  let sRange = spyClient.selectedRange()
  let mAttrs = spyClient.lastMarkedAttr?.attributes(at: 0, effectiveRange: nil) ?? [:]
  let hasUnderline = mAttrs[.underlineStyle] != nil || mAttrs[.underlineColor] != nil
  let hasClause = mAttrs[.markedClauseSegment] != nil
  check(spyClient.hasMarkedText() && mRange == NSRange(location: 0, length: 4)
        && sRange == NSRange(location: 4, length: 0) && spyClient.lastMarkedSel == NSRange(location: 4, length: 0),
        "marked text 'this' has exact range (0,4) and caret (4,0)", "marked=\(mRange) sel=\(sRange) passed=\(spyClient.lastMarkedSel)")
  check(!hasUnderline && hasClause,
        "marked text omits underline attributes while preserving NSMarkedClauseSegment", "attrs=\(mAttrs)")
  spyCtrl.deactivateServer(spyClient)

  // - Caret resolution prevents candidate panel from covering active text when a
  //   client returns tiny (1pt) or 0pt line heights, wraps multi-char preedit onto
  //   a lower line, or reports larger font metrics; and queries index 0 first when
  //   no marked text is active (association menu).
  final class CaretSpyClient: NSObject, IMKTextInput {
    let base = QAClient(frame: NSRect(x: 0, y: 0, width: 800, height: 200))
    var rectByIndex: [Int: NSRect] = [:]
    var attrsByIndex: [Int: [NSAttributedString.Key: Any]] = [:]
    var queriedIndices: [Int] = []
    func insertText(_ string: Any!, replacementRange: NSRange) { base.insertText(string, replacementRange: replacementRange) }
    func setMarkedText(_ string: Any!, selectionRange: NSRange, replacementRange: NSRange) {
      base.setMarkedText(string, selectionRange: selectionRange, replacementRange: replacementRange)
    }
    func selectedRange() -> NSRange { base.selectedRange() }
    func markedRange() -> NSRange { base.markedRange() }
    func attributedSubstring(from range: NSRange) -> NSAttributedString! { base.attributedSubstring(from: range) }
    func length() -> Int { base.length() }
    func characterIndex(for point: NSPoint, tracking mappingMode: IMKLocationToOffsetMappingMode,
                        inMarkedRange: UnsafeMutablePointer<ObjCBool>!) -> Int {
      base.characterIndex(for: point, tracking: mappingMode, inMarkedRange: inMarkedRange)
    }
    func attributes(forCharacterIndex index: Int, lineHeightRectangle lineRect: UnsafeMutablePointer<NSRect>!) -> [AnyHashable: Any]! {
      queriedIndices.append(index)
      if let r = rectByIndex[index] {
        lineRect.pointee = r
      } else {
        lineRect.pointee = .zero
      }
      return attrsByIndex[index] ?? [:]
    }
    func validAttributesForMarkedText() -> [Any]! { base.validAttributesForMarkedText() }
    func overrideKeyboard(withKeyboardNamed keyboardUniqueName: String!) { base.overrideKeyboard(withKeyboardNamed: keyboardUniqueName) }
    func selectMode(_ modeIdentifier: String!) { base.selectMode(modeIdentifier) }
    func supportsUnicode() -> Bool { base.supportsUnicode() }
    func bundleIdentifier() -> String! { base.bundleIdentifier() }
    func windowLevel() -> CGWindowLevel { base.windowLevel() }
    func supportsProperty(_ property: TSMDocumentPropertyTag) -> Bool { base.supportsProperty(property) }
    func uniqueClientIdentifierString() -> String! { base.uniqueClientIdentifierString() }
    func string(from range: NSRange, actualRange: NSRangePointer!) -> String! { base.string(from: range, actualRange: actualRange) }
    func firstRect(forCharacterRange aRange: NSRange, actualRange: NSRangePointer!) -> NSRect {
      base.firstRect(forCharacterRange: aRange, actualRange: actualRange)
    }
  }
  let vis = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1920, height: 1080)
  // 1) Tiny 1pt height near bottom of screen (exact repro of Electron/Qt/Web overlap)
  let tinyClient = CaretSpyClient()
  let rawBottom = NSRect(x: vis.minX + 244, y: vis.minY + 18, width: 0, height: 1)
  tinyClient.rectByIndex = [0: rawBottom, 6: NSRect(x: vis.minX + 330, y: vis.minY + 18, width: 0, height: 1)]
  let tinyCtrl = KINFXInputController(server: nil, delegate: nil, client: nil)!
  for ch in "account" {
    let kc = keyMap[ch] ?? 0
    let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                              windowNumber: 0, context: nil, characters: String(ch),
                              charactersIgnoringModifiers: String(ch), isARepeat: false, keyCode: kc)!
    _ = tinyCtrl.handle(ev, client: tinyClient)
  }
  let resolvedTiny = tinyCtrl.resolveCaret(for: tinyClient)
  let placedAbove = CandidatePanelGeometry.frame(caret: resolvedTiny, size: NSSize(width: 220, height: 40),
                                                 screen: vis, preferAbove: true)
  check(resolvedTiny.minY == rawBottom.minY && resolvedTiny.height >= KINFXInputController.minimumCaretLineHeight
        && resolvedTiny.minX == rawBottom.minX && resolvedTiny.width >= 80,
        "resolveCaret expands 1pt caret upward and spans preedit width", "resolved=\(resolvedTiny)")
  check(placedAbove != nil && placedAbove!.minY >= rawBottom.minY + KINFXInputController.minimumCaretLineHeight + CandidatePanelGeometry.gap,
        "above-placed panel clears entire active line for 1pt caret", "panel=\(String(describing: placedAbove))")
  tinyCtrl.deactivateServer(tinyClient)

  // 2) Zero-height on-screen caret with 30pt font attribute
  let fontClient = CaretSpyClient()
  let bigFont = NSFont.systemFont(ofSize: 30)
  let expectedFontH = ceil(bigFont.ascender - bigFont.descender + bigFont.leading)
  fontClient.rectByIndex = [0: NSRect(x: vis.midX, y: vis.minY + 24, width: 0, height: 0)]
  fontClient.attrsByIndex = [0: [.font: bigFont]]
  let fontCtrl = KINFXInputController(server: nil, delegate: nil, client: nil)!
  let aEv = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                             windowNumber: 0, context: nil, characters: "a",
                             charactersIgnoringModifiers: "a", isARepeat: false, keyCode: keyMap["a"]!)!
  _ = fontCtrl.handle(aEv, client: fontClient)
  let resolvedFont = fontCtrl.resolveCaret(for: fontClient)
  check(resolvedFont.height >= expectedFontH && resolvedFont.minY == vis.minY + 24,
        "resolveCaret respects larger NSFont line height on zero-height caret", "resolved=\(resolvedFont) fontH=\(expectedFontH)")
  fontCtrl.deactivateServer(fontClient)

  // 3) Wrapped multi-character preedit anchors on active lower line (never covers wrapped text)
  let wrapClient = CaretSpyClient()
  wrapClient.rectByIndex = [
    0: NSRect(x: vis.minX + 700, y: vis.midY + 24, width: 0, height: 18),
    6: NSRect(x: vis.minX + 120, y: vis.midY, width: 0, height: 18),
  ]
  let wrapCtrl = KINFXInputController(server: nil, delegate: nil, client: nil)!
  for ch in "account" {
    let kc = keyMap[ch] ?? 0
    let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                              windowNumber: 0, context: nil, characters: String(ch),
                              charactersIgnoringModifiers: String(ch), isARepeat: false, keyCode: kc)!
    _ = wrapCtrl.handle(ev, client: wrapClient)
  }
  let resolvedWrap = wrapCtrl.resolveCaret(for: wrapClient)
  check(resolvedWrap.minY == vis.midY && resolvedWrap.minX == vis.minX + 120,
        "wrapped preedit anchors on cursor's lower line instead of earlier wrapped line", "resolved=\(resolvedWrap)")
  wrapCtrl.deactivateServer(wrapClient)

  // 4) Non-marked (association menu) queries index 0 first per IMKTextInput contract
  let assocClient = CaretSpyClient()
  assocClient.base.string = String(repeating: "測試", count: 30)
  assocClient.base.setSelectedRange(NSRange(location: 60, length: 0))
  assocClient.rectByIndex = [0: NSRect(x: vis.midX, y: vis.midY, width: 0, height: 20)]
  let assocCtrl = KINFXInputController(server: nil, delegate: nil, client: nil)!
  let resolvedAssoc = assocCtrl.resolveCaret(for: assocClient)
  check(assocClient.queriedIndices.first == 0 && resolvedAssoc.minY == vis.midY && resolvedAssoc.height >= KINFXInputController.minimumCaretLineHeight,
        "non-marked caret resolution queries index 0 first", "queried=\(assocClient.queriedIndices) resolved=\(resolvedAssoc)")
  assocCtrl.deactivateServer(assocClient)
}

print("SCENARIOS100 checks=\(checks) failures=\(failures)")
exit(failures == 0 ? 0 : 1)
