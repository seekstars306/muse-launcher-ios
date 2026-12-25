import UIKit
import WebKit
import AVFoundation
import Photos
import MuseCore

struct ActiveDownloadState: Equatable {
    let id: UUID
    let fileName: String
    var progress: Double // 0.0 ... 1.0, negative = indeterminate
    var savedLocation: String?
    var isCompleted: Bool
    var errorMessage: String?
}

@MainActor
protocol WebViewPoolDelegate: AnyObject {
    func webPool(_ pool: WebViewPoolManager, didUpdateLoginState logged: Bool, for accountId: Int64)
    func webPool(_ pool: WebViewPoolManager, didUpdateExternalState isExternal: Bool, url: String?, for accountId: Int64)
    func webPool(_ pool: WebViewPoolManager, didUpdateProgress progress: Double, for accountId: Int64)
    func webPool(_ pool: WebViewPoolManager, didRequestOpenPopup webView: WKWebView)
    func webPool(_ pool: WebViewPoolManager, didClosePopup webView: WKWebView)
    func webPool(_ pool: WebViewPoolManager, didUpdateDownload state: ActiveDownloadState?)
    func webPool(_ pool: WebViewPoolManager, didReceiveTaskEvent rawJson: String, for accountId: Int64)
    func webPool(_ pool: WebViewPoolManager, didReceivePoolSignal detail: String, url: String, for accountId: Int64)
    func webPool(_ pool: WebViewPoolManager, didReceiveFuelEvent rawJson: String, for accountId: Int64)
    func webPool(_ pool: WebViewPoolManager, didFinishNavigationFor accountId: Int64, url: String?)
}

/// Manages isolated per-account `WKWebView` instances using iOS 17+ `WKWebsiteDataStore(forIdentifier:)`
/// and container-level `proxyConfigurations`, with LRU memory capping, Jetsam crash recovery,
/// OAuth popup bridging, media capture permission pass-through, and HTTP/blob media downloads.
@MainActor
final class WebViewPoolManager: NSObject {

    static let safariUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Mobile/15E148 Safari/604.1"

    private static let downloadBridgeName = "museDownload"

    final class AccountSession {
        let accountId: Int64
        let proxySignature: String
        let dataStore: WKWebsiteDataStore
        let webView: WKWebView
        var progressObservation: NSKeyValueObservation?
        var urlObservation: NSKeyValueObservation?
        var lastCookieProbeAt: Date = .distantPast
        var lastCookieSnapshotAt: Date = .distantPast
        var consecutiveTerminationReloads: Int = 0
        var lastTerminationAt: Date = .distantPast
        var lastKnownURL: URL = MuseUrlHelper.startURL

        init(accountId: Int64, proxySignature: String, dataStore: WKWebsiteDataStore, webView: WKWebView) {
            self.accountId = accountId
            self.proxySignature = proxySignature
            self.dataStore = dataStore
            self.webView = webView
        }
    }

    weak var delegate: WebViewPoolDelegate?
    var protectedAccountIdsProvider: (() -> Set<Int64>)?

    private let registry: LruAccountRegistry<AccountSession>
    private let secretStore: SecretStoring?
    private var accountIdByWebView = NSMapTable<WKWebView, NSNumber>.weakToStrongObjects()
    private var activeDownloads: [ObjectIdentifier: (download: WKDownload, state: ActiveDownloadState, destURL: URL)] = [:]
    private var backgroundEvictTask: Task<Void, Never>?
    private var isDarkMode: Bool = true
    private var autoApproveLevel: AutoApproveLevel = .off
    private var taskBoardEnabled: Bool = false

    init(secretStore: SecretStoring? = nil) {
        let capacity = ResourcePolicy.recommendedWebViewCapacity(totalMemBytes: ProcessInfo.processInfo.physicalMemory)
        self.registry = LruAccountRegistry<AccountSession>(maxAlive: capacity)
        self.secretStore = secretStore
        super.init()
    }

    private static func cookieSnapshotKey(for accountId: Int64) -> String {
        "session_cookies_v1_\(accountId)"
    }

