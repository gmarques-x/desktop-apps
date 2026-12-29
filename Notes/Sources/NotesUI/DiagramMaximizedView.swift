import AppKit
import NotesCore
import SwiftUI

public struct DiagramMaximizedView: View {
    @Bindable var store: NotesWorkspaceStore
    let fileURL: URL
    let title: String
    let returnToPageURL: URL?
    let themeMonitor: NotesThemeMonitor

    @StateObject private var holder: MaximizedDiagramHolder

    public init(
        store: NotesWorkspaceStore,
        fileURL: URL,
        title: String,
        returnToPageURL: URL?,
        themeMonitor: NotesThemeMonitor
    ) {
        self.store = store
        self.fileURL = fileURL
        self.title = title
        self.returnToPageURL = returnToPageURL
        self.themeMonitor = themeMonitor
        _holder = StateObject(
            wrappedValue: MaximizedDiagramHolder(
                fileURL: fileURL,
                title: title,
                libraryRootURL: store.library.rootURL
            )
        )
    }

    private var controller: DiagramEditorController { holder.controller }
    private var theme: NotesThemePalette { themeMonitor.palette }

    public var body: some View {
        ZStack {
            if let opened = holder.openedLinkedPage {
                DiagramLinkedPageView(
                    pageURL: opened.url,
                    relativePath: opened.relativePath,
                    diagramTitle: controller.document.title.isEmpty ? title : controller.document.title,
                    library: store.library,
                    theme: theme,
                    onReturnToDiagram: {
                        returnFromLinkedPage()
                    },
                    onOpenInWorkspace: {
                        openLinkedPageInWorkspace(url: opened.url)
                    }
                )
            } else {
                canvasWorkspace
            }
        }
        .onAppear {
            let ws = store
            controller.onError = { [weak ws] msg in ws?.alertErrorMessage = msg }
            controller.refreshLinkedNotePreviews()
            wireMenuHooks()
            holder.installKeyMonitor(
                controller: controller,
                store: ws,
                onFit: { fitCanvasToViewport() },
                onReturnFromLinkedPage: { returnFromLinkedPage() }
            )
        }
        .onDisappear {
            controller.flushPendingEdits()
            holder.removeKeyMonitor()
            clearMenuHooks()
        }
    }

    private var canvasWorkspace: some View {
        VStack(spacing: 0) {
            diagramToolbar

            HStack(spacing: 0) {
                if let err = controller.loadError {
                    errorState(err)
                } else {
                    GeometryReader { geo in
                        ZStack(alignment: .topLeading) {
                            DiagramCanvasView(
                                controller: controller,
                                theme: theme,
                                allowsScrollWheelPan: true,
                                onOpenLinkedNote: { node in
                                    openLinkedNote(node)
                                }
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                            // Empty visual canvas quick-start bar
                            if controller.document.nodes.isEmpty
                                && controller.document.edges.isEmpty
                                && controller.activeTool == .select
                                && holder.activeOverlay == nil {
                                emptyCanvasQuickStart(viewportSize: geo.size)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }

                            // Floating Templates or Link Note picker overlays
                            if let overlay = holder.activeOverlay {
                                Color.black.opacity(0.14)
                                    .ignoresSafeArea()
                                    .onTapGesture {
                                        holder.activeOverlay = nil
                                    }

                                overlayContent(overlay, viewportSize: geo.size)
                                    .padding(.top, 12)
                                    .padding(.leading, 12)
                            }
                        }
                        .onAppear {
                            holder.lastViewportSize = geo.size
                            applyInitialAutoFitIfNeeded(viewportSize: geo.size)
                        }
                        .onChange(of: geo.size) { _, newSize in
                            holder.lastViewportSize = newSize
                            applyInitialAutoFitIfNeeded(viewportSize: newSize)
                        }
                    }
                }

                if controller.inspectorVisible {
                    DiagramInspectorView(
                        controller: controller,
                        theme: theme,
                        onOpenLinkedNote: { node in
                            openLinkedNote(node)
                        },
                        onRelinkNote: { node in
                            holder.activeOverlay = .relinkNote(nodeID: node.id)
                        }
                    )
                }
            }
        }
    }

    private var diagramToolbar: some View {
        HStack(spacing: 8) {
            if returnToPageURL != nil {
                Button {
                    controller.flushPendingEdits()
                    store.exitMaximizedDiagram()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10.5, weight: .bold))
                        Text("Back to Page")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(theme.accentForegroundColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                            .fill(theme.bg1Color)
                    )
                }
                .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: DotfilesDesignTokens.controlRadius))

