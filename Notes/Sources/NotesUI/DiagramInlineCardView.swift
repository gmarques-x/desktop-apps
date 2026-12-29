import AppKit
import NotesCore
import SwiftUI

public struct DiagramInlineCardView: View {
    let fileURL: URL
    let title: String
    let theme: NotesThemePalette
    let onMaximize: () -> Void
    let store: NotesWorkspaceStore?

    @StateObject private var holder: DiagramControllerHolder
    @StateObject private var hoverModel = DotfilesHoverModel()

    public init(
        fileURL: URL,
        title: String,
        theme: NotesThemePalette,
        store: NotesWorkspaceStore? = nil,
        onMaximize: @escaping () -> Void
    ) {
        self.fileURL = fileURL
        self.title = title
        self.theme = theme
        self.store = store
        self.onMaximize = onMaximize
        _holder = StateObject(
            wrappedValue: DiagramControllerHolder(
                fileURL: fileURL,
                title: title,
                libraryRootURL: store?.library.rootURL
            )
        )
    }

    private var controller: DiagramEditorController { holder.controller }
    private var isFocusMode: Bool { store?.focusMode ?? false }
    private var effectiveCardHeight: CGFloat {
        DiagramEditorController.responsiveCardHeight(
            for: controller.document,
            availableWidth: holder.lastViewportWidth,
            isEditing: holder.isInlineEditing,
            manualOverride: controller.manualCardHeight
        )
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar

            if let err = controller.loadError {
                errorBody(err)
            } else {
                canvasBody
                if holder.isInlineEditing {
                    contextualEditingBar
                }
                resizeHandle
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.bg1Color)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    holder.isInlineEditing ? theme.accentColor.opacity(0.55) : theme.cardBorderColor,
                    lineWidth: 1
                )
        )
        .onHover { hoverModel.isHovered = $0 }
        .onAppear {
            holder.titleDraft = controller.document.title.isEmpty ? title : controller.document.title
            controller.refreshLinkedNotePreviews()
            if let store {
                let ctrl = controller
                ctrl.onError = { [weak store] msg in store?.alertErrorMessage = msg }
                holder.flushToken = store.registerFlushHandler { [weak ctrl] in
                    ctrl?.flushPendingEdits()
                }
            }
        }
        .onDisappear {
            if holder.isResizeHandleHovered {
                holder.isResizeHandleHovered = false
                NSCursor.pop()
            }
            commitTitleIfNeeded()
            controller.flushPendingEdits()
            if let token = holder.flushToken {
                store?.unregisterFlushHandler(token)
                holder.flushToken = nil
            }
        }
    }

    // MARK: - Header Bar (.dbar)

    private var headerBar: some View {
        let quietInFocus = isFocusMode && !hoverModel.isHovered && !holder.isInlineEditing

        return HStack(spacing: 8) {
            Image(systemName: "square.on.circle")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(theme.accentForegroundColor)

            if holder.isInlineEditing {
                TextField("Diagram title", text: Binding(
                    get: { holder.titleDraft },
                    set: { holder.titleDraft = $0 }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(theme.fgOnBgColor)
                .onSubmit { commitTitleIfNeeded() }
            } else {
                Text(controller.document.title.isEmpty ? title : controller.document.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(theme.fgOnBgColor)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if controller.loadError == nil {
                Button {
                    toggleInlineEditing()
                } label: {
                    Text(holder.isInlineEditing ? "Close" : "Edit diagram")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(holder.isInlineEditing ? theme.accentForegroundColor : theme.fgMutedColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(
                                    holder.isInlineEditing
                                        ? theme.accentColor.opacity(0.14)
                                        : theme.bgDimColor
                                )
                        )
                }
                .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 6, hoverTint: theme.rowHoverColor))
                .opacity(quietInFocus ? 0.55 : 1.0)
                .help(holder.isInlineEditing ? "Close inline diagram controls" : "Show inline diagram tools")
            }

            DotfilesIconButton(
                systemName: "arrow.up.left.and.arrow.down.right",
                tooltip: "Expand Diagram (⇧⌘M)",
                accessibilityLabel: "Expand Diagram",
                size: .inline,
                iconSize: 11,
                surface: .bg,
                theme: theme,
                action: {
                    commitTitleIfNeeded()
                    controller.flushPendingEdits()
                    onMaximize()
                }
            )
            .opacity(quietInFocus ? 0.55 : 1.0)
        }
        .padding(.leading, 13)
        .padding(.trailing, 8)
        .frame(minHeight: 38)
        .background(theme.bgColor)
        .overlay(alignment: .bottom) {
            DotfilesDivider(theme: theme, subtle: true)
        }
    }

    // MARK: - Subtle Dotted Canvas (.field)

    private var canvasBody: some View {
        let targetHeight = effectiveCardHeight
        return GeometryReader { geo in
            ZStack {
                DiagramCanvasView(
                    controller: controller,
                    theme: theme,
                    allowsScrollWheelPan: false,
                    onRequestInlineEdit: {
                        if !holder.isInlineEditing {
                            holder.titleDraft = controller.document.title.isEmpty ? title : controller.document.title
                            holder.isInlineEditing = true
                        }
                    },
                    onOpenLinkedNote: { node in
                        openLinkedNoteFromInline(node)
                    }
                )

                // Clean empty-canvas quick-start template bar
                if controller.document.nodes.isEmpty
                    && controller.document.edges.isEmpty
                    && controller.activeTool == .select {
                    emptyStarterOverlay(viewportSize: geo.size)
                }
            }
            .onAppear {
                updateViewportMetrics(geo.size)
                fitPreviewIfReading(viewportSize: geo.size)
            }
            .onChange(of: geo.size) { _, newSize in
                updateViewportMetrics(newSize)
                fitPreviewIfReading(viewportSize: newSize)
            }
            .onChange(of: controller.document.nodes) { _, _ in
                if !holder.isInlineEditing, let size = holder.lastViewportSize {
                    controller.fitToContent(viewportSize: size, persist: false)
                }
            }
            .onChange(of: controller.document.edges) { _, _ in
                if !holder.isInlineEditing, let size = holder.lastViewportSize {
                    controller.fitToContent(viewportSize: size, persist: false)
                }
            }
        }
        .frame(height: targetHeight)
    }

    private func emptyStarterOverlay(viewportSize: CGSize) -> some View {
        VStack(spacing: 10) {
            Text("Start with a template or draw on the canvas")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.fgMutedColor)

            HStack(spacing: 6) {
                ForEach(Array(DiagramTemplateCatalog.all.prefix(4))) { template in
                    Button {
                        controller.applyTemplate(template, mode: .replace, viewportSize: viewportSize)
                        holder.isInlineEditing = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: template.sfSymbol)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(theme.accentForegroundColor)
                            Text(template.name)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(theme.fgOnBgColor)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(theme.bgColor)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                        )
                    }
                    .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 7, hoverTint: theme.rowHoverColor))
                }
            }

            Text("Double-click anywhere to add a node, or click Expand for the full visual canvas.")
                .font(.system(size: 11))
                .foregroundStyle(theme.fgSubtleColor)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.bg1Color.opacity(0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(theme.subtleDividerColor, lineWidth: 1)
        )
    }

    // MARK: - Contextual Controls (.inputs)

    private var contextualEditingBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Row 1: Shape / connector tools + Templates / Undo / Fit / Done
            HStack(spacing: 4) {
                HStack(spacing: 2) {
                    quickTool(.select)
                    quickTool(.roundedRect)
                    quickTool(.diamond)
                    quickTool(.ellipse)
                    quickTool(.note)
                    quickTool(.connector)
                    quickTool(.line)
                }

                DotfilesDivider(theme: theme, axis: .vertical)
                    .frame(height: 15)
                    .padding(.horizontal, 3)

                Menu {
                    ForEach(DiagramTemplateCatalog.all) { template in
                        Button {
                            let mode: DiagramTemplateInsertMode = controller.document.nodes.isEmpty ? .replace : .append
                            controller.applyTemplate(template, mode: mode, viewportSize: holder.lastViewportSize)
                        } label: {
                            Label(template.name, systemImage: template.sfSymbol)
                        }
                    }
                    if !controller.document.nodes.isEmpty {
                        Divider()
                        Menu("Replace Canvas With…") {
                            ForEach(DiagramTemplateCatalog.all) { template in
                                Button(template.name) {
                                    controller.applyTemplate(template, mode: .replace, viewportSize: holder.lastViewportSize)
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("Templates")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(theme.fgOnBgColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(theme.bg1Color)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                    )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)

                DotfilesIconButton(
                    systemName: "arrow.uturn.backward",
                    tooltip: "Undo",
                    size: .inline,
                    iconSize: 10.5,
                    surface: .bg,
                    theme: theme
                ) { controller.undo() }
                .disabled(!controller.undoStack.canUndo)

                DotfilesIconButton(
                    systemName: "arrow.uturn.forward",
                    tooltip: "Redo",
                    size: .inline,
                    iconSize: 10.5,
                    surface: .bg,
                    theme: theme
                ) { controller.redo() }
                .disabled(!controller.undoStack.canRedo)

                DotfilesIconButton(
                    systemName: "viewfinder",
                    tooltip: "Fit Diagram",
                    size: .inline,
                    iconSize: 10.5,
                    surface: .bg,
                    theme: theme
                ) {
                    if let size = holder.lastViewportSize {
                        controller.fitToContent(viewportSize: size, persist: true)
                    } else {
                        controller.resetZoom()
                    }
                }

                Spacer(minLength: 6)

                Button("Done") {
                    finishInlineEditing()
                }
                .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
            }

            // Row 2: Contextual selection controls (node label + color, linked note action, or edge style)
            if let node = controller.selectedNode {
                selectedNodeStrip(node)
            } else if let edge = controller.selectedEdge {
                selectedEdgeStrip(edge)
            } else if controller.selectedNodeIDs.count > 1 {
                HStack(spacing: 10) {
                    Text("\(controller.selectedNodeIDs.count) items selected")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.fgMutedColor)
                    Spacer()
                    Button("Duplicate") { controller.duplicateSelection() }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    Button("Delete", role: .destructive) { controller.deleteSelection() }
                        .buttonStyle(SuiteButtonStyle(.dangerSubtle, size: .compact, theme: theme))
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(theme.bgColor)
        .overlay(alignment: .top) {
            DotfilesDivider(theme: theme, subtle: true)
        }
    }

    private func selectedNodeStrip(_ node: DiagramNode) -> some View {
        HStack(spacing: 8) {
            if node.kind == .linkedNote {
                let preview = controller.preview(for: node)
                Image(systemName: "doc.text")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.accentForegroundColor)
                Text(preview?.title ?? "Linked Note")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.fgOnBgColor)
                    .lineLimit(1)
                if let loc = preview?.locationSummary {
                    Text(loc)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.fgSubtleColor)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Button("Open Note") {
                    openLinkedNoteFromInline(node)
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
            } else {
                Text("Label")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.fgMutedColor)
                TextField("Node label", text: Binding(
                    get: { node.text },
                    set: { text in controller.updateNode(node.id) { $0.text = text } }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(theme.fgOnBgColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .frame(maxWidth: 190)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(theme.bg1Color)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                )

                HStack(spacing: 4) {
                    ForEach([NotesDiagramColor.blue, .green, .orange, .yellow, .purple, .aqua, .red, .neutral], id: \.rawValue) { color in
                        Button {
                            controller.updateNode(node.id) {
                                $0.strokeColor = color
                                if $0.kind != .text { $0.fillColor = color }
                            }
                        } label: {
                            Circle()
                                .fill(color.strokeColor(in: theme))
                                .frame(width: 14, height: 14)
                                .overlay(
                                    Circle()
                                        .strokeBorder(
                                            node.strokeColor == color ? theme.fgOnBgColor : Color.clear,
                                            lineWidth: 1.5
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                        .help(color.displayName)
                    }
                }

                Spacer(minLength: 4)
            }

            DotfilesIconButton(
                systemName: "plus.square.on.square",
                tooltip: "Duplicate",
                size: .inline,
                iconSize: 10.5,
                surface: .bg,
                theme: theme
            ) { controller.duplicateSelection() }

            DotfilesIconButton(
                systemName: "trash",
                tooltip: "Delete",
                isDestructive: true,
                size: .inline,
                iconSize: 10.5,
                surface: .bg,
                theme: theme
            ) { controller.deleteSelection() }
        }
    }

    private func selectedEdgeStrip(_ edge: DiagramEdge) -> some View {
        HStack(spacing: 8) {
            Text("Connector")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.fgMutedColor)
            TextField("Label", text: Binding(
                get: { edge.label },
                set: { text in controller.updateEdge(edge.id) { $0.label = text } }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(theme.fgOnBgColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: 150)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(theme.bg1Color))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))

            HStack(spacing: 2) {
                ForEach(DiagramEdgeStyle.allCases, id: \.rawValue) { style in
                    Button(style.displayName) {
                        controller.updateEdge(edge.id) { $0.style = style }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: edge.style == style ? .semibold : .medium))
                    .foregroundStyle(edge.style == style ? theme.accentForegroundColor : theme.fgMutedColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(edge.style == style ? theme.accentColor.opacity(0.14) : theme.bg1Color)
                    )
                }
            }

            Spacer(minLength: 4)

            DotfilesIconButton(
                systemName: "trash",
                tooltip: "Delete Connector",
                isDestructive: true,
                size: .inline,
                iconSize: 10.5,
                surface: .bg,
                theme: theme
            ) { controller.deleteSelection() }
        }
    }

    // MARK: - Resize Handle & Error State

    private var resizeHandle: some View {
        ZStack {
            Rectangle()
                .fill(theme.bgColor.opacity(holder.isInlineEditing ? 1.0 : 0.001))
            Capsule()
                .fill(hoverModel.isHovered || holder.resizeStartHeight != nil ? theme.fgSubtleColor.opacity(0.45) : Color.clear)
                .frame(width: 34, height: 3)
        }
        .frame(height: 8)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering && !holder.isResizeHandleHovered {
                holder.isResizeHandleHovered = true
                NSCursor.resizeUpDown.push()
            } else if !hovering && holder.isResizeHandleHovered {
                holder.isResizeHandleHovered = false
                NSCursor.pop()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    if holder.resizeStartHeight == nil {
                        holder.resizeStartHeight = effectiveCardHeight
                    }
                    let base = holder.resizeStartHeight ?? effectiveCardHeight
                    let nextHeight = max(140, min(640, base + value.translation.height))
                    controller.manualCardHeight = nextHeight
                    controller.cardHeight = nextHeight
                }
                .onEnded { _ in
                    holder.resizeStartHeight = nil
                }
        )
    }

    private func errorBody(_ err: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: controller.isMissingFile ? "questionmark.square.dashed" : "exclamationmark.triangle")
                .font(.system(size: 22))
                .foregroundStyle(theme.statusForegroundColor(for: .orange))
            Text(err)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.fgMutedColor)
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                if controller.isMissingFile {
                    Button("Recreate Diagram") {
                        controller.recreateMissingFile(title: title)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.accentForegroundColor)
                }
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(theme.fgMutedColor)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 160)
        .background(theme.bg1Color)
    }

    // MARK: - Helpers

    private func quickTool(_ tool: DiagramTool) -> some View {
        DotfilesIconButton(
            systemName: tool.sfSymbol,
            tooltip: "\(tool.displayName) (\(tool.shortcut))",
            isActive: controller.activeTool == tool,
            size: .inline,
            iconSize: 10.5,
            surface: .bg,
            theme: theme
        ) {
            controller.activeTool = tool
        }
    }

    private func updateViewportMetrics(_ size: CGSize) {
        guard size.width > 1, size.height > 1 else { return }
        holder.lastViewportSize = size
        if holder.lastViewportWidth == nil || abs((holder.lastViewportWidth ?? 0) - size.width) > 0.5 {
            holder.lastViewportWidth = size.width
        }
    }

    private func fitPreviewIfReading(viewportSize: CGSize) {
        guard !holder.isInlineEditing, viewportSize.width > 1, viewportSize.height > 1 else { return }
        controller.fitToContent(viewportSize: viewportSize, persist: false)
    }

    private func toggleInlineEditing() {
        if holder.isInlineEditing {
            finishInlineEditing()
        } else {
            holder.titleDraft = controller.document.title.isEmpty ? title : controller.document.title
            holder.isInlineEditing = true
            if let size = holder.lastViewportSize {
                let editHeight = DiagramEditorController.responsiveCardHeight(
                    for: controller.document,
                    availableWidth: size.width,
                    isEditing: true,
                    manualOverride: controller.manualCardHeight
                )
                controller.fitToContent(
                    viewportSize: CGSize(width: size.width, height: editHeight),
                    persist: false
                )
            }
        }
    }

    private func finishInlineEditing() {
        commitTitleIfNeeded()
        controller.activeTool = .select
        controller.flushPendingEdits()
        holder.isInlineEditing = false
        if let size = holder.lastViewportSize {
            let readingHeight = DiagramEditorController.responsiveCardHeight(
                for: controller.document,
                availableWidth: size.width,
                isEditing: false,
                manualOverride: controller.manualCardHeight
            )
            controller.fitToContent(
                viewportSize: CGSize(width: size.width, height: readingHeight),
                persist: false
            )
        }
    }

    private func commitTitleIfNeeded() {
        let trimmed = holder.titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != controller.document.title {
            controller.updateTitle(trimmed)
        }
    }

    private func openLinkedNoteFromInline(_ node: DiagramNode) {
        guard let store,
              let path = node.linkedNotePath,
              let resolved = DiagramNoteLink.resolveURL(relativePath: path, in: store.library.rootURL, requireExists: true) else {
            store?.showToast("Linked note not found in library", isWarning: true)
            return
        }
        for book in store.books {
            for chapter in book.chapters {
                if let match = chapter.items.first(where: { $0.url.standardizedFileURL == resolved.standardizedFileURL }) {
                    controller.flushPendingEdits()
                    store.selectEntry(match)
                    return
                }
            }
        }
        store.showToast("Linked note is not in the loaded library", isWarning: true)
    }
}

@MainActor
private final class DiagramControllerHolder: ObservableObject {
    let controller: DiagramEditorController
    @Published var isInlineEditing: Bool = false
    @Published var titleDraft: String = ""
    @Published var lastViewportWidth: CGFloat?
    var isResizeHandleHovered: Bool = false
    var resizeStartHeight: CGFloat?
    var lastViewportSize: CGSize?
    var flushToken: UUID?

    init(fileURL: URL, title: String, libraryRootURL: URL?) {
        self.controller = DiagramEditorController(fileURL: fileURL, fallbackTitle: title, libraryRootURL: libraryRootURL)
        self.titleDraft = self.controller.document.title.isEmpty ? title : self.controller.document.title
    }
}
