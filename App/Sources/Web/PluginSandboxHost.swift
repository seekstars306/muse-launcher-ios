import UIKit
import WebKit
import AVFoundation
import Speech
import SwiftUI
import MuseCore

/// Serves local plugin files via custom scheme `muse-plugin://<pluginId>/<relativePath>`
/// with strict path containment inside the installed plugin directory.
final class PluginURLSchemeHandler: NSObject, WKURLSchemeHandler {

    private let pluginId: String
    private let pluginRoot: URL

    init(pluginId: String, pluginRoot: URL) {
        self.pluginId = pluginId
        self.pluginRoot = pluginRoot.standardizedFileURL
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url,
              url.scheme == PluginManager.sandboxScheme,
              url.host == pluginId else {
            urlSchemeTask.didFailWithError(NSError(domain: "PluginSandbox", code: 403))
            return
        }

        var relPath = url.path
        if relPath.hasPrefix("/") { relPath.removeFirst() }
        if relPath.isEmpty { relPath = "index.html" }

        guard MiniZip.isSafeRelativePath(relPath) else {
            urlSchemeTask.didFailWithError(NSError(domain: "PluginSandbox", code: 403))
            return
        }

        let fileURL = pluginRoot.appendingPathComponent(relPath).standardizedFileURL
        let rootPrefix = pluginRoot.path.hasSuffix("/") ? pluginRoot.path : pluginRoot.path + "/"
        guard fileURL.path.hasPrefix(rootPrefix),
              let data = try? Data(contentsOf: fileURL) else {
            let notFound = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil)!
            urlSchemeTask.didReceive(notFound)
            urlSchemeTask.didFinish()
            return
        }

        let mime = Self.mimeType(for: fileURL.pathExtension.lowercased())
        let response = URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: "utf-8")
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    private static func mimeType(for ext: String) -> String {
        switch ext {
        case "html", "htm": return "text/html"
        case "js", "mjs": return "application/javascript"
        case "css": return "text/css"
        case "json": return "application/json"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "woff2": return "font/woff2"
        case "mp3": return "audio/mpeg"
        case "wav": return "audio/wav"
        default: return "application/octet-stream"
        }
    }
}

/// Hosts a single sandboxed plugin `WKWebView` with Bridge v1 (`storage`, `muse.fuel`, native `STT` & `TTS`).
@MainActor
final class PluginSandboxController: NSObject, ObservableObject {

    let plugin: PluginManager.InstalledPlugin
    let storage: PluginStorage
    let webView: WKWebView

    private let tts = AVSpeechSynthesizer()
    private var speechRecognizer: SFSpeechRecognizer?
    private var audioEngine: AVAudioEngine?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let onFuelTurn: ((String, String, Bool, String, @escaping (String) -> Void, @escaping (Result<String, Error>) -> Void) -> Void)?
    private let onCancelTurn: (() -> Void)?
    private let onPeekAccountChat: ((Int64) -> Void)?
    private let onWarmUpAccounts: (([Int64], @escaping (Bool, Int) -> Void) -> Void)?
    private let onSendTextChannelTurn: ((String, Int64, String, Bool, String, @escaping (String) -> Void, @escaping (Result<String, Error>) -> Void) -> Void)?
    private let onCancelTextChannelRequest: ((String) -> Void)?
    private let onCancelTextChannelAccount: ((Int64) -> Void)?
    private let onReleaseTextChannel: (() -> Void)?
    private var isTornDown = false

