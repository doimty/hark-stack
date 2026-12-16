import XCTest
import UIKit
@testable import HarkStack

final class AttachmentImportTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func file(_ name: String, bytes: Data, in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try bytes.write(to: url)
        return url
    }

    private func existing(_ count: Int = 1, bytes: Int = 1) -> [UploadAttachment] {
        (0..<count).map {
            UploadAttachment(name: "existing-\($0).txt", mimeType: "text/plain",
                             data: Data(repeating: 7, count: bytes))
        }
    }

    func testWholeBatchFitsExactCountAndCombinedByteLimit() throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let old = existing(bytes: AttachmentReader.maximumBytes - 5)
        let first = try file("first.txt", bytes: Data([1, 2]), in: dir)
        let second = try file("second.bin", bytes: Data([3, 4, 5]), in: dir)
        let staged = try AttachmentReader.readBatch([first, second], existing: old)
        XCTAssertEqual(staged.map(\.name), ["first.txt", "second.bin"])
        XCTAssertEqual(staged.map(\.data), [Data([1, 2]), Data([3, 4, 5])])
        XCTAssertEqual(staged[0].mimeType, "text/plain")
        XCTAssertNoThrow(try AttachmentReader.validate(old + staged))
        XCTAssertEqual(old.count, 1)
        XCTAssertEqual(old[0].data.count, AttachmentReader.maximumBytes - 5)
    }

    func testOverCountIsRejectedBeforeAnyFileRead() throws {
        let old = existing(2)
        var reads = 0
        XCTAssertThrowsError(try AttachmentReader.readBatch(
            [URL(fileURLWithPath: "/first"), URL(fileURLWithPath: "/second")], existing: old
        ) { _, _ in
            reads += 1
            return Data([1])
        }) {
            XCTAssertEqual(($0 as? HarkError)?.message, AttachmentReader.invalid.message)
        }
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(old.map(\.name), ["existing-0.txt", "existing-1.txt"])
    }

    func testSecondFileOverLimitEmptyOrUnreadableNeverReturnsPartialBatch() throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = try file("first.txt", bytes: Data([1, 2]), in: dir)
        let over = try file("over.txt", bytes: Data([3, 4, 5, 6]), in: dir)
        let empty = try file("empty.txt", bytes: Data(), in: dir)
        let missing = dir.appendingPathComponent("missing.txt")
        let old = existing(bytes: AttachmentReader.maximumBytes - 5)
        for second in [over, empty, missing] {
            var reads: [URL] = []
            XCTAssertThrowsError(try AttachmentReader.readBatch([first, second], existing: old) { url, limit in
                reads.append(url)
                return try AttachmentReader.read(url, limit: limit)
            })
            XCTAssertEqual(reads, [first, second])
            XCTAssertEqual(old.count, 1)
            XCTAssertEqual(old[0].data.count, AttachmentReader.maximumBytes - 5)
        }
    }

    @MainActor private func views(in view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { views(in: $0) }
    }

    @MainActor private func control<T: UIView>(_ identifier: String, in chat: ChatViewController) throws -> T {
        try XCTUnwrap(views(in: chat.view).first { $0.accessibilityIdentifier == identifier } as? T)
    }

    @MainActor func testReadingLocksRemovalAndFailedBatchPreservesDraftThenUnlocks() async throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let seed = try file("seed.txt", bytes: Data([7]), in: dir)
        let first = try file("first.txt", bytes: Data([1]), in: dir)
        let missing = dir.appendingPathComponent("missing.txt")
        // A missing random account cannot load a vault session or reach Hark.
        let chat = ChatViewController(store: AccountStore(directory: dir), accountId: UUID().uuidString)
        chat.loadViewIfNeeded()
        let input: UITextView = try control("chat.input", in: chat)
        input.text = "Keep my draft"
        chat.textViewDidChange(input)
        let seedTask = try XCTUnwrap(chat.importDocuments([seed]))
        await seedTask.value
        let initial: UILabel = try control("chat.attachments.summary", in: chat)
        let originalSummary = initial.text
        let readStarted = expectation(description: "first selected file is being read")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let task = try XCTUnwrap(chat.importDocuments([first, missing]) { url, limit in
            if url == first {
                readStarted.fulfill()
                guard release.wait(timeout: .now() + 15) == .success else { throw URLError(.timedOut) }
            }
            return try AttachmentReader.read(url, limit: limit)
        })
        await fulfillment(of: [readStarted], timeout: 5)
        let attach: UIButton = try control("chat.attach", in: chat)
        let send: UIButton = try control("chat.send", in: chat)
        let remove: UIButton = try control("chat.attachment.remove.0", in: chat)
        let reading: UILabel = try control("chat.attachments.summary", in: chat)
        XCTAssertFalse(attach.isEnabled)
        XCTAssertFalse(remove.isEnabled)
        XCTAssertFalse(remove.superview?.isUserInteractionEnabled ?? true)
        XCTAssertTrue(send.isHidden || !send.isEnabled)
        XCTAssertTrue(reading.text?.contains("读取中…") == true)
        remove.sendActions(for: .touchUpInside) // Even a queued action cannot mutate the snapshot.
        XCTAssertNil(chat.importDocuments([seed]))
        XCTAssertEqual(input.text, "Keep my draft")
        release.signal()
        await task.value
        let final: UILabel = try control("chat.attachments.summary", in: chat)
        XCTAssertEqual(final.text, originalSummary)
        XCTAssertEqual(input.text, "Keep my draft")
        XCTAssertTrue(attach.isEnabled)
        XCTAssertTrue(send.isEnabled && !send.isHidden)
        let unlocked: UIButton = try control("chat.attachment.remove.0", in: chat)
        XCTAssertTrue(unlocked.isEnabled)
        XCTAssertTrue(unlocked.superview?.isUserInteractionEnabled == true)
        unlocked.sendActions(for: .touchUpInside)
        XCTAssertFalse(views(in: chat.view).contains { $0.accessibilityIdentifier == "chat.attachment.remove.0" })
    }

    @MainActor func testControllerAppendsSuccessfulSelectionOnceAndRejectsWholeOverCountBatch() async throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let urls = try (0..<3).map { try file("\($0).txt", bytes: Data([UInt8($0)]), in: dir) }
        let chat = ChatViewController(store: AccountStore(directory: dir), accountId: UUID().uuidString)
        chat.loadViewIfNeeded()
        let first = try XCTUnwrap(chat.importDocuments([urls[0]]))
        await first.value
        let over = try XCTUnwrap(chat.importDocuments(urls))
        await over.value
        var summary: UILabel = try control("chat.attachments.summary", in: chat)
        XCTAssertTrue(summary.text?.hasPrefix("附件 · 1 个") == true)
        let success = try XCTUnwrap(chat.importDocuments(Array(urls.suffix(2))))
        await success.value
        summary = try control("chat.attachments.summary", in: chat)
        XCTAssertTrue(summary.text?.hasPrefix("附件 · 3 个") == true)
        for index in 0..<3 {
            let remove: UIButton = try control("chat.attachment.remove.\(index)", in: chat)
            XCTAssertEqual(remove.accessibilityLabel, "移除附件：\(index).txt")
        }
    }
}
