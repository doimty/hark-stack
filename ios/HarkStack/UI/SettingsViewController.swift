import UIKit

/// TG-style settings tab: account list entries into account info,
/// plus about. Root of the second tab.
final class SettingsViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let store: AccountStore
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)

    init(store: AccountStore) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "设置"
        navigationItem.backButtonTitle = "设置"
        view.backgroundColor = Theme.bgGrouped
        tableView.dataSource = self
        tableView.delegate = self
        tableView.backgroundColor = Theme.bgGrouped
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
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
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tableView.reloadData()
    }

    @objc private func storeChanged() { tableView.reloadData() }

    private var accounts: [Account] { store.accounts }
    private var legacy: [AccountStore.LegacyAccount] { store.legacyAccounts }

    func numberOfSections(in tableView: UITableView) -> Int { 2 }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? "账号" : nil
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == 1 { return 1 }
        let count = accounts.count + legacy.count
        return count == 0 ? 1 : count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        var config = cell.defaultContentConfiguration()
        cell.accessoryType = .disclosureIndicator
        if indexPath.section == 1 {
            config.text = "关于 Hark Stack"
            config.secondaryText = "版本 0.1.0"
            cell.accessoryType = .none
            cell.selectionStyle = .none
        } else if accounts.isEmpty && legacy.isEmpty {
            config.text = "尚未登录账号"
            config.secondaryText = "在「对话」页添加账号"
            cell.accessoryType = .none
            cell.selectionStyle = .none
        } else if indexPath.row < accounts.count {
            let account = accounts[indexPath.row]
            config.text = Format.accountTitle(account)
            config.secondaryText = account.expired ? "登录已过期"
                : (Format.quotaSummary(account.quota) ?? account.email)
            cell.selectionStyle = .default
        } else {
            let item = legacy[indexPath.row - accounts.count]
            config.text = item.alias
            config.secondaryText = "旧版只读"
            cell.selectionStyle = .default
        }
        config.textProperties.color = Theme.text
        config.secondaryTextProperties.color = Theme.text2
        cell.contentConfiguration = config
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.section == 0 else { return }
        let info: InfoViewController
        if indexPath.row < accounts.count {
            info = InfoViewController(store: store, accountId: accounts[indexPath.row].id,
                                      legacyAccount: nil)
        } else if indexPath.row - accounts.count < legacy.count {
            info = InfoViewController(store: store, accountId: nil,
                                      legacyAccount: legacy[indexPath.row - accounts.count])
        } else {
            return
        }
        info.hidesBottomBarWhenPushed = true
        navigationController?.pushViewController(info, animated: true)
    }
}
