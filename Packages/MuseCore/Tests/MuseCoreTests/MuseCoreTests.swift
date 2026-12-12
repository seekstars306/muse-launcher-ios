import XCTest
@testable import MuseCore

final class MuseCoreTests: XCTestCase {

    func testDeterministicDataStoreIdentifier() {
        let a1 = Account.dataStoreIdentifier(for: 1)
        let a1Again = Account.dataStoreIdentifier(for: 1)
        let a2 = Account.dataStoreIdentifier(for: 2)
        XCTAssertEqual(a1, a1Again)
        XCTAssertNotEqual(a1, a2)
    }

    func testAccountJsonCodecRoundTripAndAndroidCompatibility() {
        let androidJson = """
        [
          {"id":1,"name":"主号","avatar":"主","hasImage":false,"shortcut_token":"abc123","proxy":"http://127.0.0.1:7890","tags":["主力","VIP"]},
          {"id":2,"name":"副号","avatar":"🔥","hasImage":true,"proxy":"socks5://u:p@1.2.3.4:1080","tags":[]}
        ]
        """
        let decoded = AccountJsonCodec.fromJsonOrNull(androidJson)
        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.count, 2)
        XCTAssertEqual(decoded?[0].name, "主号")
        XCTAssertEqual(decoded?[0].shortcutToken, "abc123")
        XCTAssertEqual(decoded?[0].tags, ["主力", "VIP"])
        XCTAssertEqual(decoded?[1].proxy, "socks5://u:p@1.2.3.4:1080")

