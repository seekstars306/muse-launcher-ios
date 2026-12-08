import Foundation
import CryptoKit

public struct Account: Identifiable, Equatable, Sendable {
    public let id: Int64
    public var name: String
    /// 1-2 characters or Emoji, fallback when no image avatar is set.
    public var avatar: String
    /// When true, AvatarStore holds `acct_<id>.png`.
    public var hasImage: Bool
    /// Token for URL scheme / Shortcut deep-link verification.
    public var shortcutToken: String?
    /// Proxy URL (`http://`, `https://`, `socks5://`), empty = follow system network/VPN.
    public var proxy: String
    /// Tags used for drawer search filtering.
    public var tags: [String]
    /// Runtime-only login indicator derived from `hatch_sess` cookie (not persisted).
    public var logged: Bool

    public init(
        id: Int64,
        name: String,
        avatar: String = "m",
        hasImage: Bool = false,
        shortcutToken: String? = nil,
        proxy: String = "",
        tags: [String] = [],
        logged: Bool = false
    ) {
        self.id = id
        self.name = name
        self.avatar = avatar
        self.hasImage = hasImage
        self.shortcutToken = shortcutToken
        self.proxy = proxy
        self.tags = tags
        self.logged = logged
    }

    /// Deterministic UUID for `WKWebsiteDataStore(forIdentifier:)` (iOS 17+).
    /// Derived via SHA-256 over a fixed namespace so each account ID always maps
    /// to the exact same isolated WebKit storage container across launches.
    public var dataStoreIdentifier: UUID {
        Self.dataStoreIdentifier(for: id)
    }

    public static func dataStoreIdentifier(for accountId: Int64) -> UUID {
        let input = "com.seekstars.muselauncher.datastore.v1:\(accountId)"
        let digest = SHA256.hash(data: Data(input.utf8))
        var bytes = Array(digest.prefix(16))
        // Mark as RFC 4122 version 5 / variant 1 UUID
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let tuple: uuid_t = (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        )
        return UUID(uuid: tuple)
    }

    /// Returns whether this account matches a search query (by name or tags).
    public func matches(query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return true }
        if name.lowercased().contains(q) { return true }
        return tags.contains { $0.lowercased().contains(q) }
    }
}
