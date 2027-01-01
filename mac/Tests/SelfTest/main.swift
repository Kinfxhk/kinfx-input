import Foundation

// Command-line self-test: same Engine, Settings and key mapping as the input method,
// against the bundled data in a throwaway user dir.
// usage: kinfx-selftest <shared_dir> <scratch_user_dir>
var failures = 0
func check(_ name: String, _ got: String, _ want: String) {
  let ok = got == want
  if !ok { failures += 1 }
  print("\(ok ? "PASS" : "FAIL") \(name): got [\(got)] want [\(want)]")
}

// Settings: defaults, bad input, round trip, Rime patch.
let tmp = NSTemporaryDirectory() + "kx-settings-\(getpid()).json"
try "{\"page_size\": 7, \"association\": false, \"bogus\": 1, \"preedit\": \"radicals\"}".write(toFile: tmp, atomically: true, encoding: .utf8)
var s = Settings.load(tmp)
check("bad page_size falls back", s["page_size"]!, "9")
check("bool read", s["association"]!, "false")
check("string read", s["preedit"]!, "radicals")
s["page_size"] = "5"
try Settings.save(s, to: tmp)
check("round trip", Settings.load(tmp)["page_size"]!, "5")
let saved = try String(contentsOfFile: tmp, encoding: .utf8)
check("json keeps types", String(saved.contains("\"page_size\" : 5") && saved.contains("\"association\" : false")), "true")
check("capture off maps to none", String(Settings.rimeCustom(["phrase_capture": "off"]).contains("\"phrase_mix/capture\": none")), "true")
check("no numeric tunables exposed", String(Settings.specs.contains { $0.rimeKey?.contains("min") == true }), "false")
check("candidate layout default vertical", Settings.defaults()["candidate_layout"]!, "vertical")
check("layout not sent to rime", String(Settings.rimeCustom(Settings.defaults()).contains("layout")), "false")
try? FileManager.default.removeItem(atPath: tmp)

// Key mapping.
func km(_ r: (Int32, Int32)?) -> String { r.map { String(format: "%x/%x", $0.0, $0.1) } ?? "nil" }
check("letter", km(RimeKeys.keyDown(keyCode: 9, chars: "v", bare: "v", mods: [])), "76/0")
check("shift+4", km(RimeKeys.keyDown(keyCode: 21, chars: "$", bare: "4", mods: .shift)), "24/1")
check("ctrl+v", km(RimeKeys.keyDown(keyCode: 9, chars: "\u{16}", bare: "v", mods: .control)), "76/4")
check("ctrl+v from inputText (control char as bare)", km(RimeKeys.keyDown(keyCode: 9, chars: "\u{16}", bare: "\u{16}", mods: .control)), "76/4")
check("space", km(RimeKeys.keyDown(keyCode: 49, chars: " ", bare: " ", mods: [])), "20/0")
check("left shift down", km(RimeKeys.flagsChanged(keyCode: 56, mods: .shift)), "ffe1/1")
check("left shift up", km(RimeKeys.flagsChanged(keyCode: 56, mods: [])), "ffe1/40000000")
// The controller does not use flagsChanged's Shift bit for a bare Left Shift.
// english_mix matches Shift_L (mask 0) then Shift_L+kReleaseMask.
check("native left shift press", km(ShiftEnglish.leftShift(down: true)), "ffe1/0")
check("native left shift release", km(ShiftEnglish.leftShift(down: false)), "ffe1/40000000")
check("association space default pages", Settings.defaults()["space_after_pick"]!, "page")
check("association space reaches rime", String(Settings.rimeCustom(Settings.defaults()).contains("\"association/space\": page")), "true")

var chord = ModifierChord()
check("bare shift is not a mode chord", String(chord.noteModifier(keyCode: 56, down: true) || chord.noteModifier(keyCode: 56, down: false)), "false")
chord.reset()
_ = chord.noteModifier(keyCode: 59, down: true)
_ = chord.noteModifier(keyCode: 56, down: true)
_ = chord.noteModifier(keyCode: 56, down: false)
check("ctrl+shift completes on last release", String(chord.noteModifier(keyCode: 59, down: false)), "true")
chord.reset()
_ = chord.noteModifier(keyCode: 56, down: true)
_ = chord.noteModifier(keyCode: 59, down: true)
_ = chord.noteModifier(keyCode: 59, down: false)
check("shift then ctrl completes on last release", String(chord.noteModifier(keyCode: 56, down: false)), "true")
chord.reset()
_ = chord.noteModifier(keyCode: 59, down: true)
_ = chord.noteModifier(keyCode: 56, down: true)
chord.noteKey()
_ = chord.noteModifier(keyCode: 56, down: false)
check("ctrl+shift+key is not a chord", String(chord.noteModifier(keyCode: 59, down: false)), "false")
chord.reset()
_ = chord.noteModifier(keyCode: 58, down: true)
_ = chord.noteModifier(keyCode: 60, down: true)
_ = chord.noteModifier(keyCode: 60, down: false)
check("alt+right-shift completes", String(chord.noteModifier(keyCode: 58, down: false)), "true")

