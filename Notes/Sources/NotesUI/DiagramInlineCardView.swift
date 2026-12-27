import AppKit
import NotesCore
import SwiftUI

public struct DiagramInlineCardView: View {
    let fileURL: URL
    let title: String
    let theme: NotesThemePalette
    let onMaximize: () -> Void

    @StateObject private var holder: DiagramControllerHolder
    @StateObject private var hoverModel = DotfilesHoverModel()

    public init(
        fileURL: URL,
        title: String,
        theme: NotesThemePalette,
        onMaximize: @escaping () -> Void
    ) {
        self.fileURL = fileURL
        self.title = title
        self.theme = theme
        self.onMaximize = onMaximize
        _holder = StateObject(wrappedValue: DiagramControllerHolder(fileURL: fileURL, title: title))
    }

    private var controller: DiagramEditorController { holder.controller }

    public var body: some View {
        VStack(spacing: 0) {
            // Compact card header
            HStack(spacing: 8) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.statusForegroundColor(for: .aqua))
                Text(controller.document.title.isEmpty ? title : controller.document.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.fgOnBg1Color)
                    .lineLimit(1)

                Spacer()

                if hoverModel.isHovered && controller.loadError == nil {
                    HStack(spacing: 2) {
                        quickTool(.roundedRect)
                        quickTool(.diamond)
                        quickTool(.ellipse)
                        quickTool(.connector)
                    }
                }

                DotfilesIconButton(
                    systemName: "arrow.up.left.and.arrow.down.right",
                    tooltip: "Maximize Diagram (⇧⌘M)",
                    accessibilityLabel: "Maximize Diagram",
                    size: .inline,
                    iconSize: 11,
                    surface: .bg1,
                    theme: theme,
                    action: {
                        controller.saveImmediately()
                        onMaximize()
                    }
                )
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(theme.bg2Color.opacity(0.45))
            .overlay(alignment: .bottom) {
                DotfilesDivider(theme: theme, subtle: true)
            }

            if let err = controller.loadError {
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
            } else {
                DiagramCanvasView(controller: controller, theme: theme, allowsScrollWheelPan: false)
                    .frame(height: controller.cardHeight)

                // Subtle bottom resize drag handle
                Rectangle()
                    .fill(hoverModel.isHovered ? theme.accentColor.opacity(0.25) : .clear)
                    .frame(height: 6)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                controller.cardHeight = max(220, min(640, controller.cardHeight + value.translation.height))
                            }
                    )
            }
        }
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .fill(theme.bg1Color)
        )
        .clipShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
        )
        .onHover { hoverModel.isHovered = $0 }
        .onDisappear { controller.saveImmediately() }
    }

    private func quickTool(_ tool: DiagramTool) -> some View {
        DotfilesIconButton(
            systemName: tool.sfSymbol,
            tooltip: "\(tool.displayName) (\(tool.shortcut))",
            isActive: controller.activeTool == tool,
            size: .inline,
            iconSize: 10.5,
            surface: .bg1,
            theme: theme
        ) {
            controller.activeTool = tool
        }
    }
}

@MainActor
private final class DiagramControllerHolder: ObservableObject {
    let controller: DiagramEditorController

    init(fileURL: URL, title: String) {
        self.controller = DiagramEditorController(fileURL: fileURL, fallbackTitle: title)
    }
}
