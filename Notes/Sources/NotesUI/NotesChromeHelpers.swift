import AppKit
import Foundation
import NotesCore
import SwiftUI

// MARK: - Chrome Metrics & Typography

public enum NotesChromeMetrics {
    public static let headerHeight: CGFloat = 46
    public static let trafficLightInset: CGFloat = 76
    public static let narrowBreakpoint: CGFloat = 690
    public static let compactBreakpoint: CGFloat = 860
    public static let ultraCompactBreakpoint: CGFloat = 520
    public static let minWindowWidth: CGFloat = 420
    public static let minWindowHeight: CGFloat = 440

    public static let minSidebarWidth: CGFloat = 180
    public static let maxSidebarWidth: CGFloat = 420
    public static let minDesktopPaperWidth: CGFloat = 340

    public static func maxDockedSidebarWidth(forTotalWindowWidth totalWidth: CGFloat) -> CGFloat {
        let available = totalWidth - minDesktopPaperWidth
        return max(minSidebarWidth, min(maxSidebarWidth, floor(available)))
    }

    public static func clampedSidebarWidth(
        _ proposed: CGFloat,
        maxAvailableWidth: CGFloat? = nil
    ) -> CGFloat {
        guard proposed.isFinite else { return DotfilesDesignTokens.sidebarDefaultWidth }
        let upper = max(minSidebarWidth, min(maxSidebarWidth, maxAvailableWidth ?? maxSidebarWidth))
        return round(min(max(proposed, minSidebarWidth), upper))
    }

    public static let defaultEditorFontSize: Double = 15
    public static let editorFontSizeRange: ClosedRange<Double> = 12...24
    public static let editorFontSizePresets: [Double] = [13, 14, 15, 16, 18, 20]

    public static func clampedEditorFontSize(_ value: Double) -> Double {
        min(max(value, editorFontSizeRange.lowerBound), editorFontSizeRange.upperBound)
    }
}

// MARK: - Book Spine Colors & Custom Icons

public enum NotesBookCustomIcon: Equatable, Sendable {
    case sfSymbol(String)
    case emoji(String)
}

public enum NotesBookSpineStyle {
    /// Warm editorial cover palette mapped into semantic theme tokens.
    public static let paletteOrder: [DotfilesSemanticColor] = [
        .orange,
        .green,
        .blue,
        .purple,
        .aqua,
        .yellow,
        .red
    ]

    private static let defaultBookSymbolNames: Set<String> = [
        "book",
        "book.closed",
        "book.fill",
        "book.closed.fill"
    ]

    /// Deterministic FNV-1a 64-bit hash so book spine colors remain stable across launches.
    public static func stableHash(_ value: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return hash
    }

    public static func stableSemanticColor(forBookName name: String) -> DotfilesSemanticColor {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return paletteOrder[0] }
        let idx = Int(stableHash(normalized) % UInt64(paletteOrder.count))
        return paletteOrder[idx]
    }

    public static func semanticColor(for paletteColor: NotesBookPaletteColor) -> DotfilesSemanticColor {
        switch paletteColor {
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .aqua: return .aqua
        case .blue: return .blue
        case .purple: return .purple
        }
    }

    public static func coverSRGB(
        forBookName name: String,
        customColor: String? = nil,
        theme: NotesThemePalette
    ) -> SRGBColor {
        if let parsed = NotesBookColorValue(rawValue: customColor) {
            switch parsed {
            case let .preset(paletteColor):
                return theme.chartStrokeSRGB(for: semanticColor(for: paletteColor))
            case let .hex(hex):
                if let srgb = SRGBColor(hex: hex) {
                    return srgb
                }
            }
        }
        let semantic = stableSemanticColor(forBookName: name)
        return theme.chartStrokeSRGB(for: semantic)
    }

    public static func coverColor(
        forBookName name: String,
        customColor: String? = nil,
        theme: NotesThemePalette
    ) -> Color {
        coverSRGB(forBookName: name, customColor: customColor, theme: theme).swiftUIColor
    }

    public static func coverInkSRGB(on fill: SRGBColor, theme: NotesThemePalette) -> SRGBColor {
        DotfilesContrast.bestInk(
            on: fill,
            preferredDarkInk: theme.isDark ? theme.bgDimSRGB : nil,
            minRatio: 4.5
        )
    }

    public static func coverInkColor(
        forBookName name: String,
        customColor: String? = nil,
        theme: NotesThemePalette
    ) -> Color {
        let fill = coverSRGB(forBookName: name, customColor: customColor, theme: theme)
        return coverInkSRGB(on: fill, theme: theme).swiftUIColor
    }

    public static func coverBorderColor(on fill: SRGBColor, theme: NotesThemePalette) -> Color {
        if theme.isDark && fill.contrastRatio(against: theme.bgDimSRGB) < 1.6 {
            return Color.white.opacity(0.28)
        }
        return Color.black.opacity(theme.isDark ? 0.32 : 0.16)
    }

    /// Resolves a custom book icon while treating nil, empty, or generic book symbols as default minimalist spine.
    public static func resolvedCustomIcon(for rawIcon: String?) -> NotesBookCustomIcon? {
        guard let rawIcon else { return nil }
        let trimmed = rawIcon.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !defaultBookSymbolNames.contains(trimmed.lowercased()) else {
            return nil
        }
        if NSImage(systemSymbolName: trimmed, accessibilityDescription: nil) != nil {
            return .sfSymbol(trimmed)
        }
        return .emoji(trimmed)
    }
}

