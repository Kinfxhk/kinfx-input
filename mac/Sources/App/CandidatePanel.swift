import Cocoa

// Candidates stay in a nonactivating vibrancy panel so clicks never steal focus
// from the app being typed into. Row and pager subviews are pooled across updates
// for zero-allocation keystroke rendering and cleaned up on hide().
final class CandidatePanel {
  private let window: NSPanel
  private let surface: PanelSurfaceView
  private let font: NSFont
  private let commentFont: NSFont
  private var observers: [(NotificationCenter, NSObjectProtocol)] = []
  private var refreshTimer: Timer?
  private var currentOwner: ObjectIdentifier?
  private var onSelect: ((Int) -> Void)?
  private var lockedAbove: Bool?
  private var lockedCaretY: CGFloat?
  private var widthCache: [String: CGFloat] = [:]

  // Pooled views reused across keystrokes (only active items stay attached to surface).
  private var rowPool: [RowSlot] = []
  private let pagerHairline = Hairline(frame: .zero)
  private let pagerPrevLabel = NSTextField(labelWithString: "◀")
  private let pagerPageLabel = NSTextField(labelWithString: "")
  private let pagerNextLabel = NSTextField(labelWithString: "▶")
  private let pagerPrevTarget = ClickTarget(frame: .zero)
  private let pagerNextTarget = ClickTarget(frame: .zero)

  init() {
    font = Self.makeCandidateFont(size: 18)
    commentFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 30),
                     styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    window.level = .popUpMenu
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
    window.ignoresMouseEvents = false
    window.hidesOnDeactivate = false
    window.hasShadow = true
    window.isOpaque = false
    window.backgroundColor = .clear

