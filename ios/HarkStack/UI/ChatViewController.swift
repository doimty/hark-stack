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
    private let sendButton = UIButton(type: .system)
    private let attachButton = UIButton(type: .system)
    private let attachmentStrip = UIStackView()
    private let composerStack = UIStackView()
    private let inputRow = UIView()
    private var inputHeight: NSLayoutConstraint!
    private var inputLeading: NSLayoutConstraint!
    private var inputTrailing: NSLayoutConstraint!
    private var measuredInputWidth: CGFloat = 0
    private var sendWidth: NSLayoutConstraint!
    private let pinnedBar = UIView()
    private let pinnedBody = UILabel()
    private let scrollDownButton = UIButton(type: .system)
    private let unseenBadge = InsetLabel(insets: UIEdgeInsets(top: 0, left: 4, bottom: 0, right: 4))
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let navAvatar = AvatarView()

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
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.backgroundEffect = UIBlurEffect(style: .systemMaterial)
        appearance.backgroundColor = Theme.navBg
        appearance.shadowColor = Theme.sep
        // Scope the chat appearance to its item so pushing account info
        // and interactive back gestures keep each screen's own chrome.
        navigationItem.standardAppearance = appearance
        navigationItem.compactAppearance = appearance
        navigationItem.scrollEdgeAppearance = appearance
        navigationItem.compactScrollEdgeAppearance = appearance

        // Keyboard notifications are ignored off-screen; don't come back
        // with the composer stuck in the raised position.
        if !inputField.isFirstResponder { composerBottom?.constant = 0 }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop.frame = view.bounds
        CATransaction.commit()
        if measuredInputWidth != inputField.bounds.width { updateInputHeight() }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        updateBackdrop()
        inputField.layer.borderColor = Theme.sep.resolvedColor(with: traitCollection).cgColor
        subtitleLabel.isHidden = traitCollection.verticalSizeClass == .compact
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
        let titleButton = PressButton(frame: .zero)
        // Determinate size so the nav bar can lay out (and truncate)
        // instead of squeezing the back button down to "Back".
        titleButton.frame = CGRect(x: 0, y: 0, width: 206, height: 44)
        titleButton.addSubview(titleStack)
        titleStack.translatesAutoresizingMaskIntoConstraints = false
        titleStack.isUserInteractionEnabled = false
        NSLayoutConstraint.activate([
            titleStack.centerXAnchor.constraint(equalTo: titleButton.centerXAnchor),
            titleStack.centerYAnchor.constraint(equalTo: titleButton.centerYAnchor),
            titleStack.widthAnchor.constraint(equalTo: titleButton.widthAnchor),
        ])
        titleButton.accessibilityLabel = "账号信息"
        titleButton.accessibilityIdentifier = "chat.header"
        titleButton.addAction(UIAction { [weak self] _ in self?.openInfo() }, for: .touchUpInside)
        navigationItem.titleView = titleButton

        let search = UIBarButtonItem(barButtonSystemItem: .search, target: self,
                                     action: #selector(finderTapped))
        search.accessibilityLabel = "搜索对话"
        search.accessibilityIdentifier = "chat.search"

        // Telegram's compact avatar sits inside a full 44pt hit target.
        let avatarButton = PressButton(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        avatarButton.accessibilityLabel = "账号信息"
        avatarButton.accessibilityIdentifier = "chat.avatar"
        avatarButton.addAction(UIAction { [weak self] _ in self?.openInfo() }, for: .touchUpInside)
        avatarButton.addSubview(navAvatar)
        navAvatar.isUserInteractionEnabled = false
        navAvatar.isAccessibilityElement = false
        navAvatar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            avatarButton.widthAnchor.constraint(equalToConstant: 44),
            avatarButton.heightAnchor.constraint(equalToConstant: 44),
            navAvatar.centerXAnchor.constraint(equalTo: avatarButton.centerXAnchor),
            navAvatar.centerYAnchor.constraint(equalTo: avatarButton.centerYAnchor),
            navAvatar.widthAnchor.constraint(equalToConstant: 37),
            navAvatar.heightAnchor.constraint(equalToConstant: 37),
        ])
        navigationItem.rightBarButtonItems = [UIBarButtonItem(customView: avatarButton), search]
    }

    private func setupTable() {
        tableView.accessibilityIdentifier = "chat.messages"
        tableView.dataSource = self
        tableView.delegate = self
        tableView.backgroundColor = .clear
        tableView.contentInset.bottom = 16
        tableView.verticalScrollIndicatorInsets.bottom = 16
        tableView.separatorStyle = .none
        tableView.register(MessageCell.self, forCellReuseIdentifier: "message")
        tableView.register(DatePillCell.self, forCellReuseIdentifier: "date")
        tableView.register(TypingCell.self, forCellReuseIdentifier: "typing")
        tableView.register(ApprovalCell.self, forCellReuseIdentifier: "approval")
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "plain")
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 60
        tableView.keyboardDismissMode = .interactive
        view.addSubview(tableView)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            tableView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
        ])
    }

    private func setupPinnedBar() {
        pinnedBar.backgroundColor = Theme.composerBg
        let accentBar = UIView()
        accentBar.backgroundColor = Theme.warn
        accentBar.layer.cornerRadius = 1.5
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
        stack.spacing = 10
        for sub in [accentBar, stack] {
            pinnedBar.addSubview(sub)
            sub.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            accentBar.leadingAnchor.constraint(equalTo: pinnedBar.leadingAnchor, constant: 14),
            accentBar.topAnchor.constraint(equalTo: pinnedBar.topAnchor, constant: 7),
            accentBar.bottomAnchor.constraint(equalTo: pinnedBar.bottomAnchor, constant: -7),
            accentBar.widthAnchor.constraint(equalToConstant: 3),
            stack.leadingAnchor.constraint(equalTo: accentBar.trailingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: pinnedBar.trailingAnchor, constant: -16),
            stack.centerYAnchor.constraint(equalTo: pinnedBar.centerYAnchor),
            pinnedBar.heightAnchor.constraint(equalToConstant: 38),
        ])
        view.addSubview(pinnedBar)
        pinnedBar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            pinnedBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: Theme.Layout.bubbleEdge),
            pinnedBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -Theme.Layout.bubbleEdge),
            pinnedBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
        ])
        Theme.round(pinnedBar, radius: 12)
        pinnedBar.isHidden = true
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
        attachmentStrip.spacing = 6
        attachmentStrip.isHidden = true
        composerStack.axis = .vertical
        composerStack.spacing = 6
        composerStack.addArrangedSubview(attachmentStrip)
        composerStack.addArrangedSubview(inputRow)
        let content = glass.contentView
        content.addSubview(composerStack)
        composerStack.translatesAutoresizingMaskIntoConstraints = false

        attachButton.setImage(UIImage(systemName: "paperclip", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)), for: .normal)
        attachButton.tintColor = Theme.text2
        attachButton.accessibilityLabel = "添加附件"
        attachButton.accessibilityIdentifier = "chat.attach"
        attachButton.addAction(UIAction { [weak self] _ in self?.attachTapped() }, for: .touchUpInside)

        inputField.font = Theme.Font.body
        inputField.textColor = Theme.text
        inputField.tintColor = Theme.accent
        inputField.backgroundColor = Theme.field
        Theme.round(inputField, radius: layout.fieldHeight / 2)
        inputField.layer.borderWidth = Theme.Layout.pixel
        inputField.layer.borderColor = Theme.sep.resolvedColor(with: traitCollection).cgColor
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
        for sub in [attachButton, inputField, placeholder, sendButton, readOnlyLabel] {
            inputRow.addSubview(sub)
            sub.translatesAutoresizingMaskIntoConstraints = false
        }
        inputHeight = inputField.heightAnchor.constraint(equalToConstant: layout.fieldHeight)
        inputLeading = inputField.leadingAnchor.constraint(equalTo: inputRow.leadingAnchor, constant: layout.sideInset)
        inputTrailing = inputField.trailingAnchor.constraint(equalTo: inputRow.trailingAnchor, constant: -layout.verticalInset)
        sendWidth = sendButton.widthAnchor.constraint(equalToConstant: layout.actionWidth)
        NSLayoutConstraint.activate([
            composerStack.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            composerStack.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            composerStack.topAnchor.constraint(equalTo: content.topAnchor),
            composerStack.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            attachButton.leadingAnchor.constraint(equalTo: inputRow.leadingAnchor, constant: 2),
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
        inputField.isScrollEnabled = fit > 132
        let target = min(max(fit, Theme.Layout.Composer.fieldHeight), 132)
        if inputHeight.constant != target {
            inputHeight.constant = target
        }
    }

    private func setupScrollDown() {
        scrollDownButton.backgroundColor = Theme.scrollBtnBg
        scrollDownButton.layer.cornerRadius = 20
        scrollDownButton.layer.shadowColor = UIColor.black.cgColor
        scrollDownButton.layer.shadowOpacity = 0.08
        scrollDownButton.layer.shadowRadius = 5
        scrollDownButton.layer.shadowOffset = CGSize(width: 0, height: 2)
        scrollDownButton.setImage(UIImage(systemName: "chevron.down", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)), for: .normal)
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
        unseenBadge.font = .systemFont(ofSize: 12, weight: .medium)
        unseenBadge.textAlignment = .center
        unseenBadge.layer.cornerRadius = 9
        unseenBadge.clipsToBounds = true
        unseenBadge.isAccessibilityElement = false
        view.addSubview(unseenBadge)
        unseenBadge.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scrollDownButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            scrollDownButton.bottomAnchor.constraint(equalTo: composerBar.topAnchor, constant: -12),
            scrollDownButton.widthAnchor.constraint(equalToConstant: 40),
            scrollDownButton.heightAnchor.constraint(equalToConstant: 40),
            unseenBadge.centerXAnchor.constraint(equalTo: scrollDownButton.centerXAnchor),
            unseenBadge.bottomAnchor.constraint(equalTo: scrollDownButton.topAnchor, constant: 8),
            unseenBadge.heightAnchor.constraint(equalToConstant: 18),
            unseenBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 18),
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
            navAvatar.configure(id: account.id, title: Format.accountTitle(account), fontSize: 15)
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
            navAvatar.configure(id: legacyAccount.id, title: legacyAccount.alias, fontSize: 15)
            subtitleLabel.text = "旧版只读"
            subtitleLabel.textColor = Theme.text2
            pinnedBar.isHidden = true
        }
        navigationItem.titleView?.accessibilityValue = [titleLabel.text, subtitleLabel.text]
            .compactMap { $0 }.joined(separator: "，")
        tableView.contentInset.top = pinnedBar.isHidden ? 0 : 38
        tableView.verticalScrollIndicatorInsets.top = tableView.contentInset.top

        // Composer variant
        let expired = account?.expired ?? false
        let legacy = legacyAccount != nil
        inputField.isHidden = legacy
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
            Toast.show(message, isError: true, in: self.view.window ?? self.view)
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
        let distance = scrollView.contentSize.height
            - scrollView.contentOffset.y - scrollView.bounds.height + scrollView.adjustedContentInset.bottom
        nearBottom = distance < 80
        if nearBottom { unseenCount = 0 }
        updateScrollDown()
        markDisplayedRowsReadIfNeeded()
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
        emptyRetry.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        emptyRetry.addAction(UIAction { [weak self] _ in
            guard let self, let accountId = self.accountId else { return }
            Task { await self.performSync(accountId: accountId) }
        }, for: .touchUpInside)
        emptySpinner.hidesWhenStopped = true
        let stack = UIStackView(arrangedSubviews: [icon, emptySpinner, emptyTitle, emptyDetail, emptyRetry])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        emptyView.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyView)
        emptyView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            emptyView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            emptyView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),
            emptyView.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 52),
            icon.heightAnchor.constraint(equalToConstant: 52),
            stack.leadingAnchor.constraint(equalTo: emptyView.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: emptyView.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: emptyView.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: emptyView.bottomAnchor, constant: -20),
        ])
        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(pullSync), for: .valueChanged)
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
                Toast.show("同步失败：\(text)", isError: true, in: view)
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

    func textViewDidChange(_ textView: UITextView) { updateSendButton(); updateInputHeight() }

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
        sendWidth.constant = expired ? 100 : layout.actionWidth
        inputTrailing.constant = visible ? -(sendWidth.constant - 2) : -layout.verticalInset
        sendButton.isHidden = !visible
        sendButton.isEnabled = !importing && !submitting
        guard visible else { return }

        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        config.contentInsets = .zero
        let horizontalInset = (layout.actionWidth - layout.sendDiameter) / 2
        let verticalInset = (layout.panelHeight - layout.sendDiameter) / 2
        config.background.backgroundInsets = NSDirectionalEdgeInsets(
            top: verticalInset, leading: horizontalInset, bottom: verticalInset, trailing: horizontalInset)
        config.baseForegroundColor = .white
        config.baseBackgroundColor = isBusy && !expired ? Theme.danger : Theme.primaryFill
        if expired {
            config.title = "重新登录"
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { base in
                var result = base
                result.font = Theme.Font.emphasis
                return result
            }
            sendButton.accessibilityLabel = "重新登录"
        } else {
            config.image = UIImage(systemName: isBusy ? "stop.fill" : "arrow.up", withConfiguration:
                UIImage.SymbolConfiguration(pointSize: isBusy ? 11 : 15, weight: .bold))
            sendButton.accessibilityLabel = isBusy ? "停止等待" : "发送"
        }
        sendButton.configuration = config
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
                        Toast.show(e.message, isError: true, in: self.view)
                    } catch {
                        Toast.show(String(describing: error), isError: true, in: self.view)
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
                if let notice { Toast.show(notice, isError: false, in: view) }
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
                Toast.show(detail, isError: true, in: view)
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
            Toast.show(AttachmentReader.invalid.message, isError: true, in: view)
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
                UIImage.SymbolConfiguration(pointSize: 8, weight: .semibold))
            config.imagePlacement = .trailing
            config.imagePadding = 4
            config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8)
            config.cornerStyle = .capsule
            config.baseForegroundColor = Theme.accent
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { base in
                var result = base
                result.font = .systemFont(ofSize: 10, weight: .semibold)
                return result
            }
            tile.configuration = config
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
                Toast.show("无法读取附件", isError: true, in: view)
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
                Toast.show((error as? HarkError)?.message ?? "无法读取附件", isError: true, in: view)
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
                Toast.show(self.finder.status, isError: false, in: self.view)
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
            cell.textLabel?.font = .systemFont(ofSize: 15)
            cell.textLabel?.textAlignment = .center
            cell.backgroundColor = .clear
            cell.selectionStyle = .none
            return cell
        case .message(let index, let first, let last):
            let cell = tableView.dequeueReusableCell(withIdentifier: "message", for: indexPath) as! MessageCell
            let message = messages[index]
            cell.configure(message: message, groupFirst: first, groupLast: last,
                           legacy: legacyAccount != nil, highlight: finder.query,
                           cookieHeader: cachedCookieHeader, rowWidth: tableView.bounds.width)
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
            Toast.show("仅支持 HTTPS 链接", isError: true, in: view)
            return
        }
        UIApplication.shared.open(url)
    }

    private func showMessageSheet(message: ChatMessage) {
        guard let accountId, let clientId = message.clientId else { return }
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
            body.text = "消息可能已送达，重试可能重复发送。删除只移除本地记录。"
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
                            DispatchQueue.main.async { Toast.show(notice, isError: false, in: self.view) }
                        }
                    } catch let e as HarkError {
                        DispatchQueue.main.async { Toast.show(e.message, isError: true, in: self.view) }
                    } catch {
                        DispatchQueue.main.async {
                            Toast.show(String(describing: error), isError: true, in: self.view)
                        }
                    }
                }
            }
        }
        sheet.addAction(title: "删除本地", style: .danger, enabled: idle) { [weak self, weak sheet] in
            do {
                try ChatService.shared.discardMessage(accountId: accountId, clientId: clientId)
            } catch let e as HarkError {
                if let self { Toast.show(e.message, isError: true, in: self.view) }
            } catch {
                if let self { Toast.show(String(describing: error), isError: true, in: self.view) }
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
                    DispatchQueue.main.async { Toast.show(notice, isError: false, in: self.view) }
                }
            } catch let e as HarkError {
                DispatchQueue.main.async { Toast.show(e.message, isError: true, in: self.view) }
            } catch {
                DispatchQueue.main.async {
                    Toast.show(String(describing: error), isError: true, in: self.view)
                }
            }
        }
    }

    private func abandon(_ approval: ApprovalRequest) {
        guard let accountId else { return }
        do {
            try ChatService.shared.abandonApproval(accountId: accountId, expected: approval)
        } catch let e as HarkError {
            Toast.show(e.message, isError: true, in: view)
        } catch {
            Toast.show(String(describing: error), isError: true, in: view)
        }
    }
}

