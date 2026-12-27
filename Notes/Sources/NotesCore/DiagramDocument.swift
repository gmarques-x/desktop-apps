import CoreGraphics
import Foundation

public enum DiagramNodeKind: String, CaseIterable, Codable, Sendable {
    case rect
    case roundedRect
    case ellipse
    case diamond
    case note
    case text

    public var displayName: String {
        switch self {
        case .rect: return "Rectangle"
        case .roundedRect: return "Rounded Box"
        case .ellipse: return "Ellipse"
        case .diamond: return "Diamond"
        case .note: return "Note"
        case .text: return "Text"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .rect: return "rectangle"
        case .roundedRect: return "rectangle.roundedtop"
        case .ellipse: return "circle"
        case .diamond: return "diamond"
        case .note: return "note.text"
        case .text: return "textformat"
        }
    }
}

public enum DiagramPort: String, CaseIterable, Codable, Sendable {
    case top
    case right
    case bottom
    case left

    public var normal: CGPoint {
        switch self {
        case .top: return CGPoint(x: 0, y: -1)
        case .right: return CGPoint(x: 1, y: 0)
        case .bottom: return CGPoint(x: 0, y: 1)
        case .left: return CGPoint(x: -1, y: 0)
        }
    }
}

public enum DiagramEdgeStyle: String, CaseIterable, Codable, Sendable {
    case straight
    case orthogonal
    case curved

    public var displayName: String {
        switch self {
        case .straight: return "Straight"
        case .orthogonal: return "Elbow"
        case .curved: return "Curved"
        }
    }
}

public enum DiagramArrowHead: String, CaseIterable, Codable, Sendable {
    case none
    case arrow
    case openArrow
    case dot

    public var displayName: String {
        switch self {
        case .none: return "None"
        case .arrow: return "Arrow"
        case .openArrow: return "Open"
        case .dot: return "Dot"
        }
    }
}

public struct DiagramCanvasState: Codable, Equatable, Sendable {
    public var panX: Double
    public var panY: Double
    public var zoom: Double
    public var snapToGrid: Bool
    public var gridSize: Double

    public init(
        panX: Double = 0,
        panY: Double = 0,
        zoom: Double = 1.0,
        snapToGrid: Bool = true,
        gridSize: Double = 16
    ) {
        self.panX = panX
        self.panY = panY
        self.zoom = zoom
        self.snapToGrid = snapToGrid
        self.gridSize = gridSize
    }
}

public struct DiagramNode: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var kind: DiagramNodeKind
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var text: String
    public var fillColor: NotesDiagramColor
    public var strokeColor: NotesDiagramColor
    public var strokeWidth: Double
    public var fontSize: Double
    public var zIndex: Int

    public init(
        id: String = UUID().uuidString,
        kind: DiagramNodeKind = .roundedRect,
        x: Double,
        y: Double,
        width: Double = 140,
        height: Double = 60,
        text: String = "",
        fillColor: NotesDiagramColor = .surface,
        strokeColor: NotesDiagramColor = .blue,
        strokeWidth: Double = 1.5,
        fontSize: Double = 13,
        zIndex: Int = 0
    ) {
        self.id = id
        self.kind = kind
        self.x = x
        self.y = y
        self.width = max(24, width)
        self.height = max(24, height)
        self.text = text
        self.fillColor = fillColor
        self.strokeColor = strokeColor
        self.strokeWidth = max(0.5, strokeWidth)
        self.fontSize = max(9, fontSize)
        self.zIndex = zIndex
    }

    public var frame: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

public enum DiagramEndpoint: Codable, Equatable, Sendable {
    case nodePort(nodeId: String, port: DiagramPort)
    case free(x: Double, y: Double)
}

public struct DiagramEdge: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var style: DiagramEdgeStyle
    public var start: DiagramEndpoint
    public var end: DiagramEndpoint
    public var startArrow: DiagramArrowHead
    public var endArrow: DiagramArrowHead
    public var dashed: Bool
    public var strokeColor: NotesDiagramColor
    public var strokeWidth: Double
    public var label: String

    public init(
        id: String = UUID().uuidString,
        style: DiagramEdgeStyle = .curved,
        start: DiagramEndpoint,
        end: DiagramEndpoint,
        startArrow: DiagramArrowHead = .none,
        endArrow: DiagramArrowHead = .arrow,
        dashed: Bool = false,
        strokeColor: NotesDiagramColor = .neutral,
        strokeWidth: Double = 1.5,
        label: String = ""
    ) {
        self.id = id
        self.style = style
        self.start = start
        self.end = end
        self.startArrow = startArrow
        self.endArrow = endArrow
        self.dashed = dashed
        self.strokeColor = strokeColor
        self.strokeWidth = max(0.5, strokeWidth)
        self.label = label
    }
}

public struct DiagramDocument: Codable, Equatable, Sendable {
    public var version: Int
    public var id: String
    public var title: String
    public var canvas: DiagramCanvasState
    public var nodes: [DiagramNode]
    public var edges: [DiagramEdge]

    public init(
        version: Int = 1,
        id: String,
        title: String,
        canvas: DiagramCanvasState = DiagramCanvasState(),
        nodes: [DiagramNode] = [],
        edges: [DiagramEdge] = []
    ) {
        self.version = version
        self.id = id
        self.title = title
        self.canvas = canvas
        self.nodes = nodes
        self.edges = edges
    }

    public static func empty(id: String, title: String) -> DiagramDocument {
        DiagramDocument(version: 1, id: id, title: title)
    }

    public static func load(from url: URL) throws -> DiagramDocument {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw NotesLibraryError.notFound(url.lastPathComponent)
        }
        do {
            return try JSONDecoder().decode(DiagramDocument.self, from: data)
        } catch {
            throw NotesLibraryError.corruptDiagram(error.localizedDescription)
        }
    }

    public func save(to url: URL) throws {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(self)
            try data.write(to: url, options: .atomic)
        } catch {
            throw NotesLibraryError.ioFailed("Failed to save diagram: \(error.localizedDescription)")
        }
    }
}
