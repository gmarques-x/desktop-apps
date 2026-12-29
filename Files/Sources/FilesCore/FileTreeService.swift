import Foundation
import UniformTypeIdentifiers

public final class SearchCancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    public var isCancelled: Bool {
        lock.lock()
        let value = cancelled
        lock.unlock()
        return value
    }
}

public enum FileSortKey: String, Codable, CaseIterable, Sendable {
    case name
    case modifiedDate
    case size
    case kind

    public var label: String {
        switch self {
        case .name: return "Name"
        case .modifiedDate: return "Modified"
        case .size: return "Size"
        case .kind: return "Kind"
        }
    }
}

public struct FileEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let isPackage: Bool
    public let isHidden: Bool
    public let isSymlink: Bool
    public let symlinkTarget: String?
    public let isBrokenSymlink: Bool
    public let size: Int64?
    public let modifiedDate: Date?
    public let contentTypeDescription: String
    public let posixPermissions: Int?

    public var isExpandable: Bool {
        isDirectory && !isPackage
    }

    public var symbolicPermissions: String {
        guard let mode = posixPermissions else { return "—" }
        return Self.formatSymbolicPermissions(mode)
    }

    public var octalPermissions: String {
        guard let mode = posixPermissions else { return "—" }
        return String(format: "%03o", mode & 0o777)
    }

    public static func formatSymbolicPermissions(_ mode: Int) -> String {
        let bits = mode & 0o777
        let chars: [Character] = ["r", "w", "x"]
        var out = ""
        out.reserveCapacity(9)
        for shift in [6, 3, 0] {
            let triad = (bits >> shift) & 0o7
            out.append((triad & 4) != 0 ? chars[0] : "-")
            out.append((triad & 2) != 0 ? chars[1] : "-")
            out.append((triad & 1) != 0 ? chars[2] : "-")
        }
        return out
    }

    public func displaySymlinkTarget(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String? {
        guard let symlinkTarget, !symlinkTarget.isEmpty else { return nil }
        let homePath = Self.standardize(homeDirectory).path
        if symlinkTarget == homePath {
            return "~"
        }
        if symlinkTarget.hasPrefix(homePath + "/") {
            return "~" + String(symlinkTarget.dropFirst(homePath.count))
        }
        return symlinkTarget
    }

    public init(
        url: URL,
        name: String,
        isDirectory: Bool,
        isPackage: Bool = false,
        isHidden: Bool = false,
        isSymlink: Bool = false,
        symlinkTarget: String? = nil,
        isBrokenSymlink: Bool = false,
        size: Int64? = nil,
        modifiedDate: Date? = nil,
        contentTypeDescription: String = "",
        posixPermissions: Int? = nil
    ) {
        let stdURL = Self.standardize(url)
        self.id = stdURL.path
        self.url = stdURL
        self.name = name
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.isHidden = isHidden
        self.isSymlink = isSymlink
        self.symlinkTarget = symlinkTarget
        self.isBrokenSymlink = isBrokenSymlink
        self.size = size
        self.modifiedDate = modifiedDate
        self.contentTypeDescription = contentTypeDescription
        self.posixPermissions = posixPermissions
    }

    public static func standardize(_ url: URL) -> URL {
        let path = url.standardizedFileURL.path
        if path.count > 1, path.hasSuffix("/") {
            return URL(fileURLWithPath: String(path.dropLast()))
        }
        return URL(fileURLWithPath: path)
    }
}

public struct VisibleTreeRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let entry: FileEntry
    public let depth: Int
    public let isExpanded: Bool
    public let isLoading: Bool
    public let ancestorHasMoreSiblings: [Bool]
    public let inlineError: String?

    public init(
        entry: FileEntry,
        depth: Int,
        isExpanded: Bool,
        isLoading: Bool,
        ancestorHasMoreSiblings: [Bool],
        inlineError: String? = nil
    ) {
        self.id = entry.id
        self.entry = entry
        self.depth = depth
        self.isExpanded = isExpanded
        self.isLoading = isLoading
        self.ancestorHasMoreSiblings = ancestorHasMoreSiblings
        self.inlineError = inlineError
    }
}

