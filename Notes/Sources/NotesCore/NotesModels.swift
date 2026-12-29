import Foundation

/// Optional per-directory metadata stored in `.notes-meta.json`.
public struct NotesMeta: Codable, Equatable, Sendable {
    public var order: [String]
    public var icons: [String: String]
    public var bookColor: String?

    public init(order: [String] = [], icons: [String: String] = [:], bookColor: String? = nil) {
        self.order = order
        self.icons = icons
        self.bookColor = bookColor
    }

    enum CodingKeys: String, CodingKey {
        case order
        case icons
        case bookColor
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.order = try container.decodeIfPresent([String].self, forKey: .order) ?? []
        self.icons = try container.decodeIfPresent([String: String].self, forKey: .icons) ?? [:]
        self.bookColor = try container.decodeIfPresent(String.self, forKey: .bookColor)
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
    public let color: String?
    public var chapters: [NotesChapterEntry]

    public init(
        url: URL,
        name: String,
        icon: String? = nil,
        color: String? = nil,
        chapters: [NotesChapterEntry] = []
    ) {
        self.url = url
        self.name = name
        self.icon = icon
        self.color = color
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
    public static let defaultEditorFontSize: Double = 15
    public static let minEditorFontSize: Double = 11
    public static let maxEditorFontSize: Double = 28

    public static func clampedEditorFontSize(_ value: Double) -> Double {
        guard value.isFinite else { return defaultEditorFontSize }
        return min(max(value, minEditorFontSize), maxEditorFontSize)
    }

    public var lastSelectedURL: String?
    public var sidebarWidth: Double
    public var collapsedURLs: [String]
    public var pinnedURLs: [String]
    public var recentURLs: [String]
    public var editorFontSize: Double

    public init(
        lastSelectedURL: String? = nil,
        sidebarWidth: Double = 220,
        collapsedURLs: [String] = [],
        pinnedURLs: [String] = [],
        recentURLs: [String] = [],
        editorFontSize: Double = NotesPersistedState.defaultEditorFontSize
    ) {
        self.lastSelectedURL = lastSelectedURL
        self.sidebarWidth = sidebarWidth
        self.collapsedURLs = collapsedURLs
        self.pinnedURLs = pinnedURLs
        self.recentURLs = recentURLs
        self.editorFontSize = Self.clampedEditorFontSize(editorFontSize)
    }

    enum CodingKeys: String, CodingKey {
        case lastSelectedURL
        case sidebarWidth
        case collapsedURLs
        case pinnedURLs
        case recentURLs
        case editorFontSize
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.lastSelectedURL = try container.decodeIfPresent(String.self, forKey: .lastSelectedURL)
        self.sidebarWidth = try container.decodeIfPresent(Double.self, forKey: .sidebarWidth) ?? 220
        self.collapsedURLs = try container.decodeIfPresent([String].self, forKey: .collapsedURLs) ?? []
        self.pinnedURLs = try container.decodeIfPresent([String].self, forKey: .pinnedURLs) ?? []
        self.recentURLs = try container.decodeIfPresent([String].self, forKey: .recentURLs) ?? []
        let rawFontSize = try container.decodeIfPresent(Double.self, forKey: .editorFontSize)
            ?? Self.defaultEditorFontSize
        self.editorFontSize = Self.clampedEditorFontSize(rawFontSize)
    }
}

/// Immutable point-in-time snapshot of a Markdown page stored privately outside `~/Notes`.
public struct NotesPageSnapshot: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var pagePath: String
    public var pageTitle: String
    public let createdAt: Date
    public let content: String
    public let reason: String?

    public init(
        id: UUID = UUID(),
        pagePath: String,
        pageTitle: String,
        createdAt: Date = Date(),
        content: String,
        reason: String? = nil
    ) {
        self.id = id
        self.pagePath = pagePath
        self.pageTitle = pageTitle
        self.createdAt = createdAt
        self.content = content
        self.reason = reason
    }
}

/// Private backup metadata for an exclusive inline asset attached to a deleted page.
public struct NotesDeletedAssetRecord: Codable, Equatable, Sendable {
    public let originalRelativePath: String
    public let blobFileName: String

