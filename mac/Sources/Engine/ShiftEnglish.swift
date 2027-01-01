import Foundation

/// Left Shift on macOS is a real `flagsChanged` event (IMK Approach 3).
/// `english_mix.lua` commits ⇧ prompts, unsafe words, 2-letter words and rescue
/// words on a bare Shift_L tap: press `0xffe1` with mask 0, release `0xffe1`
/// with `kReleaseMask` (`1 << 30`). A Shift modifier bit on the press is
/// `Shift+Shift_L`, which is not that tap.
///
/// These helpers must not swallow a Shift+key or synthesize a second tap.
/// Doing either races the real press/release and splits camelCase (FaZe, iPad).
enum ShiftEnglish {
  static let leftShiftKeyCode: UInt16 = 56
  static let rightShiftKeyCode: UInt16 = 60

  /// X11 Shift_L press (mask 0) or release (`kReleaseMask`).
  static func leftShift(down: Bool) -> (Int32, Int32) {
    (0xffe1, down ? 0 : RimeKeys.release)
  }

  /// Bare Right Shift must not be forwarded. ascii_composer binds Shift_R to
  /// commit_text and shares shift_key_pressed_ with Shift_L, so the tap flips
  /// ascii_mode. A chord is completed before this is consulted.
  static func forwardsModifier(keyCode: UInt16) -> Bool {
    keyCode != leftShiftKeyCode && keyCode != rightShiftKeyCode
  }

  /// Always false. Kept so a caller cannot turn Shift+key into an English commit
  /// now that the native tap arrives on its own.
  static func shouldCommit(preedit: String, mods: RimeKeys.Mods, chars: String?) -> Bool {
    _ = (preedit, mods, chars)
    return false
  }

  /// Always false. A continuing Shift run is ordinary keyDown text; the engine
  /// sees the character the OS produced, including case.
  static func shouldTypeDirectly(chars: String?, mods: RimeKeys.Mods, continuing: Bool) -> Bool {
    _ = (chars, mods, continuing)
    return false
  }
}

/// nil: nothing to confirm. `0xff0d`: visible composition (Return selects).
/// `0xffe0`: hidden Lua hold (digit_tail / latin / tracking) that F35 commits.
/// Association-only (empty preedit, no hold) is not confirmed.
enum ModeSwitch {
  static func confirmKey(preedit: String, modeHold: String) -> Int32? {
    if !preedit.isEmpty { return 0xff0d }
    if !modeHold.isEmpty { return 0xffe0 }
    return nil
  }
}

/// Bare Ctrl+Shift / Alt+Shift complete as one Control+space, which is the
/// chord `key_bindings.yaml` says every shell sends. A real key, or Command,
/// dirties the chord so a shortcut is not also a mode switch.
struct ModifierChord {
  private var down = 0
  private var seen = 0
  private var dirty = false
  static let ctrl = 1
  static let shift = 2
  static let alt = 4

  /// Bits currently held. A coalesced flagsChanged must leave this at 0.
  var modifierBits: Int { down }

  mutating func reset() { down = 0; seen = 0; dirty = false }

  /// Match `down` to the modifiers that are actually down. Focus return used to
  /// zero lastMods and leave `down` stuck, so the next release never completed
  /// and a later Ctrl+Shift could not switch back.
  mutating func sync(_ mods: RimeKeys.Mods) {
    down = Self.bits(mods)
    seen = 0
    dirty = false
  }

  static func bits(_ mods: RimeKeys.Mods) -> Int {
    var b = 0
    if mods.contains(.control) { b |= ctrl }
    if mods.contains(.shift) { b |= shift }
    if mods.contains(.option) { b |= alt }
    return b
  }

  mutating func noteKey() { if seen != 0 { dirty = true } }

  /// True only on the release that finishes a bare Ctrl+Shift or Alt+Shift.
  /// Pass `mods` so `down` is rewritten from the flags macOS reported. A
  /// coalesced flagsChanged names only one key; the other bit would otherwise
  /// stay set. Omit `mods` for the edge-only unit path.
  mutating func noteModifier(keyCode: UInt16, down isDown: Bool, mods: RimeKeys.Mods? = nil) -> Bool {
    if let mods { return noteLive(keyCode: keyCode, mods: mods) }
    return noteEdge(keyCode: keyCode, down: isDown)
  }

