import UIKit

/// One value per reload. Never use a table index to subscript a fresh store read.
struct AccountRows {
    enum Row {
        case account(Account), archive(AccountStore.LegacyAccount)
        case login, noMatches, empty, about

        var targetID: String? {
            switch self {
            case .account(let account): return account.id
            case .archive(let item): return item.id
            case .login: return "login"
            default: return nil
            }
        }
    }

    private let sections: [[Row]]
    let hasAccounts: Bool

    init(accounts: [Account] = [], legacy: [AccountStore.LegacyAccount] = [], query: String = "") {
        hasAccounts = !accounts.isEmpty || !legacy.isEmpty
        let matches = accounts.filter {
            query.isEmpty || Format.accountTitle($0).localizedCaseInsensitiveContains(query)
                || $0.email.localizedCaseInsensitiveContains(query)
        }
        let archives = legacy.filter { query.isEmpty || $0.alias.localizedCaseInsensitiveContains(query) }
        // Compute the maximum once per account, not once per comparison or cell.
        var rows = matches.map { (account: $0, time: $0.messages.lazy.map(\.createdAtMs).max() ?? 0) }
            .sorted {
                if $0.account.pinned != $1.account.pinned { return $0.account.pinned }
                return $0.time > $1.time
            }.map { Row.account($0.account) }
        if rows.isEmpty && hasAccounts {
            rows = [query.isEmpty ? .login : .noMatches]
        }
        sections = archives.isEmpty ? [rows] : [rows, archives.map(Row.archive)]
    }

    init(settings accounts: [Account], legacy: [AccountStore.LegacyAccount]) {
        let rows = accounts.map(Row.account) + legacy.map(Row.archive)
        hasAccounts = !rows.isEmpty
        sections = [rows.isEmpty ? [.empty] : rows, [.about]]
    }

    var sectionCount: Int { sections.count }

    func count(in section: Int) -> Int {
        sections.indices.contains(section) ? sections[section].count : 0
    }

    subscript(path: IndexPath) -> Row? {
        guard sections.indices.contains(path.section),
              sections[path.section].indices.contains(path.row) else { return nil }
        return sections[path.section][path.row]
    }

    /// A reload can replace a row between selection callbacks. A removal can
    /// also commit before the notification reaches the main queue.
    func target(at path: IndexPath, matching id: String?, in store: AccountStore) -> Row? {
        guard let id, let row = self[path], row.targetID == id else { return nil }
        if case .account = row, store.account(id: id) == nil { return nil }
        return row
    }
}

class AccountRowCell: UITableViewCell {
    var targetID: String?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        let selection = UIView()
        selection.backgroundColor = Theme.cellPress
        selectedBackgroundView = selection
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
