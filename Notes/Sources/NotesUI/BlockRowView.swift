import AppKit
import NotesCore
import SwiftUI
import UniformTypeIdentifiers

public struct BlockRowView: View {
    public let block: MarkdownBlock
    public let index: Int
    public let numberedIndex: Int
    public let pageURL: URL
    public let bodyFontSize: Double
    public let headingChecklistStats: ChecklistRunStats?
    public let standaloneChecklistStats: ChecklistRunStats?
    public let isFocused: Bool
    public let focusRequestToken: UInt64
    public let focusCaretTarget: BlockCaretTarget
    public let isSlashMenuActive: Bool
    public let isWikiMenuActive: Bool
    public let preserveSelectionWhenUnfocused: Bool
    public let isMultiSelected: Bool
    public let isFindMatch: Bool
    public let isActiveFindMatch: Bool
    public let isOutlineHighlighted: Bool
    public let isFocusMode: Bool
    public let canMoveUp: Bool
    public let canMoveDown: Bool
    public let isBeingDragged: Bool
    public let isAnyDragActive: Bool
    public let store: NotesWorkspaceStore?
    public let theme: NotesThemePalette
    public let onFocus: (_ shiftHeld: Bool) -> Void
    public let onUpdate: (MarkdownBlockKind, _ coalesceKey: String?) -> Void
    public let onSelectionChange: (NSRange) -> Void
    public let onPrefixConvert: (PrefixConversionResult) -> Void
    public let onSlashTrigger: (String?) -> Void
    public let onWikiTrigger: ((NotesWikiLinkHelper.WikiLinkAutocompleteMatch?) -> Void)?
    public let onSplit: ([InlineSpan], [InlineSpan]) -> Void
    public let onMergePrevious: () -> Void
    public let onMoveFocusUp: (_ preferredX: CGFloat) -> Void
    public let onMoveFocusDown: (_ preferredX: CGFloat) -> Void
    public let onMoveFocusLeft: () -> Void
    public let onMoveFocusRight: () -> Void
    public let onIndentChange: (Int) -> Void
    public let onInsertBelow: () -> Void
    public let onInsertBlock: ((String) -> Void)?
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
    public let onOpenWikiLink: ((String) -> Void)?
    public let onUndo: () -> Void
    public let onRedo: () -> Void
    public let onStartBlockDrag: (NSPoint) -> Bool
    public let onUpdateBlockDrag: (NSPoint) -> Void
    public let onEndBlockDrag: (NSPoint) -> Void
    public let onCancelBlockDrag: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()
    @StateObject private var rawRevealModel = DotfilesHoverModel()
    @NotesViewState private var toggleExpanded: Bool = true

