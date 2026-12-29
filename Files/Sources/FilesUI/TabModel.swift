import AppKit
import FilesCore
import Foundation
import SwiftUI

public enum TabLocation: Equatable, Sendable {
    case directory(URL)
    case network

    public var url: URL? {
        if case let .directory(url) = self { return url }
        return nil
    }

    public var isNetwork: Bool {
        if case .network = self { return true }
        return false
    }

    public func isTrash(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        guard let url else { return false }
        let trashPath = FileEntry.standardize(homeDirectory.appendingPathComponent(".Trash")).path
        return FileEntry.standardize(url).path == trashPath
    }

    public func title(bootVolumeName: String = "Macintosh HD", homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        switch self {
        case .network:
            return "Network"
        case let .directory(url):
            let std = FileEntry.standardize(url)
            if std.path == "/" { return bootVolumeName }
            let trashPath = FileEntry.standardize(homeDirectory.appendingPathComponent(".Trash")).path
            if std.path == trashPath { return "Trash" }
            let last = std.lastPathComponent
            return last.isEmpty ? std.path : last
        }
    }

    public func symbolName(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        switch self {
        case .network:
            return "network"
        case let .directory(url):
            let path = FileEntry.standardize(url).path
            let homePath = FileEntry.standardize(homeDirectory).path
            if path == "/" { return "internaldrive" }
            if path == homePath + "/.Trash" { return "trash" }
            if path == homePath { return "house" }
            if path.contains("com~apple~CloudDocs") { return "icloud" }
            if path.contains("/CloudStorage/") { return "cloud" }
            return "folder"
        }
    }

    public var snapshot: TabLocationSnapshot {
        switch self {
        case .network: return .network
        case let .directory(url): return .directory(url)
        }
    }

    public static func fromSnapshot(_ snap: TabLocationSnapshot) -> TabLocation {
        switch snap.kind {
        case .network:
            return .network
        case .directory:
            let path = snap.path ?? FileManager.default.homeDirectoryForCurrentUser.path
            return .directory(FileEntry.standardize(URL(fileURLWithPath: path, isDirectory: true)))
        }
    }
}

@MainActor
@Observable
public final class TabModel: Identifiable {
    public let id: UUID
    public var location: TabLocation
    public private(set) var history: [TabLocation]
    public private(set) var historyIndex: Int

    public var rootEntries: [FileEntry] = []
    public var childrenByPath: [String: [FileEntry]] = [:]
    public var expandedPaths: Set<String> = []
    public var loadingPaths: Set<String> = []
    public var folderErrorsByPath: [String: String] = [:]
    public var visibleRows: [VisibleTreeRow] = []

    public var selectedIDs: Set<String> = []
    public var lastSelectedID: String?
    public var selectionAnchorID: String?
    public var scrollTargetID: String?
    public var scrollAnchor: UnitPoint?
    public var scrollTargetToken: Int = 0
    public var errorMessage: String?
    public var missingLocationInfo: MissingLocationInfo?
    public var isLoadingRoot = false
    public var isTransitioning = false
    public var isSearching = false
    public var searchResults: [FileEntry] = []
    public var searchReachedLimit = false
    public var gitSnapshot: GitDirectorySnapshot?
    public var volumeSpaceInfo: VolumeSpaceInfo?

    public var searchCriteria: FileSearchCriteria = FileSearchCriteria() {
        didSet {
            if searchCriteria != oldValue && !suppressSearchReschedule {
                scheduleSearch()
            }
        }
    }

    public var isSearchActive: Bool {
        searchCriteria.isActive
    }

    public var filterQuery: String {
        get { searchCriteria.filenameQuery }
        set {
            if searchCriteria.filenameQuery != newValue {
                searchCriteria.filenameQuery = newValue
            }
        }
    }

    /// True when the tab is not mid-navigation transition and has a valid loaded view.
    public var isActionable: Bool {
        !isTransitioning && errorMessage == nil && missingLocationInfo == nil && (!isLoadingRoot || !visibleRows.isEmpty)
    }

