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
        _holder = StateObject(wrappedValue: MaximizedDiagramHolder(fileURL: fileURL, title: title))
    }

    private var controller: DiagramEditorController { holder.controller }
    private var theme: NotesThemePalette { themeMonitor.palette }

    public var body: some View {
        VStack(spacing: 0) {
            // Dedicated compact diagram toolbar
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
                    .buttonStyle(.plain)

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
                        }
                    }
                }

                Spacer()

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
            .frame(height: 38)
            .background(theme.bgDimColor)
            .overlay(alignment: .bottom) {
                DotfilesDivider(theme: theme, subtle: true)
            }

            HStack(spacing: 0) {
                if let err = controller.loadError {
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
                } else {
                    DiagramCanvasView(controller: controller, theme: theme, allowsScrollWheelPan: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if controller.inspectorVisible {
                    DiagramInspectorView(controller: controller, theme: theme)
                }
            }
        }
        .onAppear {
            let ws = store
            controller.onError = { [weak ws] msg in ws?.alertErrorMessage = msg }
            wireMenuHooks()
            holder.installKeyMonitor(controller: controller, store: ws)
        }
        .onDisappear {
            controller.flushPendingEdits()
            holder.removeKeyMonitor()
            clearMenuHooks()
        }
    }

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

@MainActor
private final class MaximizedDiagramHolder: ObservableObject {
    let controller: DiagramEditorController
    private var keyMonitor: Any?

    init(fileURL: URL, title: String) {
        self.controller = DiagramEditorController(fileURL: fileURL, fallbackTitle: title)
    }

    func installKeyMonitor(controller: DiagramEditorController, store: NotesWorkspaceStore) {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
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
                case "l": controller.activeTool = .line; return nil
                case "c": controller.activeTool = .connector; return nil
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
