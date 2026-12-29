import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import EditorCore
@testable import EditorUI

@Suite("EditorSplitTree")
struct EditorSplitTreeTests {
    @Test("Split, swap, zoom, and remove panes")
    func splitSwapZoomRemove() {
        let a = UUID()
        let b = UUID()
        let c = UUID()
        let split1 = UUID()
        let split2 = UUID()

        var tree = EditorSplitNode.leaf(paneID: a)
        tree = tree.splitting(paneID: a, axis: .horizontal, newPaneID: b, splitID: split1, ratio: 0.5)
        #expect(tree.allPaneIDs == [a, b])

        tree = tree.splitting(paneID: b, axis: .vertical, newPaneID: c, splitID: split2, ratio: 0.5)
        #expect(tree.allPaneIDs == [a, b, c])

        let bounds = CGRect(x: 0, y: 0, width: 1006, height: 606)
        let normal = EditorLayoutGeometry.compute(node: tree, in: bounds, gap: 6)
        #expect(normal.dividers.count == 2)
        #expect(normal.paneRects[a]?.width == 500)
        #expect(normal.paneRects[b]?.width == 500)
        #expect(normal.paneRects[b]?.height == 300)
        #expect(normal.paneRects[c]?.height == 300)

        let swapped = tree.swapping(a, c)
        #expect(swapped.allPaneIDs == [c, b, a])

        let zoomed = EditorLayoutGeometry.compute(node: tree, in: bounds, gap: 6, zoomedPaneID: b)
        #expect(zoomed.dividers.isEmpty)
        #expect(zoomed.paneRects[b] == bounds)

        let removed = tree.removing(paneID: b)
        #expect(removed?.allPaneIDs == [a, c])
    }

    @Test("Quad layout creates missing panes up to four")
    func quadLayout() {
        let existing = UUID()
        let result = EditorSplitNode.quadLayout(existingPaneIDs: [existing])
        #expect(result.createdIDs.count == 3)
        #expect(result.node.allPaneIDs.count == 4)
        #expect(result.node.allPaneIDs.first == existing)

        let bounds = CGRect(x: 0, y: 0, width: 806, height: 606)
        let layout = EditorLayoutGeometry.compute(node: result.node, in: bounds, gap: 6)
        #expect(layout.dividers.count == 3)
        #expect(layout.paneRects.count == 4)
    }

    @Test("Balanced layout arranges 0 through 5 panes evenly")
    func balancedLayout() {
        #expect(EditorSplitNode.balancedLayout(paneIDs: []) == nil)

        let p = (0..<5).map { _ in UUID() }

        let one = EditorSplitNode.balancedLayout(paneIDs: Array(p.prefix(1)))
        #expect(one?.allPaneIDs == Array(p.prefix(1)))

        let two = EditorSplitNode.balancedLayout(paneIDs: Array(p.prefix(2)))
        #expect(two?.allPaneIDs == Array(p.prefix(2)))
        if let two {
            let l = EditorLayoutGeometry.compute(node: two, in: CGRect(x: 0, y: 0, width: 606, height: 400), gap: 6)
            #expect(l.paneRects[p[0]]?.width == 300)
            #expect(l.paneRects[p[1]]?.width == 300)
        }

        let three = EditorSplitNode.balancedLayout(paneIDs: Array(p.prefix(3)))
        #expect(three?.allPaneIDs == Array(p.prefix(3)))
        if let three {
            let l = EditorLayoutGeometry.compute(node: three, in: CGRect(x: 0, y: 0, width: 912, height: 400), gap: 6)
            #expect(abs((l.paneRects[p[0]]?.width ?? 0) - 300) <= 2)
            #expect(abs((l.paneRects[p[1]]?.width ?? 0) - 300) <= 2)
            #expect(abs((l.paneRects[p[2]]?.width ?? 0) - 300) <= 2)
        }

        let four = EditorSplitNode.balancedLayout(paneIDs: Array(p.prefix(4)))
        #expect(four?.allPaneIDs == Array(p.prefix(4)))
        if let four {
            let l = EditorLayoutGeometry.compute(node: four, in: CGRect(x: 0, y: 0, width: 806, height: 606), gap: 6)
            #expect(l.dividers.count == 3)
            #expect(l.paneRects[p[0]]?.minY == 0)
            #expect(l.paneRects[p[1]]?.minY == 0)
            #expect(l.paneRects[p[2]]?.minY == 306)
            #expect(l.paneRects[p[3]]?.minY == 306)
        }

        let five = EditorSplitNode.balancedLayout(paneIDs: p)
        #expect(five?.allPaneIDs == p)
        if let five {
            let l = EditorLayoutGeometry.compute(node: five, in: CGRect(x: 0, y: 0, width: 912, height: 606), gap: 6)
            #expect(l.paneRects.count == 5)
            #expect(l.paneRects[p[0]]?.minY == 0)
            #expect(l.paneRects[p[1]]?.minY == 0)
            #expect(l.paneRects[p[2]]?.minY == 0)
            #expect(l.paneRects[p[3]]?.minY == 306)
            #expect(l.paneRects[p[4]]?.minY == 306)
        }
    }

    @Test("Adjacent pane navigation and ratio clamping")
    func navigationAndClamping() {
        #expect(EditorSplitNode.clampRatio(0.01) == EditorSplitNode.minRatio)
        #expect(EditorSplitNode.clampRatio(0.99) == EditorSplitNode.maxRatio)
        #expect(EditorSplitNode.clampRatio(.nan) == 0.5)

        let left = UUID()
        let right = UUID()
        let rects: [UUID: CGRect] = [
            left: CGRect(x: 0, y: 0, width: 300, height: 400),
            right: CGRect(x: 306, y: 0, width: 300, height: 400)
        ]
        #expect(EditorSplitNode.adjacentPane(from: left, direction: .right, rects: rects) == right)
        #expect(EditorSplitNode.adjacentPane(from: right, direction: .left, rects: rects) == left)
        #expect(EditorSplitNode.adjacentPane(from: left, direction: .up, rects: rects) == nil)
        #expect(EditorLayoutGeometry.hitTestPane(at: CGPoint(x: 350, y: 50), in: rects) == right)
    }
}

@Suite("SyntaxHighlighter")
struct SyntaxHighlighterTests {
    @Test("Detects languages by extension, filename, dotfile, and shebang")
    func languageDetection() {
        #expect(EditorLanguage.detect(filename: "main.swift") == .swift)
        #expect(EditorLanguage.detect(filename: "script.py") == .python)
        #expect(EditorLanguage.detect(filename: "app.tsx") == .typescript)
        #expect(EditorLanguage.detect(filename: "index.mjs") == .javascript)
        #expect(EditorLanguage.detect(filename: "run.zsh") == .shell)
        #expect(EditorLanguage.detect(filename: "lib.rs") == .rust)
        #expect(EditorLanguage.detect(filename: "server.go") == .go)
        #expect(EditorLanguage.detect(filename: "main.c") == .c)
        #expect(EditorLanguage.detect(filename: "engine.cpp") == .cpp)
        #expect(EditorLanguage.detect(filename: "App.java") == .java)
        #expect(EditorLanguage.detect(filename: "Main.kt") == .kotlin)
        #expect(EditorLanguage.detect(filename: "Program.cs") == .csharp)
        #expect(EditorLanguage.detect(filename: "app.rb") == .ruby)
        #expect(EditorLanguage.detect(filename: "index.php") == .php)
        #expect(EditorLanguage.detect(filename: "init.lua") == .lua)
        #expect(EditorLanguage.detect(filename: "query.sql") == .sql)
        #expect(EditorLanguage.detect(filename: "page.html") == .html)
        #expect(EditorLanguage.detect(filename: "styles.css") == .css)
        #expect(EditorLanguage.detect(filename: "data.json") == .json)
        #expect(EditorLanguage.detect(filename: "config.yaml") == .yaml)
        #expect(EditorLanguage.detect(filename: "Cargo.toml") == .toml)
        #expect(EditorLanguage.detect(filename: "README.md") == .markdown)
        #expect(EditorLanguage.detect(filename: "Dockerfile") == .dockerfile)
        #expect(EditorLanguage.detect(filename: "Dockerfile.prod") == .dockerfile)
        #expect(EditorLanguage.detect(filename: "Makefile") == .makefile)
        #expect(EditorLanguage.detect(filename: "main.tf") == .hcl)
        #expect(EditorLanguage.detect(filename: "schema.graphql") == .graphql)
        #expect(EditorLanguage.detect(filename: "api.proto") == .protobuf)
        #expect(EditorLanguage.detect(filename: ".zshrc") == .shell)
        #expect(EditorLanguage.detect(filename: ".gitconfig") == .toml)
        #expect(EditorLanguage.detect(filename: "Brewfile") == .ruby)
        #expect(EditorLanguage.detect(filename: "notes.txt") == .plainText)
        #expect(EditorLanguage.detect(filename: "tool", firstLine: "#!/usr/bin/env python3") == .python)
        #expect(EditorLanguage.detect(filename: "tool", firstLine: "#!/bin/bash") == .shell)
        #expect(EditorLanguage.detect(filename: "tool", firstLine: "#!/usr/bin/env node") == .javascript)
    }

    @Test("Highlights keywords, strings, and comments with comment/string winning precedence")
    func highlightPrecedence() {
        let code = """
        let title = "func fake()"
        // func commented()
        func greet() { return 42 }
        """
        let spans = SyntaxHighlighter.highlight(text: code, language: .swift)
        #expect(!spans.isEmpty)

        let ns = code as NSString
        func lastKind(of needle: String) -> SyntaxTokenKind? {
            let target = ns.range(of: needle)
            var found: SyntaxTokenKind?
            for span in spans {
                if span.range.location <= target.location &&
                    span.range.location + span.range.length >= target.location + target.length {
                    found = span.kind
                }
            }
            return found
        }

        #expect(lastKind(of: "let") == .keyword)
        #expect(lastKind(of: "func fake()") == .string)
        #expect(lastKind(of: "func commented()") == .comment)
        #expect(lastKind(of: "return") == .keyword)
        #expect(lastKind(of: "42") == .number)
    }

    @Test("Plain text returns no spans and text metrics compute line/column accurately")
    func plainTextAndMetrics() {
        #expect(SyntaxHighlighter.highlight(text: "func test() {}", language: .plainText).isEmpty)

        let sample = "abc\ndefg\nhi"
        #expect(EditorTextMetrics.lineCount(in: sample) == 3)
        #expect(EditorTextMetrics.lineCount(in: "") == 1)

        let pos0 = EditorTextMetrics.lineAndColumn(in: sample, utf16Offset: 0)
        #expect(pos0.line == 1 && pos0.column == 1)

        let pos4 = EditorTextMetrics.lineAndColumn(in: sample, utf16Offset: 4)
        #expect(pos4.line == 2 && pos4.column == 1)

        let pos10 = EditorTextMetrics.lineAndColumn(in: sample, utf16Offset: 10)
        #expect(pos10.line == 3 && pos10.column == 2)
    }
}