    private static func isPersistableAuthDomain(_ domain: String) -> Bool {
        let lower = domain.lowercased()
        return lower.contains("muse.ai")
            || lower.contains("meta.ai")
            || lower.contains("metaaiusercontent.com")
    }

    func setDarkMode(_ dark: Bool) {
        isDarkMode = dark
        for (_, session) in registry.snapshot() {
            syncTheme(in: session, dark: dark)
        }
    }

    func setAutoApproveLevel(_ level: AutoApproveLevel) {
        autoApproveLevel = level
        let js = AutoApproveHelper.buildSyncScript(level: level)
        for (_, session) in registry.snapshot() {
            session.webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    func setTaskBoardEnabled(_ enabled: Bool) {
        taskBoardEnabled = enabled
        let js = TaskProbeHelper.buildSyncScript(enabled: enabled)
        for (_, session) in registry.snapshot() {
            session.webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    func navigate(account: Account, to url: URL) -> WKWebView {
        let wv = webView(for: account)
        wv.load(URLRequest(url: url))
        return wv
    }

    /// Exports all `muse.ai` cookies (including `httpOnly` `hatch_sess`) for `.musecred` migration.
    func exportCookies(for accountId: Int64) async -> [CredentialCookie] {
        let store = WKWebsiteDataStore(forIdentifier: Account.dataStoreIdentifier(for: accountId))
        let cookies = await store.httpCookieStore.allCookies()
        return cookies
            .filter { $0.domain.lowercased().contains("muse.ai") }
            .map { c in
                CredentialCookie(
                    name: c.name,
                    value: c.value,
                    domain: c.domain,
                    path: c.path,
                    isSecure: c.isSecure,
                    isHttpOnly: c.isHTTPOnly,
                    isSession: c.isSessionOnly,
                    sameSite: "Lax",
                    expiresUnixSeconds: c.expiresDate?.timeIntervalSince1970
                )
            }
    }

    /// Restores `muse.ai` cookies from a `.musecred` bundle into an account's isolated container.
    func importCookies(_ cookies: [CredentialCookie], for accountId: Int64) async {
        let store = WKWebsiteDataStore(forIdentifier: Account.dataStoreIdentifier(for: accountId))
        for c in cookies {
            var props: [HTTPCookiePropertyKey: Any] = [
                .name: c.Name,
                .value: c.Value,
                .domain: c.Domain,
                .path: c.Path.isEmpty ? "/" : c.Path,
                .secure: c.IsSecure
            ]
            if !c.IsSession, let exp = c.ExpiresUnixSeconds {
                props[.expires] = Date(timeIntervalSince1970: exp)
            }
            if let httpCookie = HTTPCookie(properties: props) {
                await store.httpCookieStore.setCookie(httpCookie)
            }
        }
    }

    /// Returns an existing `WKWebView` for `account`, or creates a fresh isolated one.
    /// Automatically recreates the container if the account's proxy string has changed.
    func webView(for account: Account) -> WKWebView {
        if let existing = registry.get(account.id) {
            if existing.proxySignature == account.proxy {
                return existing.webView
            }
            // Proxy changed: tear down old WebView cleanly while preserving persistent cookies/storage
            let resumeURL = existing.webView.url ?? existing.lastKnownURL
            destroySession(accountId: account.id)
            return createAndRegisterSession(for: account, initialURL: resumeURL).webView
        }
        return createAndRegisterSession(for: account, initialURL: MuseUrlHelper.startURL).webView
    }

    /// Ensures a live isolated `WKWebView` exists for text-channel execution without disturbing UI selection.
    func webViewForTextChannel(for account: Account, initialURL: URL = MuseTextChannelRouter.sideChatNewURL) -> WKWebView {
        if let existing = registry.get(account.id) {
            if existing.proxySignature == account.proxy {
                return existing.webView
            }
            destroySession(accountId: account.id)
        }
        return createAndRegisterSession(for: account, initialURL: initialURL).webView
    }

    func existingWebView(for accountId: Int64) -> WKWebView? {
        registry.peek(accountId)?.webView
    }

    func navigateBackToMuse(for accountId: Int64) {
        guard let session = registry.peek(accountId) else { return }
        let backList = session.webView.backForwardList.backList
        let urls = backList.map { $0.url.absoluteString } + [session.webView.url?.absoluteString ?? ""]
        let step = MuseUrlHelper.findLastMuseHistoryStep(historyUrls: urls, currentIndex: urls.count - 1)
        if step < 0 {
            let targetIndex = backList.count + step
            if targetIndex >= 0 && targetIndex < backList.count {
                session.webView.go(to: backList[targetIndex])
                return
            }
        }
        session.webView.load(URLRequest(url: MuseUrlHelper.startURL))
    }

    func reload(accountId: Int64) {
        registry.peek(accountId)?.webView.reload()
    }

    /// Rebuilds the account's `WKWebView` cleanly while preserving isolated cookies/storage,
    /// recovering from stalled WebSockets or broken navigation loops without signing out.
    func reconnect(account: Account) -> WKWebView {
        let resumeURL = registry.peek(account.id)?.webView.url
            ?? registry.peek(account.id)?.lastKnownURL
            ?? MuseUrlHelper.startURL
        destroySession(accountId: account.id)
        return createAndRegisterSession(for: account, initialURL: resumeURL).webView
    }

    /// Persists all active accounts' `muse.ai` cookies (including session cookies dropped by WebKit on swipe-kill).
    func persistAllCookies() {
        for (acctId, _) in registry.snapshot() {
            persistCookiesIfNeeded(for: acctId, force: true)
        }
    }

    func destroySession(accountId: Int64) {
        guard let session = registry.remove(accountId) else { return }
        cleanupSession(session)
    }

    /// Permanently removes the WebView AND wipes its isolated `WKWebsiteDataStore` on disk.
    func wipeAccountData(accountId: Int64) {
        destroySession(accountId: accountId)
        secretStore?.deleteSecret(forKey: Self.cookieSnapshotKey(for: accountId))
        let storeId = Account.dataStoreIdentifier(for: accountId)
        Task {
            try? await WKWebsiteDataStore.remove(forIdentifier: storeId)
        }
    }

    func handleMemoryWarning(keeping activeAccountId: Int64?) {
        let protected = protectedAccountIdsProvider?() ?? []
        let evicted = registry.evictAll(except: activeAccountId, protectedIds: protected)
        for (_, session) in evicted {
            cleanupSession(session)
        }
    }

    func scheduleBackgroundEviction(keeping activeAccountId: Int64?) {
        cancelBackgroundEviction()
        backgroundEvictTask = Task { [weak self] in
            let delayNs = UInt64(ResourcePolicy.backgroundEvictDelaySeconds * 1_000_000_000)
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self else { return }
            let protected = self.protectedAccountIdsProvider?() ?? []
            let evicted = self.registry.evictAll(except: activeAccountId, protectedIds: protected)
            for (_, session) in evicted {
                self.cleanupSession(session)
            }
        }
    }

    func cancelBackgroundEviction() {
        backgroundEvictTask?.cancel()
        backgroundEvictTask = nil
    }

    func cancelCurrentDownload() {
        for (_, entry) in activeDownloads {
            entry.download.cancel()
        }
        activeDownloads.removeAll()
        delegate?.webPool(self, didUpdateDownload: nil)
    }

    // MARK: - Private Session Lifecycle

    private func createAndRegisterSession(for account: Account, initialURL: URL) -> AccountSession {
        let dataStore = WKWebsiteDataStore(forIdentifier: account.dataStoreIdentifier)
        if let proxyConfig = ProxyParser.makeNetworkProxyConfiguration(from: account.proxy) {
            dataStore.proxyConfigurations = [proxyConfig]
        } else {
            dataStore.proxyConfigurations = []
        }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = dataStore
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let ucc = WKUserContentController()
        // Inject blob/data download interceptor & early WebSocket quota spy
        ucc.addUserScript(WKUserScript(
            source: Self.blobDownloadHelperScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        ucc.addUserScript(WKUserScript(
            source: MergedPoolBridgeHelper.buildEarlyNetworkSpyScript(),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        let weakBridge = WeakScriptMessageHandler(delegate: self)
        ucc.add(weakBridge, name: Self.downloadBridgeName)
        ucc.add(weakBridge, name: TaskProbeHelper.messageHandlerName)
        ucc.add(weakBridge, name: MergedPoolBridgeHelper.messageHandlerName)
        ucc.add(weakBridge, name: MuseFuelHelper.messageHandlerName)
        config.userContentController = ucc

        let webView = WKWebView(frame: .zero, configuration: config)
        #if DEBUG
        webView.isInspectable = true
        #endif
        webView.customUserAgent = Self.safariUserAgent
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.contentInsetAdjustmentBehavior = .automatic

        let session = AccountSession(
            accountId: account.id,
            proxySignature: account.proxy,
            dataStore: dataStore,
            webView: webView
        )

        accountIdByWebView.setObject(NSNumber(value: account.id), forKey: webView)

        session.progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.delegate?.webPool(self, didUpdateProgress: wv.estimatedProgress, for: account.id)
            }
        }

        session.urlObservation = webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let urlStr = wv.url?.absoluteString
                if let url = wv.url {
                    session.lastKnownURL = url
                }
                let isExt = MuseUrlHelper.isExternalPage(urlStr)
                self.delegate?.webPool(self, didUpdateExternalState: isExt, url: urlStr, for: account.id)
            }
        }

        let protected = protectedAccountIdsProvider?() ?? []
        let evicted = registry.touchAndEvict(account.id, value: session, protectedIds: protected)
        for (_, oldSession) in evicted {
            cleanupSession(oldSession)
        }

        // Fix iOS #1 ("首次登录正常，划掉后台再重新上一直在对话界面无限重试"):
        // 1. Await `httpCookieStore.allCookies()` before initial load so iOS 17+ persistent
        //    `WKWebsiteDataStore(forIdentifier:)` finishes hydrating its SQLite cookie jar;
        // 2. Restore any missing `muse.ai`/`meta.ai` cookies (especially session cookies dropped on swipe-kill)
        //    from Keychain snapshot;
        // 3. Apply the theme cookie BEFORE `webView.load(...)` and bypass stale local HTTP cache on cold start.
        let targetDark = isDarkMode
        let accountId = account.id
        Task { @MainActor [weak self, weak session] in
            guard let self, let session else { return }
            await self.hydrateCookiesAndSyncTheme(in: session.dataStore, accountId: accountId, dark: targetDark)
            guard self.registry.peek(accountId) === session else { return }
            var req = URLRequest(url: initialURL)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            session.webView.load(req)
        }
        return session
    }

    private func hydrateCookiesAndSyncTheme(in dataStore: WKWebsiteDataStore, accountId: Int64, dark: Bool) async {
        let cookieStore = dataStore.httpCookieStore
        let existing = await cookieStore.allCookies()

        // Restore saved cookies if the persistent container lost session cookies or wasn't flushed before swipe-kill
        if let raw = secretStore?.readSecret(forKey: Self.cookieSnapshotKey(for: accountId)),
           let data = raw.data(using: .utf8),
           let saved = try? JSONDecoder().decode([CredentialCookie].self, from: data),
           !saved.isEmpty {
            let existingKeys = Set(existing.map { "\($0.domain.lowercased())|\($0.path)|\($0.name)" })
            let now = Date().timeIntervalSince1970
            for c in saved {
                if !c.IsSession, let exp = c.ExpiresUnixSeconds, exp <= now {
                    continue
                }
                let key = "\(c.Domain.lowercased())|\(c.Path.isEmpty ? "/" : c.Path)|\(c.Name)"
                if existingKeys.contains(key) { continue }
                var props: [HTTPCookiePropertyKey: Any] = [
                    .name: c.Name,
                    .value: c.Value,
                    .domain: c.Domain,
                    .path: c.Path.isEmpty ? "/" : c.Path,
                    .secure: c.IsSecure
                ]
                if !c.IsSession, let exp = c.ExpiresUnixSeconds {
                    props[.expires] = Date(timeIntervalSince1970: exp)
                }
                if let httpCookie = HTTPCookie(properties: props) {
                    await cookieStore.setCookie(httpCookie)
                }
            }
        }

        let currentTheme = existing.first {
            $0.name == ThemeCookieHelper.themeCookieName && $0.domain.lowercased().contains("muse.ai")
        }
        let encodedVal = ThemeCookieHelper.buildThemeCookieValue(existingRawValue: currentTheme?.value, dark: dark)
        let props: [HTTPCookiePropertyKey: Any] = [
            .name: ThemeCookieHelper.themeCookieName,
            .value: encodedVal,
            .domain: ".muse.ai",
            .path: "/",
            .secure: true,
            .maximumAge: 31536000
        ]
        if let cookie = HTTPCookie(properties: props) {
            await cookieStore.setCookie(cookie)
        }
    }

    private func persistCookiesIfNeeded(for accountId: Int64, force: Bool) {
        guard let secretStore, let session = registry.peek(accountId) else { return }
        let now = Date()
        if !force && now.timeIntervalSince(session.lastCookieSnapshotAt) < 5.0 {
            return
        }
        session.lastCookieSnapshotAt = now
        let key = Self.cookieSnapshotKey(for: accountId)
        let dataStore = session.dataStore
        Task { @MainActor in
            let cookies = await dataStore.httpCookieStore.allCookies()
            let filtered = cookies
                .filter { Self.isPersistableAuthDomain($0.domain) && !$0.value.isEmpty }
                .map { c in
                    CredentialCookie(
                        name: c.name,
                        value: c.value,
                        domain: c.domain,
                        path: c.path,
                        isSecure: c.isSecure,
                        isHttpOnly: c.isHTTPOnly,
                        isSession: c.isSessionOnly,
                        sameSite: "Lax",
                        expiresUnixSeconds: c.expiresDate?.timeIntervalSince1970
                    )
                }
            guard !filtered.isEmpty,
                  let data = try? JSONEncoder().encode(filtered),
                  let json = String(data: data, encoding: .utf8) else {
                return
            }
            secretStore.writeSecret(json, forKey: key)
        }
    }

    private func cleanupSession(_ session: AccountSession) {
        session.progressObservation?.invalidate()
        session.urlObservation?.invalidate()
        session.webView.stopLoading()
        session.webView.navigationDelegate = nil
        session.webView.uiDelegate = nil
        session.webView.configuration.userContentController.removeScriptMessageHandler(forName: Self.downloadBridgeName)
        session.webView.configuration.userContentController.removeScriptMessageHandler(forName: TaskProbeHelper.messageHandlerName)
        session.webView.configuration.userContentController.removeScriptMessageHandler(forName: MergedPoolBridgeHelper.messageHandlerName)
        session.webView.configuration.userContentController.removeScriptMessageHandler(forName: MuseFuelHelper.messageHandlerName)
        session.webView.removeFromSuperview()
        accountIdByWebView.removeObject(forKey: session.webView)
    }

    private func syncTheme(in session: AccountSession, dark: Bool) {
        syncThemeCookie(in: session.dataStore, dark: dark)
        let js = ThemeCookieHelper.buildDomThemeSyncScript(dark: dark)
        session.webView.evaluateJavaScript(js, completionHandler: nil)
    }

    private func syncThemeCookie(in dataStore: WKWebsiteDataStore, dark: Bool) {
        let cookieStore = dataStore.httpCookieStore
        cookieStore.getAllCookies { cookies in
            let existing = cookies.first {
                $0.name == ThemeCookieHelper.themeCookieName && $0.domain.lowercased().contains("muse.ai")
            }
            let encodedVal = ThemeCookieHelper.buildThemeCookieValue(existingRawValue: existing?.value, dark: dark)
            let props: [HTTPCookiePropertyKey: Any] = [
                .name: ThemeCookieHelper.themeCookieName,
                .value: encodedVal,
                .domain: ".muse.ai",
                .path: "/",
                .secure: true,
                .maximumAge: 31536000
            ]
            if let cookie = HTTPCookie(properties: props) {
                cookieStore.setCookie(cookie)
            }
        }
    }

    private func probeLoginCookieIfNeeded(for accountId: Int64) {
        guard let session = registry.peek(accountId) else { return }
        let now = Date()
        guard now.timeIntervalSince(session.lastCookieProbeAt) >= ResourcePolicy.loggedProbeThrottleSeconds else {
            return
        }
        session.lastCookieProbeAt = now
        session.dataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            let hasAuth = cookies.contains { cookie in
                cookie.name == MuseUrlHelper.authCookieName
                    && !cookie.value.isEmpty
                    && cookie.domain.lowercased().contains("muse.ai")
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.delegate?.webPool(self, didUpdateLoginState: hasAuth, for: accountId)
            }
        }
    }

    private func accountId(for webView: WKWebView) -> Int64? {
        accountIdByWebView.object(forKey: webView)?.int64Value
    }

    /// Saves a downloaded file to Photos (if image/video) or `Documents/Muse/`.
    private func finalizeDownloadedFile(at tempURL: URL, fileName: String) {
        let ext = (fileName as NSString).pathExtension.lowercased()
        let isImage = ["png", "jpg", "jpeg", "webp", "gif", "heic"].contains(ext)
        let isVideo = ["mp4", "mov", "m4v"].contains(ext)

        if isImage || isVideo {
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] status in
                guard status == .authorized || status == .limited else {
                    Task { @MainActor in
                        self?.moveToDocumentsMuse(tempURL: tempURL, fileName: fileName)
                    }
                    return
                }
                PHPhotoLibrary.shared().performChanges({
                    if isImage {
                        PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: tempURL)
                    } else {
                        PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: tempURL)
                    }
                }) { success, _ in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if success {
                            try? FileManager.default.removeItem(at: tempURL)
                            self.delegate?.webPool(self, didUpdateDownload: ActiveDownloadState(
                                id: UUID(),
                                fileName: fileName,
                                progress: 1.0,
                                savedLocation: "Photos",
                                isCompleted: true,
                                errorMessage: nil
                            ))
                        } else {
                            self.moveToDocumentsMuse(tempURL: tempURL, fileName: fileName)
                        }
                    }
                }
            }
        } else {
            moveToDocumentsMuse(tempURL: tempURL, fileName: fileName)
        }
    }

    private func moveToDocumentsMuse(tempURL: URL, fileName: String) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let museDir = docs.appendingPathComponent("Muse", isDirectory: true)
        try? FileManager.default.createDirectory(at: museDir, withIntermediateDirectories: true)

        var target = museDir.appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: target.path) {
            let stem = (fileName as NSString).deletingPathExtension
            let ext = (fileName as NSString).pathExtension
            let stamped = "\(stem)_\(Int(Date().timeIntervalSince1970))" + (ext.isEmpty ? "" : ".\(ext)")
            target = museDir.appendingPathComponent(stamped)
        }
        do {
            try FileManager.default.moveItem(at: tempURL, to: target)
            delegate?.webPool(self, didUpdateDownload: ActiveDownloadState(
                id: UUID(),
                fileName: target.lastPathComponent,
                progress: 1.0,
                savedLocation: "Files/Muse",
                isCompleted: true,
                errorMessage: nil
            ))
        } catch {
            delegate?.webPool(self, didUpdateDownload: ActiveDownloadState(
                id: UUID(),
                fileName: fileName,
                progress: 0,
                savedLocation: nil,
                isCompleted: false,
                errorMessage: error.localizedDescription
            ))
        }
    }

    /// Lightweight script to intercept `<a download>` clicks on `blob:` / `data:` URLs and stream base64 to Swift.
    private static let blobDownloadHelperScript = """
    (function(){
      if (window.__museIosBlobHook) return;
      window.__museIosBlobHook = true;
      document.addEventListener('click', function(ev) {
        var a = ev.target && ev.target.closest ? ev.target.closest('a[download], a[href^="blob:"], a[href^="data:"]') : null;
        if (!a) return;
        var href = a.getAttribute('href') || '';
        if (!href.startsWith('blob:') && !href.startsWith('data:')) return;
        ev.preventDefault();
        var fileName = a.getAttribute('download') || ('muse_media_' + Date.now());
        fetch(href).then(function(r){ return r.blob(); }).then(function(blob){
          var reader = new FileReader();
          reader.onloadend = function() {
            try {
              var result = String(reader.result || '');
              var comma = result.indexOf(',');
              var b64 = comma >= 0 ? result.substring(comma + 1) : result;
              window.webkit.messageHandlers.museDownload.postMessage({
                fileName: fileName,
                mimeType: blob.type || 'application/octet-stream',
                base64: b64
              });
            } catch (e) {}
          };
          reader.readAsDataURL(blob);
        }).catch(function(){});
      }, true);
    })();
    """
}

