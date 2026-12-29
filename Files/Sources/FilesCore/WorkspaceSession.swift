import Foundation

public enum FileRowDensity: String, Codable, CaseIterable, Sendable, Identifiable {
    case compact
    case standard
    case comfortable

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .compact: return "Compact"
        case .standard: return "Standard"
        case .comfortable: return "Comfortable"
        }
    }

    public var rowHeight: Double {
        switch self {
        case .compact: return 20
        case .standard: return 24
        case .comfortable: return 30
        }
    }

    public var searchRowHeight: Double {
        switch self {
        case .compact: return 34
        case .standard: return 38
        case .comfortable: return 44
        }
    }

    public var iconSize: Double {
        switch self {
        case .compact: return 13.5
        case .standard: return 15
        case .comfortable: return 17
        }
    }

    public var fontSize: Double {
        switch self {
        case .compact: return 11.5
        case .standard: return 12.5
        case .comfortable: return 13
        }
    }

    public var metadataFontSize: Double {
        switch self {
        case .compact: return 10.5
        case .standard: return 11
        case .comfortable: return 11.5
        }
    }
}

public enum SidebarSectionID: String, Codable, CaseIterable, Sendable, Identifiable {
    case favorites
    case cloudStorage
    case networkShares
    case savedSearches
    case workspaces
    case system

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .favorites: return "Favorites"
        case .cloudStorage: return "Cloud Storage"
        case .networkShares: return "Network Shares"
        case .savedSearches: return "Saved Searches"
        case .workspaces: return "Workspaces"
        case .system: return "System"
        }
    }

    public static let defaultOrder: [SidebarSectionID] = [
        .favorites,
        .cloudStorage,
        .networkShares,
        .savedSearches,
        .workspaces,
        .system
    ]
}

public enum FileColumnID: String, Codable, CaseIterable, Sendable, Identifiable {
    case name
    case modifiedDate
    case size
    case kind
    case permissions
    case gitStatus

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .name: return "Name"
        case .modifiedDate: return "Modified"
        case .size: return "Size"
        case .kind: return "Kind"
        case .permissions: return "Permissions"
        case .gitStatus: return "Git"
        }
    }

    public var sortKey: FileSortKey? {
        switch self {
        case .name: return .name
        case .modifiedDate: return .modifiedDate
        case .size: return .size
        case .kind: return .kind
        case .permissions, .gitStatus: return nil
        }
    }

    public var defaultWidth: Double {
        switch self {
        case .name: return 220
        case .modifiedDate: return 126
        case .size: return 78
        case .kind: return 110
        case .permissions: return 86
        case .gitStatus: return 54
        }
    }

    public var minWidth: Double {
        switch self {
        case .name: return 120
        case .modifiedDate: return 86
        case .size: return 58
        case .kind: return 72
        case .permissions: return 72
        case .gitStatus: return 42
        }
    }

    public var maxWidth: Double {
        switch self {
        case .name: return 800
        case .modifiedDate: return 240
        case .size: return 160
        case .kind: return 240
        case .permissions: return 150
        case .gitStatus: return 120
        }
    }
}

public struct FileColumnConfig: Codable, Equatable, Identifiable, Sendable {
    public let id: FileColumnID
    public var isVisible: Bool
    public var width: Double

    public init(id: FileColumnID, isVisible: Bool = true, width: Double? = nil) {
        self.id = id
        self.isVisible = (id == .name) ? true : isVisible
        let raw = width ?? id.defaultWidth
        self.width = min(max(raw, id.minWidth), id.maxWidth)
    }

    public static var defaults: [FileColumnConfig] {
        [
            FileColumnConfig(id: .name, isVisible: true),
            FileColumnConfig(id: .modifiedDate, isVisible: true),
            FileColumnConfig(id: .size, isVisible: true),
            FileColumnConfig(id: .kind, isVisible: false),
            FileColumnConfig(id: .permissions, isVisible: false),
            FileColumnConfig(id: .gitStatus, isVisible: false)
        ]
    }
}

public struct PaneColumnLayout: Codable, Equatable, Sendable {
    public var columns: [FileColumnConfig]

    public init(columns: [FileColumnConfig] = FileColumnConfig.defaults) {
        self.columns = Self.normalized(columns)
    }

