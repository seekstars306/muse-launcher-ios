import Foundation
#if canImport(Network)
import Network
#endif

public struct AppReleaseInfo: Equatable, Sendable {
    public let tagName: String
    public let version: String
    public let title: String
    public let releaseNotes: String
    public let htmlUrl: URL
    public let ipaDownloadUrl: URL?

    public init(
        tagName: String,
        version: String,
        title: String,
        releaseNotes: String,
        htmlUrl: URL,
        ipaDownloadUrl: URL?
    ) {
        self.tagName = tagName
        self.version = version
        self.title = title
        self.releaseNotes = releaseNotes
        self.htmlUrl = htmlUrl
        self.ipaDownloadUrl = ipaDownloadUrl
    }
}

public enum AppUpdateHelper {

    public static let defaultRepoOwner = "seekstars306"
    public static let defaultRepoName = "muse-launcher-ios"

    public static var latestReleaseApiURL: URL {
        URL(string: "https://api.github.com/repos/\(defaultRepoOwner)/\(defaultRepoName)/releases/latest")!
    }

    /// Strips leading `v`/`V` and compares semantic versions (e.g., `1.2.0` > `1.1.9`).
    public static func isNewerVersion(_ candidate: String, than current: String) -> Bool {
        let a = parseVersionParts(candidate)
        let b = parseVersionParts(current)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let va = i < a.count ? a[i] : 0
            let vb = i < b.count ? b[i] : 0
            if va != vb { return va > vb }
        }
        return false
    }

    public static func parseVersionParts(_ raw: String) -> [Int] {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        if let dash = s.firstIndex(of: "-") {
            s = String(s[..<dash])
        }
        return s.split(separator: ".").map { Int($0) ?? 0 }
    }

    public static func parseReleaseJson(_ data: Data) -> AppReleaseInfo? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = obj["tag_name"] as? String, !tag.isEmpty,
              let htmlStr = obj["html_url"] as? String,
              let htmlUrl = URL(string: htmlStr) else {
            return nil
        }
        let version = tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag
        let title = (obj["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = (obj["body"] as? String) ?? ""

        var ipaUrl: URL?
        if let assets = obj["assets"] as? [[String: Any]] {
            for asset in assets {
                if let name = asset["name"] as? String,
                   name.lowercased().hasSuffix(".ipa"),
                   let dl = asset["browser_download_url"] as? String,
                   let url = URL(string: dl) {
                    ipaUrl = url
                    break
                }
            }
        }

        return AppReleaseInfo(
            tagName: tag,
            version: version,
            title: (title?.isEmpty == false ? title! : tag),
            releaseNotes: body,
            htmlUrl: htmlUrl,
            ipaDownloadUrl: ipaUrl
        )
    }

    #if canImport(Network)
    @available(iOS 17.0, macOS 14.0, *)
    public static func fetchLatestRelease(proxyUrl: String? = nil) async throws -> AppReleaseInfo? {
        if let proxyUrl, !proxyUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let proxyConfig = ProxyParser.makeNetworkProxyConfiguration(from: proxyUrl) {
            if let result = try? await fetchOnce(proxyConfig: proxyConfig) {
                return result
            }
        }
        return try await fetchOnce(proxyConfig: nil)
    }

    @available(iOS 17.0, macOS 14.0, *)
    private static func fetchOnce(proxyConfig: ProxyConfiguration?) async throws -> AppReleaseInfo? {
        let config = URLSessionConfiguration.ephemeral
        if let proxyConfig {
            config.proxyConfigurations = [proxyConfig]
        }
        config.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        var req = URLRequest(url: latestReleaseApiURL)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("MuseLauncher-iOS", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return nil
        }
        return parseReleaseJson(data)
    }
    #endif
}
