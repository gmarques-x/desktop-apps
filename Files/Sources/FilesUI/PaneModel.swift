import AppKit
import FilesCore
import Foundation
import SwiftUI

@MainActor
@Observable
public final class PaneModel: Identifiable {
    public let id: UUID
    public var tabs: [TabModel]
    public var activeTabID: UUID
    public var showHiddenFiles: Bool
    public var sortKey: FileSortKey
    public var sortAscending: Bool
    public var foldersFirst: Bool
    public var columnLayout: PaneColumnLayout

    // Path bar state
    public var isEditingPath = false
    public var pathDraft = "" {
        didSet {
            if pathDraft != oldValue && (pathError || pathErrorMessage != nil) {
                pathError = false
                pathErrorMessage = nil
            }
        }
    }
    public var pathError = false
    public var pathErrorMessage: String?
    public var copiedPathFeedback = false

    // Transient UI state (zero SwiftUI @State!)
    public var hoveredTabID: UUID?
    public var hoveredBreadcrumbID: String?
    public var hoveredRowID: String?
    public var isPathEmptySpaceHovered = false
    public var isHeaderDragHovered = false
    public var isCopyButtonHovered = false
    public var isBackButtonHovered = false
    public var isForwardButtonHovered = false
    public var isNewTabButtonHovered = false
    public var isClosePaneButtonHovered = false
    public var dropTargetFolderPath: String?
    public var dropTargetBreadcrumbID: String?
    public var dropTargetColumnID: FileColumnID?
    public var isDropTargetedOnPaneBackground = false
    public var renamingItemPath: String?
    public var renameDraft = ""
    public var draggingColumnID: FileColumnID?
    public var resizingColumnID: FileColumnID?
    public var resizingColumnStartWidth: Double = 0

    @ObservationIgnored private var feedbackTask: Task<Void, Never>?
    @ObservationIgnored private weak var store: WorkspaceStore?
    @ObservationIgnored public let rowRegistry = TreeRowFrameRegistry()

    public var isTextEditingInPane: Bool {
        isEditingPath || renamingItemPath != nil
    }

    public init(
        id: UUID = UUID(),
        initialLocation: TabLocation,
        store: WorkspaceStore?,
        showHiddenFiles: Bool = false,
        sortKey: FileSortKey = .name,
        sortAscending: Bool = true,
        foldersFirst: Bool = true,
        columnLayout: PaneColumnLayout = PaneColumnLayout()
    ) {
        self.id = id
        self.store = store
        self.showHiddenFiles = showHiddenFiles
        self.sortKey = sortKey
        self.sortAscending = sortAscending
        self.foldersFirst = foldersFirst
        self.columnLayout = columnLayout
        let firstTab = TabModel(location: initialLocation, store: store, pane: nil)
        self.tabs = [firstTab]
        self.activeTabID = firstTab.id
        firstTab.attach(store: store, pane: self)
    }

    public func attach(store: WorkspaceStore) {
        self.store = store
        for tab in tabs {
            tab.attach(store: store, pane: self)
        }
    }

    public var activeTab: TabModel {
        tabs.first(where: { $0.id == activeTabID }) ?? tabs[0]
    }

    public func addTab(location: TabLocation? = nil) {
        let target = location ?? activeTab.location
        let tab = TabModel(location: target, store: store, pane: self)
        tabs.append(tab)
        activeTabID = tab.id
        isEditingPath = false
        tab.startInitialLoad()
        store?.scheduleSessionSave()
    }

    public func selectTab(id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        activeTabID = id
        isEditingPath = false
        pathError = false
        pathErrorMessage = nil
        renamingItemPath = nil
        store?.scheduleSessionSave()
    }

    /// Returns `true` if the tab was closed; `false` if this was the last tab in the pane.
    @discardableResult
    public func closeTab(id: UUID) -> Bool {
        guard tabs.count > 1, let idx = tabs.firstIndex(where: { $0.id == id }) else {
            return false
        }
        let closing = tabs.remove(at: idx)
        closing.stopWatching()
        if activeTabID == id {
            let nextIdx = min(idx, tabs.count - 1)
            activeTabID = tabs[nextIdx].id
        }
        isEditingPath = false
        store?.scheduleSessionSave()
        return true
    }

    public func setSort(key: FileSortKey) {
        if sortKey == key {
            sortAscending.toggle()
        } else {
            sortKey = key
            sortAscending = (key == .modifiedDate || key == .size) ? false : true
        }
        for tab in tabs {
            tab.applySort(sortKey: sortKey, ascending: sortAscending, foldersFirst: foldersFirst)
        }
        store?.scheduleSessionSave()
    }

    public func toggleFoldersFirst() {
        foldersFirst.toggle()
        for tab in tabs {
            tab.applySort(sortKey: sortKey, ascending: sortAscending, foldersFirst: foldersFirst)
        }
        store?.scheduleSessionSave()
    }

    public func toggleColumn(_ id: FileColumnID) {
        columnLayout.toggleColumn(id)
        store?.scheduleSessionSave()
    }

    public func setColumnWidth(_ width: Double, for id: FileColumnID) {
        columnLayout.setWidth(width, for: id)
        store?.scheduleSessionSave()
    }

    public func moveColumn(id: FileColumnID, direction: Int) {
        columnLayout.moveColumn(id: id, direction: direction)
        store?.scheduleSessionSave()
    }