// MARK: - WKNavigationDelegate

extension WebViewPoolManager: WKNavigationDelegate {

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        if !MuseUrlHelper.isWebViewInternalScheme(url.scheme) {
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
            return
        }
        decisionHandler(.allow)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        if !navigationResponse.canShowMIMEType {
            decisionHandler(.download)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let acctId = accountId(for: webView) else { return }
        if MuseUrlHelper.isMusePage(webView.url?.absoluteString) {
            let js = ThemeCookieHelper.buildDomThemeSyncScript(dark: isDarkMode)
            webView.evaluateJavaScript(js, completionHandler: nil)
            if autoApproveLevel != .off {
                webView.evaluateJavaScript(AutoApproveHelper.buildSyncScript(level: autoApproveLevel), completionHandler: nil)
            }
            if taskBoardEnabled {
                webView.evaluateJavaScript(TaskProbeHelper.buildStartScript(), completionHandler: nil)
            }
        }
        if let session = registry.peek(acctId) {
            session.consecutiveTerminationReloads = 0
        }
        probeLoginCookieIfNeeded(for: acctId)
        persistCookiesIfNeeded(for: acctId, force: false)
        delegate?.webPool(self, didFinishNavigationFor: acctId, url: webView.url?.absoluteString)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // Recover gracefully from iOS Jetsam WebContent termination with a retry circuit breaker
        // to prevent infinite reload loops.
        if let acctId = accountId(for: webView), let session = registry.peek(acctId) {
            let now = Date()
            if now.timeIntervalSince(session.lastTerminationAt) > 20.0 {
                session.consecutiveTerminationReloads = 0
            }
            session.lastTerminationAt = now
            session.consecutiveTerminationReloads += 1
            guard session.consecutiveTerminationReloads <= 3 else {
                return
            }
        }
        webView.reload()
    }
}

