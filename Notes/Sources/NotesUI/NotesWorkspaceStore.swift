import AppKit
import Foundation
import NotesCore
import Observation

public enum NotesEntryKind: String, Equatable, Sendable {
    case book
    case chapter
    case page
    case standaloneDiagram
}

public enum NotesActiveMode: Equatable, Sendable {
    case empty
    case page
    case maximizedDiagram(url: URL, title: String, returnToPageURL: URL?)
}

public struct NotesBreadcrumb: Equatable, Sendable {
    public let bookName: String
    public let chapterName: String?
    public let itemTitle: String?
}

public struct NotesPendingDelete: Identifiable, Equatable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let title: String
    public let kind: NotesEntryKind
    public let childCount: Int
    public let exclusiveAssetCount: Int
    public let sharedAssetCount: Int
}

public struct NotesPendingMove: Identifiable, Equatable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let title: String
    public let kind: NotesEntryKind
}

public struct NotesInlinePrompt: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case createBook
        case createChapter(bookURL: URL)
        case createPage(chapterURL: URL)
        case createDiagram(chapterURL: URL)
        case rename(url: URL, kind: NotesEntryKind)
    }

    public let title: String
    public let placeholder: String
    public let confirmLabel: String
    public var text: String
    public let action: Action
}

@MainActor
@Observable
public final class NotesWorkspaceStore {
    private struct FileSignature: Equatable, Sendable {
        let modificationDate: Date?
        let fileSize: Int?
    }

    private static let maxRecentEntriesCount = 20
    private static let defaultBookName = "Notebook"
    private static let defaultInboxChapterName = "Inbox"
    private static let dailyJournalBookName = "Journal"
    private static let dailyJournalChapterName = "Daily"
    private static let synchronousWikiIndexBatchLimit = 64

    public let library: NotesLibraryStore
    public let stateStore: NotesStateStore
    public let historyStore: NotesHistoryStore

    public var books: [NotesBookEntry] = []
    public var expandedBookURLs: Set<URL> = []
    public var expandedChapterURLs: Set<URL> = []

    public var selectedEntry: NotesPageEntry?
    public var activeDocument: MarkdownDocument?
    public var activeMode: NotesActiveMode = .empty
    public var isPageDirty: Bool = false
    public var externalConflictDetected: Bool = false
    public var sidebarLoadError: String?

    public var sidebarVisible: Bool = true
    public var focusMode: Bool = false {
        didSet {
            guard focusMode != oldValue, !isUpdatingFocusSidebarState else { return }
            isUpdatingFocusSidebarState = true
            defer { isUpdatingFocusSidebarState = false }
            if focusMode {
                sidebarVisibleBeforeFocus = sidebarVisible
                sidebarVisible = false
            } else {
                sidebarVisible = sidebarVisibleBeforeFocus ?? true
                sidebarVisibleBeforeFocus = nil
            }
        }
    }
    public var sidebarWidth: CGFloat = DotfilesDesignTokens.sidebarDefaultWidth

    // Shared Redesign API Contract
    public private(set) var editorFontSize: Double = NotesPersistedState.defaultEditorFontSize
    public var draftFocusURL: URL?
    public var outlineTarget: UUID?
    public var historyVisible: Bool = false

    public var searchQuery: String = ""
    public var searchFocusTrigger: Int = 0
    public var isSearchPopoverOpen: Bool = false
    public var pageFindVisible: Bool = false
    public var pageFindQuery: String = ""
    public var pageFindFocusTrigger: Int = 0

    public var toastMessage: String?
    public var toastIsWarning: Bool = false
    public var alertErrorMessage: String?

    public var pendingDelete: NotesPendingDelete?
    public var pendingMove: NotesPendingMove?
    public var inlinePrompt: NotesInlinePrompt?

    // Drag-and-drop transient state
    public var draggingURL: URL?

    // Observable backing state for pins, recents, wiki backlinks, and history sheet reactivity
    private var pinnedURLPaths: [String] = []
    private var recentURLPaths: [String] = []
    private var outgoingWikiLinksByPath: [String: Set<String>] = [:]
    public private(set) var taskSummary: NotesLibraryTaskSummary = NotesLibraryTaskSummary()
    private var historyRevision: Int = 0

    // Optional hooks wired by views & menu commands
    @ObservationIgnored public var activeDiagramUndoAction: (() -> Void)?
    @ObservationIgnored public var activeDiagramRedoAction: (() -> Void)?
    @ObservationIgnored public var activeDiagramSaveAction: (() -> Void)?
    @ObservationIgnored public var activeDiagramZoomInAction: (() -> Void)?
    @ObservationIgnored public var activeDiagramZoomOutAction: (() -> Void)?
    @ObservationIgnored public var activeDiagramZoomResetAction: (() -> Void)?
    @ObservationIgnored public var activeDiagramExportSVGAction: (() -> Void)?
    @ObservationIgnored public var activePageFormatAction: ((InlineStyle) -> Void)?
    @ObservationIgnored public var activePageLinkAction: (() -> Void)?
    @ObservationIgnored public var activePageCommitTitleAction: (() -> Void)?
    @ObservationIgnored public var activePagePasteImageAction: (() -> Bool)?
    @ObservationIgnored public var activeDiagramMaximizeRequest: (() -> Void)?

    @ObservationIgnored public private(set) var activePageUndoStack: PageUndoStack?
    @ObservationIgnored private var autosaveTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var wikiIndexTask: Task<Void, Never>?
    @ObservationIgnored private var wikiIndexGeneration: UInt64 = 0
    @ObservationIgnored private var cachedWikiSignaturesByPath: [String: FileSignature] = [:]
    @ObservationIgnored private var lastSavedDiskText: String?
    @ObservationIgnored private var suppressWatcherUntil: Date = .distantPast
    @ObservationIgnored private var watcher: NotesDirectoryWatcher?
    @ObservationIgnored private let enableWatcher: Bool
    @ObservationIgnored private var persistedCollapsed: Set<String> = []
    @ObservationIgnored private var hasLoadedExpansionState: Bool = false
    @ObservationIgnored private var flushHandlers: [UUID: () -> Void] = [:]
    @ObservationIgnored private var sidebarVisibleBeforeFocus: Bool?
    @ObservationIgnored private var isUpdatingFocusSidebarState: Bool = false
    @ObservationIgnored private var isCommittingTitleFlush: Bool = false
    @ObservationIgnored private var isFlushingContentHandlers: Bool = false
    @ObservationIgnored private var completedRenameTargetsByOldPath: [String: URL] = [:]

    public func registerFlushHandler(_ handler: @escaping () -> Void) -> UUID {
        let token = UUID()
        flushHandlers[token] = handler
        return token
    }

    public func unregisterFlushHandler(_ token: UUID) {
        flushHandlers.removeValue(forKey: token)
    }

    public init(
        library: NotesLibraryStore = NotesLibraryStore(),
        stateStore: NotesStateStore = NotesStateStore(),
        enableWatcher: Bool = true,
        historyStore: NotesHistoryStore? = nil
    ) {
        self.library = library
        self.stateStore = stateStore
        self.enableWatcher = enableWatcher
        self.historyStore = historyStore ?? NotesHistoryStore(
            stateStore: stateStore,
            forbiddenLibraryRootURL: library.rootURL
        )

        let state = stateStore.load()
        self.sidebarWidth = NotesChromeMetrics.clampedSidebarWidth(CGFloat(state.sidebarWidth))
        self.editorFontSize = state.editorFontSize
        self.persistedCollapsed = Set(state.collapsedURLs.map(Self.canonicalPath))
        self.pinnedURLPaths = Self.deduplicatedCanonicalPaths(state.pinnedURLs)
        self.recentURLPaths = Array(
            Self.deduplicatedCanonicalPaths(state.recentURLs).prefix(Self.maxRecentEntriesCount)
        )

        reloadLibrary()

        if let lastPath = state.lastSelectedURL,
           let match = findEntry(byURLPath: Self.canonicalPath(lastPath)) {
            selectEntry(match)
        } else if let firstPage = books
            .first(where: { $0.chapters.contains(where: { !$0.items.isEmpty }) })?
            .chapters.first(where: { !$0.items.isEmpty })?
            .items.first {
            selectEntry(firstPage)
        }

        if enableWatcher {
            let watcher = NotesDirectoryWatcher(rootURL: library.rootURL) { [weak self] in
                Task { @MainActor in
                    self?.handleWatcherNotification()
                }
            }
            self.watcher = watcher
            watcher.start()
        }
    }

    public func stopWatcher() {
        watcher?.stop()
        watcher = nil
        wikiIndexTask?.cancel()
        wikiIndexTask = nil
    }

