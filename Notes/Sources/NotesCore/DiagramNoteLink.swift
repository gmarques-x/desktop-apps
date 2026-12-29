import Foundation

/// Live, in-memory preview metadata for a `.linkedNote` diagram node.
/// Loaded dynamically from disk and never persisted inside `.diagram.json`.
public struct DiagramLinkedNotePreview: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case resolved
        case missing
        case invalidLink
    }

    public let relativePath: String
    public let status: Status
    public let title: String
    public let bookName: String?
    public let chapterName: String?
    public let excerptLines: [String]
    public let checklistCompleted: Int
    public let checklistTotal: Int
    public let blockCount: Int
    public let resolvedURL: URL?

    public init(
        relativePath: String,
        status: Status,
        title: String,
        bookName: String? = nil,
        chapterName: String? = nil,
        excerptLines: [String] = [],
        checklistCompleted: Int = 0,
        checklistTotal: Int = 0,
        blockCount: Int = 0,
        resolvedURL: URL? = nil
    ) {
        self.relativePath = relativePath
        self.status = status
        self.title = title
        self.bookName = bookName
        self.chapterName = chapterName
        self.excerptLines = excerptLines
        self.checklistCompleted = checklistCompleted
        self.checklistTotal = checklistTotal
        self.blockCount = blockCount
        self.resolvedURL = resolvedURL
    }

    public var locationSummary: String? {
        switch (bookName, chapterName) {
        case let (book?, chapter?): return "\(book) / \(chapter)"
        case let (book?, nil): return book
        default: return nil
        }
    }
}

/// Captures a maximized diagram's viewport and selection before navigating to a linked page,
/// enabling exact restoration on return.
public struct DiagramReturnFrame: Equatable, Sendable {
    public let diagramURL: URL
    public let diagramTitle: String
    public let canvasState: DiagramCanvasState
    public let selectedNodeIDs: Set<String>
    public let openedRelativePath: String

    public init(
        diagramURL: URL,
        diagramTitle: String,
        canvasState: DiagramCanvasState,
        selectedNodeIDs: Set<String>,
        openedRelativePath: String
    ) {
        self.diagramURL = diagramURL
        self.diagramTitle = diagramTitle
        self.canvasState = canvasState
        self.selectedNodeIDs = selectedNodeIDs
        self.openedRelativePath = openedRelativePath
    }
}

/// Value-type navigation stack for opening linked pages from a visual diagram canvas
/// and cleanly returning back to the diagram state.
public struct DiagramReturnStack: Equatable, Sendable {
    public private(set) var frames: [DiagramReturnFrame]

    public init(frames: [DiagramReturnFrame] = []) {
        self.frames = frames
    }

    public var current: DiagramReturnFrame? {
        frames.last
    }

    public var isEmpty: Bool {
        frames.isEmpty
    }

    public mutating func push(_ frame: DiagramReturnFrame) {
        frames.append(frame)
    }

    @discardableResult
    public mutating func pop() -> DiagramReturnFrame? {
        frames.popLast()
    }

    public mutating func clear() {
        frames.removeAll()
    }
}

/// Safe library-relative link resolution and live preview loading for visual canvas note cards.
public enum DiagramNoteLink {
    /// Converts a target `.md` page URL inside `libraryRoot` into a canonical safe library-relative path
    /// of the form `<Book>/<Chapter>/<Page>.md`. Returns `nil` if the URL escapes `libraryRoot`,
    /// passes through symlinks, sits inside `assets/`, or is not a `.md` page.
    public static func makeRelativePath(
        for targetURL: URL,
        libraryRoot: URL,
        fileManager: FileManager = .default
    ) -> String? {
        let stdRoot = libraryRoot.standardizedFileURL
        let stdTarget = targetURL.standardizedFileURL
        let rootPrefix = stdRoot.path.hasSuffix("/") ? stdRoot.path : stdRoot.path + "/"
        guard stdTarget.path.hasPrefix(rootPrefix) else { return nil }

        let relative = String(stdTarget.path.dropFirst(rootPrefix.count))
        guard isSafeRelativePath(relative) else { return nil }

        // Confirm symlink containment and reject symlinks along the child segments.
        guard resolveURL(relativePath: relative, in: stdRoot, requireExists: false, fileManager: fileManager) != nil else {
            return nil
        }
        return relative
    }

