import AppKit
import CommandCenterCore
import CommandCenterUI
import Darwin
import Foundation
import Testing

@MainActor
@Suite("CommandCenterUI Store & Telemetry Tests")
struct CommandCenterUITests {
    private func makeEphemeralDefaults() -> (defaults: UserDefaults, suiteName: String) {
        let suite = "com.dotfiles.commandcenter.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (defaults, suite)
    }

    @Test func unprimedTelemetryRingBufferTracksRealTimestampsAndBaseline() {
        var ring = TelemetryRingBuffer(unprimedCapacity: 4)
        #expect(ring.values.isEmpty)
        #expect(ring.timestamps.isEmpty)
        #expect(ring.sampleCount == 0)
        #expect(ring.hasPrimedHistory == false)

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let t1 = t0.addingTimeInterval(2)
        let t2 = t0.addingTimeInterval(5)
        let t3 = t0.addingTimeInterval(7)
        let t4 = t0.addingTimeInterval(10)

        ring.push(12.5, at: t0)
        #expect(ring.sampleCount == 1)
        #expect(ring.hasPrimedHistory == false)

        ring.push(24.0, at: t1)
        #expect(ring.sampleCount == 2)
        #expect(ring.hasPrimedHistory == true)
        #expect(ring.timeSpanSeconds == 2.0)

        ring.push(35.0, at: t2)
        ring.push(40.0, at: t3)
        ring.push(55.0, at: t4)

        #expect(ring.values == [24.0, 35.0, 40.0, 55.0])
        #expect(ring.timestamps == [t1, t2, t3, t4])
        #expect(ring.timeSpanSeconds == 8.0)
        #expect(ring.latest == 55.0)
        #expect(ring.peak == 55.0)
    }

    @Test func unifiedProcessProtectionGuardsCriticalProcessesAndOwners() {
        #expect(ProcessEntry.isProtected(pid: 0, name: "kernel_task", user: "root") == true)
        #expect(ProcessEntry.isProtected(pid: 1, name: "launchd", user: "root") == true)
        #expect(ProcessEntry.isProtected(pid: getpid(), name: "xctest", user: "me") == true)
        #expect(ProcessEntry.isProtected(pid: 312, name: "WindowServer", user: "_windowserver") == true)
        #expect(ProcessEntry.isProtected(pid: 410, name: "loginwindow", user: "gmarques") == true)
        #expect(ProcessEntry.isProtected(pid: 9200, name: "node", user: "gmarques") == false)
    }

    @Test func storePendingKillConfirmationUsesAccurateTitles() {
        let (defaults, suite) = makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CommandCenterStore(userDefaults: defaults)
        #expect(store.pendingKillPID == nil)

        store.requestSignal(pid: 4242, signal: SIGTERM, label: "SIGTERM", name: "node")
        #expect(store.pendingKillPID == 4242)
        #expect(store.pendingKillSignal == SIGTERM)
        #expect(store.pendingKillTargetName == "node")
        #expect(store.pendingKillConfirmTitle == "Confirm Quit")

        store.cancelPendingKill()
        #expect(store.pendingKillPID == nil)
        #expect(store.pendingKillTargetName == nil)

        store.requestSignal(pid: 4242, signal: SIGKILL, label: "SIGKILL", name: "node")
        #expect(store.pendingKillPID == 4242)
        #expect(store.pendingKillSignal == SIGKILL)
        #expect(store.pendingKillConfirmTitle == "Confirm Kill")
    }

    @Test func storePendingAgentConfirmationGatesStopAndRestart() {
        let (defaults, suite) = makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CommandCenterStore(userDefaults: defaults)
        let runningAgent = LaunchAgentEntry(
            label: "com.dotfiles.core",
            domain: "gui/501",
            status: "Running",
            pid: 901,
            lastExitCode: 0,
            isCrashLoop: false
        )

        store.toggleAgent(runningAgent)
        #expect(store.pendingAgentAction == PendingAgentAction(agent: runningAgent, kind: .stop))

        store.cancelPendingAgentAction()
        #expect(store.pendingAgentAction == nil)

        store.requestAgentAction(runningAgent, kind: .restart)
        #expect(store.pendingAgentAction == PendingAgentAction(agent: runningAgent, kind: .restart))
    }

