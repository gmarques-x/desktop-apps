import AppKit
import NotesCore
import SwiftUI

public struct PrefixConversionResult: Equatable, Sendable {
    public let kind: MarkdownBlockKind
    public let remainder: String

    public init(kind: MarkdownBlockKind, remainder: String) {
        self.kind = kind
        self.remainder = remainder
    }
}

public enum PageEditorPrefixHelper {
    public static func detectPrefix(in text: String) -> PrefixConversionResult? {
        if text.hasPrefix("### ") {
            return PrefixConversionResult(kind: .heading(level: 3, []), remainder: String(text.dropFirst(4)))
        }
        if text.hasPrefix("## ") {
            return PrefixConversionResult(kind: .heading(level: 2, []), remainder: String(text.dropFirst(3)))
        }
        if text.hasPrefix("# ") {
            return PrefixConversionResult(kind: .heading(level: 1, []), remainder: String(text.dropFirst(2)))
        }
        if text.hasPrefix("- ") || text.hasPrefix("* ") {
            return PrefixConversionResult(kind: .bulletItem(indent: 0, []), remainder: String(text.dropFirst(2)))
        }
        if text.hasPrefix("1. ") {
            return PrefixConversionResult(kind: .numberedItem(indent: 0, []), remainder: String(text.dropFirst(3)))
        }
        if text.hasPrefix("[ ] ") {
            return PrefixConversionResult(kind: .checklistItem(indent: 0, checked: false, []), remainder: String(text.dropFirst(4)))
        }
        if text.hasPrefix("[] ") {
            return PrefixConversionResult(kind: .checklistItem(indent: 0, checked: false, []), remainder: String(text.dropFirst(3)))
        }
        if text.hasPrefix("[x] ") || text.hasPrefix("[X] ") {
            return PrefixConversionResult(kind: .checklistItem(indent: 0, checked: true, []), remainder: String(text.dropFirst(4)))
        }
        if text.hasPrefix("> ") {
            return PrefixConversionResult(kind: .quote([]), remainder: String(text.dropFirst(2)))
        }
        if text == "```" {
            return PrefixConversionResult(kind: .codeBlock(language: "", code: ""), remainder: "")
        }
        if text == "---" {
            return PrefixConversionResult(kind: .divider, remainder: "")
        }
        return nil
    }

    public static func toggleStyle(_ style: InlineStyle, in spans: [InlineSpan], range: NSRange) -> [InlineSpan] {
        guard range.length > 0 else { return spans }
        let chars = expandSpans(spans)
        guard !chars.isEmpty else { return spans }
        let start = max(0, min(range.location, chars.count))
        let end = max(start, min(range.location + range.length, chars.count))
        guard start < end else { return spans }

        let allHaveStyle = chars[start..<end].allSatisfy { $0.styles.contains(style) }
        var updated = chars
        for i in start..<end {
            if allHaveStyle {
                updated[i].styles.remove(style)
            } else {
                updated[i].styles.insert(style)
            }
        }
        return collapseChars(updated)
    }

    public static func applyLink(_ urlString: String?, in spans: [InlineSpan], range: NSRange) -> [InlineSpan] {
        guard range.length > 0 else { return spans }
        let chars = expandSpans(spans)
        guard !chars.isEmpty else { return spans }
        let start = max(0, min(range.location, chars.count))
        let end = max(start, min(range.location + range.length, chars.count))
        guard start < end else { return spans }

        let clean = urlString?.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = (clean?.isEmpty == true) ? nil : clean
        var updated = chars
        for i in start..<end {
            updated[i].linkURL = target
        }
        return collapseChars(updated)
    }

    public static func attributedString(
        from spans: [InlineSpan],
        fontSize: CGFloat,
        weight: NSFont.Weight,
        theme: NotesThemePalette,
        strikethroughAll: Bool = false
    ) -> AttributedString {
        let nsAttr = nsAttributedString(
            from: spans,
            fontSize: fontSize,
            weight: weight,
            theme: theme,
            strikethroughAll: strikethroughAll
        )
        return AttributedString(nsAttr)
    }

