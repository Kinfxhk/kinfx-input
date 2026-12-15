import UIKit

final class Board: UIView {
  var insert: (String) -> Void = { _ in }, erase: () -> Void = {}, move: (Int) -> Void = { _ in },
    switchSystem: () -> Void = {}
  var vertical: (Int) -> Void = { _ in }, marked: ((String) -> Void)?
  var needsSwitch = false
  var bindSwitch: ((UIButton) -> Void)?
  private let q = Quick(
    (try? String(
      contentsOf: Bundle.main.url(forResource: "kinfx_quick.dict", withExtension: "yaml")!,
      encoding: .utf8)) ?? "")

  private var english = false, shift = 0, symbols = 0, emoji = false, group = 0, expanded = false,
    numeric = false
  private var digits: Bool { UserDefaults.standard.bool(forKey: "numberRow") }
  private var firstLetter: Int { rows.count == 6 ? 2 : 1 }
  var dismiss: () -> Void = {}
  var resize: (CGFloat) -> Void = { _ in } { didSet { resize(rows.count == 6 ? 322 : 268) } }
  private var panel: Preferences?
  private var palette = Palette.presets[Palette.index]
  private var dragged = false
  private func showOptions() {
    panel?.removeFromSuperview()
    let pane = Preferences(
      close: { [weak self] in self?.build() },
      update: { [weak self] in
        self?.build()
        self?.showOptions()
      })
    panel = pane
    addSubview(pane)
    setNeedsLayout()
  }
  private var lastShift = 0.0
  private var keys = [UIButton](), slots = [UIButton](), space: UIButton?
  private var popup = UILabel(), timer: Timer?, held = false, origin = CGPoint.zero,
    current = CGPoint.zero, pending = "", choice = 1
  private var grid: UIScrollView?
  private let abc = "abcdefghijklmnopqrstuvwxyz",
    roots = Array("日月金木水火土竹戈十大中一弓人心手口尸廿山女田難卜重")
  private let language = "🌐"
  override init(frame: CGRect) {
    super.init(frame: frame)
    if let url = Bundle.main.url(forResource: "kinfx_assoc.dict", withExtension: "yaml"),
      let data = try? Data(contentsOf: url, options: .mappedIfSafe)
    {
      q.loadAssociations(data)
    }
    backgroundColor = palette.deck
    isMultipleTouchEnabled = true
    reset()
  }
  required init?(coder: NSCoder) { fatalError() }
  func reset() {
    stop()
    q.flush()
    english = false
    shift = 0
    symbols = 0
    emoji = false
    expanded = false
    numeric = false
    build()
  }
  func configure(_ type: UIKeyboardType) {
    reset()
    numeric = [.numberPad, .decimalPad, .asciiCapableNumberPad].contains(type)
    english = numeric || [.URL, .emailAddress, .asciiCapable].contains(type)
    build()
  }
  private var rows: [[UIButton]] = []
  private func row(_ ids: [String]) {
    var line = [UIButton]()
    for id in ids {
      let b = Cap(type: .custom)
      b.accessibilityIdentifier = id
      b.setTitleColor(palette.text, for: .normal)
      b.titleLabel?.numberOfLines = 2
      b.titleLabel?.textAlignment = .center
      b.titleLabel?.adjustsFontSizeToFitWidth = true
      b.titleLabel?.minimumScaleFactor = 0.55
      b.layer.cornerRadius = 8
      b.layer.cornerCurve = .continuous
      b.backgroundColor = palette.key
      var title = id
      var size: CGFloat = 21
      if id.hasPrefix("slot") {
        slots.append(b)
        title = ""
        b.backgroundColor = .clear
      } else if id.hasPrefix("cat") {
        let n = Int(id.dropFirst(3))!
        title = Emoji.groups[n][0]
        size = 18
        b.backgroundColor = n == group ? palette.selected : .clear
      } else if id.count == 1 && abc.contains(id) && !emoji {
        let i = Int(id.utf8.first!) - 97
        title = english ? (shift > 0 ? id.uppercased() : id) : "\(roots[i])\n\(id.uppercased())"
        size = english ? 21 : 16
      } else {
        switch id {
        case "next":
          b.setImage(UIImage(systemName: "globe"), for: .normal)
          b.accessibilityLabel = "切換系統鍵盤"
          title = ""
        case "lang":
          title = ""
          b.setImage(UIImage(systemName: "globe.asia.australia.fill"), for: .normal)
          b.accessibilityLabel = "中英切換，長按表情符號"
          let face = UIImageView(image: UIImage(systemName: "face.smiling.fill"))
          face.translatesAutoresizingMaskIntoConstraints = false
          face.tintColor = palette.text
          b.addSubview(face)
          NSLayoutConstraint.activate([
            face.widthAnchor.constraint(equalToConstant: 12),
            face.heightAnchor.constraint(equalToConstant: 12),
            face.topAnchor.constraint(equalTo: b.topAnchor, constant: 2),
            face.trailingAnchor.constraint(equalTo: b.trailingAnchor, constant: -2),
          ])
        case "back": title = "↩"
        case "space":
          space = b
          size = 14
        case "shift":
          title = shift == 2 ? "⇪" : "⇧"
          b.backgroundColor = shift > 0 ? palette.selected : palette.control
        case "del": title = "⌫"
        case "enter":
          title = "↵"
          b.backgroundColor = palette.strong
          b.setTitleColor(.white, for: .normal)
        case "?123", "ABC", "#+=", "123":
          size = 14
          b.backgroundColor = palette.control
        default:
          if emoji {
            b.backgroundColor = .clear
            size = 24
          }
        }
      }
      if id.hasPrefix("cat") { b.accessibilityLabel = "表情分類" + String(id.dropFirst(3)) }
      b.setTitle(title, for: .normal)
      b.titleLabel?.font = .systemFont(ofSize: size, weight: .medium)
      b.tintColor = palette.text
      if title.contains("\n") {
        let parts = title.split(separator: "\n")
        let styled = NSMutableAttributedString(
          string: String(parts[0]),
          attributes: [
            .font: UIFont.systemFont(ofSize: 18, weight: .medium), .foregroundColor: palette.text,
          ])
        styled.append(
          NSAttributedString(
            string: "\n" + String(parts[1]),
            attributes: [
              .font: UIFont.systemFont(ofSize: 10, weight: .semibold),
              .foregroundColor: palette.subtle,
            ]))
        b.setAttributedTitle(styled, for: .normal)
      }
      if ["del", "enter", "shift", "back"].contains(id) {
        let glyph = [
          "del": "delete.left", "enter": "return",
          "shift": shift == 2 ? "capslock.fill" : (shift == 1 ? "shift.fill" : "shift"),
          "back": "arrow.uturn.left",
        ][id]!
        b.setTitle(nil, for: .normal)
        b.setImage(UIImage(systemName: glyph), for: .normal)
        b.accessibilityLabel = title
        if id == "del" { b.backgroundColor = palette.control }
        if id == "enter" { b.tintColor = .white }
      }
      if id == "space" { b.setTitleColor(palette.sea, for: .normal) }
      b.addTarget(self, action: #selector(down(_:event:)), for: .touchDown)
      b.addTarget(
        self, action: #selector(drag(_:event:)), for: [.touchDragInside, .touchDragOutside])
      b.addTarget(self, action: #selector(up(_:event:)), for: [.touchUpInside, .touchUpOutside])
      b.addTarget(self, action: #selector(cancel(_:)), for: .touchCancel)
      if id == "next", let bindSwitch {
        b.removeTarget(self, action: nil, for: .allEvents)
        bindSwitch(b)
      }
      addSubview(b)
      keys.append(b)
      line.append(b)
    }
    rows.append(line)
  }
  private func build() {
    panel?.removeFromSuperview()
    panel = nil
    palette = Palette.presets[Palette.index]
    backgroundColor = palette.deck
    keys.forEach { $0.removeFromSuperview() }
    keys = []
    rows = []
    slots = []
    space = nil
    grid?.removeFromSuperview()
    grid = nil
    if emoji {
      row(["back"] + (0..<8).map { "cat\($0)" } + ["del"])
      for i in 0..<4 { row(Array(Emoji.groups[group][i * 8..<i * 8 + 8])) }
    } else if numeric {
      for a in ["123", "456", "789"] { row(a.map(String.init)) }
      row(["next", ".", "0", "del", "enter"])
    } else {
      row((0..<9).map { "slot\($0)" })
      if expanded {
        let g = UIScrollView()
        grid = g
        addSubview(g)
        for (i, c) in q.all.enumerated() {
          let b = UIButton(type: .system)
          b.setTitle(c, for: .normal)
          b.titleLabel?.font = .systemFont(ofSize: 22)
          b.tag = i
          b.addAction(UIAction { [weak self] _ in self?.selectCandidate(c) }, for: .touchUpInside)
          g.addSubview(b)
        }
      } else if symbols > 0 {
        row((symbols == 1 ? "1234567890" : "[]{}#%^*+=").map(String.init))
        row((symbols == 1 ? "-/:;()$&@\"" : "_\\|~<>€£¥•").map(String.init))
        row(
          [symbols == 1 ? "#+=" : "123"]
            + (symbols == 1 ? [".", ",", "?", "!", "'"] : ["。", "，", "？", "！", "、"]) + ["del"])
      } else {
        if digits { row("1234567890".map(String.init)) }
        row("qwertyuiop".map(String.init))
        row("asdfghjkl".map(String.init))
        row(["shift"] + "zxcvbnm".map(String.init) + ["del"])
      }
      if !expanded {
        row(
          [symbols == 0 ? "?123" : "ABC"] + (needsSwitch ? ["next"] : []) + [
            "lang", ",", "space", ".", "enter",
          ])
      }
    }
    resize(rows.count == 6 ? 322 : 268)
    refresh()
    setNeedsLayout()
    layoutIfNeeded()
  }
  // UIKit resolves real hits first. Only bridge gaps inside the letter deck.
  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    let direct = super.hitTest(point, with: event)
    if panel == nil, direct != nil, !slots.isEmpty, !q.visible.isEmpty,
      bounds.inset(by: safeAreaInsets).contains(point),
      point.y >= slots[0].frame.minY, point.y < slots[0].frame.maxY
    {
      if let hit = direct as? UIButton, slots.prefix(q.visible.count).contains(hit) { return hit }
      return slots.prefix(q.visible.count).min {
        abs($0.frame.midX - point.x) < abs($1.frame.midX - point.x)
      }
    }
    guard panel == nil, direct === self, !emoji, !numeric, !expanded, symbols == 0, rows.count >= 5,
      let top = rows[firstLetter].first, let bottom = rows[firstLetter + 2].first,
      point.y >= top.frame.minY - 3, point.y <= bottom.frame.maxY + 3,
      bounds.inset(by: safeAreaInsets).contains(point)
    else { return direct }
    var best: UIButton?
    var distance = CGFloat.infinity
    for line in rows[firstLetter...(firstLetter + 2)] {
      for key in line {
        let frame = key.frame
        let dx = max(0, abs(point.x - frame.midX) - frame.width / 2)
        let dy = max(0, abs(point.y - frame.midY) - frame.height / 2)
        let d = dx * dx + dy * dy
        if d < distance {
          distance = d
          best = key
        }
      }
    }
    guard let key = best, let id = key.accessibilityIdentifier, id.count == 1, abc.contains(id)
    else { return direct }
    return key
  }
  override func layoutSubviews() {
    super.layoutSubviews()
    let r = bounds.inset(by: safeAreaInsets)
    let extra: CGFloat = rows.count == 6 ? 54 : 0
    let h = (r.height - extra) / (numeric ? 4 : 5)
    panel?.frame = r
    for (i, line) in rows.enumerated() {
      let inset: CGFloat =
        i == firstLetter + 1 && !emoji && symbols == 0 && !numeric ? r.width / 20 : 0
      let weights: [CGFloat] = line.map { b in
        switch b.accessibilityIdentifier {
        case "space": return 3.6
        case "?123", "ABC", "enter", "shift", "del": return 1.32
        default: return 1
        }
      }
      var x = r.minX + inset
      let scale = (r.width - 2 * inset) / weights.reduce(0, +)
      for (j, b) in line.enumerated() {
        let w = weights[j] * scale
        b.frame =
          CGRect(
            x: x + 2, y: r.minY + CGFloat(i) * h + 3 + (i > 1 && extra > 0 ? extra - h : 0),
            width: w - 4, height: (extra > 0 && i == 1 ? extra : h) - 6
          ).integral
        if i == 0 && !slots.isEmpty {
          let left = x.rounded()
          let right = (x + w).rounded()
          b.frame = CGRect(x: left, y: r.minY, width: right - left, height: h.rounded())
        }
        x += w
      }
    }
    if let g = grid {
      g.frame = CGRect(x: r.minX, y: r.minY + h, width: r.width, height: 4 * h)
      let w = r.width / 9
      for b in g.subviews.compactMap({ $0 as? UIButton }) {
        b.frame = CGRect(x: CGFloat(b.tag % 9) * w, y: CGFloat(b.tag / 9) * h, width: w, height: h)
      }
      g.contentSize = CGSize(width: r.width, height: CGFloat(q.pages) * h)
    }
  }
  private func refresh() {
    let page = q.visible
    for (i, b) in slots.enumerated() {
      b.backgroundColor = i == 0 && !page.isEmpty ? palette.selected : .clear
      b.setTitleColor(i == 0 ? palette.sea : palette.text, for: .normal)
      let control = q.idle && i >= 7
      b.accessibilityIdentifier = control ? (i == 7 ? "settings" : "dismiss") : "slot\(i)"
      b.setImage(
        control ? UIImage(systemName: i == 7 ? "gearshape" : "keyboard.chevron.compact.down") : nil,
        for: .normal)
      b.tintColor = palette.subtle
      b.accessibilityLabel = control ? (i == 7 ? "鍵盤設定" : "收起鍵盤") : nil
      b.setTitle(i < page.count ? page[i] : "", for: .normal)
    }
    space?.setTitle(
      held && pending == "space"
        ? "←  ↑  ↓  →"
        : (q.pages > 0
          ? "\(q.suggesting ? "關聯":q.raw) · \(q.page+1)/\(q.pages)"
          : (!q.raw.isEmpty ? q.raw : (english ? "EN" : "速成"))), for: .normal)
  }
  private func commit(_ text: String) {
    q.flush()
    if !text.isEmpty { insert(text) }
    if expanded {
      expanded = false
      build()
    } else {
      refresh()
    }
  }
  private func flush() {
    if !q.raw.isEmpty {
      commit(q.raw)
    } else {
      q.flush()
      refresh()
    }
  }
  private func selectCandidate(_ c: String) {
    let wasSuggestion = q.suggesting
    q.flush()
    insert(c)
    if !wasSuggestion { q.associate(c) }
    if expanded {
      expanded = false
      build()
    } else {
      refresh()
    }
  }
  private func tap(_ id: String) {
    if id.hasPrefix("slot") {
      let i = Int(id.dropFirst(4))!
      if q.visible.indices.contains(i) { selectCandidate(q.visible[i]) }
      return
    }
    if id.hasPrefix("cat") {
      group = Int(id.dropFirst(3))!
      build()
      return
    }
    if q.suggesting && ["del", "enter", "shift"].contains(id) {
      q.flush()
      refresh()
      return
    }
    switch id {
    case "settings": showOptions()
    case "dismiss": dismiss()
    case "next":
      flush()
      switchSystem()
    case "back":
      emoji = false
      build()
    case "lang":
      flush()
      english.toggle()
      symbols = 0
      shift = 0
      build()
    case "shift":
      let now = CACurrentMediaTime()
      shift = shift == 1 && now - lastShift < 0.38 ? 2 : (shift == 0 ? 1 : 0)
      lastShift = now
      build()
    case "del":
      if q.raw.isEmpty {
        erase()
      } else {
        q.remove()
        marked?(q.raw)
        refresh()
      }
    case "?123", "123", "ABC", "#+=":
      flush()
      symbols = id == "ABC" ? 0 : (id == "#+=" ? 2 : 1)
      build()
    case "enter": commit(q.raw.isEmpty ? "\n" : q.raw)
    case "space":
      if q.pages > 0 {
        q.turn(1)
        refresh()
      } else {
        commit(q.raw + " ")
      }
    default:
      if id.count == 1 && abc.contains(id) && !emoji {
        let c = shift > 0 ? id.uppercased() : id
        if english {
          insert(c)
        } else {
          q.add(c)
          marked?(q.raw)
          refresh()
        }
        if shift == 1 {
          shift = 0
          build()
        }
      } else {
        commit((q.suggesting ? "" : (q.visible.first ?? q.raw)) + id)
      }
    }
  }
  private func stop() {
    timer?.invalidate()
    timer = nil
    held = false
    pending = ""
    popup.removeFromSuperview()
    refresh()
  }
  private func point(_ b: UIButton, _ event: UIEvent) -> CGPoint {
    event.touches(for: b)?.first?.location(in: self) ?? current
  }
  @objc private func down(_ b: UIButton, event: UIEvent) {
    if !pending.isEmpty {
      let prev = pending
      let shouldTap = !held && !dragged && prev != "del" && prev != "settings" && prev != "dismiss"
      stop()
      if shouldTap { tap(prev) }
    }
    let id = b.accessibilityIdentifier!
    dragged = false
    origin = point(b, event)
    current = origin
    choice = 1
    if !["lang", "space", ",", ".", "del", "?123", "settings", "dismiss"].contains(id)
      && !id.hasPrefix("slot")
    {
      tap(id)
      return
    }
    pending = id
    if id == "del" { tap(id) }
    timer = Timer(timeInterval: 0.36, repeats: false) { [weak self, weak b] _ in
      guard let self, let b, self.pending == id else { return }
      if id == "lang" {
        self.stop()
        self.flush()
        self.emoji = true
        self.build()
      }
      if id == "space" {
        self.held = true
        self.origin = self.current
        self.flush()
        self.refresh()
      }
      if id == "del" {
        self.timer = Timer(timeInterval: 0.075, repeats: true) { [weak self] t in
          guard let self, self.pending == "del" else {
            t.invalidate()
            return
          }
          let left = self.origin.x - self.current.x
          let count = left >= 96 ? 3 : (left >= 36 ? 2 : 1)
          for _ in 0..<count { self.tap("del") }
        }
        if let timer = self.timer { RunLoop.main.add(timer, forMode: .common) }
      }
      if id == "," || id == "." {
        self.held = true
        let p = self.popup
        p.textAlignment = .center
        p.backgroundColor = .secondarySystemBackground
        p.layer.cornerRadius = 10
        p.clipsToBounds = true
        p.frame = CGRect(
          x: min(max(0, b.center.x - 72), self.bounds.width - 144), y: b.frame.minY - 56,
          width: 144, height: 52)
        self.addSubview(p)
        self.showChoices()
      }
    }
    if let timer { RunLoop.main.add(timer, forMode: .common) }
  }
  private var choices: [String] { pending == "," ? ["、", "，", ","] : ["…", "。", "．"] }
  private func showChoices() {
    popup.text = choices.enumerated().map { $0.offset == choice ? "【\($0.element)】" : $0.element }
      .joined(separator: "  ")
  }
  @objc private func drag(_ b: UIButton, event: UIEvent) {
    guard pending == b.accessibilityIdentifier else { return }
    current = point(b, event)
    let dx = current.x - origin.x
    let dy = current.y - origin.y
    if abs(dx) > 10 || abs(dy) > 10 { dragged = true }
    if held && pending == "space" {
      let x = Int(dx / 11)
      let y = Int(dy / 19)
      if abs(y) > abs(x) {
        vertical(y)
        origin = current
      } else if x != 0 {
        move(x)
        origin = current
      }
    } else if held && pending != "?123" {
      choice = dy > 38 || dy < -94 ? -1 : 1 + Int((dx / 48).rounded())
      showChoices()
    } else if pending == "?123" && dy < -22 && !held {
      held = true
      previewSymbols()
    }
  }
  private func previewSymbols() {
    for (i, text) in ["1234567890", "-/:;()$&@\"", " .,?!'   "].enumerated() {
      for (b, c) in zip(rows[i + firstLetter], text) {
        b.setAttributedTitle(nil, for: .normal)
        b.setImage(nil, for: .normal)
        b.setTitle(String(c), for: .normal)
      }
    }
  }
  @objc private func up(_ b: UIButton, event: UIEvent) {
    current = point(b, event)
    guard pending == b.accessibilityIdentifier else { return }
    let id = pending
    let dx = current.x - origin.x
    let dy = current.y - origin.y
    if held {
      if id == "?123" {
        let symbol = rows[firstLetter...(firstLetter + 2)].flatMap { $0 }.first {
          $0.frame.insetBy(dx: -2, dy: -3).contains(current)
        }?.currentTitle
        stop()
        build()
        if let symbol, symbol.count == 1, symbol != " " && symbol != "⌫" { tap(symbol) }
      } else {
        let c = choices.indices.contains(choice) ? choices[choice] : nil
        stop()
        if id != "space", let c { tap(c) }
      }
      return
    }
    stop()
    if id == "del" { return }
    if id.hasPrefix("slot") {
      if abs(dy) > 13 && abs(dy) > abs(dx) {
        expanded = dy < 0 && q.pages > 0
        build()
        grid?.contentOffset.y = CGFloat(q.page) * bounds.height / 5
        return
      }
      if abs(dx) > 13 {
        q.turn(dx < 0 ? 1 : -1)
        refresh()
        return
      }
    }
    if (id.hasPrefix("slot") || id == "settings" || id == "dismiss") && dragged { return }
    if abs(dx) < 26 && abs(dy) < 28 { tap(id) }
  }
  @objc private func cancel(_ b: UIButton) {
    if pending == b.accessibilityIdentifier {
      let rebuild = held && pending == "?123"
      stop()
      if rebuild { build() }
    }
  }
  override func willMove(toWindow window: UIWindow?) {
    if window == nil { stop() }
    super.willMove(toWindow: window)
  }
}
