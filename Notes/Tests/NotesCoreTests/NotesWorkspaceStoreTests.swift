import Foundation
import Testing
@testable import NotesCore
@testable import NotesUI

@MainActor
@Suite("NotesWorkspaceStore")
struct NotesWorkspaceStoreTests {
    private func makeTempWorkspace() throws -> (NotesWorkspaceStore, NotesLibraryStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesWS-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let libDir = dir.appendingPathComponent("Notes", isDirectory: true)
        let stateURL = dir.appendingPathComponent("state.json")
        let library = NotesLibraryStore(rootURL: libDir)
        let stateStore = NotesStateStore(stateURL: stateURL)
        let ws = NotesWorkspaceStore(library: library, stateStore: stateStore, enableWatcher: false)
        return (ws, library, dir)
    }

    @Test("Selecting a page loads it and saving persists edits")
    func testSelectPageLoadsAndSavesChanges() throws {
        let (ws, library, dir) = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: dir) }

        let book = try library.createBook(named: "Projects")
        let ch = try library.createChapter(named: "Atlas", in: book.url)
        let page = try library.createPage(named: "Overview", in: ch.url, initialContent: "Initial body")
        ws.reloadLibrary()
        ws.selectEntry(page)

        #expect(ws.activeMode == .page)
        #expect(ws.activeDocument?.blocks.first?.kind.plainText == "Initial body")
        #expect(!ws.isPageDirty)

        ws.updateActiveDocument(MarkdownDocument(
            title: "Overview",
            blocks: [MarkdownBlock(kind: .paragraph([InlineSpan(text: "Updated body")]))]
        ), coalesceKey: nil)
        #expect(ws.isPageDirty)

        ws.saveActivePageImmediately()
        #expect(!ws.isPageDirty)
        let saved = try String(contentsOf: page.url, encoding: .utf8)
        #expect(saved.contains("Updated body"))
    }

    @Test("External disk change reloads clean open page and flags conflict when dirty")
    func testExternalChangeReloadsCleanOrFlagsDirtyConflict() throws {
        let (ws, library, dir) = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: dir) }

        let book = try library.createBook(named: "Projects")
        let ch = try library.createChapter(named: "Atlas", in: book.url)
        let page = try library.createPage(named: "Spec", in: ch.url, initialContent: "Version 1")
        ws.reloadLibrary()
        ws.selectEntry(page)

        // Clean page reloads silently.
        try Data("Version 2".utf8).write(to: page.url, options: .atomic)
        ws.handleExternalFilesystemChange()
        #expect(ws.activeDocument?.blocks.first?.kind.plainText == "Version 2")
        #expect(!ws.externalConflictDetected)

        // Dirty page flags conflict instead of overwriting user edits.
        ws.updateActiveDocument(MarkdownDocument(
            title: "Spec",
            blocks: [MarkdownBlock(kind: .paragraph([InlineSpan(text: "Local edit")]))]
        ), coalesceKey: nil)
        #expect(ws.isPageDirty)

        try Data("Version 3 from disk".utf8).write(to: page.url, options: .atomic)
        ws.handleExternalFilesystemChange()
        #expect(ws.externalConflictDetected)
        #expect(ws.activeDocument?.blocks.first?.kind.plainText == "Local edit")

        ws.reloadActivePageFromDisk()
        #expect(!ws.externalConflictDetected)
        #expect(ws.activeDocument?.blocks.first?.kind.plainText == "Version 3 from disk")
    }

    @Test("Creating, renaming, and deleting Book/Chapter/Page updates selection")
    func testCreateRenameDeleteBookChapterPageUpdatesSelection() throws {
        let (ws, _, dir) = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: dir) }

        ws.createBook(named: "Education")
        #expect(ws.books.map(\.name) == ["Education"])
        let bookURL = ws.books[0].url

        ws.createChapter(named: "Algorithms", in: bookURL)
        #expect(ws.books[0].chapters.map(\.name) == ["Algorithms"])
        let chURL = ws.books[0].chapters[0].url

        ws.createPage(named: "Graphs", in: chURL)
        #expect(ws.selectedEntry?.title == "Graphs")
        let page = try #require(ws.selectedEntry)

        ws.renameEntry(url: page.url, kind: .page, to: "Trees")
        #expect(ws.selectedEntry?.title == "Trees")
        let renamed = try #require(ws.selectedEntry)

        ws.deleteEntry(url: renamed.url)
        #expect(ws.books[0].chapters[0].items.isEmpty)
        #expect(ws.selectedEntry == nil)
    }

    @Test("Maximized diagram mode tracks return page URL")
    func testMaximizedDiagramModeTracksReturnPageURL() throws {
        let (ws, library, dir) = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: dir) }

        let book = try library.createBook(named: "Projects")
        let ch = try library.createChapter(named: "App", in: book.url)
        let page = try library.createPage(named: "Home", in: ch.url, initialContent: "Hello")
        let inline = try library.createInlineDiagram(title: "Flow", forPageAt: page.url)

        ws.reloadLibrary()
        ws.selectEntry(page)
        ws.openMaximizedDiagram(url: inline.url, title: "Flow", returnToPageURL: page.url)

        if case let .maximizedDiagram(url, title, returnURL) = ws.activeMode {
            #expect(url == inline.url)
            #expect(title == "Flow")
            #expect(returnURL == page.url)
        } else {
            Issue.record("Expected maximizedDiagram mode")
        }

        ws.exitMaximizedDiagram()
        #expect(ws.activeMode == .page)
        #expect(ws.selectedEntry?.url == page.url)
    }
}
