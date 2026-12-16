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

    @MainActor func testNativeNavigationKeepsTitleHitAreaAndGlassSize() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = UIViewController()
        root.title = "对话"
        root.navigationItem.backButtonDisplayMode = .minimal
        let navigation = UINavigationController(rootViewController: root)
        let chat = ChatViewController(store: AccountStore(directory: directory), accountId: UUID().uuidString)
        // An off-screen navigation push and assigning a window root do not
        // synchronously load the chat. Build its production navigation item
        // before inspecting it, then let the real container lay it out.
        chat.loadViewIfNeeded()
        navigation.pushViewController(chat, animated: false)
        let host = UIViewController()
        host.addChild(navigation)
        host.view.addSubview(navigation.view)
        navigation.view.frame = host.view.bounds
        navigation.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        navigation.didMove(toParent: host)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        window.setNeedsLayout()
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()
        navigation.view.layoutIfNeeded()
        let title = try XCTUnwrap(chat.navigationItem.titleView as? NavigationTitleButton)
        let glass = try XCTUnwrap(title.subviews.compactMap { $0 as? GlassSurfaceView }.first)
        let titleStack = try XCTUnwrap(title.subviews.compactMap { $0 as? UIStackView }.first)
        let heading = try XCTUnwrap(titleStack.arrangedSubviews.first as? UILabel)
        for (width, height, compact) in [(CGFloat(320), CGFloat(600), false), (390, 600, false),
                                         (844, 390, true), (390, 600, false)] {
            host.setOverrideTraitCollection(UITraitCollection(verticalSizeClass: compact ? .compact : .regular),
                                            forChild: navigation)
            window.frame.size = CGSize(width: width, height: height)
            window.setNeedsLayout()
            window.layoutIfNeeded()
            for text in ["UI 会话 20", "A long account title that must truncate inside the glass"] {
                heading.text = text
                navigation.view.setNeedsLayout()
                navigation.view.layoutIfNeeded()
                navigation.navigationBar.setNeedsLayout()
                navigation.navigationBar.layoutIfNeeded()
                title.layoutIfNeeded()
                XCTAssertEqual(navigation.traitCollection.verticalSizeClass, compact ? .compact : .regular)
                XCTAssertEqual(chat.traitCollection.verticalSizeClass, navigation.traitCollection.verticalSizeClass)
                XCTAssertEqual(title.bounds.height, compact ? 32 : 44, accuracy: 1)
                XCTAssertLessThanOrEqual(title.bounds.width, title.preferredWidth + 1)
                XCTAssertGreaterThanOrEqual(title.bounds.width, 96)
                XCTAssertLessThanOrEqual(title.bounds.width, 184)
                XCTAssertEqual(glass.bounds.height, compact ? 28 : 40, accuracy: 1)
                XCTAssertEqual(glass.bounds.width, title.bounds.width, accuracy: 1)
                let headingFrame = heading.convert(heading.bounds, to: title)
                XCTAssertGreaterThan(headingFrame.width, 0)
                XCTAssertTrue(title.bounds.insetBy(dx: -1, dy: -1).contains(headingFrame))
                let appearance = compact ? chat.navigationItem.compactAppearance : chat.navigationItem.standardAppearance
                let backImage = try XCTUnwrap(appearance?.backButtonAppearance.normal.backgroundImage)
                XCTAssertEqual(backImage.size.height, compact ? 28 : 40, accuracy: 1)
                let search: UIButton = try element("chat.search", in: navigation.navigationBar)
                let titleFrame = title.convert(title.bounds, to: navigation.navigationBar)
                let searchFrame = search.convert(search.bounds, to: navigation.navigationBar)
                XCTAssertLessThanOrEqual(titleFrame.maxX, searchFrame.minX)
            }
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
