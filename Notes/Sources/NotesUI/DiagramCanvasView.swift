import AppKit
import NotesCore
import SwiftUI

public struct DiagramCanvasView: View {
    @Bindable var controller: DiagramEditorController
    let theme: NotesThemePalette
    let allowsScrollWheelPan: Bool
    let onRequestInlineEdit: (() -> Void)?
    let onOpenLinkedNote: ((DiagramNode) -> Void)?

    @StateObject private var gestureModel = DiagramGestureModel()

    public init(
        controller: DiagramEditorController,
        theme: NotesThemePalette,
        allowsScrollWheelPan: Bool,
        onRequestInlineEdit: (() -> Void)? = nil,
        onOpenLinkedNote: ((DiagramNode) -> Void)? = nil
    ) {
        self.controller = controller
        self.theme = theme
        self.allowsScrollWheelPan = allowsScrollWheelPan
        self.onRequestInlineEdit = onRequestInlineEdit
        self.onOpenLinkedNote = onOpenLinkedNote
    }

    private var activeZoom: Double {
        controller.previewViewport?.zoom ?? controller.document.canvas.zoom
    }

    private var activePanX: Double {
        controller.previewViewport?.panX ?? controller.document.canvas.panX
    }

    private var activePanY: Double {
        controller.previewViewport?.panY ?? controller.document.canvas.panY
    }

    private func screenPoint(_ world: CGPoint) -> CGPoint {
        let z = activeZoom
        return CGPoint(
            x: world.x * z + activePanX,
            y: world.y * z + activePanY
        )
    }

    private func worldPoint(_ screen: CGPoint) -> CGPoint {
        let z = max(0.01, activeZoom)
        return CGPoint(
            x: (screen.x - activePanX) / z,
            y: (screen.y - activePanY) / z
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
                        controller.adoptPreviewViewportIfNeeded()
                        controller.document.canvas.panX += Double(dx)
                        controller.document.canvas.panY += Double(dy)
                        controller.scheduleSave()
                    }
                }

                // Floating Open affordance for hovered or selected linked-note cards
                if let onOpenLinkedNote,
                   controller.editingNodeID == nil,
                   controller.editingEdgeID == nil,
                   controller.marqueeRect == nil,
                   controller.pendingEdgeStart == nil,
                   let activeLinkedNode = activeLinkedNoteActionTarget(in: geo.size) {
                    linkedNoteOpenBadge(for: activeLinkedNode, onOpen: onOpenLinkedNote)
                }

                // Inline text edit overlay for double-clicked node or edge
                if let nodeID = controller.editingNodeID,
                   let node = controller.document.nodes.first(where: { $0.id == nodeID }) {
                    let center = screenPoint(CGPoint(x: node.frame.midX, y: node.frame.midY))
                    let w = max(90, node.width * activeZoom - 12)
                    TextField("", text: Binding(
                        get: { controller.editingTextDraft },
                        set: { controller.editingTextDraft = $0 }
                    ))
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.center)
                    .font(.system(size: max(10, node.fontSize * activeZoom), weight: .medium))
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
                if !allowsScrollWheelPan && !controller.document.nodes.isEmpty && controller.previewViewport == nil {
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

                // Option+drag pans canvas
                if NSEvent.modifierFlags.contains(.option) && controller.activeTool == .select {
                    if gestureModel.panOrigin == nil {
                        controller.adoptPreviewViewportIfNeeded()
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
                        onRequestInlineEdit?()
                        if !controller.selectedNodeIDs.contains(nodeHit.id) {
                            controller.selectedNodeIDs = [nodeHit.id]
                            controller.selectedEdgeID = nil
                        }
                        gestureModel.snapshotBeforeDrag = controller.document
                        let movingIDs = controller.expandedMoveNodeIDs(for: controller.selectedNodeIDs)
                        gestureModel.nodeOrigins = Dictionary(
                            uniqueKeysWithValues: controller.document.nodes
                                .filter { movingIDs.contains($0.id) }
                                .map { ($0.id, CGPoint(x: $0.x, y: $0.y)) }
                        )
                        gestureModel.mode = .moveNodes
                    } else {
                        gestureModel.mode = .marquee
                    }
                }

                switch gestureModel.mode {
                case .moveNodes:
                    let z = max(0.01, activeZoom)
                    let delta = CGSize(width: value.translation.width / z, height: value.translation.height / z)
                    controller.moveSelectedNodesLive(origins: gestureModel.nodeOrigins, delta: delta)
                case let .resize(nodeID, handle, orig):
                    let isLinked = controller.document.nodes.first(where: { $0.id == nodeID })?.kind == .linkedNote
                    let minSize = isLinked ? CGSize(width: 156, height: 88) : CGSize(width: 36, height: 28)
                    let rect = resizedRect(original: orig, handle: handle, to: curW, minSize: minSize)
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
            onRequestInlineEdit?()
            return
        }
        if let node = DiagramGeometry.hitTestNode(at: worldPt, in: controller.document.nodes) {
            onRequestInlineEdit?()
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
            onRequestInlineEdit?()
            controller.selectedEdgeID = edge.id
            controller.selectedNodeIDs.removeAll()
        } else {
            controller.clearSelection()
        }
    }

