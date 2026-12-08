import Foundation

/// Local cross-account shared workspace store (zero login, zero server).
/// Compatible with Android/Windows `manifest.json` v1 and `.musespace.zip` archives.
/// Enforces immutable account binding set at workspace creation.
public final class SharedSpaceStore {

    public static let currentSchemaVersion = 1

    public struct ArtifactItem: Codable, Identifiable, Equatable, Sendable {
        public let id: String
        public let fileName: String
        public let storedName: String
        public let mimeType: String
        public let kind: String
        public let sizeBytes: Int64
        public let sourceAccountId: Int64
        public let sourceAccountName: String
        public let summary: String
        public let createdAtMs: Int64

        public init(
            id: String,
            fileName: String,
            storedName: String,
            mimeType: String,
            kind: String,
            sizeBytes: Int64,
            sourceAccountId: Int64,
            sourceAccountName: String,
            summary: String = "",
            createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
        ) {
            self.id = id
            self.fileName = fileName
            self.storedName = storedName
            self.mimeType = mimeType
            self.kind = kind
            self.sizeBytes = sizeBytes
            self.sourceAccountId = sourceAccountId
            self.sourceAccountName = sourceAccountName
            self.summary = summary
            self.createdAtMs = createdAtMs
        }
    }

    public struct WorkspaceManifest: Codable, Identifiable, Equatable, Sendable {
        public var id: String { workspaceId }
        public let schemaVersion: Int
        public let workspaceId: String
        public var workspaceName: String
        public let boundAccountIds: [Int64]
        public let boundAccountNames: [String]
        public let createdAtMs: Int64
        public var updatedAtMs: Int64
        public var items: [ArtifactItem]
    }

    private let rootDir: URL

    public init(rootDirectory: URL) {
        self.rootDir = rootDirectory
        try? FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
    }

    public func listWorkspaces() -> [WorkspaceManifest] {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: rootDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return []
        }
        var list: [WorkspaceManifest] = []
        for dir in dirs {
            let mfURL = dir.appendingPathComponent("manifest.json")
            if let data = try? Data(contentsOf: mfURL),
               let mf = try? JSONDecoder().decode(WorkspaceManifest.self, from: data) {
                list.append(mf)
            }
        }
        return list.sorted { $0.updatedAtMs > $1.updatedAtMs }
    }

    @discardableResult
    public func createWorkspace(name: String, boundAccountIds: [Int64], boundAccountNames: [String], nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) throws -> WorkspaceManifest {
        guard !boundAccountIds.isEmpty else {
            throw NSError(domain: "SharedSpaceStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Select at least 1 bound account"])
        }
        let id = "ws_\(nowMs)_\(Int.random(in: 1000...9999))"
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let manifest = WorkspaceManifest(
            schemaVersion: Self.currentSchemaVersion,
            workspaceId: id,
            workspaceName: cleanName.isEmpty ? "Shared Workspace" : cleanName,
            boundAccountIds: boundAccountIds,
            boundAccountNames: boundAccountNames,
            createdAtMs: nowMs,
            updatedAtMs: nowMs,
            items: []
        )
        let wsDir = workspaceDir(id)
        try FileManager.default.createDirectory(at: wsDir.appendingPathComponent("files", isDirectory: true), withIntermediateDirectories: true)
        try saveManifest(manifest)
        return manifest
    }

    @discardableResult
    public func addFile(
        workspaceId: String,
        fileName: String,
        data: Data,
        mimeType: String = "application/octet-stream",
        sourceAccountId: Int64,
        sourceAccountName: String,
        summary: String = ""
    ) throws -> ArtifactItem {
        guard var manifest = loadManifest(workspaceId: workspaceId) else {
            throw NSError(domain: "SharedSpaceStore", code: 2, userInfo: [NSLocalizedDescriptionKey: "Workspace not found"])
        }
        guard manifest.boundAccountIds.contains(sourceAccountId) else {
            throw NSError(domain: "SharedSpaceStore", code: 3, userInfo: [NSLocalizedDescriptionKey: "Account not bound to this workspace"])
        }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let itemId = "art_\(nowMs)_\(Int.random(in: 1000...9999))"
        let safeFile = fileName.replacingOccurrences(of: "/", with: "_")
        let storedName = "\(itemId)_\(safeFile)"
        let filesDir = workspaceDir(workspaceId).appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: filesDir, withIntermediateDirectories: true)
        try data.write(to: filesDir.appendingPathComponent(storedName), options: .atomic)

        let ext = (safeFile as NSString).pathExtension.lowercased()
        let kind: String
        if ["png", "jpg", "jpeg", "webp", "gif"].contains(ext) { kind = "image" }
        else if ["mp4", "mov"].contains(ext) { kind = "video" }
        else if ["md", "txt", "json", "csv"].contains(ext) { kind = "text" }
        else { kind = "file" }

        let item = ArtifactItem(
            id: itemId,
            fileName: safeFile,
            storedName: storedName,
            mimeType: mimeType,
            kind: kind,
            sizeBytes: Int64(data.count),
            sourceAccountId: sourceAccountId,
            sourceAccountName: sourceAccountName,
            summary: summary,
            createdAtMs: nowMs
        )
        manifest.items.insert(item, at: 0)
        manifest.updatedAtMs = nowMs
        try saveManifest(manifest)
        return item
    }

    public func deleteWorkspace(workspaceId: String) {
        try? FileManager.default.removeItem(at: workspaceDir(workspaceId))
    }

    public func exportArchive(workspaceId: String) throws -> Data {
        guard let manifest = loadManifest(workspaceId: workspaceId) else {
            throw NSError(domain: "SharedSpaceStore", code: 4, userInfo: [NSLocalizedDescriptionKey: "Workspace not found"])
        }
        var entries: [MiniZip.Entry] = []
        let mfData = try JSONEncoder().encode(manifest)
        entries.append(MiniZip.Entry(path: "manifest.json", data: mfData))
        let filesDir = workspaceDir(workspaceId).appendingPathComponent("files", isDirectory: true)
        for item in manifest.items {
            let fileURL = filesDir.appendingPathComponent(item.storedName)
            if let fileData = try? Data(contentsOf: fileURL) {
                entries.append(MiniZip.Entry(path: "files/\(item.storedName)", data: fileData))
            }
        }
        return MiniZip.createStoredZip(entries: entries)
    }

    private func workspaceDir(_ id: String) -> URL {
        rootDir.appendingPathComponent(id, isDirectory: true)
    }

    private func loadManifest(workspaceId: String) -> WorkspaceManifest? {
        let url = workspaceDir(workspaceId).appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WorkspaceManifest.self, from: data)
    }

    private func saveManifest(_ manifest: WorkspaceManifest) throws {
        let url = workspaceDir(manifest.workspaceId).appendingPathComponent("manifest.json")
        let data = try JSONEncoder().encode(manifest)
        try data.write(to: url, options: .atomic)
    }
}