    surface = PanelSurfaceView(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
    window.contentView = surface

    configurePagerViews()

    // IMK normally hides on deactivateServer. These process-wide safety nets
    // dismiss only the UI if an app/session transition arrives first; they must
    // never commit, clear or retarget the controller's composition.
    let workspace = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.didActivateApplicationNotification,
                 NSWorkspace.sessionDidResignActiveNotification,
                 NSWorkspace.willSleepNotification,
                 NSWorkspace.screensDidSleepNotification] {
      observers.append((workspace, workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        self?.hide()
      }))
    }
    let center = NotificationCenter.default
    observers.append((center, center.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                object: nil, queue: .main) { [weak self] _ in self?.hide() }))
  }

  deinit {
    refreshTimer?.invalidate()
    for (center, token) in observers { center.removeObserver(token) }
  }

  private static func makeCandidateFont(size: CGFloat) -> NSFont {
    let base = NSFont(name: "PingFang HK", size: size) ?? .systemFont(ofSize: size)
    let fallbacks = ["PingFang TC", "Hiragino Sans CNS", "Songti TC", "STHeiti"].map {
      NSFontDescriptor(fontAttributes: [.name: $0])
    }
    let desc = base.fontDescriptor.addingAttributes([.cascadeList: fallbacks])
    return NSFont(descriptor: desc, size: size) ?? base
  }

  private func configurePagerViews() {
    pagerPrevLabel.font = font
    pagerPrevLabel.alignment = .center
    pagerPrevLabel.toolTip = "上一頁"
    pagerPageLabel.font = font
    pagerPageLabel.textColor = .secondaryLabelColor
    pagerPageLabel.alignment = .center
    pagerNextLabel.font = font
    pagerNextLabel.alignment = .center
    pagerNextLabel.toolTip = "下一頁"
    pagerPrevTarget.toolTip = "上一頁"
    pagerNextTarget.toolTip = "下一頁"
  }

  func owns(_ owner: ObjectIdentifier) -> Bool {
    window.isVisible && currentOwner == owner
  }

  private func measure(_ text: String, font f: NSFont) -> CGFloat {
    if f === font, text.count <= 4, let cached = widthCache[text] {
      return cached
    }
    let w = ceil((text as NSString).size(withAttributes: [.font: f]).width)
    if f === font, text.count <= 4 {
      if widthCache.count > 2048 { widthCache.removeAll(keepingCapacity: true) }
      widthCache[text] = w
    }
    return w
  }

  private static func sanitize(_ s: String) -> String {
    guard s.contains("\n") || s.contains("\r") || s.contains("\t") else { return s }
    return s.replacingOccurrences(of: "\r\n", with: "↵")
      .replacingOccurrences(of: "\n", with: "↵")
      .replacingOccurrences(of: "\r", with: "↵")
      .replacingOccurrences(of: "\t", with: "⇥")
  }

  private struct Layout {
    let frame: NSRect
    let size: NSSize
    let items: [(text: String, comment: String)]
    let useVertical: Bool
    let rowHeight: CGFloat
    let indexWidth: CGFloat
    let widths: [CGFloat]
    let showPager: Bool
    let pageLabel: String
    let pageLabelWidth: CGFloat
  }

  private func layout(for v: RimeView, caret rawCaret: NSRect, vertical: Bool, preferAbove: Bool?) -> Layout? {
    let screens = NSScreen.screens.map(\.visibleFrame)
    guard !v.candidates.isEmpty,
          CandidatePanelGeometry.screen(for: rawCaret, in: screens) != nil else {
      return nil
    }
    let caret = CandidatePanelGeometry.normalizeCaret(rawCaret, in: screens)
    guard let screen = CandidatePanelGeometry.screen(for: caret, in: screens) else {
      return nil
    }
    let items: [(text: String, comment: String)] = v.candidates.map {
      (text: Self.sanitize($0.text), comment: Self.sanitize($0.comment))
    }
    let rowHeight = ceil(font.ascender - font.descender + font.leading) + 4
    let indexWidth = measure("\(v.candidates.count). ", font: font) + 4
    let widths: [CGFloat] = items.map { item in
      let tw = measure(item.text, font: font)
      let cw = item.comment.isEmpty ? 0 : (6 + measure(item.comment, font: commentFont))
      return tw + cw + indexWidth + 14
    }
    let maxWidth = min(600, screen.width)
    let showPager = v.pageNo > 0 || !v.isLastPage
    let pagerExtra: CGFloat = showPager ? rowHeight + 8 : 0
    let pageLabel = "第 \(v.pageNo + 1) 頁"
    let pageLabelWidth = measure(pageLabel, font: font)
    let pagerWidth = 28 + 8 + pageLabelWidth + 8 + 28
    let contentWidth = useVerticalWidth(vertical: vertical, widths: widths, maxWidth: maxWidth)
    let useVertical = contentWidth.vertical
    let inner = max(contentWidth.width, showPager ? pagerWidth : 0)
    let size = NSSize(width: min(maxWidth, inner + 16),
                      height: (useVertical ? CGFloat(items.count) : 1) * rowHeight + 10 + pagerExtra)
    guard size.width > indexWidth + 28,
          let frame = CandidatePanelGeometry.frame(caret: caret, size: size, screen: screen, preferAbove: preferAbove) else {
      return nil
    }
    return Layout(frame: frame, size: size, items: items, useVertical: useVertical, rowHeight: rowHeight,
                  indexWidth: indexWidth, widths: widths, showPager: showPager,
                  pageLabel: pageLabel, pageLabelWidth: pageLabelWidth)
  }

  private func slot(at index: Int) -> RowSlot {
    while rowPool.count <= index {
      rowPool.append(RowSlot(font: font))
    }
    return rowPool[index]
  }

  // A long horizontal row falls back to vertical; each shortcut has its own
  // nontruncated label. Only candidate text is ellipsized, never its index.
  func show(_ v: RimeView, below caret: NSRect, vertical: Bool,
            owner: ObjectIdentifier? = nil, refreshCaret: (() -> NSRect?)? = nil,
            onSelect: ((Int) -> Void)? = nil, onPage: ((Bool) -> Void)? = nil) {
    guard !v.candidates.isEmpty else {
      hide(owner: owner); return
    }
    let sameCaretLine = window.isVisible && currentOwner == owner
      && lockedCaretY.map { abs($0 - caret.minY) < 2 } == true
    let preferAbove = sameCaretLine ? lockedAbove : nil

    guard let layout = layout(for: v, caret: caret, vertical: vertical, preferAbove: preferAbove) else {
      if let owner = owner, let current = currentOwner, owner != current { return }
      hide(owner: owner)
      if let refreshCaret = refreshCaret {
        currentOwner = owner
        var attempts = 0
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] timer in
          guard let self = self, self.refreshTimer === timer else { return }
          attempts += 1
          let updated = refreshCaret()
          guard self.refreshTimer === timer else { return }
          if let updated = updated,
             self.layout(for: v, caret: updated, vertical: vertical, preferAbove: nil) != nil {
            self.show(v, below: updated, vertical: vertical, owner: owner,
                      refreshCaret: refreshCaret, onSelect: onSelect, onPage: onPage)
            return
          }
          // Cap unplaceable retries so a permanently broken client cannot spin CPU forever.
          if attempts >= 25 {
            self.hide(owner: owner)
          }
        }
        timer.tolerance = 0.025
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
      }
      return
    }

    let size = layout.size
    let useVertical = layout.useVertical
    let rowHeight = layout.rowHeight
    let indexWidth = layout.indexWidth
    let pagerExtra: CGFloat = layout.showPager ? rowHeight + 8 : 0
    self.onSelect = onSelect
    // Queued wheel events must carry the original controller and menu generation.
    surface.onScrollPage = onPage

    surface.frame = NSRect(origin: .zero, size: size)
    surface.refreshBorderColor()

    var x: CGFloat = 8
    for (i, item) in layout.items.enumerated() {
      let rowSlot = slot(at: i)
      let y = useVertical ? size.height - 5 - CGFloat(i + 1) * rowHeight : 5 + pagerExtra
      let width = useVertical ? size.width - 16 : layout.widths[i]
      let rowFrame = NSRect(x: useVertical ? 4 : max(2, x - 4), y: y,
                            width: useVertical ? max(0, size.width - 8) : width + 4, height: rowHeight)
      let isSelected = (i == v.highlighted)

      rowSlot.highlight.frame = rowFrame
      rowSlot.highlight.isSelected = isSelected
      rowSlot.highlight.isHovered = false

      rowSlot.indexLabel.stringValue = "\(i + 1)."
      rowSlot.indexLabel.textColor = isSelected ? .controlAccentColor : .secondaryLabelColor
      rowSlot.indexLabel.frame = NSRect(x: x, y: y, width: indexWidth, height: rowHeight)

      let textColor: NSColor = isSelected ? .controlAccentColor : .labelColor
      if item.comment.isEmpty {
        rowSlot.textLabel.textColor = textColor
        rowSlot.textLabel.stringValue = item.text
      } else {
        let attr = NSMutableAttributedString(
          string: item.text,
          attributes: [.font: font, .foregroundColor: textColor]
        )
        attr.append(NSAttributedString(
          string: " " + item.comment,
          attributes: [.font: commentFont, .foregroundColor: NSColor.secondaryLabelColor]
        ))
        rowSlot.textLabel.attributedStringValue = attr
      }
      let tip = v.candidates[i].text + v.candidates[i].comment
      rowSlot.textLabel.toolTip = tip
      rowSlot.textLabel.frame = NSRect(x: x + indexWidth, y: y, width: max(0, width - indexWidth), height: rowHeight)

      rowSlot.clickTarget.frame = NSRect(x: useVertical ? 0 : max(0, x - 4), y: y,
                                         width: useVertical ? size.width : width + 8, height: rowHeight)
      rowSlot.clickTarget.toolTip = tip
      rowSlot.clickTarget.setAccessibilityLabel("第 \(i + 1) 項，\(item.text)")
      let select = onSelect
      rowSlot.clickTarget.action = { select?(i) }
      rowSlot.clickTarget.onHover = { [weak hl = rowSlot.highlight] inside in
        hl?.isHovered = inside
      }
      rowSlot.attach(to: surface)

      if !useVertical { x += width }
    }

    // Detach unused pooled rows so subviews and hit-testing contain only live candidates.
    if rowPool.count > layout.items.count {
      for i in layout.items.count..<rowPool.count {
        rowPool[i].detach()
      }
    }

    if layout.showPager {
      updatePager(layout.pageLabel, labelWidth: layout.pageLabelWidth, activePrev: v.pageNo > 0,
                  activeNext: !v.isLastPage, width: size.width, rowHeight: rowHeight)
    } else {
      detachPager()
    }

    currentOwner = owner
    let normalizedCaret = CandidatePanelGeometry.normalizeCaret(caret, in: NSScreen.screens.map(\.visibleFrame))
    lockedAbove = layout.frame.minY >= normalizedCaret.maxY
    lockedCaretY = normalizedCaret.minY
    window.ignoresMouseEvents = false
    window.setFrame(layout.frame, display: true)
    window.orderFront(nil)
    refreshTimer?.invalidate()
    refreshTimer = nil
    if let refreshCaret = refreshCaret {
      var lastCaret = normalizedCaret
      // Query only the same active IMK client while candidates are visible.
      // No global keyboard/mouse/clipboard monitor and no engine/marked-text work.
      let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] timer in
        guard let self = self, self.refreshTimer === timer else { return }
        let rawUpdated = refreshCaret()
        // The client query may reenter show/hide. A cancelled timer must not
        // apply its result to the replacement presentation, even for one owner.
        guard self.refreshTimer === timer else { return }
        let screens = NSScreen.screens.map(\.visibleFrame)
        guard self.window.isVisible, let rawUpdated = rawUpdated,
              CandidatePanelGeometry.screen(for: rawUpdated, in: screens) != nil else {
          self.hide(); return
        }
        let updated = CandidatePanelGeometry.normalizeCaret(rawUpdated, in: screens)
        let sameLine = self.lockedCaretY.map { abs($0 - updated.minY) < 2 } == true
        let prefer = sameLine ? self.lockedAbove : nil
        guard let screen = CandidatePanelGeometry.screen(for: updated, in: screens),
              let frame = CandidatePanelGeometry.frame(caret: updated, size: self.window.frame.size, screen: screen,
                                                       preferAbove: prefer) else {
          self.hide(); return
        }
        if updated != lastCaret {
          self.window.setFrame(frame, display: true)
          self.lockedAbove = frame.minY >= updated.maxY
          self.lockedCaretY = updated.minY
          lastCaret = updated
        }
      }
      timer.tolerance = 0.025
      RunLoop.main.add(timer, forMode: .common)
      refreshTimer = timer
    }
  }

  private func useVerticalWidth(vertical: Bool, widths: [CGFloat], maxWidth: CGFloat) -> (vertical: Bool, width: CGFloat) {
    let horizontal = widths.reduce(0, +)
    let useVertical = vertical || horizontal + 16 > maxWidth
    return (useVertical, useVertical ? (widths.max() ?? 0) : horizontal)
  }

  private func updatePager(_ label: String, labelWidth: CGFloat, activePrev: Bool, activeNext: Bool,
                           width: CGFloat, rowHeight: CGFloat) {
    let footerH = rowHeight + 8
    pagerHairline.frame = NSRect(x: 8, y: footerH - 1, width: max(0, width - 16), height: 1)
    if pagerHairline.superview !== surface { surface.addSubview(pagerHairline) }

    let arrowW: CGFloat = 28
    let group = arrowW + 8 + labelWidth + 8 + arrowW
    var gx = max(8, (width - group) / 2)

    let prevFrame = NSRect(x: gx, y: 4, width: arrowW, height: rowHeight)
    pagerPrevLabel.frame = prevFrame
    pagerPrevLabel.textColor = activePrev ? .labelColor : .tertiaryLabelColor
    if pagerPrevLabel.superview !== surface { surface.addSubview(pagerPrevLabel) }
    if activePrev {
      let page = surface.onScrollPage
      pagerPrevTarget.frame = prevFrame
      pagerPrevTarget.action = { page?(false) }
      if pagerPrevTarget.superview !== surface { surface.addSubview(pagerPrevTarget) }
    } else {
      pagerPrevTarget.action = nil
      pagerPrevTarget.removeFromSuperview()
    }

    gx += arrowW + 8
    pagerPageLabel.stringValue = label
    pagerPageLabel.frame = NSRect(x: gx, y: 4, width: labelWidth, height: rowHeight)
    if pagerPageLabel.superview !== surface { surface.addSubview(pagerPageLabel) }

    gx += labelWidth + 8
    let nextFrame = NSRect(x: gx, y: 4, width: arrowW, height: rowHeight)
    pagerNextLabel.frame = nextFrame
    pagerNextLabel.textColor = activeNext ? .labelColor : .tertiaryLabelColor
    if pagerNextLabel.superview !== surface { surface.addSubview(pagerNextLabel) }
    if activeNext {
      let page = surface.onScrollPage
      pagerNextTarget.frame = nextFrame
      pagerNextTarget.action = { page?(true) }
      if pagerNextTarget.superview !== surface { surface.addSubview(pagerNextTarget) }
    } else {
      pagerNextTarget.action = nil
      pagerNextTarget.removeFromSuperview()
    }
  }

  private func detachPager() {
    pagerPrevTarget.action = nil
    pagerNextTarget.action = nil
    pagerHairline.removeFromSuperview()
    pagerPrevLabel.removeFromSuperview()
    pagerPrevTarget.removeFromSuperview()
    pagerPageLabel.removeFromSuperview()
    pagerNextLabel.removeFromSuperview()
    pagerNextTarget.removeFromSuperview()
  }

  // No owner means a process-wide dismissal (workspace/sleep/screen changes).
  // A controller may dismiss only the presentation it still owns.
  func hide(owner: ObjectIdentifier? = nil) {
    guard owner == nil || owner == currentOwner else { return }
    refreshTimer?.invalidate()
    refreshTimer = nil
    currentOwner = nil
    lockedAbove = nil
    lockedCaretY = nil
    onSelect = nil
    surface.onScrollPage = nil
    for slot in rowPool {
      slot.clearCallbacks()
    }
    pagerPrevTarget.action = nil
    pagerNextTarget.action = nil
    window.orderOut(nil)
  }

  /// Releases non-essential cached glyph measurements under system memory pressure.
  func trimMemory() {
    widthCache.removeAll(keepingCapacity: false)
  }
}

