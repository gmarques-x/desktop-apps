import AppKit
import NotesCore
import SwiftUI

// MARK: - Reusable Template Picker

public struct DiagramTemplatePickerView: View {
    let hasExistingContent: Bool
    let theme: NotesThemePalette
    let onSelect: (DiagramTemplate, DiagramTemplateInsertMode) -> Void
    let onClose: () -> Void

    @NotesViewState private var selectedCategory: DiagramTemplateCategory? = nil
    @NotesViewState private var insertMode: DiagramTemplateInsertMode

    public init(
        hasExistingContent: Bool,
        theme: NotesThemePalette,
        onSelect: @escaping (DiagramTemplate, DiagramTemplateInsertMode) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.hasExistingContent = hasExistingContent
        self.theme = theme
        self.onSelect = onSelect
        self.onClose = onClose
        _insertMode = State(initialValue: hasExistingContent ? .append : .replace)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.accentForegroundColor)
                Text("Diagram Templates")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.fgOnBg1Color)
                Spacer()
                if hasExistingContent {
                    HStack(spacing: 2) {
                        modeChip("Insert", mode: .append)
                        modeChip("Replace", mode: .replace)
                    }
                    .padding(2)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(theme.bgDimColor)
                    )
                }
                DotfilesIconButton(
                    systemName: "xmark",
                    tooltip: "Close",
                    size: .inline,
                    iconSize: 10,
                    surface: .bg1,
                    theme: theme,
                    action: onClose
                )
            }

            // Category filter pills
            HStack(spacing: 4) {
                categoryPill(nil, title: "All")
                ForEach(DiagramTemplateCategory.allCases, id: \.rawValue) { cat in
                    categoryPill(cat, title: cat.displayName)
                }
            }

            DotfilesDivider(theme: theme, subtle: true)

            let templates = DiagramTemplateCatalog.templates(in: selectedCategory)
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(templates) { template in
                        templateCard(template)
                    }
                }
            }
            .frame(maxHeight: 290)
        }
        .padding(12)
        .frame(width: 400)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.bg1Color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
        )
        .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.36, lightOpacity: 0.16), radius: 18, y: 6)
    }

    private func modeChip(_ title: String, mode: DiagramTemplateInsertMode) -> some View {
        let active = insertMode == mode
        return Button(title) {
            insertMode = mode
        }
        .buttonStyle(.plain)
        .font(.system(size: 10.5, weight: active ? .semibold : .medium))
        .foregroundStyle(active ? theme.accentForegroundColor : theme.fgMutedColor)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(active ? theme.bg1Color : Color.clear)
        )
    }

    private func categoryPill(_ category: DiagramTemplateCategory?, title: String) -> some View {
        let active = selectedCategory == category
        return Button(title) {
            selectedCategory = category
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: active ? .semibold : .medium))
        .foregroundStyle(active ? theme.accentForegroundColor : theme.fgMutedColor)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(active ? theme.accentColor.opacity(0.16) : theme.bgDimColor.opacity(0.65))
        )
    }

    private func templateCard(_ template: DiagramTemplate) -> some View {
        Button {
            onSelect(template, hasExistingContent ? insertMode : .replace)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: template.sfSymbol)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(theme.accentForegroundColor)
                    Text(template.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.fgOnBgColor)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }

                Text(template.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.fgMutedColor)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Text("\(template.nodeSpecs.count) nodes")
                    Text("•")
                    Text("\(template.edgeSpecs.count) links")
                }
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(theme.fgSubtleColor)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(theme.bgColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
            )
        }
        .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 8, hoverTint: theme.rowHoverColor))
    }
}

// MARK: - Linked Note Picker

public struct DiagramLinkedNoteCandidate: Identifiable, Equatable, Sendable {
    public var id: String { relativePath }
    public let relativePath: String
    public let title: String
    public let bookName: String
    public let chapterName: String
    public let url: URL
}

public struct DiagramLinkedNotePickerView: View {
    let candidates: [DiagramLinkedNoteCandidate]
    let existingPaths: Set<String>
    let title: String
    let theme: NotesThemePalette
    let onPick: (DiagramLinkedNoteCandidate) -> Void
    let onClose: () -> Void

    @NotesViewState private var query: String = ""

    public init(
        candidates: [DiagramLinkedNoteCandidate],
        existingPaths: Set<String>,
        title: String = "Insert Linked Note",
        theme: NotesThemePalette,
        onPick: @escaping (DiagramLinkedNoteCandidate) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.candidates = candidates
        self.existingPaths = existingPaths
        self.title = title
        self.theme = theme
        self.onPick = onPick
        self.onClose = onClose
    }

