import CoreGraphics
import Foundation
import Testing
@testable import NotesCore
@testable import NotesUI

@Suite("DiagramEnhancements")
struct DiagramEnhancementsTests {
    @Test("Frame nodes sit behind children, prioritize child hit-testing, and move contained children together")
    @MainActor
    func testFrameContainmentHitPriorityAndGroupMove() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiagramFrameTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("arch.diagram.json")
        try DiagramDocument.empty(id: "arch", title: "Arch").save(to: fileURL)

        let controller = DiagramEditorController(fileURL: fileURL, fallbackTitle: "Arch")
        let child = controller.addNode(kind: .roundedRect, at: CGPoint(x: 200, y: 160), text: "VPC")
        let outside = controller.addNode(kind: .roundedRect, at: CGPoint(x: 700, y: 160), text: "On-Prem")
        let frame = controller.addNode(kind: .frame, at: CGPoint(x: 200, y: 160), text: "AWS Account")

        // New frame defaults to lower zIndex than existing nodes
        #expect(frame.kind == .frame)
        #expect(frame.zIndex < child.zIndex)
        #expect(DiagramNodeKind.shapeCases.contains(.frame))
        #expect(DiagramTool.frame.nodeKind == .frame)

        // Child inside frame is detected, outside node is not
        let contained = DiagramGeometry.containedChildNodeIDs(inside: frame, among: controller.document.nodes)
        #expect(contained == [child.id])

        // Hit-testing center of child returns child, not the enclosing frame
        let centerHit = DiagramGeometry.hitTestNode(
            at: CGPoint(x: child.frame.midX, y: child.frame.midY),
            in: controller.document.nodes
        )
        #expect(centerHit?.id == child.id)

        // Hit-testing empty corner of frame returns the frame itself
        let frameCornerHit = DiagramGeometry.hitTestNode(
            at: CGPoint(x: frame.frame.minX + 12, y: frame.frame.minY + 12),
            in: controller.document.nodes
        )
        #expect(frameCornerHit?.id == frame.id)

        // Expanding move selection for the frame includes its child, excluding outside node
        let expanded = controller.expandedMoveNodeIDs(for: [frame.id])
        #expect(expanded == [frame.id, child.id])

        let origins = Dictionary(
            uniqueKeysWithValues: controller.document.nodes
                .filter { expanded.contains($0.id) }
                .map { ($0.id, CGPoint(x: $0.x, y: $0.y)) }
        )
        let origChildX = child.x
        let origOutsideX = outside.x
        controller.moveSelectedNodesLive(origins: origins, delta: CGSize(width: 64, height: 32))

        let movedChild = try #require(controller.document.nodes.first(where: { $0.id == child.id }))
        let untouchedOutside = try #require(controller.document.nodes.first(where: { $0.id == outside.id }))
        #expect(movedChild.x == origChildX + 64)
        #expect(untouchedOutside.x == origOutsideX)
    }

    @Test("Node text bounds inset shapes cleanly and SVG export preserves frames and multiline text")
    func testNodeTextBoundsAndSVGExport() {
        let rectNode = DiagramNode(kind: .roundedRect, x: 100, y: 100, width: 160, height: 80, text: "Line 1\nLine 2")
        let rectBounds = DiagramGeometry.nodeTextBounds(for: rectNode)
        #expect(rectBounds.width < rectNode.width)
        #expect(rectBounds.height < rectNode.height)

        let diamondNode = DiagramNode(kind: .diamond, x: 100, y: 100, width: 140, height: 100, text: "Decision")
        let diamondBounds = DiagramGeometry.nodeTextBounds(for: diamondNode)
        #expect(diamondBounds.width < rectBounds.width)

        let frameNode = DiagramNode(kind: .frame, x: 40, y: 40, width: 320, height: 220, text: "AWS Region")
        let frameBounds = DiagramGeometry.nodeTextBounds(for: frameNode)
        #expect(frameBounds.minY < frameNode.frame.midY)

        let doc = DiagramDocument(id: "svg-test", title: "Test", nodes: [frameNode, rectNode], edges: [])
        let theme = DiagramThemeHex(
            background: "#1e2326", foreground: "#d3c6aa", muted: "#859289", grid: "#374145",
            surfaceFill: "#272e33", neutralStroke: "#4f5b58", red: "#e67e80", orange: "#e69875",
            yellow: "#dbbc7f", green: "#a7c080", aqua: "#83c092", blue: "#7fbbb3", purple: "#d699b6"
        )
        let svg = DiagramSVGExporter.exportSVG(document: doc, theme: theme)
        #expect(svg.contains("stroke-dasharray=\"6 4\""))
        #expect(svg.contains("AWS Region"))
        #expect(svg.contains("<tspan"))
        #expect(svg.contains("Line 1"))
        #expect(svg.contains("Line 2"))
    }
}
