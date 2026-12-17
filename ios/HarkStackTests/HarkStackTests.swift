import XCTest
@testable import HarkStack

final class CookieJarTests: XCTestCase {
    let now: Int64 = 1_700_000_000

    private func stored() -> String {
        """
        [{"name":"__Secure-better-auth.session_token","value":"old.sig","domain":".app.hark.com","path":"/","secure":true,"httpOnly":true,"sameSite":"lax","expirationDate":\(now + 1000)},
         {"name":"other","value":"keep","domain":"app.hark.com","path":"/","secure":true,"httpOnly":false}]
        """
    }

    func testCallbackBoundToNonce() {
        let base = "hark-desktop://sign-in?code=sample&nonce=test"
        XCTAssertNotNil(CookieJar.parseCallback(base, expectedNonce: "test"))
        XCTAssertNil(CookieJar.parseCallback(base, expectedNonce: "other"))
        for bad in ["&nonce=test", "&error=cancelled", "&code=duplicate", "&cookie=x"] {
            XCTAssertNil(CookieJar.parseCallback(base + bad, expectedNonce: "test"))
        }
        XCTAssertNil(CookieJar.parseCallback(
            "hark-desktop://other?code=sample&nonce=test", expectedNonce: "test"))
    }

    func testRenewalReplacesByNameDomainPath() {
        let merged = CookieJar.mergeCookies(
            existingRaw: stored(),
            setCookieLines: ["__Secure-better-auth.session_token=new.sig; Domain=.app.hark.com; Path=/; Max-Age=2592000; Secure; HttpOnly; SameSite=Lax"],
            nowSecs: now)
        XCTAssertNotNil(merged)
        let header = CookieJar.authorizedHeader(raw: merged!, now: Double(now))
        XCTAssertTrue(header?.contains("__Secure-better-auth.session_token=new.sig") ?? false)
        XCTAssertTrue(header?.contains("other=keep") ?? false)
    }

    func testIdenticalRenewalIsNotAChange() {
        let line = "__Secure-better-auth.session_token=old.sig; Domain=.app.hark.com; Path=/; Max-Age=1000; Secure; HttpOnly; SameSite=lax"
        XCTAssertNil(CookieJar.mergeCookies(existingRaw: stored(),
                                            setCookieLines: [line], nowSecs: now))
        XCTAssertNil(CookieJar.mergeCookies(existingRaw: stored(),
                                            setCookieLines: [], nowSecs: now))
    }

    func testMaxAgeZeroAndPastExpiresDelete() {
        let merged = CookieJar.mergeCookies(
            existingRaw: stored(),
            setCookieLines: ["__Secure-better-auth.session_token=; Domain=.app.hark.com; Path=/; Max-Age=0"],
            nowSecs: now)
        XCTAssertNotNil(merged)
        XCTAssertFalse(merged!.contains("session_token"))
        let merged2 = CookieJar.mergeCookies(
            existingRaw: stored(),
            setCookieLines: ["other=; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Path=/"],
            nowSecs: now)
        XCTAssertNotNil(merged2)
        XCTAssertFalse(merged2!.contains("\"other\""))
    }

    func testForeignDomainAndOddPathNeverStored() {
        XCTAssertNil(CookieJar.mergeCookies(
            existingRaw: stored(),
            setCookieLines: [
                "evil=1; Domain=example.com; Path=/",
                "evil2=1; Domain=app.hark.com; Path=/admin",
                "bad name=1; Domain=app.hark.com; Path=/",
            ], nowSecs: now))
    }

    func testAuthorizedHeaderFilters() {
        let raw = """
        [{"name":"expired","value":"x","domain":".app.hark.com","path":"/","secure":true,"httpOnly":true,"expirationDate":\(now - 1)},
         {"name":"foreign","value":"x","domain":".example.com","path":"/","secure":true,"httpOnly":true},
         {"name":"oddpath","value":"x","domain":".app.hark.com","path":"/admin","secure":true,"httpOnly":true},
         {"name":"good","value":"y","domain":"app.hark.com","path":"/api","secure":true,"httpOnly":true,"expirationDate":\(now + 100)}]
        """
        XCTAssertEqual(CookieJar.authorizedHeader(raw: raw, now: Double(now)), "good=y")
        XCTAssertNil(CookieJar.authorizedHeader(raw: "[]", now: Double(now)))
        XCTAssertNil(CookieJar.authorizedHeader(raw: "not json", now: Double(now)))
    }

