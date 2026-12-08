import Foundation

/// Memory & lifecycle policy for iOS `WKWebView` pool (Jetsam-aware).
public enum ResourcePolicy {

    private static let gb: UInt64 = 1024 * 1024 * 1024

    /// Throttle interval for cookie-based login detection (seconds).
    public static let loggedProbeThrottleSeconds: TimeInterval = 2.0

    /// Background delayed eviction wait before releasing inactive WebViews (3 minutes).
    public static let backgroundEvictDelaySeconds: TimeInterval = 180.0

    /// Max retention age for temporary upload/download cache files (1 hour).
    public static let tempCacheMaxAgeSeconds: TimeInterval = 3600.0

    /// Recommended concurrent alive `WKWebView` count based on physical RAM:
    /// - `< 6 GB` (e.g. iPhone SE / 12 / 13 / 14): 2 WebViews (active + 1 warm)
    /// - `>= 6 GB` (e.g. iPhone 14 Pro / 15 / 16 / iPad): 3 WebViews (active + 2 warm)
    public static func recommendedWebViewCapacity(totalMemBytes: UInt64) -> Int {
        if totalMemBytes < 6 * gb {
            return 2
        }
        return 3
    }

    /// Deletes stale regular files older than `maxAgeSeconds` inside `directory`.
    @discardableResult
    public static func cleanupStaleFiles(
        in directory: URL,
        now: Date = Date(),
        maxAgeSeconds: TimeInterval = tempCacheMaxAgeSeconds
    ) -> Int {
        guard maxAgeSeconds >= 0 else { return 0 }
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        var deleted = 0
        for fileURL in items {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  values.isRegularFile == true,
                  let modDate = values.contentModificationDate else {
                continue
            }
            if now.timeIntervalSince(modDate) >= maxAgeSeconds {
                if (try? fm.removeItem(at: fileURL)) != nil {
                    deleted += 1
                }
            }
        }
        return deleted
    }
}
