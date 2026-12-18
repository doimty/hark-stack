import XCTest
@testable import HarkStack

/// Real URLSession requests, status parsing and login persistence. Every URL
/// is intercepted and every account/vault packet is synthetic and isolated.
final class StatusCookieRenewalTests: XCTestCase {
    private let raw = """
    [{"name":"session_token","value":"old","domain":"app.hark.com","path":"/","secure":true,"httpOnly":true}]
    """
    private let identity = "{\"user\":{\"id\":\"renewal-owner\"}}"
    private let identified = "{\"user\":{\"id\":\"renewal-owner\",\"email\":\"owner@example.invalid\"}}"
    private let billing = "{\"meters\":{\"dailyLimit\":100,\"dailyUsed\":40}}"
    private let sessionLine = "session_token=new; Path=/; Secure; HttpOnly"
    private let clearanceLine = "cf_clearance=clear; Path=/; Secure; HttpOnly"

    override func tearDown() {
        RenewalProtocol.configure([])
        super.tearDown()
    }

    private func api() -> HarkAPI {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RenewalProtocol.self]
        return HarkAPI(timeout: 5, configuration: configuration)
    }

    private func status(_ raw: String, sink: HarkAPI.CookieSink? = nil) async -> ProtocolOutcome<HarkAccountStatus> {
        await AccountStatusService.fetchAccountStatus(rawCookies: raw, sink: sink, api: api())
    }

    private func assertConsumed(_ count: Int, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(RenewalProtocol.remaining, 0, file: file, line: line)
        XCTAssertEqual(RenewalProtocol.requests.count, count, file: file, line: line)
        XCTAssertTrue(RenewalProtocol.requests.allSatisfy {
            $0.httpMethod == "GET" && $0.url?.scheme == "https" && $0.url?.host == "app.hark.com"
        }, file: file, line: line)
    }

    func testEveryFollowUpGETUsesCumulativeRenewalsAndLeavesCallerSinkIntact() async throws {
        let first = sessionLine + ", probe=received; Path=/; Secure"
        let second = clearanceLine + ", probe=; Path=/; Max-Age=0"
        RenewalProtocol.configure([
            .init(path: "/api/auth/get-session", cookie: "session_token=old", text: identity, setCookie: first),
            .init(path: "/api/billing/summary", cookie: "probe=received; session_token=new", text: billing, setCookie: second),
            .init(path: "/api/profile", cookie: "cf_clearance=clear; session_token=new",
                  text: "{\"email\":\"owner@example.invalid\"}"),
        ])
        let sink = HarkAPI.CookieSink()
        guard case .ok(let result) = await status(raw, sink: sink) else { return XCTFail("Renewed identity must succeed") }
        XCTAssertEqual(result.subject, "renewal-owner")
        XCTAssertEqual(result.email, "owner@example.invalid")
        XCTAssertEqual(result.quotaDetail?.planUsedPercent, 40)
        XCTAssertEqual(sink.drain(), [sessionLine, "probe=received; Path=/; Secure",
                                     clearanceLine, "probe=; Path=/; Max-Age=0"])
        XCTAssertTrue(sink.drain().isEmpty)
        assertConsumed(3)
    }

    func testNoSinkStillRenewsLocallyAndIgnoresForeignOrInvalidCookies() async {
        let ignored = "foreign=bad; Domain=example.invalid; Path=/, path=bad; Path=/other"
        RenewalProtocol.configure([
            .init(path: "/api/auth/get-session", cookie: "session_token=old", text: identity,
                  setCookie: sessionLine + ", " + ignored),
            .init(path: "/api/billing/summary", cookie: "session_token=new", text: billing),
            .init(path: "/api/profile", cookie: "session_token=new", text: "{\"email\":\"owner@example.invalid\"}"),
        ])
        guard case .ok(let result) = await status(raw) else { return XCTFail("No persistence sink is required for local renewal") }
        XCTAssertEqual(result.email, "owner@example.invalid")
        assertConsumed(3)
    }

    func testExplicitDeletionStopsBeforeAnotherAuthenticatedGET() async {
        let deletion = "session_token=; Path=/; Max-Age=0"
        for deleteAtSession in [true, false] {
            var steps: [RenewalProtocol.Step] = [
                .init(path: "/api/auth/get-session", cookie: "session_token=old", text: identity,
                      setCookie: deleteAtSession ? deletion : sessionLine),
            ]
            if !deleteAtSession {
                steps.append(.init(path: "/api/billing/summary", cookie: "session_token=new",
                                   text: billing, setCookie: deletion))
            }
            RenewalProtocol.configure(steps)
            let sink = HarkAPI.CookieSink()
            guard case .needsAuth = await status(raw, sink: sink) else { XCTFail("Explicit deletion requires login"); continue }
            XCTAssertEqual(sink.drain().last, deletion)
            assertConsumed(deleteAtSession ? 1 : 2)
        }
    }

    func testRenewalDoesNotReplayHTTPRejectionsOrConvertTransientBillingErrors() async {
        for code in [401, 403, 429, 503] {
            RenewalProtocol.configure([
                .init(path: "/api/auth/get-session", cookie: "session_token=old", text: identified, setCookie: sessionLine),
                .init(path: "/api/billing/summary", cookie: "session_token=new", status: code),
            ])
            let sink = HarkAPI.CookieSink()
            let result = await status(raw, sink: sink)
            if code == 401 || code == 403 {
                guard case .needsAuth = result else { XCTFail("HTTP rejection must still require login"); continue }
            } else {
                guard case .ok(let account) = result else { XCTFail("Existing optional billing policy must remain"); continue }
                XCTAssertNil(account.quotaDetail)
                XCTAssertEqual(account.subject, "renewal-owner")
            }
            XCTAssertEqual(sink.drain(), [sessionLine])
            assertConsumed(2)
        }
    }

    private final class Vault {
        var packets: [String: String] = [:]
        var saves = 0
        var cookieWrites: [String] = []
    }

    private func dependencies(_ vault: Vault) -> AuthService.LoginDependencies {
        let client = api()
        var result = AuthService.LoginDependencies()
        result.status = { await AccountStatusService.fetchAccountStatus(rawCookies: $0, sink: $1, api: client) }
        result.loadPacket = { vault.packets[$0] }
        result.storePacket = { vault.saves += 1; vault.packets[$0] = $1 }
        result.removePacket = { vault.packets[$0] = nil }
        result.writeCookies = { vault.cookieWrites.append($0) }
        return result
    }

    func testReauthenticationPersistsBothRenewalsAndReopenedSessionUsesThem() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AccountStore(directory: directory)
        let account = Account(id: UUID().uuidString.lowercased(), alias: "Keep alias", email: "old@example.invalid",
                              subject: "id:renewal-owner", expired: true, quota: nil,
                              messages: [.assistant(content: "Keep history")], threadUrl: "https://app.hark.com/chat/kept", approval: nil)
        let other = Account(id: UUID().uuidString.lowercased(), alias: "Other", email: "", subject: "id:other",
                            expired: false, quota: nil, messages: [], threadUrl: nil, approval: nil)
        try store.insert(account)
        try store.insert(other)
        let vault = Vault()
        vault.packets = [account.id: "old-packet", other.id: "other-packet"]
        RenewalProtocol.configure([
            .init(path: "/api/auth/get-session", cookie: "session_token=old", text: identity, setCookie: sessionLine),
            .init(path: "/api/billing/summary", cookie: "session_token=new", text: billing, setCookie: clearanceLine),
            .init(path: "/api/profile", cookie: "cf_clearance=clear; session_token=new",
                  text: "{\"email\":\"owner@example.invalid\"}"),
        ])
        let result = try await AuthService.finishLogin(store: store, raw: raw, existingId: account.id,
                                                        dependencies: dependencies(vault))
        assertConsumed(3)
        XCTAssertFalse(result.expired)
        XCTAssertEqual(result.alias, account.alias)
        XCTAssertEqual(result.messages, account.messages)
        XCTAssertEqual(result.threadUrl, account.threadUrl)
        XCTAssertEqual(result.quota?.planUsedPercent, 40)
        XCTAssertEqual(vault.saves, 1)
        XCTAssertEqual(vault.cookieWrites.count, 1)
        let reopened = AccountStore(directory: directory)
        XCTAssertEqual(reopened.account(id: other.id), other)
        XCTAssertEqual(vault.packets[other.id], "other-packet")
        let saved = try AuthService.loadSession(store: reopened, account: result, loadPacket: { vault.packets[$0] })
        XCTAssertEqual(saved.header, "cf_clearance=clear; session_token=new")
        XCTAssertEqual(vault.cookieWrites.first, saved.rawCookies)
        RenewalProtocol.configure([
            .init(path: "/api/auth/get-session", cookie: saved.header, text: identified),
            .init(path: "/api/billing/summary", cookie: saved.header, text: billing),
        ])
        guard case .ok = await status(saved.rawCookies) else { return XCTFail("Reopened session must reuse both renewals") }
        assertConsumed(2)
    }

    func testRotatedButUnverifiedLoginNeverReplacesSavedAccountOrCredentials() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AccountStore(directory: directory)
        let account = Account(id: UUID().uuidString.lowercased(), alias: "Keep", email: "old@example.invalid",
                              subject: "id:renewal-owner", expired: true, quota: nil,
                              messages: [.assistant(content: "Keep history")], threadUrl: nil, approval: nil)
        try store.insert(account)
        let original = try Data(contentsOf: directory.appendingPathComponent("hark-v1.json"))
        let vault = Vault()
        vault.packets[account.id] = "keep-packet"
        for body in ["{", "null", identified.replacingOccurrences(of: "renewal-owner", with: "another-owner")] {
            var steps: [RenewalProtocol.Step] = [
                .init(path: "/api/auth/get-session", cookie: "session_token=old", text: body, setCookie: sessionLine),
            ]
            if body.contains("another-owner") {
                steps.append(.init(path: "/api/billing/summary", cookie: "session_token=new", text: billing))
            }
            RenewalProtocol.configure(steps)
            do {
                _ = try await AuthService.finishLogin(store: store, raw: raw, existingId: account.id,
                                                       dependencies: dependencies(vault))
                XCTFail("Renewal cannot establish an unverified or different identity")
            } catch { XCTAssertFalse(HarkAPI.describe(error).contains("StoreError")) }
            assertConsumed(steps.count)
            XCTAssertEqual(store.account(id: account.id), account)
            XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("hark-v1.json")), original)
            XCTAssertEqual(vault.packets[account.id], "keep-packet")
            XCTAssertEqual(vault.saves, 0)
            XCTAssertTrue(vault.cookieWrites.isEmpty)
        }
    }

    func testConcurrentAccountsKeepSeparateRenewalBaselines() async {
        let otherRaw = raw.replacingOccurrences(of: "\"old\"", with: "\"other-old\"")
        RenewalProtocol.configure([
            .init(path: "/api/auth/get-session", cookie: "session_token=old", text: identified, setCookie: sessionLine),
            .init(path: "/api/billing/summary", cookie: "session_token=new", text: billing),
            .init(path: "/api/auth/get-session", cookie: "session_token=other-old",
                  text: identified.replacingOccurrences(of: "renewal-owner", with: "other-owner"),
                  setCookie: "session_token=other-new; Path=/; Secure; HttpOnly"),
            .init(path: "/api/billing/summary", cookie: "session_token=other-new", text: billing),
        ])
        let firstSink = HarkAPI.CookieSink(), otherSink = HarkAPI.CookieSink()
        async let first = status(raw, sink: firstSink)
        async let other = status(otherRaw, sink: otherSink)
        guard case .ok(let firstAccount) = await first, case .ok(let otherAccount) = await other else {
            return XCTFail("Both isolated sessions must succeed")
        }
        XCTAssertEqual(firstAccount.subject, "renewal-owner")
        XCTAssertEqual(otherAccount.subject, "other-owner")
        XCTAssertEqual(firstSink.drain(), [sessionLine])
        XCTAssertEqual(otherSink.drain(), ["session_token=other-new; Path=/; Secure; HttpOnly"])
        assertConsumed(4)
    }
}

private final class RenewalProtocol: URLProtocol {
    struct Step {
        var path: String
        var cookie: String
        var status: Int = 200
        var text: String = "{}"
        var setCookie: String? = nil
    }
    private static let lock = NSLock()
    private static var steps: [Step] = []
    private static var captured: [URLRequest] = []
    static func configure(_ values: [Step]) {
        lock.lock(); defer { lock.unlock() }
        steps = values; captured = []
    }
    static var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return captured }
    static var remaining: Int { lock.lock(); defer { lock.unlock() }; return steps.count }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock()
        Self.captured.append(request)
        let index = Self.steps.firstIndex { $0.path == request.url?.path
            && $0.cookie == request.value(forHTTPHeaderField: "Cookie") }
        let step = index.map { Self.steps.remove(at: $0) }
        Self.lock.unlock()
        guard let step, let url = request.url, url.scheme == "https", url.host == "app.hark.com",
              request.httpMethod == "GET" else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        var headers = ["Content-Type": "application/json"]
        if let value = step.setCookie { headers["Set-Cookie"] = value }
        let response = HTTPURLResponse(url: url, statusCode: step.status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(step.text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
