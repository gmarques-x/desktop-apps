#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Generates a flat matte Material Paper Cut Notes AppIcon.icns with a warm ochre squircle,
// clipped 45-degree cast shadow, warm paper card, sage binding band, and 3-node graph.
// Usage: swift scripts/generate-icon.swift <output.icns>

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output.icns>\n", stderr)
    exit(1)
}

let outputIcnsPath = CommandLine.arguments[1]
let fm = FileManager.default

func continuousSquircle(in rect: CGRect, cornerRadius r: CGFloat) -> CGPath {
    let clamped = min(r, min(rect.width, rect.height) / 2.0)
    let ext = min(clamped * 1.28, min(rect.width, rect.height) / 2.0)
    let c = clamped * 0.45
    let minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
    let p = CGMutablePath()
    p.move(to: CGPoint(x: minX + ext, y: minY))
    p.addLine(to: CGPoint(x: maxX - ext, y: minY))
    p.addCurve(to: CGPoint(x: maxX, y: minY + ext), control1: CGPoint(x: maxX - c, y: minY), control2: CGPoint(x: maxX, y: minY + c))
    p.addLine(to: CGPoint(x: maxX, y: maxY - ext))
    p.addCurve(to: CGPoint(x: maxX - ext, y: maxY), control1: CGPoint(x: maxX, y: maxY - c), control2: CGPoint(x: maxX - c, y: maxY))
    p.addLine(to: CGPoint(x: minX + ext, y: maxY))
    p.addCurve(to: CGPoint(x: minX, y: maxY - ext), control1: CGPoint(x: minX + c, y: maxY), control2: CGPoint(x: minX, y: maxY - c))
    p.addLine(to: CGPoint(x: minX, y: minY + ext))
    p.addCurve(to: CGPoint(x: minX + ext, y: minY), control1: CGPoint(x: minX, y: minY + c), control2: CGPoint(x: minX + c, y: minY))
    p.closeSubpath()
    return p
}

func rgba(_ hex: UInt32, alpha: CGFloat = 1.0) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
        green: CGFloat((hex >> 8) & 0xFF) / 255.0,
        blue: CGFloat(hex & 0xFF) / 255.0,
        alpha: alpha
    )
}

func renderAppIcon(size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    rep.size = NSSize(width: size, height: size)

    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let cg = context.cgContext
    cg.interpolationQuality = .high

    let s = CGFloat(size)
    let inset = s * 0.095
    let tileRect = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let squircle = continuousSquircle(in: tileRect, cornerRadius: tileRect.width * 0.2237)

    func unit(_ v: CGFloat) -> CGFloat { (v / 88.0) * tileRect.width }
    func pt(_ sx: CGFloat, _ sy: CGFloat) -> CGPoint {
        CGPoint(
            x: tileRect.minX + ((sx - 6.0) / 88.0) * tileRect.width,
            y: tileRect.maxY - ((sy - 6.0) / 88.0) * tileRect.height
        )
    }
    func rect(_ sx: CGFloat, _ sy: CGFloat, _ sw: CGFloat, _ sh: CGFloat) -> CGRect {
        CGRect(
            x: tileRect.minX + ((sx - 6.0) / 88.0) * tileRect.width,
            y: tileRect.maxY - ((sy + sh - 6.0) / 88.0) * tileRect.height,
            width: unit(sw),
            height: unit(sh)
        )
    }

    // Outer macOS tile drop shadow
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -s * 0.015),
        blur: s * 0.03,
        color: NSColor.black.withAlphaComponent(0.28).cgColor
    )
    cg.addPath(squircle)
    cg.setFillColor(rgba(0xC48938).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Clipped matte interior (zero gloss, zero bevel, zero inner blur)
    cg.saveGState()
    cg.addPath(squircle)
    cg.clip()

    cg.setFillColor(rgba(0xC48938).cgColor)
    cg.fill(tileRect)

    // 45-degree flat cast shadow (anchored to rounded card 45-degree tangents)
    let shadowPath = CGMutablePath()
    shadowPath.addLines(between: [
        pt(26.75, 76.25), pt(73.25, 23.75), pt(103.25, 53.75), pt(56.75, 106.25)
    ])
    shadowPath.closeSubpath()
    cg.addPath(shadowPath)
    cg.setFillColor(rgba(0x966524).cgColor)
    cg.fillPath()

    // Warm paper card (#FBF8F1)
    let cardRect = rect(25, 22, 50, 56)
    let cardR = unit(5.5)
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cardR, cornerHeight: cardR, transform: nil)
    cg.addPath(cardPath)
    cg.setFillColor(rgba(0xFBF8F1).cgColor)
    cg.fillPath()

    cg.saveGState()
    cg.addPath(cardPath)
    cg.clip()

    // Sage top binding strip (#4C7A63)
    cg.setFillColor(rgba(0x4C7A63).cgColor)
    cg.fill(rect(25, 22, 50, 10))

    // Prose lines (single bold title bar at <=32px)
    let lineR = unit(2)
    let lines: [(CGRect, UInt32)]
    if size >= 64 {
        lines = [
            (rect(32, 38, 24, 4.5), 0x383B39),
            (rect(32, 47, 35, 4.0), 0xB2ABA0)
        ]
    } else {
        lines = [
            (rect(32, 39, 32, 6.0), 0x383B39)
        ]
    }
    for (lineRect, color) in lines {
        cg.addPath(CGPath(roundedRect: lineRect, cornerWidth: lineR, cornerHeight: lineR, transform: nil))
        cg.setFillColor(rgba(color).cgColor)
        cg.fillPath()
    }

    // 3-node connected diagram motif
    let n1 = pt(35, 66)
    let n2 = pt(50, 58)
    let n3 = pt(65, 67)

    let edgePath = CGMutablePath()
    edgePath.addLines(between: [n1, n2, n3])
    cg.addPath(edgePath)
    cg.setStrokeColor(rgba(0x4C7A63).cgColor)
    cg.setLineWidth(size >= 64 ? unit(3.0) : max(1.2, unit(3.8)))
    cg.setLineCap(.round)
    cg.setLineJoin(.round)
    cg.strokePath()

    let nodeR = size >= 64 ? unit(4.2) : max(1.8, unit(5.2))
    let nodes: [(CGPoint, UInt32)] = [
        (n1, 0x4C7A63),
        (n2, 0x3B7A9E),
        (n3, 0xC96846)
    ]
    for (center, color) in nodes {
        cg.setFillColor(rgba(color).cgColor)
        cg.fillEllipse(in: CGRect(x: center.x - nodeR, y: center.y - nodeR, width: nodeR * 2, height: nodeR * 2))
    }

    cg.restoreGState()
    cg.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let tempDir = fm.temporaryDirectory.appendingPathComponent("NotesIcon-\(UUID().uuidString)")
let iconsetURL = tempDir.appendingPathComponent("AppIcon.iconset")
try fm.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tempDir) }

let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024)
]

for (name, px) in sizes {
    let rep = renderAppIcon(size: px)
    guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
    try png.write(to: iconsetURL.appendingPathComponent(name))
}

let outIcnsURL = URL(fileURLWithPath: outputIcnsPath)
try fm.createDirectory(at: outIcnsURL.deletingLastPathComponent(), withIntermediateDirectories: true)

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconsetURL.path, "-o", outIcnsURL.path]
try iconutil.run()
iconutil.waitUntilExit()
if iconutil.terminationStatus != 0 { exit(1) }
print("Generated \(outIcnsURL.path)")