final class DatePillCell: UITableViewCell {
    private let pill = InsetLabel(insets: UIEdgeInsets(top: 0, left: 10, bottom: 0, right: 10))
    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
        pill.font = .systemFont(ofSize: 13, weight: .semibold)
        pill.textColor = .white
        pill.textAlignment = .center
        pill.backgroundColor = Theme.datePill
        pill.layer.cornerRadius = 11
        pill.clipsToBounds = true
        contentView.addSubview(pill)
        pill.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            pill.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            pill.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            pill.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
            pill.heightAnchor.constraint(equalToConstant: 22),
            pill.widthAnchor.constraint(greaterThanOrEqualToConstant: 52),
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
        dots.spacing = 5
        for _ in 0..<3 {
            let dot = UIView()
            dot.backgroundColor = Theme.text2
            dot.layer.cornerRadius = 3.5
            dot.widthAnchor.constraint(equalToConstant: 7).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 7).isActive = true
            dotViews.append(dot)
            dots.addArrangedSubview(dot)
        }
        streamingLabel.font = Theme.Font.body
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
            bubble.heightAnchor.constraint(greaterThanOrEqualToConstant: 35),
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
        summaryLabel.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        summaryLabel.textColor = Theme.text
        summaryLabel.numberOfLines = 6
        summaryLabel.isUserInteractionEnabled = true
        summaryLabel.addGestureRecognizer(UITapGestureRecognizer(
            target: self, action: #selector(summaryTapped)))
        let stack = UIStackView(arrangedSubviews: [titleLabel, summaryLabel])
        stack.axis = .vertical
        stack.spacing = 4
        bubble.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        buttonsStack.axis = .vertical
        buttonsStack.spacing = 2
        contentView.addSubview(buttonsStack)
        buttonsStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            bubble.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Theme.Layout.bubbleEdge),
            bubble.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Theme.Layout.groupGap),
            bubble.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor, multiplier: Theme.Layout.bubbleFraction),
            bubble.widthAnchor.constraint(greaterThanOrEqualToConstant: 220),
            stack.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -7),
            buttonsStack.leadingAnchor.constraint(equalTo: bubble.leadingAnchor),
            buttonsStack.trailingAnchor.constraint(equalTo: bubble.trailingAnchor),
            buttonsStack.topAnchor.constraint(equalTo: bubble.bottomAnchor, constant: 2),
            buttonsStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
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
            row.spacing = 2
            row.distribution = .fillEqually
            for _ in 0..<2 where index < approval.options.count {
                let option = approval.options[index]
                let button = makeButton(title: option.label, destructive: option.destructive,
                                        busy: busy, cornerRadius: 8)
                let captured = index
                button.addAction(UIAction { _ in onOption(captured) }, for: .touchUpInside)
                row.addArrangedSubview(button)
                index += 1
            }
            buttonsStack.addArrangedSubview(row)
        }
        let abandon = makeButton(title: "稍后处理 · 继续对话", destructive: false,
                                 busy: busy, cornerRadius: 17)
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
