import AppKit
import Foundation
import Testing
@testable import NotesCore
@testable import NotesUI

@Suite("NotesChromeRedesign")
struct NotesChromeRedesignTests {
    private static let lightTheme = DotfilesThemePalette(
        id: "test-light",
        name: "Test Light",
        mode: "light",
        accent: "orange",
        accentHex: "#a74b22",
        bgDim: "#f4f2ee",
        bg: "#fffefa",
        bg1: "#f7f5f0",
        bg2: "#ebe7df",
        bg3: "#dcd8d0",
        fg: "#2b2926",
        grey: "#706e69",
        grey2: "#8a8680",
        red: "#b8433e",
        orange: "#a74b22",
        yellow: "#9f7a24",
        green: "#35765f",
        aqua: "#3d7c7a",
        blue: "#47699a",
        purple: "#7c5a91",
        selectionBg: "#efe1d5"
    )

    @Test("Book spine semantic color is deterministic across normalization and covers theme contrast")
    func testStableBookSpineColorsAndContrast() {
        let a1 = NotesBookSpineStyle.stableSemanticColor(forBookName: "Engineering")
        let a2 = NotesBookSpineStyle.stableSemanticColor(forBookName: "  engineering  ")
        #expect(a1 == a2)

        // Multiple distinct book names distribute across more than one semantic color
        let names = ["Alpha", "Beta", "Gamma", "Delta", "Epsilon", "Zeta", "Eta", "Theta"]
        let colors = Set(names.map { NotesBookSpineStyle.stableSemanticColor(forBookName: $0) })
        #expect(colors.count >= 3)

        // Cover ink meets WCAG 2.1 contrast on both dark and light palettes
        for theme in [DotfilesThemePalette.everforestDark, Self.lightTheme] {
            for name in names {
                let fill = NotesBookSpineStyle.coverSRGB(forBookName: name, theme: theme)
                let ink = DotfilesContrast.bestInk(on: fill, preferredDarkInk: theme.bgDimSRGB, minRatio: 4.5)
                #expect(ink.contrastRatio(against: fill) >= 4.5)
            }
        }
    }

    @Test("Custom book icons resolve SF Symbols, emojis, and ignore default book placeholders")
    func testCustomBookIconResolution() {
        #expect(NotesBookSpineStyle.resolvedCustomIcon(for: nil) == nil)
        #expect(NotesBookSpineStyle.resolvedCustomIcon(for: "   ") == nil)
        #expect(NotesBookSpineStyle.resolvedCustomIcon(for: "book.closed") == nil)
        #expect(NotesBookSpineStyle.resolvedCustomIcon(for: "Book") == nil)

        #expect(NotesBookSpineStyle.resolvedCustomIcon(for: "sparkles") == .sfSymbol("sparkles"))
        #expect(NotesBookSpineStyle.resolvedCustomIcon(for: "folder") == .sfSymbol("folder"))
        #expect(NotesBookSpineStyle.resolvedCustomIcon(for: "★") == .emoji("★"))
    }

