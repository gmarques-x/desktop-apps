import EditorCore
import SwiftUI

public struct EditorTopBarView: View {
    @Bindable var store: EditorWorkspaceStore
    let theme: EditorThemePalette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(store: EditorWorkspaceStore, theme: EditorThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        let activeTab = store.activePane.activeTab
        let isPreviewOpen = store.isMarkdownPreviewOpen
        let canZoom = store.panes.count > 1 && !isPreviewOpen

        DotfilesTopBar(theme: theme) {
            HStack(spacing: 8) {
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

                HStack(spacing: 5) {
                    Text(activeTab.title)
                        .font(DotfilesTypography.windowTitle)
                        .tracking(-0.15)
                        .foregroundStyle(theme.fgOnBgDimColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if activeTab.isDirty {
                        Circle()
                            .fill(theme.statusForegroundColor(for: .orange))
                            .frame(width: 6, height: 6)
                            .accessibilityLabel("Unsaved changes")
                    }
                    if activeTab.isReadOnly {
                        DotfilesStatusPill("Read-Only", semantic: .red, systemImage: "lock.fill", theme: theme)
                    }
                }
                .padding(.horizontal, 4)
                .help(activeTab.displayPath ?? activeTab.title)
                .allowsHitTesting(false)
            }
        } center: {
            DotfilesSearchContainer(
                text: $store.searchQuery,
                placeholder: "Find in file",
                theme: theme,
                focusTrigger: store.searchFocusTrigger,
                onSubmit: { store.findNext() },
                onCancel: { store.handleEmptySearchCancel() }
            )
            .frame(minWidth: 150, idealWidth: 220, maxWidth: 260)
        } trailing: {
            HStack(spacing: 8) {
                // Layout controls (matching Files top bar)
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
                    .disabled(isPreviewOpen)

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
                    .disabled(isPreviewOpen)

                    DotfilesIconButton(
                        systemName: "rectangle.split.2x2",
                        tooltip: "Quad Pane (⌥⌘4)",
                        accessibilityLabel: "Quad Pane",
                        isActive: store.panes.count == 4 && !store.isZoomed && !isPreviewOpen,
                        size: .toolbar,
                        iconSize: 12,
                        surface: .bg1,
                        theme: theme
                    ) {
                        store.activateQuadPane()
                    }
                    .disabled(isPreviewOpen)

                    DotfilesDivider(theme: theme, axis: .vertical)
                        .frame(height: 14)
                        .padding(.horizontal, 3)

                    EditorZoomTopBarButton(
                        isZoomed: store.isZoomed && !isPreviewOpen,
                        canZoom: canZoom,
                        theme: theme
                    ) {
                        store.toggleZoomActivePane()
                    }
                    .disabled(isPreviewOpen)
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

                HStack(spacing: 2) {
                    DotfilesIconButton(
                        systemName: "text.word.spacing",
                        tooltip: "Toggle Word Wrap (⌥Z)",
                        accessibilityLabel: "Toggle Word Wrap",
                        isActive: store.wordWrap,
                        size: .toolbar,
                        iconSize: 12,
                        surface: .bgDim,
                        theme: theme
                    ) {
                        store.toggleWordWrap()
                    }
                    DotfilesIconButton(
                        systemName: "book.pages",
                        tooltip: isPreviewOpen
                            ? "Close Markdown Preview (⇧⌘M)"
                            : (activeTab.isMarkdown
                                ? "Markdown Preview (⇧⌘M)"
                                : "Markdown Preview (open a Markdown file to enable)"),
                        accessibilityLabel: isPreviewOpen ? "Close Markdown Preview" : "Markdown Preview",
                        isActive: isPreviewOpen,
                        size: .toolbar,
                        iconSize: 12,
                        surface: .bgDim,
                        theme: theme
                    ) {
                        store.toggleMarkdownPreview()
                    }
                    .disabled(!store.canToggleMarkdownPreview)
                    DotfilesIconButton(
                        systemName: store.openFilesInPanes ? "rectangle.split.3x1" : "rectangle.stack",
                        tooltip: store.openFilesInPanes
                            ? "Open Mode: Multi-Pane (click for Tabs mode)"
                            : "Open Mode: Tabs (click for Multi-Pane mode)",
                        accessibilityLabel: store.openFilesInPanes ? "Open Mode: Multi-Pane" : "Open Mode: Tabs",
                        isActive: store.openFilesInPanes,
                        size: .toolbar,
                        iconSize: 12,
                        surface: .bgDim,
                        theme: theme
                    ) {
                        store.toggleOpenFilesInPanes()
                    }
                    DotfilesIconButton(
                        systemName: "square.and.arrow.down",
                        tooltip: activeTab.isLoading
                            ? "Loading document…"
                            : (activeTab.isReadOnly ? "Read-only document cannot be saved" : "Save (⌘S)"),
                        accessibilityLabel: "Save",
                        size: .toolbar,
                        iconSize: 12,
                        surface: .bgDim,
                        theme: theme
                    ) {
                        store.saveActiveTab()
                    }
                    .disabled(activeTab.isReadOnly || activeTab.isLoading)
                }
            }
        }
    }
}

public struct EditorFindBarView: View {
    @Bindable var store: EditorWorkspaceStore
    let theme: EditorThemePalette

