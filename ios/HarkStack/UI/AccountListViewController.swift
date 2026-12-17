import UIKit

/// TG-style chat list: 54pt gradient avatars, name + time right-aligned,
/// one-line preview with sender prefix, unread badge pill, pin/mute states,
/// swipe actions (pin/mute/rename/export/delete), separator aligned with the title.
final class AccountListViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, FloatingTabContent,
                                       UISearchResultsUpdating {
    private let store: AccountStore
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let searchController = UISearchController(searchResultsController: nil)
    private var rows = AccountRows()
    private var selectionID: String?
    private var loginBusy = false
    private let busyLabel = UILabel()
    private lazy var busyTitleView: UIView = {
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        busyLabel.font = Theme.Font.title
        busyLabel.textColor = Theme.text
        let stack = UIStackView(arrangedSubviews: [spinner, busyLabel])
        stack.spacing = Theme.Space.small
        stack.alignment = .center
        return stack
    }()
    private var welcomeView: UIView?
    private var loginChoices: LoginChoicesView?

    init(store: AccountStore) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setFloatingTabClearance(_ clearance: CGFloat) {
        tableView.contentInset.bottom = clearance
        tableView.verticalScrollIndicatorInsets.bottom = clearance
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "对话"
        navigationItem.backButtonTitle = "对话"
        navigationItem.backButtonDisplayMode = .minimal
        view.backgroundColor = Theme.bg
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .add, target: self, action: #selector(addTapped))
        navigationItem.rightBarButtonItem?.accessibilityLabel = "添加账号"
        navigationItem.rightBarButtonItem?.accessibilityIdentifier = "accounts.add"

        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = "搜索"
        searchController.searchBar.accessibilityLabel = "搜索账号"
        searchController.searchBar.searchTextField.font = Theme.Font.body
        searchController.searchBar.searchTextField.backgroundColor = .tertiarySystemFill
        navigationItem.searchController = searchController
        definesPresentationContext = true

        tableView.dataSource = self
        tableView.accessibilityIdentifier = "accounts.list"
        tableView.delegate = self
        tableView.register(AccountCell.self, forCellReuseIdentifier: "account")
        tableView.register(AccountRowCell.self, forCellReuseIdentifier: "plain")
        tableView.separatorInsetReference = .fromCellEdges
        tableView.separatorInset = UIEdgeInsets(top: 0, left: Theme.Layout.textInset, bottom: 0, right: 0)
        tableView.separatorColor = Theme.sep
        tableView.backgroundColor = Theme.bg
        tableView.rowHeight = Theme.Layout.rowHeight
        tableView.sectionHeaderTopPadding = 0
        tableView.keyboardDismissMode = .onDrag
        let refresh = ReleaseRefreshControl()
        refresh.onRefresh = { [weak self] in self?.pullRefresh() }
        tableView.refreshControl = refresh
        view.addSubview(tableView)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        NotificationCenter.default.addObserver(
            self, selector: #selector(storeChanged),
            name: AccountStore.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(storeChanged),
            name: ChatService.busyChangedNotification, object: nil)

        // Retry pending keychain deletions from a previous launch.
        for id in store.pendingDeletions {
            if (try? KeychainVault.remove(id: id)) != nil {
                try? store.forget(id: id)
            }
        }
        if let error = store.loadError {
            Toast.show("载入失败：\(error)", isError: true, in: view)
        }
        reload()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.backgroundColor = Theme.navBg
        appearance.shadowColor = Theme.sep
        appearance.titleTextAttributes = [.foregroundColor: Theme.text, .font: Theme.Font.title]
        navigationController?.navigationBar.standardAppearance = appearance
        navigationController?.navigationBar.scrollEdgeAppearance = appearance
        reload()
    }

    @objc private func storeChanged() { reload() }

    private func refreshRows() {
        rows = AccountRows(accounts: store.accounts, legacy: store.legacyAccounts,
                           query: searchController.searchBar.text ?? "")
        tableView.reloadData()
    }

    private func reload() {
        refreshRows()
        navigationItem.rightBarButtonItem?.isEnabled = rows.hasAccounts
        navigationItem.searchController = rows.hasAccounts ? searchController : nil
        if !rows.hasAccounts {
            showWelcome()
        } else {
            welcomeView?.removeFromSuperview()
            welcomeView = nil
            tableView.isHidden = false
        }
        updateTitle()
    }

    private func updateTitle() {
        // Title stays stable (TG-like); busy state shows as a titleView
        // spinner. navigationItem.prompt would resize the nav bar by
        // ~30pt on every toggle and make the list jump.
        navigationItem.prompt = nil
        let text: String? = loginBusy ? "登录中…"
            : (ChatService.shared.anyBusy ? "更新中…" : nil)
        guard let text else {
            navigationItem.titleView = nil
            return
        }
        busyLabel.text = text
        let size = busyTitleView.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        busyTitleView.frame = CGRect(origin: .zero, size: size)
        navigationItem.titleView = busyTitleView
    }

    private func showWelcome() {
        tableView.isHidden = true
        if welcomeView != nil { return }
        let container = UIScrollView()
        container.accessibilityIdentifier = "login.welcome"
        container.contentInsetAdjustmentBehavior = .never
        container.backgroundColor = Theme.bg
        view.addSubview(container)
        container.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            container.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            container.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
        let wave = WaveView()
        let heading = UILabel()
        heading.text = "登录 Hark"
        heading.font = Theme.Font.heading
        heading.textColor = Theme.text
        heading.textAlignment = .center
        heading.accessibilityTraits = .header
        let paragraph = UILabel()
        paragraph.text = "在账号间切换，查看每日和每月额度。\n每个账号的对话单独保存。"
        paragraph.font = Theme.Font.preview
        paragraph.textColor = Theme.text2
        paragraph.textAlignment = .center
        paragraph.numberOfLines = 0
        let choices = LoginChoicesView(onWelcomePage: true)
        choices.onLogin = { [weak self] provider in self?.startLogin(provider: provider, existingId: nil) }
        choices.onProxy = { [weak self] in self?.showProxySheet() }
        loginChoices = choices

        let stack = UIStackView(arrangedSubviews: [wave, heading, paragraph, choices])
        stack.axis = .vertical
        stack.spacing = Theme.Space.medium
        stack.setCustomSpacing(Theme.Space.large, after: wave)
        stack.setCustomSpacing(Theme.Space.section, after: paragraph)
        container.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = container.contentLayoutGuide
        let frame = container.frameLayoutGuide
        let preferredWidth = stack.widthAnchor.constraint(equalTo: frame.widthAnchor, constant: -2 * Theme.Space.large)
        preferredWidth.priority = .defaultHigh
        let preferredHeight = content.heightAnchor.constraint(equalTo: frame.heightAnchor)
        preferredHeight.priority = .defaultLow
        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(equalTo: frame.widthAnchor),
            preferredHeight,
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: Theme.Layout.welcomeMaximumWidth),
            stack.widthAnchor.constraint(lessThanOrEqualTo: frame.widthAnchor, constant: -2 * Theme.Space.large),
            preferredWidth,
            stack.topAnchor.constraint(greaterThanOrEqualTo: content.topAnchor, constant: Theme.Space.section),
            wave.heightAnchor.constraint(equalToConstant: Theme.Layout.welcomeWaveHeight),
        ])
        welcomeView = container
    }

    @objc private func addTapped() {
        showLoginSheet(existingId: nil, title: "添加 Hark 账号")
    }

    /// `presenter` = the visible controller asking (e.g. account info
    /// pushed from the 设置 tab, where this list is in the other tab and
    /// cannot present). Defaults to self.
    func showLoginSheet(existingId: String?, title: String,
                        from presenter: UIViewController? = nil) {
        let host = presenter ?? self
        let sheet = SheetViewController(title: title, subtitle: "选择登录方式")
        let choices = LoginChoicesView(onWelcomePage: false)
        choices.onLogin = { [weak self, weak sheet] provider in
            sheet?.dismiss(animated: true) {
                self?.startLogin(provider: provider, existingId: existingId, from: host)
            }
        }
        choices.onProxy = { [weak self, weak sheet] in
            sheet?.dismiss(animated: true) { self?.showProxySheet(from: host) }
        }
        sheet.setContent(choices)
        host.present(sheet, animated: true)
    }

    func startLogin(provider: String, existingId: String?,
                    from presenter: UIViewController? = nil) {
        guard !loginBusy else { return }
        let host = presenter ?? self
        loginBusy = true
        loginChoices?.setBusy(true)
        updateTitle()
        LoginFlow.login(from: host, provider: provider, existingId: existingId) { [weak self] result in
            guard let self else { return }
            self.loginBusy = false
            self.loginChoices?.setBusy(false)
            self.updateTitle()
            switch result {
            case .success(let account):
                self.reload()
                if host === self {
                    self.openChat(accountId: account.id)
                } else {
                    Toast.show("已重新登录", isError: false, in: host.view)
                }
            case .failure(let error):
                if error.message != "已取消登录" {
                    self.showLoginFailure(error, provider: provider,
                                          existingId: existingId, from: host)
                }
            }
        }
    }

    private func showLoginFailure(_ error: HarkError, provider: String, existingId: String?,
                                  from presenter: UIViewController? = nil) {
        let host = presenter ?? self
        let alert = Theme.alert(title: "登录失败", message: error.message)
        if provider == "email" {
            alert.addAction(UIAlertAction(title: "改用 Google 登录", style: .default) { [weak self] _ in
                self?.startLogin(provider: "google", existingId: existingId, from: host)
            })
        }
        let retry = UIAlertAction(title: "重试", style: .default) { [weak self] _ in
            self?.startLogin(provider: provider, existingId: existingId, from: host)
        }
        alert.addAction(retry)
        alert.preferredAction = retry
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        host.present(alert, animated: true)
    }

    private func startNativeLogin(provider: String, existingId: String?) {
        loginBusy = true
        updateTitle()
        LoginFlow.loginViaNativeOAuth(from: self, provider: provider, existingId: existingId) { [weak self] result in
            guard let self else { return }
            self.loginBusy = false
            self.updateTitle()
            switch result {
            case .success(let account):
                self.reload()
                self.openChat(accountId: account.id)
            case .failure(let error):
                Toast.show(error.message, isError: true, in: self.view)
            }
        }
    }

    func showProxySheet(from presenter: UIViewController? = nil) {
        let host = presenter ?? self
        let sheet = SheetViewController(title: "网络代理")
        let body = UILabel()
        body.text = "默认走系统代理/VPN。当前网络连不上 Hark 时可填入你的代理地址，留空为系统代理。修改立即生效。"
        body.font = Theme.Font.preview
        body.textColor = Theme.text2
        body.textAlignment = .center
        body.numberOfLines = 0
        let field = UITextField()
        field.text = store.proxyUrl ?? ""
        field.placeholder = "http://127.0.0.1:7890 或 socks5://127.0.0.1:1080"
        field.accessibilityLabel = "代理地址"
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.keyboardType = .URL
        Theme.styleField(field)
        let stack = UIStackView(arrangedSubviews: [body, field])
        stack.axis = .vertical
        stack.spacing = Theme.Space.regular
        sheet.setContent(stack)
        sheet.addAction(title: "保存", style: .strong) { [weak self, weak sheet] in
            guard let self else { return }
            let raw = field.text ?? ""
            let reset = raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let value = HarkAPI.validateProxyURL(raw)
            guard reset || value != nil else {
                Toast.show("代理地址无效，请检查格式", isError: true, in: sheet?.view ?? host.view)
                return
            }
            do {
                try self.store.setProxyUrl(value)
            } catch {
                Toast.show((error as? AccountStore.StoreError)?.message ?? "保存失败", isError: true, in: sheet?.view ?? host.view)
                return
            }
            sheet?.dismiss(animated: true)
            self.loginChoices?.refreshProxyValue()
            Toast.show(reset ? "已恢复系统代理" : "代理已保存", isError: false, in: host.view)
        }
        host.present(sheet, animated: true)
    }

    private var refreshingQuota = false

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        (tableView.refreshControl as? ReleaseRefreshControl)?.dragBegan(in: scrollView)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        (tableView.refreshControl as? ReleaseRefreshControl)?.dragEnded(in: scrollView)
    }

    @objc private func pullRefresh() {
        guard !refreshingQuota else { return }
        refreshingQuota = true
        let ids = store.accounts.filter { !$0.expired }.map(\.id)
        Task { @MainActor in
            defer {
                refreshingQuota = false
                tableView.refreshControl?.endRefreshing()
                reload()
            }
            var failures = 0
            var firstReason: String?
            for id in ids {
                do {
                    _ = try await ChatService.shared.refreshQuota(accountId: id)
                } catch {
                    failures += 1
                    if failures == 1 { firstReason = (error as? HarkError)?.message }
                }
            }
            if let message = QuotaRefreshFeedback.message(total: ids.count, failures: failures, reason: firstReason) {
                Toast.show(message, isError: failures > 0, in: view)
            }
        }
    }

    func openChat(accountId: String) {
        let chat = ChatViewController(store: store, accountId: accountId)
        chat.hidesBottomBarWhenPushed = true
        navigationController?.pushViewController(chat, animated: true)
    }

    // MARK: search

    func updateSearchResults(for searchController: UISearchController) {
        refreshRows()
    }

    // MARK: table

    func numberOfSections(in tableView: UITableView) -> Int { rows.sectionCount }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows.count(in: section)
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 1 ? "旧版对话" : nil
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let row = rows[indexPath] else { return UITableViewCell() }
        switch row {
        case .account(let account):
            let cell = tableView.dequeueReusableCell(withIdentifier: "account", for: indexPath) as! AccountCell
            cell.accessibilityIdentifier = "account.\(account.id)"
            cell.targetID = row.targetID
            cell.configure(account: account, busy: ChatService.shared.busyAction(accountId: account.id))
            return cell
        case .archive(let item):
            let cell = tableView.dequeueReusableCell(withIdentifier: "account", for: indexPath) as! AccountCell
            cell.accessibilityIdentifier = "archive.\(item.id)"
            cell.targetID = row.targetID
            cell.configureLegacy(item)
            return cell
        case .login, .noMatches:
            let cell = tableView.dequeueReusableCell(withIdentifier: "plain", for: indexPath) as! AccountRowCell
            cell.targetID = row.targetID
            let login = row.targetID != nil
            cell.backgroundColor = Theme.bg
            cell.textLabel?.text = login ? "登录 Hark" : "没有匹配的账号"
            cell.textLabel?.textColor = login ? Theme.accent : Theme.text2
            cell.textLabel?.font = login ? Theme.Font.title : Theme.Font.body
            cell.textLabel?.textAlignment = .center
            cell.selectionStyle = login ? .default : .none
            return cell
        default: return UITableViewCell()
        }
    }

    func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        selectionID = (tableView.cellForRow(at: indexPath) as? AccountRowCell)?.targetID
        return selectionID == nil ? nil : indexPath
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let id = selectionID
        selectionID = nil
        tableView.deselectRow(at: indexPath, animated: true)
        guard let row = rows.target(at: indexPath, matching: id, in: store) else { return }
        switch row {
        case .login: addTapped()
        case .account(let account): openChat(accountId: account.id)
        case .archive(let item):
            let chat = ChatViewController(store: store, legacyAccount: item)
            chat.hidesBottomBarWhenPushed = true
            navigationController?.pushViewController(chat, animated: true)
        default: return
        }
    }

    func tableView(_ tableView: UITableView,
                   trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath)
        -> UISwipeActionsConfiguration? {
        let id = (tableView.cellForRow(at: indexPath) as? AccountRowCell)?.targetID
        guard let row = rows.target(at: indexPath, matching: id, in: store) else { return nil }
        if case .archive(let legacyAccount) = row {
            let export = UIContextualAction(style: .normal, title: "导出") { [weak self] _, _, done in
                self?.showExport(title: legacyAccount.alias, messages: legacyAccount.messages)
                done(true)
            }
            export.backgroundColor = Theme.accent
            export.image = UIImage(systemName: "square.and.arrow.down")
            return UISwipeActionsConfiguration(actions: [export])
        }
        guard case .account(let account) = row else { return nil }
        let delete = UIContextualAction(style: .destructive, title: "移除") { [weak self] _, _, done in
            self?.confirmRemove(account: account)
            done(true)
        }
        delete.image = UIImage(systemName: "trash")
        let mute = UIContextualAction(style: .normal, title: account.muted ? "取消静音" : "静音") { [weak self] _, _, done in
            guard let self else { done(false); return }
            done(AccountPreference.muted(!account.muted).save(id: account.id, in: self.store) {
                Toast.show($0, isError: true, in: self.view)
            })
        }
        mute.backgroundColor = Theme.badgeMuted
        mute.image = UIImage(systemName: account.muted ? "speaker.wave.2" : "speaker.slash")
        let pin = UIContextualAction(style: .normal, title: account.pinned ? "取消置顶" : "置顶") { [weak self] _, _, done in
            guard let self else { done(false); return }
            done(AccountPreference.pinned(!account.pinned).save(id: account.id, in: self.store) {
                Toast.show($0, isError: true, in: self.view)
            })
        }
        pin.backgroundColor = Theme.ok
        pin.image = UIImage(systemName: account.pinned ? "pin.slash" : "pin")
        let rename = UIContextualAction(style: .normal, title: "改名") { [weak self] _, _, done in
            self?.showRename(account: account)
            done(true)
        }
        rename.backgroundColor = Theme.warn
        rename.image = UIImage(systemName: "pencil")
        let export = UIContextualAction(style: .normal, title: "导出") { [weak self] _, _, done in
            self?.showExport(title: Format.accountTitle(account), messages: account.messages)
            done(true)
        }
        export.backgroundColor = Theme.accent
        export.image = UIImage(systemName: "square.and.arrow.down")
        return UISwipeActionsConfiguration(actions: [delete, mute, pin, rename, export])
    }

    // MARK: sheets

    func showRename(account: Account, from presenter: UIViewController? = nil) {
        let host = presenter ?? self
        let sheet = SheetViewController(title: "修改备注")
        let field = UITextField()
        field.text = Format.accountTitle(account)
        field.accessibilityLabel = "账号备注"
        Theme.styleField(field)
        sheet.setContent(field)
        sheet.addAction(title: "保存", style: .strong) { [weak sheet] in
            guard let sheet else { return }
            do {
                try ChatService.shared.renameAccount(accountId: account.id, alias: field.text ?? "")
                sheet.dismiss(animated: true)
            } catch {
                Toast.show(String(describing: error), isError: true, in: sheet.view)
            }
        }
        host.present(sheet, animated: true)
    }

    func showExport(title: String, messages: [ChatMessage],
                    from presenter: UIViewController? = nil) {
        let host = presenter ?? self
        let sheet = SheetViewController(title: "导出为 Markdown")
        let text = messages.map { message in
            "## \(message.isUser ? "我" : "Hark")\n\n\(message.content)"
        }.joined(separator: "\n\n")
        let textView = UITextView()
        textView.text = text
        textView.isEditable = false
        textView.font = Theme.Font.detail
        textView.textContainerInset = UIEdgeInsets(top: Theme.Space.regular, left: Theme.Space.regular, bottom: Theme.Space.regular, right: Theme.Space.regular)
        textView.backgroundColor = Theme.sheetCell
        textView.textColor = Theme.text
        Theme.round(textView)
        textView.accessibilityLabel = "对话文本"
        textView.heightAnchor.constraint(equalToConstant: Theme.Layout.exportHeight).isActive = true
        sheet.setContent(textView)
        sheet.addAction(title: "复制文本", style: .strong) { [weak sheet] in
            UIPasteboard.general.string = text
            sheet?.updateActionTitle(at: 0, title: "已复制")
        }
        host.present(sheet, animated: true)
    }

    func confirmRemove(account: Account, from presenter: UIViewController? = nil) {
        let host = presenter ?? self
        let sheet = SheetViewController(title: "移除这个账号？")
        let body = UILabel()
        body.text = "将删除「\(Format.accountTitle(account))」在本机的登录信息和对话，不可撤销。不会删除 Hark 服务器上的对话。"
        body.font = Theme.Font.preview
        body.textColor = Theme.text2
        body.textAlignment = .center
        body.numberOfLines = 0
        sheet.setContent(body)
        sheet.addAction(title: "确认移除", style: .dangerStrong) { [weak self, weak sheet] in
            guard let self else { return }
            do {
                let result = try ChatService.shared.removeAccount(accountId: account.id) { id in
                    try KeychainVault.remove(id: id)
                    CookieSync.deleteFromSystemStores()
                }
                sheet?.dismiss(animated: true) {
                    let navigation = host.navigationController
                    if host is InfoViewController, navigation?.topViewController === host {
                        // Don't leave a deleted chat or its info page on screen.
                        navigation?.popToRootViewController(animated: false)
                    }
                    if result == .cleanupPending {
                        let visible = navigation?.topViewController ?? host
                        Toast.show("账号已移除，剩余清理将在下次打开时重试", isError: true, in: visible.view)
                    }
                }
                self.reload()
            } catch {
                let message = (error as? HarkError)?.message ?? String(describing: error)
                Toast.show(message, isError: true, in: sheet?.view ?? host.view)
            }
        }
        host.present(sheet, animated: true)
    }
}

