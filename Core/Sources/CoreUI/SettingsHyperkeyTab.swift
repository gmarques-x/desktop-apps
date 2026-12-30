import CoreConfig
import DotfilesUI
import SwiftUI

extension SettingsView {
    // MARK: - Hyperkey

    var hyperkeyTab: some View {
        let theme = model.theme
        let enabled = model.config.hyperkey.enabled

        return VStack(alignment: .leading, spacing: DotfilesDesignTokens.detailSectionSpacing) {
            configErrorSection

            cardSection("Caps Lock") {
                toggleRow(
                    "Enable Hyperkey",
                    subtitle: "Hold Caps Lock to emit ⌃⌥⇧⌘ without triggering Caps Lock.",
                    systemImage: "command",
                    isOn: Binding(
                        get: { model.config.hyperkey.enabled },
                        set: { model.config.hyperkey.enabled = $0; model.commit() }
                    )
                )

                VStack(spacing: 0) {
                    DotfilesDivider(theme: theme, subtle: true)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Quick Tap Action")
                            .font(DotfilesTypography.bodyMedium)
                            .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                            .opacity(enabled ? 1.0 : 0.5)

                        Picker(
                            "Quick Tap Action",
                            selection: Binding(
                                get: { model.config.hyperkey.quickTapAction },
                                set: { model.config.hyperkey.quickTapAction = $0; model.commit() }
                            )
                        ) {
                            ForEach(QuickTapAction.allCases, id: \.self) { action in
                                Text(action.displayName).tag(action)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("Quick Tap Action")
                    }
                    .padding(.vertical, 10)
                    .frame(minHeight: DotfilesDesignTokens.settingsRowMinHeight, alignment: .leading)
                }
                .disabled(!enabled)

                DotfilesSettingRow(
                    "Quick Tap Threshold",
                    showsTopDivider: true,
                    theme: theme
                ) {
                    HStack(spacing: 10) {
                        Slider(
                            value: Binding(
                                get: { Double(model.config.hyperkey.quickTapThresholdMs) },
                                set: { newVal in
                                    let clamped = HyperkeyConfig.clampQuickTapThreshold(Int(newVal.rounded()))
                                    if model.config.hyperkey.quickTapThresholdMs != clamped {
                                        model.config.hyperkey.quickTapThresholdMs = clamped
                                        model.commitDebounced()
                                    }
                                }
                            ),
                            in: 100...400,
                            step: 10
                        )
                        .frame(minWidth: 130, maxWidth: 185)
                        .accessibilityLabel("Quick Tap Threshold")

                        Text("\(model.config.hyperkey.quickTapThresholdMs) ms")
                            .font(DotfilesTypography.mono)
                            .monospacedDigit()
                            .foregroundStyle(theme.fgMutedColor)
                            .frame(minWidth: 52, alignment: .trailing)

                        Stepper(
                            "",
                            value: Binding(
                                get: { model.config.hyperkey.quickTapThresholdMs },
                                set: { newVal in
                                    let clamped = HyperkeyConfig.clampQuickTapThreshold(newVal)
                                    if model.config.hyperkey.quickTapThresholdMs != clamped {
                                        model.config.hyperkey.quickTapThresholdMs = clamped
                                        model.commit()
                                    }
                                }
                            ),
                            in: 100...400,
                            step: 10
                        )
                        .labelsHidden()
                        .accessibilityLabel("Quick Tap Threshold milliseconds")
                    }
                }
                .disabled(!enabled)
            }

            cardSection("Hyperkey shortcuts") {
                DotfilesSettingRow(
                    "Window shortcuts",
                    subtitle: "Snap, tile, resize, and move windows across displays or Desktops.",
                    systemImage: "macwindow.on.rectangle",
                    theme: theme
                ) {
                    Button {
                        model.selectedTab = .windows
                    } label: {
                        Label("Windows", systemImage: "macwindow.on.rectangle")
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                }

                DotfilesSettingRow(
                    "App shortcuts",
                    subtitle: "Launch, focus, or hide favorite applications with a single shortcut.",
                    systemImage: "bolt",
                    showsTopDivider: true,
                    theme: theme
                ) {
                    Button {
                        model.selectedTab = .launcher
                    } label: {
                        Label("Launcher", systemImage: "bolt")
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                }
            }

            cardSection {
                Label {
                    Text("Remaps Caps Lock so holding it acts as ⌃⌥⇧⌘ (Hyper) without triggering the Caps Lock light or delay. Normal Caps Lock behavior is automatically restored whenever Core closes.")
                        .font(DotfilesTypography.secondary)
                        .foregroundStyle(theme.fgMutedColor)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "info.circle")
                        .foregroundStyle(theme.accentForegroundColor)
                }
            }
        }
    }
}
