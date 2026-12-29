import CryptoKit
import Foundation

public enum ChecksumAlgorithm: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case sha256
    case sha512
    case sha384
    case sha1
    case md5

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .sha256: return "SHA-256"
        case .sha512: return "SHA-512"
        case .sha384: return "SHA-384"
        case .sha1: return "SHA-1"
        case .md5: return "MD5"
        }
    }
}

public struct FileChecksumReport: Equatable, Sendable {
    public let fileURL: URL
    public let fileSize: Int64
    public let digests: [ChecksumAlgorithm: String]

    public init(fileURL: URL, fileSize: Int64, digests: [ChecksumAlgorithm: String]) {
        self.fileURL = FileEntry.standardize(fileURL)
        self.fileSize = fileSize
        self.digests = digests
    }

    public func matchingAlgorithm(for expectedHex: String) -> ChecksumAlgorithm? {
        let normalized = expectedHex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "")
        guard !normalized.isEmpty else { return nil }
        for algo in ChecksumAlgorithm.allCases {
            if digests[algo]?.lowercased() == normalized {
                return algo
            }
        }
        return nil
    }
}

public enum ChecksumError: LocalizedError, Equatable, Sendable {
    case isDirectory(String)
    case unreadable(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case let .isDirectory(name):
            return "Checksums can only be computed for files, not folder “\(name)”."
        case let .unreadable(msg):
            return msg
        case .cancelled:
            return "Checksum calculation was cancelled."
        }
    }
}

public enum ChecksumService {
    /// Streams a file in 64 KB chunks using standard `CryptoKit` hashers off the main thread.
    public static func compute(
        for url: URL,
        algorithms: [ChecksumAlgorithm] = ChecksumAlgorithm.allCases,
        cancellation: SearchCancellationToken = SearchCancellationToken(),
        onProgress: @Sendable (Double) -> Void = { _ in }
    ) throws -> FileChecksumReport {
        let stdURL = FileEntry.standardize(url)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: stdURL.path, isDirectory: &isDir) else {
            throw ChecksumError.unreadable("File “\(stdURL.lastPathComponent)” does not exist.")
        }
        guard !isDir.boolValue else {
            throw ChecksumError.isDirectory(stdURL.lastPathComponent)
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: stdURL.path)
        let totalSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: stdURL)
        } catch {
            throw ChecksumError.unreadable(error.localizedDescription)
        }
        defer { try? handle.close() }

        let wanted = Set(algorithms)
        var sha256 = wanted.contains(.sha256) ? SHA256() : nil
        var sha384 = wanted.contains(.sha384) ? SHA384() : nil
        var sha512 = wanted.contains(.sha512) ? SHA512() : nil
        var sha1 = wanted.contains(.sha1) ? Insecure.SHA1() : nil
        var md5 = wanted.contains(.md5) ? Insecure.MD5() : nil

        let chunkSize = 64 * 1024
        var readBytes: Int64 = 0

        while true {
            if cancellation.isCancelled {
                throw ChecksumError.cancelled
            }
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty { break }
            sha256?.update(data: chunk)
            sha384?.update(data: chunk)
            sha512?.update(data: chunk)
            sha1?.update(data: chunk)
            md5?.update(data: chunk)
            readBytes += Int64(chunk.count)
            if totalSize > 0 {
                onProgress(min(1.0, Double(readBytes) / Double(totalSize)))
            }
        }

        if cancellation.isCancelled {
            throw ChecksumError.cancelled
        }

        var digests: [ChecksumAlgorithm: String] = [:]
        if let h = sha256 { digests[.sha256] = hexString(h.finalize()) }
        if let h = sha384 { digests[.sha384] = hexString(h.finalize()) }
        if let h = sha512 { digests[.sha512] = hexString(h.finalize()) }
        if let h = sha1 { digests[.sha1] = hexString(h.finalize()) }
        if let h = md5 { digests[.md5] = hexString(h.finalize()) }
        onProgress(1.0)

        return FileChecksumReport(fileURL: stdURL, fileSize: totalSize, digests: digests)
    }

    private static func hexString<D: Digest>(_ digest: D) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
