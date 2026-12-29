import Foundation
import UniformTypeIdentifiers

public enum InspectorPreviewKind: Equatable, Sendable {
    case image
    case pdf
    case text
    case folder
    case generic
}

public struct FileInspectorMetadata: Equatable, Sendable {
    public let url: URL
    public let name: String
    public let kindDescription: String
    public let utiIdentifier: String?
    public let sizeBytes: Int64?
    public let isDirectory: Bool
    public let isPackage: Bool
    public let isSymlink: Bool
    public let symlinkTarget: String?
    public let isBrokenSymlink: Bool
    public let createdDate: Date?
    public let modifiedDate: Date?
    public let permissions: POSIXPermissionBits?
    public let ownerName: String?
    public let groupName: String?
    public let previewKind: InspectorPreviewKind
    public let textSnippet: String?
    public let textTruncated: Bool

    public init(
        url: URL,
        name: String,
        kindDescription: String,
        utiIdentifier: String?,
        sizeBytes: Int64?,
        isDirectory: Bool,
        isPackage: Bool,
        isSymlink: Bool,
        symlinkTarget: String?,
        isBrokenSymlink: Bool,
        createdDate: Date?,
        modifiedDate: Date?,
        permissions: POSIXPermissionBits?,
        ownerName: String?,
        groupName: String?,
        previewKind: InspectorPreviewKind,
        textSnippet: String?,
        textTruncated: Bool
    ) {
        self.url = FileEntry.standardize(url)
        self.name = name
        self.kindDescription = kindDescription
        self.utiIdentifier = utiIdentifier
        self.sizeBytes = sizeBytes
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.isSymlink = isSymlink
        self.symlinkTarget = symlinkTarget
        self.isBrokenSymlink = isBrokenSymlink
        self.createdDate = createdDate
        self.modifiedDate = modifiedDate
        self.permissions = permissions
        self.ownerName = ownerName
        self.groupName = groupName
        self.previewKind = previewKind
        self.textSnippet = textSnippet
        self.textTruncated = textTruncated
    }
}

public struct DirectorySizeSummary: Equatable, Sendable {
    public let totalBytes: Int64
    public let itemCount: Int
    public let reachedCap: Bool

    public init(totalBytes: Int64, itemCount: Int, reachedCap: Bool) {
        self.totalBytes = totalBytes
        self.itemCount = itemCount
        self.reachedCap = reachedCap
    }
}

public struct VolumeSpaceInfo: Equatable, Sendable {
    public let availableBytes: Int64
    public let totalBytes: Int64?

    public init(availableBytes: Int64, totalBytes: Int64?) {
        self.availableBytes = availableBytes
        self.totalBytes = totalBytes
    }
}

public enum FileInspectorService {
    private static let maxTextPreviewBytes = 32 * 1024

    public static func loadMetadata(
        for url: URL,
        fileManager fm: FileManager = .default
    ) -> FileInspectorMetadata? {
        let stdURL = FileEntry.standardize(url)
        let coreKeys: Set<URLResourceKey> = [
            .nameKey,
            .isDirectoryKey,
            .isPackageKey,
            .isSymbolicLinkKey,
            .fileSizeKey,
            .creationDateKey,
            .contentModificationDateKey
        ]
        let typeKeys: Set<URLResourceKey> = [
            .localizedTypeDescriptionKey,
            .contentTypeKey
        ]

        let vals = try? stdURL.resourceValues(forKeys: coreKeys)
        let typeVals = try? stdURL.resourceValues(forKeys: typeKeys)
        let attrs = try? fm.attributesOfItem(atPath: stdURL.path)
        var st = stat()
        let hasLstat = lstat(stdURL.path, &st) == 0
        guard hasLstat || fm.fileExists(atPath: stdURL.path) else {
            return nil
        }

        let isSymlink = vals?.isSymbolicLink ?? (hasLstat && ((st.st_mode & S_IFMT) == S_IFLNK))
        var isDir = vals?.isDirectory ?? (hasLstat && ((st.st_mode & S_IFMT) == S_IFDIR))
        var isPackage = vals?.isPackage ?? false
        var symlinkTarget: String?
        var isBrokenSymlink = false

        if isSymlink {
            symlinkTarget = try? fm.destinationOfSymbolicLink(atPath: stdURL.path)
            var targetIsDir: ObjCBool = false
            let exists = fm.fileExists(atPath: stdURL.path, isDirectory: &targetIsDir)
            isBrokenSymlink = !exists
            if exists {
                let resolved = stdURL.resolvingSymlinksInPath()
                if let tv = try? resolved.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) {
                    isDir = tv.isDirectory ?? targetIsDir.boolValue
                    isPackage = tv.isPackage ?? false
                } else {
                    isDir = targetIsDir.boolValue
                }
            }
        }

        let name = vals?.name ?? stdURL.lastPathComponent
        let contentType = typeVals?.contentType ?? (isDir ? nil : UTType(filenameExtension: stdURL.pathExtension))
        let kindDesc = typeVals?.localizedTypeDescription ?? contentType?.localizedDescription ?? (isDir ? "Folder" : "File")
        let sizeBytes: Int64? = (isDir && !isPackage) ? nil : (vals?.fileSize.map(Int64.init) ?? (attrs?[.size] as? NSNumber)?.int64Value ?? (hasLstat ? Int64(st.st_size) : nil))
        let perms = (attrs?[.posixPermissions] as? NSNumber).map { POSIXPermissionBits(mode: $0.intValue) }
            ?? (hasLstat ? POSIXPermissionBits(mode: Int(st.st_mode & 0o7777)) : nil)
        let owner = attrs?[.ownerAccountName] as? String
        let group = attrs?[.groupOwnerAccountName] as? String