    @ObservationIgnored private weak var store: WorkspaceStore?
    @ObservationIgnored private weak var pane: PaneModel?
    @ObservationIgnored private var rootLoadGeneration: Int = 0
    @ObservationIgnored private var searchGeneration: Int = 0
    @ObservationIgnored private var rootLoadTask: Task<Void, Never>?
    @ObservationIgnored private var expandTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var activeSearchCancellation: SearchCancellationToken?
    @ObservationIgnored private var gitTask: Task<Void, Never>?
    @ObservationIgnored private var gitCancellation: SearchCancellationToken?
    @ObservationIgnored private var volumeSpaceTask: Task<Void, Never>?
    @ObservationIgnored private var pendingRestoreSelection: (ids: Set<String>, last: String?, anchor: String?, scrollID: String?)?
    @ObservationIgnored private var suppressSearchReschedule = false
    @ObservationIgnored private let watcher = DirectoryWatcher()

    public init(id: UUID = UUID(), location: TabLocation, store: WorkspaceStore?, pane: PaneModel? = nil) {
        self.id = id
        self.location = location
        self.history = [location]
        self.historyIndex = 0
        self.store = store
        self.pane = pane
        self.watcher.onChange = { [weak self] changedPaths in
            guard let self else { return }
            self.handleDirectoryChange(paths: changedPaths)
        }
    }

    public func attach(store: WorkspaceStore?, pane: PaneModel) {
        self.store = store
        self.pane = pane
    }

    public var canGoBack: Bool { historyIndex > 0 }
    public var canGoForward: Bool { historyIndex + 1 < history.count }

    public var selectedEntries: [FileEntry] {
        guard !isTransitioning else { return [] }
        return visibleRows.filter { selectedIDs.contains($0.id) }.map(\.entry)
    }

    public var selectedURLs: [URL] {
        selectedEntries.map(\.url)
    }

    /// Watches ONLY the active root directory and expanded descendants whose entire ancestor chain
    /// is also expanded, stopping file-descriptor watchers for collapsed subtrees.
    public var watchedPaths: Set<String> {
        guard case let .directory(url) = location else { return [] }
        let rootPath = FileEntry.standardize(url).path
        var paths = FileTreeService.visibleExpandedPaths(from: expandedPaths, rootPath: rootPath)
        paths.insert(rootPath)
        return paths
    }

    public func startInitialLoad() {
        reload()
    }

    public func navigate(to newLocation: TabLocation, recordHistory: Bool = true) {
        let normalized: TabLocation
        switch newLocation {
        case let .directory(url):
            normalized = .directory(FileEntry.standardize(url))
        case .network:
            normalized = .network
        }

        if recordHistory {
            if normalized != location {
                if historyIndex + 1 < history.count {
                    history.removeSubrange((historyIndex + 1)...)
                }
                history.append(normalized)
                historyIndex = history.count - 1
            }
        }

        // Cancel every in-flight operation for the previous directory immediately
        cancelInFlightTasks()

        location = normalized
        rootEntries = []
        visibleRows = []
        expandedPaths.removeAll()
        childrenByPath.removeAll()
        loadingPaths.removeAll()
        folderErrorsByPath.removeAll()
        selectedIDs.removeAll()
        lastSelectedID = nil
        selectionAnchorID = nil
        scrollTargetID = nil
        scrollAnchor = nil
        pendingRestoreSelection = nil
        errorMessage = nil
        missingLocationInfo = nil
        gitSnapshot = nil
        isSearching = false
        searchResults.removeAll()
        searchReachedLimit = false

        suppressSearchReschedule = true
        searchCriteria = FileSearchCriteria()
        suppressSearchReschedule = false

        isTransitioning = !normalized.isNetwork
        if case let .directory(dirURL) = normalized {
            store?.sessionCoordinator.recordRecentLocation(dirURL)
        }

        reload()
        store?.scheduleSessionSave()
    }

    public func goBack() {
        guard canGoBack else { return }
        historyIndex -= 1
        navigate(to: history[historyIndex], recordHistory: false)
    }

    public func goForward() {
        guard canGoForward else { return }
        historyIndex += 1
        navigate(to: history[historyIndex], recordHistory: false)
    }

    public func revealParent() {
        guard case let .directory(url) = location else { return }
        let parent = url.deletingLastPathComponent()
        if FileEntry.standardize(parent).path != FileEntry.standardize(url).path {
            navigate(to: .directory(parent))
        }
    }

    public func applySearchCriteria(_ criteria: FileSearchCriteria, immediate: Bool = true) {
        suppressSearchReschedule = true
        searchCriteria = criteria
        suppressSearchReschedule = false
        scheduleSearch(immediate: immediate)
    }

