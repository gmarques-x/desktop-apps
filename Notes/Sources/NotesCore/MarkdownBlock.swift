import Foundation

public enum InlineStyle: Hashable, Codable, Sendable {
    case bold
    case italic
    case code
    case strikethrough
}

public struct InlineSpan: Equatable, Codable, Sendable {
    public var text: String
    public var styles: Set<InlineStyle>
    public var linkURL: String?

    public init(text: String, styles: Set<InlineStyle> = [], linkURL: String? = nil) {
        self.text = text
        self.styles = styles
        self.linkURL = linkURL
    }
}

public enum CalloutKind: String, CaseIterable, Codable, Sendable {
    case note
    case tip
    case important
    case warning
    case caution

    public var displayName: String {
        switch self {
        case .note: return "Note"
        case .tip: return "Tip"
        case .important: return "Important"
        case .warning: return "Warning"
        case .caution: return "Caution"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .note: return "info.circle"
        case .tip: return "lightbulb"
        case .important: return "exclamationmark.bubble"
        case .warning: return "exclamationmark.triangle"
        case .caution: return "xmark.octagon"
        }
    }
}

public enum MarkdownBlockKind: Equatable, Codable, Sendable {
    case paragraph([InlineSpan])
    case heading(level: Int, [InlineSpan])
    case bulletItem(indent: Int, [InlineSpan])
    case numberedItem(indent: Int, [InlineSpan])
    case checklistItem(indent: Int, checked: Bool, [InlineSpan])
    case quote([InlineSpan])
    case callout(kind: CalloutKind, title: String?, body: [InlineSpan])
    case toggle(summary: [InlineSpan], body: [InlineSpan])
    case codeBlock(language: String, code: String)
    case divider
    case diagram(title: String, relativePath: String)
    case image(alt: String, relativePath: String)
    case rawMarkdown(String)

    public var isTextEditable: Bool {
        switch self {
        case .paragraph, .heading, .bulletItem, .numberedItem, .checklistItem, .quote, .callout, .toggle:
            return true
        case .codeBlock, .divider, .diagram, .image, .rawMarkdown:
            return false
        }
    }

    public var plainText: String {
        switch self {
        case let .paragraph(spans),
             let .heading(_, spans),
             let .bulletItem(_, spans),
             let .numberedItem(_, spans),
             let .checklistItem(_, _, spans),
             let .quote(spans),
             let .callout(_, _, spans):
            return spans.map(\.text).joined()
        case let .toggle(summary, body):
            let s = summary.map(\.text).joined()
            let b = body.map(\.text).joined()
            if b.isEmpty { return s }
            if s.isEmpty { return b }
            return "\(s)\n\(b)"
        case let .codeBlock(_, code):
            return code
        case .divider:
            return ""
        case let .diagram(title, _):
            return title
        case let .image(alt, _):
            return alt
        case let .rawMarkdown(raw):
            return raw
        }
    }
}

public struct MarkdownBlock: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public var kind: MarkdownBlockKind

    public init(id: UUID = UUID(), kind: MarkdownBlockKind) {
        self.id = id
        self.kind = kind
    }

    public static func normalizedCalloutTitle(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

public struct MarkdownDocument: Equatable, Sendable {
    public var title: String
    public var hasMatchingLeadingH1: Bool
    public var blocks: [MarkdownBlock]

    public init(
        title: String,
        hasMatchingLeadingH1: Bool = false,
        blocks: [MarkdownBlock] = []
    ) {
        self.title = title
        self.hasMatchingLeadingH1 = hasMatchingLeadingH1
        self.blocks = blocks
    }
}
