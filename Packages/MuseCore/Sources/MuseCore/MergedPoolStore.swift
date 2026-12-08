import Foundation

/// Merged virtual account pool store & weekly-quota-first load-balancing scheduler.
/// Protocol-compatible with Android/Windows `merged_pools.json` v1.
public final class MergedPoolStore {

    public static let currentSchemaVersion = 1
    public static let maxThreadsPerPool = 80
    public static let defaultCooldownMs: Int64 = 12 * 60 * 60 * 1000

    public enum MemberTier: Int, Comparable, Sendable {
        case weeklyAvailable = 0
        case weeklyUnknown = 1
        case balanceOnly = 2
        case exhausted = 3

        public static func < (lhs: MemberTier, rhs: MemberTier) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    public enum QuotaAction: String, Equatable, Sendable {
        case ok
        case switchWeekly = "switch_weekly"
        case confirmBalance = "confirm_balance"
        case switchBalance = "switch_balance"
        case allExhausted = "all_exhausted"
    }

    public struct PoolMemberStats: Codable, Equatable, Sendable {
        public var dispatchCount: Int = 0
        public var cooldownUntilMs: Int64 = 0
        public var cooldownReason: String = ""
        public var lastUsedAtMs: Int64 = 0
        public var weeklyPercentUsed: Int = -1
        public var weeklyQuotaStatus: String = ""
        public var weeklyResetAtMs: Int64 = 0
        public var topupBalance: Int64 = -1
        public var topupTotal: Int64 = -1
        public var usageLabel: String = ""
        public var topupLabel: String = ""
        public var quotaCheckedAtMs: Int64 = 0

        public init() {}
    }

    public struct MergedPoolThread: Codable, Identifiable, Equatable, Sendable {
        public var id: String
        public var title: String
        public var accountId: Int64
        public var accountNameSnapshot: String
        public var chatUrl: String
        public var handoffCount: Int
        public var unavailableReason: String
        public var createdAtMs: Int64
        public var updatedAtMs: Int64

        public var isUnavailable: Bool { !unavailableReason.isEmpty }

        public init(
            id: String = "th_\(Int64(Date().timeIntervalSince1970 * 1000))_\(Int.random(in: 1000...9999))",
            title: String,
            accountId: Int64,
            accountNameSnapshot: String = "",
            chatUrl: String,
            handoffCount: Int = 0,
            unavailableReason: String = "",
            createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
            updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
        ) {
            self.id = id
            self.title = title
            self.accountId = accountId
            self.accountNameSnapshot = accountNameSnapshot
            self.chatUrl = chatUrl
            self.handoffCount = handoffCount
            self.unavailableReason = unavailableReason
            self.createdAtMs = createdAtMs
            self.updatedAtMs = updatedAtMs
        }
    }

    public struct MergedAccountPool: Codable, Identifiable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var avatar: String
        public var memberAccountIds: [Int64]
        public var activeAccountId: Int64
        public var autoHandoffOnQuota: Bool
        public var balanceApprovedUntilResetMs: Int64
        public var createdAtMs: Int64
        public var updatedAtMs: Int64
        public var memberStats: [String: PoolMemberStats]
        public var threads: [MergedPoolThread]

        public init(
            id: String,
            name: String,
            avatar: String = "🔗",
            memberAccountIds: [Int64],
            activeAccountId: Int64,
            autoHandoffOnQuota: Bool = true,
            balanceApprovedUntilResetMs: Int64 = 0,
            createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
            updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
            memberStats: [String: PoolMemberStats] = [:],
            threads: [MergedPoolThread] = []
        ) {
            self.id = id
            self.name = name
            self.avatar = avatar
            self.memberAccountIds = memberAccountIds
            self.activeAccountId = activeAccountId
            self.autoHandoffOnQuota = autoHandoffOnQuota
            self.balanceApprovedUntilResetMs = balanceApprovedUntilResetMs
            self.createdAtMs = createdAtMs
            self.updatedAtMs = updatedAtMs
            self.memberStats = memberStats
            self.threads = threads
        }
    }

    public struct QuotaDecision: Equatable, Sendable {
        public let action: QuotaAction
        public let recommendedAccountId: Int64
        public let weeklyAvailableCount: Int
        public let balanceAvailableCount: Int
        public let earliestResetAtMs: Int64
    }

    private struct StoreFilePayload: Codable {
        var schemaVersion: Int = MergedPoolStore.currentSchemaVersion
        var activePoolId: String = ""
        var pools: [MergedAccountPool] = []
    }

    private let storeFile: URL
    public private(set) var pools: [MergedAccountPool] = []
    public private(set) var activePoolId: String = ""

    public init(rootDirectory: URL) {
        try? FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        self.storeFile = rootDirectory.appendingPathComponent("merged_pools.json")
        reload()
    }

    public func reload() {
        guard let data = try? Data(contentsOf: storeFile),
              let payload = try? JSONDecoder().decode(StoreFilePayload.self, from: data) else {
            pools = []
            activePoolId = ""
            return
        }
        pools = payload.pools
        activePoolId = payload.activePoolId
    }

