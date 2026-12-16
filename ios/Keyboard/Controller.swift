import UIKit

final class Controller: UIInputViewController {
  private let board = Board(frame: .zero)
  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .clear
    view.isOpaque = false
    board.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(board)
    let h = view.heightAnchor.constraint(equalToConstant: 268)
    h.priority = UILayoutPriority(999)
    board.resize = { [weak h] height in h?.constant = height }
    board.dismiss = { [weak self] in self?.dismissKeyboard() }
    NSLayoutConstraint.activate([
      h, board.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      board.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      board.topAnchor.constraint(equalTo: view.topAnchor),
      board.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])
    board.insert = { [weak self] s in self?.textDocumentProxy.insertText(s) }
    board.erase = { [weak self] in self?.textDocumentProxy.deleteBackward() }
    board.remainingRight = { [weak self] in
      self?.textDocumentProxy.documentContextAfterInput?.count
    }
    board.move = { [weak self] n in self?.textDocumentProxy.adjustTextPosition(byCharacterOffset: n)
    }
    board.marked = { [weak self] s in
      self?.textDocumentProxy.setMarkedText(
        s, selectedRange: NSRange(location: s.utf16.count, length: 0))
    }
    board.switchSystem = { [weak self] in self?.advanceToNextInputMode() }
    board.vertical = { [weak self] n in
      guard let p = self?.textDocumentProxy else { return }
      let offset = LineMove.offset(
        p.documentContextBeforeInput ?? "", p.documentContextAfterInput ?? "", n)
      if offset != 0 { p.adjustTextPosition(byCharacterOffset: offset) }
    }
  }
  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    board.needsSwitch = needsInputModeSwitchKey
    board.bindSwitch = { [weak self] button in
      guard let self else { return }
      button.addTarget(
        self, action: #selector(UIInputViewController.handleInputModeList(from:with:)),
        for: .allTouchEvents)
    }
    board.configure(textDocumentProxy.keyboardType ?? .default)
  }
  override func viewWillDisappear(_ animated: Bool) {
    textDocumentProxy.unmarkText()
    board.reset()
    super.viewWillDisappear(animated)
  }
}