    private func handleDoubleClick(at worldPt: CGPoint) {
        if let node = DiagramGeometry.hitTestNode(at: worldPt, in: controller.document.nodes) {
            if node.kind == .linkedNote, let onOpenLinkedNote {
                controller.selectedNodeIDs = [node.id]
                controller.selectedEdgeID = nil
                onOpenLinkedNote(node)
                return
            }
            onRequestInlineEdit?()
            controller.startEditingNode(node)
        } else if let edge = DiagramGeometry.hitTestEdge(at: worldPt, in: controller.document.edges, nodes: controller.document.nodes) {
            onRequestInlineEdit?()
            controller.startEditingEdge(edge)
        } else if controller.activeTool == .select {
            onRequestInlineEdit?()
            let node = controller.addNode(kind: .roundedRect, at: worldPt, text: "Node")
            controller.startEditingNode(node)
        }
    }

    private func activeLinkedNoteActionTarget(in viewportSize: CGSize) -> DiagramNode? {
        let candidateID = controller.hoveredNodeID ?? (controller.selectedNodeIDs.count == 1 ? controller.selectedNodeIDs.first : nil)
        guard let candidateID,
              let node = controller.document.nodes.first(where: { $0.id == candidateID && $0.kind == .linkedNote }) else {
            return nil
        }
        let z = activeZoom
        let origin = screenPoint(node.frame.origin)
        let rect = CGRect(x: origin.x, y: origin.y, width: node.width * z, height: node.height * z)
        guard rect.width >= 96, rect.height >= 48,
              rect.intersects(CGRect(origin: .zero, size: viewportSize)) else {
            return nil
        }
        return node
    }

    @ViewBuilder
    private func linkedNoteOpenBadge(for node: DiagramNode, onOpen: @escaping (DiagramNode) -> Void) -> some View {
        let z = activeZoom
        let origin = screenPoint(node.frame.origin)
        let rect = CGRect(x: origin.x, y: origin.y, width: node.width * z, height: node.height * z)
        let preview = controller.preview(for: node)
        let isResolved = preview?.status == .resolved

        Button {
            controller.selectedNodeIDs = [node.id]
            controller.selectedEdgeID = nil
            onOpen(node)
        } label: {
            HStack(spacing: 3) {
                Text(isResolved ? "Open" : "Link")
                    .font(.system(size: 10.5, weight: .semibold))
                Image(systemName: isResolved ? "arrow.up.right" : "exclamationmark.triangle")
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(isResolved ? theme.accentForegroundColor : theme.statusForegroundColor(for: .orange))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                Capsule()
                    .fill(allowsScrollWheelPan ? theme.bgColor.opacity(0.95) : theme.bg1Color.opacity(0.96))
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isResolved ? theme.accentColor.opacity(0.45) : theme.statusForegroundColor(for: .orange).opacity(0.45),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 999))
        .position(x: rect.maxX - 34, y: rect.minY + 18)
        .help(isResolved ? "Open linked note" : "Linked note unavailable")
    }