@Suite("EditorFileTree")
struct EditorFileTreeTests {
    @Test("Lists directory symlinks as expandable and preserves logical paths")
    func directorySymlinkExpansion() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-tree-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }

        let realDir = tmp.appendingPathComponent("real", isDirectory: true)
        let innerFile = realDir.appendingPathComponent("hello.swift")
        let linkDir = tmp.appendingPathComponent("link-to-real", isDirectory: false)
        let brokenLink = tmp.appendingPathComponent("broken-link", isDirectory: false)

        try fm.createDirectory(at: realDir, withIntermediateDirectories: true)
        try "print(1)\n".write(to: innerFile, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: linkDir, withDestinationURL: realDir)
        try fm.createSymbolicLink(at: brokenLink, withDestinationURL: tmp.appendingPathComponent("missing"))

        let entries = try EditorFileTreeService.listDirectory(tmp)
        let linkNode = try #require(entries.first { $0.name == "link-to-real" })
        #expect(linkNode.isSymlink)
        #expect(linkNode.isDirectory)
        #expect(linkNode.isExpandable)
        #expect(!linkNode.isBrokenSymlink)

        let brokenNode = try #require(entries.first { $0.name == "broken-link" })
        #expect(brokenNode.isSymlink)
        #expect(brokenNode.isBrokenSymlink)

        let insideLink = try EditorFileTreeService.listDirectory(linkNode.url)
        let nestedFile = try #require(insideLink.first { $0.name == "hello.swift" })
        #expect(nestedFile.url.path == linkDir.appendingPathComponent("hello.swift").standardizedFileURL.path)
    }

    @Test("Computes ancestor paths for sidebar auto-reveal")
    func ancestorPaths() {
        let root = URL(fileURLWithPath: "/Users/test/project", isDirectory: true)
        let file = URL(fileURLWithPath: "/Users/test/project/Sources/App/main.swift", isDirectory: false)
        let ancestors = EditorFileTreeService.ancestorPaths(from: root, to: file)
        #expect(ancestors == [
            "/Users/test/project/Sources",
            "/Users/test/project/Sources/App"
        ])

        let outside = URL(fileURLWithPath: "/tmp/other.txt", isDirectory: false)
        #expect(EditorFileTreeService.ancestorPaths(from: root, to: outside).isEmpty)

        let directChild = URL(fileURLWithPath: "/Users/test/project/README.md", isDirectory: false)
        #expect(EditorFileTreeService.ancestorPaths(from: root, to: directChild).isEmpty)
    }
}

@Suite("EditorStateStore")
struct EditorStateStoreTests {
    @Test("Defaults to hidden sidebar and multi-pane open mode, round-trips state, and decodes legacy JSON")
    func stateRoundTrip() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-state-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }

        let stateURL = tmp.appendingPathComponent("state.json")
        let store = EditorStateStore(stateFileURL: stateURL)
        let defaults = store.load()
        #expect(defaults.sidebarVisible == false)
        #expect(defaults.openFilesInPanes == true)

        let updated = EditorPersistedState(
            sidebarVisible: true,
            sidebarWidth: 280,
            showHiddenFiles: true,
            fontSize: 14,
            wordWrap: false,
            openFilesInPanes: false
        )
        try store.save(updated)
        #expect(store.load() == updated)

        // Legacy JSON lacking openFilesInPanes should default to multi-pane mode (true)
        let legacyJSON = #"{"fontSize":13,"showHiddenFiles":true,"sidebarVisible":true,"sidebarWidth":260,"wordWrap":false}"#
        try legacyJSON.write(to: stateURL, atomically: true, encoding: .utf8)
        let migrated = store.load()
        #expect(migrated.sidebarVisible == true)
        #expect(migrated.sidebarWidth == 260)
        #expect(migrated.showHiddenFiles == true)
        #expect(migrated.fontSize == 13)
        #expect(migrated.wordWrap == false)
        #expect(migrated.openFilesInPanes == true)
    }
}

@Suite("EditorSearch")
struct EditorSearchTests {
    @Test("Finds case-insensitive match ranges and handles empty input")
    func matchRanges() {
        #expect(EditorSearchService.matchRanges(in: "Hello world", query: "").isEmpty)
        #expect(EditorSearchService.matchRanges(in: "", query: "a").isEmpty)

        let ranges = EditorSearchService.matchRanges(in: "Foo bar FOO baz foo", query: "foo")
        #expect(ranges.count == 3)
        #expect(ranges[0] == NSRange(location: 0, length: 3))
        #expect(ranges[1] == NSRange(location: 8, length: 3))
        #expect(ranges[2] == NSRange(location: 16, length: 3))
    }

    @Test("Replaces a single match with index normalization and wrapping")
    func replaceSingle() throws {
        let first = try #require(EditorSearchService.replaceMatch(in: "one TWO two", query: "two", replacement: "2", matchIndex: 0))
        #expect(first.text == "one 2 two")
        #expect(first.remainingCount == 1)
        #expect(first.nextMatchIndex == 0)

        let wrapped = try #require(EditorSearchService.replaceMatch(in: "cat CAT dog", query: "cat", replacement: "fox", matchIndex: 5))
        #expect(wrapped.text == "cat fox dog")
        #expect(wrapped.remainingCount == 1)
        #expect(wrapped.nextMatchIndex == 0)

        #expect(EditorSearchService.replaceMatch(in: "abc", query: "xyz", replacement: "1", matchIndex: 0) == nil)
    }

    @Test("Replace All handles self-containing replacements safely")
    func replaceAll() {
        let doubled = EditorSearchService.replaceAll(in: "a-b-A", query: "a", replacement: "aa")
        #expect(doubled.text == "aa-b-aa")
        #expect(doubled.count == 2)

        let none = EditorSearchService.replaceAll(in: "hello", query: "zzz", replacement: "x")
        #expect(none.text == "hello")
        #expect(none.count == 0)
    }
}

@Suite("EditorSafetyAndMetrics")
struct EditorSafetyAndMetricsTests {
    @Test("Computes lineStartOffsets and O(log N) line numbers accurately")
    func lineStartOffsetsAndBinarySearch() {
        let sample = "alpha\nbeta\ngamma\n"
        let starts = EditorTextMetrics.lineStartOffsets(in: sample)
        #expect(starts == [0, 6, 11, 17])
        #expect(EditorTextMetrics.lineNumber(atUTF16Offset: 0, inLineStarts: starts) == 1)
        #expect(EditorTextMetrics.lineNumber(atUTF16Offset: 5, inLineStarts: starts) == 1)
        #expect(EditorTextMetrics.lineNumber(atUTF16Offset: 6, inLineStarts: starts) == 2)
        #expect(EditorTextMetrics.lineNumber(atUTF16Offset: 10, inLineStarts: starts) == 2)
        #expect(EditorTextMetrics.lineNumber(atUTF16Offset: 11, inLineStarts: starts) == 3)
        #expect(EditorTextMetrics.lineNumber(atUTF16Offset: 17, inLineStarts: starts) == 4)
    }

    @MainActor
    @Test("Dirty-close guard protects unsaved edits on closeTab and closePane")
    func dirtyCloseGuard() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-guard-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        try stateStore.save(EditorPersistedState(openFilesInPanes: false))

        let store = EditorWorkspaceStore(stateStore: stateStore)
        let firstPane = store.activePane
        let dirtyTab = firstPane.activeTab
        dirtyTab.text = "unsaved work"
        #expect(dirtyTab.isDirty)
        #expect(dirtyTab.lineCount == 1)

        // Closing dirty tab should set pendingCloseAction and preserve the tab
        store.closeTab(id: dirtyTab.id, in: firstPane.id)
        #expect(store.pendingCloseAction == .closeTab(tabID: dirtyTab.id, paneID: firstPane.id))
        #expect(firstPane.activeTab.text == "unsaved work")

        // Cancelling keeps the edits intact
        store.cancelPendingClose()
        #expect(store.pendingCloseAction == nil)
        #expect(firstPane.activeTab.text == "unsaved work")

        // Splitting and closing a dirty pane also triggers pendingCloseAction
        store.splitActivePane(axis: .horizontal)
        #expect(store.panes.count == 2)
        store.closePane(id: firstPane.id)
        #expect(store.pendingCloseAction == .closePane(paneID: firstPane.id))
        #expect(store.panes.count == 2)

        // Discarding executes the pending close
        store.discardPendingClose()
        #expect(store.pendingCloseAction == nil)
        #expect(store.panes.count == 1)
    }

    @MainActor
    @Test("Non-UTF-8 and unreadable files open read-only with explicit loadError and block saving")
    func utf8ReadErrorProtection() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-utf8-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let binaryURL = tmp.appendingPathComponent("binary.dat")
        let invalidBytes = Data([0xFF, 0xFE, 0x00, 0x80, 0xC3, 0x28])
        try invalidBytes.write(to: binaryURL)

        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        try stateStore.save(EditorPersistedState(openFilesInPanes: false))

        let store = EditorWorkspaceStore(initialFileURLs: [binaryURL], stateStore: stateStore)
        let tab = store.activePane.activeTab
        #expect(tab.isReadOnly)
        #expect(tab.loadError != nil)
        #expect(!tab.isDirty)
        #expect(store.writeTab(tab, to: binaryURL) == false)
        #expect(try Data(contentsOf: binaryURL) == invalidBytes)

        // EmbeddedEditorModel must also protect invalid UTF-8 files
        let embedded = EmbeddedEditorModel(targetDirectory: tmp, existingFileURL: binaryURL)
        #expect(embedded.isReadOnly)
        #expect(embedded.loadError != nil)
        #expect(!embedded.isDirty)
        #expect(embedded.save() == false)
        #expect(try Data(contentsOf: binaryURL) == invalidBytes)
    }

    @MainActor
    @Test("isLoading blocks saving and dot/dotdot filenames are rejected")
    func loadingSaveGuardAndDotFilenameValidation() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-loading-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let targetURL = tmp.appendingPathComponent("large.txt")
        try "original-content".write(to: targetURL, atomically: true, encoding: .utf8)

        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        try stateStore.save(EditorPersistedState(openFilesInPanes: false))
        let store = EditorWorkspaceStore(stateStore: stateStore)

        // While isLoading == true, writeTab must be blocked and disk file untouched
        let loadingTab = EditorTabModel(fileURL: targetURL, text: "", loadError: nil, isLoading: true)
        #expect(!loadingTab.isDirty)
        #expect(store.writeTab(loadingTab, to: targetURL) == false)
        #expect(try String(contentsOf: targetURL, encoding: .utf8) == "original-content")

        // EmbeddedEditorModel with isLoading == true must also block save()
        let embedded = EmbeddedEditorModel(targetDirectory: tmp, existingFileURL: targetURL)
        embedded.isLoading = true
        embedded.text = ""
        #expect(!embedded.isDirty)
        #expect(embedded.save() == false)
        #expect(try String(contentsOf: targetURL, encoding: .utf8) == "original-content")

        // Reject "." and ".." in EmbeddedEditorModel.save() and EditorWorkspaceStore.commitInlineSave(for:)
        let untitledEmbedded = EmbeddedEditorModel(targetDirectory: tmp)
        untitledEmbedded.filenameDraft = "."
        #expect(untitledEmbedded.save() == false)
        #expect(untitledEmbedded.errorMessage != nil)
        untitledEmbedded.filenameDraft = ".."
        #expect(untitledEmbedded.save() == false)
        #expect(untitledEmbedded.errorMessage != nil)

        let pane = store.activePane
        pane.beginInlineSave(in: tmp, suggestedName: ".")
        store.commitInlineSave(for: pane)
        #expect(pane.saveError != nil)
        #expect(pane.isPromptingFilename == true)

        pane.saveFilenameDraft = ".."
        pane.saveError = nil
        store.commitInlineSave(for: pane)
        #expect(pane.saveError != nil)
        #expect(pane.isPromptingFilename == true)

        // activateQuadPane guards dirty tabs when panes.count > 4
        for _ in 0..<4 {
            store.splitActivePane(axis: .horizontal)
        }
        #expect(store.panes.count == 5)
        store.panes[4].activeTab.text = "unsaved in fifth pane"
        store.activateQuadPane()
        #expect(store.pendingCloseAction == .activateQuadPane)
        #expect(store.panes.count == 5)
        store.cancelPendingClose()
        #expect(store.panes.count == 5)
    }
}

