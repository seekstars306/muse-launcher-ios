import SwiftUI
import WebKit
import MuseCore

@MainActor
final class LauncherViewModel: ObservableObject {

    static let shared = LauncherViewModel()

    private static let keyDarkMode = "muse_dark_mode"
    private static let keyLanguage = "muse_app_language"
    private static let keyKeepAwake = "muse_keep_awake"
    private static let keyAutoApprove = "muse_auto_approve_level"
    private static let keyTaskBoardEnabled = "muse_task_board_enabled"

    let store: AccountsStore
    let webPool: WebViewPoolManager
    let avatarStore: AvatarStore
    let taskBoard: TaskBoardStore
    let mergedPoolStore: MergedPoolStore
    let pluginManager: PluginManager
    let sharedSpaceStore: SharedSpaceStore
    let workflowEngine = WorkflowEngine()

    @Published var accounts: [Account] = []
    @Published var activeAccountId: Int64 = 0
    @Published var activeWebView: WKWebView?
    @Published var isDarkMode: Bool
    @Published var language: AppLanguage
    @Published var keepScreenAwake: Bool
    @Published var autoApproveLevel: AutoApproveLevel
    @Published var taskBoardEnabled: Bool
    @Published var taskSnapshot: TaskBoardStore.Snapshot = TaskBoardStore.Snapshot(tasks: [], runningCount: 0, needsReviewCount: 0, completedCount: 0)
    @Published var mergedPools: [MergedPoolStore.MergedAccountPool] = []
    @Published var pendingBalanceApprovalPool: MergedPoolStore.MergedAccountPool?
    @Published var installedPlugins: [PluginManager.InstalledPlugin] = []
    @Published var sharedWorkspaces: [SharedSpaceStore.WorkspaceManifest] = []
    @Published var isMergedPoolSheetPresented: Bool = false
    @Published var isPluginsSheetPresented: Bool = false
    @Published var isSharedSpaceSheetPresented: Bool = false
    @Published var activePluginController: PluginSandboxController?
    @Published var activePluginTitle: String = ""
    @Published var isFullscreen: Bool = false
    @Published var isDrawerOpen: Bool = false
    @Published var searchQuery: String = ""
    @Published var loadProgress: Double = 0
    @Published var isShowingExternalPage: Bool = false
    @Published var activePopupWebView: WKWebView?
    @Published var activeDownload: ActiveDownloadState?
    @Published var editingAccount: Account?
    @Published var isGlobalSettingsPresented: Bool = false
    @Published var latestRelease: AppReleaseInfo?
    @Published var isCheckingUpdate: Bool = false
    @Published var updateMessage: String?

    var palette: ThemePalette { ThemePalette(isDark: isDarkMode) }
    var l10n: L10n { L10n(language: language) }

    var filteredAccounts: [Account] {
        accounts.filter { $0.matches(query: searchQuery) }
    }

    var activeAccount: Account? {
        accounts.first { $0.id == activeAccountId }
    }

    var currentAppVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    private var downloadDismissTask: Task<Void, Never>?

    init() {
        let kv = UserDefaultsKeyValueStore()
        let secrets = KeychainSecretStore()
        self.store = AccountsStore(kv: kv, secrets: secrets)
        self.webPool = WebViewPoolManager(secretStore: secrets)
        self.avatarStore = AvatarStore()
        self.taskBoard = TaskBoardStore()

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("MuseLauncher", isDirectory: true)
        self.mergedPoolStore = MergedPoolStore(rootDirectory: appSupport.appendingPathComponent("MergedPools", isDirectory: true))
        self.pluginManager = PluginManager(baseDir: appSupport)
        self.sharedSpaceStore = SharedSpaceStore(rootDirectory: appSupport.appendingPathComponent("SharedSpaces", isDirectory: true))

        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.keyDarkMode) == nil {
            self.isDarkMode = true
        } else {
            self.isDarkMode = defaults.bool(forKey: Self.keyDarkMode)
        }
        let savedLang = defaults.string(forKey: Self.keyLanguage) ?? AppLanguage.system.rawValue
        self.language = AppLanguage(rawValue: savedLang) ?? .system
        self.keepScreenAwake = defaults.bool(forKey: Self.keyKeepAwake)
        self.autoApproveLevel = AutoApproveLevel.clamped(defaults.integer(forKey: Self.keyAutoApprove))
        self.taskBoardEnabled = defaults.bool(forKey: Self.keyTaskBoardEnabled)

