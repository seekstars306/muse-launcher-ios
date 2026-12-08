import AppIntents
import Foundation

/// Exposes Muse Launcher accounts to Apple Shortcuts so users can pin any account
/// to their iPhone Home Screen with a custom icon and launch directly into fullscreen.
struct OpenAccountIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Muse Account"
    static var description = IntentDescription("Opens a specific isolated Muse account in Muse Launcher.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Account ID")
    var accountId: Int

    @Parameter(title: "Fullscreen", default: true)
    var fullscreen: Bool

    @MainActor
    func perform() async throws -> some IntentResult {
        let vm = LauncherViewModel.shared
        let id = Int64(accountId)
        if vm.accounts.contains(where: { $0.id == id }) {
            vm.selectAccount(id: id)
            vm.isFullscreen = fullscreen
            vm.isDrawerOpen = false
        }
        return .result()
    }
}

struct MuseLauncherShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenAccountIntent(),
            phrases: [
                "Open account in \(.applicationName)",
                "打开 \(.applicationName) 账号"
            ],
            shortTitle: "Open Muse Account",
            systemImageName: "person.crop.circle"
        )
    }
}