final class AccountCell: AccountRowCell {
    private let avatar = AvatarView()
    private let nameLabel = UILabel()
    private let timeLabel = UILabel()
    private let previewLabel = UILabel()
    private let badge = InsetLabel(insets: Theme.Layout.badgeInsets)
    private let pinIcon = UIImageView(image: UIImage(systemName: "pin.fill", withConfiguration:
        UIImage.SymbolConfiguration(pointSize: Theme.Icon.small, weight: .semibold)))
    private let muteIcon = UIImageView(image: UIImage(systemName: "speaker.slash.fill", withConfiguration:
        UIImage.SymbolConfiguration(pointSize: Theme.Icon.small, weight: .semibold)))
    private let spinner = UIActivityIndicatorView(style: .medium)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = Theme.bg
        isAccessibilityElement = true
        accessibilityTraits = .button

        nameLabel.font = Theme.Font.title
        nameLabel.textColor = Theme.text
        nameLabel.lineBreakMode = .byTruncatingTail
        timeLabel.font = Theme.Font.caption
        timeLabel.textColor = Theme.text2
        timeLabel.textAlignment = .natural
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        previewLabel.font = Theme.Font.preview
        previewLabel.textColor = Theme.text2
        previewLabel.numberOfLines = 1
        previewLabel.lineBreakMode = .byTruncatingTail
        badge.font = Theme.Font.badge
        badge.textColor = .white
        badge.textAlignment = .center
        badge.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        badge.setContentCompressionResistancePriority(UILayoutPriority(999), for: .horizontal)
        Theme.round(badge, radius: Theme.Layout.badgeDiameter / 2)
        pinIcon.tintColor = Theme.accent
        muteIcon.tintColor = Theme.text3
        pinIcon.contentMode = .scaleAspectFit
        muteIcon.contentMode = .scaleAspectFit
        pinIcon.setContentCompressionResistancePriority(UILayoutPriority(999), for: .horizontal)
        muteIcon.setContentCompressionResistancePriority(UILayoutPriority(999), for: .horizontal)
        spinner.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        let identity = UIStackView(arrangedSubviews: [nameLabel, pinIcon, muteIcon])
        identity.alignment = .center
        identity.spacing = Theme.Space.xs
        let summary = UIStackView(arrangedSubviews: [previewLabel, badge, spinner])
        summary.alignment = .center
        summary.spacing = Theme.Space.medium
        let badgeWidth = badge.widthAnchor.constraint(greaterThanOrEqualToConstant: Theme.Layout.badgeDiameter)
        badgeWidth.priority = UILayoutPriority(999)
        for sub in [avatar, identity, timeLabel, summary] {
            contentView.addSubview(sub)
            sub.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            avatar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Theme.Layout.avatarInset),
            avatar.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: Theme.Layout.avatar),
            avatar.heightAnchor.constraint(equalTo: avatar.widthAnchor),
            identity.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Theme.Layout.textInset),
            identity.centerYAnchor.constraint(equalTo: contentView.centerYAnchor, constant: -Theme.Layout.listBaselineOffset),
            identity.trailingAnchor.constraint(lessThanOrEqualTo: timeLabel.leadingAnchor, constant: -Theme.Space.medium),
            timeLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Theme.Layout.pageInset),
            timeLabel.firstBaselineAnchor.constraint(equalTo: nameLabel.firstBaselineAnchor),
            summary.leadingAnchor.constraint(equalTo: identity.leadingAnchor),
            summary.trailingAnchor.constraint(equalTo: timeLabel.trailingAnchor),
            summary.centerYAnchor.constraint(equalTo: contentView.centerYAnchor, constant: Theme.Layout.listBaselineOffset),
            badge.heightAnchor.constraint(equalToConstant: Theme.Layout.badgeDiameter),
            badgeWidth,
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(account: Account, busy: ChatService.BusyAction?) {
        let title = Format.accountTitle(account)
        avatar.configure(id: account.id, title: title, fontSize: Theme.TypeSize.profile)
        nameLabel.text = title
        pinIcon.isHidden = !account.pinned
        muteIcon.isHidden = !account.muted
        let lastMs = account.messages.map(\.createdAtMs).max() ?? 0
        timeLabel.text = Format.listTime(lastMs)
        timeLabel.textColor = (account.unreadCount > 0 && !account.muted) ? Theme.accent : Theme.text2
        previewLabel.font = Theme.Font.preview
        previewLabel.textColor = Theme.text2

        // Preview priority: approval > expired > busy > last message > quota.
        if account.approval != nil {
            previewLabel.text = "待确认请求"
            previewLabel.textColor = Theme.accent
            previewLabel.font = Theme.Font.emphasis
        } else if account.expired {
            previewLabel.text = "登录已过期"
            previewLabel.textColor = Theme.danger
        } else if busy == .send {
            previewLabel.text = "正在回复…"
            previewLabel.textColor = Theme.accent
            previewLabel.font = Theme.Font.emphasis
        } else if let last = account.messages.last, !last.content.isEmpty {
            let prefix = last.isUser ? "你: " : ""
            let firstLine = last.content.split(separator: "\n").first.map(String.init) ?? last.content
            previewLabel.text = prefix + String(firstLine.prefix(60))
        } else if let quota = Format.quotaSummary(account.quota) {
            previewLabel.text = quota
        } else {
            previewLabel.text = "暂未获取额度"
        }

        spinner.stopAnimating()
        spinner.isHidden = true
        badge.isHidden = false
        if account.expired {
            badge.text = "!"
            badge.backgroundColor = Theme.danger
        } else if account.approval != nil {
            badge.text = "1"
            badge.backgroundColor = Theme.primaryFill
        } else if busy == .refresh {
            badge.isHidden = true
            spinner.isHidden = false
            spinner.startAnimating()
        } else if account.unreadCount > 0 {
            badge.text = account.unreadCount > 99 ? "99+" : "\(account.unreadCount)"
            badge.backgroundColor = account.muted ? Theme.badgeMuted : Theme.primaryFill
        } else {
            badge.isHidden = true
        }
        let unread = account.unreadCount > 0 ? "\(account.unreadCount) 条未读" : nil
        updateAccessibility(pinned: account.pinned, muted: account.muted, unread: unread)
    }

    func configureLegacy(_ legacy: AccountStore.LegacyAccount) {
        avatar.configure(id: legacy.id, title: legacy.alias, fontSize: Theme.TypeSize.profile)
        nameLabel.text = legacy.alias
        pinIcon.isHidden = true
        muteIcon.isHidden = true
        let lastMs = legacy.messages.map(\.createdAtMs).max() ?? 0
        timeLabel.text = Format.listTime(lastMs)
        timeLabel.textColor = Theme.text2
        previewLabel.text = "旧版记录 · 只读"
        previewLabel.textColor = Theme.text2
        previewLabel.font = Theme.Font.preview
        badge.isHidden = true
        spinner.stopAnimating()
        updateAccessibility(pinned: false, muted: false, unread: nil)
    }

    private func updateAccessibility(pinned: Bool, muted: Bool, unread: String?) {
        accessibilityLabel = nameLabel.text
        accessibilityValue = [pinned ? "置顶" : nil, muted ? "静音" : nil, previewLabel.text, timeLabel.text, unread]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "，")
    }
}

