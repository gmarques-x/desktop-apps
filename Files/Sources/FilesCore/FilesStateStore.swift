import Darwin
import Foundation

public struct SavedNetworkShare: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var address: String

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case address
    }

    public init(id: UUID = UUID(), name: String, address: String) {
        self.id = id
        self.address = Self.normalizeAddress(address)
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = trimmedName.isEmpty ? Self.derivedName(for: self.address) : trimmedName
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        let rawAddress = try container.decode(String.self, forKey: .address)
        let sanitized = Self.normalizeAddress(rawAddress)
        self.address = sanitized
        let rawName = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        let trimmedName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = trimmedName.isEmpty ? Self.derivedName(for: sanitized) : trimmedName
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(Self.normalizeAddress(address), forKey: .address)
    }

    public static func normalizeAddress(_ raw: String) -> String {
        NetworkShareAddress.stripEmbeddedCredentials(from: raw)
    }

    public static func derivedName(for address: String) -> String {
        let cleaned = normalizeAddress(address)
        guard let url = URL(string: cleaned) else { return cleaned }
        let pathComponent = url.lastPathComponent
        if !pathComponent.isEmpty && pathComponent != "/" {
            return pathComponent
        }
        return url.host ?? cleaned
    }
}

public struct FilesPersistedState: Codable, Equatable, Sendable {
    public var favorites: [FavoriteItem]
    public var savedNetworkShares: [SavedNetworkShare]
    public var showHiddenFiles: Bool
    public var sortKey: FileSortKey
    public var sortAscending: Bool
    public var foldersFirst: Bool
    public var sidebarVisible: Bool
    public var sidebarWidth: Double
    public var rowDensity: FileRowDensity
    public var inspectorVisible: Bool
    public var inspectorWidth: Double
    public var sidebarSectionOrder: [SidebarSectionID]
    public var collapsedSidebarSections: [SidebarSectionID]
    public var systemLocationOrder: [String]
    public var defaultColumns: [FileColumnConfig]
    public var recentLocations: [String]
    public var savedSearches: [SavedSearchItem]
    public var namedWorkspaces: [NamedWorkspaceSnapshot]
    public var lastSession: WorkspaceSessionSnapshot?

    enum CodingKeys: String, CodingKey {
        case favorites
        case savedNetworkShares
        case showHiddenFiles
        case sortKey
        case sortAscending
        case foldersFirst
        case sidebarVisible
        case sidebarWidth
        case rowDensity
        case inspectorVisible
        case inspectorWidth
        case sidebarSectionOrder
        case collapsedSidebarSections
        case systemLocationOrder
        case defaultColumns
        case recentLocations
        case savedSearches
        case namedWorkspaces
        case lastSession
    }

