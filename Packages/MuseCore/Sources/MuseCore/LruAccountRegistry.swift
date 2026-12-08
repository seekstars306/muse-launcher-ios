import Foundation

/// Generic LRU registry for heavy per-account resources (e.g., `WKWebView` instances).
/// Mirrors Android `LruAccountRegistry<T>`.
public final class LruAccountRegistry<Value> {

    public let maxAlive: Int
    private var entries: [Int64: Value] = [:]
    /// Ordered from least-recently-used (index 0) to most-recently-used (last).
    private var order: [Int64] = []

    public init(maxAlive: Int) {
        self.maxAlive = max(1, maxAlive)
    }

    public var count: Int { entries.count }

    public func contains(_ id: Int64) -> Bool {
        entries[id] != nil
    }

    public func get(_ id: Int64) -> Value? {
        guard let value = entries[id] else { return nil }
        promote(id)
        return value
    }

    public func peek(_ id: Int64) -> Value? {
        entries[id]
    }

    public func put(_ id: Int64, value: Value) {
        entries[id] = value
        promote(id)
    }

    @discardableResult
    public func remove(_ id: Int64) -> Value? {
        order.removeAll { $0 == id }
        return entries.removeValue(forKey: id)
    }

    public func snapshot() -> [Int64: Value] {
        entries
    }

    /// Inserts or refreshes `id` as most-recently-used and evicts eldest entries exceeding `maxAlive`.
    /// Never evicts `id` itself. Returns evicted `(id, value)` pairs.
    public func touchAndEvict(_ id: Int64, value: Value) -> [(Int64, Value)] {
        entries[id] = value
        promote(id)

        var evicted: [(Int64, Value)] = []
        while entries.count > maxAlive, let eldest = order.first, eldest != id {
            order.removeFirst()
            if let removed = entries.removeValue(forKey: eldest) {
                evicted.append((eldest, removed))
            }
        }
        return evicted
    }

    /// Removes all entries except `keepId` and returns them.
    public func evictAll(except keepId: Int64?) -> [(Int64, Value)] {
        var evicted: [(Int64, Value)] = []
        let keysToRemove = order.filter { $0 != keepId }
        for k in keysToRemove {
            if let val = remove(k) {
                evicted.append((k, val))
            }
        }
        return evicted
    }

    private func promote(_ id: Int64) {
        order.removeAll { $0 == id }
        order.append(id)
    }
}
