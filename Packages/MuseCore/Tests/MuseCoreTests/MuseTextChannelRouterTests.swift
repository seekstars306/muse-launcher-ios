import XCTest
@testable import MuseCore

final class MuseTextChannelRouterTests: XCTestCase {

    func testSideChatUrlClassification() {
        XCTAssertTrue(MuseTextChannelRouter.isSideChatUrl("https://muse.ai/thread/new"))
        XCTAssertTrue(MuseTextChannelRouter.isSideChatUrl("https://muse.ai/thread/abc123"))
        XCTAssertTrue(MuseTextChannelRouter.isSideChatUrl("https://www.muse.ai/thread/xyz-9?foo=1"))
        XCTAssertFalse(MuseTextChannelRouter.isSideChatUrl("https://muse.ai/"))
        XCTAssertFalse(MuseTextChannelRouter.isSideChatUrl("https://muse.ai/thread/"))
        XCTAssertFalse(MuseTextChannelRouter.isSideChatUrl("https://example.com/thread/new"))

        XCTAssertTrue(MuseTextChannelRouter.isNewSideChatDraftUrl("https://muse.ai/thread/new"))
        XCTAssertTrue(MuseTextChannelRouter.isNewSideChatDraftUrl("https://muse.ai/thread/new/"))
        XCTAssertFalse(MuseTextChannelRouter.isNewSideChatDraftUrl("https://muse.ai/thread/abc123"))
        XCTAssertFalse(MuseTextChannelRouter.isNewSideChatDraftUrl("https://muse.ai/"))
    }

    func testCrossAccountParallelismAndPerAccountFifo() {
        let router = MuseTextChannelRouter()

        let r1a = MuseTextChannelRouter.Request(requestId: "r1a", accountId: 1, prompt: "p1", newChat: true, ownerTag: "plugin:tavern")
        let r2a = MuseTextChannelRouter.Request(requestId: "r2a", accountId: 2, prompt: "p2", newChat: true, ownerTag: "plugin:tavern")
        let r1b = MuseTextChannelRouter.Request(requestId: "r1b", accountId: 1, prompt: "p3", newChat: false, ownerTag: "plugin:tavern")

        XCTAssertTrue(r1a.sideChatOnly)

        let e1a = router.enqueue(r1a)
        let e2a = router.enqueue(r2a)
        let e1b = router.enqueue(r1b)

        XCTAssertTrue(e1a.accepted && e1a.startNow)
        XCTAssertTrue(e2a.accepted && e2a.startNow)
        XCTAssertTrue(e1b.accepted && !e1b.startNow)
        XCTAssertEqual(e1b.queueDepth, 1)
        XCTAssertEqual(router.totalInFlightCount, 3)

        let dup = router.enqueue(r1a)
        XCTAssertFalse(dup.accepted)

        // Completing wrong requestId must not advance queue
        XCTAssertNil(router.complete(accountId: 1, requestId: "r1b").finished)

        let done1a = router.complete(accountId: 1, requestId: "r1a")
        XCTAssertEqual(done1a.finished?.requestId, "r1a")
        XCTAssertEqual(done1a.nextToStart?.requestId, "r1b")
        XCTAssertTrue(router.isActiveRequest(accountId: 1, requestId: "r1b"))
        XCTAssertTrue(router.isActiveRequest(accountId: 2, requestId: "r2a"))
    }

    func testCancelOwnerPromotesOtherOwnerAndReleasesPins() {
        let router = MuseTextChannelRouter()
        router.pinAccounts(ownerTag: "plugin:a", accountIds: [1, 2])
        router.pinAccounts(ownerTag: "plugin:b", accountIds: [2, 3])
        XCTAssertEqual(router.protectedAccountIds, Set([1, 2, 3]))

        _ = router.enqueue(MuseTextChannelRouter.Request(requestId: "a1", accountId: 1, prompt: "hi", newChat: true, ownerTag: "plugin:a"))
        _ = router.enqueue(MuseTextChannelRouter.Request(requestId: "b1", accountId: 1, prompt: "yo", newChat: true, ownerTag: "plugin:b"))

        let res = router.cancelOwner("plugin:a")
        XCTAssertEqual(res.cancelledRequests.map(\.requestId), ["a1"])
        XCTAssertEqual(res.stoppedActiveAccounts, Set([1]))
        XCTAssertEqual(res.nextToStart.map(\.requestId), ["b1"])
        XCTAssertTrue(router.isActiveRequest(accountId: 1, requestId: "b1"))
        XCTAssertTrue(router.isProtected(1))
        XCTAssertTrue(router.isProtected(2))
        XCTAssertTrue(router.isProtected(3))

        router.releasePins(ownerTag: "plugin:b")
        XCTAssertTrue(router.isProtected(1)) // still active request b1
        XCTAssertFalse(router.isProtected(2))
        XCTAssertFalse(router.isProtected(3))
    }

    func testPluginManifestAndHostShimExposeTextChannel() throws {
        let json = """
        {
          "id": "liars-tavern",
          "name": "奇幻酒馆",
          "version": "1.0.0",
          "bridgeVersion": 1,
          "platform": "multi",
          "entry": "index.html",
          "permissions": ["muse.fuel", "muse.fuel.multi", "storage"]
        }
        """
        let mf = try PluginManifest.parse(json)
        XCTAssertTrue(mf.hasPermission("muse.fuel.multi"))

        let accountsJson = MuseFuelHelper.buildTextChannelAccountsJson(
            accounts: [
                Account(id: 1, name: "Main", avatar: "M", logged: true),
                Account(id: 2, name: "Sub", avatar: "S", logged: true)
            ],
            currentId: 1
        )
        let shim = PluginManager.buildIosHostShimScript(
            manifest: mf,
            initialStorage: [:],
            fuelMode: "live",
            accountName: "Main",
            accountLoggedIn: true,
            sttAvailable: false,
            ttsAvailable: true,
            textChannelSupported: true,
            textChannelAccountsJson: accountsJson
        )
        XCTAssertTrue(shim.contains("host.textChannel"))
        XCTAssertTrue(shim.contains("listAccounts"))
        XCTAssertTrue(shim.contains("warmUp"))
        XCTAssertTrue(shim.contains("\"name\":\"Sub\""))

        let bridge = MuseFuelHelper.buildFuelBridgeScript()
        XCTAssertTrue(bridge.contains("NOT_IN_SIDE_CHAT"))
        XCTAssertTrue(bridge.contains("window.webkit.messageHandlers.museFuel"))
    }
}
