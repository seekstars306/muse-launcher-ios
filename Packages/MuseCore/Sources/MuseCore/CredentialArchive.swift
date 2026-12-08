import Foundation
import CryptoKit
import CommonCrypto
import Security

/// Portable encrypted account migration bundle (100% byte-for-byte compatible with Windows `.musecred` v1).
public struct CredentialBundle: Codable, Equatable, Sendable {
    public var Version: Int
    public var CreatedUtc: String
    public var Accounts: [CredentialAccount]

    public init(
        version: Int = 1,
        createdUtc: String = ISO8601DateFormatter().string(from: Date()),
        accounts: [CredentialAccount] = []
    ) {
        self.Version = version
        self.CreatedUtc = createdUtc
        self.Accounts = accounts
    }
}

public struct CredentialAccount: Codable, Equatable, Sendable {
    public var Name: String
    public var Avatar: String
    public var Proxy: String
    public var ForceProxy: Bool
    public var Tags: [String]
    public var AvatarImage: Data?
    public var AvatarExtension: String
    public var CookiesCaptured: Bool
    public var Cookies: [CredentialCookie]

    public init(
        name: String,
        avatar: String = "m",
        proxy: String = "",
        forceProxy: Bool = false,
        tags: [String] = [],
        avatarImage: Data? = nil,
        avatarExtension: String = "",
        cookiesCaptured: Bool = false,
        cookies: [CredentialCookie] = []
    ) {
        self.Name = name
        self.Avatar = avatar
        self.Proxy = proxy
        self.ForceProxy = forceProxy
        self.Tags = tags
        self.AvatarImage = avatarImage
        self.AvatarExtension = avatarExtension
        self.CookiesCaptured = cookiesCaptured
        self.Cookies = cookies
    }
}

public struct CredentialCookie: Codable, Equatable, Sendable {
    public var Name: String
    public var Value: String
    public var Domain: String
    public var Path: String
    public var IsSecure: Bool
    public var IsHttpOnly: Bool
    public var IsSession: Bool
    public var SameSite: String
    public var ExpiresUnixSeconds: Double?

    public init(
        name: String,
        value: String,
        domain: String,
        path: String = "/",
        isSecure: Bool = true,
        isHttpOnly: Bool = false,
        isSession: Bool = false,
        sameSite: String = "Lax",
        expiresUnixSeconds: Double? = nil
    ) {
        self.Name = name
        self.Value = value
        self.Domain = domain
        self.Path = path
        self.IsSecure = isSecure
        self.IsHttpOnly = isHttpOnly
        self.IsSession = isSession
        self.SameSite = sameSite
        self.ExpiresUnixSeconds = expiresUnixSeconds
    }
}

public enum CredentialArchiveError: Error, LocalizedError, Equatable {
    case passwordTooShort
    case unsupportedVersion
    case authenticationFailed
    case invalidContent

    public var errorDescription: String? {
        switch self {
        case .passwordTooShort: return "Password must be at least 8 characters"
        case .unsupportedVersion: return "Unsupported .musecred version"
        case .authenticationFailed: return "Incorrect password or corrupted .musecred file"
        case .invalidContent: return "Invalid credential bundle content"
        }
    }
}

/// Binary V1 format (identical to Windows `MuseLauncher.Core.CredentialArchive`):
/// - Header (56 bytes, authenticated as AES-GCM AAD):
///   `MUSECRED` (8) | version u32le (1) | kdf u32le (1) | iterations u32le (600000) |
///   cipher u32le (1) | payloadLen u32le | salt (16) | nonce (12)
/// - Ciphertext (`payloadLen` bytes)
/// - GCM Tag (16 bytes)
public enum CredentialArchive {

    public static let minimumPasswordLength = 8
    public static let maximumFileBytes = 64 * 1024 * 1024
    public static let maximumAccounts = 200
    private static let headerBytes = 56
    private static let tagBytes = 16
    private static let iterations: UInt32 = 600_000
    private static let magic = Data("MUSECRED".utf8)

