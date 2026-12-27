#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Generates a native macOS-style Notes AppIcon.icns with a deep Everforest moss-slate squircle,
// crisp warm off-white page card, clean typography bars, and a subtle connected-node diagram badge.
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
    let cs = CGColorSpaceCreateDeviceRGB()

    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.32).cgColor)
    cg.addPath(squircle)
    cg.setFillColor(rgba(0x1F2D28).cgColor)
    cg.fillPath()
    cg.restoreGState()

    cg.saveGState()
    cg.addPath(squircle)
    cg.clip()

    if let grad = CGGradient(colorsSpace: cs, colors: [rgba(0x527360).cgColor, rgba(0x1E2C27).cgColor] as CFArray, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(grad, start: CGPoint(x: tileRect.midX, y: tileRect.maxY), end: CGPoint(x: tileRect.midX, y: tileRect.minY), options: [])
    }

    if let sheen = CGGradient(colorsSpace: cs, colors: [rgba(0xE8F5DF, alpha: 0.16).cgColor, rgba(0xFFFFFF, alpha: 0.0).cgColor] as CFArray, locations: [0.0, 1.0]) {
        cg.drawRadialGradient(sheen, startCenter: CGPoint(x: tileRect.midX, y: tileRect.maxY - tileRect.height * 0.08), startRadius: 0, endCenter: CGPoint(x: tileRect.midX, y: tileRect.maxY - tileRect.height * 0.08), endRadius: tileRect.width * 0.72, options: [])
    }

    // Crisp warm off-white page card
    let sheetW = tileRect.width * 0.62
    let sheetH = tileRect.height * 0.66
    let sheetRect = CGRect(x: tileRect.midX - sheetW * 0.5, y: tileRect.midY - sheetH * 0.5, width: sheetW, height: sheetH)
    let sheetPath = CGPath(roundedRect: sheetRect, cornerWidth: s * 0.055, cornerHeight: s * 0.055, transform: nil)

    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.025, color: rgba(0x101815, alpha: 0.42).cgColor)
    cg.addPath(sheetPath)
    cg.setFillColor(rgba(0xFAF6EE).cgColor)
    cg.fillPath()
    cg.restoreGState()

    cg.saveGState()
    cg.addPath(sheetPath)
    cg.clip()

    // Subtle top accent band
    cg.setFillColor(rgba(0x83A878).cgColor)
    cg.fill(CGRect(x: sheetRect.minX, y: sheetRect.maxY - sheetH * 0.14, width: sheetW, height: sheetH * 0.14))

    // Clean prose lines
    let padX = sheetW * 0.13
    let lineH = size >= 64 ? max(1.6, sheetH * 0.058) : max(1.1, sheetH * 0.08)
    let lineSpecs: [(yFrac: CGFloat, wFrac: CGFloat, color: UInt32)] = size >= 64
        ? [
            (0.70, 0.50, 0x2F3B34),
            (0.56, 0.72, 0x9AA398),
            (0.45, 0.58, 0x9AA398)
        ]
        : [
            (0.64, 0.54, 0x2F3B34),
            (0.44, 0.68, 0x9AA398)
        ]
    for spec in lineSpecs {
        let r = CGRect(x: sheetRect.minX + padX, y: sheetRect.minY + sheetH * spec.yFrac, width: sheetW * spec.wFrac, height: lineH)
        cg.setFillColor(rgba(spec.color).cgColor)
        cg.addPath(CGPath(roundedRect: r, cornerWidth: lineH * 0.45, cornerHeight: lineH * 0.45, transform: nil))
        cg.fillPath()
    }

    // Mini 3-node connected diagram motif at bottom of card
    let n1 = CGPoint(x: sheetRect.minX + sheetW * 0.25, y: sheetRect.minY + sheetH * 0.22)
    let n2 = CGPoint(x: sheetRect.minX + sheetW * 0.50, y: sheetRect.minY + sheetH * 0.31)
    let n3 = CGPoint(x: sheetRect.minX + sheetW * 0.75, y: sheetRect.minY + sheetH * 0.19)

    cg.setStrokeColor(rgba(0x5E8C75).cgColor)
    cg.setLineWidth(max(1.2, sheetW * 0.032))
    cg.setLineCap(.round)
    cg.move(to: n1)
    cg.addLine(to: n2)
    cg.addLine(to: n3)
    cg.strokePath()

    let nodeR = max(2.2, sheetW * 0.072)
    let nodes: [(CGPoint, UInt32)] = [(n1, 0x4E8E6E), (n2, 0x4A88A8), (n3, 0xC87D4B)]
    for (pt, color) in nodes {
        let nr = CGRect(x: pt.x - nodeR, y: pt.y - nodeR, width: nodeR * 2, height: nodeR * 2)
        cg.setFillColor(rgba(color).cgColor)
        cg.fillEllipse(in: nr)
    }
    cg.restoreGState()

    let bevelInset = max(0.75, s * 0.008)
    let innerRect = tileRect.insetBy(dx: bevelInset, dy: bevelInset)
    cg.addPath(continuousSquircle(in: innerRect, cornerRadius: innerRect.width * 0.2237))
    cg.setStrokeColor(rgba(0xFFFFFF, alpha: 0.24).cgColor)
    cg.setLineWidth(max(1.0, s * 0.012))
    cg.strokePath()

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
