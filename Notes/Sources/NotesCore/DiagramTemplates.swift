import CoreGraphics
import Foundation

public enum DiagramTemplateCategory: String, CaseIterable, Codable, Sendable {
    case flow
    case architecture
    case ideation
    case canvas

    public var displayName: String {
        switch self {
        case .flow: return "Flows"
        case .architecture: return "Systems"
        case .ideation: return "Thinking"
        case .canvas: return "Canvas"
        }
    }
}

public enum DiagramTemplateInsertMode: Equatable, Sendable {
    case replace
    case append
}

/// Reusable, theme-aware diagram template that instantiates fresh nodes and edges with unique IDs.
public struct DiagramTemplate: Identifiable, Equatable, Sendable {
    public struct NodeSpec: Equatable, Sendable {
        public let key: String
        public let kind: DiagramNodeKind
        public let x: Double
        public let y: Double
        public let width: Double
        public let height: Double
        public let text: String
        public let fillColor: NotesDiagramColor
        public let strokeColor: NotesDiagramColor
        public let fontSize: Double

        public init(
            key: String,
            kind: DiagramNodeKind,
            x: Double,
            y: Double,
            width: Double,
            height: Double,
            text: String,
            fillColor: NotesDiagramColor,
            strokeColor: NotesDiagramColor,
            fontSize: Double = 13
        ) {
            self.key = key
            self.kind = kind
            self.x = x
            self.y = y
            self.width = width
            self.height = height
            self.text = text
            self.fillColor = fillColor
            self.strokeColor = strokeColor
            self.fontSize = fontSize
        }
    }

    public struct EdgeSpec: Equatable, Sendable {
        public let fromKey: String
        public let fromPort: DiagramPort
        public let toKey: String
        public let toPort: DiagramPort
        public let style: DiagramEdgeStyle
        public let startArrow: DiagramArrowHead
        public let endArrow: DiagramArrowHead
        public let dashed: Bool
        public let strokeColor: NotesDiagramColor
        public let label: String

        public init(
            fromKey: String,
            fromPort: DiagramPort,
            toKey: String,
            toPort: DiagramPort,
            style: DiagramEdgeStyle = .curved,
            startArrow: DiagramArrowHead = .none,
            endArrow: DiagramArrowHead = .arrow,
            dashed: Bool = false,
            strokeColor: NotesDiagramColor = .neutral,
            label: String = ""
        ) {
            self.fromKey = fromKey
            self.fromPort = fromPort
            self.toKey = toKey
            self.toPort = toPort
            self.style = style
            self.startArrow = startArrow
            self.endArrow = endArrow
            self.dashed = dashed
            self.strokeColor = strokeColor
            self.label = label
        }
    }

    public let id: String
    public let name: String
    public let subtitle: String
    public let category: DiagramTemplateCategory
    public let sfSymbol: String
    public let nodeSpecs: [NodeSpec]
    public let edgeSpecs: [EdgeSpec]

    public init(
        id: String,
        name: String,
        subtitle: String,
        category: DiagramTemplateCategory,
        sfSymbol: String,
        nodeSpecs: [NodeSpec],
        edgeSpecs: [EdgeSpec]
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.category = category
        self.sfSymbol = sfSymbol
        self.nodeSpecs = nodeSpecs
        self.edgeSpecs = edgeSpecs
    }

    public var boundingSize: CGSize {
        var rect = CGRect.null
        for spec in nodeSpecs {
            rect = rect.union(CGRect(x: spec.x, y: spec.y, width: spec.width, height: spec.height))
        }
        return rect.isNull ? CGSize(width: 480, height: 220) : rect.size
    }

    /// Generates fresh `DiagramNode` and `DiagramEdge` instances with unique UUIDs, shifted to `origin`.
    public func instantiate(
        at origin: CGPoint = CGPoint(x: 64, y: 64),
        baseZIndex: Int = 0
    ) -> (nodes: [DiagramNode], edges: [DiagramEdge]) {
        var keyToID: [String: String] = [:]
        var nodes: [DiagramNode] = []
        nodes.reserveCapacity(nodeSpecs.count)

        for (offset, spec) in nodeSpecs.enumerated() {
            let newID = UUID().uuidString
            keyToID[spec.key] = newID
            nodes.append(
                DiagramNode(
                    id: newID,
                    kind: spec.kind,
                    x: spec.x + Double(origin.x),
                    y: spec.y + Double(origin.y),
                    width: spec.width,
                    height: spec.height,
                    text: spec.text,
                    fillColor: spec.fillColor,
                    strokeColor: spec.strokeColor,
                    strokeWidth: 1.5,
                    fontSize: spec.fontSize,
                    zIndex: baseZIndex + offset
                )
            )
        }

        var edges: [DiagramEdge] = []
        edges.reserveCapacity(edgeSpecs.count)
        for spec in edgeSpecs {
            guard let startID = keyToID[spec.fromKey],
                  let endID = keyToID[spec.toKey] else {
                continue
            }
            edges.append(
                DiagramEdge(
                    id: UUID().uuidString,
                    style: spec.style,
                    start: .nodePort(nodeId: startID, port: spec.fromPort),
                    end: .nodePort(nodeId: endID, port: spec.toPort),
                    startArrow: spec.startArrow,
                    endArrow: spec.endArrow,
                    dashed: spec.dashed,
                    strokeColor: spec.strokeColor,
                    strokeWidth: 1.5,
                    label: spec.label
                )
            )
        }

        return (nodes, edges)
    }
}

