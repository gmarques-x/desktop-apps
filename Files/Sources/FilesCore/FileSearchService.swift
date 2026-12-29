import Foundation

public enum FileSearchScope: String, Codable, CaseIterable, Sendable, Identifiable {
    case currentFolder
    case recursive
    case spotlight

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .currentFolder: return "Current Folder"
        case .recursive: return "Subfolders"
        case .spotlight: return "Spotlight"
        }
    }
}

public enum FileDateFilterPreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case any
    case today
    case last7Days
    case last30Days
    case custom

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .any: return "Any Date"
        case .today: return "Today"
        case .last7Days: return "Last 7 Days"
        case .last30Days: return "Last 30 Days"
        case .custom: return "Custom"
        }
    }
}

public struct FileSearchCriteria: Codable, Equatable, Sendable {
    public var filenameQuery: String
    public var extensions: [String]
    public var minSizeBytes: Int64?
    public var maxSizeBytes: Int64?
    public var datePreset: FileDateFilterPreset
    public var modifiedAfter: Date?
    public var modifiedBefore: Date?
    public var contentQuery: String
    public var scope: FileSearchScope

    public init(
        filenameQuery: String = "",
        extensions: [String] = [],
        minSizeBytes: Int64? = nil,
        maxSizeBytes: Int64? = nil,
        datePreset: FileDateFilterPreset = .any,
        modifiedAfter: Date? = nil,
        modifiedBefore: Date? = nil,
        contentQuery: String = "",
        scope: FileSearchScope = .recursive
    ) {
        self.filenameQuery = filenameQuery
        self.extensions = Self.normalizeExtensions(extensions)
        self.minSizeBytes = minSizeBytes
        self.maxSizeBytes = maxSizeBytes
        self.datePreset = datePreset
        self.modifiedAfter = modifiedAfter
        self.modifiedBefore = modifiedBefore
        self.contentQuery = contentQuery
        self.scope = scope
    }

    public static func normalizeExtensions(_ raw: [String]) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for token in raw {
            for piece in token.split(whereSeparator: { $0 == "," || $0 == " " || $0 == ";" }) {
                let cleaned = piece.trimmingCharacters(in: CharacterSet(charactersIn: ". \t\n")).lowercased()
                if !cleaned.isEmpty, seen.insert(cleaned).inserted {
                    result.append(cleaned)
                }
            }
        }
        return result
    }

    public var isActive: Bool {
        !filenameQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !extensions.isEmpty
            || minSizeBytes != nil
            || maxSizeBytes != nil
            || datePreset != .any
            || !contentQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var hasAdvancedFilters: Bool {
        !extensions.isEmpty
            || minSizeBytes != nil
            || maxSizeBytes != nil
            || datePreset != .any
            || !contentQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || scope != .recursive
    }

    public func effectiveDateBounds(referenceDate: Date = Date(), calendar: Calendar = .current) -> (after: Date?, before: Date?) {
        switch datePreset {
        case .any:
            return (nil, nil)
        case .today:
            return (calendar.startOfDay(for: referenceDate), nil)
        case .last7Days:
            return (calendar.date(byAdding: .day, value: -7, to: referenceDate), nil)
        case .last30Days:
            return (calendar.date(byAdding: .day, value: -30, to: referenceDate), nil)
        case .custom:
            return (modifiedAfter, modifiedBefore)
        }
    }
}

public struct SavedSearchItem: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var criteria: FileSearchCriteria
    public var pinnedRootPath: String?

    public init(
        id: UUID = UUID(),
        name: String,
        criteria: FileSearchCriteria,
        pinnedRootPath: String? = nil
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.criteria = criteria
        self.pinnedRootPath = pinnedRootPath.map { FavoriteItem.normalizePath($0) }
    }
}

public protocol SpotlightSearchProviding: Sendable {
    func search(
        in rootURL: URL,
        criteria: FileSearchCriteria,
        includeHidden: Bool,
        maxResults: Int,
        cancellation: SearchCancellationToken
    ) -> [URL]
}

/// Optional macOS Spotlight integration via `/usr/bin/mdfind -onlyin` running off the main thread.
public struct MDFindSpotlightProvider: SpotlightSearchProviding, Sendable {
    public init() {}

    public func search(
        in rootURL: URL,
        criteria: FileSearchCriteria,
        includeHidden: Bool,
        maxResults: Int,
        cancellation: SearchCancellationToken
    ) -> [URL] {
        guard !cancellation.isCancelled, maxResults > 0 else { return [] }
        let queryString = Self.buildSpotlightQuery(criteria: criteria)
        guard !queryString.isEmpty else { return [] }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = ["-onlyin", rootURL.resolvingSymlinksInPath().path, queryString]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return []
        }

