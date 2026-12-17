import XCTest
@testable import HarkStack

/// Local files and an in-memory vault exercise the production login tail.
/// No credentials or live Hark requests are used.
final class LoginRecoveryTests: XCTestCase {
    private let raw = """
    [{"name":"session_token","value":"test-only","domain":"app.hark.com","path":"/","secure":true,"httpOnly":true}]
    """

    func testStorageAndTransportErrorsRetainTheirActualCategory() {
        let error = AccountStore.StoreError(message: "保存失败", cause: "本机存储空间不足")
        XCTAssertEqual(error.localizedDescription, "保存失败：本机存储空间不足")
        XCTAssertEqual(HarkAPI.describe(error), error.description)
        XCTAssertFalse(HarkAPI.describe(error).contains("网络"))
        XCTAssertTrue(HarkAPI.describe(URLError(.cannotFindHost)).contains("DNS"))
        XCTAssertTrue(HarkAPI.describe(URLError(.timedOut)).contains("超时"))
        XCTAssertTrue(HarkAPI.describe(URLError(.secureConnectionFailed)).contains("证书"))
        // The same numeric code outside NSURLErrorDomain is not a URL error.
        let other = NSError(domain: "test.local", code: NSURLErrorTimedOut)
        XCTAssertFalse(HarkAPI.describe(other).contains("连接"))
    }

    func testReauthenticationSaveFailurePreservesAccountAndVaultThenCanRetry() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AccountStore(directory: directory)
        let account = Account(id: UUID().uuidString.lowercased(), alias: "Keep alias", email: "old@example.invalid",
                              subject: "id:recovery", expired: true, quota: nil,
                              messages: [.assistant(content: "Keep history")], threadUrl: nil, approval: nil)
        try store.insert(account)
        let file = directory.appendingPathComponent("hark-v1.json")
        let original = try Data(contentsOf: file)
        let blocker = directory.appendingPathComponent("hark-v1.tmp")
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: blocker.appendingPathComponent("marker"))
        var packets = [account.id: "previous-vault-packet"]
        var writesToSystemCookies = 0
        var dependencies = AuthService.LoginDependencies()
        dependencies.status = { _, _ in
            .ok(HarkAccountStatus(subject: "recovery", email: "new@example.invalid", name: "New name"))
        }
        dependencies.loadPacket = { packets[$0] }
        dependencies.storePacket = { packets[$0] = $1 }
        dependencies.removePacket = { packets[$0] = nil }
        dependencies.writeCookies = { _ in writesToSystemCookies += 1 }
        do {
            _ = try await AuthService.finishLogin(store: store, raw: raw, existingId: account.id,
                                                   dependencies: dependencies)
            XCTFail("blocked local save must fail")
        } catch {
            let message = HarkAPI.describe(error)
            XCTAssertTrue(message.contains("已验证 Hark 身份"))
            XCTAssertTrue(message.contains("保存"))
            XCTAssertFalse(message.contains("网络"))
            XCTAssertFalse(message.contains("StoreError"))
        }
        XCTAssertEqual(packets[account.id], "previous-vault-packet")
        XCTAssertEqual(writesToSystemCookies, 0)
        XCTAssertEqual(store.account(id: account.id), account)
        XCTAssertEqual(try Data(contentsOf: file), original)
        try FileManager.default.removeItem(at: blocker)
        for _ in 0..<3 {
            let result = try await AuthService.finishLogin(store: store, raw: raw, existingId: account.id,
                                                           dependencies: dependencies)
            XCTAssertFalse(result.expired)
            XCTAssertEqual(result.alias, account.alias)
            XCTAssertEqual(result.messages, account.messages)
            XCTAssertEqual(result.email, "new@example.invalid")
            XCTAssertEqual(AccountStore(directory: directory).account(id: account.id), result)
        }
        XCTAssertEqual(writesToSystemCookies, 3)
        XCTAssertNotEqual(packets[account.id], "previous-vault-packet")
    }

    func testUnreadableVaultDoesNotMarkAccountExpiredButMissingAndExpiredCookiesDo() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AccountStore(directory: directory)
        let account = Account(id: UUID().uuidString.lowercased(), alias: "Test", email: "",
                              subject: "id:recovery", expired: false, quota: nil,
                              messages: [], threadUrl: nil, approval: nil)
        try store.insert(account)
        XCTAssertThrowsError(try AuthService.loadSession(store: store, account: account, loadPacket: { _ in
            throw KeychainVault.VaultError.io("读取本机登录信息失败：设备已锁定")
        })) { XCTAssertTrue(HarkAPI.describe($0).contains("锁定")) }
        XCTAssertEqual(store.account(id: account.id)?.expired, false)
        for packet in [nil, AuthService.packetJSON(subject: account.subject, data: raw.replacingOccurrences(
            of: "\"httpOnly\":true", with: "\"httpOnly\":true,\"expirationDate\":1"))] {
            try store.update(id: account.id) { $0.expired = false }
            XCTAssertThrowsError(try AuthService.loadSession(store: store, account: account,
                                                             loadPacket: { _ in packet }))
            XCTAssertEqual(store.account(id: account.id)?.expired, true)
        }
    }
}
