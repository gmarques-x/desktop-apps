import AppKit
import NotesCore
import SwiftUI

public struct DiagramCanvasView: View {
    @Bindable var controller: DiagramEditorController
    let theme: NotesThemePalette
    let allowsScrollWheelPan: Bool

    @StateObject private var gestureModel = DiagramGestureModel()

    public init(
        controller: DiagramEditorController,
        theme: NotesThemePalette,
        allowsScrollWheelPan: Bool
    ) {
        self.controller = controller
        self.theme = theme
        self.allowsScrollWheelPan = allowsScrollWheelPan
    }

    private func screenPoint(_ world: CGPoint) -> CGPoint {
        let z = controller.document.canvas.zoom
        return CGPoint(
            x: world.x * z + controller.document.canvas.panX,
            y: world.y * z + controller.document.canvas.panY
        )
    }

    private func worldPoint(_ screen: CGPoint) -> CGPoint {
        let z = max(0.01, controller.document.canvas.zoom)
        return CGPoint(
            x: (screen.x - controller.document.canvas.panX) / z,
            y: (screen.y - controller.document.canvas.panY) / z
        )
    }

    public var body: some View {
        GeometryReader { geo in
            ZStack {
                Canvas { context, size in
                    drawGrid(in: &context, size: size)
                    drawEdges(in: &context)
                    drawPendingEdge(in: &context)
                    drawNodes(in: &context)
                    drawSelectionAndPorts(in: &context)
                    drawMarquee(in: &context)
                }
                .background(allowsScrollWheelPan ? theme.bgColor : theme.bg1Color)
                .contentShape(Rectangle())
                .gesture(canvasDragGesture)
                .onTapGesture(count: 2) { location in
                    handleDoubleClick(at: worldPoint(location))
                }
                .onTapGesture(count: 1) { location in
                    handleSingleClick(at: worldPoint(location))
                }
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { value in
                            let delta = Double(value.magnification) / max(0.01, gestureModel.lastMagnification)
                            gestureModel.lastMagnification = Double(value.magnification)
                            controller.zoom(by: delta)
                        }
                        .onEnded { _ in
                            gestureModel.lastMagnification = 1.0
                        }
                )
                .onContinuousHover { phase in
                    switch phase {
                    case let .active(loc):
                        let wp = worldPoint(loc)
                        controller.hoveredPort = DiagramGeometry.nearestPort(on: controller.document.nodes, to: wp, snapRadius: 18)
                        controller.hoveredNodeID = DiagramGeometry.hitTestNode(at: wp, in: controller.document.nodes)?.id
                    case .ended:
                        controller.hoveredPort = nil
                        controller.hoveredNodeID = nil
                    }
                }

                if allowsScrollWheelPan {
                    DiagramScrollWheelOverlay { dx, dy in
                        controller.document.canvas.panX += Double(dx)
                        controller.document.canvas.panY += Double(dy)
                        controller.scheduleSave()
                    }
                }

                // Inline text edit overlay for double-clicked node or edge
                if let nodeID = controller.editingNodeID,
                   let node = controller.document.nodes.first(where: { $0.id == nodeID }) {
                    let center = screenPoint(CGPoint(x: node.frame.midX, y: node.frame.midY))
                    let w = max(90, node.width * controller.document.canvas.zoom - 12)
                    TextField("", text: Binding(
                        get: { controller.editingTextDraft },
                        set: { controller.editingTextDraft = $0 }
                    ))
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.center)
                    .font(.system(size: max(10, node.fontSize * controller.document.canvas.zoom), weight: .medium))
                    .foregroundStyle(theme.fgOnBgColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .frame(width: w)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(theme.bg1Color)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(theme.accentColor, lineWidth: 1.5)
                    )
                    .position(center)
                    .onSubmit { controller.commitTextEdit() }
                } else if let edgeID = controller.editingEdgeID,
                          let edge = controller.document.edges.first(where: { $0.id == edgeID }),
                          let mid = DiagramGeometry.edgeMidpoint(for: edge, in: controller.document.nodes) {
                    TextField("Label", text: Binding(
                        get: { controller.editingTextDraft },
                        set: { controller.editingTextDraft = $0 }
                    ))
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.center)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.fgOnBgColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .frame(width: 110)
                    .background(RoundedRectangle(cornerRadius: 4).fill(theme.bg1Color))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(theme.accentColor, lineWidth: 1.5))
                    .position(screenPoint(mid))
                    .onSubmit { controller.commitTextEdit() }
                }
            }
            .clipped()
            .onAppear {
                if !allowsScrollWheelPan && !controller.document.nodes.isEmpty && controller.document.canvas.panX == 0 && controller.document.canvas.panY == 0 {
                    controller.fitToContent(viewportSize: geo.size, persist: false)
                }
            }
        }
    }

    // MARK: - Gestures

    private var canvasDragGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                let startW = worldPoint(value.startLocation)
                let curW = worldPoint(value.location)

                // Space+drag pans canvas
                if NSEvent.modifierFlags.contains(.option) && controller.activeTool == .select {
                    if gestureModel.panOrigin == nil {
                        gestureModel.panOrigin = CGPoint(x: controller.document.canvas.panX, y: controller.document.canvas.panY)
                    }
                    if let o = gestureModel.panOrigin {
                        controller.document.canvas.panX = Double(o.x + value.translation.width)
                        controller.document.canvas.panY = Double(o.y + value.translation.height)
                    }
                    return
                }

                // Line / Connector creation
                if controller.activeTool == .line || controller.activeTool == .connector {
                    if controller.pendingEdgeStart == nil {
                        if let port = DiagramGeometry.nearestPort(on: controller.document.nodes, to: startW, snapRadius: 20) {
                            controller.pendingEdgeStart = .nodePort(nodeId: port.nodeId, port: port.port)
                        } else {
                            controller.pendingEdgeStart = .free(x: Double(startW.x), y: Double(startW.y))
                        }
                    }
                    controller.hoveredPort = DiagramGeometry.nearestPort(on: controller.document.nodes, to: curW, snapRadius: 20)
                    controller.pendingEdgeCursor = controller.hoveredPort?.point ?? curW
                    return
                }

                // Shape placement drag
                if let kind = controller.activeTool.nodeKind {
                    if gestureModel.creatingNodeID == nil {
                        gestureModel.snapshotBeforeDrag = controller.document
                        let node = controller.addNode(kind: kind, at: startW)
                        gestureModel.creatingNodeID = node.id
                    }
                    if let nodeID = gestureModel.creatingNodeID {
                        let rect = CGRect(
                            x: min(startW.x, curW.x),
                            y: min(startW.y, curW.y),
                            width: max(40, abs(curW.x - startW.x)),
                            height: max(28, abs(curW.y - startW.y))
                        )
                        controller.resizeNode(id: nodeID, frame: rect, recordUndo: false)
                    }
                    return
                }

                // Select tool: resize handle -> move node -> marquee
                if case .none = gestureModel.mode {
                    if let handleHit = hitTestResizeHandle(at: startW) {
                        gestureModel.mode = .resize(nodeID: handleHit.nodeID, handle: handleHit.handle, originalFrame: handleHit.frame)
                        gestureModel.snapshotBeforeDrag = controller.document
                    } else if let portHit = DiagramGeometry.nearestPort(on: controller.document.nodes, to: startW, snapRadius: 12),
                              controller.selectedNodeIDs.contains(portHit.nodeId) {
                        gestureModel.mode = .connectFromPort
                        controller.pendingEdgeStart = .nodePort(nodeId: portHit.nodeId, port: portHit.port)
                        controller.pendingEdgeCursor = curW
                    } else if let nodeHit = DiagramGeometry.hitTestNode(at: startW, in: controller.document.nodes) {
                        if !controller.selectedNodeIDs.contains(nodeHit.id) {
                            controller.selectedNodeIDs = [nodeHit.id]
                            controller.selectedEdgeID = nil
                        }
                        gestureModel.snapshotBeforeDrag = controller.document
                        gestureModel.nodeOrigins = Dictionary(
                            uniqueKeysWithValues: controller.document.nodes
                                .filter { controller.selectedNodeIDs.contains($0.id) }
                                .map { ($0.id, CGPoint(x: $0.x, y: $0.y)) }
                        )
                        gestureModel.mode = .moveNodes
                    } else {
                        gestureModel.mode = .marquee
                    }
                }

                switch gestureModel.mode {
                case .moveNodes:
                    let z = max(0.01, controller.document.canvas.zoom)
                    let delta = CGSize(width: value.translation.width / z, height: value.translation.height / z)
                    controller.moveSelectedNodesLive(origins: gestureModel.nodeOrigins, delta: delta)
                case let .resize(nodeID, handle, orig):
                    let rect = resizedRect(original: orig, handle: handle, to: curW)
                    controller.resizeNode(id: nodeID, frame: rect, recordUndo: false)
                case .connectFromPort:
                    controller.hoveredPort = DiagramGeometry.nearestPort(on: controller.document.nodes, to: curW, snapRadius: 20)
                    controller.pendingEdgeCursor = controller.hoveredPort?.point ?? curW
                case .marquee:
                    controller.marqueeRect = CGRect(
                        x: min(startW.x, curW.x),
                        y: min(startW.y, curW.y),
                        width: abs(curW.x - startW.x),
                        height: abs(curW.y - startW.y)
                    )
                case .none:
                    break
                }
            }
            .onEnded { value in
                let curW = worldPoint(value.location)

                if gestureModel.panOrigin != nil {
                    gestureModel.panOrigin = nil
                    controller.scheduleSave()
                    return
                }

                if let startEP = controller.pendingEdgeStart {
                    let endEP: DiagramEndpoint
                    if let port = DiagramGeometry.nearestPort(on: controller.document.nodes, to: curW, snapRadius: 20) {
                        endEP = .nodePort(nodeId: port.nodeId, port: port.port)
                    } else {
                        endEP = .free(x: Double(curW.x), y: Double(curW.y))
                    }
                    let style: DiagramEdgeStyle = controller.activeTool == .line ? .straight : .curved
                    let arrow: DiagramArrowHead = controller.activeTool == .line ? .none : .arrow
                    controller.addEdge(from: startEP, to: endEP, style: style, endArrow: arrow)
                    controller.pendingEdgeStart = nil
                    controller.pendingEdgeCursor = nil
                    controller.activeTool = .select
                    gestureModel.reset()
                    return
                }

                if gestureModel.creatingNodeID != nil {
                    if let snap = gestureModel.snapshotBeforeDrag {
                        controller.finalizeNodeMove(snapshotBeforeDrag: snap)
                    } else {
                        controller.scheduleSave()
                    }
                    gestureModel.creatingNodeID = nil
                    controller.activeTool = .select
                    gestureModel.reset()
                    return
                }

                switch gestureModel.mode {
                case .moveNodes, .resize:
                    if let snap = gestureModel.snapshotBeforeDrag {
                        controller.finalizeNodeMove(snapshotBeforeDrag: snap)
                    }
                case .marquee:
                    if let rect = controller.marqueeRect {
                        controller.selectedNodeIDs = Set(
                            controller.document.nodes.filter { $0.frame.intersects(rect) }.map(\.id)
                        )
                        controller.selectedEdgeID = nil
                    }
                    controller.marqueeRect = nil
                case .connectFromPort, .none:
                    break
                }
                gestureModel.reset()
            }
    }

    private func handleSingleClick(at worldPt: CGPoint) {
        if controller.editingNodeID != nil || controller.editingEdgeID != nil {
            controller.commitTextEdit()
        }
        if let kind = controller.activeTool.nodeKind {
            _ = controller.addNode(kind: kind, at: worldPt)
            controller.activeTool = .select
            return
        }
        if let node = DiagramGeometry.hitTestNode(at: worldPt, in: controller.document.nodes) {
            if NSEvent.modifierFlags.contains(.shift) {
                if controller.selectedNodeIDs.contains(node.id) {
                    controller.selectedNodeIDs.remove(node.id)
                } else {
                    controller.selectedNodeIDs.insert(node.id)
                }
            } else {
                controller.selectedNodeIDs = [node.id]
                controller.selectedEdgeID = nil
            }
        } else if let edge = DiagramGeometry.hitTestEdge(at: worldPt, in: controller.document.edges, nodes: controller.document.nodes) {
            controller.selectedEdgeID = edge.id
            controller.selectedNodeIDs.removeAll()
        } else {
            controller.clearSelection()
        }
    }

    private func handleDoubleClick(at worldPt: CGPoint) {
        if let node = DiagramGeometry.hitTestNode(at: worldPt, in: controller.document.nodes) {
            controller.startEditingNode(node)
        } else if let edge = DiagramGeometry.hitTestEdge(at: worldPt, in: controller.document.edges, nodes: controller.document.nodes) {
            controller.startEditingEdge(edge)
        } else if controller.activeTool == .select {
            let node = controller.addNode(kind: .roundedRect, at: worldPt, text: "Node")
            controller.startEditingNode(node)
        }
    }

    private func hitTestResizeHandle(at worldPt: CGPoint) -> (nodeID: String, handle: DiagramResizeHandle, frame: CGRect)? {
        guard let node = controller.selectedNode, node.kind != .text else { return nil }
        let r = node.frame
        let tol: CGFloat = 10 / CGFloat(max(0.25, controller.document.canvas.zoom))
        let points: [(DiagramResizeHandle, CGPoint)] = [
            (.topLeft, CGPoint(x: r.minX, y: r.minY)),
            (.topRight, CGPoint(x: r.maxX, y: r.minY)),
            (.bottomLeft, CGPoint(x: r.minX, y: r.maxY)),
            (.bottomRight, CGPoint(x: r.maxX, y: r.maxY))
        ]
        for (h, p) in points where hypot(worldPt.x - p.x, worldPt.y - p.y) <= tol {
            return (node.id, h, r)
        }
        return nil
    }

    private func resizedRect(original: CGRect, handle: DiagramResizeHandle, to pt: CGPoint) -> CGRect {
        switch handle {
        case .topLeft:
            return CGRect(x: min(pt.x, original.maxX - 36), y: min(pt.y, original.maxY - 28), width: max(36, original.maxX - pt.x), height: max(28, original.maxY - pt.y))
        case .topRight:
            return CGRect(x: original.minX, y: min(pt.y, original.maxY - 28), width: max(36, pt.x - original.minX), height: max(28, original.maxY - pt.y))
        case .bottomLeft:
            return CGRect(x: min(pt.x, original.maxX - 36), y: original.minY, width: max(36, original.maxX - pt.x), height: max(28, pt.y - original.minY))
        case .bottomRight:
            return CGRect(x: original.minX, y: original.minY, width: max(36, pt.x - original.minX), height: max(28, pt.y - original.minY))
        }
    }

    // MARK: - Drawing

    private func drawGrid(in context: inout GraphicsContext, size: CGSize) {
        let step = max(12, controller.document.canvas.gridSize * controller.document.canvas.zoom)
        let ox = controller.document.canvas.panX.truncatingRemainder(dividingBy: step)
        let oy = controller.document.canvas.panY.truncatingRemainder(dividingBy: step)
        let dotColor = theme.fgSubtleColor.opacity(theme.isDark ? 0.25 : 0.30)
        var x = ox
        while x < size.width {
            var y = oy
            while y < size.height {
                let rect = CGRect(x: x - 1, y: y - 1, width: 2, height: 2)
                context.fill(Path(ellipseIn: rect), with: .color(dotColor))
                y += step
            }
            x += step
        }
    }

    private func drawEdges(in context: inout GraphicsContext) {
        let z = controller.document.canvas.zoom
        for edge in controller.document.edges {
            guard let cgPath = DiagramGeometry.path(for: edge, in: controller.document.nodes),
                  let ep = DiagramGeometry.resolvedEndpoints(for: edge, in: controller.document.nodes) else { continue }
            var t = CGAffineTransform(translationX: controller.document.canvas.panX, y: controller.document.canvas.panY)
            t = t.scaledBy(x: z, y: z)
            guard let scaled = cgPath.copy(using: &t) else { continue }

            let isSelected = controller.selectedEdgeID == edge.id
            let stroke = isSelected ? theme.accentColor : edge.strokeColor.strokeColor(in: theme)
            let style = StrokeStyle(
                lineWidth: CGFloat(edge.strokeWidth * (isSelected ? 1.5 : 1.0)),
                lineCap: .round,
                lineJoin: .round,
                dash: edge.dashed ? [6, 4] : []
            )
            context.stroke(Path(scaled), with: .color(stroke), style: style)

            if edge.endArrow != .none {
                let tip = screenPoint(ep.end)
                let dir = CGPoint(x: -ep.endNormal.x, y: -ep.endNormal.y)
                drawArrowHead(in: &context, kind: edge.endArrow, tip: tip, direction: dir, color: stroke)
            }
            if edge.startArrow != .none {
                let tip = screenPoint(ep.start)
                let dir = CGPoint(x: -ep.startNormal.x, y: -ep.startNormal.y)
                drawArrowHead(in: &context, kind: edge.startArrow, tip: tip, direction: dir, color: stroke)
            }

            if !edge.label.isEmpty, let mid = DiagramGeometry.edgeMidpoint(for: edge, in: controller.document.nodes) {
                let sp = screenPoint(mid)
                let labelText = Text(edge.label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.fgOnBg1Color)
                let bgW = max(32, CGFloat(edge.label.count) * 7.2 + 12)
                let bgRect = CGRect(x: sp.x - bgW * 0.5, y: sp.y - 10, width: bgW, height: 20)
                context.fill(Path(roundedRect: bgRect, cornerRadius: 5), with: .color(theme.bg1Color))
                context.stroke(Path(roundedRect: bgRect, cornerRadius: 5), with: .color(theme.cardBorderColor), lineWidth: 1)
                context.draw(labelText, at: sp)
            }
        }
    }

    private func drawPendingEdge(in context: inout GraphicsContext) {
        guard let startEP = controller.pendingEdgeStart,
              let cursorW = controller.pendingEdgeCursor else { return }
        let tempEdge = DiagramEdge(style: controller.activeTool == .line ? .straight : .curved, start: startEP, end: .free(x: Double(cursorW.x), y: Double(cursorW.y)))
        guard let cgPath = DiagramGeometry.path(for: tempEdge, in: controller.document.nodes) else { return }
        let z = controller.document.canvas.zoom
        var t = CGAffineTransform(translationX: controller.document.canvas.panX, y: controller.document.canvas.panY)
        t = t.scaledBy(x: z, y: z)
        guard let scaled = cgPath.copy(using: &t) else { return }
        context.stroke(Path(scaled), with: .color(theme.accentColor), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
    }

    private func drawArrowHead(in context: inout GraphicsContext, kind: DiagramArrowHead, tip: CGPoint, direction: CGPoint, color: Color) {
        let len: CGFloat = 10
        let width: CGFloat = 6
        let perp = CGPoint(x: -direction.y, y: direction.x)
        let base = CGPoint(x: tip.x - direction.x * len, y: tip.y - direction.y * len)
        let left = CGPoint(x: base.x + perp.x * width, y: base.y + perp.y * width)
        let right = CGPoint(x: base.x - perp.x * width, y: base.y - perp.y * width)

        switch kind {
        case .none:
            break
        case .arrow:
            var p = Path()
            p.move(to: tip)
            p.addLine(to: left)
            p.addLine(to: right)
            p.closeSubpath()
            context.fill(p, with: .color(color))
        case .openArrow:
            var p = Path()
            p.move(to: left)
            p.addLine(to: tip)
            p.addLine(to: right)
            context.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        case .dot:
            context.fill(Path(ellipseIn: CGRect(x: tip.x - 4, y: tip.y - 4, width: 8, height: 8)), with: .color(color))
        }
    }

    private func drawNodes(in context: inout GraphicsContext) {
        let z = controller.document.canvas.zoom
        let sorted = controller.document.nodes.sorted { $0.zIndex < $1.zIndex }
        for node in sorted {
            let origin = screenPoint(node.frame.origin)
            let rect = CGRect(x: origin.x, y: origin.y, width: node.width * z, height: node.height * z)
            let isSelected = controller.selectedNodeIDs.contains(node.id)
            let fill = node.fillColor.fillColor(in: theme, subtle: true)
            let stroke = isSelected ? theme.accentColor : node.strokeColor.strokeColor(in: theme)
            let lw = CGFloat(node.strokeWidth * (isSelected ? 1.6 : 1.0))

            let path: Path
            switch node.kind {
            case .rect:
                path = Path(roundedRect: rect, cornerRadius: 3)
            case .roundedRect:
                path = Path(roundedRect: rect, cornerRadius: 10 * z)
            case .ellipse:
                path = Path(ellipseIn: rect)
            case .diamond:
                var p = Path()
                p.move(to: CGPoint(x: rect.midX, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
                p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
                p.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
                p.closeSubpath()
                path = p
            case .note:
                path = Path(roundedRect: rect, cornerRadius: 6 * z)
            case .text:
                path = Path()
            }

            if node.kind != .text {
                context.fill(path, with: .color(fill))
                context.stroke(path, with: .color(stroke), lineWidth: lw)
            }

            if node.kind == .note {
                let fold: CGFloat = min(14 * z, rect.width * 0.25)
                var foldPath = Path()
                foldPath.move(to: CGPoint(x: rect.maxX - fold, y: rect.minY))
                foldPath.addLine(to: CGPoint(x: rect.maxX - fold, y: rect.minY + fold))
                foldPath.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + fold))
                context.stroke(foldPath, with: .color(stroke.opacity(0.6)), lineWidth: 1)
            }

            if !node.text.isEmpty && controller.editingNodeID != node.id {
                let text = Text(node.text)
                    .font(.system(size: max(9, node.fontSize * z), weight: .medium))
                    .foregroundStyle(theme.fgOnBgColor)
                context.draw(text, at: CGPoint(x: rect.midX, y: rect.midY))
            }
        }
    }

    private func drawSelectionAndPorts(in context: inout GraphicsContext) {
        let z = controller.document.canvas.zoom
        let showPorts = controller.activeTool == .connector || controller.activeTool == .line || controller.pendingEdgeStart != nil

        for node in controller.document.nodes where node.kind != .text {
            let isSelected = controller.selectedNodeIDs.contains(node.id)
            let isHovered = controller.hoveredNodeID == node.id

            if isSelected && controller.selectedNodeIDs.count == 1 {
                let r = node.frame
                let corners = [
                    CGPoint(x: r.minX, y: r.minY),
                    CGPoint(x: r.maxX, y: r.minY),
                    CGPoint(x: r.minX, y: r.maxY),
                    CGPoint(x: r.maxX, y: r.maxY)
                ]
                for c in corners {
                    let sc = screenPoint(c)
                    let hr = CGRect(x: sc.x - 4, y: sc.y - 4, width: 8, height: 8)
                    context.fill(Path(hr), with: .color(theme.bg1Color))
                    context.stroke(Path(hr), with: .color(theme.accentColor), lineWidth: 1.5)
                }
            }

            if showPorts || isSelected || isHovered {
                for port in DiagramPort.allCases {
                    let wp = DiagramGeometry.portPoint(for: node, port: port)
                    let sp = screenPoint(wp)
                    let isHot = controller.hoveredPort?.nodeId == node.id && controller.hoveredPort?.port == port
                    let r: CGFloat = isHot ? 6 : 4
                    let pr = CGRect(x: sp.x - r, y: sp.y - r, width: r * 2, height: r * 2)
                    context.fill(Path(ellipseIn: pr), with: .color(isHot ? theme.accentColor : theme.bg1Color))
                    context.stroke(Path(ellipseIn: pr), with: .color(theme.accentColor), lineWidth: 1.5)
                }
            }
        }
        _ = z
    }

    private func drawMarquee(in context: inout GraphicsContext) {
        guard let rect = controller.marqueeRect else { return }
        let o = screenPoint(rect.origin)
        let sr = CGRect(
            x: o.x,
            y: o.y,
            width: rect.width * controller.document.canvas.zoom,
            height: rect.height * controller.document.canvas.zoom
        )
        context.fill(Path(sr), with: .color(theme.accentColor.opacity(0.12)))
        context.stroke(Path(sr), with: .color(theme.accentColor.opacity(0.65)), lineWidth: 1)
    }
}