/// Built-in reusable diagram templates for inline diagrams and the maximized visual canvas.
public enum DiagramTemplateCatalog {
    public static let all: [DiagramTemplate] = [
        processFlow,
        decisionFlow,
        systemArchitecture,
        mindMap,
        researchCanvas,
        optionComparison
    ]

    public static func template(id: String) -> DiagramTemplate? {
        all.first { $0.id == id }
    }

    public static func templates(in category: DiagramTemplateCategory?) -> [DiagramTemplate] {
        guard let category else { return all }
        return all.filter { $0.category == category }
    }

    public static let processFlow = DiagramTemplate(
        id: "process-flow",
        name: "Process Flow",
        subtitle: "Three connected stages from input to output",
        category: .flow,
        sfSymbol: "arrow.right.circle",
        nodeSpecs: [
            .init(key: "a", kind: .roundedRect, x: 0, y: 32, width: 144, height: 64, text: "Input", fillColor: .green, strokeColor: .green),
            .init(key: "b", kind: .roundedRect, x: 208, y: 32, width: 144, height: 64, text: "Process", fillColor: .blue, strokeColor: .blue),
            .init(key: "c", kind: .roundedRect, x: 416, y: 32, width: 144, height: 64, text: "Output", fillColor: .orange, strokeColor: .orange)
        ],
        edgeSpecs: [
            .init(fromKey: "a", fromPort: .right, toKey: "b", toPort: .left, style: .straight),
            .init(fromKey: "b", fromPort: .right, toKey: "c", toPort: .left, style: .straight)
        ]
    )

    public static let decisionFlow = DiagramTemplate(
        id: "decision-flow",
        name: "Decision Flow",
        subtitle: "Branching yes/no path with review loop",
        category: .flow,
        sfSymbol: "diamond",
        nodeSpecs: [
            .init(key: "start", kind: .ellipse, x: 0, y: 64, width: 128, height: 64, text: "Trigger", fillColor: .aqua, strokeColor: .aqua),
            .init(key: "check", kind: .diamond, x: 192, y: 48, width: 128, height: 96, text: "Ready?", fillColor: .yellow, strokeColor: .yellow),
            .init(key: "yes", kind: .roundedRect, x: 384, y: 0, width: 144, height: 60, text: "Proceed", fillColor: .green, strokeColor: .green),
            .init(key: "no", kind: .roundedRect, x: 384, y: 128, width: 144, height: 60, text: "Revise", fillColor: .orange, strokeColor: .orange)
        ],
        edgeSpecs: [
            .init(fromKey: "start", fromPort: .right, toKey: "check", toPort: .left, style: .straight),
            .init(fromKey: "check", fromPort: .top, toKey: "yes", toPort: .left, style: .orthogonal, label: "Yes"),
            .init(fromKey: "check", fromPort: .bottom, toKey: "no", toPort: .left, style: .orthogonal, label: "No")
        ]
    )

    public static let systemArchitecture = DiagramTemplate(
        id: "system-architecture",
        name: "System Architecture",
        subtitle: "Client, gateway, service, cache, and database",
        category: .architecture,
        sfSymbol: "square.stack.3d.up",
        nodeSpecs: [
            .init(key: "client", kind: .roundedRect, x: 0, y: 64, width: 128, height: 64, text: "Client", fillColor: .aqua, strokeColor: .aqua),
            .init(key: "api", kind: .rect, x: 192, y: 64, width: 144, height: 64, text: "API Layer", fillColor: .blue, strokeColor: .blue),
            .init(key: "worker", kind: .roundedRect, x: 400, y: 0, width: 144, height: 64, text: "Service", fillColor: .purple, strokeColor: .purple),
            .init(key: "cache", kind: .roundedRect, x: 400, y: 128, width: 144, height: 64, text: "Cache", fillColor: .yellow, strokeColor: .yellow),
            .init(key: "db", kind: .ellipse, x: 608, y: 64, width: 128, height: 64, text: "Storage", fillColor: .green, strokeColor: .green)
        ],
        edgeSpecs: [
            .init(fromKey: "client", fromPort: .right, toKey: "api", toPort: .left, style: .straight, label: "Request"),
            .init(fromKey: "api", fromPort: .right, toKey: "worker", toPort: .left, style: .curved),
            .init(fromKey: "api", fromPort: .right, toKey: "cache", toPort: .left, style: .curved, dashed: true),
            .init(fromKey: "worker", fromPort: .right, toKey: "db", toPort: .top, style: .curved, label: "Read/Write")
        ]
    )