    /// Validates lexical safety of a library-relative note path (`<Book>/<Chapter>/<Page>.md`).
    /// Strictly rejects absolute paths, `~`, `..`, `.`, hidden components, `assets/`, backslashes,
    /// null bytes, URI schemes, and non-Markdown extensions.
    public static func isSafeRelativePath(_ relativePath: String) -> Bool {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed == relativePath,
              !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.hasPrefix("~"),
              !trimmed.contains("\\"),
              !trimmed.contains("\0"),
              !trimmed.contains("://") else {
            return false
        }

        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3 else { return false }

        for (idx, segment) in parts.enumerated() {
            guard !segment.isEmpty,
                  segment != ".",
                  segment != "..",
                  !segment.hasPrefix("."),
                  !segment.contains(":") else {
                return false
            }
            if idx < 2 && segment.lowercased() == NotesLibraryStore.assetsFolderName {
                return false
            }
        }

        let fileName = parts[2]
        guard fileName.lowercased().hasSuffix(".md"),
              fileName.count > 3 else {
            return false
        }
        return true
    }

    /// Resolves a stored relative path strictly inside `libraryRoot`, blocking symlink escapes
    /// and verifying regular-file existence when `requireExists` is true.
    public static func resolveURL(
        relativePath: String,
        in libraryRoot: URL,
        requireExists: Bool = true,
        fileManager: FileManager = .default
    ) -> URL? {
        guard isSafeRelativePath(relativePath) else { return nil }

        let stdRoot = libraryRoot.standardizedFileURL
        let parts = relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)

        // Check each segment below `libraryRoot` so no child book/chapter/file is a symlink.
        var cursor = stdRoot
        for (idx, segment) in parts.enumerated() {
            let isDirectory = idx < parts.count - 1
            cursor = cursor.appendingPathComponent(segment, isDirectory: isDirectory).standardizedFileURL
            if (try? cursor.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                return nil
            }
        }

        let candidate = cursor
        let stdRootPrefix = stdRoot.path.hasSuffix("/") ? stdRoot.path : stdRoot.path + "/"
        guard candidate.path.hasPrefix(stdRootPrefix) else { return nil }

        let resolvedRoot = stdRoot.resolvingSymlinksInPath().standardizedFileURL
        let resolvedCandidate = candidate.resolvingSymlinksInPath().standardizedFileURL
        let resolvedRootPrefix = resolvedRoot.path.hasSuffix("/") ? resolvedRoot.path : resolvedRoot.path + "/"
        guard resolvedCandidate.path.hasPrefix(resolvedRootPrefix) else { return nil }