var tap = LeftShiftTracker()
check("bare shift press arms", String(describing: tap.flags(keyCode: 56, down: true, bare: true, chordCompleted: false)), "arm")
check("bare shift release is the native tap", String(describing: tap.flags(keyCode: 56, down: false, bare: true, chordCompleted: false)), "tap")
tap.reset()
_ = tap.flags(keyCode: 56, down: true, bare: true, chordCompleted: false)
check("shifted key sends the press first", String(tap.consumeKey(plain: true)), "true")
check("release after a shifted key is not a second tap", String(describing: tap.flags(keyCode: 56, down: false, bare: true, chordCompleted: false)), "release")
tap.reset()
_ = tap.flags(keyCode: 56, down: true, bare: true, chordCompleted: false)
check("ctrl joining a held shift drops the tap", String(describing: tap.flags(keyCode: 59, down: true, bare: false, chordCompleted: false)), "drop")
check("shift release inside the chord is not a tap", String(describing: tap.flags(keyCode: 56, down: false, bare: false, chordCompleted: false)), "drop")
check("chord completion does not synthesize a tap", String(describing: tap.flags(keyCode: 59, down: false, bare: true, chordCompleted: true)), "drop")

check("caps lock down maps", km(RimeKeys.flagsChanged(keyCode: 57, mods: .capsLock)), "ffe5/2")
check("caps lock up maps", km(RimeKeys.flagsChanged(keyCode: 57, mods: [])), "ffe5/40000000")
check("caps lock is a tracked modifier", String(RimeKeys.held(57, .capsLock) == true), "true")
check("caps lock release is tracked", String(RimeKeys.held(57, []) == false), "true")
check("bare right shift is not forwarded", String(ShiftEnglish.forwardsModifier(keyCode: 60)), "false")
check("left shift is not forwarded raw", String(ShiftEnglish.forwardsModifier(keyCode: 56)), "false")
check("caps lock is forwarded", String(ShiftEnglish.forwardsModifier(keyCode: 57)), "true")
check("visible preedit confirms with Return", String(ModeSwitch.confirmKey(preedit: "vd", modeHold: "") ?? Int32(-1)), "65293")
check("hidden hold confirms with F35", String(ModeSwitch.confirmKey(preedit: "", modeHold: "1") ?? Int32(-1)), "65504")
check("empty association is not confirmed", String(ModeSwitch.confirmKey(preedit: "", modeHold: "") == nil), "true")

var stuck = ModifierChord()
_ = stuck.noteModifier(keyCode: 59, down: true, mods: .control)
_ = stuck.noteModifier(keyCode: 56, down: true, mods: [.control, .shift])
// Caps Lock used to be ignored, so this event never cleared the shift bit.
// It must not also become a mode switch: the chord keys are not the event.
check("caps event does not false-toggle", String(stuck.noteModifier(keyCode: 57, down: true, mods: .capsLock)), "false")
check("caps event leaves no stuck bit", String(stuck.modifierBits), "0")
stuck.sync([.control, .shift])
check("activate sync matches live modifiers", String(stuck.modifierBits), "3")
check("release after activate sync is not a chord", String(stuck.noteModifier(keyCode: 56, down: false, mods: .control)), "false")
check("final release after sync is not a chord", String(stuck.noteModifier(keyCode: 59, down: false, mods: [])), "false")
check("sync leaves no stuck bit", String(stuck.modifierBits), "0")

// Engine.
let args = CommandLine.arguments
guard args.count == 3 else { print("usage: kinfx-selftest <shared_dir> <scratch_user_dir>"); exit(2) }
let engine = Engine(sharedDir: args[1], userDir: args[2])
try? FileManager.default.removeItem(atPath: engine.settingsPath)
try engine.start()
check("engine started", String(engine.started), "true")

func type(_ keys: String) -> (commit: String, view: RimeView) {
  let sess = engine.newSession()
  defer { engine.destroy(sess) }
  var out = ""
  for ch in keys.unicodeScalars {
    _ = engine.key(sess, Int32(ch.value), 0)
    if let c = engine.takeCommit(sess) { out += c }
  }
  return (out, engine.view(sess))
}

