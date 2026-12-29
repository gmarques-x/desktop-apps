import Foundation

public enum MarkdownBlockCodec {
    // MARK: - Public API

    public static func parse(_ markdown: String, pageTitle: String) -> MarkdownDocument {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        if normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return MarkdownDocument(title: pageTitle, hasMatchingLeadingH1: false, blocks: [])
        }

        let lines = normalized.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var index = 0

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                index += 1
                continue
            }

            // Fenced code block (closed -> .codeBlock, unclosed -> .rawMarkdown)
            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                var cursor = index + 1
                var foundClose = false
                while cursor < lines.count {
                    if lines[cursor].trimmingCharacters(in: .whitespaces) == "```" {
                        foundClose = true
                        break
                    }
                    codeLines.append(lines[cursor])
                    cursor += 1
                }
                if foundClose {
                    blocks.append(MarkdownBlock(kind: .codeBlock(language: lang, code: codeLines.joined(separator: "\n"))))
                    index = cursor + 1
                } else {
                    let raw = lines[index..<lines.count].joined(separator: "\n")
                    blocks.append(MarkdownBlock(kind: .rawMarkdown(raw)))
                    index = lines.count
                }
                continue
            }

            // Divider
            if isDivider(trimmed) {
                blocks.append(MarkdownBlock(kind: .divider))
                index += 1
                continue
            }

            // Embedded diagram image link strictly for .diagram.json
            if let diagram = parseDiagramLine(trimmed) {
                blocks.append(MarkdownBlock(kind: .diagram(title: diagram.title, relativePath: diagram.path)))
                index += 1
                continue
            }

            // Embedded local image strictly under assets/<single-segment>.<supportedImageExt>
            if let image = parseImageLine(trimmed) {
                blocks.append(MarkdownBlock(kind: .image(alt: image.alt, relativePath: image.path)))
                index += 1
                continue
            }

            // Headings H1–H4
            if let heading = parseHeading(line) {
                blocks.append(MarkdownBlock(kind: .heading(level: heading.level, parseInline(heading.content))))
                index += 1
                continue
            }

            // Collapsible toggle block (<details><summary>...</summary>...</details>)
            if let parsedToggle = parseToggleBlock(lines: lines, startIndex: index) {
                blocks.append(MarkdownBlock(kind: .toggle(
                    summary: parseInline(parsedToggle.summary),
                    body: parseInline(parsedToggle.body)
                )))
                index = parsedToggle.nextIndex
                continue
            }

            // Raw HTML block
            if isHTMLBlockStart(trimmed) {
                var htmlLines: [String] = [line]
                index += 1
                while index < lines.count && !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                    htmlLines.append(lines[index])
                    index += 1
                }
                blocks.append(MarkdownBlock(kind: .rawMarkdown(htmlLines.joined(separator: "\n"))))
                continue
            }

            // GFM table
            if index + 1 < lines.count && trimmed.contains("|") && isTableSeparatorLine(lines[index + 1]) {
                var tableLines: [String] = [line, lines[index + 1]]
                index += 2
                while index < lines.count {
                    let nextTrimmed = lines[index].trimmingCharacters(in: .whitespaces)
                    if nextTrimmed.isEmpty || !nextTrimmed.contains("|") { break }
                    tableLines.append(lines[index])
                    index += 1
                }
                blocks.append(MarkdownBlock(kind: .rawMarkdown(tableLines.joined(separator: "\n"))))
                continue
            }

            // Footnote definition
            if isFootnoteDefinition(trimmed) {
                var fnLines: [String] = [line]
                index += 1
                while index < lines.count {
                    let next = lines[index]
                    if next.trimmingCharacters(in: .whitespaces).isEmpty { break }
                    if next.hasPrefix("  ") || next.hasPrefix("\t") {
                        fnLines.append(next)
                        index += 1
                    } else {
                        break
                    }
                }
                blocks.append(MarkdownBlock(kind: .rawMarkdown(fnLines.joined(separator: "\n"))))
                continue
            }

            // Standalone non-diagram image -> preserve rawMarkdown
            if trimmed.hasPrefix("![") && trimmed.contains("](") && trimmed.hasSuffix(")") {
                blocks.append(MarkdownBlock(kind: .rawMarkdown(line)))
                index += 1
                continue
            }

            // Obsidian Callout or Blockquote
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while index < lines.count {
                    let qTrim = lines[index].trimmingCharacters(in: .whitespaces)
                    guard qTrim.hasPrefix(">") else { break }
                    var stripped = String(qTrim.dropFirst())
                    if stripped.hasPrefix(" ") { stripped = String(stripped.dropFirst()) }
                    quoteLines.append(stripped)
                    index += 1
                }
                if let first = quoteLines.first, let calloutHeader = parseCalloutHeader(first) {
                    let bodyText = quoteLines.dropFirst().joined(separator: "\n")
                    blocks.append(MarkdownBlock(kind: .callout(
                        kind: calloutHeader.kind,
                        title: calloutHeader.title,
                        body: parseInline(bodyText)
                    )))
                } else {
                    blocks.append(MarkdownBlock(kind: .quote(parseInline(quoteLines.joined(separator: "\n")))))
                }
                continue
            }

            // Checklist item (`- [ ] `, `- [x] `, `* [ ] `, `* [x] `)
            if let checklist = parseChecklistItem(line) {
                blocks.append(MarkdownBlock(kind: .checklistItem(
                    indent: checklist.indent,
                    checked: checklist.checked,
                    parseInline(checklist.content)
                )))
                index += 1
                continue
            }

            // Bullet list item (`- `, `* `)
            if let bullet = parseBulletItem(line) {
                blocks.append(MarkdownBlock(kind: .bulletItem(
                    indent: bullet.indent,
                    parseInline(bullet.content)
                )))
                index += 1
                continue
            }

            // Numbered list item (`1. `)
            if let numbered = parseNumberedItem(line) {
                blocks.append(MarkdownBlock(kind: .numberedItem(
                    indent: numbered.indent,
                    parseInline(numbered.content)
                )))
                index += 1
                continue
            }

            // Paragraph (collect consecutive plain lines)
            var paraLines: [String] = [line]
            index += 1
            while index < lines.count {
                let nextLine = lines[index]
                let nextTrim = nextLine.trimmingCharacters(in: .whitespaces)
                if nextTrim.isEmpty
                    || nextTrim.hasPrefix("```")
                    || isDivider(nextTrim)
                    || parseDiagramLine(nextTrim) != nil
                    || parseImageLine(nextTrim) != nil
                    || parseHeading(nextLine) != nil
                    || isHTMLBlockStart(nextTrim)
                    || isFootnoteDefinition(nextTrim)
                    || nextTrim.hasPrefix(">")
                    || parseChecklistItem(nextLine) != nil
                    || parseBulletItem(nextLine) != nil
                    || parseNumberedItem(nextLine) != nil
                    || (nextTrim.hasPrefix("![") && nextTrim.contains("](") && nextTrim.hasSuffix(")")) {
                    break
                }
                if index + 1 < lines.count && nextTrim.contains("|") && isTableSeparatorLine(lines[index + 1]) {
                    break
                }
                paraLines.append(nextLine)
                index += 1
            }
            blocks.append(MarkdownBlock(kind: .paragraph(parseInline(paraLines.joined(separator: "\n")))))
        }

        // Check for leading H1 matching the filename stem (case-insensitive).
        var hasMatchingLeadingH1 = false
        if let first = blocks.first, case let .heading(level, spans) = first.kind, level == 1 {
            let headingText = spans.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
            if !headingText.isEmpty && headingText.compare(pageTitle.trimmingCharacters(in: .whitespacesAndNewlines), options: .caseInsensitive) == .orderedSame {
                hasMatchingLeadingH1 = true
                blocks.removeFirst()
            }
        }

        return MarkdownDocument(
            title: pageTitle,
            hasMatchingLeadingH1: hasMatchingLeadingH1,
            blocks: blocks
        )
    }

    public static func serialize(_ document: MarkdownDocument) -> String {
        var chunks: [String] = []
        if document.hasMatchingLeadingH1 {
            chunks.append("# \(document.title)")
        }

        var numberedCounters: [Int: Int] = [:]
        var i = 0
        while i < document.blocks.count {
            let block = document.blocks[i]
            switch block.kind {
            case let .numberedItem(indent, spans):
                // Reset deeper indent counters.
                for key in numberedCounters.keys where key > indent {
                    numberedCounters.removeValue(forKey: key)
                }
                var runLines: [String] = []
                var j = i
                while j < document.blocks.count, case let .numberedItem(itemIndent, itemSpans) = document.blocks[j].kind {
                    for key in numberedCounters.keys where key > itemIndent {
                        numberedCounters.removeValue(forKey: key)
                    }
                    let nextNumber = (numberedCounters[itemIndent] ?? 0) + 1
                    numberedCounters[itemIndent] = nextNumber
                    let prefix = String(repeating: "  ", count: min(max(itemIndent, 0), 3))
                    runLines.append("\(prefix)\(nextNumber). \(serializeInline(itemSpans))")
                    j += 1
                }
                if runLines.isEmpty {
                    let prefix = String(repeating: "  ", count: min(max(indent, 0), 3))
                    chunks.append("\(prefix)1. \(serializeInline(spans))")
                    i += 1
                } else {
                    chunks.append(runLines.joined(separator: "\n"))
                    i = j
                }
                numberedCounters.removeAll()

            case .bulletItem:
                var runLines: [String] = []
                var j = i
                while j < document.blocks.count, case let .bulletItem(indent, spans) = document.blocks[j].kind {
                    let prefix = String(repeating: "  ", count: min(max(indent, 0), 3))
                    runLines.append("\(prefix)- \(serializeInline(spans))")
                    j += 1
                }
                chunks.append(runLines.joined(separator: "\n"))
                i = j

            case .checklistItem:
                var runLines: [String] = []
                var j = i
                while j < document.blocks.count, case let .checklistItem(indent, checked, spans) = document.blocks[j].kind {
                    let prefix = String(repeating: "  ", count: min(max(indent, 0), 3))
                    let mark = checked ? "x" : " "
                    runLines.append("\(prefix)- [\(mark)] \(serializeInline(spans))")
                    j += 1
                }
                chunks.append(runLines.joined(separator: "\n"))
                i = j

            case let .paragraph(spans):
                chunks.append(serializeInline(spans))
                i += 1

            case let .heading(level, spans):
                let clamped = min(max(level, 1), 4)
                chunks.append("\(String(repeating: "#", count: clamped)) \(serializeInline(spans))")
                i += 1

            case let .quote(spans):
                let lines = serializeInline(spans).components(separatedBy: "\n")
                chunks.append(lines.map { $0.isEmpty ? ">" : "> \($0)" }.joined(separator: "\n"))
                i += 1

            case let .callout(kind, title, body):
                let marker = "[!\(kind.rawValue.uppercased())]"
                let header = if let title, !title.trimmingCharacters(in: .whitespaces).isEmpty {
                    "> \(marker) \(title)"
                } else {
                    "> \(marker)"
                }
                let bodyText = serializeInline(body)
                if bodyText.isEmpty {
                    chunks.append(header)
                } else {
                    let bodyLines = bodyText.components(separatedBy: "\n").map { $0.isEmpty ? ">" : "> \($0)" }
                    chunks.append(([header] + bodyLines).joined(separator: "\n"))
                }
                i += 1

            case let .toggle(summary, body):
                let summaryText = serializeInline(summary)
                let bodyText = serializeInline(body)
                if bodyText.isEmpty {
                    chunks.append("<details>\n<summary>\(summaryText)</summary>\n</details>")
                } else {
                    chunks.append("<details>\n<summary>\(summaryText)</summary>\n\n\(bodyText)\n</details>")
                }
                i += 1

            case let .codeBlock(language, code):
                chunks.append("```\(language)\n\(code)\n```")
                i += 1

            case .divider:
                chunks.append("---")
                i += 1

            case let .diagram(title, relativePath):
                chunks.append("![\(title)](\(relativePath))")
                i += 1

            case let .image(alt, relativePath):
                chunks.append("![\(alt)](\(relativePath))")
                i += 1

            case let .rawMarkdown(raw):
                chunks.append(raw)
                i += 1
            }
        }

        return chunks.joined(separator: "\n\n")
    }

    // MARK: - Inline Parsing & Serialization

    public static func parseInline(_ text: String) -> [InlineSpan] {
        guard !text.isEmpty else { return [] }
        let chars = Array(text)
        var spans: [InlineSpan] = []
        var buffer = ""
        var i = 0

        func flushBuffer() {
            guard !buffer.isEmpty else { return }
            appendSpan(InlineSpan(text: buffer), to: &spans)
            buffer = ""
        }

        while i < chars.count {
            let ch = chars[i]

            // Inline code `...`
            if ch == "`" {
                if let end = findClosing(chars, from: i + 1, token: ["`"]) {
                    flushBuffer()
                    let inner = String(chars[(i + 1)..<end])
                    appendSpan(InlineSpan(text: inner, styles: [.code]), to: &spans)
                    i = end + 1
                    continue
                }
            }

            // Link [label](url)
            if ch == "[" {
                if let closeBracket = findClosing(chars, from: i + 1, token: ["]"]),
                   closeBracket + 1 < chars.count,
                   chars[closeBracket + 1] == "(",
                   let closeParen = findClosing(chars, from: closeBracket + 2, token: [")"]) {
                    flushBuffer()
                    let label = String(chars[(i + 1)..<closeBracket])
                    let url = String(chars[(closeBracket + 2)..<closeParen])
                    let innerSpans = parseInline(label)
                    if innerSpans.isEmpty {
                        appendSpan(InlineSpan(text: "", linkURL: url), to: &spans)
                    } else {
                        for var s in innerSpans {
                            s.linkURL = url
                            appendSpan(s, to: &spans)
                        }
                    }
                    i = closeParen + 1
                    continue
                }
            }

            // Bold+Italic ***...***
            if startsWith(chars, at: i, token: ["*", "*", "*"]) {
                if let end = findClosing(chars, from: i + 3, token: ["*", "*", "*"]) {
                    flushBuffer()
                    let inner = parseInline(String(chars[(i + 3)..<end]))
                    for var s in inner {
                        s.styles.insert(.bold)
                        s.styles.insert(.italic)
                        appendSpan(s, to: &spans)
                    }
                    i = end + 3
                    continue
                }
            }

            // Bold **...**
            if startsWith(chars, at: i, token: ["*", "*"]) {
                if let end = findClosing(chars, from: i + 2, token: ["*", "*"]) {
                    flushBuffer()
                    let inner = parseInline(String(chars[(i + 2)..<end]))
                    for var s in inner {
                        s.styles.insert(.bold)
                        appendSpan(s, to: &spans)
                    }
                    i = end + 2
                    continue
                }
            }

            // Strikethrough ~~...~~
            if startsWith(chars, at: i, token: ["~", "~"]) {
                if let end = findClosing(chars, from: i + 2, token: ["~", "~"]) {
                    flushBuffer()
                    let inner = parseInline(String(chars[(i + 2)..<end]))
                    for var s in inner {
                        s.styles.insert(.strikethrough)
                        appendSpan(s, to: &spans)
                    }
                    i = end + 2
                    continue
                }
            }

            // Italic *...*
            if ch == "*" {
                if let end = findClosing(chars, from: i + 1, token: ["*"]) {
                    flushBuffer()
                    let inner = parseInline(String(chars[(i + 1)..<end]))
                    for var s in inner {
                        s.styles.insert(.italic)
                        appendSpan(s, to: &spans)
                    }
                    i = end + 1
                    continue
                }
            }

            buffer.append(ch)
            i += 1
        }
        flushBuffer()
        return spans
    }

    public static func serializeInline(_ spans: [InlineSpan]) -> String {
        var out = ""
        for span in spans {
            var piece = span.text
            if piece.isEmpty && span.linkURL == nil { continue }

            if span.styles.contains(.code) {
                piece = "`\(piece)`"
            } else {
                if span.styles.contains(.bold) && span.styles.contains(.italic) {
                    piece = "***\(piece)***"
                } else if span.styles.contains(.bold) {
                    piece = "**\(piece)**"
                } else if span.styles.contains(.italic) {
                    piece = "*\(piece)*"
                }
                if span.styles.contains(.strikethrough) {
                    piece = "~~\(piece)~~"
                }
            }

            if let url = span.linkURL, !url.isEmpty {
                piece = "[\(piece)](\(url))"
            }
            out += piece
        }
        return out
    }

    // MARK: - Diagram & Inline Asset Link Helpers

    public static func isSafeAssetRelativePath(_ path: String) -> Bool {
        guard let file = safeAssetsFileName(from: path) else { return false }
        return file.lowercased().hasSuffix(".diagram.json")
            && file.count > ".diagram.json".count
    }

    public static func isSafeImageRelativePath(_ path: String) -> Bool {
        guard let file = safeAssetsFileName(from: path) else { return false }
        let ext = URL(fileURLWithPath: file).pathExtension
        guard let normalized = NotesLibraryStore.normalizedImageExtension(ext) else {
            return false
        }
        let stemCount = file.count - (normalized.count + 1)
        return stemCount > 0
    }

    public static func isSafeInlineAssetRelativePath(_ path: String) -> Bool {
        isSafeAssetRelativePath(path) || isSafeImageRelativePath(path)
    }

    private static func safeAssetsFileName(from path: String) -> String? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.contains("\\"),
              !trimmed.contains("\0") else {
            return nil
        }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2,
              parts[0] == "assets" else {
            return nil
        }
        let file = String(parts[1])
        guard !file.isEmpty,
              file != ".",
              file != "..",
              !file.hasPrefix(".") else {
            return nil
        }
        return file
    }

    public static func referencedDiagramRelativePaths(in markdown: String) -> [String] {
        referencedAssetPaths(in: markdown, matcher: parseDiagramLine)
    }

    public static func referencedInlineAssetRelativePaths(in markdown: String) -> [String] {
        referencedAssetPaths(in: markdown, matcher: parseInlineAssetLine)
    }

    public static func rewritingDiagramLink(in markdown: String, from oldPath: String, to newPath: String) -> String {
        rewritingAssetLink(in: markdown, from: oldPath, to: newPath, matcher: parseDiagramLine)
    }

    public static func rewritingInlineAssetLink(in markdown: String, from oldPath: String, to newPath: String) -> String {
        rewritingAssetLink(in: markdown, from: oldPath, to: newPath, matcher: parseInlineAssetLine)
    }

    private static func referencedAssetPaths(
        in markdown: String,
        matcher: (String) -> (title: String, path: String)?
    ) -> [String] {
        var results: [String] = []
        var seen: Set<String> = []
        var inFence = false
        let lines = markdown.components(separatedBy: .newlines)
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inFence.toggle()
                continue
            }
            if inFence { continue }
            if let asset = matcher(trimmed),
               !seen.contains(asset.path) {
                seen.insert(asset.path)
                results.append(asset.path)
            }
        }
        return results
    }

    private static func rewritingAssetLink(
        in markdown: String,
        from oldPath: String,
        to newPath: String,
        matcher: (String) -> (title: String, path: String)?
    ) -> String {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var inFence = false
        return lines.map { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inFence.toggle()
                return line
            }
            if inFence { return line }
            guard let asset = matcher(trimmed), asset.path == oldPath else {
                return line
            }
            return "![\(asset.title)](\(newPath))"
        }.joined(separator: "\n")
    }

    // MARK: - Line Matchers

    private static func isDivider(_ trimmed: String) -> Bool {
        guard trimmed.count >= 3 else { return false }
        let chars = trimmed.filter { !$0.isWhitespace }
        guard chars.count >= 3 else { return false }
        return chars.allSatisfy { $0 == "-" }
            || chars.allSatisfy { $0 == "*" }
            || chars.allSatisfy { $0 == "_" }
    }

    private static func parseMarkdownImageSyntax(_ trimmed: String) -> (alt: String, path: String)? {
        guard trimmed.hasPrefix("!["),
              let midRange = trimmed.range(of: "]("),
              trimmed.hasSuffix(")") else {
            return nil
        }
        let altStart = trimmed.index(trimmed.startIndex, offsetBy: 2)
        let alt = String(trimmed[altStart..<midRange.lowerBound])
        let pathEnd = trimmed.index(before: trimmed.endIndex)
        let path = String(trimmed[midRange.upperBound..<pathEnd])
        return (alt, path)
    }

    private static func parseDiagramLine(_ trimmed: String) -> (title: String, path: String)? {
        guard let parsed = parseMarkdownImageSyntax(trimmed),
              isSafeAssetRelativePath(parsed.path) else {
            return nil
        }
        return (parsed.alt, parsed.path)
    }

    private static func parseImageLine(_ trimmed: String) -> (alt: String, path: String)? {
        guard let parsed = parseMarkdownImageSyntax(trimmed),
              isSafeImageRelativePath(parsed.path) else {
            return nil
        }
        return (parsed.alt, parsed.path)
    }

    private static func parseInlineAssetLine(_ trimmed: String) -> (title: String, path: String)? {
        guard let parsed = parseMarkdownImageSyntax(trimmed),
              isSafeInlineAssetRelativePath(parsed.path) else {
            return nil
        }
        return (parsed.alt, parsed.path)
    }

    private static func parseHeading(_ line: String) -> (level: Int, content: String)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        var level = 0
        for ch in trimmed {
            if ch == "#" { level += 1 } else { break }
        }
        guard (1...4).contains(level) else { return nil }
        let rest = trimmed.dropFirst(level)
        guard rest.first == " " else { return nil }
        return (level, String(rest.dropFirst()))
    }

    private static func parseToggleBlock(
        lines: [String],
        startIndex: Int
    ) -> (summary: String, body: String, nextIndex: Int)? {
        let firstTrim = lines[startIndex].trimmingCharacters(in: .whitespaces).lowercased()
        guard firstTrim == "<details>" || firstTrim == "<details open>" else {
            return nil
        }

        var cursor = startIndex + 1
        while cursor < lines.count && lines[cursor].trimmingCharacters(in: .whitespaces).isEmpty {
            cursor += 1
        }
        guard cursor < lines.count else { return nil }

        let summaryLine = lines[cursor].trimmingCharacters(in: .whitespaces)
        let summaryLower = summaryLine.lowercased()
        guard summaryLower.hasPrefix("<summary>"), summaryLower.hasSuffix("</summary>") else {
            return nil
        }
        let summaryStart = summaryLine.index(summaryLine.startIndex, offsetBy: "<summary>".count)
        let summaryEnd = summaryLine.index(summaryLine.endIndex, offsetBy: -"</summary>".count)
        let summaryText = String(summaryLine[summaryStart..<summaryEnd])
        cursor += 1

        var bodyLines: [String] = []
        var foundClose = false
        while cursor < lines.count {
            let trimmed = lines[cursor].trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased() == "</details>" {
                foundClose = true
                cursor += 1
                break
            }
            bodyLines.append(lines[cursor])
            cursor += 1
        }
        guard foundClose else { return nil }

        while let first = bodyLines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
            bodyLines.removeFirst()
        }
        while let last = bodyLines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            bodyLines.removeLast()
        }

        return (summaryText, bodyLines.joined(separator: "\n"), cursor)
    }

    private static func leadingIndentLevel(_ line: String) -> (level: Int, remainder: Substring) {
        var spaces = 0
        var idx = line.startIndex
        while idx < line.endIndex {
            if line[idx] == " " {
                spaces += 1
                idx = line.index(after: idx)
            } else if line[idx] == "\t" {
                spaces += 2
                idx = line.index(after: idx)
            } else {
                break
            }
        }
        return (min(spaces / 2, 3), line[idx...])
    }

    private static func parseChecklistItem(_ line: String) -> (indent: Int, checked: Bool, content: String)? {
        let (indent, rem) = leadingIndentLevel(line)
        guard rem.hasPrefix("- [") || rem.hasPrefix("* [") else { return nil }
        guard rem.count >= 6 else { return nil }
        let checkIdx = rem.index(rem.startIndex, offsetBy: 3)
        let closeIdx = rem.index(rem.startIndex, offsetBy: 4)
        let spaceIdx = rem.index(rem.startIndex, offsetBy: 5)
        let mark = rem[checkIdx]
        guard (mark == " " || mark == "x" || mark == "X"),
              rem[closeIdx] == "]",
              rem[spaceIdx] == " " else { return nil }
        let contentStart = rem.index(after: spaceIdx)
        return (indent, mark != " ", String(rem[contentStart...]))
    }

    private static func parseBulletItem(_ line: String) -> (indent: Int, content: String)? {
        let (indent, rem) = leadingIndentLevel(line)
        guard rem.hasPrefix("- ") || rem.hasPrefix("* ") else { return nil }
        return (indent, String(rem.dropFirst(2)))
    }

    private static func parseNumberedItem(_ line: String) -> (indent: Int, content: String)? {
        let (indent, rem) = leadingIndentLevel(line)
        var idx = rem.startIndex
        var hasDigit = false
        while idx < rem.endIndex && rem[idx].isNumber {
            hasDigit = true
            idx = rem.index(after: idx)
        }
        guard hasDigit, idx < rem.endIndex, rem[idx] == "." else { return nil }
        let afterDot = rem.index(after: idx)
        guard afterDot < rem.endIndex, rem[afterDot] == " " else { return nil }
        return (indent, String(rem[rem.index(after: afterDot)...]))
    }

    private static func parseCalloutHeader(_ firstLine: String) -> (kind: CalloutKind, title: String?)? {
        let trimmed = firstLine.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("[!"), let close = trimmed.firstIndex(of: "]") else { return nil }
        let rawKind = String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<close]).lowercased()
        guard let kind = CalloutKind(rawValue: rawKind) else { return nil }
        let after = trimmed[trimmed.index(after: close)...].trimmingCharacters(in: .whitespaces)
        return (kind, after.isEmpty ? nil : after)
    }

    private static func isTableSeparatorLine(_ line: String) -> Bool {
        NotesTable.isValidSeparatorLine(line)
    }

    private static func isHTMLBlockStart(_ trimmed: String) -> Bool {
        guard trimmed.hasPrefix("<"), trimmed.count >= 3 else { return false }
        let second = trimmed[trimmed.index(after: trimmed.startIndex)]
        return second.isLetter || second == "/" || second == "!"
    }

    private static func isFootnoteDefinition(_ trimmed: String) -> Bool {
        guard trimmed.hasPrefix("[^"), let range = trimmed.range(of: "]:") else { return false }
        return range.lowerBound > trimmed.index(trimmed.startIndex, offsetBy: 2)
    }

    private static func appendSpan(_ span: InlineSpan, to spans: inout [InlineSpan]) {
        if let last = spans.last, last.styles == span.styles, last.linkURL == span.linkURL {
            spans[spans.count - 1].text += span.text
        } else {
            spans.append(span)
        }
    }

    private static func startsWith(_ chars: [Character], at index: Int, token: [Character]) -> Bool {
        guard index + token.count <= chars.count else { return false }
        for offset in 0..<token.count where chars[index + offset] != token[offset] {
            return false
        }
        return true
    }

    private static func findClosing(_ chars: [Character], from start: Int, token: [Character]) -> Int? {
        guard start < chars.count else { return nil }
        var i = start
        while i + token.count <= chars.count {
            if startsWith(chars, at: i, token: token) {
                return i
            }
            i += 1
        }
        return nil
    }
}
