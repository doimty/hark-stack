import XCTest
@testable import HarkStack

/// Real URLSession -> status classification -> AuthService -> isolated files.
/// Every URL is intercepted; vault packets are synthetic and stay in memory.
final class SessionStatusRecoveryTests: XCTestCase {
    private let raw = """
    [{"name":"session_token","value":"status-test-only","domain":"app.hark.com","path":"/","secure":true,"httpOnly":true}]
    """
    private let session = """
    {"user":{"id":"status-owner","email":"owner@example.invalid","name":"Owner"}}
    """
    private let billing = """
    {"meters":{"dailyLimit":100,"dailyUsed":40}}
    """

    private final class Vault {
        var packets: [String: String] = [:]
        var loads = 0
        var saves = 0
        var cookieWrites = 0
        func load(_ id: String) -> String? { loads += 1; return packets[id] }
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
        SessionStatusProtocol.configure([])
        super.tearDown()
    }

    private func fixture(expired: Bool = false) throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AccountStore(directory: directory)
        var quota = QuotaDetail()
        quota.planLabel = "Keep quota"
        quota.planValue = "已使用 25%"
        quota.planUsedPercent = 25
        var account = Account(id: UUID().uuidString.lowercased(), alias: "Keep alias",
                              email: "owner@example.invalid", subject: "id:status-owner",
                              expired: expired, quota: quota,
                              messages: [.assistant(content: "Keep history", serverId: "kept-message")],
                              threadUrl: "https://app.hark.com/chat/kept", approval: nil)
        account.pinned = true
        account.muted = true
        account.unreadCount = 1
        account.unreadMessageIds = ["kept-message"]
        let other = Account(id: UUID().uuidString.lowercased(), alias: "Other", email: "",
                            subject: "id:other", expired: false, quota: nil,
                            messages: [.assistant(content: "Other history")], threadUrl: nil, approval: nil)
        try store.insert(account)
        try store.insert(other)
        let vault = Vault()
        vault.packets = [account.id: AuthService.packetJSON(subject: account.subject, data: raw),
                        other.id: "other-account-packet"]
        return Fixture(directory: directory, store: store, account: account, other: other, vault: vault)
    }

    private func makeAPI() -> HarkAPI {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SessionStatusProtocol.self]
        return HarkAPI(timeout: 5, configuration: configuration)
    }

    private func quotaDependencies(_ fixture: Fixture, api: HarkAPI) -> AuthService.QuotaDependencies {
        var result = AuthService.QuotaDependencies()
        result.loadPacket = { fixture.vault.load($0) }
        result.status = { await AccountStatusService.fetchAccountStatus(cookieHeader: $0, sink: $1, api: api) }
        return result
    }

    private func validResponses() -> [SessionStatusProtocol.Step] {
        [.init(path: "/api/auth/get-session", text: session),
         .init(path: "/api/billing/summary", text: billing)]
    }

    private func assertRequests(_ paths: [String], file: StaticString = #filePath, line: UInt = #line) {
        let requests = SessionStatusProtocol.requests
        XCTAssertEqual(requests.map { $0.url?.path }, paths, file: file, line: line)
        XCTAssertTrue(requests.allSatisfy {
            $0.httpMethod == "GET" && $0.url?.scheme == "https" && $0.url?.host == "app.hark.com"
                && $0.value(forHTTPHeaderField: "Cookie") == "session_token=status-test-only"
        }, file: file, line: line)
        XCTAssertEqual(SessionStatusProtocol.remaining, 0, file: file, line: line)
    }

    func testMalformedSuccessfulSessionPreservesFilesAndCanRefreshAfterReopen() async throws {
        for body in ["{", "<html>Temporary proxy page</html>", "", " \n", "[]", "{}",
                     "{\"user\":false}", "{\"user\":[]}", "{\"user\":\"unexpected\"}"] {
            let fixture = try fixture()
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            let original = try Data(contentsOf: fixture.file)
            let packets = fixture.vault.packets
            let api = makeAPI(), dependencies = quotaDependencies(fixture, api: api)
            SessionStatusProtocol.configure([.init(path: "/api/auth/get-session", text: body)])
            do {
                _ = try await AuthService.refreshQuota(store: fixture.store, accountId: fixture.account.id,
                                                       dependencies: dependencies)
                XCTFail("Unverifiable response must fail: \(body)")
            } catch {
                let message = HarkAPI.describe(error)
                XCTAssertTrue(message.contains("暂时无法确认登录"), message)
                XCTAssertFalse(message.contains("已过期"), message)
            }
            assertRequests(["/api/auth/get-session"])
            XCTAssertEqual(try Data(contentsOf: fixture.file), original, body)
            XCTAssertEqual(fixture.store.account(id: fixture.account.id), fixture.account, body)
            XCTAssertEqual(fixture.vault.packets, packets)

            let reopened = AccountStore(directory: fixture.directory)
            SessionStatusProtocol.configure(validResponses())
            let recovered = try await AuthService.refreshQuota(store: reopened, accountId: fixture.account.id,
                                                               dependencies: dependencies)
            assertRequests(["/api/auth/get-session", "/api/billing/summary"])
            var expected = fixture.account
            expected.quota = recovered.quota
            XCTAssertEqual(recovered, expected)
            XCTAssertFalse(recovered.expired)
            XCTAssertEqual(recovered.quota?.planUsedPercent, 40)
            XCTAssertEqual(AccountStore(directory: fixture.directory).account(id: recovered.id), recovered)
            XCTAssertEqual(reopened.account(id: fixture.other.id), fixture.other)
            XCTAssertEqual(fixture.vault.packets, packets)
            XCTAssertEqual(fixture.vault.loads, 2, "Both explicit refresh attempts must read the retained session")
        }
    }

    func testExplicitSignOutStillExpiresAndBlocksAnotherRefresh() async throws {
        let responses: [(Int, String)] = [(401, session), (403, session), (200, " null\n"),
                                         (200, "{\"user\": null, \"session\": null}")]
        for (status, text) in responses {
            let fixture = try fixture()
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            let packets = fixture.vault.packets
            let api = makeAPI(), dependencies = quotaDependencies(fixture, api: api)
            SessionStatusProtocol.configure([.init(path: "/api/auth/get-session", status: status, text: text)])
            do {
                _ = try await AuthService.refreshQuota(store: fixture.store, accountId: fixture.account.id,
                                                       dependencies: dependencies)
                XCTFail("Explicit sign-out must reject the saved session")
            } catch { XCTAssertTrue(HarkAPI.describe(error).contains("重新登录")) }
            assertRequests(["/api/auth/get-session"])
            var expected = fixture.account
            expected.expired = true
            let reopened = AccountStore(directory: fixture.directory)
            XCTAssertEqual(reopened.account(id: expected.id), expected)
            XCTAssertEqual(reopened.account(id: fixture.other.id), fixture.other)
            let requestCount = SessionStatusProtocol.requests.count
            do {
                _ = try await AuthService.refreshQuota(store: reopened, accountId: expected.id,
                                                       dependencies: dependencies)
                XCTFail("An explicitly expired account must require login")
            } catch { XCTAssertTrue(HarkAPI.describe(error).contains("重新登录")) }
            XCTAssertEqual(SessionStatusProtocol.requests.count, requestCount)
            XCTAssertEqual(fixture.vault.loads, 1)
            XCTAssertEqual(fixture.vault.packets, packets)
        }
    }

    func testMissingIdentityStaysUnconfirmedAndDifferentIdentityStillExpires() async throws {
        for differentIdentity in [false, true] {
            let fixture = try fixture()
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            let original = try Data(contentsOf: fixture.file)
            let api = makeAPI(), dependencies = quotaDependencies(fixture, api: api)
            let body = differentIdentity ? session.replacingOccurrences(of: "status-owner", with: "another-owner")
                : "{\"user\":{}}"
            var responses = [SessionStatusProtocol.Step(path: "/api/auth/get-session", text: body),
                             .init(path: "/api/billing/summary", text: billing)]
            if !differentIdentity { responses.append(.init(path: "/api/profile", text: "{}")) }
            SessionStatusProtocol.configure(responses)
            do {
                _ = try await AuthService.refreshQuota(store: fixture.store, accountId: fixture.account.id,
                                                       dependencies: dependencies)
                XCTFail("Missing or different identity must never update this account")
            } catch {
                XCTAssertTrue(HarkAPI.describe(error).contains(differentIdentity ? "账号不匹配" : "暂时无法确认登录"))
            }
            var expected = fixture.account
            expected.expired = differentIdentity
            XCTAssertEqual(AccountStore(directory: fixture.directory).account(id: expected.id), expected)
            if !differentIdentity { XCTAssertEqual(try Data(contentsOf: fixture.file), original) }
            assertRequests(responses.map(\.path))
        }
    }

    func testTransientHTTPAndTransportFailuresKeepTheSavedSession() async throws {
        for response in [SessionStatusProtocol.Step(path: "/api/auth/get-session", status: 429),
                         .init(path: "/api/auth/get-session", status: 503),
                         .init(path: "/api/auth/get-session", error: .timedOut)] {
            let fixture = try fixture()
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            let original = try Data(contentsOf: fixture.file)
            let api = makeAPI(), dependencies = quotaDependencies(fixture, api: api)
            SessionStatusProtocol.configure([response])
            do {
                _ = try await AuthService.refreshQuota(store: fixture.store, accountId: fixture.account.id,
                                                       dependencies: dependencies)
                XCTFail("Temporary failure must not appear successful")
            } catch { XCTAssertTrue(HarkAPI.describe(error).contains("暂时无法更新额度")) }
            assertRequests(["/api/auth/get-session"])
            XCTAssertEqual(try Data(contentsOf: fixture.file), original)
            XCTAssertEqual(AccountStore(directory: fixture.directory).account(id: fixture.account.id), fixture.account)
        }
    }

    func testUnverifiableReauthenticationNeverSavesAndExplicitRetryCanRecover() async throws {
        let fixture = try fixture(expired: true)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let original = try Data(contentsOf: fixture.file)
        let packets = fixture.vault.packets
        let api = makeAPI()
        var dependencies = AuthService.LoginDependencies()
        dependencies.loadPacket = { fixture.vault.load($0) }
        dependencies.storePacket = { fixture.vault.saves += 1; fixture.vault.packets[$0] = $1 }
        dependencies.removePacket = { fixture.vault.packets[$0] = nil }
        dependencies.writeCookies = { _ in fixture.vault.cookieWrites += 1 }
        dependencies.status = { await AccountStatusService.fetchAccountStatus(cookieHeader: $0, sink: $1, api: api) }
        for body in ["{", "{}", session.replacingOccurrences(of: "status-owner", with: "another-owner")] {
            let responses = body.contains("another-owner") ? [SessionStatusProtocol.Step(path: "/api/auth/get-session", text: body),
                .init(path: "/api/billing/summary", text: billing)] : [.init(path: "/api/auth/get-session", text: body)]
            SessionStatusProtocol.configure(responses)
            do {
                _ = try await AuthService.finishLogin(store: fixture.store, raw: raw,
                                                     existingId: fixture.account.id, dependencies: dependencies)
                XCTFail("Unverified or wrong-account login must not be committed")
            } catch { XCTAssertFalse(HarkAPI.describe(error).contains("StoreError")) }
            assertRequests(responses.map(\.path))
            XCTAssertEqual(try Data(contentsOf: fixture.file), original)
            XCTAssertEqual(fixture.vault.packets, packets)
            XCTAssertEqual(fixture.vault.saves, 0)
            XCTAssertEqual(fixture.vault.cookieWrites, 0)
        }
        SessionStatusProtocol.configure(validResponses())
        let recovered = try await AuthService.finishLogin(store: fixture.store, raw: raw,
                                                          existingId: fixture.account.id, dependencies: dependencies)
        assertRequests(["/api/auth/get-session", "/api/billing/summary"])
        XCTAssertFalse(recovered.expired)
        XCTAssertEqual(recovered.messages, fixture.account.messages)
        XCTAssertEqual(recovered.alias, fixture.account.alias)
        XCTAssertEqual(recovered.quota?.planUsedPercent, 40)
        XCTAssertEqual(fixture.vault.saves, 1)
        XCTAssertEqual(fixture.vault.cookieWrites, 1)
        XCTAssertEqual(AccountStore(directory: fixture.directory).account(id: recovered.id), recovered)
        XCTAssertEqual(fixture.store.account(id: fixture.other.id), fixture.other)
        XCTAssertEqual(fixture.vault.packets[fixture.other.id], packets[fixture.other.id])
    }

    func testMatchingSessionSaveFailurePreservesFilesThenRefreshCanRetry() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let original = try Data(contentsOf: fixture.file)
        let blocker = fixture.directory.appendingPathComponent("hark-v1.tmp")
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: blocker.appendingPathComponent("marker"))
        let api = makeAPI(), dependencies = quotaDependencies(fixture, api: api)
        SessionStatusProtocol.configure(validResponses())
        do {
            _ = try await AuthService.refreshQuota(store: fixture.store, accountId: fixture.account.id,
                                                   dependencies: dependencies)
            XCTFail("Failed local write must not appear successful")
        } catch { XCTAssertTrue(error is AccountStore.StoreError) }
        assertRequests(["/api/auth/get-session", "/api/billing/summary"])
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertEqual(fixture.store.account(id: fixture.account.id), fixture.account)
        try FileManager.default.removeItem(at: blocker)
        SessionStatusProtocol.configure(validResponses())
        let recovered = try await AuthService.refreshQuota(store: fixture.store, accountId: fixture.account.id,
                                                           dependencies: dependencies)
        assertRequests(["/api/auth/get-session", "/api/billing/summary"])
        XCTAssertFalse(recovered.expired)
        XCTAssertEqual(recovered.quota?.planUsedPercent, 40)
        XCTAssertEqual(AccountStore(directory: fixture.directory).account(id: recovered.id), recovered)
    }
}

private final class SessionStatusProtocol: URLProtocol {
    struct Step {
        var path: String
        var status: Int = 200
        var text: String = "{}"
        var error: URLError.Code? = nil
    }
    private static let lock = NSLock()
    private static var steps: [Step] = []
    private static var captured: [URLRequest] = []

    static func configure(_ responses: [Step]) {
        lock.lock(); defer { lock.unlock() }
        steps = responses
        captured = []
    }

    static var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return captured }
    static var remaining: Int { lock.lock(); defer { lock.unlock() }; return steps.count }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.captured.append(request)
        let step = Self.steps.isEmpty ? nil : Self.steps.removeFirst()
        Self.lock.unlock()
        guard let step, let url = request.url, url.host == "app.hark.com", url.scheme == "https",
              request.httpMethod == "GET", step.path == url.path else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        if let error = step.error {
            client?.urlProtocol(self, didFailWithError: URLError(error))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: step.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(step.text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