    public init(
        favorites: [FavoriteItem],
        savedNetworkShares: [SavedNetworkShare] = [],
        showHiddenFiles: Bool = false,
        sortKey: FileSortKey = .name,
        sortAscending: Bool = true,
        foldersFirst: Bool = true,
        sidebarVisible: Bool = true,
        sidebarWidth: Double = 220,
        rowDensity: FileRowDensity = .standard,
        inspectorVisible: Bool = false,
        inspectorWidth: Double = 280,
        sidebarSectionOrder: [SidebarSectionID] = SidebarSectionID.defaultOrder,
        collapsedSidebarSections: [SidebarSectionID] = [],
        systemLocationOrder: [String] = [],
        defaultColumns: [FileColumnConfig] = FileColumnConfig.defaults,
        recentLocations: [String] = [],
        savedSearches: [SavedSearchItem] = [],
        namedWorkspaces: [NamedWorkspaceSnapshot] = [],
        lastSession: WorkspaceSessionSnapshot? = nil
    ) {
        self.favorites = favorites
        self.savedNetworkShares = savedNetworkShares.map {
            SavedNetworkShare(id: $0.id, name: $0.name, address: $0.address)
        }
        self.showHiddenFiles = showHiddenFiles
        self.sortKey = sortKey
        self.sortAscending = sortAscending
        self.foldersFirst = foldersFirst
        self.sidebarVisible = sidebarVisible
        self.sidebarWidth = sidebarWidth
        self.rowDensity = rowDensity
        self.inspectorVisible = inspectorVisible
        self.inspectorWidth = inspectorWidth
        self.sidebarSectionOrder = Self.normalizeSectionOrder(sidebarSectionOrder)
        self.collapsedSidebarSections = collapsedSidebarSections
        self.systemLocationOrder = systemLocationOrder
        self.defaultColumns = PaneColumnLayout.normalized(defaultColumns)
        self.recentLocations = recentLocations
        self.savedSearches = savedSearches
        self.namedWorkspaces = namedWorkspaces
        self.lastSession = lastSession
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.favorites = try container.decodeIfPresent([FavoriteItem].self, forKey: .favorites) ?? []
        self.savedNetworkShares = try container.decodeIfPresent([SavedNetworkShare].self, forKey: .savedNetworkShares) ?? []
        self.showHiddenFiles = try container.decodeIfPresent(Bool.self, forKey: .showHiddenFiles) ?? false
        self.sortKey = try container.decodeIfPresent(FileSortKey.self, forKey: .sortKey) ?? .name
        self.sortAscending = try container.decodeIfPresent(Bool.self, forKey: .sortAscending) ?? true
        self.foldersFirst = try container.decodeIfPresent(Bool.self, forKey: .foldersFirst) ?? true
        self.sidebarVisible = try container.decodeIfPresent(Bool.self, forKey: .sidebarVisible) ?? true
        self.sidebarWidth = try container.decodeIfPresent(Double.self, forKey: .sidebarWidth) ?? 220
        self.rowDensity = try container.decodeIfPresent(FileRowDensity.self, forKey: .rowDensity) ?? .standard
        self.inspectorVisible = try container.decodeIfPresent(Bool.self, forKey: .inspectorVisible) ?? false
        self.inspectorWidth = try container.decodeIfPresent(Double.self, forKey: .inspectorWidth) ?? 280
        let decodedOrder = try container.decodeIfPresent([SidebarSectionID].self, forKey: .sidebarSectionOrder) ?? SidebarSectionID.defaultOrder
        self.sidebarSectionOrder = Self.normalizeSectionOrder(decodedOrder)
        self.collapsedSidebarSections = try container.decodeIfPresent([SidebarSectionID].self, forKey: .collapsedSidebarSections) ?? []
        self.systemLocationOrder = try container.decodeIfPresent([String].self, forKey: .systemLocationOrder) ?? []
        let decodedCols = try container.decodeIfPresent([FileColumnConfig].self, forKey: .defaultColumns) ?? FileColumnConfig.defaults
        self.defaultColumns = PaneColumnLayout.normalized(decodedCols)
        self.recentLocations = try container.decodeIfPresent([String].self, forKey: .recentLocations) ?? []
        self.savedSearches = try container.decodeIfPresent([SavedSearchItem].self, forKey: .savedSearches) ?? []
        self.namedWorkspaces = try container.decodeIfPresent([NamedWorkspaceSnapshot].self, forKey: .namedWorkspaces) ?? []
        self.lastSession = try container.decodeIfPresent(WorkspaceSessionSnapshot.self, forKey: .lastSession)
    }

    public static func normalizeSectionOrder(_ order: [SidebarSectionID]) -> [SidebarSectionID] {
        var result: [SidebarSectionID] = []
        var seen = Set<SidebarSectionID>()
        for section in order where seen.insert(section).inserted {
            result.append(section)
        }
        for section in SidebarSectionID.defaultOrder where seen.insert(section).inserted {
            result.append(section)
        }
        return result
    }

    public static func defaultFavorites(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> [FavoriteItem] {
        let candidates: [(url: URL, customName: String?)] = [
            (homeDirectory, nil),
            (homeDirectory.appendingPathComponent("Desktop"), "Desktop"),
            (homeDirectory.appendingPathComponent("Documents"), "Documents"),
            (homeDirectory.appendingPathComponent("Downloads"), "Downloads"),
            (URL(fileURLWithPath: "/Applications"), "Applications"),
            (homeDirectory.appendingPathComponent("Developer"), "Developer")
        ]
        var items: [FavoriteItem] = []
        for candidate in candidates {
            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: candidate.url.path, isDirectory: &isDir), isDir.boolValue {
                items.append(FavoriteItem(path: candidate.url.path, customName: candidate.customName))
            }
        }
        return items
    }

