import Foundation
import Testing
@testable import NotesCore
@testable import NotesUI

@Suite("WorkspaceSuperpowers")
struct WorkspaceSuperpowersTests {
    private func makeTempLibrary() throws -> (NotesLibraryStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Superpowers-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (NotesLibraryStore(rootURL: dir), dir)
    }

    @Test("NotesTaskScanner computes chapter-level checklist rollups and skips fenced code blocks")
    func testTaskScannerChapterRollupAndCodeFenceExclusion() throws {
        let (library, root) = try makeTempLibrary()
        defer { try? FileManager.default.removeItem(at: root) }

        let book = try library.createBook(named: "Education")
        let ch = try library.createChapter(named: "Infoblox", in: book.url)
        _ = try library.createPage(
            named: "Q1",
            in: ch.url,
            initialContent: """
            - [x] Setup **vNIOS** grid
            - [ ] Pass `Terraform 004`

            ```markdown
            - [ ] Ignored checkbox inside code fence
            ```
            """
        )
        _ = try library.createPage(
            named: "Q2",
            in: ch.url,
            initialContent: """
            - [ ] Deploy AWS hub VPC
            - [x] Book exam
            """
        )

        let books = try library.loadBooks()
        let summary = NotesTaskScanner.scan(books: books)
        let stats = try #require(summary.chapterStatsByPath[ch.url.standardizedFileURL.path])
        #expect(stats.completed == 2)
        #expect(stats.total == 4)
        #expect(stats.compactLabel == "2/4")
        #expect(summary.openTasks.count == 2)
        #expect(summary.openTasks(matching: "terraform").map(\.text) == ["Pass Terraform 004"])
    }

    @Test("Spotlight todo: filter surfaces open tasks and > Open Tasks command is available")
    func testSpotlightTodoFilterAndCommand() throws {
        #expect(NotesQuickSearchSupport.taskFilterQuery(from: "todo:") == "")
        #expect(NotesQuickSearchSupport.taskFilterQuery(from: "todo: terraform") == "terraform")
        #expect(NotesQuickSearchSupport.taskFilterQuery(from: "tasks: aws") == "aws")
        #expect(NotesQuickSearchSupport.taskFilterQuery(from: "normal query") == nil)

        let sampleTask = NotesTaskItem(
            pageURL: URL(fileURLWithPath: "/tmp/Q1.md"),
            pageTitle: "Q1",
            bookName: "Education",
            chapterName: "Infoblox",
            text: "Pass Terraform 004",
            checked: false,
            lineIndex: 3
        )
        let sections = NotesQuickSearchSupport.buildSections(
            query: "todo: terraform",
            recentEntries: [],
            pinnedEntries: [],
            books: [],
            searchResults: [],
            selectedEntry: nil,
            isSelectedPinned: false,
            focusMode: false,
            sidebarVisible: true,
            openTasks: [sampleTask]
        )
        let taskSection = try #require(sections.first { $0.id == "tasks" })
        #expect(taskSection.items.count == 1)

        let commands = NotesQuickSearchSupport.availableCommands(
            selectedEntry: nil,
            isSelectedPinned: false,
            focusMode: false,
            sidebarVisible: true,
            query: "> tasks"
        )
        #expect(commands.contains { $0.commandID == .showOpenTasks })
    }

    @Test("Inline [[ wiki-link autocomplete detects unclosed bracket queries and applies clean replacement")
    func testWikiLinkAutocompleteDetectionAndReplacement() {
        let text = "Check [[Q1 Lab"
        let match = NotesWikiLinkHelper.activeAutocomplete(in: text, caretUTF16: (text as NSString).length)
        #expect(match?.query == "Q1 Lab")
        #expect(match?.replaceUTF16Range == NSRange(location: 6, length: 8))

        // Closed link should NOT trigger autocomplete
        let closed = "Check [[Q1 Lab]] next"
        #expect(NotesWikiLinkHelper.activeAutocomplete(in: closed, caretUTF16: (closed as NSString).length) == nil)

        // Replacement cleanly substitutes [[query with [[Title]]
        let spans = [InlineSpan(text: "Check [[Q1 Lab")]
        let replaced = NotesWikiLinkHelper.applyingAutocomplete(
            title: "Q1 Lab Blueprint",
            to: spans,
            replacing: NSRange(location: 6, length: 8)
        )
        #expect(replaced.map(\.text).joined() == "Check [[Q1 Lab Blueprint]]")
    }

    @Test("Sidebar resize clamps bounds, respects window width cap, persists, and resets to default")
    @MainActor
    func testSidebarResizeClampPersistAndReset() throws {
        let (library, root) = try makeTempLibrary()
        defer { try? FileManager.default.removeItem(at: root) }

        let stateURL = root.appendingPathComponent("state.json")
        let stateStore = NotesStateStore(stateURL: stateURL)
        let store = NotesWorkspaceStore(library: library, stateStore: stateStore, enableWatcher: false)

        // Clamps to min and max bounds
        store.setSidebarWidth(90, persist: false)
        #expect(store.sidebarWidth == NotesChromeMetrics.minSidebarWidth)

        store.setSidebarWidth(999, persist: false)
        #expect(store.sidebarWidth == NotesChromeMetrics.maxSidebarWidth)

        // Respects dynamic window cap on narrower desktop windows
        let capFor760 = NotesChromeMetrics.maxDockedSidebarWidth(forTotalWindowWidth: 760)
        #expect(capFor760 == 420)
        let capFor620 = NotesChromeMetrics.maxDockedSidebarWidth(forTotalWindowWidth: 620)
        #expect(capFor620 == 280)
        store.setSidebarWidth(350, maxAvailableWidth: capFor620, persist: false)
        #expect(store.sidebarWidth == 280)

        // Persists across relaunch when persist == true
        store.setSidebarWidth(312, persist: true)
        #expect(store.sidebarWidth == 312)
        let reloaded = NotesWorkspaceStore(library: library, stateStore: stateStore, enableWatcher: false)
        #expect(reloaded.sidebarWidth == 312)

        // Reset restores default width and persists
        reloaded.resetSidebarWidth()
        #expect(reloaded.sidebarWidth == DotfilesDesignTokens.sidebarDefaultWidth)
        let afterReset = NotesWorkspaceStore(library: library, stateStore: stateStore, enableWatcher: false)
        #expect(afterReset.sidebarWidth == DotfilesDesignTokens.sidebarDefaultWidth)
    }
}
