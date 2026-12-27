import AppKit
@_exported import DotfilesUI
import NotesCore
import SwiftUI

public typealias NotesThemePalette = DotfilesThemePalette
public typealias NotesThemeMonitor = DotfilesThemeMonitor

public extension NotesDiagramColor {
    var displayName: String {
        switch self {
        case .surface: return "Surface"
        case .neutral: return "Neutral"
        case .red: return "Red"
        case .orange: return "Orange"
        case .yellow: return "Yellow"
        case .green: return "Green"
        case .aqua: return "Aqua"
        case .blue: return "Blue"
        case .purple: return "Purple"
        }
    }

    var semanticColor: DotfilesSemanticColor {
        switch self {
        case .surface, .neutral: return .neutral
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .aqua: return .aqua
        case .blue: return .blue
        case .purple: return .purple
        }
    }

    func strokeColor(in theme: NotesThemePalette) -> Color {
        switch self {
        case .surface: return theme.cardBorderColor
        case .neutral: return theme.fgMutedColor
        case .red, .orange, .yellow, .green, .aqua, .blue, .purple:
            return theme.chartStrokeColor(for: semanticColor)
        }
    }

    func fillColor(in theme: NotesThemePalette, subtle: Bool = true) -> Color {
        switch self {
        case .surface:
            return theme.bg1Color
        case .neutral:
            return subtle ? theme.bg2Color : theme.fgMutedColor.opacity(0.28)
        case .red, .orange, .yellow, .green, .aqua, .blue, .purple:
            let base = theme.chartStrokeColor(for: semanticColor)
            return base.opacity(subtle ? (!theme.isDark ? 0.14 : 0.20) : 0.85)
        }
    }

    func hexStroke(in theme: NotesThemePalette) -> String {
        theme.diagramThemeHex.strokeHex(for: self)
    }

    func hexFill(in theme: NotesThemePalette) -> String {
        theme.diagramThemeHex.fillHex(for: self)
    }
}

public extension NotesThemePalette {
    var diagramThemeHex: DiagramThemeHex {
        DiagramThemeHex(
            background: bg,
            foreground: fg,
            muted: grey,
            grid: bg3,
            surfaceFill: bg1,
            neutralStroke: grey2,
            red: red,
            orange: orange,
            yellow: yellow,
            green: green,
            aqua: aqua,
            blue: blue,
            purple: purple,
            isLight: !isDark
        )
    }
}

public extension DiagramSVGExporter {
    static func exportSVG(document: DiagramDocument, palette: NotesThemePalette) -> String {
        exportSVG(document: document, theme: palette.diagramThemeHex)
    }
}
