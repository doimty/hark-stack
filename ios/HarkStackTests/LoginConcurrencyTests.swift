import XCTest
@testable import HarkStack

/// Exercises service leases with temporary records, without opening a browser,
/// contacting Hark or touching a real session vault.
final class LoginConcurrencyTests: XCTestCase {
    private func fixture() throws -> (URL, AccountStore, Account, Account, ChatService) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AccountStore(directory: directory)
        func account(_ name: String) -> Account {
            Account(id: UUID().uuidString.lowercased(), alias: name, email: "",
                    subject: "fixture:\(name)", expired: true, quota: nil,
                    messages: [], threadUrl: nil, approval: nil)
        }
        let first = account("first"), second = account("second")
        try store.insert(first)
        try store.insert(second)
        return (directory, store, first, second, ChatService(store: store))
    }

    func testReauthenticationBlocksSameAccountWorkThroughPersistence() async throws {
        let (dir, store, first, second, service) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("hark-v1.json")
        let original = try Data(contentsOf: file)
        let lease = try service.beginLogin(existingId: first.id)
        defer { lease.finish() }
        XCTAssertEqual(service.busyAction(accountId: first.id), .login)
        XCTAssertTrue(service.loginInFlight)
        for action in [ChatService.BusyAction.send, .approval, .refresh] {
            do {
                try await service.run(accountId: first.id, action: action) { XCTFail("overlap") }
                XCTFail("work started during login")
            } catch let error as HarkError {
                XCTAssertEqual(error.message, "请等待当前操作完成")
            }
        }
        XCTAssertThrowsError(try service.removeAccount(accountId: first.id) { _ in
            XCTFail("cleanup started during login")
        })
        XCTAssertThrowsError(try service.renameAccount(accountId: first.id, alias: "changed"))
        XCTAssertThrowsError(try service.clearChat(accountId: first.id))
        XCTAssertEqual(store.account(id: first.id), first)
        XCTAssertEqual(try Data(contentsOf: file), original)
        let value = try await service.run(accountId: second.id, action: .refresh) { 42 }
        XCTAssertEqual(value, 42)
        // Simulate finishLogin's last account write while the lease is held.
        try store.update(id: first.id) { $0.expired = false }
        XCTAssertEqual(service.busyAction(accountId: first.id), .login)
        XCTAssertTrue(lease.finish())
        XCTAssertFalse(service.anyBusy)
        XCTAssertFalse(service.loginInFlight)
        XCTAssertEqual(AccountStore(directory: dir).account(id: first.id)?.expired, false)
        try service.renameAccount(accountId: first.id, alias: "after login")
        XCTAssertEqual(store.account(id: first.id)?.alias, "after login")
    }

    func testNewAndExistingLoginsAreGloballyExclusiveAndReleaseOnce() throws {
        let (dir, _, first, second, service) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let firstLease = try service.beginLogin(existingId: nil)
        XCTAssertTrue(service.anyBusy)
        XCTAssertTrue(service.loginInFlight)
        for id in [nil, first.id, second.id] {
            XCTAssertThrowsError(try service.beginLogin(existingId: id)) {
                XCTAssertEqual(($0 as? HarkError)?.message, "请先完成当前登录")
            }
        }
        XCTAssertTrue(firstLease.finish())
        let secondLease = try service.beginLogin(existingId: second.id)
        defer { secondLease.finish() }
        XCTAssertFalse(firstLease.finish()) // Late completion cannot release a newer login.
        XCTAssertEqual(service.busyAction(accountId: second.id), .login)
        XCTAssertThrowsError(try service.beginLogin(existingId: first.id))
        XCTAssertTrue(secondLease.finish())
        XCTAssertFalse(service.anyBusy)
    }

    func testBusyAccountRejectsLoginWithoutTakingGlobalSlot() async throws {
        let (dir, _, first, second, service) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let entered = expectation(description: "existing worker")
        let worker = Task {
            try await service.run(accountId: first.id, action: .send) {
                entered.fulfill()
                try await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
        defer { worker.cancel() }
        await fulfillment(of: [entered], timeout: 3)
        XCTAssertThrowsError(try service.beginLogin(existingId: first.id)) {
            XCTAssertEqual(($0 as? HarkError)?.message, "请等待当前操作完成")
        }
        XCTAssertFalse(service.loginInFlight)
        let lease = try service.beginLogin(existingId: second.id)
        XCTAssertEqual(service.busyAction(accountId: first.id), .send)
        XCTAssertTrue(lease.finish())
        service.cancel(accountId: first.id)
        do {
            try await worker.value
            XCTFail("worker did not stop")
        } catch is CancellationError {}
        XCTAssertFalse(service.anyBusy)
    }

    func testMissingRetiredAndAbandonedLoginsLeaveNoLease() throws {
        let (dir, store, first, second, service) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertThrowsError(try service.beginLogin(existingId: "archive:test"))
        XCTAssertFalse(service.anyBusy)
        try store.retire(id: first.id)
        XCTAssertThrowsError(try service.beginLogin(existingId: first.id))
        XCTAssertFalse(service.anyBusy)
        XCTAssertEqual(store.pendingDeletions, [first.id])
        var abandoned: ChatService.LoginLease? = try service.beginLogin(existingId: second.id)
        XCTAssertNotNil(abandoned)
        XCTAssertTrue(service.loginInFlight)
        abandoned = nil
        XCTAssertFalse(service.anyBusy)
        let retry = try service.beginLogin(existingId: second.id)
        XCTAssertTrue(retry.finish())
    }
}
