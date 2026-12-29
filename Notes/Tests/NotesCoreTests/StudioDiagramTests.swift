import CoreGraphics
import Foundation
import Testing
@testable import NotesCore
@testable import NotesUI

@Suite("StudioDiagram")
struct StudioDiagramTests {
    private func makeTempLibrary() throws -> (NotesLibraryStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StudioDiagramTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (NotesLibraryStore(rootURL: dir), dir)
    }

    @Test("Legacy v1 diagram JSON decodes cleanly and normal nodes omit linkedNotePath")
    func testLegacyDiagramDecodingAndFormatPreservation() throws {
        let legacyJSON = """
        {
          "canvas": {
            "gridSize": 16,
            "panX": 12,
            "panY": -8,
            "snapToGrid": true,
            "zoom": 1.25
          },
          "edges": [
            {
              "dashed": false,
              "end": { "nodePort": { "nodeId": "n2", "port": "left" } },
              "endArrow": "arrow",
              "id": "e1",
              "label": "flow",
              "start": { "nodePort": { "nodeId": "n1", "port": "right" } },
              "startArrow": "none",
              "strokeColor": "neutral",
              "strokeWidth": 1.5,
              "style": "curved"
            }
          ],
          "id": "legacy-doc",
          "nodes": [
            {
              "fillColor": "blue",
              "fontSize": 13,
              "height": 60,
              "id": "n1",
              "kind": "roundedRect",
              "strokeColor": "blue",
              "strokeWidth": 1.5,
              "text": "Start",
              "width": 140,
              "x": 40,
              "y": 80,
              "zIndex": 0
            },
            {
              "fillColor": "green",
              "fontSize": 13,
              "height": 60,
              "id": "n2",
              "kind": "ellipse",
              "strokeColor": "green",
              "strokeWidth": 1.5,
              "text": "Finish",
              "width": 120,
              "x": 240,
              "y": 80,
              "zIndex": 1
            }
          ],
          "title": "Legacy Flow",
          "version": 1
        }
        """

        let decoded = try JSONDecoder().decode(DiagramDocument.self, from: Data(legacyJSON.utf8))
        #expect(decoded.version == 1)
        #expect(decoded.id == "legacy-doc")
        #expect(decoded.nodes.count == 2)
        #expect(decoded.nodes[0].linkedNotePath == nil)
        #expect(decoded.nodes[0].isLinkedNote == false)
        #expect(decoded.edges.count == 1)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let reencoded = String(decoding: try encoder.encode(decoded), as: UTF8.self)
        #expect(!reencoded.contains("linkedNotePath"))
    }

