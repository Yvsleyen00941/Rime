import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UserDefaults.standard.register(defaults: [
            Preferences.barsKey: BarsWhileReading.hide.rawValue,
            Preferences.backdropKey: Backdrop.dawn.rawValue,
        ])
        MainMenu.install()
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Default", sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }

    /// The library in the window that's in front.
    static var library: LibraryViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.windows.lazy.compactMap { $0.rootViewController as? LibraryViewController }.first
    }

    // Settings… (⌘,) works from anywhere, so it lives at the end of the responder chain.
    @objc func showSettings(_ sender: Any?) {
        Self.library?.showSettings()
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var library: LibraryViewController? { window?.rootViewController as? LibraryViewController }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = LibraryViewController()
        window.makeKeyAndVisible()
        self.window = window
        // Launched by opening a PDF from Files or another app.
        if let url = connectionOptions.urlContexts.first?.url { library?.reveal(url) }
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        if let url = contexts.first?.url { library?.reveal(url) }
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        for pane in library?.reader?.panes ?? [] { pane.document.autosave(completionHandler: nil) }
    }
}