    public static func nsAttributedString(
        from spans: [InlineSpan],
        fontSize: CGFloat,
        weight: NSFont.Weight,
        theme: NotesThemePalette,
        strikethroughAll: Bool = false
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let baseFont = NSFont.systemFont(ofSize: fontSize, weight: weight)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = fontSize >= 18 ? 3 : 5

        for span in spans {
            var font = baseFont
            let fg: NSColor
            var bg: NSColor? = nil

            if span.styles.contains(.code) {
                font = NSFont.monospacedSystemFont(ofSize: max(11, fontSize - 1), weight: .regular)
                fg = theme.nsStatusForegroundColor(for: .aqua)
                bg = theme.nsBg2Color
            } else {
                var traits: NSFontTraitMask = []
                if span.styles.contains(.bold) { traits.insert(.boldFontMask) }
                if span.styles.contains(.italic) { traits.insert(.italicFontMask) }
                if !traits.isEmpty {
                    font = NSFontManager.shared.convert(font, toHaveTrait: traits)
                }
                if span.linkURL != nil {
                    fg = theme.nsAccentForegroundColor
                } else if strikethroughAll {
                    fg = theme.nsFgMutedColor
                } else {
                    fg = theme.nsFgOnBgColor
                }
            }

            var attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: fg,
                .paragraphStyle: paragraph
            ]
            if let bg { attrs[.backgroundColor] = bg }
            if span.styles.contains(.strikethrough) || strikethroughAll {
                attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            if let link = span.linkURL, let url = URL(string: link) {
                attrs[.link] = url
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            if span.styles.contains(.bold) {
                attrs[Self.styleBoldKey] = true
            }
            if span.styles.contains(.italic) {
                attrs[Self.styleItalicKey] = true
            }
            if span.styles.contains(.code) {
                attrs[Self.styleCodeKey] = true
            }
            if span.styles.contains(.strikethrough) {
                attrs[Self.styleStrikeKey] = true
            }
            if let link = span.linkURL {
                attrs[Self.styleLinkKey] = link
            }
            result.append(NSAttributedString(string: span.text, attributes: attrs))
        }
        return result
    }

    public static func spans(from attributed: NSAttributedString) -> [InlineSpan] {
        guard attributed.length > 0 else { return [] }
        var spans: [InlineSpan] = []
        let fullRange = NSRange(location: 0, length: attributed.length)
        attributed.enumerateAttributes(in: fullRange, options: []) { attrs, range, _ in
            let text = (attributed.string as NSString).substring(with: range)
            var styles: Set<InlineStyle> = []
            if attrs[styleBoldKey] as? Bool == true { styles.insert(.bold) }
            if attrs[styleItalicKey] as? Bool == true { styles.insert(.italic) }
            if attrs[styleCodeKey] as? Bool == true { styles.insert(.code) }
            if attrs[styleStrikeKey] as? Bool == true { styles.insert(.strikethrough) }
            let link = attrs[styleLinkKey] as? String
            if let last = spans.last, last.styles == styles, last.linkURL == link {
                spans[spans.count - 1].text += text
            } else {
                spans.append(InlineSpan(text: text, styles: styles, linkURL: link))
            }
        }
        return spans
    }

    static let styleBoldKey = NSAttributedString.Key("NotesInlineBold")
    static let styleItalicKey = NSAttributedString.Key("NotesInlineItalic")
    static let styleCodeKey = NSAttributedString.Key("NotesInlineCode")
    static let styleStrikeKey = NSAttributedString.Key("NotesInlineStrike")
    static let styleLinkKey = NSAttributedString.Key("NotesInlineLink")

    private struct StyledUnit {
        let unit: UTF16.CodeUnit
        var styles: Set<InlineStyle>
        var linkURL: String?
    }

    private static func expandSpans(_ spans: [InlineSpan]) -> [StyledUnit] {
        var units: [StyledUnit] = []
        for span in spans {
            for u in span.text.utf16 {
                units.append(StyledUnit(unit: u, styles: span.styles, linkURL: span.linkURL))
            }
        }
        return units
    }

    private static func collapseChars(_ units: [StyledUnit]) -> [InlineSpan] {
        guard !units.isEmpty else { return [] }
        var spans: [InlineSpan] = []
        var buffer: [UTF16.CodeUnit] = [units[0].unit]
        var curStyles = units[0].styles
        var curLink = units[0].linkURL

        func flush() {
            let str = String(utf16CodeUnits: buffer, count: buffer.count)
            spans.append(InlineSpan(text: str, styles: curStyles, linkURL: curLink))
            buffer.removeAll(keepingCapacity: true)
        }

        for u in units.dropFirst() {
            if u.styles == curStyles && u.linkURL == curLink {
                buffer.append(u.unit)
            } else {
                flush()
                buffer.append(u.unit)
                curStyles = u.styles
                curLink = u.linkURL
            }
        }
        flush()
        return spans
    }
}

/// Auto-sizing AppKit NSTextView for active block editing with zero visible Markdown.
public struct InlineRichTextView: NSViewRepresentable {
    public let spans: [InlineSpan]
    public let placeholder: String
    public let fontSize: CGFloat
    public let fontWeight: NSFont.Weight
    public let theme: NotesThemePalette
    public let focusOnAppear: Bool
    public let initialCaretAtEnd: Bool
    public let onSpansChange: ([InlineSpan]) -> Void
    public let onSelectionChange: (NSRange) -> Void
    public let onPrefixConvert: (PrefixConversionResult) -> Void
    public let onSlashTrigger: (String?) -> Void
    public let onSplitBlock: (_ before: [InlineSpan], _ after: [InlineSpan]) -> Void
    public let onMergePrevious: () -> Void
    public let onMoveFocusUp: () -> Void
    public let onMoveFocusDown: () -> Void
    public let onIndentChange: (Int) -> Void
    public let onUndo: () -> Void
    public let onRedo: () -> Void

