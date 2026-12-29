import Foundation
import Testing
@testable import NotesCore

@MainActor
@Suite("NotesBookColor")
struct NotesBookColorTests {
    private func makeTempStore() throws -> (NotesLibraryStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesBookColorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (NotesLibraryStore(rootURL: dir), dir)
    }

    @Test("NotesBookColorValue parses presets, hex values, automatic tokens, and rejects invalid input")
    func testColorValueParsingAndNormalization() {
        for preset in NotesBookPaletteColor.allCases {
            #expect(NotesBookColorValue(rawValue: preset.rawValue) == .preset(preset))
            #expect(NotesBookColorValue(rawValue: "  \(preset.rawValue.uppercased())  ") == .preset(preset))
        }

        #expect(NotesBookColorValue(rawValue: "#3B82F6") == .hex("#3b82f6"))
        #expect(NotesBookColorValue(rawValue: "ff00aa") == .hex("#ff00aa"))
        #expect(NotesBookColorValue.normalizedStorageValue("#A1B2C3") == "#a1b2c3")

        #expect(NotesBookColorValue(rawValue: nil) == nil)
        #expect(NotesBookColorValue(rawValue: "") == nil)
        #expect(NotesBookColorValue(rawValue: "   ") == nil)
        #expect(NotesBookColorValue(rawValue: "automatic") == nil)
        #expect(NotesBookColorValue(rawValue: "AUTO") == nil)
        #expect(NotesBookColorValue.isAutomaticToken(nil))
        #expect(NotesBookColorValue.isAutomaticToken("automatic"))
        #expect(!NotesBookColorValue.isAutomaticToken("blue"))

        #expect(NotesBookColorValue(rawValue: "#12345") == nil)
        #expect(NotesBookColorValue(rawValue: "#1234567") == nil)
        #expect(NotesBookColorValue(rawValue: "#gggggg") == nil)
        #expect(NotesBookColorValue(rawValue: "chartreuse") == nil)

        #expect(NotesBookColorValue.hexString(red: 1.0, green: 0.5, blue: 0.0) == "#ff8000")
        #expect(NotesBookColorValue.hexString(red: -0.2, green: 1.5, blue: 0.0) == "#00ff00")
    }

    @Test("NotesMeta decodes legacy files without bookColor and round-trips bookColor")
    func testNotesMetaBackwardCompatibilityAndRoundTrip() throws {
        let legacyJSON = Data("""
        {
          "icons": { "Chapter 1": "sparkles" },
          "order": ["Chapter 1", "Chapter 2"]
        }
        """.utf8)
        let decodedLegacy = try JSONDecoder().decode(NotesMeta.self, from: legacyJSON)
        #expect(decodedLegacy.order == ["Chapter 1", "Chapter 2"])
        #expect(decodedLegacy.icons == ["Chapter 1": "sparkles"])
        #expect(decodedLegacy.bookColor == nil)

        let withColor = NotesMeta(order: ["A"], icons: ["A": "folder"], bookColor: "purple")
        let encoded = try JSONEncoder().encode(withColor)
        let roundTripped = try JSONDecoder().decode(NotesMeta.self, from: encoded)
        #expect(roundTripped == withColor)
    }

    @Test("setBookColor persists in book's own .notes-meta.json, retains icons and order, and follows rename")
    func testSetBookColorPersistsRetainsMetaAndFollowsRename() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let book = try store.createBook(named: "Projects", icon: "hammer")
        let ch1 = try store.createChapter(named: "Alpha", in: book.url, icon: "sparkles")
        let ch2 = try store.createChapter(named: "Beta", in: book.url)
        try store.reorderEntries(in: book.url, orderedFileNames: [ch2.url.lastPathComponent, ch1.url.lastPathComponent])

        // Set preset color
        try store.setBookColor("Blue", forBookAt: book.url)
        var loaded = try store.loadBooks()
        #expect(loaded.count == 1)
        #expect(loaded[0].color == "blue")
        #expect(loaded[0].icon == "hammer")
        #expect(loaded[0].chapters.map(\.name) == ["Beta", "Alpha"])
        #expect(loaded[0].chapters.first(where: { $0.name == "Alpha" })?.icon == "sparkles")

        // Switch to custom hex color
        try store.setBookColor("#2A9D8F", forBookAt: book.url)
        loaded = try store.loadBooks()
        #expect(loaded[0].color == "#2a9d8f")

        // Rename book -> color in book's own .notes-meta.json follows automatically
        let renamedURL = try store.renameBook(at: book.url, to: "Studio Projects")
        loaded = try store.loadBooks()
        #expect(loaded.count == 1)
        #expect(loaded[0].name == "Studio Projects")
        #expect(loaded[0].color == "#2a9d8f")
        #expect(loaded[0].icon == "hammer")
        #expect(loaded[0].chapters.map(\.name) == ["Beta", "Alpha"])

        // Clear back to Automatic
        try store.setBookColor(nil, forBookAt: renamedURL)
        loaded = try store.loadBooks()
        #expect(loaded[0].color == nil)
        #expect(loaded[0].chapters.map(\.name) == ["Beta", "Alpha"])
        #expect(loaded[0].chapters.first(where: { $0.name == "Alpha" })?.icon == "sparkles")
    }

    @Test("setBookColor validates direct children, rejects invalid colors, and refuses to clobber corrupt metadata")
    func testSetBookColorValidationAndNoClobber() throws {
        let (store, root) = try makeTempStore()
        let externalDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesBookColorExternal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: externalDir)
        }

        let book = try store.createBook(named: "Work")
        let chapter = try store.createChapter(named: "Sprint", in: book.url)

        // Rejects grandchild (chapter)
        #expect(throws: NotesLibraryError.invalidName) {
            try store.setBookColor("red", forBookAt: chapter.url)
        }

        // Rejects outside directory
        #expect(throws: NotesLibraryError.invalidName) {
            try store.setBookColor("red", forBookAt: externalDir)
        }

        // Rejects symlinked book directory
        let symlinkBook = root.appendingPathComponent("LinkedBook", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkBook, withDestinationURL: externalDir)
        #expect(throws: NotesLibraryError.invalidName) {
            try store.setBookColor("red", forBookAt: symlinkBook)
        }

        // Rejects invalid color token
        #expect(throws: NotesLibraryError.invalidName) {
            try store.setBookColor("not-a-color", forBookAt: book.url)
        }

        // Refuses to clobber corrupt .notes-meta.json
        let corruptMetaURL = book.url.appendingPathComponent(NotesLibraryStore.metaFileName)
        let corruptPayload = Data("{ not valid json".utf8)
        try corruptPayload.write(to: corruptMetaURL)

        var threwIOError = false
        do {
            try store.setBookColor("green", forBookAt: book.url)
        } catch let error as NotesLibraryError {
            if case .ioFailed = error {
                threwIOError = true
            }
        }
        #expect(threwIOError)
        #expect(try Data(contentsOf: corruptMetaURL) == corruptPayload)
    }
}