    @Test func storePauseStateAndTelemetryTimestampsUpdateCleanly() {
        let (defaults, suite) = makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CommandCenterStore(userDefaults: defaults)
        #expect(store.isLiveSampling == true)
        #expect(store.hasPrimedHistory == false)

        let t0 = Date(timeIntervalSince1970: 1_700_000_100)
        let t1 = t0.addingTimeInterval(1.5)
        store.recordTelemetrySampleForTesting(
            SystemTelemetrySnapshot(
                timestamp: t0,
                cpu: CPUSample(totalPercent: 18),
                memory: MemorySample(usedBytes: 4_000_000_000, totalBytes: 16_000_000_000),
                network: NetworkSample(downMbps: 12, upMbps: 3)
            )
        )
        #expect(store.hasPrimedHistory == false)
        #expect(store.sampleCount == 1)

        store.recordTelemetrySampleForTesting(
            SystemTelemetrySnapshot(
                timestamp: t1,
                cpu: CPUSample(totalPercent: 25),
                memory: MemorySample(usedBytes: 5_000_000_000, totalBytes: 16_000_000_000),
                network: NetworkSample(downMbps: 44, upMbps: 9)
            )
        )
        #expect(store.hasPrimedHistory == true)
        #expect(store.cpuHistory.timestamps == [t0, t1])
        #expect(store.netDownMbpsHistory.values == [12, 44])

        store.toggleLiveSampling()
        #expect(store.isLiveSampling == false)
        #expect(store.toastMessage == "Live sampling paused")

        store.toggleLiveSampling()
        #expect(store.isLiveSampling == true)
        #expect(store.toastMessage == "Live sampling resumed")
    }

    @Test func storeSinglePassLogCountsAndSidebarWidthPersistence() {
        let (defaults, suite) = makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CommandCenterStore(userDefaults: defaults)
        store.sidebarWidth = 264
        store.persistSidebarWidth()

        let reloaded = CommandCenterStore(userDefaults: defaults)
        #expect(reloaded.sidebarWidth == 264)

        reloaded.sidebarWidth = 999
        reloaded.persistSidebarWidth()
        #expect(reloaded.sidebarWidth == CommandCenterStore.maxSidebarWidth)

        let entries = [
            LogEntry(id: 1, timestamp: "12:00:00.000", level: .fault, processName: "Core", pid: 10, subsystem: "sub", category: "cat", threadID: "0x1", activityID: "0x1", message: "f1", rawJSON: "{}"),
            LogEntry(id: 2, timestamp: "12:00:01.000", level: .error, processName: "Core", pid: 10, subsystem: "sub", category: "cat", threadID: "0x1", activityID: "0x1", message: "e1", rawJSON: "{}"),
            LogEntry(id: 3, timestamp: "12:00:02.000", level: .error, processName: "VPN", pid: 11, subsystem: "sub", category: "cat", threadID: "0x1", activityID: "0x1", message: "e2", rawJSON: "{}"),
            LogEntry(id: 4, timestamp: "12:00:03.000", level: .debug, processName: "Files", pid: 12, subsystem: "sub", category: "cat", threadID: "0x1", activityID: "0x1", message: "d1", rawJSON: "{}")
        ]
        reloaded.ingestLogsForTesting(entries)

        #expect(reloaded.logCount(for: nil) == 4)
        #expect(reloaded.logCount(for: .fault) == 1)
        #expect(reloaded.logCount(for: .error) == 2)
        #expect(reloaded.logCount(for: .debug) == 1)
        #expect(reloaded.logCount(for: .warn) == 0)
        #expect(reloaded.faultAndErrorCount == 3)

        reloaded.clearLogs()
        #expect(reloaded.logCount(for: nil) == 0)
        #expect(reloaded.faultAndErrorCount == 0)
    }

