import AppKit
import EditorCore
import Foundation
import SwiftUI

@MainActor
@Observable
public final class EditorTabModel: Identifiable {
    public let id: UUID
    public var fileURL: URL?
    public let untitledNumber: Int
    public var text: String {
        didSet {
            if text != oldValue {
                lineCount = EditorTextMetrics.lineCount(in: text)
            }
        }
    }
    public var savedText: String
    public private(set) var lineCount: Int
    public var languageOverride: EditorLanguage?
    public var cursorLine: Int = 1
    public var cursorColumn: Int = 1
    public var searchMatchCount: Int = 0
    public var activeSearchMatchIndex: Int = 0
    public var editorFocusTrigger: Int = 0
    public var errorMessage: String?
    public var loadError: String?
    public var isLoading: Bool = false

    public var isReadOnly: Bool { loadError != nil }

    public init(
        id: UUID = UUID(),
        fileURL: URL? = nil,
        untitledNumber: Int = 1,
        text: String = "",
        loadError: String? = nil,
        isLoading: Bool = false
    ) {
        self.id = id
        self.fileURL = fileURL.map(EditorFileNode.standardize)
        self.untitledNumber = untitledNumber
        self.text = text
        self.savedText = text
        self.lineCount = EditorTextMetrics.lineCount(in: text)
        self.loadError = loadError
        self.isLoading = isLoading
    }

    public var isDirty: Bool {
        !isReadOnly && !isLoading && text != savedText
    }

    public var title: String {
        if let fileURL { return fileURL.lastPathComponent }
        return untitledNumber == 1 ? "Untitled" : "Untitled \(untitledNumber)"
    }

    public var effectiveLanguage: EditorLanguage {
        if let languageOverride { return languageOverride }
        let firstLine = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)
        return EditorLanguage.detect(for: fileURL, firstLine: firstLine)
    }

    public var isMarkdown: Bool {
        effectiveLanguage == .markdown
    }

    public var displayPath: String? {
        guard let fileURL else { return nil }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if fileURL.path.hasPrefix(home + "/") { return "~" + String(fileURL.path.dropFirst(home.count)) }
        return fileURL.path
    }

    public func applyLoadedContent(text: String, loadError: String?) {
        self.text = text
        self.savedText = text
        self.loadError = loadError
        self.isLoading = false
        self.lineCount = EditorTextMetrics.lineCount(in: text)
    }

    nonisolated public static func readFileSync(at url: URL) -> (text: String, loadError: String?) {
        do {
            let data = try Data(contentsOf: url)
            guard let decoded = String(data: data, encoding: .utf8) else {
                return (
                    "",
                    "“\(url.lastPathComponent)” is not valid UTF-8 and was opened in read-only mode."
                )
            }
            return (decoded, nil)
        } catch {
            return (
                "",
                "Could not read “\(url.lastPathComponent)”: \(error.localizedDescription) (read-only)."
            )
        }
    }
}

@MainActor
@Observable
public final class EditorPaneModel: Identifiable {
    public let id: UUID
    public var tabs: [EditorTabModel]
    public var activeTabID: UUID

    // Inline first-time save prompt state (zero @State)
    public var isPromptingFilename = false
    public var saveTargetDirectory: URL?
    public var saveFilenameDraft = "untitled.txt"
    public var saveError: String?

    // Transient UI state
    public var hoveredTabID: UUID?
    public var isNewTabButtonHovered = false
    public var isClosePaneButtonHovered = false
    public var isCopyButtonHovered = false
    public var copiedPathFeedback = false

    @ObservationIgnored private var feedbackTask: Task<Void, Never>?
    @ObservationIgnored private weak var store: EditorWorkspaceStore?

    public init(id: UUID = UUID(), initialTab: EditorTabModel, store: EditorWorkspaceStore?) {
        self.id = id
        self.tabs = [initialTab]
        self.activeTabID = initialTab.id
        self.store = store
    }

    public func attach(store: EditorWorkspaceStore) {
        self.store = store
    }

    public var activeTab: EditorTabModel {
        tabs.first(where: { $0.id == activeTabID }) ?? tabs[0]
    }

    public func addTab(_ tab: EditorTabModel) {
        tabs.append(tab)
        activeTabID = tab.id
        isPromptingFilename = false
        saveError = nil
    }

    public func selectTab(id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        store?.clearSidebarClickSwap()
        activeTabID = id
        isPromptingFilename = false
        saveError = nil
        store?.syncSidebarToActiveFile()
        store?.syncMarkdownPreviewIfNeeded()
    }

    @discardableResult
    public func closeTab(id: UUID) -> Bool {
        guard tabs.count > 1, let idx = tabs.firstIndex(where: { $0.id == id }) else { return false }
        tabs.remove(at: idx)
        if activeTabID == id {
            activeTabID = tabs[min(idx, tabs.count - 1)].id
        }
        isPromptingFilename = false
        store?.syncSidebarToActiveFile()
        store?.syncMarkdownPreviewIfNeeded()
        return true
    }

    public func beginInlineSave(in directory: URL, suggestedName: String) {
        saveTargetDirectory = EditorFileNode.standardize(directory)
        saveFilenameDraft = suggestedName
        saveError = nil
        isPromptingFilename = true
    }

    public func cancelInlineSave() {
        isPromptingFilename = false
        saveError = nil
    }

    public func copyActivePath() {
        guard let url = activeTab.fileURL else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(url.path, forType: .string)
        copiedPathFeedback = true
        feedbackTask?.cancel()
        feedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            self?.copiedPathFeedback = false
        }
    }
}

@MainActor
@Observable
public final class EditorDragController {
    public private(set) var draggingPaneID: UUID?
    public private(set) var baseTree: EditorSplitNode?
    public private(set) var baseRects: [UUID: CGRect] = [:]
    public var dragTranslation: CGSize = .zero
    public private(set) var hoveredTargetPaneID: UUID?

    public var isDragging: Bool { draggingPaneID != nil }

    public var previewTree: EditorSplitNode? {
        guard let draggingPaneID, let baseTree else { return nil }
        guard let target = hoveredTargetPaneID, target != draggingPaneID else { return baseTree }
        return baseTree.swapping(draggingPaneID, target)
    }

    public init() {}

    public func startDrag(paneID: UUID, tree: EditorSplitNode, rects: [UUID: CGRect]) {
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
        let target = EditorLayoutGeometry.hitTestPane(at: cursorInWorkspace, in: baseRects, excluding: draggingPaneID)
        if target != hoveredTargetPaneID {
            DotfilesMotion.withReducedMotion(
                DotfilesMotion.systemReduceMotion,
                animation: DotfilesMotion.springQuick
            ) {
                hoveredTargetPaneID = target
            }
        }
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
}

@MainActor
@Observable
public final class EditorSidebarModel {
    public var rootURL: URL
    public var rootEntries: [EditorFileNode] = []
    public var childrenByPath: [String: [EditorFileNode]] = [:]
    public var expandedPaths: Set<String> = []
    public var loadingPaths: Set<String> = []
    public var visibleRows: [EditorVisibleTreeRow] = []

    public var selectedFilePath: String?
    public var selectedFolderPath: String?
    public var selectedRowID: String?
    public var scrollToPath: String?
    public var showHiddenFiles: Bool
    public var hoveredRowID: String?
    public var isHiddenToggleHovered = false
    public var loadErrorMessage: String?

    @ObservationIgnored private var loadGeneration: Int = 0
    @ObservationIgnored private weak var store: EditorWorkspaceStore?
    @ObservationIgnored public let rowRegistry = EditorSidebarRowRegistry()