                DotfilesDivider(theme: theme, axis: .vertical).frame(height: 16)
            }

            // Tool palette
            HStack(spacing: 2) {
                ForEach(DiagramTool.allCases, id: \.rawValue) { tool in
                    DotfilesIconButton(
                        systemName: tool.sfSymbol,
                        tooltip: "\(tool.displayName) (\(tool.shortcut))",
                        accessibilityLabel: tool.displayName,
                        isActive: controller.activeTool == tool,
                        size: .toolbar,
                        iconSize: 12,
                        surface: .bgDim,
                        theme: theme
                    ) {
                        controller.activeTool = tool
                        holder.activeOverlay = nil
                    }
                }
            }

            DotfilesDivider(theme: theme, axis: .vertical).frame(height: 16)

            // Visual Canvas: Insert Linked Note + Reusable Templates
            Button {
                if case .linkNote = holder.activeOverlay {
                    holder.activeOverlay = nil
                } else {
                    holder.activeOverlay = .linkNote
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "doc.badge.plus")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Link Note")
                        .font(.system(size: 11.5, weight: .medium))
                }
            }
            .buttonStyle(
                SuiteButtonStyle(
                    .secondary,
                    size: .compact,
                    theme: theme,
                    isActive: holder.isLinkNoteOverlayActive
                )
            )
            .help("Insert a linked note card with live preview (K)")

            Button {
                if case .templates = holder.activeOverlay {
                    holder.activeOverlay = nil
                } else {
                    holder.activeOverlay = .templates
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Templates")
                        .font(.system(size: 11.5, weight: .medium))
                }
            }
            .buttonStyle(
                SuiteButtonStyle(
                    .secondary,
                    size: .compact,
                    theme: theme,
                    isActive: holder.activeOverlay == .templates
                )
            )
            .help("Insert or replace with a diagram template")

            Spacer(minLength: 6)

            // Right canvas actions
            HStack(spacing: 4) {
                DotfilesIconButton(
                    systemName: "arrow.uturn.backward",
                    tooltip: "Undo (⌘Z)",
                    size: .inline,
                    surface: .bgDim,
                    theme: theme
                ) { controller.undo() }
                .disabled(!controller.undoStack.canUndo)

                DotfilesIconButton(
                    systemName: "arrow.uturn.forward",
                    tooltip: "Redo (⇧⌘Z)",
                    size: .inline,
                    surface: .bgDim,
                    theme: theme
                ) { controller.redo() }
                .disabled(!controller.undoStack.canRedo)

                DotfilesDivider(theme: theme, axis: .vertical).frame(height: 14).padding(.horizontal, 2)

                DotfilesIconButton(
                    systemName: "grid",
                    tooltip: "Snap to Grid",
                    isActive: controller.document.canvas.snapToGrid,
                    size: .inline,
                    surface: .bgDim,
                    theme: theme
                ) { controller.toggleSnapToGrid() }

                DotfilesIconButton(
                    systemName: "viewfinder",
                    tooltip: "Fit to Content (⌘0)",
                    size: .inline,
                    surface: .bgDim,
                    theme: theme
                ) { fitCanvasToViewport() }

                Text("\(Int((controller.document.canvas.zoom * 100).rounded()))%")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(width: 40)

                DotfilesIconButton(
                    systemName: "minus.magnifyingglass",
                    tooltip: "Zoom Out (⌘-)",
                    size: .inline,
                    surface: .bgDim,
                    theme: theme
                ) { controller.zoom(by: 0.85) }

                DotfilesIconButton(
                    systemName: "plus.magnifyingglass",
                    tooltip: "Zoom In (⌘+)",
                    size: .inline,
                    surface: .bgDim,
                    theme: theme
                ) { controller.zoom(by: 1.18) }

                DotfilesIconButton(
                    systemName: "square.and.arrow.up",
                    tooltip: "Export SVG",
                    size: .inline,
                    surface: .bgDim,
                    theme: theme
                ) { controller.exportSVG(palette: theme) }

                DotfilesIconButton(
                    systemName: "sidebar.right",
                    tooltip: "Toggle Inspector",
                    isActive: controller.inspectorVisible,
                    size: .inline,
                    surface: .bgDim,
                    theme: theme
                ) { controller.inspectorVisible.toggle() }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(theme.bgDimColor)
        .overlay(alignment: .bottom) {
            DotfilesDivider(theme: theme, subtle: true)
        }
    }

    @ViewBuilder
    private func overlayContent(_ overlay: MaximizedDiagramOverlay, viewportSize: CGSize) -> some View {
        switch overlay {
        case .templates:
            DiagramTemplatePickerView(
                hasExistingContent: !controller.document.nodes.isEmpty || !controller.document.edges.isEmpty,
                theme: theme,
                onSelect: { template, mode in
                    controller.applyTemplate(template, mode: mode, viewportSize: viewportSize)
                    holder.activeOverlay = nil
                },
                onClose: {
                    holder.activeOverlay = nil
                }
            )

        case .linkNote:
            DiagramLinkedNotePickerView(
                candidates: libraryNoteCandidates(),
                existingPaths: controller.linkedNotePathsInDocument,
                title: "Insert Linked Note",
                theme: theme,
                onPick: { candidate in
                    let center = controller.worldCenter(for: viewportSize)
                    _ = controller.addLinkedNoteNode(relativePath: candidate.relativePath, at: center)
                    holder.activeOverlay = nil
                },
                onClose: {
                    holder.activeOverlay = nil
                }
            )

        case let .relinkNote(nodeID):
            DiagramLinkedNotePickerView(
                candidates: libraryNoteCandidates(),
                existingPaths: controller.linkedNotePathsInDocument,
                title: "Relink Note Card",
                theme: theme,
                onPick: { candidate in
                    _ = controller.relinkNode(id: nodeID, toRelativePath: candidate.relativePath)
                    holder.activeOverlay = nil
                },
                onClose: {
                    holder.activeOverlay = nil
                }
            )
        }
    }

    private func emptyCanvasQuickStart(viewportSize: CGSize) -> some View {
        VStack(spacing: 14) {
            VStack(spacing: 4) {
                Text("Visual Canvas")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.fgOnBgColor)
                Text("Pick a reusable diagram template, insert linked notes from your library, or double-click to start drawing.")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.fgMutedColor)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }

            HStack(spacing: 8) {
                ForEach(Array(DiagramTemplateCatalog.all.prefix(4))) { template in
                    Button {
                        controller.applyTemplate(template, mode: .replace, viewportSize: viewportSize)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: template.sfSymbol)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(theme.accentForegroundColor)
                            Text(template.name)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(theme.fgOnBg1Color)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(theme.bg1Color))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
                    }
                    .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 7, hoverTint: theme.cardRowHoverColor))
                }
            }

            HStack(spacing: 8) {
                Button {
                    holder.activeOverlay = .linkNote
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.badge.plus")
                        Text("Insert Linked Note")
                    }
                }
                .buttonStyle(SuiteButtonStyle(.primary, size: .regular, theme: theme))

                Button("Browse All Templates") {
                    holder.activeOverlay = .templates
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .regular, theme: theme))
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.bgColor.opacity(0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
        )
    }

    private func errorState(_ err: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 28))
                .foregroundStyle(theme.statusForegroundColor(for: .orange))
            Text(err)
                .font(.system(size: 13))
                .foregroundStyle(theme.fgMutedColor)
            HStack(spacing: 12) {
                if controller.isMissingFile {
                    Button("Recreate Diagram") { controller.recreateMissingFile(title: title) }
                        .buttonStyle(.plain)
                        .foregroundStyle(theme.accentForegroundColor)
                }
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.fgMutedColor)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Linked Note & Return Handling

    private func libraryNoteCandidates() -> [DiagramLinkedNoteCandidate] {
        var results: [DiagramLinkedNoteCandidate] = []
        let root = store.library.rootURL
        for book in store.books {
            for chapter in book.chapters {
                for item in chapter.items where !item.isStandaloneDiagram {
                    guard let rel = DiagramNoteLink.makeRelativePath(for: item.url, libraryRoot: root) else {
                        continue
                    }
                    results.append(
                        DiagramLinkedNoteCandidate(
                            relativePath: rel,
                            title: item.title,
                            bookName: book.name,
                            chapterName: chapter.name,
                            url: item.url
                        )
                    )
                }
            }
        }
        return results
    }

    private func openLinkedNote(_ node: DiagramNode) {
        guard let relPath = node.linkedNotePath else {
            store.showToast("This card is not linked to a note", isWarning: true)
            return
        }
        guard let resolvedURL = DiagramNoteLink.resolveURL(
            relativePath: relPath,
            in: store.library.rootURL,
            requireExists: true
        ) else {
            store.showToast("Linked note not found in library — use Relink in Inspector", isWarning: true)
            return
        }

        controller.flushPendingEdits()
        holder.activeOverlay = nil
        controller.pushReturnFrame(forOpenedRelativePath: relPath)
        holder.openedLinkedPage = OpenedLinkedPage(url: resolvedURL, relativePath: relPath)
    }

    private func returnFromLinkedPage() {
        holder.openedLinkedPage = nil
        _ = controller.popReturnFrame()
        controller.refreshLinkedNotePreviews()
    }

    private func openLinkedPageInWorkspace(url: URL) {
        controller.flushPendingEdits()
        let target = url.standardizedFileURL
        for book in store.books {
            for chapter in book.chapters {
                if let match = chapter.items.first(where: { $0.url.standardizedFileURL == target }) {
                    holder.openedLinkedPage = nil
                    controller.returnStack.clear()
                    store.selectEntry(match)
                    return
                }
            }
        }
        store.showToast("Note could not be opened in workspace", isWarning: true)
    }

    private func fitCanvasToViewport() {
        if let size = holder.lastViewportSize {
            controller.fitToContent(viewportSize: size, persist: true)
        } else {
            controller.resetZoom()
        }
    }

    private func applyInitialAutoFitIfNeeded(viewportSize: CGSize) {
        guard !holder.hasAppliedInitialAutoFit,
              viewportSize.width > 80,
              viewportSize.height > 80,
              !controller.document.nodes.isEmpty else {
            return
        }
        holder.hasAppliedInitialAutoFit = true
        controller.fitToContent(viewportSize: viewportSize, persist: false)
    }

    // MARK: - Menu Hooks

    private func wireMenuHooks() {
        store.activeDiagramUndoAction = { controller.undo() }
        store.activeDiagramRedoAction = { controller.redo() }
        store.activeDiagramSaveAction = { controller.flushPendingEdits() }
        store.activeDiagramZoomInAction = { controller.zoom(by: 1.18) }
        store.activeDiagramZoomOutAction = { controller.zoom(by: 0.85) }
        store.activeDiagramZoomResetAction = { controller.resetZoom() }
        store.activeDiagramExportSVGAction = { [weak themeMonitor] in
            controller.exportSVG(palette: themeMonitor?.palette ?? .everforestDark)
        }
    }

    private func clearMenuHooks() {
        store.activeDiagramUndoAction = nil
        store.activeDiagramRedoAction = nil
        store.activeDiagramSaveAction = nil
        store.activeDiagramZoomInAction = nil
        store.activeDiagramZoomOutAction = nil
        store.activeDiagramZoomResetAction = nil
        store.activeDiagramExportSVGAction = nil
    }
}

