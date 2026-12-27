import CoreGraphics
import Foundation
import Testing
@testable import NotesCore
@testable import NotesUI

@Suite("DiagramCore")
struct DiagramCoreTests {
    @Test("Document Codable round-trip with pinned and free edges")
    func testDocumentCodableRoundTripWithPinnedAndFreeEdges() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiagTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let n1 = DiagramNode(id: "n1", kind: .roundedRect, x: 40, y: 80, width: 120, height: 60, text: "Client", fillColor: .blue, strokeColor: .blue)
        let n2 = DiagramNode(id: "n2", kind: .diamond, x: 240, y: 80, width: 100, height: 80, text: "OK?", fillColor: .yellow, strokeColor: .yellow, zIndex: 1)
        let e1 = DiagramEdge(id: "e1", style: .orthogonal, start: .nodePort(nodeId: "n1", port: .right), end: .nodePort(nodeId: "n2", port: .left), endArrow: .arrow, label: "req")
        let e2 = DiagramEdge(id: "e2", style: .straight, start: .free(x: 10, y: 20), end: .free(x: 110, y: 20), endArrow: .dot, dashed: true)
        let doc = DiagramDocument(version: 1, id: "arch", title: "Arch", canvas: DiagramCanvasState(), nodes: [n1, n2], edges: [e1, e2])