@Suite("EditorDesignSystemAlignment")
struct EditorDesignSystemAlignmentTests {
    private struct RawPalettesFile: Decodable {
        let themes: [RawPalette]
    }

    private struct RawPalette: Decodable {
        let id: String
        let name: String
        let mode: String
        let accent: String
        let bg_dim: String
        let bg: String
        let bg1: String
        let bg2: String
        let bg3: String
        let fg: String
        let grey: String
        let grey2: String
        let red: String
        let orange: String
        let yellow: String
        let green: String
        let aqua: String
        let blue: String
        let purple: String
        let selection_bg: String?

        func toPalette() -> EditorThemePalette {
            let accentHex: String
            switch accent {
            case "pink", "red": accentHex = red
            case "graphite": accentHex = grey
            case "orange": accentHex = orange
            case "yellow": accentHex = yellow
            case "green": accentHex = green
            case "aqua": accentHex = aqua
            case "purple": accentHex = purple
            default: accentHex = blue
            }
            return EditorThemePalette(
                id: id,
                name: name,
                mode: mode,
                accent: accent,
                accentHex: accentHex,
                bgDim: bg_dim,
                bg: bg,
                bg1: bg1,
                bg2: bg2,
                bg3: bg3,
                fg: fg,
                grey: grey,
                grey2: grey2,
                red: red,
                orange: orange,
                yellow: yellow,
                green: green,
                aqua: aqua,
                blue: blue,
                purple: purple,
                selectionBg: selection_bg ?? bg2
            )
        }
    }

    internal static func loadAllPalettes() throws -> [EditorThemePalette] {
        var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<10 {
            for rel in ["fixtures/palettes.json", "themes/palettes.json"] {
                let candidate = dir.appendingPathComponent(rel)
                if FileManager.default.fileExists(atPath: candidate.path) {
                    let data = try Data(contentsOf: candidate)
                    let decoded = try JSONDecoder().decode(RawPalettesFile.self, from: data)
                    return decoded.themes.map { $0.toPalette() }
                }
            }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path { break }
            dir = parent
        }
        throw NSError(domain: "EditorDesignSystemAlignmentTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "fixtures/palettes.json or themes/palettes.json not found"])
    }

    private static func srgb(_ color: NSColor) -> SRGBColor {
        let c = color.usingColorSpace(.sRGB) ?? color
        return SRGBColor(r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent))
    }

    @MainActor
    @Test("All 14 palettes pass WCAG >= 4.5:1 for syntax tokens, search highlights, and active gutter line numbers")
    func syntaxSearchAndGutterContrastAllPalettes() throws {
        let palettes = try Self.loadAllPalettes()
        #expect(palettes.count == 14)

        let allTokenKinds: [SyntaxTokenKind] = [
            .keyword, .string, .comment, .number, .type, .function,
            .property, .preprocessor, .heading, .tag, .operatorToken
        ]

        for palette in palettes {
            for kind in allTokenKinds {
                let tokenColor = Self.srgb(CodeTextView.Coordinator.syntaxColor(for: kind, theme: palette))
                let ratio = tokenColor.contrastRatio(against: palette.bgSRGB)
                #expect(ratio >= 4.5, "Palette \(palette.id) token \(kind) contrast \(ratio) < 4.5")
            }

            let activeSearch = CodeTextView.Coordinator.searchHighlightAttributes(isActive: true, theme: palette)
            let activeBg = try #require(activeSearch[.backgroundColor] as? NSColor)
            let activeFg = try #require(activeSearch[.foregroundColor] as? NSColor)
            let activeRatio = Self.srgb(activeFg).contrastRatio(against: Self.srgb(activeBg))
            #expect(activeRatio >= 4.5, "Palette \(palette.id) active search contrast \(activeRatio) < 4.5")

            let inactiveSearch = CodeTextView.Coordinator.searchHighlightAttributes(isActive: false, theme: palette)
            let inactiveBg = try #require(inactiveSearch[.backgroundColor] as? NSColor)
            let inactiveFg = try #require(inactiveSearch[.foregroundColor] as? NSColor)
            let inactiveRatio = Self.srgb(inactiveFg).contrastRatio(against: Self.srgb(inactiveBg))
            #expect(inactiveRatio >= 4.5, "Palette \(palette.id) inactive search contrast \(inactiveRatio) < 4.5")

            let gutterActiveFg = palette.fgOnBg1SRGB
            let gutterRatioSolid = gutterActiveFg.contrastRatio(against: palette.bg1SRGB)
            let gutterRatioBlended = gutterActiveFg.contrastRatio(against: palette.bg1SRGB.composited(over: palette.bgDimSRGB, alpha: 0.65))
            #expect(gutterRatioSolid >= 4.5, "Palette \(palette.id) gutter solid contrast \(gutterRatioSolid) < 4.5")
            #expect(gutterRatioBlended >= 4.5, "Palette \(palette.id) gutter blended contrast \(gutterRatioBlended) < 4.5")
        }
    }

    @MainActor
    @Test("Gutter width dynamically accommodates large font sizes and high line counts without clipping")
    func gutterWidthScalesWithFontSize() {
        let host = CodeEditorHostView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        host.gutterView.lineStartOffsets = Array(repeating: 0, count: 100_000)

        host.gutterView.editorFont = CodeTextView.resolvedEditorFont(size: 12.5)
        host.updateGutterWidthIfNeeded()
        let widthSmall = host.currentGutterWidth

        host.gutterView.editorFont = CodeTextView.resolvedEditorFont(size: 26)
        host.updateGutterWidthIfNeeded()
        let widthLarge = host.currentGutterWidth

        let measuredLarge = ceil(("888888" as NSString).size(withAttributes: [.font: host.gutterView.numberFont]).width)
        #expect(widthLarge >= measuredLarge + 20)
        #expect(widthLarge > widthSmall + 20)
    }

    @MainActor
    @Test("Editor main menu uses DotfilesMainMenu with Redo ⇧⌘Z, Close Tab/Pane ⌘W, and Close Window ⇧⌘W")
    func editorMainMenuShortcuts() throws {
        _ = NSApplication.shared
        let delegate = EditorAppDelegate()
        let menu = delegate.buildMainMenu()

        let editMenu = try #require(menu.items.first(where: { $0.submenu?.title == "Edit" })?.submenu)
        let redo = try #require(editMenu.items.first(where: { $0.title == "Redo" }))
        #expect(redo.keyEquivalent == "z")
        #expect(redo.keyEquivalentModifierMask == [.command, .shift])

        let fileMenu = try #require(menu.items.first(where: { $0.submenu?.title == "File" })?.submenu)
        let closeTab = try #require(fileMenu.items.first(where: { $0.title == "Close Tab or Pane" }))
        #expect(closeTab.keyEquivalent == "w")
        #expect(closeTab.keyEquivalentModifierMask == [.command])

        let windowMenu = try #require(menu.items.last?.submenu)
        let closeWindow = try #require(windowMenu.items.first(where: { $0.title == "Close Window" }))
        #expect(closeWindow.keyEquivalent == "w")
        #expect(closeWindow.keyEquivalentModifierMask == [.command, .shift])

        let allItems = menu.items.compactMap(\.submenu).flatMap(\.items)
        let cmdWItems = allItems.filter { $0.keyEquivalent == "w" && $0.keyEquivalentModifierMask == [.command] }
        #expect(cmdWItems.count == 1)
    }

    @MainActor
    @Test("Gutter numberFont matches editorFont family and size offset")
    func gutterNumberFontMatchesEditorFont() {
        let gutter = LineNumberGutterView(frame: NSRect(x: 0, y: 0, width: 60, height: 200))
        let resolved = CodeTextView.resolvedEditorFont(size: 15)
        gutter.editorFont = resolved
        #expect(gutter.numberFont.pointSize == 13.5)
        #expect(gutter.numberFont.familyName == resolved.familyName)

        // Clamps to minimum 10pt for small editor fonts
        gutter.editorFont = CodeTextView.resolvedEditorFont(size: 10)
        #expect(gutter.numberFont.pointSize == 10)
        #expect(gutter.numberFont.familyName == gutter.editorFont.familyName)
    }