check("vd1", type("vd1").commit, "好")
check("vd1 Return reaches app (assoc closes, not eaten)", { () -> String in
  let sess = engine.newSession(); defer { engine.destroy(sess) }
  for k: Int32 in [0x76, 0x64, 0x31] { _ = engine.key(sess, k, 0) }
  _ = engine.takeCommit(sess)
  return String(engine.key(sess, 0xff0d, 0)) + "/" + String(engine.view(sess).candidates.isEmpty)
}(), "false/true")
check("df9 assoc includes 籤 on page 1 -> 標籤", { () -> String in
  let sess = engine.newSession(); defer { engine.destroy(sess) }
  var out = ""
  for k: Int32 in [0x64, 0x66, 0x39] {
    _ = engine.key(sess, k, 0)
    if let c = engine.takeCommit(sess) { out += c }
  }
  let hasQian = engine.view(sess).candidates.contains { $0.text == "籤" }
  _ = engine.key(sess, 0x40, 1) // Shift+2 (@) picks slot 2 (籤)
  if let c = engine.takeCommit(sess) { out += c }
  return "\(hasQian)/\(out)"
}(), "true/標籤")
check("f1 (火) opens assoc candidates", { () -> String in
  let sess = engine.newSession(); defer { engine.destroy(sess) }
  for k: Int32 in [0x66, 0x31] { _ = engine.key(sess, k, 0) }
  let c = engine.takeCommit(sess) ?? ""
  return "\(c)/\(!engine.view(sess).candidates.isEmpty)"
}(), "火/true")
check("assoc cyclic paging wraps first<->last", { () -> String in
  let sess = engine.newSession(); defer { engine.destroy(sess) }
  for k: Int32 in [0x76, 0x64, 0x31] { _ = engine.key(sess, k, 0) }
  _ = engine.takeCommit(sess)
  let p0 = engine.view(sess).pageNo
  _ = engine.key(sess, 0x2d, 0) // minus -> Page_Up wraps from page 0 to last page
  let vLast = engine.view(sess)
  _ = engine.key(sess, 0x20, 0) // Space -> Page_Down wraps from last page to page 0
  let vWrap = engine.view(sess)
  return "\(p0 == 0)/\(vLast.pageNo > 0 && vLast.isLastPage)/\(vWrap.pageNo == 0)"
}(), "true/true/true")
let v9 = type("vd").view
check("default page_size", String(v9.pageSize), "9")
check("default first page count", String(v9.candidates.count), "9")
check("vd first page", v9.candidates.map(\.text).joined(), "好她妹紆巢媒彙綑綵")
do {
  let sess = engine.newSession()
  defer { engine.destroy(sess) }
  for k: Int32 in [0x76, 0x64, 0x20] { _ = engine.key(sess, k, 0); _ = engine.takeCommit(sess) }
  check("click first candidate on page two", String(engine.selectCandidate(sess, 0)), "true")
  check("page two click commits the displayed candidate", engine.takeCommit(sess) ?? "", "嫻")
}

var five = Settings.load(engine.settingsPath)
five["page_size"] = "5"
let idle = engine.newSession()
check("no candidate can be selected on an empty menu", String(engine.selectCandidate(idle, 0)), "false")
try engine.apply(five)
check("rejected selection does not block settings reload", String(engine.settingsState == .applied), "true")
engine.destroy(idle)
let v5 = type("vd").view
check("page_size after apply 5", String(v5.pageSize), "5")
check("first page count after apply 5", String(v5.candidates.count), "5")
check("vd1 still 好 at 5", type("vd1").commit, "好")
check("vd space 1 at 5 (page 2)", { () -> String in
  let sess = engine.newSession(); defer { engine.destroy(sess) }
  for k: Int32 in [0x76, 0x64, 0x20, 0x31] { _ = engine.key(sess, k, 0) }
  return engine.takeCommit(sess) ?? ""
}(), "媒")

five["page_size"] = "9"
try engine.apply(five)
check("page_size back to 9", String(type("vd").view.pageSize), "9")
check("english word", type("iPhone ").commit, "iPhone ")

