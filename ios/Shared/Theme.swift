import UIKit

enum Ink {
  static func tone(_ day: Int, _ night: Int) -> UIColor {
    UIColor { t in
      let c = t.userInterfaceStyle == .dark ? night : day
      return UIColor(
        red: CGFloat(c >> 16) / 255, green: CGFloat((c >> 8) & 255) / 255,
        blue: CGFloat(c & 255) / 255, alpha: 1)
    }
  }
  static let canvas = tone(0xF3F6F8, 0x0E141B), deck = tone(0xE1E7ED, 0x161E28),
    key = tone(0xFFFFFF, 0x2B3745), control = tone(0xC6D1DC, 0x202A36),
    text = tone(0x192C40, 0xF3F7FA), subtle = tone(0x617486, 0xAFBDCB),
    sea = tone(0x096C71, 0x64D9C8), strong = tone(0x0C6B71, 0x146965),
    selected = tone(0xC5EBE6, 0x214D50)
}
final class Cap: UIButton {
  override var isHighlighted: Bool {
    didSet {
      if UIAccessibility.isReduceMotionEnabled {
        alpha = isHighlighted ? 0.65 : 1
        return
      }
      if isHighlighted {
        transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
        alpha = 0.72
      } else {
        UIView.animate(
          withDuration: 0.085, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
          self.transform = .identity
          self.alpha = 1
        }
      }
    }
  }
}
