import SwiftUI

public struct SidebarView: View {
    @Bindable var store: CommandCenterStore
    let theme: DotfilesThemePalette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(store: CommandCenterStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    monitorSection
                    consoleSection
                    pinnedSection
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }

            DotfilesDivider(theme: theme, subtle: true)

            // Hardware footer card
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: "laptopcomputer")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.accentForegroundColor)
                        .accessibilityHidden(true)
                    Text(store.hardware.chipName)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.fgOnBg1Color)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Text(String(format: "%.0f GB · %d Cores", store.hardware.totalMemoryGB, store.hardware.totalCores))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(theme.fgMutedColor)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text("\(store.hardware.osVersionString) · Up \(store.hardware.uptimeString)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(theme.fgSubtleColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous)
                    .fill(theme.bg1Color.opacity(reduceTransparency ? 1.0 : 0.9))
            )
            .overlay(
                RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
            )
            .padding(10)
            .accessibilityElement(children: .combine)
        }
        .frame(width: store.sidebarWidth)
        .background(theme.bgDimColor)
        .overlay(alignment: .trailing) {
            DotfilesDivider(theme: theme, axis: .vertical)
                .overlay {
                    Color.clear
                        .frame(width: 8)
                        .contentShape(Rectangle())
                        .background(DotfilesCursorArea(.resizeLeftRight))
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    if !store.isResizingSidebar {
                                        store.isResizingSidebar = true
                                        store.sidebarResizeStartWidth = store.sidebarWidth
                                    }
                                    let next = store.sidebarResizeStartWidth + value.translation.width
                                    store.sidebarWidth = CommandCenterStore.clampSidebarWidth(next)
                                }
                                .onEnded { _ in
                                    store.isResizingSidebar = false
                                    store.persistSidebarWidth()
                                }
                        )
                }
        }
    }

    private var monitorSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            sectionHeader("MONITOR")
            navRow(.overview, icon: "square.grid.2x2")
            navRow(.processes, icon: "waveform.path.ecg", badge: "\(store.processes.count)")
            navRow(.network, icon: "network", badge: "\(store.sockets.count)")
        }
    }

    private var consoleSection: some View {
        let faultErr = store.faultAndErrorCount
        let crashCount = store.crashLoopAgentCount
        return VStack(alignment: .leading, spacing: 2) {
            sectionHeader("CONSOLE")
            navRow(
                .logs,
                icon: "terminal",
                badge: faultErr > 0 ? "\(faultErr)" : nil,
                badgeSemantic: faultErr > 0 ? .red : nil
            )
            navRow(
                .agents,
                icon: "shield.lefthalf.filled",
                badge: crashCount > 0 ? "\(crashCount)!" : "\(store.launchAgents.count)",
                badgeSemantic: crashCount > 0 ? .orange : nil
            )
        }
    }

    private var pinnedSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            sectionHeader("PINNED")
            pinnedRow(name: "Core", bundleIdentifier: "com.dotfiles.core", tag: "Suite", semantic: .green)
            pinnedRow(name: "VPN", bundleIdentifier: "com.dotfiles.vpn", tag: store.telemetry.network.vpnInterface ?? "WG", semantic: .aqua)
            pinnedRow(name: "Files", bundleIdentifier: "com.dotfiles.files", tag: "Suite", semantic: .blue)
            pinnedRow(name: "Editor", bundleIdentifier: "com.dotfiles.editor", tag: "Suite", semantic: .purple)
            pinnedRow(name: "Ghostty", bundleIdentifier: "com.mitchellh.ghostty", tag: "Term", semantic: .yellow)
        }
    }

    private func sectionHeader(_ text: String) -> some View {
        CCSectionLabel(text, theme: theme)
            .padding(.horizontal, 6)
            .padding(.bottom, 3)
    }

    private func navRow(
        _ section: CommandCenterSection,
        icon: String,
        badge: String? = nil,
        badgeSemantic: DotfilesSemanticColor? = nil
    ) -> some View {
        SidebarNavRow(
            title: section.rawValue,
            icon: icon,
            badge: badge,
            badgeSemantic: badgeSemantic,
            isSelected: store.activeSection == section,
            theme: theme
        ) {
            store.activeSection = section
        }
    }

    private func pinnedRow(
        name: String,
        bundleIdentifier: String,
        tag: String,
        semantic: DotfilesSemanticColor
    ) -> some View {
        let matchedProcess = store.matchingPinnedProcess(name: name, bundleIdentifier: bundleIdentifier)
        return SidebarPinnedRow(
            name: name,
            tag: tag,
            dotColor: theme.chartStrokeColor(for: semantic),
            isRunning: matchedProcess != nil,
            theme: theme
        ) {
            if let match = matchedProcess {
                store.inspectProcess(pid: match.pid)
            } else {
                store.viewLogs(for: name)
            }
        }
    }
}

