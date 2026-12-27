import Foundation

/// Optional per-directory metadata stored in `.notes-meta.json`.
public struct NotesMeta: Codable, Equatable, Sendable {
    public var order: [String]
    public var icons: [String: String]

    public init(order: [String] = [], icons: [String: String] = [:]) {
        self.order = order
        self.icons = icons
    }

    enum CodingKeys: String, CodingKey {
        case order
        case icons
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.order = try container.decodeIfPresent([String].self, forKey: .order) ?? []
        self.icons = try container.decodeIfPresent([String: String].self, forKey: .icons) ?? [:]
    }
}

/// Semantic color token stored inside `.diagram.json` so diagrams re-theme across all suite palettes.
public enum NotesDiagramColor: String, CaseIterable, Codable, Equatable, Sendable {
    case surface
    case neutral
    case red
    case orange
    case yellow
    case green
    case aqua
    case blue
    case purple
}

/// Pure hex palette mapping used by `DiagramSVGExporter` without coupling `NotesCore` to SwiftUI.
public struct DiagramThemeHex: Equatable, Sendable {
    public let background: String
    public let foreground: String
    public let muted: String
    public let grid: String
    public let surfaceFill: String
    public let neutralStroke: String
    public let red: String
    public let orange: String
    public let yellow: String
    public let green: String
    public let aqua: String
    public let blue: String
    public let purple: String
    public let isLight: Bool

    public init(
        background: String,
        foreground: String,
        muted: String,
        grid: String,
        surfaceFill: String,
        neutralStroke: String,
        red: String,
        orange: String,
        yellow: String,
        green: String,
        aqua: String,
        blue: String,
        purple: String,
        isLight: Bool = false
    ) {
        self.background = background
        self.foreground = foreground
        self.muted = muted
        self.grid = grid
        self.surfaceFill = surfaceFill
        self.neutralStroke = neutralStroke
        self.red = red
        self.orange = orange
        self.yellow = yellow
        self.green = green
        self.aqua = aqua
        self.blue = blue
        self.purple = purple
        self.isLight = isLight
    }

    public func strokeHex(for color: NotesDiagramColor) -> String {
        switch color {
        case .surface: return neutralStroke
        case .neutral: return muted
        case .red: return red
        case .orange: return orange
        case .yellow: return yellow
        case .green: return green
        case .aqua: return aqua
        case .blue: return blue
        case .purple: return purple
        }
    }

    public func fillHex(for color: NotesDiagramColor) -> String {
        switch color {
        case .surface: return surfaceFill
        case .neutral: return neutralStroke
        case .red: return red
        case .orange: return orange
        case .yellow: return yellow
        case .green: return green
        case .aqua: return aqua
        case .blue: return blue
        case .purple: return purple
        }
    }
}

/// A page (`.md`) or standalone diagram (`.diagram.json`) inside a Chapter.
public struct NotesPageEntry: Identifiable, Equatable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let title: String
    public let icon: String?
    public let isStandaloneDiagram: Bool

    public init(url: URL, title: String, icon: String? = nil, isStandaloneDiagram: Bool = false) {
        self.url = url
        self.title = title
        self.icon = icon
        self.isStandaloneDiagram = isStandaloneDiagram
    }
}

/// A Chapter (second-level directory) inside a Book.
public struct NotesChapterEntry: Identifiable, Equatable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let name: String
    public let icon: String?
    public var items: [NotesPageEntry]

    public init(url: URL, name: String, icon: String? = nil, items: [NotesPageEntry] = []) {
        self.url = url
        self.name = name
        self.icon = icon
        self.items = items
    }
}

/// A Book (top-level directory) inside `~/Notes`.
public struct NotesBookEntry: Identifiable, Equatable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let name: String
    public let icon: String?
    public var chapters: [NotesChapterEntry]

    public init(url: URL, name: String, icon: String? = nil, chapters: [NotesChapterEntry] = []) {
        self.url = url
        self.name = name
        self.icon = icon
        self.chapters = chapters
    }
}

/// Search match across Book/Chapter/Page titles and Markdown content.
public struct NotesSearchResult: Identifiable, Equatable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let bookName: String
    public let chapterName: String
    public let title: String
    public let snippet: String
    public let isStandaloneDiagram: Bool

    public init(
        url: URL,
        bookName: String,
        chapterName: String,
        title: String,
        snippet: String,
        isStandaloneDiagram: Bool = false
    ) {
        self.url = url
        self.bookName = bookName
        self.chapterName = chapterName
        self.title = title
        self.snippet = snippet
        self.isStandaloneDiagram = isStandaloneDiagram
    }
}

/// Persisted UI workspace state (stored outside `~/Notes` in XDG state).
public struct NotesPersistedState: Codable, Equatable, Sendable {
    public var lastSelectedURL: String?
    public var sidebarWidth: Double
    public var collapsedURLs: [String]

    public init(
        lastSelectedURL: String? = nil,
        sidebarWidth: Double = 220,
        collapsedURLs: [String] = []
    ) {
        self.lastSelectedURL = lastSelectedURL
        self.sidebarWidth = sidebarWidth
        self.collapsedURLs = collapsedURLs
    }

    enum CodingKeys: String, CodingKey {
        case lastSelectedURL
        case sidebarWidth
        case collapsedURLs
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.lastSelectedURL = try container.decodeIfPresent(String.self, forKey: .lastSelectedURL)
        self.sidebarWidth = try container.decodeIfPresent(Double.self, forKey: .sidebarWidth) ?? 220
        self.collapsedURLs = try container.decodeIfPresent([String].self, forKey: .collapsedURLs) ?? []
    }
}