    @Test func sectionSearchPlaceholdersAreDistinctAndIncludeShortcut() {
        let placeholders = CommandCenterSection.allCases.map(\.searchPlaceholder)
        #expect(Set(placeholders).count == CommandCenterSection.allCases.count)
        for placeholder in placeholders {
            #expect(placeholder.hasSuffix("(⌘F)"))
        }
        #expect(CommandCenterSection.processes.searchPlaceholder.contains("processes"))
        #expect(CommandCenterSection.logs.searchPlaceholder.contains("logs"))
        #expect(CommandCenterSection.network.searchPlaceholder.contains("sockets"))
        #expect(CommandCenterSection.agents.searchPlaceholder.contains("launch agents"))
    }

    @Test func pinnedProcessMatchingAccuratelyDetectsDotfilesSuiteApps() {
        let (defaults, suite) = makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CommandCenterStore(userDefaults: defaults)
        store.setProcessesForTesting([
            ProcessEntry(pid: 101, ppid: 1, name: "coreaudiod", user: "_coreaudiod", category: .system, cpuPercent: 0.4, memMB: 22, threads: 3, state: "Sleeping"),
            ProcessEntry(pid: 102, ppid: 1, name: "FileProvider", user: "me", category: .system, cpuPercent: 0.1, memMB: 18, threads: 2, state: "Sleeping"),
            ProcessEntry(pid: 103, ppid: 1, name: "Files", user: "me", category: .app, cpuPercent: 1.2, memMB: 110, threads: 8, state: "Running", bundleIdentifier: "com.apple.Files"),
            ProcessEntry(pid: 201, ppid: 1, name: "Core", user: "me", category: .app, cpuPercent: 0.5, memMB: 45, threads: 4, state: "Running", bundleIdentifier: "com.dotfiles.core"),
            ProcessEntry(pid: 202, ppid: 1, name: "Files", user: "me", category: .app, cpuPercent: 0.8, memMB: 62, threads: 6, state: "Running", bundleIdentifier: "com.dotfiles.files"),
            ProcessEntry(pid: 203, ppid: 1, name: "ghostty", user: "me", category: .dev, cpuPercent: 2.0, memMB: 150, threads: 9, state: "Running", binaryPath: "/Applications/Ghostty.app/Contents/MacOS/ghostty")
        ])

        #expect(store.matchingPinnedProcess(name: "Core", bundleIdentifier: "com.dotfiles.core")?.pid == 201)
        #expect(store.matchingPinnedProcess(name: "Files", bundleIdentifier: "com.dotfiles.files")?.pid == 202)
        #expect(store.matchingPinnedProcess(name: "VPN", bundleIdentifier: "com.dotfiles.vpn") == nil)
        #expect(store.matchingPinnedProcess(name: "Editor", bundleIdentifier: "com.dotfiles.editor") == nil)
        #expect(store.matchingPinnedProcess(name: "Ghostty", bundleIdentifier: "com.mitchellh.ghostty")?.pid == 203)

        // When dotfiles Files is not running, a different bundle ID with the same name must not trigger a false positive.
        store.setProcessesForTesting([
            ProcessEntry(pid: 103, ppid: 1, name: "Files", user: "me", category: .app, cpuPercent: 1.2, memMB: 110, threads: 8, state: "Running", bundleIdentifier: "com.apple.Files")
        ])
        #expect(store.matchingPinnedProcess(name: "Files", bundleIdentifier: "com.dotfiles.files") == nil)
    }