// 0.1.1 English fixes (engine/rime/lua/english_mix.lua).
func typeKeys(_ keys: [Int32]) -> String {
  let sess = engine.newSession(); defer { engine.destroy(sess) }
  var out = ""
  for k in keys { _ = engine.key(sess, k, 0); if let c = engine.takeCommit(sess) { out += c } }
  return out
}
let ret: Int32 = 0xff0d
// 0.1.9 made half-width punctuation the default; linux/selftest.py already expects
// "hello." / "thanks?", so these two mac expectations were the stale side of that change.
check("word . chinese", type("hello.vd1").commit, "hello.\u{597D}")
check("domain stays latin", type("openai.com ").commit, "openai.com ")
check("file name stays latin", type("llama.cpp ").commit, "llama.cpp ")
check("5-letter prefix + space stays chinese", type("fogge 1").commit, "\u{708A}\u{572D}\u{6C34}")
check("word Enter", typeKeys([0x68, 0x65, 0x6c, 0x6c, 0x6f, ret]), "hello")
check("chinese Enter unchanged", typeKeys([0x76, 0x64, ret]), "\u{597D}")
check("word ?", type("thanks?").commit, "thanks?")
check("contraction", type("don't ").commit, "don't ")
check("gg space pages chinese", type("gg ").commit, "")
check("gg1 still chinese", type("gg1").commit, "\u{572D}")
check("ez space still pages", type("ez ").commit, "")
check("/init space", type("/init ").commit, "/init ")
check("capitalized SCOWL december", type("december ").commit, "December ")
check("capitalized SCOWL english", type("english ").commit, "English ")
check("curated acronym asml", type("asml ").commit, "ASML ")
check("curated Apple/HK/finance brands ios", type("ios ").commit, "iOS ")
check("curated brand ipod", type("ipod ").commit, "iPod ")
check("curated brand tvos", type("tvos ").commit, "tvOS ")
check("curated brand visionos", type("visionos ").commit, "visionOS ")
check("curated brand swiftui", type("swiftui ").commit, "SwiftUI ")
check("curated brand testflight", type("testflight ").commit, "TestFlight ")
check("curated brand airdrop", type("airdrop ").commit, "AirDrop ")
check("curated brand airplay", type("airplay ").commit, "AirPlay ")
check("curated brand esim", type("esim ").commit, "eSIM ")
check("curated brand typescript", type("typescript ").commit, "TypeScript ")
check("curated brand telegram", type("telegram ").commit, "Telegram ")
check("curated brand bitcoin", type("bitcoin ").commit, "Bitcoin ")
check("curated brand grok", type("grok ").commit, "Grok ")
check("curated brand android", type("android ").commit, "Android ")
check("curated brand twitter", type("twitter ").commit, "Twitter ")
check("curated brand adobe", type("adobe ").commit, "Adobe ")
check("curated brand xauusd", type("xauusd ").commit, "XAUUSD ")
check("curated brand ctrader", type("ctrader ").commit, "cTrader ")
check("curated brand hkma", type("hkma ").commit, "HKMA ")
check("CLI command ssh stays lowercase", type("ssh ").commit, "ssh ")
check("common word apple stays lowercase", type("apple ").commit, "apple ")
check("common word word stays lowercase", type("word ").commit, "word ")
check("common word edge stays lowercase", type("edge ").commit, "edge ")
check("common word cursor stays lowercase", type("cursor ").commit, "cursor ")
check("common word final stays lowercase", type("final ").commit, "final ")
check("common word logic stays lowercase", type("logic ").commit, "logic ")
check("brand after @ stays lowercase telegram", type("@telegram ").commit, "@telegram ")
check("brand after @ stays lowercase ios", type("@ios ").commit, "@ios ")
check("brand domain stays lowercase telegram.org", type("telegram.org ").commit, "telegram.org ")
check("HK phrase mtr1 stays 一落", type("mtr1").commit, "一落")
check("modern dev word mkdir", type("mkdir ").commit, "mkdir ")
check("6-letter OOV swiftc", type("swiftc ").commit, "swiftc ")
check("hyphenated e-mail", type("e-mail ").commit, "e-mail ")
check("2-letter camelCase myVar", type("myVar ").commit, "myVar ")
check("underscore user_id", type("user_id ").commit, "user_id ")
check("trailing digit mp3 selects Chinese", type("mp3").commit, "恐")
check("trailing digit mp4 selects Chinese", type("mp4").commit, "惡")
check("trailing digit ps5 selects Chinese", type("ps5").commit, "怍")
check("uppercase MP3 stays latin", type("MP3 ").commit, "MP3 ")
check("the1 selects Chinese", type("the1").commit, "芽水")
check("and1 selects Chinese", type("and1").commit, "日子")
check("conovd1 selects Chinese", type("conovd1").commit, "欲久好")
check("out-of-range alnum utf8", type("utf8 ").commit, "utf8 ")
check("out-of-range alnum gpt4", type("gpt4 ").commit, "GPT4 ")
check("out-of-range alnum m4", type("m4 ").commit, "m4 ")
check("out-of-range alnum x86", type("x86 ").commit, "x86 ")
check("email after @ stays lowercase gmail", type("@gmail ").commit, "@gmail ")
check("email after @ stays lowercase openai", type("@openai ").commit, "@openai ")
check("email kinfx@gmail.com stays lowercase", type("kinfx@gmail.com ").commit, "kinfx@gmail.com ")
check("email openai@gmail.com stays lowercase", type("openai@gmail.com ").commit, "openai@gmail.com ")
check("multi-dot URL no double commit", type("hello.com. ").commit, "hello.com. ")
check("vd1 API closes assoc", type("vd1API ").commit, "好API ")
check("paged vd Space h tops out 嫻", type("vd h").commit, "嫻")
check("60cmvd1 unit then Chinese", type("60cmvd1").commit, "60cm好")
check("1a1 digit then Chinese", type("1a1").commit, "1日")
check("invalid 2-code zz space", type("zz ").commit, "zz ")

