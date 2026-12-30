import AppKit
import Foundation
import SwiftUI
import Testing
@testable import DotfilesUI

@Suite("DotfilesUI — Theme, Contrast, Tokens, Primitives & Main Menu")
struct DotfilesUITests {
    private struct RawPalettesFile: Decodable {
        let themes: [RawPalette]
    }

    private struct RawPalette: Decodable {
        let id: String
        let name: String
        let mode: String
        let accent: String
        let bg_dim: String
        let bg: String
        let bg1: String
        let bg2: String
        let bg3: String
        let fg: String
        let grey: String
        let grey2: String
        let red: String
        let orange: String
        let yellow: String
        let green: String
        let aqua: String
        let blue: String
        let purple: String
        let selection_bg: String?

        func toPalette() -> DotfilesThemePalette {
            let accentHex: String
            switch accent {
            case "pink": accentHex = red
            case "graphite": accentHex = grey
            case "red": accentHex = red
            case "orange": accentHex = orange
            case "yellow": accentHex = yellow
            case "green": accentHex = green
            case "aqua": accentHex = aqua
            case "blue": accentHex = blue
            case "purple": accentHex = purple
            default: accentHex = blue
            }

            return DotfilesThemePalette(
                id: id,
                name: name,
                mode: mode,
                accent: accent,
                accentHex: accentHex,
                bgDim: bg_dim,
                bg: bg,
                bg1: bg1,
                bg2: bg2,
                bg3: bg3,
                fg: fg,
                grey: grey,
                grey2: grey2,
                red: red,
                orange: orange,
                yellow: yellow,
                green: green,
                aqua: aqua,
                blue: blue,
                purple: purple,
                selectionBg: selection_bg ?? bg2
            )
        }
    }