public enum FileOperationError: LocalizedError, Equatable, Sendable {
    case invalidName(String)
    case destinationExists(String)
    case selfOrDescendantDestination(String)
    case intraBatchCollision(String)
    case sourceMissing(String)
    case operationFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidName(msg): return msg
        case let .destinationExists(name): return "An item named “\(name)” already exists."
        case let .selfOrDescendantDestination(name): return "Cannot move or copy “\(name)” into itself or one of its subfolders."
        case let .intraBatchCollision(name): return "Multiple selected items have the same name “\(name)”."
        case let .sourceMissing(name): return "“\(name)” no longer exists."
        case let .operationFailed(msg): return msg
        }
    }
}

public enum FileTreeService {
    /// Core filesystem metadata keys that do NOT require LaunchServices (`lsd`).
    internal static let coreResourceKeys: Set<URLResourceKey> = [
        .nameKey,
        .isDirectoryKey,
        .isPackageKey,
        .isHiddenKey,
        .isSymbolicLinkKey,
        .fileSizeKey,
        .contentModificationDateKey
    ]

    /// LaunchServices-backed type keys queried independently so `kLSDataUnavailableErr`
    /// never wipes out core filesystem attributes like `isDirectory`, `isSymbolicLink`, or `fileSize`.
    internal static let typeResourceKeys: Set<URLResourceKey> = [
        .localizedTypeDescriptionKey,
        .contentTypeKey
    ]

    internal static let resourceKeys: Set<URLResourceKey> = coreResourceKeys

    /// Checks whether any filesystem entry (including a broken symbolic link) exists at `path`.
    /// Unlike `FileManager.fileExists(atPath:)`, `lstat` returns `true` for dangling symlinks.
    public static func itemExistsOnDisk(atPath path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }

