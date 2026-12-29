import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import NotesCore

func makeTestImageData(typeIdentifier: String) -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
    guard let ctx = CGContext(
        data: nil,
        width: 2,
        height: 2,
        bitsPerComponent: 8,
        bytesPerRow: 8,
        space: colorSpace,
        bitmapInfo: bitmapInfo.rawValue
    ) else {
        fatalError("Failed to create CGContext")
    }
    ctx.setFillColor(CGColor(red: 0.25, green: 0.65, blue: 0.45, alpha: 1.0))
    ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
    guard let cgImage = ctx.makeImage(),
          let mutable = CFDataCreateMutable(nil, 0),
          let dest = CGImageDestinationCreateWithData(mutable, typeIdentifier as CFString, 1, nil) else {
        fatalError("Failed to create CGImageDestination for \(typeIdentifier)")
    }
    CGImageDestinationAddImage(dest, cgImage, nil)
    guard CGImageDestinationFinalize(dest) else {
        fatalError("Failed to finalize image for \(typeIdentifier)")
    }
    return mutable as Data
}

@Suite("NotesLibraryStore")
struct NotesLibraryStoreTests {
    private func makeTempStore() throws -> (NotesLibraryStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesLibTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = NotesLibraryStore(rootURL: dir)
        return (store, dir)
    }

    @Test("loadBooks ignores hidden files, assets/, and deeper subdirs, and respects .notes-meta.json order")
    func testLoadBooksIgnoresHiddenAssetsAndOrdersWithMeta() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let bookA = try store.createBook(named: "Education")
        let bookB = try store.createBook(named: "Projects")
        try store.reorderEntries(in: root, orderedFileNames: [bookB.url.lastPathComponent, bookA.url.lastPathComponent])

        let ch = try store.createChapter(named: "Atlas", in: bookB.url)
        _ = try store.createPage(named: "Beta", in: ch.url, initialContent: "b")
        _ = try store.createPage(named: "Alpha", in: ch.url, initialContent: "a")
        _ = try store.createStandaloneDiagram(named: "Flow", in: ch.url)

