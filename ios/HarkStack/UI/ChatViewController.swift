import UIKit
import PhotosUI
import UniformTypeIdentifiers

final class ChatViewController: UIViewController, UITableViewDataSource, UITableViewDelegate,
                                UITextViewDelegate, PHPickerViewControllerDelegate, UIDocumentPickerDelegate {
    private let store: AccountStore
    private let accountId: String?
    private let legacyAccount: AccountStore.LegacyAccount?

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let backdrop = CAGradientLayer()
    private let composerBar = UIView()
    private let inputField = UITextView()
    private let placeholder = UILabel()
    private let readOnlyLabel = UILabel()
    private let sendButton = ComposerActionButton(frame: .zero)
    private let attachButton = UIButton(type: .system)
    private let attachmentStrip = UIStackView()
    private let composerStack = UIStackView()
    private let inputRow = UIView()
    private let inputGlass = GlassSurfaceView()
    private let headerRows = UIStackView()
    private let noticeRow = UIView()
    private var noticeBanner: NoticeBannerView?
    private var inputHeight: NSLayoutConstraint!
    private var inputLeading: NSLayoutConstraint!
    private var inputTrailing: NSLayoutConstraint!
    private var measuredInputWidth: CGFloat = 0
    private var sendWidth: NSLayoutConstraint!
    private let pinnedBar = UIView()
    private let pinnedBody = UILabel()
    private let scrollDownButton = UIButton(type: .system)
    private let unseenBadge = InsetLabel(insets: Theme.Layout.badgeInsets)
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let navAvatar = AvatarView()
    private var titleWidth: NSLayoutConstraint!
    private var titleHeight: NSLayoutConstraint!
    private var titleGlassHeight: NSLayoutConstraint!
    private var controlsHeight: NSLayoutConstraint!
    private var controlsGlassHeight: NSLayoutConstraint!

    private var importing = false {
        didSet {
            attachButton.isEnabled = !importing && !submitting
            attachmentStrip.isUserInteractionEnabled = !importing && !submitting
            refreshAttachmentStrip()
            updateSendButton()
        }
    }
    private var submitting = false
    private var pendingFiles: [UploadAttachment] = []
    private var nearBottom = true
    private var unseenCount = 0
    private var approvalExpanded = false
    private var finder = ChatFinder()
    private var lastMessageCount = 0
    private var composerBottom: NSLayoutConstraint?
    private enum SyncPhase { case idle, syncing, failed(String) }
    private var syncPhase: SyncPhase = .idle
    private var cachedCookieHeader: String?
    private let emptyView = UIView()
    private let emptySpinner = UIActivityIndicatorView(style: .medium)
    private let emptyTitle = UILabel()
    private let emptyDetail = UILabel()
    private let emptyRetry = UIButton(type: .system)

    enum Row {
        case datePill(String)
        case message(index: Int, first: Bool, last: Bool)
        case typing(String)
        case approval(ApprovalRequest)
        case empty(String)
    }
    private var rows: [Row] = []

    init(store: AccountStore, accountId: String) {
        self.store = store
        self.accountId = accountId
        self.legacyAccount = nil
        super.init(nibName: nil, bundle: nil)
    }
    init(store: AccountStore, legacyAccount: AccountStore.LegacyAccount) {
        self.store = store
        self.accountId = nil
        self.legacyAccount = legacyAccount
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var account: Account? { accountId.flatMap { store.account(id: $0) } }
    private var readState = ChatReadState()
    private var messages: [ChatMessage] { readState.displayed?.messages ?? legacyAccount?.messages ?? [] }
    private var busy: ChatService.BusyAction? {
        accountId.flatMap { ChatService.shared.busyAction(accountId: $0) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.bgChat
        view.layer.insertSublayer(backdrop, at: 0)
        updateBackdrop()
        navigationItem.backButtonTitle = "返回"
        setupNav()
        setupTable()
        setupPinnedBar()
        setupComposer()
        setupScrollDown()
        NotificationCenter.default.addObserver(
            self, selector: #selector(storeChanged),
            name: AccountStore.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(storeChanged),
            name: ChatService.busyChangedNotification, object: nil)
        setupEmptyView()
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardWillChangeFrame(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        reload(scrollToBottom: true)
        if let accountId {
            Task { await self.performSync(accountId: accountId) }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateNavigationAppearance()

        // Keyboard notifications are ignored off-screen; don't come back
        // with the composer stuck in the raised position.
        if !inputField.isFirstResponder { composerBottom?.constant = 0 }
    }

    private func updateNavigationAppearance() {
        // Keep the native back item's surface on the same height scale as
        // the title and trailing controls, including UIKit's compact bar.
        let regular = navigationAppearance(compact: false)
        let compact = navigationAppearance(compact: true)
        navigationItem.standardAppearance = regular
        navigationItem.compactAppearance = compact
        navigationItem.scrollEdgeAppearance = regular
        navigationItem.compactScrollEdgeAppearance = compact
    }

    private func navigationAppearance(compact: Bool) -> UINavigationBarAppearance {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.backgroundEffect = UIBlurEffect(style: .systemThinMaterial)
        appearance.backgroundColor = Theme.bgChat.withAlphaComponent(Theme.Effect.chatBarOpacity)
        appearance.shadowColor = .clear
        let back = UIImage(systemName: "chevron.left", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: Theme.Icon.navigation, weight: .medium))
        appearance.setBackIndicatorImage(back, transitionMaskImage: back)
        appearance.backButtonAppearance.normal.backgroundImage = GlassSurfaceView.navigationButtonImage(
            traits: traitCollection, compact: compact)
        appearance.backButtonAppearance.highlighted.backgroundImage = appearance.backButtonAppearance.normal.backgroundImage
        // Scope the chat appearance to its item so pushing account info
        // and interactive back gestures keep each screen's own chrome.
        return appearance
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop.frame = view.bounds
        CATransaction.commit()
        if measuredInputWidth != inputField.bounds.width { updateInputHeight() }
        if let titleView = navigationItem.titleView as? NavigationTitleButton {
            let compact = traitCollection.verticalSizeClass == .compact
            let available = view.safeAreaLayoutGuide.layoutFrame.width
                - Theme.Layout.touchTarget * 3 - Theme.Space.extra
            let preferred = compact
                ? Theme.Layout.Navigation.compactTitleWidth : Theme.Layout.Navigation.titleWidth
            let width = max(Theme.Layout.Navigation.minimumTitleWidth, min(preferred, available))
            titleView.preferredWidth = width
            titleWidth.constant = width
            let height = compact ? Theme.Layout.Navigation.compactHeight : Theme.Layout.Navigation.height
            let glassHeight = compact ? Theme.Layout.Navigation.compactGlassHeight : Theme.Layout.Navigation.glassHeight
            titleView.preferredHeight = height
            titleHeight.constant = height
            titleGlassHeight.constant = glassHeight
            controlsHeight.constant = height
            controlsGlassHeight.constant = glassHeight
        }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        updateBackdrop()
        subtitleLabel.isHidden = traitCollection.verticalSizeClass == .compact
        if isViewLoaded { updateNavigationAppearance() }
    }

    private func updateBackdrop() {
        backdrop.colors = [Theme.bgChat, Theme.chatFade].map { $0.resolvedColor(with: traitCollection).cgColor }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        readState.isVisible = true
        markDisplayedRowsReadIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        readState.isVisible = false
        view.endEditing(true)
    }

    private func setupNav() {
        let titleStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        titleStack.axis = .vertical
        titleStack.alignment = .center
        titleStack.spacing = 0
        titleLabel.font = Theme.Font.title
        titleLabel.textColor = Theme.text
        titleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.font = Theme.Font.caption
        subtitleLabel.textColor = Theme.text2
        subtitleLabel.isHidden = traitCollection.verticalSizeClass == .compact
        subtitleLabel.adjustsFontSizeToFitWidth = true
        subtitleLabel.minimumScaleFactor = 0.9
        subtitleLabel.lineBreakMode = .byTruncatingTail
        let titleButton = NavigationTitleButton(frame: .zero)
        titleButton.frame = CGRect(origin: .zero, size: titleButton.intrinsicContentSize)
        titleButton.setContentCompressionResistancePriority(.required, for: .vertical)
        let titleGlass = GlassSurfaceView()
        titleButton.addSubview(titleGlass)
        titleGlass.translatesAutoresizingMaskIntoConstraints = false
        titleButton.addSubview(titleStack)
        titleStack.translatesAutoresizingMaskIntoConstraints = false
        titleStack.isUserInteractionEnabled = false
        // UINavigationBar also performs Auto Layout fitting. The labels'
        // compression resistance must not expand a long title beyond the
        // preferred navigation width supplied by the button.
        titleWidth = titleButton.widthAnchor.constraint(equalToConstant: Theme.Layout.Navigation.titleWidth)
        titleHeight = titleButton.heightAnchor.constraint(equalToConstant: Theme.Layout.Navigation.height)
        titleGlassHeight = titleGlass.heightAnchor.constraint(equalToConstant: Theme.Layout.Navigation.glassHeight)
        NSLayoutConstraint.activate([
            titleWidth,
            titleHeight,
            titleGlass.leadingAnchor.constraint(equalTo: titleButton.leadingAnchor),
            titleGlass.trailingAnchor.constraint(equalTo: titleButton.trailingAnchor),
            titleGlass.centerYAnchor.constraint(equalTo: titleButton.centerYAnchor),
            titleGlassHeight,
            titleStack.centerXAnchor.constraint(equalTo: titleButton.centerXAnchor),
            titleStack.centerYAnchor.constraint(equalTo: titleButton.centerYAnchor),
            titleStack.widthAnchor.constraint(equalTo: titleButton.widthAnchor,
                constant: -2 * Theme.Layout.Navigation.titleHorizontalInset),
        ])
        titleButton.accessibilityLabel = "账号信息"
        titleButton.accessibilityIdentifier = "chat.header"
        titleButton.addAction(UIAction { [weak self] _ in self?.openInfo() }, for: .touchUpInside)
        navigationItem.titleView = titleButton

        let search = PressButton(frame: .zero)
        search.setImage(UIImage(systemName: "magnifyingglass", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: Theme.Icon.navigation, weight: .regular)), for: .normal)
        search.addTarget(self, action: #selector(finderTapped), for: .touchUpInside)
        search.accessibilityLabel = "搜索对话"
        search.accessibilityIdentifier = "chat.search"

        // Telegram's compact avatar sits inside a full 44pt hit target.
        let avatarButton = PressButton(frame: .zero)
        avatarButton.accessibilityLabel = "账号信息"
        avatarButton.accessibilityIdentifier = "chat.avatar"
        avatarButton.addAction(UIAction { [weak self] _ in self?.openInfo() }, for: .touchUpInside)
        avatarButton.addSubview(navAvatar)
        navAvatar.isUserInteractionEnabled = false
        navAvatar.isAccessibilityElement = false
        navAvatar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            navAvatar.centerXAnchor.constraint(equalTo: avatarButton.centerXAnchor),
            navAvatar.centerYAnchor.constraint(equalTo: avatarButton.centerYAnchor),
            navAvatar.widthAnchor.constraint(equalToConstant: Theme.Layout.Navigation.avatar),
            navAvatar.heightAnchor.constraint(equalTo: navAvatar.widthAnchor),
        ])
        let controls = UIStackView(arrangedSubviews: [search, avatarButton])
        controls.distribution = .fillEqually
        let group = UIView()
        let glass = GlassSurfaceView()
        for child in [glass, controls] {
            group.addSubview(child)
            child.translatesAutoresizingMaskIntoConstraints = false
        }
        controlsHeight = group.heightAnchor.constraint(equalToConstant: Theme.Layout.Navigation.height)
        controlsGlassHeight = glass.heightAnchor.constraint(equalToConstant: Theme.Layout.Navigation.glassHeight)
        NSLayoutConstraint.activate([
            group.widthAnchor.constraint(equalToConstant: Theme.Layout.touchTarget * 2),
            controlsHeight,
            glass.leadingAnchor.constraint(equalTo: group.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: group.trailingAnchor),
            glass.centerYAnchor.constraint(equalTo: group.centerYAnchor),
            controlsGlassHeight,
            controls.leadingAnchor.constraint(equalTo: group.leadingAnchor),
            controls.trailingAnchor.constraint(equalTo: group.trailingAnchor),
            controls.topAnchor.constraint(equalTo: group.topAnchor),
            controls.bottomAnchor.constraint(equalTo: group.bottomAnchor),
        ])
        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: group)
    }

    private func setupTable() {
        tableView.accessibilityIdentifier = "chat.messages"
        tableView.dataSource = self
        tableView.delegate = self
        tableView.backgroundColor = .clear
        tableView.contentInsetAdjustmentBehavior = .never
        tableView.contentInset.bottom = Theme.Space.regular
        tableView.verticalScrollIndicatorInsets.bottom = Theme.Space.regular
        tableView.separatorStyle = .none
        tableView.register(MessageCell.self, forCellReuseIdentifier: "message")
        tableView.register(DatePillCell.self, forCellReuseIdentifier: "date")
        tableView.register(TypingCell.self, forCellReuseIdentifier: "typing")
        tableView.register(ApprovalCell.self, forCellReuseIdentifier: "approval")
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "plain")
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = Theme.Layout.estimatedMessageHeight
        tableView.keyboardDismissMode = .interactive
        view.addSubview(tableView)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        headerRows.axis = .vertical
        headerRows.spacing = Theme.Space.xs
        view.addSubview(headerRows)
        headerRows.translatesAutoresizingMaskIntoConstraints = false
        noticeRow.isHidden = true
        NSLayoutConstraint.activate([
            headerRows.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor,
                constant: Theme.Layout.bubbleEdge),
            headerRows.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor,
                constant: -Theme.Layout.bubbleEdge),
            headerRows.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            tableView.topAnchor.constraint(equalTo: headerRows.bottomAnchor),
        ])
    }

    private func setupPinnedBar() {
        pinnedBar.backgroundColor = Theme.composerBg
        let accentBar = UIView()
        accentBar.backgroundColor = Theme.warn
        accentBar.layer.cornerRadius = Theme.Space.hairline
        let pinnedTitle = UILabel()
        pinnedTitle.text = "额度预警"
        pinnedTitle.font = Theme.Font.emphasis
        pinnedTitle.textColor = Theme.text
        pinnedTitle.setContentCompressionResistancePriority(.required, for: .horizontal)
        pinnedBody.font = Theme.Font.detail
        pinnedBody.textColor = Theme.text2
        pinnedBody.lineBreakMode = .byTruncatingTail
        let stack = UIStackView(arrangedSubviews: [pinnedTitle, pinnedBody])
        stack.alignment = .center
        stack.spacing = Theme.Space.medium
        for sub in [accentBar, stack] {
            pinnedBar.addSubview(sub)
            sub.translatesAutoresizingMaskIntoConstraints = false
        }
        let pinnedHeight = pinnedBar.heightAnchor.constraint(equalToConstant: Theme.Layout.Banner.minimumHeight)
        pinnedHeight.priority = .defaultHigh
        let accentBottom = accentBar.bottomAnchor.constraint(equalTo: pinnedBar.bottomAnchor,
                                                            constant: -Theme.Space.small)
        accentBottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            accentBar.leadingAnchor.constraint(equalTo: pinnedBar.leadingAnchor, constant: Theme.Space.regular),
            accentBar.topAnchor.constraint(equalTo: pinnedBar.topAnchor, constant: Theme.Space.small),
            accentBottom,
            accentBar.widthAnchor.constraint(equalToConstant: Theme.Space.xxs),
            stack.leadingAnchor.constraint(equalTo: accentBar.trailingAnchor, constant: Theme.Space.medium),
            stack.trailingAnchor.constraint(equalTo: pinnedBar.trailingAnchor, constant: -Theme.Space.page),
            stack.centerYAnchor.constraint(equalTo: pinnedBar.centerYAnchor),
            pinnedHeight,
        ])
        headerRows.addArrangedSubview(noticeRow)
        headerRows.addArrangedSubview(pinnedBar)
        pinnedBar.translatesAutoresizingMaskIntoConstraints = false
        Theme.round(pinnedBar, radius: Theme.Radius.control)
        pinnedBar.isHidden = true
    }

    private func showNotice(_ message: String, isError: Bool) {
        noticeBanner?.removeFromSuperview()
        let banner = NoticeBannerView(message: message, isError: isError)
        noticeBanner = banner
        noticeRow.addSubview(banner)
        banner.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            banner.leadingAnchor.constraint(equalTo: noticeRow.leadingAnchor),
            banner.trailingAnchor.constraint(equalTo: noticeRow.trailingAnchor),
            banner.topAnchor.constraint(equalTo: noticeRow.topAnchor, constant: Theme.Space.xs),
            banner.bottomAnchor.constraint(equalTo: noticeRow.bottomAnchor, constant: -Theme.Space.xs),
        ])
        banner.onClose = { [weak self, weak banner] in
            guard let self, self.noticeBanner === banner else { return }
            self.noticeRow.isHidden = true
            self.noticeBanner?.removeFromSuperview()
            self.noticeBanner = nil
            self.view.layoutIfNeeded()
        }
        noticeRow.isHidden = false
        view.layoutIfNeeded()
        UIAccessibility.post(notification: .announcement, argument: message)
        if !isError {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak banner] in banner?.onClose?() }
        }
    }

    private func setupComposer() {
        composerBar.accessibilityIdentifier = "chat.composer"
        view.addSubview(composerBar)
        composerBar.translatesAutoresizingMaskIntoConstraints = false
        composerBottom = composerBar.bottomAnchor.constraint(equalTo: view.bottomAnchor)

        let layout = Theme.Layout.Composer.self
        let glass = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
        glass.contentView.backgroundColor = Theme.navBg
        composerBar.addSubview(glass)
        glass.translatesAutoresizingMaskIntoConstraints = false
        let separator = UIView()
        separator.backgroundColor = Theme.sep
        composerBar.addSubview(separator)
        separator.translatesAutoresizingMaskIntoConstraints = false
        let safe = composerBar.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            composerBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            composerBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            composerBottom!,
            tableView.bottomAnchor.constraint(equalTo: composerBar.topAnchor),
            glass.leadingAnchor.constraint(equalTo: composerBar.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: composerBar.trailingAnchor),
            glass.topAnchor.constraint(equalTo: composerBar.topAnchor),
            glass.bottomAnchor.constraint(equalTo: composerBar.bottomAnchor),
            separator.leadingAnchor.constraint(equalTo: composerBar.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: composerBar.trailingAnchor),
            separator.topAnchor.constraint(equalTo: composerBar.topAnchor),
            separator.heightAnchor.constraint(equalToConstant: Theme.Layout.pixel),
        ])

        // Vertical stack: a hidden attachment strip collapses to zero
        // height inside a stack. As a plain subview with no height
        // constraint it left the composer's height ambiguous, and the
        // (near-black) composer could stretch over the whole table.
        attachmentStrip.axis = .horizontal
        attachmentStrip.spacing = Theme.Space.small
        attachmentStrip.isLayoutMarginsRelativeArrangement = true
        attachmentStrip.directionalLayoutMargins = Theme.Layout.Attachment.stripInsets
        attachmentStrip.isHidden = true
        composerStack.axis = .vertical
        composerStack.spacing = Theme.Space.small
        composerStack.addArrangedSubview(attachmentStrip)
        composerStack.addArrangedSubview(inputRow)
        let content = glass.contentView
        content.addSubview(composerStack)
        composerStack.translatesAutoresizingMaskIntoConstraints = false

        attachButton.setImage(UIImage(systemName: "paperclip", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: Theme.Icon.attachment, weight: .regular)), for: .normal)
        attachButton.tintColor = Theme.text2
        attachButton.accessibilityLabel = "添加附件"
        attachButton.accessibilityIdentifier = "chat.attach"
        attachButton.addAction(UIAction { [weak self] _ in self?.attachTapped() }, for: .touchUpInside)

        inputField.font = Theme.Font.body
        inputField.textColor = Theme.text
        inputField.tintColor = Theme.accent
        inputField.backgroundColor = .clear
        inputGlass.maximumCornerRadius = layout.fieldHeight / 2
        Theme.round(inputField, radius: layout.fieldHeight / 2)
        inputField.textContainer.lineFragmentPadding = 0
        inputField.textContainerInset = layout.textInsets
        inputField.isScrollEnabled = false
        inputField.delegate = self
        inputField.accessibilityLabel = "输入消息"
        inputField.accessibilityIdentifier = "chat.input"

        placeholder.text = "Message"
        placeholder.textColor = Theme.text2
        placeholder.font = inputField.font
        placeholder.isUserInteractionEnabled = false
        placeholder.isAccessibilityElement = false
        sendButton.isHidden = true
        sendButton.accessibilityIdentifier = "chat.send"
        sendButton.addAction(UIAction { [weak self] _ in self?.sendTapped() }, for: .touchUpInside)

        readOnlyLabel.text = "旧版记录 · 只读"
        readOnlyLabel.font = Theme.Font.detail
        readOnlyLabel.textColor = Theme.text2
        readOnlyLabel.isHidden = legacyAccount == nil
        for sub in [inputGlass, attachButton, inputField, placeholder, sendButton, readOnlyLabel] {
            inputRow.addSubview(sub)
            sub.translatesAutoresizingMaskIntoConstraints = false
        }
        inputHeight = inputField.heightAnchor.constraint(equalToConstant: layout.fieldHeight)
        inputLeading = inputField.leadingAnchor.constraint(equalTo: inputRow.leadingAnchor, constant: layout.sideInset)
        inputTrailing = inputField.trailingAnchor.constraint(equalTo: inputRow.trailingAnchor, constant: -layout.verticalInset)
        sendWidth = sendButton.widthAnchor.constraint(equalToConstant: layout.actionWidth)
        NSLayoutConstraint.activate([
            inputGlass.leadingAnchor.constraint(equalTo: inputField.leadingAnchor),
            inputGlass.trailingAnchor.constraint(equalTo: inputField.trailingAnchor),
            inputGlass.topAnchor.constraint(equalTo: inputField.topAnchor),
            inputGlass.bottomAnchor.constraint(equalTo: inputField.bottomAnchor),
            composerStack.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            composerStack.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            composerStack.topAnchor.constraint(equalTo: content.topAnchor),
            composerStack.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            attachButton.leadingAnchor.constraint(equalTo: inputRow.leadingAnchor, constant: layout.borderInset),
            attachButton.bottomAnchor.constraint(equalTo: inputRow.bottomAnchor),
            attachButton.widthAnchor.constraint(equalToConstant: layout.attachmentWidth),
            attachButton.heightAnchor.constraint(equalToConstant: layout.panelHeight),
            inputLeading, inputTrailing,
            inputField.topAnchor.constraint(equalTo: inputRow.topAnchor, constant: layout.verticalInset),
            inputField.bottomAnchor.constraint(equalTo: inputRow.bottomAnchor, constant: -layout.verticalInset),
            inputHeight,
            placeholder.leadingAnchor.constraint(equalTo: inputField.leadingAnchor, constant: inputField.textContainerInset.left),
            placeholder.topAnchor.constraint(equalTo: inputField.topAnchor, constant: inputField.textContainerInset.top),
            readOnlyLabel.centerXAnchor.constraint(equalTo: inputRow.centerXAnchor),
            readOnlyLabel.centerYAnchor.constraint(equalTo: inputRow.centerYAnchor),
            sendButton.trailingAnchor.constraint(equalTo: inputRow.trailingAnchor),
            sendButton.bottomAnchor.constraint(equalTo: attachButton.bottomAnchor),
            sendWidth,
            sendButton.heightAnchor.constraint(equalToConstant: layout.panelHeight),
        ])
        updateSendButton()
    }

    /// Grow with content up to 132pt, then scroll inside. A fixed height
    /// constraint keeps the composer height unambiguous at every line count.
    private func updateInputHeight() {
        let width = inputField.bounds.width
        guard width > 0 else { return }
        measuredInputWidth = width
        let fit = ceil(inputField.sizeThatFits(
            CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        inputField.isScrollEnabled = fit > Theme.Layout.Composer.maximumFieldHeight
        let target = min(max(fit, Theme.Layout.Composer.fieldHeight), Theme.Layout.Composer.maximumFieldHeight)
        if inputHeight.constant != target {
            inputHeight.constant = target
        }
    }

    private func setupScrollDown() {
        scrollDownButton.backgroundColor = Theme.scrollBtnBg
        scrollDownButton.layer.cornerRadius = Theme.Layout.touchTarget / 2
        scrollDownButton.layer.shadowColor = UIColor.black.cgColor
        scrollDownButton.layer.shadowOpacity = Theme.Effect.controlShadow
        scrollDownButton.layer.shadowRadius = Theme.Effect.shadowRadius
        scrollDownButton.layer.shadowOffset = Theme.Effect.shadowOffset
        scrollDownButton.setImage(UIImage(systemName: "chevron.down", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: Theme.Icon.navigation, weight: .semibold)), for: .normal)
        scrollDownButton.tintColor = Theme.accent
        scrollDownButton.accessibilityLabel = "回到底部"
        scrollDownButton.addAction(UIAction { [weak self] _ in
            self?.scrollToBottom(animated: true)
            self?.unseenCount = 0
            self?.updateScrollDown()
        }, for: .touchUpInside)
        view.addSubview(scrollDownButton)
        scrollDownButton.translatesAutoresizingMaskIntoConstraints = false
        unseenBadge.backgroundColor = Theme.primaryFill
        unseenBadge.textColor = .white
        unseenBadge.font = Theme.Font.badge
        unseenBadge.textAlignment = .center
        unseenBadge.layer.cornerRadius = Theme.Layout.badgeDiameter / 2
        unseenBadge.clipsToBounds = true
        unseenBadge.isAccessibilityElement = false
        view.addSubview(unseenBadge)
        unseenBadge.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scrollDownButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -Theme.Space.regular),
            scrollDownButton.bottomAnchor.constraint(equalTo: composerBar.topAnchor, constant: -Theme.Space.regular),
            scrollDownButton.widthAnchor.constraint(equalToConstant: Theme.Layout.touchTarget),
            scrollDownButton.heightAnchor.constraint(equalTo: scrollDownButton.widthAnchor),
            unseenBadge.centerXAnchor.constraint(equalTo: scrollDownButton.centerXAnchor),
            unseenBadge.bottomAnchor.constraint(equalTo: scrollDownButton.topAnchor, constant: Theme.Space.medium),
            unseenBadge.heightAnchor.constraint(equalToConstant: Theme.Layout.badgeDiameter),
            unseenBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: Theme.Layout.badgeDiameter),
        ])
        updateScrollDown()
    }

    private func updateScrollDown() {
        let show = !nearBottom
        scrollDownButton.isHidden = !show
        unseenBadge.isHidden = !show || unseenCount == 0
        unseenBadge.text = unseenCount > 99 ? "99+" : "\(unseenCount)"
        scrollDownButton.accessibilityValue = unseenCount > 0 ? "\(unseenCount) 条新消息" : nil
    }

    @objc private func storeChanged() { reload(scrollToBottom: false) }

    @objc private func openInfo() {
        let info = InfoViewController(store: store, accountId: accountId, legacyAccount: legacyAccount)
        info.hidesBottomBarWhenPushed = true
        navigationController?.pushViewController(info, animated: true)
    }

    private func reload(scrollToBottom: Bool) {
        // Read receipts and table rows must refer to the same store snapshot.
        let account = self.account
        readState.displayed = account
        // Cache the session cookie once per reload; cellForRow must not
        // hit the keychain for every cell.
        if let account, !account.expired {
            cachedCookieHeader = try? AuthService.loadSession(store: store, account: account).header
        } else {
            cachedCookieHeader = nil
        }
        // Header
        if let account {
            titleLabel.text = Format.accountTitle(account)
            navAvatar.configure(id: account.id, title: Format.accountTitle(account), fontSize: Theme.TypeSize.caption)
            let lowQuota = (Format.minRemaining(account.quota) ?? 100) < 20 && !account.expired
            let identity = account.email.isEmpty || account.email == titleLabel.text ? "Hark" : account.email
            if busy == .send {
                subtitleLabel.text = "正在输入…"
                subtitleLabel.textColor = Theme.accent
            } else if busy == .approval {
                subtitleLabel.text = "处理中…"
                subtitleLabel.textColor = Theme.accent
            } else if account.expired {
                subtitleLabel.text = "登录已过期"
                subtitleLabel.textColor = Theme.danger
            } else if account.approval != nil {
                subtitleLabel.text = "待确认请求"
                subtitleLabel.textColor = Theme.accent
            } else {
                subtitleLabel.text = lowQuota ? identity : (Format.quotaSummary(account.quota) ?? identity)
                subtitleLabel.textColor = Theme.text2
            }
            pinnedBar.isHidden = !lowQuota
            pinnedBody.text = Format.quotaSummary(account.quota)
        } else if let legacyAccount {
            titleLabel.text = legacyAccount.alias
            navAvatar.configure(id: legacyAccount.id, title: legacyAccount.alias, fontSize: Theme.TypeSize.caption)
            subtitleLabel.text = "旧版只读"
            subtitleLabel.textColor = Theme.text2
            pinnedBar.isHidden = true
        }
        navigationItem.titleView?.accessibilityValue = [titleLabel.text, subtitleLabel.text]
            .compactMap { $0 }.joined(separator: "，")
        tableView.contentInset.top = Theme.Space.small
        tableView.verticalScrollIndicatorInsets.top = Theme.Space.small

        // Composer variant
        let expired = account?.expired ?? false
        let legacy = legacyAccount != nil
        inputField.isHidden = legacy
        inputGlass.isHidden = legacy
        inputField.isEditable = !expired
        inputField.alpha = expired ? 0.5 : 1
        attachButton.isHidden = expired || legacy
        inputLeading.constant = expired ? Theme.Layout.Composer.verticalInset : Theme.Layout.Composer.sideInset
        updateSendButton()

        updateEmptyView()
        buildRows()
        let newCount = messages.count
        if newCount > lastMessageCount && !nearBottom && !scrollToBottom {
            unseenCount += newCount - lastMessageCount
        }
        lastMessageCount = newCount
        tableView.reloadData()
        if finder.query == nil && (scrollToBottom || nearBottom) {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.finder.query == nil,
                      !self.tableView.isDragging, !self.tableView.isDecelerating else { return }
                self.scrollToBottom(animated: false)
            }
        }
        updateScrollDown()
        markDisplayedRowsReadIfNeeded()
        #if DEBUG && targetEnvironment(simulator)
        if UIAutomation.enabled {
            let syncing: Bool
            if case .syncing = syncPhase { syncing = true } else { syncing = false }
            UIAutomation.observePendingRecovery(in: tableView, busy: busy?.rawValue ?? "", syncing: syncing)
        }
        #endif
    }

    private func markDisplayedRowsReadIfNeeded() {
        guard readState.isVisible, viewIfLoaded?.window != nil, finder.query == nil,
              readState.displayed?.unreadMessageIds.isEmpty == false else { return }
        let visible = Set(tableView.indexPathsForVisibleRows?.compactMap { path -> Int? in
            guard path.row < rows.count else { return nil }
            if case .message(let index, _, _) = rows[path.row] { return index }
            return nil
        } ?? [])
        readState.markDisplayed(visible, in: store) { [weak self] message in
            guard let self else { return }
            self.showNotice(message, isError: true)
        }
    }

    private func buildRows() {
        rows = []
        let msgs = messages
        var lastDay: Date?
        let cal = Calendar.current
        for (index, message) in msgs.enumerated() {
            let date = Date(timeIntervalSince1970: Double(message.createdAtMs) / 1000)
            let day = cal.startOfDay(for: date)
            if lastDay != day {
                rows.append(.datePill(Format.datePill(message.createdAtMs)))
                lastDay = day
            }
            func grouped(_ a: ChatMessage, _ b: ChatMessage) -> Bool {
                a.role == b.role
                    && b.createdAtMs >= a.createdAtMs
                    && b.createdAtMs - a.createdAtMs <= 60000
                    && cal.isDate(Date(timeIntervalSince1970: Double(a.createdAtMs) / 1000),
                                  inSameDayAs: Date(timeIntervalSince1970: Double(b.createdAtMs) / 1000))
            }
            let first = index == 0 || !grouped(msgs[index - 1], message)
            let last = index == msgs.count - 1 || !grouped(message, msgs[index + 1])
            rows.append(.message(index: index, first: first, last: last))
        }
        if let accountId, busy == .send || busy == .approval {
            let streaming = ChatService.shared.streamingText[accountId] ?? ""
            rows.append(.typing(streaming))
        }
        if let approval = readState.displayed?.approvalTarget {
            rows.append(.approval(approval))
        }
    }

    private func scrollToBottom(animated: Bool) {
        guard !rows.isEmpty else { return }
        tableView.scrollToRow(at: IndexPath(row: rows.count - 1, section: 0),
                              at: .bottom, animated: animated)
        nearBottom = true
        unseenCount = 0
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === tableView else { return }
        let distance = scrollView.contentSize.height
            - scrollView.contentOffset.y - scrollView.bounds.height + scrollView.adjustedContentInset.bottom
        nearBottom = distance < Theme.Layout.bottomProximity
        if nearBottom { unseenCount = 0 }
        updateScrollDown()
        markDisplayedRowsReadIfNeeded()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        guard scrollView === tableView else { return }
        (tableView.refreshControl as? ReleaseRefreshControl)?.dragBegan(in: scrollView)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard scrollView === tableView else { return }
        (tableView.refreshControl as? ReleaseRefreshControl)?.dragEnded(in: scrollView)
    }


    // MARK: empty state + sync

    private func setupEmptyView() {
        emptyView.isHidden = true
        let icon = UIImageView(image: UIImage(systemName: "bubble.left.and.bubble.right"))
        icon.tintColor = Theme.accent.withAlphaComponent(0.72)
        icon.contentMode = .scaleAspectFit
        emptyTitle.font = Theme.Font.title
        emptyTitle.textColor = Theme.text
        emptyTitle.textAlignment = .center
        emptyDetail.font = Theme.Font.preview
        emptyDetail.textColor = Theme.text2
        emptyDetail.textAlignment = .center
        emptyDetail.numberOfLines = 0
        emptyView.backgroundColor = Theme.composerBg
        Theme.round(emptyView, radius: Theme.Layout.bubbleRadius)
        emptyRetry.setTitle("重新同步", for: .normal)
        emptyRetry.titleLabel?.font = Theme.Font.emphasis
        emptyRetry.addAction(UIAction { [weak self] _ in
            guard let self, let accountId = self.accountId else { return }
            Task { await self.performSync(accountId: accountId) }
        }, for: .touchUpInside)
        emptySpinner.hidesWhenStopped = true
        let stack = UIStackView(arrangedSubviews: [icon, emptySpinner, emptyTitle, emptyDetail, emptyRetry])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = Theme.Space.medium
        emptyView.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyView)
        emptyView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            emptyView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Theme.Space.extra),
            emptyView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Theme.Space.extra),
            emptyView.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: Theme.Layout.actionHeight),
            icon.heightAnchor.constraint(equalTo: icon.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: emptyView.leadingAnchor, constant: Theme.Space.page),
            stack.trailingAnchor.constraint(equalTo: emptyView.trailingAnchor, constant: -Theme.Space.page),
            stack.topAnchor.constraint(equalTo: emptyView.topAnchor, constant: Theme.Space.large),
            stack.bottomAnchor.constraint(equalTo: emptyView.bottomAnchor, constant: -Theme.Space.large),
        ])
        let refresh = ReleaseRefreshControl()
        refresh.onRefresh = { [weak self] in self?.pullSync() }
        tableView.refreshControl = refresh
    }

    @objc private func pullSync() {
        guard let accountId else { tableView.refreshControl?.endRefreshing(); return }
        Task {
            await performSync(accountId: accountId)
            await MainActor.run { tableView.refreshControl?.endRefreshing() }
        }
    }

    @MainActor
    private func performSync(accountId: String) async {
        // Same-account refresh/login in flight (e.g. list pull-to-refresh)
        // is not a sync failure: wait for it instead of surfacing
        // ChatService's "请等待当前操作完成" as one.
        var waits = 0
        while let busy = ChatService.shared.busyAction(accountId: accountId),
              busy == .refresh || busy == .login, waits < 30 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            waits += 1
        }
        if let busy = ChatService.shared.busyAction(accountId: accountId),
           busy == .send || busy == .approval {
            return // send/approval flows write messages back themselves
        }
        syncPhase = .syncing
        reload(scrollToBottom: false)
        do {
            _ = try await ChatService.shared.sync(accountId: accountId)
            syncPhase = .idle
            reload(scrollToBottom: false)
        } catch {
            let text = (error as? HarkError)?.message ?? String(describing: error)
            syncPhase = .failed(text)
            reload(scrollToBottom: false)
            if !messages.isEmpty {
                self.showNotice("同步失败：\(text)", isError: true)
            }
        }
    }

    private func updateEmptyView() {
        let show = messages.isEmpty && account?.approval == nil
        emptyView.isHidden = !show
        guard show else {
            emptySpinner.stopAnimating()
            return
        }
        switch syncPhase {
        case .syncing:
            emptySpinner.startAnimating()
            emptyTitle.text = "正在同步…"
            emptyDetail.text = "正在从 Hark 拉取对话记录"
            emptyRetry.isHidden = true
        case .failed(let text):
            emptySpinner.stopAnimating()
            emptyTitle.text = "同步失败"
            emptyDetail.text = text
            emptyRetry.isHidden = accountId == nil
        case .idle:
            emptySpinner.stopAnimating()
            if legacyAccount != nil {
                emptyTitle.text = "没有可显示的文本"
                emptyDetail.text = "旧版记录为只读"
            } else {
                emptyTitle.text = "还没有消息"
                emptyDetail.text = "在下方输入，开始与 Hark 对话"
            }
            emptyRetry.isHidden = true
        }
    }

    @objc private func keyboardWillChangeFrame(_ note: Notification) {
        guard view.window != nil,
              let end = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
        else { return }
        // Keyboard frames are in screen coordinates.
        let frame = view.convert(end, from: UIScreen.main.coordinateSpace)
        let overlap = max(0, view.bounds.maxY - frame.minY)
        composerBottom?.constant = -overlap
        let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        let curve = note.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt ?? 0
        UIView.animate(withDuration: duration, delay: 0,
                       options: [.beginFromCurrentState, UIView.AnimationOptions(rawValue: curve << 16)]) {
            self.view.layoutIfNeeded()
        }
        if overlap > 0, inputField.isFirstResponder, nearBottom, finder.query == nil {
            scrollToBottom(animated: false)
        }
    }

    // MARK: composer

    func textViewDidChange(_ textView: UITextView) {
        // Capture the transcript position before the growing composer reduces
        // its viewport. Layout can otherwise mark a previously pinned list as
        // away from the bottom while leaving its last bubble behind the field.
        let keepLatestVisible = nearBottom && finder.query == nil
            && !tableView.isDragging && !tableView.isDecelerating
        updateSendButton()
        updateInputHeight()
        view.layoutIfNeeded()
        if keepLatestVisible { scrollToBottom(animated: false) }
    }

    private func updateSendButton() {
        let expired = account?.expired == true
        let isBusy = busy == .send || busy == .approval
        let text = inputField.text ?? ""
        let hasContent = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !pendingFiles.isEmpty
        placeholder.isHidden = !text.isEmpty || legacyAccount != nil
        placeholder.text = expired ? "登录已过期" : "Message"
        let visible = legacyAccount == nil && (expired || isBusy || (hasContent && !importing))
        let appearing = visible && sendButton.isHidden
        let layout = Theme.Layout.Composer.self
        sendWidth.constant = expired ? layout.loginWidth : layout.actionWidth
        inputTrailing.constant = visible ? -(sendWidth.constant - layout.borderInset) : -layout.verticalInset
        sendButton.isHidden = !visible
        sendButton.isEnabled = !importing && !submitting
        guard visible else { return }

        sendButton.configure(stopping: isBusy, expired: expired)
        if appearing, view.window != nil, !UIAccessibility.isReduceMotionEnabled {
            sendButton.transform = CGAffineTransform(scaleX: 0.72, y: 0.72)
            sendButton.alpha = 0
            UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.sendButton.transform = .identity
                self.sendButton.alpha = 1
            }
        }
    }

    private func sendTapped() {
        guard let accountId, let account else { return }
        if account.expired {
            accountList?.showLoginSheet(existingId: accountId, title: "重新登录", from: self)
            return
        }
        if busy == .send || busy == .approval {
            ChatService.shared.cancel(accountId: accountId)
            return
        }
        guard !importing, !submitting else { return }
        let text = inputField.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty && pendingFiles.isEmpty { return }
        if let approval = account.approvalTarget {
            let sheet = SheetViewController(title: "有待确认的请求")
            let body = UILabel()
            body.text = "发送新消息前需要先放弃待审批的请求。"
            body.font = Theme.Font.preview
            body.textColor = Theme.text2
            body.textAlignment = .center
            body.numberOfLines = 0
            sheet.setContent(body)
            sheet.addAction(title: "放弃待审批并发送", style: .strong) { [weak self, weak sheet] in
                sheet?.dismiss(animated: true) {
                    guard let self else { return }
                    do {
                        try ChatService.shared.abandonApproval(accountId: accountId, expected: approval)
                        self.performSend(text: text)
                    } catch let e as HarkError {
                        self.showNotice(e.message, isError: true)
                    } catch {
                        self.showNotice(String(describing: error), isError: true)
                    }
                }
            }
            present(sheet, animated: true)
            return
        }
        performSend(text: text)
    }

    private func performSend(text: String) {
        guard let accountId else { return }
        guard !submitting, !importing else { return }
        submitting = true
        let original = ChatDraft(text: inputField.text ?? "", files: pendingFiles)
        inputField.isUserInteractionEnabled = false
        attachButton.isEnabled = false
        attachmentStrip.isUserInteractionEnabled = false
        Task { @MainActor in
            var pendingID: String?
            @MainActor func unlockComposer() {
                submitting = false
                inputField.isUserInteractionEnabled = true
                attachButton.isEnabled = !importing
                attachmentStrip.isUserInteractionEnabled = !importing
                updateSendButton()
            }
            do {
                let notice = try await ChatService.shared.send(
                    accountId: accountId, text: text, files: original.files
                ) { [self] id in
                    pendingID = id
                    // Explicit send follows the new message, unlike background sync.
                    finder = ChatFinder()
                    reload(scrollToBottom: true)
                    inputField.text = ""
                    pendingFiles = []
                    refreshAttachmentStrip()
                    updateInputHeight()
                    unlockComposer()
                }
                if let notice { self.showNotice(notice, isError: false) }
            } catch {
                var detail = String(describing: error)
                if let id = pendingID {
                    let message = store.account(id: accountId)?.messages.first { $0.clientId == id }
                    let draft = ChatDraft(text: inputField.text ?? "", files: pendingFiles)
                    if draft.canRestore(after: message?.state, importing: importing) {
                        inputField.text = original.text
                        pendingFiles = original.files
                        refreshAttachmentStrip()
                        updateInputHeight()
                        updateSendButton()
                    } else if let message, message.state == .failed, !original.files.isEmpty,
                              ChatService.shared.canRetry(accountId: accountId, message: message) {
                        detail += "\n附件已保留，点按失败消息旁的感叹号可重试。"
                    }
                } else {
                    unlockComposer()
                }
                self.showNotice(detail, isError: true)
            }
        }
    }

    private func attachTapped() {
        guard !importing, !submitting else { return }
        inputField.resignFirstResponder()
        let sheet = AttachmentPickerViewController.sheet { [weak self] choice in
            guard let self else { return }
            switch choice {
            case .photo(let image):
                self.importPhoto { image }
            case .library:
                var configuration = PHPickerConfiguration()
                configuration.filter = .images
                configuration.selectionLimit = 1
                let picker = PHPickerViewController(configuration: configuration)
                picker.delegate = self
                self.present(picker, animated: true)
            case .files:
                let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item])
                picker.delegate = self
                picker.allowsMultipleSelection = true
                self.present(picker, animated: true)
            }
        }
        present(sheet, animated: true)
    }

    private func addFile(name: String, mime: String, data: Data) {
        let file = UploadAttachment(name: name, mimeType: mime, data: data)
        do {
            try AttachmentReader.validate(pendingFiles + [file])
        } catch {
            self.showNotice(AttachmentReader.invalid.message, isError: true)
            return
        }
        pendingFiles.append(file)
        refreshAttachmentStrip()
        updateSendButton()
    }

    private func refreshAttachmentStrip() {
        for sub in attachmentStrip.arrangedSubviews {
            attachmentStrip.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        attachmentStrip.isHidden = pendingFiles.isEmpty && !importing
        for (index, file) in pendingFiles.enumerated() {
            let tile = UIButton(type: .system)
            var config = UIButton.Configuration.tinted()
            config.title = Format.fileExtLabel(file.name)
            config.image = UIImage(systemName: "xmark", withConfiguration:
                UIImage.SymbolConfiguration(pointSize: Theme.Icon.small, weight: .semibold))
            config.imagePlacement = .trailing
            config.imagePadding = Theme.Space.xs
            config.contentInsets = Theme.Layout.Attachment.stripInsets
            config.cornerStyle = .capsule
            config.baseForegroundColor = Theme.accent
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { base in
                var result = base
                result.font = Theme.Font.caption
                return result
            }
            tile.configuration = config
            tile.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Layout.touchTarget).isActive = true
            tile.accessibilityLabel = "移除附件：\(file.name)"
            tile.accessibilityIdentifier = "chat.attachment.remove.\(index)"
            tile.isEnabled = !importing && !submitting
            tile.addAction(UIAction { [weak self] _ in self?.removeAttachment(at: index) }, for: .touchUpInside)
            attachmentStrip.addArrangedSubview(tile)
        }
        if !pendingFiles.isEmpty || importing {
            let label = UILabel()
            label.accessibilityIdentifier = "chat.attachments.summary"
            label.text = "附件 · \(pendingFiles.count) 个" + (importing ? " · 读取中…" : "") + "  "
                + pendingFiles.map { "\($0.name)（\(Format.fileSize($0.data.count))）" }
                    .joined(separator: "、")
            label.font = Theme.Font.detail
            label.textColor = Theme.text2
            label.lineBreakMode = .byTruncatingTail
            attachmentStrip.addArrangedSubview(label)
        }
    }

    private func removeAttachment(at index: Int) {
        guard !importing, !submitting, pendingFiles.indices.contains(index) else { return }
        pendingFiles.remove(at: index)
        refreshAttachmentStrip()
        updateSendButton()
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider else { return }
        importPhoto {
            await withCheckedContinuation { continuation in
                provider.loadObject(ofClass: UIImage.self) { object, _ in
                    continuation.resume(returning: object as? UIImage)
                }
            }
        }
    }

    private func importPhoto(_ loadImage: @escaping () async -> UIImage?) {
        guard !importing, !submitting else { return }
        importing = true
        Task {
            defer { importing = false }
            let image = await loadImage()
            let data = await Task.detached(priority: .userInitiated) {
                image?.jpegData(compressionQuality: 0.85)
            }.value
            guard let data else {
                self.showNotice("无法读取附件", isError: true)
                return
            }
            addFile(name: "photo-\(Int(Date().timeIntervalSince1970)).jpg",
                    mime: "image/jpeg", data: data)
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController,
                        didPickDocumentsAt urls: [URL]) {
        importDocuments(urls)
    }

    /// Keep the existing draft unchanged until the entire selection is ready.
    /// The reader parameter also lets regressions hold a real import in flight.
    @discardableResult
    @MainActor
    func importDocuments(_ urls: [URL],
                         read: @escaping (URL, Int) throws -> Data = AttachmentReader.read) -> Task<Void, Never>? {
        guard !urls.isEmpty, !importing, !submitting else { return nil }
        let existing = pendingFiles
        importing = true
        return Task { @MainActor in
            defer { importing = false }
            do {
                let staged = try await Task.detached(priority: .userInitiated) {
                    try AttachmentReader.readBatch(urls, existing: existing, read: read)
                }.value
                pendingFiles.append(contentsOf: staged)
            } catch {
                self.showNotice((error as? HarkError)?.message ?? "无法读取附件", isError: true)
            }
        }
    }

    // MARK: finder

    @objc private func finderTapped() {
        let priorQuery = finder.query
        let alert = Theme.alert(title: "搜索当前对话")
        alert.addTextField { field in
            field.text = priorQuery
            field.placeholder = "搜索当前对话"
            field.accessibilityLabel = "搜索当前对话"
        }
        func searchAction(_ title: String, backwards: Bool) -> UIAlertAction {
            UIAlertAction(title: title, style: .default) { [weak self, weak alert] _ in
                guard let self else { return }
                let input = alert?.textFields?.first?.text ?? ""
                let snapshot = self.messages
                let target = self.finder.advance(input, in: snapshot, backwards: backwards)
                self.tableView.reloadData()
                self.showNotice(self.finder.status, isError: false)
                if let target { self.scrollToMessage(index: target) }
            }
        }
        let forward = searchAction(priorQuery == nil ? "搜索" : "下一条匹配", backwards: false)
        alert.addAction(forward)
        alert.preferredAction = forward
        if priorQuery != nil {
            alert.addAction(searchAction("上一条匹配", backwards: true))
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { [weak self] _ in
            self?.finder = ChatFinder()
            self?.reload(scrollToBottom: false)
        })
        present(alert, animated: true)
    }

    private func scrollToMessage(index: Int) {
        for (rowIndex, row) in rows.enumerated() {
            if case .message(let messageIndex, _, _) = row, messageIndex == index {
                tableView.scrollToRow(at: IndexPath(row: rowIndex, section: 0),
                                      at: .middle, animated: true)
                return
            }
        }
    }

    // MARK: table

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch rows[indexPath.row] {
        case .datePill(let text):
            let cell = tableView.dequeueReusableCell(withIdentifier: "date", for: indexPath) as! DatePillCell
            cell.configure(text: text)
            return cell
        case .empty(let text):
            let cell = tableView.dequeueReusableCell(withIdentifier: "plain", for: indexPath)
            cell.textLabel?.text = text
            cell.textLabel?.textColor = Theme.text2
            cell.textLabel?.font = Theme.Font.preview
            cell.textLabel?.textAlignment = .center
            cell.backgroundColor = .clear
            cell.selectionStyle = .none
            return cell
        case .message(let index, let first, let last):
            let cell = tableView.dequeueReusableCell(withIdentifier: "message", for: indexPath) as! MessageCell
            let message = messages[index]
            let pendingIsActive: Bool
            if let accountId, let clientId = message.clientId {
                pendingIsActive = ChatService.shared.isSendingMessage(accountId: accountId, clientId: clientId)
            } else {
                pendingIsActive = false
            }
            cell.configure(message: message, groupFirst: first, groupLast: last,
                           legacy: legacyAccount != nil, highlight: finder.query,
                           cookieHeader: cachedCookieHeader, rowWidth: tableView.bounds.width,
                           pendingIsActive: pendingIsActive)
            cell.onAlert = { [weak self] in self?.showMessageSheet(message: message) }
            cell.onLink = { [weak self] url in self?.openLink(url) }
            if cell.contentView.gestureRecognizers?
                .contains(where: { $0 is UILongPressGestureRecognizer }) != true {
                let longPress = UILongPressGestureRecognizer(
                    target: self, action: #selector(bubbleLongPress(_:)))
                longPress.minimumPressDuration = 0.55
                cell.contentView.addGestureRecognizer(longPress)
            }
            cell.contentView.tag = index
            return cell
        case .typing(let streaming):
            let cell = tableView.dequeueReusableCell(withIdentifier: "typing", for: indexPath) as! TypingCell
            cell.configure(streamingText: streaming)
            return cell
        case .approval(let approval):
            let cell = tableView.dequeueReusableCell(withIdentifier: "approval", for: indexPath) as! ApprovalCell
            cell.configure(approval: approval, expanded: approvalExpanded, busy: busy != nil,
                           onOption: { [weak self] index in self?.decide(approval, index: index) },
                           onAbandon: { [weak self] in self?.abandon(approval) })
            cell.onToggleExpand = { [weak self] in
                self?.approvalExpanded.toggle()
                self?.reload(scrollToBottom: false)
            }
            return cell
        }
    }

    @objc private func bubbleLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began,
              let index = gesture.view?.tag,
              messages.indices.contains(index),
              !messages[index].content.isEmpty else { return }
        let selectedText = messages[index].content
        let sheet = SheetViewController(title: "消息")
        sheet.addAction(title: "复制文本", style: .normal) { [weak sheet] in
            UIPasteboard.general.string = selectedText
            sheet?.updateActionTitle(at: 0, title: "已复制")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                sheet?.dismiss(animated: true)
            }
        }
        present(sheet, animated: true)
    }

    private func openLink(_ url: URL) {
        guard url.scheme == "https" else {
            self.showNotice("仅支持 HTTPS 链接", isError: true)
            return
        }
        UIApplication.shared.open(url)
    }

    private func showMessageSheet(message: ChatMessage) {
        guard let accountId, let clientId = message.clientId else { return }
        view.endEditing(true)
        let failed = message.state == .failed
        let sheet = SheetViewController(title: failed ? "消息发送失败" : "这条消息未确认送达")
        let body = UILabel()
        let idle = busy == nil
        let canRetry = ChatService.shared.canRetry(accountId: accountId, message: message)
        if !canRetry {
            body.text = "请先同步确认是否已送达。原附件未保留，如需重发，请重新选择附件。删除只移除本地记录。"
        } else if failed {
            body.text = "重试将发送原消息，保留当前草稿。删除只移除本地记录。"
        } else {
            body.text = "先核对服务端记录，未找到才重试原消息，当前草稿会保留。消息仍可能重复送达。无法核对时不会重新发送。删除只移除本地记录。"
        }
        body.font = Theme.Font.preview
        body.textColor = Theme.text2
        body.textAlignment = .center
        body.numberOfLines = 0
        sheet.setContent(body)
        sheet.addAction(title: "重试发送", style: .normal, enabled: idle && canRetry) { [weak self, weak sheet] in
            sheet?.dismiss(animated: true) {
                guard let self else { return }
                Task {
                    do {
                        let notice = try await ChatService.shared.retry(
                            accountId: accountId, clientId: clientId)
                        if let notice {
                            DispatchQueue.main.async { self.showNotice(notice, isError: false) }
                        }
                    } catch let e as HarkError {
                        DispatchQueue.main.async { self.showNotice(e.message, isError: true) }
                    } catch {
                        DispatchQueue.main.async {
                            self.showNotice(String(describing: error), isError: true)
                        }
                    }
                }
            }
        }
        sheet.addAction(title: "删除本地", style: .danger, enabled: idle) { [weak self, weak sheet] in
            do {
                try ChatService.shared.discardMessage(accountId: accountId, clientId: clientId)
            } catch let e as HarkError {
                if let self { self.showNotice(e.message, isError: true) }
            } catch {
                if let self { self.showNotice(String(describing: error), isError: true) }
            }
            sheet?.dismiss(animated: true)
        }
        present(sheet, animated: true)
    }

    private func decide(_ approval: ApprovalRequest, index: Int) {
        guard let accountId else { return }
        Task {
            do {
                let notice = try await ChatService.shared.decideApproval(
                    accountId: accountId, expected: approval, index: index)
                if let notice {
                    DispatchQueue.main.async { self.showNotice(notice, isError: false) }
                }
            } catch let e as HarkError {
                DispatchQueue.main.async { self.showNotice(e.message, isError: true) }
            } catch {
                DispatchQueue.main.async {
                    self.showNotice(String(describing: error), isError: true)
                }
            }
        }
    }

    private func abandon(_ approval: ApprovalRequest) {
        guard let accountId else { return }
        do {
            try ChatService.shared.abandonApproval(accountId: accountId, expected: approval)
        } catch let e as HarkError {
            self.showNotice(e.message, isError: true)
        } catch {
            self.showNotice(String(describing: error), isError: true)
        }
    }
}

