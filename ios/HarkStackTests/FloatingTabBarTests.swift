import XCTest
import UIKit
@testable import HarkStack

final class FloatingTabBarTests: XCTestCase {
    @MainActor private func descendants(_ view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }

    @MainActor func testFloatingMaterialHasCenteredControlsAndContentUnderlayAtNarrowWidths() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AccountStore(directory: directory)
        let list = AccountListViewController(store: store)
        let settings = SettingsViewController(store: store)
        let navigation = UINavigationController(rootViewController: list)
        let tabs = FloatingTabBarController()
        tabs.viewControllers = [navigation, UINavigationController(rootViewController: settings)]
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = tabs
        window.isHidden = false
        defer { window.isHidden = true }
        for width in [CGFloat(320), 390, 440] {
            window.frame.size.width = width
            window.setNeedsLayout()
            window.layoutIfNeeded()
            tabs.view.layoutIfNeeded()
            let views = descendants(tabs.view)
            let capsule = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "tabs.glass" })
            let glass = try XCTUnwrap(capsule.subviews.compactMap { $0 as? UIVisualEffectView }.first)
            XCTAssertTrue(glass.effect is UIBlurEffect)
            XCTAssertEqual(capsule.frame.height, Theme.Layout.TabBar.height, accuracy: 1)
            XCTAssertGreaterThanOrEqual(capsule.frame.minX, Theme.Layout.TabBar.sideInset - 1)
            XCTAssertLessThanOrEqual(capsule.frame.maxX, width - Theme.Layout.TabBar.sideInset + 1)
            for index in 0..<2 {
                let icon = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "tabs.icon.\(index)" })
                let iconFrame = icon.convert(icon.bounds, to: capsule)
                XCTAssertEqual(iconFrame.height, 24, accuracy: 0.5)
                XCTAssertGreaterThan(iconFrame.minY, Theme.Layout.TabBar.selectionInset)
            }
            let settingsButton = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "tabs.settings" } as? UIButton)
            settingsButton.sendActions(for: .touchUpInside)
            tabs.view.layoutIfNeeded()
            XCTAssertEqual(tabs.selectedIndex, 1)
            XCTAssertTrue(settingsButton.isSelected)
            let selection = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "tabs.selection" })
            XCTAssertEqual(selection.frame.minX, capsule.bounds.midX, accuracy: 1)
            let table = try XCTUnwrap(descendants(settings.view).compactMap { $0 as? UITableView }.first)
            XCTAssertGreaterThan(table.convert(table.bounds, to: tabs.view).maxY, capsule.frame.maxY)
            XCTAssertGreaterThanOrEqual(table.contentInset.bottom, Theme.Layout.TabBar.height)
            let chatsButton = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "tabs.chats" } as? UIButton)
            chatsButton.sendActions(for: .touchUpInside)
        }
        let detail = UIViewController()
        detail.hidesBottomBarWhenPushed = true
        navigation.pushViewController(detail, animated: false)
        let capsule = try XCTUnwrap(descendants(tabs.view).first { $0.accessibilityIdentifier == "tabs.glass" })
        XCTAssertTrue(capsule.isHidden)
        navigation.popViewController(animated: false)
        XCTAssertFalse(capsule.isHidden)
    }
}
