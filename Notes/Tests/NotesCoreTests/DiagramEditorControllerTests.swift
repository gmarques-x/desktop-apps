import CoreGraphics
import Foundation
import Testing
@testable import NotesCore
@testable import NotesUI

@MainActor
@Suite("DiagramEditorController")
struct DiagramEditorControllerTests {
    private func makeController() throws -> (DiagramEditorController, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiagCtrlTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("flow.diagram.json")
        let empty = DiagramDocument.empty(id: "flow", title: "Flow")
        try empty.save(to: url)
        return (DiagramEditorController(fileURL: url, fallbackTitle: "Flow"), dir)
    }

    @Test("Adding nodes and edges records undo steps and preserves bindings on move")
    func testAddMoveAndUndo() throws {
        let (ctrl, dir) = try makeController()
        defer { try? FileManager.default.removeItem(at: dir) }

        let n1 = ctrl.addNode(kind: .roundedRect, at: CGPoint(x: 60, y: 80), text: "A")
        let n2 = ctrl.addNode(kind: .roundedRect, at: CGPoint(x: 280, y: 80), text: "B")
        let edge = ctrl.addEdge(
            from: .nodePort(nodeId: n1.id, port: .right),
            to: .nodePort(nodeId: n2.id, port: .left),
            style: .curved
        )
        #expect(ctrl.document.nodes.count == 2)
        #expect(ctrl.document.edges.count == 1)
        #expect(ctrl.undoStack.canUndo)

        ctrl.selectedNodeIDs = [n1.id]
        ctrl.moveSelectedNodes(by: CGSize(width: 32, height: 16))
        let moved = try #require(ctrl.document.nodes.first(where: { $0.id == n1.id }))
        #expect(moved.x != n1.x)
        // Edge remains bound to n1's right port.
        let keptEdge = try #require(ctrl.document.edges.first(where: { $0.id == edge.id }))
        #expect(keptEdge.start == .nodePort(nodeId: n1.id, port: .right))

        ctrl.undo()
        let undoneNode = try #require(ctrl.document.nodes.first(where: { $0.id == n1.id }))
        #expect(undoneNode.x == n1.x)
    }

    @Test("Duplicate offsets and assigns fresh IDs; delete removes attached edges")
    func testDuplicateAndDeleteSelection() throws {
        let (ctrl, dir) = try makeController()
        defer { try? FileManager.default.removeItem(at: dir) }

        let n1 = ctrl.addNode(kind: .rect, at: CGPoint(x: 100, y: 100), text: "One")
        let n2 = ctrl.addNode(kind: .ellipse, at: CGPoint(x: 300, y: 100), text: "Two")
        _ = ctrl.addEdge(from: .nodePort(nodeId: n1.id, port: .right), to: .nodePort(nodeId: n2.id, port: .left))

        ctrl.selectedNodeIDs = [n1.id]
        ctrl.duplicateSelection()
        #expect(ctrl.document.nodes.count == 3)
        let dupID = try #require(ctrl.selectedNodeIDs.first)
        #expect(dupID != n1.id)
        let dup = try #require(ctrl.document.nodes.first(where: { $0.id == dupID }))
        #expect(dup.x > n1.x)

        // Delete original n1 -> attached edge must also be removed.
        ctrl.selectedNodeIDs = [n1.id]
        ctrl.deleteSelection()
        #expect(ctrl.document.nodes.count == 2)
        #expect(ctrl.document.edges.isEmpty)
    }

    @Test("fitToContent computes sensible zoom and pan for empty and populated diagrams")
    func testFitToContent() throws {
        let (ctrl, dir) = try makeController()
        defer { try? FileManager.default.removeItem(at: dir) }

        ctrl.fitToContent(viewportSize: CGSize(width: 800, height: 500))
        #expect(ctrl.document.canvas.zoom == 1.0)

        _ = ctrl.addNode(kind: .rect, at: CGPoint(x: 0, y: 0), text: "Start")
        _ = ctrl.addNode(kind: .rect, at: CGPoint(x: 1400, y: 800), text: "End")
        ctrl.fitToContent(viewportSize: CGSize(width: 700, height: 400))
        #expect(ctrl.document.canvas.zoom >= 0.25 && ctrl.document.canvas.zoom <= 1.2)
    }

    @Test("Corrupt diagram surfaces loadError without overwriting disk file")
    func testCorruptDiagramSetsLoadError() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiagCtrlCorrupt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = dir.appendingPathComponent("broken.diagram.json")
        let raw = Data("not-json".utf8)
        try raw.write(to: url)

        let ctrl = DiagramEditorController(fileURL: url, fallbackTitle: "Broken")
        #expect(ctrl.loadError != nil)
        #expect(try Data(contentsOf: url) == raw)
    }
}