        let cancelWatcher = Task.detached(priority: .utility) {
            while process.isRunning {
                if cancellation.isCancelled {
                    process.terminate()
                    return
                }
                try? await Task.sleep(for: .milliseconds(30))
            }
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        cancelWatcher.cancel()

        guard !cancellation.isCancelled, process.terminationStatus == 0 else { return [] }
        guard let output = String(data: data, encoding: .utf8) else { return [] }

        var urls: [URL] = []
        urls.reserveCapacity(min(maxResults, 256))
        for line in output.split(whereSeparator: \.isNewline) {
            if cancellation.isCancelled { return [] }
            let path = String(line)
            if path.isEmpty { continue }
            let url = URL(fileURLWithPath: path)
            if !includeHidden && url.lastPathComponent.hasPrefix(".") { continue }
            urls.append(url)
            if urls.count >= maxResults { break }
        }
        return urls
    }

    public static func buildSpotlightQuery(criteria: FileSearchCriteria) -> String {
        var clauses: [String] = []
        let escapedName = escapeSpotlightLiteral(criteria.filenameQuery.trimmingCharacters(in: .whitespacesAndNewlines))
        if !escapedName.isEmpty {
            clauses.append("kMDItemFSName == '*\(escapedName)*'cd")
        }
        let exts = FileSearchCriteria.normalizeExtensions(criteria.extensions)
        if !exts.isEmpty {
            let extClauses = exts.map { "kMDItemFSName == '*.\(escapeSpotlightLiteral($0))'cd" }
            clauses.append("(" + extClauses.joined(separator: " || ") + ")")
        }
        if let minSize = criteria.minSizeBytes {
            clauses.append("kMDItemFSSize >= \(minSize)")
        }
        if let maxSize = criteria.maxSizeBytes {
            clauses.append("kMDItemFSSize <= \(maxSize)")
        }
        let escapedContent = escapeSpotlightLiteral(criteria.contentQuery.trimmingCharacters(in: .whitespacesAndNewlines))
        if !escapedContent.isEmpty {
            clauses.append("kMDItemTextContent == '*\(escapedContent)*'cd")
        }
        let dateBounds = criteria.effectiveDateBounds()
        if let after = dateBounds.after {
            let secs = Int(after.timeIntervalSinceReferenceDate)
            clauses.append("kMDItemFSContentChangeDate >= $time.iso(\(iso8601UTC(after))) || kMDItemContentModificationDate >= \(secs)")
        }
        if let before = dateBounds.before {
            let secs = Int(before.timeIntervalSinceReferenceDate)
            clauses.append("kMDItemFSContentChangeDate <= $time.iso(\(iso8601UTC(before))) || kMDItemContentModificationDate <= \(secs)")
        }
        return clauses.joined(separator: " && ")
    }

    private static func iso8601UTC(_ date: Date) -> String {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime]
        return fmt.string(from: date)
    }

    private static func escapeSpotlightLiteral(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}

public enum FileSearchService {
    /// Maximum file size scanned for plain-text content search (4 MB) to keep search responsive.
    public static let maxContentSearchFileBytes: Int64 = 4 * 1024 * 1024

    public static func search(
        in rootURL: URL,
        criteria: FileSearchCriteria,
        includeHidden: Bool = false,
        maxResults: Int = 500,
        cancellation: SearchCancellationToken = SearchCancellationToken(),
        spotlightProvider: (any SpotlightSearchProviding)? = MDFindSpotlightProvider(),
        onProgressBatch: (@Sendable ([FileEntry]) -> Void)? = nil
    ) -> (entries: [FileEntry], reachedLimit: Bool) {
        guard criteria.isActive, maxResults > 0, !cancellation.isCancelled else {
            return ([], false)
        }

        if criteria.scope == .spotlight, let spotlightProvider {
            let candidateURLs = spotlightProvider.search(
                in: rootURL,
                criteria: criteria,
                includeHidden: includeHidden,
                maxResults: maxResults * 2,
                cancellation: cancellation
            )
            if cancellation.isCancelled { return ([], false) }
            let entries = filterCandidateURLs(
                candidateURLs,
                rootURL: rootURL,
                criteria: criteria,
                includeHidden: includeHidden,
                maxResults: maxResults,
                cancellation: cancellation
            )
            if !entries.entries.isEmpty {
                onProgressBatch?(entries.entries)
                return entries
            }
            // Fall through to recursive scan if Spotlight returned nothing (e.g. unindexed temp or volume)
            if cancellation.isCancelled { return ([], false) }
        }

        return scanFilesystem(
            in: rootURL,
            criteria: criteria,
            includeHidden: includeHidden,
            maxResults: maxResults,
            cancellation: cancellation,
            onProgressBatch: onProgressBatch
        )
    }