    private var filtered: [DiagramLinkedNoteCandidate] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return candidates }
        return candidates.filter { item in
            item.title.localizedCaseInsensitiveContains(q)
                || item.bookName.localizedCaseInsensitiveContains(q)
                || item.chapterName.localizedCaseInsensitiveContains(q)
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.accentForegroundColor)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.fgOnBg1Color)
                Spacer()
                DotfilesIconButton(
                    systemName: "xmark",
                    tooltip: "Close",
                    size: .inline,
                    iconSize: 10,
                    surface: .bg1,
                    theme: theme,
                    action: onClose
                )
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.fgSubtleColor)
                TextField("Filter notes in library…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.fgOnBgColor)
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.fgSubtleColor)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(theme.bgColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
            )

            DotfilesDivider(theme: theme, subtle: true)

            if filtered.isEmpty {
                VStack(spacing: 6) {
                    Text(candidates.isEmpty ? "No notes found in this library yet." : "No matching notes")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.fgMutedColor)
                }
                .frame(maxWidth: .infinity, minHeight: 96)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(filtered) { item in
                            let alreadyPlaced = existingPaths.contains(item.relativePath)
                            Button {
                                onPick(item)
                            } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: "doc.text")
                                        .font(.system(size: 12))
                                        .foregroundStyle(theme.accentForegroundColor)
                                        .frame(width: 16)

                                    VStack(alignment: .leading, spacing: 1.5) {
                                        Text(item.title)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(theme.fgOnBg1Color)
                                            .lineLimit(1)
                                        Text("\(item.bookName)  /  \(item.chapterName)")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(theme.fgSubtleColor)
                                            .lineLimit(1)
                                    }

                                    Spacer(minLength: 6)

                                    if alreadyPlaced {
                                        Text("On canvas")
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(theme.fgSubtleColor)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(
                                                Capsule().fill(theme.bgDimColor)
                                            )
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 7, hoverTint: theme.cardRowHoverColor))
                        }
                    }
                }
                .frame(maxHeight: 260)
            }

            Text("Links store safe relative paths inside your library without copying note text.")
                .font(.system(size: 10.5))
                .foregroundStyle(theme.fgSubtleColor)
        }
        .padding(12)
        .frame(width: 340)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.bg1Color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
        )
        .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.36, lightOpacity: 0.16), radius: 18, y: 6)
    }
}

// MARK: - Return-Aware Linked Page Preview (Read-Only)

public struct DiagramLinkedPageView: View {
    let pageURL: URL
    let relativePath: String
    let diagramTitle: String
    let library: NotesLibraryStore
    let theme: NotesThemePalette
    let onReturnToDiagram: () -> Void
    let onOpenInWorkspace: () -> Void

    @NotesViewState private var document: MarkdownDocument?
    @NotesViewState private var loadError: String?