    public func clearSearch() {
        applySearchCriteria(FileSearchCriteria(), immediate: true)
    }

    public func reload(preferredRevealURLs: [URL]? = nil) {
        watcher.updateWatchedPaths(watchedPaths)
        switch location {
        case .network:
            cancelInFlightTasks()
            rootLoadGeneration += 1
            isLoadingRoot = false
            isTransitioning = false
            errorMessage = nil
            missingLocationInfo = nil
            rootEntries = []
            childrenByPath.removeAll()
            loadingPaths.removeAll()
            folderErrorsByPath.removeAll()
            visibleRows = []
            gitSnapshot = nil
            volumeSpaceInfo = nil
            store?.networkMonitor.startScanning()

        case let .directory(url):
            rootLoadTask?.cancel()
            let gen = rootLoadGeneration + 1
            rootLoadGeneration = gen
            isLoadingRoot = true
            errorMessage = nil
            missingLocationInfo = nil

            let includeHidden = pane?.showHiddenFiles ?? store?.showHiddenFiles ?? false
            let sortKey = pane?.sortKey ?? store?.sortKey ?? .name
            let ascending = pane?.sortAscending ?? store?.sortAscending ?? true
            let foldersFirst = pane?.foldersFirst ?? store?.foldersFirst ?? true
            let rootPath = FileEntry.standardize(url).path
            let currentVisibleExpanded = Array(FileTreeService.visibleExpandedPaths(from: expandedPaths, rootPath: rootPath))

            refreshGitStatusAsync(for: url, generation: gen)
            refreshVolumeSpaceAsync(for: url, generation: gen)

            rootLoadTask = Task { @MainActor [weak self] in
                let loaded = await Task.detached(priority: .userInitiated) { () -> (Result<[FileEntry], Error>, [String: [FileEntry]], [String: String], MissingLocationInfo?) in
                    let result = Result {
                        try FileTreeService.listDirectory(
                            url,
                            includeHidden: includeHidden,
                            sortKey: sortKey,
                            ascending: ascending,
                            foldersFirst: foldersFirst
                        )
                    }

                    var refreshedChildren: [String: [FileEntry]] = [:]
                    var childErrors: [String: String] = [:]
                    var missingInfo: MissingLocationInfo?

                    switch result {
                    case .success:
                        for path in currentVisibleExpanded {
                            if Task.isCancelled { break }
                            let childURL = URL(fileURLWithPath: path, isDirectory: true)
                            do {
                                refreshedChildren[path] = try FileTreeService.listDirectory(
                                    childURL,
                                    includeHidden: includeHidden,
                                    sortKey: sortKey,
                                    ascending: ascending,
                                    foldersFirst: foldersFirst
                                )
                            } catch {
                                childErrors[path] = error.localizedDescription
                            }
                        }
                    case let .failure(error):
                        missingInfo = MissingLocationInfo.diagnose(url: url, error: error)
                    }
                    return (result, refreshedChildren, childErrors, missingInfo)
                }.value

                guard !Task.isCancelled, let self, self.rootLoadGeneration == gen else { return }
                self.isLoadingRoot = false
                self.isTransitioning = false

                let (result, refreshedChildren, childErrors, missingInfo) = loaded
                switch result {
                case let .success(entries):
                    self.errorMessage = nil
                    self.missingLocationInfo = nil
                    self.rootEntries = entries
                    self.childrenByPath = refreshedChildren
                    self.folderErrorsByPath = childErrors
                    let validExpanded = Set(refreshedChildren.keys).union(Set(childErrors.keys))
                    self.expandedPaths = self.expandedPaths.intersection(validExpanded)

                    if let restore = self.pendingRestoreSelection {
                        self.selectedIDs = restore.ids
                        self.lastSelectedID = restore.last
                        self.selectionAnchorID = restore.anchor
                        self.pendingRestoreSelection = nil
                        self.recomputeVisibleRowsAndReconcileSelection()
                        if let scrollID = restore.scrollID, self.visibleRows.contains(where: { $0.id == scrollID }) {
                            self.requestScroll(to: scrollID, anchor: .top)
                        }
                    } else if let preferredRevealURLs, !preferredRevealURLs.isEmpty {
                        let preferredIDs = Set(preferredRevealURLs.map { FileEntry.standardize($0).path })
                        self.recomputeVisibleRowsAndReconcileSelection()
                        let matched = self.visibleRows.filter { preferredIDs.contains($0.id) }
                        if let first = matched.first {
                            self.selectedIDs = Set(matched.map(\.id))
                            self.selectionAnchorID = first.id
                            self.lastSelectedID = matched.last?.id ?? first.id
                            self.requestScroll(to: first.id)
                        }
                    } else {
                        self.recomputeVisibleRowsAndReconcileSelection()
                    }

                    self.watcher.updateWatchedPaths(self.watchedPaths)
                    if self.isSearchActive {
                        self.scheduleSearch(immediate: true)
                    }

                case let .failure(error):
                    self.rootEntries = []
                    self.childrenByPath.removeAll()
                    self.folderErrorsByPath.removeAll()
                    self.visibleRows = []
                    self.selectedIDs.removeAll()
                    self.lastSelectedID = nil
                    self.selectionAnchorID = nil
                    self.missingLocationInfo = missingInfo
                    self.errorMessage = missingInfo?.headline ?? error.localizedDescription
                }
            }
        }
    }