        // Hidden file, assets folder, deeper subdir, unsupported file.
        try Data("x".utf8).write(to: ch.url.appendingPathComponent(".DS_Store"))
        let assets = ch.url.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: assets.appendingPathComponent("inline.diagram.json"))
        let nested = ch.url.appendingPathComponent("Subfolder", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data("notes".utf8).write(to: ch.url.appendingPathComponent("ignore.txt"))

        let books = try store.loadBooks()
        #expect(books.map(\.name) == ["Projects", "Education"])
        let items = books[0].chapters[0].items
        #expect(items.map(\.title) == ["Alpha", "Beta", "Flow"])
        #expect(items.filter(\.isStandaloneDiagram).map(\.title) == ["Flow"])
    }

    @Test("Sanitizes unsafe names, deduplicates collisions, and handles case-only APFS renames")
    func testSanitizesNamesDeduplicatesAndCaseRenames() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        #expect(NotesLibraryStore.sanitizeFileName("Q1 / Plan: v1\0 ") == "Q1 Plan v1")

        let book = try store.createBook(named: "Work")
        let chapter = try store.createChapter(named: "Q1 / Plan: v1", in: book.url)
        #expect(chapter.name == "Q1 Plan v1")

        let p1 = try store.createPage(named: "Untitled", in: chapter.url)
        let p2 = try store.createPage(named: "Untitled", in: chapter.url)
        #expect(p1.url.lastPathComponent == "Untitled.md")
        #expect(p2.url.lastPathComponent == "Untitled 2.md")

        let lower = try store.createPage(named: "notes", in: chapter.url, initialContent: "hello")
        let renamed = try store.renamePage(at: lower.url, to: "Notes")
        #expect(renamed.lastPathComponent == "Notes.md")
        #expect(FileManager.default.fileExists(atPath: renamed.path))
        let content = try String(contentsOf: renamed, encoding: .utf8)
        #expect(content == "hello")
    }

    @Test("Renaming page updates matching leading H1 in lockstep")
    func testRenamePageUpdatesMatchingLeadingH1() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let book = try store.createBook(named: "Projects")
        let chapter = try store.createChapter(named: "CLI", in: book.url)
        let page = try store.createPage(named: "Initial", in: chapter.url, initialContent: "# Initial\n\nBody text.")

        let renamedURL = try store.renamePage(at: page.url, to: "Final Spec")
        let updated = try String(contentsOf: renamedURL, encoding: .utf8)
        #expect(updated.hasPrefix("# Final Spec\n\nBody text."))
    }

    @Test("Duplicate clones assets and delete preserves shared assets")
    func testDuplicateClonesAssetsAndDeletePreservesSharedAssets() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let book = try store.createBook(named: "Projects")
        let chapter = try store.createChapter(named: "App", in: book.url)
        let p1 = try store.createPage(named: "Design", in: chapter.url)
        let inline1 = try store.createInlineDiagram(title: "Shared", forPageAt: p1.url)
        let inlineExclusive = try store.createInlineDiagram(title: "Exclusive", forPageAt: p1.url)

        let p1Content = "![Shared](\(inline1.relativePath))\n\n![Exclusive](\(inlineExclusive.relativePath))"
        try Data(p1Content.utf8).write(to: p1.url, options: .atomic)

        // Duplicate clones both assets independently.
        let copy = try store.duplicatePage(at: p1.url)
        let copyRaw = try String(contentsOf: copy.url, encoding: .utf8)
        let copyRefs = MarkdownBlockCodec.referencedDiagramRelativePaths(in: copyRaw)
        #expect(copyRefs.count == 2)
        #expect(!copyRefs.contains(inline1.relativePath))
        #expect(!copyRefs.contains(inlineExclusive.relativePath))

        // Make p2 share inline1 with p1.
        let p2 = try store.createPage(named: "Companion", in: chapter.url, initialContent: "![Shared](\(inline1.relativePath))")
        let counts = store.sharedAssetCount(whenDeletingPageAt: p1.url)
        #expect(counts.exclusiveAssets.count == 1)
        #expect(counts.sharedAssets.count == 1)

        let deletedAssets = try store.deleteItem(at: p1.url)
        #expect(deletedAssets == 1)
        #expect(!FileManager.default.fileExists(atPath: inlineExclusive.url.path))
        #expect(FileManager.default.fileExists(atPath: inline1.url.path))
        #expect(FileManager.default.fileExists(atPath: p2.url.path))
    }

    @Test("Move page migrates unshared assets and copies shared assets between chapters")
    func testMovePageMigratesAssetsBetweenChapters() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let book = try store.createBook(named: "Projects")
        let src = try store.createChapter(named: "Source", in: book.url)
        let dst = try store.createChapter(named: "Dest", in: book.url)

        let p1 = try store.createPage(named: "MoveMe", in: src.url)
        let asset = try store.createInlineDiagram(title: "Flow", forPageAt: p1.url)
        let shared = try store.createInlineDiagram(title: "Shared", forPageAt: p1.url)
        try Data("![Flow](\(asset.relativePath))\n\n![Shared](\(shared.relativePath))".utf8).write(to: p1.url)
        _ = try store.createPage(named: "Stays", in: src.url, initialContent: "![Shared](\(shared.relativePath))")

        let movedURL = try store.moveItem(at: p1.url, toParent: dst.url)
        #expect(movedURL.deletingLastPathComponent().standardizedFileURL == dst.url.standardizedFileURL)
        #expect(!FileManager.default.fileExists(atPath: asset.url.path))
        #expect(FileManager.default.fileExists(atPath: shared.url.path))

        let dstAsset = dst.url.appendingPathComponent(asset.relativePath)
        let dstShared = dst.url.appendingPathComponent(shared.relativePath)
        #expect(FileManager.default.fileExists(atPath: dstAsset.path))
        #expect(FileManager.default.fileExists(atPath: dstShared.path))
    }

    @Test("Reorder persists order in .notes-meta.json")
    func testReorderPersistsInNotesMeta() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let book = try store.createBook(named: "Study")
        let ch = try store.createChapter(named: "Math", in: book.url)
        let a = try store.createPage(named: "Algebra", in: ch.url)
        let b = try store.createPage(named: "Calculus", in: ch.url)
        let c = try store.createPage(named: "Geometry", in: ch.url)

        try store.reorderEntries(in: ch.url, orderedFileNames: [c.url.lastPathComponent, a.url.lastPathComponent, b.url.lastPathComponent])
        let items = try store.loadBooks()[0].chapters[0].items
        #expect(items.map(\.title) == ["Geometry", "Algebra", "Calculus"])
    }

    @Test("Search matches titles and body snippets")
    func testSearchMatchesTitlesAndBodySnippets() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let book = try store.createBook(named: "Engineering")
        let ch = try store.createChapter(named: "Backend", in: book.url)
        _ = try store.createPage(named: "Caching Strategy", in: ch.url, initialContent: "Redis TTL keeps latency low across regions.")
        _ = try store.createPage(named: "Logging", in: ch.url, initialContent: "Structured JSON traces.")

        let byTitle = store.search(query: "caching")
        #expect(byTitle.count == 1)
        #expect(byTitle[0].title == "Caching Strategy")
        #expect(byTitle[0].bookName == "Engineering")

        let byBody = store.search(query: "latency")
        #expect(byBody.count == 1)
        #expect(byBody[0].snippet.localizedCaseInsensitiveContains("latency"))
    }

    @Test("Starter book creates valid book, chapter, welcome page, and inline diagram")
    func testStarterBookCreatesValidBookChapterPageAndDiagram() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let book = try store.createStarterBook()
        #expect(book.name == "Projects")
        #expect(book.chapters.count == 1)
        let page = book.chapters[0].items[0]
        let doc = try store.readPage(at: page.url)
        #expect(doc.blocks.contains { if case .diagram = $0.kind { return true }; return false })
        let refs = MarkdownBlockCodec.referencedDiagramRelativePaths(in: try String(contentsOf: page.url, encoding: .utf8))
        #expect(refs.count == 1)
        let diagURL = book.chapters[0].url.appendingPathComponent(refs[0])
        #expect(FileManager.default.fileExists(atPath: diagURL.path))
    }

    @Test("saveInlineImage and importInlineImage deduplicate slugs, preserve format, and reject corrupt/unsupported files")
    func testSaveAndImportInlineImages() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let book = try store.createBook(named: "Work")
        let ch = try store.createChapter(named: "Design", in: book.url)
        let page = try store.createPage(named: "Specs", in: ch.url)
        let pngData = makeTestImageData(typeIdentifier: "public.png")
        let jpegData = makeTestImageData(typeIdentifier: "public.jpeg")

        let first = try store.saveInlineImage(data: pngData, preferredName: "Pasted Image!", fileExtension: "PNG", forPageAt: page.url)
        let second = try store.saveInlineImage(data: pngData, preferredName: "Pasted Image!", fileExtension: "png", forPageAt: page.url)
        #expect(first.relativePath == "assets/pasted-image.png")
        #expect(second.relativePath == "assets/pasted-image-2.png")
        #expect(try Data(contentsOf: first.url) == pngData)
        #expect(try Data(contentsOf: second.url) == pngData)

        // Import preserves exact JPEG bytes and extension.
        let srcJpg = root.appendingPathComponent("Hero Shot.JPEG")
        try jpegData.write(to: srcJpg)
        let imported = try store.importInlineImage(from: srcJpg, forPageAt: page.url)
        #expect(imported.relativePath == "assets/hero-shot.jpeg")
        #expect(try Data(contentsOf: imported.url) == jpegData)

        // Rejects unsupported extension.
        let txtFile = root.appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: txtFile)
        #expect(throws: NotesLibraryError.self) {
            _ = try store.importInlineImage(from: txtFile, forPageAt: page.url)
        }

        // Rejects corrupted/fake-extension image without writing into assets/.
        let fakePng = root.appendingPathComponent("fake.png")
        try Data("not really a png".utf8).write(to: fakePng)
        #expect(throws: NotesLibraryError.self) {
            _ = try store.importInlineImage(from: fakePng, forPageAt: page.url)
        }
        let fakeDst = ch.url.appendingPathComponent("assets/fake.png")
        #expect(!FileManager.default.fileExists(atPath: fakeDst.path))
    }

    @Test("Mixed diagram + image assets duplicate, move across chapters, and respect shared/exclusive delete rules")
    func testMixedDiagramAndImageAssetLifecycle() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let book = try store.createBook(named: "Projects")
        let src = try store.createChapter(named: "Src", in: book.url)
        let dst = try store.createChapter(named: "Dst", in: book.url)
        let pngData = makeTestImageData(typeIdentifier: "public.png")
        let jpgData = makeTestImageData(typeIdentifier: "public.jpeg")

        let p1 = try store.createPage(named: "Main", in: src.url)
        let diag = try store.createInlineDiagram(title: "Arch", forPageAt: p1.url)
        let exclusiveImg = try store.saveInlineImage(data: pngData, preferredName: "screen", fileExtension: "png", forPageAt: p1.url)
        let sharedImg = try store.saveInlineImage(data: jpgData, preferredName: "shared", fileExtension: "jpg", forPageAt: p1.url)
        let outside = root.appendingPathComponent("outside.png")
        try pngData.write(to: outside)

        let body = """
        ![Arch](\(diag.relativePath))

        ![Screen](\(exclusiveImg.relativePath))

        ![Shared](\(sharedImg.relativePath))

        ![Escape](../../outside.png)
        """
        try Data(body.utf8).write(to: p1.url, options: .atomic)
        _ = try store.createPage(named: "Sibling", in: src.url, initialContent: "![Shared](\(sharedImg.relativePath))")

        // Duplicate clones all 3 safe assets preserving each extension (.diagram.json, .png, .jpg).
        let copy = try store.duplicatePage(at: p1.url)
        let copyRaw = try String(contentsOf: copy.url, encoding: .utf8)
        let copyRefs = MarkdownBlockCodec.referencedInlineAssetRelativePaths(in: copyRaw)
        #expect(copyRefs.count == 3)
        #expect(copyRefs.contains { $0.hasSuffix(".diagram.json") && $0 != diag.relativePath })
        #expect(copyRefs.contains { $0.hasSuffix(".png") && $0 != exclusiveImg.relativePath })
        #expect(copyRefs.contains { $0.hasSuffix(".jpg") && $0 != sharedImg.relativePath })
        for ref in copyRefs {
            #expect(FileManager.default.fileExists(atPath: src.url.appendingPathComponent(ref).path))
        }

        // Move p1 to dst migrates exclusive diagram + exclusive png, copies shared jpg.
        let movedURL = try store.moveItem(at: p1.url, toParent: dst.url)
        #expect(!FileManager.default.fileExists(atPath: diag.url.path))
        #expect(!FileManager.default.fileExists(atPath: exclusiveImg.url.path))
        #expect(FileManager.default.fileExists(atPath: sharedImg.url.path))
        #expect(FileManager.default.fileExists(atPath: dst.url.appendingPathComponent(diag.relativePath).path))
        #expect(FileManager.default.fileExists(atPath: dst.url.appendingPathComponent(exclusiveImg.relativePath).path))
        #expect(FileManager.default.fileExists(atPath: dst.url.appendingPathComponent(sharedImg.relativePath).path))

        // Delete moved page removes its 3 now-exclusive assets in dst without touching outside.png or src's sharedImg.
        let counts = store.sharedAssetCount(whenDeletingPageAt: movedURL)
        #expect(counts.exclusiveAssets.count == 3)
        #expect(counts.sharedAssets.isEmpty)
        let removed = try store.deleteItem(at: movedURL)
        #expect(removed == 3)
        #expect(FileManager.default.fileExists(atPath: outside.path))
        #expect(FileManager.default.fileExists(atPath: sharedImg.url.path))
    }

    @Test("Case-insensitive asset sharing protects files on APFS during delete and move")
    func testCaseInsensitiveSharedImageProtection() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let book = try store.createBook(named: "Work")
        let src = try store.createChapter(named: "Src", in: book.url)
        let dst = try store.createChapter(named: "Dst", in: book.url)
        let pngData = makeTestImageData(typeIdentifier: "public.png")

        let pageA = try store.createPage(named: "PageA", in: src.url)
        let saved = try store.saveInlineImage(data: pngData, preferredName: "photo", fileExtension: "png", forPageAt: pageA.url)
        try Data("![A](assets/photo.png)".utf8).write(to: pageA.url, options: .atomic)
        _ = try store.createPage(named: "PageB", in: src.url, initialContent: "![B](assets/Photo.PNG)")

        let counts = store.sharedAssetCount(whenDeletingPageAt: pageA.url)
        #expect(counts.exclusiveAssets.isEmpty)
        #expect(counts.sharedAssets.count == 1)

        // Moving PageA copies the shared image instead of moving it out from under PageB.
        _ = try store.moveItem(at: pageA.url, toParent: dst.url)
        #expect(FileManager.default.fileExists(atPath: saved.url.path))
        #expect(FileManager.default.fileExists(atPath: dst.url.appendingPathComponent("assets/photo.png").path))

        // Creating PageC referencing the same file with different case and deleting PageC leaves PageB's image intact.
        let pageC = try store.createPage(named: "PageC", in: src.url, initialContent: "![C](assets/PHOTO.png)")
        let removed = try store.deleteItem(at: pageC.url)
        #expect(removed == 0)
        #expect(FileManager.default.fileExists(atPath: saved.url.path))
    }

    @Test("Truncated header-only PNG data is rejected by isValidImageData and saveInlineImage")
    func testTruncatedHeaderOnlyPNGRejected() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        // Valid 8-byte PNG signature + 25-byte IHDR chunk for 2x2 RGBA, zero IDAT/IEND data.
        let truncatedPNG = Data([
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00, 0x02,
            0x08, 0x06, 0x00, 0x00, 0x00, 0x72, 0xB6, 0x0D, 0x24
        ])

        #expect(NotesLibraryStore.isValidImageData(truncatedPNG) == false)

        let book = try store.createBook(named: "B")
        let ch = try store.createChapter(named: "C", in: book.url)
        let page = try store.createPage(named: "P", in: ch.url)
        #expect(throws: NotesLibraryError.self) {
            _ = try store.saveInlineImage(data: truncatedPNG, preferredName: "trunc", fileExtension: "png", forPageAt: page.url)
        }
        #expect(!FileManager.default.fileExists(atPath: ch.url.appendingPathComponent("assets/trunc.png").path))
    }
}
