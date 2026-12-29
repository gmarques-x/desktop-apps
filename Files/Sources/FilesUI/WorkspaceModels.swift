import AppKit
import EditorCore
import EditorUI
import FilesCore
import Foundation
import SwiftUI

@MainActor
public final class EmbeddedEditorSession: Identifiable {
    public let id = UUID()
    public let sourcePaneID: UUID
    public let targetDirectory: URL
    public let model: EmbeddedEditorModel
    public let previousZoomedPaneID: UUID?

    public init(
        sourcePaneID: UUID,
        targetDirectory: URL,
        model: EmbeddedEditorModel,
        previousZoomedPaneID: UUID?
    ) {
        self.sourcePaneID = sourcePaneID
        self.targetDirectory = targetDirectory
        self.model = model
        self.previousZoomedPaneID = previousZoomedPaneID
    }
}

@MainActor
@Observable
public final class WorkspaceStore {
    public var rootNode: SplitNode
    public var panes: [PaneModel]
    public var activePaneID: UUID
    public var zoomedPaneID: UUID?
    public var settlingPaneID: UUID?
    @ObservationIgnored private var settlingResetTask: Task<Void, Never>?
    @ObservationIgnored private var sessionSaveTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    public var embeddedEditorSession: EmbeddedEditorSession?
    public var isEmbeddedEditorFocused = false
    public var embeddedEditorSplitRatio: Double = 0.5
    public var hoveredEmbeddedDivider = false
    public var isDraggingEmbeddedDivider = false
    public var activeEmbeddedDividerDragStartRatio: Double = 0.5

    // Modular coordinators separated out from WorkspaceStore
    public let preferences: WorkspacePreferencesCoordinator
    public let operations: FileOperationsCoordinator
    public let sessionCoordinator: WorkspaceSessionCoordinator
    public let searchCoordinator: SearchCoordinator
    public let commandPalette = CommandPaletteModel()

    public let sidebar: SidebarModel
    public let dragController = PaneDragController()
    public let networkMonitor = NetworkDiscoveryMonitor()

    public var sidebarVisible: Bool
    public var sidebarWidth: CGFloat
    public var inspectorVisible: Bool
    public var inspectorWidth: CGFloat
    public var rowDensity: FileRowDensity
    public var showHiddenFiles: Bool
    public var sortKey: FileSortKey
    public var sortAscending: Bool
    public var foldersFirst: Bool

    public var workspaceSize: CGSize = CGSize(width: 900, height: 600)

    // Transient UI state (zero SwiftUI @State!)
    public var hoveredTopBarButton: String?
    public var hoveredDividerID: UUID?
    public var activeDividerDragSplitID: UUID?
    public var activeDividerDragStartRatio: Double = 0.5
    public var isResizingSidebar = false
    public var sidebarResizeStartWidth: CGFloat = 220
    public var isResizingInspector = false
    public var inspectorResizeStartWidth: CGFloat = 280

    public var clipboardItems: [URL] = []
    public var clipboardIsCut = false

    public var alertErrorMessage: String?
    public var statusToastMessage: String?
    public var searchFocusTrigger: Int = 0
    public var newFolderPromptPaneID: UUID?
    public var newFolderDraft: String = "Untitled Folder"
    public var connectToServerPromptOpen = false
    public var connectToServerDraft = "smb://"
    public var mountShareNameDraft = ""
    public var mountShareUsernameDraft = ""
    public var mountSharePasswordDraft = ""
    public var mountShareUseGuest = false
    public var mountShareSaveBookmark = true
    public var mountShareRememberCredentials = false
    public var isMountingShare = false
    public var mountShareError: String?
    public var emptyTrashConfirmOpen = false

    // Phase 2, 4 & 5 observable sheet & inspector models (zero SwiftUI @State!)
    public let inspectorModel = PreviewInspectorModel()
    public var batchRenameModel: BatchRenameSheetModel?
    public var checksumModel: ChecksumSheetModel?
    public var compareModel: CompareSheetModel?
    public var bulkPermissionsModel: BulkPermissionsSheetModel?

