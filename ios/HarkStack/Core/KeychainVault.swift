import Foundation
import Security

/// Session vault. Primary store is the Keychain (same service/account shape
/// as the Tauri plugin: "<bundleId>.hark.v1" / account UUID,
/// WhenUnlockedThisDeviceOnly, non-synchronizable).
///
/// Unsigned/TrollStore installs usually keep Keychain access because
/// TrollStore re-signs with a fake entitlement set that includes an
/// application-identifier; but a plain sideload with a stripped signature
/// can hit errSecMissingEntitlement (-34018). If that happens we fall back
/// to a sandbox file (Application Support, excluded from backup, file
/// protection complete) so login still works, and remember the fallback.
/// Hypothesis: device behavior unverified until author installs.
enum KeychainVault {
    private static var service: String {
        (Bundle.main.bundleIdentifier ?? "com.doimty.harkstack") + ".hark.v1"
    }
    private static let fallbackFlagKey = "hark_vault_file_fallback"

    /// Which store is in use, for diagnostics UI. Never lose session silently.
    static var usingFileFallback: Bool { useFileFallback }
    static var diagnosticsDescription: String {
        useFileFallback ? "沙盒文件（钥匙串无 entitlement 回退）" : "钥匙串"
    }

    private static var useFileFallback: Bool {
        get { UserDefaults.standard.bool(forKey: fallbackFlagKey) }
        set { UserDefaults.standard.set(newValue, forKey: fallbackFlagKey) }
    }

    enum VaultError: Error, LocalizedError, CustomStringConvertible {
        case keychain(OSStatus)
        case io(String)
        var description: String {
            switch self {
            case .keychain(let s): return "钥匙串暂不可用（\(s)）"
            case .io(let m): return m
            }
        }
        var errorDescription: String? { description }
    }

    static func store(id: String, packet: String) throws {
        #if DEBUG && targetEnvironment(simulator)
        if UIAutomation.enabled { UIAutomation.savePacket(id: id, packet: packet); return }
        #endif
        if useFileFallback { try fileStore(id: id, packet: packet); return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id,
            kSecAttrSynchronizable as String: false,
        ]
        let fields: [String: Any] = [
            kSecValueData as String: Data(packet.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            for (k, v) in fields { add[k] = v }
            status = SecItemAdd(add as CFDictionary, nil)
        }
        if status == errSecMissingEntitlement {
            useFileFallback = true
            try fileStore(id: id, packet: packet)
            return
        }
        guard status == errSecSuccess else { throw VaultError.keychain(status) }
    }

    static func load(id: String) throws -> String? {
        #if DEBUG && targetEnvironment(simulator)
        if UIAutomation.enabled { return UIAutomation.loadPacket(id: id) }
        #endif
        if useFileFallback { return try fileLoad(id: id) }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id,
            kSecAttrSynchronizable as String: false,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        if status == errSecMissingEntitlement {
            useFileFallback = true
            return try fileLoad(id: id)
        }
        guard status == errSecSuccess else { throw VaultError.keychain(status) }
        guard let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func remove(id: String) throws {
        #if DEBUG && targetEnvironment(simulator)
        if UIAutomation.enabled { UIAutomation.savePacket(id: id, packet: nil); return }
        #endif
        if useFileFallback { fileRemove(id: id); return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id,
            kSecAttrSynchronizable as String: false,
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status == errSecMissingEntitlement {
            useFileFallback = true
            fileRemove(id: id)
            return
        }
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw VaultError.keychain(status)
        }
    }

    // MARK: file fallback

    private static func fallbackDir() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory,
                                               in: .userDomainMask, appropriateFor: nil, create: true)
        let dir = base.appendingPathComponent("vault", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func fileStore(id: String, packet: String) throws {
        do {
            let url = try fallbackDir().appendingPathComponent(id + ".packet")
            try Data(packet.utf8).write(to: url, options: [.atomic, .completeFileProtection])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var u = url
            try? u.setResourceValues(values)
        } catch {
            throw VaultError.io("保存登录信息失败：\(AccountStore.storageReason(error))")
        }
    }

    private static func fileLoad(id: String) throws -> String? {
        do {
            let dir = try fallbackDir()
            let data = try Data(contentsOf: dir.appendingPathComponent(id + ".packet"))
            return String(data: data, encoding: .utf8)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        } catch {
            throw VaultError.io("读取本机登录信息失败：\(AccountStore.storageReason(error))")
        }
    }

    private static func fileRemove(id: String) {
        guard let dir = try? fallbackDir() else { return }
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(id + ".packet"))
    }
}