private final class RowSlot {
  let highlight = RowHighlightView(frame: .zero)
  let indexLabel: NSTextField
  let textLabel: NSTextField
  let clickTarget = ClickTarget(frame: .zero)

  init(font: NSFont) {
    indexLabel = NSTextField(labelWithString: "")
    indexLabel.font = font
    indexLabel.textColor = .secondaryLabelColor
    textLabel = NSTextField(labelWithString: "")
    textLabel.font = font
    textLabel.lineBreakMode = .byTruncatingTail
    textLabel.maximumNumberOfLines = 1
    clickTarget.setAccessibilityRole(.button)
  }

  func attach(to parent: NSView) {
    if highlight.superview !== parent { parent.addSubview(highlight) }
    if indexLabel.superview !== parent { parent.addSubview(indexLabel) }
    if textLabel.superview !== parent { parent.addSubview(textLabel) }
    if clickTarget.superview !== parent { parent.addSubview(clickTarget) }
  }

  func clearCallbacks() {
    clickTarget.action = nil
    clickTarget.onHover = nil
    highlight.isHovered = false
  }

  func detach() {
    clearCallbacks()
    highlight.removeFromSuperview()
    indexLabel.removeFromSuperview()
    textLabel.removeFromSuperview()
    clickTarget.removeFromSuperview()
  }
}

