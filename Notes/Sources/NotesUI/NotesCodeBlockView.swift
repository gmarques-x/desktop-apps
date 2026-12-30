import AppKit
import NotesCore
import SwiftUI

public struct NotesCodeBlockView: View {
    public let blockID: UUID
    public let language: String
    public let code: String
    public let fontSize: CGFloat
    public let theme: NotesThemePalette
    public let onUpdate: (_ language: String, _ code: String, _ coalesceKey: String?) -> Void

    @NotesViewState private var copiedRecently: Bool = false
    @NotesViewState private var isCollapsed: Bool = false

    private static let collapseLineThreshold = 22
    private static let collapsedPreviewLines = 12

    public init(
        blockID: UUID,
        language: String,
        code: String,
        fontSize: CGFloat,
        theme: NotesThemePalette,
        onUpdate: @escaping (_ language: String, _ code: String, _ coalesceKey: String?) -> Void
    ) {
        self.blockID = blockID
        self.language = language
        self.code = code
        self.fontSize = fontSize
        self.theme = theme
        self.onUpdate = onUpdate
    }

    private var lineCount: Int {
        max(1, code.components(separatedBy: "\n").count)
    }

    private var isCollapsible: Bool {
        lineCount > Self.collapseLineThreshold
    }

    private var displayedHeight: CGFloat {
        let lineH = ceil(fontSize * 1.48)
        let lines = (isCollapsible && isCollapsed) ? Self.collapsedPreviewLines : lineCount
        return max(52, CGFloat(lines) * lineH + 20)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar

            NotesHighlightedCodeTextView(
                code: code,
                languageTag: language,
                fontSize: fontSize,
                theme: theme,
                onCodeChange: { newCode in
                    onUpdate(language, newCode, "code-\(blockID)")
                }
            )
            .frame(height: displayedHeight)
            .clipped()

            if isCollapsible && isCollapsed {
                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        isCollapsed = false
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Show all \(lineCount) lines")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(theme.accentForegroundColor)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(theme.bg2Color.opacity(0.45))
                }
                .buttonStyle(.plain)
                .overlay(alignment: .top) {
                    DotfilesDivider(theme: theme, subtle: true)
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .fill(theme.surfaceRaisedColor)
        )
        .clipShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                .allowsHitTesting(false)
        )
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(NotesCodeLanguage.pickerPresets) { preset in
                    Button {
                        onUpdate(preset.fenceTag, code, nil)
                    } label: {
                        if NotesCodeLanguage.resolve(fenceTag: language) == preset {
                            Label(preset.displayName, systemImage: "checkmark")
                        } else {
                            Text(preset.displayName)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(theme.accentForegroundColor)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(theme.fgSubtleColor)
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(theme.bg1Color.opacity(0.75))
                )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Choose syntax language")

            TextField("language", text: Binding(
                get: { language },
                set: { onUpdate($0, code, "code-lang-\(blockID)") }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 11, weight: .medium).monospaced())
            .foregroundStyle(theme.fgMutedColor)
            .frame(width: 110)

            Text("\(lineCount) \(lineCount == 1 ? "line" : "lines")")
                .font(.system(size: 10.5, weight: .regular).monospacedDigit())
                .foregroundStyle(theme.fgSubtleColor)

            Spacer()

            if isCollapsible {
                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        isCollapsed.toggle()
                    }
                } label: {
                    Label(isCollapsed ? "Expand" : "Collapse", systemImage: isCollapsed ? "chevron.down" : "chevron.up")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.fgMutedColor)
                }
                .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 4))
            }

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(code, forType: .string)
                copiedRecently = true
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(1500))
                    copiedRecently = false
                }
            } label: {
                Label(
                    copiedRecently ? "Copied" : "Copy",
                    systemImage: copiedRecently ? "checkmark" : "doc.on.doc"
                )
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(copiedRecently ? theme.statusForegroundColor(for: .green) : theme.fgMutedColor)
            }
            .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 4))
            .accessibilityLabel(copiedRecently ? "Copied code to clipboard" : "Copy code")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(theme.cardTableHeaderBgColor)
        .overlay(alignment: .bottom) {
            DotfilesDivider(theme: theme, subtle: true)
                .allowsHitTesting(false)
        }
    }

    public static func highlightedNSAttributedString(
        code: String,
        languageTag: String,
        fontSize: CGFloat,
        theme: NotesThemePalette
    ) -> NSAttributedString {
        let baseFont = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = max(2, round(fontSize * 0.28))

        let result = NSMutableAttributedString(
            string: code,
            attributes: [
                .font: baseFont,
                .foregroundColor: theme.nsFgOnBg1Color,
                .paragraphStyle: paragraph
            ]
        )

        let spans = NotesCodeHighlighter.highlight(code: code, languageTag: languageTag)
        let totalLen = result.length
        for span in spans {
            guard span.range.location >= 0,
                  span.range.location + span.range.length <= totalLen else {
                continue
            }
            let color = nsColor(for: span.kind, in: theme)
            result.addAttribute(.foregroundColor, value: color, range: span.range)
            if span.kind == .keyword || span.kind == .heading {
                result.addAttribute(
                    .font,
                    value: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .semibold),
                    range: span.range
                )
            }
        }
        return result
    }

    public static func highlightedAttributedString(
        code: String,
        languageTag: String,
        fontSize: CGFloat,
        theme: NotesThemePalette
    ) -> AttributedString {
        AttributedString(
            highlightedNSAttributedString(
                code: code,
                languageTag: languageTag,
                fontSize: fontSize,
                theme: theme
            )
        )
    }

    private static func nsColor(for kind: NotesCodeTokenKind, in theme: NotesThemePalette) -> NSColor {
        switch kind {
        case .keyword: return theme.nsStatusForegroundColor(for: .purple)
        case .string: return theme.nsStatusForegroundColor(for: .green)
        case .comment: return theme.nsFgSubtleColor
        case .number: return theme.nsStatusForegroundColor(for: .orange)
        case .type: return theme.nsStatusForegroundColor(for: .yellow)
        case .function: return theme.nsStatusForegroundColor(for: .blue)
        case .property: return theme.nsStatusForegroundColor(for: .aqua)
        case .preprocessor: return theme.nsStatusForegroundColor(for: .red)
        case .heading: return theme.nsAccentForegroundColor
        case .tag: return theme.nsStatusForegroundColor(for: .blue)
        }
    }
}

