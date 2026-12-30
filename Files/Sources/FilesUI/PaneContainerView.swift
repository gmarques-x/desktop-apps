import AppKit
import FilesCore
import SwiftUI

public struct PaneContainerView: View {
    @Bindable var store: WorkspaceStore
    @Bindable var pane: PaneModel
    let theme: DotfilesThemePalette
    let paneWidth: CGFloat
    let isDraggingSelf: Bool
    let isHiddenByZoom: Bool
    let isFocused: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(
        store: WorkspaceStore,
        pane: PaneModel,
        theme: DotfilesThemePalette,
        paneWidth: CGFloat,
        isDraggingSelf: Bool,
        isHiddenByZoom: Bool = false,
        isFocused: Bool = true
    ) {
        self.store = store
        self.pane = pane
        self.theme = theme
        self.paneWidth = paneWidth
        self.isDraggingSelf = isDraggingSelf
        self.isHiddenByZoom = isHiddenByZoom
        self.isFocused = isFocused
    }

    private var isCompactQuad: Bool {
        store.isQuadLayout || paneWidth < 360
    }

    public var body: some View {
        let hasMultipleVisibleSides = (store.embeddedEditorSession != nil) || (store.panes.count > 1)
        let showFocusRing = isDraggingSelf || (isFocused && hasMultipleVisibleSides)
        let activeTab = pane.activeTab

        VStack(spacing: 0) {
            PaneTabBarView(store: store, pane: pane, theme: theme, isCompactQuad: isCompactQuad)

            PathBarView(
                store: store,
                pane: pane,
                theme: theme,
                isFocused: isFocused,
                isCompactQuad: isCompactQuad
            )

            Group {
                switch activeTab.location {
                case .directory:
                    TreeBrowserView(
                        store: store,
                        pane: pane,
                        tab: activeTab,
                        theme: theme,
                        paneWidth: paneWidth,
                        isInteractionEnabled: !isHiddenByZoom && !store.dragController.isDragging,
                        isCompactQuad: isCompactQuad
                    )
                case .network:
                    NetworkView(store: store, tab: activeTab, theme: theme)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            statusBar(tab: activeTab)
        }
        .background(theme.bgColor)
        .clipShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.paneRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.paneRadius, style: .continuous)
                .strokeBorder(
                    isDraggingSelf
                        ? theme.accentColor
                        : (showFocusRing ? theme.accentColor.opacity(0.65) : theme.cardBorderColor),
                    lineWidth: isDraggingSelf ? 2 : (showFocusRing ? 1.5 : 1)
                )
                .allowsHitTesting(false)
        )
        .background(
            PaneActivationOverlay(isEnabled: !isHiddenByZoom && !store.dragController.isDragging) {
                store.focusFilesPane(id: pane.id)
            }
        )
    }