    public static func normalized(_ raw: [FileColumnConfig]) -> [FileColumnConfig] {
        var result: [FileColumnConfig] = []
        var seen = Set<FileColumnID>()
        for col in raw {
            guard seen.insert(col.id).inserted else { continue }
            result.append(FileColumnConfig(id: col.id, isVisible: col.id == .name ? true : col.isVisible, width: col.width))
        }
        for id in FileColumnID.allCases where !seen.contains(id) {
            let defaultVisible = (id == .name || id == .modifiedDate || id == .size)
            result.append(FileColumnConfig(id: id, isVisible: defaultVisible))
        }
        return result
    }

    public mutating func toggleColumn(_ id: FileColumnID) {
        guard id != .name, let idx = columns.firstIndex(where: { $0.id == id }) else { return }
        columns[idx].isVisible.toggle()
    }

    public mutating func setWidth(_ width: Double, for id: FileColumnID) {
        guard let idx = columns.firstIndex(where: { $0.id == id }) else { return }
        columns[idx].width = min(max(width, id.minWidth), id.maxWidth)
    }

    public mutating func moveColumn(id: FileColumnID, direction: Int) {
        guard let idx = columns.firstIndex(where: { $0.id == id }) else { return }
        let target = idx + direction
        guard columns.indices.contains(target) else { return }
        let item = columns.remove(at: idx)
        columns.insert(item, at: target)
    }

    public mutating func moveColumn(id: FileColumnID, before targetID: FileColumnID) {
        guard id != targetID,
              let srcIdx = columns.firstIndex(where: { $0.id == id }),
              let dstIdx = columns.firstIndex(where: { $0.id == targetID }) else { return }
        let item = columns.remove(at: srcIdx)
        let adjustedDst = srcIdx < dstIdx ? dstIdx - 1 : dstIdx
        columns.insert(item, at: adjustedDst)
    }

    public mutating func reset() {
        columns = FileColumnConfig.defaults
    }

    /// Computes which secondary columns fit in the available pane width while guaranteeing
    /// the Name column retains healthy readability (especially in compact quad layouts at 780×480).
    public func effectiveVisibleColumns(forPaneWidth paneWidth: Double, isCompactQuad: Bool) -> [FileColumnConfig] {
        let enabled = columns.filter(\.isVisible)
        let minNameWidth: Double = isCompactQuad ? 155 : 170
        let chromePadding: Double = 24
        let budget = max(0, paneWidth - minNameWidth - chromePadding)

        // In compact quad mode when very narrow (< 320pt), prioritize Name + file space exclusively.
        if isCompactQuad && paneWidth < 320 {
            return enabled.filter { $0.id == .name }
        }

        var usedSecondary: Double = 0
        var chosen: [FileColumnConfig] = []
        for col in enabled {
            if col.id == .name {
                chosen.append(col)
                continue
            }
            if usedSecondary + col.width <= budget {
                usedSecondary += col.width
                chosen.append(col)
            }
        }
        return chosen
    }
}

public struct TabLocationSnapshot: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case directory
        case network
    }

    public let kind: Kind
    public let path: String?

    public init(kind: Kind, path: String? = nil) {
        self.kind = kind
        self.path = path
    }

    public static func directory(_ url: URL) -> TabLocationSnapshot {
        TabLocationSnapshot(kind: .directory, path: FileEntry.standardize(url).path)
    }

    public static let network = TabLocationSnapshot(kind: .network, path: nil)
}

public struct TabSessionSnapshot: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let location: TabLocationSnapshot
    public let expandedPaths: [String]
    public let scrollAnchorID: String?
    public let selectedIDs: [String]
    public let lastSelectedID: String?
    public let selectionAnchorID: String?

    public init(
        id: UUID = UUID(),
        location: TabLocationSnapshot,
        expandedPaths: [String] = [],
        scrollAnchorID: String? = nil,
        selectedIDs: [String] = [],
        lastSelectedID: String? = nil,
        selectionAnchorID: String? = nil
    ) {
        self.id = id
        self.location = location
        self.expandedPaths = expandedPaths
        self.scrollAnchorID = scrollAnchorID
        self.selectedIDs = selectedIDs
        self.lastSelectedID = lastSelectedID
        self.selectionAnchorID = selectionAnchorID
    }
}

public struct PaneSessionSnapshot: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let tabs: [TabSessionSnapshot]
    public let activeTabID: UUID
    public let showHiddenFiles: Bool
    public let sortKey: FileSortKey
    public let sortAscending: Bool
    public let foldersFirst: Bool
    public let columnLayout: PaneColumnLayout

    public init(
        id: UUID = UUID(),
        tabs: [TabSessionSnapshot],
        activeTabID: UUID,
        showHiddenFiles: Bool = false,
        sortKey: FileSortKey = .name,
        sortAscending: Bool = true,
        foldersFirst: Bool = true,
        columnLayout: PaneColumnLayout = PaneColumnLayout()
    ) {
        self.id = id
        self.tabs = tabs
        self.activeTabID = activeTabID
        self.showHiddenFiles = showHiddenFiles
        self.sortKey = sortKey
        self.sortAscending = sortAscending
        self.foldersFirst = foldersFirst
        self.columnLayout = columnLayout
    }
}

