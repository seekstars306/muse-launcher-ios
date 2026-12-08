import Foundation

/// Abstract key-value persistence so `AccountsStore` can be tested with an in-memory store
/// and backed by `UserDefaults` + Keychain in the iOS app.
public protocol KeyValueStoring: AnyObject {
    func string(forKey key: String) -> String?
    func set(_ value: String?, forKey key: String)
    func int64(forKey key: String) -> Int64
    func set(_ value: Int64, forKey key: String)
}

/// Abstract secret storage for proxy URLs containing credentials (`user:pass@`).
/// In production iOS app, backed by iOS Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).
public protocol SecretStoring: AnyObject {
    func readSecret(forKey key: String) -> String?
    func writeSecret(_ value: String, forKey key: String)
    func deleteSecret(forKey key: String)
}

public final class InMemoryKeyValueStore: KeyValueStoring {
    private var strings: [String: String] = [:]
    private var ints: [String: Int64] = [:]

    public init() {}
    public func string(forKey key: String) -> String? { strings[key] }
    public func set(_ value: String?, forKey key: String) { strings[key] = value }
    public func int64(forKey key: String) -> Int64 { ints[key] ?? 0 }
    public func set(_ value: Int64, forKey key: String) { ints[key] = value }
}

public final class InMemorySecretStore: SecretStoring {
    private var secrets: [String: String] = [:]

    public init() {}
    public func readSecret(forKey key: String) -> String? { secrets[key] }
    public func writeSecret(_ value: String, forKey key: String) { secrets[key] = value }
    public func deleteSecret(forKey key: String) { secrets.removeValue(forKey: key) }
}

/// Manages the ordered list of isolated Muse accounts, persistence, backup recovery,
/// proxy credential offloading to Keychain, drag-reorder, and idempotent JSON import.
public final class AccountsStore {

    private static let keyAccounts = "muse_accounts_json"
    private static let keyAccountsBackup = "muse_accounts_json_bak"
    private static let keyNextId = "muse_next_account_id"
    private static let keyActiveId = "muse_active_account_id"
    private static let proxySecretPrefix = "proxy_acct_"
    private static let keychainPlaceholder = "__KEYCHAIN__"

    private let kv: KeyValueStoring
    private let secrets: SecretStoring

    public private(set) var accounts: [Account] = []

    public init(kv: KeyValueStoring, secrets: SecretStoring) {
        self.kv = kv
        self.secrets = secrets
        reload()
    }

    public var activeAccountId: Int64 {
        get {
            let stored = kv.int64(forKey: Self.keyActiveId)
            if accounts.contains(where: { $0.id == stored }) {
                return stored
            }
            return accounts.first?.id ?? 0
        }
        set {
            kv.set(newValue, forKey: Self.keyActiveId)
        }
    }

    public func reload() {
        let primary = AccountJsonCodec.fromJsonOrNull(kv.string(forKey: Self.keyAccounts))
        let loaded = primary ?? AccountJsonCodec.fromJsonOrNull(kv.string(forKey: Self.keyAccountsBackup)) ?? []
        accounts = loaded.map { acct in
            var copy = acct
            if copy.proxy == Self.keychainPlaceholder {
                copy.proxy = secrets.readSecret(forKey: Self.proxySecretKey(acct.id)) ?? ""
            }
            return copy
        }
        let maxId = accounts.map(\.id).max() ?? 0
        if kv.int64(forKey: Self.keyNextId) <= maxId {
            kv.set(maxId + 1, forKey: Self.keyNextId)
        }
    }

