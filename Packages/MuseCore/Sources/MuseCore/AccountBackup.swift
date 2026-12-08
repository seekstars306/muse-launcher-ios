import Foundation

/// Account metadata backup export / import (100% compatible with Android `AccountBackup`).
public enum AccountBackup {

    public struct ImportSummary: Equatable, Sendable {
        public let total: Int
        public let update: Int
        public let add: Int

        public init(total: Int, update: Int, add: Int) {
            self.total = total
            self.update = update
            self.add = add
        }
    }

    /// Exports account metadata as JSON.
    /// - Parameter includeCredentials: `false` (default) strips `user:pass@` from proxy URLs.
    public static func exportJson(_ accounts: [Account], includeCredentials: Bool = false) -> String? {
        let copies = accounts.map { src in
            Account(
                id: src.id,
                name: src.name,
                avatar: src.avatar,
                hasImage: false,
                shortcutToken: nil,
                proxy: includeCredentials ? src.proxy : stripProxyCredentials(src.proxy),
                tags: src.tags,
                logged: false
            )
        }
        return AccountJsonCodec.toJson(copies)
    }

    /// Strips `user:pass@` or `user@` from a proxy URL, keeping scheme + host + port.
    public static func stripProxyCredentials(_ proxy: String) -> String {
        guard let atIdx = proxy.firstIndex(of: "@") else { return proxy }
        let afterAt = proxy[proxy.index(after: atIdx)...]
        if let schemeRange = proxy.range(of: "://"), schemeRange.upperBound <= atIdx {
            return String(proxy[..<schemeRange.upperBound]) + String(afterAt)
        }
        return String(afterAt)
    }

    public static func parseImport(_ raw: String?) -> [Account]? {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return AccountJsonCodec.fromJsonOrNull(raw)
    }

    public static func summarize(existing: [Account], imported: [Account]) -> ImportSummary {
        let existingIds = Set(existing.filter { $0.id > 0 }.map(\.id))
        var seen = Set<Int64>()
        var update = 0
        var add = 0

        for src in imported {
            if src.id > 0 {
                if seen.contains(src.id) { continue }
                seen.insert(src.id)
                if existingIds.contains(src.id) {
                    update += 1
                } else {
                    add += 1
                }
            } else {
                add += 1
            }
        }
        return ImportSummary(total: update + add, update: update, add: add)
    }
}