private enum MaximizedDiagramOverlay: Equatable {
    case templates
    case linkNote
    case relinkNote(nodeID: String)
}

private struct OpenedLinkedPage: Equatable {
    let url: URL
    let relativePath: String
}

@MainActor
private final class MaximizedDiagramHolder: ObservableObject {
    let controller: DiagramEditorController
    @Published var activeOverlay: MaximizedDiagramOverlay? = nil
    @Published var openedLinkedPage: OpenedLinkedPage? = nil
    var lastViewportSize: CGSize?
    var hasAppliedInitialAutoFit: Bool = false
    private var keyMonitor: Any?

    var isLinkNoteOverlayActive: Bool {
        switch activeOverlay {
        case .linkNote, .relinkNote: return true
        default: return false
        }
    }

    init(fileURL: URL, title: String, libraryRootURL: URL?) {
        self.controller = DiagramEditorController(fileURL: fileURL, fallbackTitle: title, libraryRootURL: libraryRootURL)
    }

    func installKeyMonitor(
        controller: DiagramEditorController,
        store: NotesWorkspaceStore,
        onFit: @escaping @MainActor () -> Void,
        onReturnFromLinkedPage: @escaping @MainActor () -> Void
    ) {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }

            // Return from opened linked page on Escape or Cmd+[ (when not editing text)
            if self.openedLinkedPage != nil {
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if flags == [.command], event.charactersIgnoringModifiers == "[" {
                    onReturnFromLinkedPage()
                    return nil
                }
                if flags.isEmpty && event.keyCode == 53 && !(NSApp.keyWindow?.firstResponder is NSTextView) {
                    onReturnFromLinkedPage()
                    return nil
                }
                return event
            }

