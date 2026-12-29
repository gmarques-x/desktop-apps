import AppKit
import NotesCore
import SwiftUI
import UniformTypeIdentifiers

public struct BlockRowView: View {
    public let block: MarkdownBlock
    public let index: Int
    public let numberedIndex: Int
    public let pageURL: URL
    public let isFocused: Bool
    public let focusRequestToken: UInt64
    public let focusCaretTarget: BlockCaretTarget
    public let isSlashMenuActive: Bool
    public let preserveSelectionWhenUnfocused: Bool
    public let isMultiSelected: Bool
    public let isFindMatch: Bool
    public let isActiveFindMatch: Bool
    public let store: NotesWorkspaceStore?
    public let theme: NotesThemePalette
    public let onFocus: (_ shiftHeld: Bool) -> Void
    public let onUpdate: (MarkdownBlockKind, _ coalesceKey: String?) -> Void
    public let onSelectionChange: (NSRange) -> Void
    public let onPrefixConvert: (PrefixConversionResult) -> Void
    public let onSlashTrigger: (String?) -> Void
    public let onSplit: ([InlineSpan], [InlineSpan]) -> Void
    public let onMergePrevious: () -> Void
    public let onMoveFocusUp: (_ preferredX: CGFloat) -> Void
    public let onMoveFocusDown: (_ preferredX: CGFloat) -> Void
    public let onMoveFocusLeft: () -> Void
    public let onMoveFocusRight: () -> Void
    public let onIndentChange: (Int) -> Void
    public let onInsertBelow: () -> Void
    public let onDuplicate: () -> Void
    public let onMoveUp: () -> Void
    public let onMoveDown: () -> Void
    public let onDelete: () -> Void
    public let onTurnInto: (String) -> Void
    public let onMaximizeDiagram: (URL, String) -> Void
    public let onPasteImages: ([PastedImageSource]) -> Void
    public let onZoomImage: (URL, String) -> Void
    public let onCopyImage: (URL) -> Void
    public let onDropImageURLs: ([URL], Int) -> Bool
    public let onUndo: () -> Void
    public let onRedo: () -> Void
    public let onStartDrag: () -> NSItemProvider
    public let onDropBlock: () -> Bool

    @StateObject private var hoverModel = DotfilesHoverModel()
    @StateObject private var rawRevealModel = DotfilesHoverModel()

