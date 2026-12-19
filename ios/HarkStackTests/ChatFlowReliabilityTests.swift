import XCTest
@testable import HarkStack

/// Uses only temporary storage and explicit transport/session substitutes.
/// No Keychain, CookieSync, Hark account or live network is involved.
final class ChatFlowReliabilityTests: XCTestCase {
    private func fixture(state: MessageState = .unknown, unread: [String] = []) throws -> (URL, AccountStore, Account) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AccountStore(directory: dir)
        var message = ChatMessage.pendingUser(clientId: "stable-key", content: "hello", retryText: "hello")
        message.state = state
        var account = Account(id: UUID().uuidString.lowercased(), alias: "Test", email: "", subject: "fixture",
                              expired: false, quota: nil, messages: [message],
                              threadUrl: "https://app.hark.com/chat/original", approval: nil)
        account.messages += unread.map { .assistant(content: $0, serverId: $0) }
        account.unreadMessageIds = Set(unread)
        account.unreadCount = unread.count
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
        deps.resolveApproval = { _, _, _, _, _, _, _ in
            XCTFail("unexpected approval")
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

    private func approvalRequest() -> ApprovalRequest {
        var request = ApprovalRequest(provider: "hark", approvalId: "request", summary: "Test")
        request.dispatchId = "dispatch"
        request.options = [ApprovalOption(label: "Allow", decision: "allow_once", destructive: false)]
        return request
    }

    func testLegacyUnreadCountMapsToLatestAssistantIDs() throws {
        let (dir, _, account) = try fixture(unread: ["older", "latest"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let encoded = try JSONEncoder().encode(account)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacy.removeValue(forKey: "unreadMessageIds")
        legacy["unreadCount"] = 1
        let decoded = try JSONDecoder().decode(Account.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertEqual(decoded.unreadMessageIds, ["latest"])
    }

    func testReadMarkerReportsWriteFailuresAndRetriesAgainstCurrentMetadata() throws {
        let (dir, store, account) = try fixture(unread: ["old"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("hark-v1.json")
        var state = ChatReadState(displayed: account, isVisible: true)
        var expected = try store.update(id: account.id) { $0.pinned = true }
        let before = try Data(contentsOf: file)
        let blocked = try blockWrites(dir)
        var errors: [String] = []
        state.markDisplayed([1], in: store) { errors.append($0) }
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(store.account(id: account.id), expected)
        XCTAssertEqual(state.displayed, account)
        XCTAssertEqual(errors.count, 1)
        XCTAssertTrue(errors[0].hasPrefix("未能标记为已读：保存失败，请检查剩余空间后重试："))
        try FileManager.default.removeItem(at: blocked)
        state.markDisplayed([1], in: store) { XCTFail($0) }
        expected.unreadCount = 0
        expected.unreadMessageIds = []
        XCTAssertEqual(state.displayed, expected)
        XCTAssertEqual(store.account(id: account.id), expected)
        XCTAssertEqual(AccountStore(directory: dir).account(id: account.id), expected)
    }

    func testReadMarkerSkipsCancelledAppearanceMissingAndAlreadyReadSnapshots() throws {
        let (dir, store, account) = try fixture(unread: ["old"])
        defer { try? FileManager.default.removeItem(at: dir) }
        var state = ChatReadState(displayed: account)
        state.markDisplayed([1], in: store) { XCTFail($0) }
        state.isVisible = true
        state.markDisplayed([], in: store) { XCTFail($0) }
        state.markDisplayed([-1, 0, 2], in: store) { XCTFail($0) }
        XCTAssertEqual(store.account(id: account.id), account)
        state.markDisplayed([1], in: store) { XCTFail($0) }
        _ = try blockWrites(dir)
        state.markDisplayed([1], in: store) { XCTFail($0) }
        state.displayed = nil // archive
        state.markDisplayed([1], in: store) { XCTFail($0) }
        XCTAssertEqual(AccountStore(directory: dir).account(id: account.id)?.unreadCount, 0)
    }

    func testReadMarkerDoesNotClearReplacedMessagesOrReviveRetiredAccount() throws {
        let (dir, store, account) = try fixture(unread: ["old"])
        defer { try? FileManager.default.removeItem(at: dir) }
        var state = ChatReadState(displayed: account, isVisible: true)
        let replacement = try store.update(id: account.id) {
            $0.messages = [.assistant(content: "new", serverId: "new")]
            $0.unreadMessageIds = ["new"]
        }
        state.markDisplayed([1], in: store) { XCTFail($0) }
        XCTAssertEqual(AccountStore(directory: dir).account(id: account.id), replacement)
        state.displayed = replacement
        try store.retire(id: account.id)
        var errors: [String] = []
        state.markDisplayed([0], in: store) { errors.append($0) }
        XCTAssertEqual(errors, ["未能标记为已读：账号已经移除"])
        let reopened = AccountStore(directory: dir)
        XCTAssertNil(reopened.account(id: account.id))
        XCTAssertEqual(reopened.pendingDeletions, [account.id])
    }

    func testReadMarkerDuringSyncDoesNotEraseLaterAppend() async throws {
        let (dir, store, account) = try fixture(unread: ["old"])
        defer { try? FileManager.default.removeItem(at: dir) }
        var state = ChatReadState(displayed: account, isVisible: true)
        var deps = fakeDependencies()
        deps.snapshot = { _, _, _, _ in
            // Same account is busy, but the merge hasn't acquired the store lock yet.
            state.markDisplayed([1], in: store) { XCTFail($0) }
            XCTAssertEqual(store.account(id: account.id)?.unreadCount, 0)
            let next = ServerChatMessage(serverId: "next", role: "assistant", content: "new", media: [])
            return .ok(ServerSnapshot(messages: [next], threadUrl: nil, notice: nil))
        }
        let service = ChatService(store: store, dependencies: deps)
        try await service.sync(accountId: account.id)
        state.isVisible = false
        state.displayed = store.account(id: account.id)
        state.markDisplayed([2], in: store) { XCTFail($0) }
        let saved = AccountStore(directory: dir).account(id: account.id)
        XCTAssertEqual(saved?.messages.last?.serverId, "next")
        XCTAssertEqual(saved?.unreadCount, 1)
        XCTAssertEqual(saved?.unreadMessageIds, ["next"])
        XCTAssertFalse(service.anyBusy)
    }

    func testReadMarkerAfterSyncSkipsStaleSnapshotUntilNewRowsDisplayed() async throws {
        let (dir, store, account) = try fixture(unread: ["old"])
        defer { try? FileManager.default.removeItem(at: dir) }
        var state = ChatReadState(displayed: account, isVisible: true)
        var deps = fakeDependencies()
        deps.snapshot = { _, _, _, _ in
            let next = ServerChatMessage(serverId: "next", role: "assistant", content: "new", media: [])
            return .ok(ServerSnapshot(messages: [next], threadUrl: nil, notice: nil))
        }
        let service = ChatService(store: store, dependencies: deps)
        try await service.sync(accountId: account.id)
        // Merge committed, but the table still has the earlier snapshot.
        let blocked = try blockWrites(dir)
        state.markDisplayed([1], in: store) { XCTFail($0) }
        XCTAssertEqual(AccountStore(directory: dir).account(id: account.id)?.unreadCount, 2)
        try FileManager.default.removeItem(at: blocked)
        state.displayed = store.account(id: account.id)
        state.markDisplayed([2], in: store) { XCTFail($0) }
        state.markDisplayed([2], in: store) { XCTFail($0) }
        let partial = AccountStore(directory: dir).account(id: account.id)
        XCTAssertEqual(partial?.unreadMessageIds, ["old"])
        XCTAssertEqual(partial?.unreadCount, 1)
        state.markDisplayed([1], in: store) { XCTFail($0) }
        let saved = AccountStore(directory: dir).account(id: account.id)
        XCTAssertEqual(saved?.unreadCount, 0)
        XCTAssertEqual(saved?.unreadMessageIds, [])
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
            .ok(ServerSnapshot(messages: [], threadUrl: freshURL, notice: nil,
                               hasCompleteMessageHistory: true))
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
        XCTAssertEqual(messages.first?.state, .failed)
        XCTAssertEqual(AccountStore(directory: dir).account(id: account.id)?.messages, messages)
        XCTAssertTrue(ChatDraft(text: "", files: []).canRestore(after: messages.first?.state, importing: false))
        XCTAssertFalse(service.anyBusy)
    }

    func testDraftRecoveryProtectsNewTextFilesAndUncertainSends() {
        let file = UploadAttachment(name: "new.txt", mimeType: "text/plain", data: Data([1]))
        let empty = ChatDraft(text: "", files: [])
        XCTAssertFalse(empty.canRestore(after: .unknown, importing: false))
        XCTAssertFalse(empty.canRestore(after: .failed, importing: true))
        XCTAssertFalse(ChatDraft(text: "new", files: []).canRestore(after: .failed, importing: false))
        XCTAssertFalse(ChatDraft(text: "", files: [file]).canRestore(after: .failed, importing: false))
    }

    func testCancellationAfterReplyKeepsConfirmedSend() async throws {
        let (dir, store, account) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        var deps = fakeDependencies()
        deps.send = { _, _, _, _, _, _, _ in
            .ok(ProtocolReply(text: "reply", media: [], threadUrl: nil, serverId: "reply-id",
                              userServerId: "user-id", notice: "done"))
        }
        deps.persistCookies = { _, _, _, _ in withUnsafeCurrentTask { $0?.cancel() } }
        let service = ChatService(store: store, dependencies: deps)
        let notice = try await service.send(accountId: account.id, text: "new", files: []) { _ in }
        XCTAssertEqual(notice, "done")
        let saved = try XCTUnwrap(AccountStore(directory: dir).account(id: account.id))
        XCTAssertEqual(saved.messages.dropFirst().compactMap(\.serverId), ["user-id", "reply-id"])
        XCTAssertEqual(saved.messages.dropFirst().map(\.state), [.synced, .synced])
        XCTAssertFalse(service.anyBusy)
    }

    func testLateCancellationPreservesApprovalAndItsResolution() async throws {
        let (dir, store, account) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let request = approvalRequest()
        var deps = fakeDependencies()
        deps.send = { _, _, _, _, _, _, _ in
            .needsApproval(partialText: "", threadUrl: nil, approval: request, serverId: nil,
                           userServerId: "user-id", notice: nil)
        }
        deps.resolveApproval = { _, cid, dispatch, requestId, decision, _, _ in
            XCTAssertEqual(cid, "original")
            XCTAssertEqual(dispatch, "dispatch")
            XCTAssertEqual(requestId, "request")
            XCTAssertEqual(decision, "allow_once")
            return .ok(ProtocolReply(text: "done", media: [], threadUrl: nil, serverId: "reply-id",
                                     userServerId: nil, notice: nil))
        }
        deps.persistCookies = { _, _, _, _ in withUnsafeCurrentTask { $0?.cancel() } }
        let service = ChatService(store: store, dependencies: deps)
        try await service.send(accountId: account.id, text: "new", files: []) { _ in }
        let pending = try XCTUnwrap(store.account(id: account.id))
        XCTAssertEqual(pending.messages.last?.state, .sent)
        XCTAssertEqual(pending.approval, request)
        let target = try XCTUnwrap(pending.approvalTarget)
        try await service.decideApproval(accountId: account.id, expected: target, index: 0)
        let saved = try XCTUnwrap(AccountStore(directory: dir).account(id: account.id))
        XCTAssertNil(saved.approval)
        XCTAssertEqual(saved.messages.first { $0.serverId == "user-id" }?.state, .synced)
        XCTAssertEqual(saved.messages.last?.serverId, "reply-id")
        XCTAssertFalse(service.anyBusy)
    }

    func testFailedAttachmentRetryAfterReopenReusesPayloadAndCleansUp() async throws {
        let (dir, store, account) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = dir.appendingPathComponent("attachments")
        let file = UploadAttachment(name: "test.bin", mimeType: "application/octet-stream", data: Data([0, 255]))
        var deps = fakeDependencies()
        deps.send = { _, _, _, _, _, _, _ in .failed("rejected") }
        let service = ChatService(store: store, dependencies: deps, attachmentDirectory: folder)
        do {
            try await service.send(accountId: account.id, text: "body", files: [file]) { _ in }
            XCTFail("expected failed send")
        } catch let error as HarkError {
            XCTAssertEqual(error.message, "rejected")
        }
        let reopened = AccountStore(directory: dir)
        let failed = try XCTUnwrap(reopened.account(id: account.id)?.messages.last)
        let key = try XCTUnwrap(failed.clientId)
        XCTAssertEqual(failed.state, .failed)
        XCTAssertEqual(failed.content, "body\n[附件：test.bin]")
        deps.send = { _, text, files, _, clientId, _, _ in
            XCTAssertEqual(clientId, key)
            XCTAssertEqual(text, "body")
            XCTAssertEqual(files.count, 1)
            XCTAssertEqual(files.first?.name, file.name)
            XCTAssertEqual(files.first?.mimeType, file.mimeType)
            XCTAssertEqual(files.first?.data, file.data)
            return .ok(ProtocolReply(text: "", media: [], threadUrl: nil, serverId: nil,
                                     userServerId: "user-id", notice: nil))
        }
        let retry = ChatService(store: reopened, dependencies: deps, attachmentDirectory: folder)
        XCTAssertTrue(retry.canRetry(accountId: account.id, message: failed))
        _ = try await retry.retry(accountId: account.id, clientId: key)
        XCTAssertEqual(reopened.account(id: account.id)?.messages.last?.state, .synced)
        XCTAssertFalse(retry.canRetry(accountId: account.id, message: failed))
    }

    func testReplacedApprovalRejectsOldDecisionAndAbandon() async throws {
        let (dir, store, account) = try fixture(state: .sent)
        defer { try? FileManager.default.removeItem(at: dir) }
        let displayed = try store.update(id: account.id) { $0.approval = approvalRequest() }
        let target = try XCTUnwrap(displayed.approvalTarget)
        let updated = try store.update(id: account.id) { $0.approval?.options[0].decision = "deny" }
        let service = ChatService(store: store, dependencies: fakeDependencies())
        do {
            try await service.decideApproval(accountId: account.id, expected: target, index: 0)
            XCTFail("old option must not resolve a changed request")
        } catch let error as HarkError {
            XCTAssertEqual(error.message, "授权请求已更新，请重新确认")
        }
        XCTAssertThrowsError(try service.abandonApproval(accountId: account.id, expected: target))
        XCTAssertEqual(store.account(id: account.id), updated)
        XCTAssertFalse(service.anyBusy)
    }

    func testApprovalResponseCannotClearReplacementRequest() async throws {
        let (dir, store, account) = try fixture(state: .sent)
        defer { try? FileManager.default.removeItem(at: dir) }
        let displayed = try store.update(id: account.id) { $0.approval = approvalRequest() }
        let target = try XCTUnwrap(displayed.approvalTarget)
        var deps = fakeDependencies()
        deps.resolveApproval = { _, _, _, _, _, _, _ in
            _ = try? store.update(id: account.id) { $0.approval?.approvalId = "replacement" }
            return .ok(ProtocolReply(text: "obsolete", media: [], threadUrl: nil, serverId: nil,
                                     userServerId: nil, notice: nil))
        }
        let service = ChatService(store: store, dependencies: deps)
        do {
            try await service.decideApproval(accountId: account.id, expected: target, index: 0)
            XCTFail("late response must not overwrite the new request")
        } catch let error as HarkError {
            XCTAssertEqual(error.message, "授权请求已更新，请重新确认")
        }
        let saved = try XCTUnwrap(AccountStore(directory: dir).account(id: account.id))
        XCTAssertEqual(saved.approval?.approvalId, "replacement")
        XCTAssertEqual(saved.messages, account.messages)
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
