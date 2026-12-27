import CoreGraphics
import Foundation

public enum DiagramSVGExporter {
    public static func exportSVG(document: DiagramDocument, theme: DiagramThemeHex) -> String {
        let bounds = DiagramGeometry.contentBounds(of: document)
        let w = max(200, Int(ceil(bounds.width)))
        let h = max(120, Int(ceil(bounds.height)))
        let ox = bounds.minX
        let oy = bounds.minY

        var lines: [String] = []
        lines.append(#"<svg xmlns="http://www.w3.org/2000/svg" width="\#(w)" height="\#(h)" viewBox="0 0 \#(w) \#(h)">"#)
        lines.append("  <defs>")
        lines.append(#"    <marker id="arrow" markerWidth="10" markerHeight="10" refX="9" refY="3" orient="auto" markerUnits="strokeWidth">"#)
        lines.append(#"      <path d="M0,0 L0,6 L9,3 z" fill="\#(theme.muted)" />"#)
        lines.append("    </marker>")
        lines.append(#"    <marker id="dot" markerWidth="8" markerHeight="8" refX="4" refY="4" orient="auto">"#)
        lines.append(#"      <circle cx="4" cy="4" r="3" fill="\#(theme.muted)" />"#)
        lines.append("    </marker>")
        lines.append("  </defs>")
        lines.append(#"  <rect width="100%" height="100%" fill="\#(theme.background)" />"#)

        for edge in document.edges {
            guard let ep = DiagramGeometry.resolvedEndpoints(for: edge, in: document.nodes) else { continue }
            let s = CGPoint(x: ep.start.x - ox, y: ep.start.y - oy)
            let e = CGPoint(x: ep.end.x - ox, y: ep.end.y - oy)
            let d: String
            switch edge.style {
            case .straight:
                d = "M \(fmt(s.x)) \(fmt(s.y)) L \(fmt(e.x)) \(fmt(e.y))"
            case .orthogonal:
                let pts = DiagramGeometry.orthogonalPoints(start: s, startNormal: ep.startNormal, end: e, endNormal: ep.endNormal)
                d = pts.enumerated().map { idx, pt in
                    idx == 0 ? "M \(fmt(pt.x)) \(fmt(pt.y))" : "L \(fmt(pt.x)) \(fmt(pt.y))"
                }.joined(separator: " ")
            case .curved:
                let (c1, c2) = DiagramGeometry.controlPoints(start: s, startNormal: ep.startNormal, end: e, endNormal: ep.endNormal)
                d = "M \(fmt(s.x)) \(fmt(s.y)) C \(fmt(c1.x)) \(fmt(c1.y)), \(fmt(c2.x)) \(fmt(c2.y)), \(fmt(e.x)) \(fmt(e.y))"
            }
            let stroke = theme.strokeHex(for: edge.strokeColor)
            let dash = edge.dashed ? #" stroke-dasharray="6 4""# : ""
            let markerStart = markerAttr(name: "marker-start", head: edge.startArrow)
            let markerEnd = markerAttr(name: "marker-end", head: edge.endArrow)
            lines.append(#"  <path d="\#(d)" fill="none" stroke="\#(stroke)" stroke-width="\#(fmt(edge.strokeWidth))"\#(dash)\#(markerStart)\#(markerEnd) />"#)
            if !edge.label.isEmpty, let mid = DiagramGeometry.edgeMidpoint(for: edge, in: document.nodes) {
                lines.append(#"  <text x="\#(fmt(mid.x - ox))" y="\#(fmt(mid.y - oy - 6))" text-anchor="middle" font-family="-apple-system, BlinkMacSystemFont, sans-serif" font-size="11" fill="\#(theme.foreground)">\#(escapeXML(edge.label))</text>"#)
            }
        }

        let sortedNodes = document.nodes.sorted { $0.zIndex < $1.zIndex }
        for node in sortedNodes {
            let x = node.x - ox
            let y = node.y - oy
            let fill = node.kind == .text ? "none" : theme.fillHex(for: node.fillColor)
            let fillOpacity = (node.fillColor == .surface || node.kind == .text) ? "1" : (theme.isLight ? "0.18" : "0.24")
            let stroke = node.kind == .text ? "none" : theme.strokeHex(for: node.strokeColor)
            switch node.kind {
            case .rect, .note:
                lines.append(#"  <rect x="\#(fmt(x))" y="\#(fmt(y))" width="\#(fmt(node.width))" height="\#(fmt(node.height))" rx="3" fill="\#(fill)" fill-opacity="\#(fillOpacity)" stroke="\#(stroke)" stroke-width="\#(fmt(node.strokeWidth))" />"#)
            case .roundedRect:
                lines.append(#"  <rect x="\#(fmt(x))" y="\#(fmt(y))" width="\#(fmt(node.width))" height="\#(fmt(node.height))" rx="10" fill="\#(fill)" fill-opacity="\#(fillOpacity)" stroke="\#(stroke)" stroke-width="\#(fmt(node.strokeWidth))" />"#)
            case .ellipse:
                lines.append(#"  <ellipse cx="\#(fmt(x + node.width * 0.5))" cy="\#(fmt(y + node.height * 0.5))" rx="\#(fmt(node.width * 0.5))" ry="\#(fmt(node.height * 0.5))" fill="\#(fill)" fill-opacity="\#(fillOpacity)" stroke="\#(stroke)" stroke-width="\#(fmt(node.strokeWidth))" />"#)
            case .diamond:
                let pts = "\(fmt(x + node.width * 0.5)),\(fmt(y)) \(fmt(x + node.width)),\(fmt(y + node.height * 0.5)) \(fmt(x + node.width * 0.5)),\(fmt(y + node.height)) \(fmt(x)),\(fmt(y + node.height * 0.5))"
                lines.append(#"  <polygon points="\#(pts)" fill="\#(fill)" fill-opacity="\#(fillOpacity)" stroke="\#(stroke)" stroke-width="\#(fmt(node.strokeWidth))" />"#)
            case .text:
                break
            }
            if !node.text.isEmpty {
                lines.append(#"  <text x="\#(fmt(x + node.width * 0.5))" y="\#(fmt(y + node.height * 0.5 + node.fontSize * 0.35))" text-anchor="middle" font-family="-apple-system, BlinkMacSystemFont, sans-serif" font-size="\#(fmt(node.fontSize))" fill="\#(theme.foreground)">\#(escapeXML(node.text))</text>"#)
            }
        }

        lines.append("</svg>")
        return lines.joined(separator: "\n")
    }

    private static func markerAttr(name: String, head: DiagramArrowHead) -> String {
        switch head {
        case .none: return ""
        case .arrow, .openArrow: return #" \#(name)="url(#arrow)""#
        case .dot: return #" \#(name)="url(#dot)""#
        }
    }

    private static func fmt(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    private static func fmt(_ value: CGFloat) -> String {
        String(format: "%.1f", Double(value))
    }

    private static func escapeXML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