    public init(
        rootURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        showHiddenFiles: Bool = false,
        store: EditorWorkspaceStore?
    ) {
        self.rootURL = EditorFileNode.standardize(rootURL)
        self.showHiddenFiles = showHiddenFiles
        self.store = store
        self.selectedFolderPath = self.rootURL.path
        reloadRoot()
    }

    public func attach(store: EditorWorkspaceStore) {
        self.store = store
    }

    public func reloadRoot() {
        let gen = loadGeneration + 1
        loadGeneration = gen
        let root = rootURL
        let hidden = showHiddenFiles
        let expanded = Array(expandedPaths)

        Task.detached(priority: .userInitiated) {
            let rootResult = Result { try EditorFileTreeService.listDirectory(root, includeHidden: hidden) }
            var loadedChildren: [String: [EditorFileNode]] = [:]
            if case .success = rootResult {
                for path in expanded {
                    if let items = try? EditorFileTreeService.listDirectory(URL(fileURLWithPath: path, isDirectory: true), includeHidden: hidden) {
                        loadedChildren[path] = items
                    }
                }
            }
            await MainActor.run { [weak self] in
                guard let self, self.loadGeneration == gen else { return }
                switch rootResult {
                case let .success(rootItems):
                    self.loadErrorMessage = nil
                    self.rootEntries = rootItems
                    self.childrenByPath = loadedChildren
                    self.recomputeRows()
                case let .failure(error):
                    self.loadErrorMessage = error.localizedDescription
                    self.rootEntries = []
                    self.childrenByPath.removeAll()
                    self.recomputeRows()
                }
            }
        }
    }

    public func toggleExpand(path: String) {
        let std = EditorFileNode.standardize(URL(fileURLWithPath: path)).path
        if expandedPaths.contains(std) {
            expandedPaths.remove(std)
            loadingPaths.remove(std)
            recomputeRows()
            return
        }
        expandedPaths.insert(std)
        loadingPaths.insert(std)
        recomputeRows()

        let hidden = showHiddenFiles
        let gen = loadGeneration
        Task.detached(priority: .userInitiated) {
            let items = (try? EditorFileTreeService.listDirectory(URL(fileURLWithPath: std, isDirectory: true), includeHidden: hidden)) ?? []
            await MainActor.run { [weak self] in
                guard let self, self.loadGeneration == gen else { return }
                self.loadingPaths.remove(std)
                self.childrenByPath[std] = items
                self.recomputeRows()
            }
        }
    }

    public func reloadDirectory(path: String) {
        let std = EditorFileNode.standardize(URL(fileURLWithPath: path)).path
        if std == rootURL.path {
            reloadRoot()
            return
        }
        let hidden = showHiddenFiles
        let gen = loadGeneration
        Task.detached(priority: .userInitiated) {
            let items = (try? EditorFileTreeService.listDirectory(URL(fileURLWithPath: std, isDirectory: true), includeHidden: hidden)) ?? []
            await MainActor.run { [weak self] in
                guard let self, self.loadGeneration == gen else { return }
                self.childrenByPath[std] = items
                self.recomputeRows()
            }
        }
    }

    /// Expands all ancestor folders from `rootURL` down to `fileURL`, highlights the file,
    /// updates `selectedFolderPath` to its enclosing folder, and triggers scroll-to-row.
    public func revealFile(at url: URL) {
        let stdFile = EditorFileNode.standardize(url)
        let home = EditorFileNode.standardize(FileManager.default.homeDirectoryForCurrentUser)
        let desiredRoot: URL
        if stdFile.path == home.path || stdFile.path.hasPrefix(home.path + "/") {
            desiredRoot = home
        } else {
            desiredRoot = URL(fileURLWithPath: "/", isDirectory: true)
        }

        let rootChanged = (desiredRoot.path != rootURL.path)
        if rootChanged {
            rootURL = desiredRoot
            childrenByPath.removeAll()
            expandedPaths.removeAll()
        }

        let ancestors = EditorFileTreeService.ancestorPaths(from: rootURL, to: stdFile)
        for path in ancestors {
            expandedPaths.insert(path)
        }
        selectedFilePath = stdFile.path
        selectedRowID = stdFile.path
        selectedFolderPath = EditorFileNode.standardize(stdFile.deletingLastPathComponent()).path

        let gen = loadGeneration + 1
        loadGeneration = gen
        let root = rootURL
        let hidden = showHiddenFiles
        let needRoot = rootChanged || rootEntries.isEmpty
        let dirsToLoad = ancestors.filter { rootChanged || childrenByPath[$0] == nil }

        if !needRoot && dirsToLoad.isEmpty {
            recomputeRows()
            scrollToPath = stdFile.path
            return
        }

        Task.detached(priority: .userInitiated) {
            let loadedRoot = needRoot ? ((try? EditorFileTreeService.listDirectory(root, includeHidden: hidden)) ?? []) : nil
            var loaded: [String: [EditorFileNode]] = [:]
            for dir in dirsToLoad {
                if let items = try? EditorFileTreeService.listDirectory(URL(fileURLWithPath: dir, isDirectory: true), includeHidden: hidden) {
                    loaded[dir] = items
                }
            }
            await MainActor.run { [weak self] in
                guard let self, self.loadGeneration == gen else { return }
                if let loadedRoot {
                    self.rootEntries = loadedRoot
                }
                for (k, v) in loaded {
                    self.childrenByPath[k] = v
                }
                self.recomputeRows()
                self.scrollToPath = stdFile.path
            }
        }
    }

    public func toggleHiddenFiles() {
        showHiddenFiles.toggle()
        store?.persistState()
        reloadRoot()
    }

    public func recomputeRows() {
        visibleRows = EditorFileTreeService.flattenTree(
            rootEntries: rootEntries,
            childrenByPath: childrenByPath,
            expandedPaths: expandedPaths,
            loadingPaths: loadingPaths
        )
    }

    public func moveSelection(delta: Int) {
        guard !visibleRows.isEmpty else { return }
        let currentID = selectedRowID ?? selectedFilePath ?? selectedFolderPath
        let nextIndex: Int
        if let currentID, let idx = visibleRows.firstIndex(where: { $0.id == currentID }) {
            nextIndex = max(0, min(visibleRows.count - 1, idx + delta))
        } else {
            nextIndex = delta >= 0 ? 0 : visibleRows.count - 1
        }
        let row = visibleRows[nextIndex]
        selectedRowID = row.id
        if row.node.isExpandable {
            selectedFolderPath = row.id
        } else {
            selectedFilePath = row.id
            selectedFolderPath = EditorFileNode.standardize(row.node.url.deletingLastPathComponent()).path
        }
        scrollToPath = row.id
    }

    public func expandOrCollapseSelected(expand: Bool) {
        let currentID = selectedRowID ?? selectedFilePath ?? selectedFolderPath
        guard let currentID, let row = visibleRows.first(where: { $0.id == currentID }) else { return }
        if expand {
            if row.node.isExpandable && !row.isExpanded {
                toggleExpand(path: row.id)
            }
        } else {
            if row.node.isExpandable && row.isExpanded {
                toggleExpand(path: row.id)
            } else {
                let parentPath = EditorFileNode.standardize(row.node.url.deletingLastPathComponent()).path
                if parentPath != rootURL.path, visibleRows.contains(where: { $0.id == parentPath }) {
                    selectedRowID = parentPath
                    selectedFolderPath = parentPath
                    scrollToPath = parentPath
                }
            }
        }
    }

