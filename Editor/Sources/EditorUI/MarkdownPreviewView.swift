import AppKit
import EditorCore
import SwiftUI

public struct MarkdownPreviewStyleResolver: Sendable {
    public let theme: EditorThemePalette

    public init(theme: EditorThemePalette) {
        self.theme = theme
    }

    private var extremeInkSRGB: SRGBColor {
        theme.isDark ? .white : .black
    }

    public var bodyFgSRGB: SRGBColor { theme.fgOnBgSRGB }
    public var headingFgSRGB: SRGBColor { theme.fgOnBgSRGB }
    public var inlineCodeBgSRGB: SRGBColor { theme.bg2SRGB }
    public var inlineCodeFgSRGB: SRGBColor { theme.fgOnBg2SRGB }
    public var linkFgSRGB: SRGBColor { theme.statusForegroundSRGB(for: .blue) }
    public var linkOnInlineCodeFgSRGB: SRGBColor {
        DotfilesContrast.ensureMinContrast(
            linkFgSRGB,
            against: [inlineCodeBgSRGB],
            blendingToward: extremeInkSRGB
        )
    }
    public var tableHeaderBgSRGB: SRGBColor { theme.bg1SRGB }
    public var tableHeaderFgSRGB: SRGBColor { theme.fgOnBg1SRGB }
    public var blockquoteBgSRGB: SRGBColor {
        theme.bg1SRGB.composited(over: theme.bgSRGB, alpha: 0.55)
    }
    public var blockquoteFgSRGB: SRGBColor {
        DotfilesContrast.ensureMinContrast(
            theme.fgMutedSRGB,
            against: [theme.bgSRGB, theme.bg1SRGB, blockquoteBgSRGB],
            blendingToward: extremeInkSRGB
        )
    }

    public var bodyFgColor: Color { bodyFgSRGB.swiftUIColor }
    public var headingFgColor: Color { headingFgSRGB.swiftUIColor }
    public var inlineCodeBgColor: Color { inlineCodeBgSRGB.swiftUIColor }
    public var inlineCodeFgColor: Color { inlineCodeFgSRGB.swiftUIColor }
    public var linkFgColor: Color { linkFgSRGB.swiftUIColor }
    public var linkOnInlineCodeFgColor: Color { linkOnInlineCodeFgSRGB.swiftUIColor }
    public var tableHeaderBgColor: Color { tableHeaderBgSRGB.swiftUIColor }
    public var tableHeaderFgColor: Color { tableHeaderFgSRGB.swiftUIColor }
    public var blockquoteBgColor: Color { blockquoteBgSRGB.swiftUIColor }
    public var blockquoteFgColor: Color { blockquoteFgSRGB.swiftUIColor }
}

@MainActor
private final class MarkdownPreviewViewModel: ObservableObject {
    private static let syncParseCharacterLimit = 20_000

    @Published var blocks: [MarkdownBlock] = []
    @Published var wordCount: Int = 0
    @Published var copiedCodeBlockKey: String?

    private var lastSourceText: String?
    private var parseTask: Task<Void, Never>?
    private var parseGeneration: UInt64 = 0
    private var copyFeedbackTask: Task<Void, Never>?

    func update(markdown text: String) {
        guard text != lastSourceText else { return }
        lastSourceText = text
        parseTask?.cancel()
        parseGeneration &+= 1
        let gen = parseGeneration

        if text.count <= Self.syncParseCharacterLimit {
            blocks = MarkdownDocumentParser.parse(text)
            wordCount = MarkdownDocumentParser.wordCount(in: text)
            return
        }

        parseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            let parsed = await Task.detached(priority: .userInitiated) {
                (MarkdownDocumentParser.parse(text), MarkdownDocumentParser.wordCount(in: text))
            }.value
            guard !Task.isCancelled, let self, self.parseGeneration == gen else { return }
            self.blocks = parsed.0
            self.wordCount = parsed.1
        }
    }

    func copyCode(_ code: String, key: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(code, forType: .string)
        copiedCodeBlockKey = key
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            if self?.copiedCodeBlockKey == key {
                self?.copiedCodeBlockKey = nil
            }
        }
    }

    deinit {
        parseTask?.cancel()
        copyFeedbackTask?.cancel()
    }
}