    private func statusBar(tab: TabModel) -> some View {
        let totalItems = tab.visibleRows.count
        let selectedEntries = tab.selectedEntries
        let selectedCount = selectedEntries.count
        let selectedBytes = selectedEntries.compactMap(\.size).reduce(0, +)
        let isTrash = tab.location.isTrash()
        let activeTransfer = store.operations.primaryActiveJob

        let statusFont: Font = isCompactQuad ? .system(size: 10.5) : DotfilesTypography.statusBar

        return HStack(spacing: isCompactQuad ? 5 : 8) {
            if tab.location.isNetwork {
                let count = store.networkMonitor.mountedShares.count + store.networkMonitor.discoveredHosts.count
                Text("\(count) network item\(count == 1 ? "" : "s")")
                    .font(statusFont.monospacedDigit())
                    .foregroundStyle(theme.fgMutedColor)
            } else if tab.isSearchActive {
                if tab.isSearching {
                    Text("Searching…")
                        .font(statusFont)
                        .foregroundStyle(theme.fgMutedColor)
                } else {
                    let count = tab.searchResults.count
                    Text(tab.searchReachedLimit ? "\(count)+ results" : "\(count) result\(count == 1 ? "" : "s")")
                        .font(statusFont.monospacedDigit())
                        .foregroundStyle(theme.fgMutedColor)
                }
            } else if selectedCount > 0 {
                Text(isCompactQuad ? "\(selectedCount)/\(totalItems) sel" : "\(selectedCount) of \(totalItems) selected")
                    .font(statusFont.monospacedDigit())
                    .foregroundStyle(theme.fgOnBgColor)
                if selectedBytes > 0 || selectedEntries.contains(where: { !$0.isExpandable }) {
                    Text("· \(FilesFormatters.formatSize(selectedBytes))")
                        .font(statusFont.monospacedDigit())
                        .foregroundStyle(theme.fgMutedColor)
                }
            } else {
                Text("\(totalItems) item\(totalItems == 1 ? "" : "s")")
                    .font(statusFont.monospacedDigit())
                    .foregroundStyle(theme.fgMutedColor)
            }

            if !isCompactQuad, let branch = tab.gitSnapshot?.branchName, !branch.isEmpty {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 9, weight: .semibold))
                    Text(branch)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                }
                .foregroundStyle(theme.statusForegroundColor(for: .aqua))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(theme.aquaColor.opacity(0.14)))
            }

            Spacer(minLength: 4)

            // Active transfer progress indicator (or recent issues pill) in status bar
            if let job = activeTransfer, isFocused {
                Button {
                    store.operations.isTransferPopoverOpen = true
                } label: {
                    HStack(spacing: 5) {
                        ProgressView(value: job.progress.fractionCompleted)
                            .progressViewStyle(.linear)
                            .frame(width: isCompactQuad ? 36 : 56)
                            .tint(theme.accentColor)
                        Text("\(Int((job.progress.fractionCompleted * 100).rounded()))%")
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(theme.accentForegroundColor)
                    }
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(theme.accentColor.opacity(0.12)))
                }
                .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 999))
                .help("\(job.title) — Click to view Transfers")
            } else if store.operations.hasRecentIssues && isFocused {
                Button {
                    store.operations.isTransferPopoverOpen = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 9))
                        Text(isCompactQuad ? "Issues" : "Transfer Issues")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(theme.statusForegroundColor(for: .orange))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(theme.orangeColor.opacity(0.16)))
                }
                .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 999))
                .help("Click to review transfer errors or retry failed items")
            }

            if FilesClipboard.shared.isCut && !FilesClipboard.shared.items.isEmpty && !isCompactQuad {
                HStack(spacing: 4) {
                    Image(systemName: "scissors")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("\(FilesClipboard.shared.items.count) cut")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    Button {
                        FilesClipboard.shared.clear()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .frame(
                                minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                                minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(
                        DotfilesPlainFocusButtonStyle(
                            theme: theme,
                            cornerRadius: DotfilesDesignTokens.controlRadius,
                            hoverTint: theme.sidebarHoverColor
                        )
                    )
                    .accessibilityLabel("Cancel cut")
                    .help("Cancel Cut (Esc)")
                }
                .foregroundStyle(theme.statusForegroundColor(for: .orange))
            }

            if isTrash && store.sidebar.trashCount > 0 {
                Button("Empty Trash") {
                    store.emptyTrashConfirmOpen = true
                }
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(theme.statusForegroundColor(for: .red))
                .padding(.horizontal, 6)
                .frame(minHeight: DotfilesDesignTokens.inlineIconHitSize.height)
                .contentShape(Rectangle())
                .buttonStyle(
                    DotfilesPlainFocusButtonStyle(
                        theme: theme,
                        cornerRadius: DotfilesDesignTokens.controlRadius,
                        hoverTint: theme.dangerSubtleFillColor(state: .hovered)
                    )
                )
                .accessibilityLabel("Empty Trash")
            } else if store.panes.count > 1 && isDraggingSelf {
                Text("Release to swap")
                    .font(statusFont.weight(.medium))
                    .foregroundStyle(theme.accentForegroundColor)
            } else if !isCompactQuad, let space = tab.volumeSpaceInfo {
                Text("\(FilesFormatters.formatSize(space.availableBytes)) free")
                    .font(statusFont.monospacedDigit())
                    .foregroundStyle(theme.fgMutedColor)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, isCompactQuad ? 7 : 12)
        .frame(height: isCompactQuad ? 21 : DotfilesDesignTokens.paneStatusBarHeight)
        .background(theme.bgColor)
        .overlay(alignment: .top) {
            DotfilesDivider(theme: theme)
                .allowsHitTesting(false)
        }
    }
}