    public func selectRow(_ row: EditorVisibleTreeRow) {
        let node = row.node
        selectedRowID = row.id
        if node.isExpandable {
            selectedFolderPath = node.id
        } else {
            selectedFilePath = node.id
            selectedFolderPath = EditorFileNode.standardize(node.url.deletingLastPathComponent()).path
        }
    }

    public func handleSingleClick(on row: EditorVisibleTreeRow) {
        selectRow(row)
        if row.node.isExpandable {
            toggleExpand(path: row.node.id)
        } else {
            store?.previewFileFromSidebar(at: row.node.url, rowID: row.id)
        }
    }

    public func handleDoubleClick(on row: EditorVisibleTreeRow) {
        selectRow(row)
        guard !row.node.isExpandable else { return }
        store?.openFileFromSidebarDoubleClick(at: row.node.url, rowID: row.id)
    }

    public func activateSelectedRow() {
        let currentID = selectedRowID ?? selectedFilePath ?? selectedFolderPath
        guard let currentID, let row = visibleRows.first(where: { $0.id == currentID }) else { return }
        if row.node.isExpandable {
            selectedFolderPath = row.id
            toggleExpand(path: row.id)
        } else {
            selectRow(row)
            store?.openFileFromSidebarDoubleClick(at: row.node.url, rowID: row.id)
        }
    }
}

public enum EditorPendingCloseAction: Equatable, Sendable {
    case closeTab(tabID: UUID, paneID: UUID)
    case closePane(paneID: UUID)
    case closeOtherTabs(keepTabID: UUID, paneID: UUID)
    case activateQuadPane
}

public struct MarkdownPreviewSession: Equatable, Sendable {
    public let sourcePaneID: UUID
    public var previewTabID: UUID
    public let previousZoomedPaneID: UUID?

    public init(sourcePaneID: UUID, previewTabID: UUID, previousZoomedPaneID: UUID?) {
        self.sourcePaneID = sourcePaneID
        self.previewTabID = previewTabID
        self.previousZoomedPaneID = previousZoomedPaneID
    }
}

@MainActor
@Observable
public final class EditorWorkspaceStore {
    public static let largeFileThresholdBytes = 256 * 1024

    public var rootNode: EditorSplitNode
    public var panes: [EditorPaneModel]
    public var activePaneID: UUID {
        didSet {
            if activePaneID != oldValue {
                syncSidebarToActiveFile()
            }
        }
    }
    public var zoomedPaneID: UUID?
    public var settlingPaneID: UUID?

    public let sidebar: EditorSidebarModel
    public let dragController = EditorDragController()

    public var sidebarVisible: Bool
    public var sidebarWidth: CGFloat
    public var fontSize: CGFloat
    public var wordWrap: Bool
    public var openFilesInPanes: Bool
    public var isFindBarVisible: Bool = false
    public var searchQuery: String = "" {
        didSet {
            if searchQuery != oldValue, !panes.isEmpty {
                activePane.activeTab.activeSearchMatchIndex = 0
            }
        }
    }
    public var searchFocusTrigger: Int = 0
    public var isReplaceVisible: Bool = false
    public var replaceQuery: String = ""
    public var replaceFocusTrigger: Int = 0
    public var pendingCloseAction: EditorPendingCloseAction?

    public var shouldShowFindSubBar: Bool {
        !searchQuery.isEmpty || isReplaceVisible
    }

    public var workspaceSize: CGSize = CGSize(width: 900, height: 600)
    public var hoveredTopBarButton: String?
    public var hoveredDividerID: UUID?
    public var activeDividerDragSplitID: UUID?
    public var activeDividerDragStartRatio: Double = 0.5
    public var isResizingSidebar = false
    public var sidebarResizeStartWidth: CGFloat = 240
    public var alertErrorMessage: String?

    public var markdownPreviewSession: MarkdownPreviewSession?
    public var markdownPreviewSplitRatio: Double = 0.5
    public var hoveredMarkdownDivider: Bool = false
    public var isDraggingMarkdownDivider: Bool = false
    public var activeMarkdownDividerDragStartRatio: Double = 0.5

    @ObservationIgnored private let stateStore: EditorStateStore
    @ObservationIgnored private var untitledCounter: Int = 1
    @ObservationIgnored private var settlingResetTask: Task<Void, Never>?
    @ObservationIgnored private var lastSidebarClickSwap: SidebarClickSwapSnapshot?
    @ObservationIgnored public var workspaceWindowFrameProvider: (() -> CGRect)?

    private enum SidebarClickSwapSnapshot {
        case replacedTab(
            rowID: String,
            paneID: UUID,
            tabIndex: Int,
            displacedTab: EditorTabModel,
            replacedTabID: UUID,
            previousMarkdownPreviewSession: MarkdownPreviewSession?,
            timestamp: CFAbsoluteTime
        )
        case switchedPaneFromDirty(
            rowID: String,
            previousActivePaneID: UUID,
            targetPaneID: UUID,
            timestamp: CFAbsoluteTime
        )
    }

    public func clearSidebarClickSwap() {
        lastSidebarClickSwap = nil
    }

    public init(initialFileURLs: [URL] = [], stateStore: EditorStateStore = EditorStateStore()) {
        self.stateStore = stateStore
        let persisted = stateStore.load()
        // Sidebar is closed by default unless user previously opened & persisted it.
        self.sidebarVisible = persisted.sidebarVisible
        self.sidebarWidth = CGFloat(min(max(persisted.sidebarWidth, 180), 360))
        self.fontSize = CGFloat(min(max(persisted.fontSize, 10), 26))
        self.wordWrap = persisted.wordWrap
        self.openFilesInPanes = persisted.openFilesInPanes

        let firstTab: EditorTabModel
        if let firstURL = initialFileURLs.first {
            let loaded = EditorTabModel.readFileSync(at: firstURL)
            firstTab = EditorTabModel(fileURL: firstURL, text: loaded.text, loadError: loaded.loadError)
        } else {
            firstTab = EditorTabModel(untitledNumber: 1)
        }
        let firstPane = EditorPaneModel(initialTab: firstTab, store: nil)
        self.panes = [firstPane]
        self.activePaneID = firstPane.id
        self.rootNode = .leaf(paneID: firstPane.id)
        self.sidebar = EditorSidebarModel(showHiddenFiles: persisted.showHiddenFiles, store: nil)

        firstPane.attach(store: self)
        self.sidebar.attach(store: self)

        for extra in initialFileURLs.dropFirst() {
            openFile(at: extra, newTab: true)
        }
        syncSidebarToActiveFile()
    }

    public var activePane: EditorPaneModel {
        panes.first(where: { $0.id == activePaneID }) ?? panes[0]
    }

    public var isZoomed: Bool {
        zoomedPaneID != nil && panes.count > 1 && markdownPreviewSession == nil
    }

    public var isMarkdownPreviewOpen: Bool {
        markdownPreviewSession != nil
    }

    public var canToggleMarkdownPreview: Bool {
        isMarkdownPreviewOpen || activePane.activeTab.isMarkdown
    }

    public var previewedMarkdownTab: EditorTabModel? {
        guard let session = markdownPreviewSession,
              let sourcePane = panes.first(where: { $0.id == session.sourcePaneID }) else {
            return nil
        }
        if let pinned = sourcePane.tabs.first(where: { $0.id == session.previewTabID }), pinned.isMarkdown {
            return pinned
        }
        if sourcePane.activeTab.isMarkdown {
            return sourcePane.activeTab
        }
        return nil
    }

    public func toggleMarkdownPreview() {
        if isMarkdownPreviewOpen {
            closeMarkdownPreview()
        } else {
            openMarkdownPreview()
        }
    }