    public func toggleExpand(path: String) {
        guard isActionable else { return }
        if expandedPaths.contains(path) {
            collapse(path: path)
        } else {
            expand(path: path)
        }
    }

    public func expand(path: String) {
        guard !isTransitioning else { return }
        let stdPath = FileEntry.standardize(URL(fileURLWithPath: path)).path
        guard !expandedPaths.contains(stdPath) else { return }
        expandedPaths.insert(stdPath)
        loadingPaths.insert(stdPath)
        folderErrorsByPath.removeValue(forKey: stdPath)
        recomputeVisibleRowsAndReconcileSelection()
        watcher.updateWatchedPaths(watchedPaths)

        let includeHidden = pane?.showHiddenFiles ?? store?.showHiddenFiles ?? false
        let sortKey = pane?.sortKey ?? store?.sortKey ?? .name
        let ascending = pane?.sortAscending ?? store?.sortAscending ?? true
        let foldersFirst = pane?.foldersFirst ?? store?.foldersFirst ?? true
        let gen = rootLoadGeneration

        expandTasks[stdPath]?.cancel()
        expandTasks[stdPath] = Task { @MainActor [weak self] in
            let listedResult = await Task.detached(priority: .userInitiated) {
                Result {
                    try FileTreeService.listDirectory(
                        URL(fileURLWithPath: stdPath, isDirectory: true),
                        includeHidden: includeHidden,
                        sortKey: sortKey,
                        ascending: ascending,
                        foldersFirst: foldersFirst
                    )
                }
            }.value

            guard !Task.isCancelled, let self, self.rootLoadGeneration == gen else { return }
            self.expandTasks.removeValue(forKey: stdPath)
            self.loadingPaths.remove(stdPath)
            guard self.expandedPaths.contains(stdPath) else { return }

            switch listedResult {
            case let .success(listed):
                self.folderErrorsByPath.removeValue(forKey: stdPath)
                self.childrenByPath[stdPath] = listed
            case let .failure(error):
                self.childrenByPath.removeValue(forKey: stdPath)
                self.folderErrorsByPath[stdPath] = error.localizedDescription
            }
            self.recomputeVisibleRowsAndReconcileSelection()
            self.store?.scheduleSessionSave()
        }
    }

    public func retryExpand(path: String) {
        let stdPath = FileEntry.standardize(URL(fileURLWithPath: path)).path
        expandedPaths.remove(stdPath)
        folderErrorsByPath.removeValue(forKey: stdPath)
        expand(path: stdPath)
    }

    public func collapse(path: String) {
        guard !isTransitioning else { return }
        let stdPath = FileEntry.standardize(URL(fileURLWithPath: path)).path
        expandedPaths.remove(stdPath)
        loadingPaths.remove(stdPath)
        folderErrorsByPath.removeValue(forKey: stdPath)
        expandTasks.removeValue(forKey: stdPath)?.cancel()

        // Cancel any in-flight expand tasks under the collapsed subtree as well
        let prefix = stdPath == "/" ? "/" : (stdPath + "/")
        let childTaskKeys = expandTasks.keys.filter { $0.hasPrefix(prefix) }
        for key in childTaskKeys {
            expandTasks.removeValue(forKey: key)?.cancel()
            loadingPaths.remove(key)
        }

        recomputeVisibleRowsAndReconcileSelection()
        // Stops directory watchers for invisible collapsed descendants
        watcher.updateWatchedPaths(watchedPaths)
        store?.scheduleSessionSave()
    }

