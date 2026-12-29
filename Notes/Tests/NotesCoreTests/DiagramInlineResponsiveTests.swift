import CoreGraphics
import Foundation
import NotesCore
import Testing
@testable import NotesUI

@MainActor
@Suite
struct DiagramInlineResponsiveTests {
    private func makeSimpleThreeNodeHorizontalDiagram() -> DiagramDocument {
        var doc = DiagramDocument.empty(id: "simple-flow", title: "Simple Flow")
        let n1 = DiagramNode(kind: .roundedRect, x: 60, y: 100, width: 140, height: 60, text: "Start")
        let n2 = DiagramNode(kind: .roundedRect, x: 260, y: 100, width: 140, height: 60, text: "Process")
        let n3 = DiagramNode(kind: .roundedRect, x: 460, y: 100, width: 140, height: 60, text: "Done")
        doc.nodes = [n1, n2, n3]
        doc.edges = [
            DiagramEdge(
                style: .straight,
                start: .nodePort(nodeId: n1.id, port: .right),
                end: .nodePort(nodeId: n2.id, port: .left),
                endArrow: .arrow,
                label: "publish"
            ),
            DiagramEdge(
                style: .straight,
                start: .nodePort(nodeId: n2.id, port: .right),
                end: .nodePort(nodeId: n3.id, port: .left),
                endArrow: .arrow,
                label: "finish"
            )
        ]
        return doc
    }

    private func makeComplexMultiRowDiagram() -> DiagramDocument {
        var doc = DiagramDocument.empty(id: "complex-flow", title: "Complex Flow")
        doc.nodes = [
            DiagramNode(kind: .roundedRect, x: 40, y: 40, width: 140, height: 60, text: "Row 1"),
            DiagramNode(kind: .roundedRect, x: 240, y: 160, width: 140, height: 60, text: "Row 2"),
            DiagramNode(kind: .roundedRect, x: 40, y: 280, width: 140, height: 60, text: "Row 3")
        ]
        return doc
    }

    @Test
    func responsiveCardHeightForSimpleComplexEditingAndManualOverride() {
        let simple = makeSimpleThreeNodeHorizontalDiagram()
        let readingSimple = DiagramEditorController.responsiveCardHeight(
            for: simple,
            availableWidth: 680,
            isEditing: false
        )
        #expect(readingSimple >= 152)
        #expect(readingSimple <= 180)

        let complex = makeComplexMultiRowDiagram()
        let readingComplex = DiagramEditorController.responsiveCardHeight(
            for: complex,
            availableWidth: 680,
            isEditing: false
        )
        #expect(readingComplex > readingSimple)

        let editingSimple = DiagramEditorController.responsiveCardHeight(
            for: simple,
            availableWidth: 680,
            isEditing: true
        )
        #expect(editingSimple >= 340)

        let manualReading = DiagramEditorController.responsiveCardHeight(
            for: simple,
            availableWidth: 680,
            isEditing: false,
            manualOverride: 275
        )
        let manualEditing = DiagramEditorController.responsiveCardHeight(
            for: simple,
            availableWidth: 680,
            isEditing: true,
            manualOverride: 275
        )
        #expect(manualReading == 275)
        #expect(manualEditing == 275)
    }

    @Test
    func nonMutatingPreviewFitCentersNodesOnNarrowWindowWithoutWritingDisk() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("notes-diagram-responsive-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("flow.diagram.json")
        var doc = makeSimpleThreeNodeHorizontalDiagram()
        doc.canvas.panX = 12
        doc.canvas.panY = -8
        doc.canvas.zoom = 1.0
        try doc.save(to: fileURL)

        let originalData = try Data(contentsOf: fileURL)
        let controller = DiagramEditorController(fileURL: fileURL, fallbackTitle: "Simple Flow")
        let narrowViewport = CGSize(width: 400, height: 160)

        controller.fitToContent(viewportSize: narrowViewport, persist: false)

        // Persistent canvas state must remain untouched.
        #expect(controller.document.canvas.panX == 12)
        #expect(controller.document.canvas.panY == -8)
        #expect(controller.document.canvas.zoom == 1.0)

        // Preview viewport must fit all nodes inside the narrow viewport with padding.
        let preview = try #require(controller.previewViewport)
        for node in controller.document.nodes {
            let minX = node.x * preview.zoom + preview.panX
            let maxX = (node.x + node.width) * preview.zoom + preview.panX
            let minY = node.y * preview.zoom + preview.panY
            let maxY = (node.y + node.height) * preview.zoom + preview.panY
            #expect(minX >= 16)
            #expect(maxX <= Double(narrowViewport.width) - 16)
            #expect(minY >= 8)
            #expect(maxY <= Double(narrowViewport.height) - 8)
        }

        // Flushing with no actual user edits must not rewrite the file.
        controller.flushPendingEdits()
        let afterFlushData = try Data(contentsOf: fileURL)
        #expect(afterFlushData == originalData)
    }

    @Test
    func edgeLabelPlacementAvoidsArrowheadsOnShortConnections() {
        // Short horizontal edge with wide label -> moves above arrow
        let shortHCenter = DiagramEditorController.edgeLabelCenter(
            start: CGPoint(x: 200, y: 130),
            end: CGPoint(x: 260, y: 130),
            midpoint: CGPoint(x: 230, y: 130),
            labelSize: CGSize(width: 72, height: 20),
            hasStartArrow: false,
            hasEndArrow: true
        )
        #expect(abs(shortHCenter.x - 230) <= 0.5)
        #expect(shortHCenter.y < 130 - 14)

        // Short vertical edge -> moves beside (to the right of) arrow
        let shortVCenter = DiagramEditorController.edgeLabelCenter(
            start: CGPoint(x: 200, y: 100),
            end: CGPoint(x: 200, y: 148),
            midpoint: CGPoint(x: 200, y: 124),
            labelSize: CGSize(width: 48, height: 20),
            hasStartArrow: false,
            hasEndArrow: true
        )
        #expect(shortVCenter.x > 200 + 24)
        #expect(abs(shortVCenter.y - 124) <= 0.5)

        // Long horizontal edge with plenty of room -> stays centered on midpoint
        let longHCenter = DiagramEditorController.edgeLabelCenter(
            start: CGPoint(x: 100, y: 130),
            end: CGPoint(x: 300, y: 130),
            midpoint: CGPoint(x: 200, y: 130),
            labelSize: CGSize(width: 44, height: 20),
            hasStartArrow: false,
            hasEndArrow: true
        )
        #expect(abs(longHCenter.x - 200) <= 0.5)
        #expect(abs(longHCenter.y - 130) <= 0.5)
    }
}
