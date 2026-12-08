import Foundation

/// URL classification and history navigation helpers matching Android `MuseUrlHelper`.
public enum MuseUrlHelper {

    public static let startURL = URL(string: "https://muse.ai/")!
    public static let authCookieName = "hatch_sess"

    public static func isMusePage(_ urlString: String?) -> Bool {
        guard let host = extractHttpHost(urlString) else { return false }
        return isHostOrSubdomain(host, domain: "muse.ai")
    }

    public static func isExternalPage(_ urlString: String?) -> Bool {
        guard let host = extractHttpHost(urlString) else { return false }
        return !isHostOrSubdomain(host, domain: "muse.ai")
    }

    /// Origins trusted for automatic microphone/camera permission grant once app holds system permission.
    public static func isTrustedWebPermissionOrigin(_ origin: String?) -> Bool {
        guard let host = extractHttpHost(origin) else { return false }
        return isHostOrSubdomain(host, domain: "muse.ai")
            || isHostOrSubdomain(host, domain: "meta.ai")
            || isHostOrSubdomain(host, domain: "metaaiusercontent.com")
            || isHostOrSubdomain(host, domain: "ecto1usercontent.com")
    }

    /// Auth / OAuth hosts that should stay inside the in-app WebView / popup sheet rather than jumping to Safari.
    public static func isAuthPopupHost(_ urlString: String?) -> Bool {
        guard let host = extractHttpHost(urlString) else { return false }
        return isHostOrSubdomain(host, domain: "muse.ai")
            || isHostOrSubdomain(host, domain: "meta.ai")
            || isHostOrSubdomain(host, domain: "meta.com")
            || isHostOrSubdomain(host, domain: "facebook.com")
            || isHostOrSubdomain(host, domain: "instagram.com")
            || isHostOrSubdomain(host, domain: "accounts.google.com")
            || isHostOrSubdomain(host, domain: "appleid.apple.com")
            || isHostOrSubdomain(host, domain: "auth0.com")
            || isHostOrSubdomain(host, domain: "login.microsoftonline.com")
    }

    public static func isWebViewInternalScheme(_ scheme: String?) -> Bool {
        guard let s = scheme?.lowercased(), !s.isEmpty else { return false }
        return s == "http" || s == "https" || s == "about" || s == "blob" || s == "data" || s == "javascript"
    }

    /// Walks backward from `currentIndex` to find the nearest `muse.ai` history entry.
    /// Returns a negative step offset, or `0` if none exists.
    public static func findLastMuseHistoryStep(historyUrls: [String], currentIndex: Int) -> Int {
        guard !historyUrls.isEmpty else { return 0 }
        let start = min(currentIndex - 1, historyUrls.count - 1)
        guard start >= 0 else { return 0 }
        for i in stride(from: start, through: 0, by: -1) {
            if isMusePage(historyUrls[i]) {
                return i - currentIndex
            }
        }
        return 0
    }

    public static func displayHost(_ origin: String?) -> String {
        if let host = extractHttpHost(origin) {
            return host
        }
        return origin ?? ""
    }

    static func extractHttpHost(_ urlString: String?) -> String? {
        guard let raw = urlString?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              var host = url.host?.lowercased(), !host.isEmpty else {
            return nil
        }
        while host.hasSuffix(".") {
            host.removeLast()
        }
        return host.isEmpty ? nil : host
    }

    private static func isHostOrSubdomain(_ host: String, domain: String) -> Bool {
        host == domain || host.hasSuffix("." + domain)
    }
}
