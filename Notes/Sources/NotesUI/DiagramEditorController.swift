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
    case frame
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
        case .frame: return "Frame"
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
        case .frame: return "F"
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
        case .frame: return "rectangle.dashed"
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
        case .frame: return .frame
        case .select, .line, .connector: return nil
        }
    }
}

public enum DiagramResizeHandle: CaseIterable, Equatable, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight
}

public struct DiagramViewportTransform: Equatable, Sendable {
    public var panX: Double
    public var panY: Double
    public var zoom: Double

    public init(panX: Double, panY: Double, zoom: Double) {
        self.panX = panX
        self.panY = panY
        self.zoom = zoom
    }
}

@MainActor
@Observable
public final class DiagramEditorController {
    public let fileURL: URL
    public let libraryRootURL: URL?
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
    public var manualCardHeight: CGFloat?
    /// Non-persisted display transform used for inline auto-fit previews.
    /// Never serialized to `.diagram.json` and never alters `document.canvas`.
    public var previewViewport: DiagramViewportTransform?

    /// Live, in-memory previews for `.linkedNote` nodes keyed by safe relative path.
    /// Never serialized to `.diagram.json`.
    public var linkedNotePreviews: [String: DiagramLinkedNotePreview] = [:]
    public var returnStack: DiagramReturnStack = DiagramReturnStack()

    @ObservationIgnored public let undoStack: DiagramUndoStack
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var hasPendingSave: Bool = false

