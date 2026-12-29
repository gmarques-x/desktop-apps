import Foundation

public enum NotesHistoryError: LocalizedError, Equatable, Sendable {
    case unsafeStorageLocation(String)
    case snapshotTooLarge
    case notFound(UUID)
    case ioFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .unsafeStorageLocation(reason):
            return "Unsafe history storage location: \(reason)"
        case .snapshotTooLarge:
            return "Snapshot exceeds maximum allowed size."
        case let .notFound(id):
            return "History record not found: \(id.uuidString)"
        case let .ioFailed(message):
            return message
        }
    }
}

/// Manages bounded page version snapshots and recently deleted page recovery privately outside `~/Notes`,
/// stored in a hidden owner-only sibling directory next to `NotesStateStore.stateURL`.
public final class NotesHistoryStore: @unchecked Sendable {
    private struct ArchivePayload: Codable, Equatable {
        var version: Int = 1
        var snapshotsByPath: [String: [NotesPageSnapshot]] = [:]
        var deletedPages: [NotesDeletedPageRecord] = []
    }

    public let directoryURL: URL
    public let maxSnapshotsPerPage: Int
    public let maxTrackedPages: Int
    public let maxDeletedPages: Int
    public let maxSnapshotBytes: Int
    public let maxAssetBytes: Int
    public let maxTotalSnapshotBytes: Int

    private let fileManager: FileManager
    private let forbiddenLibraryRootURL: URL?
    private let lock = NSLock()
    private var cachedArchive: ArchivePayload?

    public var indexFileURL: URL {
        directoryURL.appendingPathComponent("history-index.json", isDirectory: false)
    }

    public var deletedAssetsDirectoryURL: URL {
        directoryURL.appendingPathComponent("deleted-assets", isDirectory: true)
    }

    public init(
        directoryURL: URL,
        forbiddenLibraryRootURL: URL? = nil,
        maxSnapshotsPerPage: Int = 20,
        maxTrackedPages: Int = 200,
        maxDeletedPages: Int = 30,
        maxSnapshotBytes: Int = 2 * 1024 * 1024,
        maxAssetBytes: Int = 10 * 1024 * 1024,
        maxTotalSnapshotBytes: Int = 8 * 1024 * 1024,
        fileManager: FileManager = .default
    ) {
        self.directoryURL = directoryURL.standardizedFileURL
        self.forbiddenLibraryRootURL = forbiddenLibraryRootURL?.standardizedFileURL
        self.maxSnapshotsPerPage = max(1, maxSnapshotsPerPage)
        self.maxTrackedPages = max(1, maxTrackedPages)
        self.maxDeletedPages = max(1, maxDeletedPages)
        self.maxSnapshotBytes = max(1024, maxSnapshotBytes)
        self.maxAssetBytes = max(1024, maxAssetBytes)
        self.maxTotalSnapshotBytes = max(1024, maxTotalSnapshotBytes)
        self.fileManager = fileManager
    }

    public convenience init(
        stateStore: NotesStateStore,
        forbiddenLibraryRootURL: URL? = nil,
        maxSnapshotsPerPage: Int = 20,
        maxTrackedPages: Int = 200,
        maxDeletedPages: Int = 30,
        maxTotalSnapshotBytes: Int = 8 * 1024 * 1024,
        fileManager: FileManager = .default
    ) {
        self.init(
            directoryURL: stateStore.historyDirectoryURL,
            forbiddenLibraryRootURL: forbiddenLibraryRootURL,
            maxSnapshotsPerPage: maxSnapshotsPerPage,
            maxTrackedPages: maxTrackedPages,
            maxDeletedPages: maxDeletedPages,
            maxTotalSnapshotBytes: maxTotalSnapshotBytes,
            fileManager: fileManager
        )
    }

    // MARK: - Snapshots

    public func snapshots(for pageURL: URL) -> [NotesPageSnapshot] {
        snapshots(forPath: Self.canonicalPath(pageURL))
    }

    public func snapshots(forPath rawPath: String) -> [NotesPageSnapshot] {
        let key = Self.canonicalPath(rawPath)
        return lock.withLock {
            let archive = loadArchiveLocked()
            return (archive.snapshotsByPath[key] ?? []).sorted { $0.createdAt > $1.createdAt }
        }
    }