// Mid-word English split regression suite (sz/tz/xz/zz pairs, long OOV words,
// short-prefix rescue, ALL-CAPS + lowercase identifiers/plurals, named alnum, prefix domains).
for (word, want) in [
  ("puzzle ", "puzzle "), ("pizzas ", "pizzas "), ("pizzeria ", "pizzeria "),
  ("buzzword ", "buzzword "), ("dazzle ", "dazzle "), ("fizzle ", "fizzle "),
  ("muzzle ", "muzzle "), ("nozzle ", "nozzle "), ("sizzle ", "sizzle "),
  ("mozzarella ", "mozzarella "), ("embezzle ", "embezzle "), ("dizziness ", "dizziness "),
  ("fitzgerald ", "Fitzgerald "), ("tzar ", "tzar "), ("tzars ", "tzars "),
  ("tzarina ", "tzarina "), ("szechuan ", "Szechuan "), ("tzatziki ", "tzatziki "),
  ("deserialization ", "deserialization "), ("microarchitecture ", "microarchitecture "),
  ("microtransactions ", "microtransactions "), ("interoperability ", "interoperability "),
  ("overengineering ", "overengineering "), ("underperforming ", "underperforming "),
  ("esbuild ", "esbuild "), ("uikit ", "UIKit "), ("xcrun ", "xcrun "),
  ("lmstudio ", "LMStudio "), ("uvicorn ", "uvicorn "), ("xcodegen ", "xcodegen "),
  ("ngrok ", "ngrok "), ("rsbuild ", "rsbuild "), ("tsdown ", "tsdown "),
  ("uvloop ", "uvloop "), ("oxlint ", "oxlint "), ("pyyaml ", "pyyaml "),
  ("kvass ", "kvass "), ("abterminal ", "abterminal "), ("acetyl ", "acetyl "),
  ("adolesce ", "adolesce "), ("accouterment ", "accouterment "), ("abkhasian ", "abkhasian "),
  ("APIKey ", "APIKey "), ("JSONData ", "JSONData "), ("HTTPServer ", "HTTPServer "),
  ("XMLParser ", "XMLParser "), ("UIKit ", "UIKit "), ("NSView ", "NSView "),
  ("UIView ", "UIView "), ("CGPoint ", "CGPoint "), ("CGRect ", "CGRect "),
  ("WKWebView ", "WKWebView "), ("URLs ", "URLs "), ("LLMs ", "LLMs "),
  ("GPUs ", "GPUs "), ("PRs ", "PRs "), ("CEOs ", "CEOs "), ("OSes ", "OSes "),
  ("tvOS ", "tvOS "), ("vdAPI ", "好API "), ("MLGye1", "MLG叔"), ("APIvd1", "API好"),
  ("sha256 ", "SHA256 "), ("base64 ", "base64 "), ("http2 ", "HTTP2 "),
  ("oauth2 ", "OAuth2 "), ("2fa ", "2fa "), ("youtu.be ", "youtu.be "),
] {
  let sess = engine.newSession()
  defer { engine.destroy(sess) }
  var out = ""
  for ch in word.unicodeScalars {
    let mask: Int32 = (ch.value >= 0x41 && ch.value <= 0x5a) ? 1 : 0
    _ = engine.key(sess, Int32(ch.value), mask)
    if let c = engine.takeCommit(sess) { out += c }
  }
  check("no mid-word split \(word.trimmingCharacters(in: .whitespaces))", out, want)
}
check("rescue BackSpace keeps English without leaking Chinese",
      typeKeys([0x72, 0x73, 0x62, 0x75, 0x69, 0x6c, 0x78, 0xff08, 0x64, 0x20]), "rsbuild ")

// 0.1.2: paste mid-composition keeps the held top-outs (Windows model), drops the letters.
check("held top-outs flush before Ctrl+V", { () -> String in
  let sess = engine.newSession(); defer { engine.destroy(sess) }
  var out = ""
  for k: Int32 in [0x76, 0x64, 0x68, 0x65, 0x6c] { _ = engine.key(sess, k, 0); if let c = engine.takeCommit(sess) { out += c } }
  _ = engine.key(sess, 0x76, 1 << 2)
  if let c = engine.takeCommit(sess) { out += c }
  return out
}(), "\u{597D}\u{53CD}")
check("plain code drops before Ctrl+V", { () -> String in
  let sess = engine.newSession(); defer { engine.destroy(sess) }
  var out = ""
  for k: Int32 in [0x76, 0x64] { _ = engine.key(sess, k, 0); if let c = engine.takeCommit(sess) { out += c } }
  _ = engine.key(sess, 0x76, 1 << 2)
  if let c = engine.takeCommit(sess) { out += c }
  return out
}(), "")
check("ofc1", type("ofc1").commit, "\u{4EBA}\u{985E}")

// 0.1.4: focus left (F35) keeps what was typed, then vd1 still types.
// v0.1.11: a 1–2 letter run keeps its letters on blur (english/blur_short=letters);
// the earlier Windows behaviour commits the first candidate and is still available
// by setting english/blur_short: commit.
for (keys, want) in [("hel", "hel"), ("vdhel", "vdhel"), ("vd", "vd"), ("vd1hel", "\u{597D}hel"),
                     ("ofca", "ofca"), ("he", "he"), ("as", "as"), ("a", "a")] {
  let sess = engine.newSession(); defer { engine.destroy(sess) }
  var out = ""
  for ch in keys.unicodeScalars { _ = engine.key(sess, Int32(ch.value), 0); if let c = engine.takeCommit(sess) { out += c } }
  out += engine.blur(sess) ?? ""
  for k: Int32 in [0x76, 0x64, 0x31] { _ = engine.key(sess, k, 0); if let c = engine.takeCommit(sess) { out += c } }
  check("\(keys) blur keeps text", out, want + "\u{597D}")
}


// ShiftEnglish no longer intercepts Shift+key. Approach 3 delivers flagsChanged,
// and a bare Left Shift press/release is the native english_mix commit. These
// helpers stay false so they cannot race that tap.
for (pre, mods, key) in [
  ("a", RimeKeys.Mods.shift, "x"),
  ("as", RimeKeys.Mods.shift, "x"),
  ("as", RimeKeys.Mods.shift, "1"),
  ("asd", RimeKeys.Mods.shift, "x"),
  ("as", [] as RimeKeys.Mods, "x"),
  ("as", [.shift, .command], "x"),
  ("", RimeKeys.Mods.shift, "x"),
  ("as", RimeKeys.Mods.shift, "\u{4E2D}"),
] {
  let got = ShiftEnglish.shouldCommit(preedit: pre, mods: mods, chars: key)
  check("shift-english retired preedit=\(pre) key=\(key)", got ? "true" : "false", "false")
}

