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

    private func blockWrites(_ dir: URL) throws -> URL {
        let blocked = dir.appendingPathComponent("hark-v1.tmp")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: blocked.appendingPathComponent("marker"))
        return blocked
    }

    func testReadMarkerReportsWriteFailuresAndRetriesAgainstCurrentMetadata() throws {
        let (dir, store, account) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("hark-v1.json")
        let unread = try store.update(id: account.id) { $0.unreadCount = 1 }
        var state = ChatReadState()
        state.displayed = unread
        var expected = try store.update(id: account.id) { $0.pinned = true }
        let before = try Data(contentsOf: file)
        let blocked = try blockWrites(dir)
        var errors: [String] = []
        for visible in [true, false] {
            state.setVisible(visible, in: store) { errors.append($0) }
            XCTAssertEqual(try Data(contentsOf: file), before)
            XCTAssertEqual(store.account(id: account.id), expected)
            XCTAssertEqual(state.displayed, unread)
        }
        XCTAssertEqual(errors, Array(repeating: "未能标记为已读：保存失败，请检查剩余空间后重试", count: 2))
        try FileManager.default.removeItem(at: blocked)
        state.setVisible(true, in: store) { XCTFail($0) }
        expected.unreadCount = 0
        XCTAssertEqual(store.account(id: account.id), expected)
        XCTAssertEqual(AccountStore(directory: dir).account(id: account.id), expected)
    }

    func testReadMarkerSkipsCancelledAppearanceMissingAndAlreadyReadSnapshots() throws {
        let (dir, store, account) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        var state = ChatReadState()
        state.displayed = try store.update(id: account.id) { $0.unreadCount = 1 }
        state.setVisible(false, in: store) { XCTFail($0) }
        XCTAssertEqual(store.account(id: account.id)?.unreadCount, 1)
        state.setVisible(true, in: store) { XCTFail($0) }
        _ = try blockWrites(dir)
        state.setVisible(false, in: store) { XCTFail($0) }
        state.displayed = account
        state.setVisible(true, in: store) { XCTFail($0) }
        state.displayed = nil // archive
        state.setVisible(false, in: store) { XCTFail($0) }
        XCTAssertEqual(AccountStore(directory: dir).account(id: account.id), account)
    }

    func testReadMarkerDoesNotClearReplacedMessagesOrReviveRetiredAccount() throws {
        let (dir, store, account) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        var state = ChatReadState()
        state.displayed = try store.update(id: account.id) { $0.unreadCount = 1 }
        let replacement = try store.update(id: account.id) {
            $0.messages = [.assistant(content: "new", serverId: "new")]
        }
        state.setVisible(true, in: store) { XCTFail($0) }
        XCTAssertEqual(AccountStore(directory: dir).account(id: account.id), replacement)
        state.displayed = replacement
        try store.retire(id: account.id)
        var errors: [String] = []
        state.setVisible(false, in: store) { errors.append($0) }
        XCTAssertEqual(errors, ["未能标记为已读：账号已经移除"])
        let reopened = AccountStore(directory: dir)
        XCTAssertNil(reopened.account(id: account.id))
        XCTAssertEqual(reopened.pendingDeletions, [account.id])
    }

    func testReadMarkerDuringSyncDoesNotEraseLaterAppend() async throws {
        let (dir, store, account) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        var state = ChatReadState()
        state.displayed = try store.update(id: account.id) { $0.unreadCount = 1 }
        var deps = fakeDependencies()
        deps.snapshot = { _, _, _, _ in
            // Same account is busy, but the merge hasn't acquired the store lock yet.
            state.setVisible(true, in: store) { XCTFail($0) }
            XCTAssertEqual(store.account(id: account.id)?.unreadCount, 0)
            let next = ServerChatMessage(serverId: "next", role: "assistant", content: "new", media: [])
            return .ok(ServerSnapshot(messages: [next], threadUrl: nil, notice: nil))
        }
        let service = ChatService(store: store, dependencies: deps)
        try await service.sync(accountId: account.id)
        state.setVisible(false, in: store) { XCTFail($0) }
        let saved = AccountStore(directory: dir).account(id: account.id)
        XCTAssertEqual(saved?.messages.last?.serverId, "next")
        XCTAssertEqual(saved?.unreadCount, 1)
        XCTAssertFalse(service.anyBusy)
    }

    func testReadMarkerAfterSyncSkipsStaleSnapshotUntilNewRowsDisplayed() async throws {
        let (dir, store, account) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        var state = ChatReadState()
        state.displayed = try store.update(id: account.id) { $0.unreadCount = 1 }
        var deps = fakeDependencies()
        deps.snapshot = { _, _, _, _ in
            let next = ServerChatMessage(serverId: "next", role: "assistant", content: "new", media: [])
            return .ok(ServerSnapshot(messages: [next], threadUrl: nil, notice: nil))
        }
        let service = ChatService(store: store, dependencies: deps)
        try await service.sync(accountId: account.id)
        // Merge committed, but the table still has the earlier snapshot.
        let blocked = try blockWrites(dir)
        state.setVisible(true, in: store) { XCTFail($0) }
        XCTAssertEqual(AccountStore(directory: dir).account(id: account.id)?.unreadCount, 2)
        try FileManager.default.removeItem(at: blocked)
        state.displayed = store.account(id: account.id)
        state.setVisible(false, in: store) { XCTFail($0) }
        let saved = AccountStore(directory: dir).account(id: account.id)
        XCTAssertEqual(saved?.unreadCount, 0)
        XCTAssertEqual(saved?.messages.last?.serverId, "next")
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
