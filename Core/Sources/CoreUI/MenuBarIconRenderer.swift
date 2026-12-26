import AppKit
import CoreGraphics
import Foundation

public enum MenuBarIconRenderer {
    /// Renders a crisp template vector mark: a clean 18×18pt rounded square enclosing
    /// a 2×2 window-snap / command grid, plus a subtle lightning bolt badge (24×18pt)
    /// when Red Bull keep-awake mode is enabled.
    @MainActor
    public static func makeStatusBarImage(redBullEnabled: Bool = false) -> NSImage {
        let size = NSSize(width: redBullEnabled ? 24 : 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let gridRect = CGRect(x: 0, y: 0, width: 18, height: 18)
            drawVectorMark(in: ctx, rect: gridRect)
            if redBullEnabled {
                drawLightningBadge(in: ctx, in: CGRect(x: 17.5, y: 3.0, width: 6.5, height: 12.0))
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func drawLightningBadge(in ctx: CGContext, in rect: CGRect) {
        let path = CGMutablePath()
        // Crisp vertical bolt inside rect (non-flipped CG coordinates: y increases upward)
        let x0 = rect.minX
        let w = rect.width
        let y0 = rect.minY
        let h = rect.height
        path.move(to: CGPoint(x: x0 + w * 0.62, y: y0 + h * 0.98))
        path.addLine(to: CGPoint(x: x0 + w * 0.14, y: y0 + h * 0.48))
        path.addLine(to: CGPoint(x: x0 + w * 0.48, y: y0 + h * 0.48))
        path.addLine(to: CGPoint(x: x0 + w * 0.34, y: y0 + h * 0.02))
        path.addLine(to: CGPoint(x: x0 + w * 0.88, y: y0 + h * 0.56))
        path.addLine(to: CGPoint(x: x0 + w * 0.52, y: y0 + h * 0.56))
        path.closeSubpath()

        ctx.saveGState()
        ctx.setShouldAntialias(true)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()
    }

    private static func drawVectorMark(in ctx: CGContext, rect: CGRect) {
        let frameInset: CGFloat = 1.5
        let frameRect = rect.insetBy(dx: frameInset, dy: frameInset)
        let frameRadius: CGFloat = 3.25

        let outerPath = CGPath(
            roundedRect: frameRect,
            cornerWidth: frameRadius,
            cornerHeight: frameRadius,
            transform: nil
        )

        ctx.saveGState()
        ctx.setShouldAntialias(true)
        ctx.setStrokeColor(NSColor.black.cgColor)
        ctx.setLineWidth(1.25)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.addPath(outerPath)
        ctx.strokePath()

        // 2x2 window-snap / command grid centered inside the rounded square
        let tileSize: CGFloat = 4.0
        let tileGap: CGFloat = 1.5
        let gridSpan = tileSize * 2.0 + tileGap
        let originX = rect.midX - gridSpan * 0.5
        let originY = rect.midY - gridSpan * 0.5
        let tileRadius: CGFloat = 1.0

        ctx.setFillColor(NSColor.black.cgColor)
        for row in 0..<2 {
            for col in 0..<2 {
                let tileRect = CGRect(
                    x: originX + CGFloat(col) * (tileSize + tileGap),
                    y: originY + CGFloat(row) * (tileSize + tileGap),
                    width: tileSize,
                    height: tileSize
                )
                let tilePath = CGPath(
                    roundedRect: tileRect,
                    cornerWidth: tileRadius,
                    cornerHeight: tileRadius,
                    transform: nil
                )
                ctx.addPath(tilePath)
                ctx.fillPath()
            }
        }
        ctx.restoreGState()
    }
}