        if requireExists {
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: candidate.path, isDirectory: &isDir),
                  !isDir.boolValue else {
                return nil
            }
        }
        return candidate
    }

    /// Derives a safe display title directly from a relative path without touching disk.
    public static func displayTitle(for relativePath: String) -> String {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Linked Note" }
        let last = trimmed.split(separator: "/").last.map(String.init) ?? trimmed
        if last.lowercased().hasSuffix(".md"), last.count > 3 {
            return String(last.dropLast(3))
        }
        return last
    }

    /// Extracts `(book, chapter)` breadcrumbs when the path matches `<Book>/<Chapter>/<Page>.md`.
    public static func locationComponents(for relativePath: String) -> (book: String, chapter: String)? {
        guard isSafeRelativePath(relativePath) else { return nil }
        let parts = relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3 else { return nil }
        return (parts[0], parts[1])
    }

    /// Reads the target note live from disk and builds a lightweight, in-memory preview
    /// for rendering inside a visual canvas card.
    public static func loadPreview(
        relativePath: String,
        in libraryRoot: URL,
        maxExcerptLines: Int = 3,
        fileManager: FileManager = .default
    ) -> DiagramLinkedNotePreview {
        let fallbackTitle = displayTitle(for: relativePath)
        guard isSafeRelativePath(relativePath) else {
            return DiagramLinkedNotePreview(
                relativePath: relativePath,
                status: .invalidLink,
                title: fallbackTitle
            )
        }

        let loc = locationComponents(for: relativePath)
        guard let url = resolveURL(relativePath: relativePath, in: libraryRoot, requireExists: true, fileManager: fileManager),
              let raw = try? String(contentsOf: url, encoding: .utf8) else {
            return DiagramLinkedNotePreview(
                relativePath: relativePath,
                status: .missing,
                title: fallbackTitle,
                bookName: loc?.book,
                chapterName: loc?.chapter
            )
        }

        let title = NotesLibraryStore.displayTitle(for: url)
        let doc = MarkdownBlockCodec.parse(raw, pageTitle: title)
        var excerpts: [String] = []
        var completedTasks = 0
        var totalTasks = 0

        for block in doc.blocks {
            if case let .checklistItem(_, checked, _) = block.kind {
                totalTasks += 1
                if checked { completedTasks += 1 }
            }

            guard excerpts.count < maxExcerptLines else { continue }
            if let summary = previewLine(for: block.kind) {
                excerpts.append(summary)
            }
        }

        return DiagramLinkedNotePreview(
            relativePath: relativePath,
            status: .resolved,
            title: title,
            bookName: loc?.book,
            chapterName: loc?.chapter,
            excerptLines: excerpts,
            checklistCompleted: completedTasks,
            checklistTotal: totalTasks,
            blockCount: doc.blocks.count,
            resolvedURL: url
        )
    }

    private static func previewLine(for kind: MarkdownBlockKind) -> String? {
        switch kind {
        case let .paragraph(spans),
             let .heading(_, spans),
             let .quote(spans):
            let text = cleanExcerpt(spans.map(\.text).joined())
            return text.isEmpty ? nil : text
        case let .bulletItem(_, spans),
             let .numberedItem(_, spans):
            let text = cleanExcerpt(spans.map(\.text).joined())
            return text.isEmpty ? nil : "• \(text)"
        case let .checklistItem(_, checked, spans):
            let text = cleanExcerpt(spans.map(\.text).joined())
            guard !text.isEmpty else { return nil }
            return "\(checked ? "✓" : "○") \(text)"
        case let .callout(calloutKind, title, body):
            let text = cleanExcerpt(body.map(\.text).joined())
            if !text.isEmpty { return text }
            let header = cleanExcerpt(title ?? calloutKind.displayName)
            return header.isEmpty ? nil : header
        case let .toggle(summary, body):
            let header = cleanExcerpt(summary.map(\.text).joined())
            if !header.isEmpty { return "▸ \(header)" }
            let text = cleanExcerpt(body.map(\.text).joined())
            return text.isEmpty ? nil : text
        case let .codeBlock(language, _):
            let lang = language.trimmingCharacters(in: .whitespacesAndNewlines)
            return lang.isEmpty ? "Code block" : "Code (\(lang))"
        case let .diagram(title, _):
            return title.isEmpty ? "Embedded diagram" : "Diagram: \(title)"
        case let .image(alt, _):
            return alt.isEmpty ? "Embedded image" : "Image: \(alt)"
        default:
            return nil
        }
    }

    private static func cleanExcerpt(_ raw: String) -> String {
        let singleLine = raw
            .replacingOccurrences(of: "\n", with: " ")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        if singleLine.count <= 96 { return singleLine }
        return String(singleLine.prefix(95)) + "…"
    }
}