// The commit the controller triggers: Shift_L press mask 0, then release
// kReleaseMask. Mask 1 (Weasel's Shift+Shift_L) remains accepted by the same path.
func shiftTap(_ sess: UInt, _ pressMask: Int32) -> String {
  _ = engine.key(sess, 0xffe1, pressMask)
  _ = engine.key(sess, 0xffe1, 0x40000000)
  return engine.takeCommit(sess) ?? ""
}
for pressMask: Int32 in [0, 1] {
  for (keys, want) in [("a", "a"), ("as", "as"), ("abc", "abc"), ("abcd", "abcd"), ("abcde", "abcde")] {
    let sess = engine.newSession(); defer { engine.destroy(sess) }
    for ch in keys.unicodeScalars { _ = engine.key(sess, Int32(ch.value), 0); _ = engine.takeCommit(sess) }
    check("\(keys) + shift tap mask=\(pressMask) stays literal", shiftTap(sess, pressMask), want)
  }
}


// A shifted run is no longer inserted by the shell. shouldTypeDirectly stays
// false so it cannot swallow Shift+Space (full_shape) or a shifted letter.
for (chars, mods, cont) in [
  ("B", RimeKeys.Mods.shift, true),
  ("b", RimeKeys.Mods.shift, true),
  (";", RimeKeys.Mods.shift, true),
  (" ", RimeKeys.Mods.shift, true),
  ("b", [] as RimeKeys.Mods, true),
  ("b", RimeKeys.Mods.shift, false),
  ("b", [.shift, .command], true),
] {
  let got = ShiftEnglish.shouldTypeDirectly(chars: chars, mods: mods, continuing: cont)
  check("shift-run retired chars=\(chars) cont=\(cont)", got ? "true" : "false", "false")
}

// Shift+Space is reserved for Rime's full_shape toggle: shouldCommit must never
// fire, so the width command reaches the engine unchanged.
for (preedit, chars, mods) in [
  ("of", " ", RimeKeys.Mods.shift),
  ("of", "!", RimeKeys.Mods.shift),
  ("of", "1", RimeKeys.Mods.shift),
  ("hel", " ", RimeKeys.Mods.shift),
  ("", " ", RimeKeys.Mods.shift),
  ("of", " ", [.shift, .command] as RimeKeys.Mods),
  ("人火", " ", RimeKeys.Mods.shift),
] {
  check("legacy Shift collision retired preedit=\(preedit) chars=\(String(reflecting: chars)) mods=\(mods.rawValue)",
        String(ShiftEnglish.shouldCommit(preedit: preedit, mods: mods, chars: chars)), "false")
}
check("ShiftSpace mapping reaches engine unchanged when not intercepted", km(RimeKeys.keyDown(keyCode: 49, chars: " ", bare: " ", mods: .shift)), "20/1")
check("Right remains Rime candidate paging key", km(RimeKeys.keyDown(keyCode: 124, chars: nil, bare: nil, mods: [])), "ff53/0")
check("Left remains Rime candidate paging key", km(RimeKeys.keyDown(keyCode: 123, chars: nil, bare: nil, mods: [])), "ff51/0")


