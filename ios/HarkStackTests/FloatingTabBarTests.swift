import XCTest
import UIKit
@testable import HarkStack

final class FloatingTabBarTests: XCTestCase {
    @MainActor private func descendants(_ view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }

    @MainActor private func waitForNavigation(_ navigation: UINavigationController,
                                             showing controller: UIViewController,
                                             capsule: UIView, hidden: Bool) async {
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            navigation.visibleViewController === controller &&
                controller.viewIfLoaded?.window != nil &&
                navigation.transitionCoordinator == nil && capsule.isHidden == hidden
        }, object: nil)
        settled.expectationDescription = "Show \(type(of: controller)), capsule hidden=\(hidden)"
        await fulfillment(of: [settled], timeout: 5)
        XCTAssertTrue(navigation.visibleViewController === controller,
                      "visible=\(String(describing: navigation.visibleViewController)); top=\(String(describing: navigation.topViewController))")
        XCTAssertNotNil(controller.viewIfLoaded?.window, "Visible page must be connected to the test window")
        XCTAssertNil(navigation.transitionCoordinator, "Navigation transition must finish before the next action")
    }

    @MainActor func testFloatingMaterialHasCenteredControlsAndContentUnderlayAtNarrowWidths() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AccountStore(directory: directory)
        let list = AccountListViewController(store: store)
        let settings = SettingsViewController(store: store)
        let navigation = UINavigationController(rootViewController: list)
        let tabs = FloatingTabBarController()
        tabs.viewControllers = [navigation, UINavigationController(rootViewController: settings)]
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let previousKey = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = tabs
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousKey?.makeKey()
        }
        let capsule = try XCTUnwrap(descendants(tabs.view).first { $0.accessibilityIdentifier == "tabs.glass" })
        await waitForNavigation(navigation, showing: list, capsule: capsule, hidden: false)
        XCTAssertTrue(navigation.delegate === tabs)
        let initialChats = try XCTUnwrap(descendants(capsule).first { $0.accessibilityIdentifier == "tabs.chats" } as? UIButton)
        let initialSettings = try XCTUnwrap(descendants(capsule).first { $0.accessibilityIdentifier == "tabs.settings" } as? UIButton)
        XCTAssertTrue(initialChats.isSelected, "The initial tab must be selected after assigning navigation stacks")
        XCTAssertTrue(initialChats.accessibilityTraits.contains(.selected))
        XCTAssertFalse(initialSettings.isSelected)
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
            let settingsNavigation = try XCTUnwrap(settings.navigationController)
            await waitForNavigation(settingsNavigation, showing: settings, capsule: capsule, hidden: false)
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
            await waitForNavigation(navigation, showing: list, capsule: capsule, hidden: false)
        }
        let detail = UIViewController()
        detail.hidesBottomBarWhenPushed = true
        navigation.pushViewController(detail, animated: false)
        await waitForNavigation(navigation, showing: detail, capsule: capsule, hidden: true)
        XCTAssertTrue(capsule.isHidden)
        navigation.popViewController(animated: false)
        await waitForNavigation(navigation, showing: list, capsule: capsule, hidden: false)
        XCTAssertFalse(capsule.isHidden)
    }
}
