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
        if text.hasPrefix("#### ") {
            return PrefixConversionResult(kind: .heading(level: 4, []), remainder: String(text.dropFirst(5)))
        }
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
        if text.hasPrefix(">>> ") {
            return PrefixConversionResult(kind: .toggle(summary: [], body: []), remainder: String(text.dropFirst(4)))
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
        strikethroughAll: Bool = false,
        useSerifFont: Bool = false,
        italicBase: Bool = false
    ) -> AttributedString {
        let nsAttr = nsAttributedString(
            from: spans,
            fontSize: fontSize,
            weight: weight,
            theme: theme,
            strikethroughAll: strikethroughAll,
            useSerifFont: useSerifFont,
            italicBase: italicBase
        )
        return AttributedString(nsAttr)
    }

    public static func nsAttributedString(
        from spans: [InlineSpan],
        fontSize: CGFloat,
        weight: NSFont.Weight,
        theme: NotesThemePalette,
        strikethroughAll: Bool = false,
        useSerifFont: Bool = false,
        italicBase: Bool = false
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let baseFont: NSFont
        if useSerifFont {
            baseFont = NotesEditorTypography.serifNSFont(size: fontSize, weight: weight, italic: italicBase)
        } else {
            let sys = NSFont.systemFont(ofSize: fontSize, weight: weight)
            baseFont = italicBase ? NSFontManager.shared.convert(sys, toHaveTrait: .italicFontMask) : sys
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = NotesEditorTypography.lineSpacing(for: fontSize)

        for span in spans {
            var font = baseFont
            let fg: NSColor
            var bg: NSColor? = nil

            if span.styles.contains(.code) {
                font = NSFont.monospacedSystemFont(ofSize: max(11, fontSize - 1.5), weight: .regular)
                fg = theme.nsStatusForegroundColor(for: .aqua)
                bg = theme.nsBg2Color
            } else {
                var traits: NSFontTraitMask = []
                if span.styles.contains(.bold) { traits.insert(.boldFontMask) }
                if span.styles.contains(.italic) || italicBase { traits.insert(.italicFontMask) }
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
            let spanStart = result.length
            result.append(NSAttributedString(string: span.text, attributes: attrs))

            // Decorate inline [[wiki links]] for clickability without mutating serialized InlineSpan.linkURL.
            if !span.styles.contains(.code), span.linkURL == nil {
                let wikiMatches = NotesWikiLinkHelper.matches(in: span.text)
                for match in wikiMatches {
                    guard let wikiURL = NotesWikiLinkHelper.internalURL(for: match.target) else { continue }
                    let targetRange = NSRange(
                        location: spanStart + match.utf16Range.location,
                        length: match.utf16Range.length
                    )
                    result.addAttributes([
                        .link: wikiURL,
                        .foregroundColor: theme.nsAccentForegroundColor,
                        .underlineStyle: NSUnderlineStyle.single.rawValue
                    ], range: targetRange)
                }
            }
        }
        return result
    }

    public static func refreshWikiLinkAttributes(
        in storage: NSTextStorage,
        theme: NotesThemePalette,
        strikethroughAll: Bool
    ) {
        let fullLength = storage.length
        guard fullLength > 0 else { return }
        let fullRange = NSRange(location: 0, length: fullLength)
        let normalFg = strikethroughAll ? theme.nsFgMutedColor : theme.nsFgOnBgColor

        // Coalesce contiguous non-code, non-explicit-link ranges so edits across former wiki boundaries still match.
        var eligibleRanges: [(range: NSRange, hasExistingWiki: Bool)] = []
        storage.enumerateAttributes(in: fullRange, options: []) { attrs, range, _ in
            if attrs[styleCodeKey] as? Bool == true || attrs[styleLinkKey] != nil {
                return
            }
            let hasWiki = attrs[.link].flatMap { NotesWikiLinkHelper.wikiTitle(from: $0) } != nil
            if let last = eligibleRanges.last, last.range.location + last.range.length == range.location {
                eligibleRanges[eligibleRanges.count - 1] = (
                    range: NSRange(location: last.range.location, length: last.range.length + range.length),
                    hasExistingWiki: last.hasExistingWiki || hasWiki
                )
            } else {
                eligibleRanges.append((range: range, hasExistingWiki: hasWiki))
            }
        }

        let nsString = storage.string as NSString
        var updates: [(range: NSRange, clearWiki: Bool, wikiMatches: [(NSRange, URL)])] = []
        for item in eligibleRanges {
            let segment = nsString.substring(with: item.range)
            let matches = NotesWikiLinkHelper.matches(in: segment).compactMap { m -> (NSRange, URL)? in
                guard let url = NotesWikiLinkHelper.internalURL(for: m.target) else { return nil }
                return (NSRange(location: item.range.location + m.utf16Range.location, length: m.utf16Range.length), url)
            }
            if item.hasExistingWiki || !matches.isEmpty {
                updates.append((range: item.range, clearWiki: item.hasExistingWiki, wikiMatches: matches))
            }
        }

        guard !updates.isEmpty else { return }
        storage.beginEditing()
        for item in updates {
            if item.clearWiki {
                storage.removeAttribute(.link, range: item.range)
                storage.removeAttribute(.underlineStyle, range: item.range)
                storage.addAttribute(.foregroundColor, value: normalFg, range: item.range)
            }
            for (matchRange, url) in item.wikiMatches {
                storage.addAttributes([
                    .link: url,
                    .foregroundColor: theme.nsAccentForegroundColor,
                    .underlineStyle: NSUnderlineStyle.single.rawValue
                ], range: matchRange)
            }
        }
        storage.endEditing()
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

public enum BlockCaretTarget: Equatable, Sendable {
    case start
    case end
    case offset(Int)
    case visualLine(fromTop: Bool, x: CGFloat)
}

/// Auto-sizing AppKit TextKit 1 NSTextView for seamless rich-text block editing with zero visible Markdown.
public struct InlineRichTextView: NSViewRepresentable {
    public let spans: [InlineSpan]
    public let placeholder: String
    public let fontSize: CGFloat
    public let fontWeight: NSFont.Weight
    public let strikethroughAll: Bool
    public let useSerifFont: Bool
    public let italicBase: Bool
    public let theme: NotesThemePalette
    public let isFocused: Bool
    public let focusRequestToken: UInt64
    public let focusCaretTarget: BlockCaretTarget
    public let isSlashMenuActive: Bool
    public let isWikiMenuActive: Bool
    public let preserveSelectionWhenUnfocused: Bool
    public let onDidFocus: () -> Void
    public let onShiftClickBlock: () -> Void
    public let onSpansChange: ([InlineSpan]) -> Void
    public let onSelectionChange: (NSRange) -> Void
    public let onPrefixConvert: (PrefixConversionResult) -> Void
    public let onSlashTrigger: (String?) -> Void
    public let onWikiTrigger: ((NotesWikiLinkHelper.WikiLinkAutocompleteMatch?) -> Void)?
    public let onSplitBlock: (_ before: [InlineSpan], _ after: [InlineSpan]) -> Void
    public let onMergePrevious: () -> Void
    public let onMoveFocusUp: (_ preferredX: CGFloat) -> Void
    public let onMoveFocusDown: (_ preferredX: CGFloat) -> Void
    public let onMoveFocusLeft: () -> Void
    public let onMoveFocusRight: () -> Void
    public let onIndentChange: (Int) -> Void
    public let onPasteImages: ([PastedImageSource]) -> Void
    public let onOpenWikiLink: ((String) -> Void)?
    public let onUndo: () -> Void
    public let onRedo: () -> Void

    public init(
        spans: [InlineSpan],
        placeholder: String = "",
        fontSize: CGFloat = 15,
        fontWeight: NSFont.Weight = .regular,
        strikethroughAll: Bool = false,
        useSerifFont: Bool = false,
        italicBase: Bool = false,
        theme: NotesThemePalette,
        isFocused: Bool = false,
        focusRequestToken: UInt64 = 0,
        focusCaretTarget: BlockCaretTarget = .end,
        isSlashMenuActive: Bool = false,
        isWikiMenuActive: Bool = false,
        preserveSelectionWhenUnfocused: Bool = false,
        onDidFocus: @escaping () -> Void = {},
        onShiftClickBlock: @escaping () -> Void = {},
        onSpansChange: @escaping ([InlineSpan]) -> Void,
        onSelectionChange: @escaping (NSRange) -> Void,
        onPrefixConvert: @escaping (PrefixConversionResult) -> Void,
        onSlashTrigger: @escaping (String?) -> Void,
        onWikiTrigger: ((NotesWikiLinkHelper.WikiLinkAutocompleteMatch?) -> Void)? = nil,
        onSplitBlock: @escaping ([InlineSpan], [InlineSpan]) -> Void,
        onMergePrevious: @escaping () -> Void,
        onMoveFocusUp: @escaping (CGFloat) -> Void,
        onMoveFocusDown: @escaping (CGFloat) -> Void,
        onMoveFocusLeft: @escaping () -> Void = {},
        onMoveFocusRight: @escaping () -> Void = {},
        onIndentChange: @escaping (Int) -> Void,
        onPasteImages: @escaping ([PastedImageSource]) -> Void = { _ in },
        onOpenWikiLink: ((String) -> Void)? = nil,
        onUndo: @escaping () -> Void,
        onRedo: @escaping () -> Void
    ) {
        self.spans = spans
        self.placeholder = placeholder
        self.fontSize = fontSize
        self.fontWeight = fontWeight
        self.strikethroughAll = strikethroughAll
        self.useSerifFont = useSerifFont
        self.italicBase = italicBase
        self.theme = theme
        self.isFocused = isFocused
        self.focusRequestToken = focusRequestToken
        self.focusCaretTarget = focusCaretTarget
        self.isSlashMenuActive = isSlashMenuActive
        self.isWikiMenuActive = isWikiMenuActive
        self.preserveSelectionWhenUnfocused = preserveSelectionWhenUnfocused
        self.onDidFocus = onDidFocus
        self.onShiftClickBlock = onShiftClickBlock
        self.onSpansChange = onSpansChange
        self.onSelectionChange = onSelectionChange
        self.onPrefixConvert = onPrefixConvert
        self.onSlashTrigger = onSlashTrigger
        self.onWikiTrigger = onWikiTrigger
        self.onSplitBlock = onSplitBlock
        self.onMergePrevious = onMergePrevious
        self.onMoveFocusUp = onMoveFocusUp
        self.onMoveFocusDown = onMoveFocusDown
        self.onMoveFocusLeft = onMoveFocusLeft
        self.onMoveFocusRight = onMoveFocusRight
        self.onIndentChange = onIndentChange
        self.onPasteImages = onPasteImages
        self.onOpenWikiLink = onOpenWikiLink
        self.onUndo = onUndo
        self.onRedo = onRedo
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    public func makeNSView(context: Context) -> BlockNSTextView {
        let textView = BlockNSTextView.makeTextKit1()
        textView.delegate = context.coordinator
        textView.coordinator = context.coordinator
        textView.baseFontSize = fontSize
        textView.insertionPointColor = theme.nsAccentForegroundColor
        textView.selectedTextAttributes = [
            .backgroundColor: theme.nsSelectionBgColor,
            .foregroundColor: theme.nsFgOnSelectionColor
        ]
        textView.linkTextAttributes = [
            .foregroundColor: theme.nsAccentForegroundColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand
        ]

        let attr = PageEditorPrefixHelper.nsAttributedString(
            from: spans,
            fontSize: fontSize,
            weight: fontWeight,
            theme: theme,
            strikethroughAll: strikethroughAll,
            useSerifFont: useSerifFont,
            italicBase: italicBase
        )
        textView.textStorage?.setAttributedString(attr)
        textView.typingAttributes = defaultTypingAttributes()
        textView.placeholderText = placeholder
        textView.placeholderColor = theme.nsFgSubtleColor

        let coord = context.coordinator
        coord.lastAppliedSpans = spans
        coord.lastFontSize = fontSize
        coord.lastFontWeight = fontWeight
        coord.lastStrikethroughAll = strikethroughAll
        coord.lastUseSerifFont = useSerifFont
        coord.lastItalicBase = italicBase
        coord.lastThemeID = theme.id

        if isFocused && focusRequestToken != 0 {
            coord.lastHandledFocusToken = focusRequestToken
            let token = focusRequestToken
            let target = focusCaretTarget
            DispatchQueue.main.async { [weak textView, weak coord] in
                guard let textView, let coord,
                      coord.lastHandledFocusToken == token,
                      let window = textView.window else { return }
                if window.firstResponder !== textView {
                    window.makeFirstResponder(textView)
                }
                textView.applyCaretTarget(target)
                textView.scrollRangeToVisible(textView.selectedRange())
            }
        }
        return textView
    }

    public func updateNSView(_ nsView: BlockNSTextView, context: Context) {
        let coord = context.coordinator
        coord.parent = self
        nsView.baseFontSize = fontSize

        let placeholderChanged = (nsView.placeholderText != placeholder)
        nsView.placeholderText = placeholder
        nsView.placeholderColor = theme.nsFgSubtleColor
        nsView.insertionPointColor = theme.nsAccentForegroundColor
        nsView.selectedTextAttributes = [
            .backgroundColor: theme.nsSelectionBgColor,
            .foregroundColor: theme.nsFgOnSelectionColor
        ]
        nsView.linkTextAttributes = [
            .foregroundColor: theme.nsAccentForegroundColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand
        ]

        let styleChanged = (coord.lastFontSize != fontSize)
            || (coord.lastFontWeight != fontWeight)
            || (coord.lastStrikethroughAll != strikethroughAll)
            || (coord.lastUseSerifFont != useSerifFont)
            || (coord.lastItalicBase != italicBase)
            || (coord.lastThemeID != theme.id)
        let spansChangedExternally = (coord.lastAppliedSpans != spans)

        if (styleChanged || spansChangedExternally) && !nsView.hasMarkedText() {
            let selected = nsView.selectedRange()
            let attr = PageEditorPrefixHelper.nsAttributedString(
                from: spans,
                fontSize: fontSize,
                weight: fontWeight,
                theme: theme,
                strikethroughAll: strikethroughAll,
                useSerifFont: useSerifFont,
                italicBase: italicBase
            )
            nsView.textStorage?.setAttributedString(attr)
            nsView.typingAttributes = defaultTypingAttributes()
            let maxLen = (nsView.string as NSString).length
            let clampedLoc = min(selected.location, maxLen)
            let clampedLen = min(selected.length, max(0, maxLen - clampedLoc))
            if nsView.window?.firstResponder === nsView || preserveSelectionWhenUnfocused {
                nsView.setSelectedRange(NSRange(location: clampedLoc, length: clampedLen))
            }
            coord.lastAppliedSpans = spans
            coord.lastFontSize = fontSize
            coord.lastFontWeight = fontWeight
            coord.lastStrikethroughAll = strikethroughAll
            coord.lastUseSerifFont = useSerifFont
            coord.lastItalicBase = italicBase
            coord.lastThemeID = theme.id
            nsView.syncTextContainerWidth()
            nsView.invalidateIntrinsicContentSize()
            nsView.needsDisplay = true
        } else if placeholderChanged && nsView.string.isEmpty {
            nsView.typingAttributes = defaultTypingAttributes()
            nsView.needsDisplay = true
        }

        if isFocused && focusRequestToken != 0 && coord.lastHandledFocusToken != focusRequestToken {
            coord.lastHandledFocusToken = focusRequestToken
            let token = focusRequestToken
            let target = focusCaretTarget
            DispatchQueue.main.async { [weak nsView, weak coord] in
                guard let nsView, let coord,
                      coord.lastHandledFocusToken == token,
                      let window = nsView.window else { return }
                if window.firstResponder !== nsView {
                    window.makeFirstResponder(nsView)
                }
                nsView.applyCaretTarget(target)
                nsView.scrollRangeToVisible(nsView.selectedRange())
            }
        } else if !isFocused && !preserveSelectionWhenUnfocused && nsView.selectedRange().length > 0 {
            let loc = nsView.selectedRange().location
            nsView.setSelectedRange(NSRange(location: loc, length: 0))
        }
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: BlockNSTextView, context: Context) -> CGSize? {
        let width: CGFloat
        if let proposedWidth = proposal.width, proposedWidth.isFinite, proposedWidth > 0 {
            width = max(120, proposedWidth)
        } else if nsView.bounds.width > 1 {
            width = nsView.bounds.width
        } else {
            width = 600
        }
        let height = nsView.measuredHeight(forWidth: width)
        return CGSize(width: width, height: height)
    }

    func defaultTypingAttributes() -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = NotesEditorTypography.lineSpacing(for: fontSize)
        let font: NSFont
        if useSerifFont {
            font = NotesEditorTypography.serifNSFont(size: fontSize, weight: fontWeight, italic: italicBase)
        } else {
            let sys = NSFont.systemFont(ofSize: fontSize, weight: fontWeight)
            font = italicBase ? NSFontManager.shared.convert(sys, toHaveTrait: .italicFontMask) : sys
        }
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: strikethroughAll ? theme.nsFgMutedColor : theme.nsFgOnBgColor,
            .paragraphStyle: paragraph
        ]
        if strikethroughAll {
            attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        return attrs
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: InlineRichTextView
        var lastAppliedSpans: [InlineSpan]?
        var lastFontSize: CGFloat = 0
        var lastFontWeight: NSFont.Weight = .regular
        var lastStrikethroughAll: Bool = false
        var lastUseSerifFont: Bool = false
        var lastItalicBase: Bool = false
        var lastThemeID: String = ""
        var lastHandledFocusToken: UInt64 = 0

        init(_ parent: InlineRichTextView) {
            self.parent = parent
        }

        func handleDidBecomeFirstResponder(on textView: BlockNSTextView) {
            if !parent.isFocused {
                parent.onDidFocus()
            }
            parent.onSelectionChange(textView.selectedRange())
        }

        func handleDidResignFirstResponder(on textView: BlockNSTextView) {
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let self, let textView else { return }
                guard textView.window?.firstResponder !== textView else { return }
                guard !self.parent.preserveSelectionWhenUnfocused else { return }
                if textView.selectedRange().length > 0 {
                    let loc = textView.selectedRange().location
                    textView.setSelectedRange(NSRange(location: loc, length: 0))
                }
                if self.parent.isFocused {
                    self.parent.onSelectionChange(NSRange(location: textView.selectedRange().location, length: 0))
                }
            }
        }

        func ensureValidTypingAttributes(on textView: BlockNSTextView) {
            if textView.string.isEmpty || textView.typingAttributes[.font] == nil || textView.typingAttributes[.paragraphStyle] == nil {
                textView.typingAttributes = parent.defaultTypingAttributes()
            }
        }

        public func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? BlockNSTextView else { return }
            textView.syncTextContainerWidth()
            textView.invalidateIntrinsicContentSize()

            // Never interfere mid-composition (e.g. accented dead keys or IME).
            if textView.hasMarkedText() {
                return
            }

            if textView.string.isEmpty {
                textView.typingAttributes = parent.defaultTypingAttributes()
                textView.needsDisplay = true
            }

            let plain = textView.string
            if let prefix = PageEditorPrefixHelper.detectPrefix(in: plain) {
                parent.onSlashTrigger(nil)
                parent.onPrefixConvert(prefix)
                return
            }

            if plain.hasPrefix("/") {
                let query = String(plain.dropFirst())
                parent.onSlashTrigger(query)
                parent.onWikiTrigger?(nil)
            } else {
                parent.onSlashTrigger(nil)
                let wikiMatch = NotesWikiLinkHelper.activeAutocomplete(
                    in: plain,
                    caretUTF16: textView.selectedRange().location
                )
                parent.onWikiTrigger?(wikiMatch)
            }

            if let storage = textView.textStorage {
                PageEditorPrefixHelper.refreshWikiLinkAttributes(
                    in: storage,
                    theme: parent.theme,
                    strikethroughAll: parent.strikethroughAll
                )
            }

            // Prevent transient wiki-link attributes from bleeding into newly typed characters after `]]`.
            if let linkAttr = textView.typingAttributes[.link],
               NotesWikiLinkHelper.wikiTitle(from: linkAttr) != nil {
                var cleanTyping = textView.typingAttributes
                cleanTyping.removeValue(forKey: .link)
                cleanTyping.removeValue(forKey: .underlineStyle)
                cleanTyping[.foregroundColor] = parent.strikethroughAll
                    ? parent.theme.nsFgMutedColor
                    : parent.theme.nsFgOnBgColor
                textView.typingAttributes = cleanTyping
            }

            let updated = PageEditorPrefixHelper.spans(from: textView.attributedString())
            lastAppliedSpans = updated
            parent.onSpansChange(updated)
        }

        public func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            if !textView.hasMarkedText(),
               let linkAttr = textView.typingAttributes[.link],
               NotesWikiLinkHelper.wikiTitle(from: linkAttr) != nil {
                var cleanTyping = textView.typingAttributes
                cleanTyping.removeValue(forKey: .link)
                cleanTyping.removeValue(forKey: .underlineStyle)
                cleanTyping[.foregroundColor] = parent.strikethroughAll
                    ? parent.theme.nsFgMutedColor
                    : parent.theme.nsFgOnBgColor
                textView.typingAttributes = cleanTyping
            }
            if textView.window?.firstResponder === textView || parent.isFocused {
                parent.onSelectionChange(textView.selectedRange())
                if !textView.string.hasPrefix("/") {
                    let wikiMatch = NotesWikiLinkHelper.activeAutocomplete(
                        in: textView.string,
                        caretUTF16: textView.selectedRange().location
                    )
                    parent.onWikiTrigger?(wikiMatch)
                }
            }
        }

        public func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let wikiTitle = NotesWikiLinkHelper.wikiTitle(from: link) {
                parent.onOpenWikiLink?(wikiTitle)
                return true
            }
            if let url = link as? URL {
                NSWorkspace.shared.open(url)
                return true
            }
            if let str = link as? String, let url = URL(string: str) {
                NSWorkspace.shared.open(url)
                return true
            }
            return false
        }

        public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            // Preserve active IME / dead-key composition completely.
            if textView.hasMarkedText() {
                return false
            }

            let nsString = textView.string as NSString
            let sel = textView.selectedRange()

            if commandSelector == #selector(NSResponder.insertLineBreak(_:)) {
                textView.insertNewlineIgnoringFieldEditor(nil)
                return true
            }

            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                    textView.insertNewlineIgnoringFieldEditor(nil)
                    return true
                }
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

            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                if parent.isSlashMenuActive || parent.isWikiMenuActive {
                    parent.onSlashTrigger(nil)
                    parent.onWikiTrigger?(nil)
                    return true
                }
            }

            if commandSelector == #selector(NSResponder.moveUp(_:)) {
                if parent.isSlashMenuActive || parent.isWikiMenuActive {
                    parent.onMoveFocusUp(0)
                    return true
                }
                if let blockTV = textView as? BlockNSTextView, blockTV.isCaretOnFirstVisualLine() {
                    parent.onMoveFocusUp(blockTV.caretVisualRect().minX)
                    return true
                }
            }

            if commandSelector == #selector(NSResponder.moveDown(_:)) {
                if parent.isSlashMenuActive || parent.isWikiMenuActive {
                    parent.onMoveFocusDown(0)
                    return true
                }
                if let blockTV = textView as? BlockNSTextView, blockTV.isCaretOnLastVisualLine() {
                    parent.onMoveFocusDown(blockTV.caretVisualRect().minX)
                    return true
                }
            }

            if commandSelector == #selector(NSResponder.moveLeft(_:)) && sel.location == 0 && sel.length == 0 {
                parent.onMoveFocusLeft()
                return true
            }

            if commandSelector == #selector(NSResponder.moveRight(_:)) && sel.location >= nsString.length && sel.length == 0 {
                parent.onMoveFocusRight()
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
                if parent.isSlashMenuActive {
                    parent.onSlashTrigger(nil)
                    return true
                }
                return false
            }

            return false
        }
    }
}

