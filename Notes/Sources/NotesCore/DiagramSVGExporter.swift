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
        let usedColors = Array(Set(document.edges.map(\.strokeColor))).sorted { $0.rawValue < $1.rawValue }
        lines.append("  <defs>")
        for color in usedColors {
            let hex = theme.strokeHex(for: color)
            lines.append(#"    <marker id="arrow-\#(color.rawValue)" markerWidth="10" markerHeight="10" refX="9" refY="3" orient="auto-start-reverse" markerUnits="strokeWidth">"#)
            lines.append(#"      <path d="M0,0 L0,6 L9,3 z" fill="\#(hex)" />"#)
            lines.append("    </marker>")
            lines.append(#"    <marker id="openArrow-\#(color.rawValue)" markerWidth="10" markerHeight="10" refX="8" refY="3.5" orient="auto-start-reverse" markerUnits="strokeWidth">"#)
            lines.append(#"      <path d="M1,0.5 L8,3.5 L1,6.5" fill="none" stroke="\#(hex)" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round" />"#)
            lines.append("    </marker>")
            lines.append(#"    <marker id="dot-\#(color.rawValue)" markerWidth="8" markerHeight="8" refX="4" refY="4" orient="auto">"#)
            lines.append(#"      <circle cx="4" cy="4" r="3" fill="\#(hex)" />"#)
            lines.append("    </marker>")
        }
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
            let markerStart = markerAttr(name: "marker-start", head: edge.startArrow, color: edge.strokeColor)
            let markerEnd = markerAttr(name: "marker-end", head: edge.endArrow, color: edge.strokeColor)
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
            case .linkedNote:
                let cardFill = theme.surfaceFill
                lines.append(#"  <rect x="\#(fmt(x))" y="\#(fmt(y))" width="\#(fmt(node.width))" height="\#(fmt(node.height))" rx="10" fill="\#(cardFill)" stroke="\#(stroke)" stroke-width="\#(fmt(node.strokeWidth))" />"#)
                lines.append(#"  <rect x="\#(fmt(x))" y="\#(fmt(y))" width="\#(fmt(node.width))" height="4" rx="2" fill="\#(stroke)" />"#)
            case .frame:
                lines.append(#"  <rect x="\#(fmt(x))" y="\#(fmt(y))" width="\#(fmt(node.width))" height="\#(fmt(node.height))" rx="12" fill="\#(stroke)" fill-opacity="0.06" stroke="\#(stroke)" stroke-width="\#(fmt(node.strokeWidth))" stroke-dasharray="6 4" />"#)
            case .text:
                break
            }
            if node.kind == .linkedNote {
                let cardTitle: String
                if !node.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    cardTitle = node.text
                } else if let path = node.linkedNotePath {
                    cardTitle = DiagramNoteLink.displayTitle(for: path)
                } else {
                    cardTitle = "Linked Note"
                }
                lines.append(#"  <text x="\#(fmt(x + 14))" y="\#(fmt(y + 28))" text-anchor="start" font-family="-apple-system, BlinkMacSystemFont, sans-serif" font-weight="600" font-size="\#(fmt(node.fontSize))" fill="\#(theme.foreground)">\#(escapeXML(cardTitle))</text>"#)
                if let path = node.linkedNotePath, let loc = DiagramNoteLink.locationComponents(for: path) {
                    let crumb = "\(loc.book) / \(loc.chapter)"
                    lines.append(#"  <text x="\#(fmt(x + 14))" y="\#(fmt(y + 46))" text-anchor="start" font-family="-apple-system, BlinkMacSystemFont, sans-serif" font-size="10.5" fill="\#(theme.muted)">\#(escapeXML(crumb))</text>"#)
                }
            } else if node.kind == .frame, !node.text.isEmpty {
                lines.append(#"  <text x="\#(fmt(x + 14))" y="\#(fmt(y + 24))" text-anchor="start" font-family="-apple-system, BlinkMacSystemFont, sans-serif" font-weight="600" font-size="\#(fmt(max(11, node.fontSize - 1)))" fill="\#(stroke)">\#(escapeXML(node.text))</text>"#)
            } else if !node.text.isEmpty {
                let textLines = node.text.components(separatedBy: "\n")
                let cx = x + node.width * 0.5
                if textLines.count == 1 {
                    lines.append(#"  <text x="\#(fmt(cx))" y="\#(fmt(y + node.height * 0.5 + node.fontSize * 0.35))" text-anchor="middle" font-family="-apple-system, BlinkMacSystemFont, sans-serif" font-size="\#(fmt(node.fontSize))" fill="\#(theme.foreground)">\#(escapeXML(node.text))</text>"#)
                } else {
                    let lineHeight = node.fontSize * 1.32
                    let totalH = Double(textLines.count) * lineHeight
                    let startY = y + (node.height - totalH) * 0.5 + node.fontSize
                    let tspans = textLines.enumerated().map { idx, line in
                        let dy = idx == 0 ? "0" : fmt(lineHeight)
                        return #"<tspan x="\#(fmt(cx))" dy="\#(dy)">\#(escapeXML(line))</tspan>"#
                    }.joined()
                    lines.append(#"  <text x="\#(fmt(cx))" y="\#(fmt(startY))" text-anchor="middle" font-family="-apple-system, BlinkMacSystemFont, sans-serif" font-size="\#(fmt(node.fontSize))" fill="\#(theme.foreground)">\#(tspans)</text>"#)
                }
            }
        }

        lines.append("</svg>")
        return lines.joined(separator: "\n")
    }

    private static func markerAttr(name: String, head: DiagramArrowHead, color: NotesDiagramColor) -> String {
        switch head {
        case .none: return ""
        case .arrow: return #" \#(name)="url(#arrow-\#(color.rawValue))""#
        case .openArrow: return #" \#(name)="url(#openArrow-\#(color.rawValue))""#
        case .dot: return #" \#(name)="url(#dot-\#(color.rawValue))""#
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