    public init(originalRelativePath: String, blobFileName: String) {
        self.originalRelativePath = originalRelativePath
        self.blobFileName = blobFileName
    }
}

/// Recoverable record for a deleted page or standalone diagram stored privately outside `~/Notes`.
public struct NotesDeletedPageRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let bookName: String
    public let chapterName: String
    public let originalPath: String
    public let isStandaloneDiagram: Bool
    public let deletedAt: Date
    public let content: String
    public let assets: [NotesDeletedAssetRecord]

    public init(
        id: UUID = UUID(),
        title: String,
        bookName: String,
        chapterName: String,
        originalPath: String,
        isStandaloneDiagram: Bool = false,
        deletedAt: Date = Date(),
        content: String,
        assets: [NotesDeletedAssetRecord] = []
    ) {
        self.id = id
        self.title = title
        self.bookName = bookName
        self.chapterName = chapterName
        self.originalPath = originalPath
        self.isStandaloneDiagram = isStandaloneDiagram
        self.deletedAt = deletedAt
        self.content = content
        self.assets = assets
    }
}

/// Parsed wiki-link reference (`[[Target]]`, `[[Target|Alias]]`, `[[Chapter/Target#Heading]]`).
public struct ParsedWikiLink: Equatable, Hashable, Sendable {
    public let pageTarget: String
    public let headingTarget: String?

    public init(pageTarget: String, headingTarget: String? = nil) {
        self.pageTarget = pageTarget
        self.headingTarget = headingTarget
    }

    public var normalizedKey: String {
        Self.normalizeKey(pageTarget)
    }