private final class PanelSurfaceView: NSVisualEffectView {
  var onScrollPage: ((Bool) -> Void)?
  private var lastScrollTime: TimeInterval = 0

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    material = .popover
    blendingMode = .behindWindow
    state = .active
    wantsLayer = true
    layer?.cornerRadius = 10
    layer?.masksToBounds = true
    layer?.borderWidth = 0.5
    refreshBorderColor()
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    refreshBorderColor()
  }

  func refreshBorderColor() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.borderColor = NSColor.separatorColor.cgColor
    }
  }

  override func scrollWheel(with event: NSEvent) {
    let dy = event.scrollingDeltaY
    guard abs(dy) >= 2 else { return }
    let now = event.timestamp
    guard now - lastScrollTime >= 0.12 else { return }
    lastScrollTime = now
    // Natural scrolling: positive delta or downward scroll turns to next/prev page.
    let down = event.isDirectionInvertedFromDevice ? (dy > 0) : (dy < 0)
    let fire = onScrollPage
    DispatchQueue.main.async { fire?(down) }
  }
}

private final class RowHighlightView: NSView {
  var isSelected: Bool = false { didSet { if oldValue != isSelected { needsDisplay = true } } }
  var isHovered: Bool = false { didSet { if oldValue != isHovered { needsDisplay = true } } }