    private func hitTestResizeHandle(at worldPt: CGPoint) -> (nodeID: String, handle: DiagramResizeHandle, frame: CGRect)? {
        guard let node = controller.selectedNode, node.kind != .text else { return nil }
        let r = node.frame
        let tol: CGFloat = 10 / CGFloat(max(0.25, activeZoom))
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

    private func resizedRect(
        original: CGRect,
        handle: DiagramResizeHandle,
        to pt: CGPoint,
        minSize: CGSize = CGSize(width: 36, height: 28)
    ) -> CGRect {
        let minW = minSize.width
        let minH = minSize.height
        switch handle {
        case .topLeft:
            return CGRect(x: min(pt.x, original.maxX - minW), y: min(pt.y, original.maxY - minH), width: max(minW, original.maxX - pt.x), height: max(minH, original.maxY - pt.y))
        case .topRight:
            return CGRect(x: original.minX, y: min(pt.y, original.maxY - minH), width: max(minW, pt.x - original.minX), height: max(minH, original.maxY - pt.y))
        case .bottomLeft:
            return CGRect(x: min(pt.x, original.maxX - minW), y: original.minY, width: max(minW, original.maxX - pt.x), height: max(minH, pt.y - original.minY))
        case .bottomRight:
            return CGRect(x: original.minX, y: original.minY, width: max(minW, pt.x - original.minX), height: max(minH, pt.y - original.minY))
        }
    }

    // MARK: - Drawing

    private func drawGrid(in context: inout GraphicsContext, size: CGSize) {
        let baseStep = max(12, controller.document.canvas.gridSize * activeZoom)
        let step = baseStep < 10 ? baseStep * 2 : baseStep
        var ox = activePanX.truncatingRemainder(dividingBy: step)
        var oy = activePanY.truncatingRemainder(dividingBy: step)
        if ox < 0 { ox += step }
        if oy < 0 { oy += step }
        // Subtle drafting dot grid inspired by design.html, calibrated for both light and dark palettes.
        let dotColor = theme.fgSubtleColor.opacity(theme.isDark ? 0.22 : 0.28)
        let diameter: CGFloat = 1.6
        let radius = diameter * 0.5
        var x = ox
        while x < size.width {
            var y = oy
            while y < size.height {
                let rect = CGRect(x: x - radius, y: y - radius, width: diameter, height: diameter)
                context.fill(Path(ellipseIn: rect), with: .color(dotColor))
                y += step
            }
            x += step
        }
    }

    private func drawEdges(in context: inout GraphicsContext) {
        let z = activeZoom
        for edge in controller.document.edges {
            guard let cgPath = DiagramGeometry.path(for: edge, in: controller.document.nodes),
                  let ep = DiagramGeometry.resolvedEndpoints(for: edge, in: controller.document.nodes) else { continue }
            var t = CGAffineTransform(translationX: activePanX, y: activePanY)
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

            if !edge.label.isEmpty, let mid = DiagramGeometry.edgeMidpoint(for: edge, in: controller.document.nodes) {
                let startScreen = screenPoint(ep.start)
                let endScreen = screenPoint(ep.end)
                let midScreen = screenPoint(mid)
                let labelText = Text(edge.label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.fgOnBg1Color)
                let resolvedLabel = context.resolve(labelText)
                let measured = resolvedLabel.measure(in: CGSize(width: 240, height: 30))
                let bgSize = CGSize(
                    width: max(32, ceil(measured.width) + 12),
                    height: max(20, ceil(measured.height) + 6)
                )
                let labelCenter = DiagramEditorController.edgeLabelCenter(
                    start: startScreen,
                    end: endScreen,
                    midpoint: midScreen,
                    labelSize: bgSize,
                    hasStartArrow: edge.startArrow != .none,
                    hasEndArrow: edge.endArrow != .none
                )
                let bgRect = CGRect(
                    x: labelCenter.x - bgSize.width * 0.5,
                    y: labelCenter.y - bgSize.height * 0.5,
                    width: bgSize.width,
                    height: bgSize.height
                )
                context.fill(Path(roundedRect: bgRect, cornerRadius: 5), with: .color(theme.bg1Color))
                context.stroke(Path(roundedRect: bgRect, cornerRadius: 5), with: .color(theme.cardBorderColor), lineWidth: 1)
                context.draw(resolvedLabel, at: labelCenter)
            }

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
        }
    }

    private func drawPendingEdge(in context: inout GraphicsContext) {
        guard let startEP = controller.pendingEdgeStart,
              let cursorW = controller.pendingEdgeCursor else { return }
        let tempEdge = DiagramEdge(style: controller.activeTool == .line ? .straight : .curved, start: startEP, end: .free(x: Double(cursorW.x), y: Double(cursorW.y)))
        guard let cgPath = DiagramGeometry.path(for: tempEdge, in: controller.document.nodes) else { return }
        let z = activeZoom
        var t = CGAffineTransform(translationX: activePanX, y: activePanY)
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
        let z = activeZoom
        let sorted = controller.document.nodes.sorted { $0.zIndex < $1.zIndex }
        for node in sorted {
            let origin = screenPoint(node.frame.origin)
            let rect = CGRect(x: origin.x, y: origin.y, width: node.width * z, height: node.height * z)
            let isSelected = controller.selectedNodeIDs.contains(node.id)
            let fill = node.fillColor.fillColor(in: theme, subtle: true)
            let stroke = isSelected ? theme.accentColor : node.strokeColor.strokeColor(in: theme)
            let lw = CGFloat(node.strokeWidth * (isSelected ? 1.6 : 1.0))

            if node.kind == .linkedNote {
                drawLinkedNoteNode(node, in: &context, rect: rect, zoom: z, isSelected: isSelected)
                continue
            }

            if node.kind == .frame {
                drawFrameNode(node, in: &context, rect: rect, zoom: z, stroke: stroke, lineWidth: lw)
                continue
            }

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
            case .text, .frame, .linkedNote:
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
                let worldBounds = DiagramGeometry.nodeTextBounds(for: node)
                let textOrigin = screenPoint(worldBounds.origin)
                let textRect = CGRect(
                    x: textOrigin.x,
                    y: textOrigin.y,
                    width: max(12, worldBounds.width * z),
                    height: max(12, worldBounds.height * z)
                )
                let text = Text(node.text)
                    .font(.system(size: max(9, node.fontSize * z), weight: .medium))
                    .foregroundStyle(theme.fgOnBgColor)
                let resolved = context.resolve(text)
                let measured = resolved.measure(in: CGSize(width: textRect.width, height: textRect.height))
                let drawH = min(textRect.height, measured.height)
                let drawRect = CGRect(
                    x: textRect.minX,
                    y: textRect.midY - drawH * 0.5,
                    width: textRect.width,
                    height: drawH
                )
                context.drawLayer { layer in
                    layer.clip(to: Path(textRect))
                    layer.draw(resolved, in: drawRect)
                }
            }
        }
    }