        let previewKind = classifyPreviewKind(
            url: stdURL,
            contentType: contentType,
            isDirectory: isDir,
            isPackage: isPackage,
            isBrokenSymlink: isBrokenSymlink
        )

        var snippet: String?
        var truncated = false
        if previewKind == .text && !isBrokenSymlink {
            let loaded = readTextSnippet(at: stdURL, maxBytes: maxTextPreviewBytes)
            snippet = loaded.text
            truncated = loaded.truncated
        }

        return FileInspectorMetadata(
            url: stdURL,
            name: name,
            kindDescription: kindDesc,
            utiIdentifier: contentType?.identifier,
            sizeBytes: sizeBytes,
            isDirectory: isDir,
            isPackage: isPackage,
            isSymlink: isSymlink,
            symlinkTarget: symlinkTarget,
            isBrokenSymlink: isBrokenSymlink,
            createdDate: vals?.creationDate ?? (attrs?[.creationDate] as? Date),
            modifiedDate: vals?.contentModificationDate ?? (attrs?[.modificationDate] as? Date),
            permissions: perms,
            ownerName: owner,
            groupName: group,
            previewKind: previewKind,
            textSnippet: snippet,
            textTruncated: truncated
        )
    }

    public static func computeDirectorySize(
        at url: URL,
        maxItems: Int = 100_000,
        cancellation: SearchCancellationToken = SearchCancellationToken()
    ) -> DirectorySizeSummary? {
        let fm = FileManager.default
        let resolved = url.resolvingSymlinksInPath()
        guard let enumerator = fm.enumerator(
            at: resolved,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return nil
        }

        var totalBytes: Int64 = 0
        var count = 0
        var reachedCap = false

        for case let child as URL in enumerator {
            count += 1
            if (count & 63) == 0 && cancellation.isCancelled {
                return nil
            }
            if count > maxItems {
                reachedCap = true
                break
            }
            if let vals = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]),
               vals.isDirectory != true || vals.isSymbolicLink == true {
                totalBytes += Int64(vals.fileSize ?? 0)
            }
        }

        if cancellation.isCancelled { return nil }
        return DirectorySizeSummary(totalBytes: totalBytes, itemCount: min(count, maxItems), reachedCap: reachedCap)
    }

    public static func volumeSpace(for url: URL) -> VolumeSpaceInfo? {
        let resolved = FileEntry.standardize(url).resolvingSymlinksInPath()
        let keys: Set<URLResourceKey> = [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey
        ]
        guard let vals = try? resolved.resourceValues(forKeys: keys) else { return nil }
        let available: Int64? = vals.volumeAvailableCapacityForImportantUsage
            ?? vals.volumeAvailableCapacity.map(Int64.init)
        guard let available else { return nil }
        let total = vals.volumeTotalCapacity.map(Int64.init)
        return VolumeSpaceInfo(availableBytes: available, totalBytes: total)
    }

    private static func classifyPreviewKind(
        url: URL,
        contentType: UTType?,
        isDirectory: Bool,
        isPackage: Bool,
        isBrokenSymlink: Bool
    ) -> InspectorPreviewKind {
        if isBrokenSymlink { return .generic }
        if isDirectory && !isPackage { return .folder }
        if let contentType {
            if contentType.conforms(to: .pdf) { return .pdf }
            if contentType.conforms(to: .image) { return .image }
            if contentType.conforms(to: .text) || contentType.conforms(to: .sourceCode) || contentType.conforms(to: .json) || contentType.conforms(to: .xml) || contentType.conforms(to: .yaml) || contentType.conforms(to: .shellScript) {
                return .text
            }
        }
        let ext = url.pathExtension.lowercased()
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tiff", "tif", "bmp", "icns", "ico"]
        if imageExts.contains(ext) { return .image }
        if ext == "pdf" { return .pdf }
        let textExts: Set<String> = [
            "txt", "md", "markdown", "swift", "py", "js", "ts", "tsx", "jsx", "json", "yaml", "yml",
            "toml", "xml", "html", "css", "sh", "zsh", "bash", "rb", "go", "rs", "c", "h", "cpp",
            "hpp", "java", "kt", "sql", "csv", "log", "conf", "ini", "env", "gitignore", "dockerfile",
            "makefile", "plist", "svg"
        ]
        if textExts.contains(ext) || url.lastPathComponent.hasPrefix(".") {
            return .text
        }
        return .generic
    }

    private static func readTextSnippet(at url: URL, maxBytes: Int) -> (text: String?, truncated: Bool) {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return (nil, false)
        }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxBytes + 1), !data.isEmpty else {
            return ("", false)
        }
        if data.prefix(512).contains(0) {
            return (nil, false)
        }
        let truncated = data.count > maxBytes
        let slice = truncated ? data.prefix(maxBytes) : data
        // Trim incomplete trailing UTF-8 sequence if truncated
        var bytes = Data(slice)
        for _ in 0..<4 {
            if let str = String(data: bytes, encoding: .utf8) {
                return (str, truncated)
            }
            if bytes.isEmpty { break }
            bytes.removeLast()
        }
        return (nil, false)
    }
}