        let reencoded = AccountJsonCodec.toJson(decoded ?? [])
        XCTAssertNotNil(reencoded)
        let roundTrip = AccountJsonCodec.fromJsonOrNull(reencoded)
        XCTAssertEqual(roundTrip, decoded)
    }

    func testAccountBackupStripsCredentialsByDefault() {
        let accts = [
            Account(id: 1, name: "A", proxy: "http://user:secret@1.2.3.4:8080", tags: ["work"]),
            Account(id: 2, name: "B", proxy: "socks5://127.0.0.1:1080")
        ]
        let safeJson = AccountBackup.exportJson(accts, includeCredentials: false)
        XCTAssertNotNil(safeJson)
        XCTAssertFalse(safeJson!.contains("secret"))
        XCTAssertTrue(safeJson!.contains("http://1.2.3.4:8080"))

        let withCreds = AccountBackup.exportJson(accts, includeCredentials: true)
        XCTAssertTrue(withCreds!.contains("user:secret@1.2.3.4:8080"))

        let parsed = AccountBackup.parseImport(safeJson)!
        let summary = AccountBackup.summarize(existing: [accts[0]], imported: parsed)
        XCTAssertEqual(summary, AccountBackup.ImportSummary(total: 2, update: 1, add: 1))
    }

    func testProxyParserAndSanitizer() {
        XCTAssertEqual(ProxyParser.normalize("127.0.0.1:7890"), "http://127.0.0.1:7890")
        XCTAssertEqual(ProxyParser.sanitizeForLog("http://u:p@1.2.3.4:3128"), "http://1.2.3.4:3128")
        XCTAssertEqual(ProxyParser.sanitizeForLog(""), "(direct)")

        let http = ProxyParser.parse("127.0.0.1:7890")
        XCTAssertEqual(http, ParsedProxy(scheme: .http, host: "127.0.0.1", port: 7890))

        let socks = ProxyParser.parse("socks5://alice:pw123@10.0.0.2:1080")
        XCTAssertEqual(socks, ParsedProxy(scheme: .socks5, host: "10.0.0.2", port: 1080, username: "alice", password: "pw123"))

        let https = ProxyParser.parse("https://proxy.example.com:8443")
        XCTAssertEqual(https, ParsedProxy(scheme: .https, host: "proxy.example.com", port: 8443))

        XCTAssertNil(ProxyParser.parse("ftp://1.2.3.4:21"))
        XCTAssertNil(ProxyParser.parse("not a proxy"))
    }

    func testCloudflareTraceParsing() {
        let trace = """
        fl=29f12
        h=cloudflare.com
        ip=203.0.113.42
        ts=1700000000.123
        loc=JP
        """
        let parsed = ProxyProbe.parseCloudflareTrace(trace)
        XCTAssertEqual(parsed.ip, "203.0.113.42")
        XCTAssertEqual(parsed.country, "JP")
    }

    func testMuseUrlHelper() {
        XCTAssertTrue(MuseUrlHelper.isMusePage("https://muse.ai/thread/123"))
        XCTAssertTrue(MuseUrlHelper.isMusePage("https://app.muse.ai/"))
        XCTAssertFalse(MuseUrlHelper.isMusePage("https://example.com"))
        XCTAssertTrue(MuseUrlHelper.isExternalPage("https://github.com/seekstars306"))
        XCTAssertFalse(MuseUrlHelper.isExternalPage("about:blank"))
        XCTAssertTrue(MuseUrlHelper.isTrustedWebPermissionOrigin("https://muse.ai"))
        XCTAssertTrue(MuseUrlHelper.isTrustedWebPermissionOrigin("https://cdn.metaaiusercontent.com/x"))
        XCTAssertFalse(MuseUrlHelper.isTrustedWebPermissionOrigin("https://evil.example.com"))

        let history = [
            "https://muse.ai/",
            "https://muse.ai/thread/abc",
            "https://example.com/1",
            "https://example.com/2"
        ]
        XCTAssertEqual(MuseUrlHelper.findLastMuseHistoryStep(historyUrls: history, currentIndex: 3), -2)
        XCTAssertEqual(MuseUrlHelper.findLastMuseHistoryStep(historyUrls: ["https://a.com", "https://b.com"], currentIndex: 1), 0)
    }

    func testThemeCookieHelperPreservesFields() {
        let existing = "%7B%22accent%22%3A%22blue%22%2C%22mode%22%3A%22light%22%7D"
        let updated = ThemeCookieHelper.buildThemeCookieValue(existingRawValue: existing, dark: true)
        let parsed = ThemeCookieHelper.parseThemeJson(updated)
        XCTAssertEqual(parsed["mode"] as? String, "dark")
        XCTAssertEqual(parsed["accent"] as? String, "blue")
    }

    func testLruAccountRegistryEviction() {
        let lru = LruAccountRegistry<String>(maxAlive: 2)
        XCTAssertTrue(lru.touchAndEvict(1, value: "w1").isEmpty)
        XCTAssertTrue(lru.touchAndEvict(2, value: "w2").isEmpty)
        _ = lru.get(1) // refresh 1 so 2 becomes eldest
        let evicted = lru.touchAndEvict(3, value: "w3")
        XCTAssertEqual(evicted.map(\.0), [2])
        XCTAssertTrue(lru.contains(1))
        XCTAssertFalse(lru.contains(2))
        XCTAssertTrue(lru.contains(3))
    }

    func testAccountsStoreOffloadsProxyCredentialsToSecretStore() {
        let kv = InMemoryKeyValueStore()
        let secrets = InMemorySecretStore()
        let store = AccountsStore(kv: kv, secrets: secrets)

        var a = store.addAccount(name: "Alpha")
        a.proxy = "http://user:topsecret@1.2.3.4:8080"
        store.updateAccount(a)

        let rawJson = kv.string(forKey: "muse_accounts_json") ?? ""
        XCTAssertFalse(rawJson.contains("topsecret"))

        let reloaded = AccountsStore(kv: kv, secrets: secrets)
        XCTAssertEqual(reloaded.accounts.first?.proxy, "http://user:topsecret@1.2.3.4:8080")

        reloaded.deleteAccount(id: a.id)
        XCTAssertNil(secrets.readSecret(forKey: "proxy_acct_\(a.id)"))
    }

    func testAppUpdateHelperVersionComparison() {
        XCTAssertTrue(AppUpdateHelper.isNewerVersion("v1.1.0", than: "1.0.0"))
        XCTAssertTrue(AppUpdateHelper.isNewerVersion("1.0.1", than: "1.0.0"))
        XCTAssertFalse(AppUpdateHelper.isNewerVersion("1.0.0", than: "1.0.0"))
        XCTAssertFalse(AppUpdateHelper.isNewerVersion("v0.9.9", than: "1.0.0"))
    }

    func testResourcePolicyCapacity() {
        let gb: UInt64 = 1024 * 1024 * 1024
        XCTAssertEqual(ResourcePolicy.recommendedWebViewCapacity(totalMemBytes: 4 * gb), 2)
        XCTAssertEqual(ResourcePolicy.recommendedWebViewCapacity(totalMemBytes: 6 * gb), 3)
        XCTAssertEqual(ResourcePolicy.recommendedWebViewCapacity(totalMemBytes: 8 * gb), 3)
    }

    func testCredentialArchiveEncryptDecryptRoundTrip() throws {
        let bundle = CredentialBundle(accounts: [
            CredentialAccount(
                name: "Primary",
                avatar: "P",
                proxy: "http://u:p@1.2.3.4:8080",
                tags: ["vip"],
                cookiesCaptured: true,
                cookies: [
                    CredentialCookie(name: "hatch_sess", value: "tok123", domain: ".muse.ai", isSecure: true, isHttpOnly: true)
                ]
            )
        ])
        let encrypted = try CredentialArchive.encrypt(bundle, password: "strong-password-123")
        XCTAssertEqual(String(data: encrypted.prefix(8), encoding: .utf8), "MUSECRED")

        let decrypted = try CredentialArchive.decrypt(encrypted, password: "strong-password-123")
        XCTAssertEqual(decrypted.Accounts.count, 1)
        XCTAssertEqual(decrypted.Accounts[0].Name, "Primary")
        XCTAssertEqual(decrypted.Accounts[0].Cookies.first?.Value, "tok123")

        XCTAssertThrowsError(try CredentialArchive.decrypt(encrypted, password: "wrong-password-123"))
    }

    func testTaskBoardStoreLifecycleAndHomeMigration() {
        let board = TaskBoardStore()
        let homeEv = TaskBoardStore.ParsedEvent(type: "started", url: "https://muse.ai/", title: "New", summary: "")
        XCTAssertTrue(board.ingestEvent(accountId: 1, event: homeEv, nowMs: 1000))
        let chatEv = TaskBoardStore.ParsedEvent(type: "needs_review", url: "https://muse.ai/thread/99", title: "Coding", summary: "Review")
        XCTAssertTrue(board.ingestEvent(accountId: 1, event: chatEv, nowMs: 5000))

        let snap = board.snapshot()
        XCTAssertEqual(snap.totalCount, 1)
        XCTAssertEqual(snap.needsReviewCount, 1)
        XCTAssertEqual(snap.tasks.first?.chatUrl, "https://muse.ai/thread/99")
    }

    func testMergedPoolWeeklyFirstAndBalancePrompt() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pool_test_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = MergedPoolStore(rootDirectory: dir)
        let pool = try store.createPool(name: "Team", memberAccountIds: [1, 2], nowMs: 1000)

        // Account 1 exhausts weekly, Account 2 still has weekly -> silent switchWeekly
        store.updateMemberQuota(poolId: pool.id, accountId: 1, weeklyPercentUsed: 100, topupBalance: 500, nowMs: 2000)
        store.updateMemberQuota(poolId: pool.id, accountId: 2, weeklyPercentUsed: 30, topupBalance: 0, nowMs: 2000)
        let d1 = store.evaluateQuotaDecision(poolId: pool.id, nowMs: 2000)
        XCTAssertEqual(d1.action, .switchWeekly)
        XCTAssertEqual(d1.recommendedAccountId, 2)

        // Account 2 also exhausts weekly -> prompt confirmBalance (Account 1 has balance)
        store.updateMemberQuota(poolId: pool.id, accountId: 2, weeklyPercentUsed: 100, topupBalance: 0, nowMs: 3000)
        let d2 = store.evaluateQuotaDecision(poolId: pool.id, nowMs: 3000)
        XCTAssertEqual(d2.action, .confirmBalance)
        XCTAssertEqual(d2.recommendedAccountId, 1)

        // After approval -> switchBalance
        store.approveBalanceConsumption(poolId: pool.id, nowMs: 3000)
        let d3 = store.evaluateQuotaDecision(poolId: pool.id, nowMs: 3001)
        XCTAssertEqual(d3.action, .ok)
    }

    func testMiniZipAndPluginInstall() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plug_test_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let manifestJson = """
        {"id":"demo-game","name":"演示插件","version":"1.0.0","bridgeVersion":1,"platform":"mobile","entry":"index.html","thumbnail":"thumbnail.png","author":"seekstars306","permissions":["storage","muse.fuel"]}
        """
        let zipData = MiniZip.createStoredZip(entries: [
            MiniZip.Entry(path: "manifest.json", data: Data(manifestJson.utf8)),
            MiniZip.Entry(path: "index.html", data: Data("<html><body>ok</body></html>".utf8)),
            MiniZip.Entry(path: "thumbnail.png", data: Data([0x89, 0x50, 0x4E, 0x47]))
        ])

        let mgr = PluginManager(baseDir: dir)
        let installed = try mgr.installFromZipData(zipData)
        XCTAssertEqual(installed.manifest.id, "demo-game")
        XCTAssertEqual(installed.manifest.platform, "mobile")
        XCTAssertEqual(installed.manifest.thumbnail, "thumbnail.png")
        XCTAssertNotNil(mgr.installedThumbnailURL(for: installed))
        XCTAssertEqual(mgr.listInstalled().count, 1)

        let catJson = """
        {"plugins":[{"id":"night-watch","name":"深夜门禁","version":"1.0.1","bridgeVersion":1,"platform":"multi","author":"seekstars306","downloadUrl":"https://example.com/nw.zip","thumbnailUrl":"https://example.com/nw.png","sizeBytes":296425}]}
        """
        let parsedCatalog = PluginManager.parseCatalogJson(catJson)
        XCTAssertEqual(parsedCatalog.count, 1)
        XCTAssertEqual(parsedCatalog[0].platform, "multi")
        XCTAssertEqual(parsedCatalog[0].thumbnailUrl, "https://example.com/nw.png")
        XCTAssertEqual(parsedCatalog[0].author, "seekstars306")

        let storage = mgr.openStorage(for: "demo-game")
        XCTAssertTrue(storage.set("score", value: "42"))
        XCTAssertEqual(storage.get("score"), "42")

        let shim = PluginManager.buildIosHostShimScript(
            manifest: installed.manifest,
            initialStorage: storage.snapshotDictionary(),
            fuelMode: "live",
            accountName: "Main",
            accountLoggedIn: true,
            sttAvailable: true,
            ttsAvailable: true
        )
        XCTAssertTrue(shim.contains("window.MusePluginHost"))
        XCTAssertTrue(shim.contains("\"score\""))
    }

    func testSharedSpaceAndWorkflowEngine() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ws_test_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let space = SharedSpaceStore(rootDirectory: dir)
        let ws = try space.createWorkspace(name: "Project X", boundAccountIds: [1, 2], boundAccountNames: ["A", "B"])
        _ = try space.addFile(workspaceId: ws.workspaceId, fileName: "notes.md", data: Data("# Hello".utf8), sourceAccountId: 1, sourceAccountName: "A")
        let zip = try space.exportArchive(workspaceId: ws.workspaceId)
        XCTAssertTrue(MiniZip.isZipMagic(zip))

        let engine = WorkflowEngine()
        var wf = WorkflowEngine.WorkflowState(
            workspaceId: ws.workspaceId,
            goal: "Ship iOS",
            plannerAccountId: 1,
            accountProfiles: [
                WorkflowEngine.AccountCapabilityProfile(accountId: 1, capabilities: ["research"]),
                WorkflowEngine.AccountCapabilityProfile(accountId: 2, capabilities: ["code"])
            ],
            nodes: [
                WorkflowEngine.WorkflowNode(nodeId: "n1", title: "Spec", requiredCaps: ["research"]),
                WorkflowEngine.WorkflowNode(nodeId: "n2", title: "Build", deps: ["n1"], requiredCaps: ["code"])
            ]
        )
        engine.refreshReadyNodes(&wf, nowMs: 1000)
        XCTAssertEqual(wf.nodes[0].status, .ready)
        XCTAssertEqual(wf.nodes[1].status, .pending)
        XCTAssertTrue(engine.claimNode(&wf, nodeId: "n1", accountId: 1, nowMs: 1001))
        XCTAssertTrue(engine.completeNode(&wf, nodeId: "n1", summary: "Done", nowMs: 1002))
        XCTAssertEqual(wf.nodes[0].status, .committed)
        XCTAssertEqual(wf.nodes[1].status, .ready)
        XCTAssertEqual(engine.recommendAccount(for: wf.nodes[1], in: wf, nowMs: 1002), 2)
    }
}
