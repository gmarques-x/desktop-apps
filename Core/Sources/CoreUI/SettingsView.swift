import AppKit
import CoreConfig
import CoreWindows
import DotfilesUI
import SwiftUI

public enum SettingsTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case general
    case hyperkey
    case windows
    case launcher
    case switcher
    case permissions

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .general: return "General"
        case .hyperkey: return "Hyperkey"
        case .windows: return "Windows"
        case .launcher: return "Launcher"
        case .switcher: return "Switcher"
        case .permissions: return "Permissions"
        }
    }

    public var systemImage: String {
        switch self {
        case .general: return "gearshape"
        case .hyperkey: return "capslock"
        case .windows: return "macwindow.on.rectangle"
        case .launcher: return "bolt"
        case .switcher: return "rectangle.3.group"
        case .permissions: return "checkmark.shield"
        }
    }
}

public struct RemovedLauncherBinding: Equatable, Sendable {
    public let binding: LauncherBinding
    public let index: Int

    public init(binding: LauncherBinding, index: Int) {
        self.binding = binding
        self.index = index
    }
}

@MainActor
@Observable
public final class SettingsViewModel {
    public var config: CoreConfiguration
    public var selectedTab: SettingsTab = .general
    public var showResetConfirmation: Bool = false
    public var actionSearchText: String = ""
    public var collapsedCategories: Set<WindowActionCategory> = []
    public var lastStatusMessage: String?
    public var lastStatusTone: HUDToastTone?
    public var recentlyRemovedLauncherBinding: RemovedLauncherBinding?
    public var configPath: String
    public var lastLoadError: String?
    public var missionControlHotkeys: [Int: MissionControlHotkey] = [:]
    public var macOSConflicts: [SystemShortcutConflict] = []
    public var disabledMacOSShortcuts: [DisabledMacOSShortcutRecord] = []
    public var keyboardLayoutSnapshot: KeyboardLayoutSnapshot = KeyboardLayoutResolver.shared.currentSnapshot
    public var keyboardLayoutName: String = KeyboardLayoutResolver.shared.currentLayoutName
    public var keyboardLayoutRevision: Int = KeyboardLayoutResolver.shared.currentRevision
    public var theme: DotfilesThemePalette = .everforestDark
    public var activeThemeWallpaperURL: URL?
    public var redBullEnabled: Bool = false
    public var redBullTransitioning: Bool = false
    public var redBullSeamlessHelperInstalled: Bool = false
    public var redBullHelperBusy: Bool = false

    public let permissions: PermissionsMonitor
    @ObservationIgnored public var onConfigChanged: ((CoreConfiguration) -> Void)?
    @ObservationIgnored public var onReloadConfig: (() -> Void)?
    @ObservationIgnored public var onResetDefaults: (() -> Void)?
    @ObservationIgnored public var onToggleLaunchAtLogin: ((Bool) -> Void)?
    @ObservationIgnored public var onDisableMacOSShortcuts: ((Set<Int>) -> Void)?
    @ObservationIgnored public var onReenableMacOSShortcut: ((DisabledMacOSShortcutRecord) -> Void)?
    @ObservationIgnored public var onReenableAllMacOSShortcuts: (() -> Void)?
    @ObservationIgnored public var onEnableMissionControlSpaceShortcuts: (() -> Void)?
    @ObservationIgnored public var onShowNotice: ((String) -> Void)?
    @ObservationIgnored public var onOpenThemes: (() -> Void)?
    @ObservationIgnored public var onToggleRedBull: ((Bool) -> Void)?
    @ObservationIgnored public var onInstallRedBullHelper: (() -> Void)?
    @ObservationIgnored public var onUninstallRedBullHelper: (() -> Void)?

    @ObservationIgnored private var debouncedCommitTask: Task<Void, Never>?

    public init(
        config: CoreConfiguration,
        configPath: String,
        permissions: PermissionsMonitor
    ) {
        self.config = config
        self.configPath = configPath
        self.permissions = permissions
        refreshMissionControlStatus()
    }