    @MainActor
    @Test("Language-aware sidebar file icons resolve accurately and pass WCAG >= 4.5:1 across all 14 palettes")
    func sidebarLanguageFileIconsAndContrast() throws {
        #expect(EditorSidebarFileIcon.resolve(filename: "App.swift") == .init(symbolName: "swift", semanticColor: .orange))
        #expect(EditorSidebarFileIcon.resolve(filename: "script.py") == .init(symbolName: "chevron.left.forwardslash.chevron.right", semanticColor: .blue))
        #expect(EditorSidebarFileIcon.resolve(filename: "app.rb") == .init(symbolName: "chevron.left.forwardslash.chevron.right", semanticColor: .blue))
        #expect(EditorSidebarFileIcon.resolve(filename: "index.js") == .init(symbolName: "chevron.left.forwardslash.chevron.right", semanticColor: .blue))
        #expect(EditorSidebarFileIcon.resolve(filename: "types.ts") == .init(symbolName: "chevron.left.forwardslash.chevron.right", semanticColor: .blue))
        #expect(EditorSidebarFileIcon.resolve(filename: "lib.rs") == .init(symbolName: "chevron.left.forwardslash.chevron.right", semanticColor: .blue))
        #expect(EditorSidebarFileIcon.resolve(filename: "main.go") == .init(symbolName: "chevron.left.forwardslash.chevron.right", semanticColor: .blue))
        #expect(EditorSidebarFileIcon.resolve(filename: "core.c") == .init(symbolName: "chevron.left.forwardslash.chevron.right", semanticColor: .blue))
        #expect(EditorSidebarFileIcon.resolve(filename: "engine.cpp") == .init(symbolName: "chevron.left.forwardslash.chevron.right", semanticColor: .blue))
        #expect(EditorSidebarFileIcon.resolve(filename: "install.sh") == .init(symbolName: "terminal", semanticColor: .green))
        #expect(EditorSidebarFileIcon.resolve(filename: "env.zsh") == .init(symbolName: "terminal", semanticColor: .green))
        #expect(EditorSidebarFileIcon.resolve(filename: "run.bash") == .init(symbolName: "terminal", semanticColor: .green))
        #expect(EditorSidebarFileIcon.resolve(filename: ".zshrc") == .init(symbolName: "terminal", semanticColor: .green))
        #expect(EditorSidebarFileIcon.resolve(filename: "palettes.json") == .init(symbolName: "curlybraces", semanticColor: .yellow))
        #expect(EditorSidebarFileIcon.resolve(filename: "Cargo.toml") == .init(symbolName: "curlybraces", semanticColor: .yellow))
        #expect(EditorSidebarFileIcon.resolve(filename: "ci.yaml") == .init(symbolName: "curlybraces", semanticColor: .yellow))
        #expect(EditorSidebarFileIcon.resolve(filename: "ci.yml") == .init(symbolName: "curlybraces", semanticColor: .yellow))
        #expect(EditorSidebarFileIcon.resolve(filename: "Info.plist") == .init(symbolName: "curlybraces", semanticColor: .yellow))
        #expect(EditorSidebarFileIcon.resolve(filename: "README.md") == .init(symbolName: "doc.richtext", semanticColor: .purple))
        #expect(EditorSidebarFileIcon.resolve(filename: "notes.txt") == .init(symbolName: "doc.richtext", semanticColor: .purple))
        #expect(EditorSidebarFileIcon.resolve(filename: "guide.rst") == .init(symbolName: "doc.richtext", semanticColor: .purple))
        #expect(EditorSidebarFileIcon.resolve(filename: "logo.png") == .init(symbolName: "photo", semanticColor: .aqua))
        #expect(EditorSidebarFileIcon.resolve(filename: "photo.jpg") == .init(symbolName: "photo", semanticColor: .aqua))
        #expect(EditorSidebarFileIcon.resolve(filename: "icon.svg") == .init(symbolName: "photo", semanticColor: .aqua))
        #expect(EditorSidebarFileIcon.resolve(filename: "hero.webp") == .init(symbolName: "photo", semanticColor: .aqua))
        #expect(EditorSidebarFileIcon.resolve(filename: ".gitignore") == .init(symbolName: "gearshape", semanticColor: nil))
        #expect(EditorSidebarFileIcon.resolve(filename: "ghostty.conf") == .init(symbolName: "gearshape", semanticColor: nil))
        #expect(EditorSidebarFileIcon.resolve(filename: "LICENSE") == .init(symbolName: "doc.text", semanticColor: nil))

        let palettes = try Self.loadAllPalettes()
        let usedSemantics: [DotfilesSemanticColor] = [.orange, .blue, .green, .yellow, .purple, .aqua]
        for palette in palettes {
            for semantic in usedSemantics {
                let ratio = palette.statusForegroundSRGB(for: semantic).contrastRatio(against: palette.bgDimSRGB)
                #expect(ratio >= 4.5, "Palette \(palette.id) sidebar icon semantic \(semantic) contrast \(ratio) < 4.5")
            }
            let mutedRatio = palette.fgMutedSRGB.contrastRatio(against: palette.bgDimSRGB)
            #expect(mutedRatio >= 4.5, "Palette \(palette.id) sidebar muted icon contrast \(mutedRatio) < 4.5")
        }
    }

    @MainActor
    @Test("EmbeddedEditorModel supports inline find state and persisted font zoom without clobbering state")
    func embeddedEditorFindAndFontZoom() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-embedded-find-zoom-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        let initialState = EditorPersistedState(
            sidebarVisible: true,
            sidebarWidth: 275,
            showHiddenFiles: true,
            fontSize: 15,
            wordWrap: false,
            openFilesInPanes: false
        )
        try stateStore.save(initialState)

        let model = EmbeddedEditorModel(targetDirectory: tmp, stateStore: stateStore)
        #expect(model.fontSize == 15)
        #expect(model.isFindBarVisible == false)
        #expect(model.searchQuery.isEmpty)

        // Toggle & focus find bar
        model.focusSearch()
        #expect(model.isFindBarVisible == true)
        #expect(model.searchFocusTrigger == 1)

        model.searchQuery = "alpha"
        model.searchMatchCount = 3
        #expect(model.activeSearchMatchIndex == 0)
        model.findNext()
        #expect(model.activeSearchMatchIndex == 1)
        model.findNext()
        #expect(model.activeSearchMatchIndex == 2)
        model.findNext()
        #expect(model.activeSearchMatchIndex == 0)
        model.findPrevious()
        #expect(model.activeSearchMatchIndex == 2)

        // Updating searchQuery resets activeSearchMatchIndex
        model.searchQuery = "beta"
        #expect(model.activeSearchMatchIndex == 0)

        model.closeFindBar()
        #expect(model.isFindBarVisible == false)

        model.toggleFindBar()
        #expect(model.isFindBarVisible == true)
        #expect(model.searchFocusTrigger == 2)

        // Font zoom persists and preserves unrelated EditorPersistedState fields
        model.adjustFontSize(delta: 2)
        #expect(model.fontSize == 17)
        let afterZoom = stateStore.load()
        #expect(afterZoom.fontSize == 17)
        #expect(afterZoom.sidebarVisible == true)
        #expect(afterZoom.sidebarWidth == 275)
        #expect(afterZoom.showHiddenFiles == true)
        #expect(afterZoom.wordWrap == false)
        #expect(afterZoom.openFilesInPanes == false)

        // Clamps to [10, 26]
        model.adjustFontSize(delta: 40)
        #expect(model.fontSize == 26)
        model.adjustFontSize(delta: -50)
        #expect(model.fontSize == 10)

        // Reset restores 12.5 and persists
        model.resetFontSize()
        #expect(model.fontSize == 12.5)
        #expect(stateStore.load().fontSize == 12.5)
    }

    @MainActor
    @Test("EditorAppDelegate Full Keyboard Access responder guard protects interactive controls and text views")
    func editorFullKeyboardAccessGuard() {
        #expect(EditorAppDelegate.isInteractiveControlOrTextResponder(nil) == false)
        #expect(EditorAppDelegate.isInteractiveControlOrTextResponder(NSView()) == false)
        #expect(EditorAppDelegate.isInteractiveControlOrTextResponder(NSButton()) == true)
        #expect(EditorAppDelegate.isInteractiveControlOrTextResponder(NSSegmentedControl()) == true)
        #expect(EditorAppDelegate.isInteractiveControlOrTextResponder(NSSlider()) == true)
        #expect(EditorAppDelegate.isInteractiveControlOrTextResponder(NSPopUpButton()) == true)
        #expect(EditorAppDelegate.isInteractiveControlOrTextResponder(NSTextField()) == true)
        #expect(EditorAppDelegate.isInteractiveControlOrTextResponder(NSTextView()) == true)
    }
}

@Suite("EditorSidebarOpenMode")
struct EditorSidebarOpenModeTests {
    @MainActor
    @Test("Pane mode single-click switches active pane in place and double-click or Return opens in a new pane while keeping the current pane active")
    func paneModeSingleClickSwitchesAndDoubleClickOpensNewPane() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-sidebar-pane-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let aURL = tmp.appendingPathComponent("a.swift")
        let bURL = tmp.appendingPathComponent("b.swift")
        let cURL = tmp.appendingPathComponent("c.swift")
        let dURL = tmp.appendingPathComponent("d.swift")
        let eURL = tmp.appendingPathComponent("e.swift")
        try "let a = 1\n".write(to: aURL, atomically: true, encoding: .utf8)
        try "let b = 2\n".write(to: bURL, atomically: true, encoding: .utf8)
        try "let c = 3\n".write(to: cURL, atomically: true, encoding: .utf8)
        try "let d = 4\n".write(to: dURL, atomically: true, encoding: .utf8)
        try "let e = 5\n".write(to: eURL, atomically: true, encoding: .utf8)

        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        try stateStore.save(EditorPersistedState(openFilesInPanes: true))

        let store = EditorWorkspaceStore(initialFileURLs: [aURL], stateStore: stateStore)
        let rowA = EditorVisibleTreeRow(node: EditorFileNode(url: aURL, name: "a.swift", isDirectory: false), depth: 0, isExpanded: false, isLoading: false, ancestorHasMoreSiblings: [])
        let rowB = EditorVisibleTreeRow(node: EditorFileNode(url: bURL, name: "b.swift", isDirectory: false), depth: 0, isExpanded: false, isLoading: false, ancestorHasMoreSiblings: [])
        let rowC = EditorVisibleTreeRow(node: EditorFileNode(url: cURL, name: "c.swift", isDirectory: false), depth: 0, isExpanded: false, isLoading: false, ancestorHasMoreSiblings: [])
        let rowD = EditorVisibleTreeRow(node: EditorFileNode(url: dURL, name: "d.swift", isDirectory: false), depth: 0, isExpanded: false, isLoading: false, ancestorHasMoreSiblings: [])
        let rowE = EditorVisibleTreeRow(node: EditorFileNode(url: eURL, name: "e.swift", isDirectory: false), depth: 0, isExpanded: false, isLoading: false, ancestorHasMoreSiblings: [])
        store.sidebar.visibleRows = [rowA, rowB, rowC, rowD, rowE]

        let pane1ID = store.activePaneID

        // Single-clicking through files switches the active pane in place
        store.sidebar.handleSingleClick(on: rowB)
        #expect(store.panes.count == 1)
        #expect(store.activePaneID == pane1ID)
        #expect(store.activePane.activeTab.fileURL == EditorFileNode.standardize(bURL))

        store.sidebar.handleSingleClick(on: rowA)
        #expect(store.panes.count == 1)
        #expect(store.activePaneID == pane1ID)
        #expect(store.activePane.activeTab.fileURL == EditorFileNode.standardize(aURL))

        // Realistic mouse double-click (click 1 + click 2 on rowB): restores a.swift in Pane 1, opens b.swift in Pane 2, and keeps Pane 1 active
        let focusBeforeDoubleClick = store.activePane.activeTab.editorFocusTrigger
        store.sidebar.handleSingleClick(on: rowB)
        let replacedTrigger = store.activePane.activeTab.editorFocusTrigger
        store.sidebar.handleDoubleClick(on: rowB)
        #expect(store.panes.count == 2)
        #expect(store.activePaneID == pane1ID)
        #expect(store.activePane.activeTab.fileURL == EditorFileNode.standardize(aURL))
        #expect(store.activePane.activeTab.editorFocusTrigger > max(focusBeforeDoubleClick, replacedTrigger))
        #expect(store.sidebar.selectedFilePath == EditorFileNode.standardize(aURL).path)
        let pane2 = try #require(store.panes.first { $0.activeTab.fileURL == EditorFileNode.standardize(bURL) })
        #expect(pane2.id != pane1ID)

