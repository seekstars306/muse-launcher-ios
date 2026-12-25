import Foundation
import CryptoKit

/// Cross-platform plugin manifest (`manifest.json`), identical to Android & `muse-launcher-plugins`.
public struct PluginManifest: Codable, Equatable, Sendable {
    public static let supportedBridgeVersion = 1
    public static let knownPermissions: Set<String> = ["muse.fuel", "muse.fuel.multi", "storage", "tts", "stt"]

    public let id: String
    public let name: String
    public let nameEn: String
    public let version: String
    public let bridgeVersion: Int
    public let platform: String
    public let entry: String
    public let thumbnail: String
    public let description: String
    public let descriptionEn: String
    public let author: String
    public let permissions: [String]

    public init(
        id: String,
        name: String,
        nameEn: String,
        version: String,
        bridgeVersion: Int = 1,
        platform: String = "multi",
        entry: String = "index.html",
        thumbnail: String = "",
        description: String = "",
        descriptionEn: String = "",
        author: String = "",
        permissions: [String] = []
    ) {
        self.id = id
        self.name = name
        self.nameEn = nameEn
        self.version = version
        self.bridgeVersion = bridgeVersion
        self.platform = Self.normalizePlatform(platform)
        self.entry = entry
        self.thumbnail = thumbnail
        self.description = description
        self.descriptionEn = descriptionEn
        self.author = author
        self.permissions = permissions
    }

    public static func normalizePlatform(_ raw: String?) -> String {
        let p = (raw ?? "multi").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if p == "mobile" || p == "desktop" || p == "multi" {
            return p
        }
        return "multi"
    }

    public static func isSafeThumbnailPath(_ path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard MiniZip.isSafeRelativePath(trimmed) else { return false }
        let lower = trimmed.lowercased()
        return lower.hasSuffix(".png") || lower.hasSuffix(".jpg")
            || lower.hasSuffix(".jpeg") || lower.hasSuffix(".webp")
    }

    public static func formatPlatformLabel(_ platform: String, zh: Bool) -> String {
        switch normalizePlatform(platform) {
        case "mobile": return zh ? "仅手机" : "Mobile Only"
        case "desktop": return zh ? "仅 PC" : "PC Only"
        default: return zh ? "PC / 手机" : "PC · Mobile"
        }
    }

    public var isMobileCompatible: Bool {
        platform != "desktop"
    }

    public func displayPlatformLabel(zh: Bool) -> String {
        Self.formatPlatformLabel(platform, zh: zh)
    }

    public static func isValidId(_ id: String) -> Bool {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 && trimmed.count <= 32 else { return false }
        let regex = try? NSRegularExpression(pattern: "^[a-z0-9][a-z0-9-]{1,31}$")
        let range = NSRange(location: 0, length: trimmed.utf16.count)
        return regex?.firstMatch(in: trimmed, range: range) != nil
    }