  override func draw(_ dirtyRect: NSRect) {
    guard isSelected || isHovered else { return }
    let color = isSelected
      ? NSColor.controlAccentColor.withAlphaComponent(0.14)
      : NSColor.labelColor.withAlphaComponent(0.06)
    color.setFill()
    NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
  }
}

private final class ClickTarget: NSView {
  var action: (() -> Void)?
  var onHover: ((Bool) -> Void)?
  private var tracking: NSTrackingArea?

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let existing = tracking { removeTrackingArea(existing) }
    let area = NSTrackingArea(rect: .zero,
                              options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                              owner: self, userInfo: nil)
    addTrackingArea(area)
    tracking = area
  }

  override func mouseEntered(with event: NSEvent) { onHover?(true) }
  override func mouseExited(with event: NSEvent) { onHover?(false) }

  // The panel is nonactivating and never key. Without this, AppKit eats the
  // click that would have activated a normal window and the row never sees it.
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) {
    let fire = action
    // Replacing the panel's contentView inside mouseDown frees this view
    // before AppKit finishes the event. Fire after mouseDown returns.
    DispatchQueue.main.async { fire?() }
  }
}

private final class Hairline: NSView {
  override func draw(_ dirtyRect: NSRect) {
    NSColor.separatorColor.setFill()
    dirtyRect.fill()
  }
}