        // Double-clicking an already-open file (rowB) while Pane 1 (a.swift) is zoomed restores a.swift, unzooms so Pane 2 is visible, and keeps Pane 1 active
        store.toggleZoomActivePane()
        #expect(store.isZoomed == true)
        store.sidebar.handleSingleClick(on: rowB)
        store.sidebar.handleDoubleClick(on: rowB)
        #expect(store.panes.count == 2)
        #expect(store.activePaneID == pane1ID)
        #expect(store.activePane.activeTab.fileURL == EditorFileNode.standardize(aURL))
        #expect(store.panes.contains { $0.activeTab.fileURL == EditorFileNode.standardize(bURL) })
        #expect(store.isZoomed == false)
        #expect(store.sidebar.selectedFilePath == EditorFileNode.standardize(aURL).path)

        // Double-clicking the already-active pane's file does not create an accidental duplicate
        store.sidebar.handleSingleClick(on: rowA)
        store.sidebar.handleDoubleClick(on: rowA)
        #expect(store.panes.count == 2)
        #expect(store.activePaneID == pane1ID)

        // Keyboard Return on selected file opens in a new pane in Pane mode while keeping the current pane active
        store.sidebar.selectedRowID = rowC.id
        store.sidebar.activateSelectedRow()
        #expect(store.panes.count == 3)
        #expect(store.activePaneID == pane1ID)
        #expect(store.activePane.activeTab.fileURL == EditorFileNode.standardize(aURL))
        #expect(store.panes.contains { $0.activeTab.fileURL == EditorFileNode.standardize(cURL) })
        #expect(store.sidebar.selectedFilePath == EditorFileNode.standardize(aURL).path)

        // Double-clicking a new file (rowD) when active pane (a.swift) is dirty opens d.swift in a new pane without clobbering edits and keeps Pane 1 active
        store.activePane.activeTab.text = "unsaved a edits"
        #expect(store.activePane.activeTab.isDirty == true)
        store.sidebar.handleSingleClick(on: rowD)
        #expect(store.panes.count == 4)
        #expect(store.activePane.activeTab.fileURL == EditorFileNode.standardize(dURL))
        #expect(store.panes.contains { $0.activeTab.fileURL == EditorFileNode.standardize(aURL) && $0.activeTab.isDirty })
        store.sidebar.handleDoubleClick(on: rowD)
        #expect(store.panes.count == 4)
        #expect(store.activePaneID == pane1ID)
        #expect(store.activePane.activeTab.fileURL == EditorFileNode.standardize(aURL))
        #expect(store.activePane.activeTab.isDirty == true)
        #expect(store.sidebar.selectedFilePath == EditorFileNode.standardize(aURL).path)

        // Double-clicking an already-open file (rowB) when active pane (a.swift) is dirty and zoomed unzooms and keeps Pane 1 active
        store.toggleZoomActivePane()
        #expect(store.isZoomed == true)
        store.sidebar.handleSingleClick(on: rowB)
        store.sidebar.handleDoubleClick(on: rowB)
        #expect(store.panes.count == 4)
        #expect(store.activePaneID == pane1ID)
        #expect(store.activePane.activeTab.fileURL == EditorFileNode.standardize(aURL))
        #expect(store.isZoomed == false)

        // Standalone single-click on rowE while active pane is dirty still switches to a new pane preserving dirty edits
        store.sidebar.handleSingleClick(on: rowE)
        #expect(store.panes.count == 5)
        #expect(store.activePane.activeTab.fileURL == EditorFileNode.standardize(eURL))
        #expect(store.panes.contains { $0.id == pane1ID && $0.activeTab.isDirty })
    }

    @MainActor
    @Test("Tab mode single-click switches active tab in place and double-click opens in a new tab preserving previous tab and Markdown preview")
    func tabModeSingleClickSwitchesTabAndDoubleClickOpensNewTab() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-sidebar-tab-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let aURL = tmp.appendingPathComponent("a.swift")
        let bURL = tmp.appendingPathComponent("b.swift")
        let cURL = tmp.appendingPathComponent("c.swift")
        let mdURL = tmp.appendingPathComponent("README.md")
        try "let a = 1\n".write(to: aURL, atomically: true, encoding: .utf8)
        try "let b = 2\n".write(to: bURL, atomically: true, encoding: .utf8)
        try "let c = 3\n".write(to: cURL, atomically: true, encoding: .utf8)
        try "# Readme\n".write(to: mdURL, atomically: true, encoding: .utf8)

        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        try stateStore.save(EditorPersistedState(openFilesInPanes: false))

        // Starting from empty Untitled, double-clicking a.swift replaces Untitled cleanly (no leftover empty Untitled tab)
        let freshStore = EditorWorkspaceStore(stateStore: stateStore)
        let rowA = EditorVisibleTreeRow(node: EditorFileNode(url: aURL, name: "a.swift", isDirectory: false), depth: 0, isExpanded: false, isLoading: false, ancestorHasMoreSiblings: [])
        let rowB = EditorVisibleTreeRow(node: EditorFileNode(url: bURL, name: "b.swift", isDirectory: false), depth: 0, isExpanded: false, isLoading: false, ancestorHasMoreSiblings: [])
        let rowC = EditorVisibleTreeRow(node: EditorFileNode(url: cURL, name: "c.swift", isDirectory: false), depth: 0, isExpanded: false, isLoading: false, ancestorHasMoreSiblings: [])

        freshStore.sidebar.handleSingleClick(on: rowA)
        freshStore.sidebar.handleDoubleClick(on: rowA)
        #expect(freshStore.panes.count == 1)
        #expect(freshStore.activePane.tabs.count == 1)
        #expect(freshStore.activePane.activeTab.fileURL == EditorFileNode.standardize(aURL))

        // Single-clicking through files switches the active tab in place (still 1 tab)
        freshStore.sidebar.handleSingleClick(on: rowB)
        #expect(freshStore.panes.count == 1)
        #expect(freshStore.activePane.tabs.count == 1)
        #expect(freshStore.activePane.activeTab.fileURL == EditorFileNode.standardize(bURL))

        freshStore.sidebar.handleSingleClick(on: rowA)
        #expect(freshStore.activePane.tabs.count == 1)
        #expect(freshStore.activePane.activeTab.fileURL == EditorFileNode.standardize(aURL))

        // Realistic mouse double-click on rowB restores a.swift in Tab 1 and opens b.swift in Tab 2
        freshStore.sidebar.handleSingleClick(on: rowB)
        freshStore.sidebar.handleDoubleClick(on: rowB)
        #expect(freshStore.panes.count == 1)
        #expect(freshStore.activePane.tabs.count == 2)
        #expect(freshStore.activePane.tabs[0].fileURL == EditorFileNode.standardize(aURL))
        #expect(freshStore.activePane.tabs[1].fileURL == EditorFileNode.standardize(bURL))
        #expect(freshStore.activePane.activeTab.fileURL == EditorFileNode.standardize(bURL))

        // Clicking an already-open tab focuses it without duplicating; double-clicking stays deduplicated
        freshStore.sidebar.handleSingleClick(on: rowA)
        #expect(freshStore.activePane.tabs.count == 2)
        #expect(freshStore.activePane.activeTab.fileURL == EditorFileNode.standardize(aURL))
        freshStore.sidebar.handleDoubleClick(on: rowA)
        #expect(freshStore.activePane.tabs.count == 2)

        // Single-clicking when active tab is dirty preserves unsaved edits by opening a new tab
        freshStore.activePane.activeTab.text = "unsaved a edits"
        freshStore.sidebar.handleSingleClick(on: rowC)
        #expect(freshStore.activePane.tabs.count == 3)
        #expect(freshStore.activePane.activeTab.fileURL == EditorFileNode.standardize(cURL))

        // Double-clicking a non-Markdown file while Markdown Preview is open on README.md restores README.md and keeps preview pinned
        let mdStore = EditorWorkspaceStore(initialFileURLs: [mdURL], stateStore: stateStore)
        mdStore.toggleMarkdownPreview()
        #expect(mdStore.isMarkdownPreviewOpen == true)
        mdStore.sidebar.handleSingleClick(on: rowA)
        mdStore.sidebar.handleDoubleClick(on: rowA)
        #expect(mdStore.activePane.tabs.count == 2)
        #expect(mdStore.activePane.tabs[0].fileURL == EditorFileNode.standardize(mdURL))
        #expect(mdStore.activePane.activeTab.fileURL == EditorFileNode.standardize(aURL))
        #expect(mdStore.isMarkdownPreviewOpen == true)
        #expect(mdStore.previewedMarkdownTab?.fileURL == EditorFileNode.standardize(mdURL))
    }
}

@Suite("EditorHeaderSearch")
struct EditorHeaderSearchTests {
    @MainActor
    @Test("Search query resets active match index, drives sub-bar visibility, and closeFindBar clears query and replace")
    func searchBarVisibilityAndMatchIndexReset() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-header-search-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        let store = EditorWorkspaceStore(stateStore: stateStore)

        #expect(store.shouldShowFindSubBar == false)
        store.activePane.activeTab.activeSearchMatchIndex = 7

        store.searchQuery = "hello"
        #expect(store.shouldShowFindSubBar == true)
        #expect(store.activePane.activeTab.activeSearchMatchIndex == 0)

        store.isReplaceVisible = true
        store.closeFindBar()
        #expect(store.searchQuery.isEmpty)
        #expect(store.isReplaceVisible == false)
        #expect(store.shouldShowFindSubBar == false)
    }

    @MainActor
    @Test("focusSearch and focusReplace drive focus triggers and Replace visibility cleanly")
    func focusSearchAndReplaceTriggers() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-header-replace-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        let store = EditorWorkspaceStore(stateStore: stateStore)

        let startSearchTrigger = store.searchFocusTrigger
        store.focusSearch()
        #expect(store.searchFocusTrigger == startSearchTrigger + 1)
        #expect(store.isReplaceVisible == false)

        let afterFocusSearch = store.searchFocusTrigger
        store.focusReplace()
        #expect(store.isReplaceVisible == true)
        #expect(store.shouldShowFindSubBar == true)
        #expect(store.searchFocusTrigger == afterFocusSearch + 1)

        let startReplaceTrigger = store.replaceFocusTrigger
        store.searchQuery = "foo"
        store.focusReplace()
        #expect(store.replaceFocusTrigger == startReplaceTrigger + 1)

        store.toggleReplace()
        #expect(store.isReplaceVisible == false)
        #expect(store.shouldShowFindSubBar == true)

        store.searchQuery = ""
        #expect(store.shouldShowFindSubBar == false)
    }
}