public struct WorkspaceSessionSnapshot: Codable, Equatable, Sendable {
    public let rootNode: SplitNode
    public let panes: [PaneSessionSnapshot]
    public let activePaneID: UUID
    public let zoomedPaneID: UUID?

    public init(
        rootNode: SplitNode,
        panes: [PaneSessionSnapshot],
        activePaneID: UUID,
        zoomedPaneID: UUID? = nil
    ) {
        self.rootNode = rootNode
        self.panes = panes
        self.activePaneID = activePaneID
        self.zoomedPaneID = zoomedPaneID
    }
}

public struct NamedWorkspaceSnapshot: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var updatedAt: Date
    public var session: WorkspaceSessionSnapshot

    public init(
        id: UUID = UUID(),
        name: String,
        updatedAt: Date = Date(),
        session: WorkspaceSessionSnapshot
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.updatedAt = updatedAt
        self.session = session
    }
}

public struct MissingLocationInfo: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        case missingVolume(volumeName: String)
        case missingDirectory
        case permissionDenied
    }

    public let requestedURL: URL
    public let reason: Reason
    public let fallbackAncestorURL: URL?

    public init(requestedURL: URL, reason: Reason, fallbackAncestorURL: URL?) {
        self.requestedURL = requestedURL
        self.reason = reason
        self.fallbackAncestorURL = fallbackAncestorURL
    }

    public var headline: String {
        switch reason {
        case let .missingVolume(volumeName):
            return "Volume “\(volumeName)” is not mounted."
        case .missingDirectory:
            return "Folder “\(requestedURL.lastPathComponent)” is unavailable."
        case .permissionDenied:
            return "macOS privacy settings blocked access to this folder."
        }
    }

    public var detail: String {
        switch reason {
        case let .missingVolume(volumeName):
            return "Reconnect “\(volumeName)” and click Retry, or navigate to another folder. Intended path: \(requestedURL.path)"
        case .missingDirectory:
            return "The folder may have been moved, renamed, or deleted: \(requestedURL.path)"
        case .permissionDenied:
            return "Allow Files in Privacy & Security → Files & Folders, or choose the folder below."
        }
    }

    public static func diagnose(
        url: URL,
        error: Error? = nil,
        fileManager: FileManager = .default
    ) -> MissingLocationInfo? {
        let std = FileEntry.standardize(url)
        let path = std.path

        if let error {
            let desc = error.localizedDescription
            if desc.localizedCaseInsensitiveContains("permission") || desc.localizedCaseInsensitiveContains("not permitted") {
                return MissingLocationInfo(
                    requestedURL: std,
                    reason: .permissionDenied,
                    fallbackAncestorURL: nearestExistingAncestor(for: std, fileManager: fileManager)
                )
            }
        }

        var isDir: ObjCBool = false
        if fileManager.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
            return nil
        }

        if path.hasPrefix("/Volumes/") {
            let remainder = String(path.dropFirst("/Volumes/".count))
            let volumeName = remainder.split(separator: "/").first.map(String.init) ?? ""
            if !volumeName.isEmpty {
                let volumeRoot = "/Volumes/\(volumeName)"
                if !fileManager.fileExists(atPath: volumeRoot) {
                    return MissingLocationInfo(
                        requestedURL: std,
                        reason: .missingVolume(volumeName: volumeName),
                        fallbackAncestorURL: URL(fileURLWithPath: "/Volumes", isDirectory: true)
                    )
                }
            }
        }

        return MissingLocationInfo(
            requestedURL: std,
            reason: .missingDirectory,
            fallbackAncestorURL: nearestExistingAncestor(for: std, fileManager: fileManager)
        )
    }

    public static func nearestExistingAncestor(for url: URL, fileManager: FileManager = .default) -> URL? {
        var current = FileEntry.standardize(url).deletingLastPathComponent()
        var guardCounter = 0
        while guardCounter < 64 {
            guardCounter += 1
            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: current.path, isDirectory: &isDir), isDir.boolValue {
                return current
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            current = parent
        }
        return nil
    }
}