public struct EditorMarkdownPreviewPaneView: View {
    @Bindable var store: EditorWorkspaceStore
    @Bindable var tab: EditorTabModel
    let theme: EditorThemePalette

    @StateObject private var viewModel = MarkdownPreviewViewModel()
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(store: EditorWorkspaceStore, tab: EditorTabModel, theme: EditorThemePalette) {
        self.store = store
        self.tab = tab
        self.theme = theme
    }

    public var body: some View {
        let style = MarkdownPreviewStyleResolver(theme: theme)
        let baseFontSize = max(11, store.fontSize + 1.0)

        VStack(spacing: 0) {
            previewHeaderBar
            previewContent(style: style, baseFontSize: baseFontSize)
            previewStatusBar
        }
        .background(theme.bgColor)
        .clipShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.paneRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.paneRadius, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                .allowsHitTesting(false)
        )
        .onAppear {
            viewModel.update(markdown: tab.text)
        }
        .onChange(of: tab.text) { _, newValue in
            viewModel.update(markdown: newValue)
        }
        .onChange(of: tab.id) { _, _ in
            viewModel.update(markdown: tab.text)
        }
    }

    private var previewHeaderBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "book.pages")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.accentForegroundColor)

            Text("Preview · \(tab.title)")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.fgOnBgDimColor)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(tab.displayPath ?? tab.title)

            if tab.isDirty {
                Circle()
                    .fill(theme.statusForegroundColor(for: .orange))
                    .frame(width: 6, height: 6)
                    .accessibilityLabel("Unsaved changes")
            }

            Spacer(minLength: 8)

            DotfilesIconButton(
                systemName: "xmark",
                tooltip: "Close Markdown Preview (⇧⌘M)",
                accessibilityLabel: "Close Markdown Preview",
                isDestructive: true,
                size: .inline,
                iconSize: 10,
                surface: .bgDim,
                theme: theme
            ) {
                store.closeMarkdownPreview()
            }
        }
        .padding(.horizontal, 8)
        .frame(height: DotfilesDesignTokens.paneTabBarHeight)
        .background(reduceTransparency ? theme.bgDimColor : theme.bgDimColor.opacity(0.92))
        .overlay(alignment: .bottom) {
            DotfilesDivider(theme: theme)
        }
    }

    private func previewContent(style: MarkdownPreviewStyleResolver, baseFontSize: CGFloat) -> some View {
        Group {
            if tab.isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                        .scaleEffect(0.8)
                    Text("Loading \(tab.title)…")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.fgMutedColor)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.blocks.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "book.pages")
                        .font(.system(size: 24))
                        .foregroundStyle(theme.fgSubtleColor)
                    Text("Empty Markdown Document")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.fgOnBgColor)
                    Text("Start typing Markdown on the left to see a live preview.")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.fgMutedColor)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(viewModel.blocks.enumerated()), id: \.offset) { idx, block in
                            renderBlock(
                                block,
                                keyPrefix: "b\(idx)",
                                style: style,
                                baseFontSize: baseFontSize,
                                textColorOverride: nil
                            )
                        }
                    }
                    .frame(maxWidth: 820, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 20)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .textSelection(.enabled)
                .environment(\.openURL, OpenURLAction { url in
                    _ = store.openMarkdownPreviewLink(url, relativeTo: tab.fileURL)
                    return .handled
                })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.bgColor)
    }

    private var previewStatusBar: some View {
        let words = viewModel.wordCount
        let readMinutes = max(1, Int(ceil(Double(words) / 220.0)))
        return HStack(spacing: 12) {
            Text("Markdown Preview")
                .font(DotfilesTypography.statusBar.weight(.medium))
                .foregroundStyle(theme.fgMutedColor)

            Spacer()

            if words > 0 {
                Text("\(words) \(words == 1 ? "word" : "words") · \(readMinutes) min read")
                    .font(DotfilesTypography.statusBar.monospacedDigit())
                    .foregroundStyle(theme.fgMutedColor)
            } else {
                Text("0 words")
                    .font(DotfilesTypography.statusBar.monospacedDigit())
                    .foregroundStyle(theme.fgMutedColor)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: DotfilesDesignTokens.paneStatusBarHeight)
        .background(theme.bgColor)
        .overlay(alignment: .top) {
            DotfilesDivider(theme: theme)
                .allowsHitTesting(false)
        }
    }

    // MARK: - Block Rendering

    private func renderBlock(
        _ block: MarkdownBlock,
        keyPrefix: String,
        style: MarkdownPreviewStyleResolver,
        baseFontSize: CGFloat,
        textColorOverride: Color?
    ) -> AnyView {
        switch block {
        case let .heading(level, text):
            return AnyView(headingView(level: level, text: text, style: style, baseFontSize: baseFontSize))
        case let .paragraph(text):
            return AnyView(
                inlineText(
                    text,
                    fontSize: baseFontSize,
                    weight: .regular,
                    style: style,
                    defaultColor: textColorOverride ?? style.bodyFgColor
                )
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
            )
        case let .codeBlock(language, code):
            return AnyView(codeBlockView(language: language, code: code, key: keyPrefix, baseFontSize: baseFontSize))
        case let .blockquote(blocks):
            return AnyView(blockquoteView(blocks: blocks, keyPrefix: keyPrefix, style: style, baseFontSize: baseFontSize))
        case let .list(items):
            return AnyView(listView(items: items, keyPrefix: keyPrefix, style: style, baseFontSize: baseFontSize, textColorOverride: textColorOverride))
        case let .table(headers, alignments, rows):
            return AnyView(tableView(headers: headers, alignments: alignments, rows: rows, style: style, baseFontSize: baseFontSize))
        case .thematicBreak:
            return AnyView(
                DotfilesDivider(theme: theme)
                    .padding(.vertical, 6)
            )
        case let .image(alt, source):
            return AnyView(imageView(alt: alt, source: source, baseFontSize: baseFontSize))
        }
    }

    private func headingView(
        level: Int,
        text: String,
        style: MarkdownPreviewStyleResolver,
        baseFontSize: CGFloat
    ) -> some View {
        let clamped = min(max(level, 1), 6)
        let scale: CGFloat = switch clamped {
        case 1: 1.72
        case 2: 1.42
        case 3: 1.22
        case 4: 1.08
        case 5: 0.98
        default: 0.92
        }
        let headingSize = (baseFontSize * scale).rounded()
        let headingColor = clamped == 6 ? theme.fgMutedColor : style.headingFgColor

        return VStack(alignment: .leading, spacing: 6) {
            inlineText(
                text,
                fontSize: headingSize,
                weight: clamped <= 2 ? .bold : .semibold,
                style: style,
                defaultColor: headingColor
            )
            .fixedSize(horizontal: false, vertical: true)

            if clamped <= 2 {
                DotfilesDivider(theme: theme, subtle: clamped == 2)
            }
        }
        .padding(.top, clamped == 1 ? 4 : 8)
    }

    private func codeBlockView(
        language: String?,
        code: String,
        key: String,
        baseFontSize: CGFloat
    ) -> some View {
        let resolvedLang = MarkdownDocumentParser.language(forFenceTag: language)
        let codeFontSize = max(10.5, baseFontSize - 1.0)
        let isCopied = (viewModel.copiedCodeBlockKey == key)
        let headerLabel: String = {
            if let language, !language.isEmpty {
                return resolvedLang == .plainText ? language : resolvedLang.displayName
            }
            return "Code"
        }()

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(headerLabel)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(theme.fgMutedColor)

                Spacer(minLength: 4)

                Button {
                    viewModel.copyCode(code, key: key)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10, weight: .semibold))
                        Text(isCopied ? "Copied" : "Copy")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(isCopied ? theme.statusForegroundColor(for: .green) : theme.fgMutedColor)
                    .padding(.horizontal, 6)
                    .frame(height: 20)
                    .contentShape(Rectangle())
                }
                .buttonStyle(
                    DotfilesPlainFocusButtonStyle(
                        theme: theme,
                        cornerRadius: DotfilesDesignTokens.controlRadius,
                        hoverTint: theme.cardRowHoverColor
                    )
                )
                .accessibilityLabel("Copy code block")
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(theme.bgDimColor.opacity(reduceTransparency ? 1.0 : 0.65))
            .overlay(alignment: .bottom) {
                DotfilesDivider(theme: theme, subtle: true)
            }

            ScrollView(.horizontal, showsIndicators: true) {
                Text(highlightedCodeAttributedString(code: code, language: resolvedLang, fontSize: codeFontSize))
                    .lineSpacing(3)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                .fill(theme.bg1Color)
        )
        .clipShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
        )
    }

    private func blockquoteView(
        blocks: [MarkdownBlock],
        keyPrefix: String,
        style: MarkdownPreviewStyleResolver,
        baseFontSize: CGFloat
    ) -> some View {
        HStack(alignment: .top, spacing: 0) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(theme.accentColor.opacity(0.75))
                .frame(width: 3)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { idx, child in
                    renderBlock(
                        child,
                        keyPrefix: "\(keyPrefix)-q\(idx)",
                        style: style,
                        baseFontSize: baseFontSize,
                        textColorOverride: style.blockquoteFgColor
                    )
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                .fill(reduceTransparency ? theme.bg1Color : style.blockquoteBgColor)
        )
    }

    private func listView(
        items: [MarkdownListItem],
        keyPrefix: String,
        style: MarkdownPreviewStyleResolver,
        baseFontSize: CGFloat,
        textColorOverride: Color?
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    listMarkerView(item.marker, baseFontSize: baseFontSize)
                        .frame(minWidth: 18, alignment: .trailing)

                    VStack(alignment: .leading, spacing: 6) {
                        if !item.text.isEmpty {
                            inlineText(
                                item.text,
                                fontSize: baseFontSize,
                                weight: .regular,
                                style: style,
                                defaultColor: textColorOverride ?? style.bodyFgColor
                            )
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                        }

                        if !item.children.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(item.children.enumerated()), id: \.offset) { cIdx, child in
                                    renderBlock(
                                        child,
                                        keyPrefix: "\(keyPrefix)-i\(idx)-c\(cIdx)",
                                        style: style,
                                        baseFontSize: baseFontSize,
                                        textColorOverride: textColorOverride
                                    )
                                }
                            }
                            .padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.leading, 4)
    }

    @ViewBuilder
    private func listMarkerView(_ marker: MarkdownListMarker, baseFontSize: CGFloat) -> some View {
        switch marker {
        case .bullet:
            Text("•")
                .font(.system(size: baseFontSize, weight: .bold))
                .foregroundStyle(theme.accentForegroundColor)
        case let .ordered(number):
            Text("\(number).")
                .font(.system(size: max(11, baseFontSize - 0.5), weight: .semibold).monospacedDigit())
                .foregroundStyle(theme.fgMutedColor)
        case let .task(checked):
            Image(systemName: checked ? "checkmark.square.fill" : "square")
                .font(.system(size: max(11, baseFontSize - 0.5), weight: .semibold))
                .foregroundStyle(checked ? theme.statusForegroundColor(for: .green) : theme.fgMutedColor)
                .accessibilityLabel(checked ? "Completed task" : "Incomplete task")
        }
    }

    private func tableView(
        headers: [String],
        alignments: [MarkdownTableAlignment],
        rows: [[String]],
        style: MarkdownPreviewStyleResolver,
        baseFontSize: CGFloat
    ) -> some View {
        let cellFontSize = max(11, baseFontSize - 0.5)

        return ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(headers.enumerated()), id: \.offset) { col, header in
                        inlineText(
                            header,
                            fontSize: cellFontSize,
                            weight: .semibold,
                            style: style,
                            defaultColor: style.tableHeaderFgColor
                        )
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: gridAlignment(for: col < alignments.count ? alignments[col] : .leading))
                        .background(style.tableHeaderBgColor)
                    }
                }
                .overlay(alignment: .bottom) {
                    DotfilesDivider(theme: theme)
                }

                ForEach(Array(rows.enumerated()), id: \.offset) { rowIdx, row in
                    let isAlt = (rowIdx % 2 == 1)
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { col, cell in
                            inlineText(
                                cell,
                                fontSize: cellFontSize,
                                weight: .regular,
                                style: style,
                                defaultColor: style.bodyFgColor
                            )
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: gridAlignment(for: col < alignments.count ? alignments[col] : .leading))
                            .background(isAlt ? theme.bg1Color.opacity(reduceTransparency ? 0.65 : 0.35) : Color.clear)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if rowIdx < rows.count - 1 {
                            DotfilesDivider(theme: theme, subtle: true)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
            )
        }
    }

    private func gridAlignment(for alignment: MarkdownTableAlignment) -> Alignment {
        switch alignment {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    @ViewBuilder
    private func imageView(alt: String, source: String, baseFontSize: CGFloat) -> some View {
        let resolvedImage: NSImage? = {
            if let parsed = URL(string: source),
               let localURL = EditorWorkspaceStore.resolveLocalMarkdownLink(parsed, relativeTo: tab.fileURL) {
                return NSImage(contentsOf: localURL)
            }
            if let encoded = source.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
               let parsed = URL(string: encoded),
               let localURL = EditorWorkspaceStore.resolveLocalMarkdownLink(parsed, relativeTo: tab.fileURL) {
                return NSImage(contentsOf: localURL)
            }
            return nil
        }()

        if let nsImage = resolvedImage {
            VStack(alignment: .leading, spacing: 6) {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 760, maxHeight: 460, alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                            .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                    )
                if !alt.isEmpty {
                    Text(alt)
                        .font(.system(size: max(10.5, baseFontSize - 1.5)))
                        .foregroundStyle(theme.fgMutedColor)
                }
            }
        } else {
            HStack(spacing: 8) {
                Image(systemName: "photo")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.statusForegroundColor(for: .aqua))
                VStack(alignment: .leading, spacing: 2) {
                    Text(alt.isEmpty ? "Image" : alt)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.fgOnBg1Color)
                    Text(source)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                    .fill(theme.bg1Color)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
            )
        }
    }

    // MARK: - Inline & Syntax AttributedString Helpers

    private func inlineText(
        _ raw: String,
        fontSize: CGFloat,
        weight: Font.Weight,
        style: MarkdownPreviewStyleResolver,
        defaultColor: Color
    ) -> Text {
        Text(styledInlineAttributedString(
            raw: raw,
            fontSize: fontSize,
            weight: weight,
            style: style,
            defaultColor: defaultColor
        ))
    }

    private func styledInlineAttributedString(
        raw: String,
        fontSize: CGFloat,
        weight: Font.Weight,
        style: MarkdownPreviewStyleResolver,
        defaultColor: Color
    ) -> AttributedString {
        var attributed: AttributedString
        do {
            attributed = try AttributedString(
                markdown: raw,
                options: AttributedString.MarkdownParsingOptions(
                    allowsExtendedAttributes: true,
                    interpretedSyntax: .inlineOnlyPreservingWhitespace,
                    failurePolicy: .returnPartiallyParsedIfPossible
                )
            )
        } catch {
            attributed = AttributedString(raw)
        }

        let monoFont = Font(CodeTextView.resolvedEditorFont(size: max(10, fontSize * 0.92)))

        for run in attributed.runs {
            let range = run.range
            let intent = run.inlinePresentationIntent ?? []

            if intent.contains(.code) {
                attributed[range].font = monoFont
                attributed[range].foregroundColor = style.inlineCodeFgColor
                attributed[range].backgroundColor = style.inlineCodeBgColor
            } else {
                let effectiveWeight: Font.Weight = intent.contains(.stronglyEmphasized) ? .bold : weight
                var runFont = Font.system(size: fontSize, weight: effectiveWeight)
                if intent.contains(.emphasized) {
                    runFont = runFont.italic()
                }
                attributed[range].font = runFont
                attributed[range].foregroundColor = run.link != nil ? style.linkFgColor : defaultColor
            }

            if intent.contains(.strikethrough) {
                attributed[range].strikethroughStyle = .single
            }
            if run.link != nil {
                attributed[range].underlineStyle = .single
                attributed[range].foregroundColor = intent.contains(.code)
                    ? style.linkOnInlineCodeFgColor
                    : style.linkFgColor
            }
        }
        return attributed
    }

    private func highlightedCodeAttributedString(
        code: String,
        language: EditorLanguage,
        fontSize: CGFloat
    ) -> AttributedString {
        let nsFont = CodeTextView.resolvedEditorFont(size: fontSize)
        let mutable = NSMutableAttributedString(
            string: code,
            attributes: [
                .font: nsFont,
                .foregroundColor: theme.nsFgOnBg1Color
            ]
        )
        if language != .plainText && !code.isEmpty {
            let spans = SyntaxHighlighter.highlight(text: code, language: language)
            let len = mutable.length
            for span in spans {
                guard span.range.location + span.range.length <= len else { continue }
                mutable.addAttribute(
                    .foregroundColor,
                    value: CodeTextView.Coordinator.syntaxColor(for: span.kind, theme: theme),
                    range: span.range
                )
            }
        }
        return AttributedString(mutable)
    }
}