    public func moveColumn(id: FileColumnID, before targetID: FileColumnID) {
        columnLayout.moveColumn(id: id, before: targetID)
        store?.scheduleSessionSave()
    }

    public func resetColumns() {
        columnLayout.reset()
        store?.scheduleSessionSave()
    }

    public func beginPathEditing() {
        guard case let .directory(url) = activeTab.location else { return }
        pathDraft = FileEntry.standardize(url).path
        pathError = false
        pathErrorMessage = nil
        isEditingPath = true
    }

    public func commitPathEditing() {
        let trimmed = pathDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            pathError = true
            pathErrorMessage = "Enter a valid folder path."
            return
        }
        let currentURL = activeTab.location.url ?? FileManager.default.homeDirectoryForCurrentUser
        let resolved = PathResolver.resolve(input: trimmed, relativeTo: currentURL)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDir), isDir.boolValue {
            pathError = false
            pathErrorMessage = nil
            isEditingPath = false
            activeTab.navigate(to: .directory(resolved))
        } else {
            pathError = true
            pathErrorMessage = "Folder not found: “\(resolved.path)”"
        }
    }

    public func cancelPathEditing() {
        isEditingPath = false
        pathError = false
        pathErrorMessage = nil
    }

    public func copyActivePathToClipboard() {
        guard case let .directory(url) = activeTab.location else { return }
        let path = FileEntry.standardize(url).path
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(path, forType: .string)
        copiedPathFeedback = true
        feedbackTask?.cancel()
        feedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            self?.copiedPathFeedback = false
        }
    }

    public func beginRename(entry: FileEntry) {
        guard !activeTab.isTransitioning, !activeTab.isLoadingRoot else { return }
        renamingItemPath = entry.id
        renameDraft = entry.name
    }

    public func cancelRename() {
        renamingItemPath = nil
        renameDraft = ""
    }

    public func commitRename() {
        guard let targetPath = renamingItemPath else { return }
        let newName = renameDraft
        renamingItemPath = nil
        renameDraft = ""
        let targetURL = URL(fileURLWithPath: targetPath)
        guard !newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              newName != targetURL.lastPathComponent else {
            return
        }
        if let store {
            _ = store.operations.renameItem(at: targetURL, to: newName)
        } else {
            do {
                let renamed = try FileTreeService.renameItem(at: targetURL, to: newName)
                activeTab.refreshForAffectedDirectories(
                    [targetURL.deletingLastPathComponent().path],
                    preferredRevealURLs: [renamed]
                )
            } catch {
                // Standalone PaneModel without store
            }
        }
    }

    public func captureSessionSnapshot() -> PaneSessionSnapshot {
        PaneSessionSnapshot(
            id: id,
            tabs: tabs.map { $0.captureSessionSnapshot() },
            activeTabID: activeTabID,
            showHiddenFiles: showHiddenFiles,
            sortKey: sortKey,
            sortAscending: sortAscending,
            foldersFirst: foldersFirst,
            columnLayout: columnLayout
        )
    }

    public func stopAllWatchers() {
        for tab in tabs {
            tab.stopWatching()
        }
    }
}

@MainActor
@Observable
public final class PaneDragController {
    public private(set) var draggingPaneID: UUID?
    public private(set) var baseTree: SplitNode?
    public private(set) var baseRects: [UUID: CGRect] = [:]
    public var dragTranslation: CGSize = .zero
    public private(set) var hoveredTargetPaneID: UUID?

    public var isDragging: Bool {
        draggingPaneID != nil
    }

    public var previewTree: SplitNode? {
        guard let draggingPaneID, let baseTree else { return nil }
        guard let target = hoveredTargetPaneID, target != draggingPaneID else {
            return baseTree
        }
        return baseTree.swapping(draggingPaneID, target)
    }

    public init() {}

    public func startDrag(paneID: UUID, tree: SplitNode, rects: [UUID: CGRect]) {
        guard draggingPaneID == nil, tree.allPaneIDs.count > 1 else { return }
        draggingPaneID = paneID
        baseTree = tree
        baseRects = rects
        dragTranslation = .zero
        hoveredTargetPaneID = nil
        NSCursor.closedHand.push()
    }

    public func updateDrag(cursorInWorkspace: CGPoint, translation: CGSize) {
        guard let draggingPaneID else { return }
        dragTranslation = translation
        let target = SplitLayoutGeometry.hitTestPane(at: cursorInWorkspace, in: baseRects, excluding: draggingPaneID)
        if target != hoveredTargetPaneID {
            DotfilesMotion.withReducedMotion(
                DotfilesMotion.systemReduceMotion,
                animation: DotfilesMotion.springQuick
            ) {
                hoveredTargetPaneID = target
            }
        }
    }

    public func endDrag() -> SplitNode? {
        guard draggingPaneID != nil else { return nil }
        let finalTree = previewTree
        clearAfterCommit()
        return finalTree
    }

    public func clearAfterCommit() {
        guard draggingPaneID != nil else { return }
        NSCursor.pop()
        draggingPaneID = nil
        baseTree = nil
        baseRects = [:]
        dragTranslation = .zero
        hoveredTargetPaneID = nil
    }

    public func cancelDrag() {
        guard draggingPaneID != nil else { return }
        NSCursor.pop()
        draggingPaneID = nil
        baseTree = nil
        baseRects = [:]
        dragTranslation = .zero
        hoveredTargetPaneID = nil
    }
}