    public var engineStatus: CoreEngineStatus {
        if lastLoadError != nil {
            return .configError
        }
        if !permissions.canRunEventTap {
            return .paused
        }
        return .active
    }

    public var conflicts: [ShortcutConflict] {
        ConfigStore.detectConflicts(in: config)
    }

    public func conflict(for shortcut: KeyShortcut?) -> ShortcutConflict? {
        guard let shortcut else { return nil }
        return conflicts.first { $0.shortcut == shortcut }
    }

    public func coreOwnerMacOSConflictDescription(owner: String, shortcut: KeyShortcut?) -> String? {
        guard let shortcut else { return nil }
        let names = macOSConflicts
            .filter { $0.shortcut == shortcut && $0.coreOwners.contains(owner) }
            .map(\.systemName)
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }

    public var hasWindowConflicts: Bool {
        let hasInternal = config.windows.shortcuts.values.contains { shortcut in
            conflicts.contains { $0.shortcut == shortcut }
        }
        return hasInternal || !windowMacOSConflicts.isEmpty
    }

    public var needsMoveWindowSpaceConfig: Bool {
        guard config.windows.enabled else { return false }
        let prevAssigned = config.windows.shortcuts[.previousDesktop] != nil
        let nextAssigned = config.windows.shortcuts[.nextDesktop] != nil
        let prevEnabled = missionControlHotkeys[79]?.enabled == true
        let nextEnabled = missionControlHotkeys[81]?.enabled == true
        return (prevAssigned && !prevEnabled) || (nextAssigned && !nextEnabled)
    }

    public var hasLauncherConflicts: Bool {
        config.launcher.bindings.compactMap(\.shortcut).contains { shortcut in
            conflicts.contains { $0.shortcut == shortcut }
        }
    }

    public var windowMacOSConflicts: [SystemShortcutConflict] {
        macOSConflicts.filter { conflict in
            conflict.coreOwners.contains { $0.hasPrefix("Window:") }
        }
    }

    public var launcherMacOSConflicts: [SystemShortcutConflict] {
        macOSConflicts.filter { conflict in
            conflict.coreOwners.contains { $0.hasPrefix("Launcher:") }
        }
    }

    public var switcherMacOSConflicts: [SystemShortcutConflict] {
        macOSConflicts.filter { conflict in
            conflict.coreOwners.contains("Window Switcher")
        }
    }

    public var hasSwitcherConflicts: Bool {
        guard config.switcher.enabled else { return false }
        let cmdTab = KeyShortcut(keyCode: 48, modifiers: [.command])
        let cmdShiftTab = KeyShortcut(keyCode: 48, modifiers: [.command, .shift])
        return conflict(for: cmdTab) != nil || conflict(for: cmdShiftTab) != nil || !switcherMacOSConflicts.isEmpty
    }

    public func isMissionControlEnabled(for action: WindowAction) -> Bool {
        SymbolicHotkeysReader.isEnabled(for: action, in: missionControlHotkeys)
    }

    public func refreshMissionControlStatus() {
        let hotkeys = SymbolicHotkeysReader.readSystemHotkeys()
        missionControlHotkeys = hotkeys
        macOSConflicts = SystemShortcutConflictResolver.detectConflicts(in: config, systemHotkeys: hotkeys)
        disabledMacOSShortcuts = SystemShortcutConflictResolver.pruneStaleDisabledRecords(
            disabledMacOSShortcuts,
            against: hotkeys
        )
    }

    public func applyKeyboardLayout(_ snapshot: KeyboardLayoutSnapshot) {
        keyboardLayoutSnapshot = snapshot
        keyboardLayoutName = snapshot.localizedName
        keyboardLayoutRevision = snapshot.revision
    }

    public func commit() {
        debouncedCommitTask?.cancel()
        debouncedCommitTask = nil
        onConfigChanged?(config)
    }

