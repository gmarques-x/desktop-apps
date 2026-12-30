import AppKit
import CoreConfig
import DotfilesUI
import SwiftUI

extension SettingsView {
    // MARK: - General

    var generalTab: some View {
        let theme = model.theme

        return VStack(alignment: .leading, spacing: DotfilesDesignTokens.detailSectionSpacing) {
            configErrorSection

            activeThemePreviewCard

            cardSection("Startup & sleep") {
                toggleRow(
                    "Launch at Login",
                    subtitle: "Start Core automatically when you sign in to macOS.",
                    systemImage: "power",
                    isOn: Binding(
                        get: { model.config.general.launchAtLogin },
                        set: { model.onToggleLaunchAtLogin?($0) }
                    )
                )

                toggleRow(
                    "Red Bull Mode",
                    subtitle: "Prevents idle and display sleep and ignores closing or opening the lid. Automatically turns off when Core quits.",
                    systemImage: "cup.and.saucer",
                    showsTopDivider: true,
                    isOn: Binding(
                        get: { model.redBullEnabled },
                        set: { model.onToggleRedBull?($0) }
                    )
                )
                .disabled(model.redBullTransitioning)

                DotfilesSettingRow(
                    model.redBullSeamlessHelperInstalled ? "Seamless helper installed" : "Instant zero-prompt toggles",
                    subtitle: model.redBullSeamlessHelperInstalled
                        ? "Toggles Red Bull mode and restores sleep on quit with zero admin prompts."
                        : "Optional locked-down root helper for pmset disablesleep (otherwise uses Touch ID / password).",
                    systemImage: "lock.shield",
                    showsTopDivider: true,
                    theme: theme
                ) {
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

            cardSection("Modules") {
                toggleRow(
                    "Hyperkey",
                    subtitle: "Hold Caps Lock to send ⌃ ⌥ ⇧ ⌘.",
                    systemImage: "command",
                    isOn: Binding(
                        get: { model.config.hyperkey.enabled },
                        set: { model.config.hyperkey.enabled = $0; model.commit() }
                    )
                ) {
                    DotfilesKeycap("⌃ ⌥ ⇧ ⌘", theme: theme)
                }

                toggleRow(
                    "Window Manager",
                    systemImage: "macwindow.on.rectangle",
                    showsTopDivider: true,
                    isOn: Binding(
                        get: { model.config.windows.enabled },
                        set: { model.config.windows.enabled = $0; model.commit() }
                    )
                )

                toggleRow(
                    "App Launcher",
                    systemImage: "bolt",
                    showsTopDivider: true,
                    isOn: Binding(
                        get: { model.config.launcher.enabled },
                        set: { model.config.launcher.enabled = $0; model.commit() }
                    )
                )

                toggleRow(
                    "Window Switcher",
                    systemImage: "rectangle.3.group",
                    showsTopDivider: true,
                    isOn: Binding(
                        get: { model.config.switcher.enabled },
                        set: { model.config.switcher.enabled = $0; model.commit() }
                    )
                ) {
                    DotfilesKeycap("⌘ Tab", theme: theme)
                }

                if !model.permissions.canRunEventTap {
                    cardDivider

                    HStack(spacing: 10) {
                        Label(
                            "Grant Accessibility permission to activate modules.",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(DotfilesTypography.control)
                        .foregroundStyle(theme.statusForegroundColor(for: .orange))
                        Spacer()
                        Button("Permissions") {
                            model.selectedTab = .permissions
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    }
                    .padding(.vertical, 8)
                }
            }

            cardSection("Shortcut conflicts") {
                toggleRow(
                    "Automatically disable conflicting macOS shortcuts",
                    subtitle: "Automatically disables macOS symbolic shortcuts that collide with Core and restores them cleanly on quit.",
                    systemImage: "keyboard",
                    isOn: Binding(
                        get: { model.config.general.autoDisableConflictingMacOSShortcuts },
                        set: {
                            model.config.general.autoDisableConflictingMacOSShortcuts = $0
                            model.commit()
                        }
                    )
                )

                if !model.disabledMacOSShortcuts.isEmpty {
                    let count = model.disabledMacOSShortcuts.count
                    let names = model.disabledMacOSShortcuts.map(\.systemName).joined(separator: ", ")

                    DotfilesSettingRow(
                        "\(count) conflicting macOS \(count == 1 ? "shortcut" : "shortcuts") disabled",
                        subtitle: names,
                        showsTopDivider: true,
                        theme: theme
                    ) {
                        Button("Restore Disabled Shortcuts") {
                            model.onReenableAllMacOSShortcuts?()
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    }
                } else if !model.macOSConflicts.isEmpty {
                    let count = model.macOSConflicts.count
                    cardDivider
                    HStack(alignment: .center, spacing: 10) {
                        Label(
                            "\(count) macOS shortcut \(count == 1 ? "conflict" : "conflicts") detected",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(DotfilesTypography.control)
                        .foregroundStyle(theme.statusForegroundColor(for: .orange))
                        Spacer(minLength: 8)
                        Button("Disable Conflicting Shortcuts") {
                            model.onDisableMacOSShortcuts?(Set(model.macOSConflicts.map(\.symbolicID)))
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    }
                    .padding(.vertical, 8)
                } else {
                    cardDivider
                    Text("No conflicting macOS shortcuts are currently disabled.")
                        .font(DotfilesTypography.secondary)
                        .foregroundStyle(theme.fgMutedColor)
                        .padding(.vertical, 8)
                }
            }

            cardSection("Configuration") {
                DotfilesSettingRow(
                    "Config File",
                    systemImage: "doc.badge.gearshape",
                    theme: theme
                ) {
                    Text(prettyPath(model.configPath))
                        .font(DotfilesTypography.mono)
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
                .padding(.vertical, 8)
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

    // MARK: - Active Theme Preview Hero

    private var activeThemePreviewCard: some View {
        let theme = model.theme
        let _ = WallpaperThumbnailCache.shared.revision
        let wallpaperURL = model.activeThemeWallpaperURL
        let cachedArtwork = wallpaperURL.flatMap {
            WallpaperThumbnailCache.shared.cachedImage(for: $0, maxPixelSize: 960)
        }
        let useOpaque = reduceTransparency || DotfilesMotion.systemReduceTransparency
        let scrimAnchor = theme.bgDimSRGB.blended(toward: .black, fraction: theme.isDark ? 0.45 : 0.78).swiftUIColor
        let swatches: [Color] = [
            theme.redColor,
            theme.orangeColor,
            theme.yellowColor,
            theme.greenColor,
            theme.aquaColor,
            theme.blueColor,
            theme.purpleColor
        ]

        return Button {
            model.onOpenThemes?()
        } label: {
            ZStack(alignment: .leading) {
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 128)
                    .overlay {
                        if let artwork = cachedArtwork {
                            Image(nsImage: artwork)
                                .resizable()
                                .scaledToFill()
                                .allowsHitTesting(false)
                        } else {
                            ThemeHeroFallbackArtwork(theme: theme)
                                .allowsHitTesting(false)
                        }
                    }
                    .clipped()

                LinearGradient(
                    stops: [
                        .init(color: scrimAnchor.opacity(useOpaque ? 0.96 : 0.88), location: 0.0),
                        .init(color: scrimAnchor.opacity(useOpaque ? 0.84 : 0.62), location: 0.42),
                        .init(color: scrimAnchor.opacity(useOpaque ? 0.35 : 0.14), location: 0.78),
                        .init(color: Color.clear, location: 1.0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .allowsHitTesting(false)

                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Desktop theme")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.84))

                        Text(theme.name)
                            .font(DotfilesTypography.heroTitle)
                            .tracking(-0.4)
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                            .padding(.top, 3)

                        HStack(spacing: 5) {
                            ForEach(Array(swatches.enumerated()), id: \.offset) { _, color in
                                Circle()
                                    .fill(color)
                                    .frame(width: 12, height: 12)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                                    )
                            }
                        }
                        .padding(.top, 11)
                        .accessibilityHidden(true)
                    }

                    Spacer(minLength: 12)

                    HStack(spacing: 5) {
                        Text("Change theme")
                            .font(DotfilesTypography.control)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                            .fill(scrimAnchor.opacity(useOpaque ? 0.94 : 0.78))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.26), lineWidth: 1)
                    )
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 128)
            .clipShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                    .allowsHitTesting(false)
            )
            .contentShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous))
        }
        .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: DotfilesDesignTokens.cardRadius))
        .task(id: wallpaperURL) {
            if let wallpaperURL {
                WallpaperThumbnailCache.shared.loadImage(for: wallpaperURL, maxPixelSize: 960)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Desktop theme: \(theme.name)")
        .accessibilityHint("Opens Themes manager")
        .accessibilityAddTraits(.isButton)
        .help("Open Themes manager")
    }
}

/// Palette-derived layered landscape fallback displayed when the active theme has no local wallpaper artwork.
private struct ThemeHeroFallbackArtwork: View {
    let theme: DotfilesThemePalette

    var body: some View {
        let skyTop = theme.semanticSRGB(for: .blue).blended(toward: theme.bgDimSRGB, fraction: theme.isDark ? 0.48 : 0.18).swiftUIColor
        let skyMid = theme.semanticSRGB(for: .yellow).blended(toward: theme.bgSRGB, fraction: theme.isDark ? 0.55 : 0.25).swiftUIColor
        let ridgeFar = theme.semanticSRGB(for: .aqua).blended(toward: theme.bgDimSRGB, fraction: theme.isDark ? 0.58 : 0.35).swiftUIColor
        let ridgeMid = theme.accentSRGB.blended(toward: theme.bgDimSRGB, fraction: theme.isDark ? 0.64 : 0.48).swiftUIColor
        let ridgeNear = theme.bgDimSRGB.blended(toward: .black, fraction: theme.isDark ? 0.35 : 0.55).swiftUIColor
        let glowColor = theme.semanticSRGB(for: .yellow).blended(toward: .white, fraction: 0.45).swiftUIColor

        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.fill(
                Path(rect),
                with: .linearGradient(
                    Gradient(colors: [skyTop, skyMid, ridgeFar]),
                    startPoint: CGPoint(x: size.width * 0.2, y: 0),
                    endPoint: CGPoint(x: size.width * 0.85, y: size.height)
                )
            )

            let sunCenter = CGPoint(x: size.width * 0.72, y: size.height * 0.32)
            let sunRadius = min(size.width, size.height) * 0.18
            let glowRect = CGRect(
                x: sunCenter.x - sunRadius * 2.8,
                y: sunCenter.y - sunRadius * 2.8,
                width: sunRadius * 5.6,
                height: sunRadius * 5.6
            )
            context.fill(
                Path(ellipseIn: glowRect),
                with: .radialGradient(
                    Gradient(colors: [glowColor.opacity(0.65), glowColor.opacity(0.0)]),
                    center: sunCenter,
                    startRadius: 0,
                    endRadius: sunRadius * 2.8
                )
            )
            let diskRect = CGRect(
                x: sunCenter.x - sunRadius * 0.55,
                y: sunCenter.y - sunRadius * 0.55,
                width: sunRadius * 1.1,
                height: sunRadius * 1.1
            )
            context.fill(Path(ellipseIn: diskRect), with: .color(glowColor.opacity(0.9)))

            func drawRidge(baseY: CGFloat, peaks: [(CGFloat, CGFloat)], color: Color) {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                path.addLine(to: CGPoint(x: 0, y: size.height * baseY))
                for (px, py) in peaks {
                    path.addLine(to: CGPoint(x: size.width * px, y: size.height * py))
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
                context.fill(path, with: .color(color))
            }

            drawRidge(
                baseY: 0.56,
                peaks: [(0.16, 0.44), (0.34, 0.54), (0.52, 0.38), (0.71, 0.49), (0.87, 0.34), (1.0, 0.48)],
                color: ridgeFar.opacity(0.88)
            )
            drawRidge(
                baseY: 0.68,
                peaks: [(0.12, 0.62), (0.28, 0.50), (0.47, 0.64), (0.64, 0.54), (0.82, 0.63), (1.0, 0.55)],
                color: ridgeMid.opacity(0.92)
            )
            drawRidge(
                baseY: 0.80,
                peaks: [(0.18, 0.72), (0.40, 0.82), (0.62, 0.74), (0.84, 0.84), (1.0, 0.76)],
                color: ridgeNear.opacity(0.94)
            )
        }
    }
}
