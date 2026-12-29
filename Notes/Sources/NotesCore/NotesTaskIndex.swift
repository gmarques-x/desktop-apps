import Foundation

public struct NotesTaskItem: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { "\(pageURL.standardizedFileURL.path)#\(lineIndex)" }
    public let pageURL: URL
    public let pageTitle: String
    public let bookName: String
    public let chapterName: String
    public let text: String
    public let checked: Bool
    public let lineIndex: Int

    public init(
        pageURL: URL,
        pageTitle: String,
        bookName: String,
        chapterName: String,
        text: String,
        checked: Bool,
        lineIndex: Int
    ) {
        self.pageURL = pageURL
        self.pageTitle = pageTitle
        self.bookName = bookName
        self.chapterName = chapterName
        self.text = text
        self.checked = checked
        self.lineIndex = lineIndex
    }
}

public struct NotesChapterTaskStats: Equatable, Sendable {
    public let completed: Int
    public let total: Int

    public init(completed: Int, total: Int) {
        self.completed = completed
        self.total = total
    }

    public var isComplete: Bool {
        total > 0 && completed >= total
    }

    public var fraction: Double {
        guard total > 0 else { return 0 }
        return Double(completed) / Double(total)
    }

    public var compactLabel: String {
        "\(completed)/\(total)"
    }
}

public struct NotesLibraryTaskSummary: Equatable, Sendable {
    public let items: [NotesTaskItem]
    public let chapterStatsByPath: [String: NotesChapterTaskStats]

    public init(
        items: [NotesTaskItem] = [],
        chapterStatsByPath: [String: NotesChapterTaskStats] = [:]
    ) {
        self.items = items
        self.chapterStatsByPath = chapterStatsByPath
    }

    public var openTasks: [NotesTaskItem] {
        items.filter { !$0.checked }
    }

    public func openTasks(matching query: String) -> [NotesTaskItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return openTasks }
        let opts: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return openTasks.filter { task in
            task.text.range(of: trimmed, options: opts) != nil
                || task.pageTitle.range(of: trimmed, options: opts) != nil
                || task.chapterName.range(of: trimmed, options: opts) != nil
                || task.bookName.range(of: trimmed, options: opts) != nil
        }
    }
}

public enum NotesTaskScanner {
    /// Scans all Markdown pages across `books` to build chapter checklist rollups and an open-tasks index,
    /// skipping fenced code blocks cleanly.
    public static func scan(books: [NotesBookEntry]) -> NotesLibraryTaskSummary {
        var allItems: [NotesTaskItem] = []
        var chapterStats: [String: NotesChapterTaskStats] = [:]

        for book in books {
            for chapter in book.chapters {
                var chapterCompleted = 0
                var chapterTotal = 0

                for item in chapter.items where !item.isStandaloneDiagram {
                    guard let raw = try? String(contentsOf: item.url, encoding: .utf8) else { continue }
                    let pageTasks = extractTasks(
                        from: raw,
                        pageURL: item.url,
                        pageTitle: item.title,
                        bookName: book.name,
                        chapterName: chapter.name
                    )
                    for task in pageTasks {
                        chapterTotal += 1
                        if task.checked { chapterCompleted += 1 }
                    }
                    allItems.append(contentsOf: pageTasks)
                }

                if chapterTotal > 0 {
                    let key = chapter.url.standardizedFileURL.path
                    chapterStats[key] = NotesChapterTaskStats(completed: chapterCompleted, total: chapterTotal)
                }
            }
        }

        return NotesLibraryTaskSummary(items: allItems, chapterStatsByPath: chapterStats)
    }

    public static func extractTasks(
        from markdown: String,
        pageURL: URL,
        pageTitle: String,
        bookName: String,
        chapterName: String
    ) -> [NotesTaskItem] {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var inFence = false
        var results: [NotesTaskItem] = []

        for (lineIdx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inFence.toggle()
                continue
            }
            if inFence { continue }

            guard let parsed = parseChecklistLine(trimmed) else { continue }
            let cleanText = MarkdownBlockCodec.parseInline(parsed.rawText)
                .map(\.text)
                .joined()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanText.isEmpty else { continue }

            results.append(
                NotesTaskItem(
                    pageURL: pageURL.standardizedFileURL,
                    pageTitle: pageTitle,
                    bookName: bookName,
                    chapterName: chapterName,
                    text: cleanText,
                    checked: parsed.checked,
                    lineIndex: lineIdx
                )
            )
        }
        return results
    }

    private static func parseChecklistLine(_ trimmed: String) -> (checked: Bool, rawText: String)? {
        guard trimmed.hasPrefix("- [") || trimmed.hasPrefix("* ["), trimmed.count >= 6 else {
            return nil
        }
        let checkIdx = trimmed.index(trimmed.startIndex, offsetBy: 3)
        let closeIdx = trimmed.index(trimmed.startIndex, offsetBy: 4)
        let spaceIdx = trimmed.index(trimmed.startIndex, offsetBy: 5)
        let mark = trimmed[checkIdx]
        guard (mark == " " || mark == "x" || mark == "X"),
              trimmed[closeIdx] == "]",
              trimmed[spaceIdx] == " " else {
            return nil
        }
        let textStart = trimmed.index(after: spaceIdx)
        return (mark != " ", String(trimmed[textStart...]))
    }
}