    @discardableResult
    public func createPool(name: String, memberAccountIds: [Int64], nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) throws -> MergedAccountPool {
        let unique = Array(NSOrderedSet(array: memberAccountIds.filter { $0 > 0 })) as? [Int64] ?? []
        guard unique.count >= 2 else {
            throw NSError(domain: "MergedPoolStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Select at least 2 accounts"])
        }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanName.isEmpty ? "Merged Workgroup" : String(cleanName.prefix(24))
        var stats: [String: PoolMemberStats] = [:]
        for id in unique { stats[String(id)] = PoolMemberStats() }

        let pool = MergedAccountPool(
            id: "pool_\(nowMs)_\(Int.random(in: 1000...9999))",
            name: finalName,
            memberAccountIds: unique,
            activeAccountId: unique[0],
            createdAtMs: nowMs,
            updatedAtMs: nowMs,
            memberStats: stats
        )
        pools.append(pool)
        activePoolId = pool.id
        save()
        return pool
    }

    public func deletePool(id: String) {
        pools.removeAll { $0.id == id }
        if activePoolId == id { activePoolId = "" }
        save()
    }

    public func setActivePool(id: String?) {
        activePoolId = id ?? ""
        save()
    }

    public func setActiveMember(poolId: String, accountId: Int64) {
        guard let idx = pools.firstIndex(where: { $0.id == poolId }),
              pools[idx].memberAccountIds.contains(accountId) else { return }
        pools[idx].activeAccountId = accountId
        save()
    }

    public func updateMemberQuota(
        poolId: String,
        accountId: Int64,
        weeklyPercentUsed: Int,
        weeklyQuotaStatus: String = "",
        weeklyResetAtMs: Int64 = 0,
        topupBalance: Int64 = -1,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        guard let idx = pools.firstIndex(where: { $0.id == poolId }),
              pools[idx].memberAccountIds.contains(accountId) else { return }
        let key = String(accountId)
        var st = pools[idx].memberStats[key] ?? PoolMemberStats()
        if weeklyPercentUsed >= 0 { st.weeklyPercentUsed = min(100, weeklyPercentUsed) }
        if !weeklyQuotaStatus.isEmpty { st.weeklyQuotaStatus = weeklyQuotaStatus }
        if weeklyResetAtMs > 0 { st.weeklyResetAtMs = weeklyResetAtMs }
        if topupBalance >= 0 { st.topupBalance = topupBalance }
        st.quotaCheckedAtMs = nowMs

        let exhausted = Self.isWeeklyExhausted(st, nowMs: nowMs)
        if !exhausted && st.weeklyPercentUsed >= 0 && st.weeklyPercentUsed < 100 {
            if st.cooldownReason == "weekly_exhausted" || st.cooldownReason == "quota" {
                st.cooldownUntilMs = 0
                st.cooldownReason = ""
            }
            if pools[idx].balanceApprovedUntilResetMs > 0 {
                pools[idx].balanceApprovedUntilResetMs = 0
            }
        } else if exhausted && st.topupBalance <= 0 {
            let until = st.weeklyResetAtMs > nowMs ? st.weeklyResetAtMs : (nowMs + Self.defaultCooldownMs)
            st.cooldownUntilMs = max(st.cooldownUntilMs, until)
            st.cooldownReason = "weekly_exhausted"
        }

        pools[idx].memberStats[key] = st
        pools[idx].updatedAtMs = nowMs
        save()
    }

    public func approveBalanceConsumption(poolId: String, nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        guard let idx = pools.firstIndex(where: { $0.id == poolId }) else { return }
        let resets = pools[idx].memberStats.values.map(\.weeklyResetAtMs).filter { $0 > nowMs }
        let earliest = resets.min() ?? (nowMs + 24 * 60 * 60 * 1000)
        pools[idx].balanceApprovedUntilResetMs = earliest
        pools[idx].updatedAtMs = nowMs
        save()
    }

    public func recordThread(poolId: String, accountId: Int64, accountName: String, title: String, chatUrl: String, nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        guard let idx = pools.firstIndex(where: { $0.id == poolId }) else { return }
        if let tIdx = pools[idx].threads.firstIndex(where: { $0.chatUrl.caseInsensitiveCompare(chatUrl) == .orderedSame }) {
            pools[idx].threads[tIdx].title = title.isEmpty ? pools[idx].threads[tIdx].title : title
            pools[idx].threads[tIdx].updatedAtMs = nowMs
        } else {
            let thread = MergedPoolThread(
                title: title.isEmpty ? "Muse Chat" : title,
                accountId: accountId,
                accountNameSnapshot: accountName,
                chatUrl: chatUrl,
                createdAtMs: nowMs,
                updatedAtMs: nowMs
            )
            pools[idx].threads.insert(thread, at: 0)
            if pools[idx].threads.count > Self.maxThreadsPerPool {
                pools[idx].threads = Array(pools[idx].threads.prefix(Self.maxThreadsPerPool))
            }
        }
        pools[idx].updatedAtMs = nowMs
        save()
    }

    /// Weekly-quota-first scheduler: never silently spends paid top-up balance while any member
    /// still has weekly quota; prompts once (`confirmBalance`) only when ALL weekly quotas are exhausted.
    public func evaluateQuotaDecision(poolId: String, nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> QuotaDecision {
        guard let pool = pools.first(where: { $0.id == poolId }), !pool.memberAccountIds.isEmpty else {
            return QuotaDecision(action: .allExhausted, recommendedAccountId: 0, weeklyAvailableCount: 0, balanceAvailableCount: 0, earliestResetAtMs: 0)
        }

        var weeklyCandidates: [(Int64, Int)] = []
        var balanceCandidates: [(Int64, Int64)] = []
        var earliestReset: Int64 = 0

        for id in pool.memberAccountIds {
            let st = pool.memberStats[String(id)] ?? PoolMemberStats()
            if st.weeklyResetAtMs > nowMs && (earliestReset == 0 || st.weeklyResetAtMs < earliestReset) {
                earliestReset = st.weeklyResetAtMs
            }
            let tier = Self.classifyTier(st, nowMs: nowMs)
            switch tier {
            case .weeklyAvailable, .weeklyUnknown:
                let pct = st.weeklyPercentUsed >= 0 ? st.weeklyPercentUsed : 50
                weeklyCandidates.append((id, pct))
            case .balanceOnly:
                balanceCandidates.append((id, st.topupBalance))
            case .exhausted:
                break
            }
        }

        let currentStats = pool.memberStats[String(pool.activeAccountId)] ?? PoolMemberStats()
        let currentTier = Self.classifyTier(currentStats, nowMs: nowMs)

        if !weeklyCandidates.isEmpty {
            if currentTier == .weeklyAvailable || currentTier == .weeklyUnknown {
                return QuotaDecision(
                    action: .ok,
                    recommendedAccountId: pool.activeAccountId,
                    weeklyAvailableCount: weeklyCandidates.count,
                    balanceAvailableCount: balanceCandidates.count,
                    earliestResetAtMs: earliestReset
                )
            }
            let best = weeklyCandidates.min(by: { $0.1 < $1.1 })!.0
            return QuotaDecision(
                action: .switchWeekly,
                recommendedAccountId: best,
                weeklyAvailableCount: weeklyCandidates.count,
                balanceAvailableCount: balanceCandidates.count,
                earliestResetAtMs: earliestReset
            )
        }

        if !balanceCandidates.isEmpty {
            let bestBal = balanceCandidates.max(by: { $0.1 < $1.1 })!.0
            if pool.balanceApprovedUntilResetMs > nowMs {
                let action: QuotaAction = (currentTier == .balanceOnly) ? .ok : .switchBalance
                return QuotaDecision(
                    action: action,
                    recommendedAccountId: action == .ok ? pool.activeAccountId : bestBal,
                    weeklyAvailableCount: 0,
                    balanceAvailableCount: balanceCandidates.count,
                    earliestResetAtMs: earliestReset
                )
            }
            return QuotaDecision(
                action: .confirmBalance,
                recommendedAccountId: bestBal,
                weeklyAvailableCount: 0,
                balanceAvailableCount: balanceCandidates.count,
                earliestResetAtMs: earliestReset
            )
        }

        return QuotaDecision(
            action: .allExhausted,
            recommendedAccountId: pool.activeAccountId,
            weeklyAvailableCount: 0,
            balanceAvailableCount: 0,
            earliestResetAtMs: earliestReset
        )
    }

    public static func isWeeklyExhausted(_ st: PoolMemberStats, nowMs: Int64) -> Bool {
        if st.weeklyResetAtMs > 0 && nowMs >= st.weeklyResetAtMs { return false }
        if st.weeklyPercentUsed >= 100 { return true }
        let up = st.weeklyQuotaStatus.uppercased()
        if up.contains("EXHAUST") || up.contains("DEPLET") || up.contains("LIMIT") || up.contains("INSUFFICIENT") {
            return true
        }
        return st.cooldownUntilMs > nowMs && (st.cooldownReason == "weekly_exhausted" || st.cooldownReason == "auto_weekly")
    }

    public static func classifyTier(_ st: PoolMemberStats, nowMs: Int64) -> MemberTier {
        if st.cooldownUntilMs > nowMs && st.cooldownReason != "weekly_exhausted" && st.cooldownReason != "auto_weekly" {
            return .exhausted
        }
        if st.weeklyResetAtMs > 0 && nowMs >= st.weeklyResetAtMs {
            return .weeklyAvailable
        }
        if isWeeklyExhausted(st, nowMs: nowMs) {
            return st.topupBalance > 0 ? .balanceOnly : .exhausted
        }
        return st.weeklyPercentUsed >= 0 ? .weeklyAvailable : .weeklyUnknown
    }

    private func save() {
        let payload = StoreFilePayload(schemaVersion: Self.currentSchemaVersion, activePoolId: activePoolId, pools: pools)
        if let data = try? JSONEncoder().encode(payload) {
            try? data.write(to: storeFile, options: .atomic)
        }
    }
}