/// Decorative welcome wave (46 accent bars).
final class WaveView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ rect: CGRect) {
        let bars = Theme.Layout.Drawing.waveBars
        let unit = min(1, rect.width / Theme.Layout.Drawing.waveWidth)
        let barWidth = Theme.Layout.Drawing.waveBarWidth * unit
        let gap = Theme.Layout.Drawing.waveGap * unit
        let totalWidth = CGFloat(bars) * barWidth + CGFloat(bars - 1) * gap
        var x = (rect.width - totalWidth) / 2
        for i in 0..<bars {
            let fx = (Double(i) - 22.5) / 22.5
            let heightPct = 3 + pow(1 - abs(fx), 0.9) * (28 + 62 * pow(cos(8 * fx + 0.2), 2))
            let height = rect.height * CGFloat(heightPct) / 100
            let barRect = CGRect(x: x, y: (rect.height - height) / 2, width: barWidth, height: height)
            Theme.accent.withAlphaComponent(CGFloat(1 - 0.8 * abs(fx))).setFill()
            UIBezierPath(roundedRect: barRect, cornerRadius: Theme.Space.xxs).fill()
            x += barWidth + gap
        }
    }
}

extension UIViewController {
    /// The chat-list controller in the first tab, reachable from any tab
    /// (account info pushed from 设置 has no list in its own stack).
    var accountList: AccountListViewController? {
        let tabs = tabBarController
            ?? (view.window?.rootViewController as? UITabBarController)
        return tabs?.viewControllers?
            .compactMap { ($0 as? UINavigationController)?.viewControllers.first
                as? AccountListViewController }
            .first
    }
}

/// A swipe requests the state shown by its label, even if the row was
/// refreshed after the action was created. Only update that one field.
enum AccountPreference {
    case pinned(Bool), muted(Bool)

    func save(id: String, in store: AccountStore, onError: (String) -> Void) -> Bool {
        do {
            try store.update(id: id) { account in
                switch self {
                case .pinned(let value): account.pinned = value
                case .muted(let value): account.muted = value
                }
            }
            return true
        } catch {
            onError(String(describing: error))
            return false
        }
    }
}

enum QuotaRefreshFeedback {
    static func message(total: Int, failures: Int, reason: String?) -> String? {
        guard total > 0 else { return "暂无可刷新的账号" }
        guard failures > 0 else { return nil }
        if failures == total { return reason ?? "额度更新失败，请稍后重试" }
        return "已更新 \(total - failures) 个账号，\(failures) 个失败"
    }
}
