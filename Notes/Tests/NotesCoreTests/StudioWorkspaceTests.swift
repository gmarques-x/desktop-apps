import Foundation
import SwiftUI
import Testing
@testable import NotesCore
@testable import NotesUI

@MainActor
@Suite("StudioWorkspaceTests")
struct StudioWorkspaceTests {
    private struct TempHarness {
        let baseDir: URL
        let libraryDir: URL
        let stateURL: URL
        let library: NotesLibraryStore
        let stateStore: NotesStateStore
        let historyStore: NotesHistoryStore
        let workspace: NotesWorkspaceStore

        func cleanup() {
            try? FileManager.default.removeItem(at: baseDir)
        }
    }

    private func makeHarness(
        maxSnapshotsPerPage: Int = 20,
        maxDeletedPages: Int = 30,
        preseedLegacyStateJSON: String? = nil
    ) throws -> TempHarness {
        let baseDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StudioWorkspaceTests-\(UUID().uuidString)", isDirectory: true)
        let libraryDir = baseDir.appendingPathComponent("NotesLibrary", isDirectory: true)
        let stateDir = baseDir.appendingPathComponent("AppState", isDirectory: true)
        try FileManager.default.createDirectory(at: libraryDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)

        let stateURL = stateDir.appendingPathComponent("notes-state.json", isDirectory: false)
        if let legacy = preseedLegacyStateJSON {
            try Data(legacy.utf8).write(to: stateURL, options: .atomic)
        }

        let library = NotesLibraryStore(rootURL: libraryDir)
        let stateStore = NotesStateStore(stateURL: stateURL)
        let historyStore = NotesHistoryStore(
            stateStore: stateStore,
            forbiddenLibraryRootURL: library.rootURL,
            maxSnapshotsPerPage: maxSnapshotsPerPage,
            maxDeletedPages: maxDeletedPages
        )
        let workspace = NotesWorkspaceStore(
            library: library,
            stateStore: stateStore,
            enableWatcher: false,
            historyStore: historyStore
        )
        return TempHarness(
            baseDir: baseDir,
            libraryDir: libraryDir,
            stateURL: stateURL,
            library: library,
            stateStore: stateStore,
            historyStore: historyStore,
            workspace: workspace
        )
    }

    @Test("Backwards-compatible state decoding and persistence of pins, recents, and editorFontSize")
    func testBackwardsCompatibleStateAndPinsRecentsFontSizePersistence() throws {
        let legacyJSON = """
        {
          "lastSelectedURL": null,
          "sidebarWidth": 248,
          "collapsedURLs": []
        }
        """
        let harness = try makeHarness(preseedLegacyStateJSON: legacyJSON)
        defer { harness.cleanup() }

        let ws = harness.workspace
        #expect(ws.sidebarWidth == 248)
        #expect(ws.editorFontSize == 15)
        #expect(ws.pinnedEntries.isEmpty)
        #expect(ws.recentEntries.isEmpty)

        let book = try harness.library.createBook(named: "Studio")
        let ch = try harness.library.createChapter(named: "Notes", in: book.url)
        let p1 = try harness.library.createPage(named: "Alpha", in: ch.url, initialContent: "A")
        let p2 = try harness.library.createPage(named: "Beta", in: ch.url, initialContent: "B")
        let p3 = try harness.library.createPage(named: "Gamma", in: ch.url, initialContent: "C")
        ws.reloadLibrary()

        #expect(ws.allEntries.map(\.title) == ["Alpha", "Beta", "Gamma"])

        ws.selectEntry(p1)
        ws.selectEntry(p2)
        ws.selectEntry(p3)
        ws.selectEntry(p1)
        #expect(ws.recentEntries.map(\.title) == ["Alpha", "Gamma", "Beta"])

        #expect(!ws.isPinned(p2))
        ws.togglePin(p2)
        ws.togglePin(p1)
        #expect(ws.isPinned(p2))
        #expect(ws.isPinned(p1))
        #expect(ws.pinnedEntries.map(\.title) == ["Beta", "Alpha"])

        ws.setEditorFontSize(18)
        #expect(ws.editorFontSize == 18)
        ws.setEditorFontSize(999)
        #expect(ws.editorFontSize == NotesPersistedState.maxEditorFontSize)
        ws.setEditorFontSize(16.5)
        #expect(ws.editorFontSize == 16.5)

        // Reload into a brand-new workspace store reading the same state file.
        let reloaded = NotesWorkspaceStore(
            library: harness.library,
            stateStore: harness.stateStore,
            enableWatcher: false,
            historyStore: harness.historyStore
        )
        #expect(reloaded.editorFontSize == 16.5)
        #expect(reloaded.pinnedEntries.map(\.title) == ["Beta", "Alpha"])
        #expect(reloaded.recentEntries.map(\.title) == ["Alpha", "Gamma", "Beta"])
        #expect(reloaded.selectedEntry?.title == "Alpha")

        reloaded.togglePin(p2)
        #expect(!reloaded.isPinned(p2))
        #expect(reloaded.pinnedEntries.map(\.title) == ["Alpha"])
    }

