import UIKit

@main class App: UIResponder, UIApplicationDelegate {
  func application(
    _ application: UIApplication, configurationForConnecting session: UISceneSession,
    options: UIScene.ConnectionOptions
  ) -> UISceneConfiguration {
    let c = UISceneConfiguration(name: nil, sessionRole: session.role)
    c.delegateClass = Scene.self
    return c
  }
}
final class Scene: UIResponder, UIWindowSceneDelegate {
  var window: UIWindow?
  func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions
  ) {
    guard let ws = scene as? UIWindowScene else { return }
    let win = UIWindow(windowScene: ws)
    window = win
    win.rootViewController = DemoViewController()
    win.makeKeyAndVisible()
  }
}

private final class BoardInputHostView: UIInputView {
  init(board: Board, height: CGFloat) {
    super.init(frame: CGRect(x: 0, y: 0, width: 390, height: height), inputViewStyle: .default)
    backgroundColor = .clear
    isOpaque = false
    allowsSelfSizing = true
    board.translatesAutoresizingMaskIntoConstraints = false
    addSubview(board)
    let h = board.heightAnchor.constraint(equalToConstant: height)
    h.priority = UILayoutPriority(999)
    NSLayoutConstraint.activate([
      board.topAnchor.constraint(equalTo: topAnchor),
      board.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor),
      board.leadingAnchor.constraint(equalTo: leadingAnchor),
      board.trailingAnchor.constraint(equalTo: trailingAnchor), h,
    ])
  }
  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }
}

private final class DemoViewController: UIViewController, UITextViewDelegate {
  private let board = Board(frame: CGRect(x: 0, y: 0, width: 390, height: 268))
  private var currentHeight: CGFloat = 268
  private lazy var boardHost = BoardInputHostView(board: board, height: currentHeight)

  private var useSystemKeyboard = false
  private var hasAutoFocused = false

  private let accentColor = Ink.strong
  private let scrollView = UIScrollView()
  private let contentStack = UIStackView()

