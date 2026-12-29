#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Generates a flat matte Material Paper Cut Files AppIcon.icns with a pine squircle,
// clipped 45-degree cast shadow, layered matte folder paper, and 2x2 split-pane inlay.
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

    let minX = rect.minX, maxX = rect.maxX
    let minY = rect.minY, maxY = rect.maxY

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
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}

func renderAppIcon(size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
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
    cg.setFillColor(rgba(0x367A68).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Clipped matte interior (zero gloss, zero bevel, zero inner blur)
    cg.saveGState()
    cg.addPath(squircle)
    cg.clip()

    cg.setFillColor(rgba(0x367A68).cgColor)
    cg.fill(tileRect)

    // 45-degree flat cast shadow
    let shadowPath = CGMutablePath()
    shadowPath.addLines(between: [
        pt(23, 74), pt(78, 36), pt(108, 66), pt(53, 104)
    ])
    shadowPath.closeSubpath()
    cg.addPath(shadowPath)
    cg.setFillColor(rgba(0x24574A).cgColor)
    cg.fillPath()

    // Back folder tab layer (#9CC9B7)
    let tabPath = CGMutablePath()
    tabPath.move(to: pt(22, 33))
    tabPath.addCurve(to: pt(28, 27), control1: pt(22, 29.5), control2: pt(24.5, 27))
    tabPath.addLine(to: pt(43, 27))
    tabPath.addLine(to: pt(49, 34))
    tabPath.addLine(to: pt(74, 34))
    tabPath.addCurve(to: pt(79, 39), control1: pt(77, 34), control2: pt(79, 36.2))
    tabPath.addLine(to: pt(79, 44))
    tabPath.addLine(to: pt(22, 44))
    tabPath.closeSubpath()
    cg.addPath(tabPath)
    cg.setFillColor(rgba(0x9CC9B7).cgColor)
    cg.fillPath()

    // Front flat paper flap (#F5F3EE)
    let frontRect = rect(21, 38, 58, 37)
    let frontR = unit(5)
    cg.addPath(CGPath(roundedRect: frontRect, cornerWidth: frontR, cornerHeight: frontR, transform: nil))
    cg.setFillColor(rgba(0xF5F3EE).cgColor)
    cg.fillPath()

    // Inlaid 2x2 split-pane blocks (wider gap at <=32px so all four panes stay crisp)
    let paneR = unit(2)
    let panes: [(CGRect, UInt32)]
    if size >= 64 {
        panes = [
            (rect(29, 45, 19, 10), 0x367A68),
            (rect(52, 45, 19, 10), 0x63A38F),
            (rect(29, 58, 19, 10), 0x63A38F),
            (rect(52, 58, 19, 10), 0x367A68)
        ]
    } else {
        panes = [
            (rect(28, 44, 19, 10), 0x367A68),
            (rect(53, 44, 19, 10), 0x63A38F),
            (rect(28, 59, 19, 10), 0x63A38F),
            (rect(53, 59, 19, 10), 0x367A68)
        ]
    }
    for (paneRect, color) in panes {
        cg.addPath(CGPath(roundedRect: paneRect, cornerWidth: paneR, cornerHeight: paneR, transform: nil))
        cg.setFillColor(rgba(color).cgColor)
        cg.fillPath()
    }

    cg.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let tempDir = fm.temporaryDirectory.appendingPathComponent("FilesIcon-\(UUID().uuidString)")
let iconsetURL = tempDir.appendingPathComponent("AppIcon.iconset")
try fm.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tempDir) }

let sizes: [(name: String, px: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for item in sizes {
    let rep = renderAppIcon(size: item.px)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fputs("Failed to render \(item.name)\n", stderr)
        exit(1)
    }
    try png.write(to: iconsetURL.appendingPathComponent(item.name))
}

let outIcnsURL = URL(fileURLWithPath: outputIcnsPath)
try fm.createDirectory(at: outIcnsURL.deletingLastPathComponent(), withIntermediateDirectories: true)

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconsetURL.path, "-o", outIcnsURL.path]
try iconutil.run()
iconutil.waitUntilExit()

if iconutil.terminationStatus != 0 {
    fputs("iconutil failed with status \(iconutil.terminationStatus)\n", stderr)
    exit(1)
}
print("Generated \(outIcnsURL.path)")