    public let bootVolumeName: String
    @ObservationIgnored private let editorStateStore: EditorStateStore
    @ObservationIgnored public var onRequestQuickLook: (([URL]) -> Void)?
    @ObservationIgnored public var workspaceWindowFrameProvider: (() -> CGRect)?

    public init(
        initialLocation: URL? = nil,
        stateStore: FilesStateStore = FilesStateStore(),
        editorStateStore: EditorStateStore = EditorStateStore(),
        credentialStore: any NetworkCredentialStoring = KeychainNetworkCredentialStore(),
        trashHandler: any TrashHandling = SystemTrashHandler(),
        spotlightProvider: any SpotlightSearchProviding = MDFindSpotlightProvider(),
        restoreLastSession: Bool = false
    ) {
        self.editorStateStore = editorStateStore
        self.bootVolumeName = SystemLocationDiscovery.bootVolumeName()

        let prefs = WorkspacePreferencesCoordinator(stateStore: stateStore, credentialStore: credentialStore)
        self.preferences = prefs
        self.operations = FileOperationsCoordinator(trashHandler: trashHandler)

        let persisted = prefs.loadInitialState()
        self.sidebarVisible = persisted.sidebarVisible
        self.sidebarWidth = CGFloat(min(max(persisted.sidebarWidth, 170), 340))
        self.inspectorVisible = persisted.inspectorVisible
        self.inspectorWidth = CGFloat(min(max(persisted.inspectorWidth, 230), 420))
        self.rowDensity = persisted.rowDensity
        self.showHiddenFiles = persisted.showHiddenFiles
        self.sortKey = persisted.sortKey
        self.sortAscending = persisted.sortAscending
        self.foldersFirst = persisted.foldersFirst

        self.sessionCoordinator = WorkspaceSessionCoordinator(
            namedWorkspaces: persisted.namedWorkspaces,
            recentLocations: persisted.recentLocations,
            preferences: prefs
        )
        self.searchCoordinator = SearchCoordinator(
            savedSearches: persisted.savedSearches,
            spotlightProvider: spotlightProvider,
            preferences: prefs
        )

        let startURL = initialLocation ?? FileManager.default.homeDirectoryForCurrentUser
        let defaultCols = PaneColumnLayout(columns: persisted.defaultColumns)
        let firstPane = PaneModel(
            initialLocation: .directory(startURL),
            store: nil,
            showHiddenFiles: persisted.showHiddenFiles,
            sortKey: persisted.sortKey,
            sortAscending: persisted.sortAscending,
            foldersFirst: persisted.foldersFirst,
            columnLayout: defaultCols
        )
        self.panes = [firstPane]
        self.activePaneID = firstPane.id
        self.rootNode = .leaf(paneID: firstPane.id)
        self.sidebar = SidebarModel(
            favorites: persisted.favorites,
            savedNetworkShares: persisted.savedNetworkShares,
            sectionOrder: persisted.sidebarSectionOrder,
            collapsedSections: Set(persisted.collapsedSidebarSections),
            systemLocationOrder: persisted.systemLocationOrder,
            store: nil
        )

        firstPane.attach(store: self)
        self.sidebar.attach(store: self)

        wireCoordinators()

        if restoreLastSession, initialLocation == nil, let lastSession = persisted.lastSession, !lastSession.panes.isEmpty {
            restoreSession(lastSession)
        } else {
            firstPane.activeTab.startInitialLoad()
        }
    }

    private func wireCoordinators() {
        preferences.onExternalSharedStateChanged = { [weak self] latest in
            guard let self else { return }
            self.sidebar.syncFromSharedState(latest)
            self.sessionCoordinator.syncFromSharedState(latest)
            self.searchCoordinator.syncFromSharedState(latest)
            self.rowDensity = latest.rowDensity
        }

        operations.onDirectoriesMutated = { [weak self] affectedDirs, revealURLs in
            guard let self else { return }
            self.refreshTabsForAffectedDirectories(affectedDirs, preferredRevealURLs: revealURLs)
            self.sidebar.refreshTrashCount()
        }

        operations.onError = { [weak self] message in
            self?.alertErrorMessage = message
        }

        operations.onClipboardCleared = { [weak self] in
            self?.clipboardItems = FilesClipboard.shared.items
            self?.clipboardIsCut = FilesClipboard.shared.isCut
        }
    }

