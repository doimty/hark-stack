import XCTest
import UIKit
@testable import HarkStack

final class AccountRowsTests: XCTestCase {
    private let first = IndexPath(row: 0, section: 0)
    private let second = IndexPath(row: 1, section: 0)
    private let archive = AccountStore.LegacyAccount(id: "archive:test", alias: "Archive", messages: [])

    private func account(_ name: String, times: [UInt64] = []) -> Account {
        let messages = times.map { time -> ChatMessage in
            var message = ChatMessage.assistant(content: "fixture")
            message.createdAtMs = time
            return message
        }
        return Account(id: UUID().uuidString.lowercased(), alias: name, email: "\(name)@example.invalid",
                       subject: name, expired: false, quota: nil, messages: messages,
                       threadUrl: nil, approval: nil)
    }

    func testPinnedSortBeforeAndAfterTableRefreshKeepsOriginalIdentity() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AccountStore(directory: dir)
        let a = account("Alpha", times: [40, 10])
        let b = account("Beta", times: [20])
        try store.insert(b)
        try store.insert(a)
        let old = AccountRows(accounts: store.accounts)
        let id = try XCTUnwrap(old[first]?.targetID)
        XCTAssertEqual(id, a.id)
        try store.update(id: b.id) { $0.pinned = true }
        XCTAssertEqual(old.target(at: first, matching: id, in: store)?.targetID, a.id)
        let refreshed = AccountRows(accounts: store.accounts)
        XCTAssertEqual(refreshed[first]?.targetID, b.id)
        XCTAssertNil(refreshed.target(at: first, matching: id, in: store))
        XCTAssertEqual(refreshed.target(at: second, matching: id, in: store)?.targetID, a.id)
        XCTAssertNil(refreshed.target(at: first, matching: nil, in: store))
    }

    func testRetiredRowCannotOpenOrOfferActionsOnReplacement() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AccountStore(directory: dir)
        let a = account("Alpha", times: [20])
        let b = account("Beta", times: [10])
        try store.insert(a)
        try store.insert(b)
        let old = AccountRows(accounts: store.accounts)
        try store.retire(id: a.id)
        XCTAssertEqual(old.count(in: 0), 2)
        XCTAssertNil(old.target(at: first, matching: a.id, in: store))
        XCTAssertEqual(old.target(at: second, matching: b.id, in: store)?.targetID, b.id)
        let refreshed = AccountRows(accounts: store.accounts)
        XCTAssertNil(refreshed.target(at: first, matching: a.id, in: store))
        XCTAssertNil(refreshed[second])
        XCTAssertNil(refreshed.target(at: second, matching: b.id, in: store))
        XCTAssertEqual(AccountStore(directory: dir).pendingDeletions, [a.id])
    }

    func testSettingsPreservesOrderAndRejectsShiftIntoArchive() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AccountStore(directory: dir)
        let a = account("Alpha")
        let b = account("Beta", times: [100])
        try store.insert(a)
        try store.insert(b)
        let old = AccountRows(settings: store.accounts, legacy: [archive])
        let third = IndexPath(row: 2, section: 0)
        XCTAssertEqual(old[first]?.targetID, a.id)
        XCTAssertEqual(old[second]?.targetID, b.id)
        try store.retire(id: a.id)
        XCTAssertEqual(old.target(at: third, matching: archive.id, in: store)?.targetID, archive.id)
        let current = AccountRows(settings: store.accounts, legacy: [archive])
        XCTAssertNil(current.target(at: second, matching: b.id, in: store))
        XCTAssertEqual(current[second]?.targetID, archive.id)
        XCTAssertNil(current[third])
        XCTAssertNil(current[IndexPath(row: 0, section: 1)]?.targetID)
    }

    func testSearchAndPlaceholderRowsAreNotAccountTargets() {
        let a = account("Alpha")
        let items = [archive]
        let archivePath = IndexPath(row: 0, section: 1)
        let email = AccountRows(accounts: [a], legacy: items, query: "@EXAMPLE")
        XCTAssertEqual(email[first]?.targetID, a.id)
        XCTAssertEqual(email.sectionCount, 1)
        XCTAssertNil(email[archivePath])
        let match = AccountRows(accounts: [a], legacy: items, query: "arch")
        XCTAssertEqual(match.sectionCount, 2)
        XCTAssertTrue(match.hasAccounts)
        XCTAssertNil(match[first]?.targetID)
        XCTAssertEqual(match[archivePath]?.targetID, archive.id)
        let login = AccountRows(legacy: items)
        XCTAssertEqual(login[first]?.targetID, "login")
        XCTAssertNil(login[second])
        let none = AccountRows(accounts: [a], legacy: items, query: "not found")
        XCTAssertTrue(none.hasAccounts)
        XCTAssertEqual(none.count(in: 0), 1)
        XCTAssertNil(none[first]?.targetID)
        XCTAssertNil(none[archivePath])
        XCTAssertNil(none[IndexPath(row: -1, section: 0)])
        XCTAssertEqual(none.count(in: -1), 0)
        XCTAssertEqual(AccountRows().count(in: 0), 0)
        let settings = AccountRows(settings: [], legacy: [])
        XCTAssertEqual(settings.count(in: 0), 1)
        XCTAssertNil(settings[first]?.targetID)
    }
}
