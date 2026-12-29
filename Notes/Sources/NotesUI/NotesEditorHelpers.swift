import AppKit
import Foundation
import NotesCore
import SwiftUI

// MARK: - Editorial Layout Metrics

public enum NotesEditorMetrics {
    /// Balanced editorial writing measure matching design.html (~650pt prose width).
    public static let writingMeasure: CGFloat = 650
    /// Left hover/focus gutter reserved for the `+` insert menu and block handle.
    public static let gutterWidth: CGFloat = 38
    /// Total centered article column width (gutter + spacing + writing measure).
    public static let articleColumnMaxWidth: CGFloat = writingMeasure + gutterWidth + 12
    /// Slightly tighter reading column in distraction-free focus mode.
    public static let focusArticleMaxWidth: CGFloat = 680
    /// Horizontal outer padding inside the scroll viewport.
    public static let horizontalPadding: CGFloat = 36
}

// MARK: - Typography Scaling (driven by store.editorFontSize)

public struct NotesEditorTypography: Equatable, Sendable {
    public static let defaultBodySize: Double = 15
    public static let minBodySize: Double = 12
    public static let maxBodySize: Double = 24

    public let bodySize: CGFloat

    public init(editorFontSize: Double) {
        let clamped = min(max(editorFontSize, Self.minBodySize), Self.maxBodySize)
        self.bodySize = CGFloat(clamped)
    }

    public var titleSize: CGFloat {
        max(28, round(bodySize * 2.27))
    }

    public var h1Size: CGFloat {
        round(bodySize * 1.55)
    }

    public var h2Size: CGFloat {
        round(bodySize * 1.27)
    }

    public var h3Size: CGFloat {
        round(bodySize * 1.07)
    }

    public var h4Size: CGFloat {
        max(12, round(bodySize * 1.0))
    }

    public var checklistSize: CGFloat {
        max(12, bodySize - 0.5)
    }

    public var quoteSize: CGFloat {
        round(bodySize * 1.20)
    }

    public var calloutBodySize: CGFloat {
        max(12, bodySize - 0.5)
    }

    public var codeSize: CGFloat {
        max(11, bodySize - 1.5)
    }

    /// Comfortable reading line spacing (~1.65-1.67x effective line height for body prose).
    public static func lineSpacing(for fontSize: CGFloat) -> CGFloat {
        if fontSize >= 22 { return 4 }
        if fontSize >= 18 { return 5 }
        return max(5, round(fontSize * 0.42))
    }

    /// Resolves a crisp serif font (Iowan Old Style -> New York / system serif fallback).
    public static func serifNSFont(size: CGFloat, weight: NSFont.Weight, italic: Bool = false) -> NSFont {
        let isSemiboldOrHeavier = weight.rawValue >= NSFont.Weight.semibold.rawValue
        let base: NSFont
        if isSemiboldOrHeavier && italic, let iowanBoldItalic = NSFont(name: "IowanOldStyle-BoldItalic", size: size) {
            base = iowanBoldItalic
        } else if isSemiboldOrHeavier, let iowanBold = NSFont(name: "IowanOldStyle-Bold", size: size) {
            base = iowanBold
        } else if italic, let iowanItalic = NSFont(name: "IowanOldStyle-Italic", size: size) {
            base = iowanItalic
        } else if let iowan = NSFont(name: "IowanOldStyle-Roman", size: size) {
            base = iowan
        } else {
            let system = NSFont.systemFont(ofSize: size, weight: weight)
            if let descriptor = system.fontDescriptor.withDesign(.serif),
               let serif = NSFont(descriptor: descriptor, size: size) {
                base = serif
            } else {
                base = system
            }
        }
        var traits: NSFontTraitMask = []
        if isSemiboldOrHeavier { traits.insert(.boldFontMask) }
        if italic { traits.insert(.italicFontMask) }
        if !traits.isEmpty {
            return NSFontManager.shared.convert(base, toHaveTrait: traits)
        }
        return base
    }
}

// MARK: - Checklist Progress Analysis

public struct ChecklistRunStats: Equatable, Sendable {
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

    public var label: String {
        "\(completed) of \(total)"
    }
}

public struct ChecklistProgressMap: Equatable, Sendable {
    /// Progress attached to a heading that directly precedes a checklist run.
    public let headingStats: [UUID: ChecklistRunStats]
    /// Progress attached to the leading checklist item when a run has no preceding heading.
    public let standaloneLeadStats: [UUID: ChecklistRunStats]
    /// Aggregate document checklist stats across all runs.
    public let overall: ChecklistRunStats

    public init(
        headingStats: [UUID: ChecklistRunStats] = [:],
        standaloneLeadStats: [UUID: ChecklistRunStats] = [:],
        overall: ChecklistRunStats = ChecklistRunStats(completed: 0, total: 0)
    ) {
        self.headingStats = headingStats
        self.standaloneLeadStats = standaloneLeadStats
        self.overall = overall
    }
}

