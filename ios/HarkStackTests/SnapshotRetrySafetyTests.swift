import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import HarkStack

/// Drives the production snapshot parser and ChatService retry with intercepted
/// HTTP. No live account, cookies, service or keychain are involved.
final class SnapshotRetrySafetyTests: XCTestCase {
    private func retry(body: String, expectedSends: Int, confirmed: Bool = false,
                       file: StaticString = #filePath, line: UInt = #line) async throws {
        let scenario = UUID().uuidString.lowercased()
        RetrySnapshotProtocol.install(body, scenario: scenario)
        let api = makeAPI()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AccountStore(directory: directory)
        let key = UUID().uuidString.lowercased()
        let message = ChatMessage.pendingUser(clientId: key, content: "Uncertain original",
                                              retryText: "Uncertain original")
        let account = Account(id: UUID().uuidString.lowercased(), alias: "Retry", email: "",
                              subject: "id:snapshot-retry", expired: false, quota: nil,
                              messages: [message], threadUrl: "https://app.hark.com/chat/\(scenario)",
                              approval: nil)
        try store.insert(account)
        let fileURL = directory.appendingPathComponent("hark-v1.json")
        let before = try Data(contentsOf: fileURL)
        let service = ChatService(store: store,
                                  dependencies: dependencies(api: api, account: account,
                                                             expectedKey: key, expectedSends: expectedSends))

        var failure: HarkError?
        do { _ = try await service.retry(accountId: account.id, clientId: key) }
        catch let error as HarkError { failure = error }
        catch { XCTFail("Unexpected error: \(error)", file: file, line: line) }

        XCTAssertEqual(RetrySnapshotProtocol.requestCount(scenario: scenario), 1, file: file, line: line)
        XCTAssertFalse(service.anyBusy, file: file, line: line)
        if expectedSends == 0 && !confirmed {
            XCTAssertEqual(failure?.message,
                           "尚未取得可核对的完整对话记录，请稍后同步再试。本次没有重新发送。",
                           file: file, line: line)
            XCTAssertEqual(store.account(id: account.id), account, file: file, line: line)
            XCTAssertEqual(try Data(contentsOf: fileURL), before, file: file, line: line)
        } else {
            XCTAssertNil(failure, file: file, line: line)
            let saved = try XCTUnwrap(AccountStore(directory: directory).account(id: account.id),
                                      file: file, line: line)
            XCTAssertEqual(saved.messages.first?.state, .synced, file: file, line: line)
            XCTAssertEqual(saved.messages.count, confirmed ? 1 : 2, file: file, line: line)
            if confirmed {
                XCTAssertEqual(saved.messages.first?.serverId, "server-user")
            }
        }
    }