    @Test("Page outline extraction keeps heading block IDs, levels 1..3, and skips non-headings and empty headings")
    func testPageOutlineHeadingExtraction() {
        let h1 = MarkdownBlock(kind: .heading(level: 1, [InlineSpan(text: "Overview")]))
        let para = MarkdownBlock(kind: .paragraph([InlineSpan(text: "Body text")]))
        let h2 = MarkdownBlock(kind: .heading(level: 2, [InlineSpan(text: "Design "), InlineSpan(text: "Goals", styles: [.bold])]))
        let emptyH2 = MarkdownBlock(kind: .heading(level: 2, [InlineSpan(text: "   ")]))
        let h3 = MarkdownBlock(kind: .heading(level: 3, [InlineSpan(text: "Edge Cases")]))
        let doc = MarkdownDocument(title: "Spec", blocks: [h1, para, h2, emptyH2, h3])

        let headings = NotesOutlineHelper.extractHeadings(from: doc)
        #expect(headings == [
            NotesOutlineHeading(id: h1.id, level: 1, title: "Overview"),
            NotesOutlineHeading(id: h2.id, level: 2, title: "Design Goals"),
            NotesOutlineHeading(id: h3.id, level: 3, title: "Edge Cases")
        ])
        #expect(NotesOutlineHelper.extractHeadings(from: nil).isEmpty)
    }

    @Test("Save feedback state prioritizes conflict over saving over saved locally")
    func testSaveFeedbackStateResolution() {
        #expect(NotesSaveFeedbackState.resolve(isDirty: false, hasConflict: false) == .saved)
        #expect(NotesSaveFeedbackState.resolve(isDirty: true, hasConflict: false) == .saving)
        #expect(NotesSaveFeedbackState.resolve(isDirty: false, hasConflict: true) == .conflict)
        #expect(NotesSaveFeedbackState.resolve(isDirty: true, hasConflict: true) == .conflict)
        #expect(NotesSaveFeedbackState.saved.label == "Saved locally")
        #expect(NotesSaveFeedbackState.saving.label == "Saving…")
        #expect(NotesSaveFeedbackState.conflict.label == "Conflict")
    }

    @Test("Editor font size clamping respects configured bounds")
    func testEditorFontSizeClamping() {
        #expect(NotesChromeMetrics.headerHeight == DotfilesDesignTokens.toolbarHeight)
        #expect(NotesChromeMetrics.trafficLightInset == 68)
        #expect(NotesChromeMetrics.clampedEditorFontSize(8) == NotesChromeMetrics.editorFontSizeRange.lowerBound)
        #expect(NotesChromeMetrics.clampedEditorFontSize(16) == 16)
        #expect(NotesChromeMetrics.clampedEditorFontSize(40) == NotesChromeMetrics.editorFontSizeRange.upperBound)
    }

    @Test("Spotlight empty query shows recents and core commands including create, move, daily, history, and focus")
    func testSpotlightEmptyQueryRecentsAndCommands() {
        let pageURL = URL(fileURLWithPath: "/tmp/Notes/Work/App/Spec.md")
        let entry = NotesPageEntry(url: pageURL, title: "Spec")
        let chapter = NotesChapterEntry(url: pageURL.deletingLastPathComponent(), name: "App", items: [entry])
        let book = NotesBookEntry(url: chapter.url.deletingLastPathComponent(), name: "Work", chapters: [chapter])

        let sections = NotesQuickSearchSupport.buildSections(
            query: "",
            recentEntries: [entry],
            pinnedEntries: [],
            books: [book],
            searchResults: [],
            selectedEntry: entry,
            isSelectedPinned: false,
            focusMode: false,
            sidebarVisible: true
        )

        #expect(sections.count == 2)
        #expect(sections[0].title == "Recently opened")
        #expect(sections[0].items.count == 1)

        let commandIDs: Set<NotesSpotlightCommandID> = Set(sections[1].items.compactMap { item in
            if case let .command(cmd) = item { return cmd.commandID }
            return nil
        })
        #expect(commandIDs.contains(.newPage))
        #expect(commandIDs.contains(.dailyNote))
        #expect(commandIDs.contains(.moveCurrentPage))
        #expect(commandIDs.contains(.openHistory))
        #expect(commandIDs.contains(.toggleFocusMode))
        #expect(commandIDs.contains(.togglePinCurrentPage))
    }

    @Test("Spotlight search ranks title matches above body matches, highlights spans, and filters commands")
    func testSpotlightRankingHighlightsAndCommandFilter() {
        let bodyMatch = NotesSearchResult(
            url: URL(fileURLWithPath: "/tmp/Notes/A/B/Other.md"),
            bookName: "A",
            chapterName: "B",
            title: "Other",
            snippet: "Mentions caching strategy in body"
        )
        let titleMatch = NotesSearchResult(
            url: URL(fileURLWithPath: "/tmp/Notes/A/B/Caching.md"),
            bookName: "A",
            chapterName: "B",
            title: "Caching",
            snippet: "Summary"
        )

        let ranked = NotesQuickSearchSupport.rankSearchResults([bodyMatch, titleMatch], query: "caching")
        #expect(ranked.map(\.title) == ["Caching", "Other"])

        let ranges = NotesQuickSearchSupport.highlightRanges(in: "Café Notes and cafe logs", query: "cafe")
        #expect(ranges.count == 2)

        let commandOnly = NotesQuickSearchSupport.buildSections(
            query: "> hist",
            recentEntries: [],
            pinnedEntries: [],
            books: [],
            searchResults: [titleMatch],
            selectedEntry: NotesPageEntry(url: titleMatch.url, title: titleMatch.title),
            isSelectedPinned: false,
            focusMode: false,
            sidebarVisible: true
        )
        #expect(commandOnly.count == 1)
        #expect(commandOnly[0].id == "commands")
        if case let .command(cmd) = commandOnly[0].items.first {
            #expect(cmd.commandID == .openHistory)
        } else {
            Issue.record("Expected History & Recovery command")
        }
    }

    @Test("Spotlight exposes History & Recovery without selection and Daily Note shortcut hint")
    func testSpotlightHistoryWithoutSelectionAndDailyNoteShortcut() {
        let baseCommands = NotesQuickSearchSupport.availableCommands(
            selectedEntry: nil,
            isSelectedPinned: false,
            focusMode: false,
            sidebarVisible: true,
            query: ""
        )
        let dailyNote = baseCommands.first { $0.commandID == .dailyNote }
        #expect(dailyNote?.shortcut == "⇧⌘D")
        #expect(baseCommands.contains { $0.commandID == .openHistory })

        for query in ["recently deleted", "recovery", "history", "> recently deleted", "> recovery"] {
            let matched = NotesQuickSearchSupport.availableCommands(
                selectedEntry: nil,
                isSelectedPinned: false,
                focusMode: false,
                sidebarVisible: true,
                query: query
            )
            #expect(matched.contains { $0.commandID == .openHistory })
        }
    }

    @Test("Keyboard selection index wraps circularly and handles empty lists")
    func testSpotlightSelectionWrapping() {
        #expect(NotesQuickSearchSupport.wrapSelectionIndex(current: 0, delta: -1, count: 4) == 3)
        #expect(NotesQuickSearchSupport.wrapSelectionIndex(current: 3, delta: 1, count: 4) == 0)
        #expect(NotesQuickSearchSupport.wrapSelectionIndex(current: 1, delta: 1, count: 4) == 2)
        #expect(NotesQuickSearchSupport.wrapSelectionIndex(current: 5, delta: 1, count: 0) == 0)
    }

    @MainActor
    @Test("NotesWindowController configures narrow-friendly minSize and applies dark and light themes")
    func testWindowControllerMinSizeAndThemeApplication() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesChromeWC-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let library = NotesLibraryStore(rootURL: dir.appendingPathComponent("Notes", isDirectory: true))
        let stateStore = NotesStateStore(stateURL: dir.appendingPathComponent("state.json"))
        let store = NotesWorkspaceStore(library: library, stateStore: stateStore, enableWatcher: false)
        let themeMonitor = NotesThemeMonitor(themeFileURL: dir.appendingPathComponent("theme.json"))

        let controller = NotesWindowController(store: store, themeMonitor: themeMonitor)
        let window = try #require(controller.window)
        #expect(window.minSize.width <= 480)
        #expect(window.minSize.height <= 480)

        controller.applyTheme(Self.lightTheme)
        #expect(window.appearance?.name == .aqua)
        #expect(window.backgroundColor == Self.lightTheme.nsBgDimColor)

        controller.applyTheme(.everforestDark)
        #expect(window.appearance?.name == .darkAqua)
        #expect(window.backgroundColor == DotfilesThemePalette.everforestDark.nsBgDimColor)
    }
}
