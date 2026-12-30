import AppKit
import FilesCore
import SwiftUI

/// Compact per-pane path bar:
/// - Leading Back / Forward buttons + Copy Path button
/// - Smart collapsing breadcrumbs that ALWAYS keep the active location & its parent visible
///   with a clickable `…` ellipsis menu for collapsed intermediate ancestors
/// - Click empty space to type/edit the path directly
public struct PathBarView: View {
    @Bindable var store: WorkspaceStore
    @Bindable var pane: PaneModel
    let theme: DotfilesThemePalette
    var isFocused: Bool = true
    var isCompactQuad: Bool = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(
        store: WorkspaceStore,
        pane: PaneModel,
        theme: DotfilesThemePalette,
        isFocused: Bool = true,
        isCompactQuad: Bool = false
    ) {
        self.store = store
        self.pane = pane
        self.theme = theme
        self.isFocused = isFocused
        self.isCompactQuad = isCompactQuad
    }

    public var body: some View {
        let activeTab = pane.activeTab
        let location = activeTab.location
        let barHeight: CGFloat = isCompactQuad ? 25 : DotfilesDesignTokens.tableHeaderHeight

        VStack(spacing: 0) {
            HStack(spacing: isCompactQuad ? 1 : 2) {
                DotfilesIconButton(
                    systemName: "chevron.left",
                    tooltip: "Back (⌘[)",
                    accessibilityLabel: "Back",
                    size: .inline,
                    iconSize: isCompactQuad ? 9.5 : 10.5,
                    surface: .bg,
                    theme: theme
                ) {
                    store.focusFilesPane(id: pane.id)
                    activeTab.goBack()
                }
                .disabled(!activeTab.canGoBack)

                DotfilesIconButton(
                    systemName: "chevron.right",
                    tooltip: "Forward (⌘])",
                    accessibilityLabel: "Forward",
                    size: .inline,
                    iconSize: isCompactQuad ? 9.5 : 10.5,
                    surface: .bg,
                    theme: theme
                ) {
                    store.focusFilesPane(id: pane.id)
                    activeTab.goForward()
                }
                .disabled(!activeTab.canGoForward)

                if !isCompactQuad {
                    DotfilesDivider(theme: theme, axis: .vertical)
                        .frame(height: 13)
                        .padding(.horizontal, 2)
                }

                Button {
                    store.focusFilesPane(id: pane.id)
                    pane.copyActivePathToClipboard()
                } label: {
                    Image(systemName: pane.copiedPathFeedback ? "checkmark" : "doc.on.doc")
                        .font(.system(size: isCompactQuad ? 9.5 : 10.5, weight: .semibold))
                        .foregroundStyle(
                            pane.copiedPathFeedback
                                ? theme.statusForegroundColor(for: .green)
                                : (pane.isCopyButtonHovered && !location.isNetwork ? theme.fgOnBg1Color : theme.fgMutedColor)
                        )
                        .frame(
                            minWidth: isCompactQuad ? 20 : DotfilesDesignTokens.inlineIconHitSize.width,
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
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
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
                                        store.focusFilesPane(id: pane.id)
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
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(theme.fgOnBg1Color)
                                }
                                .padding(.horizontal, 5)

                            case let .directory(url):
                                let segments = BreadcrumbBuilder.segments(
                                    for: url,
                                    bootVolumeName: store.bootVolumeName
                                )
                                let displayItems = BreadcrumbBuilder.compactDisplayItems(
                                    from: segments,
                                    availableWidth: max(80, Double(geo.size.width) - 24),
                                    keepLeadingRoot: !isCompactQuad
                                )
                                HStack(spacing: 1) {
                                    ForEach(Array(displayItems.enumerated()), id: \.element.id) { index, item in
                                        if index > 0 {
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 8, weight: .semibold))
                                                .foregroundStyle(theme.fgSubtleColor)
                                                .padding(.horizontal, 1)
                                        }
                                        switch item {
                                        case let .collapsedMenu(_, hiddenSegments):
                                            collapsedBreadcrumbMenu(hiddenSegments: hiddenSegments)
                                        case let .segment(seg, isActive, _):
                                            breadcrumbButton(segment: seg, isActive: isActive)
                                        }
                                    }
                                }
                                .padding(.vertical, 1)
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
            .padding(.horizontal, isCompactQuad ? 4 : 6)
            .frame(height: barHeight)
            .background(
                isFocused
                    ? theme.bgColor
                    : (reduceTransparency ? theme.bgDimColor : theme.bgDimColor.opacity(0.55))
            )
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(isFocused ? theme.accentColor.opacity(0.28) : theme.subtleDividerColor)
                    .frame(height: 1)
                    .allowsHitTesting(false)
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

    private func collapsedBreadcrumbMenu(hiddenSegments: [BreadcrumbSegment]) -> some View {
        Menu {
            ForEach(hiddenSegments) { seg in
                Button(seg.isHome ? "~ (Home)" : seg.title) {
                    store.focusFilesPane(id: pane.id)
                    pane.activeTab.navigate(to: .directory(seg.url))
                }
            }
        } label: {
            Text("…")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(theme.fgMutedColor)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(theme.bg2Color.opacity(0.55)))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Show \(hiddenSegments.count) parent folders")
        .help("Show \(hiddenSegments.count) collapsed ancestor folder\(hiddenSegments.count == 1 ? "" : "s")")
    }

    private func breadcrumbButton(segment: BreadcrumbSegment, isActive: Bool) -> some View {
        let title = segment.isHome ? "~" : segment.title
        let isDropTarget = pane.dropTargetBreadcrumbID == segment.id
        return Button {
            store.focusFilesPane(id: pane.id)
            pane.activeTab.navigate(to: .directory(segment.url))
        } label: {
            HStack(spacing: 3) {
                if segment.isSystemRoot {
                    Image(systemName: "internaldrive.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(isActive && isFocused ? theme.accentForegroundColor : theme.fgMutedColor)
                }
                Text(title)
                    .font(.system(size: isCompactQuad ? 11 : 11.5, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(
                        isActive
                            ? (isFocused ? theme.sidebarSelectionFgColor : theme.fgOnBgDimColor)
                            : theme.fgMutedColor
                    )
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, isActive ? 6 : 4)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isDropTarget ? theme.accentColor.opacity(0.24) : (isActive && isFocused ? theme.sidebarSelectionBgColor : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(isDropTarget ? theme.accentColor : Color.clear, lineWidth: 1.5)
                    .allowsHitTesting(false)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(
            DotfilesPlainFocusButtonStyle(
                theme: theme,
                cornerRadius: 4,
                hoverTint: theme.cardRowHoverColor
            )
        )
        .layoutPriority(isActive ? 2 : 1)
        .accessibilityLabel("Folder \(title)\(isActive ? ", active location" : "")")
        .help(segment.url.path)
        .onDrop(
            of: [.fileURL],
            isTargeted: Binding(
                get: { pane.dropTargetBreadcrumbID == segment.id },
                set: { targeted in
                    if targeted {
                        pane.dropTargetBreadcrumbID = segment.id
                    } else if pane.dropTargetBreadcrumbID == segment.id {
                        pane.dropTargetBreadcrumbID = nil
                    }
                }
            )
        ) { providers in
            pane.dropTargetBreadcrumbID = nil
            let optionAtDrop = NSEvent.modifierFlags.contains(.option)
            extractDroppedFileURLs(from: providers) { urls in
                _ = store.handleFileDrop(urls, into: segment.url, forceCopy: optionAtDrop)
            }
            return true
        }
    }
}
