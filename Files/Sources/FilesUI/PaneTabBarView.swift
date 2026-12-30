import AppKit
import FilesCore
import SwiftUI

/// Per-pane tab bar:
/// - Press and hold anywhere on the tab bar (or drag empty space) to lift and reorganize panes.
/// - Clear active-tab emphasis with accent indicator bar in the focused pane.
/// - Compact height in quad layouts to prioritize file space.
public struct PaneTabBarView: View {
    @Bindable var store: WorkspaceStore
    @Bindable var pane: PaneModel
    let theme: DotfilesThemePalette
    var isCompactQuad: Bool = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(
        store: WorkspaceStore,
        pane: PaneModel,
        theme: DotfilesThemePalette,
        isCompactQuad: Bool = false
    ) {
        self.store = store
        self.pane = pane
        self.theme = theme
        self.isCompactQuad = isCompactQuad
    }

    public var body: some View {
        let canDragPane = store.panes.count > 1 && !store.isZoomed && store.embeddedEditorSession == nil
        let isActivePane = (store.activePaneID == pane.id) && (store.embeddedEditorSession == nil || !store.isEmbeddedEditorFocused)
        let closePaneTrailingInset: CGFloat = store.panes.count > 1 ? 32 : 0
        let tabBarHeight: CGFloat = isCompactQuad ? 26 : DotfilesDesignTokens.paneTabBarHeight

        HStack(spacing: isCompactQuad ? 2 : 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(pane.tabs) { tab in
                        tabPill(tab: tab, isActivePane: isActivePane)
                    }

                    newTabButton
                }
                .padding(.vertical, 1)
            }
            .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 6)
                .allowsHitTesting(false)

            if store.panes.count > 1 {
                DotfilesIconButton(
                    systemName: "xmark",
                    tooltip: "Close Pane",
                    accessibilityLabel: "Close Pane",
                    isDestructive: true,
                    size: .inline,
                    iconSize: isCompactQuad ? 9 : 10,
                    surface: .bgDim,
                    theme: theme
                ) {
                    store.closePane(id: pane.id)
                }
            }
        }
        .padding(.horizontal, isCompactQuad ? 4 : 6)
        .frame(height: tabBarHeight)
        .background(
            TabBarPaneDragSensor(
                isEnabled: canDragPane,
                excludedTrailingWidth: closePaneTrailingInset,
                workspaceWindowFrame: {
                    store.workspaceWindowFrameProvider?() ?? .zero
                },
                onDragStart: {
                    let layout = store.currentLayout()
                    store.focusFilesPane(id: pane.id)
                    store.dragController.startDrag(
                        paneID: pane.id,
                        tree: store.rootNode,
                        rects: layout.paneRects
                    )
                },
                onDragMove: { cursor, translation in
                    store.dragController.updateDrag(
                        cursorInWorkspace: cursor,
                        translation: translation
                    )
                },
                onDragEnd: {
                    store.finishPaneDrag()
                }
            )
        )
        .background(isActivePane || reduceTransparency ? theme.bgDimColor : theme.bgDimColor.opacity(0.76))
        .overlay(alignment: .bottom) {
            DotfilesDivider(theme: theme)
        }
    }

    private var newTabButton: some View {
        DotfilesIconButton(
            systemName: "plus",
            tooltip: "New Tab (⌘T)",
            accessibilityLabel: "New Tab",
            size: .inline,
            iconSize: isCompactQuad ? 9.5 : 10.5,
            surface: .bgDim,
            theme: theme
        ) {
            store.focusFilesPane(id: pane.id)
            pane.addTab()
        }
    }

    private func tabPill(tab: TabModel, isActivePane: Bool) -> some View {
        let isSelected = (tab.id == pane.activeTabID)
        let isHovered = (pane.hoveredTabID == tab.id)
        let showTabClose = (pane.tabs.count > 1) && (isHovered || isSelected)
        let title = tab.location.title(bootVolumeName: store.bootVolumeName)
        let pillHeight: CGFloat = isCompactQuad ? 21 : 24

        return HStack(spacing: 2) {
            Button {
                store.focusFilesPane(id: pane.id)
                pane.selectTab(id: tab.id)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: tab.location.symbolName())
                        .font(.system(size: isCompactQuad ? 9.5 : 10.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(
                            isSelected
                                ? (isActivePane ? theme.accentForegroundColor : theme.fgOnBgDimColor)
                                : theme.fgMutedColor
                        )

                    Text(title)
                        .font(
                            isCompactQuad
                                ? .system(size: 11, weight: isSelected ? .semibold : .medium)
                                : (isSelected ? DotfilesTypography.controlStrong : DotfilesTypography.control)
                        )
                        .foregroundStyle(
                            isSelected
                                ? (isActivePane ? theme.fgOnBgColor : theme.fgOnBgDimColor)
                                : theme.fgMutedColor
                        )
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(.leading, isCompactQuad ? 6 : 8)
                .padding(.trailing, showTabClose ? 2 : (isCompactQuad ? 6 : 8))
                .frame(height: pillHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: DotfilesDesignTokens.controlRadius))
            .accessibilityLabel("Tab: \(title)\(isSelected ? ", active" : "")")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .help(tab.location.url?.path ?? title)

            if showTabClose {
                DotfilesIconButton(
                    systemName: "xmark",
                    tooltip: "Close Tab (⌘W)",
                    accessibilityLabel: "Close Tab \(title)",
                    size: .inline,
                    iconSize: 8.5,
                    surface: isSelected ? .bg : .bgDim,
                    theme: theme
                ) {
                    store.focusFilesPane(id: pane.id)
                    pane.closeTab(id: tab.id)
                }
            }
        }
        .frame(height: pillHeight)
        .frame(maxWidth: isCompactQuad ? 140 : 184)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                .fill(
                    isSelected
                        ? (isActivePane ? theme.bgColor : theme.surfaceRaisedColor)
                        : (isHovered ? theme.sidebarHoverColor : Color.clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                .strokeBorder(
                    isSelected ? theme.cardBorderColor : Color.clear,
                    lineWidth: 1
                )
                .allowsHitTesting(false)
        )
        .overlay(alignment: .top) {
            if isSelected {
                Capsule()
                    .fill(isActivePane ? theme.accentColor : theme.fgSubtleColor.opacity(0.45))
                    .frame(height: 2)
                    .padding(.horizontal, 6)
                    .allowsHitTesting(false)
            }
        }
        .onHover { hovering in
            if hovering {
                pane.hoveredTabID = tab.id
            } else if pane.hoveredTabID == tab.id {
                pane.hoveredTabID = nil
            }
        }
        .contextMenu {
            Button("New Tab") {
                store.focusFilesPane(id: pane.id)
                pane.addTab(location: tab.location)
            }
            if pane.tabs.count > 1 {
                Button("Close Tab") {
                    pane.closeTab(id: tab.id)
                }
            }
            if store.panes.count > 1 {
                Divider()
                Button("Close Pane", role: .destructive) {
                    store.closePane(id: pane.id)
                }
            }
        }
    }
}