    public init(
        block: MarkdownBlock,
        index: Int,
        numberedIndex: Int,
        pageURL: URL,
        bodyFontSize: Double = NotesEditorTypography.defaultBodySize,
        headingChecklistStats: ChecklistRunStats? = nil,
        standaloneChecklistStats: ChecklistRunStats? = nil,
        isFocused: Bool,
        focusRequestToken: UInt64 = 0,
        focusCaretTarget: BlockCaretTarget = .end,
        isSlashMenuActive: Bool = false,
        isWikiMenuActive: Bool = false,
        preserveSelectionWhenUnfocused: Bool = false,
        isMultiSelected: Bool,
        isFindMatch: Bool = false,
        isActiveFindMatch: Bool = false,
        isOutlineHighlighted: Bool = false,
        isFocusMode: Bool = false,
        canMoveUp: Bool = true,
        canMoveDown: Bool = true,
        isBeingDragged: Bool = false,
        isAnyDragActive: Bool = false,
        store: NotesWorkspaceStore? = nil,
        theme: NotesThemePalette,
        onFocus: @escaping (Bool) -> Void,
        onUpdate: @escaping (MarkdownBlockKind, String?) -> Void,
        onSelectionChange: @escaping (NSRange) -> Void,
        onPrefixConvert: @escaping (PrefixConversionResult) -> Void,
        onSlashTrigger: @escaping (String?) -> Void,
        onWikiTrigger: ((NotesWikiLinkHelper.WikiLinkAutocompleteMatch?) -> Void)? = nil,
        onSplit: @escaping ([InlineSpan], [InlineSpan]) -> Void,
        onMergePrevious: @escaping () -> Void,
        onMoveFocusUp: @escaping (CGFloat) -> Void,
        onMoveFocusDown: @escaping (CGFloat) -> Void,
        onMoveFocusLeft: @escaping () -> Void = {},
        onMoveFocusRight: @escaping () -> Void = {},
        onIndentChange: @escaping (Int) -> Void,
        onInsertBelow: @escaping () -> Void,
        onInsertBlock: ((String) -> Void)? = nil,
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
        onOpenWikiLink: ((String) -> Void)? = nil,
        onUndo: @escaping () -> Void,
        onRedo: @escaping () -> Void,
        onStartBlockDrag: @escaping (NSPoint) -> Bool = { _ in false },
        onUpdateBlockDrag: @escaping (NSPoint) -> Void = { _ in },
        onEndBlockDrag: @escaping (NSPoint) -> Void = { _ in },
        onCancelBlockDrag: @escaping () -> Void = {}
    ) {
        self.block = block
        self.index = index
        self.numberedIndex = numberedIndex
        self.pageURL = pageURL
        self.bodyFontSize = bodyFontSize
        self.headingChecklistStats = headingChecklistStats
        self.standaloneChecklistStats = standaloneChecklistStats
        self.isFocused = isFocused
        self.focusRequestToken = focusRequestToken
        self.focusCaretTarget = focusCaretTarget
        self.isSlashMenuActive = isSlashMenuActive
        self.isWikiMenuActive = isWikiMenuActive
        self.preserveSelectionWhenUnfocused = preserveSelectionWhenUnfocused
        self.isMultiSelected = isMultiSelected
        self.isFindMatch = isFindMatch
        self.isActiveFindMatch = isActiveFindMatch
        self.isOutlineHighlighted = isOutlineHighlighted
        self.isFocusMode = isFocusMode
        self.canMoveUp = canMoveUp
        self.canMoveDown = canMoveDown
        self.isBeingDragged = isBeingDragged
        self.isAnyDragActive = isAnyDragActive
        self.store = store
        self.theme = theme
        self.onFocus = onFocus
        self.onUpdate = onUpdate
        self.onSelectionChange = onSelectionChange
        self.onPrefixConvert = onPrefixConvert
        self.onSlashTrigger = onSlashTrigger
        self.onWikiTrigger = onWikiTrigger
        self.onSplit = onSplit
        self.onMergePrevious = onMergePrevious
        self.onMoveFocusUp = onMoveFocusUp
        self.onMoveFocusDown = onMoveFocusDown
        self.onMoveFocusLeft = onMoveFocusLeft
        self.onMoveFocusRight = onMoveFocusRight
        self.onIndentChange = onIndentChange
        self.onInsertBelow = onInsertBelow
        self.onInsertBlock = onInsertBlock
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
        self.onOpenWikiLink = onOpenWikiLink
        self.onUndo = onUndo
        self.onRedo = onRedo
        self.onStartBlockDrag = onStartBlockDrag
        self.onUpdateBlockDrag = onUpdateBlockDrag
        self.onEndBlockDrag = onEndBlockDrag
        self.onCancelBlockDrag = onCancelBlockDrag
    }

    private var typography: NotesEditorTypography {
        NotesEditorTypography(editorFontSize: bodyFontSize)
    }

    private var gutterOpacity: Double {
        if isBeingDragged { return 0.001 }
        if isAnyDragActive { return 0 }
        if hoverModel.isHovered || isMultiSelected { return 1.0 }
        if !isFocusMode && isFocused { return 0.55 }
        return 0
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let standaloneStats = standaloneChecklistStats {
                standaloneChecklistProgressBar(standaloneStats)
                    .padding(.leading, NotesEditorMetrics.gutterWidth + 6)
                    .padding(.top, 6)
                    .padding(.bottom, 2)
                    .opacity(isBeingDragged ? 0 : 1)
            }

            HStack(alignment: .top, spacing: 6) {
                // Hover / focus left gutter (`+` insert block menu & native AppKit drag/options handle)
                HStack(spacing: 2) {
                    insertGutterButton
                        .opacity(isBeingDragged ? 0 : 1)

                    BlockDragHandleView(
                        theme: theme,
                        isDraggingThisBlock: isBeingDragged,
                        canMoveUp: canMoveUp,
                        canMoveDown: canMoveDown,
                        onTurnInto: onTurnInto,
                        onDuplicate: onDuplicate,
                        onMoveUp: onMoveUp,
                        onMoveDown: onMoveDown,
                        onDelete: onDelete,
                        onDragStart: onStartBlockDrag,
                        onDragMove: onUpdateBlockDrag,
                        onDragEnd: onEndBlockDrag,
                        onDragCancel: onCancelBlockDrag
                    )
                    .frame(width: 16, height: 22)
                }
                .frame(width: NotesEditorMetrics.gutterWidth, alignment: .trailing)
                .opacity(gutterOpacity)
                .padding(.top, topHandleOffset)

                // Block content (for text-editable blocks and tables, inner controls handle clicks/drags directly)
                if block.kind.isTextEditable || isTableBlock {
                    blockContent
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .opacity(isBeingDragged ? 0 : 1)
                } else {
                    blockContent
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .opacity(isBeingDragged ? 0 : 1)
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
                    .fill(isBeingDragged ? .clear : rowHighlightFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                    .strokeBorder(isBeingDragged ? .clear : rowHighlightStroke, lineWidth: 1)
            )
        }
        .onHover { hoverModel.isHovered = $0 }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard Self.shouldHandleAsFileDrop(providers: providers) else { return false }
            return Self.loadDroppedImageURLs(from: providers) { urls, rejectedCount in
                _ = onDropImageURLs(urls, rejectedCount)
            }
        }
    }

