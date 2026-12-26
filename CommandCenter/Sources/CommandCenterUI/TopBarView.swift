import SwiftUI

public struct TopBarView: View {
    @Bindable var store: CommandCenterStore
    let theme: DotfilesThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(store: CommandCenterStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        DotfilesTopBar(theme: theme) {
            TopBarIconButton(
                systemImage: "sidebar.left",
                tooltip: "Toggle Sidebar (⌥⌘S)",
                accessibilityLabel: "Toggle sidebar",
                isActive: store.sidebarVisible,
                surface: .bgDim,
                theme: theme
            ) {
                DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeInOut(duration: 0.16)) {
                    store.sidebarVisible.toggle()
                }
            }

            Text(store.activeSection.rawValue)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.fgOnBgDimColor)
                .lineLimit(1)
                .padding(.horizontal, 4)
                .allowsHitTesting(false)
                .accessibilityAddTraits(.isHeader)
        } center: {
            DotfilesSearchContainer(
                text: $store.searchQuery,
                placeholder: store.activeSection.searchPlaceholder,
                theme: theme,
                focusTrigger: store.searchFocusTrigger
            )
            .frame(minWidth: 140, idealWidth: 240, maxWidth: 280)
        } trailing: {
            HStack(spacing: 3) {
                TopBarLiveButton(
                    isLiveSampling: store.isLiveSampling,
                    theme: theme
                ) {
                    store.toggleLiveSampling()
                }

                DotfilesDivider(theme: theme, axis: .vertical)
                    .frame(height: 14)
                    .padding(.horizontal, 2)

                let inspectorAvailable = store.activeSection == .processes
                TopBarIconButton(
                    systemImage: "sidebar.right",
                    tooltip: inspectorAvailable
                        ? "Toggle Process Inspector (⌥⌘I)"
                        : "Process Inspector (available in Processes)",
                    accessibilityLabel: "Toggle process inspector",
                    isActive: inspectorAvailable && store.inspectorVisible,
                    surface: .bg1,
                    theme: theme
                ) {
                    guard store.activeSection == .processes else { return }
                    DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeInOut(duration: 0.15)) {
                        store.inspectorVisible.toggle()
                    }
                }
                .disabled(!inspectorAvailable)

                TopBarIconButton(
                    systemImage: "arrow.clockwise",
                    tooltip: "Sample Now (⌘R)",
                    accessibilityLabel: "Sample now",
                    surface: .bg1,
                    theme: theme
                ) {
                    store.refreshNow()
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous)
                    .fill(theme.bg1Color.opacity(reduceTransparency ? 1.0 : 0.9))
            )
            .overlay(
                RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
            )
        }
    }
}

private struct TopBarLiveButton: View {
    let isLiveSampling: Bool
    let theme: DotfilesThemePalette
    let action: () -> Void

    var body: some View {
        let dotColor = theme.statusForegroundColor(for: isLiveSampling ? .green : .yellow)
        Button(action: action) {
            HStack(spacing: 5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6.5, height: 6.5)
                    .accessibilityHidden(true)
                Text(isLiveSampling ? "Live · 1s" : "Paused")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.fgOnBg1Color)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: DotfilesDesignTokens.toolbarIconHitSize.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(
            DotfilesPlainFocusButtonStyle(
                theme: theme,
                cornerRadius: DotfilesDesignTokens.controlRadius,
                hoverTint: theme.cardRowHoverColor
            )
        )
        .help("Pause / Resume Live Sampling (⌘P)")
        .accessibilityLabel(isLiveSampling ? "Live sampling active, 1 second interval" : "Live sampling paused")
        .accessibilityHint("Toggles live telemetry, log streaming, and speed test updates")
    }
}

private struct TopBarIconButton: View {
    let systemImage: String
    let tooltip: String
    let accessibilityLabel: String
    var isActive: Bool = false
    var surface: DotfilesIconButton.Surface = .bgDim
    let theme: DotfilesThemePalette
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    private var idleForeground: Color {
        switch surface {
        case .bgDim: return theme.fgOnBgDimColor
        case .bg: return theme.fgOnBgColor
        case .bg1: return theme.fgOnBg1Color
        }
    }

    private var hoverBackground: Color {
        switch surface {
        case .bgDim: return theme.sidebarHoverColor
        case .bg: return theme.rowHoverColor
        case .bg1: return theme.cardRowHoverColor
        }
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle((isActive && isEnabled) ? theme.ghostButtonForegroundColor(isActive: true) : idleForeground)
                .opacity(isEnabled ? 1.0 : 0.42)
                .frame(
                    minWidth: DotfilesDesignTokens.toolbarIconHitSize.width,
                    minHeight: DotfilesDesignTokens.toolbarIconHitSize.height
                )
                .background(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                        .fill((isActive && isEnabled) ? theme.accentColor.opacity(0.16) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(
            DotfilesPlainFocusButtonStyle(
                theme: theme,
                cornerRadius: DotfilesDesignTokens.controlRadius,
                hoverTint: isActive ? nil : hoverBackground
            )
        )
        .help(tooltip)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(isActive && isEnabled ? "Active" : "")
    }
}
