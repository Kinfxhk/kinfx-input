import Foundation

/// AppKit screen coordinates (including negative display origins). No fallback to
/// the main screen: an off-desktop or malformed client rectangle must not leave
/// candidates at an unrelated application's origin.
enum CandidatePanelGeometry {
  static let gap: CGFloat = 4
  /// Minimum vertical exclusion height reserved for the active text line so
  /// above-line placement never covers text when a client reports a 0pt or
  /// tiny (e.g. 1–12pt) caret/baseline rectangle.
  static let minimumLineHeight: CGFloat = 24

  /// Expands zero- or undersized-height caret rectangles upward while keeping
  /// `minY` intact (so below-line placement is unchanged and above-line
  /// placement clears the full line of text). Invalid/negative/off-desktop
  /// rectangles are returned unchanged so `screen(for:in:)` still rejects them.
  static func normalizeCaret(_ caret: CGRect, fontLineHeight: CGFloat? = nil, in screens: [CGRect]) -> CGRect {
    guard finite(caret), caret.size.width >= 0, caret.size.height >= 0 else { return caret }
    let fontFloor: CGFloat = {
      guard let h = fontLineHeight, h.isFinite, h > 0 else { return 0 }
      return min(ceil(h), 120)
    }()
    let minHeight = max(minimumLineHeight, fontFloor)
    if caret.size.height == 0 {
      guard caret.origin != .zero else { return caret }
      let expanded = CGRect(x: caret.origin.x, y: caret.origin.y, width: caret.size.width, height: minHeight)
      let validScreens = screens.filter { finite($0) && $0.width > 0 && $0.height > 0 }
      guard validScreens.contains(where: { $0.intersects(expanded.insetBy(dx: -2, dy: -2)) }) else {
        return caret
      }
      return expanded
    }
    if caret.size.height < minHeight {
      return CGRect(x: caret.origin.x, y: caret.origin.y, width: caret.size.width, height: minHeight)
    }
    return caret
  }

  static func screen(for caret: CGRect, in screens: [CGRect]) -> CGRect? {
    guard finite(caret), caret.size.width >= 0, caret.size.height > 0 else { return nil }
    let validScreens = screens.filter { finite($0) && $0.width > 0 && $0.height > 0 }
    let line = CGRect(x: caret.minX, y: caret.minY, width: max(1, caret.width), height: caret.height)
    var best: CGRect?
    var area: CGFloat = 0
    for screen in validScreens {
      let overlap = screen.intersection(line)
      let candidateArea = overlap.isNull ? 0 : overlap.width * overlap.height
      if candidateArea > area { best = screen; area = candidateArea }
    }
    if best == nil && caret.width == 0 {
      var bestOverlap: CGFloat = 0
      for screen in validScreens where caret.maxY > screen.minY && caret.minY < screen.maxY {
        let vOverlap = min(caret.maxY, screen.maxY) - max(caret.minY, screen.minY)
        let hitsMinX = caret.minX >= screen.minX && caret.minX < screen.maxX
        let hitsMaxX = caret.minX == screen.maxX && !validScreens.contains { $0 != screen && $0.minX == caret.minX }
        if (hitsMinX || hitsMaxX) && vOverlap > bestOverlap {
          best = screen
          bestOverlap = vOverlap
        }
      }
    }
    return best
  }

  static func frame(caret: CGRect, size: CGSize, screen: CGRect, preferAbove: Bool? = nil) -> CGRect? {
    guard finite(caret), finite(screen), size.width.isFinite, size.height.isFinite,
          size.width > 0, size.height > 0,
          size.width <= screen.width, size.height <= screen.height else { return nil }
    let x = min(max(caret.minX, screen.minX), screen.maxX - size.width)
    let y = min(max(caret.minY, screen.minY), screen.maxY - size.height)
    // Prefer below then above (or keep locked above side across page turns to prevent
    // vertical jitter), without ever clamping a window back onto the active line.
    let below = CGPoint(x: x, y: floor(caret.minY - gap) - size.height)
    let above = CGPoint(x: x, y: ceil(caret.maxY + gap))
    let origins = (preferAbove == true)
      ? [above, below, CGPoint(x: ceil(caret.maxX + gap), y: y), CGPoint(x: floor(caret.minX - gap) - size.width, y: y)]
      : [below, above, CGPoint(x: ceil(caret.maxX + gap), y: y), CGPoint(x: floor(caret.minX - gap) - size.width, y: y)]
    let exclusion = caret.insetBy(dx: -gap, dy: -gap)
    // Strict separation avoids treating floating-point edge contact as overlap.
    return origins.map { CGRect(origin: $0, size: size) }.first { panel in
      screen.contains(panel) && (panel.maxY <= caret.minY - gap || panel.minY >= caret.maxY + gap ||
        panel.maxX <= exclusion.minX || panel.minX >= exclusion.maxX)
    }
  }

  private static func finite(_ r: CGRect) -> Bool {
    [r.origin.x, r.origin.y, r.size.width, r.size.height, r.maxX, r.maxY].allSatisfy { $0.isFinite }
  }
}