// MARK: - WKUIDelegate

extension WebViewPoolManager: WKUIDelegate {

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let urlStr = navigationAction.request.url?.absoluteString
        if MuseUrlHelper.isAuthPopupHost(urlStr) || urlStr == nil || urlStr == "about:blank" {
            let popup = WKWebView(frame: .zero, configuration: configuration)
            popup.customUserAgent = Self.safariUserAgent
            popup.uiDelegate = self
            popup.navigationDelegate = self
            delegate?.webPool(self, didRequestOpenPopup: popup)
            return popup
        }
        if let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    func webViewDidClose(_ webView: WKWebView) {
        delegate?.webPool(self, didClosePopup: webView)
    }

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        let originString = "\(origin.protocol)://\(origin.host)"
        guard MuseUrlHelper.isTrustedWebPermissionOrigin(originString) else {
            decisionHandler(.prompt)
            return
        }

        Task {
            let granted = await AVAudioApplication.requestRecordPermission()
            if granted {
                try? AVAudioSession.sharedInstance().setCategory(
                    .playAndRecord,
                    mode: .voiceChat,
                    options: [.defaultToSpeaker, .allowBluetooth]
                )
                try? AVAudioSession.sharedInstance().setActive(true)
                decisionHandler(.grant)
            } else {
                decisionHandler(.deny)
            }
        }
    }
}