/// Miniature hardcover book spine with deterministic or user-selected cover color and custom icon support.
public struct NotesBookSpineIcon: View {
    public let bookName: String
    public let customIcon: String?
    public let customColor: String?
    public let theme: NotesThemePalette
    public let scale: CGFloat

    public init(
        bookName: String,
        customIcon: String? = nil,
        customColor: String? = nil,
        theme: NotesThemePalette,
        scale: CGFloat = 1.0
    ) {
        self.bookName = bookName
        self.customIcon = customIcon
        self.customColor = customColor
        self.theme = theme
        self.scale = scale
    }

    public var body: some View {
        let coverSRGB = NotesBookSpineStyle.coverSRGB(
            forBookName: bookName,
            customColor: customColor,
            theme: theme
        )
        let cover = coverSRGB.swiftUIColor
        let ink = NotesBookSpineStyle.coverInkSRGB(on: coverSRGB, theme: theme).swiftUIColor
        let borderColor = NotesBookSpineStyle.coverBorderColor(on: coverSRGB, theme: theme)
        let resolvedIcon = NotesBookSpineStyle.resolvedCustomIcon(for: customIcon)
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 2 * scale,
            bottomLeadingRadius: 2 * scale,
            bottomTrailingRadius: 3 * scale,
            topTrailingRadius: 3 * scale,
            style: .continuous
        )

        ZStack {
            // Base cover fill with subtle diagonal sheen
            shape.fill(cover)
            shape.fill(
                LinearGradient(
                    colors: [Color.white.opacity(theme.isDark ? 0.14 : 0.22), Color.black.opacity(0.10)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )

            // Left spine crease + highlight rib
            HStack(spacing: 0) {
                Color.black.opacity(0.20)
                    .frame(width: 2.2 * scale)
                Color.white.opacity(0.32)
                    .frame(width: 0.9 * scale)
                Spacer(minLength: 0)
            }
            .clipShape(shape)

            // Cover graphic: custom icon or minimalist label bar
            if let resolvedIcon {
                Group {
                    switch resolvedIcon {
                    case let .sfSymbol(symbolName):
                        Image(systemName: symbolName)
                            .font(.system(size: 7.5 * scale, weight: .bold))
                            .foregroundStyle(ink.opacity(0.95))
                    case let .emoji(glyph):
                        Text(glyph)
                            .font(.system(size: 8.0 * scale))
                            .lineLimit(1)
                    }
                }
                .offset(x: 1.0 * scale, y: -0.6 * scale)
            } else {
                VStack(spacing: 0) {
                    RoundedRectangle(cornerRadius: 1 * scale, style: .continuous)
                        .fill(ink.opacity(0.68))
                        .frame(width: 6.5 * scale, height: 1.9 * scale)
                        .padding(.top, 3.8 * scale)
                        .padding(.leading, 2.8 * scale)
                    Spacer(minLength: 0)
                }
            }

            // Bottom cream page-edge strip
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 1 * scale, style: .continuous)
                    .fill(theme.isDark ? Color(white: 0.92, opacity: 0.72) : Color(red: 0.97, green: 0.94, blue: 0.86))
                    .frame(height: 1.6 * scale)
                    .padding(.leading, 2.2 * scale)
                    .padding(.trailing, 1.0 * scale)
                    .padding(.bottom, 1.0 * scale)
            }
        }
        .frame(width: 14 * scale, height: 17 * scale)
        .overlay(
            shape.strokeBorder(borderColor, lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(theme.isDark ? 0.22 : 0.08), radius: 1.2, y: 0.7)
        .accessibilityHidden(true)
    }
}

