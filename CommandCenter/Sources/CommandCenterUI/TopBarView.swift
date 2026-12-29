import SwiftUI

public struct TopBarView: View {
    @Bindable var store: CommandCenterStore
    let theme: DotfilesThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
            HStack(spacing: 4) {
                if store.isReviewingHistory {
                    Button {
                        store.returnToLive()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 10.5, weight: .semibold))
                                .accessibilityHidden(true)
                            Text("Live")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(theme.cpuCopperForegroundColor)
                        .padding(.horizontal, 8)
                        .frame(minHeight: DotfilesDesignTokens.toolbarIconHitSize.height)
                        .background(
                            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                .fill(theme.cpuCopperStrokeColor.opacity(0.14))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                .strokeBorder(theme.cpuCopperStrokeColor.opacity(0.45), lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: DotfilesDesignTokens.controlRadius))
                    .help("Return to Live telemetry (Esc)")
                    .accessibilityLabel("Return to Live telemetry")
                }

                TopBarLiveButton(
                    isLiveSampling: store.isLiveSampling,
                    isReviewingHistory: store.isReviewingHistory,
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
                    surface: .bgDim,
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
                    surface: .bgDim,
                    theme: theme
                ) {
                    store.refreshNow()
                }
            }
        }
    }
}

private struct TopBarLiveButton: View {
    let isLiveSampling: Bool
    let isReviewingHistory: Bool
    let theme: DotfilesThemePalette
    let action: () -> Void

    var body: some View {
        let dotColor: Color = {
            if !isLiveSampling {
                return theme.statusForegroundColor(for: .yellow)
            }
            return isReviewingHistory ? theme.cpuCopperStrokeColor : theme.statusForegroundColor(for: .green)
        }()
        let labelText: String = {
            if !isLiveSampling { return "Paused" }
            return isReviewingHistory ? "History" : "Live"
        }()

        Button(action: action) {
            HStack(spacing: 5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
                Text(labelText)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.fgOnBgDimColor)
                    .lineLimit(1)
            }
            .padding(.horizontal, 7)
            .frame(minHeight: DotfilesDesignTokens.toolbarIconHitSize.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(
            DotfilesPlainFocusButtonStyle(
                theme: theme,
                cornerRadius: DotfilesDesignTokens.controlRadius,
                hoverTint: theme.sidebarHoverColor
            )
        )
        .help("Pause / Resume Live Sampling (⌘P)")
        .accessibilityLabel(isLiveSampling ? "Live sampling active" : "Live sampling paused")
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