    public func setIcon(_ icon: String?, forItemAt url: URL) {
        do {
            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            try library.setIcon(icon, forItemAt: url)
            reloadLibrary()
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func setSidebarWidth(
        _ width: CGFloat,
        maxAvailableWidth: CGFloat? = nil,
        persist: Bool = false
    ) {
        let clamped = NotesChromeMetrics.clampedSidebarWidth(width, maxAvailableWidth: maxAvailableWidth)
        if abs(sidebarWidth - clamped) >= 0.5 {
            sidebarWidth = clamped
        }
        if persist {
            savePersistedState()
        }
    }

    public func resetSidebarWidth() {
        sidebarWidth = DotfilesDesignTokens.sidebarDefaultWidth
        savePersistedState()
    }

    // MARK: - Derived Properties & Shared API Collections

    public var allEntries: [NotesPageEntry] {
        books.flatMap { $0.chapters.flatMap(\.items) }
    }

    public var pinnedEntries: [NotesPageEntry] {
        let lookup = entryLookupByCanonicalPath()
        return pinnedURLPaths.compactMap { lookup[$0] }
    }

    public var recentEntries: [NotesPageEntry] {
        let lookup = entryLookupByCanonicalPath()
        return recentURLPaths.compactMap { lookup[$0] }
    }

    public var backlinks: [NotesPageEntry] {
        guard let selected = selectedEntry else { return [] }
        let selectedPath = Self.canonicalPath(selected.url)
        let titleKey = ParsedWikiLink.normalizeKey(selected.title)
        guard !titleKey.isEmpty else { return [] }

        let loc = locateEntry(url: selected.url)
        let chapterQualifiedKey = loc.map {
            ParsedWikiLink.normalizeKey("\($0.chapter.name)/\(selected.title)")
        }
        let bookChapterQualifiedKey = loc.map {
            ParsedWikiLink.normalizeKey("\($0.book.name)/\($0.chapter.name)/\(selected.title)")
        }

        var matches: [NotesPageEntry] = []
        for book in books {
            for chapter in book.chapters {
                for item in chapter.items where !item.isStandaloneDiagram {
                    let itemPath = Self.canonicalPath(item.url)
                    guard itemPath != selectedPath,
                          let targets = outgoingWikiLinksByPath[itemPath],
                          !targets.isEmpty else {
                        continue
                    }
                    let linksToSelected = targets.contains { target in
                        if target.contains("/") {
                            return target == chapterQualifiedKey || target == bookChapterQualifiedKey
                        }
                        return target == titleKey
                    }
                    if linksToSelected {
                        matches.append(item)
                    }
                }
            }
        }
        return matches
    }

    public var currentPageSnapshots: [NotesPageSnapshot] {
        _ = historyRevision
        guard let selected = selectedEntry, !selected.isStandaloneDiagram else { return [] }
        return historyStore.snapshots(for: selected.url)
    }

    public var deletedPages: [NotesDeletedPageRecord] {
        _ = historyRevision
        return historyStore.deletedPages()
    }

    public func snapshots(for entry: NotesPageEntry) -> [NotesPageSnapshot] {
        _ = historyRevision
        guard !entry.isStandaloneDiagram else { return [] }
        return historyStore.snapshots(for: entry.url)
    }

    public var totalItemCount: Int {
        books.reduce(0) { sum, book in
            sum + book.chapters.reduce(0) { $0 + $1.items.count }
        }
    }

    public var searchResults: [NotesSearchResult] {
        guard !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return library.search(query: searchQuery, in: books)
    }

    public var activeBreadcrumb: NotesBreadcrumb? {
        if case let .maximizedDiagram(url, title, returnURL) = activeMode {
            if let returnURL, let loc = locateEntry(url: returnURL) {
                return NotesBreadcrumb(bookName: loc.book.name, chapterName: loc.chapter.name, itemTitle: title)
            }
            if let loc = locateEntry(url: url) {
                return NotesBreadcrumb(bookName: loc.book.name, chapterName: loc.chapter.name, itemTitle: title)
            }
            return NotesBreadcrumb(bookName: "Diagram", chapterName: nil, itemTitle: title)
        }
        guard let selected = selectedEntry, let loc = locateEntry(url: selected.url) else { return nil }
        return NotesBreadcrumb(bookName: loc.book.name, chapterName: loc.chapter.name, itemTitle: selected.title)
    }

    public var canUndoPage: Bool { activePageUndoStack?.canUndo ?? false }
    public var canRedoPage: Bool { activePageUndoStack?.canRedo ?? false }

    // MARK: - Pins & Editor Font Size

    public func isPinned(_ entry: NotesPageEntry) -> Bool {
        pinnedURLPaths.contains(Self.canonicalPath(entry.url))
    }

    public func togglePin(_ entry: NotesPageEntry) {
        let path = Self.canonicalPath(entry.url)
        if let idx = pinnedURLPaths.firstIndex(of: path) {
            pinnedURLPaths.remove(at: idx)
        } else {
            pinnedURLPaths.append(path)
        }
        savePersistedState()
    }

    public func setEditorFontSize(_ value: Double) {
        guard value.isFinite else { return }
        let clamped = NotesPersistedState.clampedEditorFontSize(value)
        guard editorFontSize != clamped else { return }
        editorFontSize = clamped
        savePersistedState()
    }

    // MARK: - Library Loading & Filesystem Watcher

    public func reloadLibrary() {
        do {
            try library.ensureRootExists()
            let loaded = try library.loadBooks()
            let knownBookURLs = Set(loaded.map(\.url))
            let knownChapterURLs = Set(loaded.flatMap { $0.chapters.map(\.url) })

            if !hasLoadedExpansionState {
                expandedBookURLs = knownBookURLs.filter { !persistedCollapsed.contains(Self.canonicalPath($0)) }
                expandedChapterURLs = knownChapterURLs.filter { !persistedCollapsed.contains(Self.canonicalPath($0)) }
                hasLoadedExpansionState = true
            } else {
                expandedBookURLs = expandedBookURLs.intersection(knownBookURLs)
                expandedChapterURLs = expandedChapterURLs.intersection(knownChapterURLs)
            }

            books = loaded
            sidebarLoadError = nil
            refreshWikiLinkIndex(for: loaded)
            taskSummary = NotesTaskScanner.scan(books: loaded)

            if let selected = selectedEntry,
               let updated = findEntry(byURLPath: Self.canonicalPath(selected.url)) {
                if updated != selected {
                    selectedEntry = updated
                }
            } else if selectedEntry != nil {
                // Only clear selection if the file is clean; if user has unsaved/conflicted edits on an
                // externally deleted file, keep activeDocument open and flag conflict so work is not lost!
                if isPageDirty || externalConflictDetected {
                    externalConflictDetected = true
                    showToast("Active page changed or moved on disk — Keep Mine to re-save", isWarning: true)
                } else {
                    selectedEntry = nil
                    activeDocument = nil
                    activePageUndoStack = nil
                    isPageDirty = false
                    externalConflictDetected = false
                    if case .page = activeMode {
                        activeMode = .empty
                    }
                }
            }
        } catch {
            sidebarLoadError = error.localizedDescription
        }
    }

    private func handleWatcherNotification() {
        if Date() < suppressWatcherUntil {
            // Even during self-save suppression window, never ignore an unexpected disk edit on the active page.
            if case .page = activeMode,
               let pageURL = selectedEntry?.url,
               selectedEntry?.isStandaloneDiagram == false,
               let diskRaw = try? String(contentsOf: pageURL, encoding: .utf8),
               diskRaw != lastSavedDiskText {
                handleExternalFilesystemChange()
            }
            return
        }
        handleExternalFilesystemChange()
    }

    public func handleExternalFilesystemChange() {
        reloadLibrary()

        guard case .page = activeMode,
              let selected = selectedEntry,
              !selected.isStandaloneDiagram else { return }
        let pageURL = selected.url

        guard FileManager.default.fileExists(atPath: pageURL.path) else {
            if isPageDirty {
                externalConflictDetected = true
                showToast("Page removed on disk — choose Keep Mine to restore local edits", isWarning: true)
            }
            return
        }

        guard let diskRaw = try? String(contentsOf: pageURL, encoding: .utf8) else { return }
        guard diskRaw != lastSavedDiskText else { return }

        if isPageDirty || externalConflictDetected {
            externalConflictDetected = true
            showToast("Page changed on disk — choose Reload or Keep Mine", isWarning: true)
        } else {
            let doc = MarkdownBlockCodec.parse(diskRaw, pageTitle: NotesLibraryStore.displayTitle(for: pageURL))
            activeDocument = doc
            activePageUndoStack?.reset(to: doc)
            lastSavedDiskText = diskRaw
            externalConflictDetected = false
            outgoingWikiLinksByPath[Self.canonicalPath(pageURL)] = NotesWikiLinkParser.extractNormalizedTargets(from: doc)
        }
    }

    // MARK: - Selection & Navigation Guards

    @discardableResult
    private func prepareForNavigationAway(targetURL: URL? = nil) -> Bool {
        if let current = selectedEntry,
           let targetURL,
           Self.canonicalPath(current.url) == Self.canonicalPath(targetURL) {
            if externalConflictDetected {
                isSearchPopoverOpen = false
                showToast("Resolve disk conflict (Reload or Keep Mine) first", isWarning: true)
                return false
            }
            if isPageDirty {
                flushPendingSaves()
                if externalConflictDetected || isPageDirty {
                    isSearchPopoverOpen = false
                    return false
                }
            }
            return true
        }

        if externalConflictDetected {
            showToast("Resolve disk conflict (Reload or Keep Mine) before switching pages", isWarning: true)
            return false
        }

        flushPendingSaves()

        if externalConflictDetected {
            showToast("Page changed on disk — choose Reload or Keep Mine", isWarning: true)
            return false
        }

        if isPageDirty {
            showToast("Could not save current page — unsaved edits preserved", isWarning: true)
            return false
        }

        return true
    }

    public func selectEntry(_ entry: NotesPageEntry) {
        let entryCanonical = Self.canonicalPath(entry.url)
        let wasSameSelection = selectedEntry.map { Self.canonicalPath($0.url) == entryCanonical } ?? false

        guard prepareForNavigationAway(targetURL: entry.url) else { return }

        if !wasSameSelection {
            outlineTarget = nil
            if let draftURL = draftFocusURL, Self.canonicalPath(draftURL) != entryCanonical {
                draftFocusURL = nil
            }
        }

        let resolvedEntry = findEntry(byURLPath: entryCanonical) ?? entry
        selectedEntry = resolvedEntry
        isSearchPopoverOpen = false
        searchQuery = ""
        externalConflictDetected = false
        recordRecentVisit(for: resolvedEntry.url)

        if let loc = locateEntry(url: resolvedEntry.url) {
            expandedBookURLs.insert(loc.book.url)
            expandedChapterURLs.insert(loc.chapter.url)
        }

        if resolvedEntry.isStandaloneDiagram {
            activeDocument = nil
            activePageUndoStack = nil
            isPageDirty = false
            lastSavedDiskText = nil
            activeMode = .maximizedDiagram(url: resolvedEntry.url, title: resolvedEntry.title, returnToPageURL: nil)
            savePersistedState()
            return
        }

        do {
            let raw = try String(contentsOf: resolvedEntry.url, encoding: .utf8)
            let doc = MarkdownBlockCodec.parse(raw, pageTitle: resolvedEntry.title)
            activeDocument = doc
            activePageUndoStack = PageUndoStack(initial: doc)
            lastSavedDiskText = raw
            isPageDirty = false
            activeMode = .page
            outgoingWikiLinksByPath[entryCanonical] = NotesWikiLinkParser.extractNormalizedTargets(from: doc)
            savePersistedState()
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func toggleBookExpanded(_ url: URL) {
        if expandedBookURLs.contains(url) {
            expandedBookURLs.remove(url)
        } else {
            expandedBookURLs.insert(url)
        }
        savePersistedState()
    }

    public func toggleChapterExpanded(_ url: URL) {
        if expandedChapterURLs.contains(url) {
            expandedChapterURLs.remove(url)
        } else {
            expandedChapterURLs.insert(url)
        }
        savePersistedState()
    }

    public func collapseAll() {
        expandedBookURLs.removeAll()
        expandedChapterURLs.removeAll()
        savePersistedState()
    }

    public func toggleSidebar() {
        if focusMode {
            isUpdatingFocusSidebarState = true
            focusMode = false
            isUpdatingFocusSidebarState = false
            sidebarVisibleBeforeFocus = nil
            sidebarVisible = true
        } else {
            sidebarVisible.toggle()
        }
    }

    public func toggleFocusMode() {
        focusMode.toggle()
    }

    public func focusQuickSearch() {
        searchFocusTrigger &+= 1
        isSearchPopoverOpen = true
    }

    public func togglePageFind() {
        guard case .page = activeMode else { return }
        pageFindVisible.toggle()
        if pageFindVisible {
            pageFindFocusTrigger &+= 1
        } else {
            pageFindQuery = ""
        }
    }

    public func openMaximizedDiagram(url: URL, title: String, returnToPageURL: URL?) {
        if case .page = activeMode {
            flushPendingSaves()
            if externalConflictDetected || isPageDirty {
                return
            }
        }
        activeMode = .maximizedDiagram(url: url, title: title, returnToPageURL: returnToPageURL)
    }

    public func exitMaximizedDiagram() {
        guard case let .maximizedDiagram(_, _, returnURL) = activeMode else { return }
        if let returnURL, let entry = findEntry(byURLPath: Self.canonicalPath(returnURL)) {
            selectEntry(entry)
        } else if let selected = selectedEntry, !selected.isStandaloneDiagram {
            activeMode = .page
        } else {
            activeMode = .empty
        }
    }

    // MARK: - Editing & Saving

    public func updateActiveDocument(_ document: MarkdownDocument, coalesceKey: String? = nil) {
        guard activeDocument != document else { return }
        activePageUndoStack?.record(document, coalesceKey: coalesceKey)
        activeDocument = document
        isPageDirty = true
        if let selected = selectedEntry, !selected.isStandaloneDiagram {
            outgoingWikiLinksByPath[Self.canonicalPath(selected.url)] =
                NotesWikiLinkParser.extractNormalizedTargets(from: document)
            refreshTaskSummaryInMemory(for: selected, document: document)
        }
        scheduleAutosave()
    }

    public func undoActivePage() {
        guard case .page = activeMode,
              let current = activeDocument,
              let previous = activePageUndoStack?.undo(current: current) else { return }
        activeDocument = previous
        isPageDirty = true
        if let selected = selectedEntry, !selected.isStandaloneDiagram {
            outgoingWikiLinksByPath[Self.canonicalPath(selected.url)] =
                NotesWikiLinkParser.extractNormalizedTargets(from: previous)
            refreshTaskSummaryInMemory(for: selected, document: previous)
        }
        scheduleAutosave()
    }

    public func redoActivePage() {
        guard case .page = activeMode,
              let current = activeDocument,
              let next = activePageUndoStack?.redo(current: current) else { return }
        activeDocument = next
        isPageDirty = true
        if let selected = selectedEntry, !selected.isStandaloneDiagram {
            outgoingWikiLinksByPath[Self.canonicalPath(selected.url)] =
                NotesWikiLinkParser.extractNormalizedTargets(from: next)
            refreshTaskSummaryInMemory(for: selected, document: next)
        }
        scheduleAutosave()
    }

    public func chapterTaskStats(for chapter: NotesChapterEntry) -> NotesChapterTaskStats? {
        taskSummary.chapterStatsByPath[chapter.url.standardizedFileURL.path]
    }

    public func openTask(_ task: NotesTaskItem) {
        let targetPath = Self.canonicalPath(task.pageURL)
        guard let entry = findEntry(byURLPath: targetPath) else { return }
        guard prepareForNavigationAway(targetURL: entry.url) else { return }
        selectEntry(entry)
        if let doc = activeDocument,
           let matchingBlock = doc.blocks.first(where: { block in
               if case .checklistItem = block.kind {
                   return block.kind.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                       .localizedCaseInsensitiveCompare(task.text) == .orderedSame
               }
               return false
           }) {
            outlineTarget = matchingBlock.id
        }
    }

    private func refreshTaskSummaryInMemory(for entry: NotesPageEntry, document: MarkdownDocument) {
        guard let loc = locateEntry(url: entry.url) else { return }
        let pagePath = entry.url.standardizedFileURL.path
        var updatedItems = taskSummary.items.filter { $0.pageURL.standardizedFileURL.path != pagePath }
        let liveTasks = NotesTaskScanner.extractTasks(
            from: MarkdownBlockCodec.serialize(document),
            pageURL: entry.url,
            pageTitle: entry.title,
            bookName: loc.book.name,
            chapterName: loc.chapter.name
        )
        updatedItems.append(contentsOf: liveTasks)

        var statsByChapter: [String: (completed: Int, total: Int)] = [:]
        for item in updatedItems {
            let chapterKey = item.pageURL.deletingLastPathComponent().standardizedFileURL.path
            var pair = statsByChapter[chapterKey] ?? (0, 0)
            pair.total += 1
            if item.checked { pair.completed += 1 }
            statsByChapter[chapterKey] = pair
        }
        let chapterStats = statsByChapter.mapValues { NotesChapterTaskStats(completed: $0.completed, total: $0.total) }
        taskSummary = NotesLibraryTaskSummary(items: updatedItems, chapterStatsByPath: chapterStats)
    }

    private func scheduleAutosave() {
        autosaveTask?.cancel()
        guard !externalConflictDetected else { return }
        autosaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.saveActivePageImmediately()
        }
    }

    public func saveActivePageImmediately() {
        autosaveTask?.cancel()
        autosaveTask = nil
        guard !externalConflictDetected else { return }
        guard isPageDirty,
              let entry = selectedEntry,
              !entry.isStandaloneDiagram,
              let doc = activeDocument else { return }

        let serialized = MarkdownBlockCodec.serialize(doc)

        // Never silently overwrite an unacknowledged external change or unreadable file on disk.
        if let expectedDisk = lastSavedDiskText {
            if FileManager.default.fileExists(atPath: entry.url.path) {
                let currentDisk: String
                do {
                    currentDisk = try String(contentsOf: entry.url, encoding: .utf8)
                } catch {
                    externalConflictDetected = true
                    alertErrorMessage = "Could not verify “\(entry.title)” on disk before saving: \(error.localizedDescription)"
                    showToast("Could not read page on disk — choose Reload or Keep Mine", isWarning: true)
                    return
                }
                if currentDisk != expectedDisk,
                   currentDisk != serialized {
                    externalConflictDetected = true
                    showToast("Page changed on disk — choose Reload or Keep Mine", isWarning: true)
                    return
                }
            } else {
                // Active file disappeared externally while local edits were unsaved.
                externalConflictDetected = true
                showToast("Page removed on disk — choose Keep Mine to re-save", isWarning: true)
                return
            }
        }

        let previousDisk = lastSavedDiskText
        do {
            if let previousDisk,
               !previousDisk.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                _ = try? historyStore.recordSnapshot(
                    for: entry.url,
                    title: entry.title,
                    content: previousDisk,
                    reason: "Previous version"
                )
            }

            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            try FileManager.default.createDirectory(
                at: entry.url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try library.savePage(doc, to: entry.url)
            lastSavedDiskText = serialized
            isPageDirty = false
            externalConflictDetected = false

            let pathKey = Self.canonicalPath(entry.url)
            outgoingWikiLinksByPath[pathKey] = NotesWikiLinkParser.extractNormalizedTargets(from: doc)
            cachedWikiSignaturesByPath[pathKey] = Self.fileSignature(for: entry.url)

            let hadPreviousNonEmpty = !(previousDisk?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let hasCurrentNonEmpty = !serialized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if hasCurrentNonEmpty || hadPreviousNonEmpty {
                _ = try? historyStore.recordSnapshot(
                    for: entry.url,
                    title: entry.title,
                    content: serialized,
                    reason: "Saved"
                )
                historyRevision &+= 1
            }
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func flushPendingSaves() {
        flushPendingSavesInternal(includeTitleCommit: true)
    }

    private func flushPendingSavesInternal(includeTitleCommit: Bool) {
        if includeTitleCommit && !isCommittingTitleFlush {
            isCommittingTitleFlush = true
            defer { isCommittingTitleFlush = false }
            activePageCommitTitleAction?()
        }

        guard !isFlushingContentHandlers else { return }
        isFlushingContentHandlers = true
        defer { isFlushingContentHandlers = false }

        for handler in flushHandlers.values {
            handler()
        }
        activeDiagramSaveAction?()
        if isPageDirty && !externalConflictDetected {
            saveActivePageImmediately()
        }
    }

    public func reloadActivePageFromDisk() {
        guard let entry = selectedEntry, !entry.isStandaloneDiagram else { return }
        do {
            // Preserve dirty local edits in private history before reloading external disk text.
            if isPageDirty, let localDoc = activeDocument {
                let localText = MarkdownBlockCodec.serialize(localDoc)
                if !localText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    _ = try? historyStore.recordSnapshot(
                        for: entry.url,
                        title: entry.title,
                        content: localText,
                        reason: "Local edits before reload"
                    )
                    historyRevision &+= 1
                }
            }

            let raw = try String(contentsOf: entry.url, encoding: .utf8)
            let doc = MarkdownBlockCodec.parse(raw, pageTitle: entry.title)
            activeDocument = doc
            activePageUndoStack?.reset(to: doc)
            lastSavedDiskText = raw
            isPageDirty = false
            externalConflictDetected = false
            let pathKey = Self.canonicalPath(entry.url)
            outgoingWikiLinksByPath[pathKey] = NotesWikiLinkParser.extractNormalizedTargets(from: doc)
            cachedWikiSignaturesByPath[pathKey] = Self.fileSignature(for: entry.url)
            showToast("Reloaded “\(entry.title)” from disk")
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func dismissConflictKeepMine() {
        if let entry = selectedEntry, !entry.isStandaloneDiagram {
            if let diskRaw = try? String(contentsOf: entry.url, encoding: .utf8) {
                if !diskRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    _ = try? historyStore.recordSnapshot(
                        for: entry.url,
                        title: entry.title,
                        content: diskRaw,
                        reason: "External disk version"
                    )
                    historyRevision &+= 1
                }
                // Acknowledge current disk text so saveActivePageImmediately writes local edits cleanly.
                lastSavedDiskText = diskRaw
            } else {
                lastSavedDiskText = nil
            }
        }
        externalConflictDetected = false
        isPageDirty = true
        saveActivePageImmediately()
        if findEntry(byURLPath: selectedEntry.map { Self.canonicalPath($0.url) } ?? "") == nil {
            reloadLibrary()
        }
        showToast("Kept local edits")
    }

    // MARK: - Instant Drafts, Daily Note, Quick Capture & Wiki Links

    public func startDraft(in chapterURL: URL) {
        guard prepareForNavigationAway() else { return }
        inlinePrompt = nil
        isSearchPopoverOpen = false

        do {
            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            let standardizedChapter = chapterURL.standardizedFileURL
            try FileManager.default.createDirectory(at: standardizedChapter, withIntermediateDirectories: true)
            let page = try library.createPage(named: "Untitled", in: standardizedChapter)
            let bookURL = standardizedChapter.deletingLastPathComponent().standardizedFileURL
            expandedBookURLs.insert(bookURL)
            expandedChapterURLs.insert(standardizedChapter)
            reloadLibrary()
            let resolved = findEntry(byURLPath: Self.canonicalPath(page.url)) ?? page
            selectEntry(resolved)
            draftFocusURL = resolved.url
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func createPageInActiveContext() {
        guard prepareForNavigationAway() else { return }
        do {
            let targetChapterURL = try resolveActiveOrDefaultInboxChapterURL()
            startDraft(in: targetChapterURL)
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func openDailyNote() {
        openDailyNote(for: Date(), calendar: .current)
    }

    public func openDailyNote(for date: Date, calendar: Calendar = .current) {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let isoTitle = String(
            format: "%04d-%02d-%02d",
            components.year ?? 1970,
            components.month ?? 1,
            components.day ?? 1
        )

        do {
            let existingJournalDir = findExistingDirectory(
                namedCaseInsensitive: Self.dailyJournalBookName,
                in: library.rootURL
            )
            let existingDailyDir = existingJournalDir.flatMap {
                findExistingDirectory(namedCaseInsensitive: Self.dailyJournalChapterName, in: $0)
            }
            let existingNoteURL = existingDailyDir.flatMap {
                findExistingMarkdownFile(namedCaseInsensitive: isoTitle, in: $0)
            }

            if let existingURL = existingNoteURL {
                guard prepareForNavigationAway(targetURL: existingURL) else { return }
                if findEntry(byURLPath: Self.canonicalPath(existingURL)) == nil {
                    reloadLibrary()
                }
                let entry = findEntry(byURLPath: Self.canonicalPath(existingURL))
                    ?? NotesPageEntry(
                        url: existingURL.standardizedFileURL,
                        title: NotesLibraryStore.displayTitle(for: existingURL),
                        isStandaloneDiagram: false
                    )
                selectEntry(entry)
                return
            }

            guard prepareForNavigationAway() else { return }
            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            let (_, chapterURL) = try ensureBookAndChapter(
                bookName: Self.dailyJournalBookName,
                bookIcon: "calendar",
                chapterName: Self.dailyJournalChapterName,
                chapterIcon: "sun.max"
            )
            let created = try library.createPage(named: isoTitle, in: chapterURL, initialContent: "")
            reloadLibrary()
            let resolved = findEntry(byURLPath: Self.canonicalPath(created.url)) ?? created
            selectEntry(resolved)
            draftFocusURL = resolved.url
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    @discardableResult
    public func captureNote(_ text: String) -> Bool {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let trimmed = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        do {
            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            let inboxChapterURL = try resolveOrCreateCaptureInboxChapterURL()
            let baseTitle = Self.deriveCaptureTitle(from: trimmed)
            let created = try library.createPage(
                named: baseTitle,
                in: inboxChapterURL,
                initialContent: trimmed
            )

            let createdPath = Self.canonicalPath(created.url)
            outgoingWikiLinksByPath[createdPath] = NotesWikiLinkParser.extractNormalizedTargets(from: trimmed)
            cachedWikiSignaturesByPath[createdPath] = Self.fileSignature(for: created.url)

            _ = try? historyStore.recordSnapshot(
                for: created.url,
                title: created.title,
                content: trimmed,
                reason: "Captured"
            )
            historyRevision &+= 1

            // Reload book tree without touching activeDocument, isPageDirty, or externalConflictDetected.
            reloadLibrary()
            showToast("Captured “\(created.title)” to Inbox")
            return true
        } catch {
            alertErrorMessage = error.localizedDescription
            showToast("Could not capture note", isWarning: true)
            return false
        }
    }

    public func openWikiLink(_ title: String) {
        guard let parsed = NotesWikiLinkParser.parseTarget(title) else { return }

        // Intra-page heading link `[[#Heading]]`
        if parsed.pageTarget.isEmpty {
            if let heading = parsed.headingTarget {
                applyHeadingOutlineTarget(named: heading)
            }
            return
        }

        let matches = resolveWikiLinkCandidates(for: parsed.pageTarget)

        if matches.count == 1 {
            let target = matches[0]
            guard prepareForNavigationAway(targetURL: target.url) else { return }
            selectEntry(target)
            if let heading = parsed.headingTarget {
                applyHeadingOutlineTarget(named: heading)
            }
            return
        }

        if matches.count > 1 {
            let displayQuery = parsed.pageTarget.split(separator: "/").last.map(String.init) ?? parsed.pageTarget
            searchQuery = displayQuery
            focusQuickSearch()
            showToast("Multiple pages match “\(displayQuery)” — choose in Quick Search")
            return
        }

        // Zero existing matches: create the target page in the active chapter (or default Notebook/Inbox).
        guard prepareForNavigationAway() else { return }
        let leafTitle = parsed.pageTarget.split(separator: "/").last.map(String.init) ?? parsed.pageTarget
        let cleanTitle = NotesLibraryStore.sanitizeFileName(leafTitle)
        guard !cleanTitle.isEmpty else { return }

        do {
            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            let chapterURL = try resolveTargetChapterForNewWikiPage(pageTarget: parsed.pageTarget)
            let created = try library.createPage(named: cleanTitle, in: chapterURL, initialContent: "")
            reloadLibrary()
            let resolved = findEntry(byURLPath: Self.canonicalPath(created.url)) ?? created
            selectEntry(resolved)
            draftFocusURL = resolved.url
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Version History & Deleted Page Recovery

    @discardableResult
    public func restoreSnapshot(_ snapshot: NotesPageSnapshot) -> Bool {
        let targetCanonical = Self.canonicalPath(snapshot.pagePath)
        let isCurrentPage = selectedEntry.map { Self.canonicalPath($0.url) == targetCanonical } ?? false

        if !isCurrentPage {
            guard prepareForNavigationAway() else { return false }
        }

        let targetURL = URL(fileURLWithPath: targetCanonical).standardizedFileURL
        guard isStrictlyInsideLibraryRoot(targetURL) else {
            alertErrorMessage = "Cannot restore snapshot outside the Notes library."
            return false
        }

        do {
            if isCurrentPage && !isFlushingContentHandlers {
                isFlushingContentHandlers = true
                for handler in flushHandlers.values {
                    handler()
                }
                isFlushingContentHandlers = false
            }

            // Capture current unsaved or disk content as a reversible snapshot before restoring.
            if isCurrentPage, isPageDirty, let localDoc = activeDocument {
                let localText = MarkdownBlockCodec.serialize(localDoc)
                if !localText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   localText != snapshot.content {
                    _ = try? historyStore.recordSnapshot(
                        for: targetURL,
                        title: NotesLibraryStore.displayTitle(for: targetURL),
                        content: localText,
                        reason: "Before restore"
                    )
                }
            }
            if FileManager.default.fileExists(atPath: targetURL.path),
               let currentDisk = try? String(contentsOf: targetURL, encoding: .utf8),
               !currentDisk.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               currentDisk != snapshot.content {
                _ = try? historyStore.recordSnapshot(
                    for: targetURL,
                    title: NotesLibraryStore.displayTitle(for: targetURL),
                    content: currentDisk,
                    reason: "Before restore"
                )
            }

            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            try FileManager.default.createDirectory(
                at: targetURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data(snapshot.content.utf8).write(to: targetURL, options: .atomic)

            _ = try? historyStore.recordSnapshot(
                for: targetURL,
                title: NotesLibraryStore.displayTitle(for: targetURL),
                content: snapshot.content,
                reason: "Restored"
            )
            historyRevision &+= 1

            let pageTitle = NotesLibraryStore.displayTitle(for: targetURL)
            let restoredDoc = MarkdownBlockCodec.parse(snapshot.content, pageTitle: pageTitle)
            outgoingWikiLinksByPath[targetCanonical] = NotesWikiLinkParser.extractNormalizedTargets(from: restoredDoc)
            cachedWikiSignaturesByPath[targetCanonical] = Self.fileSignature(for: targetURL)

            reloadLibrary()

            if isCurrentPage {
                activeDocument = restoredDoc
                activePageUndoStack = PageUndoStack(initial: restoredDoc)
                lastSavedDiskText = snapshot.content
                isPageDirty = false
                externalConflictDetected = false
                activeMode = .page
            } else if let entry = findEntry(byURLPath: targetCanonical) {
                selectEntry(entry)
            }

            showToast("Restored “\(pageTitle)”")
            return true
        } catch {
            alertErrorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    public func restoreDeletedPage(_ record: NotesDeletedPageRecord) -> Bool {
        guard prepareForNavigationAway() else { return false }

        let safeBook = {
            let cleaned = NotesLibraryStore.sanitizeFileName(record.bookName)
            return cleaned.isEmpty ? Self.defaultBookName : cleaned
        }()
        let safeChapter = {
            let cleaned = NotesLibraryStore.sanitizeFileName(record.chapterName)
            return cleaned.isEmpty ? Self.defaultInboxChapterName : cleaned
        }()
        let safeTitle = {
            let cleaned = NotesLibraryStore.sanitizeFileName(record.title)
            return cleaned.isEmpty ? "Recovered Note" : cleaned
        }()

        var writtenAssetURLs: [URL] = []
        do {
            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            let (bookURL, chapterURL) = try ensureBookAndChapter(
                bookName: safeBook,
                bookIcon: "book.closed",
                chapterName: safeChapter,
                chapterIcon: "folder"
            )
            guard isStrictlyInsideLibraryRoot(chapterURL) else {
                alertErrorMessage = "Cannot recover page outside the Notes library."
                return false
            }

            let ext = record.isStandaloneDiagram ? NotesLibraryStore.diagramExtension : ".md"
            let targetURL = uniqueRecoveredFileURL(preferredStem: safeTitle, ext: ext, in: chapterURL)
            guard isStrictlyInsideLibraryRoot(targetURL) else {
                alertErrorMessage = "Cannot recover page outside the Notes library."
                return false
            }

            var finalContent = record.content
            if !record.isStandaloneDiagram && !record.assets.isEmpty {
                let assetsDir = chapterURL
                    .appendingPathComponent(NotesLibraryStore.assetsFolderName, isDirectory: true)
                    .standardizedFileURL
                guard !isSymbolicLink(assetsDir), isStrictlyInsideLibraryRoot(assetsDir) else {
                    alertErrorMessage = "Cannot recover assets into an unsafe assets folder."
                    return false
                }
                if FileManager.default.fileExists(atPath: assetsDir.path) {
                    var isDir: ObjCBool = false
                    guard FileManager.default.fileExists(atPath: assetsDir.path, isDirectory: &isDir),
                          isDir.boolValue else {
                        alertErrorMessage = "Cannot recover assets because “\(NotesLibraryStore.assetsFolderName)” is not a directory."
                        return false
                    }
                } else {
                    try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
                }
                guard !isSymbolicLink(assetsDir), isStrictlyInsideLibraryRoot(assetsDir) else {
                    alertErrorMessage = "Cannot recover assets into an unsafe assets folder."
                    return false
                }

                for asset in record.assets {
                    guard MarkdownBlockCodec.isSafeInlineAssetRelativePath(asset.originalRelativePath) else {
                        cleanupRecoveredFiles(writtenAssetURLs)
                        alertErrorMessage = "Cannot recover page: unsafe asset path “\(asset.originalRelativePath)”."
                        return false
                    }
                    guard let data = historyStore.loadBackedUpAssetData(for: asset) else {
                        cleanupRecoveredFiles(writtenAssetURLs)
                        alertErrorMessage = "Cannot recover page: backed-up asset “\(asset.originalRelativePath)” is missing or unreadable."
                        return false
                    }
                    let originalFileName = URL(fileURLWithPath: asset.originalRelativePath).lastPathComponent
                    guard !originalFileName.isEmpty,
                          originalFileName != ".",
                          originalFileName != "..",
                          !originalFileName.contains("/"),
                          !originalFileName.contains("\\"),
                          !originalFileName.contains("\0") else {
                        cleanupRecoveredFiles(writtenAssetURLs)
                        alertErrorMessage = "Cannot recover page: invalid asset filename “\(asset.originalRelativePath)”."
                        return false
                    }

                    let dstAssetURL = uniqueRecoveredAssetURL(originalFileName: originalFileName, in: assetsDir)
                    let newRelPath = "\(NotesLibraryStore.assetsFolderName)/\(dstAssetURL.lastPathComponent)"
                    guard let validatedAssetURL = NotesLibraryStore.validatedInlineAssetURL(
                              relativePath: newRelPath,
                              inChapter: chapterURL
                          ),
                          validatedAssetURL.deletingLastPathComponent().standardizedFileURL == assetsDir,
                          !isSymbolicLink(validatedAssetURL),
                          !itemExistsOrIsSymlink(at: validatedAssetURL),
                          isStrictlyInsideLibraryRoot(validatedAssetURL) else {
                        cleanupRecoveredFiles(writtenAssetURLs)
                        alertErrorMessage = "Cannot recover page: unsafe destination for asset “\(asset.originalRelativePath)”."
                        return false
                    }

                    try data.write(to: validatedAssetURL, options: .withoutOverwriting)
                    writtenAssetURLs.append(validatedAssetURL)
                    if newRelPath != asset.originalRelativePath {
                        finalContent = MarkdownBlockCodec.rewritingInlineAssetLink(
                            in: finalContent,
                            from: asset.originalRelativePath,
                            to: newRelPath
                        )
                    }
                }
            }

            guard !itemExistsOrIsSymlink(at: targetURL) else {
                cleanupRecoveredFiles(writtenAssetURLs)
                alertErrorMessage = "Cannot recover page because destination already exists."
                return false
            }
            try Data(finalContent.utf8).write(to: targetURL, options: .withoutOverwriting)

            let originalCanonical = Self.canonicalPath(record.originalPath)
            let targetCanonical = Self.canonicalPath(targetURL)
            if targetCanonical == originalCanonical
                || !itemExistsOrIsSymlink(at: URL(fileURLWithPath: originalCanonical)) {
                historyStore.remapPaths(fromPath: record.originalPath, toPath: targetCanonical)
            }
            if !record.isStandaloneDiagram && !finalContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                _ = try? historyStore.recordSnapshot(
                    for: targetURL,
                    title: NotesLibraryStore.displayTitle(for: targetURL),
                    content: finalContent,
                    reason: "Recovered"
                )
            }
            try? historyStore.removeDeletedPage(id: record.id)
            historyRevision &+= 1

            expandedBookURLs.insert(bookURL)
            expandedChapterURLs.insert(chapterURL)
            reloadLibrary()

            let restoredEntry = findEntry(byURLPath: targetCanonical)
                ?? NotesPageEntry(
                    url: targetURL,
                    title: NotesLibraryStore.displayTitle(for: targetURL),
                    isStandaloneDiagram: record.isStandaloneDiagram
                )
            selectEntry(restoredEntry)
            showToast("Recovered “\(restoredEntry.title)”")
            return true
        } catch {
            cleanupRecoveredFiles(writtenAssetURLs)
            alertErrorMessage = error.localizedDescription
            return false
        }
    }

    public func permanentlyDeleteRecord(_ record: NotesDeletedPageRecord) {
        try? historyStore.removeDeletedPage(id: record.id)
        historyRevision &+= 1
    }

    // MARK: - Inline Prompt Helpers

    public func promptNewBook() {
        inlinePrompt = NotesInlinePrompt(
            title: "New Book",
            placeholder: "Projects, Education, Personal…",
            confirmLabel: "Create Book",
            text: "",
            action: .createBook
        )
    }

    public func promptNewChapter(in bookURL: URL) {
        inlinePrompt = NotesInlinePrompt(
            title: "New Chapter",
            placeholder: "Project or topic name",
            confirmLabel: "Create Chapter",
            text: "",
            action: .createChapter(bookURL: bookURL)
        )
    }

    public func promptNewPage(in chapterURL: URL) {
        inlinePrompt = NotesInlinePrompt(
            title: "New Page",
            placeholder: "Page title",
            confirmLabel: "Create Page",
            text: "",
            action: .createPage(chapterURL: chapterURL)
        )
    }

    public func promptNewDiagram(in chapterURL: URL) {
        inlinePrompt = NotesInlinePrompt(
            title: "New Diagram",
            placeholder: "System Flow",
            confirmLabel: "Create Diagram",
            text: "",
            action: .createDiagram(chapterURL: chapterURL)
        )
    }

    public func promptRename(url: URL, title: String, kind: NotesEntryKind) {
        inlinePrompt = NotesInlinePrompt(
            title: "Rename",
            placeholder: "New name",
            confirmLabel: "Rename",
            text: title,
            action: .rename(url: url, kind: kind)
        )
    }

    public func submitInlinePrompt() {
        guard let prompt = inlinePrompt else { return }
        let name = prompt.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        inlinePrompt = nil

        switch prompt.action {
        case .createBook:
            createBook(named: name)
        case let .createChapter(bookURL):
            createChapter(named: name, in: bookURL)
        case let .createPage(chapterURL):
            createPage(named: name, in: chapterURL)
        case let .createDiagram(chapterURL):
            createStandaloneDiagram(named: name, in: chapterURL)
        case let .rename(url, kind):
            renameEntry(url: url, kind: kind, to: name)
        }
    }

    // MARK: - CRUD Actions

    public func createBook(named name: String) {
        do {
            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            let book = try library.createBook(named: name, icon: "book.closed")
            expandedBookURLs.insert(book.url)
            reloadLibrary()
            savePersistedState()
            showToast("Created book “\(book.name)”")
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func createStarterBook() {
        guard prepareForNavigationAway() else { return }
        do {
            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            let book = try library.createStarterBook()
            expandedBookURLs.insert(book.url)
            if let ch = book.chapters.first {
                expandedChapterURLs.insert(ch.url)
            }
            reloadLibrary()
            if let firstPage = book.chapters.first?.items.first {
                selectEntry(firstPage)
            }
            showToast("Created starter book “Projects”")
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func createChapter(named name: String, in bookURL: URL) {
        do {
            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            let chapter = try library.createChapter(named: name, in: bookURL)
            expandedBookURLs.insert(bookURL.standardizedFileURL)
            expandedChapterURLs.insert(chapter.url)
            reloadLibrary()
            savePersistedState()
            showToast("Created chapter “\(chapter.name)”")
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func createPage(named name: String, in chapterURL: URL) {
        guard prepareForNavigationAway() else { return }
        do {
            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            let page = try library.createPage(named: name, in: chapterURL)
            reloadLibrary()
            selectEntry(page)
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func createStandaloneDiagram(named name: String, in chapterURL: URL) {
        guard prepareForNavigationAway() else { return }
        do {
            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            let diagram = try library.createStandaloneDiagram(named: name, in: chapterURL)
            reloadLibrary()
            selectEntry(diagram)
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func createDiagramInActiveContext() {
        if let selected = selectedEntry {
            promptNewDiagram(in: selected.url.deletingLastPathComponent())
        } else if let ch = books.first(where: { !$0.chapters.isEmpty })?.chapters.first {
            promptNewDiagram(in: ch.url)
        } else if let book = books.first {
            promptNewChapter(in: book.url)
        } else {
            promptNewBook()
        }
    }

    public func renameEntry(url: URL, kind: NotesEntryKind, to newName: String) {
        let oldCanonical = Self.canonicalPath(url)
        let cleanTarget = NotesLibraryStore.sanitizeFileName(newName)
        guard !cleanTarget.isEmpty else {
            alertErrorMessage = NotesLibraryError.invalidName.localizedDescription
            return
        }

        // Guard duplicate post-rename blur callback when SwiftUI unmounts a title TextField that already committed.
        if !FileManager.default.fileExists(atPath: url.path),
           let alreadyRenamedURL = completedRenameTargetsByOldPath[oldCanonical],
           FileManager.default.fileExists(atPath: alreadyRenamedURL.path),
           NotesLibraryStore.displayTitle(for: alreadyRenamedURL) == cleanTarget {
            return
        }

        if externalConflictDetected {
            let affectsSelected = selectedEntry.map { sel in
                let selPath = Self.canonicalPath(sel.url)
                return selPath == oldCanonical || selPath.hasPrefix(oldCanonical + "/")
            } ?? false
            if affectsSelected {
                showToast("Resolve disk conflict before renaming", isWarning: true)
                return
            }
        }

        let isRenamingSelectedLeaf = selectedEntry.map { Self.canonicalPath($0.url) == oldCanonical } ?? false
        flushPendingSavesInternal(includeTitleCommit: !isRenamingSelectedLeaf)

        if isRenamingSelectedLeaf && (externalConflictDetected || isPageDirty) {
            return
        }

        do {
            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            let newURL: URL
            switch kind {
            case .book:
                newURL = try library.renameBook(at: url, to: newName)
            case .chapter:
                newURL = try library.renameChapter(at: url, to: newName)
            case .page, .standaloneDiagram:
                newURL = try library.renamePage(at: url, to: newName)
            }

            let newCanonical = Self.canonicalPath(newURL)
            completedRenameTargetsByOldPath[oldCanonical] = newURL
            completedRenameTargetsByOldPath.removeValue(forKey: newCanonical)

            remapWorkspacePathsAndSelection(from: url, to: newURL)
            savePersistedState()
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func duplicatePage(_ entry: NotesPageEntry) {
        guard prepareForNavigationAway() else { return }
        do {
            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            let copy = try library.duplicatePage(at: entry.url)
            reloadLibrary()
            selectEntry(copy)
            showToast("Duplicated “\(entry.title)”")
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func moveEntry(url: URL, toParent parentURL: URL) {
        let oldCanonical = Self.canonicalPath(url)
        if externalConflictDetected {
            let affectsSelected = selectedEntry.map { sel in
                let selPath = Self.canonicalPath(sel.url)
                return selPath == oldCanonical || selPath.hasPrefix(oldCanonical + "/")
            } ?? false
            if affectsSelected {
                showToast("Resolve disk conflict before moving", isWarning: true)
                return
            }
        }

        flushPendingSaves()
        if externalConflictDetected || isPageDirty {
            let affectsSelected = selectedEntry.map { sel in
                let selPath = Self.canonicalPath(sel.url)
                return selPath == oldCanonical || selPath.hasPrefix(oldCanonical + "/")
            } ?? false
            if affectsSelected {
                return
            }
        }

        do {
            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            let standardizedParent = parentURL.standardizedFileURL
            let newURL = try library.moveItem(at: url, toParent: standardizedParent)

            if books.contains(where: { Self.canonicalPath($0.url) == Self.canonicalPath(standardizedParent) }) {
                expandedBookURLs.insert(standardizedParent)
            } else {
                expandedChapterURLs.insert(standardizedParent)
                expandedBookURLs.insert(standardizedParent.deletingLastPathComponent().standardizedFileURL)
            }

            remapWorkspacePathsAndSelection(from: url, to: newURL)
            savePersistedState()
            showToast("Moved item")
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func requestDelete(url: URL, title: String, kind: NotesEntryKind) {
        var childCount = 0
        var exclusiveCount = 0
        var sharedCount = 0

        switch kind {
        case .book:
            if let book = books.first(where: { $0.url == url }) {
                childCount = book.chapters.reduce(0) { $0 + $1.items.count }
            }
        case .chapter:
            if let chapter = books.flatMap(\.chapters).first(where: { $0.url == url }) {
                childCount = chapter.items.count
            }
        case .page:
            let assets = library.sharedAssetCount(whenDeletingPageAt: url)
            exclusiveCount = assets.exclusiveAssets.count
            sharedCount = assets.sharedAssets.count
        case .standaloneDiagram:
            break
        }

        pendingDelete = NotesPendingDelete(
            url: url,
            title: title,
            kind: kind,
            childCount: childCount,
            exclusiveAssetCount: exclusiveCount,
            sharedAssetCount: sharedCount
        )
    }

    public func confirmPendingDelete() {
        guard let pending = pendingDelete else { return }
        pendingDelete = nil
        deleteEntry(url: pending.url)
    }

    public func deleteEntry(url: URL) {
        var effectiveURL = url.standardizedFileURL
        var deletedCanonical = Self.canonicalPath(effectiveURL)
        var deletedPrefix = deletedCanonical + "/"

        let wasSelectedLeaf = selectedEntry.map { Self.canonicalPath($0.url) == deletedCanonical } ?? false
        var affectsSelected = selectedEntry.map { sel in
            let selPath = Self.canonicalPath(sel.url)
            return selPath == deletedCanonical || selPath.hasPrefix(deletedPrefix)
        } ?? false

        if affectsSelected && externalConflictDetected {
            alertErrorMessage = "Resolve the disk conflict (Reload or Keep Mine) before deleting."
            showToast("Resolve disk conflict before deleting", isWarning: true)
            return
        }

        if affectsSelected {
            let selectedPathBeforeFlush = selectedEntry.map { Self.canonicalPath($0.url) }
            flushPendingSaves()

            // If flushing committed a pending title rename on the selected leaf, follow the new path
            // instead of attempting to archive/delete the stale pre-rename URL.
            if wasSelectedLeaf,
               let currentSelected = selectedEntry,
               let previousPath = selectedPathBeforeFlush,
               Self.canonicalPath(currentSelected.url) != previousPath {
                effectiveURL = currentSelected.url.standardizedFileURL
                deletedCanonical = Self.canonicalPath(effectiveURL)
                deletedPrefix = deletedCanonical + "/"
            }

            affectsSelected = selectedEntry.map { sel in
                let selPath = Self.canonicalPath(sel.url)
                return selPath == deletedCanonical || selPath.hasPrefix(deletedPrefix)
            } ?? false

            if affectsSelected && (externalConflictDetected || isPageDirty) {
                if externalConflictDetected {
                    alertErrorMessage = "Resolve the disk conflict (Reload or Keep Mine) before deleting."
                    showToast("Resolve disk conflict before deleting", isWarning: true)
                } else {
                    if alertErrorMessage == nil {
                        alertErrorMessage = "Could not save active edits before deleting. Deletion was cancelled to protect your changes."
                    }
                    showToast("Could not save active edits — deletion cancelled", isWarning: true)
                }
                return
            }
        }

        do {
            try archiveItemsBeforeDelete(at: effectiveURL)

            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            let removedSelection = affectsSelected

            _ = try library.deleteItem(at: effectiveURL)

            pinnedURLPaths.removeAll { $0 == deletedCanonical || $0.hasPrefix(deletedPrefix) }
            recentURLPaths.removeAll { $0 == deletedCanonical || $0.hasPrefix(deletedPrefix) }
            for key in outgoingWikiLinksByPath.keys where key == deletedCanonical || key.hasPrefix(deletedPrefix) {
                outgoingWikiLinksByPath.removeValue(forKey: key)
                cachedWikiSignaturesByPath.removeValue(forKey: key)
            }
            if let draft = draftFocusURL {
                let draftPath = Self.canonicalPath(draft)
                if draftPath == deletedCanonical || draftPath.hasPrefix(deletedPrefix) {
                    draftFocusURL = nil
                }
            }

            if removedSelection {
                autosaveTask?.cancel()
                selectedEntry = nil
                activeDocument = nil
                activePageUndoStack = nil
                lastSavedDiskText = nil
                outlineTarget = nil
                isPageDirty = false
                externalConflictDetected = false
                activeMode = .empty
            }
            reloadLibrary()
            savePersistedState()
        } catch {
            alertErrorMessage = "Could not delete item: \(error.localizedDescription)"
            showToast("Deletion aborted — could not archive item safely", isWarning: true)
        }
    }

    public func reorderEntries(in parentURL: URL, orderedFileNames: [String]) {
        do {
            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            try library.reorderEntries(in: parentURL, orderedFileNames: orderedFileNames)
            reloadLibrary()
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func showToast(_ message: String, isWarning: Bool = false) {
        toastTask?.cancel()
        toastMessage = message
        toastIsWarning = isWarning
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.6))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    // MARK: - Path Remapping, Wiki Indexing & Recovery Helpers

    private static func canonicalPath(_ url: URL) -> String {
        url.standardizedFileURL.path
    }

    private static func canonicalPath(_ rawPath: String) -> String {
        URL(fileURLWithPath: rawPath).standardizedFileURL.path
    }

    private static func deduplicatedCanonicalPaths(_ paths: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for raw in paths {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let canonical = canonicalPath(trimmed)
            if seen.insert(canonical).inserted {
                result.append(canonical)
            }
        }
        return result
    }

    private static func remapPath(_ path: String, from oldPath: String, to newPath: String) -> String {
        if path == oldPath {
            return newPath
        }
        let prefix = oldPath.hasSuffix("/") ? oldPath : oldPath + "/"
        if path.hasPrefix(prefix) {
            let suffix = String(path.dropFirst(prefix.count))
            return canonicalPath(newPath + "/" + suffix)
        }
        return path
    }

    private static func remapURL(_ url: URL, from oldPath: String, to newPath: String) -> URL {
        let current = canonicalPath(url)
        let mapped = remapPath(current, from: oldPath, to: newPath)
        return mapped == current ? url : URL(fileURLWithPath: mapped).standardizedFileURL
    }

    private func remapWorkspacePathsAndSelection(from oldURL: URL, to newURL: URL) {
        let oldPath = Self.canonicalPath(oldURL)
        let newPath = Self.canonicalPath(newURL)
        guard oldPath != newPath else {
            reloadLibrary()
            return
        }

        let oldSelectedPath = selectedEntry.map { Self.canonicalPath($0.url) }
        let remappedSelectedPath = oldSelectedPath.map { Self.remapPath($0, from: oldPath, to: newPath) }
        let selectionWasAffected = (oldSelectedPath != nil && oldSelectedPath != remappedSelectedPath)
        let prevMode = activeMode

        expandedBookURLs = Set(expandedBookURLs.map { Self.remapURL($0, from: oldPath, to: newPath) })
        expandedChapterURLs = Set(expandedChapterURLs.map { Self.remapURL($0, from: oldPath, to: newPath) })
        persistedCollapsed = Set(persistedCollapsed.map { Self.remapPath($0, from: oldPath, to: newPath) })
        pinnedURLPaths = Self.deduplicatedCanonicalPaths(
            pinnedURLPaths.map { Self.remapPath($0, from: oldPath, to: newPath) }
        )
        recentURLPaths = Array(
            Self.deduplicatedCanonicalPaths(
                recentURLPaths.map { Self.remapPath($0, from: oldPath, to: newPath) }
            ).prefix(Self.maxRecentEntriesCount)
        )
        if let draft = draftFocusURL {
            draftFocusURL = Self.remapURL(draft, from: oldPath, to: newPath)
        }

        var remappedLinks: [String: Set<String>] = [:]
        for (key, value) in outgoingWikiLinksByPath {
            remappedLinks[Self.remapPath(key, from: oldPath, to: newPath)] = value
        }
        outgoingWikiLinksByPath = remappedLinks

        var remappedSigs: [String: FileSignature] = [:]
        for (key, value) in cachedWikiSignaturesByPath {
            remappedSigs[Self.remapPath(key, from: oldPath, to: newPath)] = value
        }
        cachedWikiSignaturesByPath = remappedSigs

        historyStore.remapPaths(fromPath: oldPath, toPath: newPath)
        historyRevision &+= 1

        reloadLibrary()

        if selectionWasAffected,
           let targetPath = remappedSelectedPath,
           let updated = findEntry(byURLPath: targetPath) {
            selectedEntry = updated
            if !updated.isStandaloneDiagram {
                if let raw = try? String(contentsOf: updated.url, encoding: .utf8) {
                    let doc = MarkdownBlockCodec.parse(raw, pageTitle: updated.title)
                    activeDocument = doc
                    activePageUndoStack?.reset(to: doc)
                    lastSavedDiskText = raw
                    outgoingWikiLinksByPath[targetPath] = NotesWikiLinkParser.extractNormalizedTargets(from: doc)
                    cachedWikiSignaturesByPath[targetPath] = Self.fileSignature(for: updated.url)
                }
                isPageDirty = false
                externalConflictDetected = false
                if case .maximizedDiagram = prevMode {
                    // Preserve maximized inline diagram if one was open; remapped right below.
                } else {
                    activeMode = .page
                }
            } else if case let .maximizedDiagram(_, _, returnURL) = prevMode {
                let mappedRet = returnURL.map { Self.remapURL($0, from: oldPath, to: newPath) }
                activeMode = .maximizedDiagram(url: updated.url, title: updated.title, returnToPageURL: mappedRet)
            }
        }

        if case let .maximizedDiagram(diagURL, diagTitle, retURL) = prevMode {
            let mappedDiag = Self.remapURL(diagURL, from: oldPath, to: newPath)
            let mappedRet = retURL.map { Self.remapURL($0, from: oldPath, to: newPath) }
            let newTitle = (Self.canonicalPath(diagURL) == oldPath)
                ? NotesLibraryStore.displayTitle(for: mappedDiag)
                : diagTitle
            if mappedDiag != diagURL || mappedRet != retURL || newTitle != diagTitle {
                activeMode = .maximizedDiagram(url: mappedDiag, title: newTitle, returnToPageURL: mappedRet)
            }
        }
    }

    private func recordRecentVisit(for url: URL) {
        let path = Self.canonicalPath(url)
        recentURLPaths.removeAll { $0 == path }
        recentURLPaths.insert(path, at: 0)
        if recentURLPaths.count > Self.maxRecentEntriesCount {
            recentURLPaths = Array(recentURLPaths.prefix(Self.maxRecentEntriesCount))
        }
    }

    private func entryLookupByCanonicalPath() -> [String: NotesPageEntry] {
        var map: [String: NotesPageEntry] = [:]
        for book in books {
            for chapter in book.chapters {
                for item in chapter.items {
                    map[Self.canonicalPath(item.url)] = item
                }
            }
        }
        return map
    }

    private static func fileSignature(for url: URL) -> FileSignature {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        return FileSignature(
            modificationDate: values?.contentModificationDate,
            fileSize: values?.fileSize
        )
    }

    private func refreshWikiLinkIndex(for loadedBooks: [NotesBookEntry]) {
        let activeDirtyPath: String? = {
            guard isPageDirty, let selected = selectedEntry, !selected.isStandaloneDiagram else { return nil }
            return Self.canonicalPath(selected.url)
        }()

        var liveMarkdownEntries: [(path: String, url: URL, sig: FileSignature)] = []
        var livePaths: Set<String> = []

        for book in loadedBooks {
            for chapter in book.chapters {
                for item in chapter.items where !item.isStandaloneDiagram {
                    let path = Self.canonicalPath(item.url)
                    livePaths.insert(path)
                    let sig = Self.fileSignature(for: item.url)
                    if path == activeDirtyPath {
                        continue
                    }
                    if cachedWikiSignaturesByPath[path] != sig || outgoingWikiLinksByPath[path] == nil {
                        liveMarkdownEntries.append((path, item.url, sig))
                    }
                }
            }
        }

        // Prune removed files
        for existingKey in Array(outgoingWikiLinksByPath.keys) where !livePaths.contains(existingKey) {
            outgoingWikiLinksByPath.removeValue(forKey: existingKey)
            cachedWikiSignaturesByPath.removeValue(forKey: existingKey)
        }

        guard !liveMarkdownEntries.isEmpty else { return }

        if liveMarkdownEntries.count <= Self.synchronousWikiIndexBatchLimit {
            for entry in liveMarkdownEntries {
                let raw = (try? String(contentsOf: entry.url, encoding: .utf8)) ?? ""
                outgoingWikiLinksByPath[entry.path] = NotesWikiLinkParser.extractNormalizedTargets(from: raw)
                cachedWikiSignaturesByPath[entry.path] = entry.sig
            }
        } else {
            wikiIndexTask?.cancel()
            wikiIndexGeneration &+= 1
            let generation = wikiIndexGeneration
            let batch = liveMarkdownEntries
            wikiIndexTask = Task.detached(priority: .utility) { [weak self] in
                var parsedMap: [String: (Set<String>, FileSignature)] = [:]
                for item in batch {
                    if Task.isCancelled { return }
                    let raw = (try? String(contentsOf: item.url, encoding: .utf8)) ?? ""
                    let links = NotesWikiLinkParser.extractNormalizedTargets(from: raw)
                    parsedMap[item.path] = (links, item.sig)
                }
                let finalParsedMap = parsedMap
                await MainActor.run { [weak self] in
                    guard let self, self.wikiIndexGeneration == generation else { return }
                    let currentDirtyPath: String? = {
                        guard self.isPageDirty, let sel = self.selectedEntry, !sel.isStandaloneDiagram else { return nil }
                        return Self.canonicalPath(sel.url)
                    }()
                    for (path, payload) in finalParsedMap where path != currentDirtyPath {
                        self.outgoingWikiLinksByPath[path] = payload.0
                        self.cachedWikiSignaturesByPath[path] = payload.1
                    }
                }
            }
        }
    }

    private func resolveWikiLinkCandidates(for target: String) -> [NotesPageEntry] {
        let normalizedTarget = ParsedWikiLink.normalizeKey(target)
        guard !normalizedTarget.isEmpty else { return [] }
        let hasSlash = normalizedTarget.contains("/")

        var exactMarkdownMatches: [NotesPageEntry] = []
        var exactDiagramMatches: [NotesPageEntry] = []

        for book in books {
            for chapter in book.chapters {
                for item in chapter.items {
                    let isMatch: Bool
                    if hasSlash {
                        let chPath = ParsedWikiLink.normalizeKey("\(chapter.name)/\(item.title)")
                        let bookChPath = ParsedWikiLink.normalizeKey("\(book.name)/\(chapter.name)/\(item.title)")
                        isMatch = (normalizedTarget == chPath || normalizedTarget == bookChPath)
                    } else {
                        isMatch = (ParsedWikiLink.normalizeKey(item.title) == normalizedTarget)
                    }
                    if isMatch {
                        if item.isStandaloneDiagram {
                            exactDiagramMatches.append(item)
                        } else {
                            exactMarkdownMatches.append(item)
                        }
                    }
                }
            }
        }

        if !exactMarkdownMatches.isEmpty {
            return exactMarkdownMatches
        }
        return exactDiagramMatches
    }

    private func applyHeadingOutlineTarget(named heading: String) {
        let normalizedHeading = ParsedWikiLink.normalizeKey(heading)
        guard !normalizedHeading.isEmpty, let doc = activeDocument else { return }
        if let block = doc.blocks.first(where: { block in
            if case let .heading(_, spans) = block.kind {
                let text = spans.map(\.text).joined()
                return ParsedWikiLink.normalizeKey(text) == normalizedHeading
            }
            return false
        }) {
            outlineTarget = block.id
        }
    }

    private func resolveTargetChapterForNewWikiPage(pageTarget: String) throws -> URL {
        let parts = pageTarget.split(separator: "/").map(String.init)
        if parts.count >= 3 {
            let bookPart = NotesLibraryStore.sanitizeFileName(parts[0])
            let chPart = NotesLibraryStore.sanitizeFileName(parts[1])
            if !bookPart.isEmpty && !chPart.isEmpty {
                return try ensureBookAndChapter(
                    bookName: bookPart,
                    bookIcon: "book.closed",
                    chapterName: chPart,
                    chapterIcon: "folder"
                ).chapterURL
            }
        } else if parts.count == 2 {
            let chPart = NotesLibraryStore.sanitizeFileName(parts[0])
            if !chPart.isEmpty {
                if let selected = selectedEntry, let loc = locateEntry(url: selected.url) {
                    if let existingCh = findExistingDirectory(namedCaseInsensitive: chPart, in: loc.book.url) {
                        return existingCh
                    }
                    return try library.createChapter(named: chPart, in: loc.book.url).url
                }
                if let existingCh = books.flatMap(\.chapters).first(where: {
                    $0.name.compare(chPart, options: .caseInsensitive) == .orderedSame
                }) {
                    return existingCh.url
                }
            }
        }
        return try resolveActiveOrDefaultInboxChapterURL()
    }

    private func resolveActiveOrDefaultInboxChapterURL() throws -> URL {
        if let selected = selectedEntry {
            let chapterURL = selected.url.deletingLastPathComponent().standardizedFileURL
            if FileManager.default.fileExists(atPath: chapterURL.path) {
                return chapterURL
            }
        }

        if let notebookDir = findExistingDirectory(namedCaseInsensitive: Self.defaultBookName, in: library.rootURL) {
            if let inboxDir = findExistingDirectory(namedCaseInsensitive: Self.defaultInboxChapterName, in: notebookDir) {
                return inboxDir
            }
            if let notebookBook = books.first(where: { Self.canonicalPath($0.url) == Self.canonicalPath(notebookDir) }),
               let firstChapter = notebookBook.chapters.first {
                return firstChapter.url
            }
            return try library.createChapter(named: Self.defaultInboxChapterName, in: notebookDir, icon: "tray").url
        }

        if let firstChapter = books.first(where: { !$0.chapters.isEmpty })?.chapters.first {
            return firstChapter.url
        }

        if let firstBook = books.first {
            return try library.createChapter(
                named: Self.defaultInboxChapterName,
                in: firstBook.url,
                icon: "tray"
            ).url
        }

        return try ensureBookAndChapter(
            bookName: Self.defaultBookName,
            bookIcon: "book.closed",
            chapterName: Self.defaultInboxChapterName,
            chapterIcon: "tray"
        ).chapterURL
    }

    private func resolveOrCreateCaptureInboxChapterURL() throws -> URL {
        try library.ensureRootExists()
        if let notebookDir = findExistingDirectory(namedCaseInsensitive: Self.defaultBookName, in: library.rootURL) {
            if let inboxDir = findExistingDirectory(namedCaseInsensitive: Self.defaultInboxChapterName, in: notebookDir) {
                return inboxDir
            }
            return try library.createChapter(named: Self.defaultInboxChapterName, in: notebookDir, icon: "tray").url
        }
        if let anyExistingInbox = books.flatMap(\.chapters).first(where: {
            $0.name.compare(Self.defaultInboxChapterName, options: .caseInsensitive) == .orderedSame
        }) {
            return anyExistingInbox.url
        }
        return try ensureBookAndChapter(
            bookName: Self.defaultBookName,
            bookIcon: "book.closed",
            chapterName: Self.defaultInboxChapterName,
            chapterIcon: "tray"
        ).chapterURL
    }

    private func ensureBookAndChapter(
        bookName: String,
        bookIcon: String?,
        chapterName: String,
        chapterIcon: String?
    ) throws -> (bookURL: URL, chapterURL: URL) {
        try library.ensureRootExists()
        let bookURL: URL
        if let existingBook = findExistingDirectory(namedCaseInsensitive: bookName, in: library.rootURL) {
            bookURL = existingBook
        } else {
            bookURL = try library.createBook(named: bookName, icon: bookIcon).url
        }

        let chapterURL: URL
        if let existingChapter = findExistingDirectory(namedCaseInsensitive: chapterName, in: bookURL) {
            chapterURL = existingChapter
        } else {
            chapterURL = try library.createChapter(named: chapterName, in: bookURL, icon: chapterIcon).url
        }
        return (bookURL.standardizedFileURL, chapterURL.standardizedFileURL)
    }

    private func findExistingDirectory(namedCaseInsensitive targetName: String, in parentURL: URL) -> URL? {
        let cleanTarget = NotesLibraryStore.sanitizeFileName(targetName)
        guard !cleanTarget.isEmpty,
              let entries = try? FileManager.default.contentsOfDirectory(
                  at: parentURL,
                  includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return nil
        }
        for candidate in entries {
            let name = candidate.lastPathComponent
            guard !name.hasPrefix("."),
                  name.lowercased() != NotesLibraryStore.assetsFolderName else { continue }
            let vals = try? candidate.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard vals?.isDirectory == true, vals?.isSymbolicLink != true else { continue }
            if name.compare(cleanTarget, options: .caseInsensitive) == .orderedSame {
                return candidate.standardizedFileURL
            }
        }
        return nil
    }

    private func findExistingMarkdownFile(namedCaseInsensitive stem: String, in chapterURL: URL) -> URL? {
        let targetFileName = "\(stem).md"
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: chapterURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        for candidate in entries {
            let vals = try? candidate.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard vals?.isDirectory != true, vals?.isSymbolicLink != true else { continue }
            if candidate.lastPathComponent.compare(targetFileName, options: .caseInsensitive) == .orderedSame {
                return candidate.standardizedFileURL
            }
        }
        return nil
    }

    private static func deriveCaptureTitle(from text: String) -> String {
        let firstNonEmpty = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first(where: { !$0.isEmpty }) ?? ""

        var cleanedLine = firstNonEmpty
        while cleanedLine.hasPrefix("#") {
            cleanedLine.removeFirst()
        }
        cleanedLine = cleanedLine.trimmingCharacters(in: .whitespaces)
        for prefix in ["- [ ] ", "- [x] ", "- [X] ", "* [ ] ", "* [x] ", "- ", "* ", "> "] {
            if cleanedLine.hasPrefix(prefix) {
                cleanedLine = String(cleanedLine.dropFirst(prefix.count))
                break
            }
        }
        cleanedLine = cleanedLine
            .replacingOccurrences(of: "[[", with: "")
            .replacingOccurrences(of: "]]", with: "")
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")

        let sanitized = NotesLibraryStore.sanitizeFileName(cleanedLine)
        let truncated = String(sanitized.prefix(48)).trimmingCharacters(in: .whitespacesAndNewlines)
        return truncated.isEmpty ? "Quick Note" : truncated
    }

    private func isSingleItemDeleteTarget(_ url: URL) -> Bool {
        let canonical = Self.canonicalPath(url)
        if findEntry(byURLPath: canonical) != nil {
            return true
        }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) {
            return !isDir.boolValue
        }
        let lower = url.lastPathComponent.lowercased()
        return lower.hasSuffix(".md") || lower.hasSuffix(NotesLibraryStore.diagramExtension)
    }

    private func archiveItemsBeforeDelete(at url: URL) throws {
        let targetCanonical = Self.canonicalPath(url)
        let targetPrefix = targetCanonical + "/"
        let isSingleItem = isSingleItemDeleteTarget(url)
        var capturedAny = false

        for book in books {
            for chapter in book.chapters {
                for item in chapter.items {
                    let itemPath = Self.canonicalPath(item.url)
                    guard itemPath == targetCanonical || itemPath.hasPrefix(targetPrefix) else { continue }
                    if isSingleItem {
                        try archiveSingleItemBeforeDelete(item: item, bookName: book.name, chapterName: chapter.name)
                    } else {
                        try? archiveSingleItemBeforeDelete(item: item, bookName: book.name, chapterName: chapter.name)
                    }
                    capturedAny = true
                }
            }
        }

        if !capturedAny && FileManager.default.fileExists(atPath: url.path) {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue {
                let name = url.lastPathComponent.lowercased()
                if name.hasSuffix(".md") || name.hasSuffix(NotesLibraryStore.diagramExtension) {
                    let isDiag = name.hasSuffix(NotesLibraryStore.diagramExtension)
                    let chapterURL = url.deletingLastPathComponent()
                    let bookURL = chapterURL.deletingLastPathComponent()
                    let entry = NotesPageEntry(
                        url: url.standardizedFileURL,
                        title: NotesLibraryStore.displayTitle(for: url),
                        isStandaloneDiagram: isDiag
                    )
                    if isSingleItem {
                        try archiveSingleItemBeforeDelete(
                            item: entry,
                            bookName: bookURL.lastPathComponent,
                            chapterName: chapterURL.lastPathComponent
                        )
                    } else {
                        try? archiveSingleItemBeforeDelete(
                            item: entry,
                            bookName: bookURL.lastPathComponent,
                            chapterName: chapterURL.lastPathComponent
                        )
                    }
                    capturedAny = true
                }
            }
        }

        if isSingleItem && !capturedAny {
            throw NotesHistoryError.ioFailed("Could not locate item to archive before deletion: \(url.lastPathComponent)")
        }
    }

    private func archiveSingleItemBeforeDelete(item: NotesPageEntry, bookName: String, chapterName: String) throws {
        let itemCanonical = Self.canonicalPath(item.url)
        let content: String
        if !item.isStandaloneDiagram,
           let selected = selectedEntry,
           Self.canonicalPath(selected.url) == itemCanonical,
           let doc = activeDocument {
            content = MarkdownBlockCodec.serialize(doc)
        } else {
            do {
                content = try String(contentsOf: item.url, encoding: .utf8)
            } catch {
                throw NotesHistoryError.ioFailed(
                    "Could not read “\(item.title)” before deletion: \(error.localizedDescription)"
                )
            }
        }

        var exclusiveAssets: [(relativePath: String, fileURL: URL)] = []
        if !item.isStandaloneDiagram {
            let counts = library.sharedAssetCount(whenDeletingPageAt: item.url)
            exclusiveAssets = counts.exclusiveAssets.map { assetURL in
                ("\(NotesLibraryStore.assetsFolderName)/\(assetURL.lastPathComponent)", assetURL)
            }
        }

        _ = try historyStore.recordDeletedPage(
            url: item.url,
            title: item.title,
            bookName: bookName,
            chapterName: chapterName,
            isStandaloneDiagram: item.isStandaloneDiagram,
            content: content,
            exclusiveAssets: exclusiveAssets
        )
        historyRevision &+= 1
    }

    private func isSymbolicLink(_ url: URL) -> Bool {
        if let type = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType,
           type == .typeSymbolicLink {
            return true
        }
        return (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
    }

    private func itemExistsOrIsSymlink(at url: URL) -> Bool {
        if FileManager.default.fileExists(atPath: url.path) {
            return true
        }
        return (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    private func cleanupRecoveredFiles(_ urls: [URL]) {
        for url in urls where !isSymbolicLink(url) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func isStrictlyInsideLibraryRoot(_ candidateURL: URL) -> Bool {
        guard !candidateURL.pathComponents.contains("..") else { return false }
        let resolvedRoot = library.rootURL.resolvingSymlinksInPath().standardizedFileURL.path
        let rootPrefix = resolvedRoot.hasSuffix("/") ? resolvedRoot : resolvedRoot + "/"

        var ancestor = candidateURL.deletingLastPathComponent().standardizedFileURL
        var trailingComponents: [String] = [candidateURL.lastPathComponent]
        while !FileManager.default.fileExists(atPath: ancestor.path) {
            let parent = ancestor.deletingLastPathComponent().standardizedFileURL
            if parent.path == ancestor.path { break }
            trailingComponents.insert(ancestor.lastPathComponent, at: 0)
            ancestor = parent
        }

        if isSymbolicLink(ancestor) {
            return false
        }
        var candidateResolved = ancestor.resolvingSymlinksInPath().standardizedFileURL
        for comp in trailingComponents {
            candidateResolved.appendPathComponent(comp)
        }
        candidateResolved = candidateResolved.standardizedFileURL
        if isSymbolicLink(candidateURL) {
            return false
        }
        return candidateResolved.path.hasPrefix(rootPrefix)
    }

    private func uniqueRecoveredFileURL(preferredStem: String, ext: String, in chapterURL: URL) -> URL {
        let direct = chapterURL.appendingPathComponent("\(preferredStem)\(ext)")
        if !itemExistsOrIsSymlink(at: direct) {
            return direct.standardizedFileURL
        }
        let restoredBase = "\(preferredStem) (Restored)"
        var candidate = chapterURL.appendingPathComponent("\(restoredBase)\(ext)")
        var counter = 2
        while itemExistsOrIsSymlink(at: candidate) {
            candidate = chapterURL.appendingPathComponent("\(restoredBase) \(counter)\(ext)")
            counter += 1
        }
        return candidate.standardizedFileURL
    }

    private func uniqueRecoveredAssetURL(originalFileName: String, in assetsDir: URL) -> URL {
        let direct = assetsDir.appendingPathComponent(originalFileName)
        if !itemExistsOrIsSymlink(at: direct) {
            return direct.standardizedFileURL
        }
        let lower = originalFileName.lowercased()
        let stem: String
        let ext: String
        if lower.hasSuffix(NotesLibraryStore.diagramExtension) {
            stem = String(originalFileName.dropLast(NotesLibraryStore.diagramExtension.count))
            ext = NotesLibraryStore.diagramExtension
        } else {
            let pathExt = URL(fileURLWithPath: originalFileName).pathExtension
            stem = URL(fileURLWithPath: originalFileName).deletingPathExtension().lastPathComponent
            ext = pathExt.isEmpty ? "" : ".\(pathExt)"
        }
        var counter = 2
        var candidate = assetsDir.appendingPathComponent("\(stem)-restored\(ext)")
        while itemExistsOrIsSymlink(at: candidate) {
            candidate = assetsDir.appendingPathComponent("\(stem)-restored-\(counter)\(ext)")
            counter += 1
        }
        return candidate.standardizedFileURL
    }

    // MARK: - Lookup & Persistence Helpers

    private func findEntry(byURLPath path: String) -> NotesPageEntry? {
        let target = Self.canonicalPath(path)
        for book in books {
            for chapter in book.chapters {
                for item in chapter.items where Self.canonicalPath(item.url) == target {
                    return item
                }
            }
        }
        return nil
    }

    private func locateEntry(url: URL) -> (book: NotesBookEntry, chapter: NotesChapterEntry)? {
        let target = Self.canonicalPath(url)
        for book in books {
            for chapter in book.chapters {
                if Self.canonicalPath(chapter.url) == target
                    || chapter.items.contains(where: { Self.canonicalPath($0.url) == target }) {
                    return (book, chapter)
                }
            }
        }
        return nil
    }

    private func savePersistedState() {
        let allBooks = Set(books.map(\.url))
        let allChapters = Set(books.flatMap { $0.chapters.map(\.url) })
        let collapsed = allBooks.subtracting(expandedBookURLs)
            .union(allChapters.subtracting(expandedChapterURLs))
            .map(Self.canonicalPath)
            .sorted()
        let state = NotesPersistedState(
            lastSelectedURL: selectedEntry.map { Self.canonicalPath($0.url) },
            sidebarWidth: Double(sidebarWidth),
            collapsedURLs: collapsed,
            pinnedURLs: pinnedURLPaths,
            recentURLs: recentURLPaths,
            editorFontSize: editorFontSize
        )
        try? stateStore.save(state)
    }
}