        let url = dir.appendingPathComponent("arch.diagram.json")
        try doc.save(to: url)
        let loaded = try DiagramDocument.load(from: url)
        #expect(loaded == doc)
    }

    @Test("NotesLibraryStore starter diagram JSON decodes cleanly with DiagramDocument")
    func testStarterDiagramDecodesCleanly() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiagStarterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = NotesLibraryStore(rootURL: dir)
        let book = try store.createStarterBook()
        let pageURL = book.chapters[0].items[0].url
        let md = try String(contentsOf: pageURL, encoding: .utf8)
        let rel = try #require(MarkdownBlockCodec.referencedDiagramRelativePaths(in: md).first)
        let diagURL = book.chapters[0].url.appendingPathComponent(rel)
        let loaded = try DiagramDocument.load(from: diagURL)
        #expect(loaded.nodes.count == 3)
        #expect(loaded.edges.count == 2)
    }

    @Test("Corrupt diagram throws corruptDiagram without overwriting file")
    func testCorruptDiagramReturnsErrorWithoutOverwriting() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiagCorrupt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = dir.appendingPathComponent("bad.diagram.json")
        let corruptBytes = Data("{ not json".utf8)
        try corruptBytes.write(to: url)

        var caughtCorrupt = false
        do {
            _ = try DiagramDocument.load(from: url)
        } catch let err as NotesLibraryError {
            if case .corruptDiagram = err { caughtCorrupt = true }
        }
        #expect(caughtCorrupt)
        #expect(try Data(contentsOf: url) == corruptBytes)
    }

    @Test("Cardinal port positions and nearest port snapping")
    func testPortPositionsAndNearestPortSnapping() {
        let node = DiagramNode(id: "n1", kind: .rect, x: 100, y: 200, width: 120, height: 60)
        #expect(DiagramGeometry.portPoint(for: node, port: .top) == CGPoint(x: 160, y: 200))
        #expect(DiagramGeometry.portPoint(for: node, port: .bottom) == CGPoint(x: 160, y: 260))
        #expect(DiagramGeometry.portPoint(for: node, port: .left) == CGPoint(x: 100, y: 230))
        #expect(DiagramGeometry.portPoint(for: node, port: .right) == CGPoint(x: 220, y: 230))

        let hit = DiagramGeometry.nearestPort(on: [node], to: CGPoint(x: 226, y: 234), snapRadius: 18)
        #expect(hit?.nodeId == "n1")
        #expect(hit?.port == .right)

        let miss = DiagramGeometry.nearestPort(on: [node], to: CGPoint(x: 300, y: 300), snapRadius: 18)
        #expect(miss == nil)
    }

    @Test("Straight, orthogonal, and curved edge paths and hit testing")
    func testStraightOrthogonalAndCurvedPathsAndHitTesting() {
        let n1 = DiagramNode(id: "n1", kind: .rect, x: 0, y: 0, width: 100, height: 60)
        let n2 = DiagramNode(id: "n2", kind: .rect, x: 200, y: 100, width: 100, height: 60)

        for style in DiagramEdgeStyle.allCases {
            let edge = DiagramEdge(id: "e", style: style, start: .nodePort(nodeId: "n1", port: .right), end: .nodePort(nodeId: "n2", port: .left))
            let path = DiagramGeometry.path(for: edge, in: [n1, n2])
            #expect(path != nil)
            let mid = DiagramGeometry.edgeMidpoint(for: edge, in: [n1, n2])
            #expect(mid != nil)
            if let mid {
                let hit = DiagramGeometry.hitTestEdge(at: mid, in: [edge], nodes: [n1, n2], tolerance: 10)
                #expect(hit?.id == "e")
            }
        }
    }

    @Test("Hit test respects descending zIndex")
    func testHitTestNodeRespectsZIndex() {
        let back = DiagramNode(id: "back", kind: .rect, x: 0, y: 0, width: 100, height: 100, zIndex: 0)
        let front = DiagramNode(id: "front", kind: .rect, x: 20, y: 20, width: 100, height: 100, zIndex: 5)
        let hit = DiagramGeometry.hitTestNode(at: CGPoint(x: 50, y: 50), in: [back, front])
        #expect(hit?.id == "front")
    }

    @Test("Undo stack branching and limit")
    func testUndoStackBranchingAndLimit() {
        let d0 = DiagramDocument.empty(id: "d", title: "D")
        var d1 = d0; d1.nodes.append(DiagramNode(id: "n1", kind: .rect, x: 0, y: 0, width: 80, height: 40))
        var d2 = d1; d2.nodes[0].x = 40
        var d3 = d2; d3.nodes[0].x = 80

        let stack = DiagramUndoStack(initial: d0, limit: 2)
        stack.record(d1)
        stack.record(d2)
        #expect(stack.undo(current: d2) == d1)
        #expect(stack.canRedo)
        stack.record(d3)
        #expect(!stack.canRedo)
        #expect(stack.undo(current: d3) == d1)
        #expect(stack.undo(current: d1) == d0)
        #expect(!stack.canUndo)
    }

    @Test("SVG exporter escapes XML and uses palette hex colors")
    func testSVGExporterProducesValidSVGWithPaletteColors() {
        var doc = DiagramDocument.empty(id: "svg-test", title: "A & B <C>")
        doc.nodes = [
            DiagramNode(id: "n1", kind: .roundedRect, x: 20, y: 20, width: 120, height: 50, text: "API & <Auth>", fillColor: .blue, strokeColor: .blue),
            DiagramNode(id: "n2", kind: .ellipse, x: 200, y: 20, width: 90, height: 50, text: "DB", fillColor: .green, strokeColor: .green)
        ]
        doc.edges = [
            DiagramEdge(id: "e1", style: .curved, start: .nodePort(nodeId: "n1", port: .right), end: .nodePort(nodeId: "n2", port: .left), endArrow: .arrow, label: "SQL")
        ]

        let palette = NotesThemePalette.everforestDark
        let svg = DiagramSVGExporter.exportSVG(document: doc, palette: palette)
        #expect(svg.hasPrefix("<svg "))
        #expect(svg.contains("</svg>"))
        #expect(svg.contains("API &amp; &lt;Auth&gt;"))
        #expect(svg.contains(palette.blue))
        #expect(svg.contains(palette.green))
        #expect(svg.contains("<ellipse"))
        #expect(svg.contains("<path"))
    }
}