    public static func normalizeKey(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}

/// Fast wiki-link parser that ignores fenced code blocks and inline code spans.
public enum NotesWikiLinkParser {
    public static func parseTarget(_ raw: String) -> ParsedWikiLink? {
        var working = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !working.isEmpty else { return nil }

        if working.hasPrefix("[["), working.hasSuffix("]]"), working.count >= 4 {
            working = String(working.dropFirst(2).dropLast(2))
        }

        // Strip display alias `[[Page|Alias]]`
        if let pipeIdx = working.firstIndex(of: "|") {
            working = String(working[..<pipeIdx])
        }

        // Separate optional `#Heading`
        var heading: String?
        if let hashIdx = working.firstIndex(of: "#") {
            let rawHeading = String(working[working.index(after: hashIdx)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            heading = rawHeading.isEmpty ? nil : rawHeading
            working = String(working[..<hashIdx])
        }

        var cleanedTarget = working
            .replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        while cleanedTarget.hasPrefix("/") {
            cleanedTarget.removeFirst()
        }
        while cleanedTarget.hasSuffix("/") {
            cleanedTarget.removeLast()
        }
        if cleanedTarget.lowercased().hasSuffix(".md") {
            cleanedTarget = String(cleanedTarget.dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let segments = cleanedTarget
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        cleanedTarget = segments.joined(separator: "/")

        if cleanedTarget.isEmpty && heading == nil {
            return nil
        }
        return ParsedWikiLink(pageTarget: cleanedTarget, headingTarget: heading)
    }

    /// Extracts normalized outgoing wiki-link target keys from raw Markdown text, skipping code fences and inline code.
    public static func extractNormalizedTargets(from markdown: String) -> Set<String> {
        var targets: Set<String> = []
        var inFence = false
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        for line in normalized.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inFence.toggle()
                continue
            }
            if inFence { continue }
            extractFromLine(line, into: &targets)
        }
        return targets
    }

    /// Extracts normalized outgoing wiki-link target keys directly from an in-memory `MarkdownDocument` without disk I/O.
    public static func extractNormalizedTargets(from document: MarkdownDocument) -> Set<String> {
        var targets: Set<String> = []
        for block in document.blocks {
            switch block.kind {
            case let .paragraph(spans),
                 let .heading(_, spans),
                 let .bulletItem(_, spans),
                 let .numberedItem(_, spans),
                 let .checklistItem(_, _, spans),
                 let .quote(spans),
                 let .callout(_, _, spans):
                // Concatenate non-code spans with a separator where code spans sit so `[[a` + `b]]` across code cannot merge.
                var segment = ""
                for span in spans {
                    if span.styles.contains(.code) {
                        if !segment.isEmpty {
                            extractFromLine(segment, into: &targets)
                            segment = ""
                        }
                    } else {
                        segment += span.text
                    }
                    if let url = span.linkURL {
                        extractWikiSchemeTarget(fromLinkURL: url, into: &targets)
                    }
                }
                if !segment.isEmpty {
                    extractFromLine(segment, into: &targets)
                }
            case let .toggle(summary, body):
                for spans in [summary, body] {
                    var segment = ""
                    for span in spans {
                        if span.styles.contains(.code) {
                            if !segment.isEmpty {
                                extractFromLine(segment, into: &targets)
                                segment = ""
                            }
                        } else {
                            segment += span.text
                        }
                        if let url = span.linkURL {
                            extractWikiSchemeTarget(fromLinkURL: url, into: &targets)
                        }
                    }
                    if !segment.isEmpty {
                        extractFromLine(segment, into: &targets)
                    }
                }
            case let .rawMarkdown(raw):
                targets.formUnion(extractNormalizedTargets(from: raw))
            case .codeBlock, .divider, .diagram, .image:
                break
            }
        }
        return targets
    }

    private static func extractWikiSchemeTarget(fromLinkURL url: String, into targets: inout Set<String>) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawPayload: String?
        if trimmed.lowercased().hasPrefix("wiki:") {
            rawPayload = String(trimmed.dropFirst(5))
        } else if trimmed.lowercased().hasPrefix("notes://") {
            rawPayload = String(trimmed.dropFirst(8))
        } else {
            rawPayload = nil
        }
        guard let payload = rawPayload?.removingPercentEncoding ?? rawPayload,
              let parsed = parseTarget(payload),
              !parsed.pageTarget.isEmpty else {
            return
        }
        targets.insert(parsed.normalizedKey)
    }

    private static func extractFromLine(_ line: String, into targets: inout Set<String>) {
        let chars = Array(line)
        var i = 0
        var inInlineCode = false

        while i < chars.count {
            let ch = chars[i]
            if ch == "`" {
                inInlineCode.toggle()
                i += 1
                continue
            }
            if inInlineCode {
                i += 1
                continue
            }

            // Skip embedded image syntax `![[...]]`
            if ch == "!", i + 2 < chars.count, chars[i + 1] == "[", chars[i + 2] == "[" {
                if let close = findDoubleBracketClose(in: chars, from: i + 3) {
                    i = close + 2
                    continue
                }
            }

            // Match `[[...]]`
            if ch == "[", i + 1 < chars.count, chars[i + 1] == "[" {
                if let close = findDoubleBracketClose(in: chars, from: i + 2) {
                    let inner = String(chars[(i + 2)..<close])
                    if let parsed = parseTarget(inner), !parsed.pageTarget.isEmpty {
                        targets.insert(parsed.normalizedKey)
                    }
                    i = close + 2
                    continue
                }
            }

            // Also inspect markdown links `[label](wiki:Target)` in raw lines
            if ch == "[", let closeBracket = findChar("]", in: chars, from: i + 1),
               closeBracket + 1 < chars.count, chars[closeBracket + 1] == "(",
               let closeParen = findChar(")", in: chars, from: closeBracket + 2) {
                let linkURL = String(chars[(closeBracket + 2)..<closeParen])
                extractWikiSchemeTarget(fromLinkURL: linkURL, into: &targets)
            }

            i += 1
        }
    }

    private static func findDoubleBracketClose(in chars: [Character], from start: Int) -> Int? {
        var idx = start
        while idx + 1 < chars.count {
            if chars[idx] == "\n" || chars[idx] == "[" {
                return nil
            }
            if chars[idx] == "]", chars[idx + 1] == "]" {
                return idx
            }
            idx += 1
        }
        return nil
    }

    private static func findChar(_ target: Character, in chars: [Character], from start: Int) -> Int? {
        var idx = start
        while idx < chars.count {
            if chars[idx] == "\n" { return nil }
            if chars[idx] == target { return idx }
            idx += 1
        }
        return nil
    }
}