    public func reloadDirectory(path: String, preferredRevealURLs: [URL]? = nil) {
        let stdPath = FileEntry.standardize(URL(fileURLWithPath: path)).path
        if isSearchActive {
            scheduleSearch(immediate: true, preferredRevealURLs: preferredRevealURLs)
        }
        if case let .directory(url) = location, FileEntry.standardize(url).path == stdPath {
            reload(preferredRevealURLs: preferredRevealURLs)
            return
        }
        guard case let .directory(rootURL) = location else { return }
        let visibleExpanded = FileTreeService.visibleExpandedPaths(from: expandedPaths, rootPath: FileEntry.standardize(rootURL).path)
        guard visibleExpanded.contains(stdPath) else { return }

        let includeHidden = pane?.showHiddenFiles ?? store?.showHiddenFiles ?? false
        let sortKey = pane?.sortKey ?? store?.sortKey ?? .name
        let ascending = pane?.sortAscending ?? store?.sortAscending ?? true
        let foldersFirst = pane?.foldersFirst ?? store?.foldersFirst ?? true
        let gen = rootLoadGeneration

        expandTasks[stdPath]?.cancel()
        expandTasks[stdPath] = Task { @MainActor [weak self] in
            let listedResult = await Task.detached(priority: .userInitiated) {
                Result {
                    try FileTreeService.listDirectory(
                        URL(fileURLWithPath: stdPath, isDirectory: true),
                        includeHidden: includeHidden,
                        sortKey: sortKey,
                        ascending: ascending,
                        foldersFirst: foldersFirst
                    )
                }
            }.value

            guard !Task.isCancelled, let self, self.rootLoadGeneration == gen else { return }
            self.expandTasks.removeValue(forKey: stdPath)
            switch listedResult {
            case let .success(listed):
                self.folderErrorsByPath.removeValue(forKey: stdPath)
                self.childrenByPath[stdPath] = listed
            case let .failure(error):
                self.folderErrorsByPath[stdPath] = error.localizedDescription
            }
            self.recomputeVisibleRowsAndReconcileSelection()
            if let preferredRevealURLs, !preferredRevealURLs.isEmpty {
                let ids = Set(preferredRevealURLs.map { FileEntry.standardize($0).path })
                if let first = self.visibleRows.first(where: { ids.contains($0.id) }) {
                    self.selectAndReveal(id: first.id)
                }
            }
        }
    }

    /// Scoped refresh handler invoked after file operations affect specific directories.
    /// Ensures search views ALWAYS refresh (even for nested unexpanded folders) and directory views
    /// only reload affected visible directories.
    public func refreshForAffectedDirectories(_ affectedPaths: Set<String>, preferredRevealURLs: [URL]? = nil) {
        guard case let .directory(rootURL) = location else { return }
        let stdRootPath = FileEntry.standardize(rootURL).path

        if isSearchActive {
            let affectsSearchRoot = affectedPaths.contains { path in
                FileTreeService.isPath(path, sameOrDescendantOf: stdRootPath)
                    || FileTreeService.isPath(stdRootPath, sameOrDescendantOf: path)
            }
            if affectsSearchRoot {
                scheduleSearch(immediate: true, preferredRevealURLs: preferredRevealURLs)
            }
        }

        if affectedPaths.contains(stdRootPath) {
            reload(preferredRevealURLs: preferredRevealURLs)
            return
        }

        let visibleExpanded = FileTreeService.visibleExpandedPaths(from: expandedPaths, rootPath: stdRootPath)
        let matchingExpanded = affectedPaths.intersection(visibleExpanded)
        if !matchingExpanded.isEmpty {
            for dirPath in matchingExpanded {
                reloadDirectory(path: dirPath, preferredRevealURLs: preferredRevealURLs)
            }
            refreshGitStatusAsync(for: rootURL, generation: rootLoadGeneration)
            refreshVolumeSpaceAsync(for: rootURL, generation: rootLoadGeneration)
        } else if affectedPaths.contains(where: { FileTreeService.isPath($0, sameOrDescendantOf: stdRootPath) }) {
            // Even if the mutated subfolder wasn't expanded, git status & volume space may have changed
            refreshGitStatusAsync(for: rootURL, generation: rootLoadGeneration)
            refreshVolumeSpaceAsync(for: rootURL, generation: rootLoadGeneration)
        }
    }