    public static func encrypt(_ bundle: CredentialBundle, password: String) throws -> Data {
        guard password.count >= minimumPasswordLength else {
            throw CredentialArchiveError.passwordTooShort
        }
        try validate(bundle)

        let encoder = JSONEncoder()
        guard let plaintext = try? encoder.encode(bundle),
              plaintext.count > 0,
              plaintext.count <= maximumFileBytes - headerBytes - tagBytes else {
            throw CredentialArchiveError.invalidContent
        }

        let salt = randomBytes(count: 16)
        let nonceBytes = randomBytes(count: 12)

        var header = Data(capacity: headerBytes)
        header.append(magic)
        header.appendLittleEndian(UInt32(1))           // version
        header.appendLittleEndian(UInt32(1))           // KDF = PBKDF2-SHA256
        header.appendLittleEndian(iterations)          // 600,000
        header.appendLittleEndian(UInt32(1))           // Cipher = AES-256-GCM
        header.appendLittleEndian(UInt32(plaintext.count))
        header.append(salt)
        header.append(nonceBytes)

        let keyData = try deriveKey(password: password, salt: salt, iterations: iterations)
        let symmetricKey = SymmetricKey(data: keyData)
        let nonce = try AES.GCM.Nonce(data: nonceBytes)
        let sealed = try AES.GCM.seal(plaintext, using: symmetricKey, nonce: nonce, authenticating: header)

        var output = Data(capacity: headerBytes + sealed.ciphertext.count + tagBytes)
        output.append(header)
        output.append(sealed.ciphertext)
        output.append(sealed.tag)
        return output
    }

    public static func decrypt(_ data: Data, password: String) throws -> CredentialBundle {
        guard password.count >= minimumPasswordLength else {
            throw CredentialArchiveError.passwordTooShort
        }
        guard data.count > headerBytes + tagBytes, data.count <= maximumFileBytes else {
            throw CredentialArchiveError.authenticationFailed
        }

        let header = data.subdata(in: 0..<headerBytes)
        guard header.subdata(in: 0..<8) == magic else {
            throw CredentialArchiveError.authenticationFailed
        }

        let version = header.readLittleEndianUInt32(at: 8)
        if version != 1 {
            throw CredentialArchiveError.unsupportedVersion
        }
        let kdf = header.readLittleEndianUInt32(at: 12)
        let iters = header.readLittleEndianUInt32(at: 16)
        let cipher = header.readLittleEndianUInt32(at: 20)
        let payloadLen = Int(header.readLittleEndianUInt32(at: 24))

        guard kdf == 1, iters == iterations, cipher == 1,
              payloadLen > 0,
              payloadLen == data.count - headerBytes - tagBytes else {
            throw CredentialArchiveError.authenticationFailed
        }

        let salt = header.subdata(in: 28..<44)
        let nonceBytes = header.subdata(in: 44..<56)
        let ciphertext = data.subdata(in: headerBytes..<(headerBytes + payloadLen))
        let tag = data.subdata(in: (headerBytes + payloadLen)..<data.count)

        let keyData = try deriveKey(password: password, salt: salt, iterations: iters)
        let symmetricKey = SymmetricKey(data: keyData)

        let plaintext: Data
        do {
            let nonce = try AES.GCM.Nonce(data: nonceBytes)
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
            plaintext = try AES.GCM.open(box, using: symmetricKey, authenticating: header)
        } catch {
            throw CredentialArchiveError.authenticationFailed
        }

        guard let bundle = try? JSONDecoder().decode(CredentialBundle.self, from: plaintext) else {
            throw CredentialArchiveError.invalidContent
        }
        try validate(bundle)
        return bundle
    }

    public static func validate(_ bundle: CredentialBundle) throws {
        if bundle.Version != 1 {
            throw CredentialArchiveError.unsupportedVersion
        }
        if bundle.Accounts.count > maximumAccounts {
            throw CredentialArchiveError.invalidContent
        }
        for account in bundle.Accounts {
            if !account.Proxy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard ProxyParser.parse(account.Proxy) != nil else {
                    throw CredentialArchiveError.invalidContent
                }
            }
        }
    }

    private static func deriveKey(password: String, salt: Data, iterations: UInt32) throws -> Data {
        let passwordBytes = Array(password.utf8)
        let saltBytes = Array(salt)
        var derived = [UInt8](repeating: 0, count: 32)
        let status = derived.withUnsafeMutableBytes { derivedPtr in
            saltBytes.withUnsafeBytes { saltPtr in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passwordBytes,
                    passwordBytes.count,
                    saltPtr.bindMemory(to: UInt8.self).baseAddress,
                    saltBytes.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    iterations,
                    derivedPtr.bindMemory(to: UInt8.self).baseAddress,
                    32
                )
            }
        }
        guard status == kCCSuccess else {
            throw CredentialArchiveError.authenticationFailed
        }
        return Data(derived)
    }

    private static func randomBytes(count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes)
    }
}

private extension Data {
    mutating func appendLittleEndian(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    func readLittleEndianUInt32(at offset: Int) -> UInt32 {
        let b0 = UInt32(self[offset])
        let b1 = UInt32(self[offset + 1]) << 8
        let b2 = UInt32(self[offset + 2]) << 16
        let b3 = UInt32(self[offset + 3]) << 24
        return b0 | b1 | b2 | b3
    }
}
