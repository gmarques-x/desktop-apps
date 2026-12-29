import CoreGraphics
import Foundation
import Testing
@testable import NotesCore
@testable import NotesUI

@Suite("ReviewFixRegressions")
struct ReviewFixRegressionTests {
    @Test("Path traversal diagram links fall back to rawMarkdown and are rejected by store validation")
    func testPathTraversalDiagramLinksRejected() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesTraversal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let traversalMD = """
        ![Escape](../secret.diagram.json)

        ![Abs](/tmp/outside.diagram.json)

        ![Nested](assets/sub/bad.diagram.json)

        ![Valid](assets/good.diagram.json)
        """

        let doc = MarkdownBlockCodec.parse(traversalMD, pageTitle: "Safe")
        let diagrams = doc.blocks.compactMap { b -> String? in
            if case let .diagram(_, rel) = b.kind { return rel }
            return nil
        }
        #expect(diagrams == ["assets/good.diagram.json"])

        let refs = MarkdownBlockCodec.referencedDiagramRelativePaths(in: traversalMD)
        #expect(refs == ["assets/good.diagram.json"])

        let store = NotesLibraryStore(rootURL: dir)
        let book = try store.createBook(named: "B")
        let ch = try store.createChapter(named: "C", in: book.url)
        let outside = dir.appendingPathComponent("outside.diagram.json")
        try Data("{}".utf8).write(to: outside)
        let page = try store.createPage(named: "P", in: ch.url, initialContent: "![X](../../outside.diagram.json)")