// MARK: - Page Outline Headings

public struct NotesOutlineHeading: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let level: Int
    public let title: String

    public init(id: UUID, level: Int, title: String) {
        self.id = id
        self.level = level
        self.title = title
    }
}

public enum NotesOutlineHelper {
    public static func extractHeadings(from document: MarkdownDocument?) -> [NotesOutlineHeading] {
        guard let document else { return [] }
        return document.blocks.compactMap { block in
            guard case let .heading(level, spans) = block.kind else { return nil }
            let text = spans.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let clampedLevel = min(max(level, 1), 4)
            return NotesOutlineHeading(id: block.id, level: clampedLevel, title: text)
        }
    }
}

// MARK: - Save & Conflict Feedback

public enum NotesSaveFeedbackState: Equatable, Sendable {
    case conflict
    case saving
    case saved

    public static func resolve(isDirty: Bool, hasConflict: Bool) -> NotesSaveFeedbackState {
        if hasConflict { return .conflict }
        if isDirty { return .saving }
        return .saved
    }

    public var label: String {
        switch self {
        case .conflict: return "Conflict"
        case .saving: return "Saving…"
        case .saved: return "Saved locally"
        }
    }

    public var tooltip: String {
        switch self {
        case .conflict: return "Page changed on disk — click to resolve conflict"
        case .saving: return "Saving changes locally…"
        case .saved: return "All changes saved locally"
        }
    }

    public var systemImage: String {
        switch self {
        case .conflict: return "exclamationmark.triangle.fill"
        case .saving: return "clock"
        case .saved: return "checkmark.circle"
        }
    }
}

// MARK: - Spotlight Search & Command Catalog

public enum NotesSpotlightCommandID: String, Equatable, Hashable, Sendable, CaseIterable {
    case newPage
    case dailyNote
    case newDiagram
    case moveCurrentPage
    case togglePinCurrentPage
    case openHistory
    case toggleFocusMode
    case toggleSidebar
    case newBook
    case createPageNamed
    case captureQuickNote
    case showOpenTasks
}

public struct NotesSpotlightCommand: Identifiable, Equatable, Sendable {
    public let id: String
    public let commandID: NotesSpotlightCommandID
    public let title: String
    public let subtitle: String
    public let systemImage: String
    public let shortcut: String?
    public let keywords: [String]
    public let payload: String?

    public init(
        commandID: NotesSpotlightCommandID,
        title: String,
        subtitle: String,
        systemImage: String,
        shortcut: String? = nil,
        keywords: [String] = [],
        payload: String? = nil
    ) {
        self.id = "cmd:\(commandID.rawValue):\(payload ?? "")"
        self.commandID = commandID
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.shortcut = shortcut
        self.keywords = keywords
        self.payload = payload
    }
}

public enum NotesSpotlightItem: Identifiable, Equatable, Sendable {
    case page(
        entry: NotesPageEntry,
        bookName: String,
        chapterName: String,
        snippet: String,
        isRecent: Bool
    )
    case command(NotesSpotlightCommand)
    case task(NotesTaskItem)

    public var id: String {
        switch self {
        case let .page(entry, _, _, _, _):
            return "page:\(entry.url.path)"
        case let .command(cmd):
            return cmd.id
        case let .task(task):
            return "task:\(task.id)"
        }
    }
}

public struct NotesSpotlightSection: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let items: [NotesSpotlightItem]

    public init(id: String, title: String, items: [NotesSpotlightItem]) {
        self.id = id
        self.title = title
        self.items = items
    }
}

public enum NotesQuickSearchSupport {
    public static func locateBookAndChapter(
        for url: URL,
        in books: [NotesBookEntry]
    ) -> (book: NotesBookEntry, chapter: NotesChapterEntry)? {
        for book in books {
            for chapter in book.chapters {
                if chapter.url == url || chapter.items.contains(where: { $0.url == url }) {
                    return (book, chapter)
                }
            }
        }
        return nil
    }

    public static func findEntry(url: URL, in books: [NotesBookEntry]) -> NotesPageEntry? {
        for book in books {
            for chapter in book.chapters {
                if let match = chapter.items.first(where: { $0.url == url }) {
                    return match
                }
            }
        }
        return nil
    }

