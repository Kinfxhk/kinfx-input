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

  /// X11 Shift_L press (mask 0) or release (`kReleaseMask`).
  static func leftShift(down: Bool) -> (Int32, Int32) {
    (0xffe1, down ? 0 : RimeKeys.release)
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

  mutating func reset() { down = 0; seen = 0; dirty = false }

  mutating func noteKey() { if seen != 0 { dirty = true } }

  /// True only on the release that finishes a bare Ctrl+Shift or Alt+Shift.
  mutating func noteModifier(keyCode: UInt16, down isDown: Bool) -> Bool {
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
/// cannot be reported to librime as a commit tap.
struct LeftShiftTracker {
  enum Step: Equatable { case idle, arm, tap, release, drop }
  private var armed = false
  private var sent = false

  mutating func reset() { armed = false; sent = false }

  /// `true` when blur/deactivate must send the owed Shift_L release (a key
  /// already used this Shift, so the release will not commit English).
  mutating func cancel() -> Bool {
    let owed = sent
    armed = false
    sent = false
    return owed
  }

  mutating func flags(keyCode: UInt16, down: Bool, bare: Bool, chordCompleted: Bool) -> Step {
    if chordCompleted {
      let owed = sent
      armed = false
      sent = false
      return owed ? .release : .drop
    }
    if keyCode == ShiftEnglish.leftShiftKeyCode && down && bare {
      armed = true
      sent = false
      return .arm
    }
    if keyCode == ShiftEnglish.leftShiftKeyCode && !down && armed && bare {
      armed = false
      sent = false
      return .tap
    }
    if keyCode == ShiftEnglish.leftShiftKeyCode && !down && sent {
      armed = false
      sent = false
      return .release
    }
    if keyCode == ShiftEnglish.leftShiftKeyCode {
      armed = false
      return .drop
    }
    if armed {
      armed = false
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
    return send
  }
}