    func testHTTPDateFormats() {
        XCTAssertEqual(CookieJar.parseHTTPDateSecs("Wed, 21 Oct 2015 07:28:00 GMT"), 1_445_412_480)
        XCTAssertEqual(CookieJar.parseHTTPDateSecs("Wednesday, 21-Oct-15 07:28:00 GMT"), 1_445_412_480)
        XCTAssertEqual(CookieJar.parseHTTPDateSecs("Wed Oct 21 07:28:00 2015"), 1_445_412_480)
        XCTAssertNil(CookieJar.parseHTTPDateSecs("garbage"))
    }

    func testSetCookieHeaderSplit() {
        let raw = "a=1; Expires=Wed, 21 Oct 2015 07:28:00 GMT; Path=/, b=2; Path=/"
        let parts = HarkAPI.CookieSink.splitSetCookieHeader(raw)
        XCTAssertEqual(parts.count, 2)
        XCTAssertTrue(parts[0].hasPrefix("a=1"))
        XCTAssertTrue(parts[1].hasPrefix("b=2"))
    }
}

final class MessageMergeTests: XCTestCase {
    private func server(_ id: String, _ role: String, _ content: String) -> ServerChatMessage {
        ServerChatMessage(serverId: id, role: role, content: content, media: [])
    }

    func testSnapshotMergeAppendsMarksNeverDuplicates() {
        var messages: [ChatMessage] = [
            ChatMessage(role: "user", content: "旧问题", createdAtMs: 1, media: [],
                        clientId: nil, state: nil, serverId: nil, retryText: nil),
            .assistant(content: "旧回复"),
            .pendingUser(clientId: "c1", content: "新问题\n[附件：a.png]", retryText: "新问题"),
        ]
        MessageMerge.setMessageState(&messages, clientId: "c1", state: .unknown)
        let snapshot = [server("s1", "user", "旧问题"), server("s2", "assistant", "旧回复"),
                        server("s3", "user", "新问题"), server("s4", "assistant", "新回复")]
        XCTAssertEqual(MessageMerge.mergeServerSnapshot(&messages, snapshot: snapshot), 1)
        XCTAssertEqual(messages.count, 4)
        XCTAssertEqual(messages[1].serverId, "s2")
        XCTAssertEqual(messages[2].state, .synced)
        XCTAssertEqual(messages[2].serverId, "s3")
        XCTAssertEqual(messages[3].content, "新回复")
        XCTAssertEqual(MessageMerge.mergeServerSnapshot(&messages, snapshot: snapshot), 0)
        XCTAssertEqual(messages.count, 4)
    }

    func testIdenticalTextsPairOldestFirst() {
        var messages: [ChatMessage] = [
            ChatMessage(role: "user", content: "hi", createdAtMs: 1, media: [],
                        clientId: nil, state: nil, serverId: nil, retryText: nil),
            .pendingUser(clientId: "c1", content: "hi", retryText: "hi"),
        ]
        MessageMerge.mergeServerSnapshot(&messages, snapshot: [server("s1", "user", "hi")])
        XCTAssertEqual(messages[1].state, .pending)
        MessageMerge.mergeServerSnapshot(&messages, snapshot: [
            server("s1", "user", "hi"), server("s2", "user", "hi")])
        XCTAssertEqual(messages[1].state, .synced)
        XCTAssertEqual(messages[1].serverId, "s2")
    }

    func testFailedNeverResurrected() {
        var messages: [ChatMessage] = [.pendingUser(clientId: "c1", content: "hi", retryText: "hi")]
        MessageMerge.setMessageState(&messages, clientId: "c1", state: .failed)
        MessageMerge.mergeServerSnapshot(&messages, snapshot: [server("s1", "user", "hi")])
        XCTAssertEqual(messages[0].state, .failed)
    }

    func testRetryAndDiscardSelection() throws {
        var messages: [ChatMessage] = [
            .pendingUser(clientId: "a", content: "one", retryText: "one"),
            .pendingUser(clientId: "b", content: "two", retryText: "two"),
            .assistant(content: "reply"),
        ]
        MessageMerge.setMessageState(&messages, clientId: "a", state: .failed)
        MessageMerge.setMessageState(&messages, clientId: "b", state: .synced)
        XCTAssertNoThrow(try MessageMerge.findRetryable(messages, clientId: "a"))
        XCTAssertThrowsError(try MessageMerge.findRetryable(messages, clientId: "b"))
        XCTAssertThrowsError(try MessageMerge.findRetryable(messages, clientId: "missing"))
        XCTAssertThrowsError(try MessageMerge.discardMessage(&messages, clientId: "b"))
        try MessageMerge.discardMessage(&messages, clientId: "a")
        XCTAssertEqual(messages.count, 2)
        MessageMerge.setMessageState(&messages, clientId: "b", state: .sent)
        XCTAssertThrowsError(try MessageMerge.findRetryable(messages, clientId: "b"))
        XCTAssertThrowsError(try MessageMerge.discardMessage(&messages, clientId: "b"))
        MessageMerge.transitionUserState(&messages, from: .sent, to: .unknown)
        XCTAssertNoThrow(try MessageMerge.findRetryable(messages, clientId: "b"))
        XCTAssertEqual(MessageMerge.stripAttachmentLabels("看图\n[附件：a.png]\n[附件：b.pdf]"), "看图")
        XCTAssertEqual(MessageMerge.stripAttachmentLabels("\n[附件：a.png]"), "")
        XCTAssertEqual(MessageMerge.stripAttachmentLabels("纯文本"), "纯文本")
    }