        self.webPool.delegate = self
        self.webPool.setDarkMode(isDarkMode)
        self.webPool.setAutoApproveLevel(autoApproveLevel)
        self.webPool.setTaskBoardEnabled(taskBoardEnabled)
        UIApplication.shared.isIdleTimerDisabled = keepScreenAwake

        syncFromStore()
        refreshExtendedStores()
        if let first = activeAccount ?? accounts.first {
            selectAccount(id: first.id)
        }
        refreshHomeQuickActions()
        cleanupStaleTempDownloads()
    }

    // MARK: - Account Lifecycle

    func addAccount() {
        let count = accounts.count + 1
        let defaultName = language.isChinese ? "账号 \(count)" : "Account \(count)"
        let created = store.addAccount(name: defaultName)
        syncFromStore()
        selectAccount(id: created.id)
        isDrawerOpen = false
        refreshHomeQuickActions()
    }

    func selectAccount(id: Int64) {
        guard let account = accounts.first(where: { $0.id == id }) else { return }
        activeAccountId = id
        store.activeAccountId = id
        let wv = webPool.webView(for: account)
        activeWebView = wv
        isShowingExternalPage = MuseUrlHelper.isExternalPage(wv.url?.absoluteString)
        loadProgress = wv.estimatedProgress
    }

    func saveAccountConfig(_ updated: Account, newAvatarImage: UIImage?, removeAvatarImage: Bool) {
        var finalAccount = updated
        if removeAvatarImage {
            avatarStore.deleteImage(for: updated.id)
            finalAccount.hasImage = false
        } else if let img = newAvatarImage {
            if avatarStore.saveImage(img, for: updated.id) {
                finalAccount.hasImage = true
            }
        }
        store.updateAccount(finalAccount)
        syncFromStore()
        if activeAccountId == finalAccount.id {
            // Re-fetch WebView in case proxy changed
            activeWebView = webPool.webView(for: finalAccount)
        }
        refreshHomeQuickActions()
    }

    func deleteAccount(id: Int64) {
        avatarStore.deleteImage(for: id)
        webPool.wipeAccountData(accountId: id)
        store.deleteAccount(id: id)
        syncFromStore()
        if let next = activeAccount ?? accounts.first {
            selectAccount(id: next.id)
        } else {
            activeAccountId = 0
            activeWebView = nil
            isShowingExternalPage = false
        }
        refreshHomeQuickActions()
    }

    func moveAccounts(fromOffsets: IndexSet, toOffset: Int) {
        store.moveAccount(fromOffsets: fromOffsets, toOffset: toOffset)
        syncFromStore()
        refreshHomeQuickActions()
    }

    func moveAccount(id: Int64, toPosition position: Int) {
        store.moveAccount(id: id, toPosition: position)
        syncFromStore()
        refreshHomeQuickActions()
    }

    // MARK: - Appearance & Settings

    func toggleDarkMode() {
        setDarkMode(!isDarkMode)
    }

    func setDarkMode(_ dark: Bool) {
        isDarkMode = dark
        UserDefaults.standard.set(dark, forKey: Self.keyDarkMode)
        webPool.setDarkMode(dark)
    }

    func setLanguage(_ lang: AppLanguage) {
        language = lang
        UserDefaults.standard.set(lang.rawValue, forKey: Self.keyLanguage)
    }

    func setKeepScreenAwake(_ enabled: Bool) {
        keepScreenAwake = enabled
        UserDefaults.standard.set(enabled, forKey: Self.keyKeepAwake)
        UIApplication.shared.isIdleTimerDisabled = enabled
    }

    func setAutoApproveLevel(_ level: AutoApproveLevel) {
        autoApproveLevel = level
        UserDefaults.standard.set(level.rawValue, forKey: Self.keyAutoApprove)
        webPool.setAutoApproveLevel(level)
    }

    func setTaskBoardEnabled(_ enabled: Bool) {
        taskBoardEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.keyTaskBoardEnabled)
        webPool.setTaskBoardEnabled(enabled)
        if !enabled {
            taskBoard.clearAll()
            taskSnapshot = taskBoard.snapshot()
        }
    }

    func openTask(_ brief: TaskBoardStore.TaskBrief) {
        guard let acct = accounts.first(where: { $0.id == brief.accountId }) else { return }
        activeAccountId = acct.id
        store.activeAccountId = acct.id
        if let url = URL(string: brief.chatUrl) {
            activeWebView = webPool.navigate(account: acct, to: url)
        } else {
            activeWebView = webPool.webView(for: acct)
        }
        taskBoard.removeTask(key: brief.key)
        taskSnapshot = taskBoard.snapshot()
        isDrawerOpen = false
    }

    func clearAllTasks() {
        taskBoard.clearAll()
        taskSnapshot = taskBoard.snapshot()
    }

    // MARK: - Encrypted .musecred Migration (Windows-compatible)

    func exportEncryptedCredentials(password: String) async throws -> Data {
        var credAccounts: [CredentialAccount] = []
        for acct in accounts {
            let cookies = await webPool.exportCookies(for: acct.id)
            var avatarData: Data?
            var avatarExt = ""
            if acct.hasImage, let img = avatarStore.loadImage(for: acct.id), let png = img.pngData() {
                avatarData = png
                avatarExt = ".png"
            }
            credAccounts.append(CredentialAccount(
                name: acct.name,
                avatar: acct.avatar,
                proxy: acct.proxy,
                forceProxy: false,
                tags: acct.tags,
                avatarImage: avatarData,
                avatarExtension: avatarExt,
                cookiesCaptured: true,
                cookies: cookies
            ))
        }
        let bundle = CredentialBundle(accounts: credAccounts)
        return try CredentialArchive.encrypt(bundle, password: password)
    }

    func importEncryptedCredentials(data: Data, password: String) async throws -> Int {
        let bundle = try CredentialArchive.decrypt(data, password: password)
        for cred in bundle.Accounts {
            var created = store.addAccount(name: cred.Name)
            created.avatar = cred.Avatar
            created.proxy = cred.Proxy
            created.tags = cred.Tags
            if let imgData = cred.AvatarImage, let img = UIImage(data: imgData) {
                if avatarStore.saveImage(img, for: created.id) {
                    created.hasImage = true
                }
            }
            store.updateAccount(created)
            if cred.CookiesCaptured && !cred.Cookies.isEmpty {
                await webPool.importCookies(cred.Cookies, for: created.id)
            }
        }
        syncFromStore()
        refreshHomeQuickActions()
        if activeAccount == nil, let first = accounts.first {
            selectAccount(id: first.id)
        }
        return bundle.Accounts.count
    }

    // MARK: - Merged Pools, Plugins & Shared Space

    func refreshExtendedStores() {
        mergedPools = mergedPoolStore.pools
        installedPlugins = pluginManager.listInstalled()
        sharedWorkspaces = sharedSpaceStore.listWorkspaces()
    }

    func launchPlugin(_ plugin: PluginManager.InstalledPlugin) {
        let acct = activeAccount
        let controller = PluginSandboxController(
            plugin: plugin,
            manager: pluginManager,
            accountName: acct?.name ?? "Demo",
            accountLoggedIn: acct?.logged ?? false,
            onFuelTurn: { [weak self] prompt, _, onChunk, completion in
                guard let self, let active = self.activeAccount, active.logged else {
                    completion(.failure(NSError(domain: "MuseFuel", code: 1, userInfo: [NSLocalizedDescriptionKey: "No signed-in Muse account selected"])))
                    return
                }
                // Bridge prompt through active account's WebView
                let safePrompt = (try? String(data: JSONSerialization.data(withJSONObject: prompt), encoding: .utf8)) ?? "\"\""
                let js = "(function(){return \(safePrompt);})();"
                self.webPool.webView(for: active).evaluateJavaScript(js) { res, err in
                    if let err {
                        completion(.failure(err))
                    } else {
                        let echo = (res as? String) ?? ""
                        onChunk(echo)
                        completion(.success(echo))
                    }
                }
            }
        )
        activePluginTitle = plugin.manifest.name
        activePluginController = controller
    }

    func approvePendingBalancePool() {
        guard let pool = pendingBalanceApprovalPool else { return }
        mergedPoolStore.approveBalanceConsumption(poolId: pool.id)
        let decision = mergedPoolStore.evaluateQuotaDecision(poolId: pool.id)
        if decision.recommendedAccountId > 0 {
            mergedPoolStore.setActiveMember(poolId: pool.id, accountId: decision.recommendedAccountId)
            selectAccount(id: decision.recommendedAccountId)
        }
        pendingBalanceApprovalPool = nil
        refreshExtendedStores()
    }

    func backToMuse() {
        guard activeAccountId > 0 else { return }
        webPool.navigateBackToMuse(for: activeAccountId)
    }

    func reloadActivePage() {
        guard activeAccountId > 0 else { return }
        webPool.reload(accountId: activeAccountId)
    }

    func reconnectActiveAccount() {
        guard let active = activeAccount else { return }
        activeWebView = webPool.reconnect(account: active)
    }

    // MARK: - Backup & Restore

    func exportBackupJson(includeCredentials: Bool) -> String? {
        AccountBackup.exportJson(accounts, includeCredentials: includeCredentials)
    }

    @discardableResult
    func importBackupAccounts(_ imported: [Account]) -> AccountBackup.ImportSummary {
        let summary = store.importAccounts(imported)
        syncFromStore()
        if activeAccount == nil, let first = accounts.first {
            selectAccount(id: first.id)
        }
        refreshHomeQuickActions()
        return summary
    }

    // MARK: - Updates

    func checkForUpdates() {
        guard !isCheckingUpdate else { return }
        isCheckingUpdate = true
        updateMessage = nil
        let proxy = activeAccount?.proxy
        Task {
            defer { isCheckingUpdate = false }
            do {
                if let release = try await AppUpdateHelper.fetchLatestRelease(proxyUrl: proxy) {
                    if AppUpdateHelper.isNewerVersion(release.version, than: currentAppVersion) {
                        latestRelease = release
                        updateMessage = nil
                    } else {
                        latestRelease = nil
                        updateMessage = l10n.upToDate
                    }
                } else {
                    updateMessage = l10n.upToDate
                }
            } catch {
                updateMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Deep Links & Lifecycle

    /// Supports `muselauncher://open?account=<id>&fullscreen=1`
    func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "muselauncher" else { return }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = components?.queryItems ?? []

        if let idStr = queryItems.first(where: { $0.name == "account" })?.value,
           let id = Int64(idStr),
           accounts.contains(where: { $0.id == id }) {
            selectAccount(id: id)
            isDrawerOpen = false
        }
        if let fs = queryItems.first(where: { $0.name == "fullscreen" })?.value {
            isFullscreen = (fs == "1" || fs.lowercased() == "true")
        }
    }

    func deepLinkString(for account: Account) -> String {
        "muselauncher://open?account=\(account.id)&fullscreen=1"
    }

    func handleScenePhaseChange(_ phase: ScenePhase) {
        switch phase {
        case .active:
            webPool.cancelBackgroundEviction()
            UIApplication.shared.isIdleTimerDisabled = keepScreenAwake
        case .background:
            webPool.persistAllCookies()
            webPool.scheduleBackgroundEviction(keeping: activeAccountId)
        case .inactive:
            webPool.persistAllCookies()
        @unknown default:
            break
        }
    }

    func handleMemoryWarning() {
        avatarStore.clearMemoryCache()
        webPool.handleMemoryWarning(keeping: activeAccountId)
    }

    private func syncFromStore() {
        accounts = store.accounts
        activeAccountId = store.activeAccountId
    }

    private func refreshHomeQuickActions() {
        let items = accounts.prefix(4).map { acct in
            UIApplicationShortcutItem(
                type: "com.seekstars.muselauncher.openAccount",
                localizedTitle: acct.name,
                localizedSubtitle: acct.proxy.isEmpty ? nil : ProxyParser.sanitizeForLog(acct.proxy),
                icon: UIApplicationShortcutIcon(systemImageName: "person.crop.circle"),
                userInfo: ["accountId": NSNumber(value: acct.id)]
            )
        }
        UIApplication.shared.shortcutItems = items
    }

    private func cleanupStaleTempDownloads() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("MuseDownloads", isDirectory: true)
        ResourcePolicy.cleanupStaleFiles(in: tempDir)
    }
}