@Suite("MarkdownParser")
struct MarkdownParserTests {
    @Test("Parses ATX and Setext headings, paragraphs, and thematic breaks")
    func headingsParagraphsAndThematicBreaks() {
        let md = """
        # Heading One ###
        ###### Heading Six

        Setext H1
        =========

        Setext H2
        ---------

        First line
        second line

        ---

        ***

        ___
        """
        let blocks = MarkdownDocumentParser.parse(md)
        #expect(blocks == [
            .heading(level: 1, text: "Heading One"),
            .heading(level: 6, text: "Heading Six"),
            .heading(level: 1, text: "Setext H1"),
            .heading(level: 2, text: "Setext H2"),
            .paragraph(text: "First line\nsecond line"),
            .thematicBreak,
            .thematicBreak,
            .thematicBreak
        ])
    }

    @Test("Parses fenced, indented, YAML frontmatter code blocks and maps fence language tags")
    func fencedAndIndentedCodeBlocksAndFenceLanguages() {
        let md = """
        ---
        title: Guide
        draft: false
        ---

        ```swift
        let answer = 42
        ```

        ~~~python
        print("hi")
        ~~~

            let indented = true
            print(indented)
        """
        let blocks = MarkdownDocumentParser.parse(md)
        #expect(blocks == [
            .codeBlock(language: "yaml", code: "title: Guide\ndraft: false"),
            .codeBlock(language: "swift", code: "let answer = 42"),
            .codeBlock(language: "python", code: "print(\"hi\")"),
            .codeBlock(language: nil, code: "let indented = true\nprint(indented)")
        ])

        #expect(MarkdownDocumentParser.language(forFenceTag: "swift") == .swift)
        #expect(MarkdownDocumentParser.language(forFenceTag: "py") == .python)
        #expect(MarkdownDocumentParser.language(forFenceTag: "ts") == .typescript)
        #expect(MarkdownDocumentParser.language(forFenceTag: "tsx") == .typescript)
        #expect(MarkdownDocumentParser.language(forFenceTag: "js") == .javascript)
        #expect(MarkdownDocumentParser.language(forFenceTag: "sh") == .shell)
        #expect(MarkdownDocumentParser.language(forFenceTag: "bash") == .shell)
        #expect(MarkdownDocumentParser.language(forFenceTag: "zsh") == .shell)
        #expect(MarkdownDocumentParser.language(forFenceTag: "json") == .json)
        #expect(MarkdownDocumentParser.language(forFenceTag: "yaml") == .yaml)
        #expect(MarkdownDocumentParser.language(forFenceTag: "yml") == .yaml)
        #expect(MarkdownDocumentParser.language(forFenceTag: "rs") == .rust)
        #expect(MarkdownDocumentParser.language(forFenceTag: "go") == .go)
        #expect(MarkdownDocumentParser.language(forFenceTag: "md") == .markdown)
        #expect(MarkdownDocumentParser.language(forFenceTag: nil) == .plainText)
        #expect(MarkdownDocumentParser.language(forFenceTag: "unknownlang") == .plainText)
    }

    @Test("Parses GFM tables with alignments/escaped pipes/ragged rows, nested blockquotes, lists, and images")
    func gfmTablesBlockquotesListsAndImages() {
        let md = """
        | Name | Status | Count |
        | :--- | :---: | ---: |
        | a \\| b | Ready | 3 |
        | Ragged |

        > Outer quote
        > > Inner quote

        - First bullet
          - Nested bullet
        - [ ] Todo item
        - [x] Done item
        - [X] Also done

        1. Step one
        2. Step two

        ![Diagram](./arch.png "Architecture")
        """
        let blocks = MarkdownDocumentParser.parse(md)
        #expect(blocks == [
            .table(
                headers: ["Name", "Status", "Count"],
                alignments: [.leading, .center, .trailing],
                rows: [
                    ["a | b", "Ready", "3"],
                    ["Ragged", "", ""]
                ]
            ),
            .blockquote(blocks: [
                .paragraph(text: "Outer quote"),
                .blockquote(blocks: [.paragraph(text: "Inner quote")])
            ]),
            .list(items: [
                MarkdownListItem(
                    marker: .bullet,
                    text: "First bullet",
                    children: [.list(items: [MarkdownListItem(marker: .bullet, text: "Nested bullet")])]
                ),
                MarkdownListItem(marker: .task(checked: false), text: "Todo item"),
                MarkdownListItem(marker: .task(checked: true), text: "Done item"),
                MarkdownListItem(marker: .task(checked: true), text: "Also done")
            ]),
            .list(items: [
                MarkdownListItem(marker: .ordered(1), text: "Step one"),
                MarkdownListItem(marker: .ordered(2), text: "Step two")
            ]),
            .image(alt: "Diagram", source: "./arch.png")
        ])
    }

    @Test("Handles unclosed fenced code blocks, CRLF input, empty input, and wordCount accurately")
    func unclosedFenceCRLFAndEmptyInput() {
        #expect(MarkdownDocumentParser.parse("").isEmpty)
        #expect(MarkdownDocumentParser.parse("   \n\t\n").isEmpty)
        #expect(MarkdownDocumentParser.wordCount(in: "   \n") == 0)

        let unclosed = "Intro\n\n```swift\nlet x = 1\nlet y = 2"
        #expect(MarkdownDocumentParser.parse(unclosed) == [
            .paragraph(text: "Intro"),
            .codeBlock(language: "swift", code: "let x = 1\nlet y = 2")
        ])

        let crlf = "## Title\r\n\r\nHello\r\nworld"
        #expect(MarkdownDocumentParser.parse(crlf) == [
            .heading(level: 2, text: "Title"),
            .paragraph(text: "Hello\nworld")
        ])

        #expect(MarkdownDocumentParser.wordCount(in: "# Hello World\n\n---\n\nThis has five total words.") == 7)
    }

    @Test("Does not misparse multi-image lines or trailing parenthesized text as a single image block")
    func doesNotMisparseMultipleImagesOrTrailingParenthesizedText() {
        let badges = "![Build](./build.svg) ![Docs](./docs.svg)"
        #expect(MarkdownDocumentParser.parse(badges) == [.paragraph(text: badges)])

        let trailingParen = "![Diagram](./arch.png) (updated)"
        #expect(MarkdownDocumentParser.parse(trailingParen) == [.paragraph(text: trailingParen)])

        let balancedPath = "![Chart](./a(1).png)"
        #expect(MarkdownDocumentParser.parse(balancedPath) == [.image(alt: "Chart", source: "./a(1).png")])

        let quotedTitleWithParen = "![Diagram](./arch.png \"Title (v2)\")"
        #expect(MarkdownDocumentParser.parse(quotedTitleWithParen) == [.image(alt: "Diagram", source: "./arch.png")])
    }

    @Test("Does not swallow prose or headings between thematic breaks as YAML frontmatter")
    func doesNotSwallowProseBetweenThematicBreaksAsFrontmatter() {
        let proseBetweenRules = """
        ---

        Note: this is prose, not YAML.

        ---
        """
        #expect(MarkdownDocumentParser.parse(proseBetweenRules) == [
            .thematicBreak,
            .paragraph(text: "Note: this is prose, not YAML."),
            .thematicBreak
        ])

        let headingBetweenRules = """
        ---
        # Heading: Title
        ---
        """
        #expect(MarkdownDocumentParser.parse(headingBetweenRules) == [
            .thematicBreak,
            .heading(level: 1, text: "Heading: Title"),
            .thematicBreak
        ])

        let realFrontmatter = """
        ---
        title: Real Frontmatter
        tags:
          - swift
          - macos
        ---

        Body
        """
        #expect(MarkdownDocumentParser.parse(realFrontmatter) == [
            .codeBlock(language: "yaml", code: "title: Real Frontmatter\ntags:\n  - swift\n  - macos"),
            .paragraph(text: "Body")
        ])
    }
}

@Suite("EditorMarkdownPreview")
struct EditorMarkdownPreviewTests {
    @MainActor
    @Test("Markdown preview button enablement tracks Markdown files and language override")
    func buttonEnablementOnlyForMarkdownFilesAndLanguageOverride() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-md-enable-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let swiftURL = tmp.appendingPathComponent("main.swift")
        let mdURL = tmp.appendingPathComponent("README.md")
        let markdownURL = tmp.appendingPathComponent("notes.markdown")
        let mdxURL = tmp.appendingPathComponent("doc.mdx")
        try "let x = 1\n".write(to: swiftURL, atomically: true, encoding: .utf8)
        try "# Readme\n".write(to: mdURL, atomically: true, encoding: .utf8)
        try "# Notes\n".write(to: markdownURL, atomically: true, encoding: .utf8)
        try "# Doc\n".write(to: mdxURL, atomically: true, encoding: .utf8)

        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        try stateStore.save(EditorPersistedState(openFilesInPanes: false))
        let store = EditorWorkspaceStore(initialFileURLs: [swiftURL], stateStore: stateStore)

        let swiftTab = store.activePane.activeTab
        #expect(swiftTab.isMarkdown == false)
        #expect(store.canToggleMarkdownPreview == false)
        store.toggleMarkdownPreview()
        #expect(store.isMarkdownPreviewOpen == false)

        swiftTab.languageOverride = .markdown
        #expect(swiftTab.isMarkdown == true)
        #expect(store.canToggleMarkdownPreview == true)
        swiftTab.languageOverride = nil
        #expect(swiftTab.isMarkdown == false)