    /// Finds non-overlapping case-insensitive, diacritic-insensitive occurrences of `query` in `text`.
    public static func highlightRanges(in text: String, query: String) -> [Range<String.Index>] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !text.isEmpty else { return [] }

        var ranges: [Range<String.Index>] = []
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let range = text.range(
                of: trimmed,
                options: [.caseInsensitive, .diacriticInsensitive],
                range: searchStart..<text.endIndex
              ) {
            ranges.append(range)
            guard range.upperBound > searchStart else { break }
            searchStart = range.upperBound
        }
        return ranges
    }

    /// Builds an `AttributedString` with highlighted query spans for Spotlight results.
    public static func highlightedAttributedString(
        text: String,
        query: String,
        baseColor: Color,
        highlightBackground: Color,
        highlightForeground: Color
    ) -> AttributedString {
        var attributed = AttributedString(text)
        attributed.foregroundColor = baseColor

        let ranges = highlightRanges(in: text, query: query)
        for range in ranges {
            if let attrRange = Range(range, in: attributed) {
                attributed[attrRange].backgroundColor = highlightBackground
                attributed[attrRange].foregroundColor = highlightForeground
            }
        }
        return attributed
    }

    /// Fast in-memory title/path filter used immediately while disk full-text search runs asynchronously.
    public static func instantTitleMatches(query: String, books: [NotesBookEntry]) -> [NotesSearchResult] {
        let trimmed = normalizedSearchQuery(query)
        guard !trimmed.isEmpty else { return [] }
        var matches: [NotesSearchResult] = []
        for book in books {
            for chapter in book.chapters {
                for item in chapter.items {
                    if item.title.localizedCaseInsensitiveContains(trimmed)
                        || chapter.name.localizedCaseInsensitiveContains(trimmed)
                        || book.name.localizedCaseInsensitiveContains(trimmed) {
                        matches.append(
                            NotesSearchResult(
                                url: item.url,
                                bookName: book.name,
                                chapterName: chapter.name,
                                title: item.title,
                                snippet: item.isStandaloneDiagram ? "Standalone diagram" : "",
                                isStandaloneDiagram: item.isStandaloneDiagram
                            )
                        )
                    }
                }
            }
        }
        return rankSearchResults(matches, query: trimmed)
    }

    /// Ranks title exact/prefix/substring matches ahead of body-only matches.
    public static func rankSearchResults(_ results: [NotesSearchResult], query: String) -> [NotesSearchResult] {
        let trimmed = normalizedSearchQuery(query).lowercased()
        guard !trimmed.isEmpty else { return results }

        func score(_ result: NotesSearchResult) -> Int {
            let titleLower = result.title.lowercased()
            if titleLower == trimmed { return 4 }
            if titleLower.hasPrefix(trimmed) { return 3 }
            if titleLower.contains(trimmed) { return 2 }
            if result.bookName.lowercased().contains(trimmed)
                || result.chapterName.lowercased().contains(trimmed) {
                return 1
            }
            return 0
        }

        return results.enumerated()
            .sorted { lhs, rhs in
                let ls = score(lhs.element)
                let rs = score(rhs.element)
                if ls != rs { return ls > rs }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    public static func normalizedSearchQuery(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix(">") {
            return String(trimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    public static func isCommandOnlyQuery(_ raw: String) -> Bool {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(">")
    }

    /// Parses `todo: <filter>` or `tasks: <filter>` queries into a task filter string, or returns `nil`.
    public static func taskFilterQuery(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        for prefix in ["todo:", "tasks:", "task:"] {
            if lower.hasPrefix(prefix) {
                return String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    public static func availableCommands(
        selectedEntry: NotesPageEntry?,
        isSelectedPinned: Bool,
        focusMode: Bool,
        sidebarVisible: Bool,
        query: String
    ) -> [NotesSpotlightCommand] {
        var commands: [NotesSpotlightCommand] = [
            NotesSpotlightCommand(
                commandID: .newPage,
                title: "New Page",
                subtitle: "Start a fresh page in the current chapter",
                systemImage: "square.and.pencil",
                shortcut: "⌘N",
                keywords: ["create", "new", "page", "note", "draft", "write"]
            ),
            NotesSpotlightCommand(
                commandID: .dailyNote,
                title: "Today’s Daily Note",
                subtitle: "Open or create today’s daily page",
                systemImage: "calendar",
                shortcut: "⇧⌘D",
                keywords: ["daily", "today", "journal", "day", "log"]
            ),
            NotesSpotlightCommand(
                commandID: .newDiagram,
                title: "New Diagram",
                subtitle: "Create a standalone diagram in the active chapter",
                systemImage: "point.3.connected.trianglepath.dotted",
                keywords: ["diagram", "canvas", "sketch", "flow", "create", "new"]
            )
        ]

        if let selectedEntry {
            commands.append(
                NotesSpotlightCommand(
                    commandID: .moveCurrentPage,
                    title: "Move “\(displayTitle(selectedEntry.title))” to…",
                    subtitle: "Move current item to another chapter",
                    systemImage: "folder",
                    keywords: ["move", "chapter", "book", "organize", "relocate"]
                )
            )
            commands.append(
                NotesSpotlightCommand(
                    commandID: .togglePinCurrentPage,
                    title: isSelectedPinned ? "Unpin Current Page" : "Pin Current Page",
                    subtitle: isSelectedPinned ? "Remove from pinned sidebar section" : "Keep quick access in sidebar",
                    systemImage: isSelectedPinned ? "pin.slash" : "pin",
                    keywords: ["pin", "unpin", "star", "favorite", "bookmark"]
                )
            )
        }

        commands.append(
            NotesSpotlightCommand(
                commandID: .showOpenTasks,
                title: "Open Tasks",
                subtitle: "Jump to any unchecked checklist item across your notes",
                systemImage: "checklist",
                keywords: ["tasks", "todo", "checklist", "open", "pending", "todos"]
            )
        )

        commands.append(
            NotesSpotlightCommand(
                commandID: .openHistory,
                title: "History & Recovery",
                subtitle: "Inspect page snapshots and Recently Deleted items",
                systemImage: "clock.arrow.circlepath",
                keywords: ["history", "recovery", "recently deleted", "deleted", "versions", "revisions", "snapshots", "restore"]
            )
        )

        commands.append(
            NotesSpotlightCommand(
                commandID: .toggleFocusMode,
                title: focusMode ? "Exit Focus Mode" : "Enter Focus Mode",
                subtitle: focusMode ? "Restore sidebar and toolbar chrome" : "Hide chrome for distraction-free writing",
                systemImage: focusMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                shortcut: "⇧⌘F",
                keywords: ["focus", "zen", "distraction", "fullscreen", "writing"]
            )
        )

        commands.append(
            NotesSpotlightCommand(
                commandID: .toggleSidebar,
                title: sidebarVisible ? "Hide Sidebar" : "Show Sidebar",
                subtitle: "Toggle the books and pages navigation sidebar",
                systemImage: "sidebar.left",
                shortcut: "⌥⌘S",
                keywords: ["sidebar", "navigation", "books", "panel", "toggle"]
            )
        )

        commands.append(
            NotesSpotlightCommand(
                commandID: .newBook,
                title: "New Book…",
                subtitle: "Create a top-level book in your library",
                systemImage: "book.closed",
                shortcut: "⇧⌘N",
                keywords: ["book", "library", "folder", "create", "new"]
            )
        )

        let trimmed = normalizedSearchQuery(query)
        guard !trimmed.isEmpty else {
            return commands
        }

        let filtered = commands.filter { cmd in
            cmd.title.localizedCaseInsensitiveContains(trimmed)
                || cmd.subtitle.localizedCaseInsensitiveContains(trimmed)
                || cmd.keywords.contains { $0.localizedCaseInsensitiveContains(trimmed) }
        }

        if isCommandOnlyQuery(query) {
            return filtered
        }

        var result = filtered
        result.append(
            NotesSpotlightCommand(
                commandID: .captureQuickNote,
                title: "Quick Capture “\(trimmed)”",
                subtitle: "Append a quick note directly to your capture log",
                systemImage: "bolt.fill",
                keywords: ["capture", "quick", "inbox"],
                payload: trimmed
            )
        )
        result.append(
            NotesSpotlightCommand(
                commandID: .createPageNamed,
                title: "Create Page “\(trimmed)”",
                subtitle: "Create a new page titled “\(trimmed)” in active chapter",
                systemImage: "doc.badge.plus",
                keywords: ["create", "page"],
                payload: trimmed
            )
        )
        return result
    }

    public static func buildSections(
        query: String,
        recentEntries: [NotesPageEntry],
        pinnedEntries: [NotesPageEntry],
        books: [NotesBookEntry],
        searchResults: [NotesSearchResult],
        selectedEntry: NotesPageEntry?,
        isSelectedPinned: Bool,
        focusMode: Bool,
        sidebarVisible: Bool,
        openTasks: [NotesTaskItem] = []
    ) -> [NotesSpotlightSection] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let taskFilter = taskFilterQuery(from: trimmed) {
            let opts: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
            let matching = taskFilter.isEmpty
                ? openTasks
                : openTasks.filter { task in
                    task.text.range(of: taskFilter, options: opts) != nil
                        || task.pageTitle.range(of: taskFilter, options: opts) != nil
                        || task.chapterName.range(of: taskFilter, options: opts) != nil
                        || task.bookName.range(of: taskFilter, options: opts) != nil
                }
            if matching.isEmpty {
                return []
            }
            return [
                NotesSpotlightSection(
                    id: "tasks",
                    title: "Open tasks (\(matching.count))",
                    items: matching.prefix(25).map { .task($0) }
                )
            ]
        }

        let commandOnly = isCommandOnlyQuery(query)
        var sections: [NotesSpotlightSection] = []

        if trimmed.isEmpty {
            let sourcePages: [NotesPageEntry]
            let caption: String
            let markRecent: Bool
            if !recentEntries.isEmpty {
                sourcePages = Array(recentEntries.prefix(6))
                caption = "Recently opened"
                markRecent = true
            } else if !pinnedEntries.isEmpty {
                sourcePages = Array(pinnedEntries.prefix(6))
                caption = "Pinned"
                markRecent = false
            } else {
                sourcePages = Array(books.flatMap { $0.chapters.flatMap(\.items) }.prefix(5))
                caption = "Pages"
                markRecent = false
            }

            if !sourcePages.isEmpty {
                let pageItems: [NotesSpotlightItem] = sourcePages.map { entry in
                    let loc = locateBookAndChapter(for: entry.url, in: books)
                    return .page(
                        entry: entry,
                        bookName: loc?.book.name ?? "",
                        chapterName: loc?.chapter.name ?? "",
                        snippet: "",
                        isRecent: markRecent
                    )
                }
                sections.append(NotesSpotlightSection(id: "recents", title: caption, items: pageItems))
            }

            let commands = availableCommands(
                selectedEntry: selectedEntry,
                isSelectedPinned: isSelectedPinned,
                focusMode: focusMode,
                sidebarVisible: sidebarVisible,
                query: ""
            )
            sections.append(
                NotesSpotlightSection(
                    id: "commands",
                    title: "Commands",
                    items: commands.map { .command($0) }
                )
            )
            return sections
        }

        if !commandOnly {
            let ranked = rankSearchResults(searchResults, query: trimmed)
            let pageItems: [NotesSpotlightItem] = ranked.prefix(12).compactMap { result in
                let entry = findEntry(url: result.url, in: books)
                    ?? NotesPageEntry(
                        url: result.url,
                        title: result.title,
                        isStandaloneDiagram: result.isStandaloneDiagram
                    )
                return .page(
                    entry: entry,
                    bookName: result.bookName,
                    chapterName: result.chapterName,
                    snippet: result.snippet,
                    isRecent: false
                )
            }
            if !pageItems.isEmpty {
                sections.append(NotesSpotlightSection(id: "pages", title: "Matching pages", items: pageItems))
            }
        }

        let commands = availableCommands(
            selectedEntry: selectedEntry,
            isSelectedPinned: isSelectedPinned,
            focusMode: focusMode,
            sidebarVisible: sidebarVisible,
            query: trimmed
        )
        if !commands.isEmpty {
            sections.append(
                NotesSpotlightSection(
                    id: "commands",
                    title: "Commands",
                    items: commands.prefix(8).map { .command($0) }
                )
            )
        }

        return sections
    }

    public static func wrapSelectionIndex(current: Int, delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let normalizedCurrent = min(max(current, 0), count - 1)
        return ((normalizedCurrent + delta) % count + count) % count
    }

    public static func displayTitle(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled" : trimmed
    }
}

// MARK: - Subtle Native Keycap Badge

public struct NotesKeycapView: View {
    public let text: String
    public let theme: NotesThemePalette

    public init(_ text: String, theme: NotesThemePalette) {
        self.text = text
        self.theme = theme
    }

    public var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(theme.fgSubtleColor)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .fixedSize()
            .accessibilityHidden(true)
    }
}