    init(
        plugin: PluginManager.InstalledPlugin,
        manager: PluginManager,
        accountName: String,
        accountLoggedIn: Bool,
        textChannelSupported: Bool = false,
        textChannelAccountsJson: String = "[]",
        onFuelTurn: ((String, String, Bool, String, @escaping (String) -> Void, @escaping (Result<String, Error>) -> Void) -> Void)?,
        onCancelTurn: (() -> Void)? = nil,
        onPeekAccountChat: ((Int64) -> Void)? = nil,
        onWarmUpAccounts: (([Int64], @escaping (Bool, Int) -> Void) -> Void)? = nil,
        onSendTextChannelTurn: ((String, Int64, String, Bool, String, @escaping (String) -> Void, @escaping (Result<String, Error>) -> Void) -> Void)? = nil,
        onCancelTextChannelRequest: ((String) -> Void)? = nil,
        onCancelTextChannelAccount: ((Int64) -> Void)? = nil,
        onReleaseTextChannel: (() -> Void)? = nil
    ) {
        self.plugin = plugin
        self.storage = manager.openStorage(for: plugin.manifest.id)
        self.onFuelTurn = onFuelTurn
        self.onCancelTurn = onCancelTurn
        self.onPeekAccountChat = onPeekAccountChat
        self.onWarmUpAccounts = onWarmUpAccounts
        self.onSendTextChannelTurn = onSendTextChannelTurn
        self.onCancelTextChannelRequest = onCancelTextChannelRequest
        self.onCancelTextChannelAccount = onCancelTextChannelAccount
        self.onReleaseTextChannel = onReleaseTextChannel

        let config = WKWebViewConfiguration()
        // Ephemeral data store ensures complete isolation from muse.ai cookies/accounts
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.setURLSchemeHandler(
            PluginURLSchemeHandler(pluginId: plugin.manifest.id, pluginRoot: plugin.installDir),
            forURLScheme: PluginManager.sandboxScheme
        )

        let sttAvail = SFSpeechRecognizer()?.isAvailable ?? false
        let shim = PluginManager.buildIosHostShimScript(
            manifest: plugin.manifest,
            initialStorage: storage.snapshotDictionary(),
            fuelMode: accountLoggedIn ? "live" : "demo",
            accountName: accountName,
            accountLoggedIn: accountLoggedIn,
            sttAvailable: sttAvail,
            ttsAvailable: true,
            textChannelSupported: textChannelSupported,
            textChannelAccountsJson: textChannelAccountsJson
        )
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: shim, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController = ucc

        let wv = WKWebView(frame: .zero, configuration: config)
        #if DEBUG
        wv.isInspectable = true
        #endif
        wv.isOpaque = false
        wv.backgroundColor = .black
        self.webView = wv

        super.init()
        ucc.add(WeakPluginBridge(delegate: self), name: "musePlugin")
        wv.load(URLRequest(url: manager.sandboxEntryURL(for: plugin.manifest)))
    }

    func teardown() {
        guard !isTornDown else { return }
        isTornDown = true
        stopSTT()
        tts.stopSpeaking(at: .immediate)
        onReleaseTextChannel?()
        webView.stopLoading()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "musePlugin")
    }

    private func dispatchToPlugin(_ payload: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        webView.evaluateJavaScript("window.__musePluginDispatch && window.__musePluginDispatch(\(json));", completionHandler: nil)
    }

    private func startSTT() {
        stopSTT()
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            guard status == .authorized else {
                Task { @MainActor in
                    self?.dispatchToPlugin(["type": "sttError", "error": "Speech permission denied"])
                }
                return
            }
            Task { @MainActor [weak self] in
                self?.beginRecognitionSession()
            }
        }
    }

    private func beginRecognitionSession() {
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            dispatchToPlugin(["type": "sttError", "error": "Speech recognizer unavailable"])
            return
        }
        self.speechRecognizer = recognizer
        let engine = AVAudioEngine()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true

        try? AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)

        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }

        engine.prepare()
        do {
            try engine.start()
            self.audioEngine = engine
        } catch {
            dispatchToPlugin(["type": "sttError", "error": error.localizedDescription])
            return
        }

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let result {
                    let text = result.bestTranscription.formattedString
                    if result.isFinal {
                        self.dispatchToPlugin(["type": "sttResult", "text": text])
                        self.stopSTT()
                    } else {
                        self.dispatchToPlugin(["type": "sttPartial", "text": text])
                    }
                } else if let error {
                    self.dispatchToPlugin(["type": "sttError", "error": error.localizedDescription])
                    self.stopSTT()
                }
            }
        }
    }

    private func stopSTT() {
        recognitionTask?.cancel()
        recognitionTask = nil
        if let engine = audioEngine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            audioEngine = nil
        }
    }
}