    @Test func designTokensAndContrastMeetWCAGAcrossAllFourteenPalettes() throws {
        #expect(CCDesign.toolbarHeight == DotfilesDesignTokens.toolbarHeight)
        #expect(CCDesign.subBarHeight == DotfilesDesignTokens.subBarHeight)
        #expect(CCDesign.subBarHeight == 32)
        #expect(CCDesign.tableHeaderHeight == DotfilesDesignTokens.tableHeaderHeight)

        // Locate fixtures/palettes.json (standalone desktop-apps) or themes/palettes.json upward
        var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        var foundURL: URL?
        for _ in 0..<10 {
            for rel in ["fixtures/palettes.json", "themes/palettes.json"] {
                let candidate = dir.appendingPathComponent(rel)
                if FileManager.default.fileExists(atPath: candidate.path) {
                    foundURL = candidate
                    break
                }
            }
            if foundURL != nil { break }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path { break }
            dir = parent
        }
        guard let palettesURL = foundURL else {
            throw NSError(domain: "CommandCenterUITests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not locate fixtures/palettes.json or themes/palettes.json"])
        }
        let data = try Data(contentsOf: palettesURL)

        struct RawPalettesFile: Decodable {
            struct RawTheme: Decodable {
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
                let selection_bg: String

                var accentHex: String {
                    switch accent {
                    case "red": return red
                    case "orange": return orange
                    case "yellow": return yellow
                    case "green": return green
                    case "aqua": return aqua
                    case "blue": return blue
                    case "purple": return purple
                    default: return blue
                    }
                }

                func toPalette() -> DotfilesThemePalette {
                    DotfilesThemePalette(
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
                        selectionBg: selection_bg
                    )
                }
            }
            let themes: [RawTheme]
        }

        let decoded = try JSONDecoder().decode(RawPalettesFile.self, from: data)
        #expect(decoded.themes.count == 14)

