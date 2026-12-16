import UIKit

/// Account info / quota page (TG profile style).
final class InfoViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let store: AccountStore
    private let accountId: String?
    private let legacyAccount: AccountStore.LegacyAccount?
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let headerView = UIView()
    private let avatar = AvatarView()
    private let nameLabel = UILabel()
    private let emailLabel = UILabel()
    private let noteLabel = UILabel()

    enum Row {
        case quota(QuotaDetail, isExtra: Bool)
        case quotaEmpty
        case action(String, danger: Bool)
        case proxy
        case diagnostics
    }
    private var sections: [(title: String?, rows: [Row], footer: String?)] = []

    init(store: AccountStore, accountId: String?, legacyAccount: AccountStore.LegacyAccount?) {
        self.store = store
        self.accountId = accountId
        self.legacyAccount = legacyAccount
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var account: Account? { accountId.flatMap { store.account(id: $0) } }
    private var busy: ChatService.BusyAction? {
        accountId.flatMap { ChatService.shared.busyAction(accountId: $0) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "账号信息"
        navigationItem.backButtonTitle = "返回"
        view.backgroundColor = Theme.bgGrouped
        setupHeader()
        tableView.dataSource = self
        tableView.delegate = self
        tableView.backgroundColor = Theme.bgGrouped
        tableView.separatorColor = Theme.sep
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
        tableView.register(QuotaCell.self, forCellReuseIdentifier: "quota")
        tableView.tableHeaderView = headerView
        view.addSubview(tableView)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        NotificationCenter.default.addObserver(
            self, selector: #selector(reload),
            name: AccountStore.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(reload),
            name: ChatService.busyChangedNotification, object: nil)
        reload()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = tableView.bounds.width
        guard width > 0 else { return }
        let size = headerView.systemLayoutSizeFitting(
            CGSize(width: width, height: 0), withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel)
        let height = ceil(size.height)
        guard height != headerView.bounds.height else { return }
        headerView.frame.size = CGSize(width: width, height: height)
        tableView.tableHeaderView = headerView
    }

    private func setupHeader() {
        headerView.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: Theme.Layout.profileHeaderEstimate)
        avatar.widthAnchor.constraint(equalToConstant: Theme.Layout.profileAvatar).isActive = true
        avatar.heightAnchor.constraint(equalToConstant: Theme.Layout.profileAvatar).isActive = true
        nameLabel.font = Theme.Font.profile
        nameLabel.textColor = Theme.text
        nameLabel.textAlignment = .center
        emailLabel.font = Theme.Font.preview
        emailLabel.textColor = Theme.text2
        emailLabel.textAlignment = .center
        noteLabel.font = Theme.Font.detail
        noteLabel.textColor = Theme.text2
        noteLabel.textAlignment = .center
        noteLabel.numberOfLines = 0
        let stack = UIStackView(arrangedSubviews: [avatar, nameLabel, emailLabel, noteLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = Theme.Space.xs
        stack.setCustomSpacing(Theme.Space.regular, after: avatar)
        headerView.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: Theme.Space.section),
            stack.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -Theme.Space.section),
            stack.topAnchor.constraint(equalTo: headerView.topAnchor, constant: Theme.Space.section),
            stack.bottomAnchor.constraint(equalTo: headerView.bottomAnchor, constant: -Theme.Space.medium),
        ])
    }

    @objc private func reload() {
        if let account {
            let title = Format.accountTitle(account)
            avatar.configure(id: account.id, title: title, fontSize: Theme.TypeSize.profileInitial)
            nameLabel.text = title
            emailLabel.text = (!account.email.isEmpty && account.email != account.alias)
                ? account.email : nil
            emailLabel.isHidden = emailLabel.text == nil
            if account.expired {
                noteLabel.text = "登录已过期，重新登录后可继续对话。"
                noteLabel.textColor = Theme.danger
                noteLabel.isHidden = false
            } else {
                noteLabel.isHidden = true
            }
            var quotaRows: [Row] = []
            if let quota = account.quota {
                quotaRows.append(.quota(quota, isExtra: false))
                if quota.extraLabel != nil {
                    quotaRows.append(.quota(quota, isExtra: true))
                }
            } else {
                quotaRows.append(.quotaEmpty)
            }
            sections = [
                (title: "额度", rows: quotaRows, footer: nil),
                (title: nil, rows: [
                    .action("刷新额度", danger: false),
                    .action("同步对话", danger: false),
                    .action("重新登录", danger: false),
                    .action("修改备注", danger: false),
                    .action("导出对话", danger: false),
                ], footer: nil),
                (title: nil, rows: [
                    .action("清空本地对话", danger: true),
                    .action("移除账号", danger: true),
                ], footer: nil),
                (title: "网络", rows: [.proxy, .diagnostics],
                 footer: "默认走系统代理/VPN，留空为系统代理。修改立即生效，无需重启。"),
            ]
        } else if let legacyAccount {
            avatar.configure(id: legacyAccount.id, title: legacyAccount.alias, fontSize: Theme.TypeSize.profileInitial)
            nameLabel.text = legacyAccount.alias
            emailLabel.isHidden = true
            noteLabel.text = "旧版记录 · 只读\n这是旧版本保存的对话，只能查看和导出。返回列表添加账号即可开始新对话。"
            noteLabel.textColor = Theme.text2
            noteLabel.isHidden = false
            sections = [
                (title: nil, rows: [.action("导出对话", danger: false)], footer: nil),
                (title: "网络", rows: [.proxy, .diagnostics],
                 footer: "默认走系统代理/VPN，留空为系统代理。修改立即生效，无需重启。"),
            ]
        }
        tableView.reloadData()
    }

    func numberOfSections(in tableView: UITableView) -> Int { sections.count }
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }
    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].title
    }
    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        sections[section].footer
    }

    private func infoCell(at indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        cell.backgroundColor = Theme.groupedCell
        cell.accessoryView = nil
        cell.accessoryType = .none
        cell.selectionStyle = .default
        cell.isUserInteractionEnabled = true
        return cell
    }

    private func infoContent(for cell: UITableViewCell) -> UIListContentConfiguration {
        var config = cell.defaultContentConfiguration()
        config.textProperties.font = Theme.Font.body
        config.textProperties.color = Theme.text
        config.secondaryTextProperties.font = Theme.Font.detail
        config.secondaryTextProperties.color = Theme.text2
        config.textToSecondaryTextVerticalPadding = Theme.Layout.secondaryTextGap
        return config
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch sections[indexPath.section].rows[indexPath.row] {
        case .quota(let quota, let isExtra):
            let cell = tableView.dequeueReusableCell(withIdentifier: "quota", for: indexPath) as! QuotaCell
            if isExtra {
                cell.configure(label: quota.extraLabel ?? "", value: quota.extraValue ?? "",
                               subtext: quota.extraSubtext, usedPercent: quota.extraUsedPercent)
            } else {
                cell.configure(label: quota.planLabel, value: quota.planValue,
                               subtext: quota.planSubtext, usedPercent: quota.planUsedPercent)
            }
            cell.selectionStyle = .none
            return cell
        case .quotaEmpty:
            let cell = infoCell(at: indexPath)
            var config = infoContent(for: cell)
            config.text = "额度"
            config.secondaryText = "暂未获取"
            cell.contentConfiguration = config
            cell.selectionStyle = .none
            return cell
        case .action(let title, let danger):
            let cell = infoCell(at: indexPath)
            var config = infoContent(for: cell)
            config.text = title
            let disabled = isActionDisabled(title)
            config.textProperties.color = disabled ? Theme.text3 : (danger ? Theme.danger : Theme.accent)
            cell.contentConfiguration = config
            cell.isUserInteractionEnabled = !disabled
            if (title == "刷新额度" || title == "同步对话") && busy == .refresh {
                let spinner = UIActivityIndicatorView(style: .medium)
                spinner.startAnimating()
                cell.accessoryView = spinner
            }
            return cell
        case .diagnostics:
            let cell = infoCell(at: indexPath)
            var config = infoContent(for: cell)
            config.text = "登录信息存储"
            config.secondaryText = KeychainVault.diagnosticsDescription
            cell.contentConfiguration = config
            cell.selectionStyle = .none
            return cell
        case .proxy:
            let cell = infoCell(at: indexPath)
            var config = infoContent(for: cell)
            config.text = "代理"
            let proxy = store.proxyUrl
            config.secondaryText = (proxy?.isEmpty == false)
                ? (proxy!.hasSuffix("/") ? String(proxy!.dropLast()) : proxy!)
                : "未设置（系统代理）"
            cell.contentConfiguration = config
            cell.accessoryType = .disclosureIndicator
            return cell
        }
    }

    private func isActionDisabled(_ title: String) -> Bool {
        guard let account else { return false }
        switch title {
        case "刷新额度", "同步对话":
            return busy != nil || account.expired
        case "重新登录", "修改备注", "清空本地对话", "移除账号":
            return busy != nil
        default:
            return false
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch sections[indexPath.section].rows[indexPath.row] {
        case .proxy:
            // From the 设置 tab the list lives in the other tab; present
            // from self or the sheet never appears.
            accountList?.showProxySheet(from: self)
        case .action(let title, _):
            handleAction(title)
        default:
            break
        }
    }

    private func handleAction(_ title: String) {
        // No list guard up front: refresh/sync/clear must work from the
        // 设置 tab too, where this stack's root is SettingsViewController.
        switch title {
        case "刷新额度":
            guard let accountId else { return }
            Task {
                do {
                    _ = try await ChatService.shared.refreshQuota(accountId: accountId)
                } catch let e as HarkError {
                    DispatchQueue.main.async { Toast.show(e.message, isError: true, in: self.view) }
                } catch {
                    DispatchQueue.main.async {
                        Toast.show(String(describing: error), isError: true, in: self.view)
                    }
                }
            }
        case "同步对话":
            guard let accountId else { return }
            Task {
                do {
                    let notice = try await ChatService.shared.sync(accountId: accountId)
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
        case "重新登录":
            accountList?.showLoginSheet(existingId: accountId, title: "重新登录", from: self)
        case "修改备注":
            if let account { accountList?.showRename(account: account, from: self) }
        case "导出对话":
            if let account {
                accountList?.showExport(title: Format.accountTitle(account),
                                        messages: account.messages, from: self)
            } else if let legacyAccount {
                accountList?.showExport(title: legacyAccount.alias,
                                        messages: legacyAccount.messages, from: self)
            }
        case "清空本地对话":
            guard let account, let accountId else { return }
            let sheet = SheetViewController(title: "清空本地对话？")
            let body = UILabel()
            body.text = "将删除「\(Format.accountTitle(account))」在本机的对话记录，不可撤销。不会删除 Hark 服务器上的对话。"
            body.font = Theme.Font.preview
            body.textColor = Theme.text2
            body.textAlignment = .center
            body.numberOfLines = 0
            sheet.setContent(body)
            sheet.addAction(title: "确认清空", style: .dangerStrong) { [weak self, weak sheet] in
                guard let self else { return }
                do {
                    try ChatService.shared.clearChat(accountId: accountId)
                    sheet?.dismiss(animated: true)
                } catch {
                    let message = (error as? HarkError)?.message ?? String(describing: error)
                    Toast.show(message, isError: true, in: sheet?.view ?? self.view)
                }
            }
            present(sheet, animated: true)
        case "移除账号":
            if let account {
                accountList?.confirmRemove(account: account, from: self)
            }
        default:
            break
        }
    }
}

final class QuotaCell: UITableViewCell {
    private let label = UILabel()
    private let subLabel = UILabel()
    private let valueLabel = UILabel()
    private let track = UIView()
    private let fill = UIView()
    private var fillWidth: NSLayoutConstraint?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = Theme.groupedCell
        label.font = Theme.Font.body
        label.textColor = Theme.text
        subLabel.font = Theme.Font.caption
        subLabel.textColor = Theme.text2
        valueLabel.font = Theme.Font.emphasis
        valueLabel.textColor = Theme.text2
        valueLabel.textAlignment = .right
        track.backgroundColor = Theme.barTrack
        track.layer.cornerRadius = Theme.Space.xxs
        fill.layer.cornerRadius = Theme.Space.xxs
        track.addSubview(fill)
        fill.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
            fill.topAnchor.constraint(equalTo: track.topAnchor),
            fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
        ])
        let labels = UIStackView(arrangedSubviews: [label, subLabel])
        labels.axis = .vertical
        labels.spacing = Theme.Space.hairline
        let topRow = UIStackView(arrangedSubviews: [labels, valueLabel])
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = Theme.Space.medium
        let stack = UIStackView(arrangedSubviews: [topRow, track])
        stack.axis = .vertical
        stack.spacing = Theme.Space.medium
        contentView.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        track.translatesAutoresizingMaskIntoConstraints = false
        let trackHeight = track.heightAnchor.constraint(equalToConstant: Theme.Space.xs)
        trackHeight.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Theme.Space.page),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Theme.Space.page),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Theme.Space.regular),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Theme.Space.regular),
            trackHeight,
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(label: String, value: String, subtext: String?, usedPercent: Int?) {
        self.label.text = label
        valueLabel.text = value
        subLabel.text = subtext
        subLabel.isHidden = subtext == nil
        track.isHidden = usedPercent == nil
        if let used = usedPercent {
            let clamped = min(100, max(0, used))
            let remaining = 100 - clamped
            fill.backgroundColor = remaining < 20 ? Theme.danger
                : (remaining <= 50 ? Theme.warn : Theme.ok)
            fillWidth?.isActive = false
            fillWidth = fill.widthAnchor.constraint(
                equalTo: track.widthAnchor, multiplier: CGFloat(clamped) / 100)
            fillWidth?.isActive = true
        }
    }
}