    public init(fileURL: URL, fallbackTitle: String, libraryRootURL: URL? = nil) {
        self.fileURL = fileURL
        self.libraryRootURL = libraryRootURL?.standardizedFileURL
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
            self.refreshLinkedNotePreviews()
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
            saveTask?.cancel()
            saveTask = nil
            hasPendingSave = false
            document = loaded
            undoStack.reset(to: loaded)
            loadError = nil
            isMissingFile = false
            refreshLinkedNotePreviews()
        } catch {
            loadError = error.localizedDescription
        }
    }

    public func recreateMissingFile(title: String) {
        let fresh = DiagramDocument.empty(id: NotesLibraryStore.slugify(title), title: title)
        do {
            try fresh.save(to: fileURL)
            saveTask?.cancel()
            saveTask = nil
            hasPendingSave = false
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
            case .frame: return CGSize(width: 360, height: 224)
            case .linkedNote: return CGSize(width: 224, height: 124)
            }
        }()
        let x = DiagramGeometry.snap(Double(center.x - defaultSize.width * 0.5), gridSize: next.canvas.gridSize, enabled: next.canvas.snapToGrid)
        let y = DiagramGeometry.snap(Double(center.y - defaultSize.height * 0.5), gridSize: next.canvas.gridSize, enabled: next.canvas.snapToGrid)
        let maxZ = next.nodes.map(\.zIndex).max() ?? -1
        let minZ = next.nodes.map(\.zIndex).min() ?? 0
        let strokeColor: NotesDiagramColor = {
            switch kind {
            case .roundedRect: return .blue
            case .rect: return .aqua
            case .ellipse: return .green
            case .diamond: return .orange
            case .note: return .yellow
            case .text: return .neutral
            case .frame: return .blue
            case .linkedNote: return .blue
            }
        }()
        let node = DiagramNode(
            kind: kind,
            x: x,
            y: y,
            width: Double(defaultSize.width),
            height: Double(defaultSize.height),
            text: text.isEmpty && kind != .text && kind != .linkedNote ? kind.displayName : text,
            fillColor: (kind == .text || kind == .linkedNote || kind == .frame) ? .surface : strokeColor,
            strokeColor: strokeColor,
            zIndex: kind == .frame ? (minZ - 1) : (maxZ + 1)
        )
        next.nodes.append(node)
        commit(next)
        selectedNodeIDs = [node.id]
        selectedEdgeID = nil
        return node
    }

    // MARK: - Linked Notes & Templates

    public var linkedNotePathsInDocument: Set<String> {
        Set(document.nodes.compactMap { $0.kind == .linkedNote ? $0.linkedNotePath : nil })
    }

    public func refreshLinkedNotePreviews() {
        var next: [String: DiagramLinkedNotePreview] = [:]
        for node in document.nodes where node.kind == .linkedNote {
            guard let path = node.linkedNotePath else { continue }
            if next[path] != nil { continue }
            if let root = libraryRootURL {
                next[path] = DiagramNoteLink.loadPreview(relativePath: path, in: root)
            } else if DiagramNoteLink.isSafeRelativePath(path) {
                let loc = DiagramNoteLink.locationComponents(for: path)
                next[path] = DiagramLinkedNotePreview(
                    relativePath: path,
                    status: .missing,
                    title: DiagramNoteLink.displayTitle(for: path),
                    bookName: loc?.book,
                    chapterName: loc?.chapter
                )
            } else {
                next[path] = DiagramLinkedNotePreview(
                    relativePath: path,
                    status: .invalidLink,
                    title: DiagramNoteLink.displayTitle(for: path)
                )
            }
        }
        linkedNotePreviews = next
    }

    public func preview(for node: DiagramNode) -> DiagramLinkedNotePreview? {
        guard node.kind == .linkedNote, let path = node.linkedNotePath else { return nil }
        if let cached = linkedNotePreviews[path] {
            return cached
        }
        if let root = libraryRootURL {
            return DiagramNoteLink.loadPreview(relativePath: path, in: root)
        }
        let loc = DiagramNoteLink.locationComponents(for: path)
        return DiagramLinkedNotePreview(
            relativePath: path,
            status: DiagramNoteLink.isSafeRelativePath(path) ? .missing : .invalidLink,
            title: DiagramNoteLink.displayTitle(for: path),
            bookName: loc?.book,
            chapterName: loc?.chapter
        )
    }

    /// Inserts a linked note card referencing a safe library-relative `.md` path.
    /// Stores only the relative link in `.diagram.json` — never copies private note content.
    @discardableResult
    public func addLinkedNoteNode(relativePath: String, at center: CGPoint? = nil) -> DiagramNode? {
        guard DiagramNoteLink.isSafeRelativePath(relativePath) else { return nil }
        if let root = libraryRootURL,
           DiagramNoteLink.resolveURL(relativePath: relativePath, in: root, requireExists: true) == nil {
            return nil
        }

        var next = document
        let cardSize = CGSize(width: 224, height: 124)
        let origin: CGPoint
        if let center {
            let x = DiagramGeometry.snap(Double(center.x - cardSize.width * 0.5), gridSize: next.canvas.gridSize, enabled: next.canvas.snapToGrid)
            let y = DiagramGeometry.snap(Double(center.y - cardSize.height * 0.5), gridSize: next.canvas.gridSize, enabled: next.canvas.snapToGrid)
            origin = CGPoint(x: x, y: y)
        } else {
            origin = DiagramGeometry.suggestedAppendOrigin(in: next)
        }

        let maxZ = next.nodes.map(\.zIndex).max() ?? -1
        let node = DiagramNode(
            kind: .linkedNote,
            x: Double(origin.x),
            y: Double(origin.y),
            width: Double(cardSize.width),
            height: Double(cardSize.height),
            text: "",
            fillColor: .surface,
            strokeColor: .blue,
            strokeWidth: 1.5,
            fontSize: 13,
            zIndex: maxZ + 1,
            linkedNotePath: relativePath
        )
        next.nodes.append(node)
        commit(next)
        selectedNodeIDs = [node.id]
        selectedEdgeID = nil
        refreshLinkedNotePreviews()
        return node
    }

    @discardableResult
    public func addLinkedNoteNode(targetURL: URL, at center: CGPoint? = nil) -> DiagramNode? {
        guard let root = libraryRootURL,
              let rel = DiagramNoteLink.makeRelativePath(for: targetURL, libraryRoot: root) else {
            return nil
        }
        return addLinkedNoteNode(relativePath: rel, at: center)
    }

    @discardableResult
    public func relinkNode(id: String, toRelativePath relativePath: String) -> Bool {
        guard DiagramNoteLink.isSafeRelativePath(relativePath) else { return false }
        if let root = libraryRootURL,
           DiagramNoteLink.resolveURL(relativePath: relativePath, in: root, requireExists: true) == nil {
            return false
        }
        guard let idx = document.nodes.firstIndex(where: { $0.id == id }) else { return false }
        var next = document
        next.nodes[idx].kind = .linkedNote
        next.nodes[idx].linkedNotePath = relativePath
        commit(next)
        refreshLinkedNotePreviews()
        return true
    }

    public func applyTemplate(
        _ template: DiagramTemplate,
        mode: DiagramTemplateInsertMode,
        viewportSize: CGSize? = nil
    ) {
        var next = document
        let origin: CGPoint
        let baseZ: Int
        switch mode {
        case .replace:
            origin = CGPoint(x: 64, y: 64)
            baseZ = 0
            next.nodes = []
            next.edges = []
        case .append:
            origin = DiagramGeometry.suggestedAppendOrigin(in: next)
            baseZ = (next.nodes.map(\.zIndex).max() ?? -1) + 1
        }

        let built = template.instantiate(at: origin, baseZIndex: baseZ)
        next.nodes.append(contentsOf: built.nodes)
        next.edges.append(contentsOf: built.edges)
        commit(next)
        selectedEdgeID = nil
        selectedNodeIDs = mode == .append ? Set(built.nodes.map(\.id)) : []
        refreshLinkedNotePreviews()
        if mode == .replace, let viewportSize {
            fitToContent(viewportSize: viewportSize, persist: true)
        }
    }

    public func updateTitle(_ newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != document.title else { return }
        var next = document
        next.title = trimmed
        commit(next)
    }

    public func worldCenter(for viewportSize: CGSize) -> CGPoint {
        let z = max(0.01, previewViewport?.zoom ?? document.canvas.zoom)
        let px = previewViewport?.panX ?? document.canvas.panX
        let py = previewViewport?.panY ?? document.canvas.panY
        return CGPoint(
            x: (Double(viewportSize.width) * 0.5 - px) / z,
            y: (Double(viewportSize.height) * 0.5 - py) / z
        )
    }

    public func pushReturnFrame(forOpenedRelativePath relativePath: String) {
        let frame = DiagramReturnFrame(
            diagramURL: fileURL,
            diagramTitle: document.title,
            canvasState: document.canvas,
            selectedNodeIDs: selectedNodeIDs,
            openedRelativePath: relativePath
        )
        returnStack.push(frame)
    }

    @discardableResult
    public func popReturnFrame() -> DiagramReturnFrame? {
        guard let frame = returnStack.pop() else { return nil }
        document.canvas = frame.canvasState
        selectedNodeIDs = frame.selectedNodeIDs.intersection(Set(document.nodes.map(\.id)))
        refreshLinkedNotePreviews()
        return frame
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

    public func expandedMoveNodeIDs(for ids: Set<String>) -> Set<String> {
        var expanded = ids
        for node in document.nodes where ids.contains(node.id) && node.kind == .frame {
            expanded.formUnion(DiagramGeometry.containedChildNodeIDs(inside: node, among: document.nodes))
        }
        return expanded
    }

    public func moveSelectedNodes(by delta: CGSize) {
        guard !selectedNodeIDs.isEmpty else { return }
        let movingIDs = expandedMoveNodeIDs(for: selectedNodeIDs)
        var next = document
        for i in next.nodes.indices where movingIDs.contains(next.nodes[i].id) {
            next.nodes[i].x = DiagramGeometry.snap(next.nodes[i].x + Double(delta.width), gridSize: next.canvas.gridSize, enabled: next.canvas.snapToGrid)
            next.nodes[i].y = DiagramGeometry.snap(next.nodes[i].y + Double(delta.height), gridSize: next.canvas.gridSize, enabled: next.canvas.snapToGrid)
        }
        commit(next)
    }

    public func moveSelectedNodesLive(origins: [String: CGPoint], delta: CGSize) {
        for i in document.nodes.indices {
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
        let minW: Double = next.nodes[idx].kind == .linkedNote ? 156 : 36
        let minH: Double = next.nodes[idx].kind == .linkedNote ? 88 : 28
        next.nodes[idx].x = DiagramGeometry.snap(Double(frame.minX), gridSize: next.canvas.gridSize, enabled: next.canvas.snapToGrid)
        next.nodes[idx].y = DiagramGeometry.snap(Double(frame.minY), gridSize: next.canvas.gridSize, enabled: next.canvas.snapToGrid)
        next.nodes[idx].width = max(minW, DiagramGeometry.snap(Double(frame.width), gridSize: next.canvas.gridSize, enabled: next.canvas.snapToGrid))
        next.nodes[idx].height = max(minH, DiagramGeometry.snap(Double(frame.height), gridSize: next.canvas.gridSize, enabled: next.canvas.snapToGrid))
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

    // MARK: - Viewport & Inline Layout

    nonisolated public static func tightContentBounds(of document: DiagramDocument) -> CGRect? {
        var rect: CGRect?
        for node in document.nodes {
            rect = rect.map { $0.union(node.frame) } ?? node.frame
        }
        for edge in document.edges {
            if case let .free(x, y) = edge.start {
                let ptRect = CGRect(x: x, y: y, width: 1, height: 1)
                rect = rect.map { $0.union(ptRect) } ?? ptRect
            }
            if case let .free(x, y) = edge.end {
                let ptRect = CGRect(x: x, y: y, width: 1, height: 1)
                rect = rect.map { $0.union(ptRect) } ?? ptRect
            }
        }
        guard var bounds = rect else { return nil }
        if document.edges.contains(where: { !$0.label.isEmpty }) {
            bounds = CGRect(
                x: bounds.minX,
                y: bounds.minY - 18,
                width: bounds.width,
                height: bounds.height + 18
            )
        }
        return bounds
    }

    nonisolated public static func responsiveCardHeight(
        for document: DiagramDocument,
        availableWidth: CGFloat?,
        isEditing: Bool,
        manualOverride: CGFloat? = nil
    ) -> CGFloat {
        if let manualOverride {
            return max(140, min(640, manualOverride))
        }
        guard let bounds = tightContentBounds(of: document) else {
            return isEditing ? 320 : 210
        }
        let rawW = max(1, bounds.width)
        let rawH = max(1, bounds.height)
        let fitScale: CGFloat
        if let availableWidth, availableWidth > 80 {
            let innerW = max(60, availableWidth - 48)
            fitScale = min(1.0, innerW / rawW)
        } else {
            fitScale = 1.0
        }
        let fittedH = rawH * fitScale
        if isEditing {
            return max(340, min(520, ceil(fittedH + 140)))
        } else {
            return max(152, min(420, ceil(fittedH + 92)))
        }
    }

    nonisolated public static func fittedViewportTransform(
        for document: DiagramDocument,
        viewportSize: CGSize,
        padding: CGFloat = 24,
        maxZoom: Double = 1.0
    ) -> DiagramViewportTransform {
        guard let bounds = tightContentBounds(of: document) else {
            return DiagramViewportTransform(panX: 0, panY: 0, zoom: 1.0)
        }
        let vw = max(80, Double(viewportSize.width))
        let vh = max(80, Double(viewportSize.height))
        let pad = min(Double(padding), min(vw, vh) * 0.2)
        let availW = max(24, vw - pad * 2)
        let availH = max(24, vh - pad * 2)
        let scaleX = availW / max(1, Double(bounds.width))
        let scaleY = availH / max(1, Double(bounds.height))
        let zoom = max(0.25, min(maxZoom, min(scaleX, scaleY)))
        let panX = vw * 0.5 - Double(bounds.midX) * zoom
        let panY = vh * 0.5 - Double(bounds.midY) * zoom
        return DiagramViewportTransform(panX: panX, panY: panY, zoom: zoom)
    }

    nonisolated public static func edgeLabelCenter(
        start: CGPoint,
        end: CGPoint,
        midpoint: CGPoint,
        labelSize: CGSize,
        hasStartArrow: Bool,
        hasEndArrow: Bool
    ) -> CGPoint {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let span = hypot(dx, dy)
        let startClearance: CGFloat = hasStartArrow ? 16 : 6
        let endClearance: CGFloat = hasEndArrow ? 16 : 6
        let availableSpan = span - startClearance - endClearance

        let hasRoomAlongEdge: Bool
        if span > 1 {
            let ux = dx / span
            let uy = dy / span
            let projected = abs(ux) * labelSize.width + abs(uy) * labelSize.height
            let centeredRect = CGRect(
                x: midpoint.x - labelSize.width * 0.5,
                y: midpoint.y - labelSize.height * 0.5,
                width: labelSize.width,
                height: labelSize.height
            )
            let startZone = CGRect(
                x: start.x - startClearance,
                y: start.y - startClearance,
                width: startClearance * 2,
                height: startClearance * 2
            )
            let endZone = CGRect(
                x: end.x - endClearance,
                y: end.y - endClearance,
                width: endClearance * 2,
                height: endClearance * 2
            )
            hasRoomAlongEdge = availableSpan >= projected + 12
                && !centeredRect.intersects(startZone)
                && !centeredRect.intersects(endZone)
        } else {
            hasRoomAlongEdge = false
        }

        if hasRoomAlongEdge {
            return midpoint
        }

        if abs(dx) >= abs(dy) {
            return CGPoint(x: midpoint.x, y: midpoint.y - (labelSize.height * 0.5 + 8))
        } else {
            return CGPoint(x: midpoint.x + (labelSize.width * 0.5 + 10), y: midpoint.y)
        }
    }

    public func adoptPreviewViewportIfNeeded() {
        guard let preview = previewViewport else { return }
        document.canvas.zoom = preview.zoom
        document.canvas.panX = preview.panX
        document.canvas.panY = preview.panY
        previewViewport = nil
    }

    public func zoom(by factor: Double) {
        adoptPreviewViewportIfNeeded()
        let clamped = max(0.25, min(3.0, document.canvas.zoom * factor))
        document.canvas.zoom = clamped
        scheduleSave()
    }

    public func resetZoom() {
        previewViewport = nil
        document.canvas.zoom = 1.0
        document.canvas.panX = 0
        document.canvas.panY = 0
        scheduleSave()
    }

    public func fitToContent(viewportSize: CGSize, persist: Bool = true) {
        guard viewportSize.width > 1, viewportSize.height > 1 else { return }
        if !persist {
            previewViewport = Self.fittedViewportTransform(
                for: document,
                viewportSize: viewportSize,
                padding: 24,
                maxZoom: 1.0
            )
            return
        }
        previewViewport = nil
        guard !document.nodes.isEmpty || !document.edges.isEmpty else {
            resetZoom()
            return
        }
        let fitted = Self.fittedViewportTransform(
            for: document,
            viewportSize: viewportSize,
            padding: 28,
            maxZoom: 1.2
        )
        document.canvas.zoom = fitted.zoom
        document.canvas.panX = fitted.panX
        document.canvas.panY = fitted.panY
        scheduleSave()
    }

    // MARK: - Undo / Redo & Persistence

    public func undo() {
        guard let prev = undoStack.undo(current: document) else { return }
        document = prev
        selectedNodeIDs = selectedNodeIDs.intersection(Set(prev.nodes.map(\.id)))
        if let eid = selectedEdgeID, !prev.edges.contains(where: { $0.id == eid }) {
            selectedEdgeID = nil
        }
        refreshLinkedNotePreviews()
        scheduleSave()
    }

    public func redo() {
        guard let next = undoStack.redo(current: document) else { return }
        document = next
        selectedNodeIDs = selectedNodeIDs.intersection(Set(next.nodes.map(\.id)))
        if let eid = selectedEdgeID, !next.edges.contains(where: { $0.id == eid }) {
            selectedEdgeID = nil
        }
        refreshLinkedNotePreviews()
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
        hasPendingSave = true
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
        guard hasPendingSave || saveTask != nil else { return }
        saveImmediately()
    }

    public func saveImmediately() {
        saveTask?.cancel()
        saveTask = nil
        guard loadError == nil else { return }
        do {
            try document.save(to: fileURL)
            hasPendingSave = false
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
