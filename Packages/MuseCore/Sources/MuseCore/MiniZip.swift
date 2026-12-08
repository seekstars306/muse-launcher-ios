import Foundation
#if canImport(Compression)
import Compression
#endif

public enum MiniZipError: Error, LocalizedError, Equatable {
    case invalidArchive
    case unsupportedCompression(UInt16)
    case unsafeEntryPath(String)
    case tooManyFiles
    case uncompressedLimitExceeded
    case decompressionFailed

    public var errorDescription: String? {
        switch self {
        case .invalidArchive: return "Not a valid ZIP archive"
        case .unsupportedCompression(let m): return "Unsupported ZIP compression method \(m)"
        case .unsafeEntryPath(let p): return "Unsafe ZIP entry path: \(p)"
        case .tooManyFiles: return "ZIP archive exceeds maximum file count"
        case .uncompressedLimitExceeded: return "ZIP archive exceeds maximum uncompressed size"
        case .decompressionFailed: return "ZIP decompression failed"
        }
    }
}

/// Zero-dependency ZIP reader (method 0 stored + method 8 raw DEFLATE via Apple `Compression`)
/// and stored-ZIP writer with Zip Slip protection, used by `PluginManager` and `SharedSpaceStore`.
public enum MiniZip {

    public struct Entry {
        public let path: String
        public let data: Data

        public init(path: String, data: Data) {
            self.path = path
            self.data = data
        }
    }

    public static func isZipMagic(_ data: Data) -> Bool {
        guard data.count >= 4 else { return false }
        return data[0] == 0x50 && data[1] == 0x4B && (data[2] == 0x03 || data[2] == 0x05) && (data[3] == 0x04 || data[3] == 0x06)
    }

    /// Safely extracts a ZIP archive into `destinationDir` with strict Zip Slip, file-count, and size limits.
    public static func extract(
        zipData: Data,
        to destinationDir: URL,
        maxFiles: Int = 200,
        maxUncompressedBytes: Int64 = 25 * 1024 * 1024
    ) throws {
        guard isZipMagic(zipData), let eocdOffset = findEndOfCentralDirectory(in: zipData) else {
            throw MiniZipError.invalidArchive
        }

        let cdCount = Int(zipData.readUInt16LE(at: eocdOffset + 10))
        let cdOffset = Int(zipData.readUInt32LE(at: eocdOffset + 16))
        guard cdOffset >= 0, cdOffset < zipData.count else {
            throw MiniZipError.invalidArchive
        }

        let fm = FileManager.default
        try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        let canonicalDest = destinationDir.standardizedFileURL.path.hasSuffix("/")
            ? destinationDir.standardizedFileURL.path
            : destinationDir.standardizedFileURL.path + "/"

        var cursor = cdOffset
        var fileCount = 0
        var totalWritten: Int64 = 0

        for _ in 0..<cdCount {
            guard cursor + 46 <= zipData.count,
                  zipData.readUInt32LE(at: cursor) == 0x02014B50 else {
                throw MiniZipError.invalidArchive
            }
            let method = zipData.readUInt16LE(at: cursor + 10)
            let compSize = Int(zipData.readUInt32LE(at: cursor + 20))
            let uncompSize = Int(zipData.readUInt32LE(at: cursor + 24))
            let nameLen = Int(zipData.readUInt16LE(at: cursor + 28))
            let extraLen = Int(zipData.readUInt16LE(at: cursor + 30))
            let commentLen = Int(zipData.readUInt16LE(at: cursor + 32))
            let localHeaderOffset = Int(zipData.readUInt32LE(at: cursor + 42))

            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLen
            guard nameEnd <= zipData.count,
                  let rawName = String(data: zipData.subdata(in: nameStart..<nameEnd), encoding: .utf8) else {
                throw MiniZipError.invalidArchive
            }
            cursor = nameEnd + extraLen + commentLen

            if rawName.isEmpty || rawName.hasPrefix("__MACOSX/") || rawName.hasSuffix("/.DS_Store") || rawName == ".DS_Store" {
                continue
            }

            let isDir = rawName.hasSuffix("/")
            let normalized = isDir ? String(rawName.dropLast()) : rawName
            if !normalized.isEmpty && !isSafeRelativePath(normalized) {
                throw MiniZipError.unsafeEntryPath(rawName)
            }

            let outURL = destinationDir.appendingPathComponent(rawName)
            let canonicalOut = outURL.standardizedFileURL.path
            guard canonicalOut.hasPrefix(canonicalDest) else {
                throw MiniZipError.unsafeEntryPath(rawName)
            }

            if isDir {
                try fm.createDirectory(at: outURL, withIntermediateDirectories: true)
                continue
            }

            fileCount += 1
            if fileCount > maxFiles {
                throw MiniZipError.tooManyFiles
            }

            guard localHeaderOffset + 30 <= zipData.count,
                  zipData.readUInt32LE(at: localHeaderOffset) == 0x04034B50 else {
                throw MiniZipError.invalidArchive
            }
            let localNameLen = Int(zipData.readUInt16LE(at: localHeaderOffset + 26))
            let localExtraLen = Int(zipData.readUInt16LE(at: localHeaderOffset + 28))
            let dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let dataEnd = dataStart + compSize
            guard dataEnd <= zipData.count else {
                throw MiniZipError.invalidArchive
            }
            let compSlice = zipData.subdata(in: dataStart..<dataEnd)

            let outputData: Data
            if method == 0 {
                outputData = compSlice
            } else if method == 8 {
                outputData = try inflateRawDeflate(compSlice, expectedSize: uncompSize, limit: Int(maxUncompressedBytes - totalWritten))
            } else {
                throw MiniZipError.unsupportedCompression(method)
            }

            totalWritten += Int64(outputData.count)
            if totalWritten > maxUncompressedBytes {
                throw MiniZipError.uncompressedLimitExceeded
            }

            try fm.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try outputData.write(to: outURL, options: .atomic)
        }
    }

