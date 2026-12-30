import AppKit
import FilesCore
import SwiftUI

public struct NetworkView: View {
    @Bindable var store: WorkspaceStore
    @Bindable var tab: TabModel
    let theme: DotfilesThemePalette

    public init(store: WorkspaceStore, tab: TabModel, theme: DotfilesThemePalette) {
        self.store = store
        self.tab = tab
        self.theme = theme
    }

    public var body: some View {
        let monitor = store.networkMonitor

        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Network")
                            .font(DotfilesTypography.pageTitle)
                            .tracking(-0.2)
                            .foregroundStyle(theme.fgOnBgColor)
                        Text("Mounted shares and discovered local file servers")
                            .font(DotfilesTypography.secondary)
                            .foregroundStyle(theme.fgMutedColor)
                    }

                    Spacer()

                    Button {
                        store.presentMountShareSheet()
                    } label: {
                        Label("Mount Share", systemImage: "link.badge.plus")
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    .accessibilityLabel("Mount Share")

                    DotfilesIconButton(
                        systemName: "arrow.clockwise",
                        tooltip: "Rescan Network",
                        accessibilityLabel: "Rescan Network",
                        size: .inline,
                        surface: .bg,
                        theme: theme
                    ) {
                        monitor.startScanning()
                    }
                }

                // Mounted network volumes
                VStack(alignment: .leading, spacing: 8) {
                    DotfilesSectionHeader("Mounted Shares", style: .group, theme: theme)

                    if monitor.mountedShares.isEmpty {
                        Text("No network volumes are currently mounted.")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.fgMutedColor)
                            .padding(.vertical, 6)
                    } else {
                        ForEach(monitor.mountedShares) { entry in
                            NetworkRowButton(
                                entry: entry,
                                icon: "externaldrive.connected.to.line.below",
                                tint: theme.accentForegroundColor,
                                tintFill: theme.accentColor,
                                theme: theme
                            ) {
                                if case let .mountedVolume(url) = entry.kind {
                                    tab.navigate(to: .directory(url))
                                }
                            }
                        }
                    }
                }

                // Bonjour servers
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        DotfilesSectionHeader("Discovered Servers", style: .group, theme: theme)
                        if monitor.isScanning {
                            ProgressView()
                                .scaleEffect(0.45)
                                .frame(width: 12, height: 12)
                        }
                    }

                    if monitor.discoveredHosts.isEmpty {
                        if monitor.isScanning {
                            Text("Scanning local network for SMB, AFP, and SFTP servers…")
                                .font(.system(size: 12))
                                .foregroundStyle(theme.fgMutedColor)
                                .padding(.vertical, 6)
                        } else {
                            HStack(spacing: 10) {
                                Text("No SMB, AFP, or SFTP servers discovered")
                                    .font(.system(size: 12))
                                    .foregroundStyle(theme.fgMutedColor)
                                Button("Rescan") {
                                    monitor.startScanning()
                                }
                                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                            }
                            .padding(.vertical, 6)
                        }
                    } else {
                        ForEach(monitor.discoveredHosts) { entry in
                            NetworkRowButton(
                                entry: entry,
                                icon: entry.isSFTP ? "terminal" : "server.rack",
                                tint: theme.statusForegroundColor(for: entry.isSFTP ? .aqua : .purple),
                                tintFill: entry.isSFTP ? theme.aquaColor : theme.purpleColor,
                                actionBadge: entry.isSFTP ? "Open SFTP" : "Mount",
                                theme: theme
                            ) {
                                store.handleNetworkEntry(entry, in: tab)
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .onAppear {
            monitor.startScanning()
        }
    }
}

private struct NetworkRowButton: View {
    let entry: NetworkEntry
    let icon: String
    let tint: Color
    let tintFill: Color
    var actionBadge: String? = nil
    let theme: DotfilesThemePalette
    let action: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()

    var body: some View {
        Button(action: action) {
            NetworkRowContent(
                entry: entry,
                icon: icon,
                tint: tint,
                tintFill: tintFill,
                actionBadge: actionBadge,
                isHovered: hoverModel.isHovered,
                theme: theme
            )
        }
        .buttonStyle(NetworkCardPressStyle(isHovered: hoverModel.isHovered, theme: theme))
        .onHover { hoverModel.isHovered = $0 }
        .accessibilityLabel("\(entry.name), \(entry.subtitle)")
    }
}

private struct NetworkRowContent: View {
    let entry: NetworkEntry
    let icon: String
    let tint: Color
    let tintFill: Color
    let actionBadge: String?
    let isHovered: Bool
    let theme: DotfilesThemePalette

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(tintFill.opacity(0.15))
                )

            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name)
                    .font(DotfilesTypography.bodyMedium)
                    .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                    .lineLimit(1)
                    .help(entry.name)
                Text(entry.subtitle)
                    .font(DotfilesTypography.secondary)
                    .foregroundStyle(theme.fgMutedColor)
                    .lineLimit(1)
                    .help(entry.subtitle)
            }

            Spacer()

            if let actionBadge {
                DotfilesStatusPill(actionBadge, semantic: entry.isSFTP ? .aqua : .neutral, theme: theme)
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isHovered ? theme.fgOnBg1Color : theme.fgMutedColor)
        }
    }
}

private struct NetworkCardPressStyle: ButtonStyle {
    let isHovered: Bool
    let theme: DotfilesThemePalette
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .fill(
                        configuration.isPressed
                            ? (reduceTransparency ? theme.bg2Color : theme.bg2Color.opacity(0.95))
                            : (isHovered ? theme.bg1Color : theme.surfaceRaisedColor)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(
                        isFocused ? theme.accentColor : (isHovered ? theme.accentColor.opacity(0.45) : theme.cardBorderColor),
                        lineWidth: isFocused ? DotfilesDesignTokens.focusRingWidth : 1
                    )
                    .allowsHitTesting(false)
            )
            .contentShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous))
            .animation(
                DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
                value: isHovered
            )
            .animation(
                DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
                value: configuration.isPressed
            )
    }
}
