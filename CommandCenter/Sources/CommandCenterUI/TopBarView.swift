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
            HStack(spacing: 6) {
                DotfilesIconButton(
                    systemName: "sidebar.left",
                    tooltip: "Toggle Sidebar (⌥⌘S)",
                    accessibilityLabel: "Toggle sidebar",
                    isActive: store.sidebarVisible,
                    size: .toolbar,
                    iconSize: 12,
                    surface: .bgDim,
                    theme: theme
                ) {
                    DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeInOut(duration: 0.16)) {
                        store.sidebarVisible.toggle()
                    }
                }

                Text(store.activeSection.rawValue)
                    .font(DotfilesTypography.windowTitle)
                    .tracking(-0.15)
                    .foregroundStyle(theme.fgOnBgDimColor)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .allowsHitTesting(false)
                    .accessibilityAddTraits(.isHeader)
            }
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
                DotfilesIconButton(
                    systemName: "sidebar.right",
                    tooltip: inspectorAvailable
                        ? "Toggle Process Inspector (⌥⌘I)"
                        : "Process Inspector (available in Processes)",
                    accessibilityLabel: "Toggle process inspector",
                    isActive: inspectorAvailable && store.inspectorVisible,
                    size: .toolbar,
                    iconSize: 12,
                    surface: .bgDim,
                    theme: theme
                ) {
                    guard store.activeSection == .processes else { return }
                    DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeInOut(duration: 0.15)) {
                        store.inspectorVisible.toggle()
                    }
                }
                .disabled(!inspectorAvailable)
                .accessibilityValue(inspectorAvailable && store.inspectorVisible ? "Active" : "")

                DotfilesIconButton(
                    systemName: "arrow.clockwise",
                    tooltip: "Sample Now (⌘R)",
                    accessibilityLabel: "Sample now",
                    size: .toolbar,
                    iconSize: 12,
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
            HStack(spacing: 6) {
                Circle()
                    .fill(dotColor)
                    .frame(width: DotfilesDesignTokens.statusDotSize, height: DotfilesDesignTokens.statusDotSize)
                    .accessibilityHidden(true)
                Text(labelText)
                    .font(DotfilesTypography.control.monospacedDigit())
                    .foregroundStyle(theme.fgOnBgDimColor)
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
                hoverTint: theme.sidebarHoverColor
            )
        )
        .help("Pause / Resume Live Sampling (⌘P)")
        .accessibilityLabel(isLiveSampling ? "Live sampling active" : "Live sampling paused")
        .accessibilityHint("Toggles live telemetry, log streaming, and speed test updates")
    }
}