    public var activePane: PaneModel {
        panes.first(where: { $0.id == activePaneID }) ?? panes[0]
    }

    public var isZoomed: Bool {
        zoomedPaneID != nil && panes.count > 1
    }

    public var isQuadLayout: Bool {
        panes.count >= 4 && !isZoomed && embeddedEditorSession == nil
    }

    public var isModalOrOverlayActive: Bool {
        commandPalette.isPresented
            || newFolderPromptPaneID != nil
            || connectToServerPromptOpen
            || batchRenameModel != nil
            || checksumModel != nil
            || compareModel != nil
            || bulkPermissionsModel != nil
            || operations.activeConflict != nil
            || sessionCoordinator.saveWorkspaceSheetOpen
            || sessionCoordinator.renamingWorkspaceID != nil
            || searchCoordinator.saveSearchSheetOpen
            || emptyTrashConfirmOpen
    }

    public func isPaneVisible(_ paneID: UUID) -> Bool {
        if let session = embeddedEditorSession {
            return session.sourcePaneID == paneID
        }
        if isZoomed {
            return zoomedPaneID == paneID
        }
        return panes.contains { $0.id == paneID }
    }

    /// Authoritative guard preventing file commands (especially destructive ones) from firing
    /// during folder transitions, on hidden panes, while embedded editor is focused, or while editing text.
    public func canExecuteFileCommands(for paneID: UUID? = nil) -> Bool {
        guard !isEmbeddedEditorFocused, !isModalOrOverlayActive else { return false }
        let targetID = paneID ?? activePaneID
        guard isPaneVisible(targetID),
              let pane = panes.first(where: { $0.id == targetID }),
              !pane.isTextEditingInPane else {
            return false
        }
        let tab = pane.activeTab
        if tab.isTransitioning {
            return false
        }
        return tab.isActionable || (tab.isSearchActive && !tab.visibleRows.isEmpty)
    }