    public func commitDebounced() {
        debouncedCommitTask?.cancel()
        debouncedCommitTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(120))
            } catch {
                return
            }
            guard let self else { return }
            self.debouncedCommitTask = nil
            self.onConfigChanged?(self.config)
        }
    }

    public static func launcherRecorderID(for id: UUID) -> String {
        "launcher.\(id.uuidString)"
    }

    public func launcherBinding(id: UUID, fallback: LauncherBinding) -> Binding<LauncherBinding> {
        Binding(
            get: { [weak self] in
                self?.config.launcher.bindings.first { $0.id == id } ?? fallback
            },
            set: { [weak self] updated in
                guard let self,
                      let index = self.config.launcher.bindings.firstIndex(where: { $0.id == id }) else {
                    return
                }
                self.config.launcher.bindings[index] = updated
                self.commit()
            }
        )
    }

    public var effectiveStatusTone: HUDToastTone {
        if let explicit = lastStatusTone {
            return explicit
        }
        guard let msg = lastStatusMessage?.lowercased() else {
            return .info
        }
        if msg.contains("failed") || msg.contains("error") || msg.contains("couldn't") || msg.contains("could not") {
            return .error
        }
        if msg.contains("warning") || msg.contains("permission") || msg.contains("conflict") || msg.contains("accessibility") {
            return .warning
        }
        if msg.contains("reloaded") || msg.contains("restored") || msg.contains("enabled") || msg.contains("disabled") {
            return .success
        }
        return .info
    }

    public func setStatusMessage(_ message: String, tone: HUDToastTone = .info) {
        lastStatusMessage = message
        lastStatusTone = tone
    }

    public func clearStatusMessage() {
        lastStatusMessage = nil
        lastStatusTone = nil
    }

    public func removeLauncherBinding(id: UUID) {
        ShortcutRecordingCoordinator.shared.cancelActiveRecording()
        guard let index = config.launcher.bindings.firstIndex(where: { $0.id == id && !$0.isPersistent }) else {
            return
        }
        let removed = config.launcher.bindings.remove(at: index)
        recentlyRemovedLauncherBinding = RemovedLauncherBinding(binding: removed, index: index)
        commit()
    }

    public func undoRemoveLauncherBinding() {
        guard let removed = recentlyRemovedLauncherBinding else { return }
        recentlyRemovedLauncherBinding = nil
        guard !config.launcher.bindings.contains(where: {
            $0.id == removed.binding.id || $0.bundleIdentifier == removed.binding.bundleIdentifier
        }) else {
            return
        }
        let insertionIndex = min(max(0, removed.index), config.launcher.bindings.count)
        config.launcher.bindings.insert(removed.binding, at: insertionIndex)
        commit()
    }

    public func dismissRemovedLauncherBinding() {
        recentlyRemovedLauncherBinding = nil
    }
}

/// Native macOS Settings window built on the unified 40pt toolbar + compact sidebar shell.
public struct SettingsView: View {
    @Bindable var model: SettingsViewModel
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency

    public init(model: SettingsViewModel) {
        self.model = model
    }