    private static func filterCandidateURLs(
        _ urls: [URL],
        rootURL: URL,
        criteria: FileSearchCriteria,
        includeHidden: Bool,
        maxResults: Int,
        cancellation: SearchCancellationToken
    ) -> (entries: [FileEntry], reachedLimit: Bool) {
        let lowerFilename = criteria.filenameQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matchRelative = lowerFilename.contains("/")
        let normalizedExts = Set(FileSearchCriteria.normalizeExtensions(criteria.extensions))
        let lowerContent = criteria.contentQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let dateBounds = criteria.effectiveDateBounds()

        let logicalRoot = FileEntry.standardize(rootURL)
        let resolvedRootPath = FileEntry.standardize(logicalRoot.resolvingSymlinksInPath()).path

        var results: [FileEntry] = []
        var reachedLimit = false

        for itemURL in urls {
            if cancellation.isCancelled { return ([], false) }
            guard let entry = FileTreeService.buildEntry(
                forResolvedItemURL: itemURL,
                logicalRoot: logicalRoot,
                resolvedRootPath: resolvedRootPath,
                includeHidden: includeHidden
            ) else { continue }

            let relativePath = relativePathFor(entryURL: entry.url, rootURL: logicalRoot)
            if matchesCriteria(
                entry: entry,
                relativePath: relativePath,
                lowerFilename: lowerFilename,
                matchRelative: matchRelative,
                extensions: normalizedExts,
                minSize: criteria.minSizeBytes,
                maxSize: criteria.maxSizeBytes,
                modifiedAfter: dateBounds.after,
                modifiedBefore: dateBounds.before,
                lowerContent: lowerContent,
                cancellation: cancellation
            ) {
                results.append(entry)
                if results.count >= maxResults {
                    reachedLimit = true
                    break
                }
            }
        }

        if cancellation.isCancelled { return ([], false) }
        return (rankResults(results, lowerQuery: lowerFilename), reachedLimit)
    }

    private static func scanFilesystem(
        in rootURL: URL,
        criteria: FileSearchCriteria,
        includeHidden: Bool,
        maxResults: Int,
        cancellation: SearchCancellationToken,
        onProgressBatch: (@Sendable ([FileEntry]) -> Void)?
    ) -> (entries: [FileEntry], reachedLimit: Bool) {
        let lowerFilename = criteria.filenameQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matchRelative = lowerFilename.contains("/")
        let normalizedExts = Set(FileSearchCriteria.normalizeExtensions(criteria.extensions))
        let lowerContent = criteria.contentQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let dateBounds = criteria.effectiveDateBounds()

        let fm = FileManager.default
        let logicalRoot = FileEntry.standardize(rootURL)
        let resolvedRoot = logicalRoot.resolvingSymlinksInPath()
        let resolvedRootPath = FileEntry.standardize(resolvedRoot).path

        var results: [FileEntry] = []
        var reachedLimit = false
        var visited = 0
        var lastReportedCount = 0

        let options: FileManager.DirectoryEnumerationOptions = {
            var opts: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
            if !includeHidden { opts.insert(.skipsHiddenFiles) }
            if criteria.scope == .currentFolder { opts.insert(.skipsSubdirectoryDescendants) }
            return opts
        }()

        guard let enumerator = fm.enumerator(
            at: resolvedRoot,
            includingPropertiesForKeys: Array(FileTreeService.resourceKeys),
            options: options,
            errorHandler: { _, _ in true }
        ) else {
            return ([], false)
        }

        for case let itemURL as URL in enumerator {
            visited += 1
            if (visited == 1 || (visited & 15) == 0) && cancellation.isCancelled {
                return ([], false)
            }

            guard let entry = FileTreeService.buildEntry(
                forResolvedItemURL: itemURL,
                logicalRoot: logicalRoot,
                resolvedRootPath: resolvedRootPath,
                includeHidden: includeHidden
            ) else { continue }

            let relativePath = relativePathFor(entryURL: entry.url, rootURL: logicalRoot)
            guard matchesCriteria(
                entry: entry,
                relativePath: relativePath,
                lowerFilename: lowerFilename,
                matchRelative: matchRelative,
                extensions: normalizedExts,
                minSize: criteria.minSizeBytes,
                maxSize: criteria.maxSizeBytes,
                modifiedAfter: dateBounds.after,
                modifiedBefore: dateBounds.before,
                lowerContent: lowerContent,
                cancellation: cancellation
            ) else {
                continue
            }

            results.append(entry)

            if let onProgressBatch, results.count - lastReportedCount >= 20 {
                lastReportedCount = results.count
                onProgressBatch(rankResults(results, lowerQuery: lowerFilename))
            }

            if results.count >= maxResults {
                reachedLimit = true
                break
            }
        }

        if cancellation.isCancelled {
            return ([], false)
        }

        let ranked = rankResults(results, lowerQuery: lowerFilename)
        if let onProgressBatch, ranked.count != lastReportedCount {
            onProgressBatch(ranked)
        }
        return (ranked, reachedLimit)
    }

