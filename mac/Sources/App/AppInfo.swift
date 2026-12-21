import Cocoa

// About / help / licenses / (direct-only) donate text comes from app-info.json.
struct AppInfo {
  var version = "0.1.15"
  var build = ""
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
    if let b = o["build"] as? Int {
      i.build = String(b)
    } else if let b = o["build"] as? String {
      i.build = b
    }
    i.about = o["about"] as? String ?? ""
    if let macHelp = o["help_mac"] as? [String], !macHelp.isEmpty {
      i.help = macHelp
    } else {
      i.help = o["help"] as? [String] ?? []
    }
    #if !KINFX_STORE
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
    #endif
    i.license = o["license"] as? String ?? ""
    return i
  }

  // Only http(s) URLs open; anything else counts as not set.
  var donateLink: URL? {
    #if KINFX_STORE
    return nil
    #else
    guard let u = URL(string: donateURL), ["https", "http"].contains(u.scheme?.lowercased() ?? "") else { return nil }
    return u
    #endif
  }

  static var shared = AppInfo.load((Bundle.main.resourcePath ?? "") + "/app-info.json")
  private static var activePanel: InfoPanel?
  private static var licensePanel: LicensePanel?

  fileprivate static func clearPanel(_ panel: InfoPanel) {
    if activePanel === panel { activePanel = nil }
  }

  fileprivate static func clearLicensePanel(_ panel: LicensePanel) {
    if licensePanel === panel { licensePanel = nil }
  }

  private static func present(title: String, message: String, buttons: [String] = ["好"], onButton: ((Int) -> Void)? = nil) {
    activePanel?.close()
    let panel = InfoPanel(title: title, message: message, buttons: buttons, onButton: onButton)
    activePanel = panel
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
  }

  static func showAbout() {
    let buildSuffix = shared.build.isEmpty ? "" : " (\(shared.build))"
    let privacy = "隱私聲明：100% 本機離線運作，不連網、不收集或上傳任何輸入內容。"
    var parts = [shared.about, privacy]
    if !shared.license.isEmpty {
      parts.append("授權：\(shared.license)")
    }
    present(
      title: "KINFX Input \(shared.version)\(buildSuffix)",
      message: parts.filter { !$0.isEmpty }.joined(separator: "\n\n"),
      buttons: ["好", "開源授權…"]
    ) { idx in
      if idx == 1 { showLicenses() }
    }
  }

  static func showLicenses() {
    licensePanel?.close()
    let text = loadBundledLicenses()
    let panel = LicensePanel(title: "KINFX Input 開源授權與第三方聲明", content: text)
    licensePanel = panel
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
  }

  private static func loadBundledLicenses() -> String {
    let preferredOrder = [
      ("kinfx-ime-LICENSE.txt", "KINFX 原始碼授權 (MIT)"),
      ("kinfx-ime-NOTICE.txt", "第三方元件與詞庫聲明 (NOTICE)"),
      ("lexicon-NOTICE.txt", "詞庫與碼表授權詳情 (CC BY 4.0 / SCOWL / LGPL-3.0 / CC0)"),
      ("rime-quick-LGPL-3.0.txt", "GNU Lesser General Public License v3.0 (rime-quick / rime-cangjie / rime-essay)"),
    ]
    guard let resPath = Bundle.main.resourcePath else {
      return shared.license
    }
    let dir = resPath + "/Licenses"
    var sections: [String] = []
    var seen = Set<String>()
    for (file, heading) in preferredOrder {
      let path = dir + "/" + file
      if let body = try? String(contentsOfFile: path, encoding: .utf8), !body.isEmpty {
        sections.append("============================================================\n\(heading)\n============================================================\n\n\(body.trimmingCharacters(in: .whitespacesAndNewlines))")
        seen.insert(file)
      }
    }
    if let extras = try? FileManager.default.contentsOfDirectory(atPath: dir).sorted() {
      for file in extras where !seen.contains(file) && file.hasSuffix(".txt") {
        let path = dir + "/" + file
        if let body = try? String(contentsOfFile: path, encoding: .utf8), !body.isEmpty {
          sections.append("============================================================\n\(file)\n============================================================\n\n\(body.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
      }
    }
    if sections.isEmpty {
      return shared.license.isEmpty ? "MIT（引擎 librime 為 BSD-3-Clause）" : shared.license
    }
    return sections.joined(separator: "\n\n\n")
  }

  static func showHelp() {
    present(
      title: "KINFX Input 說明",
      message: shared.help.map { "• " + $0 }.joined(separator: "\n")
    )
  }

  static func openDonate() {
    #if KINFX_STORE
    return
    #else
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
    #endif
  }
}

private final class InfoPanel: NSPanel, NSWindowDelegate {
  private var onButton: ((Int) -> Void)?

  init(title: String, message: String, buttons: [String], onButton: ((Int) -> Void)? = nil) {
    self.onButton = onButton
    super.init(contentRect: NSRect(x: 0, y: 0, width: 400, height: 10),
               styleMask: [.titled, .closable], backing: .buffered, defer: false)
    self.title = title
    isReleasedWhenClosed = false
    delegate = self

    let heading = NSTextField(labelWithString: title)
    heading.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
    let body = NSTextField(wrappingLabelWithString: message)
    body.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    body.preferredMaxLayoutWidth = 380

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

private final class LicensePanel: NSPanel, NSWindowDelegate {
  init(title: String, content: String) {
    super.init(contentRect: NSRect(x: 0, y: 0, width: 580, height: 460),
               styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    self.title = title
    minSize = NSSize(width: 440, height: 320)
    isReleasedWhenClosed = false
    delegate = self

    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 540, height: 380))
    scroll.hasVerticalScroller = true
    scroll.borderType = .bezelBorder
    scroll.autoresizingMask = [.width, .height]

    let textView = NSTextView(frame: scroll.bounds)
    textView.isEditable = false
    textView.isSelectable = true
    textView.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
    textView.textContainerInset = NSSize(width: 10, height: 10)
    textView.string = content
    textView.autoresizingMask = [.width]
    scroll.documentView = textView

    let closeBtn = NSButton(title: "關閉", target: self, action: #selector(closeSelf))
    closeBtn.keyEquivalent = "\r"

    let root = NSView(frame: NSRect(x: 0, y: 0, width: 580, height: 460))
    scroll.translatesAutoresizingMaskIntoConstraints = false
    closeBtn.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(scroll)
    root.addSubview(closeBtn)
    NSLayoutConstraint.activate([
      scroll.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
      scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
      scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
      scroll.bottomAnchor.constraint(equalTo: closeBtn.topAnchor, constant: -12),
      closeBtn.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
      closeBtn.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
    ])
    contentView = root
    center()
  }

  @objc private func closeSelf() { close() }

  func windowWillClose(_ notification: Notification) {
    AppInfo.clearLicensePanel(self)
  }
}
