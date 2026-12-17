import UIKit

/// TG-style settings tab: account list entries into account info,
/// plus about. Root of the second tab.
final class SettingsViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, FloatingTabContent {
    private let store: AccountStore
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)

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
        title = "设置"
        navigationItem.backButtonTitle = "设置"
        view.backgroundColor = Theme.bgGrouped
        tableView.dataSource = self
        tableView.accessibilityIdentifier = "settings.list"
        tableView.delegate = self
        tableView.backgroundColor = Theme.bgGrouped
        tableView.separatorColor = Theme.sep
        tableView.estimatedRowHeight = Theme.Layout.settingsRowEstimate
        tableView.register(AccountRowCell.self, forCellReuseIdentifier: "cell")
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
        storeChanged()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        storeChanged()
    }

    private var rows = AccountRows(settings: [], legacy: [])
    private var selectionID: String?

    @objc private func storeChanged() {
        rows = AccountRows(settings: store.accounts, legacy: store.legacyAccounts)
        tableView.reloadData()
    }

    func numberOfSections(in tableView: UITableView) -> Int { rows.sectionCount }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? "账号" : nil
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows.count(in: section)
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let row = rows[indexPath] else { return UITableViewCell() }
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath) as! AccountRowCell
        cell.backgroundColor = Theme.groupedCell
        cell.targetID = row.targetID
        var config = cell.defaultContentConfiguration()
        config.textProperties.font = Theme.Font.body
        config.secondaryTextProperties.font = Theme.Font.detail
        config.textToSecondaryTextVerticalPadding = Theme.Layout.secondaryTextGap
        config.directionalLayoutMargins = NSDirectionalEdgeInsets(top: Theme.Space.regular, leading: Theme.Layout.pageInset,
                                                                  bottom: Theme.Space.regular, trailing: Theme.Layout.pageInset)
        cell.accessoryType = .disclosureIndicator
        switch row {
        case .about:
            config.text = "关于 Hark Stack"
            config.image = UIImage(systemName: "info.circle")
            config.secondaryText = "版本 0.1.0"
            cell.accessoryType = .none
            cell.selectionStyle = .none
        case .empty:
            config.text = "尚未登录账号"
            config.image = UIImage(systemName: "person.crop.circle")
            config.secondaryText = "在「对话」页添加账号"
            cell.accessoryType = .none
            cell.selectionStyle = .none
        case .account(let account):
            config.text = Format.accountTitle(account)
            config.image = UIImage(systemName: "person.crop.circle")
            config.secondaryText = account.expired ? "登录已过期"
                : (Format.quotaSummary(account.quota) ?? account.email)
            cell.selectionStyle = .default
        case .archive(let item):
            config.text = item.alias
            config.image = UIImage(systemName: "archivebox")
            config.secondaryText = "旧版只读"
            cell.selectionStyle = .default
        default: return UITableViewCell()
        }
        config.textProperties.color = Theme.text
        config.secondaryTextProperties.color = Theme.text2
        config.imageProperties.tintColor = Theme.accent
        config.imageProperties.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: Theme.Icon.row)
        config.imageProperties.reservedLayoutSize = CGSize(width: Theme.Icon.placeholder, height: Theme.Icon.placeholder)
        cell.contentConfiguration = config
        return cell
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
        let info: InfoViewController
        switch row {
        case .account(let account):
            info = InfoViewController(store: store, accountId: account.id, legacyAccount: nil)
        case .archive(let item):
            info = InfoViewController(store: store, accountId: nil, legacyAccount: item)
        default: return
        }
        info.hidesBottomBarWhenPushed = true
        navigationController?.pushViewController(info, animated: true)
    }
}