// Space is always half-width, independent of full_shape and the preceding
// script. full_shape reset:0 defaults to half-width and now governs punctuation
// only; Shift+Space toggles punctuation full-width and persists the choice
// across sessions (the engine restores it on each new context). One fresh
// session per check; the toggle checks net back to half-width.
func typeSeq(_ keys: [(Int32, Int32)]) -> String {
  let sess = engine.newSession(); defer { engine.destroy(sess) }
  var out = ""
  for (k, m) in keys { _ = engine.key(sess, k, m); if let c = engine.takeCommit(sess) { out += c } }
  return out
}
func letters(_ s: String) -> [(Int32, Int32)] { s.unicodeScalars.map { (Int32($0.value), 0) } }
let shiftSpace: [(Int32, Int32)] = [(0xffe1, 1), (0x20, 1), (0x20, (1 << 30) | 1), (0xffe1, 1 << 30)]
// Space is half-width everywhere, even after CJK or a bare digit run.
check("space hao half-width", typeSeq(letters("vd1") + [(0xff1b, 0), (0x20, 0)]), "好\u{0020}")
check("vd1 Shift+9 picks slot 9", typeSeq(letters("vd1") + [(0x28, 1)]), "好了")
check("zdrav LShift rescue", typeSeq(letters("zdrav") + [(0xffe1, 0), (0xffe1, 1 << 30)]), "zdrav")
check("vdof LShift keeps Chinese + word", typeSeq(letters("vdof") + [(0xffe1, 0), (0xffe1, 1 << 30)]), "好of")
check("space hao two half-width", typeSeq(letters("vd1") + [(0xff1b, 0), (0x20, 0), (0x20, 0)]), "好\u{0020}\u{0020}")
check("space bare 60 two half-width", typeSeq(letters("60") + [(0x20, 0), (0x20, 0)]), "60\u{0020}\u{0020}")
check("space hello. half-width", typeSeq(letters("hello.") + [(0x20, 0)]), "hello. ")
check("space 60cm half-width", typeSeq(letters("60cm") + [(0x20, 0)]), "60cm ")
// Punctuation follows full_shape (default half-width).
check("comma hao half-width default", typeSeq(letters("vd1") + [(0x2c, 0)]), "好\u{002c}")
check("comma hello half-width", typeSeq(letters("hello") + [(0x2c, 0)]), "hello,")
// Shift+Space toggles punctuation full-width; space stays half-width.
check("toggle full comma full-width", typeSeq(shiftSpace + letters("vd1") + [(0x2c, 0)]), "好\u{ff0c}")
check("toggle full space still half-width", typeSeq(shiftSpace + letters("vd1") + [(0xff1b, 0), (0x20, 0)]), "好\u{0020}")
// full_shape + select-and-space: `abcd` splits to Sucheng pairs (明銖) and
// Space commits 明銖 + " " in ONE commit. That trailing space must stay U+0020
// under full_shape — Space is always half-width, width only affects punctuation.
// Ensure full_shape for these three, then net back to half so the width checks
// below still start from the default half-width.
do {
  let s0 = engine.newSession()
  if engine.globalFullShape == 0 { for (k, m) in shiftSpace { _ = engine.key(s0, k, m) }; _ = engine.takeCommit(s0) }
  engine.destroy(s0)
  check("toggle full abcd space half-width", typeSeq(letters("abcd") + [(0x20, 0)]), "明銖\u{0020}")
  check("toggle full vd space still pages", typeSeq(letters("vd") + [(0x20, 0)]), "")
  check("toggle full hello space half-width", typeSeq(letters("hello") + [(0x20, 0)]), "hello\u{0020}")
  let s1 = engine.newSession()
  if engine.globalFullShape == 1 { for (k, m) in shiftSpace { _ = engine.key(s1, k, m) }; _ = engine.takeCommit(s1) }
  engine.destroy(s1)
}

// full_shape global persistence: bidirectional broadcast to an already-typed
// existing owner, new-owner restore (destroy A / open B), and shortcut no-persist.
// These mirror linux/test-fullshape-global.py, which is the headless-verified side;
// the state-file fail-closed cases (invalid/unreadable/unwritable) live there too.
func toggleWidth(_ sess: UInt) {
  for (k, m) in shiftSpace { _ = engine.key(sess, k, m) }
  _ = engine.takeCommit(sess)
}
func width(_ sess: UInt) -> Int32 { kx_option(engine.nativeSession(sess), "full_shape") }
do {
  let a = engine.newSession(), b = engine.newSession()
  for k: Int32 in [0x76, 0x64, 0x31] { _ = engine.key(b, k, 0); _ = engine.takeCommit(b) }
  toggleWidth(a) // half -> full
  check("broadcast half->full follows typed B", String(width(b)), "1")
  toggleWidth(a) // full -> half
  check("broadcast full->half follows typed B", String(width(b)), "0")
  engine.destroy(a); engine.destroy(b)
}
do {
  let a = engine.newSession()
  toggleWidth(a) // half -> full (global = 1)
  engine.destroy(a)
  let b = engine.newSession()
  check("destroy A then new B restores global before first key", String(width(b)), "1")
  engine.destroy(b)
}
do {
  let s = engine.newSession()
  toggleWidth(s) // global -> full
  let before = width(s)
  _ = engine.key(s, 0x20, 1 << 2)         // Ctrl+Space (ascii_mode, not width)
  _ = engine.key(s, 0x20, 1 << 3)         // Alt+Space
  _ = engine.key(s, 0x20, 1 << 26)        // Super+Space
  _ = engine.key(s, 0x20, (1 << 30) | 1)  // Shift+Space release
  _ = engine.key(s, 0x20, (1 << 2) | 1)   // Ctrl+Shift+Space
  _ = engine.key(s, 0x20, (1 << 3) | 1)   // Alt+Shift+Space
  _ = engine.key(s, 0x20, (1 << 26) | 1)  // Super+Shift+Space
  _ = engine.takeCommit(s)
  check("shortcut chords never flip width", String(width(s)), String(before))
  let st = (try? String(contentsOfFile: engine.fullShapeStatePath, encoding: .ascii))?
    .trimmingCharacters(in: .whitespacesAndNewlines) ?? "<missing>"
  check("shift-combined chords never persist width", st, String(before))
  engine.destroy(s)
}

// The formatter's width_internal bypass (an English commit under full_shape
// briefly sets full_shape=false to render half-width, then restores it) is a
// temporary rendering switch, never a user toggle: it must not flip nor persist
// the global width.
do {
  let s = engine.newSession()
  if engine.globalFullShape == 0 { toggleWidth(s) } // ensure full (1) so the bypass triggers
  var out = ""
  for k: Int32 in [0x68, 0x65, 0x6c, 0x6c, 0x6f, 0xff0d] { // "hello" + Return
    _ = engine.key(s, k, 0); if let c = engine.takeCommit(s) { out += c }
  }
  check("english word stays half-width under full_shape", out, "hello")
  check("formatter bypass does not flip global width", String(engine.globalFullShape), "1")
  let st = (try? String(contentsOfFile: engine.fullShapeStatePath, encoding: .ascii))?
    .trimmingCharacters(in: .whitespacesAndNewlines) ?? "<missing>"
  check("formatter bypass does not persist width", st, "1")
  engine.destroy(s)
}

