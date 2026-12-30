import FilesCore
import SwiftUI

/// Window top bar:
/// - Back/Forward live on each pane's path bar (not here).
/// - Search box + Filter popover sit in the center; Split / Quad / Zoom, Transfers, Command Palette, and Inspector sit on the right.
public struct TopBarView: View {
    @Bindable var store: WorkspaceStore
    let theme: DotfilesThemePalette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(store: WorkspaceStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        let activeTab = store.activePane.activeTab
        let isEmbeddedEditorOpen = store.embeddedEditorSession != nil
        let canZoom = store.panes.count > 1 && !isEmbeddedEditorOpen
        let title = activeTab.location.title(bootVolumeName: store.bootVolumeName)
        let hasActiveTransfers = !store.operations.activeJobs.isEmpty

        DotfilesTopBar(theme: theme) {
            HStack(spacing: 6) {
                DotfilesIconButton(
                    systemName: "sidebar.left",
                    tooltip: "Toggle Sidebar (⌥⌘S)",
                    accessibilityLabel: "Toggle Sidebar",
                    isActive: store.sidebarVisible,
                    size: .toolbar,
                    iconSize: 12,
                    surface: .bgDim,
                    theme: theme
                ) {
                    store.toggleSidebar()
                }

                DotfilesIconButton(
                    systemName: "command",
                    tooltip: "Command Palette (⌘P)",
                    accessibilityLabel: "Command Palette",
                    isActive: store.commandPalette.isPresented,
                    size: .toolbar,
                    iconSize: 11.5,
                    surface: .bgDim,
                    theme: theme
                ) {
                    store.openCommandPalette()
                }

                Text(title)
                    .font(DotfilesTypography.windowTitle)
                    .tracking(-0.15)
                    .foregroundStyle(theme.fgOnBgDimColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 4)
                    .help(title)
                    .allowsHitTesting(false)
            }
        } center: {
            HStack(spacing: 4) {
                DotfilesSearchContainer(
                    text: Binding(
                        get: { store.activePane.activeTab.filterQuery },
                        set: { store.activePane.activeTab.filterQuery = $0 }
                    ),
                    placeholder: activeTab.searchCriteria.scope == .currentFolder ? "Filter folder" : "Search",
                    theme: theme,
                    focusTrigger: store.searchFocusTrigger
                )
                .frame(minWidth: 140, idealWidth: 205, maxWidth: 245)

                DotfilesIconButton(
                    systemName: "slider.horizontal.3",
                    tooltip: "Search Filters & Scope",
                    accessibilityLabel: "Search Filters",
                    isActive: activeTab.searchCriteria.hasAdvancedFilters || store.searchCoordinator.isFilterPopoverOpen,
                    size: .toolbar,
                    iconSize: 11.5,
                    surface: .bgDim,
                    theme: theme
                ) {
                    store.searchCoordinator.isFilterPopoverOpen.toggle()
                }
                .popover(
                    isPresented: Binding(
                        get: { store.searchCoordinator.isFilterPopoverOpen },
                        set: { store.searchCoordinator.isFilterPopoverOpen = $0 }
                    ),
                    arrowEdge: .bottom
                ) {
                    SearchFiltersPopoverView(store: store, theme: theme)
                }
            }
        } trailing: {
            HStack(spacing: 6) {
                // Layout Controls Cluster: Split H, Split V, Quad, Zoom/Restore
                HStack(spacing: 2) {
                    DotfilesIconButton(
                        systemName: "rectangle.split.2x1",
                        tooltip: "Split Horizontally (⌘D)",
                        accessibilityLabel: "Split Horizontally",
                        size: .toolbar,
                        iconSize: 12,
                        surface: .bg1,
                        theme: theme
                    ) {
                        store.splitActivePane(axis: .horizontal)
                    }
                    .disabled(isEmbeddedEditorOpen)

                    DotfilesIconButton(
                        systemName: "rectangle.split.1x2",
                        tooltip: "Split Vertically (⇧⌘D)",
                        accessibilityLabel: "Split Vertically",
                        size: .toolbar,
                        iconSize: 12,
                        surface: .bg1,
                        theme: theme
                    ) {
                        store.splitActivePane(axis: .vertical)
                    }
                    .disabled(isEmbeddedEditorOpen)

                    DotfilesIconButton(
                        systemName: "rectangle.split.2x2",
                        tooltip: "Quad Pane (⌥⌘4)",
                        accessibilityLabel: "Quad Pane",
                        isActive: store.panes.count == 4 && !store.isZoomed && !isEmbeddedEditorOpen,
                        size: .toolbar,
                        iconSize: 12,
                        surface: .bg1,
                        theme: theme
                    ) {
                        store.activateQuadPane()
                    }
                    .disabled(isEmbeddedEditorOpen)

                    DotfilesDivider(theme: theme, axis: .vertical)
                        .frame(height: 14)
                        .padding(.horizontal, 3)

                    FilesZoomTopBarButton(
                        isZoomed: store.isZoomed && !isEmbeddedEditorOpen,
                        canZoom: canZoom,
                        theme: theme
                    ) {
                        store.toggleZoomActivePane()
                    }
                    .disabled(isEmbeddedEditorOpen)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                        .fill(theme.surfaceRaisedColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                        .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                        .allowsHitTesting(false)
                )
                .shadow(
                    color: theme.adaptiveShadowColor(darkOpacity: 0.14, lightOpacity: 0.05),
                    radius: 1.5,
                    x: 0,
                    y: 1
                )

                // Trailing utilities
                HStack(spacing: 2) {
                    let hasTransferIssues = store.operations.hasRecentIssues
                    DotfilesIconButton(
                        systemName: hasActiveTransfers
                            ? "arrow.triangle.2.circlepath.circle.fill"
                            : (hasTransferIssues ? "exclamationmark.arrow.circlepath" : "arrow.left.arrow.right.circle"),
                        tooltip: hasTransferIssues ? "Transfers (Some items need attention)" : "Transfers",
                        accessibilityLabel: hasTransferIssues ? "Show Transfers, issues reported" : "Show Transfers",
                        isActive: hasActiveTransfers || hasTransferIssues || store.operations.isTransferPopoverOpen,
                        size: .toolbar,
                        iconSize: 12,
                        surface: .bgDim,
                        theme: theme
                    ) {
                        store.operations.isTransferPopoverOpen.toggle()
                    }
                    .popover(
                        isPresented: Binding(
                            get: { store.operations.isTransferPopoverOpen },
                            set: { store.operations.isTransferPopoverOpen = $0 }
                        ),
                        arrowEdge: .bottom
                    ) {
                        TransferManagerPopoverView(operations: store.operations, theme: theme)
                    }

                    DotfilesIconButton(
                        systemName: store.activePane.showHiddenFiles ? "eye" : "eye.slash",
                        tooltip: "Toggle Hidden Files in Active Pane (⇧⌘.)",
                        accessibilityLabel: store.activePane.showHiddenFiles ? "Hide Hidden Files" : "Show Hidden Files",
                        isActive: store.activePane.showHiddenFiles,
                        size: .toolbar,
                        iconSize: 12,
                        surface: .bgDim,
                        theme: theme
                    ) {
                        store.toggleHiddenFiles()
                    }

                    DotfilesIconButton(
                        systemName: "arrow.clockwise",
                        tooltip: "Refresh (⌘R)",
                        accessibilityLabel: "Refresh",
                        size: .toolbar,
                        iconSize: 12,
                        surface: .bgDim,
                        theme: theme
                    ) {
                        store.reloadActiveTab()
                    }

                    DotfilesIconButton(
                        systemName: "sidebar.right",
                        tooltip: "Toggle Preview Inspector (⌥⌘I)",
                        accessibilityLabel: "Toggle Preview Inspector",
                        isActive: store.inspectorVisible,
                        size: .toolbar,
                        iconSize: 12,
                        surface: .bgDim,
                        theme: theme
                    ) {
                        store.toggleInspector()
                    }
                }
            }
        }
    }
}

private struct FilesZoomTopBarButton: View {
    let isZoomed: Bool
    let canZoom: Bool
    let theme: DotfilesThemePalette
    let action: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let hovered = hoverModel.isHovered && canZoom
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: isZoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11, weight: .semibold))
                if isZoomed {
                    Text("Restore")
                        .font(.system(size: 11, weight: .semibold))
                }
            }
            .foregroundStyle(
                isZoomed
                    ? theme.onAccentColor
                    : (hovered ? theme.fgOnBg1Color : theme.fgMutedColor)
            )
            .padding(.horizontal, isZoomed ? 8 : 6)
            .frame(minWidth: DotfilesDesignTokens.toolbarIconHitSize.width, minHeight: DotfilesDesignTokens.toolbarIconHitSize.height)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                    .fill(isZoomed ? theme.accentColor : (hovered ? theme.cardRowHoverColor : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: DotfilesDesignTokens.controlRadius))
        .disabled(!canZoom)
        .opacity(canZoom ? 1.0 : 0.42)
        .animation(
            DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
            value: hovered
        )
        .accessibilityLabel(isZoomed ? "Restore Panes" : "Zoom Active Pane")
        .help(isZoomed ? "Restore Panes (⇧⌘↩)" : "Zoom Active Pane (⇧⌘↩)")
        .onHover { hoverModel.isHovered = $0 }
    }
}