    @ViewBuilder
    private var insertGutterButton: some View {
        if let onInsertBlock {
            Menu {
                ForEach(SlashCommandItem.all) { item in
                    Button {
                        onInsertBlock(item.id)
                    } label: {
                        Label(item.title, systemImage: item.systemImage)
                    }
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.fgSubtleColor)
                    .frame(width: 18, height: 22)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 18)
            .accessibilityLabel("Insert block below")
            .help("Insert block below")
        } else {
            Button(action: onInsertBelow) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.fgSubtleColor)
                    .frame(width: 18, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 4))
            .accessibilityLabel("Insert block below")
            .help("Add block below")
        }
    }

    private var rowHighlightFill: Color {
        if isMultiSelected {
            return theme.selectionBgColor.opacity(0.65)
        }
        if isActiveFindMatch {
            return theme.statusForegroundColor(for: .yellow).opacity(theme.isDark ? 0.24 : 0.30)
        }
        if isFindMatch {
            return theme.statusForegroundColor(for: .yellow).opacity(theme.isDark ? 0.12 : 0.16)
        }
        if isOutlineHighlighted {
            return theme.accentColor.opacity(theme.isDark ? 0.16 : 0.12)
        }
        return .clear
    }

    private var rowHighlightStroke: Color {
        if isActiveFindMatch {
            return theme.statusForegroundColor(for: .yellow)
        }
        if isOutlineHighlighted {
            return theme.accentColor.opacity(0.55)
        }
        return .clear
    }

    private var isTableBlock: Bool {
        if case let .rawMarkdown(raw) = block.kind {
            return NotesTable.parse(raw) != nil
        }
        return false
    }

    private var topHandleOffset: CGFloat {
        switch block.kind {
        case .heading(1, _): return 6
        case .heading(2, _): return 4
        case .heading(3, _), .heading(4, _): return 2
        case .diagram, .image: return 10
        case .callout, .codeBlock, .toggle: return 8
        case .quote: return 4
        default: return 2
        }
    }

    private var verticalPadding: CGFloat {
        switch block.kind {
        case .heading(1, _): return 8
        case .heading(2, _): return 6
        case .heading(3, _), .heading(4, _): return 4
        case .diagram, .image, .codeBlock, .callout, .toggle: return 8
        case .quote: return 6
        case .checklistItem: return 2.5
        default: return 3.5
        }
    }

    @ViewBuilder
    private var blockContent: some View {
        let typo = typography
        switch block.kind {
        case let .paragraph(spans):
            editableText(
                spans: spans,
                fontSize: typo.bodySize,
                weight: .regular,
                placeholder: isFocused ? "Start writing, or type '/' for blocks…" : ""
            ) { newSpans in
                onUpdate(.paragraph(newSpans), "block-\(block.id)")
            }

        case let .heading(level, spans):
            let size: CGFloat = switch level {
            case 1: typo.h1Size
            case 2: typo.h2Size
            case 3: typo.h3Size
            default: typo.h4Size
            }
            let weight: NSFont.Weight = (level == 1 || level == 4) ? .bold : .semibold
            HStack(alignment: .top, spacing: 10) {
                editableText(spans: spans, fontSize: size, weight: weight, placeholder: "Heading \(level)") { newSpans in
                    onUpdate(.heading(level: level, newSpans), "block-\(block.id)")
                }
                if let stats = headingChecklistStats {
                    headingChecklistProgressBadge(stats)
                        .padding(.top, max(3, round((size - 11) * 0.45)))
                }
            }
            .padding(.top, level == 1 ? 8 : (level == 2 ? 6 : 4))

        case let .bulletItem(indent, spans):
            HStack(alignment: .top, spacing: 8) {
                Text(indent == 0 ? "•" : (indent == 1 ? "◦" : "▪"))
                    .font(.system(size: indent == 0 ? typo.bodySize + 1 : typo.bodySize - 1, weight: .semibold))
                    .foregroundStyle(theme.accentForegroundColor)
                    .frame(width: 14, height: ceil(typo.bodySize * 1.48), alignment: .center)
                editableText(spans: spans, fontSize: typo.bodySize, weight: .regular, placeholder: "List item") { newSpans in
                    onUpdate(.bulletItem(indent: indent, newSpans), "block-\(block.id)")
                }
            }
            .padding(.leading, CGFloat(indent) * 20)

        case let .numberedItem(indent, spans):
            HStack(alignment: .top, spacing: 8) {
                Text("\(numberedIndex).")
                    .font(.system(size: max(12, typo.bodySize - 0.5), weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(minWidth: 18, minHeight: ceil(typo.bodySize * 1.48), alignment: .trailing)
                editableText(spans: spans, fontSize: typo.bodySize, weight: .regular, placeholder: "List item") { newSpans in
                    onUpdate(.numberedItem(indent: indent, newSpans), "block-\(block.id)")
                }
            }
            .padding(.leading, CGFloat(indent) * 20)

        case let .checklistItem(indent, checked, spans):
            HStack(alignment: .top, spacing: 10) {
                Button {
                    onUpdate(.checklistItem(indent: indent, checked: !checked, spans), nil)
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .fill(checked ? theme.accentColor : Color.clear)
                            .frame(width: 16, height: 16)
                            .overlay(
                                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                    .strokeBorder(
                                        checked ? theme.accentColor : theme.fgSubtleColor.opacity(0.8),
                                        lineWidth: 1.3
                                    )
                            )
                        if checked {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(theme.onAccentColor)
                        }
                    }
                    .frame(width: 18, height: ceil(typo.checklistSize * 1.48), alignment: .center)
                    .contentShape(Rectangle())
                }
                .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 4.5))
                .accessibilityLabel(checked ? "Completed to-do" : "Incomplete to-do")
                .accessibilityValue(checked ? "Checked" : "Unchecked")

                editableText(
                    spans: spans,
                    fontSize: typo.checklistSize,
                    weight: .regular,
                    placeholder: "To-do",
                    strikethroughAll: checked
                ) { newSpans in
                    onUpdate(.checklistItem(indent: indent, checked: checked, newSpans), "block-\(block.id)")
                }
            }
            .padding(.leading, CGFloat(indent) * 20)

        case let .quote(spans):
            HStack(alignment: .top, spacing: 14) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(theme.accentColor.opacity(0.85))
                    .frame(width: 3)
                editableText(
                    spans: spans,
                    fontSize: typo.quoteSize,
                    weight: .regular,
                    placeholder: "Quotation",
                    useSerifFont: true,
                    italicBase: true
                ) { newSpans in
                    onUpdate(.quote(newSpans), "block-\(block.id)")
                }
            }
            .padding(.vertical, 4)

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
                    Menu {
                        ForEach(CalloutKind.allCases, id: \.rawValue) { k in
                            Button {
                                onUpdate(.callout(kind: k, title: title, body: bodySpans), nil)
                            } label: {
                                Label(k.displayName, systemImage: k.sfSymbol)
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: kind.sfSymbol)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(accent)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundStyle(accent.opacity(0.65))
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(accent.opacity(theme.isDark ? 0.14 : 0.10))
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Change callout type")

                    TextField(
                        kind.displayName,
                        text: Binding(
                            get: { title ?? "" },
                            set: { newValue in
                                onUpdate(
                                    .callout(
                                        kind: kind,
                                        title: MarkdownBlock.normalizedCalloutTitle(newValue),
                                        body: bodySpans
                                    ),
                                    "callout-title-\(block.id)"
                                )
                            }
                        )
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(accent)
                    .accessibilityLabel("Callout title")
                }
                editableText(spans: bodySpans, fontSize: typo.calloutBodySize, weight: .regular, placeholder: "Write note details…") { newSpans in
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

        case let .toggle(summarySpans, bodySpans):
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            toggleExpanded.toggle()
                        }
                    } label: {
                        Image(systemName: toggleExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(theme.accentForegroundColor)
                            .frame(width: 18, height: ceil(typo.bodySize * 1.48), alignment: .center)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 4))
                    .accessibilityLabel(toggleExpanded ? "Collapse toggle section" : "Expand toggle section")

                    editableText(
                        spans: summarySpans,
                        fontSize: typo.bodySize,
                        weight: .semibold,
                        placeholder: "Toggle heading"
                    ) { newSummary in
                        onUpdate(.toggle(summary: newSummary, body: bodySpans), "toggle-summary-\(block.id)")
                    }
                }

                if toggleExpanded {
                    editableText(
                        spans: bodySpans,
                        fontSize: typo.calloutBodySize,
                        weight: .regular,
                        placeholder: "Collapsible details…"
                    ) { newBody in
                        onUpdate(.toggle(summary: summarySpans, body: newBody), "toggle-body-\(block.id)")
                    }
                    .padding(.leading, 26)
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .fill(theme.bg1Color.opacity(theme.isDark ? 0.72 : 0.85))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
            )

        case let .codeBlock(language, code):
            NotesCodeBlockView(
                blockID: block.id,
                language: language,
                code: code,
                fontSize: typo.codeSize,
                theme: theme
            ) { newLang, newCode, coalesceKey in
                onUpdate(.codeBlock(language: newLang, code: newCode), coalesceKey)
            }

        case .divider:
            DotfilesDivider(theme: theme)
                .padding(.vertical, 12)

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
            if let table = NotesTable.parse(raw) {
                NotesTableView(
                    table: table,
                    blockID: block.id,
                    theme: theme,
                    bodyFontSize: bodyFontSize,
                    onOpenWikiLink: onOpenWikiLink
                ) { updated, key in
                    onUpdate(.rawMarkdown(updated.markdown()), key)
                }
                .padding(.vertical, 4)
            } else {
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
    }

    private func headingChecklistProgressBadge(_ stats: ChecklistRunStats) -> some View {
        HStack(spacing: 4) {
            if stats.isComplete {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(theme.statusForegroundColor(for: .green))
                    .accessibilityHidden(true)
            }
            Text(stats.label)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(stats.isComplete ? theme.statusForegroundColor(for: .green) : theme.fgMutedColor)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(stats.completed) of \(stats.total) tasks completed")
    }

    private func standaloneChecklistProgressBar(_ stats: ChecklistRunStats) -> some View {
        HStack(spacing: 8) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(theme.bg2Color)
                    Capsule()
                        .fill(stats.isComplete ? theme.statusForegroundColor(for: .green) : theme.accentColor)
                        .frame(width: max(0, geo.size.width * CGFloat(stats.fraction)))
                }
            }
            .frame(width: 56, height: 3.5)

            Text(stats.label)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(stats.isComplete ? theme.statusForegroundColor(for: .green) : theme.fgMutedColor)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(stats.completed) of \(stats.total) tasks completed")
    }

    @ViewBuilder
    private func editableText(
        spans: [InlineSpan],
        fontSize: CGFloat,
        weight: NSFont.Weight,
        placeholder: String,
        strikethroughAll: Bool = false,
        useSerifFont: Bool = false,
        italicBase: Bool = false,
        onChange: @escaping ([InlineSpan]) -> Void
    ) -> some View {
        InlineRichTextView(
            spans: spans,
            placeholder: placeholder,
            fontSize: fontSize,
            fontWeight: weight,
            strikethroughAll: strikethroughAll,
            useSerifFont: useSerifFont,
            italicBase: italicBase,
            theme: theme,
            isFocused: isFocused,
            focusRequestToken: isFocused ? focusRequestToken : 0,
            focusCaretTarget: focusCaretTarget,
            isSlashMenuActive: isSlashMenuActive,
            isWikiMenuActive: isWikiMenuActive,
            preserveSelectionWhenUnfocused: preserveSelectionWhenUnfocused,
            onDidFocus: { onFocus(false) },
            onShiftClickBlock: { onFocus(true) },
            onSpansChange: onChange,
            onSelectionChange: onSelectionChange,
            onPrefixConvert: onPrefixConvert,
            onSlashTrigger: onSlashTrigger,
            onWikiTrigger: onWikiTrigger,
            onSplitBlock: onSplit,
            onMergePrevious: onMergePrevious,
            onMoveFocusUp: onMoveFocusUp,
            onMoveFocusDown: onMoveFocusDown,
            onMoveFocusLeft: onMoveFocusLeft,
            onMoveFocusRight: onMoveFocusRight,
            onIndentChange: onIndentChange,
            onPasteImages: onPasteImages,
            onOpenWikiLink: onOpenWikiLink,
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