final class DatePillCell: UITableViewCell {
    private let pill = InsetLabel(insets: UIEdgeInsets(top: 0, left: Theme.Layout.dateHorizontalInset,
                                                     bottom: 0, right: Theme.Layout.dateHorizontalInset))
    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
        pill.font = Theme.Font.date
        pill.textColor = .white
        pill.textAlignment = .center
        pill.backgroundColor = Theme.datePill
        pill.layer.cornerRadius = Theme.Layout.dateHeight / 2
        pill.accessibilityIdentifier = "chat.date"
        pill.clipsToBounds = true
        contentView.addSubview(pill)
        pill.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            pill.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            pill.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Theme.Space.small),
            pill.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Theme.Space.small),
            pill.heightAnchor.constraint(equalToConstant: Theme.Layout.dateHeight),
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(text: String) { pill.text = text }
}

final class TypingCell: UITableViewCell {
    private let bubble = BubbleView()
    private let dots = UIStackView()
    private let streamingLabel = UILabel()
    private var dotViews: [UIView] = []

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
        bubble.fillColor = Theme.bubbleIn
        bubble.isOutgoing = false
        contentView.addSubview(bubble)
        bubble.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            bubble.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Theme.Layout.bubbleEdge),
            bubble.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Theme.Layout.groupGap),
            bubble.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            bubble.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor, multiplier: Theme.Layout.bubbleFraction),
        ])
        dots.axis = .horizontal
        dots.spacing = Theme.Space.xs
        for _ in 0..<3 {
            let dot = UIView()
            dot.backgroundColor = Theme.text2
            dot.layer.cornerRadius = Theme.Layout.typingDot / 2
            dot.widthAnchor.constraint(equalToConstant: Theme.Layout.typingDot).isActive = true
            dot.heightAnchor.constraint(equalTo: dot.widthAnchor).isActive = true
            dotViews.append(dot)
            dots.addArrangedSubview(dot)
        }
        streamingLabel.font = Theme.Font.message
        accessibilityIdentifier = "chat.typing"
        streamingLabel.textColor = Theme.text
        streamingLabel.numberOfLines = 0
        let stack = UIStackView(arrangedSubviews: [dots, streamingLabel])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = Theme.Layout.bubblePadding
        bubble.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: bubble.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: bubble.trailingAnchor),
            stack.topAnchor.constraint(equalTo: bubble.topAnchor),
            stack.bottomAnchor.constraint(equalTo: bubble.bottomAnchor),
            bubble.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Layout.bubbleMinimumHeight),
        ])
        dots.alignment = .center
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(streamingText: String) {
        dotViews.forEach { $0.layer.removeAllAnimations() }
        if streamingText.isEmpty {
            streamingLabel.isHidden = true
            dots.isHidden = false
            guard !UIAccessibility.isReduceMotionEnabled else { return }
            for (i, dot) in dotViews.enumerated() {
                let anim = CABasicAnimation(keyPath: "opacity")
                anim.fromValue = 0.35
                anim.toValue = 1
                anim.duration = 0.6
                anim.autoreverses = true
                anim.repeatCount = .infinity
                anim.beginTime = CACurrentMediaTime() + Double(i) * 0.2
                dot.layer.add(anim, forKey: "typing")
            }
        } else {
            dots.isHidden = true
            streamingLabel.isHidden = false
            streamingLabel.text = streamingText
        }
    }
}