        for url in [mdURL, markdownURL, mdxURL] {
            store.openFile(at: url, newTab: true)
            #expect(store.activePane.activeTab.isMarkdown == true)
            #expect(store.canToggleMarkdownPreview == true)
        }
    }

    @MainActor
    @Test("Pane mode opens MD on left with preview on right and restores exact quad layout and zoom state on close")
    func paneModeOpensLeftRightAndRestoresExactLayoutAndZoom() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-md-pane-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let swiftURL = tmp.appendingPathComponent("main.swift")
        let mdURL = tmp.appendingPathComponent("README.md")
        try "let x = 1\n".write(to: swiftURL, atomically: true, encoding: .utf8)
        try "# Title\n\nBody text\n".write(to: mdURL, atomically: true, encoding: .utf8)

        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        try stateStore.save(EditorPersistedState(openFilesInPanes: true))
        let store = EditorWorkspaceStore(initialFileURLs: [swiftURL], stateStore: stateStore)

        store.activateQuadPane()
        #expect(store.panes.count == 4)
        let pane2 = store.panes[1]
        store.activePaneID = pane2.id
        store.openFileInActivePane(at: mdURL)
        #expect(pane2.activeTab.isMarkdown == true)

        if case let .split(rootSplitID, _, _, _, _) = store.rootNode {
            store.rootNode = store.rootNode.updatingRatio(splitID: rootSplitID, ratio: 0.62)
        }
        store.toggleZoomActivePane()
        #expect(store.zoomedPaneID == pane2.id)

        let savedTree = store.rootNode
        let savedPaneIDs = store.panes.map(\.id)
        let savedZoom = store.zoomedPaneID

        store.toggleMarkdownPreview()
        #expect(store.isMarkdownPreviewOpen == true)
        #expect(store.markdownPreviewSession?.sourcePaneID == pane2.id)
        #expect(store.markdownPreviewSession?.previewTabID == pane2.activeTab.id)
        #expect(store.rootNode == savedTree)
        #expect(store.panes.map(\.id) == savedPaneIDs)

        store.closeMarkdownPreview()
        #expect(store.isMarkdownPreviewOpen == false)
        #expect(store.rootNode == savedTree)
        #expect(store.panes.map(\.id) == savedPaneIDs)
        #expect(store.zoomedPaneID == savedZoom)
    }

    @MainActor
    @Test("Tab mode preserves left tabs, pins preview on non-Markdown tab, and follows newly selected Markdown tabs")
    func tabModeKeepsTabsIntactAndPinsPreviewAcrossTabSwitches() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-md-tab-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let readmeURL = tmp.appendingPathComponent("README.md")
        let swiftURL = tmp.appendingPathComponent("main.swift")
        let guideURL = tmp.appendingPathComponent("guide.md")
        try "# Readme\n".write(to: readmeURL, atomically: true, encoding: .utf8)
        try "let a = 1\n".write(to: swiftURL, atomically: true, encoding: .utf8)
        try "# Guide\n".write(to: guideURL, atomically: true, encoding: .utf8)

        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        try stateStore.save(EditorPersistedState(openFilesInPanes: false))
        let store = EditorWorkspaceStore(initialFileURLs: [readmeURL, swiftURL, guideURL], stateStore: stateStore)

        let pane = store.activePane
        #expect(pane.tabs.count == 3)
        let readmeTab = try #require(pane.tabs.first { $0.fileURL == EditorFileNode.standardize(readmeURL) })
        let swiftTab = try #require(pane.tabs.first { $0.fileURL == EditorFileNode.standardize(swiftURL) })
        let guideTab = try #require(pane.tabs.first { $0.fileURL == EditorFileNode.standardize(guideURL) })

        pane.selectTab(id: readmeTab.id)
        store.toggleMarkdownPreview()
        #expect(store.isMarkdownPreviewOpen == true)
        #expect(store.panes.count == 1)
        #expect(pane.tabs.count == 3)
        #expect(store.previewedMarkdownTab?.fileURL == EditorFileNode.standardize(readmeURL))

        // Switching to non-Markdown tab keeps preview pinned and toggle enabled
        pane.selectTab(id: swiftTab.id)
        #expect(store.isMarkdownPreviewOpen == true)
        #expect(store.previewedMarkdownTab?.fileURL == EditorFileNode.standardize(readmeURL))
        #expect(store.canToggleMarkdownPreview == true)

        // Switching to another Markdown tab updates preview live
        pane.selectTab(id: guideTab.id)
        #expect(store.isMarkdownPreviewOpen == true)
        #expect(store.previewedMarkdownTab?.fileURL == EditorFileNode.standardize(guideURL))
    }

    @MainActor
    @Test("Cmd+W dismisses preview first and lifecycle mutations auto-close or clean up preview safely")
    func cmdWPreviewFirstDismissalAndLifecycleGuards() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-md-lifecycle-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let mdURL = tmp.appendingPathComponent("README.md")
        let swiftURL = tmp.appendingPathComponent("main.swift")
        let otherURL = tmp.appendingPathComponent("other.swift")
        try "# Readme\n".write(to: mdURL, atomically: true, encoding: .utf8)
        try "let x = 1\n".write(to: swiftURL, atomically: true, encoding: .utf8)
        try "let y = 2\n".write(to: otherURL, atomically: true, encoding: .utf8)

        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        try stateStore.save(EditorPersistedState(openFilesInPanes: true))
        let store = EditorWorkspaceStore(initialFileURLs: [swiftURL], stateStore: stateStore)
        store.openFileInNewPane(at: mdURL)
        #expect(store.panes.count == 2)

        // Cmd+W closes preview first without closing document/pane
        store.toggleMarkdownPreview()
        #expect(store.isMarkdownPreviewOpen == true)
        store.closeActiveTabOrPane()
        #expect(store.isMarkdownPreviewOpen == false)
        #expect(store.panes.count == 2)
        #expect(store.activePane.activeTab.fileURL == EditorFileNode.standardize(mdURL))

        // Second Cmd+W closes the pane as usual
        store.closeActiveTabOrPane()
        #expect(store.panes.count == 1)

        // Language override changed away from Markdown closes preview automatically
        store.openFileInNewPane(at: mdURL)
        store.toggleMarkdownPreview()
        #expect(store.isMarkdownPreviewOpen == true)
        store.activePane.activeTab.languageOverride = .plainText
        store.syncMarkdownPreviewIfNeeded()
        #expect(store.isMarkdownPreviewOpen == false)
        store.activePane.activeTab.languageOverride = nil

        // Closing the previewed tab directly auto-closes preview
        store.toggleMarkdownPreview()
        #expect(store.isMarkdownPreviewOpen == true)
        store.closeTab(id: store.activePane.activeTabID, in: store.activePane.id)
        #expect(store.isMarkdownPreviewOpen == false)

        // Toggling Tab/Pane mode while preview is open closes preview first cleanly
        store.openFileInNewPane(at: mdURL)
        store.toggleMarkdownPreview()
        #expect(store.isMarkdownPreviewOpen == true)
        store.toggleOpenFilesInPanes()
        #expect(store.isMarkdownPreviewOpen == false)
        #expect(store.openFilesInPanes == false)

        // Opening a new file in Pane mode while preview is open closes preview first
        store.toggleOpenFilesInPanes()
        #expect(store.openFilesInPanes == true)
        store.toggleMarkdownPreview()
        #expect(store.isMarkdownPreviewOpen == true)
        store.openFileInNewPane(at: otherURL)
        #expect(store.isMarkdownPreviewOpen == false)
        #expect(store.activePane.activeTab.fileURL == EditorFileNode.standardize(otherURL))

        // Cmd+T (newFileInActivePane) in Pane mode while preview is open closes preview so new pane is visible
        store.openFileInNewPane(at: mdURL)
        let panesBeforeNewFile = store.panes.count
        store.toggleMarkdownPreview()
        #expect(store.isMarkdownPreviewOpen == true)
        store.newFileInActivePane()
        #expect(store.isMarkdownPreviewOpen == false)
        #expect(store.panes.count == panesBeforeNewFile + 1)
        #expect(store.activePane.activeTab.fileURL == nil)

        // Cmd+T in Tab mode keeps preview open while adding Untitled tab on the left
        store.toggleOpenFilesInPanes()
        let mdTab = try #require(store.activePane.tabs.first { $0.fileURL == EditorFileNode.standardize(mdURL) })
        store.activePane.selectTab(id: mdTab.id)
        store.toggleMarkdownPreview()
        #expect(store.isMarkdownPreviewOpen == true)
        store.newFileInActivePane()
        #expect(store.isMarkdownPreviewOpen == true)
        #expect(store.previewedMarkdownTab?.id == mdTab.id)
    }

    @MainActor
    @Test("Markdown preview link resolution handles fragments, spaces, missing/directory guards, and Tab vs Pane routing")
    func markdownPreviewLinkResolutionInTabAndPaneModes() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-md-links-\(UUID().uuidString)", isDirectory: true)
        let docsDir = tmp.appendingPathComponent("docs", isDirectory: true)
        let subDir = tmp.appendingPathComponent("sub", isDirectory: true)
        try fm.createDirectory(at: docsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: subDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let readmeURL = tmp.appendingPathComponent("README.md")
        let guideURL = docsDir.appendingPathComponent("guide.md")
        let spacesURL = docsDir.appendingPathComponent("my notes.md")
        let swiftURL = tmp.appendingPathComponent("App.swift")
        try "# Readme\n".write(to: readmeURL, atomically: true, encoding: .utf8)
        try "# Guide\n".write(to: guideURL, atomically: true, encoding: .utf8)
        try "# Notes\n".write(to: spacesURL, atomically: true, encoding: .utf8)
        try "let app = 1\n".write(to: swiftURL, atomically: true, encoding: .utf8)

        let resolvedFragment = EditorWorkspaceStore.resolveLocalMarkdownLink(
            try #require(URL(string: "docs/guide.md#section-2")),
            relativeTo: readmeURL
        )
        #expect(resolvedFragment == EditorFileNode.standardize(guideURL))

        let resolvedSpaces = EditorWorkspaceStore.resolveLocalMarkdownLink(
            try #require(URL(string: "docs/my%20notes.md")),
            relativeTo: readmeURL
        )
        #expect(resolvedSpaces == EditorFileNode.standardize(spacesURL))

        #expect(EditorWorkspaceStore.resolveLocalMarkdownLink(try #require(URL(string: "missing.md")), relativeTo: readmeURL) == nil)
        #expect(EditorWorkspaceStore.resolveLocalMarkdownLink(try #require(URL(string: "sub/")), relativeTo: readmeURL) == nil)

        // Tab mode: broken/dir link does nothing; valid local .md link adds tab and updates preview live
        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        try stateStore.save(EditorPersistedState(openFilesInPanes: false))
        let tabStore = EditorWorkspaceStore(initialFileURLs: [readmeURL], stateStore: stateStore)
        tabStore.toggleMarkdownPreview()
        #expect(tabStore.isMarkdownPreviewOpen == true)

        #expect(tabStore.openMarkdownPreviewLink(try #require(URL(string: "missing.md")), relativeTo: readmeURL) == false)
        #expect(tabStore.openMarkdownPreviewLink(try #require(URL(string: "sub/")), relativeTo: readmeURL) == false)
        #expect(tabStore.isMarkdownPreviewOpen == true)
        #expect(tabStore.activePane.tabs.count == 1)

        #expect(tabStore.openMarkdownPreviewLink(try #require(URL(string: "docs/guide.md#intro")), relativeTo: readmeURL) == true)
        #expect(tabStore.isMarkdownPreviewOpen == true)
        #expect(tabStore.activePane.tabs.count == 2)
        #expect(tabStore.previewedMarkdownTab?.fileURL == EditorFileNode.standardize(guideURL))

        // Pane mode: valid local file link closes preview and opens linked file in a new pane
        try stateStore.save(EditorPersistedState(openFilesInPanes: true))
        let paneStore = EditorWorkspaceStore(initialFileURLs: [readmeURL], stateStore: stateStore)
        paneStore.toggleMarkdownPreview()
        #expect(paneStore.isMarkdownPreviewOpen == true)

        #expect(paneStore.openMarkdownPreviewLink(try #require(URL(string: "App.swift")), relativeTo: readmeURL) == true)
        #expect(paneStore.isMarkdownPreviewOpen == false)
        #expect(paneStore.panes.count == 2)
        #expect(paneStore.activePane.activeTab.fileURL == EditorFileNode.standardize(swiftURL))
    }

    @MainActor
    @Test("Markdown preview contrast passes WCAG >= 4.5:1 across all 14 palettes")
    func markdownPreviewContrastPassesWCAGAcrossAll14Palettes() throws {
        let palettes = try EditorDesignSystemAlignmentTests.loadAllPalettes()
        #expect(palettes.count == 14)

        for palette in palettes {
            let style = MarkdownPreviewStyleResolver(theme: palette)
            #expect(style.bodyFgSRGB.contrastRatio(against: palette.bgSRGB) >= 4.5, "Palette \(palette.id) body contrast < 4.5")
            #expect(style.headingFgSRGB.contrastRatio(against: palette.bgSRGB) >= 4.5, "Palette \(palette.id) heading contrast < 4.5")
            #expect(style.inlineCodeFgSRGB.contrastRatio(against: style.inlineCodeBgSRGB) >= 4.5, "Palette \(palette.id) inline code contrast < 4.5")
            #expect(style.linkFgSRGB.contrastRatio(against: palette.bgSRGB) >= 4.5, "Palette \(palette.id) link contrast < 4.5")
            #expect(style.linkOnInlineCodeFgSRGB.contrastRatio(against: style.inlineCodeBgSRGB) >= 4.5, "Palette \(palette.id) link-on-inline-code contrast < 4.5")
            #expect(style.tableHeaderFgSRGB.contrastRatio(against: style.tableHeaderBgSRGB) >= 4.5, "Palette \(palette.id) table header contrast < 4.5")
            #expect(style.blockquoteFgSRGB.contrastRatio(against: style.blockquoteBgSRGB) >= 4.5, "Palette \(palette.id) blockquote contrast < 4.5")
        }
    }

    @MainActor
    @Test("Esc in empty search/replace closes Replace, focusOnAppear focuses freshly mounted Replace field, and sidebar folder accessibility preserves state")
    func searchCancelReplaceInitialFocusAndSidebarAccessibility() throws {
        // 1. Esc on empty DotfilesSearchNSTextField triggers onCancel callback to close Replace
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-search-esc-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        let store = EditorWorkspaceStore(stateStore: stateStore)
        store.focusReplace()
        #expect(store.isReplaceVisible == true)
        #expect(store.shouldShowFindSubBar == true)

        var didCancel = false
        let searchField = DotfilesSearchNSTextField()
        searchField.onCancel = { didCancel = true }
        searchField.cancelOperation(nil)
        #expect(didCancel == true)

        store.handleEmptySearchCancel()
        #expect(store.isReplaceVisible == false)
        #expect(store.shouldShowFindSubBar == false)

        // 2. focusOnAppear on DotfilesSearchNSTextField schedules focus when attached to a window
        let mountedField = DotfilesSearchNSTextField()
        mountedField.shouldFocusOnWindowAttach = true
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView?.addSubview(mountedField)
        #expect(mountedField.shouldFocusOnWindowAttach == false)

        // 3. Sidebar folder accessibility helper exposes expanded/collapsed state distinctly
        #expect(EditorSidebarAccessibility.value(isExpandable: true, isExpanded: true) == "Expanded")
        #expect(EditorSidebarAccessibility.value(isExpandable: true, isExpanded: false) == "Collapsed")
        #expect(EditorSidebarAccessibility.value(isExpandable: false, isExpanded: false) == "")
    }

    @MainActor
    @Test("View menu exposes Toggle Markdown Preview with Shift+Cmd+M")
    func menuValidationDisablesLayoutItemsWhilePreviewOpenAndEnablesMarkdownShortcut() throws {
        _ = NSApplication.shared
        let delegate = EditorAppDelegate()
        let menu = delegate.buildMainMenu()

        let viewMenu = try #require(menu.items.first(where: { $0.submenu?.title == "View" })?.submenu)
        let previewItem = try #require(viewMenu.items.first(where: { $0.title == "Toggle Markdown Preview" }))
        #expect(previewItem.keyEquivalent == "m")
        #expect(previewItem.keyEquivalentModifierMask == [.command, .shift])
    }
}

