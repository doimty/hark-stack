import XCTest
@testable import HarkStack

/// Drive real status parsing and finishLogin against intercepted URLSession
/// responses, isolated account files and a synthetic vault.
final class ReauthenticationQuotaTests: XCTestCase {
    private let raw = """
    [{"name":"session_token","value":"quota-test-only","domain":"app.hark.com","path":"/","secure":true,"httpOnly":true}]
    """
    private let identity = "{\"user\":{\"id\":\"quota-owner\",\"email\":\"new@example.invalid\"}}"

    private final class Vault {
        var packets: [String: String] = [:]
        var writes = 0
        var cookieWrites = 0
    }

    private struct Fixture {
        let directory: URL
        let store: AccountStore
        let account: Account
        let other: Account
        let vault: Vault
        var file: URL { directory.appendingPathComponent("hark-v1.json") }
    }

    override func tearDown() {
        QuotaReauthProtocol.configure([])
        super.tearDown()
    }

    private func fixture(hasQuota: Bool = true) throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AccountStore(directory: directory)
        var quota = QuotaDetail()
        quota.planLabel = "Keep daily"
        quota.planValue = "已使用 75%"
        quota.planSubtext = "Saved reset time"
        quota.planUsedPercent = 75
        quota.extraLabel = "Keep monthly"
        quota.extraValue = "已使用 30%"
        quota.extraSubtext = "Saved monthly reset"
        quota.extraUsedPercent = 30
        var account = Account(id: UUID().uuidString.lowercased(), alias: "Keep alias", email: "old@example.invalid",
                              subject: "id:quota-owner", expired: true, quota: hasQuota ? quota : nil,
                              messages: [.assistant(content: "Keep history", serverId: "kept-message")],
                              threadUrl: "https://app.hark.com/chat/kept", approval: nil)
        account.pinned = true
        account.muted = true
        account.unreadCount = 1
        account.unreadMessageIds = ["kept-message"]
        let other = Account(id: UUID().uuidString.lowercased(), alias: "Other", email: "other@example.invalid",
                            subject: "id:other", expired: false, quota: quota, messages: [], threadUrl: nil, approval: nil)
        try store.insert(account)
        try store.insert(other)
        let vault = Vault()
        vault.packets = [account.id: "old-packet", other.id: "other-packet"]
        return Fixture(directory: directory, store: store, account: account, other: other, vault: vault)
    }

    private func dependencies(_ fixture: Fixture) -> AuthService.LoginDependencies {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [QuotaReauthProtocol.self]
        let api = HarkAPI(timeout: 5, configuration: configuration)
        var result = AuthService.LoginDependencies()
        result.status = { await AccountStatusService.fetchAccountStatus(rawCookies: $0, sink: $1, api: api) }
        result.loadPacket = { fixture.vault.packets[$0] }
        result.storePacket = { fixture.vault.writes += 1; fixture.vault.packets[$0] = $1 }
        result.removePacket = { fixture.vault.packets[$0] = nil }
        result.writeCookies = { _ in fixture.vault.cookieWrites += 1 }
        return result
    }

    private func responses(billing: QuotaReauthProtocol.Step) {
        QuotaReauthProtocol.configure([.init(path: "/api/auth/get-session", body: identity), billing])
    }

    private func assertRequests(_ paths: [String], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(QuotaReauthProtocol.paths, paths, file: file, line: line)
        XCTAssertEqual(QuotaReauthProtocol.remaining, 0, file: file, line: line)
    }

    func testTransientOrUnparseableBillingPreservesWholeQuotaAndVerifiedLogin() async throws {
        let unavailable: [QuotaReauthProtocol.Step] = [
            .init(path: "/api/billing/summary", status: 429),
            .init(path: "/api/billing/summary", status: 503),
            .init(path: "/api/billing/summary", body: "<html>Temporary response</html>"),
            .init(path: "/api/billing/summary", body: "{}"),
            .init(path: "/api/billing/summary", error: .timedOut),
        ]
        for response in unavailable {
            let fixture = try fixture()
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            responses(billing: response)
            let result = try await AuthService.finishLogin(store: fixture.store, raw: raw,
                existingId: fixture.account.id, dependencies: dependencies(fixture))
            var expected = fixture.account
            expected.expired = false
            expected.email = "new@example.invalid"
            XCTAssertEqual(result, expected)
            XCTAssertEqual(result.quota, fixture.account.quota)
            let reopened = AccountStore(directory: fixture.directory)
            XCTAssertEqual(reopened.account(id: result.id), expected)
            XCTAssertEqual(reopened.account(id: fixture.other.id), fixture.other)
            XCTAssertEqual(fixture.vault.packets[fixture.other.id], "other-packet")
            XCTAssertNotEqual(fixture.vault.packets[result.id], "old-packet")
            XCTAssertEqual(fixture.vault.writes, 1)
            XCTAssertEqual(fixture.vault.cookieWrites, 1)
            let session = try AuthService.loadSession(store: reopened, account: result,
                                                       loadPacket: { fixture.vault.packets[$0] })
            XCTAssertEqual(session.header, "session_token=quota-test-only")
            assertRequests(["/api/auth/get-session", "/api/billing/summary"])
        }
    }

    func testValidNewMeasurementsReplaceOldQuotaIncludingZeroUsage() async throws {
        for used in [0, 40, 100] {
            let fixture = try fixture()
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            responses(billing: .init(path: "/api/billing/summary",
                body: "{\"meters\":{\"dailyLimit\":100,\"dailyUsed\":\(used)}}"))
            let result = try await AuthService.finishLogin(store: fixture.store, raw: raw,
                existingId: fixture.account.id, dependencies: dependencies(fixture))
            XCTAssertEqual(result.quota?.planUsedPercent, used)
            XCTAssertEqual(result.quota?.planValue, "已使用 \(used)%")
            XCTAssertNil(result.quota?.extraLabel, "A complete new measurement replaces old extra values")
            XCTAssertNotEqual(result.quota, fixture.account.quota)
            XCTAssertFalse(result.expired)
            XCTAssertEqual(AccountStore(directory: fixture.directory).account(id: result.id), result)
            assertRequests(["/api/auth/get-session", "/api/billing/summary"])
        }
    }

    func testNewAndPreviouslyUnknownAccountsDoNotBorrowAnotherAccountsQuota() async throws {
        for isNew in [false, true] {
            let fixture = try fixture(hasQuota: false)
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            QuotaReauthProtocol.configure([
                .init(path: "/api/auth/get-session", body: isNew
                    ? identity.replacingOccurrences(of: "quota-owner", with: "new-quota-owner") : identity),
                .init(path: "/api/billing/summary", status: 503),
            ])
            let result = try await AuthService.finishLogin(store: fixture.store, raw: raw,
                existingId: isNew ? nil : fixture.account.id, dependencies: dependencies(fixture))
            XCTAssertNil(result.quota)
            XCTAssertFalse(result.expired)
            XCTAssertEqual(AccountStore(directory: fixture.directory).account(id: result.id), result)
            XCTAssertEqual(fixture.store.account(id: fixture.other.id), fixture.other)
            if isNew {
                XCTAssertNotEqual(result.id, fixture.account.id)
                XCTAssertEqual(fixture.store.account(id: fixture.account.id), fixture.account)
            }
            assertRequests(["/api/auth/get-session", "/api/billing/summary"])
        }
    }

    func testSaveFailureRollsBackQuotaAndCredentialsThenRetrySucceeds() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let original = try Data(contentsOf: fixture.file)
        let blocker = fixture.directory.appendingPathComponent("hark-v1.tmp")
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: blocker.appendingPathComponent("marker"))
        responses(billing: .init(path: "/api/billing/summary", status: 503))
        do {
            _ = try await AuthService.finishLogin(store: fixture.store, raw: raw,
                existingId: fixture.account.id, dependencies: dependencies(fixture))
            XCTFail("Save must fail")
        } catch {
            XCTAssertTrue(HarkAPI.describe(error).contains("保存"))
            XCTAssertFalse(HarkAPI.describe(error).contains("StoreError"))
        }
        assertRequests(["/api/auth/get-session", "/api/billing/summary"])
        XCTAssertEqual(fixture.store.account(id: fixture.account.id), fixture.account)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertEqual(fixture.vault.packets[fixture.account.id], "old-packet")
        XCTAssertEqual(fixture.vault.cookieWrites, 0)
        try FileManager.default.removeItem(at: blocker)
        responses(billing: .init(path: "/api/billing/summary", status: 503))
        let result = try await AuthService.finishLogin(store: fixture.store, raw: raw,
            existingId: fixture.account.id, dependencies: dependencies(fixture))
        XCTAssertEqual(result.quota, fixture.account.quota)
        XCTAssertFalse(result.expired)
        XCTAssertEqual(AccountStore(directory: fixture.directory).account(id: result.id), result)
        XCTAssertNotEqual(fixture.vault.packets[result.id], "old-packet")
        XCTAssertEqual(fixture.vault.cookieWrites, 1)
        assertRequests(["/api/auth/get-session", "/api/billing/summary"])
    }

    func testInvalidIdentityAndExplicitRejectionsStillCannotPersistLogin() async throws {
        let scenarios: [[QuotaReauthProtocol.Step]] = [
            [.init(path: "/api/auth/get-session", body: identity.replacingOccurrences(of: "quota-owner", with: "wrong-owner")),
             .init(path: "/api/billing/summary", status: 503)],
            [.init(path: "/api/auth/get-session", body: "null")],
            [.init(path: "/api/auth/get-session", body: "{")],
            [.init(path: "/api/auth/get-session", body: identity), .init(path: "/api/billing/summary", status: 401)],
            [.init(path: "/api/auth/get-session", body: identity), .init(path: "/api/billing/summary", status: 403)],
        ]
        for steps in scenarios {
            let fixture = try fixture()
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            let original = try Data(contentsOf: fixture.file)
            QuotaReauthProtocol.configure(steps)
            do {
                _ = try await AuthService.finishLogin(store: fixture.store, raw: raw,
                    existingId: fixture.account.id, dependencies: dependencies(fixture))
                XCTFail("Invalid identity must not pass")
            } catch { XCTAssertFalse(HarkAPI.describe(error).contains("StoreError")) }
            XCTAssertEqual(fixture.store.account(id: fixture.account.id), fixture.account)
            XCTAssertEqual(try Data(contentsOf: fixture.file), original)
            XCTAssertEqual(fixture.vault.packets[fixture.account.id], "old-packet")
            XCTAssertEqual(fixture.vault.packets[fixture.other.id], "other-packet")
            XCTAssertEqual(fixture.vault.writes, 0)
            XCTAssertEqual(fixture.vault.cookieWrites, 0)
            assertRequests(steps.map { $0.path })
        }
    }
}

private final class QuotaReauthProtocol: URLProtocol {
    struct Step {
        var path: String
        var status = 200
        var body = "{}"
        var error: URLError.Code? = nil
    }
    private static let lock = NSLock()
    private static var steps: [Step] = []
    private static var captured: [String] = []
    static func configure(_ values: [Step]) { lock.lock(); defer { lock.unlock() }; steps = values; captured = [] }
    static var paths: [String] { lock.lock(); defer { lock.unlock() }; return captured }
    static var remaining: Int { lock.lock(); defer { lock.unlock() }; return steps.count }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock()
        Self.captured.append(request.url?.path ?? "missing")
        let step = Self.steps.isEmpty ? nil : Self.steps.removeFirst()
        Self.lock.unlock()
        guard let step, let url = request.url, step.path == url.path,
              url.scheme == "https", url.host == "app.hark.com", request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "Cookie") == "session_token=quota-test-only" else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL)); return
        }
        if let error = step.error { client?.urlProtocol(self, didFailWithError: URLError(error)); return }
        let response = HTTPURLResponse(url: url, statusCode: step.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(step.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
