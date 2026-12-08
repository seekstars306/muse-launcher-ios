import Foundation
#if canImport(Network)
import Network
#endif

public enum ProxyScheme: String, Equatable, Sendable {
    case http
    case https
    case socks5
}

public struct ParsedProxy: Equatable, Sendable {
    public let scheme: ProxyScheme
    public let host: String
    public let port: UInt16
    public let username: String?
    public let password: String?

    public init(
        scheme: ProxyScheme,
        host: String,
        port: UInt16,
        username: String? = nil,
        password: String? = nil
    ) {
        self.scheme = scheme
        self.host = host
        self.port = port
        self.username = username
        self.password = password
    }

    public var sanitizedDescription: String {
        "\(scheme.rawValue)://\(host):\(port)"
    }
}

public enum ProxyParser {

    /// Normalizes a proxy string by prepending `http://` if no scheme is present.
    public static func normalize(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://")
            || lower.hasPrefix("socks5://") || lower.hasPrefix("socks5h://") {
            return trimmed
        }
        return "http://" + trimmed
    }

    /// Removes credentials (`user:pass@`) for safe logging.
    public static func sanitizeForLog(_ raw: String?) -> String {
        guard let raw else { return "(direct)" }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "(direct)" }
        return AccountBackup.stripProxyCredentials(trimmed)
    }

    /// Parses a proxy string into scheme, host, port, and optional credentials.
    public static func parse(_ raw: String) -> ParsedProxy? {
        let normalized = normalize(raw)
        guard !normalized.isEmpty,
              let components = URLComponents(string: normalized),
              let rawScheme = components.scheme?.lowercased(),
              let host = components.host, !host.isEmpty else {
            return nil
        }

        let scheme: ProxyScheme
        switch rawScheme {
        case "http":
            scheme = .http
        case "https":
            scheme = .https
        case "socks5", "socks5h":
            scheme = .socks5
        default:
            return nil
        }

        let defaultPort: Int
        switch scheme {
        case .http: defaultPort = 8080
        case .https: defaultPort = 443
        case .socks5: defaultPort = 1080
        }

        let portInt = components.port ?? defaultPort
        guard portInt > 0 && portInt <= 65535 else { return nil }

        let user = components.user
        let pass = components.password

        return ParsedProxy(
            scheme: scheme,
            host: host,
            port: UInt16(portInt),
            username: (user?.isEmpty == false) ? user : nil,
            password: pass
        )
    }

    #if canImport(Network)
    @available(iOS 17.0, macOS 14.0, *)
    public static func makeNetworkProxyConfiguration(from raw: String) -> ProxyConfiguration? {
        guard let parsed = parse(raw) else { return nil }
        guard let nwPort = NWEndpoint.Port(rawValue: parsed.port) else { return nil }
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(parsed.host), port: nwPort)

        var config: ProxyConfiguration
        switch parsed.scheme {
        case .http:
            config = ProxyConfiguration(httpCONNECTProxy: endpoint)
        case .https:
            config = ProxyConfiguration(httpCONNECTProxy: endpoint, tlsOptions: NWProtocolTLS.Options())
        case .socks5:
            config = ProxyConfiguration(socksv5Proxy: endpoint)
        }

        if let user = parsed.username {
            config.applyCredential(username: user, password: parsed.password ?? "")
        }
        return config
    }
    #endif
}

public struct ProxyProbeResult: Equatable, Sendable {
    public let success: Bool
    public let latencyMs: Int
    public let protocolName: String
    public let exitIp: String?
    public let country: String?
    public let errorMessage: String?

    public init(
        success: Bool,
        latencyMs: Int,
        protocolName: String,
        exitIp: String? = nil,
        country: String? = nil,
        errorMessage: String? = nil
    ) {
        self.success = success
        self.latencyMs = latencyMs
        self.protocolName = protocolName
        self.exitIp = exitIp
        self.country = country
        self.errorMessage = errorMessage
    }
}

public enum ProxyProbe {

    /// Common local proxy ports used on iOS / macOS (Clash, Surge, Shadowrocket, Stash, Mihomo).
    public static let commonLocalPorts: [UInt16] = [7890, 7897, 6152, 6153, 1082, 1080, 8080]

    #if canImport(Network)
    /// Tests proxy connectivity and resolves exit IP / country via `URLSessionConfiguration.proxyConfigurations` (iOS 17+).
    @available(iOS 17.0, macOS 14.0, *)
    public static func testProxy(_ rawProxy: String, timeoutSeconds: TimeInterval = 10) async -> ProxyProbeResult {
        let trimmed = rawProxy.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = ProxyParser.parse(trimmed),
              let proxyConfig = ProxyParser.makeNetworkProxyConfiguration(from: trimmed) else {
            return ProxyProbeResult(
                success: false,
                latencyMs: 0,
                protocolName: "unknown",
                errorMessage: "Invalid proxy format"
            )
        }

        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.proxyConfigurations = [proxyConfig]
        sessionConfig.timeoutIntervalForRequest = timeoutSeconds
        sessionConfig.timeoutIntervalForResource = timeoutSeconds

        let session = URLSession(configuration: sessionConfig)
        defer { session.invalidateAndCancel() }

        let start = Date()
        guard let traceURL = URL(string: "https://cloudflare.com/cdn-cgi/trace") else {
            return ProxyProbeResult(success: false, latencyMs: 0, protocolName: parsed.scheme.rawValue, errorMessage: "Invalid probe URL")
        }

        do {
            var req = URLRequest(url: traceURL)
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            let (data, response) = try await session.data(for: req)
            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            guard let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                return ProxyProbeResult(
                    success: false,
                    latencyMs: elapsed,
                    protocolName: parsed.scheme.rawValue.uppercased(),
                    errorMessage: "HTTP \(code)"
                )
            }
            let text = String(data: data, encoding: .utf8) ?? ""
            let (ip, loc) = parseCloudflareTrace(text)
            return ProxyProbeResult(
                success: true,
                latencyMs: elapsed,
                protocolName: parsed.scheme.rawValue.uppercased(),
                exitIp: ip,
                country: loc
            )
        } catch {
            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            return ProxyProbeResult(
                success: false,
                latencyMs: elapsed,
                protocolName: parsed.scheme.rawValue.uppercased(),
                errorMessage: error.localizedDescription
            )
        }
    }

    /// Scans common local loopback proxy ports and returns the first responding proxy URL.
    @available(iOS 17.0, macOS 14.0, *)
    public static func detectLocalProxy() async -> String? {
        for port in commonLocalPorts {
            let httpCandidate = "http://127.0.0.1:\(port)"
            let res = await testProxy(httpCandidate, timeoutSeconds: 1.5)
            if res.success {
                return httpCandidate
            }
            let socksCandidate = "socks5://127.0.0.1:\(port)"
            let sRes = await testProxy(socksCandidate, timeoutSeconds: 1.5)
            if sRes.success {
                return socksCandidate
            }
        }
        return nil
    }
    #endif

    public static func parseCloudflareTrace(_ body: String) -> (ip: String?, country: String?) {
        var ip: String?
        var loc: String?
        for line in body.split(separator: "\n") {
            if line.hasPrefix("ip=") {
                ip = String(line.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if line.hasPrefix("loc=") {
                loc = String(line.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return (ip, loc)
    }
}