final class ApprovalCell: UITableViewCell {
    private let bubble = BubbleView()
    private let titleLabel = UILabel()
    private let summaryLabel = UILabel()
    private let buttonsStack = UIStackView()
    var onToggleExpand: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
        bubble.fillColor = Theme.bubbleIn
        bubble.isOutgoing = false
        contentView.addSubview(bubble)
        bubble.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = "需要审批"
        titleLabel.font = Theme.Font.emphasis
        titleLabel.textColor = Theme.accent
        summaryLabel.font = Theme.Font.code
        summaryLabel.textColor = Theme.text
        summaryLabel.numberOfLines = 6
        summaryLabel.isUserInteractionEnabled = true
        summaryLabel.addGestureRecognizer(UITapGestureRecognizer(
            target: self, action: #selector(summaryTapped)))
        let stack = UIStackView(arrangedSubviews: [titleLabel, summaryLabel])
        stack.axis = .vertical
        stack.spacing = Theme.Space.xs
        bubble.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        buttonsStack.axis = .vertical
        buttonsStack.spacing = Theme.Space.xxs
        contentView.addSubview(buttonsStack)
        buttonsStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            bubble.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Theme.Layout.bubbleEdge),
            bubble.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Theme.Layout.groupGap),
            bubble.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor, multiplier: Theme.Layout.bubbleFraction),
            bubble.widthAnchor.constraint(greaterThanOrEqualToConstant: Theme.Layout.approvalMinimumWidth),
            stack.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: Theme.Layout.bubblePadding.left),
            stack.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -Theme.Layout.bubblePadding.right),
            stack.topAnchor.constraint(equalTo: bubble.topAnchor, constant: Theme.Layout.bubblePadding.top),
            stack.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -Theme.Layout.bubblePadding.bottom),
            buttonsStack.leadingAnchor.constraint(equalTo: bubble.leadingAnchor),
            buttonsStack.trailingAnchor.constraint(equalTo: bubble.trailingAnchor),
            buttonsStack.topAnchor.constraint(equalTo: bubble.bottomAnchor, constant: Theme.Space.xxs),
            buttonsStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Theme.Space.xs),
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func summaryTapped() { onToggleExpand?() }

    func configure(approval: ApprovalRequest, expanded: Bool, busy: Bool,
                   onOption: @escaping (Int) -> Void, onAbandon: @escaping () -> Void) {
        summaryLabel.text = approval.summary
        summaryLabel.numberOfLines = expanded ? 0 : 6
        for sub in buttonsStack.arrangedSubviews {
            buttonsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        // Option buttons in rows of 2 (TG inline buttons).
        var index = 0
        while index < approval.options.count {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = Theme.Space.xxs
            row.distribution = .fillEqually
            for _ in 0..<2 where index < approval.options.count {
                let option = approval.options[index]
                let button = makeButton(title: option.label, destructive: option.destructive,
                                        busy: busy, cornerRadius: Theme.Radius.small)
                let captured = index
                button.addAction(UIAction { _ in onOption(captured) }, for: .touchUpInside)
                row.addArrangedSubview(button)
                index += 1
            }
            buttonsStack.addArrangedSubview(row)
        }
        let abandon = makeButton(title: "稍后处理 · 继续对话", destructive: false,
                                 busy: busy, cornerRadius: Theme.Layout.touchTarget / 2)
        abandon.addAction(UIAction { _ in onAbandon() }, for: .touchUpInside)
        buttonsStack.addArrangedSubview(abandon)
    }

    private func makeButton(title: String, destructive: Bool, busy: Bool,
                            cornerRadius: CGFloat) -> UIButton {
        let button = PressButton(frame: .zero)
        button.pressedFill = Theme.cellPress
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = Theme.Font.emphasis
        button.titleLabel?.lineBreakMode = .byTruncatingTail
        button.setTitleColor(destructive ? Theme.danger : Theme.text, for: .normal)
        button.backgroundColor = Theme.inlineBtn
        Theme.round(button, radius: cornerRadius)
        button.heightAnchor.constraint(equalToConstant: Theme.Layout.touchTarget).isActive = true
        button.isEnabled = !busy
        button.alpha = busy ? 0.4 : 1
        return button
    }
}

