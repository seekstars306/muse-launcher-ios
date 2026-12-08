import UIKit

/// Stores per-account square PNG avatars in `Application Support/MuseLauncher/Avatars/acct_<id>.png`.
final class AvatarStore {

    private let avatarsDir: URL
    private let cache = NSCache<NSNumber, UIImage>()

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.avatarsDir = appSupport
            .appendingPathComponent("MuseLauncher", isDirectory: true)
            .appendingPathComponent("Avatars", isDirectory: true)
        try? FileManager.default.createDirectory(at: avatarsDir, withIntermediateDirectories: true)
    }

    func fileURL(for accountId: Int64) -> URL {
        avatarsDir.appendingPathComponent("acct_\(accountId).png")
    }

    func loadImage(for accountId: Int64) -> UIImage? {
        let key = NSNumber(value: accountId)
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let url = fileURL(for: accountId)
        guard let data = try? Data(contentsOf: url), let img = UIImage(data: data) else {
            return nil
        }
        cache.setObject(img, forKey: key)
        return img
    }

    @discardableResult
    func saveImage(_ image: UIImage, for accountId: Int64) -> Bool {
        let cropped = centerCropSquare(image, targetSize: 256)
        guard let png = cropped.pngData() else { return false }
        let url = fileURL(for: accountId)
        do {
            try png.write(to: url, options: .atomic)
            cache.setObject(cropped, forKey: NSNumber(value: accountId))
            return true
        } catch {
            return false
        }
    }

    func deleteImage(for accountId: Int64) {
        cache.removeObject(forKey: NSNumber(value: accountId))
        try? FileManager.default.removeItem(at: fileURL(for: accountId))
    }

    func clearMemoryCache() {
        cache.removeAllObjects()
    }

    private func centerCropSquare(_ image: UIImage, targetSize: CGFloat) -> UIImage {
        let size = image.size
        let side = min(size.width, size.height)
        guard side > 0 else { return image }

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: targetSize, height: targetSize), format: format)
        return renderer.image { _ in
            let scale = targetSize / side
            let drawWidth = size.width * scale
            let drawHeight = size.height * scale
            let origin = CGPoint(x: (targetSize - drawWidth) / 2.0, y: (targetSize - drawHeight) / 2.0)
            image.draw(in: CGRect(origin: origin, size: CGSize(width: drawWidth, height: drawHeight)))
        }
    }
}