// MARK: - Live Syntax-Highlighted AppKit Code Editor

private struct NotesHighlightedCodeTextView: NSViewRepresentable {
    let code: String
    let languageTag: String
    let fontSize: CGFloat
    let theme: NotesThemePalette
    let onCodeChange: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textView = NSTextView()
        textView.isRichText = false
        textView.importsGraphics = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.isHorizontallyResizable = true
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.delegate = context.coordinator

        scrollView.documentView = textView
        applyHighlight(to: textView, coordinator: context.coordinator, forceTextSync: true)
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = nsView.documentView as? NSTextView else { return }
        let styleChanged = context.coordinator.lastLanguageTag != languageTag
            || context.coordinator.lastFontSize != fontSize
            || context.coordinator.lastThemeID != theme.id
        let textChanged = textView.string != code
        if textChanged || styleChanged {
            applyHighlight(to: textView, coordinator: context.coordinator, forceTextSync: textChanged)
        }
    }

    private func applyHighlight(to textView: NSTextView, coordinator: Coordinator, forceTextSync: Bool) {
        let selected = textView.selectedRange()
        coordinator.isApplyingAttributes = true
        defer { coordinator.isApplyingAttributes = false }

        let attr = NotesCodeBlockView.highlightedNSAttributedString(
            code: forceTextSync ? code : textView.string,
            languageTag: languageTag,
            fontSize: fontSize,
            theme: theme
        )
        textView.textStorage?.setAttributedString(attr)
        textView.insertionPointColor = theme.nsAccentForegroundColor
        textView.selectedTextAttributes = [
            .backgroundColor: theme.nsSelectionBgColor,
            .foregroundColor: theme.nsFgOnSelectionColor
        ]
        textView.typingAttributes = [
            .font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
            .foregroundColor: theme.nsFgOnBg1Color
        ]

        let maxLen = (textView.string as NSString).length
        let clampedLoc = min(selected.location, maxLen)
        let clampedLen = min(selected.length, max(0, maxLen - clampedLoc))
        if textView.window?.firstResponder === textView {
            textView.setSelectedRange(NSRange(location: clampedLoc, length: clampedLen))
        }

        coordinator.lastLanguageTag = languageTag
        coordinator.lastFontSize = fontSize
        coordinator.lastThemeID = theme.id
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NotesHighlightedCodeTextView
        var isApplyingAttributes: Bool = false
        var lastLanguageTag: String = ""
        var lastFontSize: CGFloat = 0
        var lastThemeID: String = ""

        init(parent: NotesHighlightedCodeTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isApplyingAttributes,
                  let textView = notification.object as? NSTextView,
                  !textView.hasMarkedText() else {
                return
            }
            let updated = textView.string
            parent.applyHighlight(to: textView, coordinator: self, forceTextSync: false)
            parent.onCodeChange(updated)
        }
    }
}