    public init(
        block: MarkdownBlock,
        index: Int,
        numberedIndex: Int,
        pageURL: URL,
        isFocused: Bool,
        focusRequestToken: UInt64 = 0,
        focusCaretTarget: BlockCaretTarget = .end,
        isSlashMenuActive: Bool = false,
        preserveSelectionWhenUnfocused: Bool = false,
        isMultiSelected: Bool,
        isFindMatch: Bool = false,
        isActiveFindMatch: Bool = false,
        store: NotesWorkspaceStore? = nil,
        theme: NotesThemePalette,
        onFocus: @escaping (Bool) -> Void,
        onUpdate: @escaping (MarkdownBlockKind, String?) -> Void,
        onSelectionChange: @escaping (NSRange) -> Void,
        onPrefixConvert: @escaping (PrefixConversionResult) -> Void,
        onSlashTrigger: @escaping (String?) -> Void,
        onSplit: @escaping ([InlineSpan], [InlineSpan]) -> Void,
        onMergePrevious: @escaping () -> Void,
        onMoveFocusUp: @escaping (CGFloat) -> Void,
        onMoveFocusDown: @escaping (CGFloat) -> Void,
        onMoveFocusLeft: @escaping () -> Void = {},
        onMoveFocusRight: @escaping () -> Void = {},
        onIndentChange: @escaping (Int) -> Void,
        onInsertBelow: @escaping () -> Void,
        onDuplicate: @escaping () -> Void,
        onMoveUp: @escaping () -> Void,
        onMoveDown: @escaping () -> Void,
        onDelete: @escaping () -> Void,
        onTurnInto: @escaping (String) -> Void,
        onMaximizeDiagram: @escaping (URL, String) -> Void,
        onPasteImages: @escaping ([PastedImageSource]) -> Void = { _ in },
        onZoomImage: @escaping (URL, String) -> Void = { _, _ in },
        onCopyImage: @escaping (URL) -> Void = { _ in },
        onDropImageURLs: @escaping ([URL], Int) -> Bool = { _, _ in false },
        onUndo: @escaping () -> Void,
        onRedo: @escaping () -> Void,
        onStartDrag: @escaping () -> NSItemProvider,
        onDropBlock: @escaping () -> Bool
    ) {
        self.block = block
        self.index = index
        self.numberedIndex = numberedIndex
        self.pageURL = pageURL
        self.isFocused = isFocused
        self.focusRequestToken = focusRequestToken
        self.focusCaretTarget = focusCaretTarget
        self.isSlashMenuActive = isSlashMenuActive
        self.preserveSelectionWhenUnfocused = preserveSelectionWhenUnfocused
        self.isMultiSelected = isMultiSelected
        self.isFindMatch = isFindMatch
        self.isActiveFindMatch = isActiveFindMatch
        self.store = store
        self.theme = theme
        self.onFocus = onFocus
        self.onUpdate = onUpdate
        self.onSelectionChange = onSelectionChange
        self.onPrefixConvert = onPrefixConvert
        self.onSlashTrigger = onSlashTrigger
        self.onSplit = onSplit
        self.onMergePrevious = onMergePrevious
        self.onMoveFocusUp = onMoveFocusUp
        self.onMoveFocusDown = onMoveFocusDown
        self.onMoveFocusLeft = onMoveFocusLeft
        self.onMoveFocusRight = onMoveFocusRight
        self.onIndentChange = onIndentChange
        self.onInsertBelow = onInsertBelow
        self.onDuplicate = onDuplicate
        self.onMoveUp = onMoveUp
        self.onMoveDown = onMoveDown
        self.onDelete = onDelete
        self.onTurnInto = onTurnInto
        self.onMaximizeDiagram = onMaximizeDiagram
        self.onPasteImages = onPasteImages
        self.onZoomImage = onZoomImage
        self.onCopyImage = onCopyImage
        self.onDropImageURLs = onDropImageURLs
        self.onUndo = onUndo
        self.onRedo = onRedo
        self.onStartDrag = onStartDrag
        self.onDropBlock = onDropBlock
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 6) {
            // Hover left gutter (`+` insert & `⋮⋮` drag handle)
            HStack(spacing: 2) {
                Button(action: onInsertBelow) {
                    Image(systemName: "plus")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(theme.fgSubtleColor)
                        .frame(width: 16, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Add block below")

                Menu {
                    Menu("Turn Into") {
                        Button("Text") { onTurnInto("paragraph") }
                        Button("Heading 1") { onTurnInto("h1") }
                        Button("Heading 2") { onTurnInto("h2") }
                        Button("Heading 3") { onTurnInto("h3") }
                        Button("Bullet List") { onTurnInto("bullet") }
                        Button("Numbered List") { onTurnInto("numbered") }
                        Button("Checklist") { onTurnInto("checklist") }
                        Button("Quote") { onTurnInto("quote") }
                        Button("Callout") { onTurnInto("callout") }
                        Button("Code Block") { onTurnInto("code") }
                    }
                    Divider()
                    Button("Duplicate") { onDuplicate() }
                    Button("Move Up") { onMoveUp() }
                    Button("Move Down") { onMoveDown() }
                    Divider()
                    Button("Delete", role: .destructive) { onDelete() }
                } label: {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(theme.fgSubtleColor)
                        .frame(width: 16, height: 22)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 16)
                .onDrag(onStartDrag)
                .help("Drag to reorder or click for options")
            }
            .opacity(hoverModel.isHovered || isMultiSelected ? 1 : 0)
            .padding(.top, topHandleOffset)

            // Block content (for text-editable blocks, BlockNSTextView handles clicks/drags directly)
            if block.kind.isTextEditable {
                blockContent
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                blockContent
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        let shift = NSEvent.modifierFlags.contains(.shift)
                        onFocus(shift)
                    }
            }
        }
        .padding(.vertical, verticalPadding)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                .fill(
                    isMultiSelected
                        ? theme.selectionBgColor.opacity(0.65)
                        : (isActiveFindMatch
                            ? theme.statusForegroundColor(for: .yellow).opacity(theme.isDark ? 0.24 : 0.30)
                            : (isFindMatch
                                ? theme.statusForegroundColor(for: .yellow).opacity(theme.isDark ? 0.12 : 0.16)
                                : .clear))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                .strokeBorder(isActiveFindMatch ? theme.statusForegroundColor(for: .yellow) : .clear, lineWidth: 1)
        )
        .onHover { hoverModel.isHovered = $0 }
        .onDrop(of: [.fileURL, .plainText], isTargeted: nil) { providers in
            if Self.shouldHandleAsFileDrop(providers: providers) {
                return Self.loadDroppedImageURLs(from: providers) { urls, rejectedCount in
                    _ = onDropImageURLs(urls, rejectedCount)
                }
            }
            return onDropBlock()
        }
    }