    @discardableResult
    public func recordSnapshot(
        for pageURL: URL,
        title: String? = nil,
        content: String,
        reason: String? = nil,
        createdAt: Date = Date()
    ) throws -> NotesPageSnapshot? {
        guard content.utf8.count <= min(maxSnapshotBytes, maxTotalSnapshotBytes) else {
            throw NotesHistoryError.snapshotTooLarge
        }

        let pathKey = Self.canonicalPath(pageURL)
        let pageTitle = title ?? NotesLibraryStore.displayTitle(for: pageURL)

        return try lock.withLock {
            try validateStorageDirectoryLocked()
            var archive = loadArchiveLocked()
            var list = archive.snapshotsByPath[pathKey] ?? []
            list.sort { $0.createdAt > $1.createdAt }

            // Deduplicate identical consecutive snapshots so no-op saves do not evict real versions.
            if let latest = list.first, latest.content == content {
                return latest
            }

            let effectiveDate: Date
            if let latestDate = list.first?.createdAt, createdAt <= latestDate {
                effectiveDate = latestDate.addingTimeInterval(0.000_001)
            } else {
                effectiveDate = createdAt
            }

            let snapshot = NotesPageSnapshot(
                pagePath: pathKey,
                pageTitle: pageTitle,
                createdAt: effectiveDate,
                content: content,
                reason: reason
            )
            list.insert(snapshot, at: 0)
            list.sort { $0.createdAt > $1.createdAt }
            if list.count > maxSnapshotsPerPage {
                list = Array(list.prefix(maxSnapshotsPerPage))
            }
            archive.snapshotsByPath[pathKey] = list
            pruneTrackedPagesIfNeeded(&archive)
            pruneSnapshotsToByteBudgetIfNeeded(&archive, protecting: snapshot.id)
            try saveArchiveLocked(archive)
            return snapshot
        }
    }

    public func snapshot(withID id: UUID) -> NotesPageSnapshot? {
        lock.withLock {
            let archive = loadArchiveLocked()
            for list in archive.snapshotsByPath.values {
                if let match = list.first(where: { $0.id == id }) {
                    return match
                }
            }
            return nil
        }
    }

    // MARK: - Recently Deleted Pages

    public func deletedPages() -> [NotesDeletedPageRecord] {
        lock.withLock {
            let archive = loadArchiveLocked()
            return archive.deletedPages.sorted { $0.deletedAt > $1.deletedAt }
        }
    }

