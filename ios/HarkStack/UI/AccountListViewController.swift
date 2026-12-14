import UIKit

/// TG-style chat list: 54pt gradient avatars, name + time right-aligned,
/// one-line preview with sender prefix, unread badge pill, pin/mute states,
/// swipe actions (pin/mute/rename/export/delete), separator inset to avatar.
final class AccountListViewController: UIViewController, UITableViewDataSource, UITableViewDelegate,
                                       UISearchResultsUpdating {
    private let store: AccountStore
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let searchController = UISearchController(searchResultsController: nil)
    private var query = ""
    private var loginBusy = false
    private let busyLabel = UILabel()
    private lazy var busyTitleView: UIView = {
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        busyLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        busyLabel.textColor = Theme.text
        let stack = UIStackView(arrangedSubviews: [spinner, busyLabel])
        stack.spacing = 6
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

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "对话"
        navigationItem.backButtonTitle = "对话"
        view.backgroundColor = Theme.bg
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .add, target: self, action: #selector(addTapped))
        navigationItem.rightBarButtonItem?.accessibilityLabel = "添加账号"

        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = "搜索"
        searchController.searchBar.accessibilityLabel = "搜索账号"
        navigationItem.searchController = searchController
        definesPresentationContext = true

        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(AccountCell.self, forCellReuseIdentifier: "account")
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "plain")
        tableView.separatorInset = UIEdgeInsets(top: 0, left: 76, bottom: 0, right: 0)
        tableView.separatorColor = Theme.sep
        tableView.backgroundColor = Theme.bg
        tableView.rowHeight = 72
        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(pullRefresh), for: .valueChanged)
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
        reload()
    }

    @objc private func storeChanged() { reload() }

    private var accounts: [Account] {
        let all = store.accounts.sorted {
            if $0.pinned != $1.pinned { return $0.pinned }
            let lt = $0.messages.map(\.createdAtMs).max() ?? 0
            let rt = $1.messages.map(\.createdAtMs).max() ?? 0
            return lt > rt
        }
        if query.isEmpty { return all }
        return all.filter {
            Format.accountTitle($0).localizedCaseInsensitiveContains(query)
                || $0.email.localizedCaseInsensitiveContains(query)
        }
    }

    private var legacy: [AccountStore.LegacyAccount] {
        if query.isEmpty { return store.legacyAccounts }
        return store.legacyAccounts.filter { $0.alias.localizedCaseInsensitiveContains(query) }
    }

    private func reload() {
        let hasAccounts = !store.accounts.isEmpty || !store.legacyAccounts.isEmpty
        navigationItem.rightBarButtonItem?.isEnabled = hasAccounts
        navigationItem.searchController = hasAccounts ? searchController : nil
        if store.accounts.isEmpty && store.legacyAccounts.isEmpty {
            showWelcome()
        } else {
            welcomeView?.removeFromSuperview()
            welcomeView = nil
            tableView.isHidden = false
            tableView.reloadData()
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
        let container = UIView()
        container.backgroundColor = Theme.bg
        view.addSubview(container)
        container.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            container.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            container.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let wave = WaveView()
        let heading = UILabel()
        heading.text = "登录 Hark"
        heading.font = .systemFont(ofSize: 32, weight: .bold)
        heading.textColor = Theme.text
        heading.textAlignment = .center
        let paragraph = UILabel()
        paragraph.text = "在账号间切换，查看每日和每月额度。\n每个账号的对话单独保存。"
        paragraph.font = .systemFont(ofSize: 16)
        paragraph.textColor = Theme.text2
        paragraph.textAlignment = .center
        paragraph.numberOfLines = 0
        let choices = LoginChoicesView()
        choices.onLogin = { [weak self] provider in self?.startLogin(provider: provider, existingId: nil) }
        choices.onProxy = { [weak self] in self?.showProxySheet() }
        loginChoices = choices

        let stack = UIStackView(arrangedSubviews: [wave, heading, paragraph, choices])
        stack.axis = .vertical
        stack.spacing = 18
        stack.setCustomSpacing(30, after: wave)
        container.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -28),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 48),
            wave.heightAnchor.constraint(equalToConstant: 110),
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
        let sheet = SheetViewController(title: title)
        let choices = LoginChoicesView()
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
        let alert = UIAlertController(title: "登录失败", message: error.message,
                                      preferredStyle: .alert)
        if provider == "email" {
            alert.addAction(UIAlertAction(title: "改用 Google 登录", style: .default) { [weak self] _ in
                self?.startLogin(provider: "google", existingId: existingId, from: host)
            })
        }
        alert.addAction(UIAlertAction(title: "重试", style: .default) { [weak self] _ in
            self?.startLogin(provider: provider, existingId: existingId, from: host)
        })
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
        body.font = .systemFont(ofSize: 14)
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
        field.font = .systemFont(ofSize: 17)
        field.backgroundColor = Theme.bg
        field.layer.cornerRadius = 10
        field.layer.borderWidth = 0.5
        field.layer.borderColor = Theme.sep.cgColor
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        field.leftViewMode = .always
        field.heightAnchor.constraint(equalToConstant: 48).isActive = true
        let stack = UIStackView(arrangedSubviews: [body, field])
        stack.axis = .vertical
        stack.spacing = 14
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
        query = searchController.searchBar.text ?? ""
        tableView.reloadData()
    }

    // MARK: table

    func numberOfSections(in tableView: UITableView) -> Int {
        legacy.isEmpty ? 1 : 2
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == 0 {
            if accounts.isEmpty && !query.isEmpty { return 1 }
            if accounts.isEmpty && !legacy.isEmpty { return 1 } // 登录 Hark button row
            return accounts.count
        }
        return legacy.count
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 1 ? "旧版对话" : nil
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.section == 0 {
            if accounts.isEmpty && !query.isEmpty {
                let cell = tableView.dequeueReusableCell(withIdentifier: "plain", for: indexPath)
                cell.textLabel?.text = "没有匹配的账号"
                cell.textLabel?.textColor = Theme.text2
                cell.textLabel?.textAlignment = .center
                cell.selectionStyle = .none
                return cell
            }
            if accounts.isEmpty && !legacy.isEmpty {
                let cell = tableView.dequeueReusableCell(withIdentifier: "plain", for: indexPath)
                cell.textLabel?.text = "登录 Hark"
                cell.textLabel?.textColor = Theme.accent
                cell.textLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
                cell.textLabel?.textAlignment = .center
                return cell
            }
            let account = accounts[indexPath.row]
            let cell = tableView.dequeueReusableCell(withIdentifier: "account", for: indexPath) as! AccountCell
            cell.configure(account: account,
                           busy: ChatService.shared.busyAction(accountId: account.id))
            return cell
        }
        let legacyAccount = legacy[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "account", for: indexPath) as! AccountCell
        cell.configureLegacy(legacyAccount)
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 0 {
            if accounts.isEmpty {
                if query.isEmpty { addTapped() }
                return
            }
            openChat(accountId: accounts[indexPath.row].id)
        } else {
            let chat = ChatViewController(store: store, legacyAccount: legacy[indexPath.row])
            chat.hidesBottomBarWhenPushed = true
            navigationController?.pushViewController(chat, animated: true)
        }
    }

    func tableView(_ tableView: UITableView,
                   trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath)
        -> UISwipeActionsConfiguration? {
        if indexPath.section == 1 {
            let legacyAccount = legacy[indexPath.row]
            let export = UIContextualAction(style: .normal, title: "导出") { [weak self] _, _, done in
                self?.showExport(title: legacyAccount.alias, messages: legacyAccount.messages)
                done(true)
            }
            export.backgroundColor = Theme.accent
            export.image = UIImage(systemName: "square.and.arrow.down")
            return UISwipeActionsConfiguration(actions: [export])
        }
        guard indexPath.row < accounts.count else { return nil }
        let account = accounts[indexPath.row]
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
        field.font = .systemFont(ofSize: 17)
        field.backgroundColor = Theme.bg
        field.layer.cornerRadius = 10
        field.layer.borderWidth = 0.5
        field.layer.borderColor = Theme.sep.cgColor
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        field.leftViewMode = .always
        field.heightAnchor.constraint(equalToConstant: 48).isActive = true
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
        textView.font = .systemFont(ofSize: 14)
        textView.backgroundColor = Theme.bg
        textView.layer.cornerRadius = 10
        textView.accessibilityLabel = "对话文本"
        textView.heightAnchor.constraint(equalToConstant: 280).isActive = true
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
        body.font = .systemFont(ofSize: 14)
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

/// TG chat-list row.
final class AccountCell: UITableViewCell {
    private let avatar = AvatarView()
    private let nameLabel = UILabel()
    private let timeLabel = UILabel()
    private let previewLabel = UILabel()
    private let badgeLabel = UILabel()
    private let pinIcon = UIImageView(image: UIImage(systemName: "pin.fill"))
    private let muteIcon = UIImageView(image: UIImage(systemName: "speaker.slash.fill"))
    private let spinner = UIActivityIndicatorView(style: .medium)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = Theme.bg
        selectedBackgroundView = UIView()
        selectedBackgroundView?.backgroundColor = Theme.cellPress

        nameLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        nameLabel.textColor = Theme.text
        nameLabel.lineBreakMode = .byTruncatingTail
        timeLabel.font = .systemFont(ofSize: 14)
        timeLabel.textColor = Theme.text2
        timeLabel.textAlignment = .right
        previewLabel.font = .systemFont(ofSize: 15)
        previewLabel.textColor = Theme.text2
        previewLabel.numberOfLines = 1
        previewLabel.lineBreakMode = .byTruncatingTail
        badgeLabel.font = .systemFont(ofSize: 14, weight: .medium)
        badgeLabel.textColor = .white
        badgeLabel.textAlignment = .center
        badgeLabel.layer.cornerRadius = 10
        badgeLabel.clipsToBounds = true
        pinIcon.tintColor = Theme.text3
        muteIcon.tintColor = Theme.text3
        pinIcon.contentMode = .scaleAspectFit
        muteIcon.contentMode = .scaleAspectFit

        for sub in [avatar, nameLabel, timeLabel, previewLabel, badgeLabel, pinIcon, muteIcon, spinner] {
            contentView.addSubview(sub)
            sub.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            avatar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 10),
            avatar.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 54),
            avatar.heightAnchor.constraint(equalToConstant: 54),
            nameLabel.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 12),
            nameLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: pinIcon.leadingAnchor, constant: -4),
            pinIcon.centerYAnchor.constraint(equalTo: nameLabel.centerYAnchor),
            pinIcon.widthAnchor.constraint(equalToConstant: 14),
            pinIcon.heightAnchor.constraint(equalToConstant: 14),
            muteIcon.leadingAnchor.constraint(equalTo: pinIcon.trailingAnchor, constant: 3),
            muteIcon.centerYAnchor.constraint(equalTo: nameLabel.centerYAnchor),
            muteIcon.widthAnchor.constraint(equalToConstant: 14),
            muteIcon.heightAnchor.constraint(equalToConstant: 14),
            timeLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            timeLabel.centerYAnchor.constraint(equalTo: nameLabel.centerYAnchor),
            timeLabel.leadingAnchor.constraint(greaterThanOrEqualTo: muteIcon.trailingAnchor, constant: 8),
            previewLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            previewLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 3),
            previewLabel.trailingAnchor.constraint(lessThanOrEqualTo: badgeLabel.leadingAnchor, constant: -8),
            badgeLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            badgeLabel.centerYAnchor.constraint(equalTo: previewLabel.centerYAnchor),
            badgeLabel.heightAnchor.constraint(equalToConstant: 20),
            badgeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 20),
            spinner.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            spinner.centerYAnchor.constraint(equalTo: previewLabel.centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(account: Account, busy: ChatService.BusyAction?) {
        let title = Format.accountTitle(account)
        avatar.configure(id: account.id, title: title, fontSize: 22)
        nameLabel.text = title
        pinIcon.isHidden = !account.pinned
        muteIcon.isHidden = !account.muted
        let lastMs = account.messages.map(\.createdAtMs).max() ?? 0
        timeLabel.text = Format.listTime(lastMs)
        timeLabel.textColor = (account.unreadCount > 0 && !account.muted) ? Theme.accent : Theme.text2

        // Preview priority: approval > expired > busy > last message > quota.
        if account.approval != nil {
            previewLabel.text = "待确认请求"
            previewLabel.textColor = Theme.accent
            previewLabel.font = .systemFont(ofSize: 15, weight: .medium)
        } else if account.expired {
            previewLabel.text = "登录已过期"
            previewLabel.textColor = Theme.danger
            previewLabel.font = .systemFont(ofSize: 15)
        } else if busy == .send {
            previewLabel.text = "正在回复…"
            previewLabel.textColor = Theme.accent
            previewLabel.font = .systemFont(ofSize: 15, weight: .medium)
        } else if let last = account.messages.last, !last.content.isEmpty {
            let prefix = last.isUser ? "你: " : ""
            let firstLine = last.content.split(separator: "\n").first.map(String.init) ?? last.content
            previewLabel.text = prefix + String(firstLine.prefix(60))
            previewLabel.textColor = Theme.text2
            previewLabel.font = .systemFont(ofSize: 15)
        } else if let quota = Format.quotaSummary(account.quota) {
            previewLabel.text = quota
            previewLabel.textColor = Theme.text2
            previewLabel.font = .systemFont(ofSize: 15)
        } else {
            previewLabel.text = "暂未获取额度"
            previewLabel.textColor = Theme.text2
            previewLabel.font = .systemFont(ofSize: 15)
        }

        spinner.stopAnimating()
        spinner.isHidden = true
        badgeLabel.isHidden = false
        if account.expired {
            badgeLabel.text = "!"
            badgeLabel.font = .systemFont(ofSize: 14, weight: .bold)
            badgeLabel.backgroundColor = Theme.danger
        } else if account.approval != nil {
            badgeLabel.text = "1"
            badgeLabel.font = .systemFont(ofSize: 14, weight: .medium)
            badgeLabel.backgroundColor = Theme.accent
        } else if busy == .refresh {
            badgeLabel.isHidden = true
            spinner.isHidden = false
            spinner.startAnimating()
        } else if account.unreadCount > 0 {
            badgeLabel.text = account.unreadCount > 99 ? "99+" : "\(account.unreadCount)"
            badgeLabel.font = .systemFont(ofSize: 14, weight: .medium)
            badgeLabel.backgroundColor = account.muted ? Theme.badgeMuted : Theme.accent
        } else {
            badgeLabel.isHidden = true
        }
        contentView.backgroundColor = account.pinned ? Theme.pinnedBg : Theme.bg
    }

    func configureLegacy(_ legacy: AccountStore.LegacyAccount) {
        avatar.configure(id: legacy.id, title: legacy.alias, fontSize: 22)
        nameLabel.text = legacy.alias
        pinIcon.isHidden = true
        muteIcon.isHidden = true
        let lastMs = legacy.messages.map(\.createdAtMs).max() ?? 0
        timeLabel.text = Format.listTime(lastMs)
        timeLabel.textColor = Theme.text2
        previewLabel.text = "旧版记录 · 只读"
        previewLabel.textColor = Theme.text2
        previewLabel.font = .systemFont(ofSize: 15)
        badgeLabel.isHidden = true
        spinner.isHidden = true
        contentView.backgroundColor = Theme.bg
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
        let bars = 46
        let barWidth: CGFloat = 4
        let gap: CGFloat = 3
        let totalWidth = CGFloat(bars) * barWidth + CGFloat(bars - 1) * gap
        var x = (rect.width - totalWidth) / 2
        for i in 0..<bars {
            let fx = (Double(i) - 22.5) / 22.5
            let heightPct = 3 + pow(1 - abs(fx), 0.9) * (28 + 62 * pow(cos(8 * fx + 0.2), 2))
            let height = rect.height * CGFloat(heightPct) / 100
            let barRect = CGRect(x: x, y: (rect.height - height) / 2, width: barWidth, height: height)
            Theme.accent.withAlphaComponent(CGFloat(1 - 0.8 * abs(fx))).setFill()
            UIBezierPath(roundedRect: barRect, cornerRadius: 2).fill()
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
