import Cocoa

// About / help / donate text comes from app-info.json (shared by every shell).
struct AppInfo {
  var version = "0.1.5"
  var about = ""
  var help: [String] = []
  var donateURL = ""   // legacy single link; unused when donate_links is set
  var donateLinks: [(label: String, url: URL)] = []
  var license = ""

  static func load(_ path: String) -> AppInfo {
    var i = AppInfo()
    guard let d = FileManager.default.contents(atPath: path),
          let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return i }
    i.version = o["version"] as? String ?? i.version
    i.about = o["about"] as? String ?? ""
    i.help = o["help"] as? [String] ?? []
    i.donateURL = (o["donate_url"] as? String ?? "").trimmingCharacters(in: .whitespaces)
    if let rows = o["donate_links"] as? [[String: Any]] {
      i.donateLinks = rows.compactMap { row in
        guard let label = row["label"] as? String,
              let raw = (row["url"] as? String)?.trimmingCharacters(in: .whitespaces),
              let u = URL(string: raw),
              ["https", "http"].contains(u.scheme?.lowercased() ?? "") else { return nil }
        return (label, u)
      }
    }
    i.license = o["license"] as? String ?? ""
    return i
  }

  // Only http(s) URLs open; anything else counts as not set.
  var donateLink: URL? {
    guard let u = URL(string: donateURL), ["https", "http"].contains(u.scheme?.lowercased() ?? "") else { return nil }
    return u
  }

  static var shared = AppInfo.load(Bundle.main.resourcePath! + "/app-info.json")
  private static var activePanel: InfoPanel?

  fileprivate static func clearPanel(_ panel: InfoPanel) {
    if activePanel === panel { activePanel = nil }
  }

  private static func present(title: String, message: String, buttons: [String] = ["好"], onButton: ((Int) -> Void)? = nil) {
    activePanel?.close()
    let panel = InfoPanel(title: title, message: message, buttons: buttons, onButton: onButton)
    activePanel = panel
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
  }

  static func showAbout() {
    present(
      title: "KINFX Input \(shared.version)",
      message: shared.about + (shared.license.isEmpty ? "" : "\n\n授權：\(shared.license)")
    )
  }

  static func showHelp() {
    present(
      title: "KINFX Input 說明",
      message: shared.help.map { "• " + $0 }.joined(separator: "\n")
    )
  }

  static func openDonate() {
    let links = shared.donateLinks
    if links.isEmpty {
      if let u = shared.donateLink { NSWorkspace.shared.open(u); return }
      present(title: "支持", message: "支持連結尚未設定。")
      return
    }
    if links.count == 1 { NSWorkspace.shared.open(links[0].url); return }
    present(title: "支持", message: "揀一個：", buttons: links.map(\.label) + ["取消"]) { i in
      if i >= 0 && i < links.count { NSWorkspace.shared.open(links[i].url) }
    }
  }
}

private final class InfoPanel: NSPanel, NSWindowDelegate {
  private var onButton: ((Int) -> Void)?

  init(title: String, message: String, buttons: [String], onButton: ((Int) -> Void)? = nil) {
    self.onButton = onButton
    super.init(contentRect: NSRect(x: 0, y: 0, width: 360, height: 10),
               styleMask: [.titled, .closable], backing: .buffered, defer: false)
    self.title = title
    isReleasedWhenClosed = false
    delegate = self

    let heading = NSTextField(labelWithString: title)
    heading.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
    let body = NSTextField(wrappingLabelWithString: message)
    body.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    body.preferredMaxLayoutWidth = 340

    let actions = NSStackView()
    actions.orientation = .horizontal
    actions.spacing = 8
    for (index, label) in buttons.enumerated() {
      let button = NSButton(title: label, target: self, action: #selector(pressed(_:)))
      button.tag = index
      if index == 0 { button.keyEquivalent = "\r" }
      if label == "取消" { button.keyEquivalent = "\u{1b}" }
      actions.addArrangedSubview(button)
    }

    let stack = NSStackView(views: [heading, body, actions])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 12
    stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
    contentView = stack
    setContentSize(stack.fittingSize)
    center()
  }

  @objc private func pressed(_ sender: NSButton) {
    let tag = sender.tag
    let callback = onButton
    onButton = nil
    close()
    callback?(tag)
  }

  func windowWillClose(_ notification: Notification) {
    onButton = nil
    AppInfo.clearPanel(self)
  }
}
