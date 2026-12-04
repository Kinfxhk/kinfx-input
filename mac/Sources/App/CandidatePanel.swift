import Cocoa

// Candidates stay in a nonactivating panel so a click never steals focus from
// the app being typed into. Mouse events are delivered (ignoresMouseEvents is
// false); acceptsFirstMouse on the hit views is what makes the first click
// land without activating this process.
final class CandidatePanel {
  private let window: NSPanel
  private let font = NSFont(name: "PingFang HK", size: 18) ?? .systemFont(ofSize: 18)
  private var observers: [(NotificationCenter, NSObjectProtocol)] = []
  private var refreshTimer: Timer?
  private var currentOwner: ObjectIdentifier?
  private var onSelect: ((Int) -> Void)?
  private var onPage: ((Bool) -> Void)?

  init() {
    window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 30),
                     styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    window.level = .popUpMenu
    window.ignoresMouseEvents = false
    window.hidesOnDeactivate = false
    window.hasShadow = true
    window.isOpaque = false
    window.backgroundColor = .windowBackgroundColor
    // IMK normally hides on deactivateServer. These process-wide safety nets
    // dismiss only the UI if an app/session transition arrives first; they must
    // never commit, clear or retarget the controller's composition.
    let workspace = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.didActivateApplicationNotification,
                 NSWorkspace.sessionDidResignActiveNotification,
                 NSWorkspace.willSleepNotification] {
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

  func owns(_ owner: ObjectIdentifier) -> Bool {
    window.isVisible && currentOwner == owner
  }

  // A long horizontal row falls back to vertical; each shortcut has its own
  // nontruncated label. Only candidate text is ellipsized, never its index.
  func show(_ v: RimeView, below caret: NSRect, vertical: Bool,
            owner: ObjectIdentifier? = nil, refreshCaret: (() -> NSRect?)? = nil,
            onSelect: ((Int) -> Void)? = nil, onPage: ((Bool) -> Void)? = nil) {
    guard !v.candidates.isEmpty,
          let screen = CandidatePanelGeometry.screen(for: caret, in: NSScreen.screens.map(\.visibleFrame)) else {
      hide(owner: owner); return
    }
    let texts = v.candidates.map { candidate in
      (candidate.text + candidate.comment).replacingOccurrences(of: "\r\n", with: "↵")
        .replacingOccurrences(of: "\n", with: "↵").replacingOccurrences(of: "\r", with: "↵")
        .replacingOccurrences(of: "\t", with: "⇥")
    }
    let rowHeight = ceil(font.ascender - font.descender + font.leading) + 4
    let indexWidth = ceil(("\(v.candidates.count). " as NSString).size(withAttributes: [.font: font]).width) + 4
    let widths = texts.map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) + indexWidth + 12 }
    let maxWidth = min(600, screen.width)
    let showPager = v.pageNo > 0 || !v.isLastPage
    let pagerExtra: CGFloat = showPager ? rowHeight + 8 : 0
    let pageLabel = "第 \(v.pageNo + 1) 頁"
    let pageLabelWidth = ceil((pageLabel as NSString).size(withAttributes: [.font: font]).width)
    let pagerWidth = 28 + 8 + pageLabelWidth + 8 + 28
    let contentWidth = useVerticalWidth(vertical: vertical, widths: widths, maxWidth: maxWidth)
    let useVertical = contentWidth.vertical
    let inner = max(contentWidth.width, showPager ? pagerWidth : 0)
    let size = NSSize(width: min(maxWidth, inner + 16),
                      height: (useVertical ? CGFloat(texts.count) : 1) * rowHeight + 10 + pagerExtra)
    guard size.width > indexWidth + 28,
          let frame = CandidatePanelGeometry.frame(caret: caret, size: size, screen: screen) else {
      hide(owner: owner); return
    }
    self.onSelect = onSelect
    self.onPage = onPage
    let content = NSView(frame: NSRect(origin: .zero, size: size))
    var x: CGFloat = 8
    for (i, text) in texts.enumerated() {
      let y = useVertical ? size.height - 5 - CGFloat(i + 1) * rowHeight : 5 + pagerExtra
      let width = useVertical ? size.width - 16 : widths[i]
      let index = NSTextField(labelWithString: "\(i + 1).")
      index.font = font
      index.textColor = .secondaryLabelColor
      index.frame = NSRect(x: x, y: y, width: indexWidth, height: rowHeight)
      let label = NSTextField(labelWithString: text)
      label.font = font
      label.textColor = i == v.highlighted ? .controlAccentColor : .labelColor
      label.lineBreakMode = .byTruncatingTail
      label.maximumNumberOfLines = 1
      label.toolTip = v.candidates[i].text + v.candidates[i].comment
      label.frame = NSRect(x: x + indexWidth, y: y, width: width - indexWidth, height: rowHeight)
      content.addSubview(index)
      content.addSubview(label)
      let select = onSelect
      let row = ClickTarget(frame: NSRect(x: useVertical ? 0 : max(0, x - 4), y: y,
                                          width: useVertical ? size.width : width + 8, height: rowHeight))
      row.action = { select?(i) }
      content.addSubview(row)
      if !useVertical { x += width }
    }
    if showPager { addPager(pageLabel, labelWidth: pageLabelWidth, activePrev: v.pageNo > 0,
                            activeNext: !v.isLastPage, width: size.width, rowHeight: rowHeight, to: content) }
    currentOwner = owner
    window.ignoresMouseEvents = false
    window.contentView = content
    window.setFrame(frame, display: true)
    window.orderFront(nil)
    refreshTimer?.invalidate()
    refreshTimer = nil
    if let refreshCaret = refreshCaret {
      var lastCaret = caret
      // Query only the same active IMK client while candidates are visible.
      // No global keyboard/mouse/clipboard monitor and no engine/marked-text work.
      let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] timer in
        guard let self = self, self.refreshTimer === timer else { return }
        let updated = refreshCaret()
        // The client query may reenter show/hide. A cancelled timer must not
        // apply its result to the replacement presentation, even for one owner.
        guard self.refreshTimer === timer else { return }
        guard self.window.isVisible, let updated = updated,
              let screen = CandidatePanelGeometry.screen(for: updated, in: NSScreen.screens.map(\.visibleFrame)),
              let frame = CandidatePanelGeometry.frame(caret: updated, size: self.window.frame.size, screen: screen) else {
          self.hide(); return
        }
        if updated != lastCaret {
          self.window.setFrame(frame, display: true)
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

  private func addPager(_ label: String, labelWidth: CGFloat, activePrev: Bool, activeNext: Bool,
                        width: CGFloat, rowHeight: CGFloat, to content: NSView) {
    let footerH = rowHeight + 8
    let line = Hairline(frame: NSRect(x: 8, y: footerH - 1, width: max(0, width - 16), height: 1))
    content.addSubview(line)
    let arrowW: CGFloat = 28
    let group = arrowW + 8 + labelWidth + 8 + arrowW
    var gx = max(8, (width - group) / 2)
    addArrow("◀", frame: NSRect(x: gx, y: 4, width: arrowW, height: rowHeight), enabled: activePrev, down: false, to: content)
    gx += arrowW + 8
    let page = NSTextField(labelWithString: label)
    page.font = font
    page.textColor = .secondaryLabelColor
    page.alignment = .center
    page.frame = NSRect(x: gx, y: 4, width: labelWidth, height: rowHeight)
    content.addSubview(page)
    gx += labelWidth + 8
    addArrow("▶", frame: NSRect(x: gx, y: 4, width: arrowW, height: rowHeight), enabled: activeNext, down: true, to: content)
  }

  private func addArrow(_ title: String, frame: NSRect, enabled: Bool, down: Bool, to content: NSView) {
    let label = NSTextField(labelWithString: title)
    label.font = font
    label.alignment = .center
    label.textColor = enabled ? .labelColor : .tertiaryLabelColor
    label.frame = frame
    label.toolTip = down ? "下一頁" : "上一頁"
    content.addSubview(label)
    guard enabled else { return }
    let page = onPage
    let hit = ClickTarget(frame: frame)
    hit.action = { page?(down) }
    content.addSubview(hit)
  }

  // No owner means a process-wide dismissal (workspace/sleep/screen changes).
  // A controller may dismiss only the presentation it still owns.
  func hide(owner: ObjectIdentifier? = nil) {
    guard owner == nil || owner == currentOwner else { return }
    refreshTimer?.invalidate()
    refreshTimer = nil
    currentOwner = nil
    onSelect = nil
    onPage = nil
    window.orderOut(nil)
  }
}

private final class ClickTarget: NSView {
  var action: (() -> Void)?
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
