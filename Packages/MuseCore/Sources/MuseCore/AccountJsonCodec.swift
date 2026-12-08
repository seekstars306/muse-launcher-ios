import Foundation

/// Android/Windows-compatible JSON codec for account lists.
/// Uses identical JSON keys (`id`, `name`, `avatar`, `hasImage`, `shortcut_token`, `proxy`, `tags`)
/// so backups exported on Android can be imported directly on iOS.
public enum AccountJsonCodec {

    public static func toJson(_ accounts: [Account]) -> String? {
        let array: [[String: Any]] = accounts.map { a in
            var dict: [String: Any] = [
                "id": a.id,
                "name": a.name,
                "avatar": a.avatar,
                "hasImage": a.hasImage,
                "proxy": a.proxy,
                "tags": a.tags
            ]
            if let token = a.shortcutToken, !token.isEmpty {
                dict["shortcut_token"] = token
            }
            return dict
        }
        guard JSONSerialization.isValidJSONObject(array),
              let data = try? JSONSerialization.data(withJSONObject: array, options: [.sortedKeys, .withoutEscapingSlashes]),
              let str = String(data: data, encoding: .utf8) else {
            return nil
        }
        return str
    }

    /// Parses an account list JSON array.
    /// Returns `nil` if the top-level JSON is not a valid array; skips individually malformed entries.
    public static func fromJsonOrNull(_ raw: String?) -> [Account]? {
        guard let raw, let data = raw.data(using: .utf8) else { return nil }
        guard let obj = try? JSONSerialization.jsonObject(with: data, options: []),
              let arr = obj as? [Any] else {
            return nil
        }

        var result: [Account] = []
        result.reserveCapacity(arr.count)

        for item in arr {
            guard let dict = item as? [String: Any] else { continue }
            guard let idNum = dict["id"] as? NSNumber else { continue }
            let id = idNum.int64Value
            guard let name = dict["name"] as? String else { continue }

            let avatar = (dict["avatar"] as? String) ?? "m"
            let hasImage = (dict["hasImage"] as? Bool) ?? false
            let tokenRaw = dict["shortcut_token"] as? String
            let shortcutToken = (tokenRaw?.isEmpty == false) ? tokenRaw : nil
            let proxy = (dict["proxy"] as? String) ?? ""

            var tags: [String] = []
            if let rawTags = dict["tags"] as? [Any] {
                for t in rawTags {
                    if let s = t as? String, !s.isEmpty {
                        tags.append(s)
                    }
                }
            }

            result.append(Account(
                id: id,
                name: name,
                avatar: avatar,
                hasImage: hasImage,
                shortcutToken: shortcutToken,
                proxy: proxy,
                tags: tags,
                logged: false
            ))
        }
        return result
    }
}