    public func showToast(_ message: String) {
        statusToastMessage = message
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(2200))
            guard !Task.isCancelled else { return }
            if self?.statusToastMessage == message {
                self?.statusToastMessage = nil
            }
        }
    }

    public func persistState() {
        let currentSidebarVisible = sidebarVisible
        let currentSidebarWidth = Double(sidebarWidth)
        let currentInspectorVisible = inspectorVisible
        let currentInspectorWidth = Double(inspectorWidth)
        let currentDensity = rowDensity
        let currentHidden = showHiddenFiles
        let currentSortKey = sortKey
        let currentSortAsc = sortAscending
        let currentFoldersFirst = foldersFirst
        preferences.updateSharedState { state in
            state.sidebarVisible = currentSidebarVisible
            state.sidebarWidth = currentSidebarWidth
            state.inspectorVisible = currentInspectorVisible
            state.inspectorWidth = currentInspectorWidth
            state.rowDensity = currentDensity
            state.showHiddenFiles = currentHidden
            state.sortKey = currentSortKey
            state.sortAscending = currentSortAsc
            state.foldersFirst = currentFoldersFirst
        }
    }

    // MARK: - Session Persistence & Named Workspaces

    public func captureSessionSnapshot() -> WorkspaceSessionSnapshot {
        WorkspaceSessionSnapshot(
            rootNode: rootNode,
            panes: panes.map { $0.captureSessionSnapshot() },
            activePaneID: activePaneID,
            zoomedPaneID: isZoomed ? zoomedPaneID : nil
        )
    }

    public func persistCurrentSessionNow() {
        sessionCoordinator.persistLastSession(captureSessionSnapshot())
    }

    public func scheduleSessionSave() {
        sessionSaveTask?.cancel()
        sessionSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, let self else { return }
            self.persistCurrentSessionNow()
        }
    }

    public func restoreSession(_ snapshot: WorkspaceSessionSnapshot) {
        guard !snapshot.panes.isEmpty else { return }
        for pane in panes {
            pane.stopAllWatchers()
        }
        embeddedEditorSession = nil
        isEmbeddedEditorFocused = false

        var restoredPanes: [PaneModel] = []
        for paneSnap in snapshot.panes {
            let firstLoc = paneSnap.tabs.first.map { TabLocation.fromSnapshot($0.location) }
                ?? .directory(FileManager.default.homeDirectoryForCurrentUser)
            let pane = PaneModel(
                id: paneSnap.id,
                initialLocation: firstLoc,
                store: self,
                showHiddenFiles: paneSnap.showHiddenFiles,
                sortKey: paneSnap.sortKey,
                sortAscending: paneSnap.sortAscending,
                foldersFirst: paneSnap.foldersFirst,
                columnLayout: paneSnap.columnLayout
            )
            if !paneSnap.tabs.isEmpty {
                var restoredTabs: [TabModel] = []
                for tabSnap in paneSnap.tabs {
                    let tab = TabModel(
                        id: tabSnap.id,
                        location: TabLocation.fromSnapshot(tabSnap.location),
                        store: self,
                        pane: pane
                    )
                    restoredTabs.append(tab)
                }
                pane.tabs = restoredTabs
                pane.activeTabID = restoredTabs.contains(where: { $0.id == paneSnap.activeTabID })
                    ? paneSnap.activeTabID
                    : restoredTabs[0].id
                for (tab, tabSnap) in zip(restoredTabs, paneSnap.tabs) {
                    tab.restoreFromSnapshot(tabSnap)
                }
            } else {
                pane.activeTab.startInitialLoad()
            }
            restoredPanes.append(pane)
        }

        let validIDs = Set(restoredPanes.map(\.id))
        let nodePaneIDs = Set(snapshot.rootNode.allPaneIDs)
        let effectiveRoot: SplitNode
        if nodePaneIDs == validIDs && !nodePaneIDs.isEmpty {
            effectiveRoot = snapshot.rootNode
        } else {
            effectiveRoot = .leaf(paneID: restoredPanes[0].id)
        }

        panes = restoredPanes
        rootNode = effectiveRoot
        activePaneID = validIDs.contains(snapshot.activePaneID) ? snapshot.activePaneID : restoredPanes[0].id
        if let zoomed = snapshot.zoomedPaneID, validIDs.contains(zoomed), restoredPanes.count > 1 {
            zoomedPaneID = zoomed
        } else {
            zoomedPaneID = nil
        }
        syncDefaultSortMirrorFromActivePane()
    }

    public func saveCurrentNamedWorkspace(name: String) {
        if let saved = sessionCoordinator.saveNamedWorkspace(name: name, session: captureSessionSnapshot()) {
            showToast("Saved workspace “\(saved.name)”")
        }
    }

    public func loadNamedWorkspace(id: UUID) {
        guard let ws = sessionCoordinator.namedWorkspaces.first(where: { $0.id == id }) else { return }
        restoreSession(ws.session)
        showToast("Loaded workspace “\(ws.name)”")
    }

    // MARK: - Pane Layout Operations

    public func currentLayout(in size: CGSize? = nil) -> SplitLayoutResult {
        let targetSize = size ?? workspaceSize
        return SplitLayoutGeometry.compute(
            node: rootNode,
            in: CGRect(origin: .zero, size: targetSize),
            gap: 6,
            zoomedPaneID: isZoomed ? zoomedPaneID : nil
        )
    }

    public func splitActivePane(axis: SplitAxis, location: TabLocation? = nil) {
        guard embeddedEditorSession == nil else { return }
        let sourcePane = activePane
        let newLocation = location ?? sourcePane.activeTab.location
        let newPane = PaneModel(
            initialLocation: newLocation,
            store: self,
            showHiddenFiles: sourcePane.showHiddenFiles,
            sortKey: sourcePane.sortKey,
            sortAscending: sourcePane.sortAscending,
            foldersFirst: sourcePane.foldersFirst,
            columnLayout: sourcePane.columnLayout
        )
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springStandard
        ) {
            zoomedPaneID = nil
            panes.append(newPane)
            rootNode = rootNode.splitting(paneID: sourcePane.id, axis: axis, newPaneID: newPane.id)
            activePaneID = newPane.id
        }
        newPane.activeTab.startInitialLoad()
        scheduleSessionSave()
    }

    public func activateQuadPane() {
        guard embeddedEditorSession == nil else { return }
        let source = activePane
        let cloneLocation = source.activeTab.location
        let existingOrdered = rootNode.allPaneIDs
        let quad = SplitNode.quadLayout(existingPaneIDs: existingOrdered)
        var newPanes: [PaneModel] = []
        for newID in quad.createdIDs {
            let pane = PaneModel(
                id: newID,
                initialLocation: cloneLocation,
                store: self,
                showHiddenFiles: source.showHiddenFiles,
                sortKey: source.sortKey,
                sortAscending: source.sortAscending,
                foldersFirst: source.foldersFirst,
                columnLayout: source.columnLayout
            )
            newPanes.append(pane)
        }
        let keptIDs = Set(quad.node.allPaneIDs)
        let removedPanes = panes.filter { !keptIDs.contains($0.id) }
        for removed in removedPanes {
            removed.stopAllWatchers()
        }

        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springStandard
        ) {
            zoomedPaneID = nil
            panes = panes.filter { keptIDs.contains($0.id) } + newPanes
            rootNode = quad.node
            if !keptIDs.contains(activePaneID), let first = panes.first {
                activePaneID = first.id
            }
        }
        for pane in newPanes {
            pane.activeTab.startInitialLoad()
        }
        scheduleSessionSave()
    }

    public func toggleZoomActivePane() {
        guard embeddedEditorSession == nil else { return }
        guard panes.count > 1 else {
            zoomedPaneID = nil
            return
        }
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springStandard
        ) {
            if zoomedPaneID == activePaneID {
                zoomedPaneID = nil
            } else {
                zoomedPaneID = activePaneID
            }
        }
        scheduleSessionSave()
    }

    public func restoreZoomIfNeeded() {
        guard zoomedPaneID != nil else { return }
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springStandard
        ) {
            zoomedPaneID = nil
        }
        scheduleSessionSave()
    }

    public func commitPaneSwap(_ newTree: SplitNode) {
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springQuick
        ) {
            rootNode = newTree
        }
        scheduleSessionSave()
    }

    public func finishPaneDrag() {
        guard let draggedID = dragController.draggingPaneID else { return }
        let finalTree = dragController.previewTree ?? rootNode
        settlingPaneID = draggedID
        settlingResetTask?.cancel()
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springQuick
        ) {
            rootNode = finalTree
            dragController.clearAfterCommit()
        }
        settlingResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            if self?.settlingPaneID == draggedID {
                self?.settlingPaneID = nil
            }
        }
        scheduleSessionSave()
    }

    public func focusAdjacentPane(direction: NavigationDirection) {
        guard !isZoomed, embeddedEditorSession == nil, panes.count > 1 else { return }
        let rects = currentLayout().paneRects
        if let target = SplitNode.adjacentPane(from: activePaneID, direction: direction, rects: rects) {
            activePaneID = target
            syncDefaultSortMirrorFromActivePane()
        }
    }

    public func closePane(id: UUID) {
        guard panes.count > 1, let nextTree = rootNode.removing(paneID: id) else { return }
        if let idx = panes.firstIndex(where: { $0.id == id }) {
            let removed = panes[idx]
            removed.stopAllWatchers()
            DotfilesMotion.withReducedMotion(
                DotfilesMotion.systemReduceMotion,
                animation: DotfilesMotion.springStandard
            ) {
                panes.remove(at: idx)
                rootNode = nextTree
                if zoomedPaneID == id || panes.count <= 1 {
                    zoomedPaneID = nil
                }
                if activePaneID == id {
                    activePaneID = nextTree.allPaneIDs.first ?? panes[0].id
                }
            }
            syncDefaultSortMirrorFromActivePane()
            scheduleSessionSave()
        }
    }

    public func closeActiveTabOrPane() {
        if activePane.closeTab(id: activePane.activeTabID) {
            return
        }
        if panes.count > 1 {
            closePane(id: activePaneID)
        }
    }

    // MARK: - Navigation & Settings

    public func openLocationInActivePane(_ location: TabLocation, newTab: Bool = false) {
        if newTab {
            activePane.addTab(location: location)
        } else {
            activePane.activeTab.navigate(to: location)
            activePane.isEditingPath = false
        }
    }

    public func toggleSidebar() {
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springStandard
        ) {
            sidebarVisible.toggle()
        }
        let next = sidebarVisible
        preferences.updateSharedState { state in
            state.sidebarVisible = next
        }
    }

    public func toggleInspector() {
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springStandard
        ) {
            inspectorVisible.toggle()
        }
        let next = inspectorVisible
        preferences.updateSharedState { state in
            state.inspectorVisible = next
        }
    }

    public func setRowDensity(_ density: FileRowDensity) {
        rowDensity = density
        preferences.updateSharedState { state in
            state.rowDensity = density
        }
    }

    public func toggleHiddenFiles() {
        let pane = activePane
        pane.showHiddenFiles.toggle()
        showHiddenFiles = pane.showHiddenFiles
        let next = pane.showHiddenFiles
        preferences.updateSharedState { state in
            state.showHiddenFiles = next
        }
        for tab in pane.tabs {
            tab.reload()
        }
        scheduleSessionSave()
    }

    /// Sets sorting on the active pane (per-pane sorting) and updates default sort preference atomically
    /// without clobbering favorites or bookmarks modified in sibling windows.
    public func setSort(key: FileSortKey, in pane: PaneModel? = nil) {
        let targetPane = pane ?? activePane
        targetPane.setSort(key: key)
        if targetPane.id == activePaneID {
            sortKey = targetPane.sortKey
            sortAscending = targetPane.sortAscending
        }
        let nextKey = targetPane.sortKey
        let nextAsc = targetPane.sortAscending
        preferences.updateSharedState { state in
            state.sortKey = nextKey
            state.sortAscending = nextAsc
        }
    }

    public func toggleFoldersFirst(in pane: PaneModel? = nil) {
        let targetPane = pane ?? activePane
        targetPane.toggleFoldersFirst()
        if targetPane.id == activePaneID {
            foldersFirst = targetPane.foldersFirst
        }
        let next = targetPane.foldersFirst
        preferences.updateSharedState { state in
            state.foldersFirst = next
        }
    }

    internal func syncDefaultSortMirrorFromActivePane() {
        let p = activePane
        sortKey = p.sortKey
        sortAscending = p.sortAscending
        foldersFirst = p.foldersFirst
        showHiddenFiles = p.showHiddenFiles
    }

    public func refreshTabsForAffectedDirectories(_ affectedDirs: Set<String>, preferredRevealURLs: [URL]? = nil) {
        for pane in panes {
            for tab in pane.tabs {
                let reveal = (pane.id == activePaneID && tab.id == pane.activeTabID) ? preferredRevealURLs : nil
                tab.refreshForAffectedDirectories(affectedDirs, preferredRevealURLs: reveal)
            }
        }
        if inspectorVisible {
            let needsInspectorRefresh = inspectorModel.targetURLs.contains { url in
                affectedDirs.contains(url.path) || affectedDirs.contains(url.deletingLastPathComponent().path)
            }
            if needsInspectorRefresh {
                inspectorModel.refreshCurrent()
            }
        }
    }

    public func reloadAllTabs() {
        for pane in panes {
            for tab in pane.tabs {
                tab.reload()
            }
        }
        sidebar.refreshDiscovery()
    }

    public func reloadActiveTab() {
        activePane.activeTab.reload()
        sidebar.refreshDiscovery()
    }

    public func focusSearch() {
        if isEmbeddedEditorFocused, let session = embeddedEditorSession {
            session.model.focusSearch()
            return
        }
        searchFocusTrigger &+= 1
    }

    public func focusEmbeddedEditor() {
        guard embeddedEditorSession != nil else { return }
        if !isEmbeddedEditorFocused {
            isEmbeddedEditorFocused = true
        }
    }

    public func focusFilesPane(id paneID: UUID) {
        guard isPaneVisible(paneID) else { return }
        if activePaneID != paneID {
            activePaneID = paneID
            syncDefaultSortMirrorFromActivePane()
        }
        if isEmbeddedEditorFocused {
            isEmbeddedEditorFocused = false
        }
    }

    public func adjustEmbeddedFontSize(delta: CGFloat) {
        guard isEmbeddedEditorFocused, let session = embeddedEditorSession else { return }
        session.model.adjustFontSize(delta: delta)
    }

    public func resetEmbeddedFontSize() {
        guard isEmbeddedEditorFocused, let session = embeddedEditorSession else { return }
        session.model.resetFontSize()
    }

    public func embeddedFindNext() {
        guard isEmbeddedEditorFocused, let session = embeddedEditorSession else { return }
        session.model.findNext()
    }

    public func embeddedFindPrevious() {
        guard isEmbeddedEditorFocused, let session = embeddedEditorSession else { return }
        session.model.findPrevious()
    }

    // MARK: - Embedded Editor Lifecycle

    public func openNewFileEditor(in directory: URL, sourcePaneID: UUID? = nil) {
        if let existing = embeddedEditorSession, existing.model.isDirty {
            existing.model.showUnsavedCloseConfirm = true
            return
        }
        let targetPaneID = sourcePaneID ?? activePaneID
        let previousZoom = embeddedEditorSession?.previousZoomedPaneID ?? zoomedPaneID
        let stdDir = FileEntry.standardize(directory)
        let model = EmbeddedEditorModel(
            targetDirectory: stdDir,
            existingFileURL: nil,
            defaultFilename: "untitled.txt",
            stateStore: editorStateStore
        )
        wireEmbeddedEditor(model, targetPaneID: targetPaneID)
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springStandard
        ) {
            embeddedEditorSession = EmbeddedEditorSession(
                sourcePaneID: targetPaneID,
                targetDirectory: stdDir,
                model: model,
                previousZoomedPaneID: previousZoom
            )
            isEmbeddedEditorFocused = true
            activePaneID = targetPaneID
        }
    }

    public func openExistingFileInEmbeddedEditor(url: URL, sourcePaneID: UUID? = nil) {
        if let existing = embeddedEditorSession, existing.model.isDirty {
            existing.model.showUnsavedCloseConfirm = true
            return
        }
        let targetPaneID = sourcePaneID ?? activePaneID
        let previousZoom = embeddedEditorSession?.previousZoomedPaneID ?? zoomedPaneID
        let stdFile = FileEntry.standardize(url)
        let stdDir = FileEntry.standardize(stdFile.deletingLastPathComponent())
        let model = EmbeddedEditorModel(
            targetDirectory: stdDir,
            existingFileURL: stdFile,
            stateStore: editorStateStore
        )
        wireEmbeddedEditor(model, targetPaneID: targetPaneID)
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springStandard
        ) {
            embeddedEditorSession = EmbeddedEditorSession(
                sourcePaneID: targetPaneID,
                targetDirectory: stdDir,
                model: model,
                previousZoomedPaneID: previousZoom
            )
            isEmbeddedEditorFocused = true
            activePaneID = targetPaneID
        }
    }

    public func closeEmbeddedEditor() {
        guard let session = embeddedEditorSession else { return }
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springStandard
        ) {
            embeddedEditorSession = nil
            isEmbeddedEditorFocused = false
            zoomedPaneID = session.previousZoomedPaneID
        }
    }

    private func wireEmbeddedEditor(_ model: EmbeddedEditorModel, targetPaneID: UUID) {
        model.onDidSave = { [weak self] savedURL in
            guard let self else { return }
            let parentPath = FileEntry.standardize(savedURL.deletingLastPathComponent()).path
            self.refreshTabsForAffectedDirectories([parentPath], preferredRevealURLs: [savedURL])
        }
        model.onRequestClose = { [weak self] in
            self?.closeEmbeddedEditor()
        }
    }

    public func shutdown() {
        sessionSaveTask?.cancel()
        persistCurrentSessionNow()
        inspectorModel.cancelTasks()
        checksumModel?.cancel()
        compareModel?.cancel()
        operations.cancelAllActiveJobs()
        preferences.stopObserving()
        networkMonitor.stopScanning()
        for pane in panes {
            pane.stopAllWatchers()
        }
    }
}
