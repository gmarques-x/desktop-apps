import Foundation

public enum MarkdownTableAlignment: Equatable, Sendable {
    case leading
    case center
    case trailing
}

public enum MarkdownListMarker: Equatable, Sendable {
    case bullet
    case ordered(Int)
    case task(checked: Bool)

    var isOrdered: Bool {
        if case .ordered = self { return true }
        return false
    }
}

public struct MarkdownListItem: Equatable, Sendable {
    public let marker: MarkdownListMarker
    public let text: String
    public let children: [MarkdownBlock]

    public init(marker: MarkdownListMarker, text: String, children: [MarkdownBlock] = []) {
        self.marker = marker
        self.text = text
        self.children = children
    }
}

public indirect enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(text: String)
    case codeBlock(language: String?, code: String)
    case blockquote(blocks: [MarkdownBlock])
    case list(items: [MarkdownListItem])
    case table(headers: [String], alignments: [MarkdownTableAlignment], rows: [[String]])
    case thematicBreak
    case image(alt: String, source: String)
}

public enum MarkdownDocumentParser {
    public static func parse(_ markdown: String) -> [MarkdownBlock] {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        return parseLines(lines, allowFrontmatter: true)
    }

    public static func wordCount(in markdown: String) -> Int {
        guard !markdown.isEmpty else { return 0 }
        let alnum = CharacterSet.alphanumerics
        var count = 0
        for rawToken in markdown.split(whereSeparator: { $0.isWhitespace || $0.isNewline }) {
            let token = String(rawToken)
            if token.hasPrefix("```") || token.hasPrefix("~~~") {
                continue
            }
            if token.unicodeScalars.contains(where: { alnum.contains($0) }) {
                count += 1
            }
        }
        return count
    }