  private let modeDot = UIView()
  private let modeStatusLabel = UILabel()
  private let countLabel = UILabel()
  private let textView = UITextView()
  private let placeholderLabel = UILabel()
  private let modeBannerLabel = UILabel()
  private let switchKeyboardButton = UIButton(type: .system)
  private let clearButton = UIButton(type: .system)
  private let toggleKeyboardButton = UIButton(type: .system)

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = Ink.canvas
    view.tintColor = Ink.sea
    configureBoardCallbacks()
    buildLayout()
    observeKeyboard()
    applyKeyboardMode(useSystem: false, reload: false)
    updateEditorState()
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    if !hasAutoFocused {
      hasAutoFocused = true
      textView.becomeFirstResponder()
    }
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    board.reset()
  }

  // MARK: - Board Wiring

  private func configureBoardCallbacks() {
    board.dismiss = { [weak self] in self?.textView.resignFirstResponder() }
    board.insert = { [weak self] (text: String) in
      guard let self else { return }
      self.textView.insertText(text)
      self.updateEditorState()
    }

    board.erase = { [weak self] in
      guard let self else { return }
      self.textView.deleteBackward()
      self.updateEditorState()
    }

    board.remainingRight = { [weak self] in
      guard let view = self?.textView, let end = view.selectedTextRange?.end else { return 0 }
      return max(0, view.offset(from: end, to: view.endOfDocument))
    }
    board.move = { [weak self] (offset: Int) in
      self?.moveCursor(by: offset)
    }

    board.vertical = { [weak self] n in
      guard let self, let pos = self.textView.selectedTextRange?.start,
        let target = self.textView.position(from: pos, in: n < 0 ? .up : .down, offset: abs(n))
      else { return }
      self.textView.selectedTextRange = self.textView.textRange(from: target, to: target)
    }
    board.switchSystem = { [weak self] in
      guard let self else { return }
      self.applyKeyboardMode(useSystem: true, reload: true)
    }
  }

  private func moveCursor(by offset: Int) {
    guard offset != 0 else { return }
    let anchor: UITextPosition
    if let range = textView.selectedTextRange {
      anchor = offset < 0 ? range.start : range.end
    } else {
      anchor = textView.endOfDocument
    }

    let target: UITextPosition
    if let moved = textView.position(from: anchor, offset: offset) {
      target = moved
    } else {
      target = offset < 0 ? textView.beginningOfDocument : textView.endOfDocument
    }
    textView.selectedTextRange = textView.textRange(from: target, to: target)
  }

  // MARK: - Layout

  private func buildLayout() {
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    scrollView.alwaysBounceVertical = true
    scrollView.showsVerticalScrollIndicator = true
    scrollView.contentInset = UIEdgeInsets(top: 12, left: 0, bottom: 24, right: 0)
    view.addSubview(scrollView)

    contentStack.translatesAutoresizingMaskIntoConstraints = false
    contentStack.axis = .vertical
    contentStack.spacing = 14
    scrollView.addSubview(contentStack)

    NSLayoutConstraint.activate([
      scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
      scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

      contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
      contentStack.leadingAnchor.constraint(
        equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 16),
      contentStack.trailingAnchor.constraint(
        equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -16),
      contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
    ])

    contentStack.addArrangedSubview(makeHeaderView())
    contentStack.addArrangedSubview(makeDemoCard())
    contentStack.addArrangedSubview(makeOnboardingCard())
  }

  private func makeHeaderView() -> UIView {
    let container = UIStackView()
    container.axis = .horizontal
    container.alignment = .center
    container.spacing = 10

    let badge = UILabel()
    badge.translatesAutoresizingMaskIntoConstraints = false
    badge.text = "速"
    badge.font = .systemFont(ofSize: 22, weight: .bold)
    badge.textColor = .white
    badge.textAlignment = .center
    badge.backgroundColor = accentColor
    badge.layer.cornerRadius = 12
    badge.layer.cornerCurve = .continuous
    badge.clipsToBounds = true
    NSLayoutConstraint.activate([
      badge.widthAnchor.constraint(equalToConstant: 44),
      badge.heightAnchor.constraint(equalToConstant: 44),
    ])

    let titleLabel = UILabel()
    titleLabel.text = "KINFX 速成"
    titleLabel.font = .systemFont(ofSize: 22, weight: .bold)
    titleLabel.textColor = .label

    let subtitleLabel = UILabel()
    subtitleLabel.text = "香港繁體 · 九字速成"
    subtitleLabel.font = .systemFont(ofSize: 13, weight: .regular)
    subtitleLabel.textColor = Ink.subtle
    subtitleLabel.numberOfLines = 0

    let textStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
    textStack.axis = .vertical
    textStack.spacing = 2

    let privacyPill = makePrivacyPill()

    container.addArrangedSubview(badge)
    container.addArrangedSubview(textStack)
    container.addArrangedSubview(privacyPill)
    return container
  }

  private func makePrivacyPill() -> UIView {
    let pill = UIView()
    pill.backgroundColor = Ink.sea.withAlphaComponent(0.14)
    pill.layer.cornerRadius = 12
    pill.layer.cornerCurve = .continuous

    let icon = UIImageView(image: UIImage(systemName: "lock.shield.fill"))
    icon.tintColor = Ink.sea
    icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(
      pointSize: 12, weight: .semibold)

    let label = UILabel()
    label.text = "離線"
    label.font = .systemFont(ofSize: 11, weight: .semibold)
    label.textColor = Ink.sea

    let stack = UIStackView(arrangedSubviews: [icon, label])
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.axis = .horizontal
    stack.alignment = .center
    stack.spacing = 4
    pill.addSubview(stack)

    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: pill.topAnchor, constant: 5),
      stack.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -5),
      stack.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 8),
      stack.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -8),
    ])
    pill.setContentHuggingPriority(.required, for: .horizontal)
    pill.setContentCompressionResistancePriority(.required, for: .horizontal)
    return pill
  }

  private func makeDemoCard() -> UIView {
    let card = makeCardContainer()

    modeDot.translatesAutoresizingMaskIntoConstraints = false
    modeDot.layer.cornerRadius = 4
    NSLayoutConstraint.activate([
      modeDot.widthAnchor.constraint(equalToConstant: 8),
      modeDot.heightAnchor.constraint(equalToConstant: 8),
    ])

    modeStatusLabel.font = .systemFont(ofSize: 13, weight: .semibold)
    modeStatusLabel.textColor = .label

    countLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    countLabel.textColor = Ink.subtle
    countLabel.setContentHuggingPriority(.required, for: .horizontal)

    let statusRow = UIStackView(arrangedSubviews: [modeDot, modeStatusLabel, UIView(), countLabel])
    statusRow.axis = .horizontal
    statusRow.alignment = .center
    statusRow.spacing = 6

    textView.delegate = self
    textView.translatesAutoresizingMaskIntoConstraints = false
    textView.font = .systemFont(ofSize: 22, weight: .medium)
    textView.textColor = .label
    textView.backgroundColor = Ink.canvas
    textView.layer.cornerRadius = 12
    textView.layer.cornerCurve = .continuous
    textView.layer.borderWidth = 1
    textView.layer.borderColor = UIColor.separator.withAlphaComponent(0.45).cgColor
    textView.textContainerInset = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
    textView.autocapitalizationType = .none
    textView.spellCheckingType = .no
    textView.smartQuotesType = .no
    textView.smartDashesType = .no
    textView.smartInsertDeleteType = .no
    textView.inputAssistantItem.leadingBarButtonGroups = []
    textView.inputAssistantItem.trailingBarButtonGroups = []
    textView.accessibilityLabel = "KINFX 速成輸入測試區"
    textView.heightAnchor.constraint(equalToConstant: 106).isActive = true

    placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
    placeholderLabel.text = "試打「女木」 VD → 好"
    placeholderLabel.font = .systemFont(ofSize: 15)
    placeholderLabel.textColor = Ink.subtle
    placeholderLabel.numberOfLines = 0
    placeholderLabel.isUserInteractionEnabled = false
    textView.addSubview(placeholderLabel)
    NSLayoutConstraint.activate([
      placeholderLabel.topAnchor.constraint(equalTo: textView.topAnchor, constant: 11),
      placeholderLabel.leadingAnchor.constraint(equalTo: textView.leadingAnchor, constant: 15),
      placeholderLabel.trailingAnchor.constraint(
        equalTo: textView.frameLayoutGuide.trailingAnchor, constant: -15),
    ])

    modeBannerLabel.font = .systemFont(ofSize: 12, weight: .regular)
    modeBannerLabel.textColor = Ink.subtle
    modeBannerLabel.numberOfLines = 0

    switchKeyboardButton.addAction(
      UIAction { [weak self] _ in
        guard let self else { return }
        self.applyKeyboardMode(useSystem: !self.useSystemKeyboard, reload: true)
      }, for: .touchUpInside)

    var clearConfig = UIButton.Configuration.gray()
    clearConfig.title = "清空"
    clearConfig.image = UIImage(systemName: "trash")
    clearConfig.imagePadding = 5
    clearConfig.cornerStyle = .medium
    clearConfig.contentInsets = NSDirectionalEdgeInsets(
      top: 8, leading: 12, bottom: 8, trailing: 12)
    clearConfig.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
      pointSize: 12, weight: .medium)
    clearConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
      incoming in
      var out = incoming
      out.font = .systemFont(ofSize: 13, weight: .semibold)
      return out
    }
    clearButton.configuration = clearConfig
    clearButton.addAction(
      UIAction { [weak self] _ in
        guard let self else { return }
        self.textView.text = ""
        self.board.reset()
        self.updateEditorState()
      }, for: .touchUpInside)

    toggleKeyboardButton.addAction(
      UIAction { [weak self] _ in
        guard let self else { return }
        if self.textView.isFirstResponder {
          self.board.reset()
          self.textView.resignFirstResponder()
        } else {
          self.textView.becomeFirstResponder()
        }
        self.updateToggleButtonAppearance()
      }, for: .touchUpInside)
    updateToggleButtonAppearance()

    let controlsRow = UIStackView(arrangedSubviews: [
      switchKeyboardButton, clearButton, toggleKeyboardButton,
    ])
    controlsRow.axis = .horizontal
    controlsRow.alignment = .fill
    controlsRow.spacing = 8
    switchKeyboardButton.setContentHuggingPriority(.defaultLow, for: .horizontal)
    clearButton.setContentHuggingPriority(.required, for: .horizontal)
    toggleKeyboardButton.setContentHuggingPriority(.required, for: .horizontal)

    let stack = UIStackView(arrangedSubviews: [statusRow, textView, modeBannerLabel, controlsRow])
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.axis = .vertical
    stack.spacing = 10
    card.addSubview(stack)

    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
      stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
      stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
      stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
    ])

    return card
  }

  private func makeOnboardingCard() -> UIView {
    let card = makeCardContainer()

    let titleLabel = UILabel()
    titleLabel.text = "加入 iPhone 鍵盤"
    titleLabel.font = .systemFont(ofSize: 17, weight: .bold)
    titleLabel.textColor = .label

    let pathBox = UIView()
    pathBox.backgroundColor = accentColor.withAlphaComponent(0.10)
    pathBox.layer.cornerRadius = 10
    pathBox.layer.cornerCurve = .continuous

    let zhPath = UILabel()
    zhPath.text = "設定 › 一般 › 鍵盤 › 鍵盤 › 新增鍵盤"
    zhPath.font = .systemFont(ofSize: 14, weight: .semibold)
    zhPath.textColor = Ink.sea
    zhPath.numberOfLines = 0

    let pathStack = UIStackView(arrangedSubviews: [zhPath])
    pathStack.spacing = 3
    pathBox.addSubview(pathStack)
    NSLayoutConstraint.activate([
      pathStack.topAnchor.constraint(equalTo: pathBox.topAnchor, constant: 10),
      pathStack.leadingAnchor.constraint(equalTo: pathBox.leadingAnchor, constant: 12),
      pathStack.trailingAnchor.constraint(equalTo: pathBox.trailingAnchor, constant: -12),
      pathStack.bottomAnchor.constraint(equalTo: pathBox.bottomAnchor, constant: -10),
    ])

    let steps = [("1", "選擇「KINFX 速成」。"), ("2", "打字時長按系統地球鍵，切換至 KINFX 速成。")]
    let stepsStack = UIStackView()
    stepsStack.axis = .vertical
    stepsStack.spacing = 10
    for (number, detail) in steps {
      stepsStack.addArrangedSubview(makeStepRow(number: number, text: detail))
    }

    let noFullAccessBanner = makeNoticeBanner()

    var settingsConfig = UIButton.Configuration.filled()
    settingsConfig.title = "開啟系統設定"
    settingsConfig.image = UIImage(systemName: "gearshape.fill")
    settingsConfig.imagePadding = 8
    settingsConfig.baseBackgroundColor = accentColor
    settingsConfig.baseForegroundColor = .white
    settingsConfig.cornerStyle = .medium
    settingsConfig.contentInsets = NSDirectionalEdgeInsets(
      top: 12, leading: 16, bottom: 12, trailing: 16)
    settingsConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
      incoming in
      var out = incoming
      out.font = .systemFont(ofSize: 15, weight: .semibold)
      return out
    }

    let openSettingsButton = UIButton(
      configuration: settingsConfig,
      primaryAction: UIAction { _ in
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
      })

    let stack = UIStackView(arrangedSubviews: [
      titleLabel,
      pathBox,
      stepsStack,
      noFullAccessBanner,
      openSettingsButton,
    ])
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.axis = .vertical
    stack.spacing = 12
    card.addSubview(stack)

    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
      stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
      stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
      stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
    ])

    return card
  }

  private func makeStepRow(number: String, text: String) -> UIView {
    let badge = UILabel()
    badge.translatesAutoresizingMaskIntoConstraints = false
    badge.text = number
    badge.font = .monospacedDigitSystemFont(ofSize: 12, weight: .bold)
    badge.textColor = Ink.sea
    badge.textAlignment = .center
    badge.backgroundColor = accentColor.withAlphaComponent(0.14)
    badge.layer.cornerRadius = 11
    badge.clipsToBounds = true
    NSLayoutConstraint.activate([
      badge.widthAnchor.constraint(equalToConstant: 22),
      badge.heightAnchor.constraint(equalToConstant: 22),
    ])

    let label = UILabel()
    label.text = text
    label.font = .systemFont(ofSize: 14, weight: .regular)
    label.textColor = .label
    label.numberOfLines = 0

    let row = UIStackView(arrangedSubviews: [badge, label])
    row.axis = .horizontal
    row.alignment = .top
    row.spacing = 10
    return row
  }

  private func makeNoticeBanner() -> UIView {
    let box = UIView()
    box.backgroundColor = Ink.sea.withAlphaComponent(0.10)
    box.layer.cornerRadius = 10
    box.layer.cornerCurve = .continuous

    let icon = UIImageView(image: UIImage(systemName: "checkmark.shield.fill"))
    icon.tintColor = Ink.sea
    icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(
      pointSize: 16, weight: .semibold)
    icon.setContentHuggingPriority(.required, for: .horizontal)

    let label = UILabel()
    label.text = "字庫留在裝置上，毋須開啟「允許完整取用」。"
    label.font = .systemFont(ofSize: 12.5, weight: .medium)
    label.textColor = .label
    label.numberOfLines = 0

    let stack = UIStackView(arrangedSubviews: [icon, label])
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.axis = .horizontal
    stack.alignment = .center
    stack.spacing = 8
    box.addSubview(stack)

    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: box.topAnchor, constant: 10),
      stack.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
      stack.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -12),
      stack.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -10),
    ])
    return box
  }

  private func makeCardContainer() -> UIView {
    let card = UIView()
    card.backgroundColor = .secondarySystemGroupedBackground
    card.layer.cornerRadius = 21
    card.layer.cornerCurve = .continuous
    card.layer.borderWidth = 0.5
    card.layer.borderColor = UIColor.separator.withAlphaComponent(0.35).cgColor
    return card
  }

  // MARK: - Keyboard Mode & State

  private func applyKeyboardMode(useSystem: Bool, reload: Bool) {
    useSystemKeyboard = useSystem
    board.reset()

    if useSystem {
      textView.inputView = nil
      textView.autocorrectionType = .default
      modeDot.backgroundColor = .systemOrange
      modeStatusLabel.text = "系統鍵盤"
      modeBannerLabel.text = "長按系統地球鍵，選擇 KINFX 速成。"
    } else {
      board.resize = { [weak self] height in
        guard let self, currentHeight != height else { return }
        currentHeight = height
        DispatchQueue.main.async { [weak self] in
          guard let self, self.currentHeight == height else { return }
          let active = self.textView.inputView === self.boardHost
          self.boardHost = BoardInputHostView(board: self.board, height: height)
          if active {
            self.textView.inputView = self.boardHost
            self.textView.reloadInputViews()
          }
        }
      }
      textView.inputView = boardHost
      textView.autocorrectionType = .no
      modeDot.backgroundColor = Ink.sea
      modeStatusLabel.text = "試打區"
      modeBannerLabel.text = "空格翻頁　·　上掃展開　·　長按地球開表情"
    }

    var config = useSystem ? UIButton.Configuration.filled() : UIButton.Configuration.tinted()
    config.title = useSystem ? "返回內建速成" : "切換系統鍵盤"
    config.image = UIImage(systemName: useSystem ? "keyboard" : "globe")
    config.imagePadding = 6
    config.cornerStyle = .medium
    config.baseBackgroundColor = useSystem ? .systemOrange : accentColor
    config.baseForegroundColor = useSystem ? .white : Ink.sea
    config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
    config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
      pointSize: 13, weight: .semibold)
    config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
      var out = incoming
      out.font = .systemFont(ofSize: 13, weight: .semibold)
      return out
    }
    switchKeyboardButton.configuration = config

    if reload {
      if !textView.isFirstResponder {
        textView.becomeFirstResponder()
      }
      textView.reloadInputViews()
      updateToggleButtonAppearance()
    }
  }

  private func updateEditorState() {
    let text = textView.text ?? ""
    placeholderLabel.isHidden = !text.isEmpty
    countLabel.text = "\(text.count) 字"
    clearButton.isEnabled = !text.isEmpty
  }

  private func updateToggleButtonAppearance() {
    var config = UIButton.Configuration.gray()
    config.image = UIImage(
      systemName: textView.isFirstResponder ? "keyboard.chevron.compact.down" : "keyboard")
    config.cornerStyle = .medium
    config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10)
    config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
      pointSize: 13, weight: .medium)
    toggleKeyboardButton.configuration = config
    toggleKeyboardButton.accessibilityLabel = textView.isFirstResponder ? "收起鍵盤" : "顯示鍵盤"
  }

  // MARK: - UITextViewDelegate

  func textViewDidBeginEditing(_ textView: UITextView) {
    textView.layer.borderColor = accentColor.withAlphaComponent(0.18).cgColor
    updateToggleButtonAppearance()
  }

  func textViewDidEndEditing(_ textView: UITextView) {
    textView.layer.borderColor = UIColor.separator.withAlphaComponent(0.45).cgColor
    board.reset()
    updateToggleButtonAppearance()
  }

  func textViewDidChange(_ textView: UITextView) {
    updateEditorState()
  }

  // MARK: - Keyboard Avoidance

  private func observeKeyboard() {
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleKeyboardNotification(_:)),
      name: UIResponder.keyboardWillChangeFrameNotification,
      object: nil
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleKeyboardNotification(_:)),
      name: UIResponder.keyboardWillHideNotification,
      object: nil
    )
  }

  @objc private func handleKeyboardNotification(_ notification: Notification) {
    guard let info = notification.userInfo else { return }

    let duration =
      (info[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.25
    let curveRaw =
      ((info[UIResponder.keyboardAnimationCurveUserInfoKey] as? NSNumber)?.uintValue ?? 7) << 16
    let options = UIView.AnimationOptions(rawValue: curveRaw)

    let bottomInset: CGFloat
    if notification.name == UIResponder.keyboardWillHideNotification {
      bottomInset = 24
    } else if let endFrame = info[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
      let converted = view.convert(endFrame, from: nil)
      let overlap = max(0, view.bounds.maxY - converted.minY)
      bottomInset = max(24, overlap - view.safeAreaInsets.bottom + 16)
    } else {
      bottomInset = 24
    }

    UIView.animate(withDuration: duration, delay: 0, options: options) {
      self.scrollView.contentInset.bottom = bottomInset
      self.scrollView.verticalScrollIndicatorInsets.bottom = max(0, bottomInset - 16)
    }
  }
}