    private static func relativePathFor(entryURL: URL, rootURL: URL) -> String {
        let entryPath = entryURL.path
        let rootPath = rootURL.path
        if entryPath.hasPrefix(rootPath + "/") {
            return String(entryPath.dropFirst(rootPath.count + 1))
        }
        if rootPath == "/" && entryPath.hasPrefix("/") {
            return String(entryPath.dropFirst())
        }
        return entryURL.lastPathComponent
    }

    private static func matchesCriteria(
        entry: FileEntry,
        relativePath: String,
        lowerFilename: String,
        matchRelative: Bool,
        extensions: Set<String>,
        minSize: Int64?,
        maxSize: Int64?,
        modifiedAfter: Date?,
        modifiedBefore: Date?,
        lowerContent: String,
        cancellation: SearchCancellationToken
    ) -> Bool {
        if !lowerFilename.isEmpty {
            let matchesName = matchRelative
                ? relativePath.lowercased().contains(lowerFilename)
                : entry.name.lowercased().contains(lowerFilename)
            if !matchesName { return false }
        }

        if !extensions.isEmpty {
            let ext = entry.url.pathExtension.lowercased()
            if ext.isEmpty || !extensions.contains(ext) { return false }
        }

        if minSize != nil || maxSize != nil {
            guard !entry.isExpandable, let size = entry.size else { return false }
            if let minSize, size < minSize { return false }
            if let maxSize, size > maxSize { return false }
        }

        if let modifiedAfter {
            guard let mtime = entry.modifiedDate, mtime >= modifiedAfter else { return false }
        }
        if let modifiedBefore {
            guard let mtime = entry.modifiedDate, mtime <= modifiedBefore else { return false }
        }

        if !lowerContent.isEmpty {
            if cancellation.isCancelled { return false }
            guard !entry.isDirectory, !entry.isBrokenSymlink else { return false }
            let size = entry.size ?? 0
            guard size > 0 && size <= maxContentSearchFileBytes else { return false }
            guard fileContainsText(at: entry.url, lowerNeedle: lowerContent, cancellation: cancellation) else {
                return false
            }
        }

        return true
    }

    private static func fileContainsText(
        at url: URL,
        lowerNeedle: String,
        cancellation: SearchCancellationToken
    ) -> Bool {
        guard !cancellation.isCancelled,
              let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else {
            return false
        }
        // Quick binary guard: reject NUL bytes in prefix
        let probeLen = min(data.count, 1024)
        if data.prefix(probeLen).contains(0) {
            return false
        }
        guard let text = String(data: data, encoding: .utf8) else {
            return false
        }
        if cancellation.isCancelled { return false }
        return text.lowercased().contains(lowerNeedle)
    }

    private static func rankResults(_ entries: [FileEntry], lowerQuery: String) -> [FileEntry] {
        entries.sorted { lhs, rhs in
            if !lowerQuery.isEmpty {
                let lName = lhs.name.lowercased()
                let rName = rhs.name.lowercased()
                let lExact = lName == lowerQuery
                let rExact = rName == lowerQuery
                if lExact != rExact { return lExact }
                let lPrefix = lName.hasPrefix(lowerQuery)
                let rPrefix = rName.hasPrefix(lowerQuery)
                if lPrefix != rPrefix { return lPrefix }
            }
            let lDepth = lhs.id.split(separator: "/").count
            let rDepth = rhs.id.split(separator: "/").count
            if lDepth != rDepth { return lDepth < rDepth }
            let nameCmp = lhs.name.localizedStandardCompare(rhs.name)
            if nameCmp != .orderedSame { return nameCmp == .orderedAscending }
            return lhs.id.localizedStandardCompare(rhs.id) == .orderedAscending
        }
    }
}