public enum NotesChecklistMetrics {
    public static func analyze(blocks: [MarkdownBlock]) -> ChecklistProgressMap {
        var headingStats: [UUID: ChecklistRunStats] = [:]
        var standaloneLeadStats: [UUID: ChecklistRunStats] = [:]
        var totalCompleted = 0
        var totalCount = 0

        var index = 0
        while index < blocks.count {
            guard case .checklistItem = blocks[index].kind else {
                index += 1
                continue
            }
            let runStart = index
            var runCompleted = 0
            var runTotal = 0

            while index < blocks.count, case let .checklistItem(_, checked, _) = blocks[index].kind {
                runTotal += 1
                if checked { runCompleted += 1 }
                index += 1
            }

            let stats = ChecklistRunStats(completed: runCompleted, total: runTotal)
            totalCompleted += runCompleted
            totalCount += runTotal

            if runStart > 0, case .heading = blocks[runStart - 1].kind {
                headingStats[blocks[runStart - 1].id] = stats
            } else {
                standaloneLeadStats[blocks[runStart].id] = stats
            }
        }

        return ChecklistProgressMap(
            headingStats: headingStats,
            standaloneLeadStats: standaloneLeadStats,
            overall: ChecklistRunStats(completed: totalCompleted, total: totalCount)
        )
    }
}

// MARK: - Inline [[Wiki Link]] Detection & Internal Routing

public struct NotesWikiLinkMatch: Equatable, Sendable {
    public let utf16Range: NSRange
    public let target: String
    public let displayText: String

    public init(utf16Range: NSRange, target: String, displayText: String) {
        self.utf16Range = utf16Range
        self.target = target
        self.displayText = displayText
    }
}

public enum NotesWikiLinkHelper {
    public static let urlScheme = "notes-wiki"
    private static let urlHost = "open"

    /// Finds all valid `[[Target]]` or `[[Target|Alias]]` wiki links inside plain text.
    public static func matches(in text: String) -> [NotesWikiLinkMatch] {
        guard text.contains("[[") && text.contains("]]") else { return [] }
        let ns = text as NSString
        let length = ns.length
        var results: [NotesWikiLinkMatch] = []
        var cursor = 0

        while cursor + 3 < length {
            let openRange = ns.range(of: "[[", options: [], range: NSRange(location: cursor, length: length - cursor))
            guard openRange.location != NSNotFound else { break }
            let contentStart = openRange.location + 2
            guard contentStart < length else { break }

            let closeRange = ns.range(of: "]]", options: [], range: NSRange(location: contentStart, length: length - contentStart))
            guard closeRange.location != NSNotFound else { break }

            let innerRange = NSRange(location: contentStart, length: closeRange.location - contentStart)
            let inner = ns.substring(with: innerRange)

            // Reject nested brackets or multiline spans; advance past the opening `[[` to rescan cleanly.
            if inner.contains("[") || inner.contains("]") || inner.contains("\n") || inner.contains("\r") {
                cursor = contentStart
                continue
            }

            let parts = inner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let rawTarget = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !rawTarget.isEmpty {
                let display: String
                if parts.count == 2 {
                    let alias = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                    display = alias.isEmpty ? rawTarget : alias
                } else {
                    display = rawTarget
                }
                let fullRange = NSRange(
                    location: openRange.location,
                    length: (closeRange.location + 2) - openRange.location
                )
                results.append(NotesWikiLinkMatch(
                    utf16Range: fullRange,
                    target: rawTarget,
                    displayText: display
                ))
            }

            cursor = closeRange.location + 2
        }

        return results
    }

    /// Creates a transient internal URL for NSTextView `.link` click handling without touching serialized Markdown.
    public static func internalURL(for target: String) -> URL? {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = urlHost
        components.queryItems = [URLQueryItem(name: "title", value: trimmed)]
        return components.url
    }