private struct SidebarNavRow: View {
    let title: String
    let icon: String
    let badge: String?
    let badgeSemantic: DotfilesSemanticColor?
    let isSelected: Bool
    let theme: DotfilesThemePalette
    let action: () -> Void

    var body: some View {
        let badgeBaseColor = badgeSemantic.map { theme.semanticColor(for: $0) }
        let badgeTextColor = badgeSemantic.map { theme.statusForegroundColor(for: $0) } ?? theme.fgOnBg2Color

        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isSelected ? theme.ghostButtonForegroundColor(isActive: true) : theme.fgMutedColor)
                    .frame(width: 16)
                    .accessibilityHidden(true)

                Text(title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? theme.sidebarSelectionFgColor : theme.fgOnBgDimColor)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let badge {
                    Text(badge)
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(badgeTextColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule().fill(
                                badgeBaseColor?.opacity(0.15)
                                    ?? (isSelected ? theme.bg2Color : theme.bg2Color.opacity(0.8))
                            )
                        )
                        .background {
                            if isSelected && badgeBaseColor != nil {
                                Capsule().fill(theme.bg1Color)
                            }
                        }
                        .overlay(
                            Capsule().strokeBorder(
                                (badgeBaseColor ?? theme.bg3Color).opacity(badgeBaseColor != nil ? 0.34 : 0.65),
                                lineWidth: 1
                            )
                        )
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: CCDesign.controlRadius, style: .continuous)
                    .fill(isSelected ? theme.sidebarSelectionBgColor : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(
            DotfilesPlainFocusButtonStyle(
                theme: theme,
                cornerRadius: CCDesign.controlRadius,
                hoverTint: isSelected ? nil : theme.sidebarHoverColor
            )
        )
        .accessibilityLabel(badge.map { "\(title), \($0)" } ?? title)
        .accessibilityValue(isSelected ? "Selected" : "")
    }
}

private struct SidebarPinnedRow: View {
    let name: String
    let tag: String
    let dotColor: Color
    let isRunning: Bool
    let theme: DotfilesThemePalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Group {
                    if isRunning {
                        Circle()
                            .fill(dotColor)
                    } else {
                        Circle()
                            .strokeBorder(theme.fgSubtleColor.opacity(0.75), lineWidth: 1.25)
                    }
                }
                .frame(width: 7, height: 7)
                .padding(.horizontal, 4.5)
                .accessibilityHidden(true)

                Text(name)
                    .font(.system(size: 12))
                    .foregroundStyle(isRunning ? theme.fgOnBgDimColor : theme.fgMutedColor)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(tag)
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.fgSubtleColor)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(
            DotfilesPlainFocusButtonStyle(
                theme: theme,
                cornerRadius: CCDesign.controlRadius,
                hoverTint: theme.sidebarHoverColor
            )
        )
        .accessibilityLabel("Pinned app \(name), \(tag), \(isRunning ? "Running" : "Not running")")
        .accessibilityHint(isRunning ? "Inspect running \(name) process" : "View logs for \(name)")
    }
}