extension PluginSandboxController: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "musePlugin",
              let body = message.body as? [String: Any],
              let action = body["action"] as? String else { return }
        let payload = (body["payload"] as? [String: Any]) ?? [:]

        switch action {
        case "storage.set":
            if let key = payload["key"] as? String {
                storage.set(key, value: payload["value"] as? String)
            }
        case "storage.remove":
            if let key = payload["key"] as? String {
                storage.remove(key)
            }
        case "storage.clear":
            storage.clear()
        case "tts.speak":
            let text = (payload["text"] as? String) ?? ""
            if !text.isEmpty {
                let utt = AVSpeechUtterance(string: text)
                if let rate = payload["rate"] as? Double {
                    utt.rate = Float(min(max(rate, 0.1), 1.0))
                }
                tts.speak(utt)
            }
        case "tts.stop":
            tts.stopSpeaking(at: .immediate)
        case "stt.start":
            startSTT()
        case "stt.stop":
            stopSTT()
        case "fuel.sendTurn":
            guard plugin.manifest.hasPermission("muse.fuel") else { return }
            let reqId = (payload["reqId"] as? String) ?? ""
            let prompt = (payload["prompt"] as? String) ?? ""
            let newChat = (payload["newChat"] as? Bool) ?? false
            let stopMarker = (payload["stopMarker"] as? String) ?? ""
            guard let onFuelTurn else {
                dispatchToPlugin(["type": "fuelDone", "reqId": reqId, "error": "No fuel account available"])
                return
            }
            onFuelTurn(
                reqId,
                prompt,
                newChat,
                stopMarker,
                { [weak self] chunk in
                    self?.dispatchToPlugin(["type": "fuelChunk", "reqId": reqId, "text": chunk])
                },
                { [weak self] result in
                    switch result {
                    case .success(let fullText):
                        self?.dispatchToPlugin(["type": "fuelDone", "reqId": reqId, "text": fullText])
                    case .failure(let err):
                        let ns = err as NSError
                        var ev: [String: Any] = ["type": "fuelDone", "reqId": reqId, "error": ns.localizedDescription]
                        if let code = ns.userInfo["code"] as? String { ev["code"] = code }
                        self?.dispatchToPlugin(ev)
                    }
                }
            )
        case "fuel.cancel":
            onCancelTurn?()
        case "fuel.peek":
            onPeekAccountChat?(-1)
        case "tc.warmUp":
            guard plugin.manifest.hasPermission("muse.fuel.multi") else { return }
            let reqId = (payload["reqId"] as? String) ?? ""
            let ids = (payload["accountIds"] as? [NSNumber])?.map { $0.int64Value } ?? []
            guard let onWarmUpAccounts else {
                dispatchToPlugin(["type": "tcWarmUpDone", "reqId": reqId, "ok": false, "count": 0])
                return
            }
            onWarmUpAccounts(ids) { [weak self] ok, count in
                self?.dispatchToPlugin(["type": "tcWarmUpDone", "reqId": reqId, "ok": ok, "count": count])
            }
        case "tc.send":
            guard plugin.manifest.hasPermission("muse.fuel.multi") else { return }
            let reqId = (payload["reqId"] as? String) ?? ""
            let accId = (payload["accountId"] as? NSNumber)?.int64Value ?? 0
            let prompt = (payload["prompt"] as? String) ?? ""
            let newChat = (payload["newChat"] as? Bool) ?? false
            let stopMarker = (payload["stopMarker"] as? String) ?? ""
            guard let onSendTextChannelTurn, accId > 0 else {
                dispatchToPlugin(["type": "fuelDone", "reqId": reqId, "error": "Multi-account text channel unavailable"])
                return
            }
            onSendTextChannelTurn(
                reqId,
                accId,
                prompt,
                newChat,
                stopMarker,
                { [weak self] chunk in
                    self?.dispatchToPlugin(["type": "fuelChunk", "reqId": reqId, "text": chunk])
                },
                { [weak self] result in
                    switch result {
                    case .success(let fullText):
                        self?.dispatchToPlugin(["type": "fuelDone", "reqId": reqId, "text": fullText])
                    case .failure(let err):
                        let ns = err as NSError
                        var ev: [String: Any] = ["type": "fuelDone", "reqId": reqId, "error": ns.localizedDescription]
                        if let code = ns.userInfo["code"] as? String { ev["code"] = code }
                        self?.dispatchToPlugin(ev)
                    }
                }
            )
        case "tc.cancel":
            guard plugin.manifest.hasPermission("muse.fuel.multi") else { return }
            if let reqId = payload["reqId"] as? String, !reqId.isEmpty {
                onCancelTextChannelRequest?(reqId)
            }
        case "tc.cancelAccount":
            guard plugin.manifest.hasPermission("muse.fuel.multi") else { return }
            if let accId = (payload["accountId"] as? NSNumber)?.int64Value, accId > 0 {
                onCancelTextChannelAccount?(accId)
            }
        case "tc.release":
            guard plugin.manifest.hasPermission("muse.fuel.multi") else { return }
            onReleaseTextChannel?()
        case "tc.peek":
            guard plugin.manifest.hasPermission("muse.fuel.multi") else { return }
            if let accId = (payload["accountId"] as? NSNumber)?.int64Value, accId > 0 {
                onPeekAccountChat?(accId)
            }
        default:
            break
        }
    }
}

private final class WeakPluginBridge: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?
    init(delegate: WKScriptMessageHandler) { self.delegate = delegate }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

struct PluginRuntimeSheet: View {
    @StateObject private var controller: PluginSandboxController
    let title: String
    let onClose: () -> Void

    init(controller: PluginSandboxController, title: String, onClose: @escaping () -> Void) {
        _controller = StateObject(wrappedValue: controller)
        self.title = title
        self.onClose = onClose
    }

    var body: some View {
        NavigationStack {
            AccountWebViewContainer(webView: controller.webView)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            controller.teardown()
                            onClose()
                        } label: {
                            Image(systemName: "xmark")
                        }
                    }
                }
        }
        .onDisappear {
            controller.teardown()
        }
    }
}
