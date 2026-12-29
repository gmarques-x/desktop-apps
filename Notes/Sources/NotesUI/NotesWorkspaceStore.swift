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
    public let library: NotesLibraryStore
    public let stateStore: NotesStateStore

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
    public var focusMode: Bool = false
    public var sidebarWidth: CGFloat = DotfilesDesignTokens.sidebarDefaultWidth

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

    // Optional hooks wired by Task 6/7 views & menu commands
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
    @ObservationIgnored private var lastSavedDiskText: String?
    @ObservationIgnored private var suppressWatcherUntil: Date = .distantPast
    @ObservationIgnored private var watcher: NotesDirectoryWatcher?
    @ObservationIgnored private let enableWatcher: Bool
    @ObservationIgnored private var persistedCollapsed: Set<String> = []
    @ObservationIgnored private var hasLoadedExpansionState: Bool = false
    @ObservationIgnored private var flushHandlers: [UUID: () -> Void] = [:]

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
        enableWatcher: Bool = true
    ) {
        self.library = library
        self.stateStore = stateStore
        self.enableWatcher = enableWatcher

        let state = stateStore.load()
        self.sidebarWidth = CGFloat(max(180, min(360, state.sidebarWidth)))
        self.persistedCollapsed = Set(state.collapsedURLs)

        reloadLibrary()

        if let lastPath = state.lastSelectedURL,
           let match = findEntry(byURLPath: lastPath) {
            selectEntry(match)
        } else if let firstPage = books.first?.chapters.first?.items.first {
            selectEntry(firstPage)
        }

        if enableWatcher {
            let watcher = NotesDirectoryWatcher(rootURL: library.rootURL) { [weak self] in
                Task { @MainActor in
                    self?.handleExternalFilesystemChange()
                }
            }
            self.watcher = watcher
            watcher.start()
        }
    }

    public func stopWatcher() {
        watcher?.stop()
        watcher = nil
    }

    // MARK: - Derived Properties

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

    // MARK: - Library Loading

    public func reloadLibrary() {
        do {
            try library.ensureRootExists()
            let loaded = try library.loadBooks()
            let knownBookURLs = Set(loaded.map(\.url))
            let knownChapterURLs = Set(loaded.flatMap { $0.chapters.map(\.url) })

            if !hasLoadedExpansionState {
                expandedBookURLs = knownBookURLs.filter { !persistedCollapsed.contains($0.path) }
                expandedChapterURLs = knownChapterURLs.filter { !persistedCollapsed.contains($0.path) }
                hasLoadedExpansionState = true
            } else {
                expandedBookURLs = expandedBookURLs.intersection(knownBookURLs)
                expandedChapterURLs = expandedChapterURLs.intersection(knownChapterURLs)
            }

            books = loaded
            sidebarLoadError = nil

            if let selected = selectedEntry, let updated = findEntry(byURLPath: selected.url.path) {
                selectedEntry = updated
            } else if selectedEntry != nil {
                selectedEntry = nil
                activeDocument = nil
                activePageUndoStack = nil
                isPageDirty = false
                externalConflictDetected = false
                if case .page = activeMode {
                    activeMode = .empty
                }
            }
        } catch {
            sidebarLoadError = error.localizedDescription
        }
    }

    public func handleExternalFilesystemChange() {
        guard Date() >= suppressWatcherUntil else { return }
        reloadLibrary()

        guard case .page = activeMode,
              let pageURL = selectedEntry?.url,
              !selectedEntry!.isStandaloneDiagram else { return }
        guard let diskRaw = try? String(contentsOf: pageURL, encoding: .utf8) else { return }
        guard diskRaw != lastSavedDiskText else { return }

        if isPageDirty {
            externalConflictDetected = true
            showToast("Page changed on disk — choose Reload or Keep Mine", isWarning: true)
        } else {
            let doc = MarkdownBlockCodec.parse(diskRaw, pageTitle: NotesLibraryStore.displayTitle(for: pageURL))
            activeDocument = doc
            activePageUndoStack?.reset(to: doc)
            lastSavedDiskText = diskRaw
            externalConflictDetected = false
        }
    }

    // MARK: - Selection & Navigation

    public func selectEntry(_ entry: NotesPageEntry) {
        flushPendingSaves()
        selectedEntry = entry
        isSearchPopoverOpen = false
        searchQuery = ""
        externalConflictDetected = false

        if let loc = locateEntry(url: entry.url) {
            expandedBookURLs.insert(loc.book.url)
            expandedChapterURLs.insert(loc.chapter.url)
        }

        if entry.isStandaloneDiagram {
            activeDocument = nil
            activePageUndoStack = nil
            isPageDirty = false
            lastSavedDiskText = nil
            activeMode = .maximizedDiagram(url: entry.url, title: entry.title, returnToPageURL: nil)
            savePersistedState()
            return
        }

        do {
            let raw = try String(contentsOf: entry.url, encoding: .utf8)
            let doc = MarkdownBlockCodec.parse(raw, pageTitle: entry.title)
            activeDocument = doc
            activePageUndoStack = PageUndoStack(initial: doc)
            lastSavedDiskText = raw
            isPageDirty = false
            activeMode = .page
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
        focusMode = false
        sidebarVisible.toggle()
    }

    public func toggleFocusMode() {
        focusMode.toggle()
        sidebarVisible = !focusMode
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
        }
        activeMode = .maximizedDiagram(url: url, title: title, returnToPageURL: returnToPageURL)
    }

    public func exitMaximizedDiagram() {
        guard case let .maximizedDiagram(_, _, returnURL) = activeMode else { return }
        if let returnURL, let entry = findEntry(byURLPath: returnURL.path) {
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
        scheduleAutosave()
    }

    public func undoActivePage() {
        guard case .page = activeMode,
              let current = activeDocument,
              let previous = activePageUndoStack?.undo(current: current) else { return }
        activeDocument = previous
        isPageDirty = true
        scheduleAutosave()
    }

    public func redoActivePage() {
        guard case .page = activeMode,
              let current = activeDocument,
              let next = activePageUndoStack?.redo(current: current) else { return }
        activeDocument = next
        isPageDirty = true
        scheduleAutosave()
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
        do {
            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            try library.savePage(doc, to: entry.url)
            lastSavedDiskText = MarkdownBlockCodec.serialize(doc)
            isPageDirty = false
            externalConflictDetected = false
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func flushPendingSaves() {
        activePageCommitTitleAction?()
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
            let raw = try String(contentsOf: entry.url, encoding: .utf8)
            let doc = MarkdownBlockCodec.parse(raw, pageTitle: entry.title)
            activeDocument = doc
            activePageUndoStack?.reset(to: doc)
            lastSavedDiskText = raw
            isPageDirty = false
            externalConflictDetected = false
            showToast("Reloaded “\(entry.title)” from disk")
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func dismissConflictKeepMine() {
        externalConflictDetected = false
        saveActivePageImmediately()
        showToast("Kept local edits")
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
            expandedBookURLs.insert(bookURL)
            expandedChapterURLs.insert(chapter.url)
            reloadLibrary()
            savePersistedState()
            showToast("Created chapter “\(chapter.name)”")
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func createPage(named name: String, in chapterURL: URL) {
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
        do {
            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            let diagram = try library.createStandaloneDiagram(named: name, in: chapterURL)
            reloadLibrary()
            selectEntry(diagram)
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func createPageInActiveContext() {
        if let selected = selectedEntry {
            promptNewPage(in: selected.url.deletingLastPathComponent())
        } else if let ch = books.first?.chapters.first {
            promptNewPage(in: ch.url)
        } else if let book = books.first {
            promptNewChapter(in: book.url)
        } else {
            promptNewBook()
        }
    }

    public func createDiagramInActiveContext() {
        if let selected = selectedEntry {
            promptNewDiagram(in: selected.url.deletingLastPathComponent())
        } else if let ch = books.first?.chapters.first {
            promptNewDiagram(in: ch.url)
        } else if let book = books.first {
            promptNewChapter(in: book.url)
        } else {
            promptNewBook()
        }
    }

    public func renameEntry(url: URL, kind: NotesEntryKind, to newName: String) {
        flushPendingSaves()
        do {
            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            let newURL: URL
            switch kind {
            case .book:
                newURL = try library.renameBook(at: url, to: newName)
                if expandedBookURLs.remove(url) != nil { expandedBookURLs.insert(newURL) }
            case .chapter:
                newURL = try library.renameChapter(at: url, to: newName)
                if expandedChapterURLs.remove(url) != nil { expandedChapterURLs.insert(newURL) }
            case .page, .standaloneDiagram:
                newURL = try library.renamePage(at: url, to: newName)
            }
            let oldSelectedPath = selectedEntry?.url.path
            let wasSelected = selectedEntry?.url == url
            let wasChildOfRenamed = (kind == .book || kind == .chapter)
                && (oldSelectedPath?.hasPrefix(url.path + "/") ?? false)
            let prevMaximized = activeMode
            reloadLibrary()
            if wasSelected, let updated = findEntry(byURLPath: newURL.path) {
                selectedEntry = updated
                if !updated.isStandaloneDiagram {
                    activeDocument = (try? String(contentsOf: updated.url, encoding: .utf8)).map {
                        MarkdownBlockCodec.parse($0, pageTitle: updated.title)
                    } ?? activeDocument
                    if let doc = activeDocument {
                        activePageUndoStack?.reset(to: doc)
                    }
                    activeMode = .page
                    lastSavedDiskText = try? String(contentsOf: updated.url, encoding: .utf8)
                } else if case let .maximizedDiagram(_, _, returnURL) = prevMaximized {
                    activeMode = .maximizedDiagram(url: updated.url, title: updated.title, returnToPageURL: returnURL)
                }
            } else if wasChildOfRenamed, let oldSelectedPath {
                let suffix = String(oldSelectedPath.dropFirst(url.path.count))
                let remappedPath = newURL.path + suffix
                if let updated = findEntry(byURLPath: remappedPath) {
                    selectedEntry = updated
                    if !updated.isStandaloneDiagram {
                        activeDocument = (try? String(contentsOf: updated.url, encoding: .utf8)).map {
                            MarkdownBlockCodec.parse($0, pageTitle: updated.title)
                        } ?? activeDocument
                        activeMode = .page
                        lastSavedDiskText = try? String(contentsOf: updated.url, encoding: .utf8)
                    }
                }
            }

            if (kind == .book || kind == .chapter), case let .maximizedDiagram(diagURL, diagTitle, retURL) = prevMaximized {
                let prefix = url.path + "/"
                let mappedDiag = diagURL.path.hasPrefix(prefix)
                    ? URL(fileURLWithPath: newURL.path + String(diagURL.path.dropFirst(url.path.count)))
                    : diagURL
                let mappedRet = retURL.map { r -> URL in
                    r.path.hasPrefix(prefix)
                        ? URL(fileURLWithPath: newURL.path + String(r.path.dropFirst(url.path.count)))
                        : r
                }
                if mappedDiag != diagURL || mappedRet != retURL {
                    activeMode = .maximizedDiagram(url: mappedDiag, title: diagTitle, returnToPageURL: mappedRet)
                }
            }
            savePersistedState()
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func duplicatePage(_ entry: NotesPageEntry) {
        flushPendingSaves()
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
        flushPendingSaves()
        do {
            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            let wasSelected = selectedEntry?.url == url
            let newURL = try library.moveItem(at: url, toParent: parentURL)
            reloadLibrary()
            if wasSelected, let updated = findEntry(byURLPath: newURL.path) {
                selectEntry(updated)
            }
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
        do {
            suppressWatcherUntil = Date().addingTimeInterval(0.6)
            let removedSelection = selectedEntry?.url == url
                || (selectedEntry?.url.path.hasPrefix(url.path + "/") ?? false)
            _ = try library.deleteItem(at: url)
            if removedSelection {
                autosaveTask?.cancel()
                selectedEntry = nil
                activeDocument = nil
                activePageUndoStack = nil
                isPageDirty = false
                externalConflictDetected = false
                activeMode = .empty
            }
            reloadLibrary()
            savePersistedState()
        } catch {
            alertErrorMessage = error.localizedDescription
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

    // MARK: - Helpers

    private func findEntry(byURLPath path: String) -> NotesPageEntry? {
        for book in books {
            for chapter in book.chapters {
                for item in chapter.items where item.url.path == path {
                    return item
                }
            }
        }
        return nil
    }

    private func locateEntry(url: URL) -> (book: NotesBookEntry, chapter: NotesChapterEntry)? {
        for book in books {
            for chapter in book.chapters {
                if chapter.url == url || chapter.items.contains(where: { $0.url == url }) {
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
            .map(\.path)
            .sorted()
        let state = NotesPersistedState(
            lastSelectedURL: selectedEntry?.url.path,
            sidebarWidth: Double(sidebarWidth),
            collapsedURLs: collapsed
        )
        try? stateStore.save(state)
    }
}