    public static func defaultState(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> FilesPersistedState {
        FilesPersistedState(favorites: defaultFavorites(homeDirectory: homeDirectory, fileManager: fileManager))
    }

    public mutating func addFavorite(url: URL, customName: String? = nil) -> Bool {
        let normalized = FavoriteItem.normalizePath(url.path)
        guard !favorites.contains(where: { FavoriteItem.normalizePath($0.path) == normalized }) else {
            return false
        }
        favorites.append(FavoriteItem(path: normalized, customName: customName))
        return true
    }

    public mutating func removeFavorite(id: UUID) {
        favorites.removeAll { $0.id == id }
    }

    public mutating func moveFavorite(id: UUID, before targetID: UUID?) {
        guard let sourceIndex = favorites.firstIndex(where: { $0.id == id }) else { return }
        let moved = favorites.remove(at: sourceIndex)
        guard let targetID, let targetIndex = favorites.firstIndex(where: { $0.id == targetID }) else {
            favorites.append(moved)
            return
        }
        favorites.insert(moved, at: targetIndex)
    }

    public mutating func moveFavorites(from offsets: IndexSet, to destination: Int) {
        let sortedOffsets = offsets.sorted()
        let moving = sortedOffsets.map { favorites[$0] }
        let removedBeforeDestination = sortedOffsets.filter { $0 < destination }.count
        for index in sortedOffsets.reversed() {
            favorites.remove(at: index)
        }
        let insertIndex = max(0, min(favorites.count, destination - removedBeforeDestination))
        favorites.insert(contentsOf: moving, at: insertIndex)
    }

    @discardableResult
    public mutating func addSavedNetworkShare(name: String, address: String) -> Bool {
        let normalized = SavedNetworkShare.normalizeAddress(address)
        guard !normalized.isEmpty else { return false }
        guard !savedNetworkShares.contains(where: { SavedNetworkShare.normalizeAddress($0.address).lowercased() == normalized.lowercased() }) else {
            return false
        }
        savedNetworkShares.append(SavedNetworkShare(name: name, address: normalized))
        return true
    }

    public mutating func removeSavedNetworkShare(id: UUID) {
        savedNetworkShares.removeAll { $0.id == id }
    }

    public mutating func recordRecentLocation(_ url: URL, limit: Int = 25) {
        let normalized = FileEntry.standardize(url).path
        recentLocations.removeAll { $0 == normalized }
        recentLocations.insert(normalized, at: 0)
        if recentLocations.count > limit {
            recentLocations = Array(recentLocations.prefix(limit))
        }
    }

    @discardableResult
    public mutating func saveNamedWorkspace(_ workspace: NamedWorkspaceSnapshot) -> Bool {
        guard !workspace.name.isEmpty else { return false }
        if let idx = namedWorkspaces.firstIndex(where: { $0.id == workspace.id || $0.name.lowercased() == workspace.name.lowercased() }) {
            namedWorkspaces[idx] = workspace
        } else {
            namedWorkspaces.append(workspace)
        }
        return true
    }

    public mutating func removeNamedWorkspace(id: UUID) {
        namedWorkspaces.removeAll { $0.id == id }
    }

    public mutating func saveSearch(_ item: SavedSearchItem) {
        if let idx = savedSearches.firstIndex(where: { $0.id == item.id }) {
            savedSearches[idx] = item
        } else {
            savedSearches.append(item)
        }
    }

    public mutating func removeSavedSearch(id: UUID) {
        savedSearches.removeAll { $0.id == id }
    }
}

public final class FilesStateStore: @unchecked Sendable {
    public static let didChangeNotification = Notification.Name("com.dotfiles.files.stateStoreDidChange")
    public static let stateFilePathUserInfoKey = "stateFilePath"
    public static let originTokenUserInfoKey = "originToken"

    private static let processLockRegistry = LockRegistry()

    private final class LockRegistry: @unchecked Sendable {
        private let guardLock = NSLock()
        private var locksByPath: [String: NSLock] = [:]

        func lock(for path: String) -> NSLock {
            guardLock.lock()
            defer { guardLock.unlock() }
            if let existing = locksByPath[path] {
                return existing
            }
            let created = NSLock()
            locksByPath[path] = created
            return created
        }
    }

    public let stateFileURL: URL

    public init(stateFileURL: URL = FilesStateStore.defaultStateFileURL()) {
        self.stateFileURL = FileEntry.standardize(stateFileURL)
    }

    public static func defaultStateFileURL(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        let configBase: URL
        if let raw = environment["XDG_CONFIG_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            configBase = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            configBase = homeDirectory.appendingPathComponent(".config", isDirectory: true)
        }
        return configBase
            .appendingPathComponent("files", isDirectory: true)
            .appendingPathComponent("state.json", isDirectory: false)
    }