    public var body: some View {
        let theme = model.theme

        HStack(spacing: 0) {
            sidebarPane
                .frame(width: DotfilesDesignTokens.sidebarCompactWidth)
                .background(theme.bgDimColor)

            DotfilesDivider(theme: theme, axis: .vertical)

            VStack(spacing: 0) {
                DotfilesTopBar(theme: theme, leadingTrafficLightInset: 0, surface: .canvas) {
                    HStack(spacing: 10) {
                        Text(model.selectedTab.title)
                            .font(DotfilesTypography.pageTitle)
                            .tracking(-0.2)
                            .foregroundStyle(theme.fgOnBgColor)

                        if model.engineStatus != .active {
                            DotfilesStatusIndicator(
                                model.engineStatus.shortLabel,
                                semantic: model.engineStatus.semantic,
                                textColor: model.engineStatus.color(in: theme),
                                theme: theme
                            )
                            .accessibilityLabel("Engine status: \(model.engineStatus.sidebarLabel)")
                        }
                    }
                    .padding(.leading, DotfilesDesignTokens.detailPagePadding)
                } trailing: {
                    Button {
                        model.onOpenThemes?()
                    } label: {
                        Label("Themes…", systemImage: "paintpalette")
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .regular, theme: theme))
                    .accessibilityLabel("Open Themes")
                    .help("Open Themes manager")
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: DotfilesDesignTokens.detailSectionSpacing) {
                        detailContent
                    }
                    .padding(DotfilesDesignTokens.detailPagePadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.bgColor)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea(.container, edges: .top)
        .environment(\.dotfilesTheme, theme)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
        .foregroundStyle(theme.fgOnBgColor)
        .frame(minWidth: 700, minHeight: 500)
        .onChange(of: model.selectedTab) { _, _ in
            ShortcutRecordingCoordinator.shared.cancelActiveRecording()
        }
        .confirmationDialog(
            "Reset Core to Defaults?",
            isPresented: $model.showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset Defaults", role: .destructive) {
                model.onResetDefaults?()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All custom window shortcuts, app launcher bindings, and preferences will be overwritten with defaults. A backup of your current config will be saved to config.json.bak first.")
        }
    }

    // MARK: - Sidebar

    private var sidebarPane: some View {
        let theme = model.theme
        let moduleTabs: [SettingsTab] = [.hyperkey, .windows, .launcher, .switcher]

        return VStack(spacing: 0) {
            DotfilesWindowDragArea()
                .frame(height: DotfilesDesignTokens.toolbarHeight)

            DotfilesSidebarBrandHeader(
                title: "Core Settings",
                systemImage: "square.stack.3d.up",
                theme: theme
            )
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    sidebarRow(for: .general)

                    DotfilesSectionHeader("Modules", style: .sidebar, theme: theme)
                        .padding(.horizontal, 10)
                        .padding(.top, 12)
                        .padding(.bottom, 3)

                    ForEach(moduleTabs) { tab in
                        sidebarRow(for: tab)
                    }

                    DotfilesSectionHeader("System", style: .sidebar, theme: theme)
                        .padding(.horizontal, 10)
                        .padding(.top, 12)
                        .padding(.bottom, 3)

                    sidebarRow(for: .permissions)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }

            Spacer(minLength: 8)

            sidebarFooter
        }
    }

    private func sidebarRow(for tab: SettingsTab) -> some View {
        SettingsSidebarRow(
            tab: tab,
            iconName: sidebarIconName(for: tab),
            isSelected: model.selectedTab == tab,
            theme: model.theme,
            badge: { sidebarBadge(for: tab) },
            action: { model.selectedTab = tab }
        )
    }

