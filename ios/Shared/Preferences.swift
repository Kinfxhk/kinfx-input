import UIKit

struct Palette {
  static let names = ["跟隨系統", "靛夜", "櫻花", "松林", "iOS 淺色", "iOS 深色"]
  let deck, key, control, text, subtle, sea, strong, selected: UIColor
  static let presets: [Palette] = [
    Palette(
      deck: Ink.deck, key: Ink.key, control: Ink.control, text: Ink.text, subtle: Ink.subtle,
      sea: Ink.sea, strong: Ink.strong, selected: Ink.selected),
    fixed([0x181934, 0x343657, 0x272945, 0xf4f3ff, 0xc5c3e1, 0xc3b5ff, 0x6145be, 0x423969]),
    fixed([0xf3dfe7, 0xfff9fc, 0xe8c7d5, 0x492037, 0x844960, 0x922051, 0xa63364, 0xf7bcd8]),
    fixed([0x122923, 0x24463c, 0x19372f, 0xf3fff6, 0xb3d3bc, 0xb4eca6, 0x32704e, 0x325e46]),
    fixed([0xd1d5db, 0xffffff, 0xadb3bc, 0x111113, 0x575b61, 0x005ecb, 0x007aff, 0xe5efff]),
    fixed([0x242426, 0x555558, 0x38383b, 0xffffff, 0xe0e0e4, 0x83c1ff, 0x007aff, 0x343f50]),
  ]
  static func fixed(_ values: [Int]) -> Palette {
    let c = values.map { Ink.tone($0, $0) }
    return Palette(
      deck: c[0], key: c[1], control: c[2], text: c[3], subtle: c[4], sea: c[5], strong: c[6],
      selected: c[7])
  }
  static var index: Int {
    let i = UserDefaults.standard.integer(forKey: "style")
    return names.indices.contains(i) ? i : 0
  }
}
final class Preferences: UIView {
  init(close: @escaping () -> Void, update: @escaping () -> Void) {
    super.init(frame: .zero)
    let theme = Palette.presets[Palette.index]
    backgroundColor = theme.deck
    let stack = UIStackView()
    stack.axis = .vertical
    stack.spacing = 6
    stack.distribution = .fillEqually
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
      stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
    ])
    func label(_ text: String) -> UILabel {
      let l = UILabel()
      l.text = text
      l.font = .systemFont(ofSize: 16, weight: .semibold)
      l.textColor = theme.text
      return l
    }
    func button(_ name: String, _ id: String, _ action: @escaping () -> Void) -> UIButton {
      let b = UIButton(type: .system)
      b.setTitle(name, for: .normal)
      b.tintColor = theme.sea
      b.accessibilityIdentifier = id
      b.addAction(UIAction { _ in action() }, for: .touchUpInside)
      return b
    }
    let done = button("完成", "done", close)
    done.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
    done.contentHorizontalAlignment = .right
    done.widthAnchor.constraint(equalToConstant: 52).isActive = true
    let header = UIStackView(arrangedSubviews: [label("鍵盤設定"), done])
    header.alignment = .center
    stack.addArrangedSubview(header)
    let prefs = UserDefaults.standard
    let toggle = UISwitch()
    toggle.accessibilityIdentifier = "digits"
    toggle.accessibilityLabel = "數字列"
    toggle.isOn = prefs.bool(forKey: "numberRow")
    toggle.addAction(
      UIAction { [weak toggle] _ in
        guard let toggle else { return }
        prefs.set(toggle.isOn, forKey: "numberRow")
        update()
      }, for: .valueChanged)
    let numbers = UIStackView(arrangedSubviews: [label("數字列"), toggle])
    numbers.alignment = .center
    stack.addArrangedSubview(numbers)
    let heading = label("鍵盤主題")
    heading.textColor = theme.subtle
    heading.font = .systemFont(ofSize: 14, weight: .medium)
    stack.addArrangedSubview(heading)
    for group in [[0, 4, 5], [1, 2, 3]] {
      let line = UIStackView()
      line.distribution = .fillEqually
      line.spacing = 8
      stack.addArrangedSubview(line)
      for i in group {
        let palette = Palette.presets[i]
        let b = UIButton(type: .custom)
        b.accessibilityIdentifier = "theme\(i)"
        b.accessibilityLabel = Palette.names[i]
        b.addAction(
          UIAction { _ in
            prefs.set(i, forKey: "style")
            update()
          }, for: .touchUpInside)
        b.isSelected = i == Palette.index
        b.backgroundColor = palette.key
        b.layer.cornerRadius = 11
        b.layer.cornerCurve = .continuous
        b.layer.borderWidth = b.isSelected ? 2 : 0.5
        b.layer.borderColor =
          (b.isSelected ? theme.sea : palette.text.withAlphaComponent(0.15)).resolvedColor(
            with: traitCollection
          ).cgColor
        let name = label(Palette.names[i])
        name.textColor = palette.text
        name.font = .systemFont(ofSize: 15, weight: .medium)
        name.adjustsFontSizeToFitWidth = true
        name.minimumScaleFactor = 0.72
        let check = UIImageView(
          image: UIImage(systemName: b.isSelected ? "checkmark.circle.fill" : "circle"))
        check.tintColor = b.isSelected ? palette.sea : palette.text.withAlphaComponent(0.35)
        check.contentMode = .scaleAspectFit
        let content = UIStackView(arrangedSubviews: [name, check])
        content.isUserInteractionEnabled = false
        content.alignment = .center
        content.spacing = 3
        content.translatesAutoresizingMaskIntoConstraints = false
        b.addSubview(content)
        NSLayoutConstraint.activate([
          content.leadingAnchor.constraint(equalTo: b.leadingAnchor, constant: 9),
          content.trailingAnchor.constraint(equalTo: b.trailingAnchor, constant: -9),
          content.centerYAnchor.constraint(equalTo: b.centerYAnchor),
          check.widthAnchor.constraint(equalToConstant: 17),
        ])
        line.addArrangedSubview(b)
      }
    }
  }
  required init?(coder: NSCoder) { fatalError() }
}