// MARK: - WebViewPoolDelegate

extension LauncherViewModel: WebViewPoolDelegate {

    func webPool(_ pool: WebViewPoolManager, didUpdateLoginState logged: Bool, for accountId: Int64) {
        store.setLogged(logged, for: accountId)
        if let idx = accounts.firstIndex(where: { $0.id == accountId }) {
            accounts[idx].logged = logged
        }
    }

    func webPool(_ pool: WebViewPoolManager, didUpdateExternalState isExternal: Bool, url: String?, for accountId: Int64) {
        guard accountId == activeAccountId else { return }
        isShowingExternalPage = isExternal
    }

    func webPool(_ pool: WebViewPoolManager, didUpdateProgress progress: Double, for accountId: Int64) {
        guard accountId == activeAccountId else { return }
        loadProgress = progress
    }

    func webPool(_ pool: WebViewPoolManager, didRequestOpenPopup webView: WKWebView) {
        activePopupWebView = webView
    }

    func webPool(_ pool: WebViewPoolManager, didClosePopup webView: WKWebView) {
        if activePopupWebView === webView {
            activePopupWebView = nil
        }
    }

    func webPool(_ pool: WebViewPoolManager, didUpdateDownload state: ActiveDownloadState?) {
        downloadDismissTask?.cancel()
        activeDownload = state
        if let state, state.isCompleted || state.errorMessage != nil {
            downloadDismissTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 3_500_000_000)
                guard !Task.isCancelled else { return }
                self?.activeDownload = nil
            }
        }
    }

    func webPool(_ pool: WebViewPoolManager, didReceiveTaskEvent rawJson: String, for accountId: Int64) {
        guard taskBoardEnabled, let ev = TaskBoardStore.parseEventJson(rawJson) else { return }
        if taskBoard.ingestEvent(accountId: accountId, event: ev) {
            taskSnapshot = taskBoard.snapshot()
        }
    }

    func webPool(_ pool: WebViewPoolManager, didReceivePoolSignal detail: String, url: String, for accountId: Int64) {
        guard let matched = mergedPoolStore.pools.first(where: { $0.memberAccountIds.contains(accountId) }),
              matched.autoHandoffOnQuota else { return }
        mergedPoolStore.updateMemberQuota(
            poolId: matched.id,
            accountId: accountId,
            weeklyPercentUsed: 100,
            weeklyQuotaStatus: "EXHAUSTED"
        )
        let decision = mergedPoolStore.evaluateQuotaDecision(poolId: matched.id)
        switch decision.action {
        case .switchWeekly, .switchBalance:
            if decision.recommendedAccountId > 0 && decision.recommendedAccountId != accountId {
                mergedPoolStore.setActiveMember(poolId: matched.id, accountId: decision.recommendedAccountId)
                selectAccount(id: decision.recommendedAccountId)
            }
        case .confirmBalance:
            pendingBalanceApprovalPool = matched
        case .ok, .allExhausted:
            break
        }
        refreshExtendedStores()
    }
}