    public func openMarkdownPreview() {
        let pane = activePane
        let tab = pane.activeTab
        guard tab.isMarkdown else { return }
        let previousZoom = markdownPreviewSession?.previousZoomedPaneID ?? zoomedPaneID
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springStandard
        ) {
            markdownPreviewSession = MarkdownPreviewSession(
                sourcePaneID: pane.id,
                previewTabID: tab.id,
                previousZoomedPaneID: previousZoom
            )
            activePaneID = pane.id
        }
    }

    public func closeMarkdownPreview() {
        guard let session = markdownPreviewSession else { return }
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springStandard
        ) {
            markdownPreviewSession = nil
            if let prevZoom = session.previousZoomedPaneID,
               panes.count > 1,
               panes.contains(where: { $0.id == prevZoom }) {
                zoomedPaneID = prevZoom
            } else {
                zoomedPaneID = nil
            }
            if panes.contains(where: { $0.id == session.sourcePaneID }) {
                activePaneID = session.sourcePaneID
            }
        }
    }

    public func syncMarkdownPreviewIfNeeded() {
        guard var session = markdownPreviewSession else { return }
        guard let sourcePane = panes.first(where: { $0.id == session.sourcePaneID }) else {
            closeMarkdownPreview()
            return
        }
        if sourcePane.activeTab.isMarkdown {
            if session.previewTabID != sourcePane.activeTab.id {
                session.previewTabID = sourcePane.activeTab.id
                markdownPreviewSession = session
            }
            return
        }
        if let pinned = sourcePane.tabs.first(where: { $0.id == session.previewTabID }), pinned.isMarkdown {
            return
        }
        closeMarkdownPreview()
    }

    public static func resolveLocalMarkdownLink(_ rawURL: URL, relativeTo baseFileURL: URL?) -> URL? {
        if let scheme = rawURL.scheme?.lowercased(), scheme != "file" {
            return nil
        }
        let rawPath: String
        if let components = URLComponents(url: rawURL, resolvingAgainstBaseURL: false), !components.path.isEmpty {
            rawPath = components.path
        } else if !rawURL.path.isEmpty {
            rawPath = rawURL.path
        } else {
            return nil
        }

        let candidate: URL
        if rawPath.hasPrefix("/") {
            candidate = URL(fileURLWithPath: rawPath)
        } else if rawPath.hasPrefix("~") {
            candidate = URL(fileURLWithPath: (rawPath as NSString).expandingTildeInPath)
        } else if let baseDir = baseFileURL?.deletingLastPathComponent() {
            candidate = baseDir.appendingPathComponent(rawPath)
        } else {
            return nil
        }

        let std = EditorFileNode.standardize(candidate)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: std.path, isDirectory: &isDir), !isDir.boolValue else {
            return nil
        }
        return std
    }

    @discardableResult
    public func openMarkdownPreviewLink(_ url: URL, relativeTo baseFileURL: URL?) -> Bool {
        if let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) {
            return NSWorkspace.shared.open(url)
        }
        guard let localURL = Self.resolveLocalMarkdownLink(url, relativeTo: baseFileURL) else {
            return false
        }
        if openFilesInPanes {
            if isMarkdownPreviewOpen {
                closeMarkdownPreview()
            }
            openFileInNewPane(at: localURL, focusNewPane: true)
        } else {
            if let sourceID = markdownPreviewSession?.sourcePaneID,
               panes.contains(where: { $0.id == sourceID }) {
                activePaneID = sourceID
            }
            openFile(at: localURL, newTab: true)
        }
        return true
    }

    public func persistState() {
        let state = EditorPersistedState(
            sidebarVisible: sidebarVisible,
            sidebarWidth: Double(sidebarWidth),
            showHiddenFiles: sidebar.showHiddenFiles,
            fontSize: Double(fontSize),
            wordWrap: wordWrap,
            openFilesInPanes: openFilesInPanes
        )
        try? stateStore.save(state)
    }

    public func nextUntitledTab() -> EditorTabModel {
        untitledCounter += 1
        return EditorTabModel(untitledNumber: untitledCounter)
    }

    public func syncSidebarToActiveFile() {
        if let url = activePane.activeTab.fileURL {
            sidebar.revealFile(at: url)
        } else {
            sidebar.selectedFilePath = nil
        }
    }

    // MARK: - Layout Operations

    public func currentLayout(in size: CGSize? = nil) -> EditorLayoutResult {
        EditorLayoutGeometry.compute(
            node: rootNode,
            in: CGRect(origin: .zero, size: size ?? workspaceSize),
            gap: 6,
            zoomedPaneID: isZoomed ? zoomedPaneID : nil
        )
    }

    public func splitActivePane(axis: EditorSplitAxis) {
        guard !isMarkdownPreviewOpen else { return }
        lastSidebarClickSwap = nil
        let srcTab = activePane.activeTab
        let cloneTab: EditorTabModel
        if let url = srcTab.fileURL {
            if srcTab.isLoading {
                cloneTab = makeTabForFile(at: url)
            } else {
                cloneTab = EditorTabModel(fileURL: url, text: srcTab.text, loadError: srcTab.loadError, isLoading: false)
                cloneTab.savedText = srcTab.savedText
            }
        } else {
            cloneTab = nextUntitledTab()
        }
        let newPane = EditorPaneModel(initialTab: cloneTab, store: self)
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springStandard
        ) {
            zoomedPaneID = nil
            panes.append(newPane)
            rootNode = rootNode.splitting(paneID: activePane.id, axis: axis, newPaneID: newPane.id)
            activePaneID = newPane.id
        }
    }

    public func activateQuadPane(force: Bool = false) {
        guard !isMarkdownPreviewOpen else { return }
        lastSidebarClickSwap = nil
        let srcTab = activePane.activeTab
        let srcURL = srcTab.fileURL
        let quad = EditorSplitNode.quadLayout(existingPaneIDs: rootNode.allPaneIDs)
        let keptIDs = Set(quad.node.allPaneIDs)
        let droppedDirty = panes
            .filter { !keptIDs.contains($0.id) }
            .flatMap(\.tabs)
            .contains(where: \.isDirty)
        if !force && droppedDirty {
            pendingCloseAction = .activateQuadPane
            return
        }

        var newPanes: [EditorPaneModel] = []
        for newID in quad.createdIDs {
            let tab: EditorTabModel
            if let srcURL {
                if srcTab.isLoading {
                    tab = makeTabForFile(at: srcURL)
                } else {
                    tab = EditorTabModel(fileURL: srcURL, text: srcTab.text, loadError: srcTab.loadError)
                    tab.savedText = srcTab.savedText
                }
            } else {
                tab = nextUntitledTab()
            }
            newPanes.append(EditorPaneModel(id: newID, initialTab: tab, store: self))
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
    }

    public func toggleZoomActivePane() {
        guard !isMarkdownPreviewOpen else { return }
        guard panes.count > 1 else { zoomedPaneID = nil; return }
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springStandard
        ) {
            zoomedPaneID = (zoomedPaneID == activePaneID) ? nil : activePaneID
        }
    }

    public func restoreZoomIfNeeded() {
        guard zoomedPaneID != nil else { return }
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springStandard
        ) {
            zoomedPaneID = nil
        }
    }

    public func focusAdjacentPane(direction: EditorNavigationDirection) {
        guard !isZoomed, panes.count > 1 else { return }
        let rects = currentLayout().paneRects
        if let target = EditorSplitNode.adjacentPane(from: activePaneID, direction: direction, rects: rects) {
            activePaneID = target
            activePane.activeTab.editorFocusTrigger &+= 1
        }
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
            if self?.settlingPaneID == draggedID { self?.settlingPaneID = nil }
        }
    }

    // MARK: - Dirty Close Guards

    public var dirtyTabs: [EditorTabModel] {
        panes.flatMap(\.tabs).filter(\.isDirty)
    }

    public var pendingCloseSummaryTitle: String {
        guard let pendingCloseAction else { return "" }
        switch pendingCloseAction {
        case let .closeTab(tabID, paneID):
            return panes.first(where: { $0.id == paneID })?.tabs.first(where: { $0.id == tabID })?.title ?? "Document"
        case let .closePane(paneID):
            let dirty = panes.first(where: { $0.id == paneID })?.tabs.filter(\.isDirty) ?? []
            if dirty.count == 1 { return dirty[0].title }
            return "\(dirty.count) unsaved documents"
        case let .closeOtherTabs(keepTabID, paneID):
            let dirty = panes.first(where: { $0.id == paneID })?.tabs.filter { $0.id != keepTabID && $0.isDirty } ?? []
            if dirty.count == 1 { return dirty[0].title }
            return "\(dirty.count) unsaved documents"
        case .activateQuadPane:
            let keptIDs = Set(EditorSplitNode.quadLayout(existingPaneIDs: rootNode.allPaneIDs).node.allPaneIDs)
            let dirty = panes.filter { !keptIDs.contains($0.id) }.flatMap(\.tabs).filter(\.isDirty)
            if dirty.count == 1 { return dirty[0].title }
            return "\(dirty.count) unsaved documents"
        }
    }

    public func closePane(id: UUID, force: Bool = false) {
        guard panes.count > 1, let pane = panes.first(where: { $0.id == id }) else { return }
        if !force && pane.tabs.contains(where: \.isDirty) {
            pendingCloseAction = .closePane(paneID: id)
            return
        }
        lastSidebarClickSwap = nil
        if markdownPreviewSession?.sourcePaneID == id {
            closeMarkdownPreview()
        }
        guard let nextTree = rootNode.removing(paneID: id) else { return }
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springStandard
        ) {
            panes.removeAll { $0.id == id }
            rootNode = nextTree
            if zoomedPaneID == id || panes.count <= 1 { zoomedPaneID = nil }
            if activePaneID == id {
                activePaneID = nextTree.allPaneIDs.first ?? panes[0].id
            }
        }
    }

    public func closeTab(id tabID: UUID, in paneID: UUID, force: Bool = false) {
        guard let pane = panes.first(where: { $0.id == paneID }),
              let tab = pane.tabs.first(where: { $0.id == tabID }) else { return }
        if !force && tab.isDirty {
            pendingCloseAction = .closeTab(tabID: tabID, paneID: paneID)
            return
        }
        lastSidebarClickSwap = nil
        if pane.tabs.count > 1 {
            pane.closeTab(id: tabID)
            return
        }
        if panes.count > 1 {
            closePane(id: paneID, force: true)
            return
        }
        // Last open document in the last remaining pane: replace with a fresh empty Untitled document.
        untitledCounter = 1
        let fresh = EditorTabModel(untitledNumber: 1)
        pane.tabs = [fresh]
        pane.activeTabID = fresh.id
        pane.isPromptingFilename = false
        pane.saveError = nil
        sidebar.selectedFilePath = nil
        fresh.editorFocusTrigger &+= 1
        syncMarkdownPreviewIfNeeded()
    }

    public func closeOtherTabs(keeping tabID: UUID, in paneID: UUID, force: Bool = false) {
        guard let pane = panes.first(where: { $0.id == paneID }),
              let kept = pane.tabs.first(where: { $0.id == tabID }) else { return }
        let others = pane.tabs.filter { $0.id != tabID }
        guard !others.isEmpty else { return }
        if !force && others.contains(where: \.isDirty) {
            pendingCloseAction = .closeOtherTabs(keepTabID: tabID, paneID: paneID)
            return
        }
        pane.tabs = [kept]
        pane.activeTabID = kept.id
        pane.isPromptingFilename = false
        pane.saveError = nil
        syncSidebarToActiveFile()
        syncMarkdownPreviewIfNeeded()
    }

    public func closeActiveTabOrPane() {
        if isMarkdownPreviewOpen {
            closeMarkdownPreview()
            return
        }
        closeTab(id: activePane.activeTabID, in: activePane.id)
    }

    @discardableResult
    public func savePendingClose() -> Bool {
        guard let action = pendingCloseAction else { return true }
        switch action {
        case let .closeTab(tabID, paneID):
            guard let pane = panes.first(where: { $0.id == paneID }),
                  let tab = pane.tabs.first(where: { $0.id == tabID }) else {
                pendingCloseAction = nil
                return false
            }
            if tab.isDirty && !saveTabWithPanelIfNeeded(tab) {
                pendingCloseAction = nil
                return false
            }
            pendingCloseAction = nil
            closeTab(id: tabID, in: paneID, force: true)
            return true

        case let .closePane(paneID):
            guard let pane = panes.first(where: { $0.id == paneID }) else {
                pendingCloseAction = nil
                return false
            }
            for tab in pane.tabs where tab.isDirty {
                if !saveTabWithPanelIfNeeded(tab) {
                    pendingCloseAction = nil
                    return false
                }
            }
            pendingCloseAction = nil
            closePane(id: paneID, force: true)
            return true

        case let .closeOtherTabs(keepTabID, paneID):
            guard let pane = panes.first(where: { $0.id == paneID }) else {
                pendingCloseAction = nil
                return false
            }
            for tab in pane.tabs where tab.id != keepTabID && tab.isDirty {
                if !saveTabWithPanelIfNeeded(tab) {
                    pendingCloseAction = nil
                    return false
                }
            }
            pendingCloseAction = nil
            closeOtherTabs(keeping: keepTabID, in: paneID, force: true)
            return true

        case .activateQuadPane:
            let keptIDs = Set(EditorSplitNode.quadLayout(existingPaneIDs: rootNode.allPaneIDs).node.allPaneIDs)
            for pane in panes where !keptIDs.contains(pane.id) {
                for tab in pane.tabs where tab.isDirty {
                    if !saveTabWithPanelIfNeeded(tab) {
                        pendingCloseAction = nil
                        return false
                    }
                }
            }
            pendingCloseAction = nil
            activateQuadPane(force: true)
            return true
        }
    }

    public func discardPendingClose() {
        guard let action = pendingCloseAction else { return }
        pendingCloseAction = nil
        switch action {
        case let .closeTab(tabID, paneID):
            closeTab(id: tabID, in: paneID, force: true)
        case let .closePane(paneID):
            closePane(id: paneID, force: true)
        case let .closeOtherTabs(keepTabID, paneID):
            closeOtherTabs(keeping: keepTabID, in: paneID, force: true)
        case .activateQuadPane:
            activateQuadPane(force: true)
        }
    }

    public func cancelPendingClose() {
        pendingCloseAction = nil
    }

    @discardableResult
    public func saveAllDirtyTabs() -> Bool {
        for tab in dirtyTabs {
            if !saveTabWithPanelIfNeeded(tab) {
                return false
            }
        }
        return true
    }

    private func saveTabWithPanelIfNeeded(_ tab: EditorTabModel) -> Bool {
        guard !tab.isReadOnly && !tab.isLoading else { return false }
        if let url = tab.fileURL {
            return writeTab(tab, to: url)
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = tab.untitledNumber == 1 ? "untitled.txt" : "untitled-\(tab.untitledNumber).txt"
        if let folder = sidebar.selectedFolderPath {
            panel.directoryURL = URL(fileURLWithPath: folder, isDirectory: true)
        }
        guard panel.runModal() == .OK, let url = panel.url else {
            return false
        }
        let ok = writeTab(tab, to: url)
        if ok {
            sidebar.reloadDirectory(path: url.deletingLastPathComponent().path)
            sidebar.revealFile(at: url)
        }
        return ok
    }

    // MARK: - File Operations

    private func makeTabForFile(at url: URL) -> EditorTabModel {
        let std = EditorFileNode.standardize(url)
        let fileSize = (try? std.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        if fileSize > Self.largeFileThresholdBytes {
            let tab = EditorTabModel(fileURL: std, text: "", loadError: nil, isLoading: true)
            Task.detached(priority: .userInitiated) {
                let loaded = EditorTabModel.readFileSync(at: std)
                await MainActor.run { [weak tab] in
                    guard let tab else { return }
                    tab.applyLoadedContent(text: loaded.text, loadError: loaded.loadError)
                }
            }
            return tab
        } else {
            let loaded = EditorTabModel.readFileSync(at: std)
            return EditorTabModel(fileURL: std, text: loaded.text, loadError: loaded.loadError)
        }
    }

    public func newFileInActivePane() {
        lastSidebarClickSwap = nil
        if openFilesInPanes {
            if isMarkdownPreviewOpen {
                closeMarkdownPreview()
            }
            if panes.count == 1,
               activePane.tabs.count == 1,
               activePane.activeTab.fileURL == nil,
               activePane.activeTab.text.isEmpty,
               !activePane.activeTab.isReadOnly {
                activePane.activeTab.editorFocusTrigger &+= 1
                return
            }
            let tab = nextUntitledTab()
            let newPane = EditorPaneModel(initialTab: tab, store: self)
            DotfilesMotion.withReducedMotion(
                DotfilesMotion.systemReduceMotion,
                animation: DotfilesMotion.springStandard
            ) {
                zoomedPaneID = nil
                panes.append(newPane)
                rootNode = rootNode.splitting(paneID: activePane.id, axis: .horizontal, newPaneID: newPane.id)
                activePaneID = newPane.id
            }
            tab.editorFocusTrigger &+= 1
            return
        }
        let tab = nextUntitledTab()
        activePane.addTab(tab)
        tab.editorFocusTrigger &+= 1
    }

    public func openFile(at url: URL, newTab: Bool = false) {
        lastSidebarClickSwap = nil
        if openFilesInPanes {
            openFileInNewPane(at: url)
            return
        }
        let std = EditorFileNode.standardize(url)
        // If already open in the active pane, focus that tab.
        if let existing = activePane.tabs.first(where: { $0.fileURL == std }) {
            activePane.selectTab(id: existing.id)
            return
        }
        let tab = makeTabForFile(at: std)
        if newTab || (!activePane.activeTab.isDirty && activePane.activeTab.fileURL != nil) {
            activePane.addTab(tab)
        } else if activePane.activeTab.fileURL == nil && activePane.activeTab.text.isEmpty && !activePane.activeTab.isReadOnly {
            if let idx = activePane.tabs.firstIndex(where: { $0.id == activePane.activeTabID }) {
                activePane.tabs[idx] = tab
                activePane.activeTabID = tab.id
            }
        } else {
            activePane.addTab(tab)
        }
        tab.editorFocusTrigger &+= 1
        sidebar.revealFile(at: std)
        syncMarkdownPreviewIfNeeded()
    }

    public func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        if let folder = sidebar.selectedFolderPath {
            panel.directoryURL = URL(fileURLWithPath: folder, isDirectory: true)
        }
        if panel.runModal() == .OK {
            for (i, url) in panel.urls.enumerated() {
                openFile(at: url, newTab: i > 0)
            }
        }
    }

    public func saveActiveTab() {
        let pane = activePane
        let tab = pane.activeTab
        guard !tab.isReadOnly && !tab.isLoading else {
            if tab.isReadOnly {
                alertErrorMessage = tab.loadError ?? "This file is read-only and cannot be saved."
            }
            return
        }
        if let url = tab.fileURL {
            writeTab(tab, to: url)
            return
        }
        // First-time save of an untitled file: save into the folder selected in the sidebar using inline filename prompt!
        if let folderPath = sidebar.selectedFolderPath {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: folderPath, isDirectory: &isDir), isDir.boolValue {
                let suggested = tab.untitledNumber == 1 ? "untitled.txt" : "untitled-\(tab.untitledNumber).txt"
                pane.beginInlineSave(in: URL(fileURLWithPath: folderPath, isDirectory: true), suggestedName: suggested)
                return
            }
        }
        saveActiveTabAs()
    }

    public func commitInlineSave(for pane: EditorPaneModel) {
        let tab = pane.activeTab
        guard !tab.isReadOnly && !tab.isLoading else {
            pane.cancelInlineSave()
            return
        }
        guard let dir = pane.saveTargetDirectory else {
            pane.cancelInlineSave()
            return
        }
        let trimmed = pane.saveFilenameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", !trimmed.contains("/"), !trimmed.contains(":") else {
            pane.saveError = (trimmed == "." || trimmed == "..")
                ? "Invalid file name."
                : "Filename cannot be empty or contain “/” or “:”."
            return
        }
        let target = dir.appendingPathComponent(trimmed)
        if writeTab(tab, to: target) {
            pane.isPromptingFilename = false
            pane.saveError = nil
            sidebar.reloadDirectory(path: dir.path)
            sidebar.revealFile(at: target)
        } else {
            pane.saveError = "Could not save “\(trimmed)”."
        }
    }

    public func saveActiveTabAs() {
        let tab = activePane.activeTab
        guard !tab.isReadOnly && !tab.isLoading else {
            if tab.isReadOnly {
                alertErrorMessage = tab.loadError ?? "This file is read-only and cannot be saved."
            }
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = tab.fileURL?.lastPathComponent ?? (tab.untitledNumber == 1 ? "untitled.txt" : "untitled-\(tab.untitledNumber).txt")
        if let folder = sidebar.selectedFolderPath {
            panel.directoryURL = URL(fileURLWithPath: folder, isDirectory: true)
        } else if let existing = tab.fileURL {
            panel.directoryURL = existing.deletingLastPathComponent()
        }
        if panel.runModal() == .OK, let url = panel.url {
            if writeTab(tab, to: url) {
                sidebar.reloadDirectory(path: url.deletingLastPathComponent().path)
                sidebar.revealFile(at: url)
            }
        }
    }

    @discardableResult
    public func writeTab(_ tab: EditorTabModel, to url: URL) -> Bool {
        guard !tab.isReadOnly && !tab.isLoading else {
            if tab.isReadOnly {
                alertErrorMessage = tab.loadError ?? "Read-only files cannot be saved."
            }
            return false
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try tab.text.write(to: url, atomically: true, encoding: .utf8)
            tab.fileURL = EditorFileNode.standardize(url)
            tab.savedText = tab.text
            tab.errorMessage = nil
            syncMarkdownPreviewIfNeeded()
            return true
        } catch {
            alertErrorMessage = "Could not save “\(url.lastPathComponent)”: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - View Toggles

    public func toggleSidebar() {
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springStandard
        ) {
            sidebarVisible.toggle()
        }
        if sidebarVisible {
            syncSidebarToActiveFile()
        }
        persistState()
    }

    public func openFileInActivePane(at url: URL) {
        lastSidebarClickSwap = nil
        let std = EditorFileNode.standardize(url)
        if let existing = activePane.tabs.first(where: { $0.fileURL == std }) {
            activePane.selectTab(id: existing.id)
            existing.editorFocusTrigger &+= 1
            return
        }
        if openFilesInPanes && activePane.activeTab.isDirty {
            openFileInNewPane(at: std)
            return
        }
        let tab = makeTabForFile(at: std)
        if !activePane.activeTab.isDirty,
           let idx = activePane.tabs.firstIndex(where: { $0.id == activePane.activeTabID }) {
            activePane.tabs[idx] = tab
            activePane.activeTabID = tab.id
            activePane.isPromptingFilename = false
            activePane.saveError = nil
        } else {
            activePane.addTab(tab)
        }
        tab.editorFocusTrigger &+= 1
        sidebar.revealFile(at: std)
        syncMarkdownPreviewIfNeeded()
    }

    public func previewFileFromSidebar(at url: URL, rowID: String) {
        lastSidebarClickSwap = nil
        let std = EditorFileNode.standardize(url)
        if let existing = activePane.tabs.first(where: { $0.fileURL == std }) {
            activePane.selectTab(id: existing.id)
            existing.editorFocusTrigger &+= 1
            sidebar.revealFile(at: std)
            return
        }
        if activePane.activeTab.isDirty {
            if openFilesInPanes {
                let previousActivePaneID = activePaneID
                openFileInNewPane(at: std, focusNewPane: true)
                if activePaneID != previousActivePaneID {
                    lastSidebarClickSwap = .switchedPaneFromDirty(
                        rowID: rowID,
                        previousActivePaneID: previousActivePaneID,
                        targetPaneID: activePaneID,
                        timestamp: CFAbsoluteTimeGetCurrent()
                    )
                }
            } else {
                let tab = makeTabForFile(at: std)
                activePane.addTab(tab)
                tab.editorFocusTrigger &+= 1
                sidebar.revealFile(at: std)
                syncMarkdownPreviewIfNeeded()
            }
            return
        }

        let pane = activePane
        let idx = pane.tabs.firstIndex(where: { $0.id == pane.activeTabID }) ?? 0
        let displaced = pane.tabs[idx]
        let wasEmptyUntitled = (displaced.fileURL == nil && displaced.text.isEmpty && !displaced.isReadOnly)
        let prevPreviewSession = markdownPreviewSession

        let newTab = makeTabForFile(at: std)
        pane.tabs[idx] = newTab
        pane.activeTabID = newTab.id
        pane.isPromptingFilename = false
        pane.saveError = nil

        if !wasEmptyUntitled {
            lastSidebarClickSwap = .replacedTab(
                rowID: rowID,
                paneID: pane.id,
                tabIndex: idx,
                displacedTab: displaced,
                replacedTabID: newTab.id,
                previousMarkdownPreviewSession: prevPreviewSession,
                timestamp: CFAbsoluteTimeGetCurrent()
            )
        }
        newTab.editorFocusTrigger &+= 1
        sidebar.revealFile(at: std)
        syncMarkdownPreviewIfNeeded()
    }

    public func openFileFromSidebarDoubleClick(at url: URL, rowID: String) {
        let std = EditorFileNode.standardize(url)
        let doubleClickWindow = max(NSEvent.doubleClickInterval, 0.5) + 0.15
        var carriedTab: EditorTabModel?
        var replacedFocusTrigger = 0

        if let snap = lastSidebarClickSwap {
            lastSidebarClickSwap = nil
            switch snap {
            case let .switchedPaneFromDirty(snapRowID, previousActivePaneID, targetPaneID, timestamp):
                if openFilesInPanes,
                   snapRowID == rowID,
                   (CFAbsoluteTimeGetCurrent() - timestamp) <= doubleClickWindow,
                   activePaneID == targetPaneID,
                   panes.contains(where: { $0.id == previousActivePaneID }) {
                    activePaneID = previousActivePaneID
                    activePane.activeTab.editorFocusTrigger &+= 1
                    return
                }
            case let .replacedTab(snapRowID, paneID, tabIndex, displacedTab, replacedTabID, previousMarkdownPreviewSession, timestamp):
                if snapRowID == rowID,
                   (CFAbsoluteTimeGetCurrent() - timestamp) <= doubleClickWindow,
                   paneID == activePaneID,
                   let pane = panes.first(where: { $0.id == paneID }),
                   tabIndex < pane.tabs.count,
                   pane.tabs[tabIndex].id == replacedTabID,
                   !pane.tabs[tabIndex].isDirty {
                    let replaced = pane.tabs[tabIndex]
                    replacedFocusTrigger = replaced.editorFocusTrigger
                    carriedTab = replaced
                    pane.tabs[tabIndex] = displacedTab
                    pane.activeTabID = displacedTab.id
                    if !openFilesInPanes,
                       markdownPreviewSession == nil,
                       let prevPreview = previousMarkdownPreviewSession,
                       prevPreview.sourcePaneID == pane.id,
                       displacedTab.isMarkdown {
                        markdownPreviewSession = prevPreview
                    }
                }
            }
        }

        if openFilesInPanes {
            if isMarkdownPreviewOpen {
                closeMarkdownPreview()
            }
            if let existingPane = panes.first(where: { $0.activeTab.fileURL == std }) {
                if zoomedPaneID != nil && zoomedPaneID != existingPane.id {
                    DotfilesMotion.withReducedMotion(
                        DotfilesMotion.systemReduceMotion,
                        animation: DotfilesMotion.springStandard
                    ) {
                        zoomedPaneID = nil
                    }
                }
                activePane.activeTab.editorFocusTrigger = max(activePane.activeTab.editorFocusTrigger, replacedFocusTrigger) &+ 1
                syncSidebarToActiveFile()
                return
            }
            if panes.count == 1,
               activePane.tabs.count == 1,
               activePane.activeTab.fileURL == nil,
               activePane.activeTab.text.isEmpty,
               !activePane.activeTab.isReadOnly {
                openFileInActivePane(at: std)
                return
            }
            let tab = carriedTab ?? makeTabForFile(at: std)
            let newPane = EditorPaneModel(initialTab: tab, store: self)
            let currentActivePaneID = activePane.id
            DotfilesMotion.withReducedMotion(
                DotfilesMotion.systemReduceMotion,
                animation: DotfilesMotion.springStandard
            ) {
                zoomedPaneID = nil
                panes.append(newPane)
                rootNode = rootNode.splitting(paneID: currentActivePaneID, axis: .horizontal, newPaneID: newPane.id)
            }
            activePane.activeTab.editorFocusTrigger = max(activePane.activeTab.editorFocusTrigger, replacedFocusTrigger) &+ 1
            syncSidebarToActiveFile()
        } else {
            if let existing = activePane.tabs.first(where: { $0.fileURL == std }) {
                activePane.selectTab(id: existing.id)
                existing.editorFocusTrigger &+= 1
                sidebar.revealFile(at: std)
                return
            }
            if activePane.activeTab.fileURL == nil,
               activePane.activeTab.text.isEmpty,
               !activePane.activeTab.isReadOnly {
                openFileInActivePane(at: std)
                return
            }
            let tab = carriedTab ?? makeTabForFile(at: std)
            activePane.addTab(tab)
            tab.editorFocusTrigger &+= 1
            sidebar.revealFile(at: std)
            syncMarkdownPreviewIfNeeded()
        }
    }

    public func openFileInNewPane(
        at url: URL,
        focusNewPane: Bool = true,
        allowDuplicateActivePane: Bool = false
    ) {
        lastSidebarClickSwap = nil
        if isMarkdownPreviewOpen && openFilesInPanes {
            closeMarkdownPreview()
        }
        let std = EditorFileNode.standardize(url)
        let existingPane: EditorPaneModel? = allowDuplicateActivePane
            ? panes.first(where: { $0.id != activePaneID && $0.activeTab.fileURL == std })
            : panes.first(where: { $0.activeTab.fileURL == std })
        if let existingPane {
            if focusNewPane {
                if zoomedPaneID != nil && zoomedPaneID != existingPane.id {
                    DotfilesMotion.withReducedMotion(
                        DotfilesMotion.systemReduceMotion,
                        animation: DotfilesMotion.springStandard
                    ) {
                        zoomedPaneID = nil
                        activePaneID = existingPane.id
                    }
                } else {
                    activePaneID = existingPane.id
                }
                existingPane.activeTab.editorFocusTrigger &+= 1
                sidebar.revealFile(at: std)
            }
            return
        }
        if panes.count == 1,
           activePane.tabs.count == 1,
           activePane.activeTab.fileURL == nil,
           activePane.activeTab.text.isEmpty,
           !activePane.activeTab.isReadOnly {
            openFileInActivePane(at: std)
            return
        }
        let tab = makeTabForFile(at: std)
        let newPane = EditorPaneModel(initialTab: tab, store: self)
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springStandard
        ) {
            zoomedPaneID = nil
            panes.append(newPane)
            rootNode = rootNode.splitting(paneID: activePane.id, axis: .horizontal, newPaneID: newPane.id)
            if focusNewPane {
                activePaneID = newPane.id
            }
        }
        if focusNewPane {
            tab.editorFocusTrigger &+= 1
            sidebar.revealFile(at: std)
        } else {
            syncSidebarToActiveFile()
        }
    }

    public func toggleOpenFilesInPanes() {
        lastSidebarClickSwap = nil
        if isMarkdownPreviewOpen {
            closeMarkdownPreview()
        }
        let switchingToTabs = openFilesInPanes
        let orderedIDs = rootNode.allPaneIDs
        let orderedPanes = orderedIDs.compactMap { id in panes.first(where: { $0.id == id }) }
        let anchorPane = activePane
        let currentActiveTabID = anchorPane.activeTabID

        // Collect all tabs across panes in visual tree order.
        var allTabs: [EditorTabModel] = []
        for pane in orderedPanes {
            allTabs.append(contentsOf: pane.tabs)
        }
        guard !allTabs.isEmpty else {
            openFilesInPanes.toggle()
            persistState()
            return
        }

        if switchingToTabs {
            // Multi-Pane → Tabs: collapse panes into tabs on anchorPane, deduplicating clean duplicate fileURLs.
            var kept: [EditorTabModel] = []
            var seenCleanPaths: Set<String> = []
            for tab in allTabs {
                if !tab.isDirty, let path = tab.fileURL?.path {
                    if tab.id == currentActiveTabID {
                        kept.removeAll { !$0.isDirty && $0.fileURL?.path == path }
                        seenCleanPaths.insert(path)
                        kept.append(tab)
                    } else if !seenCleanPaths.contains(path) {
                        seenCleanPaths.insert(path)
                        kept.append(tab)
                    }
                } else {
                    kept.append(tab)
                }
            }
            let targetActiveID = kept.contains(where: { $0.id == currentActiveTabID }) ? currentActiveTabID : kept[0].id
            DotfilesMotion.withReducedMotion(
                DotfilesMotion.systemReduceMotion,
                animation: DotfilesMotion.springStandard
            ) {
                anchorPane.tabs = kept
                anchorPane.activeTabID = targetActiveID
                anchorPane.isPromptingFilename = false
                anchorPane.saveError = nil
                panes = [anchorPane]
                rootNode = .leaf(paneID: anchorPane.id)
                activePaneID = anchorPane.id
                zoomedPaneID = nil
                openFilesInPanes = false
            }
        } else {
            // Tabs → Multi-Pane: fan out every tab into its own pane in a balanced grid.
            var newPanes: [EditorPaneModel] = []
            newPanes.reserveCapacity(allTabs.count)
            var didReuseAnchor = false
            for tab in allTabs {
                if tab.id == currentActiveTabID && !didReuseAnchor {
                    anchorPane.tabs = [tab]
                    anchorPane.activeTabID = tab.id
                    anchorPane.isPromptingFilename = false
                    anchorPane.saveError = nil
                    newPanes.append(anchorPane)
                    didReuseAnchor = true
                } else {
                    newPanes.append(EditorPaneModel(initialTab: tab, store: self))
                }
            }
            let newTree = EditorSplitNode.balancedLayout(paneIDs: newPanes.map(\.id)) ?? .leaf(paneID: anchorPane.id)
            DotfilesMotion.withReducedMotion(
                DotfilesMotion.systemReduceMotion,
                animation: DotfilesMotion.springStandard
            ) {
                zoomedPaneID = nil
                panes = newPanes
                rootNode = newTree
                activePaneID = anchorPane.id
                openFilesInPanes = true
            }
        }
        persistState()
        syncSidebarToActiveFile()
    }

    public func toggleWordWrap() {
        wordWrap.toggle()
        persistState()
    }

    public func adjustFontSize(delta: CGFloat) {
        fontSize = min(max(fontSize + delta, 10), 26)
        persistState()
    }

    public func resetFontSize() {
        fontSize = 12.5
        persistState()
    }

    public func focusSearch() {
        searchFocusTrigger &+= 1
    }

    public func toggleFindBar() {
        if shouldShowFindSubBar {
            closeFindBar()
        } else {
            focusSearch()
        }
    }

    public func closeFindBar() {
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springQuick
        ) {
            searchQuery = ""
            isFindBarVisible = false
            isReplaceVisible = false
        }
    }

    public func handleEmptySearchCancel() {
        guard isReplaceVisible else { return }
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springQuick
        ) {
            isReplaceVisible = false
        }
    }

    public func findNext() {
        let tab = activePane.activeTab
        guard tab.searchMatchCount > 0 else { return }
        tab.activeSearchMatchIndex = (tab.activeSearchMatchIndex + 1) % tab.searchMatchCount
    }

    public func findPrevious() {
        let tab = activePane.activeTab
        guard tab.searchMatchCount > 0 else { return }
        tab.activeSearchMatchIndex = (tab.activeSearchMatchIndex - 1 + tab.searchMatchCount) % tab.searchMatchCount
    }

    public func toggleReplace() {
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springQuick
        ) {
            isReplaceVisible.toggle()
        }
        if isReplaceVisible {
            if searchQuery.isEmpty {
                searchFocusTrigger &+= 1
            } else {
                replaceFocusTrigger &+= 1
            }
        }
    }

    public func focusReplace() {
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springQuick
        ) {
            isReplaceVisible = true
        }
        if searchQuery.isEmpty {
            searchFocusTrigger &+= 1
        } else {
            replaceFocusTrigger &+= 1
        }
    }

    public func replaceCurrentMatch() {
        let tab = activePane.activeTab
        guard !tab.isReadOnly && !tab.isLoading else { return }
        guard let result = EditorSearchService.replaceMatch(
            in: tab.text,
            query: searchQuery,
            replacement: replaceQuery,
            matchIndex: tab.activeSearchMatchIndex
        ) else { return }
        tab.text = result.text
        tab.activeSearchMatchIndex = result.nextMatchIndex
        tab.searchMatchCount = result.remainingCount
    }

    public func replaceAllMatches() {
        let tab = activePane.activeTab
        guard !tab.isReadOnly && !tab.isLoading else { return }
        let result = EditorSearchService.replaceAll(
            in: tab.text,
            query: searchQuery,
            replacement: replaceQuery
        )
        guard result.count > 0 else { return }
        tab.text = result.text
        tab.activeSearchMatchIndex = 0
        tab.searchMatchCount = 0
    }
}