    internal static func readPOSIXPermissions(atPath path: String) -> Int? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        return Int(st.st_mode & 0o7777)
    }

    internal static func buildEntry(
        forResolvedItemURL itemURL: URL,
        logicalRoot: URL,
        resolvedRootPath: String,
        includeHidden: Bool,
        fileManager fm: FileManager = .default
    ) -> FileEntry? {
        let coreValues = try? itemURL.resourceValues(forKeys: coreResourceKeys)
        let typeValues = try? itemURL.resourceValues(forKeys: typeResourceKeys)

        var st = stat()
        let hasLstat = lstat(itemURL.path, &st) == 0

        let name = coreValues?.name ?? itemURL.lastPathComponent
        let isHidden = (coreValues?.isHidden ?? false) || name.hasPrefix(".")
        if !includeHidden && isHidden {
            return nil
        }

        let resolvedItemPath = FileEntry.standardize(itemURL).path
        let relativePath: String
        if resolvedItemPath.hasPrefix(resolvedRootPath + "/") {
            relativePath = String(resolvedItemPath.dropFirst(resolvedRootPath.count + 1))
        } else if resolvedRootPath == "/" && resolvedItemPath.hasPrefix("/") {
            relativePath = String(resolvedItemPath.dropFirst())
        } else {
            relativePath = name
        }

        let lstatIsSymlink = hasLstat && ((st.st_mode & S_IFMT) == S_IFLNK)
        let lstatIsDir = hasLstat && ((st.st_mode & S_IFMT) == S_IFDIR)
        let isSymlink = coreValues?.isSymbolicLink ?? lstatIsSymlink
        var isDir = coreValues?.isDirectory ?? lstatIsDir
        var isPackage = coreValues?.isPackage ?? false
        var symlinkTarget: String?
        var isBrokenSymlink = false
        if isSymlink {
            symlinkTarget = try? fm.destinationOfSymbolicLink(atPath: itemURL.path)
            var targetIsDir: ObjCBool = false
            let targetExists = fm.fileExists(atPath: itemURL.path, isDirectory: &targetIsDir)
            isBrokenSymlink = !targetExists
            if targetExists {
                let targetURL = itemURL.resolvingSymlinksInPath()
                if let targetValues = try? targetURL.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) {
                    isDir = targetValues.isDirectory ?? targetIsDir.boolValue
                    isPackage = targetValues.isPackage ?? false
                } else {
                    isDir = targetIsDir.boolValue
                }
            }
        }

        let logicalItemURL = logicalRoot.appendingPathComponent(relativePath)
        let fallbackSize: Int64? = hasLstat ? Int64(st.st_size) : nil
        let size: Int64? = (isDir && !isPackage) ? nil : (coreValues?.fileSize.map(Int64.init) ?? fallbackSize)
        let fallbackModDate: Date? = hasLstat ? Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec)) : nil
        let modDate = coreValues?.contentModificationDate ?? fallbackModDate
        let extType = isDir ? nil : UTType(filenameExtension: itemURL.pathExtension)
        let typeDesc = typeValues?.localizedTypeDescription
            ?? typeValues?.contentType?.localizedDescription
            ?? extType?.localizedDescription
            ?? (isDir ? "Folder" : "File")
        let perms: Int? = hasLstat ? Int(st.st_mode & 0o7777) : nil

        return FileEntry(
            url: logicalItemURL,
            name: name,
            isDirectory: isDir,
            isPackage: isPackage,
            isHidden: isHidden,
            isSymlink: isSymlink,
            symlinkTarget: symlinkTarget,
            isBrokenSymlink: isBrokenSymlink,
            size: size,
            modifiedDate: modDate,
            contentTypeDescription: typeDesc,
            posixPermissions: perms
        )
    }

    public static func listDirectory(
        _ url: URL,
        includeHidden: Bool = false,
        sortKey: FileSortKey = .name,
        ascending: Bool = true,
        foldersFirst: Bool = true
    ) throws -> [FileEntry] {
        let fm = FileManager.default
        let logicalDir = FileEntry.standardize(url)
        let resolvedDir = logicalDir.resolvingSymlinksInPath()
        let resolvedDirPath = FileEntry.standardize(resolvedDir).path
        let options: FileManager.DirectoryEnumerationOptions = includeHidden ? [] : [.skipsHiddenFiles]
        let items = try fm.contentsOfDirectory(
            at: resolvedDir,
            includingPropertiesForKeys: Array(resourceKeys),
            options: options
        )

        var entries: [FileEntry] = []
        entries.reserveCapacity(items.count)

        for itemURL in items {
            if let entry = buildEntry(
                forResolvedItemURL: itemURL,
                logicalRoot: logicalDir,
                resolvedRootPath: resolvedDirPath,
                includeHidden: includeHidden,
                fileManager: fm
            ) {
                entries.append(entry)
            }
        }

        return sortEntries(entries, sortKey: sortKey, ascending: ascending, foldersFirst: foldersFirst)
    }

    public static func searchRecursive(
        in rootURL: URL,
        query: String,
        includeHidden: Bool = false,
        maxResults: Int = 500,
        cancellation: SearchCancellationToken? = nil,
        isCancelled: @Sendable () -> Bool = { false }
    ) -> (entries: [FileEntry], reachedLimit: Bool) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, maxResults > 0 else {
            return ([], false)
        }
        let lowerQuery = trimmed.lowercased()
        let matchRelativePath = lowerQuery.contains("/")

        let fm = FileManager.default
        let logicalRoot = FileEntry.standardize(rootURL)
        let resolvedRoot = logicalRoot.resolvingSymlinksInPath()
        let resolvedRootPath = FileEntry.standardize(resolvedRoot).path
        let options: FileManager.DirectoryEnumerationOptions = includeHidden
            ? [.skipsPackageDescendants]
            : [.skipsPackageDescendants, .skipsHiddenFiles]

        guard let enumerator = fm.enumerator(
            at: resolvedRoot,
            includingPropertiesForKeys: Array(resourceKeys),
            options: options,
            errorHandler: { _, _ in true }
        ) else {
            return ([], false)
        }

        var results: [FileEntry] = []
        var reachedLimit = false
        var visited = 0

        func cancelledNow() -> Bool {
            if let cancellation, cancellation.isCancelled { return true }
            return isCancelled()
        }

        for case let itemURL as URL in enumerator {
            visited += 1
            if (visited == 1 || (visited & 15) == 0) && cancelledNow() {
                return ([], false)
            }

            let values = try? itemURL.resourceValues(forKeys: coreResourceKeys)
            let name = values?.name ?? itemURL.lastPathComponent
            let isHidden = (values?.isHidden ?? false) || name.hasPrefix(".")
            if !includeHidden && isHidden {
                continue
            }

            let resolvedItemPath = FileEntry.standardize(itemURL).path
            let relativePath: String
            if resolvedItemPath.hasPrefix(resolvedRootPath + "/") {
                relativePath = String(resolvedItemPath.dropFirst(resolvedRootPath.count + 1))
            } else if resolvedRootPath == "/" && resolvedItemPath.hasPrefix("/") {
                relativePath = String(resolvedItemPath.dropFirst())
            } else {
                relativePath = name
            }

            let matches = matchRelativePath
                ? relativePath.lowercased().contains(lowerQuery)
                : name.lowercased().contains(lowerQuery)
            guard matches else { continue }

            if let entry = buildEntry(
                forResolvedItemURL: itemURL,
                logicalRoot: logicalRoot,
                resolvedRootPath: resolvedRootPath,
                includeHidden: includeHidden,
                fileManager: fm
            ) {
                results.append(entry)
                if results.count >= maxResults {
                    reachedLimit = true
                    break
                }
            }
        }

        if cancelledNow() {
            return ([], false)
        }

        results.sort { lhs, rhs in
            let lName = lhs.name.lowercased()
            let rName = rhs.name.lowercased()
            let lExact = lName == lowerQuery
            let rExact = rName == lowerQuery
            if lExact != rExact { return lExact }
            let lPrefix = lName.hasPrefix(lowerQuery)
            let rPrefix = rName.hasPrefix(lowerQuery)
            if lPrefix != rPrefix { return lPrefix }
            let lDepth = lhs.id.split(separator: "/").count
            let rDepth = rhs.id.split(separator: "/").count
            if lDepth != rDepth { return lDepth < rDepth }
            let nameCmp = lhs.name.localizedStandardCompare(rhs.name)
            if nameCmp != .orderedSame { return nameCmp == .orderedAscending }
            return lhs.id.localizedStandardCompare(rhs.id) == .orderedAscending
        }

        return (results, reachedLimit)
    }

    public static func sortEntries(
        _ entries: [FileEntry],
        sortKey: FileSortKey,
        ascending: Bool,
        foldersFirst: Bool
    ) -> [FileEntry] {
        entries.sorted { lhs, rhs in
            if foldersFirst {
                let lhsFolder = lhs.isDirectory && !lhs.isPackage
                let rhsFolder = rhs.isDirectory && !rhs.isPackage
                if lhsFolder != rhsFolder {
                    return lhsFolder
                }
            }

            let comparison: ComparisonResult
            switch sortKey {
            case .name:
                comparison = lhs.name.localizedStandardCompare(rhs.name)
            case .modifiedDate:
                let lDate = lhs.modifiedDate ?? .distantPast
                let rDate = rhs.modifiedDate ?? .distantPast
                if lDate == rDate {
                    comparison = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    comparison = lDate < rDate ? .orderedAscending : .orderedDescending
                }
            case .size:
                let lSize = lhs.size ?? -1
                let rSize = rhs.size ?? -1
                if lSize == rSize {
                    comparison = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    comparison = lSize < rSize ? .orderedAscending : .orderedDescending
                }
            case .kind:
                let kindCmp = lhs.contentTypeDescription.localizedStandardCompare(rhs.contentTypeDescription)
                comparison = kindCmp == .orderedSame ? lhs.name.localizedStandardCompare(rhs.name) : kindCmp
            }

            if comparison == .orderedSame {
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            return ascending ? comparison == .orderedAscending : comparison == .orderedDescending
        }
    }

    public static func flattenTree(
        rootEntries: [FileEntry],
        childrenByPath: [String: [FileEntry]],
        expandedPaths: Set<String>,
        loadingPaths: Set<String>,
        errorByPath: [String: String] = [:],
        filterQuery: String = ""
    ) -> [VisibleTreeRow] {
        let query = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var rows: [VisibleTreeRow] = []

        func appendLevel(entries: [FileEntry], depth: Int, ancestorFlags: [Bool]) {
            let count = entries.count
            for (index, entry) in entries.enumerated() {
                let hasMore = index < (count - 1)
                let isExpanded = entry.isExpandable && expandedPaths.contains(entry.id)
                let isLoading = entry.isExpandable && loadingPaths.contains(entry.id)
                let folderError = entry.isExpandable ? errorByPath[entry.id] : nil

                if query.isEmpty {
                    rows.append(VisibleTreeRow(
                        entry: entry,
                        depth: depth,
                        isExpanded: isExpanded,
                        isLoading: isLoading,
                        ancestorHasMoreSiblings: ancestorFlags,
                        inlineError: folderError
                    ))
                    if isExpanded, let children = childrenByPath[entry.id] {
                        appendLevel(entries: children, depth: depth + 1, ancestorFlags: ancestorFlags + [hasMore])
                    }
                } else {
                    let matchesSelf = entry.name.lowercased().contains(query)
                    if isExpanded, let children = childrenByPath[entry.id] {
                        let startCount = rows.count
                        let placeholderIndex = rows.count
                        rows.append(VisibleTreeRow(
                            entry: entry,
                            depth: depth,
                            isExpanded: isExpanded,
                            isLoading: isLoading,
                            ancestorHasMoreSiblings: ancestorFlags,
                            inlineError: folderError
                        ))
                        appendLevel(entries: children, depth: depth + 1, ancestorFlags: ancestorFlags + [hasMore])
                        let addedChildren = rows.count > startCount + 1
                        if !matchesSelf && !addedChildren {
                            rows.remove(at: placeholderIndex)
                        }
                    } else if matchesSelf {
                        rows.append(VisibleTreeRow(
                            entry: entry,
                            depth: depth,
                            isExpanded: isExpanded,
                            isLoading: isLoading,
                            ancestorHasMoreSiblings: ancestorFlags,
                            inlineError: folderError
                        ))
                    }
                }
            }
        }

        appendLevel(entries: rootEntries, depth: 0, ancestorFlags: [])
        return rows
    }

    /// Returns only the expanded paths that are actually visible (i.e. every intermediate ancestor
    /// between `rootPath` and the folder is also expanded). Collapsed descendants are excluded so
    /// directory watchers are stopped for invisible subtrees.
    public static func visibleExpandedPaths(
        from expandedPaths: Set<String>,
        rootPath: String
    ) -> Set<String> {
        let stdRoot = FileEntry.standardize(URL(fileURLWithPath: rootPath)).path
        var visible = Set<String>()
        for path in expandedPaths {
            let stdPath = FileEntry.standardize(URL(fileURLWithPath: path)).path
            if stdPath == stdRoot {
                continue
            }
            guard stdRoot == "/" || stdPath.hasPrefix(stdRoot + "/") else {
                continue
            }
            var ancestor = URL(fileURLWithPath: stdPath).deletingLastPathComponent().path
            var allAncestorsExpanded = true
            while ancestor != stdRoot && ancestor.count > stdRoot.count {
                if !expandedPaths.contains(ancestor) {
                    allAncestorsExpanded = false
                    break
                }
                let next = URL(fileURLWithPath: ancestor).deletingLastPathComponent().path
                if next == ancestor { break }
                ancestor = next
            }
            if allAncestorsExpanded {
                visible.insert(stdPath)
            }
        }
        return visible
    }

    /// Resolves symlinks AND macOS Finder alias files (without prompting UI) so self/descendant
    /// destination checks catch symlink loops and alias targets cleanly.
    public static func resolveCanonicalTargetURL(_ url: URL) -> URL {
        var current = FileEntry.standardize(url)
        var visited = Set<String>()
        for _ in 0..<8 {
            let std = FileEntry.standardize(current)
            if !visited.insert(std.path).inserted { break }
            if let aliasTarget = try? URL(resolvingAliasFileAt: std, options: [.withoutUI, .withoutMounting]) {
                let resolvedAlias = FileEntry.standardize(aliasTarget.resolvingSymlinksInPath())
                if resolvedAlias.path != std.path {
                    current = resolvedAlias
                    continue
                }
            }
            let resolvedSym = FileEntry.standardize(std.resolvingSymlinksInPath())
            if resolvedSym.path == std.path {
                return resolvedSym
            }
            current = resolvedSym
        }
        return FileEntry.standardize(current.resolvingSymlinksInPath())
    }

    /// Returns `true` when `candidate` equals `ancestor` or lies beneath `ancestor`.
    public static func isPath(_ candidate: String, sameOrDescendantOf ancestor: String) -> Bool {
        if candidate == ancestor { return true }
        if ancestor == "/" { return candidate.hasPrefix("/") }
        return candidate.hasPrefix(ancestor + "/")
    }

    /// Deduplicates URLs and prunes children whose ancestor folder is also in the selection,
    /// checking both logical and resolved canonical paths.
    public static func pruneDescendantURLs(_ urls: [URL]) -> [URL] {
        var uniqueLogical: [URL] = []
        var seenLogical = Set<String>()
        for url in urls {
            let std = FileEntry.standardize(url)
            if seenLogical.insert(std.path).inserted {
                uniqueLogical.append(std)
            }
        }

        // Sort shallowest paths first so ancestors are accepted before descendants
        let sorted = uniqueLogical.sorted { lhs, rhs in
            let lDepth = lhs.pathComponents.count
            let rDepth = rhs.pathComponents.count
            if lDepth != rDepth { return lDepth < rDepth }
            return lhs.path < rhs.path
        }

        var kept: [(logical: URL, canonical: String)] = []
        for url in sorted {
            let canonical = resolveCanonicalTargetURL(url).path
            let coveredByAncestor = kept.contains { existing in
                isPath(url.path, sameOrDescendantOf: existing.logical.path)
                    || isPath(canonical, sameOrDescendantOf: existing.canonical)
            }
            if !coveredByAncestor {
                kept.append((url, canonical))
            }
        }
        return kept.map(\.logical)
    }

    /// Checks whether placing `source` inside `destinationDir` would move/copy a folder into itself
    /// or one of its descendants (including through symlinks or Finder aliases).
    public static func isSelfOrDescendantDestination(source: URL, destinationDir: URL) -> Bool {
        let stdSource = FileEntry.standardize(source)
        let stdDest = FileEntry.standardize(destinationDir)
        if isPath(stdDest.path, sameOrDescendantOf: stdSource.path) {
            return true
        }
        let canonicalSource = resolveCanonicalTargetURL(stdSource).path
        let canonicalDest = resolveCanonicalTargetURL(stdDest).path
        if isPath(canonicalDest, sameOrDescendantOf: canonicalSource) {
            return true
        }
        return false
    }

    public static func uniqueURL(forDesiredURL url: URL, fileManager: FileManager = .default) -> URL {
        if !itemExistsOnDisk(atPath: url.path) {
            return url
        }
        let parent = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let stem = ext.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        var counter = 2
        while counter < 10_000 {
            let candidateName = ext.isEmpty ? "\(stem) \(counter)" : "\(stem) \(counter).\(ext)"
            let candidate = parent.appendingPathComponent(candidateName)
            if !itemExistsOnDisk(atPath: candidate.path) {
                return candidate
            }
            counter += 1
        }
        return url
    }

    public static func validateName(_ raw: String, itemLabel: String = "Name") throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", !trimmed.contains("/"), !trimmed.contains(":") else {
            throw FileOperationError.invalidName(
                (trimmed == "." || trimmed == "..")
                    ? "\(itemLabel) cannot be “.” or “..”."
                    : "\(itemLabel) cannot be empty or contain “/” or “:”."
            )
        }
        return trimmed
    }

    @discardableResult
    public static func createFolder(in parent: URL, name: String) throws -> URL {
        let trimmed = try validateName(name, itemLabel: "Folder name")
        let target = parent.appendingPathComponent(trimmed, isDirectory: true)
        if FileManager.default.fileExists(atPath: target.path) {
            throw FileOperationError.destinationExists(trimmed)
        }
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        return FileEntry.standardize(target)
    }

    @discardableResult
    public static func createSymbolicLink(
        to target: URL,
        in destinationDir: URL,
        name: String? = nil,
        useRelativeTarget: Bool = false
    ) throws -> URL {
        let fm = FileManager.default
        let stdTarget = FileEntry.standardize(target)
        let stdDestDir = FileEntry.standardize(destinationDir)
        let desiredName: String
        if let name {
            desiredName = try validateName(name, itemLabel: "Link name")
        } else {
            desiredName = "\(stdTarget.lastPathComponent) symlink"
        }
        let linkURL = uniqueURL(forDesiredURL: stdDestDir.appendingPathComponent(desiredName), fileManager: fm)
        let destPath: String
        if useRelativeTarget {
            destPath = relativePath(of: stdTarget, to: stdDestDir)
        } else {
            destPath = stdTarget.path
        }
        try fm.createSymbolicLink(atPath: linkURL.path, withDestinationPath: destPath)
        return FileEntry.standardize(linkURL)
    }

    public static func relativePath(of url: URL, to baseDirectory: URL) -> String {
        let targetComponents = FileEntry.standardize(url).pathComponents
        let baseComponents = FileEntry.standardize(baseDirectory).pathComponents
        var common = 0
        while common < targetComponents.count && common < baseComponents.count && targetComponents[common] == baseComponents[common] {
            common += 1
        }
        let upCount = baseComponents.count - common
        var parts = Array(repeating: "..", count: max(0, upCount))
        parts.append(contentsOf: targetComponents[common...])
        if parts.isEmpty {
            return "."
        }
        return parts.joined(separator: "/")
    }

    @discardableResult
    public static func renameItem(at url: URL, to newName: String) throws -> URL {
        let trimmed = try validateName(newName, itemLabel: "Name")
        let stdSource = FileEntry.standardize(url)
        let target = stdSource.deletingLastPathComponent().appendingPathComponent(trimmed)
        if target.path == stdSource.path {
            return stdSource
        }
        let fm = FileManager.default
        let isCaseOnlyRename = target.deletingLastPathComponent().path == stdSource.deletingLastPathComponent().path
            && target.lastPathComponent.lowercased() == stdSource.lastPathComponent.lowercased()
        if !isCaseOnlyRename && itemExistsOnDisk(atPath: target.path) {
            throw FileOperationError.destinationExists(trimmed)
        }
        try fm.moveItem(at: stdSource, to: target)
        return FileEntry.standardize(target)
    }

    @discardableResult
    public static func copyItems(_ sources: [URL], to destinationDir: URL) throws -> [URL] {
        let fm = FileManager.default
        let stdDestDir = FileEntry.standardize(destinationDir)
        let pruned = pruneDescendantURLs(sources)

        // Preflight entire batch before any mutation
        for src in pruned {
            guard itemExistsOnDisk(atPath: src.path) else {
                throw FileOperationError.sourceMissing(src.lastPathComponent)
            }
            if isSelfOrDescendantDestination(source: src, destinationDir: stdDestDir) {
                throw FileOperationError.selfOrDescendantDestination(src.lastPathComponent)
            }
        }

        var results: [URL] = []
        for src in pruned {
            let desired = stdDestDir.appendingPathComponent(src.lastPathComponent)
            let dest = uniqueURL(forDesiredURL: desired, fileManager: fm)
            try fm.copyItem(at: src, to: dest)
            results.append(FileEntry.standardize(dest))
        }
        return results
    }

    @discardableResult
    public static func moveItems(_ sources: [URL], to destinationDir: URL) throws -> [URL] {
        let fm = FileManager.default
        let stdDestDir = FileEntry.standardize(destinationDir)
        let canonicalDestDir = resolveCanonicalTargetURL(stdDestDir)
        let pruned = pruneDescendantURLs(sources)

        // Preflight the entire batch BEFORE performing any filesystem mutation.
        var plannedMoves: [(source: URL, destination: URL, isNoOp: Bool)] = []
        var claimedDestNames = Set<String>()

        for src in pruned {
            guard itemExistsOnDisk(atPath: src.path) else {
                throw FileOperationError.sourceMissing(src.lastPathComponent)
            }
            let srcParentCanonical = resolveCanonicalTargetURL(src.deletingLastPathComponent()).path
            let isSameParent = src.deletingLastPathComponent().path == stdDestDir.path
                || srcParentCanonical == canonicalDestDir.path
            if isSameParent {
                plannedMoves.append((src, src, true))
                continue
            }
            if isSelfOrDescendantDestination(source: src, destinationDir: stdDestDir) {
                throw FileOperationError.selfOrDescendantDestination(src.lastPathComponent)
            }
            let nameKey = src.lastPathComponent.lowercased()
            if !claimedDestNames.insert(nameKey).inserted {
                throw FileOperationError.intraBatchCollision(src.lastPathComponent)
            }
            let desired = stdDestDir.appendingPathComponent(src.lastPathComponent)
            if itemExistsOnDisk(atPath: desired.path) {
                throw FileOperationError.destinationExists(src.lastPathComponent)
            }
            plannedMoves.append((src, FileEntry.standardize(desired), false))
        }

        // Execute after full preflight succeeds
        var results: [URL] = []
        for move in plannedMoves {
            if move.isNoOp {
                results.append(move.source)
                continue
            }
            try fm.moveItem(at: move.source, to: move.destination)
            results.append(move.destination)
        }
        return results
    }

    @discardableResult
    public static func duplicateItems(_ sources: [URL]) throws -> [URL] {
        let fm = FileManager.default
        let pruned = pruneDescendantURLs(sources)
        for src in pruned {
            guard itemExistsOnDisk(atPath: src.path) else {
                throw FileOperationError.sourceMissing(src.lastPathComponent)
            }
        }
        var created: [URL] = []
        for src in pruned {
            let parent = src.deletingLastPathComponent()
            let ext = src.pathExtension
            let stem = ext.isEmpty ? src.lastPathComponent : src.deletingPathExtension().lastPathComponent
            let baseCopyName = ext.isEmpty ? "\(stem) copy" : "\(stem) copy.\(ext)"
            let dest = uniqueURL(forDesiredURL: parent.appendingPathComponent(baseCopyName), fileManager: fm)
            try fm.copyItem(at: src, to: dest)
            created.append(FileEntry.standardize(dest))
        }
        return created
    }

    public static func trashItems(_ urls: [URL]) throws {
        let fm = FileManager.default
        let pruned = pruneDescendantURLs(urls)
        for url in pruned {
            try fm.trashItem(at: url, resultingItemURL: nil)
        }
    }

    public static func emptyTrash(
        trashURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
    ) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: trashURL.path) else { return }
        let contents = try fm.contentsOfDirectory(at: trashURL, includingPropertiesForKeys: nil, options: [])
        for item in contents {
            try fm.removeItem(at: item)
        }
    }

    public static func trashItemCount(
        trashURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
    ) -> Int {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: trashURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        return contents.count
    }

    public static func areOnSameVolume(_ lhs: URL, _ rhs: URL) -> Bool {
        let lv = (try? lhs.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        let rv = (try? rhs.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        if let lv, let rv {
            return lv.isEqual(rv)
        }
        return true
    }
}
