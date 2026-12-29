import Foundation
import Testing
@testable import NotesCore
@testable import NotesUI

@Suite("NotesIconPicker")
struct NotesIconPickerTests {
    private func makeTempLibrary() throws -> (NotesLibraryStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("IconPicker-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (NotesLibraryStore(rootURL: dir), dir)
    }

    @Test("setIcon persists icons for books, chapters, and pages while preserving order and bookColor")
    func testSetIconPersistsAcrossLevels() throws {
        let (library, root) = try makeTempLibrary()
        defer { try? FileManager.default.removeItem(at: root) }

        let book = try library.createBook(named: "Education")
        try library.setBookColor("purple", forBookAt: book.url)
        let chapter = try library.createChapter(named: "Roadmap", in: book.url)
        let page = try library.createPage(named: "Overview", in: chapter.url, initialContent: "Hi")

        try library.setIcon("graduationcap", forItemAt: book.url)
        try library.setIcon("network", forItemAt: chapter.url)
        try library.setIcon("compass.drawing", forItemAt: page.url)

        let books = try library.loadBooks()
        let loadedBook = try #require(books.first)
        #expect(loadedBook.icon == "graduationcap")
        #expect(loadedBook.color == "purple")
        #expect(loadedBook.chapters.first?.icon == "network")
        #expect(loadedBook.chapters.first?.items.first?.icon == "compass.drawing")

        // Clearing icon with nil or whitespace removes it without disturbing bookColor
        try library.setIcon(nil, forItemAt: page.url)
        try library.setIcon("   ", forItemAt: chapter.url)
        let reloaded = try library.loadBooks()
        #expect(reloaded.first?.chapters.first?.icon == nil)
        #expect(reloaded.first?.chapters.first?.items.first?.icon == nil)
        #expect(reloaded.first?.color == "purple")
    }

    @Test("setIcon rejects outside paths and refuses to clobber corrupt metadata")
    func testSetIconValidationAndSafety() throws {
        let (library, root) = try makeTempLibrary()
        defer { try? FileManager.default.removeItem(at: root) }

        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("Outside-\(UUID().uuidString)")
        #expect(throws: NotesLibraryError.self) {
            try library.setIcon("star", forItemAt: outside)
        }

        let book = try library.createBook(named: "SafeBook")
        let chapter = try library.createChapter(named: "Ch", in: book.url)
        let corruptMeta = book.url.appendingPathComponent(NotesLibraryStore.metaFileName)
        try Data("{ invalid json".utf8).write(to: corruptMeta)

        #expect(throws: NotesLibraryError.self) {
            try library.setIcon("folder", forItemAt: chapter.url)
        }
        #expect(try String(contentsOf: corruptMeta, encoding: .utf8) == "{ invalid json")
    }

    @Test("NotesIconCatalog provides categorized SF Symbols")
    func testIconCatalogPopulated() {
        #expect(!NotesIconCatalog.categories.isEmpty)
        let allSymbols = NotesIconCatalog.categories.flatMap(\.items)
        #expect(allSymbols.count >= 20)
        #expect(allSymbols.contains { $0.symbol == "network" })
        #expect(allSymbols.contains { $0.symbol == "terminal" })
    }
}
