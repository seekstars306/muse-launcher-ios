import SwiftUI
import UIKit

final class MuseAppDelegate: NSObject, UIApplicationDelegate {

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        if let shortcutItem = options.shortcutItem {
            handleQuickAction(shortcutItem)
        }
        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = MuseSceneDelegate.self
        return config
    }

    func applicationDidReceiveMemoryWarning(_ application: UIApplication) {
        Task { @MainActor in
            LauncherViewModel.shared.handleMemoryWarning()
        }
    }

    fileprivate func handleQuickAction(_ shortcutItem: UIApplicationShortcutItem) {
        if let idNum = shortcutItem.userInfo?["accountId"] as? NSNumber {
            let id = idNum.int64Value
            Task { @MainActor in
                let vm = LauncherViewModel.shared
                vm.selectAccount(id: id)
                vm.isFullscreen = true
                vm.isDrawerOpen = false
            }
        }
    }
}

final class MuseSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(
        _ windowScene: UIWindowScene,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        if let idNum = shortcutItem.userInfo?["accountId"] as? NSNumber {
            let id = idNum.int64Value
            Task { @MainActor in
                let vm = LauncherViewModel.shared
                vm.selectAccount(id: id)
                vm.isFullscreen = true
                vm.isDrawerOpen = false
            }
            completionHandler(true)
        } else {
            completionHandler(false)
        }
    }
}

@main
struct MuseLauncherApp: App {
    @UIApplicationDelegateAdaptor(MuseAppDelegate.self) private var appDelegate
    @StateObject private var vm = LauncherViewModel.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            MainView(vm: vm)
                .preferredColorScheme(vm.isDarkMode ? .dark : .light)
                .onOpenURL { url in
                    vm.handleIncomingURL(url)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    vm.handleScenePhaseChange(newPhase)
                }
        }
    }
}