    private func makeAPI() -> HarkAPI {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RetrySnapshotProtocol.self]
        return HarkAPI(timeout: 5, configuration: configuration)
    }

    private func dependencies(api: HarkAPI, account: Account, expectedKey: String,
                              expectedSends: Int) -> ChatService.Dependencies {
        var dependencies = ChatService.Dependencies()
        dependencies.loadSession = { _, current in
            AuthService.Session(header: "synthetic-only", subject: current.subject, rawCookies: "[]")
        }
        dependencies.persistCookies = { _, _, _, _ in }
        dependencies.snapshot = { cookie, thread, known, sink in
            await ChatProtocol.fetchChatSnapshot(api: api, cookieHeader: cookie,
                                                 boundThreadUrl: thread, timezone: nil,
                                                 knownServerIds: known, sink: sink)
        }
        var sends = 0
        dependencies.send = { _, text, files, _, key, _, _ in
            sends += 1
            XCTAssertEqual(sends, expectedSends)
            XCTAssertEqual(key, expectedKey)
            XCTAssertEqual(text, "Uncertain original")
            XCTAssertTrue(files.isEmpty)
            return .ok(ProtocolReply(text: "Recovered", media: [], threadUrl: account.threadUrl,
                                     serverId: "synthetic-reply", userServerId: "synthetic-user",
                                     notice: nil))
        }
        return dependencies
    }

    func testNoUpdateAndMalformedResponsesCannotAuthorizeUncertainResend() async throws {
        let bodies = [
            "{}",
            "{\"frames\":null}",
            "{\"frames\":{}}",
            "{\"frames\":[]}",
            "{\"frames\":[{\"type\":\"heartbeat\"}]}",
            "{\"frames\":[{\"type\":\"patches\",\"data\":[]}]}",
            "{\"frames\":[\"not-json\"]}",
            "{\"frames\":[{\"type\":\"snapshot\",\"data\":{\"messages\":null}}]}",
            "{\"frames\":[{\"type\":\"snapshot\",\"data\":{\"messages\":[7]}}]}",
            "{\"frames\":[{\"type\":\"snapshot\",\"data\":{\"messages\":[{\"role\":\"user\",\"content\":\"Uncertain original\"}]}}]}",
            "{\"frames\":[{\"type\":\"snapshot\",\"data\":{\"messages\":[{\"id\":\"u\",\"role\":\"user\",\"attachments\":{}}]}}]}",
            "{\"frames\":[{\"type\":\"snapshot\",\"data\":{\"messages\":[{\"id\":\"u\",\"role\":\"user\",\"content\":\"\",\"attachments\":[{\"name\":\"photo.png\"}]}]}}]}",
            "{\"frames\":[{\"type\":\"snapshot\",\"data\":{\"messages\":[]}},7]}",
            "{\"frames\":[{\"type\":\"snapshot\",\"data\":{\"messages\":[]}},\"not-json\"]}"
        ]
        for body in bodies { try await retry(body: body, expectedSends: 0) }
    }

    func testUsableEmptyHistoryCanRetryWithOriginalIdempotencyKey() async throws {
        let bodies = [
            "{\"frames\":[{\"type\":\"snapshot\",\"data\":{\"messages\":[]}}]}",
            "{\"frames\":[{\"type\":\"snapshot\",\"data\":{\"messages\":{}}}]}",
            "{\"frames\":[{\"type\":\"snapshot\",\"messages\":[]}]}",
            "{\"frames\":[\"{\\\"type\\\":\\\"snapshot\\\",\\\"data\\\":{\\\"messages\\\":[]}}\"]}"
        ]
        for body in bodies { try await retry(body: body, expectedSends: 1) }
    }

    func testPositiveUserEvidenceConfirmsWithoutCompleteHistoryOrResend() async throws {
        try await retry(body: "{\"frames\":[{\"type\":\"patches\",\"data\":[{\"op\":\"message_add\",\"id\":\"server-user\",\"value\":{\"role\":\"user\",\"content\":\"Uncertain original\"}}]}]}",
                        expectedSends: 0, confirmed: true)
    }

    func testOrdinarySyncKeepsNoUpdateResponsesAsNoOps() async throws {
        for body in ["{}", "{\"frames\":[]}", "{\"frames\":[{\"type\":\"heartbeat\"}]}",
                     "{\"frames\":[{\"type\":\"patches\",\"data\":[]}]}"] {
            let scenario = UUID().uuidString.lowercased()
            RetrySnapshotProtocol.install(body, scenario: scenario)
            let api = makeAPI()
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AccountStore(directory: directory)
            let message = ChatMessage.pendingUser(clientId: "stable-local-key", content: "Uncertain original",
                                                  retryText: "Uncertain original")
            let account = Account(id: UUID().uuidString.lowercased(), alias: "Sync", email: "",
                                  subject: "id:snapshot-sync", expired: false, quota: nil,
                                  messages: [message], threadUrl: "https://app.hark.com/chat/\(scenario)",
                                  approval: nil)
            try store.insert(account)
            var dependencies = dependencies(api: api, account: account, expectedKey: "unused",
                                             expectedSends: 0)
            dependencies.send = { _, _, _, _, _, _, _ in XCTFail("Ordinary sync cannot send"); return .failed("send") }
            let service = ChatService(store: store, dependencies: dependencies)
            try await service.sync(accountId: account.id)
            XCTAssertEqual(store.account(id: account.id), account)
            XCTAssertEqual(AccountStore(directory: directory).account(id: account.id), account)
            XCTAssertFalse(service.anyBusy)
        }
    }
}

private final class RetrySnapshotProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var scenarios: [String: (body: Data, requests: Int)] = [:]

    static func requestCount(scenario: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return scenarios[scenario]?.requests ?? 0
    }

    static func install(_ value: String, scenario: String) {
        lock.lock(); defer { lock.unlock() }
        scenarios[scenario] = (Data(value.utf8), 0)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url.host == "app.hark.com", url.path == "/api/sync/poll",
              let scenario = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "conversationId" })?.value else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        Self.lock.lock()
        guard var state = Self.scenarios[scenario] else {
            Self.lock.unlock()
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
            return
        }
        let responseBody = state.body
        state.requests += 1
        Self.scenarios[scenario] = state
        Self.lock.unlock()

        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: responseBody)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