    /// Creates a deterministic stored ZIP archive (method 0, standard CRC-32) for portable `.musespace.zip` export.
    public static func createStoredZip(entries: [Entry]) -> Data {
        var output = Data()
        var centralDir = Data()

        for entry in entries {
            let nameData = Data(entry.path.utf8)
            let payload = entry.data
            let crc = crc32(payload)
            let localOffset = UInt32(output.count)

            // Local file header
            output.appendUInt32LE(0x04034B50)
            output.appendUInt16LE(20)
            output.appendUInt16LE(0x0800) // UTF-8 flag
            output.appendUInt16LE(0)      // Stored
            output.appendUInt16LE(0)
            output.appendUInt16LE(0)
            output.appendUInt32LE(crc)
            output.appendUInt32LE(UInt32(payload.count))
            output.appendUInt32LE(UInt32(payload.count))
            output.appendUInt16LE(UInt16(nameData.count))
            output.appendUInt16LE(0)
            output.append(nameData)
            output.append(payload)

            // Central directory header
            centralDir.appendUInt32LE(0x02014B50)
            centralDir.appendUInt16LE(20)
            centralDir.appendUInt16LE(20)
            centralDir.appendUInt16LE(0x0800)
            centralDir.appendUInt16LE(0)
            centralDir.appendUInt16LE(0)
            centralDir.appendUInt16LE(0)
            centralDir.appendUInt32LE(crc)
            centralDir.appendUInt32LE(UInt32(payload.count))
            centralDir.appendUInt32LE(UInt32(payload.count))
            centralDir.appendUInt16LE(UInt16(nameData.count))
            centralDir.appendUInt16LE(0)
            centralDir.appendUInt16LE(0)
            centralDir.appendUInt16LE(0)
            centralDir.appendUInt16LE(0)
            centralDir.appendUInt32LE(0)
            centralDir.appendUInt32LE(localOffset)
            centralDir.append(nameData)
        }

        let cdOffset = UInt32(output.count)
        let cdSize = UInt32(centralDir.count)
        output.append(centralDir)

        // End of central directory
        output.appendUInt32LE(0x06054B50)
        output.appendUInt16LE(0)
        output.appendUInt16LE(0)
        output.appendUInt16LE(UInt16(entries.count))
        output.appendUInt16LE(UInt16(entries.count))
        output.appendUInt32LE(cdSize)
        output.appendUInt32LE(cdOffset)
        output.appendUInt16LE(0)

        return output
    }

    public static func isSafeRelativePath(_ path: String) -> Bool {
        let p = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.isEmpty || p.count > 240 { return false }
        if p.hasPrefix("/") || p.hasPrefix("\\") || p.contains("\\") || p.contains(":") { return false }
        for scalar in p.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F { return false }
        }
        let segments = p.split(separator: "/", omittingEmptySubsequences: false)
        guard !segments.isEmpty else { return false }
        for seg in segments {
            if seg.isEmpty || seg == "." || seg == ".." { return false }
        }
        return true
    }

    private static func findEndOfCentralDirectory(in data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        let minOffset = max(0, data.count - 65557)
        for i in stride(from: data.count - 22, through: minOffset, by: -1) {
            if data.readUInt32LE(at: i) == 0x06054B50 {
                return i
            }
        }
        return nil
    }

    private static func inflateRawDeflate(_ compressed: Data, expectedSize: Int, limit: Int) throws -> Data {
        if expectedSize == 0 && compressed.isEmpty { return Data() }
        #if canImport(Compression)
        let capacity = min(max(expectedSize, compressed.count * 4, 1024), max(limit + 1, 1024))
        var dst = Data(count: capacity)
        let decodedSize: Int = compressed.withUnsafeBytes { srcBuf in
            dst.withUnsafeMutableBytes { dstBuf in
                guard let srcPtr = srcBuf.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let dstPtr = dstBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                    return 0
                }
                return compression_decode_buffer(
                    dstPtr,
                    capacity,
                    srcPtr,
                    compressed.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        guard decodedSize > 0 else {
            throw MiniZipError.decompressionFailed
        }
        dst.count = decodedSize
        return dst
        #else
        throw MiniZipError.unsupportedCompression(8)
        #endif
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? ((crc >> 1) ^ 0xEDB88320) : (crc >> 1)
            }
        }
        return ~crc
    }
}

private extension Data {
    func readUInt16LE(at offset: Int) -> UInt16 {
        UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }

    func readUInt32LE(at offset: Int) -> UInt32 {
        UInt32(self[offset])
            | (UInt32(self[offset + 1]) << 8)
            | (UInt32(self[offset + 2]) << 16)
            | (UInt32(self[offset + 3]) << 24)
    }

    mutating func appendUInt16LE(_ v: UInt16) {
        var le = v.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendUInt32LE(_ v: UInt32) {
        var le = v.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
