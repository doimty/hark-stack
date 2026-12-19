import XCTest
@testable import HarkStack

/// Actual account files and chat operations; synthetic session and transport.
/// A restored pending record proves neither failure nor successful delivery.
final class PendingRecoveryTests: XCTestCase {
    private func fixture(state: MessageState = .pending) throws -> (URL, AccountStore, Account) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AccountStore(directory: directory)
        var message = ChatMessage.pendingUser(clientId: UUID().uuidString.lowercased(),
                                               content: "Keep outgoing", retryText: "Keep outgoing")
        message.state = state
        let account = Account(id: UUID().uuidString.lowercased(), alias: "Recovery", email: "",
                              subject: "id:pending-recovery", expired: false, quota: nil,
                              messages: [message], threadUrl: "https://app.hark.com/chat/original", approval: nil)
        try store.insert(account)
        return (directory, store, account)
    }

    private func dependencies() -> ChatService.Dependencies {
        var dependencies = ChatService.Dependencies()
        dependencies.loadSession = { _, account in
            AuthService.Session(header: "test-only", subject: account.subject, rawCookies: "[]")
        }
        dependencies.persistCookies = { _, _, _, _ in }
        dependencies.snapshot = { _, _, _, _ in
            XCTFail("unexpected snapshot")
            return .unavailable("synthetic offline")
        }
        dependencies.send = { _, _, _, _, _, _, _ in
            XCTFail("unexpected resend")
            return .failed("synthetic failure")
        }
        return dependencies
    }

    private func blockWrites(_ directory: URL) throws -> URL {
        let blocker = directory.appendingPathComponent("hark-v1.tmp")
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: blocker.appendingPathComponent("marker"))
        return blocker
    }

    func testReopenedPendingIsRecoverableWithoutMutationOrAutomaticSend() throws {
        let (directory, _, account) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let before = try Data(contentsOf: directory.appendingPathComponent("hark-v1.json"))
        let reopened = AccountStore(directory: directory)
        let service = ChatService(store: reopened, dependencies: dependencies())
        let pending = try XCTUnwrap(reopened.account(id: account.id)?.messages.first)
        XCTAssertFalse(service.anyBusy)
        XCTAssertFalse(service.isSendingMessage(accountId: account.id, clientId: try XCTUnwrap(pending.clientId)))
        XCTAssertTrue(service.canRetry(accountId: account.id, message: pending))
        XCTAssertEqual(pending.state, .pending)
        XCTAssertEqual(reopened.account(id: account.id), account)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("hark-v1.json")), before)
    }

    func testPendingPreflightFindsDeliveryWithoutResending() async throws {
        let (directory, _, account) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let reopened = AccountStore(directory: directory)
        let key = try XCTUnwrap(account.messages.first?.clientId)
        var dependencies = dependencies()
        var snapshots = 0
        dependencies.snapshot = { _, thread, _, _ in
            snapshots += 1
            XCTAssertEqual(thread, account.threadUrl)
            return .ok(ServerSnapshot(messages: [
                ServerChatMessage(serverId: "original-user", role: "user", content: "Keep outgoing", media: []),
                ServerChatMessage(serverId: "original-reply", role: "assistant", content: "Already delivered", media: []),
            ], threadUrl: account.threadUrl, notice: "Confirmed"))
        }
        let service = ChatService(store: reopened, dependencies: dependencies)
        let notice = try await service.retry(accountId: account.id, clientId: key)
        XCTAssertEqual(notice, "Confirmed")
        XCTAssertEqual(snapshots, 1)
        let saved = try XCTUnwrap(AccountStore(directory: directory).account(id: account.id))
        XCTAssertEqual(saved.messages.count, 2)
        XCTAssertEqual(saved.messages.first?.clientId, key)
        XCTAssertEqual(saved.messages.first?.state, .synced)
        XCTAssertEqual(saved.messages.first?.serverId, "original-user")
        XCTAssertEqual(saved.messages.last?.content, "Already delivered")
        XCTAssertFalse(service.anyBusy)
        XCTAssertFalse(service.isSendingMessage(accountId: account.id, clientId: key))
        XCTAssertFalse(service.canRetry(accountId: account.id, message: saved.messages[0]))
    }

    func testPendingPreflightAbsenceRetriesOriginalKeyAndFreshThread() async throws {
        let (directory, store, account) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = try XCTUnwrap(account.messages.first?.clientId)
        let freshThread = "https://app.hark.com/chat/recovered"
        var dependencies = dependencies()
        var snapshots = 0, sends = 0
        var service: ChatService!
        dependencies.snapshot = { _, _, _, _ in
            snapshots += 1
            XCTAssertEqual(sends, 0)
            XCTAssertFalse(service.isSendingMessage(accountId: account.id, clientId: key))
            return .ok(ServerSnapshot(messages: [], threadUrl: freshThread, notice: nil,
                                      hasCompleteMessageHistory: true))
        }
        dependencies.send = { _, text, files, thread, clientId, _, _ in
            sends += 1
            XCTAssertEqual(snapshots, 1)
            XCTAssertEqual(clientId, key)
            XCTAssertEqual(text, "Keep outgoing")
            XCTAssertTrue(files.isEmpty)
            XCTAssertEqual(thread, freshThread)
            XCTAssertTrue(service.isSendingMessage(accountId: account.id, clientId: key))
            XCTAssertFalse(service.canRetry(accountId: account.id, message: account.messages[0]))
            return .ok(ProtocolReply(text: "Recovered", media: [], threadUrl: freshThread,
                                     serverId: "recovered-reply", userServerId: "recovered-user", notice: nil))
        }
        service = ChatService(store: store, dependencies: dependencies)
        _ = try await service.retry(accountId: account.id, clientId: key)
        XCTAssertEqual(sends, 1)
        let saved = try XCTUnwrap(AccountStore(directory: directory).account(id: account.id))
        XCTAssertEqual(saved.messages.first?.clientId, key)
        XCTAssertEqual(saved.messages.first?.state, .synced)
        XCTAssertEqual(saved.messages.last?.content, "Recovered")
        XCTAssertEqual(saved.threadUrl, freshThread)
        XCTAssertFalse(service.anyBusy)
        XCTAssertFalse(service.isSendingMessage(accountId: account.id, clientId: key))
    }

    func testUnconfirmedPreflightNeverResendsPendingOrUnknown() async throws {
        let outcomes: [ProtocolOutcome<ServerSnapshot>] = [
            .unavailable("offline"), .failed("bad response"), .staleApproval("stale"),
            .needsApproval(partialText: "", threadUrl: nil,
                approval: ApprovalRequest(provider: "hark", approvalId: "request", summary: "Approval"),
                serverId: nil, userServerId: nil, notice: nil),
        ]
        for state in [MessageState.pending, .unknown] {
            for outcome in outcomes {
                let (directory, store, account) = try fixture(state: state)
                defer { try? FileManager.default.removeItem(at: directory) }
                let before = try Data(contentsOf: directory.appendingPathComponent("hark-v1.json"))
                var dependencies = dependencies()
                dependencies.snapshot = { _, _, _, _ in outcome }
                let service = ChatService(store: store, dependencies: dependencies)
                do {
                    _ = try await service.retry(accountId: account.id, clientId: try XCTUnwrap(account.messages.first?.clientId))
                    XCTFail("An unconfirmed snapshot must stop before resend")
                } catch let error as HarkError {
                    XCTAssertEqual(error.message, "暂时无法确认这条消息是否已送达，请先同步或稍后重试。本次没有重新发送。")
                }
                XCTAssertEqual(store.account(id: account.id), account)
                XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("hark-v1.json")), before)
                XCTAssertFalse(service.anyBusy)
                XCTAssertTrue(service.canRetry(accountId: account.id, message: account.messages[0]))
            }
        }
    }

    func testPendingPreflightAuthenticationAndCancellationNeverResend() async throws {
        for cancel in [false, true] {
            let (directory, store, account) = try fixture()
            defer { try? FileManager.default.removeItem(at: directory) }
            var dependencies = dependencies()
            dependencies.snapshot = { _, _, _, _ in
                if cancel {
                    withUnsafeCurrentTask { $0?.cancel() }
                    return .ok(ServerSnapshot(messages: [], threadUrl: nil, notice: nil))
                }
                return .needsAuth("expired")
            }
            let service = ChatService(store: store, dependencies: dependencies)
            do {
                _ = try await service.retry(accountId: account.id, clientId: try XCTUnwrap(account.messages.first?.clientId))
                XCTFail("Expected expired or stopped error")
            } catch let error as HarkError {
                XCTAssertTrue(cancel ? error.message.hasPrefix("已停止等待") : error.message == "请重新登录 Hark")
            }
            let saved = try XCTUnwrap(AccountStore(directory: directory).account(id: account.id))
            XCTAssertEqual(saved.messages, account.messages)
            XCTAssertEqual(saved.expired, !cancel)
            XCTAssertFalse(service.anyBusy)
        }
    }

    func testLivePendingOwnershipEndsAfterFinalSaveFailureForEveryOutcome() async throws {
        let reply = ProtocolReply(text: "Response", media: [], threadUrl: nil,
                                  serverId: "reply", userServerId: "user", notice: nil)
        let outcomes: [ProtocolOutcome<ProtocolReply>] = [
            .ok(reply), .needsApproval(partialText: "Partial", threadUrl: nil,
                approval: ApprovalRequest(provider: "hark", approvalId: "request", summary: "Approval"),
                serverId: "reply", userServerId: "user", notice: nil),
            .failed("rejected"), .needsAuth("expired"), .unavailable("offline"),
        ]
        for outcome in outcomes {
            let (directory, store, account) = try fixture()
            defer { try? FileManager.default.removeItem(at: directory) }
            try store.update(id: account.id) { $0.messages = [] }
            var dependencies = dependencies()
            var sends = 0
            dependencies.send = { _, _, _, _, _, _, _ in sends += 1; return outcome }
            let service = ChatService(store: store, dependencies: dependencies)
            var key: String?
            var blocker: URL?
            do {
                try await service.send(accountId: account.id, text: "Keep outgoing", files: []) { requestId in
                    key = requestId
                    XCTAssertTrue(service.isSendingMessage(accountId: account.id, clientId: requestId))
                    if let pending = store.account(id: account.id)?.messages.first {
                        XCTAssertFalse(service.canRetry(accountId: account.id, message: pending))
                    }
                    do { blocker = try self.blockWrites(directory) }
                    catch { XCTFail("Cannot inject final save failure: \(error)") }
                }
                XCTFail("Expected a final save or transport error")
            } catch {}
            let clientId = try XCTUnwrap(key)
            let pending = try XCTUnwrap(store.account(id: account.id)?.messages.first)
            XCTAssertEqual(sends, 1)
            XCTAssertEqual(pending.state, .pending)
            XCTAssertEqual(pending.clientId, clientId)
            XCTAssertEqual(pending.retryText, "Keep outgoing")
            XCTAssertEqual(AccountStore(directory: directory).account(id: account.id)?.messages.first, pending)
            XCTAssertFalse(service.anyBusy)
            XCTAssertFalse(service.isSendingMessage(accountId: account.id, clientId: clientId))
            XCTAssertTrue(service.canRetry(accountId: account.id, message: pending))
            try FileManager.default.removeItem(at: try XCTUnwrap(blocker))
        }
    }

    func testPendingRecoveryDoesNotSendWhenMergeCannotBeSaved() async throws {
        let (directory, store, account) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        var dependencies = dependencies()
        dependencies.snapshot = { _, _, _, _ in
            .ok(ServerSnapshot(messages: [], threadUrl: nil, notice: nil, hasCompleteMessageHistory: true))
        }
        let service = ChatService(store: store, dependencies: dependencies)
        _ = try blockWrites(directory)
        do {
            _ = try await service.retry(accountId: account.id, clientId: try XCTUnwrap(account.messages.first?.clientId))
            XCTFail("Save failure must stop before resend")
        } catch is AccountStore.StoreError {}
        XCTAssertEqual(store.account(id: account.id), account)
        XCTAssertEqual(AccountStore(directory: directory).account(id: account.id), account)
        XCTAssertFalse(service.anyBusy)
    }

    func testPendingRecoveryPreservesStoredAttachmentBytesAcrossReopen() async throws {
        let (directory, store, account) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        try store.update(id: account.id) { $0.messages = [] }
        let folder = directory.appendingPathComponent("attachments")
        let attachment = UploadAttachment(name: "original.bin", mimeType: "application/octet-stream", data: Data([0, 255, 42]))
        var dependencies = dependencies()
        dependencies.send = { _, _, _, _, _, _, _ in .unavailable("offline") }
        let original = ChatService(store: store, dependencies: dependencies, attachmentDirectory: folder)
        var blocker: URL?
        do {
            try await original.send(accountId: account.id, text: "Keep outgoing", files: [attachment]) { _ in
                do { blocker = try self.blockWrites(directory) }
                catch { XCTFail("Cannot inject final save failure: \(error)") }
            }
            XCTFail("Expected interrupted final save")
        } catch {}
        try FileManager.default.removeItem(at: try XCTUnwrap(blocker))
        let reopened = AccountStore(directory: directory)
        let pending = try XCTUnwrap(reopened.account(id: account.id)?.messages.first)
        let key = try XCTUnwrap(pending.clientId)
        XCTAssertEqual(pending.state, .pending)
        var sends = 0
        dependencies.snapshot = { _, _, _, _ in
            .ok(ServerSnapshot(messages: [], threadUrl: nil, notice: nil, hasCompleteMessageHistory: true))
        }
        dependencies.send = { _, text, files, _, clientId, _, _ in
            sends += 1
            XCTAssertEqual(clientId, key)
            XCTAssertEqual(text, "Keep outgoing")
            XCTAssertEqual(files.count, 1)
            XCTAssertEqual(files.first?.name, attachment.name)
            XCTAssertEqual(files.first?.mimeType, attachment.mimeType)
            XCTAssertEqual(files.first?.data, attachment.data)
            return .ok(ProtocolReply(text: "", media: [], threadUrl: nil,
                                     serverId: nil, userServerId: "recovered-user", notice: nil))
        }
        let recovery = ChatService(store: reopened, dependencies: dependencies, attachmentDirectory: folder)
        XCTAssertTrue(recovery.canRetry(accountId: account.id, message: pending))
        _ = try await recovery.retry(accountId: account.id, clientId: key)
        XCTAssertEqual(sends, 1)
        XCTAssertEqual(AccountStore(directory: directory).account(id: account.id)?.messages.first?.state, .synced)
        XCTAssertFalse(recovery.canRetry(accountId: account.id, message: pending))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(account.id).appendingPathComponent(key).path))
    }
}