    public func applySort(sortKey: FileSortKey, ascending: Bool, foldersFirst: Bool) {
        rootEntries = FileTreeService.sortEntries(rootEntries, sortKey: sortKey, ascending: ascending, foldersFirst: foldersFirst)
        for key in childrenByPath.keys {
            if let items = childrenByPath[key] {
                childrenByPath[key] = FileTreeService.sortEntries(items, sortKey: sortKey, ascending: ascending, foldersFirst: foldersFirst)
            }
        }
        recomputeVisibleRowsAndReconcileSelection()
    }

    public func recomputeVisibleRows() {
        recomputeVisibleRowsAndReconcileSelection()
    }

    private func recomputeVisibleRowsAndReconcileSelection() {
        if isSearchActive {
            visibleRows = searchResults.map {
                VisibleTreeRow(
                    entry: $0,
                    depth: 0,
                    isExpanded: false,
                    isLoading: false,
                    ancestorHasMoreSiblings: []
                )
            }
        } else {
            visibleRows = FileTreeService.flattenTree(
                rootEntries: rootEntries,
                childrenByPath: childrenByPath,
                expandedPaths: expandedPaths,
                loadingPaths: loadingPaths,
                errorByPath: folderErrorsByPath
            )
        }

        let validIDs = Set(visibleRows.map(\.id))
        selectedIDs.formIntersection(validIDs)
        if let last = lastSelectedID, !validIDs.contains(last) {
            lastSelectedID = visibleRows.first(where: { selectedIDs.contains($0.id) })?.id
        }
        if let anchor = selectionAnchorID, !validIDs.contains(anchor) {
            selectionAnchorID = lastSelectedID
        }
    }

    public func scheduleSearch(immediate: Bool = false, preferredRevealURLs: [URL]? = nil) {
        activeSearchCancellation?.cancel()
        activeSearchCancellation = nil
        searchTask?.cancel()
        searchTask = nil

        let criteria = searchCriteria
        guard criteria.isActive else {
            searchGeneration += 1
            isSearching = false
            searchResults = []
            searchReachedLimit = false
            recomputeVisibleRowsAndReconcileSelection()
            return
        }
        guard case let .directory(rootURL) = location else {
            searchGeneration += 1
            isSearching = false
            searchResults = []
            searchReachedLimit = false
            recomputeVisibleRowsAndReconcileSelection()
            return
        }

        let gen = searchGeneration + 1
        searchGeneration = gen
        isSearching = true
        let includeHidden = pane?.showHiddenFiles ?? store?.showHiddenFiles ?? false
        let cancellation = SearchCancellationToken()
        activeSearchCancellation = cancellation
        let spotlight = store?.searchCoordinator.spotlightProvider ?? MDFindSpotlightProvider()

        searchTask = Task { @MainActor [weak self] in
            if !immediate {
                try? await Task.sleep(for: .milliseconds(120))
            }
            guard !Task.isCancelled, !cancellation.isCancelled, let self, self.searchGeneration == gen else {
                cancellation.cancel()
                return
            }

            let onBatch: @Sendable ([FileEntry]) -> Void = { [weak self] partial in
                guard !cancellation.isCancelled else { return }
                Task { @MainActor [weak self] in
                    guard let self, !cancellation.isCancelled, self.searchGeneration == gen else { return }
                    self.searchResults = partial
                    self.recomputeVisibleRowsAndReconcileSelection()
                }
            }

            let outcome = await withTaskCancellationHandler {
                await Task.detached(priority: .userInitiated) {
                    FileSearchService.search(
                        in: rootURL,
                        criteria: criteria,
                        includeHidden: includeHidden,
                        maxResults: 500,
                        cancellation: cancellation,
                        spotlightProvider: spotlight,
                        onProgressBatch: onBatch
                    )
                }.value
            } onCancel: {
                cancellation.cancel()
            }

            guard !Task.isCancelled, !cancellation.isCancelled, self.searchGeneration == gen else { return }
            self.isSearching = false
            self.searchResults = outcome.entries
            self.searchReachedLimit = outcome.reachedLimit
            self.recomputeVisibleRowsAndReconcileSelection()

            if let preferredRevealURLs, !preferredRevealURLs.isEmpty {
                let targetIDs = Set(preferredRevealURLs.map { FileEntry.standardize($0).path })
                let matched = self.visibleRows.filter { targetIDs.contains($0.id) }
                if let first = matched.first {
                    self.selectedIDs = Set(matched.map(\.id))
                    self.selectionAnchorID = first.id
                    self.lastSelectedID = matched.last?.id ?? first.id
                    self.requestScroll(to: first.id)
                }
            }
        }
    }

