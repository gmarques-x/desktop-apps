import CoreGraphics
import Foundation

public enum DiagramGeometry {
    public static func snap(_ value: Double, gridSize: Double, enabled: Bool) -> Double {
        guard enabled, gridSize > 0 else { return value }
        return (value / gridSize).rounded() * gridSize
    }

    public static func portPoint(for node: DiagramNode, port: DiagramPort) -> CGPoint {
        let rect = node.frame
        switch port {
        case .top: return CGPoint(x: rect.midX, y: rect.minY)
        case .right: return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottom: return CGPoint(x: rect.midX, y: rect.maxY)
        case .left: return CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    public static func nearestPort(
        on nodes: [DiagramNode],
        to point: CGPoint,
        snapRadius: CGFloat = 18
    ) -> (nodeId: String, port: DiagramPort, point: CGPoint)? {
        var best: (nodeId: String, port: DiagramPort, point: CGPoint, dist: CGFloat)?
        for node in nodes where node.kind != .text {
            for port in DiagramPort.allCases {
                let pt = portPoint(for: node, port: port)
                let dist = hypot(pt.x - point.x, pt.y - point.y)
                if dist <= snapRadius, (best == nil || dist < best!.dist) {
                    best = (node.id, port, pt, dist)
                }
            }
        }
        return best.map { ($0.nodeId, $0.port, $0.point) }
    }

    public static func resolvedEndpoints(
        for edge: DiagramEdge,
        in nodes: [DiagramNode]
    ) -> (start: CGPoint, startNormal: CGPoint, end: CGPoint, endNormal: CGPoint)? {
        guard let s = resolve(edge.start, in: nodes),
              let e = resolve(edge.end, in: nodes) else {
            return nil
        }
        let sNorm = s.normal ?? unitVector(from: s.point, to: e.point)
        let eNorm = e.normal ?? unitVector(from: e.point, to: s.point)
        return (s.point, sNorm, e.point, eNorm)
    }

    private static func resolve(_ endpoint: DiagramEndpoint, in nodes: [DiagramNode]) -> (point: CGPoint, normal: CGPoint?)? {
        switch endpoint {
        case let .free(x, y):
            return (CGPoint(x: x, y: y), nil)
        case let .nodePort(nodeId, port):
            guard let node = nodes.first(where: { $0.id == nodeId }) else { return nil }
            return (portPoint(for: node, port: port), port.normal)
        }
    }

    public static func controlPoints(
        start: CGPoint,
        startNormal: CGPoint,
        end: CGPoint,
        endNormal: CGPoint
    ) -> (c1: CGPoint, c2: CGPoint) {
        let dist = hypot(end.x - start.x, end.y - start.y)
        let handle = max(36, min(140, dist * 0.45))
        let c1 = CGPoint(x: start.x + startNormal.x * handle, y: start.y + startNormal.y * handle)
        let c2 = CGPoint(x: end.x + endNormal.x * handle, y: end.y + endNormal.y * handle)
        return (c1, c2)
    }

    public static func orthogonalPoints(
        start: CGPoint,
        startNormal: CGPoint,
        end: CGPoint,
        endNormal: CGPoint
    ) -> [CGPoint] {
        let stub: CGFloat = 20
        let sOut = CGPoint(x: start.x + startNormal.x * stub, y: start.y + startNormal.y * stub)
        let eOut = CGPoint(x: end.x + endNormal.x * stub, y: end.y + endNormal.y * stub)
        let horizontalStart = abs(startNormal.x) > abs(startNormal.y)
        let horizontalEnd = abs(endNormal.x) > abs(endNormal.y)

        if horizontalStart && horizontalEnd {
            let midX = (sOut.x + eOut.x) * 0.5
            return [start, sOut, CGPoint(x: midX, y: sOut.y), CGPoint(x: midX, y: eOut.y), eOut, end]
        } else if !horizontalStart && !horizontalEnd {
            let midY = (sOut.y + eOut.y) * 0.5
            return [start, sOut, CGPoint(x: sOut.x, y: midY), CGPoint(x: eOut.x, y: midY), eOut, end]
        } else if horizontalStart {
            return [start, sOut, CGPoint(x: eOut.x, y: sOut.y), eOut, end]
        } else {
            return [start, sOut, CGPoint(x: sOut.x, y: eOut.y), eOut, end]
        }
    }

    public static func path(for edge: DiagramEdge, in nodes: [DiagramNode]) -> CGPath? {
        guard let ep = resolvedEndpoints(for: edge, in: nodes) else { return nil }
        let p = CGMutablePath()
        switch edge.style {
        case .straight:
            p.move(to: ep.start)
            p.addLine(to: ep.end)
        case .orthogonal:
            let pts = orthogonalPoints(start: ep.start, startNormal: ep.startNormal, end: ep.end, endNormal: ep.endNormal)
            p.move(to: pts[0])
            for pt in pts.dropFirst() {
                p.addLine(to: pt)
            }
        case .curved:
            let (c1, c2) = controlPoints(start: ep.start, startNormal: ep.startNormal, end: ep.end, endNormal: ep.endNormal)
            p.move(to: ep.start)
            p.addCurve(to: ep.end, control1: c1, control2: c2)
        }
        return p
    }

    public static func edgeMidpoint(for edge: DiagramEdge, in nodes: [DiagramNode]) -> CGPoint? {
        guard let ep = resolvedEndpoints(for: edge, in: nodes) else { return nil }
        switch edge.style {
        case .straight:
            return CGPoint(x: (ep.start.x + ep.end.x) * 0.5, y: (ep.start.y + ep.end.y) * 0.5)
        case .orthogonal:
            let pts = orthogonalPoints(start: ep.start, startNormal: ep.startNormal, end: ep.end, endNormal: ep.endNormal)
            let midIdx = pts.count / 2
            if midIdx > 0 {
                let a = pts[midIdx - 1]
                let b = pts[midIdx]
                return CGPoint(x: (a.x + b.x) * 0.5, y: (a.y + b.y) * 0.5)
            }
            return pts[0]
        case .curved:
            let (c1, c2) = controlPoints(start: ep.start, startNormal: ep.startNormal, end: ep.end, endNormal: ep.endNormal)
            return cubicPoint(t: 0.5, p0: ep.start, p1: c1, p2: c2, p3: ep.end)
        }
    }

    public static func hitTestNode(at point: CGPoint, in nodes: [DiagramNode]) -> DiagramNode? {
        let sorted = nodes.sorted {
            if $0.zIndex != $1.zIndex { return $0.zIndex > $1.zIndex }
            return $0.id > $1.id
        }
        for node in sorted {
            let rect = node.frame
            guard rect.insetBy(dx: -4, dy: -4).contains(point) else { continue }
            switch node.kind {
            case .ellipse:
                let rx = max(1, rect.width * 0.5)
                let ry = max(1, rect.height * 0.5)
                let dx = (point.x - rect.midX) / rx
                let dy = (point.y - rect.midY) / ry
                if dx * dx + dy * dy <= 1.15 { return node }
            case .diamond:
                let rx = max(1, rect.width * 0.5)
                let ry = max(1, rect.height * 0.5)
                let dx = abs(point.x - rect.midX) / rx
                let dy = abs(point.y - rect.midY) / ry
                if dx + dy <= 1.15 { return node }
            default:
                return node
            }
        }
        return nil
    }

    public static func hitTestEdge(
        at point: CGPoint,
        in edges: [DiagramEdge],
        nodes: [DiagramNode],
        tolerance: CGFloat = 8
    ) -> DiagramEdge? {
        for edge in edges.reversed() {
            guard let ep = resolvedEndpoints(for: edge, in: nodes) else { continue }
            let samples: [CGPoint]
            switch edge.style {
            case .straight:
                samples = [ep.start, ep.end]
            case .orthogonal:
                samples = orthogonalPoints(start: ep.start, startNormal: ep.startNormal, end: ep.end, endNormal: ep.endNormal)
            case .curved:
                let (c1, c2) = controlPoints(start: ep.start, startNormal: ep.startNormal, end: ep.end, endNormal: ep.endNormal)
                samples = (0...24).map { idx in
                    cubicPoint(t: CGFloat(idx) / 24.0, p0: ep.start, p1: c1, p2: c2, p3: ep.end)
                }
            }
            for i in 0..<(samples.count - 1) {
                if distanceToSegment(point: point, a: samples[i], b: samples[i + 1]) <= tolerance {
                    return edge
                }
            }
        }
        return nil
    }

    public static func contentBounds(of document: DiagramDocument) -> CGRect {
        var rect: CGRect = .null
        for node in document.nodes {
            rect = rect.union(node.frame)
        }
        for edge in document.edges {
            if let ep = resolvedEndpoints(for: edge, in: document.nodes) {
                rect = rect.union(CGRect(x: ep.start.x, y: ep.start.y, width: 1, height: 1))
                rect = rect.union(CGRect(x: ep.end.x, y: ep.end.y, width: 1, height: 1))
            }
        }
        if rect.isNull {
            return CGRect(x: 0, y: 0, width: 400, height: 240)
        }
        return rect.insetBy(dx: -40, dy: -40)
    }

    public static func unitVector(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let len = hypot(dx, dy)
        guard len > 0.0001 else { return CGPoint(x: 1, y: 0) }
        return CGPoint(x: dx / len, y: dy / len)
    }

    private static func cubicPoint(t: CGFloat, p0: CGPoint, p1: CGPoint, p2: CGPoint, p3: CGPoint) -> CGPoint {
        let mt = 1 - t
        let x = mt * mt * mt * p0.x + 3 * mt * mt * t * p1.x + 3 * mt * t * t * p2.x + t * t * t * p3.x
        let y = mt * mt * mt * p0.y + 3 * mt * mt * t * p1.y + 3 * mt * t * t * p2.y + t * t * t * p3.y
        return CGPoint(x: x, y: y)
    }

    private static func distanceToSegment(point p: CGPoint, a: CGPoint, b: CGPoint) -> CGFloat {
        let abx = b.x - a.x
        let aby = b.y - a.y
        let abLenSq = abx * abx + aby * aby
        guard abLenSq > 0.0001 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * abx + (p.y - a.y) * aby) / abLenSq))
        let proj = CGPoint(x: a.x + t * abx, y: a.y + t * aby)
        return hypot(p.x - proj.x, p.y - proj.y)
    }
}
