import Foundation

/// Port of storage.rs Store: hark-v1.json in Application Support,
/// atomic write via temp+rename, schema v2 stamped on save.
/// Legacy accounts.json archive is read-only Hark-only projection.
final class AccountStore {
    static let shared: AccountStore = {
        #if DEBUG && targetEnvironment(simulator)
        if UIAutomation.enabled { return UIAutomation.makeStore() }
        #endif
        return AccountStore()
    }()

    struct StoreError: Error, CustomStringConvertible {
        let message: String
        var description: String { message }
    }

    private struct DataFile: Codable {
        var schemaVersion: Int = 0
        var accounts: [Account] = []
        var deleting: [String] = []
        var proxyUrl: String?

        enum CodingKeys: String, CodingKey { case schemaVersion, accounts, deleting, proxyUrl }
        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 0
            accounts = try c.decodeIfPresent([Account].self, forKey: .accounts) ?? []
            deleting = try c.decodeIfPresent([String].self, forKey: .deleting) ?? []
            proxyUrl = try c.decodeIfPresent(String.self, forKey: .proxyUrl)
        }
    }

    struct LegacyAccount: Identifiable {
        var id: String
        var alias: String
        var messages: [ChatMessage]
    }

    private let lock = NSLock()
    private var data = DataFile()
    private(set) var legacyAccounts: [LegacyAccount] = []
    private(set) var loadError: String?
    private let fileURL: URL
    private let legacyURL: URL

    /// Posted on main queue after any mutation. userInfo["accountId"] when scoped.
    static let didChangeNotification = Notification.Name("HarkAccountStoreDidChange")

    init(directory: URL? = nil) {
        let dir = directory ?? {
            let base = (try? FileManager.default.url(for: .applicationSupportDirectory,
                                                     in: .userDomainMask, appropriateFor: nil, create: true))
                ?? FileManager.default.temporaryDirectory
            return base
        }()
        fileURL = dir.appendingPathComponent("hark-v1.json")
        legacyURL = dir.appendingPathComponent("accounts.json")
        load()
    }

    private func load() {
        defer { legacyAccounts = Self.loadLegacy(file: legacyURL) }

        let raw: Data
        do {
            raw = try Data(contentsOf: fileURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return
        } catch {
            loadError = "无法读取本地数据，未覆盖原文件"
            return
        }

        do {
            let loaded = try JSONDecoder().decode(DataFile.self, from: raw)
            var seen = Set<String>()
            for id in loaded.accounts.map(\.id) + loaded.deleting {
                guard UUID(uuidString: id)?.uuidString.lowercased() == id, seen.insert(id).inserted else {
                    throw StoreError(message: "账号标识损坏，未覆盖原文件")
                }
            }
            data = loaded
        } catch let error as StoreError {
            loadError = error.message
        } catch {
            loadError = "本地数据损坏，未覆盖原文件"
        }
    }

    private static func loadLegacy(file: URL) -> [LegacyAccount] {
        guard let raw = try? Data(contentsOf: file),
              let root = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let accounts = root["accounts"] as? [[String: Any]] else { return [] }
        let chats = root["cueDirectChats"] as? [[String: Any]] ?? []
        var seen = Set<String>()
        var result: [LegacyAccount] = []
        for account in accounts {
            guard account["providerId"] as? String == "hark",
                  let uuidStr = account["uuid"] as? String,
                  let uuid = UUID(uuidString: uuidStr),
                  seen.insert(uuid.uuidString).inserted else { continue }
            var messages: [ChatMessage] = []
            for chat in chats {
                guard chat["providerId"] as? String == "hark",
                      let chatUuid = chat["accountUuid"] as? String,
                      UUID(uuidString: chatUuid) == uuid,
                      let msgs = chat["messages"] as? [[String: Any]] else { continue }
                for msg in msgs {
                    guard let text = msg["content"] as? String, !text.isEmpty else { continue }
                    let role: String
                    switch msg["role"] as? String {
                    case "user": role = "user"
                    case "assistant", "member": role = "assistant"
                    default: continue
                    }
                    let ms = (msg["createdAtMs"] as? NSNumber)?.uint64Value ?? 0
                    messages.append(ChatMessage(role: role, content: text, createdAtMs: ms,
                                                media: [], clientId: nil,
                                                state: role == "assistant" ? .synced : nil,
                                                serverId: nil, retryText: nil))
                }
            }
            result.append(LegacyAccount(id: "archive:\(uuid.uuidString.lowercased())",
                                        alias: account["alias"] as? String ?? "Hark",
                                        messages: messages))
        }
        return result
    }

    // MARK: reads

    var accounts: [Account] {
        lock.lock(); defer { lock.unlock() }
        return data.accounts
    }

    func account(id: String) -> Account? {
        lock.lock(); defer { lock.unlock() }
        return data.accounts.first { $0.id == id }
    }

    var pendingDeletions: [String] {
        lock.lock(); defer { lock.unlock() }
        return data.deleting
    }

    var proxyUrl: String? {
        lock.lock(); defer { lock.unlock() }
        return data.proxyUrl
    }

    // MARK: mutations

    private func change(accountId: String? = nil, _ mutate: (inout DataFile) throws -> Void) throws {
        lock.lock()
        if let loadError {
            lock.unlock()
            throw StoreError(message: loadError)
        }
        var next = data
        do {
            try mutate(&next)
        } catch {
            lock.unlock()
            throw error
        }
        next.schemaVersion = 2
        do {
            let bytes = try JSONEncoder().encode(next)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let temp = fileURL.deletingPathExtension().appendingPathExtension("tmp")
            try bytes.write(to: temp, options: [.atomic])
            // .atomic already renames over destination when writing to temp in
            // same dir; move into place to match Rust temp+rename semantics.
            if FileManager.default.fileExists(atPath: fileURL.path) {
                _ = try FileManager.default.replaceItemAt(fileURL, withItemAt: temp)
            } else {
                try FileManager.default.moveItem(at: temp, to: fileURL)
            }
        } catch {
            lock.unlock()
            throw StoreError(message: "保存失败，请检查剩余空间后重试")
        }
        data = next
        lock.unlock()
        DispatchQueue.main.async {
            var info: [String: Any] = [:]
            if let accountId { info["accountId"] = accountId }
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self, userInfo: info)
        }
    }

    func insert(_ account: Account) throws {
        try change(accountId: account.id) { data in
            if data.accounts.contains(where: { $0.subject == account.subject || $0.id == account.id }) {
                throw StoreError(message: "这个账号已经存在，请在原账号中重新登录")
            }
            data.accounts.append(account)
        }
    }

    @discardableResult
    func update(id: String, _ mutate: (inout Account) throws -> Void) throws -> Account {
        var out: Account?
        try change(accountId: id) { data in
            guard let idx = data.accounts.firstIndex(where: { $0.id == id }) else {
                throw StoreError(message: "账号已经移除")
            }
            try mutate(&data.accounts[idx])
            out = data.accounts[idx]
        }
        return out!
    }

    func retire(id: String) throws {
        try change(accountId: id) { data in
            guard let idx = data.accounts.firstIndex(where: { $0.id == id }) else {
                throw StoreError(message: "只能移除有效账号")
            }
            data.accounts.remove(at: idx)
            data.deleting.append(id)
        }
    }

    func forget(id: String) throws {
        try change { data in data.deleting.removeAll { $0 == id } }
    }

    func setProxyUrl(_ url: String?) throws {
        try change { data in data.proxyUrl = url }
    }
}