    public static func parse(_ rawJson: String) throws -> PluginManifest {
        guard let data = rawJson.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "PluginManifest", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid manifest.json"])
        }
        let id = ((obj["id"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidId(id) else {
            throw NSError(domain: "PluginManifest", code: 2, userInfo: [NSLocalizedDescriptionKey: "Invalid plugin id: \(id)"])
        }
        let name = ((obj["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw NSError(domain: "PluginManifest", code: 3, userInfo: [NSLocalizedDescriptionKey: "Missing plugin name"])
        }
        let nameEnRaw = ((obj["nameEn"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let version = ((obj["version"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !version.isEmpty && version.count <= 32 else {
            throw NSError(domain: "PluginManifest", code: 4, userInfo: [NSLocalizedDescriptionKey: "Invalid plugin version"])
        }
        let bridgeVersion = (obj["bridgeVersion"] as? Int) ?? 1
        guard bridgeVersion >= 1 && bridgeVersion <= supportedBridgeVersion else {
            throw NSError(domain: "PluginManifest", code: 5, userInfo: [NSLocalizedDescriptionKey: "Unsupported bridgeVersion"])
        }
        let entry = ((obj["entry"] as? String) ?? "index.html").trimmingCharacters(in: .whitespacesAndNewlines)
        guard MiniZip.isSafeRelativePath(entry) && entry.lowercased().hasSuffix(".html") else {
            throw NSError(domain: "PluginManifest", code: 6, userInfo: [NSLocalizedDescriptionKey: "Invalid entry: \(entry)"])
        }
        let platform = normalizePlatform(obj["platform"] as? String)
        let rawThumb = ((obj["thumbnail"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let thumbnail = isSafeThumbnailPath(rawThumb) ? rawThumb : ""
        let desc = ((obj["description"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let descEnRaw = ((obj["descriptionEn"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let author = ((obj["author"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var perms: [String] = []
        if let rawPerms = obj["permissions"] as? [String] {
            for p in rawPerms {
                let lower = p.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if knownPermissions.contains(lower) && !perms.contains(lower) {
                    perms.append(lower)
                }
            }
        }
        return PluginManifest(
            id: id,
            name: name,
            nameEn: nameEnRaw.isEmpty ? name : nameEnRaw,
            version: version,
            bridgeVersion: bridgeVersion,
            platform: platform,
            entry: entry,
            thumbnail: thumbnail,
            description: desc,
            descriptionEn: descEnRaw.isEmpty ? desc : descEnRaw,
            author: author,
            permissions: perms
        )
    }

    public func hasPermission(_ perm: String) -> Bool {
        permissions.contains(perm.lowercased())
    }
}

/// Isolated per-plugin key-value storage (`plugin_data/<id>/kv.json`, max 512 KB).
public final class PluginStorage {
    public static let maxStoreBytes = 512 * 1024
    public static let maxKeyLength = 128

    private let storeFile: URL
    private var map: [String: String] = [:]

    public init(pluginDataDir: URL) {
        self.storeFile = pluginDataDir.appendingPathComponent("kv.json")
        load()
    }

    public func get(_ key: String) -> String? {
        map[key]
    }

    public func snapshotDictionary() -> [String: String] {
        map
    }

    @discardableResult
    public func set(_ key: String, value: String?) -> Bool {
        guard !key.isEmpty && key.count <= Self.maxKeyLength else { return false }
        guard let value else { return remove(key) }
        var next = map
        next[key] = value
        guard let data = try? JSONSerialization.data(withJSONObject: next, options: [.sortedKeys]),
              data.count <= Self.maxStoreBytes else {
            return false
        }
        try? FileManager.default.createDirectory(at: storeFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try data.write(to: storeFile, options: .atomic)
            map = next
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    public func remove(_ key: String) -> Bool {
        guard map.removeValue(forKey: key) != nil else { return true }
        guard let data = try? JSONSerialization.data(withJSONObject: map, options: [.sortedKeys]) else { return false }
        try? data.write(to: storeFile, options: .atomic)
        return true
    }

    public func clear() {
        map.removeAll()
        try? FileManager.default.removeItem(at: storeFile)
    }

    private func load() {
        guard let data = try? Data(contentsOf: storeFile),
              data.count <= Self.maxStoreBytes + 4096,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
            map = [:]
            return
        }
        map = obj
    }
}

/// Manages installed plugins and online catalog (`muse-launcher-plugins/main/index.json`).
public final class PluginManager {

    public static let defaultCatalogURL = URL(string: "https://raw.githubusercontent.com/seekstars306/muse-launcher-plugins/main/index.json")!
    public static let sandboxScheme = "muse-plugin"

    public struct CatalogEntry: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let nameEn: String
        public let version: String
        public let bridgeVersion: Int
        public let platform: String
        public let author: String
        public let description: String
        public let descriptionEn: String
        public let downloadUrl: String
        public let thumbnailUrl: String
        public let sha256: String
        public let sizeBytes: Int64

        public func displayName(zh: Bool) -> String { zh ? name : (nameEn.isEmpty ? name : nameEn) }
        public func displayDescription(zh: Bool) -> String { zh ? description : (descriptionEn.isEmpty ? description : descriptionEn) }
        public func displayPlatformLabel(zh: Bool) -> String { PluginManifest.formatPlatformLabel(platform, zh: zh) }
        public var isMobileCompatible: Bool { platform != "desktop" }

        public var formattedSize: String {
            guard sizeBytes > 0 else { return "" }
            if sizeBytes >= 1024 * 1024 {
                return String(format: "%.1f MB", Double(sizeBytes) / 1048576.0)
            }
            if sizeBytes >= 1024 {
                return String(format: "%.0f KB", Double(sizeBytes) / 1024.0)
            }
            return "\(sizeBytes) B"
        }
    }

    public struct InstalledPlugin: Identifiable, Equatable, Sendable {
        public var id: String { manifest.id }
        public let manifest: PluginManifest
        public let installDir: URL
        public let installedAt: Date
    }

    public let pluginsRoot: URL
    public let pluginDataRoot: URL

    public init(baseDir: URL) {
        self.pluginsRoot = baseDir.appendingPathComponent("plugins", isDirectory: true)
        self.pluginDataRoot = baseDir.appendingPathComponent("plugin_data", isDirectory: true)
    }

    public func sandboxEntryURL(for manifest: PluginManifest) -> URL {
        URL(string: "\(Self.sandboxScheme)://\(manifest.id)/\(manifest.entry)")!
    }

    public func installedThumbnailURL(for plugin: InstalledPlugin) -> URL? {
        let rel = plugin.manifest.thumbnail
        guard !rel.isEmpty, PluginManifest.isSafeThumbnailPath(rel) else { return nil }
        let fileURL = plugin.installDir.appendingPathComponent(rel)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        return fileURL
    }

    public func openStorage(for pluginId: String) -> PluginStorage {
        PluginStorage(pluginDataDir: pluginDataRoot.appendingPathComponent(pluginId, isDirectory: true))
    }

    public func listInstalled() -> [InstalledPlugin] {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: pluginsRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return []
        }
        var results: [InstalledPlugin] = []
        for dir in dirs {
            let manifestURL = dir.appendingPathComponent("manifest.json")
            guard let raw = try? String(contentsOf: manifestURL, encoding: .utf8),
                  let manifest = try? PluginManifest.parse(raw),
                  manifest.id == dir.lastPathComponent else {
                continue
            }
            let attrs = try? fm.attributesOfItem(atPath: manifestURL.path)
            let mod = (attrs?[.modificationDate] as? Date) ?? Date()
            results.append(InstalledPlugin(manifest: manifest, installDir: dir, installedAt: mod))
        }
        return results.sorted { $0.manifest.id < $1.manifest.id }
    }

    @discardableResult
    public func installFromZipData(_ zipData: Data, expectedSha256: String? = nil) throws -> InstalledPlugin {
        if let expected = expectedSha256?.trimmingCharacters(in: .whitespacesAndNewlines), !expected.isEmpty {
            let actual = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
            guard actual.caseInsensitiveCompare(expected) == .orderedSame else {
                throw NSError(domain: "PluginManager", code: 10, userInfo: [NSLocalizedDescriptionKey: "Plugin SHA-256 mismatch"])
            }
        }

        let fm = FileManager.default
        let staging = pluginsRoot.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        try MiniZip.extract(zipData: zipData, to: staging)

        let payloadRoot = locatePayloadRoot(in: staging)
        let manifestURL = payloadRoot.appendingPathComponent("manifest.json")
        let rawManifest = try String(contentsOf: manifestURL, encoding: .utf8)
        let manifest = try PluginManifest.parse(rawManifest)

        let entryURL = payloadRoot.appendingPathComponent(manifest.entry)
        guard fm.fileExists(atPath: entryURL.path) else {
            throw NSError(domain: "PluginManager", code: 11, userInfo: [NSLocalizedDescriptionKey: "Missing entry file \(manifest.entry)"])
        }

        try fm.createDirectory(at: pluginsRoot, withIntermediateDirectories: true)
        let targetDir = pluginsRoot.appendingPathComponent(manifest.id, isDirectory: true)
        if fm.fileExists(atPath: targetDir.path) {
            try fm.removeItem(at: targetDir)
        }
        try fm.moveItem(at: payloadRoot, to: targetDir)
        return InstalledPlugin(manifest: manifest, installDir: targetDir, installedAt: Date())
    }

    public func uninstall(pluginId: String, deleteSaveData: Bool) {
        let fm = FileManager.default
        try? fm.removeItem(at: pluginsRoot.appendingPathComponent(pluginId, isDirectory: true))
        if deleteSaveData {
            try? fm.removeItem(at: pluginDataRoot.appendingPathComponent(pluginId, isDirectory: true))
        }
    }

    public static func parseCatalogJson(_ raw: String) -> [CatalogEntry] {
        guard let data = raw.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = root["plugins"] as? [[String: Any]] else {
            return []
        }
        var out: [CatalogEntry] = []
        for o in arr {
            let id = ((o["id"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let name = ((o["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let version = ((o["version"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let url = ((o["downloadUrl"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let bridge = (o["bridgeVersion"] as? Int) ?? 1
            guard PluginManifest.isValidId(id), !name.isEmpty, !version.isEmpty, url.hasPrefix("https://"),
                  bridge >= 1 && bridge <= PluginManifest.supportedBridgeVersion else { continue }
            let nameEn = ((o["nameEn"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let platform = PluginManifest.normalizePlatform(o["platform"] as? String)
            let author = ((o["author"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let desc = ((o["description"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let descEn = ((o["descriptionEn"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawThumbUrl = ((o["thumbnailUrl"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let thumbUrl = rawThumbUrl.hasPrefix("https://") ? rawThumbUrl : ""
            let sha = ((o["sha256"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let size = (o["sizeBytes"] as? NSNumber)?.int64Value ?? 0
            out.append(CatalogEntry(
                id: id,
                name: name,
                nameEn: nameEn.isEmpty ? name : nameEn,
                version: version,
                bridgeVersion: bridge,
                platform: platform,
                author: author,
                description: desc,
                descriptionEn: descEn.isEmpty ? desc : descEn,
                downloadUrl: url,
                thumbnailUrl: thumbUrl,
                sha256: sha,
                sizeBytes: max(0, size)
            ))
        }
        return out
    }

    /// Generates the iOS Bridge v1 `window.MusePluginHost` shim injected at `.atDocumentStart`.
    /// Pre-populates storage cache, context snapshot, and STT/TTS flags so synchronous plugin APIs
    /// (`storage.get`, `getContext`, `stt.isAvailable`) work identically to Android without modifying plugins.
    public static func buildIosHostShimScript(
        manifest: PluginManifest,
        initialStorage: [String: String],
        fuelMode: String,
        accountName: String,
        accountLoggedIn: Bool,
        sttAvailable: Bool,
        ttsAvailable: Bool,
        textChannelSupported: Bool = false,
        textChannelAccountsJson: String = "[]"
    ) -> String {
        let storageJson = (try? String(data: JSONSerialization.data(withJSONObject: initialStorage), encoding: .utf8)) ?? "{}"
        let ctxDict: [String: Any] = [
            "fuelMode": fuelMode,
            "accountName": accountName,
            "accountLoggedIn": accountLoggedIn,
            "platform": "mobile"
        ]
        let ctxJson = (try? String(data: JSONSerialization.data(withJSONObject: ctxDict), encoding: .utf8)) ?? "{}"
        let allowFuel = manifest.hasPermission("muse.fuel")
        let allowMulti = manifest.hasPermission("muse.fuel.multi") && textChannelSupported
        let allowStorage = manifest.hasPermission("storage")
        let allowStt = manifest.hasPermission("stt")
        let allowTts = manifest.hasPermission("tts")

        return """
        (function(){
          'use strict';
          var _storage = \(storageJson);
          var _ctx = \(ctxJson);
          var _tcAccounts = \(textChannelAccountsJson);
          var _listeners = {};
          var _pendingTurns = {};
          var _pendingWarm = {};
          var _sttCallbacks = null;
          var _reqSeq = 1;

          function post(action, payload) {
            try {
              window.webkit.messageHandlers.musePlugin.postMessage({ action: action, payload: payload || {} });
            } catch (e) {}
          }

          window.__musePluginDispatch = function(ev) {
            if (!ev || !ev.type) return;
            if (ev.type === 'contextChanged' && ev.context) {
              _ctx = ev.context;
              (_listeners['contextChanged'] || []).forEach(function(fn){ try{ fn(_ctx); }catch(e){} });
            } else if (ev.type === 'textChannelAccountsChanged' && Array.isArray(ev.accounts)) {
              _tcAccounts = ev.accounts;
            } else if (ev.type === 'tcWarmUpDone' && _pendingWarm[ev.reqId]) {
              var w = _pendingWarm[ev.reqId];
              delete _pendingWarm[ev.reqId];
              w.resolve({ ok: !!ev.ok, count: Number(ev.count) || 0 });
            } else if (ev.type === 'fuelChunk' && _pendingTurns[ev.reqId]) {
              var h = _pendingTurns[ev.reqId];
              if (h.onChunk) try { h.onChunk(ev.text || ''); } catch (e) {}
            } else if (ev.type === 'fuelDone' && _pendingTurns[ev.reqId]) {
              var h2 = _pendingTurns[ev.reqId];
              delete _pendingTurns[ev.reqId];
              if (ev.error) {
                var err = new Error(ev.error);
                if (ev.code) err.code = ev.code;
                h2.reject(err);
              } else {
                h2.resolve({ text: ev.text || '' });
              }
            } else if (ev.type === 'sttPartial' && _sttCallbacks && _sttCallbacks.onPartial) {
              try { _sttCallbacks.onPartial(ev.text || ''); } catch (e) {}
            } else if (ev.type === 'sttResult' && _sttCallbacks && _sttCallbacks.onResult) {
              try { _sttCallbacks.onResult(ev.text || ''); } catch (e) {}
            } else if (ev.type === 'sttError' && _sttCallbacks && _sttCallbacks.onError) {
              try { _sttCallbacks.onError(ev.error || 'STT error'); } catch (e) {}
            }
          };

          var host = {
            bridgeVersion: 1,
            getContext: function() { return Object.assign({}, _ctx); },
            on: function(eventName, fn) {
              if (!eventName || typeof fn !== 'function') return;
              if (!_listeners[eventName]) _listeners[eventName] = [];
              _listeners[eventName].push(fn);
            },
            off: function(eventName, fn) {
              var list = _listeners[eventName]; if (!list) return;
              _listeners[eventName] = list.filter(function(x){ return x !== fn; });
            },
            peekMuseChat: function() { post('fuel.peek', {}); }
          };

          if (\(allowStorage ? "true" : "false")) {
            host.storage = {
              get: function(k) { return Object.prototype.hasOwnProperty.call(_storage, k) ? _storage[k] : null; },
              set: function(k, v) { _storage[k] = String(v); post('storage.set', { key: String(k), value: String(v) }); return true; },
              remove: function(k) { delete _storage[k]; post('storage.remove', { key: String(k) }); return true; },
              clear: function() { _storage = {}; post('storage.clear', {}); return true; },
              keys: function() { return Object.keys(_storage); }
            };
          }

          if (\(allowMulti ? "true" : "false")) {
            host.textChannel = {
              isSupported: function() { return true; },
              listAccounts: function() { return Array.isArray(_tcAccounts) ? _tcAccounts.slice() : []; },
              warmUp: function(accountIds) {
                var list = Array.isArray(accountIds) ? accountIds.map(Number).filter(function(x){ return x > 0; }) : [];
                var wId = 'warm_' + (_reqSeq++) + '_' + Date.now();
                return new Promise(function(resolve) {
                  _pendingWarm[wId] = { resolve: resolve };
                  post('tc.warmUp', { reqId: wId, accountIds: list });
                });
              },
              send: function(accountId, prompt, opts) {
                opts = opts || {};
                var accId = Number(accountId);
                if (!(accId > 0)) return Promise.reject(new Error('Invalid accountId'));
                var reqId = 'tc_' + accId + '_' + (_reqSeq++) + '_' + Date.now();
                var prom = new Promise(function(resolve, reject) {
                  _pendingTurns[reqId] = { resolve: resolve, reject: reject, onChunk: opts.onChunk || null, accountId: accId };
                  post('tc.send', {
                    reqId: reqId,
                    accountId: accId,
                    prompt: String(prompt || ''),
                    newChat: !!opts.newChat,
                    stopMarker: String(opts.stopMarker || '')
                  });
                });
                prom.requestId = reqId;
                return prom;
              },
              cancel: function(requestId) {
                if (requestId) post('tc.cancel', { reqId: String(requestId) });
                var p = requestId ? _pendingTurns[requestId] : null;
                if (p) {
                  delete _pendingTurns[requestId];
                  var err = new Error('Cancelled'); err.code = 'CANCELLED'; p.reject(err);
                }
              },
              cancelAccount: function(accountId) {
                var accId = Number(accountId);
                if (accId > 0) post('tc.cancelAccount', { accountId: accId });
                Object.keys(_pendingTurns).forEach(function(k) {
                  var p = _pendingTurns[k];
                  if (p && p.accountId === accId) {
                    delete _pendingTurns[k];
                    var err = new Error('Cancelled'); err.code = 'CANCELLED'; p.reject(err);
                  }
                });
              },
              release: function() { post('tc.release', {}); },
              peek: function(accountId) {
                var accId = Number(accountId);
                if (accId > 0) post('tc.peek', { accountId: accId });
              }
            };
          }

          if (\(allowFuel ? "true" : "false")) {
            host.sendTurn = function(prompt, opts) {
              opts = opts || {};
              if (opts.accountId && Number(opts.accountId) > 0 && host.textChannel && host.textChannel.isSupported()) {
                return host.textChannel.send(Number(opts.accountId), prompt, opts);
              }
              var reqId = 'req_' + (_reqSeq++) + '_' + Date.now();
              var prom = new Promise(function(resolve, reject) {
                _pendingTurns[reqId] = { resolve: resolve, reject: reject, onChunk: opts.onChunk || null, accountId: -1 };
                post('fuel.sendTurn', {
                  reqId: reqId,
                  prompt: String(prompt || ''),
                  newChat: !!opts.newChat,
                  stopMarker: String(opts.stopMarker || '')
                });
              });
              prom.requestId = reqId;
              return prom;
            };
            host.cancelTurn = function() {
              post('fuel.cancel', {});
              Object.keys(_pendingTurns).forEach(function(k) {
                var p = _pendingTurns[k]; delete _pendingTurns[k];
                var err = new Error('Cancelled'); err.code = 'CANCELLED'; p.reject(err);
              });
            };
          }

          if (\(allowStt ? "true" : "false")) {
            host.stt = {
              isAvailable: function() { return \(sttAvailable ? "true" : "false"); },
              start: function(callbacks) { _sttCallbacks = callbacks || null; post('stt.start', {}); return true; },
              stop: function() { post('stt.stop', {}); }
            };
          }

          if (\(allowTts ? "true" : "false")) {
            host.tts = {
              isAvailable: function() { return \(ttsAvailable ? "true" : "false"); },
              speak: function(text, opts) { post('tts.speak', { text: String(text || ''), rate: (opts && opts.rate) || 0.5 }); },
              stop: function() { post('tts.stop', {}); }
            };
          }

          window.MusePluginHost = host;
          try { window.dispatchEvent(new CustomEvent('muse-plugin-host-ready', { detail: _ctx })); } catch (e) {}
        })();
        """
    }

    private func locatePayloadRoot(in dir: URL) -> URL {
        let fm = FileManager.default
        if fm.fileExists(atPath: dir.appendingPathComponent("manifest.json").path) {
            return dir
        }
        if let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]),
           children.count == 1,
           (try? children[0].resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
           fm.fileExists(atPath: children[0].appendingPathComponent("manifest.json").path) {
            return children[0]
        }
        return dir
    }
}