    @discardableResult
    public func recordDeletedPage(
        url: URL,
        title: String,
        bookName: String,
        chapterName: String,
        isStandaloneDiagram: Bool = false,
        content: String,
        exclusiveAssets: [(relativePath: String, fileURL: URL)] = [],
        deletedAt: Date = Date()
    ) throws -> NotesDeletedPageRecord {
        guard content.utf8.count <= min(maxSnapshotBytes, maxTotalSnapshotBytes) else {
            throw NotesHistoryError.snapshotTooLarge
        }

        return try lock.withLock {
            try validateStorageDirectoryLocked()
            var archive = loadArchiveLocked()

            var backedUpAssets: [NotesDeletedAssetRecord] = []
            do {
                if !exclusiveAssets.isEmpty {
                    try ensurePrivateDirectoryLocked(at: deletedAssetsDirectoryURL)
                    for asset in exclusiveAssets {
                        guard MarkdownBlockCodec.isSafeInlineAssetRelativePath(asset.relativePath) else {
                            throw NotesHistoryError.unsafeStorageLocation(
                                "Unsafe exclusive asset path: \(asset.relativePath)"
                            )
                        }
                        guard !isSymbolicLink(asset.fileURL) else {
                            throw NotesHistoryError.unsafeStorageLocation(
                                "Exclusive asset cannot be a symbolic link: \(asset.relativePath)"
                            )
                        }
                        guard fileManager.fileExists(atPath: asset.fileURL.path) else {
                            throw NotesHistoryError.ioFailed(
                                "Exclusive asset is missing and cannot be archived: \(asset.relativePath)"
                            )
                        }
                        if let fileSize = (try? asset.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize),
                           fileSize > maxAssetBytes {
                            throw NotesHistoryError.ioFailed(
                                "Exclusive asset “\(asset.relativePath)” exceeds maximum recovery size (\(maxAssetBytes) bytes)."
                            )
                        }
                        let data: Data
                        do {
                            data = try Data(contentsOf: asset.fileURL)
                        } catch {
                            throw NotesHistoryError.ioFailed(
                                "Could not read exclusive asset “\(asset.relativePath)”: \(error.localizedDescription)"
                            )
                        }
                        guard data.count <= maxAssetBytes else {
                            throw NotesHistoryError.ioFailed(
                                "Exclusive asset “\(asset.relativePath)” exceeds maximum recovery size (\(maxAssetBytes) bytes)."
                            )
                        }
                        let safeBlobName = "\(UUID().uuidString)-\(Self.safeBlobSuffix(from: asset.fileURL.lastPathComponent))"
                        let dst = deletedAssetsDirectoryURL.appendingPathComponent(safeBlobName, isDirectory: false)
                        do {
                            try data.write(to: dst, options: .atomic)
                            try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dst.path)
                            backedUpAssets.append(NotesDeletedAssetRecord(
                                originalRelativePath: asset.relativePath,
                                blobFileName: safeBlobName
                            ))
                        } catch {
                            throw NotesHistoryError.ioFailed(
                                "Could not archive exclusive asset “\(asset.relativePath)”: \(error.localizedDescription)"
                            )
                        }
                    }
                }

                let effectiveDeletedAt: Date
                if let latestDeleted = archive.deletedPages.map(\.deletedAt).max(), deletedAt <= latestDeleted {
                    effectiveDeletedAt = latestDeleted.addingTimeInterval(0.000_001)
                } else {
                    effectiveDeletedAt = deletedAt
                }

                let record = NotesDeletedPageRecord(
                    title: title,
                    bookName: bookName,
                    chapterName: chapterName,
                    originalPath: Self.canonicalPath(url),
                    isStandaloneDiagram: isStandaloneDiagram,
                    deletedAt: effectiveDeletedAt,
                    content: content,
                    assets: backedUpAssets
                )

                archive.deletedPages.insert(record, at: 0)
                archive.deletedPages.sort { $0.deletedAt > $1.deletedAt }

                var evicted: [NotesDeletedPageRecord] = []
                if archive.deletedPages.count > maxDeletedPages {
                    evicted = Array(archive.deletedPages.suffix(from: maxDeletedPages))
                    archive.deletedPages = Array(archive.deletedPages.prefix(maxDeletedPages))
                }

                try saveArchiveLocked(archive)
                for old in evicted {
                    removeAssetBlobsLocked(for: old)
                }
                return record
            } catch {
                for asset in backedUpAssets {
                    if let blobURL = validatedBlobURL(blobFileName: asset.blobFileName),
                       !isSymbolicLink(blobURL) {
                        try? fileManager.removeItem(at: blobURL)
                    }
                }
                throw error
            }
        }
    }

    public func loadBackedUpAssetData(for asset: NotesDeletedAssetRecord) -> Data? {
        lock.withLock {
            guard let url = validatedBlobURL(blobFileName: asset.blobFileName),
                  !isSymbolicLink(url) else {
                return nil
            }
            return try? Data(contentsOf: url)
        }
    }

    public func removeDeletedPage(id: UUID) throws {
        try lock.withLock {
            var archive = loadArchiveLocked()
            let matching = archive.deletedPages.filter { $0.id == id }
            for record in matching {
                removeAssetBlobsLocked(for: record)
            }
            archive.deletedPages.removeAll { $0.id == id }
            try saveArchiveLocked(archive)
        }
    }

    // MARK: - Path Remapping (Renames & Moves Including Descendants)

    public func remapPaths(from oldURL: URL, to newURL: URL) {
        remapPaths(fromPath: Self.canonicalPath(oldURL), toPath: Self.canonicalPath(newURL))
    }

    public func remapPaths(fromPath rawOldPath: String, toPath rawNewPath: String) {
        let oldPath = Self.canonicalPath(rawOldPath)
        let newPath = Self.canonicalPath(rawNewPath)
        guard oldPath != newPath else { return }
        let oldPrefix = oldPath.hasSuffix("/") ? oldPath : oldPath + "/"

        lock.withLock {
            var archive = loadArchiveLocked()
            var updatedMap: [String: [NotesPageSnapshot]] = [:]
            var changed = false

            for (key, snapshots) in archive.snapshotsByPath {
                let mappedKey: String
                if key == oldPath {
                    mappedKey = newPath
                } else if key.hasPrefix(oldPrefix) {
                    let suffix = String(key.dropFirst(oldPrefix.count))
                    mappedKey = Self.canonicalPath(newPath + "/" + suffix)
                } else {
                    mappedKey = key
                }

                if mappedKey != key {
                    changed = true
                    let newTitle = NotesLibraryStore.displayTitle(for: URL(fileURLWithPath: mappedKey))
                    let remappedList = snapshots.map { snap -> NotesPageSnapshot in
                        var copy = snap
                        copy.pagePath = mappedKey
                        copy.pageTitle = newTitle
                        return copy
                    }
                    let combined = ((updatedMap[mappedKey] ?? []) + remappedList)
                        .sorted { $0.createdAt > $1.createdAt }
                    updatedMap[mappedKey] = Array(combined.prefix(maxSnapshotsPerPage))
                } else {
                    let combined = ((updatedMap[mappedKey] ?? []) + snapshots)
                        .sorted { $0.createdAt > $1.createdAt }
                    updatedMap[mappedKey] = Array(combined.prefix(maxSnapshotsPerPage))
                }
            }

            if changed {
                archive.snapshotsByPath = updatedMap
                pruneSnapshotsToByteBudgetIfNeeded(&archive)
                try? saveArchiveLocked(archive)
            }
        }
    }

    // MARK: - Private Storage & Safeguards

    private static func canonicalPath(_ url: URL) -> String {
        url.standardizedFileURL.path
    }

    private static func canonicalPath(_ rawPath: String) -> String {
        URL(fileURLWithPath: rawPath).standardizedFileURL.path
    }

    private static func safeBlobSuffix(from rawFileName: String) -> String {
        let allowed = rawFileName.map { ch -> Character in
            (ch.isASCII && (ch.isLetter || ch.isNumber || ch == "." || ch == "-" || ch == "_")) ? ch : "_"
        }
        let cleaned = String(allowed).trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return cleaned.isEmpty ? "asset" : String(cleaned.suffix(64))
    }

    private func validatedBlobURL(blobFileName: String) -> URL? {
        let trimmed = blobFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("/"),
              !trimmed.contains("\\"),
              !trimmed.contains("\0"),
              trimmed != ".",
              trimmed != ".." else {
            return nil
        }
        let assetsDir = deletedAssetsDirectoryURL.standardizedFileURL
        let candidate = assetsDir.appendingPathComponent(trimmed, isDirectory: false).standardizedFileURL
        guard candidate.deletingLastPathComponent() == assetsDir else { return nil }
        return candidate
    }

    private func removeAssetBlobsLocked(for record: NotesDeletedPageRecord) {
        for asset in record.assets {
            if let blobURL = validatedBlobURL(blobFileName: asset.blobFileName),
               !isSymbolicLink(blobURL) {
                try? fileManager.removeItem(at: blobURL)
            }
        }
    }

    private func pruneTrackedPagesIfNeeded(_ archive: inout ArchivePayload) {
        guard archive.snapshotsByPath.count > maxTrackedPages else { return }
        let sortedKeys = archive.snapshotsByPath.keys.sorted { lhs, rhs in
            let lDate = archive.snapshotsByPath[lhs]?.first?.createdAt ?? .distantPast
            let rDate = archive.snapshotsByPath[rhs]?.first?.createdAt ?? .distantPast
            return lDate > rDate
        }
        for evictedKey in sortedKeys.dropFirst(maxTrackedPages) {
            archive.snapshotsByPath.removeValue(forKey: evictedKey)
        }
    }

    private func pruneSnapshotsToByteBudgetIfNeeded(
        _ archive: inout ArchivePayload,
        protecting protectedID: UUID? = nil
    ) {
        var totalBytes = archive.snapshotsByPath.values.reduce(0) { sum, list in
            sum + list.reduce(0) { $0 + $1.content.utf8.count }
        }
        guard totalBytes > maxTotalSnapshotBytes else { return }

        while totalBytes > maxTotalSnapshotBytes {
            var oldestCandidate: (pathKey: String, index: Int, createdAt: Date, id: String, byteCount: Int)?
            for (pathKey, list) in archive.snapshotsByPath {
                for (index, snap) in list.enumerated() {
                    if let protectedID, snap.id == protectedID { continue }
                    let snapID = snap.id.uuidString
                    if let current = oldestCandidate {
                        if snap.createdAt < current.createdAt
                            || (snap.createdAt == current.createdAt && (pathKey, snapID) < (current.pathKey, current.id)) {
                            oldestCandidate = (pathKey, index, snap.createdAt, snapID, snap.content.utf8.count)
                        }
                    } else {
                        oldestCandidate = (pathKey, index, snap.createdAt, snapID, snap.content.utf8.count)
                    }
                }
            }

            guard let victim = oldestCandidate else { break }
            archive.snapshotsByPath[victim.pathKey]?.remove(at: victim.index)
            if archive.snapshotsByPath[victim.pathKey]?.isEmpty == true {
                archive.snapshotsByPath.removeValue(forKey: victim.pathKey)
            }
            totalBytes -= victim.byteCount
        }
    }

    private func isSymbolicLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
    }

    private func validateStorageDirectoryLocked() throws {
        if let libRoot = forbiddenLibraryRootURL {
            let resolvedLib = libRoot.resolvingSymlinksInPath().standardizedFileURL.path
            let libPrefix = resolvedLib.hasSuffix("/") ? resolvedLib : resolvedLib + "/"
            let candidateParent = directoryURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
            let candidatePath = candidateParent.appendingPathComponent(directoryURL.lastPathComponent).standardizedFileURL.path
            if candidatePath == resolvedLib || candidatePath.hasPrefix(libPrefix) {
                throw NotesHistoryError.unsafeStorageLocation("History directory must stay outside Markdown library root.")
            }
        }
        if fileManager.fileExists(atPath: directoryURL.path), isSymbolicLink(directoryURL) {
            throw NotesHistoryError.unsafeStorageLocation("History directory cannot be a symbolic link.")
        }
        if fileManager.fileExists(atPath: indexFileURL.path), isSymbolicLink(indexFileURL) {
            throw NotesHistoryError.unsafeStorageLocation("History index cannot be a symbolic link.")
        }
        if fileManager.fileExists(atPath: deletedAssetsDirectoryURL.path), isSymbolicLink(deletedAssetsDirectoryURL) {
            throw NotesHistoryError.unsafeStorageLocation("Deleted assets directory cannot be a symbolic link.")
        }
    }

    private func ensurePrivateDirectoryLocked(at url: URL) throws {
        if fileManager.fileExists(atPath: url.path) {
            if isSymbolicLink(url) {
                throw NotesHistoryError.unsafeStorageLocation("Refusing to write through symbolic link \(url.lastPathComponent).")
            }
            try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            return
        }
        do {
            try fileManager.createDirectory(
                at: url,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        } catch {
            throw NotesHistoryError.ioFailed("Could not create private history folder: \(error.localizedDescription)")
        }
    }

    private func loadArchiveLocked() -> ArchivePayload {
        if let cached = cachedArchive {
            return cached
        }
        guard (try? validateStorageDirectoryLocked()) != nil,
              fileManager.fileExists(atPath: indexFileURL.path),
              !isSymbolicLink(indexFileURL),
              let data = try? Data(contentsOf: indexFileURL) else {
            let empty = ArchivePayload()
            cachedArchive = empty
            return empty
        }
        let decoder = JSONDecoder()
        let decoded = (try? decoder.decode(ArchivePayload.self, from: data)) ?? ArchivePayload()
        cachedArchive = decoded
        return decoded
    }

    private func saveArchiveLocked(_ archive: ArchivePayload) throws {
        try validateStorageDirectoryLocked()
        try ensurePrivateDirectoryLocked(at: directoryURL)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(archive)
        do {
            try data.write(to: indexFileURL, options: .atomic)
            try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: indexFileURL.path)
            cachedArchive = archive
        } catch {
            throw NotesHistoryError.ioFailed("Could not write history index: \(error.localizedDescription)")
        }
    }
}