// A failed redeploy keeps the idle snapshot; after the schema is repaired, the
// explicit retry must restore the owner following the global width (full), not
// the schema default (half).
do {
  let s = engine.newSession()
  if engine.globalFullShape == 0 { toggleWidth(s) } // ensure global is full (1)
  let schemaPath = args[1] + "/kinfx_quick.schema.yaml"
  let valid = (try? String(contentsOfFile: schemaPath, encoding: .utf8)) ?? ""
  try? "schema: [broken\n".write(toFile: schemaPath, atomically: true, encoding: .utf8)
  var five = Settings.load(engine.settingsPath); five["page_size"] = "5"
  try engine.apply(five)   // explicit reload -> fails (broken schema)
  check("failed reload keeps owner reservation", String(engine.ownsSession(s)), "true")
  try? valid.write(toFile: schemaPath, atomically: true, encoding: .utf8)
  var nine = Settings.load(engine.settingsPath); nine["page_size"] = "9"
  try engine.apply(nine)   // explicit retry -> rebuilds
  check("failed-retry width follows global", String(width(s)), "1")
  engine.destroy(s)
}

// Mixed-input mode switch must not stick. An empty Left Shift tap used to arm
// ascii_composer's 500ms timer and leave shift_key_pressed_ true; a bare Right
// Shift then flipped into English. Control+space must confirm a live composition
// and a hidden digit-tail hold, then accept the next letter as ASCII.
func asciiMode(_ sess: UInt) -> Int32 { kx_option(engine.nativeSession(sess), "ascii_mode") }
func prop(_ sess: UInt, _ key: String) -> String {
  guard let p = kx_property(engine.nativeSession(sess), key) else { return "" }
  defer { free(p) }
  return String(cString: p)
}
do {
  let s = engine.newSession()
  _ = engine.key(s, 0xffe1, 0)
  _ = engine.key(s, 0xffe1, 1 << 30)
  _ = engine.key(s, 0xffe2, 1 << 30) // would toggle if the Left Shift release left the timer armed
  check("empty left shift does not stick ascii_mode", String(asciiMode(s)), "0")
  var out = ""
  for k: Int32 in [0x76, 0x64, 0x31] { _ = engine.key(s, k, 0); if let c = engine.takeCommit(s) { out += c } }
  check("vd1 after empty left shift stays Chinese", out, "好")
  engine.destroy(s)
}
do {
  let s = engine.newSession()
  _ = engine.key(s, 0xffe2, 0)
  _ = engine.key(s, 0xffe2, 1 << 30)
  check("bare right shift does not toggle", String(asciiMode(s)), "0")
  _ = engine.key(s, 0x20, 1 << 2) // enter English
  _ = engine.key(s, 0xffe1, 0)
  _ = engine.key(s, 0xffe1, 1 << 30) // idle English tap must still reach ascii_composer
  check("left shift in English toggles back", String(asciiMode(s)), "0")
  engine.destroy(s)
}
do {
  let s = engine.newSession()
  for k: Int32 in [0x76, 0x64] { _ = engine.key(s, k, 0) }
  _ = engine.key(s, 0x20, 1 << 2) // engine confirms the composition, then toggles
  check("control+space confirms vd before toggle", engine.takeCommit(s) ?? "", "好")
  _ = engine.key(s, 0x78, 0)
  check("letter after confirmed toggle is ASCII", engine.takeCommit(s) ?? "", "x")
  check("ascii_mode on after control+space", String(asciiMode(s)), "1")
  engine.destroy(s)
}
do {
  let s = engine.newSession()
  var out = ""
  for k: Int32 in [0x36, 0x30] { _ = engine.key(s, k, 0); if let c = engine.takeCommit(s) { out += c } }
  _ = engine.key(s, 0x63, 0) // "c" of 60cm is a hidden digit-tail hold, empty preedit
  check("digit tail publishes mode hold", prop(s, "kinfx_mode_hold"), "1")
  check("digit tail preedit stays empty", engine.view(s).preedit, "")
  _ = engine.key(s, 0x20, 1 << 2)
  let committed = engine.takeCommit(s) ?? ""
  _ = engine.key(s, 0x76, 0)
  check("control+space commits hidden digit tail then ASCII", out + "/" + committed + "/" + (engine.takeCommit(s) ?? "") + "/" + String(asciiMode(s)), "60/c/v/1")
  engine.destroy(s)
}
do {
  let s = engine.newSession()
  for k: Int32 in [0x76, 0x64, 0x31] { _ = engine.key(s, k, 0) }
  _ = engine.takeCommit(s)
  _ = engine.key(s, 0x20, 1 << 2) // association open: close, do not commit again
  check("assoc chord commits nothing extra", engine.takeCommit(s) ?? "", "")
  _ = engine.key(s, 0x78, 0)
  check("letter after assoc chord is not swallowed", engine.takeCommit(s) ?? "", "x")
  engine.destroy(s)
}

print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