    /// Decodes a wiki-link target title from an NSTextView clicked link object.
    public static func wikiTitle(from link: Any) -> String? {
        let url: URL?
        if let direct = link as? URL {
            url = direct
        } else if let str = link as? String {
            url = URL(string: str)
        } else {
            url = nil
        }
        guard let url,
              url.scheme == urlScheme,
              url.host == urlHost,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let title = components.queryItems?.first(where: { $0.name == "title" })?.value else {
            return nil
        }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Extracts unique ordered wiki-link target titles across a MarkdownDocument (excluding code blocks).
    public static func extractTargets(in document: MarkdownDocument) -> [String] {
        var seen: Set<String> = []
        var ordered: [String] = []
        for block in document.blocks {
            guard block.kind.isTextEditable else { continue }
            let spans: [InlineSpan] = {
                switch block.kind {
                case let .paragraph(s), let .heading(_, s), let .bulletItem(_, s),
                     let .numberedItem(_, s), let .checklistItem(_, _, s),
                     let .quote(s), let .callout(_, _, s):
                    return s
                case let .toggle(summary, body):
                    return summary + body
                default:
                    return []
                }
            }()
            for span in spans where !span.styles.contains(.code) && span.linkURL == nil {
                for match in matches(in: span.text) {
                    let key = match.target.lowercased()
                    if !seen.contains(key) {
                        seen.insert(key)
                        ordered.append(match.target)
                    }
                }
            }
        }
        return ordered
    }

    public struct WikiLinkAutocompleteMatch: Equatable, Sendable {
        public let replaceUTF16Range: NSRange
        public let query: String

        public init(replaceUTF16Range: NSRange, query: String) {
            self.replaceUTF16Range = replaceUTF16Range
            self.query = query
        }
    }

    /// Detects an active, unclosed `[[query` token ending at `caretUTF16` on the same line.
    public static func activeAutocomplete(in text: String, caretUTF16: Int) -> WikiLinkAutocompleteMatch? {
        let ns = text as NSString
        let clampedCaret = max(0, min(caretUTF16, ns.length))
        guard clampedCaret >= 2 else { return nil }

        let prefix = ns.substring(to: clampedCaret)
        // Only inspect text on the current line.
        let lineStartUTF16: Int
        if let lastNewline = prefix.lastIndex(where: { $0 == "\n" || $0 == "\r" }) {
            let afterNL = prefix.index(after: lastNewline)
            lineStartUTF16 = (String(prefix[..<afterNL]) as NSString).length
        } else {
            lineStartUTF16 = 0
        }

        let currentLineSlice = ns.substring(with: NSRange(location: lineStartUTF16, length: clampedCaret - lineStartUTF16))
        guard let openRange = currentLineSlice.range(of: "[[", options: .backwards) else {
            return nil
        }

        let afterOpen = String(currentLineSlice[openRange.upperBound...])
        if afterOpen.contains("]") || afterOpen.contains("[") || afterOpen.contains("|") {
            return nil
        }

        let openOffsetInLine = (String(currentLineSlice[..<openRange.lowerBound]) as NSString).length
        let globalStart = lineStartUTF16 + openOffsetInLine
        return WikiLinkAutocompleteMatch(
            replaceUTF16Range: NSRange(location: globalStart, length: clampedCaret - globalStart),
            query: afterOpen
        )
    }

    /// Replaces `range` (in UTF-16 offsets) inside `spans` with `[[title]]`, preserving surrounding styles.
    public static func applyingAutocomplete(
        title: String,
        to spans: [InlineSpan],
        replacing range: NSRange
    ) -> [InlineSpan] {
        let replacement = "[[\(title)]]"
        let fullText = spans.map(\.text).joined()
        let fullNS = fullText as NSString
        let start = max(0, min(range.location, fullNS.length))
        let end = max(start, min(range.location + range.length, fullNS.length))

        var out: [InlineSpan] = []
        var cursor = 0
        var inserted = false

        func appendMerged(_ span: InlineSpan) {
            guard !span.text.isEmpty else { return }
            if let last = out.last, last.styles == span.styles, last.linkURL == span.linkURL {
                out[out.count - 1].text += span.text
            } else {
                out.append(span)
            }
        }

        for span in spans {
            let spanNS = span.text as NSString
            let spanLen = spanNS.length
            let spanEnd = cursor + spanLen

            if spanEnd <= start || cursor >= end {
                if !inserted && cursor >= start {
                    appendMerged(InlineSpan(text: replacement))
                    inserted = true
                }
                appendMerged(span)
            } else {
                let prefixLen = max(0, start - cursor)
                if prefixLen > 0 {
                    let prefixStr = spanNS.substring(to: prefixLen)
                    appendMerged(InlineSpan(text: prefixStr, styles: span.styles, linkURL: span.linkURL))
                }
                if !inserted {
                    appendMerged(InlineSpan(text: replacement, styles: span.styles.subtracting([.code])))
                    inserted = true
                }
                let suffixStart = min(spanLen, max(0, end - cursor))
                if suffixStart < spanLen {
                    let suffixStr = spanNS.substring(from: suffixStart)
                    appendMerged(InlineSpan(text: suffixStr, styles: span.styles, linkURL: span.linkURL))
                }
            }
            cursor = spanEnd
        }

        if !inserted {
            appendMerged(InlineSpan(text: replacement))
        }
        return out
    }
}

// MARK: - Quick Capture Input Validation

public enum NotesQuickCaptureValidator {
    /// Returns trimmed text ready to save via `store.captureNote(_:)`, or `nil` if empty/whitespace-only.
    public static func normalizedCaptureText(_ raw: String) -> String? {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }
}