    func testIdempotencyKeyIsClientId() {
        let message = ChatMessage.pendingUser(clientId: "key-123", content: "hi", retryText: "hi")
        XCTAssertEqual(message.clientId, "key-123")
        XCTAssertEqual(message.state, .pending)
    }
}

final class ProtocolParsingTests: XCTestCase {
    func testPKCEShape() {
        let pkce = HarkPKCE.generate()
        XCTAssertEqual(pkce.verifier.count, 43)
        XCTAssertTrue(pkce.nonce.hasPrefix("pkce."))
        XCTAssertEqual(pkce.nonce.count, 48)
        let pkce2 = HarkPKCE.generate()
        XCTAssertNotEqual(pkce.verifier, pkce2.verifier)
    }

    func testParseCid() {
        XCTAssertEqual(ChatProtocol.parseCid(fromThreadUrl: "https://app.hark.com/chat/abc123"), "abc123")
        XCTAssertEqual(ChatProtocol.parseCid(fromThreadUrl: "https://app.hark.com/chat?cid=xyz"), "xyz")
        XCTAssertNil(ChatProtocol.parseCid(fromThreadUrl: "https://app.hark.com/chat/main"))
        XCTAssertEqual(ChatProtocol.parseCid(fromThreadUrl: "plaincid"), "plaincid")
        XCTAssertNil(ChatProtocol.parseCid(fromThreadUrl: ""))
    }

    func testPollClassificationAndBackoff() {
        XCTAssertEqual(ChatProtocol.pollBackoff(attempt: 0, jitterMs: 0), 1)
        XCTAssertEqual(ChatProtocol.pollBackoff(attempt: 1, jitterMs: 0), 2)
        XCTAssertEqual(ChatProtocol.pollBackoff(attempt: 10, jitterMs: 250), 8)
        XCTAssertEqual(ChatProtocol.rateLimitDelay(retryAfter: 0, attempt: 0, jitterMs: 0), 0.5)
        XCTAssertEqual(ChatProtocol.rateLimitDelay(retryAfter: 120, attempt: 0, jitterMs: 0), 30)
        XCTAssertEqual(ChatProtocol.parseRetryAfter("45", nowSecs: 0), 45)
    }

    func testBillingParseDailyMonthly() {
        let node: [String: Any] = [
            "plan": ["name": "Hark Pro"],
            "meters": ["harkTokens": [
                "dailyLimit": 100, "dailyUsed": 42,
                "poolLimit": 1000, "poolUsed": 180,
            ]],
        ]
        let parsed = AccountStatusService.parseBillingSummary(node)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.2.planLabel, "Pro · 每日")
        XCTAssertEqual(parsed?.2.planUsedPercent, 42)
        XCTAssertEqual(parsed?.2.extraUsedPercent, 18)
        XCTAssertEqual(parsed?.1, 58)
    }

    func testApprovalExtraction() {
        let frame: [String: Any] = [
            "userInputRequest": [
                "requestId": "req-1",
                "prompt": "允许执行？",
                "choices": ["允许", "拒绝"],
            ],
        ]
        let req = FrameEngine.extractPendingApproval(frame, cid: "cid1", ignoredRequestIds: [])
        XCTAssertEqual(req?.approvalId, "req-1")
        XCTAssertEqual(req?.summary, "允许执行？")
        XCTAssertEqual(req?.options.count, 2)
        XCTAssertNil(FrameEngine.extractPendingApproval(
            frame, cid: "cid1", ignoredRequestIds: ["req-1"]))
    }

    func testAvatarGradientIndexStable() {
        let idx = Theme.avatarGradientIndex(id: "test-account-id")
        XCTAssertTrue((0..<7).contains(idx))
        XCTAssertEqual(idx, Theme.avatarGradientIndex(id: "test-account-id"))
    }

    func testQuotaSummary() {
        var quota = QuotaDetail()
        quota.planLabel = "每日"
        quota.planValue = "已使用 42%"
        quota.planUsedPercent = 42
        quota.extraLabel = "每月"
        quota.extraValue = "已使用 18%"
        quota.extraUsedPercent = 18
        XCTAssertEqual(Format.quotaSummary(quota), "每日剩 58% · 每月剩 82%")
        XCTAssertEqual(Format.minRemaining(quota), 58)
    }
}