            // Close overlay picker on Escape without triggering canvas shortcuts while typing
            if self.activeOverlay != nil {
                if event.keyCode == 53 {
                    self.activeOverlay = nil
                    return nil
                }
                return event
            }

            // Let active text fields and modals/sheets handle keystrokes normally.
            if NSApp.keyWindow?.firstResponder is NSTextView
                || NSApp.keyWindow?.attachedSheet != nil
                || store.inlinePrompt != nil
                || store.pendingDelete != nil
                || store.pendingMove != nil {
                return event
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == [.command], event.charactersIgnoringModifiers?.lowercased() == "d" {
                controller.duplicateSelection()
                return nil
            }
            if flags == [.command], event.charactersIgnoringModifiers?.lowercased() == "z" {
                controller.undo()
                return nil
            }
            if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "z" {
                controller.redo()
                return nil
            }
            if flags == [.command], event.charactersIgnoringModifiers == "0" {
                onFit()
                return nil
            }
            if flags.isEmpty {
                if event.keyCode == 51 || event.keyCode == 117 { // Delete / Forward delete
                    controller.deleteSelection()
                    return nil
                }
                if event.keyCode == 53 { // Escape
                    if controller.activeTool != .select {
                        controller.activeTool = .select
                    } else if !controller.selectedNodeIDs.isEmpty || controller.selectedEdgeID != nil {
                        controller.clearSelection()
                    } else {
                        store.exitMaximizedDiagram()
                    }
                    return nil
                }
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "v": controller.activeTool = .select; return nil
                case "r": controller.activeTool = .rect; return nil
                case "u": controller.activeTool = .roundedRect; return nil
                case "o": controller.activeTool = .ellipse; return nil
                case "d": controller.activeTool = .diamond; return nil
                case "n": controller.activeTool = .note; return nil
                case "t": controller.activeTool = .text; return nil
                case "f": controller.activeTool = .frame; return nil
                case "l": controller.activeTool = .line; return nil
                case "c": controller.activeTool = .connector; return nil
                case "k": self.activeOverlay = .linkNote; return nil
                default: break
                }
            }
            return event
        }
    }

    func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}
