import AppKit
import CoreGraphics
import Foundation
import NotesCore
import Observation

public enum DiagramTool: String, CaseIterable, Equatable, Sendable {
    case select
    case rect
    case roundedRect
    case ellipse
    case diamond
    case note
    case text
    case line
    case connector

    public var displayName: String {
        switch self {
        case .select: return "Select"
        case .rect: return "Rectangle"
        case .roundedRect: return "Rounded Box"
        case .ellipse: return "Ellipse"
        case .diamond: return "Diamond"
        case .note: return "Note"
        case .text: return "Text"
        case .line: return "Line"
        case .connector: return "Connector"
        }
    }

    public var shortcut: String {
        switch self {
        case .select: return "V"
        case .rect: return "R"
        case .roundedRect: return "U"
        case .ellipse: return "O"
        case .diamond: return "D"
        case .note: return "N"
        case .text: return "T"
        case .line: return "L"
        case .connector: return "C"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .rect: return "rectangle"
        case .roundedRect: return "rectangle.roundedtop"
        case .ellipse: return "circle"
        case .diamond: return "diamond"
        case .note: return "note.text"
        case .text: return "textformat"
        case .line: return "line.diagonal"
        case .connector: return "arrow.up.right"
        }
    }

    public var nodeKind: DiagramNodeKind? {
        switch self {
        case .rect: return .rect
        case .roundedRect: return .roundedRect
        case .ellipse: return .ellipse
        case .diamond: return .diamond
        case .note: return .note
        case .text: return .text
        case .select, .line, .connector: return nil
        }
    }
}

public enum DiagramResizeHandle: CaseIterable, Equatable, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight
}

@MainActor
@Observable
public final class DiagramEditorController {
    public let fileURL: URL
    public var document: DiagramDocument
    public var loadError: String?
    public var saveError: String?
    public var isMissingFile: Bool = false
    @ObservationIgnored public var onError: ((String) -> Void)?

    public var selectedNodeIDs: Set<String> = []
    public var selectedEdgeID: String?
    public var activeTool: DiagramTool = .select
    public var editingNodeID: String?
    public var editingEdgeID: String?
    public var editingTextDraft: String = ""

    public var hoveredPort: (nodeId: String, port: DiagramPort, point: CGPoint)?
    public var hoveredNodeID: String?
    public var pendingEdgeStart: DiagramEndpoint?
    public var pendingEdgeCursor: CGPoint?
    public var marqueeRect: CGRect?
    public var inspectorVisible: Bool = true
    public var cardHeight: CGFloat = 340

    @ObservationIgnored public let undoStack: DiagramUndoStack
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    public init(fileURL: URL, fallbackTitle: String) {
        self.fileURL = fileURL
        let fm = FileManager.default
        if !fm.fileExists(atPath: fileURL.path) {
            let empty = DiagramDocument.empty(id: NotesLibraryStore.slugify(fallbackTitle), title: fallbackTitle)
            self.document = empty
            self.undoStack = DiagramUndoStack(initial: empty)
            self.isMissingFile = true
            self.loadError = "Diagram file not found on disk."
            return
        }
        do {
            let loaded = try DiagramDocument.load(from: fileURL)
            self.document = loaded
            self.undoStack = DiagramUndoStack(initial: loaded)
        } catch {
            let fallback = DiagramDocument.empty(id: NotesLibraryStore.slugify(fallbackTitle), title: fallbackTitle)
            self.document = fallback
            self.undoStack = DiagramUndoStack(initial: fallback)
            self.loadError = error.localizedDescription
        }
    }

    public func reloadFromDisk() {
        do {
            let loaded = try DiagramDocument.load(from: fileURL)
            document = loaded
            undoStack.reset(to: loaded)
            loadError = nil
            isMissingFile = false
        } catch {
            loadError = error.localizedDescription
        }
    }