    @Test("Safe relative note links accept library pages and reject traversal, absolute paths, assets, and symlinks")
    func testSafeRelativeNoteLinksAndSymlinkContainment() throws {
        let (library, root) = try makeTempLibrary()
        defer { try? FileManager.default.removeItem(at: root) }

        let book = try library.createBook(named: "Work")
        let chapter = try library.createChapter(named: "Architecture", in: book.url)
        let page = try library.createPage(named: "Overview", in: chapter.url, initialContent: "Private details here.")

        let rel = try #require(DiagramNoteLink.makeRelativePath(for: page.url, libraryRoot: root))
        #expect(rel == "Work/Architecture/Overview.md")
        #expect(DiagramNoteLink.isSafeRelativePath(rel))

        let resolved = DiagramNoteLink.resolveURL(relativePath: rel, in: root, requireExists: true)
        #expect(resolved?.standardizedFileURL == page.url.standardizedFileURL)

        // Reject unsafe lexical paths
        let unsafePaths = [
            "/etc/passwd",
            "~/Notes/Work/Architecture/Overview.md",
            "../Outside/Chapter/Note.md",
            "Work/../Outside/Note.md",
            "Work/Architecture/../../secret.md",
            "Work/assets/Overview.md",
            "Work/.hidden/Overview.md",
            "Work/Architecture/.secret.md",
            "Work/Architecture/Diagram.diagram.json",
            "Work/Architecture/Overview.txt",
            "Work\\Architecture\\Overview.md",
            "file:///tmp/Note.md",
            "Overview.md",
            ""
        ]
        for bad in unsafePaths {
            #expect(!DiagramNoteLink.isSafeRelativePath(bad), "Expected \(bad) to be rejected")
            #expect(DiagramNoteLink.resolveURL(relativePath: bad, in: root, requireExists: false) == nil)
        }

        // Reject file outside library root
        let outsideDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StudioDiagramOutside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outsideDir) }

        let outsideFile = outsideDir.appendingPathComponent("Secret.md")
        try Data("Top secret".utf8).write(to: outsideFile)
        #expect(DiagramNoteLink.makeRelativePath(for: outsideFile, libraryRoot: root) == nil)

        // Reject symlink inside chapter pointing outside library root
        let symlinkURL = chapter.url.appendingPathComponent("Escape.md")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: outsideFile)
        #expect(DiagramNoteLink.resolveURL(relativePath: "Work/Architecture/Escape.md", in: root, requireExists: true) == nil)
        #expect(DiagramNoteLink.makeRelativePath(for: symlinkURL, libraryRoot: root) == nil)
    }

    @Test("Linked note card stores only safe relative path and loads live preview without copying private text")
    @MainActor
    func testLinkedNotePrivacyAndLivePreviewRefresh() throws {
        let (library, root) = try makeTempLibrary()
        defer { try? FileManager.default.removeItem(at: root) }

        let book = try library.createBook(named: "Research")
        let chapter = try library.createChapter(named: "Audio", in: book.url)
        let secretBody = "CONFIDENTIAL_TOKEN_99421\n\n- [x] Calibrate gain\n- [ ] Check headroom"
        let page = try library.createPage(named: "Session Plan", in: chapter.url, initialContent: secretBody)
        let diagEntry = try library.createStandaloneDiagram(named: "Board", in: chapter.url)

        let controller = DiagramEditorController(
            fileURL: diagEntry.url,
            fallbackTitle: diagEntry.title,
            libraryRootURL: root
        )

        let inserted = try #require(controller.addLinkedNoteNode(targetURL: page.url, at: CGPoint(x: 200, y: 160)))
        #expect(inserted.kind == .linkedNote)
        #expect(inserted.linkedNotePath == "Research/Audio/Session Plan.md")
        #expect(inserted.text.isEmpty)

        // Persist immediately and verify serialized path via decoding while raw JSON contains NO private note content
        controller.saveImmediately()
        let rawData = try Data(contentsOf: diagEntry.url)
        let rawJSON = String(decoding: rawData, as: UTF8.self)
        let persisted = try JSONDecoder().decode(DiagramDocument.self, from: rawData)
        let persistedNode = try #require(persisted.nodes.first(where: { $0.id == inserted.id }))
        #expect(persistedNode.kind == .linkedNote)
        #expect(persistedNode.linkedNotePath == "Research/Audio/Session Plan.md")
        #expect(persistedNode.text.isEmpty)
        #expect(!rawJSON.contains("CONFIDENTIAL_TOKEN_99421"))
        #expect(!rawJSON.contains("Calibrate gain"))
        #expect(!rawJSON.contains(root.path))
        #expect(!rawJSON.contains(root.lastPathComponent))

        // Live preview reflects disk content
        let preview1 = try #require(controller.preview(for: inserted))
        #expect(preview1.status == .resolved)
        #expect(preview1.title == "Session Plan")
        #expect(preview1.bookName == "Research")
        #expect(preview1.chapterName == "Audio")
        #expect(preview1.checklistCompleted == 1)
        #expect(preview1.checklistTotal == 2)
        #expect(preview1.excerptLines.contains { $0.contains("CONFIDENTIAL_TOKEN_99421") })

        // Updating note on disk refreshes live preview without changing diagram JSON
        let updatedBody = "Updated summary line\n\n- [x] Calibrate gain\n- [x] Check headroom"
        try Data(updatedBody.utf8).write(to: page.url, options: .atomic)
        controller.refreshLinkedNotePreviews()
        let preview2 = try #require(controller.preview(for: inserted))
        #expect(preview2.checklistCompleted == 2)
        #expect(preview2.checklistTotal == 2)
        #expect(preview2.excerptLines.first == "Updated summary line")

        // Deleting target note gracefully reports .missing
        try FileManager.default.removeItem(at: page.url)
        controller.refreshLinkedNotePreviews()
        let missingPreview = try #require(controller.preview(for: inserted))
        #expect(missingPreview.status == .missing)
    }

    @Test("Linked note cards connect with existing connectors and undo cleanly")
    @MainActor
    func testLinkedNoteConnectorsGeometryAndUndo() throws {
        let (library, root) = try makeTempLibrary()
        defer { try? FileManager.default.removeItem(at: root) }

        let book = try library.createBook(named: "Projects")
        let chapter = try library.createChapter(named: "Specs", in: book.url)
        let pageA = try library.createPage(named: "Spec A", in: chapter.url, initialContent: "Alpha")
        let pageB = try library.createPage(named: "Spec B", in: chapter.url, initialContent: "Beta")
        let diag = try library.createStandaloneDiagram(named: "Map", in: chapter.url)

        let controller = DiagramEditorController(fileURL: diag.url, fallbackTitle: "Map", libraryRootURL: root)
        let cardA = try #require(controller.addLinkedNoteNode(targetURL: pageA.url, at: CGPoint(x: 160, y: 160)))
        let cardB = try #require(controller.addLinkedNoteNode(targetURL: pageB.url, at: CGPoint(x: 520, y: 160)))

        // Cardinal ports work on linked note cards
        let rightPortA = DiagramGeometry.portPoint(for: cardA, port: .right)
        let snapped = DiagramGeometry.nearestPort(on: controller.document.nodes, to: rightPortA, snapRadius: 12)
        #expect(snapped?.nodeId == cardA.id)
        #expect(snapped?.port == .right)

        // Connect cardA -> cardB using existing connector model
        let edge = controller.addEdge(
            from: .nodePort(nodeId: cardA.id, port: .right),
            to: .nodePort(nodeId: cardB.id, port: .left),
            style: .curved,
            endArrow: .arrow
        )
        #expect(DiagramGeometry.path(for: edge, in: controller.document.nodes) != nil)

        // Deleting cardA removes attached connector; undo restores both cardA and edge
        controller.selectedNodeIDs = [cardA.id]
        controller.selectedEdgeID = nil
        controller.deleteSelection()
        #expect(controller.document.nodes.count == 1)
        #expect(controller.document.edges.isEmpty)

        controller.undo()
        #expect(controller.document.nodes.count == 2)
        #expect(controller.document.edges.count == 1)
    }

    @Test("Reusable templates instantiate unique IDs and support replace, append, and undo")
    @MainActor
    func testReusableTemplatesInstantiationAndControllerUndo() throws {
        let (library, root) = try makeTempLibrary()
        defer { try? FileManager.default.removeItem(at: root) }

        let book = try library.createBook(named: "Design")
        let chapter = try library.createChapter(named: "Flows", in: book.url)
        let diag = try library.createStandaloneDiagram(named: "Canvas", in: chapter.url)

        // Validate every built-in template
        #expect(DiagramTemplateCatalog.all.count >= 5)
        for template in DiagramTemplateCatalog.all {
            let first = template.instantiate(at: CGPoint(x: 40, y: 40))
            let second = template.instantiate(at: CGPoint(x: 40, y: 40))
            #expect(!first.nodes.isEmpty)
            #expect(first.nodes.count == template.nodeSpecs.count)
            #expect(first.edges.count == template.edgeSpecs.count)
            #expect(Set(first.nodes.map(\.id)).isDisjoint(with: Set(second.nodes.map(\.id))))

            // All template edges resolve cleanly against template nodes
            for edge in first.edges {
                #expect(DiagramGeometry.resolvedEndpoints(for: edge, in: first.nodes) != nil)
            }
        }

        let controller = DiagramEditorController(fileURL: diag.url, fallbackTitle: "Canvas", libraryRootURL: root)
        controller.applyTemplate(DiagramTemplateCatalog.processFlow, mode: .replace, viewportSize: CGSize(width: 640, height: 340))
        let countAfterReplace = controller.document.nodes.count
        #expect(countAfterReplace == DiagramTemplateCatalog.processFlow.nodeSpecs.count)

        controller.applyTemplate(DiagramTemplateCatalog.decisionFlow, mode: .append)
        #expect(controller.document.nodes.count == countAfterReplace + DiagramTemplateCatalog.decisionFlow.nodeSpecs.count)
        #expect(controller.selectedNodeIDs.count == DiagramTemplateCatalog.decisionFlow.nodeSpecs.count)

        // Single undo removes appended template cleanly
        controller.undo()
        #expect(controller.document.nodes.count == countAfterReplace)
        controller.undo()
        #expect(controller.document.nodes.isEmpty)
        controller.redo()
        #expect(controller.document.nodes.count == countAfterReplace)
    }

    @Test("Visual canvas return stack restores exact viewport state and selection")
    @MainActor
    func testVisualCanvasReturnStackRestoresViewportAndSelection() throws {
        let (library, root) = try makeTempLibrary()
        defer { try? FileManager.default.removeItem(at: root) }

        let book = try library.createBook(named: "Notes")
        let chapter = try library.createChapter(named: "Ideas", in: book.url)
        let page = try library.createPage(named: "Draft", in: chapter.url, initialContent: "Hello")
        let diag = try library.createStandaloneDiagram(named: "Overview", in: chapter.url)

        let controller = DiagramEditorController(fileURL: diag.url, fallbackTitle: "Overview", libraryRootURL: root)
        let card = try #require(controller.addLinkedNoteNode(targetURL: page.url, at: CGPoint(x: 300, y: 220)))
        controller.document.canvas.panX = -140
        controller.document.canvas.panY = 85
        controller.document.canvas.zoom = 1.45
        controller.selectedNodeIDs = [card.id]

        controller.pushReturnFrame(forOpenedRelativePath: "Notes/Ideas/Draft.md")
        #expect(!controller.returnStack.isEmpty)

        // Simulate viewport drift before return
        controller.document.canvas.panX = 0
        controller.document.canvas.panY = 0
        controller.document.canvas.zoom = 1.0
        controller.clearSelection()

        let popped = try #require(controller.popReturnFrame())
        #expect(popped.openedRelativePath == "Notes/Ideas/Draft.md")
        #expect(controller.returnStack.isEmpty)
        #expect(controller.document.canvas.panX == -140)
        #expect(controller.document.canvas.panY == 85)
        #expect(controller.document.canvas.zoom == 1.45)
        #expect(controller.selectedNodeIDs == [card.id])
    }

    @Test("SVG export renders linked note title safely without leaking private body text")
    func testSVGExportLinkedNoteTitleOnly() {
        let linked = DiagramNode(
            id: "ln1",
            kind: .linkedNote,
            x: 40,
            y: 40,
            width: 224,
            height: 124,
            text: "",
            fillColor: .surface,
            strokeColor: .blue,
            linkedNotePath: "Projects/Specs/API & Auth.md"
        )
        let box = DiagramNode(
            id: "b1",
            kind: .roundedRect,
            x: 320,
            y: 60,
            width: 140,
            height: 60,
            text: "Gateway",
            fillColor: .green,
            strokeColor: .green
        )
        let edge = DiagramEdge(
            id: "e1",
            style: .curved,
            start: .nodePort(nodeId: "ln1", port: .right),
            end: .nodePort(nodeId: "b1", port: .left)
        )
        let doc = DiagramDocument(version: 1, id: "canvas", title: "Canvas", nodes: [linked, box], edges: [edge])
        let svg = DiagramSVGExporter.exportSVG(document: doc, palette: .everforestDark)

        #expect(svg.hasPrefix("<svg "))
        #expect(svg.contains("API &amp; Auth"))
        #expect(svg.contains("Projects / Specs"))
        #expect(svg.contains("Gateway"))
        #expect(svg.contains("</svg>"))
    }
}