// MARK: - WKDownloadDelegate

extension WebViewPoolManager: WKDownloadDelegate {

    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        let safeName = suggestedFilename.isEmpty ? "muse_file_\(Int(Date().timeIntervalSince1970))" : suggestedFilename
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("MuseDownloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let destURL = tempDir.appendingPathComponent("\(UUID().uuidString)_\(safeName)")

        let state = ActiveDownloadState(
            id: UUID(),
            fileName: safeName,
            progress: -1,
            savedLocation: nil,
            isCompleted: false,
            errorMessage: nil
        )
        activeDownloads[ObjectIdentifier(download)] = (download, state, destURL)
        delegate?.webPool(self, didUpdateDownload: state)
        completionHandler(destURL)
    }

    func downloadDidFinish(_ download: WKDownload) {
        let key = ObjectIdentifier(download)
        guard let entry = activeDownloads.removeValue(forKey: key) else { return }
        finalizeDownloadedFile(at: entry.destURL, fileName: entry.state.fileName)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let key = ObjectIdentifier(download)
        guard let entry = activeDownloads.removeValue(forKey: key) else { return }
        try? FileManager.default.removeItem(at: entry.destURL)
        var failed = entry.state
        failed.errorMessage = error.localizedDescription
        delegate?.webPool(self, didUpdateDownload: failed)
    }
}