final class ReliabilityTests: XCTestCase {
    private func localEditFixture() throws -> (URL, AccountStore, Account, ChatService) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AccountStore(directory: dir)
        let pending = ChatMessage.pendingUser(clientId: "pending", content: "one", retryText: "one")
        var sent = ChatMessage.pendingUser(clientId: "sent", content: "two", retryText: "two")
        sent.state = .sent
        var account = Account(id: UUID().uuidString.lowercased(), alias: "Test", email: "", subject: "fixture",
                              expired: false, quota: nil, messages: [pending, sent],
                              threadUrl: "https://app.hark.com/chat/fixture",
                              approval: ApprovalRequest(provider: "hark", approvalId: "approval", summary: "Test"))
        account.unreadCount = 2
        account.pinned = true
        account.muted = true
        try store.insert(account)
        return (dir, store, account, ChatService(store: store))
    }

    func testLocalEditsRejectActiveWorkersWithoutChangingStorage() async throws {
        let (dir, store, account, service) = try localEditFixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("hark-v1.json")
        let original = try Data(contentsOf: file)
        for action in [ChatService.BusyAction.send, .approval, .refresh, .login] {
            let entered = expectation(description: "worker \(action.rawValue)")
            let worker = Task {
                try await service.run(accountId: account.id, action: action) {
                    entered.fulfill()
                    try await Task.sleep(nanoseconds: 30_000_000_000)
                }
            }
            defer { worker.cancel() }
            await fulfillment(of: [entered], timeout: 2)
            let edits: [() throws -> Void] = [
                { try service.discardMessage(accountId: account.id, clientId: "pending") },
                { try service.abandonApproval(accountId: account.id) },
                { try service.clearChat(accountId: account.id) },
                { try service.renameAccount(accountId: account.id, alias: "新备注") },
                {
                    _ = try service.removeAccount(accountId: account.id) { _ in
                        XCTFail("busy account must not start cleanup")
                    }
                },
            ]
            for edit in edits {
                XCTAssertThrowsError(try edit()) {
                    XCTAssertEqual(($0 as? HarkError)?.message, "请等待当前操作完成")
                }
                XCTAssertEqual(try Data(contentsOf: file), original)
                XCTAssertEqual(store.account(id: account.id), account)
                XCTAssertEqual(service.busyAction(accountId: account.id), action)
            }
            service.cancel(accountId: account.id)
            do {
                try await worker.value
                XCTFail("worker did not stop")
            } catch is CancellationError {}
            XCTAssertFalse(service.anyBusy)
        }
    }

    func testPreferencesReportWriteFailureAndRetryWithoutLosingChanges() throws {
        let (dir, store, account, service) = try localEditFixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("hark-v1.json")
        let original = try Data(contentsOf: file)
        let blocked = dir.appendingPathComponent("hark-v1.tmp")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: blocked.appendingPathComponent("marker"))
        let changes: [AccountPreference] = [.pinned(false), .muted(false)]
        let failure = "保存失败，请检查剩余空间后重试"
        for change in changes {
            var errors: [String] = []
            XCTAssertFalse(change.save(id: account.id, in: store) { errors.append($0) })
            XCTAssertEqual(errors.count, 1)
            XCTAssertTrue(errors[0].hasPrefix(failure + "："), "Must retain the local failure reason")
        }
        XCTAssertThrowsError(try service.renameAccount(accountId: account.id, alias: "工作")) {
            XCTAssertEqual(($0 as? AccountStore.StoreError)?.message, failure)
        }
        XCTAssertFalse(service.anyBusy)
        XCTAssertEqual(store.account(id: account.id), account)
        XCTAssertEqual(try Data(contentsOf: file), original)

        try FileManager.default.removeItem(at: blocked)
        try service.renameAccount(accountId: account.id, alias: " 工作 \n")
        // An intervening update and a repeat tap must not be overwritten or inverted.
        try store.update(id: account.id) { $0.unreadCount = 7 }
        for change in changes {
            for _ in 0..<2 {
                XCTAssertTrue(change.save(id: account.id, in: store) { XCTFail($0) })
            }
        }
        var expected = account
        expected.alias = "工作"
        expected.unreadCount = 7
        expected.pinned = false
        expected.muted = false
        XCTAssertEqual(store.account(id: account.id), expected)
        XCTAssertEqual(AccountStore(directory: dir).account(id: account.id), expected)
    }

    func testRenameRejectsBlanksAndOverLimitWithoutWriting() throws {
        let (dir, store, account, service) = try localEditFixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("hark-v1.json")
        let original = try Data(contentsOf: file)
        let boundary = String(repeating: "🙂", count: 48)
        for invalid in ["\n \t", boundary + "字"] {
            XCTAssertThrowsError(try service.renameAccount(accountId: account.id, alias: invalid)) {
                XCTAssertEqual(($0 as? HarkError)?.message, "请输入 1 至 48 个字符")
            }
            XCTAssertEqual(try Data(contentsOf: file), original)
            XCTAssertEqual(store.account(id: account.id), account)
            XCTAssertFalse(service.anyBusy)
        }
        try service.renameAccount(accountId: account.id, alias: " \(boundary) ")
        XCTAssertEqual(AccountStore(directory: dir).account(id: account.id)?.alias, boundary)
        XCTAssertFalse(service.anyBusy)
    }

    func testStalePreferencesReportRetiredAccountAndPreservePendingDeletion() throws {
        let (dir, store, account, service) = try localEditFixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        try store.retire(id: account.id)
        let file = dir.appendingPathComponent("hark-v1.json")
        let retired = try Data(contentsOf: file)
        for change in [AccountPreference.pinned(false), .muted(false)] {
            var errors: [String] = []
            XCTAssertFalse(change.save(id: account.id, in: store) { errors.append($0) })
            XCTAssertEqual(errors, ["账号已经移除"])
        }
        XCTAssertThrowsError(try service.renameAccount(accountId: account.id, alias: "工作")) {
            XCTAssertEqual(($0 as? AccountStore.StoreError)?.message, "账号已经移除")
        }
        XCTAssertFalse(service.anyBusy)
        XCTAssertEqual(store.pendingDeletions, [account.id])
        XCTAssertEqual(try Data(contentsOf: file), retired)
    }

    func testRemovalKeepsSlotThroughCleanupWithoutBlockingAnotherAccount() async throws {
        let (dir, store, account, service) = try localEditFixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cleaning = expectation(description: "account retired, cleanup in progress")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let removal = Task.detached {
            try service.removeAccount(accountId: account.id) { id in
                XCTAssertEqual(id, account.id)
                cleaning.fulfill()
                XCTAssertEqual(release.wait(timeout: .now() + 10), .success)
            }
        }
        await fulfillment(of: [cleaning], timeout: 3)
        XCTAssertEqual(service.busyAction(accountId: account.id), .edit)
        XCTAssertNil(store.account(id: account.id))
        let retired = AccountStore(directory: dir)
        XCTAssertNil(retired.account(id: account.id))
        XCTAssertEqual(retired.pendingDeletions, [account.id])
        for action in [ChatService.BusyAction.send, .refresh, .approval] {
            do {
                try await service.run(accountId: account.id, action: action) { XCTFail("overlap") }
                XCTFail("task started during removal")
            } catch let error as HarkError {
                XCTAssertEqual(error.message, "请等待当前操作完成")
            }
        }
        let value = try await service.run(accountId: "other", action: .refresh) { 1 }
        XCTAssertEqual(value, 1)
        release.signal()
        let result = try await removal.value
        XCTAssertEqual(result, .removed)
        XCTAssertFalse(service.anyBusy)
        let saved = AccountStore(directory: dir)
        XCTAssertNil(saved.loadError)
        XCTAssertNil(saved.account(id: account.id))
        XCTAssertTrue(saved.pendingDeletions.isEmpty)
    }

    func testRemovalFailedFirstWriteSkipsCleanupAndCanRetry() throws {
        let (dir, store, account, service) = try localEditFixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("hark-v1.json")
        let original = try Data(contentsOf: file)
        let blocked = dir.appendingPathComponent("hark-v1.tmp")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: blocked.appendingPathComponent("marker"))
        var cleaned: [String] = []
        XCTAssertThrowsError(try service.removeAccount(accountId: account.id) { cleaned.append($0) }) {
            XCTAssertNotNil($0 as? AccountStore.StoreError)
        }
        XCTAssertTrue(cleaned.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertEqual(store.account(id: account.id), account)
        XCTAssertTrue(store.pendingDeletions.isEmpty)
        XCTAssertFalse(service.anyBusy)
        try FileManager.default.removeItem(at: blocked)
        let result = try service.removeAccount(accountId: account.id) { cleaned.append($0) }
        XCTAssertEqual(result, .removed)
        XCTAssertEqual(cleaned, [account.id])
        XCTAssertNil(store.account(id: account.id))
        XCTAssertTrue(store.pendingDeletions.isEmpty)
        XCTAssertFalse(service.anyBusy)
    }

    func testRemovalCleanupFailureLeavesDurableRetryMarker() throws {
        let (dir, store, account, service) = try localEditFixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        var cleaned: [String] = []
        let result = try service.removeAccount(accountId: account.id) { id in
            cleaned.append(id)
            throw HarkError("fixture cleanup failure")
        }
        XCTAssertEqual(result, .cleanupPending)
        XCTAssertEqual(cleaned, [account.id])
        XCTAssertNil(store.account(id: account.id))
        XCTAssertEqual(store.pendingDeletions, [account.id])
        XCTAssertFalse(service.anyBusy)
        XCTAssertThrowsError(try service.removeAccount(accountId: account.id) { _ in
            XCTFail("duplicate confirmation must not run cleanup again")
        })
        XCTAssertFalse(service.anyBusy)
        let reopened = AccountStore(directory: dir)
        XCTAssertNil(reopened.account(id: account.id))
        XCTAssertEqual(reopened.pendingDeletions, [account.id])
        try reopened.forget(id: account.id)
        XCTAssertTrue(AccountStore(directory: dir).pendingDeletions.isEmpty)
    }

    func testRemovalFailedFinalWriteKeepsAccountRetired() throws {
        let (dir, store, account, service) = try localEditFixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let blocked = dir.appendingPathComponent("hark-v1.tmp")
        let result = try service.removeAccount(accountId: account.id) { _ in
            XCTAssertNoThrow(try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true))
            XCTAssertNoThrow(try Data("keep".utf8).write(to: blocked.appendingPathComponent("marker")))
        }
        XCTAssertEqual(result, .cleanupPending)
        XCTAssertNil(store.account(id: account.id))
        XCTAssertEqual(store.pendingDeletions, [account.id])
        XCTAssertFalse(service.anyBusy)
        let reopened = AccountStore(directory: dir)
        XCTAssertNil(reopened.account(id: account.id))
        XCTAssertEqual(reopened.pendingDeletions, [account.id])
        try FileManager.default.removeItem(at: blocked)
        try reopened.forget(id: account.id)
        XCTAssertTrue(AccountStore(directory: dir).pendingDeletions.isEmpty)
    }

    func testLocalEditBlocksNewWorkerButNotOtherAccounts() async throws {
        let (dir, store, account, service) = try localEditFixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let held = expectation(description: "store locked")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let holder = Task.detached {
            try store.update(id: account.id) { _ in
                held.fulfill()
                _ = release.wait(timeout: .now() + 10)
            }
        }
        await fulfillment(of: [held], timeout: 2)
        let editing = Task.detached { try service.clearChat(accountId: account.id) }
        let deadline = Date().addingTimeInterval(2)
        while service.busyAction(accountId: account.id) == nil && Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(service.busyAction(accountId: account.id), .edit)
        do {
            try await service.run(accountId: account.id, action: .send) { XCTFail("overlap") }
            XCTFail("expected busy")
        } catch is HarkError {}
        let value = try await service.run(accountId: "other", action: .refresh) { 1 }
        XCTAssertEqual(value, 1)
        release.signal()
        _ = try await holder.value
        try await editing.value
        XCTAssertFalse(service.anyBusy)
        XCTAssertTrue(store.account(id: account.id)?.messages.isEmpty == true)
    }

    func testLocalEditsPreserveMetadataAndReleaseSlotAfterRejectedMutation() throws {
        let (dir, store, account, service) = try localEditFixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("hark-v1.json")
        try service.discardMessage(accountId: account.id, clientId: "pending")
        XCTAssertEqual(store.account(id: account.id)?.messages.map(\.clientId), ["sent"])
        XCTAssertFalse(service.anyBusy)
        let before = try Data(contentsOf: file)
        XCTAssertThrowsError(try service.discardMessage(accountId: account.id, clientId: "sent"))
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertFalse(service.anyBusy)
        try service.abandonApproval(accountId: account.id)
        XCTAssertNil(store.account(id: account.id)?.approval)
        XCTAssertEqual(store.account(id: account.id)?.messages.first?.state, .unknown)
        XCTAssertThrowsError(try service.abandonApproval(accountId: account.id))
        XCTAssertFalse(service.anyBusy)
        try service.clearChat(accountId: account.id)
        var expected = account
        expected.messages = []
        expected.approval = nil
        expected.threadUrl = nil
        expected.unreadCount = 0
        XCTAssertEqual(store.account(id: account.id), expected)
        XCTAssertEqual(AccountStore(directory: dir).account(id: account.id), expected)
        XCTAssertFalse(service.anyBusy)
    }

    func testLocalEditWriteFailurePreservesMemoryAndReleasesSlot() throws {
        let (dir, store, account, service) = try localEditFixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        // A non-empty directory at the temp-file path deterministically prevents saving.
        let blocked = dir.appendingPathComponent("hark-v1.tmp")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: blocked.appendingPathComponent("marker"))
        let file = dir.appendingPathComponent("hark-v1.json")
        let before = try Data(contentsOf: file)
        XCTAssertThrowsError(try service.clearChat(accountId: account.id)) {
            XCTAssertNotNil($0 as? AccountStore.StoreError)
        }
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(store.account(id: account.id), account)
        XCTAssertFalse(service.anyBusy)
        try FileManager.default.removeItem(at: blocked)
        try service.clearChat(accountId: account.id)
        XCTAssertTrue(store.account(id: account.id)?.messages.isEmpty == true)
        XCTAssertFalse(service.anyBusy)
    }

    func testDiscardPreservesLatestReplyAndRollsBackRejectedChange() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AccountStore(directory: dir)
        let id = UUID().uuidString.lowercased()
        let pending = ChatMessage.pendingUser(clientId: "a", content: "one", retryText: "one")
        var synced = ChatMessage.pendingUser(clientId: "b", content: "two", retryText: "two")
        synced.state = .synced
        let reply = ChatMessage.assistant(content: "new")
        try store.insert(Account(id: id, alias: "Test", email: "", subject: "fixture",
                                 expired: false, quota: nil, messages: [pending, synced], threadUrl: nil, approval: nil))
        try store.update(id: id) { $0.messages.append(reply) }
        try store.update(id: id) { try MessageMerge.discardMessage(&$0.messages, clientId: "a") }
        let file = dir.appendingPathComponent("hark-v1.json")
        let before = try Data(contentsOf: file)
        XCTAssertThrowsError(try store.update(id: id) { account in
            account.messages.removeLast()
            try MessageMerge.discardMessage(&account.messages, clientId: "b")
        })
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(store.account(id: id)?.messages, [synced, reply])
        XCTAssertEqual(AccountStore(directory: dir).account(id: id)?.messages, [synced, reply])
    }

    func testFinderCyclesOnlyAcrossMatchingMessages() {
        var finder = ChatFinder()
        let rows = ["Hark Hark", "其他", "hark"].map { ChatMessage.assistant(content: $0) }
        XCTAssertEqual(finder.advance(" Hark ", in: rows), 0)
        XCTAssertEqual(finder.status, "1 / 2")
        XCTAssertEqual(finder.advance("Hark", in: rows), 2)
        XCTAssertEqual(finder.advance("Hark", in: rows), 0)
        XCTAssertEqual(finder.advance("其他", in: rows), 1)
        XCTAssertEqual(finder.advance("Hark", in: rows), 0)
        XCTAssertEqual(finder.advance("Hark", in: [rows[0]]), 0)
        XCTAssertNil(finder.advance("Hark", in: []))
        XCTAssertEqual(finder.status, "无结果")
        XCTAssertNil(finder.advance(" \n", in: rows))
        XCTAssertNil(finder.query)
        XCTAssertEqual(finder.status, "输入关键词搜索")
    }

    func testFinderPreviousWrapsAndHandlesShrinkingResults() {
        var finder = ChatFinder()
        let rows = ["abc", "b", "ab", "a"].map { ChatMessage.assistant(content: $0) }
        XCTAssertEqual(finder.advance("a", in: rows), 0)
        XCTAssertEqual(finder.advance("a", in: rows, backwards: true), 3)
        XCTAssertEqual(finder.status, "3 / 3")
        XCTAssertEqual(finder.advance("a", in: rows, backwards: true), 2)
        XCTAssertEqual(finder.advance("a", in: [rows[0]], backwards: true), 0)
        XCTAssertNil(finder.advance("a", in: [], backwards: true))
        XCTAssertEqual(finder.advance("b", in: rows, backwards: true), 0)
    }

    func testQuotaRefreshFeedback() {
        let message = QuotaRefreshFeedback.message
        XCTAssertNil(message(3, 0, nil))
        XCTAssertEqual(message(0, 0, nil), "暂无可刷新的账号")
        XCTAssertEqual(message(3, 1, "超时"), "已更新 2 个账号，1 个失败")
        XCTAssertEqual(message(1, 1, "超时"), "超时")
        XCTAssertEqual(message(2, 2, nil), "额度更新失败，请稍后重试")
    }

    func testAccountStoreMissingFileAllowsFirstWrite() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AccountStore(directory: dir)
        XCTAssertNil(store.loadError)
        let proxy = "http://127.0.0.1:8080"
        try store.setProxyUrl(proxy)
        let reopened = AccountStore(directory: dir)
        XCTAssertNil(reopened.loadError)
        XCTAssertEqual(reopened.proxyUrl, proxy)
    }

    func testAccountStoreUnreadablePathRefusesWrite() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: dir) }
        let file = dir.appendingPathComponent("hark-v1.json")
        try fm.createDirectory(at: file, withIntermediateDirectories: true)
        let marker = file.appendingPathComponent("marker")
        let original = Data("keep".utf8)
        try original.write(to: marker)
        XCTAssertThrowsError(try Data(contentsOf: file))

        let store = AccountStore(directory: dir)
        let loadError = try XCTUnwrap(store.loadError)
        XCTAssertThrowsError(try store.setProxyUrl("http://127.0.0.1:8080")) {
            XCTAssertEqual(($0 as? AccountStore.StoreError)?.message, loadError)
        }
        XCTAssertNil(store.proxyUrl)
        XCTAssertEqual(try Data(contentsOf: marker), original)
        XCTAssertFalse(fm.fileExists(atPath: dir.appendingPathComponent("hark-v1.tmp").path))
    }

    func testAccountStoreCorruptFilesRefuseWritesAndPreserveOriginal() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let file = dir.appendingPathComponent("hark-v1.json")
        let id = "abcdef00-0000-4000-8000-000000000001"
        let account = Account(id: id, alias: "Test", email: "", subject: "fixture",
                              expired: false, quota: nil, messages: [], threadUrl: nil, approval: nil)
        for json in ["{", #"{"accounts":false}"#, #"{"deleting":["not-a-uuid"]}"#,
                     #"{"accounts":[{"id":"\#(id)","alias":"Test","subject":"fixture"}],"deleting":["\#(id)"]}"#] {
            let original = Data(json.utf8)
            try original.write(to: file)
            let store = AccountStore(directory: dir)
            let loadError = try XCTUnwrap(store.loadError)
            XCTAssertTrue(store.accounts.isEmpty)
            XCTAssertTrue(store.pendingDeletions.isEmpty)
            let writes: [() throws -> Void] = [
                { try store.insert(account) },
                { _ = try store.update(id: id) { _ in XCTFail("Mutation closure ran") } },
                { try store.retire(id: id) },
                { try store.forget(id: id) },
                { try store.setProxyUrl(nil) },
            ]
            for write in writes {
                XCTAssertThrowsError(try write()) {
                    XCTAssertEqual(($0 as? AccountStore.StoreError)?.message, loadError)
                }
            }
            XCTAssertEqual(try Data(contentsOf: file), original)
            XCTAssertFalse(fm.fileExists(atPath: dir.appendingPathComponent("hark-v1.tmp").path))
        }
    }

    func testRetryNeverDropsFiles() throws {
        let plain = ChatMessage.pendingUser(clientId: "a", content: "hello", retryText: "hello")
        XCTAssertEqual(try ChatService.retryPrompt(plain), "hello")
        for text in ["", "hello"] {
            var msg = ChatMessage.pendingUser(clientId: "b", content: text + "\n[附件：a.pdf]", retryText: text)
            XCTAssertThrowsError(try ChatService.retryPrompt(msg))
            msg.retryText = nil
            XCTAssertThrowsError(try ChatService.retryPrompt(msg))
        }
    }

    func testBoundedFileRead() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let bytes = Data(repeating: 1, count: 262145)
        try bytes.write(to: url)
        XCTAssertThrowsError(try AttachmentReader.read(url, limit: bytes.count - 1))
        XCTAssertEqual(try AttachmentReader.read(url, limit: bytes.count), bytes)
        try Data().write(to: url)
        XCTAssertThrowsError(try AttachmentReader.read(url, limit: 1))
    }

    func testExclusiveWorkerAndCancellation() async throws {
        let service = ChatService()
        let entered = expectation(description: "running")
        let outer = Task {
            try await service.run(accountId: "a", action: .send) {
                entered.fulfill()
                try await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
        defer { outer.cancel() }
        await fulfillment(of: [entered], timeout: 2)
        do {
            try await service.run(accountId: "a", action: .refresh) { XCTFail("overlap") }
            XCTFail("expected busy")
        } catch is HarkError {}
        let value = try await service.run(accountId: "b", action: .refresh) { 1 }
        XCTAssertEqual(value, 1)
        service.cancel(accountId: "a")
        do {
            try await outer.value
            XCTFail("worker did not stop")
        } catch is CancellationError {}
        XCTAssertFalse(service.anyBusy)
        try await service.run(accountId: "a", action: .refresh) {}
    }
}
