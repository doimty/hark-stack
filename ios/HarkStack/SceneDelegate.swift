import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        applyBarAppearance()
        // First WebKit touch must be on main (background first-touch of
        // the default data store crashes in InitializeWebKit2, iOS 15.1).
        CookieSync.warmUp()
        let window = UIWindow(windowScene: windowScene)
        #if DEBUG && targetEnvironment(simulator)
        if UIAutomation.enabled {
            window.overrideUserInterfaceStyle = ProcessInfo.processInfo.environment["UI_TEST_STYLE"] == "dark" ? .dark : .light
        }
        #endif
        window.tintColor = Theme.accent
        let store = AccountStore.shared

        // TG-style bottom tab bar: 对话 / 设置. Chat and info pages hide it
        // when pushed (hidesBottomBarWhenPushed).
        let chats = AccountListViewController(store: store)
        let chatsNav = UINavigationController(rootViewController: chats)
        chatsNav.navigationBar.prefersLargeTitles = false
        let tabSymbol = UIImage.SymbolConfiguration(pointSize: Theme.Icon.tab, weight: .regular)
        chatsNav.tabBarItem = UITabBarItem(
            title: "对话",
            image: UIImage(systemName: "bubble.left.and.bubble.right", withConfiguration: tabSymbol),
            selectedImage: UIImage(systemName: "bubble.left.and.bubble.right.fill", withConfiguration: tabSymbol))

        let settings = SettingsViewController(store: store)
        let settingsNav = UINavigationController(rootViewController: settings)
        settingsNav.navigationBar.prefersLargeTitles = false
        settingsNav.tabBarItem = UITabBarItem(
            title: "设置",
            image: UIImage(systemName: "gearshape", withConfiguration: tabSymbol),
            selectedImage: UIImage(systemName: "gearshape.fill", withConfiguration: tabSymbol))

        let tabs = FloatingTabBarController()
        tabs.viewControllers = [chatsNav, settingsNav]
        tabs.tabBar.tintColor = Theme.accent
        tabs.tabBar.unselectedItemTintColor = Theme.text2
        window.rootViewController = tabs
        window.makeKeyAndVisible()
        self.window = window
    }

    /// iOS 15: without scrollEdgeAppearance the nav/tab bars go fully
    /// transparent at the scroll edge — with short content the tab bar
    /// looks missing entirely. Keep bars translucent (default): opaque
    /// bars + hidesBottomBarWhenPushed jump in height on push in iOS 15.
    private func applyBarAppearance() {
        let nav = UINavigationBarAppearance()
        nav.configureWithDefaultBackground()
        nav.backgroundColor = Theme.navBg
        nav.shadowColor = Theme.sep
        nav.titleTextAttributes = [.foregroundColor: Theme.text, .font: Theme.Font.title]
        let navBar = UINavigationBar.appearance()
        navBar.standardAppearance = nav
        navBar.compactAppearance = nav
        navBar.scrollEdgeAppearance = nav
        navBar.compactScrollEdgeAppearance = nav
        navBar.tintColor = Theme.accent

        let tab = UITabBarAppearance()
        tab.configureWithDefaultBackground()
        tab.backgroundColor = Theme.navBg
        tab.shadowColor = Theme.sep
        for item in [tab.stackedLayoutAppearance, tab.inlineLayoutAppearance, tab.compactInlineLayoutAppearance] {
            item.normal.iconColor = Theme.text2
            item.normal.titleTextAttributes = [.foregroundColor: Theme.text2, .font: Theme.Font.timestamp]
            item.selected.iconColor = Theme.accent
            item.selected.titleTextAttributes = [.foregroundColor: Theme.accent, .font: Theme.Font.timestamp]
        }
        let tabBar = UITabBar.appearance()
        tabBar.standardAppearance = tab
        tabBar.scrollEdgeAppearance = tab
    }
}