    public func recreateMissingFile(title: String) {
        let fresh = DiagramDocument.empty(id: NotesLibraryStore.slugify(title), title: title)
        do {
            try fresh.save(to: fileURL)
            document = fresh
            undoStack.reset(to: fresh)
            loadError = nil
            saveError = nil
            isMissingFile = false
        } catch {
            loadError = error.localizedDescription
            onError?(error.localizedDescription)
        }
    }

    // MARK: - Selection Helpers

    public var selectedNode: DiagramNode? {
        guard selectedNodeIDs.count == 1, let id = selectedNodeIDs.first else { return nil }
        return document.nodes.first(where: { $0.id == id })
    }

    public var selectedEdge: DiagramEdge? {
        guard let id = selectedEdgeID else { return nil }
        return document.edges.first(where: { $0.id == id })
    }

    public func clearSelection() {
        selectedNodeIDs.removeAll()
        selectedEdgeID = nil
    }

    // MARK: - Mutations

    @discardableResult
    public func addNode(kind: DiagramNodeKind, at center: CGPoint, text: String = "") -> DiagramNode {
        var next = document
        let defaultSize: CGSize = {
            switch kind {
            case .rect, .roundedRect: return CGSize(width: 140, height: 60)
            case .ellipse: return CGSize(width: 120, height: 68)
            case .diamond: return CGSize(width: 112, height: 84)
            case .note: return CGSize(width: 150, height: 86)
            case .text: return CGSize(width: 120, height: 32)
            }
        }()
        let x = DiagramGeometry.snap(Double(center.x - defaultSize.width * 0.5), gridSize: next.canvas.gridSize, enabled: next.canvas.snapToGrid)
        let y = DiagramGeometry.snap(Double(center.y - defaultSize.height * 0.5), gridSize: next.canvas.gridSize, enabled: next.canvas.snapToGrid)
        let maxZ = next.nodes.map(\.zIndex).max() ?? -1
        let strokeColor: NotesDiagramColor = {
            switch kind {
            case .roundedRect: return .blue
            case .rect: return .aqua
            case .ellipse: return .green
            case .diamond: return .orange
            case .note: return .yellow
            case .text: return .neutral
            }
        }()
        let node = DiagramNode(
            kind: kind,
            x: x,
            y: y,
            width: Double(defaultSize.width),
            height: Double(defaultSize.height),
            text: text.isEmpty && kind != .text ? kind.displayName : text,
            fillColor: kind == .text ? .surface : strokeColor,
            strokeColor: strokeColor,
            zIndex: maxZ + 1
        )
        next.nodes.append(node)
        commit(next)
        selectedNodeIDs = [node.id]
        selectedEdgeID = nil
        return node
    }

    @discardableResult
    public func addEdge(
        from start: DiagramEndpoint,
        to end: DiagramEndpoint,
        style: DiagramEdgeStyle = .curved,
        endArrow: DiagramArrowHead = .arrow
    ) -> DiagramEdge {
        var next = document
        let edge = DiagramEdge(style: style, start: start, end: end, endArrow: endArrow)
        next.edges.append(edge)
        commit(next)
        selectedEdgeID = edge.id
        selectedNodeIDs.removeAll()
        return edge
    }

    public func moveSelectedNodes(by delta: CGSize) {
        guard !selectedNodeIDs.isEmpty else { return }
        var next = document
        for i in next.nodes.indices where selectedNodeIDs.contains(next.nodes[i].id) {
            next.nodes[i].x = DiagramGeometry.snap(next.nodes[i].x + Double(delta.width), gridSize: next.canvas.gridSize, enabled: next.canvas.snapToGrid)
            next.nodes[i].y = DiagramGeometry.snap(next.nodes[i].y + Double(delta.height), gridSize: next.canvas.gridSize, enabled: next.canvas.snapToGrid)
        }
        commit(next)
    }

    public func moveSelectedNodesLive(origins: [String: CGPoint], delta: CGSize) {
        for i in document.nodes.indices where selectedNodeIDs.contains(document.nodes[i].id) {
            guard let origin = origins[document.nodes[i].id] else { continue }
            document.nodes[i].x = DiagramGeometry.snap(Double(origin.x + delta.width), gridSize: document.canvas.gridSize, enabled: document.canvas.snapToGrid)
            document.nodes[i].y = DiagramGeometry.snap(Double(origin.y + delta.height), gridSize: document.canvas.gridSize, enabled: document.canvas.snapToGrid)
        }
    }