    private var sidebarFooter: some View {
        let theme = model.theme
        let isNormalActive = model.engineStatus == .active

        return VStack(alignment: .leading, spacing: 2) {
            DotfilesStatusIndicator(
                model.engineStatus.sidebarLabel,
                semantic: model.engineStatus.semantic,
                textColor: isNormalActive ? theme.fgOnBgDimColor : model.engineStatus.color(in: theme),
                theme: theme
            )

            if !isNormalActive {
                Text(sidebarFooterSubtitle)
                    .font(DotfilesTypography.secondary)
                    .foregroundStyle(theme.fgMutedColor)
                    .padding(.leading, 14)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Core, \(model.engineStatus.sidebarLabel), \(sidebarFooterSubtitle)")
    }

    private var sidebarFooterSubtitle: String {
        switch model.engineStatus {
        case .configError:
            return "Using defaults"
        case .paused:
            return "Accessibility required"
        case .active:
            let enabledCount = [
                model.config.hyperkey.enabled,
                model.config.windows.enabled,
                model.config.launcher.enabled,
                model.config.switcher.enabled
            ].filter { $0 }.count
            return "\(enabledCount) of 4 modules active"
        }
    }

    private func sidebarIconName(for tab: SettingsTab) -> String {
        if tab == .permissions {
            return model.permissions.allGranted ? "checkmark.shield" : "exclamationmark.shield"
        }
        return tab.systemImage
    }

    @ViewBuilder
    private func sidebarBadge(for tab: SettingsTab) -> some View {
        let theme = model.theme
        switch tab {
        case .general:
            if model.lastLoadError != nil {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(theme.statusForegroundColor(for: .red))
                    .help("Configuration file error")
                    .accessibilityLabel("Configuration file error")
            }

        case .hyperkey:
            moduleStatusBadge(enabled: model.config.hyperkey.enabled, hasWarning: false)

        case .windows:
            moduleStatusBadge(enabled: model.config.windows.enabled, hasWarning: model.hasWindowConflicts)

        case .launcher:
            moduleStatusBadge(
                enabled: model.config.launcher.enabled,
                hasWarning: model.hasLauncherConflicts || !model.launcherMacOSConflicts.isEmpty
            )

        case .switcher:
            moduleStatusBadge(enabled: model.config.switcher.enabled, hasWarning: model.hasSwitcherConflicts)

        case .permissions:
            if !model.permissions.canRunEventTap {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(theme.statusForegroundColor(for: .orange))
                    .help("Required permissions missing")
                    .accessibilityLabel("Required permissions missing")
            } else if !model.permissions.screenRecordingGranted {
                Circle()
                    .fill(theme.statusForegroundColor(for: .orange))
                    .frame(width: 6.5, height: 6.5)
                    .help("Optional Screen Recording permission not granted")
                    .accessibilityLabel("Screen Recording permission not granted")
            }
        }
    }

    @ViewBuilder
    private func moduleStatusBadge(enabled: Bool, hasWarning: Bool) -> some View {
        let theme = model.theme
        if hasWarning {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(theme.statusForegroundColor(for: .orange))
                .help("Shortcut conflict detected")
                .accessibilityLabel("Shortcut conflict detected")
        } else if !enabled {
            Text("Off")
                .font(DotfilesTypography.secondary)
                .foregroundStyle(theme.fgSubtleColor)
                .help("Disabled")
                .accessibilityLabel("Module disabled")
        } else if !model.permissions.canRunEventTap {
            Circle()
                .fill(theme.statusForegroundColor(for: .orange))
                .frame(width: 6.5, height: 6.5)
                .help("Paused until permissions are granted")
                .accessibilityLabel("Module paused")
        }
    }

    // MARK: - Detail Switch

    @ViewBuilder
    private var detailContent: some View {
        switch model.selectedTab {
        case .general:
            generalTab
        case .hyperkey:
            hyperkeyTab
        case .windows:
            windowsTab
        case .launcher:
            launcherTab
        case .switcher:
            switcherTab
        case .permissions:
            permissionsTab
        }
    }

    // MARK: - Shared Card Helpers

    @ViewBuilder
    func cardSection<Content: View>(
        _ title: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        if let title {
            DotfilesGroupedSection(
                title,
                theme: model.theme,
                contentHorizontalPadding: DotfilesDesignTokens.rowHorizontalPadding,
                contentVerticalPadding: 4
            ) {
                content()
            }
        } else {
            DotfilesCardSurface(theme: model.theme, padding: DotfilesDesignTokens.rowHorizontalPadding) {
                VStack(alignment: .leading, spacing: 10) {
                    content()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    var cardDivider: some View {
        DotfilesDivider(theme: model.theme, subtle: true)
    }

    func toggleRow(
        _ title: String,
        subtitle: String? = nil,
        systemImage: String? = nil,
        showsTopDivider: Bool = false,
        isOn: Binding<Bool>
    ) -> some View {
        DotfilesSettingRow(
            title,
            subtitle: subtitle,
            systemImage: systemImage,
            showsTopDivider: showsTopDivider,
            theme: model.theme
        ) {
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityLabel(title)
                .accessibilityHint(subtitle ?? "")
        }
    }

    func toggleRow<LeadingAccessory: View>(
        _ title: String,
        subtitle: String? = nil,
        systemImage: String? = nil,
        showsTopDivider: Bool = false,
        isOn: Binding<Bool>,
        @ViewBuilder leadingAccessory: () -> LeadingAccessory
    ) -> some View {
        DotfilesSettingRow(
            title,
            subtitle: subtitle,
            systemImage: systemImage,
            showsTopDivider: showsTopDivider,
            theme: model.theme
        ) {
            HStack(spacing: 10) {
                leadingAccessory()
                Toggle("", isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .accessibilityLabel(title)
                    .accessibilityHint(subtitle ?? "")
            }
        }
    }

    @ViewBuilder
    var configErrorSection: some View {
        let theme = model.theme
        if let err = model.lastLoadError {
            DotfilesBannerCard(
                title: "Configuration Error — Using Defaults",
                message: err,
                systemImage: "xmark.octagon.fill",
                semantic: .red,
                theme: theme
            ) {
                VStack(alignment: .trailing, spacing: 6) {
                    HStack(spacing: 6) {
                        Button("Open Config") {
                            NSWorkspace.shared.open(URL(fileURLWithPath: model.configPath))
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))

                        Button("Reload") {
                            model.onReloadConfig?()
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    }

                    Button("Reset to Defaults…", role: .destructive) {
                        model.showResetConfirmation = true
                    }
                    .buttonStyle(SuiteButtonStyle(.dangerSubtle, size: .compact, theme: theme))
                }
            }
        }
    }

    @ViewBuilder
    func conflictSection(for conflicts: [ShortcutConflict]) -> some View {
        let theme = model.theme
        if !conflicts.isEmpty {
            let details = conflicts
                .map { "\($0.shortcut.displayString(using: model.keyboardLayoutSnapshot)) (\($0.owners.joined(separator: ", ")))" }
                .joined(separator: " · ")

            DotfilesBannerCard(
                title: "Shortcut Conflicts Detected",
                message: details,
                systemImage: "exclamationmark.triangle.fill",
                semantic: .orange,
                theme: theme
            )
        }
    }

    @ViewBuilder
    func macOSConflictSection(for conflicts: [SystemShortcutConflict]) -> some View {
        let theme = model.theme
        if !conflicts.isEmpty {
            let details = conflicts
                .map { "\($0.systemName) (\($0.shortcut.displayString(using: model.keyboardLayoutSnapshot)))" }
                .joined(separator: " · ")

            DotfilesBannerCard(
                title: "Conflicting macOS Shortcuts",
                message: details,
                systemImage: "exclamationmark.triangle.fill",
                semantic: .orange,
                theme: theme
            ) {
                Button("Disable in macOS") {
                    model.onDisableMacOSShortcuts?(Set(conflicts.map(\.symbolicID)))
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
            }
        }
    }

    func otherConflictOwners(for conflict: ShortcutConflict, excluding currentOwner: String) -> String {
        let others = conflict.owners.filter { $0 != currentOwner }
        if others.isEmpty {
            return conflict.owners.joined(separator: ", ")
        }
        return others.joined(separator: ", ")
    }

    func prettyPath(_ path: String) -> String {
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        if path == homePath {
            return "~"
        }
        if path.hasPrefix(homePath + "/") {
            return "~" + path.dropFirst(homePath.count)
        }
        return path
    }
}

private struct SettingsSidebarRow<Badge: View>: View {
    let tab: SettingsTab
    let iconName: String
    let isSelected: Bool
    let theme: DotfilesThemePalette
    @ViewBuilder let badge: () -> Badge
    let action: () -> Void

    var body: some View {
        DotfilesSidebarRow(
            title: tab.title,
            systemImage: iconName,
            isSelected: isSelected,
            theme: theme,
            action: action,
            trailing: badge
        )
        .accessibilityLabel(tab.title)
    }
}