    private var topHandleOffset: CGFloat {
        switch block.kind {
        case .heading(1, _): return 6
        case .heading(2, _): return 3
        case .diagram, .image: return 10
        case .callout, .codeBlock: return 8
        default: return 1
        }
    }

    private var verticalPadding: CGFloat {
        switch block.kind {
        case .heading(1, _): return 6
        case .heading(2, _): return 4
        case .diagram, .image, .codeBlock, .callout: return 6
        default: return 3
        }
    }

    @ViewBuilder
    private var blockContent: some View {
        switch block.kind {
        case let .paragraph(spans):
            editableText(spans: spans, fontSize: 14, weight: .regular, placeholder: isFocused ? "Type '/' for commands…" : "") { newSpans in
                onUpdate(.paragraph(newSpans), "block-\(block.id)")
            }

        case let .heading(level, spans):
            let size: CGFloat = level == 1 ? 23 : (level == 2 ? 18 : 15)
            let weight: NSFont.Weight = level == 1 ? .bold : .semibold
            editableText(spans: spans, fontSize: size, weight: weight, placeholder: "Heading \(level)") { newSpans in
                onUpdate(.heading(level: level, newSpans), "block-\(block.id)")
            }

        case let .bulletItem(indent, spans):
            HStack(alignment: .top, spacing: 8) {
                Text(indent == 0 ? "•" : (indent == 1 ? "◦" : "▪"))
                    .font(.system(size: indent == 0 ? 15 : 13, weight: .semibold))
                    .foregroundStyle(theme.accentForegroundColor)
                    .frame(width: 14, height: ceil(14 * 1.35), alignment: .center)
                editableText(spans: spans, fontSize: 14, weight: .regular, placeholder: "List item") { newSpans in
                    onUpdate(.bulletItem(indent: indent, newSpans), "block-\(block.id)")
                }
            }
            .padding(.leading, CGFloat(indent) * 20)

        case let .numberedItem(indent, spans):
            HStack(alignment: .top, spacing: 8) {
                Text("\(numberedIndex).")
                    .font(.system(size: 13.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(minWidth: 18, minHeight: ceil(14 * 1.35), alignment: .trailing)
                editableText(spans: spans, fontSize: 14, weight: .regular, placeholder: "List item") { newSpans in
                    onUpdate(.numberedItem(indent: indent, newSpans), "block-\(block.id)")
                }
            }
            .padding(.leading, CGFloat(indent) * 20)

        case let .checklistItem(indent, checked, spans):
            HStack(alignment: .top, spacing: 9) {
                Button {
                    onUpdate(.checklistItem(indent: indent, checked: !checked, spans), nil)
                } label: {
                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14.5))
                        .foregroundStyle(checked ? theme.statusForegroundColor(for: .green) : theme.fgMutedColor)
                        .padding(.top, 2)
                }
                .buttonStyle(.plain)

                editableText(
                    spans: spans,
                    fontSize: 14,
                    weight: .regular,
                    placeholder: "To-do",
                    strikethroughAll: checked
                ) { newSpans in
                    onUpdate(.checklistItem(indent: indent, checked: checked, newSpans), "block-\(block.id)")
                }
            }
            .padding(.leading, CGFloat(indent) * 20)

        case let .quote(spans):
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(theme.accentColor.opacity(0.75))
                    .frame(width: 3)
                editableText(spans: spans, fontSize: 14, weight: .regular, placeholder: "Quote") { newSpans in
                    onUpdate(.quote(newSpans), "block-\(block.id)")
                }
            }
            .padding(.vertical, 3)

        case let .callout(kind, title, bodySpans):
            let semantic: DotfilesSemanticColor = {
                switch kind {
                case .note: return .blue
                case .tip: return .green
                case .important: return .purple
                case .warning: return .orange
                case .caution: return .red
                }
            }()
            let accent = theme.statusForegroundColor(for: semantic)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: kind.sfSymbol)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(accent)
                    Menu {
                        ForEach(CalloutKind.allCases, id: \.rawValue) { k in
                            Button(k.displayName) {
                                onUpdate(.callout(kind: k, title: title, body: bodySpans), nil)
                            }
                        }
                    } label: {
                        Text(title ?? kind.displayName)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    Spacer()
                }
                editableText(spans: bodySpans, fontSize: 13.5, weight: .regular, placeholder: "Write note details…") { newSpans in
                    onUpdate(.callout(kind: kind, title: title, body: newSpans), "block-\(block.id)")
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .fill(accent.opacity(theme.isDark ? 0.11 : 0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(accent.opacity(0.28), lineWidth: 1)
            )

        case let .codeBlock(language, code):
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    TextField("language", text: Binding(
                        get: { language },
                        set: { onUpdate(.codeBlock(language: $0, code: code), "code-lang-\(block.id)") }
                    ))
                    .textFieldStyle(.plain)
                    .font(.system(size: 11, weight: .medium).monospaced())
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(width: 110)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(code, forType: .string)
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.fgMutedColor)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(theme.bg2Color.opacity(0.6))
                .overlay(alignment: .bottom) {
                    DotfilesDivider(theme: theme, subtle: true)
                }

                TextEditor(text: Binding(
                    get: { code },
                    set: { onUpdate(.codeBlock(language: language, code: $0), "code-\(block.id)") }
                ))
                .font(.system(size: 12.5).monospaced())
                .foregroundStyle(theme.fgOnBg1Color)
                .scrollContentBackground(.hidden)
                .frame(minHeight: max(56, CGFloat(code.components(separatedBy: "\n").count) * 18 + 20))
                .padding(10)
            }
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .fill(theme.bg1Color)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
            )

        case .divider:
            DotfilesDivider(theme: theme)
                .padding(.vertical, 10)

        case let .diagram(title, relativePath):
            let chapterURL = pageURL.deletingLastPathComponent()
            if let diagramURL = NotesLibraryStore.validatedInlineDiagramURL(relativePath: relativePath, inChapter: chapterURL) {
                DiagramInlineCardView(
                    fileURL: diagramURL,
                    title: title.isEmpty ? "Diagram" : title,
                    theme: theme,
                    store: store,
                    onMaximize: {
                        onMaximizeDiagram(diagramURL, title.isEmpty ? "Diagram" : title)
                    }
                )
                .id(diagramURL)
            } else {
                Text("Invalid diagram path: \(relativePath)")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.statusForegroundColor(for: .orange))
                    .padding(10)
            }

        case let .image(alt, relativePath):
            let chapterURL = pageURL.deletingLastPathComponent()
            if let imageURL = NotesLibraryStore.validatedInlineImageURL(relativePath: relativePath, inChapter: chapterURL) {
                ImageInlineBlockView(
                    fileURL: imageURL,
                    alt: alt,
                    relativePath: relativePath,
                    theme: theme,
                    onZoom: {
                        if NSEvent.modifierFlags.contains(.shift) {
                            onFocus(true)
                        } else {
                            onZoomImage(imageURL, alt)
                        }
                    },
                    onCopy: {
                        onCopyImage(imageURL)
                    },
                    onReveal: {
                        if let store {
                            store.revealInFinder(imageURL)
                        } else {
                            NSWorkspace.shared.activateFileViewerSelecting([imageURL])
                        }
                    },
                    onDelete: onDelete
                )
                .id(imageURL)
            } else {
                Text("Invalid image path: \(relativePath)")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.statusForegroundColor(for: .orange))
                    .padding(10)
            }

        case let .rawMarkdown(raw):
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    rawRevealModel.isFocused.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: rawRevealModel.isFocused ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                        Image(systemName: "doc.plaintext")
                            .font(.system(size: 11.5))
                        Text("Preserved Markdown block")
                            .font(.system(size: 11.5, weight: .medium))
                        Spacer()
                        Text(rawRevealModel.isFocused ? "Hide" : "View / Edit")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.accentForegroundColor)
                    }
                    .foregroundStyle(theme.fgMutedColor)
                }
                .buttonStyle(.plain)

                if rawRevealModel.isFocused {
                    TextEditor(text: Binding(
                        get: { raw },
                        set: { onUpdate(.rawMarkdown($0), "raw-\(block.id)") }
                    ))
                    .font(.system(size: 12).monospaced())
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 72)
                    .padding(8)
                    .background(theme.bg2Color.opacity(0.45))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
            .padding(10)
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

    @ViewBuilder
    private func editableText(
        spans: [InlineSpan],
        fontSize: CGFloat,
        weight: NSFont.Weight,
        placeholder: String,
        strikethroughAll: Bool = false,
        onChange: @escaping ([InlineSpan]) -> Void
    ) -> some View {
        InlineRichTextView(
            spans: spans,
            placeholder: placeholder,
            fontSize: fontSize,
            fontWeight: weight,
            strikethroughAll: strikethroughAll,
            theme: theme,
            isFocused: isFocused,
            focusRequestToken: isFocused ? focusRequestToken : 0,
            focusCaretTarget: focusCaretTarget,
            isSlashMenuActive: isSlashMenuActive,
            preserveSelectionWhenUnfocused: preserveSelectionWhenUnfocused,
            onDidFocus: { onFocus(false) },
            onShiftClickBlock: { onFocus(true) },
            onSpansChange: onChange,
            onSelectionChange: onSelectionChange,
            onPrefixConvert: onPrefixConvert,
            onSlashTrigger: onSlashTrigger,
            onSplitBlock: onSplit,
            onMergePrevious: onMergePrevious,
            onMoveFocusUp: onMoveFocusUp,
            onMoveFocusDown: onMoveFocusDown,
            onMoveFocusLeft: onMoveFocusLeft,
            onMoveFocusRight: onMoveFocusRight,
            onIndentChange: onIndentChange,
            onPasteImages: onPasteImages,
            onUndo: onUndo,
            onRedo: onRedo
        )
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    public static func shouldHandleAsFileDrop(providers: [NSItemProvider]) -> Bool {
        providers.contains {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
    }

    static func loadDroppedImageURLs(
        from providers: [NSItemProvider],
        completion: @escaping @MainActor ([URL], Int) -> Void
    ) -> Bool {
        let fileProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard !fileProviders.isEmpty else { return false }
        Task { @MainActor in
            var urls: [URL] = []
            var rejectedCount = 0
            for provider in fileProviders {
                if let url = await loadFileURL(from: provider),
                   NotesImagePasteboard.isSupportedReadableImageFile(at: url) {
                    urls.append(url.standardizedFileURL)
                } else {
                    rejectedCount += 1
                }
            }
            completion(urls, rejectedCount)
        }
        return true
    }

    private static func loadFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data,
                   let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else if let str = item as? String, let url = URL(string: str) {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
