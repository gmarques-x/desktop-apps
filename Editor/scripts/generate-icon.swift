#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Generates a flat matte Material Paper Cut Editor AppIcon.icns with a plum squircle,
// clipped 45-degree cast shadow, dog-eared paper sheet, subtle gutter, and flat syntax bars.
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
    cg.setFillColor(rgba(0x6C4C7D).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Clipped matte interior (zero gloss, zero bevel, zero inner blur)
    cg.saveGState()
    cg.addPath(squircle)
    cg.clip()

    cg.setFillColor(rgba(0x6C4C7D).cgColor)
    cg.fill(tileRect)

    // 45-degree flat cast shadow
    let shadowPath = CGMutablePath()
    shadowPath.addLines(between: [
        pt(26, 77), pt(60, 22), pt(105, 67), pt(56, 107)
    ])
    shadowPath.closeSubpath()
    cg.addPath(shadowPath)
    cg.setFillColor(rgba(0x4D335B).cgColor)
    cg.fillPath()

    // Dog-eared matte paper document (#F5F3EE)
    let docPath = CGMutablePath()
    docPath.move(to: pt(29, 22))
    docPath.addLine(to: pt(60, 22))
    docPath.addLine(to: pt(75, 37))
    docPath.addLine(to: pt(75, 74))
    docPath.addQuadCurve(to: pt(71, 78), control: pt(75, 78))
    docPath.addLine(to: pt(29, 78))
    docPath.addQuadCurve(to: pt(25, 74), control: pt(25, 78))
    docPath.addLine(to: pt(25, 26))
    docPath.addQuadCurve(to: pt(29, 22), control: pt(25, 22))
    docPath.closeSubpath()

    cg.addPath(docPath)
    cg.setFillColor(rgba(0xF5F3EE).cgColor)
    cg.fillPath()

    // Interior sheet details clipped to document silhouette
    cg.saveGState()
    cg.addPath(docPath)
    cg.clip()

    // Left gutter strip
    cg.setFillColor(rgba(0xE3DAE8).cgColor)
    cg.fill(rect(25, 22, 11, 56))

    // Dog-ear folded corner triangle
    let foldPath = CGMutablePath()
    foldPath.addLines(between: [pt(60, 22), pt(75, 37), pt(60, 37)])
    foldPath.closeSubpath()
    cg.addPath(foldPath)
    cg.setFillColor(rgba(0xC9B9D4).cgColor)
    cg.fillPath()

    // Flat syntax bars (3 bold bars at <=32px to prevent vertical bleed)
    let bars: [(y: CGFloat, w: CGFloat, h: CGFloat, color: UInt32)]
    if size >= 64 {
        bars = [
            (34, 15, 5, 0x8C5CA3),
            (44, 26, 5, 0x3E8E72),
            (54, 20, 5, 0x3B80A6),
            (64, 24, 5, 0xD47F4A)
        ]
    } else {
        bars = [
            (35, 16, 7, 0x8C5CA3),
            (49, 26, 7, 0x3E8E72),
            (63, 22, 7, 0xD47F4A)
        ]
    }
    for bar in bars {
        let barRect = rect(41, bar.y, bar.w, bar.h)
        let barR = barRect.height * 0.4
        cg.addPath(CGPath(roundedRect: barRect, cornerWidth: barR, cornerHeight: barR, transform: nil))
        cg.setFillColor(rgba(bar.color).cgColor)
        cg.fillPath()
    }
    cg.restoreGState()

    cg.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let tempDir = fm.temporaryDirectory.appendingPathComponent("EditorIcon-\(UUID().uuidString)")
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