    @discardableResult
    public func addAccount(name: String? = nil) -> Account {
        var nextId = kv.int64(forKey: Self.keyNextId)
        if nextId <= 0 { nextId = (accounts.map(\.id).max() ?? 0) + 1 }
        kv.set(nextId + 1, forKey: Self.keyNextId)

        let displayName = (name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? name!.trimmingCharacters(in: .whitespacesAndNewlines)
            : "Account \(nextId)"

        let account = Account(
            id: nextId,
            name: displayName,
            avatar: String(displayName.prefix(1)),
            shortcutToken: UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased()
        )
        accounts.append(account)
        persist()
        return account
    }

    public func updateAccount(_ updated: Account) {
        guard let idx = accounts.firstIndex(where: { $0.id == updated.id }) else { return }
        accounts[idx] = updated
        persist()
    }

    public func setLogged(_ logged: Bool, for accountId: Int64) {
        guard let idx = accounts.firstIndex(where: { $0.id == accountId }) else { return }
        accounts[idx].logged = logged
    }

    @discardableResult
    public func deleteAccount(id: Int64) -> Account? {
        guard let idx = accounts.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = accounts.remove(at: idx)
        secrets.deleteSecret(forKey: Self.proxySecretKey(id))
        if activeAccountId == id {
            activeAccountId = accounts.first?.id ?? 0
        }
        persist()
        return removed
    }

    public func moveAccount(fromOffsets: IndexSet, toOffset: Int) {
        var copy = accounts
        let moving = fromOffsets.sorted().map { copy[$0] }
        for index in fromOffsets.sorted(by: >) {
            copy.remove(at: index)
        }
        let adjustedTarget = min(
            max(0, toOffset - fromOffsets.filter { $0 < toOffset }.count),
            copy.count
        )
        copy.insert(contentsOf: moving, at: adjustedTarget)
        accounts = copy
        persist()
    }

    public func moveAccount(id: Int64, toPosition position: Int) {
        guard let currentIndex = accounts.firstIndex(where: { $0.id == id }) else { return }
        let target = min(max(0, position), accounts.count - 1)
        guard currentIndex != target else { return }
        let item = accounts.remove(at: currentIndex)
        accounts.insert(item, at: target)
        persist()
    }

    /// Idempotent import by ID (updates existing matching IDs in-place, appends new accounts).
    @discardableResult
    public func importAccounts(_ imported: [Account]) -> AccountBackup.ImportSummary {
        let summary = AccountBackup.summarize(existing: accounts, imported: imported)
        var seenIds = Set<Int64>()

        for src in imported {
            if src.id > 0 {
                if seenIds.contains(src.id) { continue }
                seenIds.insert(src.id)
                if let idx = accounts.firstIndex(where: { $0.id == src.id }) {
                    var existing = accounts[idx]
                    existing.name = src.name
                    existing.avatar = src.avatar
                    existing.proxy = src.proxy
                    existing.tags = src.tags
                    accounts[idx] = existing
                    continue
                }
                var added = src
                added.hasImage = false
                added.shortcutToken = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased()
                added.logged = false
                accounts.append(added)
            } else {
                var added = addAccount(name: src.name)
                added.avatar = src.avatar
                added.proxy = src.proxy
                added.tags = src.tags
                updateAccount(added)
            }
        }

        let maxId = accounts.map(\.id).max() ?? 0
        if kv.int64(forKey: Self.keyNextId) <= maxId {
            kv.set(maxId + 1, forKey: Self.keyNextId)
        }
        persist()
        return summary
    }

    private func persist() {
        let sanitizedForDisk: [Account] = accounts.map { acct in
            var copy = acct
            if copy.proxy.contains("@") {
                secrets.writeSecret(copy.proxy, forKey: Self.proxySecretKey(acct.id))
                copy.proxy = Self.keychainPlaceholder
            } else {
                secrets.deleteSecret(forKey: Self.proxySecretKey(acct.id))
            }
            return copy
        }
        guard let json = AccountJsonCodec.toJson(sanitizedForDisk) else { return }
        if let prev = kv.string(forKey: Self.keyAccounts), !prev.isEmpty {
            kv.set(prev, forKey: Self.keyAccountsBackup)
        }
        kv.set(json, forKey: Self.keyAccounts)
    }

    private static func proxySecretKey(_ id: Int64) -> String {
        "\(proxySecretPrefix)\(id)"
    }
}