    public static let mindMap = DiagramTemplate(
        id: "mind-map",
        name: "Concept Map",
        subtitle: "Central topic branching into four key themes",
        category: .ideation,
        sfSymbol: "circle.hexagongrid",
        nodeSpecs: [
            .init(key: "core", kind: .roundedRect, x: 224, y: 96, width: 160, height: 64, text: "Central Topic", fillColor: .blue, strokeColor: .blue, fontSize: 14),
            .init(key: "t1", kind: .roundedRect, x: 0, y: 0, width: 144, height: 56, text: "Context", fillColor: .green, strokeColor: .green),
            .init(key: "t2", kind: .roundedRect, x: 464, y: 0, width: 144, height: 56, text: "Goals", fillColor: .aqua, strokeColor: .aqua),
            .init(key: "t3", kind: .roundedRect, x: 0, y: 192, width: 144, height: 56, text: "Questions", fillColor: .orange, strokeColor: .orange),
            .init(key: "t4", kind: .roundedRect, x: 464, y: 192, width: 144, height: 56, text: "Next Actions", fillColor: .purple, strokeColor: .purple)
        ],
        edgeSpecs: [
            .init(fromKey: "core", fromPort: .left, toKey: "t1", toPort: .right, style: .curved, endArrow: .none, strokeColor: .green),
            .init(fromKey: "core", fromPort: .right, toKey: "t2", toPort: .left, style: .curved, endArrow: .none, strokeColor: .aqua),
            .init(fromKey: "core", fromPort: .left, toKey: "t3", toPort: .right, style: .curved, endArrow: .none, strokeColor: .orange),
            .init(fromKey: "core", fromPort: .right, toKey: "t4", toPort: .left, style: .curved, endArrow: .none, strokeColor: .purple)
        ]
    )

    public static let researchCanvas = DiagramTemplate(
        id: "research-canvas",
        name: "Research Board",
        subtitle: "Structured workspace for goals, notes, and synthesis",
        category: .canvas,
        sfSymbol: "rectangle.3.group",
        nodeSpecs: [
            .init(key: "goal", kind: .roundedRect, x: 192, y: 0, width: 224, height: 64, text: "Objective", fillColor: .blue, strokeColor: .blue, fontSize: 14),
            .init(key: "questions", kind: .note, x: 0, y: 128, width: 176, height: 112, text: "Open Questions", fillColor: .yellow, strokeColor: .yellow),
            .init(key: "evidence", kind: .note, x: 216, y: 128, width: 176, height: 112, text: "Key Findings", fillColor: .green, strokeColor: .green),
            .init(key: "actions", kind: .note, x: 432, y: 128, width: 176, height: 112, text: "Next Steps", fillColor: .orange, strokeColor: .orange)
        ],
        edgeSpecs: [
            .init(fromKey: "goal", fromPort: .bottom, toKey: "questions", toPort: .top, style: .curved, dashed: true),
            .init(fromKey: "goal", fromPort: .bottom, toKey: "evidence", toPort: .top, style: .curved),
            .init(fromKey: "goal", fromPort: .bottom, toKey: "actions", toPort: .top, style: .curved, dashed: true)
        ]
    )

    public static let optionComparison = DiagramTemplate(
        id: "option-comparison",
        name: "Tradeoff Comparison",
        subtitle: "Compare two approaches with supporting notes",
        category: .ideation,
        sfSymbol: "scale.3d",
        nodeSpecs: [
            .init(key: "problem", kind: .roundedRect, x: 176, y: 0, width: 176, height: 56, text: "Decision", fillColor: .purple, strokeColor: .purple),
            .init(key: "optA", kind: .roundedRect, x: 16, y: 104, width: 160, height: 56, text: "Option A", fillColor: .blue, strokeColor: .blue),
            .init(key: "optB", kind: .roundedRect, x: 352, y: 104, width: 160, height: 56, text: "Option B", fillColor: .aqua, strokeColor: .aqua),
            .init(key: "notesA", kind: .note, x: 16, y: 200, width: 160, height: 88, text: "Tradeoffs", fillColor: .surface, strokeColor: .blue),
            .init(key: "notesB", kind: .note, x: 352, y: 200, width: 160, height: 88, text: "Tradeoffs", fillColor: .surface, strokeColor: .aqua)
        ],
        edgeSpecs: [
            .init(fromKey: "problem", fromPort: .bottom, toKey: "optA", toPort: .top, style: .curved),
            .init(fromKey: "problem", fromPort: .bottom, toKey: "optB", toPort: .top, style: .curved),
            .init(fromKey: "optA", fromPort: .bottom, toKey: "notesA", toPort: .top, style: .straight, endArrow: .none, dashed: true),
            .init(fromKey: "optB", fromPort: .bottom, toKey: "notesB", toPort: .top, style: .straight, endArrow: .none, dashed: true)
        ]
    )
}