@MainActor
private final class DiagramGestureModel: ObservableObject {
    enum Mode {
        case none
        case moveNodes
        case resize(nodeID: String, handle: DiagramResizeHandle, originalFrame: CGRect)
        case connectFromPort
        case marquee
    }

    var mode: Mode = .none
    var snapshotBeforeDrag: DiagramDocument?
    var nodeOrigins: [String: CGPoint] = [:]
    var creatingNodeID: String?
    var panOrigin: CGPoint?
    var lastMagnification: Double = 1.0

    func reset() {
        mode = .none
        snapshotBeforeDrag = nil
        nodeOrigins.removeAll()
        creatingNodeID = nil
        panOrigin = nil
    }
}

/// Captures two-finger trackpad scroll deltas cleanly in maximized diagram mode.
private struct DiagramScrollWheelOverlay: NSViewRepresentable {
    let onScroll: (CGFloat, CGFloat) -> Void

    func makeNSView(context: Context) -> ScrollOverlayView {
        let view = ScrollOverlayView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: ScrollOverlayView, context: Context) {
        nsView.onScroll = onScroll
    }

    final class ScrollOverlayView: NSView {
        var onScroll: ((CGFloat, CGFloat) -> Void)?
        nonisolated(unsafe) private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil && monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                    guard let self, let window = self.window, event.window === window else { return event }
                    let loc = self.convert(event.locationInWindow, from: nil)
                    if self.bounds.contains(loc) {
                        self.onScroll?(event.scrollingDeltaX, event.scrollingDeltaY)
                    }
                    return event
                }
            } else if window == nil, let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