    public func load(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> FilesPersistedState {
        let pathLock = Self.processLockRegistry.lock(for: stateFileURL.path)
        pathLock.lock()
        defer { pathLock.unlock() }
        return loadUnlocked(homeDirectory: homeDirectory, fileManager: fileManager)
    }

    private func loadUnlocked(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> FilesPersistedState {
        guard let data = try? Data(contentsOf: stateFileURL) else {
            return FilesPersistedState.defaultState(homeDirectory: homeDirectory, fileManager: fileManager)
        }
        guard let decoded = try? JSONDecoder().decode(FilesPersistedState.self, from: data) else {
            return FilesPersistedState.defaultState(homeDirectory: homeDirectory, fileManager: fileManager)
        }
        // If legacy state.json on disk contained embedded URL credentials, scrub them from disk immediately (best-effort)
        if Self.rawJSONContainsEmbeddedShareCredentials(data) {
            try? saveUnlocked(decoded)
        }
        return decoded
    }

    private static func rawJSONContainsEmbeddedShareCredentials(_ data: Data) -> Bool {
        guard let rawObject = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let shares = rawObject["savedNetworkShares"] as? [[String: Any]] else {
            return false
        }
        for share in shares {
            if let address = share["address"] as? String,
               NetworkShareAddress.hasEmbeddedCredentials(address) {
                return true
            }
        }
        return false
    }

    public func save(_ state: FilesPersistedState, originToken: UUID? = nil) throws {
        let pathLock = Self.processLockRegistry.lock(for: stateFileURL.path)
        pathLock.lock()
        do {
            try saveUnlocked(state)
            pathLock.unlock()
        } catch {
            pathLock.unlock()
            throw error
        }
        postDidChange(originToken: originToken)
    }

    /// Performs an atomic, locked read-modify-write against `stateFileURL` so multiple windows
    /// or `WorkspaceStore` instances sharing the same state file never clobber unrelated edits.
    @discardableResult
    public func update(
        originToken: UUID? = nil,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default,
        _ transform: (inout FilesPersistedState) -> Void
    ) throws -> FilesPersistedState {
        let pathLock = Self.processLockRegistry.lock(for: stateFileURL.path)
        pathLock.lock()

        let updated: FilesPersistedState
        do {
            let dir = stateFileURL.deletingLastPathComponent()
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)

            let lockURL = dir.appendingPathComponent(".state.lock")
            let lockFD = open(lockURL.path, O_CREAT | O_RDWR, 0o600)
            if lockFD >= 0 {
                flock(lockFD, LOCK_EX)
            }
            defer {
                if lockFD >= 0 {
                    flock(lockFD, LOCK_UN)
                    close(lockFD)
                }
            }

            if fileManager.fileExists(atPath: stateFileURL.path),
               let rawData = try? Data(contentsOf: stateFileURL),
               (try? JSONDecoder().decode(FilesPersistedState.self, from: rawData)) == nil {
                let backupURL = dir.appendingPathComponent("state.corrupt-\(Int(Date().timeIntervalSince1970)).json")
                try? fileManager.copyItem(at: stateFileURL, to: backupURL)
            }

            var current = loadUnlocked(homeDirectory: homeDirectory, fileManager: fileManager)
            transform(&current)
            try saveUnlocked(current)
            updated = current
        } catch {
            pathLock.unlock()
            throw error
        }

        // Release both process & file locks BEFORE posting NotificationCenter observers
        pathLock.unlock()
        postDidChange(originToken: originToken)
        return updated
    }

    private func saveUnlocked(_ state: FilesPersistedState) throws {
        let fm = FileManager.default
        let dir = stateFileURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)

        let tempURL = dir.appendingPathComponent(".state.\(UUID().uuidString).tmp")
        do {
            try data.write(to: tempURL, options: [.atomic])
            if fm.fileExists(atPath: stateFileURL.path) {
                _ = try fm.replaceItemAt(stateFileURL, withItemAt: tempURL)
            } else {
                try fm.moveItem(at: tempURL, to: stateFileURL)
            }
        } catch {
            try? fm.removeItem(at: tempURL)
            throw error
        }
    }

    private func postDidChange(originToken: UUID?) {
        var userInfo: [String: Any] = [Self.stateFilePathUserInfoKey: stateFileURL.path]
        if let originToken {
            userInfo[Self.originTokenUserInfoKey] = originToken
        }
        NotificationCenter.default.post(
            name: Self.didChangeNotification,
            object: nil,
            userInfo: userInfo
        )
    }
}