    public init(
        spans: [InlineSpan],
        placeholder: String = "",
        fontSize: CGFloat = 14,
        fontWeight: NSFont.Weight = .regular,
        theme: NotesThemePalette,
        focusOnAppear: Bool = true,
        initialCaretAtEnd: Bool = true,
        onSpansChange: @escaping ([InlineSpan]) -> Void,
        onSelectionChange: @escaping (NSRange) -> Void,
        onPrefixConvert: @escaping (PrefixConversionResult) -> Void,
        onSlashTrigger: @escaping (String?) -> Void,
        onSplitBlock: @escaping ([InlineSpan], [InlineSpan]) -> Void,
        onMergePrevious: @escaping () -> Void,
        onMoveFocusUp: @escaping () -> Void,
        onMoveFocusDown: @escaping () -> Void,
        onIndentChange: @escaping (Int) -> Void,
        onUndo: @escaping () -> Void,
        onRedo: @escaping () -> Void
    ) {
        self.spans = spans
        self.placeholder = placeholder
        self.fontSize = fontSize
        self.fontWeight = fontWeight
        self.theme = theme
        self.focusOnAppear = focusOnAppear
        self.initialCaretAtEnd = initialCaretAtEnd
        self.onSpansChange = onSpansChange
        self.onSelectionChange = onSelectionChange
        self.onPrefixConvert = onPrefixConvert
        self.onSlashTrigger = onSlashTrigger
        self.onSplitBlock = onSplitBlock
        self.onMergePrevious = onMergePrevious
        self.onMoveFocusUp = onMoveFocusUp
        self.onMoveFocusDown = onMoveFocusDown
        self.onIndentChange = onIndentChange
        self.onUndo = onUndo
        self.onRedo = onRedo
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    public func makeNSView(context: Context) -> BlockNSTextView {
        let textView = BlockNSTextView()
        textView.delegate = context.coordinator
        textView.coordinator = context.coordinator
        textView.drawsBackground = false
        textView.isRichText = true
        textView.allowsUndo = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.insertionPointColor = theme.nsAccentForegroundColor

        let attr = PageEditorPrefixHelper.nsAttributedString(
            from: spans,
            fontSize: fontSize,
            weight: fontWeight,
            theme: theme
        )
        textView.textStorage?.setAttributedString(attr)
        textView.typingAttributes = defaultTypingAttributes()
        textView.placeholderText = placeholder
        textView.placeholderColor = theme.nsFgSubtleColor

        if focusOnAppear {
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
                let pos = initialCaretAtEnd ? (textView.string as NSString).length : 0
                textView.setSelectedRange(NSRange(location: pos, length: 0))
            }
        }
        return textView
    }

