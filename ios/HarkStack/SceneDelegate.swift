import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        let store = AccountStore.shared

        // TG-style bottom tab bar: 对话 / 设置. Chat and info pages hide it
        // when pushed (hidesBottomBarWhenPushed).
        let chats = AccountListViewController(store: store)
        let chatsNav = UINavigationController(rootViewController: chats)
        chatsNav.navigationBar.prefersLargeTitles = false
        chatsNav.tabBarItem = UITabBarItem(
            title: "对话",
            image: UIImage(systemName: "bubble.left.and.bubble.right"),
            selectedImage: UIImage(systemName: "bubble.left.and.bubble.right.fill"))

        let settings = SettingsViewController(store: store)
        let settingsNav = UINavigationController(rootViewController: settings)
        settingsNav.navigationBar.prefersLargeTitles = false
        settingsNav.tabBarItem = UITabBarItem(
            title: "设置",
            image: UIImage(systemName: "gearshape"),
            selectedImage: UIImage(systemName: "gearshape.fill"))

        let tabs = UITabBarController()
        tabs.viewControllers = [chatsNav, settingsNav]
        tabs.tabBar.tintColor = Theme.accent
        window.rootViewController = tabs
        window.makeKeyAndVisible()
        self.window = window
    }
}
