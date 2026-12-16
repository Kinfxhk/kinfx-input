import UIKit

final class Board: UIView {
  var insert: (String) -> Void = { _ in }, erase: () -> Void = {}, move: (Int) -> Void = { _ in },
    switchSystem: () -> Void = {}
  var vertical: (Int) -> Void = { _ in }, marked: ((String) -> Void)?
  var remainingRight: () -> Int? = { nil }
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
  // Fade the deck only. Keycaps and touch targets stay fully opaque.
  private let deck = UIView()
  private let fade = CAGradientLayer()
  private let pageHint = CAGradientLayer()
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
    keys.forEach { $0.isHidden = true }
    grid?.isHidden = true
    pageHint.isHidden = true
    panel = pane
    addSubview(pane)
    setNeedsLayout()
  }
  private var lastShift = 0.0
  private var keys = [UIButton](), slots = [UIButton](), space: UIButton?
  private let popup = UIView()
  private let options = (0..<3).map { _ in UILabel() }
  private var timer: Timer?, held = false, origin = CGPoint.zero,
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
    isOpaque = false
    backgroundColor = .clear
    deck.isUserInteractionEnabled = false
    deck.layer.mask = fade
    addSubview(deck)
    pageHint.startPoint = CGPoint(x: 1, y: 0.5)
    pageHint.endPoint = CGPoint(x: 0, y: 0.5)
    pageHint.locations = [0, 0.45, 1]
    layer.addSublayer(pageHint)
    layer.cornerCurve = .continuous
    // Some hosts place our first row flush with the system arc, others inset it.
    // Clip the entire composition, including the first candidate highlight.
    layer.cornerRadius = 26
    layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
    clipsToBounds = true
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
      b.layer.cornerRadius = 11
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
        let hints = Palette.showHints
        title =
          (english || shift > 0)
          ? (shift > 0 ? id.uppercased() : id)
          : String(roots[i]) + (hints ? "\n" + id.uppercased() : "")
        size = (english || shift > 0) ? 23 : (hints ? 16 : 21)
      } else {
        switch id {
        case "next":
          b.setImage(UIImage(systemName: "globe"), for: .normal)
          b.accessibilityLabel = "切換系統鍵盤"
          title = ""
        case "lang":
          title = ""
          b.setImage(UIImage(systemName: "character.bubble"), for: .normal)
          b.accessibilityLabel = "中英切換，長按表情符號"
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
          b.backgroundColor = palette.control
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
      b.titleLabel?.font = .systemFont(ofSize: size, weight: .regular)
      b.tintColor = palette.text
      if title.contains("\n") {
        let parts = title.split(separator: "\n")
        let styled = NSMutableAttributedString(
          string: String(parts[0]),
          attributes: [
            .font: UIFont.systemFont(ofSize: 19, weight: .regular), .foregroundColor: palette.text,
          ])
        styled.append(
          NSAttributedString(
            string: "\n" + String(parts[1]),
            attributes: [
              .font: UIFont.monospacedSystemFont(ofSize: 11, weight: .medium),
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

      }
      if id == "space" { b.setTitleColor(palette.subtle, for: .normal) }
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
    deck.backgroundColor = palette.deck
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
      point.y >= slots[0].frame.minY,
      point.y < slots[0].frame.maxY + (direct === self && !expanded ? 3 : 0)
    {
      if let hit = direct as? UIButton, slots.prefix(q.visible.count).contains(hit) { return hit }
      // Do not turn a distant empty slot into an accidental selection.
      if let nearest = slots.prefix(q.visible.count).min(by: {
        abs($0.frame.midX - point.x) < abs($1.frame.midX - point.x)
      }), nearest.frame.insetBy(dx: -6, dy: -4).contains(point) {
        return nearest
      }
      return direct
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
  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
      refresh()
      setNeedsLayout()
    }
  }
  override func layoutSubviews() {
    super.layoutSubviews()
    let r = bounds.inset(by: safeAreaInsets)
    let extra: CGFloat = rows.count == 6 ? 54 : 0
    let h = (r.height - extra) / (numeric ? 4 : 5)
    panel?.frame = r
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    deck.frame = bounds
    fade.frame = deck.bounds
    // Reveal the actual iOS material instead of guessing its final RGB.
    let dark = traitCollection.userInterfaceStyle == .dark
    var brightness: CGFloat = 0
    palette.deck.resolvedColor(with: traitCollection).getHue(
      nil, saturation: nil, brightness: &brightness, alpha: nil)
    let mismatch = dark != (brightness < 0.5)
    let shortFade = expanded || emoji
    let depth: CGFloat = shortFade ? 12 : min(r.height * 0.55, mismatch ? 144 : 98)
    let height = max(1, bounds.height)
    // Let the system draw the arc. Delay the deck tint, not the keys or hit regions.
    let systemMaterial = Bundle.main.bundleURL.pathExtension == "appex" && Palette.index == 0
    let clearTop = min(layer.cornerRadius, h * 0.5) / height
    let top = min(h * 0.92, systemMaterial ? 48 : 30) / height
    let start = systemMaterial ? clearTop : min(top * 0.2, clearTop)
    let bottom = max(top, (r.height - depth) / height)
    let end = max(bottom, (r.height - 2) / height)
    let stops: [CGFloat] = [0, 0.25, 0.5, 0.75, 1]
    let ramp: [CGFloat] = [0, 0.14, 0.5, 0.86, 1]
    let locations =
      stops.map { start + $0 * (top - start) } + stops.map { bottom + $0 * (end - bottom) }
    fade.locations = locations.map { NSNumber(value: Double($0)) }
    fade.colors = (ramp + ramp.reversed()).map { UIColor.black.withAlphaComponent($0).cgColor }
    CATransaction.commit()
    for (i, line) in rows.enumerated() {
      let letters =
        !emoji && symbols == 0 && !numeric && !expanded && i >= firstLetter && i <= firstLetter + 2
      let margin: CGFloat = i == 0 ? 0 : 3.5
      let pitch = (r.width - 2 * margin) / 10
      let inset = margin + (letters && i == firstLetter + 1 ? pitch / 2 : 0)
      let weights: [CGFloat] = line.map { b in
        switch b.accessibilityIdentifier {
        case "space": return needsSwitch ? 4.9 : 5.4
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
            x: x + 3, y: r.minY + CGFloat(i) * h + 4 + (i > 1 && extra > 0 ? extra - h : 0),
            width: w - 6, height: (extra > 0 && i == 1 ? extra : h) - 8
          )
        if i == 0 && !slots.isEmpty {
          let left = x.rounded()
          let right = (x + w).rounded()
          b.frame = CGRect(x: left, y: r.minY, width: right - left, height: h.rounded())
        }
        x += w
      }
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if slots.count == 9 { pageHint.frame = slots[6].frame.union(slots[8].frame) }
    CATransaction.commit()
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
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    pageHint.isHidden = panel != nil || expanded || slots.count != 9 || q.pages <= 1
    let tint = palette.sea.resolvedColor(with: traitCollection)
    pageHint.colors = [CGFloat(0.13), 0.065, 0].map { tint.withAlphaComponent($0).cgColor }
    CATransaction.commit()
    let left = UserDefaults.standard.bool(forKey: "controlsLeft")
    for (i, b) in slots.enumerated() {
      b.backgroundColor = i == 0 && !page.isEmpty ? palette.selected : .clear
      b.setTitleColor(i == 0 ? palette.sea : palette.text, for: .normal)
      let gear = i == (left ? 1 : 7)
      let control = q.idle && (gear || i == (left ? 0 : 8))
      b.accessibilityIdentifier = control ? (gear ? "settings" : "dismiss") : "slot\(i)"
      b.setImage(
        control ? UIImage(systemName: gear ? "gearshape" : "keyboard.chevron.compact.down") : nil,
        for: .normal)
      b.tintColor = palette.subtle.withAlphaComponent(0.76)
      b.accessibilityLabel = control ? (gear ? "鍵盤設定" : "收起鍵盤") : nil
      b.setTitle(i < page.count ? page[i] : "", for: .normal)
    }
    if let enter = keys.first(where: { $0.accessibilityIdentifier == "enter" }) {
      let raw = q.raw
      enter.setImage(raw.isEmpty ? UIImage(systemName: "return") : nil, for: .normal)
      enter.setTitle(raw.isEmpty ? nil : (raw.count > 4 ? "英文" : raw), for: .normal)
      enter.titleLabel?.numberOfLines = 1
      enter.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
      enter.backgroundColor = raw.isEmpty ? palette.control : palette.strong
      enter.setTitleColor(.white, for: .normal)
      enter.accessibilityLabel = raw.isEmpty ? "↵" : "輸入 \(raw)"
    }
    space?.setTitle(
      held && pending == "space"
        ? "←  ↑  ↓  →"
        : (q.pages > 0
          ? (q.pages > 1
            ? "\(q.suggesting ? "關聯" : "換頁") · \(q.page+1)/\(q.pages)"
            : q.raw.isEmpty ? "關聯" : q.raw)
          : (!q.raw.isEmpty ? q.raw : ((english || shift > 0) ? "EN" : "速"))), for: .normal)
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
      if q.visible.indices.contains(i) {
        let value = q.visible[i]
        if q.raw.count == 1 && (value == q.raw || value == q.raw.uppercased()) {
          commit(value)
        } else {
          selectCandidate(value)
        }
      }
      return
    }
    if id.hasPrefix("cat") {
      group = Int(id.dropFirst(3))!
      build()
      return
    }
    if q.suggesting && ["del", "enter"].contains(id) {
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
      if q.suggesting { q.flush() }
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
        if english || shift > 0 {
          commit(q.raw + c)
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
        p.isUserInteractionEnabled = false
        p.backgroundColor = self.palette.key
        p.layer.cornerRadius = 17
        p.layer.cornerCurve = .continuous
        p.layer.shadowColor = UIColor.black.cgColor
        p.layer.shadowOpacity = 0.24
        p.layer.shadowRadius = 8
        p.layer.shadowOffset = CGSize(width: 0, height: 3)
        p.layer.borderWidth = 1 / self.traitCollection.displayScale
        p.layer.borderColor =
          self.palette.text.withAlphaComponent(0.18).resolvedColor(with: self.traitCollection)
          .cgColor
        let width = min(
          48, (self.bounds.width - 24) / 3, (self.bounds.width - b.center.x - 8) / 1.5)
        let size = width * 3 + 8
        p.frame = CGRect(
          x: max(4, b.center.x - size / 2), y: b.frame.minY - 58, width: size, height: 52)
        for (i, label) in self.options.enumerated() {
          label.frame = CGRect(x: 5 + CGFloat(i) * width, y: 4, width: width - 2, height: 44)
          label.textAlignment = .center
          label.font = .systemFont(ofSize: 24, weight: .medium)
          label.layer.cornerRadius = 13
          label.layer.cornerCurve = .continuous
          label.clipsToBounds = true
          p.addSubview(label)
        }
        self.addSubview(p)
        self.showChoices()
      }
    }
    if let timer { RunLoop.main.add(timer, forMode: .common) }
  }
  private var choices: [String] { pending == "," ? ["、", "，", ","] : ["…", "。", "．"] }
  private func showChoices() {
    for (i, label) in options.enumerated() {
      label.text = choices[i]
      label.backgroundColor = i == choice ? palette.strong : .clear
      label.textColor = i == choice ? .white : palette.text
    }
  }
  @objc private func drag(_ b: UIButton, event: UIEvent) {
    guard pending == b.accessibilityIdentifier else { return }
    current = point(b, event)
    let dx = current.x - origin.x
    let dy = current.y - origin.y
    if pending.hasPrefix("slot") {
      if max(abs(dx), abs(dy)) >= 30 { dragged = true }
    } else if abs(dx) > 10 || abs(dy) > 10 {
      dragged = true
    }
    if held && pending == "space" {
      let x = Int(dx / 11)
      let y = Int(dy / 19)
      if abs(y) > abs(x) {
        flush()
        vertical(y)
        origin = current
      } else if x != 0 {
        // Consume overtravel even at the end so reversing immediately works.
        // Some editors return nil rather than an empty suffix. Protect marked text
        // in that case, but allow ordinary navigation in context-limited fields.
        let step = x > 0 ? min(x, remainingRight() ?? (q.idle ? x : 0)) : x
        if step != 0 {
          if !q.idle { flush() }
          move(step)
        }
        origin = current
      }
    } else if held && pending != "?123" {
      let step = max(1, (popup.bounds.width - 8) / 3)
      let offset = dy < -24 ? current.x - popup.center.x : dx
      choice = dy > 38 || dy < -94 ? -1 : 1 + Int((offset / step).rounded())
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
      // Prefer the original touch-down target until a directional swipe is clear.
      if !dragged && max(abs(dx), abs(dy)) < 30 {
        tap(id)
        return
      }
      if abs(dy) >= 30 && abs(dy) > abs(dx) * 1.2 {
        expanded = dy < 0 && q.pages > 0
        build()
        grid?.contentOffset.y = CGFloat(q.page) * bounds.height / 5
        return
      }
      if abs(dx) >= 30 && abs(dx) > abs(dy) * 1.2 {
        q.turn(dx < 0 ? 1 : -1)
        refresh()
        return
      }
      return
    }
    if (id == "settings" || id == "dismiss") && dragged { return }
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