struct ChatDraft {
    let text: String
    let files: [UploadAttachment]

    func canRestore(after state: MessageState?, importing: Bool) -> Bool {
        state == .failed && text.isEmpty && files.isEmpty && !importing
    }
}

enum AttachmentReader {
    static let maximumCount = 3
    static let maximumBytes = 20 * 1024 * 1024
    static let invalid = HarkError("最多 3 个非空附件，合计不超过 20 MB")

    static func validate(_ files: [UploadAttachment]) throws {
        guard files.count <= maximumCount else { throw invalid }
        var remaining = maximumBytes
        for file in files {
            guard !file.data.isEmpty, file.data.count <= remaining else { throw invalid }
            remaining -= file.data.count
        }
    }

    static func readBatch(_ urls: [URL], existing: [UploadAttachment],
                          read: (URL, Int) throws -> Data = AttachmentReader.read) throws -> [UploadAttachment] {
        try validate(existing)
        guard urls.count <= maximumCount - existing.count else { throw invalid }
        var remaining = maximumBytes - existing.reduce(0) { $0 + $1.data.count }
        var staged: [UploadAttachment] = []
        for url in urls {
            guard remaining > 0 else { throw invalid }
            let data = try read(url, remaining)
            guard !data.isEmpty, data.count <= remaining else { throw invalid }
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
                ?? "application/octet-stream"
            staged.append(UploadAttachment(name: url.lastPathComponent, mimeType: mime, data: data))
            remaining -= data.count
        }
        return staged
    }