    public init(store: EditorWorkspaceStore, theme: EditorThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        let activeTab = store.activePane.activeTab
        let hasMatches = activeTab.searchMatchCount > 0
        let canReplace = !store.searchQuery.isEmpty && hasMatches && !activeTab.isReadOnly && !activeTab.isLoading

        HStack(spacing: 6) {
            if !store.searchQuery.isEmpty {
                if hasMatches {
                    let displayIdx = ((activeTab.activeSearchMatchIndex % activeTab.searchMatchCount) + activeTab.searchMatchCount) % activeTab.searchMatchCount
                    Text("\(displayIdx + 1)/\(activeTab.searchMatchCount)")
                        .font(DotfilesTypography.secondary.weight(.medium).monospacedDigit())
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                } else {
                    Text("0/0 · No matches")
                        .font(DotfilesTypography.secondary.weight(.medium).monospacedDigit())
                        .foregroundStyle(theme.statusForegroundColor(for: .orange))
                        .lineLimit(1)
                }
            } else {
                Text("Find & Replace")
                    .font(DotfilesTypography.secondary.weight(.medium))
                    .foregroundStyle(theme.fgMutedColor)
                    .lineLimit(1)
            }

            HStack(spacing: 2) {
                DotfilesIconButton(
                    systemName: "chevron.up",
                    tooltip: "Previous Match (⇧⌘G)",
                    accessibilityLabel: "Previous match",
                    size: .inline,
                    iconSize: 10.5,
                    surface: .bgDim,
                    theme: theme
                ) {
                    store.findPrevious()
                }
                .disabled(!hasMatches)

                DotfilesIconButton(
                    systemName: "chevron.down",
                    tooltip: "Next Match (⌘G)",
                    accessibilityLabel: "Next match",
                    size: .inline,
                    iconSize: 10.5,
                    surface: .bgDim,
                    theme: theme
                ) {
                    store.findNext()
                }
                .disabled(!hasMatches)
            }

            Button {
                store.toggleReplace()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.2.squarepath")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("Replace")
                }
            }
            .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme, isActive: store.isReplaceVisible))
            .accessibilityLabel(store.isReplaceVisible ? "Hide Replace" : "Show Replace")
            .help(store.isReplaceVisible ? "Hide Replace (⌥⌘F)" : "Show Replace (⌥⌘F)")

            if store.isReplaceVisible {
                DotfilesSearchContainer(
                    text: $store.replaceQuery,
                    placeholder: "Replace…",
                    leadingSystemImage: "arrow.2.squarepath",
                    theme: theme,
                    focusTrigger: store.replaceFocusTrigger,
                    focusOnAppear: !store.searchQuery.isEmpty,
                    onSubmit: { store.replaceCurrentMatch() },
                    onCancel: { store.handleEmptySearchCancel() }
                )
                .frame(minWidth: 130, idealWidth: 170, maxWidth: 215)

                Button("Replace") {
                    store.replaceCurrentMatch()
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                .disabled(!canReplace)
                .accessibilityLabel("Replace current match")
                .help("Replace Current Match (Return)")

                Button("All") {
                    store.replaceAllMatches()
                }
                .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
                .disabled(!canReplace)
                .accessibilityLabel("Replace all matches")
                .help("Replace All Matches")
            }

            Spacer(minLength: 4)

            DotfilesIconButton(
                systemName: "xmark",
                tooltip: "Close Find Bar",
                accessibilityLabel: "Close Find Bar",
                size: .inline,
                iconSize: 10.5,
                surface: .bgDim,
                theme: theme
            ) {
                store.closeFindBar()
            }
        }
        .padding(.horizontal, 10)
        .frame(height: DotfilesDesignTokens.subBarHeight)
        .background(theme.bgDimColor)
        .overlay(alignment: .bottom) {
            DotfilesDivider(theme: theme)
        }
    }
}

private struct EditorZoomTopBarButton: View {
    let isZoomed: Bool
    let canZoom: Bool
    let theme: EditorThemePalette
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