    public static func language(forFenceTag tag: String?) -> EditorLanguage {
        guard let raw = tag?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return .plainText
        }
        let token = raw.split(whereSeparator: \.isWhitespace).first.map { String($0).lowercased() } ?? ""
        switch token {
        case "swift": return .swift
        case "python", "py", "py3": return .python
        case "javascript", "js", "jsx", "mjs", "cjs", "node": return .javascript
        case "typescript", "ts", "tsx", "mts", "cts": return .typescript
        case "shell", "sh", "bash", "zsh", "fish", "console", "shellsession": return .shell
        case "c", "h", "objc", "objective-c": return .c
        case "cpp", "c++", "cc", "cxx", "hpp", "hxx": return .cpp
        case "rust", "rs": return .rust
        case "go", "golang": return .go
        case "java": return .java
        case "kotlin", "kt", "kts": return .kotlin
        case "csharp", "cs", "c#": return .csharp
        case "ruby", "rb": return .ruby
        case "php": return .php
        case "lua": return .lua
        case "sql", "pgsql", "postgres", "sqlite", "mysql": return .sql
        case "html", "htm", "xml", "svg", "plist": return .html
        case "css", "scss", "sass", "less": return .css
        case "json", "jsonc", "jsonl": return .json
        case "yaml", "yml": return .yaml
        case "toml", "ini", "conf", "cfg": return .toml
        case "markdown", "md", "mdx": return .markdown
        case "dockerfile", "docker": return .dockerfile
        case "makefile", "make", "mk": return .makefile
        case "hcl", "terraform", "tf": return .hcl
        case "graphql", "gql": return .graphql
        case "protobuf", "proto": return .protobuf
        default: return .plainText
        }
    }

    // MARK: - Block Parsing

    private static func parseLines(_ lines: [String], allowFrontmatter: Bool) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var i = 0

        if allowFrontmatter, let fm = consumeFrontmatter(lines: lines) {
            blocks.append(.codeBlock(language: "yaml", code: fm.code))
            i = fm.nextIndex
        }

        while i < lines.count {
            let line = lines[i]
            if isBlank(line) {
                i += 1
                continue
            }

            if let fence = parseFenceOpen(line) {
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    if isFenceClose(lines[i], char: fence.char, minLength: fence.length) {
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                blocks.append(.codeBlock(language: fence.language, code: codeLines.joined(separator: "\n")))
                continue
            }

            if let heading = parseATXHeading(line) {
                blocks.append(.heading(level: heading.level, text: heading.text))
                i += 1
                continue
            }

            if isThematicBreak(line) {
                blocks.append(.thematicBreak)
                i += 1
                continue
            }

            if isBlockquoteLine(line) {
                var innerLines: [String] = []
                while i < lines.count && isBlockquoteLine(lines[i]) {
                    innerLines.append(stripBlockquotePrefix(lines[i]))
                    i += 1
                }
                blocks.append(.blockquote(blocks: parseLines(innerLines, allowFrontmatter: false)))
                continue
            }

            if let tableResult = consumeTable(lines: lines, start: i) {
                blocks.append(tableResult.block)
                i = tableResult.nextIndex
                continue
            }

            if parseListItemHeader(line) != nil {
                let listResult = consumeList(lines: lines, start: i)
                blocks.append(.list(items: listResult.items))
                i = listResult.nextIndex
                continue
            }

            if isIndentedCodeLine(line) {
                var rawCodeLines: [String] = []
                while i < lines.count {
                    if isIndentedCodeLine(lines[i]) {
                        rawCodeLines.append(stripIndentedCodePrefix(lines[i]))
                        i += 1
                    } else if isBlank(lines[i]) {
                        var lookahead = i
                        while lookahead < lines.count && isBlank(lines[lookahead]) {
                            lookahead += 1
                        }
                        if lookahead < lines.count && isIndentedCodeLine(lines[lookahead]) {
                            while i < lookahead {
                                rawCodeLines.append("")
                                i += 1
                            }
                        } else {
                            break
                        }
                    } else {
                        break
                    }
                }
                while rawCodeLines.last == "" {
                    rawCodeLines.removeLast()
                }
                blocks.append(.codeBlock(language: nil, code: rawCodeLines.joined(separator: "\n")))
                continue
            }

            if let image = parseStandaloneImage(line) {
                blocks.append(.image(alt: image.alt, source: image.source))
                i += 1
                continue
            }

            // Paragraph (or Setext heading if underlined by === / ---)
            var paraLines: [String] = [line.trimmingCharacters(in: .whitespaces)]
            i += 1
            var setextLevel: Int?

            while i < lines.count {
                let nextLine = lines[i]
                if isBlank(nextLine) {
                    break
                }
                if let level = parseSetextUnderline(nextLine) {
                    setextLevel = level
                    i += 1
                    break
                }
                if parseFenceOpen(nextLine) != nil
                    || parseATXHeading(nextLine) != nil
                    || isThematicBreak(nextLine)
                    || isBlockquoteLine(nextLine)
                    || parseListItemHeader(nextLine) != nil
                    || parseStandaloneImage(nextLine) != nil
                    || (i + 1 < lines.count && nextLine.contains("|") && parseTableSeparator(lines[i + 1]) != nil) {
                    break
                }
                paraLines.append(nextLine.trimmingCharacters(in: .whitespaces))
                i += 1
            }

            let joined = paraLines.joined(separator: "\n")
            if let level = setextLevel {
                blocks.append(.heading(level: level, text: joined))
            } else {
                blocks.append(.paragraph(text: joined))
            }
        }

        return blocks
    }

    // MARK: - Frontmatter

    private static func consumeFrontmatter(lines: [String]) -> (code: String, nextIndex: Int)? {
        guard lines.count >= 3,
              lines[0].trimmingCharacters(in: .whitespaces) == "---",
              !isBlank(lines[1]) else {
            return nil
        }
        var endIdx: Int?
        var hasKeyValue = false
        for j in 1..<lines.count {
            let line = lines[j]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                endIdx = j
                break
            }
            if isBlank(line) {
                return nil
            }
            if line.hasPrefix(" ") || line.hasPrefix("\t") {
                continue
            }
            if trimmed.hasPrefix("#") {
                continue
            }
            if isTopLevelYAMLKeyLine(trimmed) {
                hasKeyValue = true
                continue
            }
            return nil
        }
        guard let endIdx, endIdx > 1, hasKeyValue else { return nil }
        let body = lines[1..<endIdx].joined(separator: "\n")
        return (body, endIdx + 1)
    }

    private static func isTopLevelYAMLKeyLine(_ trimmed: String) -> Bool {
        guard let colonIdx = trimmed.firstIndex(of: ":"), colonIdx > trimmed.startIndex else {
            return false
        }
        let afterColon = trimmed.index(after: colonIdx)
        if afterColon < trimmed.endIndex && trimmed[afterColon] != " " && trimmed[afterColon] != "\t" {
            return false
        }
        let key = trimmed[..<colonIdx]
        return key.allSatisfy { ch in
            ch.isLetter || ch.isNumber || ch == "_" || ch == "-" || ch == "."
        }
    }

    // MARK: - Helpers

    private static func isBlank(_ line: String) -> Bool {
        line.allSatisfy { $0 == " " || $0 == "\t" }
    }

    private static func leadingSpaceCount(_ line: String) -> Int {
        var cols = 0
        for ch in line {
            if ch == " " {
                cols += 1
            } else if ch == "\t" {
                cols += 4
            } else {
                break
            }
        }
        return cols
    }

    private static func stripLeadingUpTo3Spaces(_ line: String) -> Substring? {
        var idx = line.startIndex
        var spaces = 0
        while idx < line.endIndex && line[idx] == " " {
            spaces += 1
            if spaces > 3 { return nil }
            idx = line.index(after: idx)
        }
        return line[idx...]
    }

    private static func parseFenceOpen(_ line: String) -> (char: Character, length: Int, language: String?)? {
        guard let rest = stripLeadingUpTo3Spaces(line), let first = rest.first, first == "`" || first == "~" else {
            return nil
        }
        var idx = rest.startIndex
        var count = 0
        while idx < rest.endIndex && rest[idx] == first {
            count += 1
            idx = rest.index(after: idx)
        }
        guard count >= 3 else { return nil }
        let info = rest[idx...].trimmingCharacters(in: .whitespaces)
        if first == "`" && info.contains("`") {
            return nil
        }
        let lang = info.split(whereSeparator: \.isWhitespace).first.map(String.init)
        return (first, count, lang?.isEmpty == true ? nil : lang)
    }

    private static func isFenceClose(_ line: String, char: Character, minLength: Int) -> Bool {
        guard let rest = stripLeadingUpTo3Spaces(line), !rest.isEmpty else { return false }
        var idx = rest.startIndex
        var count = 0
        while idx < rest.endIndex && rest[idx] == char {
            count += 1
            idx = rest.index(after: idx)
        }
        guard count >= minLength else { return false }
        return rest[idx...].allSatisfy { $0 == " " || $0 == "\t" }
    }

    private static func parseATXHeading(_ line: String) -> (level: Int, text: String)? {
        guard let rest = stripLeadingUpTo3Spaces(line), rest.first == "#" else { return nil }
        var idx = rest.startIndex
        var level = 0
        while idx < rest.endIndex && rest[idx] == "#" {
            level += 1
            idx = rest.index(after: idx)
        }
        guard level >= 1 && level <= 6 else { return nil }
        if idx < rest.endIndex && rest[idx] != " " && rest[idx] != "\t" {
            return nil
        }
        var content = rest[idx...].trimmingCharacters(in: .whitespaces)
        // Strip optional closing # sequence preceded by whitespace (or all #s)
        if content.hasSuffix("#") {
            var trimEnd = content.endIndex
            while trimEnd > content.startIndex && content[content.index(before: trimEnd)] == "#" {
                trimEnd = content.index(before: trimEnd)
            }
            if trimEnd == content.startIndex {
                content = ""
            } else {
                let prev = content[content.index(before: trimEnd)]
                if prev == " " || prev == "\t" {
                    content = String(content[..<trimEnd]).trimmingCharacters(in: .whitespaces)
                }
            }
        }
        return (level, content)
    }

    private static func parseSetextUnderline(_ line: String) -> Int? {
        guard let rest = stripLeadingUpTo3Spaces(line) else { return nil }
        let trimmed = rest.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let first = trimmed.first, first == "=" || first == "-" else {
            return nil
        }
        guard trimmed.allSatisfy({ $0 == first }) else { return nil }
        return first == "=" ? 1 : 2
    }

    private static func isThematicBreak(_ line: String) -> Bool {
        guard let rest = stripLeadingUpTo3Spaces(line) else { return false }
        let nonSpace = rest.filter { $0 != " " && $0 != "\t" }
        guard nonSpace.count >= 3, let first = nonSpace.first, first == "-" || first == "*" || first == "_" else {
            return false
        }
        return nonSpace.allSatisfy { $0 == first }
    }

    private static func isBlockquoteLine(_ line: String) -> Bool {
        guard let rest = stripLeadingUpTo3Spaces(line) else { return false }
        return rest.first == ">"
    }

    private static func stripBlockquotePrefix(_ line: String) -> String {
        guard let rest = stripLeadingUpTo3Spaces(line), rest.first == ">" else { return line }
        var after = rest.index(after: rest.startIndex)
        if after < rest.endIndex && rest[after] == " " {
            after = rest.index(after: after)
        }
        return String(rest[after...])
    }

    private static func isIndentedCodeLine(_ line: String) -> Bool {
        guard !isBlank(line) else { return false }
        return line.hasPrefix("    ") || line.hasPrefix("\t")
    }

    private static func stripIndentedCodePrefix(_ line: String) -> String {
        if line.hasPrefix("\t") {
            return String(line.dropFirst())
        }
        if line.hasPrefix("    ") {
            return String(line.dropFirst(4))
        }
        return line
    }

    private static func parseStandaloneImage(_ line: String) -> (alt: String, source: String)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("![") else { return nil }

        // Find first unescaped closing bracket ']'
        let altStart = trimmed.index(trimmed.startIndex, offsetBy: 2)
        var scan = altStart
        var closeBracket: String.Index?
        var escaping = false
        while scan < trimmed.endIndex {
            let ch = trimmed[scan]
            if escaping {
                escaping = false
            } else if ch == "\\" {
                escaping = true
            } else if ch == "]" {
                closeBracket = scan
                break
            }
            scan = trimmed.index(after: scan)
        }
        guard let closeBracket else { return nil }

        let openParen = trimmed.index(after: closeBracket)
        guard openParen < trimmed.endIndex, trimmed[openParen] == "(" else {
            return nil
        }

        // Walk to matching ')' respecting quotes, escapes, and balanced nested parentheses
        let innerStart = trimmed.index(after: openParen)
        var idx = innerStart
        var parenDepth = 1
        var activeQuote: Character?
        var inAngle = false
        escaping = false
        var closeParen: String.Index?

        while idx < trimmed.endIndex {
            let ch = trimmed[idx]
            if escaping {
                escaping = false
            } else if ch == "\\" {
                escaping = true
            } else if let q = activeQuote {
                if ch == q { activeQuote = nil }
            } else if inAngle {
                if ch == ">" { inAngle = false }
            } else if ch == "\"" || ch == "'" {
                activeQuote = ch
            } else if ch == "<" && idx == innerStart {
                inAngle = true
            } else if ch == "(" {
                parenDepth += 1
            } else if ch == ")" {
                parenDepth -= 1
                if parenDepth == 0 {
                    closeParen = idx
                    break
                }
            }
            idx = trimmed.index(after: idx)
        }

        // Must end right at the matching ')' with no trailing content on the line
        guard let closeParen, trimmed.index(after: closeParen) == trimmed.endIndex else {
            return nil
        }

        let alt = String(trimmed[altStart..<closeBracket])
        let inside = String(trimmed[innerStart..<closeParen]).trimmingCharacters(in: .whitespaces)
        guard !inside.isEmpty else { return nil }

        let source: String
        if inside.hasPrefix("<"), let closeAngle = inside.firstIndex(of: ">") {
            source = String(inside[inside.index(after: inside.startIndex)..<closeAngle])
        } else if let quoteIdx = inside.firstIndex(where: { $0 == "\"" || $0 == "'" }) {
            source = String(inside[..<quoteIdx]).trimmingCharacters(in: .whitespaces)
        } else {
            source = inside
        }
        guard !source.isEmpty else { return nil }
        return (alt, source)
    }

    // MARK: - GFM Tables

    private static func consumeTable(lines: [String], start: Int) -> (block: MarkdownBlock, nextIndex: Int)? {
        guard start + 1 < lines.count, lines[start].contains("|") else { return nil }
        guard let alignments = parseTableSeparator(lines[start + 1]) else { return nil }
        let headers = splitTableCells(lines[start])
        guard !headers.isEmpty, headers.count == alignments.count else { return nil }

        var rows: [[String]] = []
        var i = start + 2
        while i < lines.count {
            let rowLine = lines[i]
            if isBlank(rowLine)
                || !rowLine.contains("|")
                || parseFenceOpen(rowLine) != nil
                || parseATXHeading(rowLine) != nil
                || isThematicBreak(rowLine)
                || isBlockquoteLine(rowLine)
                || parseListItemHeader(rowLine) != nil {
                break
            }
            var cells = splitTableCells(rowLine)
            if cells.count < headers.count {
                cells.append(contentsOf: repeatElement("", count: headers.count - cells.count))
            } else if cells.count > headers.count {
                cells = Array(cells.prefix(headers.count))
            }
            rows.append(cells)
            i += 1
        }

        return (.table(headers: headers, alignments: alignments, rows: rows), i)
    }

    private static func parseTableSeparator(_ line: String) -> [MarkdownTableAlignment]? {
        guard line.contains("|") || line.contains("-") else { return nil }
        let cells = splitTableCells(line)
        guard !cells.isEmpty else { return nil }
        var alignments: [MarkdownTableAlignment] = []
        alignments.reserveCapacity(cells.count)

        for cell in cells {
            guard !cell.isEmpty else { return nil }
            let leftColon = cell.hasPrefix(":")
            let rightColon = cell.hasSuffix(":")
            var inner = Substring(cell)
            if leftColon { inner = inner.dropFirst() }
            if rightColon && !inner.isEmpty { inner = inner.dropLast() }
            guard !inner.isEmpty, inner.allSatisfy({ $0 == "-" }) else { return nil }
            if leftColon && rightColon {
                alignments.append(.center)
            } else if rightColon {
                alignments.append(.trailing)
            } else {
                alignments.append(.leading)
            }
        }
        return alignments
    }

    private static func splitTableCells(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") {
            trimmed.removeFirst()
        }
        if trimmed.hasSuffix("|") && !trimmed.hasSuffix("\\|") {
            trimmed.removeLast()
        }

        var cells: [String] = []
        var current = ""
        var escaping = false
        for ch in trimmed {
            if escaping {
                if ch == "|" {
                    current.append("|")
                } else {
                    current.append("\\")
                    current.append(ch)
                }
                escaping = false
            } else if ch == "\\" {
                escaping = true
            } else if ch == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        if escaping {
            current.append("\\")
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    // MARK: - Lists

    private struct ListItemHeader {
        let indent: Int
        let marker: MarkdownListMarker
        let text: String
    }

    private static func parseListItemHeader(_ line: String) -> ListItemHeader? {
        let indent = leadingSpaceCount(line)
        let rest = line.drop(while: { $0 == " " || $0 == "\t" })
        guard let first = rest.first else { return nil }

        // Unordered or task item: -, *, +
        if first == "-" || first == "*" || first == "+" {
            let afterMarker = rest.dropFirst()
            guard let space = afterMarker.first, space == " " || space == "\t" else { return nil }
            let body = afterMarker.drop(while: { $0 == " " || $0 == "\t" })
            if body.hasPrefix("[ ] ") || body == "[ ]" {
                let taskText = body.count > 3 ? String(body.dropFirst(4)) : ""
                return ListItemHeader(indent: indent, marker: .task(checked: false), text: taskText)
            }
            if body.hasPrefix("[x] ") || body.hasPrefix("[X] ") || body == "[x]" || body == "[X]" {
                let taskText = body.count > 3 ? String(body.dropFirst(4)) : ""
                return ListItemHeader(indent: indent, marker: .task(checked: true), text: taskText)
            }
            return ListItemHeader(indent: indent, marker: .bullet, text: String(body))
        }

        // Ordered item: digits followed by "." or ")" then space/tab
        var idx = rest.startIndex
        var digits = ""
        while idx < rest.endIndex && rest[idx].isNumber && digits.count < 9 {
            digits.append(rest[idx])
            idx = rest.index(after: idx)
        }
        guard !digits.isEmpty, let num = Int(digits), idx < rest.endIndex else { return nil }
        let delim = rest[idx]
        guard delim == "." || delim == ")" else { return nil }
        let afterDelim = rest.index(after: idx)
        guard afterDelim < rest.endIndex && (rest[afterDelim] == " " || rest[afterDelim] == "\t") else {
            return nil
        }
        let body = rest[rest.index(after: afterDelim)...].drop(while: { $0 == " " || $0 == "\t" })
        return ListItemHeader(indent: indent, marker: .ordered(num), text: String(body))
    }

    private static func consumeList(lines: [String], start: Int) -> (items: [MarkdownListItem], nextIndex: Int) {
        guard let firstHeader = parseListItemHeader(lines[start]) else {
            return ([], start)
        }
        let baseIndent = firstHeader.indent
        let baseIsOrdered = firstHeader.marker.isOrdered
        var items: [MarkdownListItem] = []
        var i = start

        while i < lines.count {
            guard let header = parseListItemHeader(lines[i]),
                  header.indent == baseIndent,
                  header.marker.isOrdered == baseIsOrdered else {
                break
            }
            i += 1
            var childLines: [String] = []
            while i < lines.count {
                let nextLine = lines[i]
                if isBlank(nextLine) {
                    var lookahead = i
                    while lookahead < lines.count && isBlank(lines[lookahead]) {
                        lookahead += 1
                    }
                    guard lookahead < lines.count else {
                        i = lookahead
                        break
                    }
                    let nextNonBlank = lines[lookahead]
                    if leadingSpaceCount(nextNonBlank) > baseIndent {
                        while i < lookahead {
                            childLines.append("")
                            i += 1
                        }
                        continue
                    }
                    if let sibling = parseListItemHeader(nextNonBlank),
                       sibling.indent == baseIndent,
                       sibling.marker.isOrdered == baseIsOrdered {
                        i = lookahead
                    }
                    break
                }
                if leadingSpaceCount(nextLine) > baseIndent {
                    childLines.append(stripLeadingIndent(nextLine, columns: baseIndent + 2))
                    i += 1
                    continue
                }
                break
            }

            while childLines.last == "" {
                childLines.removeLast()
            }
            let children = childLines.isEmpty ? [] : parseLines(childLines, allowFrontmatter: false)
            items.append(MarkdownListItem(marker: header.marker, text: header.text, children: children))
        }

        return (items, i)
    }

    private static func stripLeadingIndent(_ line: String, columns: Int) -> String {
        var removed = 0
        var idx = line.startIndex
        while idx < line.endIndex && removed < columns {
            if line[idx] == " " {
                removed += 1
                idx = line.index(after: idx)
            } else if line[idx] == "\t" {
                removed += 4
                idx = line.index(after: idx)
            } else {
                break
            }
        }
        return String(line[idx...])
    }
}