    public func updateNSView(_ nsView: BlockNSTextView, context: Context) {
        context.coordinator.parent = self
        nsView.placeholderText = placeholder
        nsView.placeholderColor = theme.nsFgSubtleColor
        nsView.insertionPointColor = theme.nsAccentForegroundColor
        nsView.typingAttributes = defaultTypingAttributes()

        if !context.coordinator.isUpdatingFromUser {
            let currentSpans = PageEditorPrefixHelper.spans(from: nsView.attributedString())
            if currentSpans != spans {
                let selected = nsView.selectedRange()
                let attr = PageEditorPrefixHelper.nsAttributedString(
                    from: spans,
                    fontSize: fontSize,
                    weight: fontWeight,
                    theme: theme
                )
                nsView.textStorage?.setAttributedString(attr)
                let maxLen = (nsView.string as NSString).length
                let clampedLoc = min(selected.location, maxLen)
                let clampedLen = min(selected.length, max(0, maxLen - clampedLoc))
                nsView.setSelectedRange(NSRange(location: clampedLoc, length: clampedLen))
            }
        }
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: BlockNSTextView, context: Context) -> CGSize? {
        let width = max(120, proposal.width ?? 600)
        nsView.textContainer?.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        nsView.layoutManager?.ensureLayout(for: nsView.textContainer!)
        let used = nsView.layoutManager?.usedRect(for: nsView.textContainer!) ?? .zero
        let minHeight = ceil(fontSize * 1.48)
        return CGSize(width: width, height: max(minHeight, ceil(used.height + 2)))
    }

    private func defaultTypingAttributes() -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = fontSize >= 18 ? 3 : 5
        return [
            .font: NSFont.systemFont(ofSize: fontSize, weight: fontWeight),
            .foregroundColor: theme.nsFgOnBgColor,
            .paragraphStyle: paragraph
        ]
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: InlineRichTextView
        var isUpdatingFromUser = false

        init(_ parent: InlineRichTextView) {
            self.parent = parent
        }

        public func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? BlockNSTextView else { return }
            isUpdatingFromUser = true
            defer { isUpdatingFromUser = false }

            let plain = textView.string
            if let prefix = PageEditorPrefixHelper.detectPrefix(in: plain) {
                parent.onSlashTrigger(nil)
                parent.onPrefixConvert(prefix)
                return
            }

            if plain.hasPrefix("/") {
                let query = String(plain.dropFirst())
                parent.onSlashTrigger(query)
            } else {
                parent.onSlashTrigger(nil)
            }

            let updated = PageEditorPrefixHelper.spans(from: textView.attributedString())
            parent.onSpansChange(updated)
            textView.invalidateIntrinsicContentSize()
        }

        public func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.onSelectionChange(textView.selectedRange())
        }

        public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            let nsString = textView.string as NSString
            let sel = textView.selectedRange()

            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                let attr = textView.attributedString()
                let beforeAttr = attr.attributedSubstring(from: NSRange(location: 0, length: sel.location))
                let afterLoc = min(nsString.length, sel.location + sel.length)
                let afterAttr = attr.attributedSubstring(from: NSRange(location: afterLoc, length: nsString.length - afterLoc))
                parent.onSlashTrigger(nil)
                parent.onSplitBlock(
                    PageEditorPrefixHelper.spans(from: beforeAttr),
                    PageEditorPrefixHelper.spans(from: afterAttr)
                )
                return true
            }

            if commandSelector == #selector(NSResponder.deleteBackward(_:)) && sel.location == 0 && sel.length == 0 {
                parent.onMergePrevious()
                return true
            }

            if commandSelector == #selector(NSResponder.moveUp(_:)) && sel.location == 0 {
                parent.onMoveFocusUp()
                return true
            }

            if commandSelector == #selector(NSResponder.moveDown(_:)) && sel.location >= nsString.length {
                parent.onMoveFocusDown()
                return true
            }

            if commandSelector == #selector(NSResponder.insertTab(_:)) {
                parent.onIndentChange(1)
                return true
            }

            if commandSelector == #selector(NSResponder.insertBacktab(_:)) {
                parent.onIndentChange(-1)
                return true
            }

            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                parent.onSlashTrigger(nil)
                return false
            }

            return false
        }
    }
}

public final class BlockNSTextView: NSTextView {
    weak var coordinator: InlineRichTextView.Coordinator?
    var placeholderText: String = ""
    var placeholderColor: NSColor = .secondaryLabelColor

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !placeholderText.isEmpty {
            let font = typingAttributes[.font] as? NSFont ?? NSFont.systemFont(ofSize: 14)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: placeholderColor
            ]
            NSAttributedString(string: placeholderText, attributes: attrs).draw(at: NSPoint(x: 0, y: 0))
        }
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == [.command], let chars = event.charactersIgnoringModifiers?.lowercased() {
            if chars == "z" {
                coordinator?.parent.onUndo()
                return true
            }
        }
        if flags == [.command, .shift], let chars = event.charactersIgnoringModifiers?.lowercased() {
            if chars == "z" {
                coordinator?.parent.onRedo()
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}