        // Deleting page must never touch outside file.
        let removed = try store.deleteItem(at: page.url)
        #expect(removed == 0)
        #expect(FileManager.default.fileExists(atPath: outside.path))
    }

    @Test("Diagram links inside fenced code blocks are ignored by extractor and rewriter")
    func testDiagramLinksInsideFencesIgnored() {
        let md = """
        ```markdown
        ![Sample](assets/example.diagram.json)
        ```

        ![Real](assets/example.diagram.json)
        """
        let refs = MarkdownBlockCodec.referencedDiagramRelativePaths(in: md)
        #expect(refs == ["assets/example.diagram.json"])

        let rewritten = MarkdownBlockCodec.rewritingDiagramLink(
            in: md,
            from: "assets/example.diagram.json",
            to: "assets/example-copy.diagram.json"
        )
        #expect(rewritten.contains("```markdown\n![Sample](assets/example.diagram.json)\n```"))
        #expect(rewritten.contains("\n\n![Real](assets/example-copy.diagram.json)"))
    }

    @Test("minimalDiagramJSON properly escapes backslashes, quotes, and newlines in titles")
    func testCreateDiagramEscapesSpecialCharacters() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesEscape-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = NotesLibraryStore(rootURL: dir)
        let book = try store.createBook(named: "B")
        let ch = try store.createChapter(named: "C", in: book.url)
        let page = try store.createPage(named: "P", in: ch.url)
        let diag = try store.createInlineDiagram(title: #"A \ "quoted" \n title"#, forPageAt: page.url)
        let loaded = try DiagramDocument.load(from: diag.url)
        #expect(loaded.title == #"A \ "quoted" \n title"#)
    }

    @Test("External conflict blocks autosave and flush overwrites until user resolves")
    @MainActor
    func testConflictBlocksOverwriteOnSaveAndFlush() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesConflict-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let lib = NotesLibraryStore(rootURL: dir.appendingPathComponent("Notes"))
        let state = NotesStateStore(stateURL: dir.appendingPathComponent("state.json"))
        let ws = NotesWorkspaceStore(library: lib, stateStore: state, enableWatcher: false)

        let book = try lib.createBook(named: "P")
        let ch = try lib.createChapter(named: "C", in: book.url)
        let page = try lib.createPage(named: "Doc", in: ch.url, initialContent: "Original")
        ws.reloadLibrary()
        ws.selectEntry(page)

        // Make local dirty edit, then simulate external edit.
        ws.updateActiveDocument(MarkdownDocument(title: "Doc", blocks: [MarkdownBlock(kind: .paragraph([InlineSpan(text: "Local")]))]))
        try Data("External truth".utf8).write(to: page.url, options: .atomic)
        ws.handleExternalFilesystemChange()
        #expect(ws.externalConflictDetected)

        // saveActivePageImmediately & flushPendingSaves must NOT overwrite external truth.
        ws.saveActivePageImmediately()
        ws.flushPendingSaves()
        #expect(try String(contentsOf: page.url, encoding: .utf8) == "External truth")
        #expect(ws.externalConflictDetected)

        // Explicit Keep Mine writes local edit and clears flag.
        ws.dismissConflictKeepMine()
        #expect(!ws.externalConflictDetected)
        #expect(try String(contentsOf: page.url, encoding: .utf8) == "Local")
    }

    @Test("Collapse All persists across reloadLibrary without re-expanding")
    @MainActor
    func testCollapseAllStaysCollapsedOnReload() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesCollapse-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let lib = NotesLibraryStore(rootURL: dir.appendingPathComponent("Notes"))
        let state = NotesStateStore(stateURL: dir.appendingPathComponent("state.json"))
        let ws = NotesWorkspaceStore(library: lib, stateStore: state, enableWatcher: false)
        ws.createBook(named: "Projects")
        #expect(!ws.expandedBookURLs.isEmpty)

        ws.collapseAll()
        #expect(ws.expandedBookURLs.isEmpty)
        ws.reloadLibrary()
        #expect(ws.expandedBookURLs.isEmpty)
    }

    @Test("Renaming a book remaps maximized diagram URL and returnToPageURL")
    @MainActor
    func testRenameBookRemapsMaximizedDiagramURL() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesRenameDiag-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let lib = NotesLibraryStore(rootURL: dir.appendingPathComponent("Notes"))
        let state = NotesStateStore(stateURL: dir.appendingPathComponent("state.json"))
        let ws = NotesWorkspaceStore(library: lib, stateStore: state, enableWatcher: false)
        let book = try lib.createBook(named: "OldBook")
        let ch = try lib.createChapter(named: "Ch", in: book.url)
        let page = try lib.createPage(named: "Page", in: ch.url, initialContent: "Hi")
        let inline = try lib.createInlineDiagram(title: "Flow", forPageAt: page.url)

        ws.reloadLibrary()
        ws.selectEntry(page)
        ws.openMaximizedDiagram(url: inline.url, title: "Flow", returnToPageURL: page.url)
        ws.renameEntry(url: book.url, kind: .book, to: "NewBook")

        if case let .maximizedDiagram(url, _, retURL) = ws.activeMode {
            #expect(url.path.contains("/NewBook/"))
            #expect(retURL?.path.contains("/NewBook/") == true)
        } else {
            Issue.record("Expected maximizedDiagram mode after book rename")
        }
    }

    @Test("SVG exporter emits openArrow, auto-start-reverse, and edge-specific stroke colors")
    func testSVGExporterMarkersAndColors() {
        let n1 = DiagramNode(id: "n1", kind: .rect, x: 0, y: 0, width: 80, height: 40)
        let n2 = DiagramNode(id: "n2", kind: .rect, x: 200, y: 0, width: 80, height: 40)
        let edge = DiagramEdge(
            id: "e1",
            style: .straight,
            start: .nodePort(nodeId: "n1", port: .right),
            end: .nodePort(nodeId: "n2", port: .left),
            startArrow: .openArrow,
            endArrow: .arrow,
            strokeColor: .orange
        )
        let doc = DiagramDocument(id: "m", title: "M", nodes: [n1, n2], edges: [edge])
        let palette = NotesThemePalette.everforestDark
        let svg = DiagramSVGExporter.exportSVG(document: doc, palette: palette)
        #expect(svg.contains("auto-start-reverse"))
        #expect(svg.contains("openArrow"))
        #expect(svg.contains(palette.orange))
        #expect(!svg.contains(#"marker-start="url(#arrow)""#))
    }

    @Test("Workspace flushPendingSaves invokes registered diagram flush handlers")
    @MainActor
    func testFlushPendingSavesInvokesDiagramHandlers() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesFlush-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let lib = NotesLibraryStore(rootURL: dir.appendingPathComponent("Notes"))
        let state = NotesStateStore(stateURL: dir.appendingPathComponent("state.json"))
        let ws = NotesWorkspaceStore(library: lib, stateStore: state, enableWatcher: false)

        var flushed = false
        let token = ws.registerFlushHandler { flushed = true }
        ws.flushPendingSaves()
        #expect(flushed)
        flushed = false
        ws.unregisterFlushHandler(token)
        ws.flushPendingSaves()
        #expect(!flushed)
    }

    @Test("In-page find matches blocks accurately")
    @MainActor
    func testInPageFindMatchesBlocks() {
        let doc = MarkdownDocument(title: "Find", blocks: [
            MarkdownBlock(kind: .paragraph([InlineSpan(text: "Alpha beta")])),
            MarkdownBlock(kind: .heading(level: 2, [InlineSpan(text: "Gamma")])),
            MarkdownBlock(kind: .paragraph([InlineSpan(text: "ALPHA again")]))
        ])
        let matches = PageEditorViewModel.matchingBlockIDs(in: doc, query: "alpha")
        #expect(matches.count == 2)
        #expect(matches == [doc.blocks[0].id, doc.blocks[2].id])
        #expect(PageEditorViewModel.matchingBlockIDs(in: doc, query: "   ").isEmpty)
    }

    @Test("Path traversal and unsupported image extensions stay rawMarkdown")
    func testPathTraversalImageLinksRejected() {
        let md = """
        ![Escape](../secret.png)

        ![Abs](/tmp/outside.png)

        ![Nested](assets/sub/bad.png)

        ![Hidden](assets/.hidden.png)

        ![BadExt](assets/script.svg)

        ![Valid](assets/good.heic)
        """
        let doc = MarkdownBlockCodec.parse(md, pageTitle: "SafeImg")
        let images = doc.blocks.compactMap { b -> String? in
            if case let .image(_, rel) = b.kind { return rel }
            return nil
        }
        #expect(images == ["assets/good.heic"])
        #expect(MarkdownBlockCodec.referencedInlineAssetRelativePaths(in: md) == ["assets/good.heic"])
    }

    @Test("Symlinks inside assets/ pointing outside chapter are rejected by URL validation and never deleted")
    func testSymlinkInsideAssetsRejected() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesSymlink-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = NotesLibraryStore(rootURL: dir.appendingPathComponent("Notes"))
        let book = try store.createBook(named: "B")
        let ch = try store.createChapter(named: "C", in: book.url)
        let assets = ch.url.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)

        let outside = dir.appendingPathComponent("secret.png")
        try makeTestImageData(typeIdentifier: "public.png").write(to: outside)
        let linkURL = assets.appendingPathComponent("escape.png")
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: outside)

        #expect(NotesLibraryStore.validatedInlineImageURL(relativePath: "assets/escape.png", inChapter: ch.url) == nil)
        #expect(NotesLibraryStore.validatedInlineAssetURL(relativePath: "assets/escape.png", inChapter: ch.url) == nil)

        let page = try store.createPage(named: "P", in: ch.url, initialContent: "![Esc](assets/escape.png)")
        let removed = try store.deleteItem(at: page.url)
        #expect(removed == 0)
        #expect(FileManager.default.fileExists(atPath: outside.path))
    }
}
