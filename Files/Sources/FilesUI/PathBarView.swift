import AppKit
import FilesCore
import SwiftUI

/// Compact per-pane path bar:
/// - Leading Back / Forward buttons (to the left of the copy path button)
/// - Copy Path button
/// - Clickable breadcrumbs
/// - Click anywhere on empty space in the path bar to type/edit the path directly (no edit button)
public struct PathBarView: View {
    @Bindable var store: WorkspaceStore
    @Bindable var pane: PaneModel
    let theme: DotfilesThemePalette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(store: WorkspaceStore, pane: PaneModel, theme: DotfilesThemePalette) {
        self.store = store
        self.pane = pane
        self.theme = theme
    }

    public var body: some View {
        let activeTab = pane.activeTab
        let location = activeTab.location

        VStack(spacing: 0) {
            HStack(spacing: 2) {
                // Back button (to the left of Copy Path)
                DotfilesIconButton(
                    systemName: "chevron.left",
                    tooltip: "Back (⌘[)",
                    accessibilityLabel: "Back",
                    size: .inline,
                    iconSize: 10.5,
                    surface: .bg1,
                    theme: theme
                ) {
                    store.activePaneID = pane.id
                    activeTab.goBack()
                }
                .disabled(!activeTab.canGoBack)

                // Forward button (to the left of Copy Path)
                DotfilesIconButton(
                    systemName: "chevron.right",
                    tooltip: "Forward (⌘])",
                    accessibilityLabel: "Forward",
                    size: .inline,
                    iconSize: 10.5,
                    surface: .bg1,
                    theme: theme
                ) {
                    store.activePaneID = pane.id
                    activeTab.goForward()
                }
                .disabled(!activeTab.canGoForward)

                DotfilesDivider(theme: theme, axis: .vertical)
                    .frame(height: 13)
                    .padding(.horizontal, 2)

                // Copy-path button right in front of the path
                Button {
                    store.activePaneID = pane.id
                    pane.copyActivePathToClipboard()
                } label: {
                    Image(systemName: pane.copiedPathFeedback ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(
                            pane.copiedPathFeedback
                                ? theme.statusForegroundColor(for: .green)
                                : (pane.isCopyButtonHovered && !location.isNetwork ? theme.fgOnBg1Color : theme.fgMutedColor)
                        )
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
                        hoverTint: theme.cardRowHoverColor
                    )
                )
                .disabled(location.isNetwork)
                .opacity(location.isNetwork ? 0.42 : 1.0)
                .accessibilityLabel("Copy Path to Clipboard")
                .help("Copy Path to Clipboard (⌥⌘C)")
                .onHover { hovering in
                    pane.isCopyButtonHovered = hovering
                }

                if pane.isEditingPath, !location.isNetwork {
                    EditablePathField(
                        text: $pane.pathDraft,
                        theme: theme,
                        isError: pane.pathError,
                        onCommit: { pane.commitPathEditing() },
                        onCancel: { pane.cancelPathEditing() }
                    )
                    .frame(maxWidth: .infinity, maxHeight: 20)
                    .padding(.horizontal, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(theme.bgDimColor)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(
                                pane.pathError ? theme.redColor : theme.accentColor.opacity(0.85),
                                lineWidth: 1.5
                            )
                    )
                } else {
                    ZStack(alignment: .leading) {
                        // Full-width clickable empty space background -> enters inline edit mode
                        if !location.isNetwork {
                            Color.clear
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(Rectangle())
                                .background(CursorArea(.iBeam))
                                .help("Click empty space to type a path (⌘L)")
                                .onHover { hovering in
                                    pane.isPathEmptySpaceHovered = hovering
                                }
                                .onTapGesture {
                                    store.activePaneID = pane.id
                                    pane.beginPathEditing()
                                }
                        }

                        switch location {
                        case .network:
                            HStack(spacing: 4) {
                                Image(systemName: "network")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(theme.statusForegroundColor(for: .purple))
                                Text("Network")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(theme.fgOnBg1Color)
                            }
                            .padding(.horizontal, 5)

                        case let .directory(url):
                            let segments = BreadcrumbBuilder.segments(
                                for: url,
                                bootVolumeName: store.bootVolumeName
                            )
                            ViewThatFits(in: .horizontal) {
                                breadcrumbsHStack(segments: segments)

                                HStack(spacing: 0) {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        breadcrumbsHStack(segments: segments)
                                    }
                                    Color.clear
                                        .frame(width: 28, height: 22)
                                        .contentShape(Rectangle())
                                        .background(CursorArea(.iBeam))
                                        .onTapGesture {
                                            store.activePaneID = pane.id
                                            pane.beginPathEditing()
                                        }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 3)
                    .frame(maxWidth: .infinity, maxHeight: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(pane.isPathEmptySpaceHovered ? theme.bg2Color.opacity(0.35) : Color.clear)
                    )
                }
            }
            .padding(.horizontal, 6)
            .frame(height: DotfilesDesignTokens.tableHeaderHeight)
            .background(reduceTransparency ? theme.bg1Color : theme.bg1Color.opacity(0.55))
            .overlay(alignment: .bottom) {
                DotfilesDivider(theme: theme, subtle: true)
            }

            if let pathErrorMessage = pane.pathErrorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.statusForegroundColor(for: .red))
                    Text(pathErrorMessage)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.statusForegroundColor(for: .red))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(pathErrorMessage)
                    Spacer(minLength: 4)
                    Button("Dismiss") {
                        pane.pathError = false
                        pane.pathErrorMessage = nil
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(theme.redColor.opacity(0.14))
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(theme.redColor.opacity(0.35))
                        .frame(height: 1)
                }
            }
        }
    }

    private func breadcrumbsHStack(segments: [BreadcrumbSegment]) -> some View {
        HStack(spacing: 1) {
            ForEach(Array(segments.enumerated()), id: \.element.id) { index, seg in
                if index > 0 {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(theme.fgSubtleColor)
                        .padding(.horizontal, 1)
                }
                breadcrumbButton(segment: seg, isLast: index == segments.count - 1)
            }
        }
        .padding(.vertical, 2)
    }

    private func breadcrumbButton(segment: BreadcrumbSegment, isLast: Bool) -> some View {
        let title = segment.isHome ? "~" : segment.title
        return Button {
            store.activePaneID = pane.id
            pane.activeTab.navigate(to: .directory(segment.url))
        } label: {
            HStack(spacing: 3) {
                if segment.isSystemRoot {
                    Image(systemName: "internaldrive.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(isLast ? theme.accentForegroundColor : theme.fgMutedColor)
                }
                Text(title)
                    .font(.system(size: 11.5, weight: isLast ? .semibold : .regular))
                    .foregroundStyle(isLast ? theme.fgOnBg1Color : theme.fgMutedColor)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4.5)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(
            DotfilesPlainFocusButtonStyle(
                theme: theme,
                cornerRadius: 4,
                hoverTint: theme.cardRowHoverColor
            )
        )
        .accessibilityLabel("Folder \(title)")
        .help(segment.url.path)
    }
}