    static func read(_ url: URL, limit: Int) throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, limit > 0, (info.fileSize ?? 0) <= limit else { throw invalid }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let chunk = try handle.read(upToCount: min(256 * 1024, limit - data.count + 1)), !chunk.isEmpty {
            guard data.count + chunk.count <= limit else { throw invalid }
            data.append(chunk)
        }
        guard !data.isEmpty else { throw invalid }
        return data
    }
}

/// A transition that never reached viewDidAppear hasn't displayed the chat.
/// A store notification can also lag behind the write that triggered it.
struct ChatReadState {
    var displayed: Account?
    var isVisible = false
    private enum Skip: Error { case stale }

    mutating func markDisplayed(_ indices: Set<Int>, in store: AccountStore, onError: (String) -> Void) {
        guard isVisible, let snapshot = displayed, !snapshot.unreadMessageIds.isEmpty else { return }
        let visibleIds = indices.compactMap { index -> String? in
            guard snapshot.messages.indices.contains(index), snapshot.messages[index].role == "assistant" else {
                return nil
            }
            return snapshot.messages[index].serverId
        }
        let read = snapshot.unreadMessageIds.intersection(visibleIds)
        guard !read.isEmpty else { return }
        do {
            let saved = try store.update(id: snapshot.id) { current in
                // Compare and clear under the same lock as sync. Throwing skips
                // both the file write and the notification for a stale receipt.
                guard current.unreadCount == snapshot.unreadCount,
                      current.unreadMessageIds == snapshot.unreadMessageIds,
                      current.messages == snapshot.messages else { throw Skip.stale }
                current.unreadMessageIds.subtract(read)
                current.unreadCount = current.unreadMessageIds.count
            }
            displayed = saved
        } catch Skip.stale {
            return
        } catch {
            onError("未能标记为已读：\(error)")
        }
    }
}

struct ChatFinder {
    private(set) var query: String?
    private(set) var status = "输入关键词搜索"
    private var position: Int?

    mutating func advance(_ input: String, in messages: [ChatMessage], backwards: Bool = false) -> Int? {
        let term = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else {
            self = ChatFinder()
            return nil
        }
        let matches = messages.indices.filter {
            (messages[$0].content as NSString).range(of: term, options: .caseInsensitive).location != NSNotFound
        }
        let previous = query == term ? position : nil
        query = term
        guard !matches.isEmpty else {
            position = nil
            status = "无结果"
            return nil
        }
        let step = backwards ? matches.count - 1 : 1
        let next = previous.map { ($0 + step) % matches.count } ?? 0
        position = next
        status = "\(next + 1) / \(matches.count)"
        return matches[next]
    }
}