// MARK: - WKScriptMessageHandler (blob/data downloads)

extension WebViewPoolManager: WKScriptMessageHandler {

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == MuseFuelHelper.messageHandlerName,
           let raw = message.body as? String,
           let wv = message.webView,
           let acctId = accountId(for: wv) {
            delegate?.webPool(self, didReceiveFuelEvent: raw, for: acctId)
            return
        }
        if message.name == TaskProbeHelper.messageHandlerName,
           let raw = message.body as? String,
           let wv = message.webView,
           let acctId = accountId(for: wv) {
            delegate?.webPool(self, didReceiveTaskEvent: raw, for: acctId)
            return
        }
        if message.name == MergedPoolBridgeHelper.messageHandlerName,
           let raw = message.body as? String,
           let data = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let wv = message.webView,
           let acctId = accountId(for: wv) {
            let detail = (obj["detail"] as? String) ?? "out_of_credits"
            let url = (obj["url"] as? String) ?? ""
            delegate?.webPool(self, didReceivePoolSignal: detail, url: url, for: acctId)
            return
        }
        guard message.name == Self.downloadBridgeName,
              let body = message.body as? [String: Any],
              let base64 = body["base64"] as? String,
              let data = Data(base64Encoded: base64) else {
            return
        }
        let rawName = (body["fileName"] as? String) ?? "muse_media_\(Int(Date().timeIntervalSince1970))"
        let mime = (body["mimeType"] as? String) ?? ""
        let fileName = ensureExtension(fileName: rawName, mimeType: mime)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("MuseDownloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let tempFile = tempDir.appendingPathComponent("\(UUID().uuidString)_\(fileName)")
        do {
            try data.write(to: tempFile, options: .atomic)
            finalizeDownloadedFile(at: tempFile, fileName: fileName)
        } catch {
            delegate?.webPool(self, didUpdateDownload: ActiveDownloadState(
                id: UUID(),
                fileName: fileName,
                progress: 0,
                savedLocation: nil,
                isCompleted: false,
                errorMessage: error.localizedDescription
            ))
        }
    }

    private func ensureExtension(fileName: String, mimeType: String) -> String {
        if !(fileName as NSString).pathExtension.isEmpty {
            return fileName
        }
        let lower = mimeType.lowercased()
        if lower.contains("png") { return fileName + ".png" }
        if lower.contains("jpeg") || lower.contains("jpg") { return fileName + ".jpg" }
        if lower.contains("webp") { return fileName + ".webp" }
        if lower.contains("mp4") { return fileName + ".mp4" }
        if lower.contains("pdf") { return fileName + ".pdf" }
        return fileName
    }
}

/// Breaks retain cycle between `WKUserContentController` and `WebViewPoolManager`.
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?
    init(delegate: WKScriptMessageHandler) { self.delegate = delegate }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}
