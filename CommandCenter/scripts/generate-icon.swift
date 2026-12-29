#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Generates a flat matte Material Paper Cut Command Center AppIcon.icns with a slate-teal squircle,
// clipped 45-degree cast shadow, matte instrument card, stepped bars, and crisp flat pulse line.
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
    cg.setFillColor(rgba(0x2D4245).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Clipped matte interior (zero gloss, zero bevel, zero inner glow)
    cg.saveGState()
    cg.addPath(squircle)
    cg.clip()

    cg.setFillColor(rgba(0x2D4245).cgColor)
    cg.fill(tileRect)

    // 45-degree flat cast shadow (anchored to rounded card 45-degree tangents)
    let shadowPath = CGMutablePath()
    shadowPath.addLines(between: [
        pt(21.90, 73.10), pt(78.10, 26.90), pt(108.10, 56.90), pt(51.90, 103.10)
    ])
    shadowPath.closeSubpath()
    cg.addPath(shadowPath)
    cg.setFillColor(rgba(0x1D2C2E).cgColor)
    cg.fillPath()

    // Matte instrument display card (#1E2C2E)
    let cardRect = rect(20, 25, 60, 50)
    let cardR = unit(6)
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cardR, cornerHeight: cardR, transform: nil)
    cg.addPath(cardPath)
    cg.setFillColor(rgba(0x1E2C2E).cgColor)
    cg.fillPath()

    cg.saveGState()
    cg.addPath(cardPath)
    cg.clip()

    // Top chrome strip
    cg.setFillColor(rgba(0x3E585B).cgColor)
    cg.fill(rect(20, 25, 60, 11))

    // Flat status dots (omitted at <=32px to avoid visual clutter)
    if size >= 64 {
        let dotR = unit(2.2)
        let dots: [(CGFloat, UInt32)] = [
            (28, 0xE07A5F),
            (35, 0xE2B866),
            (42, 0x8DC288)
        ]
        for (sx, hex) in dots {
            let c = pt(sx, 30.5)
            cg.setFillColor(rgba(hex).cgColor)
            cg.fillEllipse(in: CGRect(x: c.x - dotR, y: c.y - dotR, width: dotR * 2, height: dotR * 2))
        }
    }

    // Flat stepped telemetry bars (#3D6962)
    let barR = unit(1.5)
    let stepBars: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (26, 62, 7, 7),
        (36, 57, 7, 12),
        (46, 60, 7, 9),
        (56, 55, 7, 14),
        (66, 59, 7, 10)
    ]
    cg.setFillColor(rgba(0x3D6962).cgColor)
    for (sx, sy, sw, sh) in stepBars {
        cg.addPath(CGPath(roundedRect: rect(sx, sy, sw, sh), cornerWidth: barR, cornerHeight: barR, transform: nil))
        cg.fillPath()
    }

    // Crisp solid heartbeat polyline (no shadow/glow)
    let pulsePath = CGMutablePath()
    pulsePath.addLines(between: [
        pt(24, 52), pt(35, 52), pt(41, 44), pt(48, 60),
        pt(56, 41), pt(63, 54), pt(76, 54)
    ])
    cg.addPath(pulsePath)
    cg.setStrokeColor(rgba(0x98CA8E).cgColor)
    cg.setLineWidth(size >= 64 ? unit(4.2) : max(1.4, unit(5.6)))
    cg.setLineCap(.round)
    cg.setLineJoin(.round)
    cg.strokePath()

    cg.restoreGState()
    cg.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let tempDir = fm.temporaryDirectory.appendingPathComponent("CommandCenterIcon-\(UUID().uuidString)")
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