    @Test("Renames and moves update pins, recents, selection, and version history across descendants")
    func testRenameAndMoveTrackDescendants() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

        let ws = harness.workspace
        let bookA = try harness.library.createBook(named: "Work")
        let bookB = try harness.library.createBook(named: "Archive")
        let ch1 = try harness.library.createChapter(named: "Q1", in: bookA.url)
        let ch2 = try harness.library.createChapter(named: "Q2", in: bookA.url)
        let page = try harness.library.createPage(named: "Draft Plan", in: ch1.url, initialContent: "v1")
        ws.reloadLibrary()

        ws.selectEntry(page)
        ws.togglePin(page)
        ws.updateActiveDocument(MarkdownDocument(
            title: "Draft Plan",
            blocks: [MarkdownBlock(kind: .paragraph([InlineSpan(text: "v2")]))]
        ))
        ws.saveActivePageImmediately()
        #expect(ws.currentPageSnapshots.count >= 2)

        // 1. Rename page itself
        ws.renameEntry(url: page.url, kind: .page, to: "Final Plan")
        let renamedPage = try #require(ws.selectedEntry)
        #expect(renamedPage.title == "Final Plan")
        #expect(ws.isPinned(renamedPage))
        #expect(ws.pinnedEntries.map(\.url) == [renamedPage.url])
        #expect(ws.recentEntries.first?.url == renamedPage.url)
        #expect(ws.snapshots(for: renamedPage).count >= 2)

        // 2. Rename parent chapter (descendant page path changes)
        ws.renameEntry(url: ch1.url, kind: .chapter, to: "Spring")
        let afterChapterRename = try #require(ws.selectedEntry)
        #expect(afterChapterRename.url.path.contains("/Spring/Final Plan.md"))
        #expect(ws.pinnedEntries.map(\.url) == [afterChapterRename.url])
        #expect(ws.recentEntries.first?.url == afterChapterRename.url)
        #expect(ws.snapshots(for: afterChapterRename).count >= 2)

        // 3. Move page to sibling chapter Q2
        ws.moveEntry(url: afterChapterRename.url, toParent: ch2.url)
        let afterPageMove = try #require(ws.selectedEntry)
        #expect(afterPageMove.url.deletingLastPathComponent().standardizedFileURL == ch2.url.standardizedFileURL)
        #expect(ws.isPinned(afterPageMove))
        #expect(ws.recentEntries.first?.url == afterPageMove.url)
        #expect(ws.snapshots(for: afterPageMove).count >= 2)

        // 4. Move chapter Q2 into Archive book (descendant page moves across books)
        ws.moveEntry(url: ch2.url, toParent: bookB.url)
        let afterChapterMove = try #require(ws.selectedEntry)
        #expect(afterChapterMove.url.path.contains("/Archive/Q2/Final Plan.md"))
        #expect(ws.pinnedEntries.map(\.url) == [afterChapterMove.url])
        #expect(ws.recentEntries.first?.url == afterChapterMove.url)
        #expect(ws.snapshots(for: afterChapterMove).count >= 2)

