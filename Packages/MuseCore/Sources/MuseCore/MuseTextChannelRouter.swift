import Foundation

/// Pure-Swift internal text-channel router mirroring Android `MuseTextChannelRouter`.
///
/// Design invariants:
/// 1. Cross-account true parallelism: distinct `accountId` values execute independently.
/// 2. Per-account strict FIFO queue: only one request runs per `accountId` at a time.
/// 3. Side-chat isolation by default: `sideChatOnly = true` (`/thread/new` -> `/thread/<id>`), never `/`.
/// 4. Owner isolation (`ownerTag`): pin, bulk-cancel, and release scoped per plugin/module.
public final class MuseTextChannelRouter {

    public static let sideChatNewURL = URL(string: "https://muse.ai/thread/new")!
    public static let sideChatNewURLString = "https://muse.ai/thread/new"

    /// Returns true only for `muse.ai` side-chat paths (`/thread/new` or `/thread/<id>`), never `/`.
    public static func isSideChatUrl(_ urlString: String?) -> Bool {
        guard MuseUrlHelper.isMusePage(urlString),
              let raw = urlString?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: raw) else {
            return false
        }
        let path = url.path.lowercased()
        return path.hasPrefix("/thread/") && path.count > "/thread/".count
    }

    /// Returns true for the blank new side-chat draft URL (`/thread/new`).
    public static func isNewSideChatDraftUrl(_ urlString: String?) -> Bool {
        guard MuseUrlHelper.isMusePage(urlString),
              let raw = urlString?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: raw) else {
            return false
        }
        var norm = url.path.lowercased()
        while norm.count > 1 && norm.hasSuffix("/") {
            norm.removeLast()
        }
        return norm == "/thread/new"
    }

    public struct Request: Equatable, Sendable {
        public let requestId: String
        public let accountId: Int64
        public let prompt: String
        public let newChat: Bool
        public let sideChatOnly: Bool
        public let stopMarker: String
        public let ownerTag: String
        public let createdAtMs: Int64

        public init(
            requestId: String,
            accountId: Int64,
            prompt: String,
            newChat: Bool,
            sideChatOnly: Bool = true,
            stopMarker: String = "",
            ownerTag: String = "default",
            createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
        ) {
            self.requestId = requestId.trimmingCharacters(in: .whitespacesAndNewlines)
            self.accountId = accountId
            self.prompt = prompt
            self.newChat = newChat
            self.sideChatOnly = sideChatOnly
            self.stopMarker = stopMarker
            let trimmedOwner = ownerTag.trimmingCharacters(in: .whitespacesAndNewlines)
            self.ownerTag = trimmedOwner.isEmpty ? "default" : trimmedOwner
            self.createdAtMs = createdAtMs
        }
    }

    public struct EnqueueResult: Equatable, Sendable {
        public let accepted: Bool
        public let startNow: Bool
        public let queueDepth: Int
    }

    public struct CompleteResult: Equatable, Sendable {
        public let finished: Request?
        public let nextToStart: Request?
    }

    public struct CancelResult: Equatable, Sendable {
        public let cancelled: Request?
        public let wasActive: Bool
        public let nextToStart: Request?
    }

    public struct BulkCancelResult: Equatable, Sendable {
        public let cancelledRequests: [Request]
        public let stoppedActiveAccounts: Set<Int64>
        public let nextToStart: [Request]
    }

    private var activeByAccount: [Int64: Request] = [:]
    private var queueByAccount: [Int64: [Request]] = [:]
    private var byRequestId: [String: Request] = [:]
    private var pinnedByOwner: [String: Set<Int64>] = [:]

    public init() {}

    @discardableResult
    public func enqueue(_ req: Request) -> EnqueueResult {
        guard !req.requestId.isEmpty, req.accountId > 0 else {
            return EnqueueResult(accepted: false, startNow: false, queueDepth: 0)
        }
        if byRequestId[req.requestId] != nil {
            return EnqueueResult(accepted: false, startNow: false, queueDepth: queueDepth(for: req.accountId))
        }
        byRequestId[req.requestId] = req
        if activeByAccount[req.accountId] == nil {
            activeByAccount[req.accountId] = req
            return EnqueueResult(accepted: true, startNow: true, queueDepth: 0)
        }
        var q = queueByAccount[req.accountId] ?? []
        q.append(req)
        queueByAccount[req.accountId] = q
        return EnqueueResult(accepted: true, startNow: false, queueDepth: q.count)
    }

    public func isActiveRequest(accountId: Int64, requestId: String) -> Bool {
        guard accountId > 0, !requestId.isEmpty else { return false }
        return activeByAccount[accountId]?.requestId == requestId
    }

    public func activeRequest(for accountId: Int64) -> Request? {
        activeByAccount[accountId]
    }

    public func findRequest(_ requestId: String) -> Request? {
        guard !requestId.isEmpty else { return nil }
        return byRequestId[requestId]
    }

    @discardableResult
    public func complete(accountId: Int64, requestId: String) -> CompleteResult {
        guard isActiveRequest(accountId: accountId, requestId: requestId) else {
            return CompleteResult(finished: nil, nextToStart: nil)
        }
        let finished = activeByAccount.removeValue(forKey: accountId)
        byRequestId.removeValue(forKey: requestId)
        let next = promoteNext(for: accountId)
        return CompleteResult(finished: finished, nextToStart: next)
    }

    @discardableResult
    public func cancelRequest(_ requestId: String) -> CancelResult {
        guard !requestId.isEmpty, let target = byRequestId.removeValue(forKey: requestId) else {
            return CancelResult(cancelled: nil, wasActive: false, nextToStart: nil)
        }
        if activeByAccount[target.accountId]?.requestId == requestId {
            activeByAccount.removeValue(forKey: target.accountId)
            let next = promoteNext(for: target.accountId)
            return CancelResult(cancelled: target, wasActive: true, nextToStart: next)
        }
        if var q = queueByAccount[target.accountId] {
            q.removeAll { $0.requestId == requestId }
            if q.isEmpty {
                queueByAccount.removeValue(forKey: target.accountId)
            } else {
                queueByAccount[target.accountId] = q
            }
        }
        return CancelResult(cancelled: target, wasActive: false, nextToStart: nil)
    }

    @discardableResult
    public func cancelAccount(_ accountId: Int64) -> BulkCancelResult {
        var cancelled: [Request] = []
        var stopped: Set<Int64> = []
        if let active = activeByAccount.removeValue(forKey: accountId) {
            byRequestId.removeValue(forKey: active.requestId)
            cancelled.append(active)
            stopped.insert(accountId)
        }
        if let q = queueByAccount.removeValue(forKey: accountId) {
            for r in q {
                byRequestId.removeValue(forKey: r.requestId)
                cancelled.append(r)
            }
        }
        return BulkCancelResult(cancelledRequests: cancelled, stoppedActiveAccounts: stopped, nextToStart: [])
    }

    @discardableResult
    public func cancelOwner(_ ownerTag: String) -> BulkCancelResult {
        let tag = Self.normalizeOwner(ownerTag)
        pinnedByOwner.removeValue(forKey: tag)

        var cancelled: [Request] = []
        var stoppedAccounts: Set<Int64> = []
        var promoted: [Request] = []

        for accId in Array(queueByAccount.keys) {
            guard let q = queueByAccount[accId] else { continue }
            var kept: [Request] = []
            for r in q {
                if r.ownerTag == tag {
                    byRequestId.removeValue(forKey: r.requestId)
                    cancelled.append(r)
                } else {
                    kept.append(r)
                }
            }
            if kept.isEmpty {
                queueByAccount.removeValue(forKey: accId)
            } else {
                queueByAccount[accId] = kept
            }
        }

        let affectedActive = activeByAccount.compactMap { (accId, req) -> Int64? in
            req.ownerTag == tag ? accId : nil
        }
        for accId in affectedActive {
            if let active = activeByAccount.removeValue(forKey: accId) {
                byRequestId.removeValue(forKey: active.requestId)
                cancelled.append(active)
                stoppedAccounts.insert(accId)
                if let next = promoteNext(for: accId) {
                    promoted.append(next)
                }
            }
        }
        return BulkCancelResult(cancelledRequests: cancelled, stoppedActiveAccounts: stoppedAccounts, nextToStart: promoted)
    }

    public func pinAccounts(ownerTag: String, accountIds: [Int64]) {
        let tag = Self.normalizeOwner(ownerTag)
        let clean = Set(accountIds.filter { $0 > 0 })
        if clean.isEmpty {
            pinnedByOwner.removeValue(forKey: tag)
        } else {
            pinnedByOwner[tag] = clean
        }
    }

    public func releasePins(ownerTag: String) {
        pinnedByOwner.removeValue(forKey: Self.normalizeOwner(ownerTag))
    }

    public var protectedAccountIds: Set<Int64> {
        var out = Set(activeByAccount.keys)
        out.formUnion(queueByAccount.keys)
        for pinned in pinnedByOwner.values {
            out.formUnion(pinned)
        }
        return out
    }

    public func isProtected(_ accountId: Int64) -> Bool {
        guard accountId > 0 else { return false }
        if activeByAccount[accountId] != nil || queueByAccount[accountId] != nil {
            return true
        }
        return pinnedByOwner.values.contains { $0.contains(accountId) }
    }

    public func hasActiveOrQueued(for accountId: Int64) -> Bool {
        if activeByAccount[accountId] != nil { return true }
        return !(queueByAccount[accountId]?.isEmpty ?? true)
    }

    public func queueDepth(for accountId: Int64) -> Int {
        queueByAccount[accountId]?.count ?? 0
    }

    public var totalInFlightCount: Int {
        byRequestId.count
    }

    private func promoteNext(for accountId: Int64) -> Request? {
        guard var q = queueByAccount[accountId], !q.isEmpty else {
            queueByAccount.removeValue(forKey: accountId)
            return nil
        }
        let next = q.removeFirst()
        if q.isEmpty {
            queueByAccount.removeValue(forKey: accountId)
        } else {
            queueByAccount[accountId] = q
        }
        activeByAccount[accountId] = next
        return next
    }

    private static func normalizeOwner(_ ownerTag: String) -> String {
        let trimmed = ownerTag.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "default" : trimmed
    }
}