  private mutating func noteLive(keyCode: UInt16, mods: RimeKeys.Mods) -> Bool {
    let live = Self.bits(mods)
    let bit = Self.bit(keyCode)
    let nowDown = bit != 0 && (live & bit) != 0
    if nowDown && down == 0 { seen = 0; dirty = false }
    if mods.contains(.command) { dirty = true }
    if bit == 0 {
      if seen != 0 && live != down { dirty = true }
      down = live
      if down != 0 { return false }
      return finish()
    }
    if nowDown {
      down = live
      seen |= bit
      return false
    }
    down = live
    if down != 0 { return false }
    return finish()
  }

  private mutating func finish() -> Bool {
    let hit = !dirty && (seen == Self.ctrl | Self.shift || seen == Self.alt | Self.shift)
    seen = 0
    dirty = false
    return hit
  }

  private mutating func noteEdge(keyCode: UInt16, down isDown: Bool) -> Bool {
    let bit = Self.bit(keyCode)
    if bit == 0 {
      if seen != 0 { dirty = true }
      return false
    }
    if isDown {
      if down == 0 { seen = 0; dirty = false }
      down |= bit
      seen |= bit
      return false
    }
    down &= ~bit
    if down != 0 { return false }
    let hit = !dirty && (seen == Self.ctrl | Self.shift || seen == Self.alt | Self.shift)
    seen = 0
    dirty = false
    return hit
  }

  static func bit(_ keyCode: UInt16) -> Int {
    switch keyCode {
    case 59, 62: return ctrl
    case 56, 60: return shift
    case 58, 61: return alt
    default: return 0
    }
  }
}

/// Remembers a bare Left Shift until release, so a chord or a shifted key
/// cannot be reported to librime as a commit tap. Also caps tap duration so
/// holding Shift while pausing to think never triggers an accidental tap.
struct LeftShiftTracker {
  enum Step: Equatable { case idle, arm, tap, release, drop }
  static let maxTapDuration: TimeInterval = 0.35
  private var armed = false
  private var sent = false
  private var armedAt: TimeInterval? = nil

  mutating func reset() { armed = false; sent = false; armedAt = nil }

  /// `true` when blur/deactivate must send the owed Shift_L release (a key
  /// already used this Shift, so the release will not commit English).
  mutating func cancel() -> Bool {
    let owed = sent
    armed = false
    sent = false
    armedAt = nil
    return owed
  }

  /// Self-heal if macOS/RDP/VM dropped a Shift flagsChanged release event:
  /// when a keyDown arrives with Shift no longer physically held, clear stale
  /// armed/sent state and return `true` if a Shift_L release is owed to Rime.
  mutating func healIfShiftReleased(mods: RimeKeys.Mods) -> Bool {
    guard !mods.contains(.shift), (armed || sent) else { return false }
    return cancel()
  }

  mutating func flags(keyCode: UInt16, down: Bool, bare: Bool, chordCompleted: Bool, timestamp: TimeInterval? = nil) -> Step {
    if chordCompleted {
      let owed = sent
      armed = false
      sent = false
      armedAt = nil
      return owed ? .release : .drop
    }
    if keyCode == ShiftEnglish.leftShiftKeyCode && down && bare {
      armed = true
      sent = false
      armedAt = timestamp
      return .arm
    }
    if keyCode == ShiftEnglish.leftShiftKeyCode && !down && armed && bare {
      let start = armedAt
      armed = false
      sent = false
      armedAt = nil
      if let start = start, let now = timestamp, now >= start, (now - start) > Self.maxTapDuration {
        return .drop
      }
      return .tap
    }
    if keyCode == ShiftEnglish.leftShiftKeyCode && !down && sent {
      armed = false
      sent = false
      armedAt = nil
      return .release
    }
    if keyCode == ShiftEnglish.leftShiftKeyCode {
      armed = false
      armedAt = nil
      return .drop
    }
    if armed {
      armed = false
      armedAt = nil
      return .drop
    }
    return .idle
  }

  /// A real key. A bare Shift that is still armed must be pressed into the
  /// engine *before* the key, so the later release is "used" and does not commit.
  mutating func consumeKey(plain: Bool) -> Bool {
    let send = armed && plain
    if send { sent = true }
    armed = false
    armedAt = nil
    return send
  }
}