    public func finalizeNodeMove(snapshotBeforeDrag: DiagramDocument) {
        guard document != snapshotBeforeDrag else { return }
        undoStack.record(document)
        scheduleSave()
    }

    public func resizeNode(id: String, frame: CGRect, recordUndo: Bool) {
        guard let idx = document.nodes.firstIndex(where: { $0.id == id }) else { return }
        var next = document
        next.nodes[idx].x = DiagramGeometry.snap(Double(frame.minX), gridSize: next.canvas.gridSize, enabled: next.canvas.snapToGrid)
        next.nodes[idx].y = DiagramGeometry.snap(Double(frame.minY), gridSize: next.canvas.gridSize, enabled: next.canvas.snapToGrid)
        next.nodes[idx].width = max(36, DiagramGeometry.snap(Double(frame.width), gridSize: next.canvas.gridSize, enabled: next.canvas.snapToGrid))
        next.nodes[idx].height = max(28, DiagramGeometry.snap(Double(frame.height), gridSize: next.canvas.gridSize, enabled: next.canvas.snapToGrid))
        if recordUndo {
            commit(next)
        } else {
            document = next
        }
    }

    public func updateNode(_ id: String, mutate: (inout DiagramNode) -> Void) {
        guard let idx = document.nodes.firstIndex(where: { $0.id == id }) else { return }
        var next = document
        mutate(&next.nodes[idx])
        commit(next)
    }

    public func updateEdge(_ id: String, mutate: (inout DiagramEdge) -> Void) {
        guard let idx = document.edges.firstIndex(where: { $0.id == id }) else { return }
        var next = document
        mutate(&next.edges[idx])
        commit(next)
    }

    public func startEditingNode(_ node: DiagramNode) {
        editingNodeID = node.id
        editingEdgeID = nil
        editingTextDraft = node.text
    }

    public func startEditingEdge(_ edge: DiagramEdge) {
        editingEdgeID = edge.id
        editingNodeID = nil
        editingTextDraft = edge.label
    }

    public func commitTextEdit() {
        if let nodeID = editingNodeID {
            let text = editingTextDraft
            editingNodeID = nil
            updateNode(nodeID) { $0.text = text }
        } else if let edgeID = editingEdgeID {
            let label = editingTextDraft
            editingEdgeID = nil
            updateEdge(edgeID) { $0.label = label }
        }
    }

    public func duplicateSelection() {
        guard !selectedNodeIDs.isEmpty else { return }
        var next = document
        var newIDs: Set<String> = []
        let maxZ = next.nodes.map(\.zIndex).max() ?? 0
        for (offset, node) in document.nodes.filter({ selectedNodeIDs.contains($0.id) }).enumerated() {
            var copy = node
            copy.id = UUID().uuidString
            copy.x += 28
            copy.y += 28
            copy.zIndex = maxZ + 1 + offset
            next.nodes.append(copy)
            newIDs.insert(copy.id)
        }
        commit(next)
        selectedNodeIDs = newIDs
        selectedEdgeID = nil
    }

    public func deleteSelection() {
        var next = document
        var changed = false
        if !selectedNodeIDs.isEmpty {
            let removed = selectedNodeIDs
            next.nodes.removeAll { removed.contains($0.id) }
            next.edges.removeAll { edge in
                if case let .nodePort(id, _) = edge.start, removed.contains(id) { return true }
                if case let .nodePort(id, _) = edge.end, removed.contains(id) { return true }
                return false
            }
            selectedNodeIDs.removeAll()
            changed = true
        }
        if let edgeID = selectedEdgeID {
            next.edges.removeAll { $0.id == edgeID }
            selectedEdgeID = nil
            changed = true
        }
        if changed { commit(next) }
    }

