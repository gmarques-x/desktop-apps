import AppKit
import CoreConfig
import DotfilesUI
import SwiftUI

extension SettingsView {
    // MARK: - General

    var generalTab: some View {
        let theme = model.theme

        return VStack(alignment: .leading, spacing: DotfilesDesignTokens.sectionSpacing) {
            configErrorSection

            cardSection("Startup") {
                toggleRow(
                    "Launch at Login",
                    subtitle: "Start Core automatically when you sign in to macOS.",
                    isOn: Binding(
                        get: { model.config.general.launchAtLogin },
                        set: { model.onToggleLaunchAtLogin?($0) }
                    )
                )
            }

            cardSection("Red Bull (Keep Awake)") {
                toggleRow(
                    "Red Bull Mode",
                    subtitle: "Prevents idle and display sleep and ignores closing or opening the lid. Automatically turns off when Core quits.",
                    isOn: Binding(
                        get: { model.redBullEnabled },
                        set: { model.onToggleRedBull?($0) }
                    )
                )
                .disabled(model.redBullTransitioning)

                cardDivider

                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.redBullSeamlessHelperInstalled ? "Seamless helper installed" : "Instant zero-prompt toggles")
                            .font(.body)
                            .foregroundStyle(theme.fgOnBg1Color)
                        Text(
                            model.redBullSeamlessHelperInstalled
                                ? "Toggles Red Bull mode and restores sleep on quit with zero admin prompts."
                                : "Optional locked-down root helper for pmset disablesleep (otherwise uses Touch ID / password)."
                        )
                        .font(.caption)
                        .foregroundStyle(theme.fgMutedColor)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if model.redBullSeamlessHelperInstalled {
                        Button(model.redBullHelperBusy ? "Removing…" : "Remove Helper") {
                            model.onUninstallRedBullHelper?()
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                        .disabled(model.redBullHelperBusy)
                    } else {
                        Button(model.redBullHelperBusy ? "Installing…" : "Install Helper…") {
                            model.onInstallRedBullHelper?()
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                        .disabled(model.redBullHelperBusy)
                    }
                }
            }

            cardSection("Shortcut Conflicts") {
                toggleRow(
                    "Automatically disable conflicting macOS shortcuts",
                    subtitle: "Automatically disables macOS symbolic shortcuts that collide with Core and restores them cleanly on quit.",
                    isOn: Binding(
                        get: { model.config.general.autoDisableConflictingMacOSShortcuts },
                        set: {
                            model.config.general.autoDisableConflictingMacOSShortcuts = $0
                            model.commit()
                        }
                    )
                )

                cardDivider

                if !model.disabledMacOSShortcuts.isEmpty {
                    let count = model.disabledMacOSShortcuts.count
                    let names = model.disabledMacOSShortcuts.map(\.systemName).joined(separator: ", ")

                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(count) conflicting macOS \(count == 1 ? "shortcut" : "shortcuts") disabled")
                                .font(.body)
                                .foregroundStyle(theme.fgOnBg1Color)
                            Text(names)
                                .font(.caption)
                                .foregroundStyle(theme.fgMutedColor)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Button("Restore Disabled Shortcuts") {
                            model.onReenableAllMacOSShortcuts?()
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    }
                } else if !model.macOSConflicts.isEmpty {
                    let count = model.macOSConflicts.count
                    HStack(alignment: .center, spacing: 10) {
                        Label(
                            "\(count) macOS shortcut \(count == 1 ? "conflict" : "conflicts") detected",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.callout)
                        .foregroundStyle(theme.statusForegroundColor(for: .orange))
                        Spacer(minLength: 8)
                        Button("Disable Conflicting Shortcuts") {
                            model.onDisableMacOSShortcuts?(Set(model.macOSConflicts.map(\.symbolicID)))
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    }
                } else {
                    Text("No conflicting macOS shortcuts are currently disabled.")
                        .font(.caption)
                        .foregroundStyle(theme.fgMutedColor)
                }
            }

            cardSection("Modules") {
                toggleRow(
                    "Hyperkey (Caps Lock → ⌃⌥⇧⌘)",
                    isOn: Binding(
                        get: { model.config.hyperkey.enabled },
                        set: { model.config.hyperkey.enabled = $0; model.commit() }
                    )
                )

                cardDivider

                toggleRow(
                    "Window Manager",
                    isOn: Binding(
                        get: { model.config.windows.enabled },
                        set: { model.config.windows.enabled = $0; model.commit() }
                    )
                )

                cardDivider

                toggleRow(
                    "App Launcher",
                    isOn: Binding(
                        get: { model.config.launcher.enabled },
                        set: { model.config.launcher.enabled = $0; model.commit() }
                    )
                )

                cardDivider

                toggleRow(
                    "Window Switcher (⌘Tab)",
                    isOn: Binding(
                        get: { model.config.switcher.enabled },
                        set: { model.config.switcher.enabled = $0; model.commit() }
                    )
                )

                if !model.permissions.canRunEventTap {
                    cardDivider

                    HStack(spacing: 10) {
                        Label(
                            "Grant Accessibility permission to activate modules.",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.callout)
                        .foregroundStyle(theme.statusForegroundColor(for: .orange))
                        Spacer()
                        Button("Permissions") {
                            model.selectedTab = .permissions
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    }
                }
            }

            cardSection("Configuration") {
                HStack(alignment: .center, spacing: 10) {
                    Text("Config File")
                        .font(.body)
                        .foregroundStyle(theme.fgOnBg1Color)
                    Spacer(minLength: 8)
                    Text(prettyPath(model.configPath))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(theme.fgMutedColor)
                        .textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                }

                cardDivider

                HStack(spacing: 8) {
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: model.configPath)])
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))

                    Button("Open Config") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: model.configPath))
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))

                    Button("Reload") {
                        model.onReloadConfig?()
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))

                    Spacer(minLength: 8)

                    Button("Reset to Defaults…", role: .destructive) {
                        model.showResetConfirmation = true
                    }
                    .buttonStyle(SuiteButtonStyle(.dangerSubtle, size: .compact, theme: theme))
                }
            }

            if let msg = model.lastStatusMessage {
                let tone = model.effectiveStatusTone
                DotfilesBannerCard(
                    message: msg,
                    systemImage: tone.systemImage,
                    semantic: tone.semantic,
                    theme: theme,
                    onDismiss: {
                        model.clearStatusMessage()
                    }
                )
            }
        }
    }
}
