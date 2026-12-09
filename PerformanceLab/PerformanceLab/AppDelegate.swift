import PerformanceHUD
import SwiftUI
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "PerformanceLab", sessionRole: connectingSceneSession.role)
        configuration.delegateClass = LabSceneDelegate.self
        return configuration
    }
}

final class LabSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var controls: LabControls?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        let controls = LabControls(scene: windowScene)
        let navigation = UINavigationController()
        let home = UIHostingController(rootView: LabHome(controls: controls) { [weak navigation] route in
            guard let navigation else { return }
            switch route {
            case .collection:
                navigation.pushViewController(CollectionDemoController(mode: .collection), animated: true)
            case .list:
                let list = UIHostingController(rootView: LazyListDemo())
                list.title = "SwiftUI Lazy List"
                navigation.pushViewController(list, animated: true)
            case .modal:
                let modal = ModalDemoController()
                navigation.present(UINavigationController(rootViewController: modal), animated: true)
            }
        })
        home.title = "PerformanceLab"
        navigation.navigationBar.prefersLargeTitles = true
        navigation.viewControllers = [home]
        navigation.tabBarItem = UITabBarItem(title: "Lab", image: UIImage(systemName: "gauge.with.dots.needle.50percent"), tag: 0)
        let feed = UINavigationController(rootViewController: CollectionDemoController(mode: .feed))
        feed.tabBarItem = UITabBarItem(title: "Feed", image: UIImage(systemName: "rectangle.portrait"), tag: 1)
        let tabs = UITabBarController()
        tabs.viewControllers = [navigation, feed]
        window.rootViewController = tabs
        window.makeKeyAndVisible()
        self.controls = controls
        self.window = window
        controls.showHUD()
    }

    func sceneWillResignActive(_ scene: UIScene) {
        controls?.stopPeriodicStalls()
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        controls?.stopPeriodicStalls()
        controls = nil
        window = nil
    }
}