        // 5. Rename Archive book -> Vault (descendant page remaps again)
        ws.renameEntry(url: bookB.url, kind: .book, to: "Vault")
        let afterBookRename = try #require(ws.selectedEntry)
        #expect(afterBookRename.url.path.contains("/Vault/Q2/Final Plan.md"))
        #expect(ws.pinnedEntries.map(\.url) == [afterBookRename.url])
        #expect(ws.recentEntries.first?.url == afterBookRename.url)
        #expect(ws.snapshots(for: afterBookRename).count >= 2)
    }

    @Test("Recursive title flush on rename is safely prevented while preserving pending body edits")
    func testRecursiveTitleFlushOnRenamePreventedSafely() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

        let ws = harness.workspace
        let book = try harness.library.createBook(named: "Notebook")
        let ch = try harness.library.createChapter(named: "Inbox", in: book.url)
        let p1 = try harness.library.createPage(named: "Untitled", in: ch.url, initialContent: "")
        let p2 = try harness.library.createPage(named: "Other", in: ch.url, initialContent: "Other body")
        ws.reloadLibrary()
        ws.selectEntry(p1)

        let simulatedTitleDraft = "Architecture Notes"
        let mountedPageURL = p1.url
        var commitCallCount = 0

        ws.activePageCommitTitleAction = { [weak ws] in
            guard let ws else { return }
            commitCallCount += 1
            let trimmed = simulatedTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != ws.activeDocument?.title else { return }
            ws.renameEntry(url: mountedPageURL, kind: .page, to: trimmed)
        }

        let token = ws.registerFlushHandler { [weak ws] in
            guard let ws, var doc = ws.activeDocument else { return }
            if doc.blocks.isEmpty {
                doc.blocks = [MarkdownBlock(kind: .paragraph([InlineSpan(text: "Flushed paragraph")]))]
                ws.updateActiveDocument(doc)
            }
        }
        defer { ws.unregisterFlushHandler(token) }

        // Switching selection triggers flushPendingSaves -> activePageCommitTitleAction -> renameEntry -> flushPendingSaves.
        ws.selectEntry(p2)

        #expect(commitCallCount == 1)
        #expect(ws.selectedEntry?.url == p2.url)
        #expect(ws.alertErrorMessage == nil)

        let renamedEntry = try #require(ws.allEntries.first(where: { $0.title == "Architecture Notes" }))
        let savedText = try String(contentsOf: renamedEntry.url, encoding: .utf8)
        #expect(savedText.contains("Flushed paragraph"))

        // Duplicate delayed blur callback on old mountedPageURL after rename must be a safe no-op.
        ws.renameEntry(url: mountedPageURL, kind: .page, to: "Architecture Notes")
        #expect(ws.alertErrorMessage == nil)
    }

    @Test("Guards unsaved and conflicted work on selection and prevents silent loss of external disk edits")
    func testGuardsConflictedWorkAndProtectsDiskChanges() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

        let ws = harness.workspace
        let book = try harness.library.createBook(named: "Engineering")
        let ch = try harness.library.createChapter(named: "Specs", in: book.url)
        let pageA = try harness.library.createPage(named: "API", in: ch.url, initialContent: "Disk v1")
        let pageB = try harness.library.createPage(named: "UI", in: ch.url, initialContent: "UI body")
        ws.reloadLibrary()
        ws.selectEntry(pageA)

        // User edits pageA locally, while an external tool writes Disk v2 BEFORE watcher fires!
        ws.updateActiveDocument(MarkdownDocument(
            title: "API",
            blocks: [MarkdownBlock(kind: .paragraph([InlineSpan(text: "Local unsaved edit")]))]
        ))
        try Data("Disk v2 external".utf8).write(to: pageA.url, options: .atomic)

        // Attempting to switch to pageB must NOT overwrite Disk v2 and must NOT abandon local unsaved edit!
        ws.selectEntry(pageB)
        #expect(ws.externalConflictDetected == true)
        #expect(ws.selectedEntry?.url == pageA.url)
        #expect(ws.activeDocument?.blocks.first?.kind.plainText == "Local unsaved edit")
        #expect(try String(contentsOf: pageA.url, encoding: .utf8) == "Disk v2 external")

        // Attempting instant draft or daily note while conflicted is also safely blocked without side effects.
        ws.createPageInActiveContext()
        #expect(ws.selectedEntry?.url == pageA.url)
        ws.openDailyNote()
        #expect(ws.selectedEntry?.url == pageA.url)
        #expect(!FileManager.default.fileExists(atPath: harness.libraryDir.appendingPathComponent("Journal").path))

        // Resolving via Keep Mine snapshots the external disk version first, writes local edits, and unblocks navigation.
        ws.dismissConflictKeepMine()
        #expect(!ws.externalConflictDetected)
        #expect(!ws.isPageDirty)
        #expect(try String(contentsOf: pageA.url, encoding: .utf8).contains("Local unsaved edit"))
        #expect(ws.currentPageSnapshots.contains(where: { $0.content == "Disk v2 external" }))

        // Verify handleExternalFilesystemChange immediately after saveActivePageImmediately is never dropped by suppression.
        try Data("Disk v3 immediate".utf8).write(to: pageA.url, options: .atomic)
        ws.handleExternalFilesystemChange()
        #expect(ws.activeDocument?.blocks.first?.kind.plainText == "Disk v3 immediate")

        ws.selectEntry(pageB)
        #expect(ws.selectedEntry?.url == pageB.url)
    }

    @Test("Focus mode preserves prior sidebar visibility and focusQuickSearch opens empty popover")
    func testFocusModeSidebarPreservationAndQuickSearch() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

        let ws = harness.workspace
        #expect(ws.sidebarVisible == true)
        #expect(ws.focusMode == false)

        // Case 1: Sidebar initially visible -> restored to visible after focus mode.
        ws.toggleFocusMode()
        #expect(ws.focusMode == true)
        #expect(ws.sidebarVisible == false)
        ws.toggleFocusMode()
        #expect(ws.focusMode == false)
        #expect(ws.sidebarVisible == true)

        // Case 2: Sidebar hidden manually before focus mode -> stays hidden after exiting focus mode.
        ws.toggleSidebar()
        #expect(ws.sidebarVisible == false)
        #expect(ws.focusMode == false)

        ws.toggleFocusMode()
        #expect(ws.focusMode == true)
        #expect(ws.sidebarVisible == false)

        ws.toggleFocusMode()
        #expect(ws.focusMode == false)
        #expect(ws.sidebarVisible == false)

        // Case 3: Toggling sidebar while in focus mode exits focus mode and reveals sidebar.
        ws.focusMode = true
        #expect(ws.sidebarVisible == false)
        ws.toggleSidebar()
        #expect(ws.focusMode == false)
        #expect(ws.sidebarVisible == true)

        // Quick search opens popover even with empty query.
        ws.searchQuery = ""
        ws.isSearchPopoverOpen = false
        let beforeTrigger = ws.searchFocusTrigger
        ws.focusQuickSearch()
        #expect(ws.isSearchPopoverOpen == true)
        #expect(ws.searchFocusTrigger == beforeTrigger + 1)
    }

    @Test("Instant drafts in empty and populated libraries, safe daily note reopen, and non-disruptive captureNote")
    func testDraftsDailyNoteAndQuickCapture() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

        let ws = harness.workspace
        #expect(ws.books.isEmpty)

        // Empty library cmd-N creates Notebook/Inbox/Untitled.md and sets draftFocusURL.
        ws.createPageInActiveContext()
        #expect(ws.books.map(\.name) == ["Notebook"])
        #expect(ws.books[0].chapters.map(\.name) == ["Inbox"])
        let draft1 = try #require(ws.selectedEntry)
        #expect(draft1.title == "Untitled")
        #expect(ws.draftFocusURL == draft1.url)

        // Second cmd-N creates unique Untitled 2.md in the active chapter.
        ws.createPageInActiveContext()
        let draft2 = try #require(ws.selectedEntry)
        #expect(draft2.title == "Untitled 2")
        #expect(ws.draftFocusURL == draft2.url)

        // startDraft(in:) creates unique draft in explicit chapter.
        let customBook = try harness.library.createBook(named: "Research")
        let customChapter = try harness.library.createChapter(named: "Audio", in: customBook.url)
        ws.startDraft(in: customChapter.url)
        let draft3 = try #require(ws.selectedEntry)
        #expect(draft3.title == "Untitled")
        #expect(draft3.url.deletingLastPathComponent().standardizedFileURL == customChapter.url.standardizedFileURL)
        #expect(ws.draftFocusURL == draft3.url)

        // Daily note creates Journal/Daily/<ISO>.md and safely reopens without duplicates or data loss.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let fixedDate = calendar.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 12))!

        ws.openDailyNote(for: fixedDate, calendar: calendar)
        let daily = try #require(ws.selectedEntry)
        #expect(daily.title == "2026-12-29")
        #expect(daily.url.path.hasSuffix("/Journal/Daily/2026-12-29.md"))

        ws.updateActiveDocument(MarkdownDocument(
            title: "2026-12-29",
            blocks: [MarkdownBlock(kind: .paragraph([InlineSpan(text: "Morning reflection")]))]
        ))
        ws.saveActivePageImmediately()

        ws.selectEntry(draft3)
        ws.openDailyNote(for: fixedDate, calendar: calendar)
        #expect(ws.selectedEntry?.url == daily.url)
        #expect(ws.activeDocument?.blocks.first?.kind.plainText == "Morning reflection")
        let journalBooks = ws.books.filter { $0.name.lowercased().hasPrefix("journal") }
        #expect(journalBooks.count == 1)
        #expect(journalBooks[0].chapters.count == 1)
        #expect(journalBooks[0].chapters[0].items.count == 1)

        // Make current page dirty, then captureNote: must return Bool and leave dirty state untouched.
        ws.updateActiveDocument(MarkdownDocument(
            title: "2026-12-29",
            blocks: [MarkdownBlock(kind: .paragraph([InlineSpan(text: "Unsaved work in progress")]))]
        ))
        #expect(ws.isPageDirty == true)

        #expect(ws.captureNote("   \n  ") == false)
        #expect(ws.captureNote("Field mic idea\nUse windscreen at coast") == true)
        #expect(ws.captureNote("Field mic idea\nSecond take") == true)

        #expect(ws.selectedEntry?.url == daily.url)
        #expect(ws.isPageDirty == true)
        #expect(ws.activeDocument?.blocks.first?.kind.plainText == "Unsaved work in progress")

        let inboxItems = ws.books
            .first(where: { $0.name == "Notebook" })?
            .chapters.first(where: { $0.name == "Inbox" })?
            .items ?? []
        let captured = inboxItems.filter { $0.title.hasPrefix("Field mic idea") }
        #expect(captured.count == 2)
        let capturedBodies = try captured.map { try String(contentsOf: $0.url, encoding: .utf8) }
        #expect(capturedBodies.contains(where: { $0.contains("Use windscreen at coast") && !$0.contains("Second take") }))
        #expect(capturedBodies.contains(where: { $0.contains("Second take") && !$0.contains("Use windscreen at coast") }))
    }

    @Test("Wiki link resolution, ambiguity quick search fallback, outline heading target, and cached backlinks")
    func testWikiLinksAmbiguityAndBacklinks() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }

        let ws = harness.workspace
        let bookA = try harness.library.createBook(named: "Sound")
        let chField = try harness.library.createChapter(named: "Fieldwork", in: bookA.url)
        let chStudio = try harness.library.createChapter(named: "Mixing", in: bookA.url)
        let bookB = try harness.library.createBook(named: "Travel")
        let chTrips = try harness.library.createChapter(named: "Coast", in: bookB.url)

        let kitPage = try harness.library.createPage(
            named: "Recording Kit",
            in: chField.url,
            initialContent: """
            ## Preamp Setup

            Bring [[Porto Guide|Porto]] and review [[Roadmap]].

            ```
            [[Ignored In Fence]]
            ```

            Inline `[[Ignored In Code]]` link.
            """
        )
        let portoPage = try harness.library.createPage(
            named: "Porto Guide",
            in: chTrips.url,
            initialContent: "Pack [[Recording Kit#Preamp Setup]] for the harbor."
        )
        let fieldRoadmap = try harness.library.createPage(named: "Roadmap", in: chField.url, initialContent: "Field roadmap")
        let studioRoadmap = try harness.library.createPage(named: "Roadmap", in: chStudio.url, initialContent: "Mixing roadmap")

        ws.reloadLibrary()

        // Backlinks for Porto Guide should contain Recording Kit (and ignore fenced/code links).
        ws.selectEntry(portoPage)
        #expect(ws.backlinks.map(\.url) == [kitPage.url])

        // Resolving [[Recording Kit#Preamp Setup]] opens Recording Kit and sets outlineTarget to the H2 block.
        ws.openWikiLink("[[Recording Kit#Preamp Setup]]")
        #expect(ws.selectedEntry?.url == kitPage.url)
        #expect(ws.backlinks.map(\.url) == [portoPage.url])
        let headingBlock = try #require(ws.activeDocument?.blocks.first(where: {
            if case .heading = $0.kind { return true }
            return false
        }))
        #expect(ws.outlineTarget == headingBlock.id)

        // Ambiguous [[Roadmap]] opens Quick Search pre-populated with "Roadmap".
        ws.isSearchPopoverOpen = false
        ws.openWikiLink("Roadmap")
        #expect(ws.selectedEntry?.url == kitPage.url)
        #expect(ws.isSearchPopoverOpen == true)
        #expect(ws.searchQuery == "Roadmap")
        let roadmapTitleResultURLs = Set(
            ws.searchResults
                .filter { $0.title == "Roadmap" }
                .map(\.url.standardizedFileURL)
        )
        #expect(roadmapTitleResultURLs == Set([fieldRoadmap.url.standardizedFileURL, studioRoadmap.url.standardizedFileURL]))

        // Path-qualified [[Mixing/Roadmap]] resolves unambiguously.
        ws.openWikiLink("Mixing/Roadmap")
        #expect(ws.selectedEntry?.url == studioRoadmap.url)
        #expect(ws.isSearchPopoverOpen == false)

        // Live in-memory edits update backlinks immediately without requiring disk reload.
        ws.updateActiveDocument(MarkdownDocument(
            title: "Roadmap",
            blocks: [MarkdownBlock(kind: .paragraph([InlineSpan(text: "Connected to [[Porto Guide]]")]))]
        ))
        ws.saveActivePageImmediately()
        ws.selectEntry(portoPage)
        #expect(Set(ws.backlinks.map(\.url)) == Set([kitPage.url, studioRoadmap.url]))

        // Missing wiki target creates new page in active chapter.
        ws.openWikiLink("Harbor Schedule")
        let createdWiki = try #require(ws.selectedEntry)
        #expect(createdWiki.title == "Harbor Schedule")
        #expect(createdWiki.url.deletingLastPathComponent().standardizedFileURL == chTrips.url.standardizedFileURL)
    }

    @Test("Bounded version snapshots, reversible restore, recently deleted recovery, and private storage safeguards")
    func testBoundedSnapshotsDeletedRecoveryAndPrivateStorageSafeguards() throws {
        let harness = try makeHarness(maxSnapshotsPerPage: 3, maxDeletedPages: 2)
        defer { harness.cleanup() }

        let ws = harness.workspace
        let book = try harness.library.createBook(named: "Projects")
        let ch = try harness.library.createChapter(named: "Core", in: book.url)
        let page = try harness.library.createPage(named: "Design", in: ch.url, initialContent: "Version 1")
        ws.reloadLibrary()
        ws.selectEntry(page)

        for v in ["Version 2", "Version 3", "Version 4"] {
            ws.updateActiveDocument(MarkdownDocument(
                title: "Design",
                blocks: [MarkdownBlock(kind: .paragraph([InlineSpan(text: v)]))]
            ))
            ws.saveActivePageImmediately()
        }

        // Bounded to maxSnapshotsPerPage == 3 (newest first: Version 4, Version 3, Version 2).
        let snaps = ws.currentPageSnapshots
        #expect(snaps.count == 3)
        #expect(snaps.map(\.content) == ["Version 4", "Version 3", "Version 2"])

        // Confirm history files live next to stateURL and NEVER inside Markdown library root.
        #expect(FileManager.default.fileExists(atPath: harness.stateStore.historyDirectoryURL.path))
        let rootEntries = try FileManager.default.contentsOfDirectory(atPath: harness.libraryDir.path)
        #expect(!rootEntries.contains(where: { $0.contains("history") }))

        // Safeguard: NotesHistoryStore refuses to write inside Markdown library root.
        let unsafeHistory = NotesHistoryStore(
            directoryURL: ch.url.appendingPathComponent(".unsafe-history", isDirectory: true),
            forbiddenLibraryRootURL: harness.library.rootURL
        )
        #expect(throws: NotesHistoryError.self) {
            _ = try unsafeHistory.recordSnapshot(for: page.url, content: "Blocked")
        }

        // Restore Version 2 while having unsaved "Version 5 draft" in memory -> preserves "Version 5 draft" in snapshots.
        let snapV2 = try #require(snaps.last)
        ws.updateActiveDocument(MarkdownDocument(
            title: "Design",
            blocks: [MarkdownBlock(kind: .paragraph([InlineSpan(text: "Version 5 draft")]))]
        ))
        #expect(ws.restoreSnapshot(snapV2) == true)
        #expect(ws.activeDocument?.blocks.first?.kind.plainText == "Version 2")
        #expect(try String(contentsOf: page.url, encoding: .utf8) == "Version 2")
        #expect(ws.currentPageSnapshots.contains(where: { $0.content == "Version 5 draft" }))

        // Attach an exclusive inline diagram asset, delete the page, create a colliding page, and recover safely!
        let diag = try harness.library.createInlineDiagram(title: "Flow", forPageAt: page.url)
        let bodyWithDiagram = "Recovered prose\n\n![Flow](\(diag.relativePath))"
        ws.updateActiveDocument(MarkdownBlockCodec.parse(bodyWithDiagram, pageTitle: "Design"))
        ws.saveActivePageImmediately()

        ws.deleteEntry(url: page.url)
        #expect(!FileManager.default.fileExists(atPath: page.url.path))
        #expect(!FileManager.default.fileExists(atPath: diag.url.path))
        #expect(ws.deletedPages.count == 1)

        // Create a new live "Design.md" so recovery must avoid overwriting it.
        let colliding = try harness.library.createPage(named: "Design", in: ch.url, initialContent: "New live page")
        ws.reloadLibrary()

        let deletedRecord = try #require(ws.deletedPages.first)
        #expect(ws.restoreDeletedPage(deletedRecord) == true)
        #expect(ws.deletedPages.isEmpty)
        #expect(try String(contentsOf: colliding.url, encoding: .utf8) == "New live page")

        let recovered = try #require(ws.selectedEntry)
        #expect(recovered.title == "Design (Restored)")
        let recoveredText = try String(contentsOf: recovered.url, encoding: .utf8)
        #expect(recoveredText.contains("Recovered prose"))
        let recoveredRefs = MarkdownBlockCodec.referencedDiagramRelativePaths(in: recoveredText)
        #expect(recoveredRefs.count == 1)
        #expect(FileManager.default.fileExists(atPath: ch.url.appendingPathComponent(recoveredRefs[0]).path))

        // Bounded deletedPages cap (maxDeletedPages == 2) evicts oldest deleted record cleanly.
        let d1 = try harness.library.createPage(named: "Temp1", in: ch.url, initialContent: "1")
        let d2 = try harness.library.createPage(named: "Temp2", in: ch.url, initialContent: "2")
        let d3 = try harness.library.createPage(named: "Temp3", in: ch.url, initialContent: "3")
        ws.reloadLibrary()
        ws.deleteEntry(url: d1.url)
        ws.deleteEntry(url: d2.url)
        ws.deleteEntry(url: d3.url)
        #expect(ws.deletedPages.map(\.title) == ["Temp3", "Temp2"])

        // Verify NotesHistoryView initializes cleanly with store.
        ws.historyVisible = true
        let sheetView = NotesHistoryView(store: ws)
        _ = sheetView
        #expect(ws.historyVisible == true)
    }
}