    public func select(id: String, extending: Bool, range: Bool) {
        guard !isTransitioning else { return }
        guard visibleRows.contains(where: { $0.id == id }) else { return }

        if range {
            let anchorID: String? = {
                if let a = selectionAnchorID, visibleRows.contains(where: { $0.id == a }) {
                    return a
                }
                if let last = lastSelectedID, visibleRows.contains(where: { $0.id == last }) {
                    return last
                }
                return visibleRows.first(where: { selectedIDs.contains($0.id) })?.id
            }()

            if let anchorID,
               let anchorIndex = visibleRows.firstIndex(where: { $0.id == anchorID }),
               let targetIndex = visibleRows.firstIndex(where: { $0.id == id }) {
                let low = min(anchorIndex, targetIndex)
                let high = max(anchorIndex, targetIndex)
                let rangeIDs = Set(visibleRows[low...high].map(\.id))
                if extending {
                    selectedIDs.formUnion(rangeIDs)
                } else {
                    selectedIDs = rangeIDs
                }
                selectionAnchorID = anchorID
                lastSelectedID = id
            } else {
                if extending {
                    selectedIDs.insert(id)
                } else {
                    selectedIDs = [id]
                }
                selectionAnchorID = id
                lastSelectedID = id
            }
        } else if extending {
            if selectedIDs.contains(id) {
                selectedIDs.remove(id)
            } else {
                selectedIDs.insert(id)
            }
            selectionAnchorID = id
            lastSelectedID = id
        } else {
            selectedIDs = [id]
            selectionAnchorID = id
            lastSelectedID = id
        }
        store?.scheduleSessionSave()
    }

    public func moveSelection(delta: Int, extending: Bool) {
        guard !isTransitioning else { return }
        guard !visibleRows.isEmpty, delta != 0 else { return }
        let currentIndex: Int? = {
            if let cur = lastSelectedID, let idx = visibleRows.firstIndex(where: { $0.id == cur }) {
                return idx
            }
            if let anchor = selectionAnchorID, let idx = visibleRows.firstIndex(where: { $0.id == anchor }) {
                return idx
            }
            return visibleRows.firstIndex(where: { selectedIDs.contains($0.id) })
        }()

        let targetIndex: Int
        if let currentIndex {
            targetIndex = min(max(0, currentIndex + delta), visibleRows.count - 1)
        } else {
            targetIndex = delta > 0 ? 0 : (visibleRows.count - 1)
        }
        let targetID = visibleRows[targetIndex].id

        if extending {
            let anchorID: String
            if let existingAnchor = selectionAnchorID, visibleRows.contains(where: { $0.id == existingAnchor }) {
                anchorID = existingAnchor
            } else if let currentIndex {
                anchorID = visibleRows[currentIndex].id
            } else {
                anchorID = targetID
            }

            if let anchorIndex = visibleRows.firstIndex(where: { $0.id == anchorID }) {
                let low = min(anchorIndex, targetIndex)
                let high = max(anchorIndex, targetIndex)
                selectedIDs = Set(visibleRows[low...high].map(\.id))
                selectionAnchorID = anchorID
                lastSelectedID = targetID
            } else {
                selectedIDs = [targetID]
                selectionAnchorID = targetID
                lastSelectedID = targetID
            }
        } else {
            selectedIDs = [targetID]
            selectionAnchorID = targetID
            lastSelectedID = targetID
        }

        requestScroll(to: targetID)
        store?.scheduleSessionSave()
    }

    public func selectAndReveal(id: String) {
        guard !isTransitioning else {
            pendingRestoreSelection = ([id], id, id, id)
            return
        }
        selectedIDs = [id]
        selectionAnchorID = id
        lastSelectedID = id
        requestScroll(to: id)
    }