    private static func locatePalettesJSON() throws -> URL {
        var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<10 {
            for rel in ["fixtures/palettes.json", "themes/palettes.json"] {
                let candidate = dir.appendingPathComponent(rel)
                if FileManager.default.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path { break }
            dir = parent
        }
        throw NSError(
            domain: "DotfilesUITests",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Could not locate fixtures/palettes.json or themes/palettes.json upward from \(#filePath)"]
        )
    }

    @Test("All 14 palettes in themes/palettes.json satisfy >= 4.5:1 WCAG 2.1 contrast across all computed tokens")
    func allPalettesMeetWCAGContrast() throws {
        let palettesURL = try Self.locatePalettesJSON()
        let data = try Data(contentsOf: palettesURL)
        let decoded = try JSONDecoder().decode(RawPalettesFile.self, from: data)
        #expect(decoded.themes.count == 14)

        let palettes = decoded.themes.map { $0.toPalette() }
        for palette in palettes {
            let bg = palette.bgSRGB
            let bg1 = palette.bg1SRGB
            let bgDim = palette.bgDimSRGB
            let sel = palette.selectionBgSRGB
            let accent = palette.accentSRGB
            let red = palette.redSRGB

            #expect(
                palette.fgOnBgSRGB.contrastRatio(against: bg) >= 4.5,
                "\(palette.id) fgOnBg failed contrast"
            )
            #expect(
                palette.fgOnBg1SRGB.contrastRatio(against: bg1) >= 4.5,
                "\(palette.id) fgOnBg1 failed contrast"
            )
            #expect(
                palette.fgOnBgDimSRGB.contrastRatio(against: bgDim) >= 4.5,
                "\(palette.id) fgOnBgDim failed contrast"
            )
            #expect(
                palette.fgOnBg2SRGB.contrastRatio(against: palette.bg2SRGB) >= 4.5,
                "\(palette.id) fgOnBg2 failed contrast"
            )
            #expect(
                palette.sidebarSelectionFgSRGB.contrastRatio(against: bgDim) >= 4.5,
                "\(palette.id) sidebarSelectionFg on bgDim failed contrast"
            )
            #expect(
                palette.sidebarSelectionFgSRGB.contrastRatio(
                    against: accent.composited(over: bgDim, alpha: 0.16)
                ) >= 4.5,
                "\(palette.id) sidebarSelectionFg on active bgDim failed contrast"
            )
            #expect(
                palette.fgOnSelectionSRGB.contrastRatio(against: sel) >= 4.5,
                "\(palette.id) fgOnSelection failed contrast"
            )
            #expect(
                palette.onAccentSRGB.contrastRatio(against: accent) >= 4.5,
                "\(palette.id) onAccent failed contrast"
            )
            #expect(
                palette.onDangerSRGB.contrastRatio(against: red) >= 4.5,
                "\(palette.id) onDanger failed contrast"
            )

            for (surfaceName, surface) in [("bg", bg), ("bg1", bg1), ("bgDim", bgDim)] {
                #expect(
                    palette.fgMutedSRGB.contrastRatio(against: surface) >= 4.5,
                    "\(palette.id) fgMuted on \(surfaceName) failed contrast"
                )
                #expect(
                    palette.fgSubtleSRGB.contrastRatio(against: surface) >= 4.5,
                    "\(palette.id) fgSubtle on \(surfaceName) failed contrast"
                )
                #expect(
                    palette.accentForegroundSRGB.contrastRatio(against: surface) >= 4.5,
                    "\(palette.id) accentForeground on \(surfaceName) failed contrast"
                )
            }

            #expect(
                palette.gutterSRGB.contrastRatio(against: bgDim) >= 4.5,
                "\(palette.id) gutter on bgDim failed contrast"
            )

            for semantic in DotfilesSemanticColor.allCases {
                let base = palette.semanticSRGB(for: semantic)
                let pillOnBg1 = base.composited(over: bg1, alpha: 0.15)
                let pillOnBg = base.composited(over: bg, alpha: 0.15)
                let pillOnBgDim = base.composited(over: bgDim, alpha: 0.15)

                let statusFG = palette.statusForegroundSRGB(for: semantic)
                let pillFG = palette.pillForegroundSRGB(for: semantic)
                #expect(statusFG == pillFG)

                for (surfaceName, surface) in [
                    ("bg", bg),
                    ("bg1", bg1),
                    ("bgDim", bgDim),
                    ("pillOnBg1", pillOnBg1),
                    ("pillOnBg", pillOnBg),
                    ("pillOnBgDim", pillOnBgDim),
                ] {
                    #expect(
                        statusFG.contrastRatio(against: surface) >= 4.5,
                        "\(palette.id) statusForeground(.\(semantic.rawValue)) on \(surfaceName) failed contrast"
                    )
                }

                let chartStroke = palette.chartStrokeSRGB(for: semantic)
                for (surfaceName, surface) in [("bg", bg), ("bg1", bg1), ("bgDim", bgDim)] {
                    #expect(
                        chartStroke.contrastRatio(against: surface) >= 3.0,
                        "\(palette.id) chartStroke(.\(semantic.rawValue)) on \(surfaceName) failed 3.0:1 non-text contrast"
                    )
                }
            }

            // Interactive button states (idle, hovered, pressed, active)
            for state in [DotfilesButtonState.idle, .hovered, .pressed] {
                #expect(
                    palette.primaryButtonForegroundSRGB(state: state)
                        .contrastRatio(against: palette.primaryButtonFillSRGB(state: state)) >= 4.5,
                    "\(palette.id) primary button (\(state)) failed contrast"
                )
                #expect(
                    palette.dangerButtonForegroundSRGB(state: state)
                        .contrastRatio(against: palette.dangerButtonFillSRGB(state: state)) >= 4.5,
                    "\(palette.id) danger button (\(state)) failed contrast"
                )

                for active in [false, true] {
                    #expect(
                        palette.secondaryButtonForegroundSRGB(isActive: active)
                            .contrastRatio(against: palette.secondaryButtonFillSRGB(state: state, isActive: active)) >= 4.5,
                        "\(palette.id) secondary button (active=\(active), \(state)) failed contrast"
                    )

                    let ghostFG = palette.ghostButtonForegroundSRGB(isActive: active)
                    for (baseName, base) in [("bg", bg), ("bg1", bg1), ("bgDim", bgDim)] {
                        let ghostSurface: SRGBColor
                        switch (active, state) {
                        case (true, .idle):
                            ghostSurface = accent.composited(over: base, alpha: 0.16)
                        case (true, .hovered):
                            ghostSurface = accent.composited(over: base, alpha: 0.22)
                        case (true, .pressed):
                            ghostSurface = accent.composited(over: base, alpha: 0.28)
                        case (false, .idle):
                            ghostSurface = base
                        case (false, .hovered):
                            ghostSurface = palette.bg2SRGB.composited(over: base, alpha: 0.75)
                        case (false, .pressed):
                            ghostSurface = palette.bg2SRGB.composited(over: base, alpha: 0.90)
                        }
                        #expect(
                            ghostFG.contrastRatio(against: ghostSurface) >= 4.5,
                            "\(palette.id) ghost button (active=\(active), \(state)) over \(baseName) failed contrast"
                        )
                    }
                }

                for (baseName, base) in [("bg", bg), ("bg1", bg1), ("bgDim", bgDim)] {
                    #expect(
                        palette.dangerSubtleForegroundSRGB.contrastRatio(against: base) >= 4.5,
                        "\(palette.id) dangerSubtle fg on \(baseName) failed contrast"
                    )
                    #expect(
                        palette.dangerSubtleForegroundSRGB
                            .contrastRatio(against: palette.dangerSubtleFillSRGB(state: state, over: base)) >= 4.5,
                        "\(palette.id) dangerSubtle fg on \(baseName) (\(state)) failed contrast"
                    )
                }
            }

            // Verify NSColor accessors remain consistent with sRGB palette tokens
            #expect(palette.nsOnAccentColor.usingColorSpace(.sRGB) != nil)
            #expect(palette.nsOnDangerColor.usingColorSpace(.sRGB) != nil)
            #expect(palette.nsGutterColor.usingColorSpace(.sRGB) != nil)
            #expect(palette.nsSelectionBgColor.usingColorSpace(.sRGB) != nil)
            #expect(palette.nsSurfaceRaisedColor.usingColorSpace(.sRGB) != nil)
            #expect(palette.nsFgOnSurfaceRaisedColor.usingColorSpace(.sRGB) != nil)
            #expect(palette.nsFocusRingColor.usingColorSpace(.sRGB) != nil)
            #expect(palette.nsDividerColor.usingColorSpace(.sRGB) != nil)
            #expect(palette.nsCardBorderColor.usingColorSpace(.sRGB) != nil)
            #expect(palette.nsStrongBorderColor.usingColorSpace(.sRGB) != nil)
        }
    }

    @Test("All 14 palettes provide restrained raised surfaces, WCAG 1.4.11 focus rings, and quiet structural contrast")
    func allPalettesMeetRaisedSurfaceAndFocusRingContrast() throws {
        let palettesURL = try Self.locatePalettesJSON()
        let data = try Data(contentsOf: palettesURL)
        let decoded = try JSONDecoder().decode(RawPalettesFile.self, from: data)
        #expect(decoded.themes.count == 14)

        for palette in decoded.themes.map({ $0.toPalette() }) {
            let raised = palette.surfaceRaisedSRGB
            let surfaces: [(String, SRGBColor)] = [
                ("bg", palette.bgSRGB),
                ("bg1", palette.bg1SRGB),
                ("bgDim", palette.bgDimSRGB),
                ("surfaceRaised", raised),
            ]

            // Raised card surface lifts above canvas in both light and dark modes
            #expect(
                raised.relativeLuminance > palette.bgSRGB.relativeLuminance,
                "\(palette.id) surfaceRaised should lift cleanly above bg"
            )

            // Primary, muted, subtle, and accent text all meet >= 4.5:1 on surfaceRaised
            #expect(
                palette.fgOnSurfaceRaisedSRGB.contrastRatio(against: raised) >= 4.5,
                "\(palette.id) fgOnSurfaceRaised failed contrast on surfaceRaised"
            )
            #expect(
                palette.fgOnBg1SRGB.contrastRatio(against: raised) >= 4.5,
                "\(palette.id) fgOnBg1 failed contrast on surfaceRaised"
            )
            #expect(
                palette.fgMutedSRGB.contrastRatio(against: raised) >= 4.5,
                "\(palette.id) fgMuted failed contrast on surfaceRaised"
            )
            #expect(
                palette.fgSubtleSRGB.contrastRatio(against: raised) >= 4.5,
                "\(palette.id) fgSubtle failed contrast on surfaceRaised"
            )
            #expect(
                palette.accentForegroundSRGB.contrastRatio(against: raised) >= 4.5,
                "\(palette.id) accentForeground failed contrast on surfaceRaised"
            )

            // WCAG 2.1 SC 1.4.11 non-text focus ring contrast (>= 3.0:1) across all surfaces
            for (name, surface) in surfaces {
                #expect(
                    palette.focusRingSRGB.contrastRatio(against: surface) >= 3.0,
                    "\(palette.id) focusRing failed 3.0:1 non-text contrast on \(name)"
                )
            }

            // Quiet status pills (0.12 wash and neutral 0.07 wash) meet >= 4.5:1 on surfaceRaised and other bases
            for semantic in DotfilesSemanticColor.allCases {
                let stFG = palette.statusForegroundSRGB(for: semantic)
                let base = palette.semanticSRGB(for: semantic)
                for (name, surface) in surfaces {
                    let wash12 = base.composited(over: surface, alpha: 0.12)
                    #expect(
                        stFG.contrastRatio(against: wash12) >= 4.5,
                        "\(palette.id) statusForeground(.\(semantic.rawValue)) failed on 0.12 wash over \(name)"
                    )
                    if semantic == .neutral {
                        let neutralWash = palette.fgSRGB.composited(over: surface, alpha: 0.07)
                        #expect(
                            stFG.contrastRatio(against: neutralWash) >= 4.5,
                            "\(palette.id) neutral statusForeground failed on quiet neutral pill over \(name)"
                        )
                    }
                }
                #expect(
                    palette.chartStrokeSRGB(for: semantic).contrastRatio(against: raised) >= 3.0,
                    "\(palette.id) chartStroke(.\(semantic.rawValue)) failed on surfaceRaised"
                )
            }

            // Quiet borders stay restrained relative to primary foreground
            let dividerRatio = palette.dividerSRGB.contrastRatio(against: palette.bgSRGB)
            let strongRatio = palette.strongBorderSRGB.contrastRatio(against: palette.bgSRGB)
            #expect(dividerRatio > 1.0 && strongRatio >= dividerRatio)
        }
    }

    @Test("DotfilesContrast preserves already-compliant colors and solves low-contrast inks")
    func contrastMathHelpers() {
        let white = SRGBColor.white
        let black = SRGBColor.black
        #expect(abs(white.contrastRatio(against: black) - 21.0) < 0.01)

        // Already >= 4.5 returns unchanged
        let highContrast = SRGBColor(hex: "#d3c6aa")!
        let darkBg = SRGBColor(hex: "#2d353b")!
        #expect(
            DotfilesContrast.ensureMinContrast(
                highContrast,
                against: [darkBg],
                blendingToward: .white
            ) == highContrast
        )

        // Low-contrast pastel accent prefers dark ink on dark palettes when >= 4.5, else white/black
        let pastelGreen = SRGBColor(hex: "#a7c080")!
        let everforestDim = SRGBColor(hex: "#232a2e")!
        let ink = DotfilesContrast.bestInk(on: pastelGreen, preferredDarkInk: everforestDim)
        #expect(ink == everforestDim)
        #expect(ink.contrastRatio(against: pastelGreen) >= 4.5)

        // Light accent where preferredDarkInk is nil chooses high-contrast white/black
        let brightYellow = SRGBColor(hex: "#ffd60a")!
        let yellowInk = DotfilesContrast.bestInk(on: brightYellow, preferredDarkInk: nil)
        #expect(yellowInk == .black)
        #expect(yellowInk.contrastRatio(against: brightYellow) >= 4.5)
    }

    @Test("DotfilesThemeMonitor resolves XDG_STATE_HOME and reloads theme JSON changes")
    @MainActor
    func themeMonitorReloadAndXDGResolution() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("dotfiles-ui-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let resolvedCustom = DotfilesThemeMonitor.defaultThemeFileURL(
            environment: ["XDG_STATE_HOME": tempRoot.path],
            homeDirectory: tempRoot
        )
        #expect(resolvedCustom == tempRoot.appendingPathComponent("dotfiles/theme.json"))

        let resolvedDefault = DotfilesThemeMonitor.defaultThemeFileURL(
            environment: [:],
            homeDirectory: tempRoot
        )
        #expect(resolvedDefault == tempRoot.appendingPathComponent(".local/state/dotfiles/theme.json"))

        let themeFile = tempRoot.appendingPathComponent("dotfiles/theme.json")
        try FileManager.default.createDirectory(at: themeFile.deletingLastPathComponent(), withIntermediateDirectories: true)

        let monitor = DotfilesThemeMonitor(themeFileURL: themeFile)
        #expect(monitor.palette == .everforestDark)
        #expect(monitor.reloadNow() == false)

        let customPalette = DotfilesThemePalette(
            id: "nord-light",
            name: "Nord Light",
            mode: "light",
            accent: "blue",
            accentHex: "#5e81ac",
            bgDim: "#e5e9f0",
            bg: "#eceff4",
            bg1: "#f5f7fa",
            bg2: "#d8dee9",
            bg3: "#b8c2d1",
            fg: "#2e3440",
            grey: "#57647d",
            grey2: "#4c566a",
            red: "#bf616a",
            orange: "#c06b4e",
            yellow: "#a67c2e",
            green: "#5b8045",
            aqua: "#3b7a85",
            blue: "#5e81ac",
            purple: "#8b5e83",
            selectionBg: "#cbd5e3"
        )
        let data = try JSONEncoder().encode(customPalette)
        try data.write(to: themeFile)

        var callbackPalette: DotfilesThemePalette?
        monitor.onPaletteChanged = { callbackPalette = $0 }
        #expect(monitor.reloadNow() == true)
        #expect(monitor.palette == customPalette)
        #expect(callbackPalette == customPalette)
        #expect(monitor.palette.isDark == false)
        #expect(monitor.palette.colorScheme == .light)
        #expect(monitor.reloadNow() == false)

        // Verify startWatching and deinit cleanup without stopWatching()
        do {
            let scopedMonitor = DotfilesThemeMonitor(themeFileURL: themeFile)
            scopedMonitor.startWatching()
            #expect(scopedMonitor.palette == customPalette)
        }
    }

    @Test("DotfilesDesignTokens and DotfilesMotion helpers behave deterministically")
    func tokensAndMotion() {
        #expect(DotfilesDesignTokens.toolbarHeight == 40)
        #expect(DotfilesDesignTokens.subBarHeight == 32)
        #expect(DotfilesDesignTokens.paneTabBarHeight == 30)
        #expect(DotfilesDesignTokens.tableHeaderHeight == 28)
        #expect(DotfilesDesignTokens.paneStatusBarHeight == 24)
        #expect(DotfilesDesignTokens.cardRadius == 11)
        #expect(DotfilesDesignTokens.paneRadius == 8)
        #expect(DotfilesDesignTokens.tileRadius == 7)
        #expect(DotfilesDesignTokens.controlRadius == 7)
        #expect(DotfilesDesignTokens.sheetRadius == 13)
        #expect(DotfilesDesignTokens.segmentedRadius == 8)
        #expect(DotfilesDesignTokens.segmentedItemRadius == 5)
        #expect(DotfilesDesignTokens.keycapRadius == 5)
        #expect(DotfilesDesignTokens.sidebarCompactWidth == 204)
        #expect(DotfilesDesignTokens.sidebarRowMinHeight == 30)
        #expect(DotfilesDesignTokens.settingsRowMinHeight == 40)
        #expect(DotfilesDesignTokens.statusDotSize == 7)
        #expect(DotfilesDesignTokens.toolbarIconHitSize == CGSize(width: 28, height: 28))
        #expect(DotfilesDesignTokens.inlineIconHitSize == CGSize(width: 24, height: 24))
        #expect(DotfilesDesignTokens.focusRingWidth == 2)

        #expect(DotfilesMotion.animation(.easeOut, reduceMotion: true) == nil)
        #expect(DotfilesMotion.animation(.easeOut, reduceMotion: false) != nil)
        #expect(DotfilesMotion.surfaceOpacity(0.85, reduceTransparency: true) == 1.0)
        #expect(DotfilesMotion.surfaceOpacity(0.85, reduceTransparency: false) == 0.85)

        var executed = false
        DotfilesMotion.withReducedMotion(true) {
            executed = true
        }
        #expect(executed)
    }

    @Test("DotfilesSectionHeader preserves sentence-case titles across sidebar and group styles")
    @MainActor
    func sectionHeaderPreservesSentenceCase() {
        let palette = DotfilesThemePalette.everforestDark
        let sidebarHeader = DotfilesSectionHeader("Startup & sleep", theme: palette)
        #expect(sidebarHeader.style == .sidebar)
        #expect(sidebarHeader.displayTitle == "Startup & sleep")
        #expect(sidebarHeader.displayTitle != sidebarHeader.displayTitle.uppercased())

        let groupHeader = DotfilesSectionHeader("Top processes", style: .group, theme: palette)
        #expect(groupHeader.style == .group)
        #expect(groupHeader.displayTitle == "Top processes")
    }

    @Test("Shared UI primitives instantiate cleanly")
    @MainActor
    func sharedPrimitivesInstantiate() {
        let palette = DotfilesThemePalette.everforestDark
        let hoverModel = DotfilesHoverModel()
        #expect(hoverModel.isHovered == false)
        #expect(hoverModel.isFocused == false)

        let topBar = DotfilesTopBar(theme: palette) {
            Text("Title")
        } center: {
            DotfilesSearchContainer(
                text: .constant("query"),
                placeholder: "Search",
                theme: palette,
                focusTrigger: 0
            )
        } trailing: {
            Button("Action") {}
                .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: palette))
        }

        let card = DotfilesCardSurface(theme: palette) {
            VStack(alignment: .leading) {
                DotfilesSectionHeader("Section", theme: palette)
                DotfilesFlowLayout {
                    DotfilesStatusPill("Active", semantic: .green, systemImage: "checkmark.circle", monospaced: true, theme: palette)
                    DotfilesStatusPill("Disconnected", semantic: .neutral, theme: palette)
                    DotfilesIconButton(systemName: "gearshape", tooltip: "Settings", theme: palette) {}
                    DotfilesBannerCard(title: "Notice", message: "Banner test", systemImage: "info.circle", semantic: .blue, theme: palette) {}
                    DotfilesTextField(text: .constant("hello"), placeholder: "Name", theme: palette)
                    DotfilesSidebarRow(title: "Overview", systemImage: "gauge.with.dots.needle.50percent", isSelected: true, theme: palette) {}
                    DotfilesDivider(theme: palette)
                    Button("Secondary") {}
                        .buttonStyle(SuiteButtonStyle(.secondary, theme: palette, isActive: true))
                    Button("Danger") {}
                        .buttonStyle(SuiteButtonStyle(.danger, theme: palette))
                    Button("Danger Subtle") {}
                        .buttonStyle(SuiteButtonStyle(.dangerSubtle, theme: palette))
                    Button("Ghost") {}
                        .buttonStyle(SuiteButtonStyle(.ghost, theme: palette))
                    Button("Plain Focus") {}
                        .buttonStyle(DotfilesPlainFocusButtonStyle(theme: palette, hoverTint: palette.rowHoverColor))
                    Text("Focusable Box")
                        .padding(4)
                        .focusable()
                        .dotfilesFocusRing(theme: palette)
                }
            }
        }

        let root = VStack(spacing: 0) {
            topBar
            card
        }
        .environment(\.dotfilesTheme, palette)

        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(x: 0, y: 0, width: 720, height: 300)
        hosting.layoutSubtreeIfNeeded()
        #expect(hosting.fittingSize.height > 0)
    }

    @Test("Stage 1 reusable primitives instantiate and lay out cleanly in dark and light palettes")
    @MainActor
    func stageOneReusablePrimitivesInstantiate() {
        let lightPalette = DotfilesThemePalette(
            id: "everforest-light",
            name: "Everforest Light",
            mode: "light",
            accent: "green",
            accentHex: "#8da101",
            bgDim: "#efebd4",
            bg: "#fdf6e3",
            bg1: "#f4f0d9",
            bg2: "#e6e2cc",
            bg3: "#bdc3af",
            fg: "#5c6a72",
            grey: "#a6b0a0",
            grey2: "#939f91",
            red: "#f85552",
            orange: "#f57d26",
            yellow: "#dfa000",
            green: "#8da101",
            aqua: "#35a77c",
            blue: "#3a94c5",
            purple: "#df69ba",
            selectionBg: "#eaedc8"
        )

        let segOptions: [DotfilesSegmentedOption<String>] = [
            DotfilesSegmentedOption(value: "1m", title: "1 min"),
            DotfilesSegmentedOption(value: "5m", title: "5 min"),
            DotfilesSegmentedOption(value: "15m", title: "15 min"),
        ]

        for palette in [DotfilesThemePalette.everforestDark, lightPalette] {
            let composed = VStack(spacing: 0) {
                DotfilesTopBar(theme: palette, surface: .canvas) {
                    Text("General")
                        .font(DotfilesTypography.pageTitle)
                } trailing: {
                    DotfilesSegmentedControl(
                        options: segOptions,
                        selection: .constant("1m"),
                        theme: palette
                    )
                    .frame(width: 190)
                }

                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        DotfilesSidebarBrandHeader(title: "Core Settings", systemImage: "square.stack.3d.up", theme: palette)
                        DotfilesSectionHeader("Modules", style: .sidebar, theme: palette)
                        DotfilesSidebarRow(title: "General", systemImage: "gearshape", isSelected: true, theme: palette) {}
                        Spacer()
                        DotfilesStatusIndicator("Engine active", semantic: .green, theme: palette)
                    }
                    .padding(10)
                    .frame(width: DotfilesDesignTokens.sidebarCompactWidth)
                    .background(palette.bgDimColor)

                    DotfilesDivider(theme: palette, axis: .vertical)

                    VStack(alignment: .leading, spacing: 14) {
                        DotfilesGroupedSection("Startup & sleep", theme: palette) {
                            DotfilesSettingRow(
                                "Launch at login",
                                subtitle: "Start Core automatically when signing in.",
                                systemImage: "power",
                                theme: palette
                            ) {
                                DotfilesKeycap("⌃ ⌥ ⇧ ⌘", theme: palette)
                            }
                            DotfilesSettingRow(
                                "Red Bull mode",
                                systemImage: "cup.and.saucer",
                                showsTopDivider: true,
                                theme: palette
                            ) {
                                DotfilesStatusIndicator("Idle", semantic: .neutral, isMuted: true, theme: palette)
                            }
                        }

                        DotfilesCardSurface(theme: palette) {
                            HStack(spacing: 12) {
                                DotfilesMetricColumn(label: "Received", value: "1.28 GB", theme: palette)
                                DotfilesDivider(theme: palette, axis: .vertical)
                                    .frame(height: 36)
                                DotfilesMetricColumn(label: "Sent", value: "84 MB", subtitle: "WireGuard", theme: palette)
                            }
                        }
                    }
                    .padding(DotfilesDesignTokens.detailPagePadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.bgColor)
                }

                DotfilesBottomStatusBar(theme: palette) {
                    Text("Developer › desktop-apps")
                } trailing: {
                    Text("10 items")
                }
            }
            .environment(\.dotfilesTheme, palette)

            let hosting = NSHostingView(rootView: composed)
            hosting.frame = NSRect(x: 0, y: 0, width: 760, height: 420)
            hosting.layoutSubtreeIfNeeded()
            #expect(hosting.fittingSize.height > 0)
        }
    }

    @Test("DotfilesMainMenu builds complete App, Edit, and Window menus with expected shortcuts")
    @MainActor
    func mainMenuBuildsStandardItems() {
        let customFileItem = NSMenuItem()
        let customFileMenu = NSMenu(title: "File")
        customFileMenu.addItem(withTitle: "Open", action: nil, keyEquivalent: "o")
        customFileItem.submenu = customFileMenu

        let searchItem = NSMenuItem(title: "Search…", action: nil, keyEquivalent: "f")
        let menu = DotfilesMainMenu.build(
            appName: "TestApp",
            leadingMenus: [customFileItem],
            editTrailingItems: [searchItem]
        )

        #expect(menu.items.count == 4)
        #expect(menu.items[0].submenu?.title == "TestApp")
        #expect(menu.items[1].submenu?.title == "File")

        let editMenu = menu.items[2].submenu
        #expect(editMenu?.title == "Edit")
        let editTitles = editMenu?.items.map(\.title) ?? []
        #expect(editTitles.contains("Undo"))
        #expect(editTitles.contains("Redo"))
        #expect(editTitles.contains("Cut"))
        #expect(editTitles.contains("Copy"))
        #expect(editTitles.contains("Paste"))
        #expect(editTitles.contains("Select All"))
        #expect(editTitles.contains("Search…"))

        let redoItem = editMenu?.items.first { $0.title == "Redo" }
        #expect(redoItem?.keyEquivalent == "z")
        #expect(redoItem?.keyEquivalentModifierMask == [.command, .shift])

        let windowMenu = menu.items[3].submenu
        #expect(windowMenu?.title == "Window")
        let closeItem = windowMenu?.items.first { $0.title == "Close Window" }
        #expect(closeItem?.keyEquivalent == "w")
        #expect(closeItem?.keyEquivalentModifierMask == [.command])
        #expect(windowMenu?.items.contains(where: { $0.title == "Minimize" && $0.keyEquivalent == "m" }) == true)
        #expect(windowMenu?.items.contains(where: { $0.title == "Zoom" }) == true)
    }
}
