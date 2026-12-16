import XCTest
import UIKit
@testable import HarkStack

final class ChatScaleLayoutTests: XCTestCase {
    @MainActor private func descendants(_ view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }

    @MainActor private func element<T: UIView>(_ identifier: String, in root: UIView) throws -> T {
        try XCTUnwrap(descendants(root).first { $0.accessibilityIdentifier == identifier } as? T)
    }

    @MainActor func testSendAndStopKeepSameDiscAndHitArea() throws {
        let button = ComposerActionButton(frame: CGRect(x: 0, y: 0, width: 44, height: 45))
        for stopping in [false, true, false] {
            button.configure(stopping: stopping, expired: false)
            button.layoutIfNeeded()
            let disc = try XCTUnwrap(button.subviews.first { $0.backgroundColor == Theme.primaryFill })
            XCTAssertEqual(disc.bounds.width, 33, accuracy: 0.5)
            XCTAssertEqual(disc.bounds.height, 33, accuracy: 0.5)
            XCTAssertTrue(button.bounds.contains(disc.frame))
            XCTAssertEqual(disc.center.x, button.bounds.midX, accuracy: 0.5)
            XCTAssertEqual(disc.center.y, button.bounds.midY, accuracy: 0.5)
            XCTAssertEqual(button.accessibilityLabel, stopping ? "停止等待" : "发送")
        }
    }

    @MainActor func testMultilineComposerAndBannerLeaveTranscriptSpaceAtNarrowWidths() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let chat = ChatViewController(store: AccountStore(directory: directory), accountId: UUID().uuidString)
        chat.loadViewIfNeeded()
        let input: UITextView = try element("chat.input", in: chat.view)
        let attach: UIButton = try element("chat.attach", in: chat.view)
        let send: UIButton = try element("chat.send", in: chat.view)
        let table: UITableView = try element("chat.messages", in: chat.view)
        let composer: UIView = try element("chat.composer", in: chat.view)
        for width in [CGFloat(320), 390, 844] {
            chat.view.frame = CGRect(x: 0, y: 0, width: width, height: 600)
            for text in ["Hi", "First line\nSecond line\nThird line\nFourth line"] {
                input.text = text
                chat.textViewDidChange(input)
                chat.view.setNeedsLayout()
                chat.view.layoutIfNeeded()
                chat.view.layoutIfNeeded()
                XCTAssertEqual(attach.bounds.width, 40, accuracy: 1)
                XCTAssertEqual(send.bounds.width, 44, accuracy: 1)
                XCTAssertGreaterThanOrEqual(input.bounds.height, 33)
                XCTAssertLessThanOrEqual(input.bounds.height, 132)
                let fieldFrame = input.convert(input.bounds, to: chat.view)
                let sendFrame = send.convert(send.bounds, to: chat.view)
                XCTAssertLessThanOrEqual(fieldFrame.maxX, sendFrame.minX + 2)
                XCTAssertLessThanOrEqual(table.frame.maxY, composer.frame.minY)
                let glass = try XCTUnwrap(input.superview?.subviews.compactMap { $0 as? GlassSurfaceView }.first)
                XCTAssertEqual(glass.layer.cornerRadius, 16.5, accuracy: 0.5)
            }
        }
        // A real failed batch surfaces the production notice. It must occupy
        // its own row, and closing it must return that space to the transcript.
        let importTask = try XCTUnwrap(chat.importDocuments([directory.appendingPathComponent("missing.txt")]))
        await importTask.value
        chat.view.layoutIfNeeded()
        let banner: NoticeBannerView = try element("notice.banner", in: chat.view)
        let close: UIButton = try element("notice.close", in: chat.view)
        let bannerFrame = banner.convert(banner.bounds, to: chat.view)
        XCTAssertLessThanOrEqual(bannerFrame.maxY, table.frame.minY)
        XCTAssertGreaterThanOrEqual(banner.bounds.height, 44)
        XCTAssertGreaterThanOrEqual(close.bounds.width, 44)
        let oldTop = table.frame.minY
        close.sendActions(for: .touchUpInside)
        chat.view.layoutIfNeeded()
        XCTAssertLessThan(table.frame.minY, oldTop)
        XCTAssertFalse(descendants(chat.view).contains { $0.accessibilityIdentifier == "notice.banner" })
    }
}