public final class BlockNSTextView: NSTextView {
    weak var coordinator: InlineRichTextView.Coordinator?
    public var baseFontSize: CGFloat = 14
    var placeholderText: String = ""
    var placeholderColor: NSColor = .secondaryLabelColor
    private var isMeasuringLayout: Bool = false

    public static func makeTextKit1() -> BlockNSTextView {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)

        let textView = BlockNSTextView(frame: .zero, textContainer: container)
        textView.drawsBackground = false
        textView.isRichText = true
        textView.importsGraphics = false
        textView.allowsUndo = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.textContainerInset = .zero
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = []
        return textView
    }

    public func syncTextContainerWidth() {
        guard !isMeasuringLayout, let tc = textContainer, bounds.width > 1 else { return }
        let targetWidth = bounds.width
        if abs(tc.containerSize.width - targetWidth) > 0.25 || tc.containerSize.height < 1_000_000 {
            tc.containerSize = NSSize(width: targetWidth, height: CGFloat.greatestFiniteMagnitude)
            layoutManager?.ensureLayout(for: tc)
        }
    }

    public func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        let minHeight = ceil(baseFontSize * 1.60)
        guard let tc = textContainer, let lm = layoutManager else {
            return minHeight
        }
        let safeWidth = max(1, width)
        let restoreWidth = bounds.width > 1 ? bounds.width : safeWidth
        isMeasuringLayout = true
        defer {
            if abs(tc.containerSize.width - restoreWidth) > 0.25 {
                tc.containerSize = NSSize(width: restoreWidth, height: CGFloat.greatestFiniteMagnitude)
                lm.ensureLayout(for: tc)
            }
            isMeasuringLayout = false
        }
        if abs(tc.containerSize.width - safeWidth) > 0.25 || tc.containerSize.height < 1_000_000 {
            tc.containerSize = NSSize(width: safeWidth, height: CGFloat.greatestFiniteMagnitude)
        }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let extra = lm.extraLineFragmentRect
        let contentMaxY = max(used.maxY, extra.isEmpty ? 0 : extra.maxY)
        return max(minHeight, ceil(contentMaxY + textContainerInset.height * 2 + 2))
    }

    public override var intrinsicContentSize: NSSize {
        let width = bounds.width > 1 ? bounds.width : 600
        return NSSize(width: NSView.noIntrinsicMetric, height: measuredHeight(forWidth: width))
    }

    public override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - frame.size.width) > 0.25
        super.setFrameSize(newSize)
        guard !isMeasuringLayout else { return }
        syncTextContainerWidth()
        if widthChanged && newSize.width > 1 {
            let needed = measuredHeight(forWidth: newSize.width)
            if abs(needed - newSize.height) > 0.5 {
                invalidateIntrinsicContentSize()
            }
        }
    }

    public override func layout() {
        super.layout()
        syncTextContainerWidth()
    }

    public override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            coordinator?.handleDidBecomeFirstResponder(on: self)
        }
        return accepted
    }

    public override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            coordinator?.handleDidResignFirstResponder(on: self)
        }
        return resigned
    }

    public override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.shift), window?.firstResponder !== self {
            coordinator?.parent.onShiftClickBlock()
            return
        }
        super.mouseDown(with: event)
    }

    public override func paste(_ sender: Any?) {
        let images = NotesImagePasteboard.extractImages()
        if !images.isEmpty {
            coordinator?.parent.onPasteImages(images)
            return
        }
        guard let raw = NSPasteboard.general.string(forType: .string) else {
            super.pasteAsPlainText(sender)
            return
        }
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        coordinator?.ensureValidTypingAttributes(on: self)
        insertText(normalized, replacementRange: selectedRange())
    }

    public func caretVisualRect() -> NSRect {
        guard let lm = layoutManager, let tc = textContainer else { return .zero }
        syncTextContainerWidth()
        lm.ensureLayout(for: tc)
        let ns = string as NSString
        let loc = max(0, min(selectedRange().location, ns.length))
        if ns.length == 0 {
            return lm.extraLineFragmentRect
        }
        if loc == ns.length, !lm.extraLineFragmentRect.isEmpty {
            return NSRect(x: lm.extraLineFragmentRect.minX, y: lm.extraLineFragmentRect.minY, width: 1, height: lm.extraLineFragmentRect.height)
        }
        if loc == ns.length {
            let lastGlyph = lm.glyphIndexForCharacter(at: ns.length - 1)
            let lineRect = lm.lineFragmentRect(forGlyphAt: lastGlyph, effectiveRange: nil)
            let glyphBounds = lm.boundingRect(forGlyphRange: NSRange(location: lastGlyph, length: 1), in: tc)
            return NSRect(x: glyphBounds.maxX, y: lineRect.minY, width: 1, height: lineRect.height)
        }
        let glyphIdx = lm.glyphIndexForCharacter(at: loc)
        let lineRect = lm.lineFragmentRect(forGlyphAt: glyphIdx, effectiveRange: nil)
        let glyphLoc = lm.location(forGlyphAt: glyphIdx)
        return NSRect(x: lineRect.minX + glyphLoc.x, y: lineRect.minY, width: 1, height: lineRect.height)
    }

    public func isCaretOnFirstVisualLine() -> Bool {
        let sel = selectedRange()
        guard sel.length == 0 else { return false }
        let len = (string as NSString).length
        guard len > 0 else { return true }
        guard let lm = layoutManager, let tc = textContainer else { return sel.location == 0 }
        syncTextContainerWidth()
        lm.ensureLayout(for: tc)
        let firstLineRect = lm.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        return abs(caretVisualRect().minY - firstLineRect.minY) <= 1.5
    }

    public func isCaretOnLastVisualLine() -> Bool {
        let sel = selectedRange()
        guard sel.length == 0 else { return false }
        let len = (string as NSString).length
        guard len > 0 else { return true }
        guard let lm = layoutManager, let tc = textContainer else { return sel.location >= len }
        syncTextContainerWidth()
        lm.ensureLayout(for: tc)
        let extra = lm.extraLineFragmentRect
        let lastLineMinY: CGFloat
        if !extra.isEmpty {
            lastLineMinY = extra.minY
        } else {
            let totalGlyphs = lm.numberOfGlyphs
            guard totalGlyphs > 0 else { return true }
            lastLineMinY = lm.lineFragmentRect(forGlyphAt: totalGlyphs - 1, effectiveRange: nil).minY
        }
        return abs(caretVisualRect().minY - lastLineMinY) <= 1.5
    }

    public func characterOffset(onFirstLine: Bool, preferredX: CGFloat) -> Int {
        let ns = string as NSString
        guard ns.length > 0, let lm = layoutManager, let tc = textContainer else { return 0 }
        syncTextContainerWidth()
        lm.ensureLayout(for: tc)
        let targetRect: NSRect
        if onFirstLine {
            targetRect = lm.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        } else if !lm.extraLineFragmentRect.isEmpty {
            return ns.length
        } else {
            let totalGlyphs = lm.numberOfGlyphs
            guard totalGlyphs > 0 else { return 0 }
            targetRect = lm.lineFragmentRect(forGlyphAt: totalGlyphs - 1, effectiveRange: nil)
        }
        let clampedX = max(targetRect.minX, min(preferredX, targetRect.maxX))
        let point = NSPoint(x: clampedX, y: targetRect.midY)
        return min(ns.length, characterIndexForInsertion(at: point))
    }

    public func applyCaretTarget(_ target: BlockCaretTarget) {
        let len = (string as NSString).length
        let pos: Int
        switch target {
        case .start:
            pos = 0
        case .end:
            pos = len
        case let .offset(raw):
            pos = max(0, min(raw, len))
        case let .visualLine(fromTop, x):
            pos = characterOffset(onFirstLine: fromTop, preferredX: x)
        }
        setSelectedRange(NSRange(location: pos, length: 0))
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !placeholderText.isEmpty {
            let font = typingAttributes[.font] as? NSFont ?? NSFont.systemFont(ofSize: baseFontSize)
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