        for raw in decoded.themes {
            let p = raw.toPalette()

            // Sidebar active row selection contrast >= 4.5:1
            let sidebarSelBg = p.accentSRGB.composited(over: p.bgDimSRGB, alpha: 0.16)
            #expect(p.sidebarSelectionFgSRGB.contrastRatio(against: sidebarSelBg) >= 4.5, "Sidebar selection contrast failed for \(p.id)")

            // Sidebar neutral count badge contrast >= 4.5:1 over idle, hover, and selected rows
            let badgeOnDim = p.bg2SRGB.composited(over: p.bgDimSRGB, alpha: 0.8)
            let badgeOnHover = p.bg2SRGB.composited(over: p.bg1SRGB, alpha: 0.8)
            #expect(p.fgOnBg2SRGB.contrastRatio(against: badgeOnDim) >= 4.5, "Sidebar badge idle contrast failed for \(p.id)")
            #expect(p.fgOnBg2SRGB.contrastRatio(against: badgeOnHover) >= 4.5, "Sidebar badge hover contrast failed for \(p.id)")
            #expect(p.fgOnBg2SRGB.contrastRatio(against: p.bg2SRGB) >= 4.5, "Sidebar badge selected contrast failed for \(p.id)")

            // Active accent CCFilterChip contrast >= 4.5:1 on idle (0.12) and hover (0.15) across bg, bg1, bgDim
            let activeAccentFg = p.ghostButtonForegroundSRGB(isActive: true)
            for base in [p.bgSRGB, p.bg1SRGB, p.bgDimSRGB] {
                for alpha in [0.12, 0.15] {
                    let chipBg = p.accentSRGB.composited(over: base, alpha: alpha)
                    #expect(activeAccentFg.contrastRatio(against: chipBg) >= 4.5, "Accent filter chip contrast failed for \(p.id)")
                }
            }

            // Semantic filter chips, status pills (including .neutral), and chart strokes
            for semantic in DotfilesSemanticColor.allCases {
                let stFg = p.statusForegroundSRGB(for: semantic)
                let semBase = p.semanticSRGB(for: semantic)
                for base in [p.bgSRGB, p.bg1SRGB, p.bgDimSRGB] {
                    for alpha in [0.12, 0.15] {
                        let chipBg = semBase.composited(over: base, alpha: alpha)
                        #expect(stFg.contrastRatio(against: chipBg) >= 4.5, "Semantic \(semantic.rawValue) chip contrast failed for \(p.id)")
                    }
                }

                let stroke = p.chartStrokeSRGB(for: semantic)
                for base in [p.bgSRGB, p.bg1SRGB, p.bgDimSRGB] {
                    #expect(stroke.contrastRatio(against: base) >= 3.0, "Chart stroke \(semantic.rawValue) contrast failed for \(p.id)")
                }
            }

            // Selected table row contrast (opaque and 0.65 translucent over bg)
            let translucentSel = p.selectionBgSRGB.composited(over: p.bgSRGB, alpha: 0.65)
            #expect(p.fgOnSelectionSRGB.contrastRatio(against: p.selectionBgSRGB) >= 4.5, "Opaque selection contrast failed for \(p.id)")
            #expect(p.fgOnSelectionSRGB.contrastRatio(against: translucentSel) >= 4.5, "Translucent selection contrast failed for \(p.id)")

            // Restrained warm copper CPU accent contrast (>= 3.0:1 stroke, >= 4.5:1 foreground) across bg, bg1, bgDim
            let copperStrokeL = Self.relativeLuminance(p.cpuCopperStrokeRGB)
            let copperFgL = Self.relativeLuminance(p.cpuCopperForegroundRGB)
            for hex in [raw.bg, raw.bg1, raw.bg_dim] {
                let bgL = Self.relativeLuminance(Self.parseHexRGB(hex))
                #expect(Self.wcagContrast(copperStrokeL, bgL) >= 3.0, "Copper CPU stroke contrast failed for \(p.id) on \(hex)")
                #expect(Self.wcagContrast(copperFgL, bgL) >= 4.5, "Copper CPU foreground contrast failed for \(p.id) on \(hex)")
            }
        }
    }

    private static func parseHexRGB(_ hex: String) -> (r: Double, g: Double, b: Double) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = UInt32(cleaned, radix: 16) ?? 0
        return (
            r: Double((value >> 16) & 0xFF) / 255.0,
            g: Double((value >> 8) & 0xFF) / 255.0,
            b: Double(value & 0xFF) / 255.0
        )
    }

    private static func relativeLuminance(_ rgb: (r: Double, g: Double, b: Double)) -> Double {
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.r) + 0.7152 * linear(rgb.g) + 0.0722 * linear(rgb.b)
    }

    private static func wcagContrast(_ l1: Double, _ l2: Double) -> Double {
        (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    @Test func stepSelectionNavigatesUpAndDownInProcessesAndLogs() {
        let (defaults, suite) = makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CommandCenterStore(userDefaults: defaults)
        store.setProcessesForTesting([
            ProcessEntry(pid: 101, ppid: 1, name: "alpha", user: "me", category: .app, cpuPercent: 5.0, memMB: 50, threads: 2, state: "Running"),
            ProcessEntry(pid: 102, ppid: 1, name: "beta", user: "me", category: .app, cpuPercent: 18.0, memMB: 80, threads: 4, state: "Running"),
            ProcessEntry(pid: 103, ppid: 1, name: "gamma", user: "me", category: .app, cpuPercent: 42.0, memMB: 120, threads: 6, state: "Running")
        ])

        // On Overview, arrow step selection is a no-op.
        store.activeSection = .overview
        #expect(store.stepSelection(delta: 1) == false)

        // On Processes (default sort is CPU descending: 103, 102, 101).
        store.activeSection = .processes
        #expect(store.selectedProcess?.pid == 103)

        #expect(store.stepSelection(delta: 1) == true)
        #expect(store.selectedProcessPID == 102)

        #expect(store.stepSelection(delta: 1) == true)
        #expect(store.selectedProcessPID == 101)

        // Clamps cleanly at the end of the list.
        #expect(store.stepSelection(delta: 1) == true)
        #expect(store.selectedProcessPID == 101)

        #expect(store.stepSelection(delta: -1) == true)
        #expect(store.selectedProcessPID == 102)

        #expect(store.stepSelection(delta: -1) == true)
        #expect(store.selectedProcessPID == 103)

        // Clamps cleanly at the top of the list.
        #expect(store.stepSelection(delta: -1) == true)
        #expect(store.selectedProcessPID == 103)

        // Logs step selection
        store.ingestLogsForTesting([
            LogEntry(id: 10, timestamp: "12:00:00.000", level: .info, processName: "Core", pid: 10, subsystem: "sub", category: "cat", threadID: "0x1", activityID: "0x1", message: "first", rawJSON: "{}"),
            LogEntry(id: 20, timestamp: "12:00:01.000", level: .warn, processName: "VPN", pid: 11, subsystem: "sub", category: "cat", threadID: "0x1", activityID: "0x1", message: "second", rawJSON: "{}"),
            LogEntry(id: 30, timestamp: "12:00:02.000", level: .error, processName: "Files", pid: 12, subsystem: "sub", category: "cat", threadID: "0x1", activityID: "0x1", message: "third", rawJSON: "{}")
        ])
        store.activeSection = .logs
        #expect(store.selectedLogID == nil)

        // Down from no selection selects first log entry.
        #expect(store.stepSelection(delta: 1) == true)
        #expect(store.selectedLogID == 10)

        #expect(store.stepSelection(delta: 1) == true)
        #expect(store.selectedLogID == 20)

        #expect(store.stepSelection(delta: 1) == true)
        #expect(store.selectedLogID == 30)

        // Clamps at bottom.
        #expect(store.stepSelection(delta: 1) == true)
        #expect(store.selectedLogID == 30)

        #expect(store.stepSelection(delta: -1) == true)
        #expect(store.selectedLogID == 20)

        // Up from no selection selects last log entry.
        store.selectedLogID = nil
        #expect(store.stepSelection(delta: -1) == true)
        #expect(store.selectedLogID == 30)
    }

    @Test func escapeDismissalAndScopedInspectorToggleUpdateStoreCleanly() {
        let (defaults, suite) = makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CommandCenterStore(userDefaults: defaults)

        // toggleInspector is scoped to Processes so it never mutates state on other sections.
        store.activeSection = .overview
        store.inspectorVisible = true
        store.toggleInspector()
        #expect(store.inspectorVisible == true)
        #expect(store.activeSection == .overview)

        // Esc in Processes dismisses the inspector drawer.
        store.activeSection = .processes
        #expect(store.handleEscape() == true)
        #expect(store.inspectorVisible == false)
        #expect(store.handleEscape() == false)

        // toggleInspector re-opens inspector when on Processes.
        store.toggleInspector()
        #expect(store.inspectorVisible == true)

        // Esc in Logs clears selectedLogID.
        store.activeSection = .logs
        store.selectedLogID = 42
        #expect(store.handleEscape() == true)
        #expect(store.selectedLogID == nil)
        #expect(store.handleEscape() == false)

        // Esc on Overview is a no-op.
        store.activeSection = .overview
        #expect(store.handleEscape() == false)
    }

    @Test func mainMenuWiresInspectorAndClearLogsShortcutsAndKeyGuardProtectsInputs() {
        let delegate = AppDelegate()
        let menu = delegate.buildMainMenu()

        let viewMenu = menu.items.first(where: { $0.submenu?.title == "View" })?.submenu
        #expect(viewMenu != nil)

        let inspectorItem = viewMenu?.items.first(where: { $0.title == "Toggle Process Inspector" })
        #expect(inspectorItem != nil)
        #expect(inspectorItem?.keyEquivalent == "i")
        #expect(inspectorItem?.keyEquivalentModifierMask == [.command, .option])

        let clearLogsItem = viewMenu?.items.first(where: { $0.title == "Clear Logs" })
        #expect(clearLogsItem != nil)
        #expect(clearLogsItem?.keyEquivalent == "k")
        #expect(clearLogsItem?.keyEquivalentModifierMask == [.command])

        // First-responder guard must never intercept keys from text views, text fields, controls, buttons, or sheets.
        #expect(AppDelegate.shouldIgnoreLocalKeyDown(firstResponder: NSTextView(), hasAttachedSheet: false) == true)
        #expect(AppDelegate.shouldIgnoreLocalKeyDown(firstResponder: NSTextField(), hasAttachedSheet: false) == true)
        #expect(AppDelegate.shouldIgnoreLocalKeyDown(firstResponder: NSButton(), hasAttachedSheet: false) == true)
        #expect(AppDelegate.shouldIgnoreLocalKeyDown(firstResponder: NSControl(), hasAttachedSheet: false) == true)
        #expect(AppDelegate.shouldIgnoreLocalKeyDown(firstResponder: NSView(), hasAttachedSheet: true) == true)
        #expect(AppDelegate.shouldIgnoreLocalKeyDown(firstResponder: NSView(), hasAttachedSheet: false) == false)
        #expect(AppDelegate.shouldIgnoreLocalKeyDown(firstResponder: nil, hasAttachedSheet: false) == false)
    }

    @Test func dynamicChartTooltipAnchoringAvoidsHighPeaksAndStaysInsidePlotBounds() {
        let padT: CGFloat = 10
        let plotH: CGFloat = 150
        let tooltipH: CGFloat = 58
        let minY = padT + tooltipH * 0.5 + 4
        let maxY = padT + plotH - tooltipH * 0.5 - 4

        // High-utilization peak near top of plot: tooltip anchors below the peak.
        let peakPointY: CGFloat = 16
        let yForPeak = TelemetryChartGeometry.tooltipY(
            pointYs: [peakPointY],
            tooltipHeight: tooltipH,
            padT: padT,
            plotH: plotH
        )
        #expect(yForPeak >= minY && yForPeak <= maxY)
        #expect(yForPeak - tooltipH * 0.5 > peakPointY)

        // Low-utilization point near bottom of plot: tooltip anchors above the point.
        let lowPointY: CGFloat = 148
        let yForLow = TelemetryChartGeometry.tooltipY(
            pointYs: [lowPointY],
            tooltipHeight: tooltipH,
            padT: padT,
            plotH: plotH
        )
        #expect(yForLow >= minY && yForLow <= maxY)
        #expect(yForLow + tooltipH * 0.5 < lowPointY)
    }

    @Test func storeHistoricalSelectionUpdatesReadingsRankingsLogsAndBlocksLiveSignals() {
        let (defaults, suite) = makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CommandCenterStore(userDefaults: defaults)
        let t0 = Date(timeIntervalSince1970: 1_700_002_000)
        let t1 = t0.addingTimeInterval(30)

        let snap0 = SystemTelemetrySnapshot(
            timestamp: t0,
            cpu: CPUSample(totalPercent: 72.0),
            memory: MemorySample(usedBytes: 10_000_000_000, totalBytes: 16_000_000_000),
            thermal: ThermalPowerSample(gpuPercent: nil),
            disk: DiskSample(readMBps: 45, writeMBps: 15),
            network: NetworkSample(downMbps: 18, upMbps: 4)
        )
        let procs0 = [
            ProcessEntry(pid: 501, ppid: 1, name: "HistoricalCompiler", user: "me", category: .dev, cpuPercent: 68.0, memMB: 1400, downMbps: 0, upMbps: 0, threads: 8, state: "Running"),
            ProcessEntry(pid: 502, ppid: 501, name: "CompilerChild", user: "me", category: .dev, cpuPercent: 12.0, memMB: 200, downMbps: 0, upMbps: 0, threads: 2, state: "Running")
        ]
        store.recordHistorySampleForTesting(telemetry: snap0, processes: procs0, bandwidthAvailable: false)

        let snap1 = SystemTelemetrySnapshot(
            timestamp: t1,
            cpu: CPUSample(totalPercent: 12.0),
            memory: MemorySample(usedBytes: 6_000_000_000, totalBytes: 16_000_000_000),
            thermal: ThermalPowerSample(gpuPercent: 18.0),
            disk: DiskSample(readMBps: 2, writeMBps: 1),
            network: NetworkSample(downMbps: 3, upMbps: 1)
        )
        let procs1 = [
            ProcessEntry(pid: 601, ppid: 1, name: "LiveEditor", user: "me", category: .app, cpuPercent: 9.0, memMB: 500, downMbps: 2, upMbps: 1, threads: 4, state: "Running")
        ]
        store.recordHistorySampleForTesting(telemetry: snap1, processes: procs1, bandwidthAvailable: true)

        store.ingestLogsForTesting([
            LogEntry(id: 1, timestamp: "12:00:00.000", capturedAt: t0.addingTimeInterval(2), level: .error, processName: "HistoricalCompiler", pid: 501, subsystem: "com.swift", category: "build", threadID: "0x1", activityID: "0x1", message: "peak spike", rawJSON: "{}"),
            LogEntry(id: 2, timestamp: "12:00:30.000", capturedAt: t1, level: .info, processName: "LiveEditor", pid: 601, subsystem: "com.editor", category: "ui", threadID: "0x2", activityID: "0x2", message: "idle", rawJSON: "{}")
        ])

        // Live state reflects t1
        #expect(store.isReviewingHistory == false)
        #expect(store.displayedTelemetry.cpu.totalPercent == 12.0)
        #expect(store.overviewRankedProcesses.first?.name == "LiveEditor")

        // Select t0 historical sample
        let firstSample = store.historyStore.samples[0]
        store.selectHistorySample(id: firstSample.id)
        #expect(store.isReviewingHistory == true)
        #expect(store.displayedTelemetry.cpu.totalPercent == 72.0)
        #expect(store.displayedTelemetry.thermal.gpuPercent == nil)
        #expect(store.overviewRankedProcesses.first?.name == "HistoricalCompiler")
        #expect(store.overviewRankedProcesses.first?.downMbps == nil)

        // Inspect historical process safely
        let histRecord = firstSample.topProcesses.first(where: { $0.pid == 501 })!
        store.inspectHistoricalProcess(histRecord, from: firstSample)
        #expect(store.selectedHistoricalProcess?.pid == 501)
        #expect(store.canSendLiveSignal(to: 501, fromHistoricalContext: true) == false)

        // Signal requests from historical context must be blocked cleanly
        store.requestSignal(pid: 501, signal: SIGKILL, label: "SIGKILL", name: "HistoricalCompiler", fromHistoricalContext: true)
        #expect(store.pendingKillPID == nil)

        // Timestamp-filtered logs around t0 return only the matching captured log
        let nearT0 = store.relatedLogs(around: t0, radiusSeconds: 10)
        #expect(nearT0.map(\.id) == [1])

        // First Escape closes historical inspector, second returns to Live
        store.activeSection = .overview
        #expect(store.handleEscape() == true)
        #expect(store.selectedHistoricalProcess == nil)
        #expect(store.isReviewingHistory == true)
        #expect(store.handleEscape() == true)
        #expect(store.isReviewingHistory == false)
        #expect(store.displayedTelemetry.cpu.totalPercent == 12.0)
    }

    @Test func storeProcessFamilyFilterScopesTableCleanly() {
        let (defaults, suite) = makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CommandCenterStore(userDefaults: defaults)
        store.setProcessesForTesting([
            ProcessEntry(pid: 10, ppid: 1, name: "Browser", user: "me", category: .app, cpuPercent: 12, memMB: 600, threads: 8, state: "Running"),
            ProcessEntry(pid: 11, ppid: 10, name: "Renderer", user: "me", category: .app, cpuPercent: 30, memMB: 400, threads: 4, state: "Running"),
            ProcessEntry(pid: 20, ppid: 1, name: "OtherApp", user: "me", category: .app, cpuPercent: 5, memMB: 100, threads: 2, state: "Sleeping")
        ])

        #expect(store.processChildCounts[10] == 1)
        let summary = store.familySummary(for: 10)
        #expect(summary.totalCPUPercent == 42)
        #expect(summary.totalMemMB == 1000)

        store.filterToProcessFamily(rootPID: 10)
        #expect(store.filteredProcesses.map(\.pid) == [11, 10])

        store.clearProcessFamilyFilter()
        #expect(store.filteredProcesses.count == 3)
    }
}
