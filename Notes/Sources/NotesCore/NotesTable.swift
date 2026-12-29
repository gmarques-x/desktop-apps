import Foundation

/// Semantic status pill classification for short standalone table cell labels.
public enum NotesTableStatusBadgeKind: String, Equatable, Sendable {
    case done
    case inProgress
    case planned
    case blocked
    case warning
    case neutral
}

/// Structured representation of a GitHub Flavored Markdown (GFM) pipe table stored in `.rawMarkdown`.
public struct NotesTable: Equatable, Sendable {
    public enum Alignment: Equatable, Sendable {
        case none
        case left
        case center
        case right
    }

    public var headers: [String]
    public var rows: [[String]]
    public var alignments: [Alignment]

    public init(headers: [String], rows: [[String]], alignments: [Alignment] = []) {
        self.headers = headers
        self.rows = rows
        self.alignments = Self.normalizedAlignments(alignments, count: headers.count)
    }

    /// Parses a valid rectangular GFM pipe table. Returns `nil` for non-table or malformed/ragged markup.
    public static func parse(_ markdown: String) -> NotesTable? {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var lines = normalized.components(separatedBy: "\n")
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeFirst()
        }
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeLast()
        }

        guard lines.count >= 2 else { return nil }
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                return nil
            }
        }

        guard let headers = parseRow(lines[0]), !headers.isEmpty else {
            return nil
        }
        guard let alignments = parseSeparatorRow(lines[1]), alignments.count == headers.count else {
            return nil
        }

        var rows: [[String]] = []
        rows.reserveCapacity(lines.count - 2)
        for line in lines.dropFirst(2) {
            guard let cells = parseRow(line), cells.count == headers.count else {
                return nil
            }
            rows.append(cells)
        }

        return NotesTable(headers: headers, rows: rows, alignments: alignments)
    }

    /// Returns a starter 3-column table with 3 blank rows.
    public static func starter() -> NotesTable {
        NotesTable(
            headers: ["Column 1", "Column 2", "Column 3"],
            rows: [
                ["", "", ""],
                ["", "", ""],
                ["", "", ""]
            ],
            alignments: [.none, .none, .none]
        )
    }

    /// Serializes the table to a GFM pipe table preserving alignments and escaping pipes/backslashes.
    public func markdown() -> String {
        let colCount = headers.count
        guard colCount > 0 else { return "" }

        let aligned = Self.normalizedAlignments(alignments, count: colCount)
        var lines: [String] = []
        lines.reserveCapacity(rows.count + 2)

        lines.append(formatRow(headers, columnCount: colCount))
        lines.append("| " + aligned.map(Self.separatorToken).joined(separator: " | ") + " |")
        for row in rows {
            lines.append(formatRow(row, columnCount: colCount))
        }
        return lines.joined(separator: "\n")
    }

    public mutating func addColumn() {
        let nextIndex = headers.count + 1
        let oldCount = headers.count
        alignments = Self.normalizedAlignments(alignments, count: oldCount)
        headers.append("Column \(nextIndex)")
        alignments.append(.none)
        for i in rows.indices {
            if rows[i].count < oldCount {
                rows[i].append(contentsOf: Array(repeating: "", count: oldCount - rows[i].count))
            } else if rows[i].count > oldCount {
                rows[i] = Array(rows[i].prefix(oldCount))
            }
            rows[i].append("")
        }
    }

    public mutating func removeColumn(at index: Int) {
        guard headers.count > 1, headers.indices.contains(index) else { return }
        alignments = Self.normalizedAlignments(alignments, count: headers.count)
        headers.remove(at: index)
        alignments.remove(at: index)
        for i in rows.indices {
            if rows[i].indices.contains(index) {
                rows[i].remove(at: index)
            }
        }
    }

    public mutating func addRow() {
        rows.append(Array(repeating: "", count: headers.count))
    }

    public mutating func removeRow(at index: Int) {
        guard rows.indices.contains(index) else { return }
        rows.remove(at: index)
    }

    /// Stable sort by the given column index. Compares numeric values numerically, text case/diacritic-insensitively, and keeps blank cells last.
    public mutating func sort(by column: Int, ascending: Bool) {
        guard headers.indices.contains(column), rows.count > 1 else { return }

        let keyed: [(offset: Int, row: [String], key: SortKey)] = rows.enumerated().map { offset, row in
            let raw = column < row.count ? row[column] : ""
            return (offset, row, Self.makeSortKey(raw))
        }

        let sorted = keyed.sorted { lhs, rhs in
            switch (lhs.key, rhs.key) {
            case (.blank, .blank):
                return lhs.offset < rhs.offset
            case (.blank, _):
                return false
            case (_, .blank):
                return true
            default:
                let comparison = Self.compareNonBlank(lhs.key, rhs.key)
                if comparison == .orderedSame {
                    return lhs.offset < rhs.offset
                }
                return ascending ? (comparison == .orderedAscending) : (comparison == .orderedDescending)
            }
        }

        rows = sorted.map(\.row)
    }

    /// Returns row indices matching `query` (case- and diacritic-insensitive partial match). Pass `column: nil` to match across all columns.
    public func matchingRowIndices(query: String, column: Int?) -> [Int] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let column, !headers.indices.contains(column) {
            return []
        }
        guard !needle.isEmpty else {
            return Array(rows.indices)
        }

        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var matches: [Int] = []
        for (index, row) in rows.enumerated() {
            if let column {
                if column < row.count, row[column].range(of: needle, options: options) != nil {
                    matches.append(index)
                }
            } else {
                if row.contains(where: { $0.range(of: needle, options: options) != nil }) {
                    matches.append(index)
                }
            }
        }
        return matches
    }

    /// Classifies concise standalone status labels into a semantic pill kind, returning `nil` for regular prose.
    public static func statusBadgeKind(for cellText: String) -> NotesTableStatusBadgeKind? {
        let trimmed = cellText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 28 else { return nil }
        let key = trimmed.lowercased()
        switch key {
        case "done", "complete", "completed", "passed", "shipped", "verified", "approved":
            return .done
        case "in progress", "active", "working", "wip", "building", "growing strongly", "growing":
            return .inProgress
        case "planned", "upcoming", "scheduled", "optional", "emerging", "emerging high-value niche":
            return .planned
        case "blocked", "failed", "at risk", "declining", "declining fast", "retired":
            return .blocked
        case "warning", "hold", "paused", "commoditizing", "under margin pressure", "table stakes":
            return .warning
        case "not started", "todo", "to do", "tbd", "fork option a", "fork option b", "pending":
            return .neutral
        default:
            return nil
        }
    }

    /// Returns true when a cell contains formatted Markdown spans (`**bold**`, `` `code` ``, links) or `[[wiki-links]]`.
    public static func hasRichInlineContent(in cellText: String) -> Bool {
        let trimmed = cellText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let spans = MarkdownBlockCodec.parseInline(trimmed)
        if spans.contains(where: { !$0.styles.isEmpty || $0.linkURL != nil }) {
            return true
        }
        return !NotesWikiLinkParser.extractNormalizedTargets(from: trimmed).isEmpty
    }

    // MARK: - Internal Helpers

    static func isValidSeparatorLine(_ line: String) -> Bool {
        parseSeparatorRow(line) != nil
    }

    private enum SortKey {
        case number(Double)
        case text(String)
        case blank
    }

    private static func makeSortKey(_ raw: String) -> SortKey {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .blank }
        if let numeric = parseNumericValue(trimmed) {
            return .number(numeric)
        }
        return .text(trimmed)
    }

    private static func compareNonBlank(_ lhs: SortKey, _ rhs: SortKey) -> ComparisonResult {
        switch (lhs, rhs) {
        case let (.number(a), .number(b)):
            if a < b { return .orderedAscending }
            if a > b { return .orderedDescending }
            return .orderedSame
        case (.number, .text):
            return .orderedAscending
        case (.text, .number):
            return .orderedDescending
        case let (.text(a), .text(b)):
            return a.compare(b, options: [.caseInsensitive, .diacriticInsensitive, .numeric])
        default:
            return .orderedSame
        }
    }

    private static func parseNumericValue(_ text: String) -> Double? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }

        var sign: Character?
        if let first = s.first, first == "+" || first == "-" {
            sign = s.removeFirst()
            s = s.trimmingCharacters(in: .whitespaces)
        }
        if let first = s.first, "$€£¥".contains(first) {
            s.removeFirst()
            s = s.trimmingCharacters(in: .whitespaces)
        }
        if sign == nil, let first = s.first, first == "+" || first == "-" {
            sign = s.removeFirst()
            s = s.trimmingCharacters(in: .whitespaces)
        }
        if s.last == "%" {
            s.removeLast()
            s = s.trimmingCharacters(in: .whitespaces)
        }
        guard !s.isEmpty else { return nil }

        var hasDigit = false
        var hasDecimal = false
        var previousWasComma = false
        var cleaned = ""
        if let sign {
            cleaned.append(sign)
        }

        let chars = Array(s)
        for (idx, ch) in chars.enumerated() {
            if ch >= "0" && ch <= "9" {
                hasDigit = true
                previousWasComma = false
                cleaned.append(ch)
            } else if ch == "." {
                guard !hasDecimal, !previousWasComma else { return nil }
                hasDecimal = true
                cleaned.append(ch)
            } else if ch == "," {
                guard !hasDecimal, hasDigit, !previousWasComma, idx + 1 < chars.count else { return nil }
                previousWasComma = true
            } else {
                return nil
            }
        }

        guard hasDigit, !previousWasComma, let value = Double(cleaned), value.isFinite else {
            return nil
        }
        return value
    }

    private static func normalizedAlignments(_ alignments: [Alignment], count: Int) -> [Alignment] {
        guard count > 0 else { return [] }
        if alignments.count == count { return alignments }
        if alignments.count > count { return Array(alignments.prefix(count)) }
        return alignments + Array(repeating: .none, count: count - alignments.count)
    }

    private static func separatorToken(for alignment: Alignment) -> String {
        switch alignment {
        case .none: return "---"
        case .left: return ":---"
        case .center: return ":---:"
        case .right: return "---:"
        }
    }

    private func formatRow(_ cells: [String], columnCount: Int) -> String {
        var formatted: [String] = []
        formatted.reserveCapacity(columnCount)
        for i in 0..<columnCount {
            let value = i < cells.count ? cells[i] : ""
            formatted.append(Self.escapeCell(value))
        }
        return "| " + formatted.joined(separator: " | ") + " |"
    }

    private static func escapeCell(_ value: String) -> String {
        let singleLine = value
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        var out = ""
        out.reserveCapacity(singleLine.count)
        for ch in singleLine {
            if ch == "\\" {
                out.append("\\\\")
            } else if ch == "|" {
                out.append("\\|")
            } else {
                out.append(ch)
            }
        }
        return out
    }

    private static func unescapeCell(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        var out = ""
        out.reserveCapacity(trimmed.count)
        let chars = Array(trimmed)
        var i = 0
        while i < chars.count {
            if chars[i] == "\\", i + 1 < chars.count, (chars[i + 1] == "|" || chars[i + 1] == "\\") {
                out.append(chars[i + 1])
                i += 2
            } else {
                out.append(chars[i])
                i += 1
            }
        }
        return out
    }

    private static func unescapedPipeOffsets(in chars: [Character]) -> [Int] {
        var offsets: [Int] = []
        var i = 0
        while i < chars.count {
            if chars[i] == "\\" {
                i += (i + 1 < chars.count) ? 2 : 1
            } else if chars[i] == "|" {
                offsets.append(i)
                i += 1
            } else {
                i += 1
            }
        }
        return offsets
    }

    private static func parseRow(_ line: String) -> [String]? {
        let trimmed = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        guard !trimmed.isEmpty else { return nil }

        let chars = Array(trimmed)
        var pipeOffsets = unescapedPipeOffsets(in: chars)
        guard !pipeOffsets.isEmpty else { return nil }
        if chars.count == 1 && pipeOffsets == [0] {
            return nil
        }

        var start = 0
        var end = chars.count
        if pipeOffsets.first == 0 {
            start = 1
            pipeOffsets.removeFirst()
        }
        if pipeOffsets.last == chars.count - 1 {
            end = chars.count - 1
            pipeOffsets.removeLast()
        }

        var cells: [String] = []
        var cursor = start
        for pipeIdx in pipeOffsets {
            let segment = String(chars[cursor..<pipeIdx])
            cells.append(unescapeCell(segment))
            cursor = pipeIdx + 1
        }
        let tail = String(chars[cursor..<end])
        cells.append(unescapeCell(tail))
        return cells
    }

    private static func parseSeparatorRow(_ line: String) -> [Alignment]? {
        guard !line.contains("\\"), let cells = parseRow(line), !cells.isEmpty else {
            return nil
        }

        var alignments: [Alignment] = []
        alignments.reserveCapacity(cells.count)
        for cell in cells {
            guard !cell.isEmpty else { return nil }
            var slice = cell[...]
            let hasLeft = slice.first == ":"
            if hasLeft { slice = slice.dropFirst() }
            let hasRight = slice.last == ":"
            if hasRight { slice = slice.dropLast() }
            guard !slice.isEmpty, slice.allSatisfy({ $0 == "-" }) else {
                return nil
            }
            switch (hasLeft, hasRight) {
            case (true, true): alignments.append(.center)
            case (true, false): alignments.append(.left)
            case (false, true): alignments.append(.right)
            case (false, false): alignments.append(.none)
            }
        }
        return alignments
    }
}
