import XCTest
import UIKit
@testable import HarkStack

final class MessageCellLayoutTests: XCTestCase {
    private struct Layout {
        let bubble: BubbleView
        let text: UITextView
        let status: UIStackView
        let lines: [CGRect]
    }

    @MainActor private func render(_ message: ChatMessage, width: CGFloat = 390,
                                   cell: MessageCell? = nil, highlight: String? = nil,
                                   legacy: Bool = false) throws -> Layout {
        let cell = cell ?? MessageCell(style: .default, reuseIdentifier: "fixture")
        cell.frame = CGRect(x: 0, y: 0, width: width, height: 400)
        cell.configure(message: message, groupFirst: true, groupLast: true,
                       legacy: legacy, highlight: highlight, cookieHeader: nil, rowWidth: width)
        let size = cell.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        cell.frame.size = CGSize(width: width, height: size.height)
        cell.setNeedsLayout()
        cell.layoutIfNeeded()
        cell.contentView.layoutIfNeeded()

        let bubble = try XCTUnwrap(cell.contentView.subviews.compactMap { $0 as? BubbleView }.first)
        bubble.layoutIfNeeded()
        let text = try XCTUnwrap(bubble.subviews.compactMap { $0 as? UITextView }.first)
        let status = try XCTUnwrap(bubble.subviews.compactMap { $0 as? UIStackView }.first {
            $0.arrangedSubviews.contains { $0 is TicksView }
        })
        status.layoutIfNeeded()
        let manager = text.layoutManager
        manager.ensureLayout(for: text.textContainer)
        var lines: [CGRect] = []
        manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) {
            _, used, _, _, _ in
            if used.width > 0 {
                lines.append(text.convert(used.offsetBy(dx: text.textContainerInset.left,
                                                        dy: text.textContainerInset.top), to: bubble))
            }
        }
        XCTAssertGreaterThan(bubble.bounds.width, 0)
        XCTAssertGreaterThan(bubble.bounds.height, 0)
        XCTAssertLessThanOrEqual(bubble.bounds.width, Theme.Layout.bubbleWidth(for: width) + 1)
        XCTAssertEqual(text.textContainer.size.width, text.bounds.width, accuracy: 1)
        XCTAssertLessThanOrEqual(ceil(manager.usedRect(for: text.textContainer).height), text.bounds.height + 1)
        XCTAssertFalse(status.isHidden)
        XCTAssertGreaterThan(status.bounds.width, 0)
        XCTAssertGreaterThan(status.bounds.height, 0)
        XCTAssertTrue(bubble.bounds.insetBy(dx: -1, dy: -1).contains(status.frame))
        for line in lines {
            XCTAssertFalse(line.intersects(status.frame.insetBy(dx: 0.5, dy: 0.5)),
                           "Text \(line) overlaps status \(status.frame): \(message.content)")
        }
        return Layout(bubble: bubble, text: text, status: status, lines: lines)
    }

    @MainActor func testShortArabicAndHebrewUseCompactBubbleAndSeparateStatusRow() throws {
        for content in ["مرحبا", "שלום"] {
            for outgoing in [false, true] {
                var message = ChatMessage.assistant(content: content)
                if outgoing { message.role = "user" }
                let layout = try render(message)
                let last = try XCTUnwrap(layout.lines.last)
                XCTAssertGreaterThanOrEqual(layout.status.frame.minY, last.maxY - 1)
                XCTAssertLessThan(layout.bubble.bounds.width, 160)
            }
        }
    }

    @MainActor func testRTLOnEarlierLineStillReservesStatusRowAfterLatinLastLine() throws {
        let layout = try render(.assistant(content: "שלום\nhello"))
        XCTAssertEqual(layout.lines.count, 2)
        let last = try XCTUnwrap(layout.lines.last)
        XCTAssertGreaterThanOrEqual(layout.status.frame.minY, last.maxY - 1)
    }

    @MainActor func testShortLatinTextKeepsInlineStatusAndLongContentDoesNotOverlap() throws {
        let short = try render(.assistant(content: "Hi"))
        let last = try XCTUnwrap(short.lines.last)
        XCTAssertLessThan(short.status.frame.minY, last.maxY)
        XCTAssertGreaterThanOrEqual(short.status.frame.minX, last.maxX)
        for content in [String(repeating: "A long message with words. ", count: 8),
                        "https://example.invalid/" + String(repeating: "long-path-", count: 24),
                        String(repeating: "👨‍👩‍👧‍👦👍🏽🌍 ", count: 12)] {
            for width in [CGFloat(320), 430, 844] {
                _ = try render(.assistant(content: content), width: width)
            }
        }
    }

    @MainActor func testPendingToSyncedAndHighlightReconfigureAtSameWidth() throws {
        let cell = MessageCell(style: .default, reuseIdentifier: "fixture")
        var message = ChatMessage.pendingUser(clientId: "layout-test", content: "שלום\nhello",
                                              retryText: "שלום\nhello")
        let pending = try render(message, cell: cell)
        let before = pending.bubble.bounds.size
        let ticks = try XCTUnwrap(pending.status.arrangedSubviews.compactMap { $0 as? TicksView }.first)
        XCTAssertEqual(ticks.kind, .clock)
        message.state = .synced
        let synced = try render(message, cell: cell, highlight: "hello")
        XCTAssertEqual(ticks.kind, .double)
        XCTAssertEqual(synced.bubble.bounds.width, before.width, accuracy: 1)
        XCTAssertEqual(synced.bubble.bounds.height, before.height, accuracy: 1)
        let last = try XCTUnwrap(synced.lines.last)
        XCTAssertGreaterThanOrEqual(synced.status.frame.minY, last.maxY - 1)
        let legacy = try render(message, cell: cell, legacy: true)
        XCTAssertTrue(ticks.isHidden)
        XCTAssertGreaterThanOrEqual(legacy.status.frame.minY, try XCTUnwrap(legacy.lines.last).maxY - 1)
    }

    @MainActor func testTrailingNewlineAndChineseTextDoNotClipOrOverlapTimestamp() throws {
        for width in [CGFloat(320), 430, 844] {
            for content in ["最后一行\n", "第一行\n第二行\n\n", String(repeating: "把重要的事情先做好，再留一点时间休息。", count: 6)] {
                let layout = try render(.assistant(content: content), width: width)
                let manager = layout.text.layoutManager
                if manager.extraLineFragmentTextContainer === layout.text.textContainer {
                    XCTAssertLessThanOrEqual(manager.extraLineFragmentUsedRect.maxY, layout.text.bounds.height + 1)
                }
                XCTAssertEqual(layout.text.font?.pointSize, 16)
            }
        }
    }

    @MainActor func testOrphanedPendingShowsRecoveryWhileLivePendingAndArchiveDoNot() throws {
        let cell = MessageCell(style: .default, reuseIdentifier: "recovery")
        let message = ChatMessage.pendingUser(clientId: "orphan", content: "Original", retryText: "Original")
        func configure(active: Bool, legacy: Bool = false) {
            cell.configure(message: message, groupFirst: true, groupLast: true, legacy: legacy,
                           highlight: nil, cookieHeader: nil, rowWidth: 390, pendingIsActive: active)
        }
        configure(active: true)
        let action = try XCTUnwrap(cell.contentView.subviews.compactMap { $0 as? UIButton }.first)
        let bubble = try XCTUnwrap(cell.contentView.subviews.compactMap { $0 as? BubbleView }.first)
        let status = try XCTUnwrap(bubble.subviews.compactMap { $0 as? UIStackView }.first {
            $0.accessibilityIdentifier == "message.status.orphan"
        })
        let ticks = try XCTUnwrap(status.arrangedSubviews.compactMap { $0 as? TicksView }.first)
        XCTAssertTrue(action.isHidden)
        XCTAssertEqual(status.accessibilityValue, "pending")
        XCTAssertEqual(ticks.kind, .clock)
        configure(active: false)
        XCTAssertFalse(action.isHidden)
        XCTAssertEqual(action.accessibilityIdentifier, "message.recovery.orphan")
        XCTAssertEqual(status.accessibilityValue, "unknown")
        XCTAssertEqual(ticks.kind, .none)
        var handled = 0
        cell.onAlert = { handled += 1 }
        action.sendActions(for: .touchUpInside)
        XCTAssertEqual(handled, 1)
        configure(active: false, legacy: true)
        XCTAssertTrue(action.isHidden)
        configure(active: true)
        XCTAssertTrue(action.isHidden)
        XCTAssertEqual(ticks.kind, .clock)
    }
}
