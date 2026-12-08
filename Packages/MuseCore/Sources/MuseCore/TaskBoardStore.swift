import Foundation

/// Cross-account task board aggregating running / needs-review / completed conversations.
/// Mirrors Android `TaskBoardStore`.
public final class TaskBoardStore {

    public static let maxTasks = 50
    private static let homeToChatMigrationWindowMs: Int64 = 15_000

    public enum TaskState: Int, Equatable, Sendable {
        case running = 0
        case needsReview = 1
        case completed = 2
    }

    public struct TaskBrief: Identifiable, Equatable, Sendable {
        public var id: String { key }
        public let key: String
        public let accountId: Int64
        public var chatUrl: String
        public var title: String
        public var summary: String
        public var state: TaskState
        public var startedAtMs: Int64
        public var updatedAtMs: Int64
        public var completedAtMs: Int64
        public var evicted: Bool

        public init(
            key: String,
            accountId: Int64,
            chatUrl: String,
            title: String,
            summary: String,
            state: TaskState,
            startedAtMs: Int64,
            updatedAtMs: Int64,
            completedAtMs: Int64 = 0,
            evicted: Bool = false
        ) {
            self.key = key
            self.accountId = accountId
            self.chatUrl = chatUrl
            self.title = title
            self.summary = summary
            self.state = state
            self.startedAtMs = startedAtMs
            self.updatedAtMs = updatedAtMs
            self.completedAtMs = completedAtMs
            self.evicted = evicted
        }
    }

    public struct Snapshot: Equatable, Sendable {
        public let tasks: [TaskBrief]
        public let runningCount: Int
        public let needsReviewCount: Int
        public let completedCount: Int

        public init(tasks: [TaskBrief], runningCount: Int, needsReviewCount: Int, completedCount: Int) {
            self.tasks = tasks
            self.runningCount = runningCount
            self.needsReviewCount = needsReviewCount
            self.completedCount = completedCount
        }

        public var activeCount: Int { runningCount + needsReviewCount }
        public var totalCount: Int { tasks.count }
    }

    public struct ParsedEvent: Equatable, Sendable {
        public let type: String
        public let url: String
        public let title: String
        public let summary: String
    }

    private var tasksByKey: [String: TaskBrief] = [:]

    public init() {}

    public static func parseEventJson(_ raw: String) -> ParsedEvent? {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["__museTask"] as? Bool) == true,
              let type = obj["type"] as? String, !type.isEmpty else {
            return nil
        }
        return ParsedEvent(
            type: type,
            url: (obj["url"] as? String) ?? "",
            title: (obj["title"] as? String) ?? "",
            summary: (obj["summary"] as? String) ?? ""
        )
    }

    @discardableResult
    public func ingestEvent(accountId: Int64, event: ParsedEvent, nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> Bool {
        let state: TaskState
        switch event.type {
        case "started", "running": state = .running
        case "needs_review", "review": state = .needsReview
        case "completed", "done": state = .completed
        default: return false
        }

        let normUrl = normalizeUrl(event.url)
        let key = "\(accountId)|\(normUrl)"

        // Migrate home "/" placeholder task to specific thread URL if opened within 15s
        let homeKey = "\(accountId)|https://muse.ai/"
        if normUrl != "https://muse.ai/",
           let homeTask = tasksByKey[homeKey],
           nowMs - homeTask.updatedAtMs <= Self.homeToChatMigrationWindowMs {
            tasksByKey.removeValue(forKey: homeKey)
            var migrated = homeTask
            migrated.chatUrl = normUrl
            if !event.title.isEmpty { migrated.title = event.title }
            if !event.summary.isEmpty { migrated.summary = event.summary }
            migrated.state = state
            migrated.updatedAtMs = nowMs
            if state == .completed { migrated.completedAtMs = nowMs }
            tasksByKey[key] = TaskBrief(
                key: key,
                accountId: accountId,
                chatUrl: migrated.chatUrl,
                title: migrated.title,
                summary: migrated.summary,
                state: migrated.state,
                startedAtMs: migrated.startedAtMs,
                updatedAtMs: migrated.updatedAtMs,
                completedAtMs: migrated.completedAtMs,
                evicted: false
            )
            trimIfNeeded()
            return true
        }

        if var existing = tasksByKey[key] {
            if !event.title.isEmpty { existing.title = event.title }
            if !event.summary.isEmpty { existing.summary = event.summary }
            existing.state = state
            existing.updatedAtMs = nowMs
            if state == .completed { existing.completedAtMs = nowMs }
            existing.evicted = false
            tasksByKey[key] = existing
        } else {
            let brief = TaskBrief(
                key: key,
                accountId: accountId,
                chatUrl: normUrl,
                title: event.title.isEmpty ? "Muse Chat" : event.title,
                summary: event.summary,
                state: state,
                startedAtMs: nowMs,
                updatedAtMs: nowMs,
                completedAtMs: state == .completed ? nowMs : 0,
                evicted: false
            )
            tasksByKey[key] = brief
        }
        trimIfNeeded()
        return true
    }

    public func removeTask(key: String) {
        tasksByKey.removeValue(forKey: key)
    }

    public func removeAccountTasks(accountId: Int64) {
        tasksByKey = tasksByKey.filter { $0.value.accountId != accountId }
    }

    public func clearAll() {
        tasksByKey.removeAll()
    }

    public func snapshot() -> Snapshot {
        let sorted = tasksByKey.values.sorted { a, b in
            if a.state.rawValue != b.state.rawValue {
                return a.state.rawValue < b.state.rawValue
            }
            return a.updatedAtMs > b.updatedAtMs
        }
        var running = 0
        var review = 0
        var completed = 0
        for t in sorted {
            switch t.state {
            case .running: running += 1
            case .needsReview: review += 1
            case .completed: completed += 1
            }
        }
        return Snapshot(tasks: sorted, runningCount: running, needsReviewCount: review, completedCount: completed)
    }

    private func trimIfNeeded() {
        guard tasksByKey.count > Self.maxTasks else { return }
        let sorted = tasksByKey.values.sorted { a, b in
            if a.state == .completed && b.state != .completed { return true }
            if a.state != .completed && b.state == .completed { return false }
            return a.updatedAtMs < b.updatedAtMs
        }
        let excess = tasksByKey.count - Self.maxTasks
        for item in sorted.prefix(excess) {
            tasksByKey.removeValue(forKey: item.key)
        }
    }

    private func normalizeUrl(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "https://muse.ai/" }
        if let hash = trimmed.firstIndex(of: "#") {
            return String(trimmed[..<hash])
        }
        return trimmed
    }
}