    public init(
        pageURL: URL,
        relativePath: String,
        diagramTitle: String,
        library: NotesLibraryStore,
        theme: NotesThemePalette,
        onReturnToDiagram: @escaping () -> Void,
        onOpenInWorkspace: @escaping () -> Void
    ) {
        self.pageURL = pageURL
        self.relativePath = relativePath
        self.diagramTitle = diagramTitle
        self.library = library
        self.theme = theme
        self.onReturnToDiagram = onReturnToDiagram
        self.onOpenInWorkspace = onOpenInWorkspace
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Dedicated Return & Preview Header Bar
            HStack(spacing: 10) {
                Button {
                    onReturnToDiagram()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10.5, weight: .bold))
                        Text("Back to “\(diagramTitle.isEmpty ? "Diagram" : diagramTitle)”")
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(theme.accentForegroundColor)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                            .fill(theme.accentColor.opacity(0.14))
                    )
                }
                .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: DotfilesDesignTokens.controlRadius))
                .help("Return to Diagram (Esc / ⌘[)")

                DotfilesDivider(theme: theme, axis: .vertical).frame(height: 16)

                if let loc = DiagramNoteLink.locationComponents(for: relativePath) {
                    HStack(spacing: 4) {
                        Text(loc.book)
                            .foregroundStyle(theme.fgMutedColor)
                        Text("/")
                            .foregroundStyle(theme.fgSubtleColor)
                        Text(loc.chapter)
                            .foregroundStyle(theme.fgMutedColor)
                        Text("/")
                            .foregroundStyle(theme.fgSubtleColor)
                        Text(NotesLibraryStore.displayTitle(for: pageURL))
                            .fontWeight(.semibold)
                            .foregroundStyle(theme.fgOnBgDimColor)
                    }
                    .font(.system(size: 12))
                    .lineLimit(1)
                } else {
                    Text(NotesLibraryStore.displayTitle(for: pageURL))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.fgOnBgDimColor)
                        .lineLimit(1)
                }

                Spacer()

                HStack(spacing: 4) {
                    Image(systemName: "eye")
                        .font(.system(size: 10.5, weight: .medium))
                    Text("Read-only preview")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(theme.fgMutedColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule()
                        .fill(theme.bg1Color.opacity(0.85))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                )

                Button {
                    onOpenInWorkspace()
                } label: {
                    HStack(spacing: 5) {
                        Text("Open in Notes Editor")
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 11, weight: .semibold))
                    }
                }
                .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
                .help("Open this page in the main Notes editor to make changes")
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(theme.bgDimColor)
            .overlay(alignment: .bottom) {
                DotfilesDivider(theme: theme, subtle: true)
            }

            // Read-only linked page content
            if let loadError {
                VStack(spacing: 12) {
                    Image(systemName: "doc.questionmark")
                        .font(.system(size: 28))
                        .foregroundStyle(theme.statusForegroundColor(for: .orange))
                    Text(loadError)
                        .font(.system(size: 13))
                        .foregroundStyle(theme.fgMutedColor)
                    Button("Return to Diagram") {
                        onReturnToDiagram()
                    }
                    .buttonStyle(SuiteButtonStyle(.primary, size: .regular, theme: theme))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.bgColor)
            } else if let doc = document {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(doc.title)
                            .font(.system(size: 28, weight: .bold, design: .serif))
                            .foregroundStyle(theme.fgOnBgColor)
                            .padding(.bottom, 4)

                        DotfilesDivider(theme: theme, subtle: true)
                            .padding(.bottom, 6)

                        if doc.blocks.isEmpty {
                            Text("This note is empty.")
                                .font(.system(size: 14))
                                .foregroundStyle(theme.fgSubtleColor)
                                .padding(.vertical, 8)
                        } else {
                            let numberedMap = computeNumberedMap(doc.blocks)
                            ForEach(doc.blocks) { block in
                                renderedBlock(block, numberedIndex: numberedMap[block.id] ?? 1)
                            }
                        }
                    }
                    .frame(maxWidth: 720, alignment: .leading)
                    .padding(.horizontal, 44)
                    .padding(.vertical, 32)
                    .frame(maxWidth: .infinity)
                }
                .background(theme.bgColor)
            }
        }
        .onAppear { loadFromDisk() }
        .onChange(of: pageURL) { _, _ in loadFromDisk() }
    }

    private func loadFromDisk() {
        do {
            document = try library.readPage(at: pageURL)
            loadError = nil
        } catch {
            document = nil
            loadError = error.localizedDescription
        }
    }

    private func computeNumberedMap(_ blocks: [MarkdownBlock]) -> [UUID: Int] {
        var result: [UUID: Int] = [:]
        var counters: [Int: Int] = [:]
        for block in blocks {
            if case let .numberedItem(indent, _) = block.kind {
                for key in counters.keys where key > indent { counters.removeValue(forKey: key) }
                let next = (counters[indent] ?? 0) + 1
                counters[indent] = next
                result[block.id] = next
            } else {
                counters.removeAll()
            }
        }
        return result
    }

    @ViewBuilder
    private func renderedBlock(_ block: MarkdownBlock, numberedIndex: Int) -> some View {
        switch block.kind {
        case let .paragraph(spans):
            Text(attributed(from: spans, baseSize: 14.5))
                .lineSpacing(5)
                .foregroundStyle(theme.fgOnBgColor)
                .textSelection(.enabled)

        case let .heading(level, spans):
            let size: CGFloat = switch level {
            case 1: 22
            case 2: 18
            case 3: 15.5
            default: 14.5
            }
            Text(attributed(from: spans, baseSize: size, weight: (level == 1 || level == 4) ? .bold : .semibold))
                .foregroundStyle(theme.fgOnBgColor)
                .padding(.top, level == 1 ? 10 : 6)
                .textSelection(.enabled)

        case let .bulletItem(indent, spans):
            HStack(alignment: .top, spacing: 8) {
                Text(indent == 0 ? "•" : (indent == 1 ? "◦" : "▪"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.accentForegroundColor)
                    .frame(width: 14)
                Text(attributed(from: spans, baseSize: 14.5))
                    .foregroundStyle(theme.fgOnBgColor)
                    .textSelection(.enabled)
            }
            .padding(.leading, CGFloat(indent) * 18)

        case let .numberedItem(indent, spans):
            HStack(alignment: .top, spacing: 8) {
                Text("\(numberedIndex).")
                    .font(.system(size: 13.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(minWidth: 18, alignment: .trailing)
                Text(attributed(from: spans, baseSize: 14.5))
                    .foregroundStyle(theme.fgOnBgColor)
                    .textSelection(.enabled)
            }
            .padding(.leading, CGFloat(indent) * 18)

        case let .checklistItem(indent, checked, spans):
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14.5))
                    .foregroundStyle(checked ? theme.statusForegroundColor(for: .green) : theme.fgMutedColor)
                    .padding(.top, 2)
                    .accessibilityLabel(checked ? "Completed task" : "Incomplete task")

                Text(attributed(from: spans, baseSize: 14.5, strikethroughAll: checked))
                    .foregroundStyle(checked ? theme.fgMutedColor : theme.fgOnBgColor)
                    .textSelection(.enabled)
            }
            .padding(.leading, CGFloat(indent) * 18)

        case let .quote(spans):
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(theme.accentColor.opacity(0.75))
                    .frame(width: 3)
                Text(attributed(from: spans, baseSize: 14.5))
                    .italic()
                    .foregroundStyle(theme.fgMutedColor)
                    .textSelection(.enabled)
            }
            .padding(.vertical, 2)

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
                HStack(spacing: 6) {
                    Image(systemName: kind.sfSymbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(title ?? kind.displayName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(accent)
                }
                Text(attributed(from: bodySpans, baseSize: 13.5))
                    .foregroundStyle(theme.fgOnBgColor)
                    .textSelection(.enabled)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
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
                HStack(spacing: 6) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(theme.accentForegroundColor)
                    Text(attributed(from: summarySpans, baseSize: 14, weight: .semibold))
                        .foregroundStyle(theme.fgOnBgColor)
                        .textSelection(.enabled)
                }
                if !bodySpans.isEmpty {
                    Text(attributed(from: bodySpans, baseSize: 13.5))
                        .foregroundStyle(theme.fgMutedColor)
                        .padding(.leading, 18)
                        .textSelection(.enabled)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .fill(theme.bg1Color)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
            )

        case let .codeBlock(language, code):
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(language.isEmpty ? "code" : language)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(theme.fgMutedColor)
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
                .padding(.vertical, 6)
                .background(theme.bg2Color.opacity(0.55))

                ScrollView(.horizontal, showsIndicators: false) {
                    Text(
                        NotesCodeBlockView.highlightedAttributedString(
                            code: code,
                            languageTag: language,
                            fontSize: 12.5,
                            theme: theme
                        )
                    )
                    .textSelection(.enabled)
                    .padding(10)
                }
            }
            .background(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius).fill(theme.bg1Color))
            .overlay(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius).strokeBorder(theme.cardBorderColor, lineWidth: 1))

        case .divider:
            DotfilesDivider(theme: theme)
                .padding(.vertical, 6)

        case let .diagram(title, _):
            HStack(spacing: 8) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .foregroundStyle(theme.accentForegroundColor)
                Text(title.isEmpty ? "Embedded Diagram" : title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(theme.fgOnBg1Color)
                Spacer()
                Text("Diagram block")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.fgSubtleColor)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(theme.bg1Color))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.cardBorderColor, lineWidth: 1))

        case let .image(alt, relativePath):
            let chapterURL = pageURL.deletingLastPathComponent()
            if let imgURL = NotesLibraryStore.validatedInlineImageURL(relativePath: relativePath, inChapter: chapterURL),
               let nsImage = NSImage(contentsOf: imgURL) {
                Image(nsImage: nsImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                Text(alt.isEmpty ? "Image: \(relativePath)" : alt)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.fgMutedColor)
            }

        default:
            let fallback = block.kind.plainText
            if !fallback.isEmpty {
                Text(fallback)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(theme.fgMutedColor)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(theme.bg1Color))
                    .textSelection(.enabled)
            }
        }
    }

    private func attributed(
        from spans: [InlineSpan],
        baseSize: CGFloat,
        weight: Font.Weight = .regular,
        strikethroughAll: Bool = false
    ) -> AttributedString {
        var result = AttributedString()
        for span in spans {
            var part = AttributedString(span.text)
            if span.styles.contains(.code) {
                part.swiftUI.font = .system(size: max(11, baseSize - 1), design: .monospaced)
                part.swiftUI.backgroundColor = theme.bg2Color.opacity(0.65)
            } else {
                var font = Font.system(size: baseSize, weight: span.styles.contains(.bold) ? .bold : weight)
                if span.styles.contains(.italic) {
                    font = font.italic()
                }
                part.swiftUI.font = font
            }
            if strikethroughAll || span.styles.contains(.strikethrough) {
                part.swiftUI.strikethroughStyle = .single
            }
            if let rawURL = span.linkURL, let url = URL(string: rawURL),
               ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                part.link = url
                part.swiftUI.foregroundColor = theme.accentForegroundColor
            }
            result.append(part)
        }
        return result
    }
}
