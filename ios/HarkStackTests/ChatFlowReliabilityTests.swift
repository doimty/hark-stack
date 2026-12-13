import XCTest
@testable import HarkStack

/// Uses only temporary storage and explicit transport/session substitutes.
/// No Keychain, CookieSync, Hark account or live network is involved.
final class ChatFlowReliabilityTests: XCTestCase {
    private func fixture(state: MessageState = .unknown) throws -> (URL, AccountStore, Account) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AccountStore(directory: dir)
        var message = ChatMessage.pendingUser(clientId: "stable-key", content: "hello", retryText: "hello")
        message.state = state
        let account = Account(id: UUID().uuidString.lowercased(), alias: "Test", email: "", subject: "fixture",
                              expired: false, quota: nil, messages: [message],
                              threadUrl: "https://app.hark.com/chat/original", approval: nil)
        try store.insert(account)
        return (dir, store, account)
    }

    private func fakeDependencies() -> ChatService.Dependencies {
        var deps = ChatService.Dependencies()
        deps.loadSession = { _, account in
            AuthService.Session(header: "test-only", subject: account.subject, rawCookies: "[]")
        }
        deps.persistCookies = { _, _, _, _ in }
        deps.snapshot = { _, _, _, _ in
            XCTFail("unexpected snapshot")
            return .unavailable("test substitute")
        }
        deps.send = { _, _, _, _, _, _, _ in
            XCTFail("unexpected send")
            return .unavailable("test substitute")
        }
        return deps
    }

    func testStoppedUnknownPreflightNeverInvokesSend() async throws {
        let outcomes: [ProtocolOutcome<ServerSnapshot>] = [
            .unavailable("offline"),
            .ok(ServerSnapshot(messages: [], threadUrl: nil, notice: nil)),
        ]
        for outcome in outcomes {
            let (dir, store, account) = try fixture()
            defer { try? FileManager.default.removeItem(at: dir) }
            let file = dir.appendingPathComponent("hark-v1.json")
            let before = try Data(contentsOf: file)
            var deps = fakeDependencies()
            var sends = 0
            deps.snapshot = { _, _, _, _ in
                // Emulate a response arriving after cancellation of this worker.
                withUnsafeCurrentTask { $0?.cancel() }
                return outcome
            }
            deps.send = { _, _, _, _, _, _, _ in
                sends += 1
                return .failed("must not be called")
            }
            let service = ChatService(store: store, dependencies: deps)
            do {
                _ = try await service.retry(accountId: account.id, clientId: "stable-key")
                XCTFail("expected stopped error")
            } catch let error as HarkError {
                XCTAssertTrue(error.message.hasPrefix("已停止等待"))
            }
            XCTAssertEqual(sends, 0)
            XCTAssertEqual(store.account(id: account.id), account)
            XCTAssertEqual(try Data(contentsOf: file), before)
            XCTAssertFalse(service.anyBusy)
        }
    }

    func testUnknownSnapshotConfirmsDeliveryWithoutResend() async throws {
        let (dir, store, account) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        var deps = fakeDependencies()
        deps.snapshot = { _, _, _, _ in
            .ok(ServerSnapshot(messages: [
                ServerChatMessage(serverId: "user-server-id", role: "user", content: "hello", media: []),
                ServerChatMessage(serverId: "reply-server-id", role: "assistant", content: "reply", media: []),
            ], threadUrl: account.threadUrl, notice: "confirmed"))
        }
        let service = ChatService(store: store, dependencies: deps)
        let notice = try await service.retry(accountId: account.id, clientId: "stable-key")
        XCTAssertEqual(notice, "confirmed")
        let messages = try XCTUnwrap(store.account(id: account.id)?.messages)
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages.first?.state, .synced)
        XCTAssertEqual(messages.first?.serverId, "user-server-id")
        XCTAssertEqual(messages.last?.serverId, "reply-server-id")
        XCTAssertFalse(service.anyBusy)
        do {
            _ = try await service.retry(accountId: account.id, clientId: "stable-key")
            XCTFail("synced message must not be retried")
        } catch is AccountStore.StoreError {}
        XCTAssertEqual(store.account(id: account.id)?.messages, messages)
        XCTAssertFalse(service.anyBusy)
    }

    func testRetryRevalidatesLatestMessageBeforePendingWrite() async throws {
        for remove in [false, true] {
            let (dir, store, account) = try fixture(state: .failed)
            defer { try? FileManager.default.removeItem(at: dir) }
            var deps = fakeDependencies()
            deps.loadSession = { store, current in
                // A controlled interleaving after the initial eligibility read.
                try store.update(id: current.id) { latest in
                    if remove { latest.messages.removeAll() }
                    else { latest.messages[0].state = .synced }
                }
                return AuthService.Session(header: "test-only", subject: current.subject, rawCookies: "[]")
            }
            let service = ChatService(store: store, dependencies: deps)
            do {
                _ = try await service.retry(accountId: account.id, clientId: "stable-key")
                XCTFail("outdated message must not be sent")
            } catch is AccountStore.StoreError {}
            let current = try XCTUnwrap(store.account(id: account.id))
            if remove { XCTAssertTrue(current.messages.isEmpty) }
            else { XCTAssertEqual(current.messages.first?.state, .synced) }
            XCTAssertFalse(service.anyBusy)
        }
    }

    func testRetryKeepsIdempotencyKeyAndFreshThread() async throws {
        let (dir, store, account) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let freshURL = "https://app.hark.com/chat/fresh"
        var deps = fakeDependencies()
        var sends = 0
        deps.snapshot = { _, _, _, _ in
            .ok(ServerSnapshot(messages: [], threadUrl: freshURL, notice: nil))
        }
        deps.send = { _, text, files, threadURL, key, _, _ in
            sends += 1
            XCTAssertEqual(text, "hello")
            XCTAssertTrue(files.isEmpty)
            XCTAssertEqual(threadURL, freshURL)
            XCTAssertEqual(key, "stable-key")
            return .ok(ProtocolReply(text: "reply", media: [], threadUrl: freshURL,
                                     serverId: "reply-id", userServerId: "user-id", notice: nil))
        }
        let service = ChatService(store: store, dependencies: deps)
        _ = try await service.retry(accountId: account.id, clientId: "stable-key")
        XCTAssertEqual(sends, 1)
        let current = try XCTUnwrap(store.account(id: account.id))
        XCTAssertEqual(current.messages.count, 2)
        XCTAssertEqual(current.messages.first?.state, .synced)
        XCTAssertEqual(current.messages.first?.clientId, "stable-key")
        XCTAssertEqual(current.threadUrl, freshURL)
        XCTAssertFalse(service.anyBusy)
    }

    func testSendStoppedAfterPendingNeverInvokesTransport() async throws {
        let (dir, store, account) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let service = ChatService(store: store, dependencies: fakeDependencies())
        _ = try store.update(id: account.id) { $0.messages = [] }
        do {
            _ = try await service.send(accountId: account.id, text: "new", files: []) { _ in
                service.cancel(accountId: account.id)
            }
            XCTFail("expected stopped error")
        } catch let error as HarkError {
            XCTAssertTrue(error.message.hasPrefix("已停止等待"))
        }
        let messages = try XCTUnwrap(store.account(id: account.id)?.messages)
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages.first?.content, "new")
        XCTAssertEqual(messages.first?.state, .unknown)
        XCTAssertFalse(service.anyBusy)
    }

    func testBusyRetryChecksSlotBeforeReadingMessage() async throws {
        let (dir, store, account) = try fixture(state: .synced)
        defer { try? FileManager.default.removeItem(at: dir) }
        let service = ChatService(store: store, dependencies: fakeDependencies())
        let entered = expectation(description: "refresh holds slot")
        let refresh = Task {
            try await service.run(accountId: account.id, action: .refresh) {
                entered.fulfill()
                try await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
        defer { refresh.cancel() }
        await fulfillment(of: [entered], timeout: 2)
        do {
            _ = try await service.retry(accountId: account.id, clientId: "stable-key")
            XCTFail("must reject busy before inspecting message eligibility")
        } catch let error as HarkError {
            XCTAssertEqual(error.message, "请等待当前操作完成")
        }
        service.cancel(accountId: account.id)
        do {
            try await refresh.value
            XCTFail("refresh did not stop")
        } catch is CancellationError {}
        do {
            _ = try await service.retry(accountId: account.id, clientId: "stable-key")
            XCTFail("after release, synced message must be rejected")
        } catch is AccountStore.StoreError {}
        XCTAssertEqual(store.account(id: account.id)?.messages.first?.state, .synced)
        XCTAssertFalse(service.anyBusy)
    }

    func testCancelledHTTPRequestRejectsBeforeBuildingBody() async throws {
        let worker = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await HarkAPI(timeout: 1).request(
                method: "POST", url: URL(string: "https://example.invalid/no-network")!, headers: [:],
                jsonBody: ["invalid-json": Date()])
        }
        do {
            _ = try await worker.value
            XCTFail("expected CancellationError before invalid JSON or network")
        } catch is CancellationError {}
    }
}