    public func bringForward() {
        guard let id = selectedNodeIDs.first, let idx = document.nodes.firstIndex(where: { $0.id == id }) else { return }
        var next = document
        let maxZ = next.nodes.map(\.zIndex).max() ?? 0
        next.nodes[idx].zIndex = maxZ + 1
        commit(next)
    }

    public func sendBackward() {
        guard let id = selectedNodeIDs.first, let idx = document.nodes.firstIndex(where: { $0.id == id }) else { return }
        var next = document
        let minZ = next.nodes.map(\.zIndex).min() ?? 0
        next.nodes[idx].zIndex = minZ - 1
        commit(next)
    }

    public func toggleSnapToGrid() {
        document.canvas.snapToGrid.toggle()
        scheduleSave()
    }

    // MARK: - Viewport

    public func zoom(by factor: Double) {
        let clamped = max(0.25, min(3.0, document.canvas.zoom * factor))
        document.canvas.zoom = clamped
        scheduleSave()
    }

    public func resetZoom() {
        document.canvas.zoom = 1.0
        document.canvas.panX = 0
        document.canvas.panY = 0
        scheduleSave()
    }

    public func fitToContent(viewportSize: CGSize, persist: Bool = true) {
        guard !document.nodes.isEmpty || !document.edges.isEmpty else {
            if persist {
                resetZoom()
            } else {
                document.canvas.zoom = 1.0
                document.canvas.panX = 0
                document.canvas.panY = 0
            }
            return
        }
        let bounds = DiagramGeometry.contentBounds(of: document)
        let vw = max(120, Double(viewportSize.width))
        let vh = max(120, Double(viewportSize.height))
        let scaleX = vw / max(1, Double(bounds.width))
        let scaleY = vh / max(1, Double(bounds.height))
        let zoom = max(0.25, min(1.2, min(scaleX, scaleY)))
        document.canvas.zoom = zoom
        document.canvas.panX = vw * 0.5 - Double(bounds.midX) * zoom
        document.canvas.panY = vh * 0.5 - Double(bounds.midY) * zoom
        if persist { scheduleSave() }
    }

    // MARK: - Undo / Redo & Persistence

    public func undo() {
        guard let prev = undoStack.undo(current: document) else { return }
        document = prev
        selectedNodeIDs = selectedNodeIDs.intersection(Set(prev.nodes.map(\.id)))
        if let eid = selectedEdgeID, !prev.edges.contains(where: { $0.id == eid }) {
            selectedEdgeID = nil
        }
        scheduleSave()
    }

    public func redo() {
        guard let next = undoStack.redo(current: document) else { return }
        document = next
        selectedNodeIDs = selectedNodeIDs.intersection(Set(next.nodes.map(\.id)))
        if let eid = selectedEdgeID, !next.edges.contains(where: { $0.id == eid }) {
            selectedEdgeID = nil
        }
        scheduleSave()
    }

    public func commit(_ next: DiagramDocument) {
        guard next != document else { return }
        undoStack.record(next)
        document = next
        scheduleSave()
    }

    public func scheduleSave() {
        guard loadError == nil else { return }
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self?.saveImmediately()
        }
    }

    public func flushPendingEdits() {
        if editingNodeID != nil || editingEdgeID != nil {
            commitTextEdit()
        }
        saveImmediately()
    }

    public func saveImmediately() {
        saveTask?.cancel()
        saveTask = nil
        guard loadError == nil else { return }
        do {
            try document.save(to: fileURL)
            saveError = nil
        } catch {
            saveError = error.localizedDescription
            onError?(error.localizedDescription)
        }
    }

    public func exportSVG(palette: NotesThemePalette) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.svg]
        panel.nameFieldStringValue = "\(NotesLibraryStore.slugify(document.title)).svg"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let svg = DiagramSVGExporter.exportSVG(document: document, palette: palette)
        do {
            try Data(svg.utf8).write(to: url, options: .atomic)
            saveError = nil
        } catch {
            saveError = error.localizedDescription
            onError?(error.localizedDescription)
        }
    }
}