    public func requestScroll(to id: String, anchor: UnitPoint? = nil) {
        scrollTargetID = id
        scrollAnchor = anchor
        scrollTargetToken &+= 1
    }

    public func selectAll() {
        guard !isTransitioning else { return }
        selectedIDs = Set(visibleRows.map(\.id))
        if let first = visibleRows.first?.id, let last = visibleRows.last?.id {
            selectionAnchorID = first
            lastSelectedID = last
        } else {
            selectionAnchorID = nil
            lastSelectedID = nil
        }
    }

    public func clearSelection() {
        selectedIDs.removeAll()
        lastSelectedID = nil
        selectionAnchorID = nil
    }

    public func captureSessionSnapshot() -> TabSessionSnapshot {
        let liveScrollAnchor = pane?.rowRegistry.topmostVisibleRowID() ?? scrollTargetID ?? lastSelectedID
        return TabSessionSnapshot(
            id: id,
            location: location.snapshot,
            expandedPaths: Array(expandedPaths).sorted(),
            scrollAnchorID: liveScrollAnchor,
            selectedIDs: Array(selectedIDs).sorted(),
            lastSelectedID: lastSelectedID,
            selectionAnchorID: selectionAnchorID
        )
    }

    public func restoreFromSnapshot(_ snapshot: TabSessionSnapshot) {
        cancelInFlightTasks()
        location = TabLocation.fromSnapshot(snapshot.location)
        history = [location]
        historyIndex = 0
        rootEntries = []
        visibleRows = []
        childrenByPath = [:]
        loadingPaths = []
        folderErrorsByPath = [:]
        expandedPaths = Set(snapshot.expandedPaths)
        pendingRestoreSelection = (
            ids: Set(snapshot.selectedIDs),
            last: snapshot.lastSelectedID,
            anchor: snapshot.selectionAnchorID,
            scrollID: snapshot.scrollAnchorID
        )
        isTransitioning = !location.isNetwork
        reload()
    }

    public func stopWatching() {
        cancelInFlightTasks()
        watcher.stopAll()
    }

    private func cancelInFlightTasks() {
        rootLoadTask?.cancel()
        rootLoadTask = nil
        for task in expandTasks.values {
            task.cancel()
        }
        expandTasks.removeAll()
        activeSearchCancellation?.cancel()
        activeSearchCancellation = nil
        searchTask?.cancel()
        searchTask = nil
        gitCancellation?.cancel()
        gitCancellation = nil
        gitTask?.cancel()
        gitTask = nil
        volumeSpaceTask?.cancel()
        volumeSpaceTask = nil
    }

    private func refreshGitStatusAsync(for url: URL, generation: Int) {
        gitCancellation?.cancel()
        gitTask?.cancel()
        let token = SearchCancellationToken()
        gitCancellation = token
        gitTask = Task { @MainActor [weak self] in
            let snapshot = await Task.detached(priority: .utility) {
                GitStatusService.inspect(directory: url, cancellation: token)
            }.value
            guard !Task.isCancelled, !token.isCancelled, let self, self.rootLoadGeneration == generation else { return }
            self.gitSnapshot = snapshot
        }
    }

    private func refreshVolumeSpaceAsync(for url: URL, generation: Int) {
        volumeSpaceTask?.cancel()
        volumeSpaceTask = Task { @MainActor [weak self] in
            let space = await Task.detached(priority: .utility) {
                FileInspectorService.volumeSpace(for: url)
            }.value
            guard !Task.isCancelled, let self, self.rootLoadGeneration == generation else { return }
            self.volumeSpaceInfo = space
        }
    }

    private func handleDirectoryChange(paths: Set<String>) {
        guard case let .directory(rootURL) = location else { return }
        let rootPath = FileEntry.standardize(rootURL).path
        if isSearchActive {
            scheduleSearch(immediate: true)
        }
        if paths.contains(rootPath) {
            reload()
            store?.sidebar.refreshTrashCount()
            return
        }
        let visibleExpanded = FileTreeService.visibleExpandedPaths(from: expandedPaths, rootPath: rootPath)
        for path in paths where visibleExpanded.contains(path) {
            reloadDirectory(path: path)
        }
        refreshGitStatusAsync(for: rootURL, generation: rootLoadGeneration)
        store?.sidebar.refreshTrashCount()
    }
}