    private func drawFrameNode(
        _ node: DiagramNode,
        in context: inout GraphicsContext,
        rect: CGRect,
        zoom z: Double,
        stroke: Color,
        lineWidth: CGFloat
    ) {
        let radius = max(6, CGFloat(12 * z))
        let path = Path(roundedRect: rect, cornerRadius: radius)
        context.fill(path, with: .color(stroke.opacity(theme.isDark ? 0.08 : 0.06)))
        context.stroke(
            path,
            with: .color(stroke.opacity(0.75)),
            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round, dash: [7, 5])
        )

        if !node.text.isEmpty && controller.editingNodeID != node.id {
            let labelFontSize = max(9.5, min(14, CGFloat((node.fontSize - 1) * z)))
            let labelText = Text(node.text)
                .font(.system(size: labelFontSize, weight: .semibold))
                .foregroundStyle(stroke)
            let resolved = context.resolve(labelText)
            let maxLabelW = max(24, rect.width - CGFloat(24 * z))
            let measured = resolved.measure(in: CGSize(width: maxLabelW, height: labelFontSize * 1.6))
            let pillPadX = max(5, CGFloat(7 * z))
            let pillPadY = max(2, CGFloat(3 * z))
            let pillRect = CGRect(
                x: rect.minX + max(8, CGFloat(10 * z)),
                y: rect.minY + max(6, CGFloat(8 * z)),
                width: min(maxLabelW, measured.width + pillPadX * 2),
                height: measured.height + pillPadY * 2
            )
            context.fill(
                Path(roundedRect: pillRect, cornerRadius: max(4, CGFloat(5 * z))),
                with: .color(theme.bg1Color.opacity(0.92))
            )
            let textDrawRect = CGRect(
                x: pillRect.minX + pillPadX,
                y: pillRect.minY + pillPadY,
                width: max(12, pillRect.width - pillPadX * 2),
                height: measured.height
            )
            context.draw(resolved, in: textDrawRect)
        }
    }

    private func drawLinkedNoteNode(
        _ node: DiagramNode,
        in context: inout GraphicsContext,
        rect: CGRect,
        zoom z: Double,
        isSelected: Bool
    ) {
        let preview = controller.preview(for: node)
        let isBroken = preview?.status == .missing || preview?.status == .invalidLink
        let cornerRadius = max(6, CGFloat(10 * z))
        let cardPath = Path(roundedRect: rect, cornerRadius: cornerRadius)

        let cardSurface = allowsScrollWheelPan ? theme.bg1Color : theme.bgColor
        let accentColor = isBroken
            ? theme.statusForegroundColor(for: .orange)
            : node.strokeColor.strokeColor(in: theme)
        let borderColor = isSelected ? theme.accentColor : (isBroken ? accentColor.opacity(0.65) : theme.cardBorderColor)
        let borderWidth: CGFloat = isSelected ? 1.8 : 1.0

        context.fill(cardPath, with: .color(cardSurface))

        context.drawLayer { layer in
            layer.clip(to: cardPath)

            // Top semantic accent bar
            let barHeight = max(2.5, CGFloat(3.5 * z))
            layer.fill(
                Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: barHeight)),
                with: .color(accentColor)
            )

            let padX = max(8, CGFloat(12 * z))
            let padTop = barHeight + max(6, CGFloat(9 * z))
            let contentWidth = max(20, rect.width - padX * 2)

            // Title row
            let displayTitle: String = {
                let custom = node.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !custom.isEmpty { return custom }
                if let preview { return preview.title }
                if let path = node.linkedNotePath { return DiagramNoteLink.displayTitle(for: path) }
                return "Linked Note"
            }()

            let titleFontSize = max(9.5, min(16, CGFloat(node.fontSize * z)))
            let titleText = Text(displayTitle)
                .font(.system(size: titleFontSize, weight: .semibold))
                .foregroundStyle(allowsScrollWheelPan ? theme.fgOnBg1Color : theme.fgOnBgColor)
            let resolvedTitle = layer.resolve(titleText)
            let titleRect = CGRect(
                x: rect.minX + padX,
                y: rect.minY + padTop,
                width: max(20, contentWidth - (rect.width >= 130 ? 42 : 0)),
                height: titleFontSize * 1.45
            )
            layer.draw(resolvedTitle, in: titleRect)

            var cursorY = titleRect.maxY + max(1.5, CGFloat(2 * z))

            // Book / Chapter breadcrumb
            if let loc = preview?.locationSummary, rect.height >= 64 {
                let subFont = max(8, min(11.5, CGFloat(10 * z)))
                let subText = Text(loc)
                    .font(.system(size: subFont, weight: .medium))
                    .foregroundStyle(theme.fgSubtleColor)
                let subRect = CGRect(x: rect.minX + padX, y: cursorY, width: contentWidth, height: subFont * 1.35)
                layer.draw(layer.resolve(subText), in: subRect)
                cursorY = subRect.maxY + max(4, CGFloat(5 * z))
            } else {
                cursorY += max(3, CGFloat(4 * z))
            }

            // Hairline rule & live excerpt preview
            if rect.height >= 76 && z >= 0.42 {
                layer.fill(
                    Path(CGRect(x: rect.minX + padX, y: cursorY, width: contentWidth, height: 1)),
                    with: .color(theme.subtleDividerColor)
                )
                cursorY += max(4, CGFloat(6 * z))

                let footerReserve: CGFloat = (preview?.checklistTotal ?? 0) > 0 && rect.height >= 106 ? max(16, CGFloat(20 * z)) : max(6, CGFloat(8 * z))
                let availableH = rect.maxY - cursorY - footerReserve

                if availableH >= 12 {
                    let bodyFont = max(8.5, min(12.5, CGFloat(11 * z)))
                    let bodyString: String
                    let bodyColor: Color
                    switch preview?.status {
                    case .resolved:
                        if let lines = preview?.excerptLines, !lines.isEmpty {
                            bodyString = lines.joined(separator: "\n")
                            bodyColor = theme.fgMutedColor
                        } else {
                            bodyString = "Empty note"
                            bodyColor = theme.fgSubtleColor
                        }
                    case .missing:
                        bodyString = "Linked note not found in library"
                        bodyColor = theme.statusForegroundColor(for: .orange)
                    case .invalidLink:
                        bodyString = "Invalid link outside library"
                        bodyColor = theme.statusForegroundColor(for: .red)
                    case nil:
                        bodyString = "No linked note"
                        bodyColor = theme.fgSubtleColor
                    }

                    let bodyText = Text(bodyString)
                        .font(.system(size: bodyFont, weight: .regular))
                        .foregroundStyle(bodyColor)
                    let bodyRect = CGRect(x: rect.minX + padX, y: cursorY, width: contentWidth, height: availableH)
                    layer.draw(layer.resolve(bodyText), in: bodyRect)
                }

                // Subtle checklist progress footer
                if let preview, preview.status == .resolved, preview.checklistTotal > 0, rect.height >= 106 {
                    let footerFont = max(8, min(11, CGFloat(9.5 * z)))
                    let allDone = preview.checklistCompleted == preview.checklistTotal
                    let footerColor = allDone ? theme.statusForegroundColor(for: .green) : theme.fgSubtleColor
                    let footerText = Text("✓ \(preview.checklistCompleted)/\(preview.checklistTotal) tasks")
                        .font(.system(size: footerFont, weight: .medium).monospacedDigit())
                        .foregroundStyle(footerColor)
                    let footerRect = CGRect(
                        x: rect.minX + padX,
                        y: rect.maxY - footerReserve + 2,
                        width: contentWidth,
                        height: footerFont * 1.4
                    )
                    layer.draw(layer.resolve(footerText), in: footerRect)
                }
            }
        }

        context.stroke(cardPath, with: .color(borderColor), lineWidth: borderWidth)
    }

    private func drawSelectionAndPorts(in context: inout GraphicsContext) {
        let z = activeZoom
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
            width: rect.width * activeZoom,
            height: rect.height * activeZoom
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