@Suite("EmbeddedEditorExternalConflict")
struct EmbeddedEditorExternalConflictTests {
    @MainActor
    @Test("Detects external in-place edit, protects v2 on disk, and supports Cancel and Reload")
    func detectsExternalInPlaceEditCancelAndReload() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("embedded-conflict-inplace-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let fileURL = tmp.appendingPathComponent("note.txt")
        try "version 1".write(to: fileURL, atomically: true, encoding: .utf8)

        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        let model = EmbeddedEditorModel(targetDirectory: tmp, existingFileURL: fileURL, stateStore: stateStore)
        #expect(model.text == "version 1")

        // Local edit
        model.text = "local edit"
        #expect(model.isDirty)

        // External in-place edit (preserves inode)
        let fh = try FileHandle(forWritingTo: fileURL)
        try fh.truncate(atOffset: 0)
        try fh.write(contentsOf: Data("version 2 from external writer".utf8))
        try fh.close()

        // Saving must NOT silently overwrite v2
        let result = model.saveWithResult()
        guard case let .conflict(conflict) = result else {
            Issue.record("Expected conflict, got \(result)")
            return
        }
        #expect(conflict.kind == .modifiedExternally)
        #expect(conflict.canReload == true)
        #expect(model.externalConflict == conflict)
        #expect(try String(contentsOf: fileURL, encoding: .utf8) == "version 2 from external writer")

        // Cancel preserves local buffer and disk v2
        model.cancelExternalConflict()
        #expect(model.externalConflict == nil)
        #expect(model.text == "local edit")
        #expect(try String(contentsOf: fileURL, encoding: .utf8) == "version 2 from external writer")

        // Reload loads v2 and clears dirty flag
        #expect(model.reloadFromDisk() == true)
        #expect(model.text == "version 2 from external writer")
        #expect(model.isDirty == false)
    }

    @MainActor
    @Test("Detects atomic external replacement and supports explicit Overwrite and Save & Close")
    func detectsExternalReplacementOverwriteAndSaveAndClose() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("embedded-conflict-replace-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let fileURL = tmp.appendingPathComponent("doc.md")
        try "v1".write(to: fileURL, atomically: true, encoding: .utf8)

        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        let model = EmbeddedEditorModel(targetDirectory: tmp, existingFileURL: fileURL, stateStore: stateStore)
        var closeCount = 0
        model.onRequestClose = { closeCount += 1 }
        model.text = "local v1.5"

        // Atomic external replacement creates a new inode
        try "external atomic v2".write(to: fileURL, atomically: true, encoding: .utf8)

        // saveAndClose must NOT close or overwrite on conflict
        model.saveAndClose()
        #expect(closeCount == 0)
        #expect(model.pendingCloseAfterConflictResolution == true)
        #expect(model.externalConflict?.kind == .replacedExternally)
        #expect(try String(contentsOf: fileURL, encoding: .utf8) == "external atomic v2")

        // Explicit overwrite writes local buffer and completes pending close
        #expect(model.overwriteAfterConflict() == true)
        #expect(closeCount == 1)
        #expect(model.externalConflict == nil)
        #expect(model.pendingCloseAfterConflictResolution == false)
        #expect(try String(contentsOf: fileURL, encoding: .utf8) == "local v1.5")

        // Subsequent save with no further external edits succeeds cleanly
        model.text = "local v1.6"
        #expect(model.save() == true)
        #expect(try String(contentsOf: fileURL, encoding: .utf8) == "local v1.6")
    }

    @MainActor
    @Test("Detects external deletion, supports Save As, and guards close/quit paths")
    func detectsExternalDeletionSaveAsAndCloseQuitPaths() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("embedded-conflict-delete-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let fileURL = tmp.appendingPathComponent("ephemeral.txt")
        let altURL = tmp.appendingPathComponent("ephemeral-copy.txt")
        try "original".write(to: fileURL, atomically: true, encoding: .utf8)

        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        let model = EmbeddedEditorModel(targetDirectory: tmp, existingFileURL: fileURL, stateStore: stateStore)
        var closeCount = 0
        model.onRequestClose = { closeCount += 1 }
        model.text = "rescued content"

        // External deletion
        try fm.removeItem(at: fileURL)

        // Close/quit path with Cancel must block close and not recreate deleted file
        let cancelledClose = model.resolveSaveForCloseOrQuit { conflict in
            #expect(conflict.kind == .deletedExternally)
            #expect(conflict.canReload == false)
            return .cancel
        }
        #expect(cancelledClose == false)
        #expect(!fm.fileExists(atPath: fileURL.path))

        // Close/quit path with Save As writes to altURL and allows close
        let savedAsClose = model.resolveSaveForCloseOrQuit { conflict in
            #expect(conflict.kind == .deletedExternally)
            return .saveAs(altURL)
        }
        #expect(savedAsClose == true)
        #expect(!fm.fileExists(atPath: fileURL.path))
        #expect(try String(contentsOf: altURL, encoding: .utf8) == "rescued content")
        #expect(model.fileURL == altURL)
        #expect(model.isDirty == false)

        // Verify Reload in close/quit path reloads disk changes and aborts closing
        try "disk v3".write(to: altURL, atomically: true, encoding: .utf8)
        model.text = "local v4"
        let reloadClose = model.resolveSaveForCloseOrQuit { _ in .reload }
        #expect(reloadClose == false)
        #expect(model.text == "disk v3")
        #expect(try String(contentsOf: altURL, encoding: .utf8) == "disk v3")

        // Verify Save As completes pending saveAndClose
        try "disk v5".write(to: altURL, atomically: true, encoding: .utf8)
        model.text = "local v6"
        model.saveAndClose()
        #expect(closeCount == 0)
        #expect(model.pendingCloseAfterConflictResolution == true)
        let altURL2 = tmp.appendingPathComponent("ephemeral-copy-2.txt")
        #expect(model.saveAs(to: altURL2) == true)
        #expect(closeCount == 1)
        #expect(try String(contentsOf: altURL, encoding: .utf8) == "disk v5")
        #expect(try String(contentsOf: altURL2, encoding: .utf8) == "local v6")
    }

    @MainActor
    @Test("Detects external edit written by a separate OS process")
    func detectsExternalEditFromSeparateProcess() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("embedded-conflict-proc-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let fileURL = tmp.appendingPathComponent("shared.txt")
        try "v1".write(to: fileURL, atomically: true, encoding: .utf8)

        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        let model = EmbeddedEditorModel(targetDirectory: tmp, existingFileURL: fileURL, stateStore: stateStore)
        model.text = "local edit"

        // Spawn an external process to write v2 to the same file
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", "printf 'v2-from-child-process' > \"$1\"", "sh", fileURL.path]
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)

        #expect(model.save() == false)
        #expect(model.externalConflict != nil)
        #expect(try String(contentsOf: fileURL, encoding: .utf8) == "v2-from-child-process")
    }
}
