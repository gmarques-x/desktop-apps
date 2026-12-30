import AppKit
import DotfilesUI
import SwiftUI
import VPNCore

public enum VPNSettingsTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case profiles
    case backend
    case general

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .profiles: return "Profiles"
        case .backend: return "WireGuard"
        case .general: return "General"
        }
    }

    public var systemImage: String {
        switch self {
        case .profiles: return "shield"
        case .backend: return "network"
        case .general: return "gearshape"
        }
    }
}

@MainActor
public final class VPNEncryptedImportSheet: Identifiable {
    public let id = UUID()
    public let fileURL: URL
    public let form: EncryptedImportFormState
    public let themeMonitor: DotfilesThemeMonitor
    public let onImport: (String, String) async -> String?

    public init(
        fileURL: URL,
        form: EncryptedImportFormState,
        themeMonitor: DotfilesThemeMonitor,
        onImport: @escaping (String, String) async -> String?
    ) {
        self.fileURL = fileURL
        self.form = form
        self.themeMonitor = themeMonitor
        self.onImport = onImport
    }
}

@MainActor
@Observable
public final class VPNManagerNavigationState {
    public var selectedTab: VPNSettingsTab
    public var renamingProfileID: UUID?
    public var renameDraft: String = ""
    public var pendingDeleteProfile: VPNProfile?
    public var encryptedImportSheet: VPNEncryptedImportSheet?
    public var theme: DotfilesThemePalette = .everforestDark

    public init(selectedTab: VPNSettingsTab = .profiles) {
        self.selectedTab = selectedTab
    }

    public func cancelRename() {
        renamingProfileID = nil
        renameDraft = ""
    }

    public func dismissEncryptedImportSheet() {
        encryptedImportSheet?.form.reset()
        encryptedImportSheet = nil
    }
}

/// Native macOS Manager & Settings window built on the unified 40pt toolbar + compact sidebar shell.
public struct VPNManagerWindowView: View {
    public var manager: VPNConnectionManager
    public var navigation: VPNManagerNavigationState
    public var onImportProfile: () -> Void
    public var onToggleLaunchAtLogin: (Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        manager: VPNConnectionManager,
        navigation: VPNManagerNavigationState,
        onImportProfile: @escaping () -> Void,
        onToggleLaunchAtLogin: @escaping (Bool) -> Void
    ) {
        self.manager = manager
        self.navigation = navigation
        self.onImportProfile = onImportProfile
        self.onToggleLaunchAtLogin = onToggleLaunchAtLogin
    }

    private var theme: DotfilesThemePalette {
        navigation.theme
    }

    private var isErrorState: Bool {
        if case .error = manager.state { return true }
        return false
    }

    public var body: some View {
        HStack(spacing: 0) {
            sidebar

            DotfilesDivider(theme: theme, axis: .vertical)

            VStack(spacing: 0) {
                DotfilesTopBar(theme: theme, leadingTrafficLightInset: 0, surface: .canvas) {
                    HStack(spacing: 10) {
                        Text(navigation.selectedTab.title)
                            .font(DotfilesTypography.pageTitle)
                            .tracking(-0.2)
                            .foregroundStyle(theme.fgOnBgColor)

                        if manager.state.isTransitioning || isErrorState {
                            DotfilesStatusIndicator(
                                manager.state.statusLabel,
                                semantic: statusSemantic,
                                textColor: statusForegroundColor,
                                theme: theme
                            )
                        }
                    }
                    .padding(.leading, DotfilesDesignTokens.detailPagePadding)
                } trailing: {
                    Button(action: onImportProfile) {
                        Label("Import Profile…", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .regular, theme: theme))
                    .accessibilityLabel("Import Profile")
                    .help("Import WireGuard profile")
                }

                detailArea
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(theme.bgDimColor)
        .ignoresSafeArea(.container, edges: .top)
        .environment(\.dotfilesTheme, theme)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
        .foregroundStyle(theme.fgOnBgColor)
        .frame(minWidth: 680, minHeight: 460)
        .animation(
            DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
            value: manager.state
        )
        .animation(
            DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
            value: manager.lastError != nil || manager.lastNotice != nil
        )
        .onChange(of: navigation.selectedTab) { _, _ in
            navigation.cancelRename()
        }
        .onAppear {
            if let message = activeBannerMessage {
                Self.postAccessibilityAnnouncement(message)
            }
        }
        .onChange(of: activeBannerMessage) { oldValue, newValue in
            if let message = newValue, message != oldValue {
                Self.postAccessibilityAnnouncement(message)
            }
        }
        .sheet(
            item: Binding(
                get: { navigation.encryptedImportSheet },
                set: { next in
                    if next == nil {
                        navigation.dismissEncryptedImportSheet()
                    } else {
                        navigation.encryptedImportSheet = next
                    }
                }
            )
        ) { sheet in
            EncryptedImportDialogView(
                fileURL: sheet.fileURL,
                form: sheet.form,
                themeMonitor: sheet.themeMonitor,
                showsHeader: true,
                onImport: sheet.onImport,
                onCancel: {
                    navigation.dismissEncryptedImportSheet()
                }
            )
            .interactiveDismissDisabled(sheet.form.isDecrypting)
        }
        .confirmationDialog(
            "Delete VPN Profile?",
            isPresented: Binding(
                get: { navigation.pendingDeleteProfile != nil },
                set: { if !$0 { navigation.pendingDeleteProfile = nil } }
            ),
            titleVisibility: .visible,
            presenting: navigation.pendingDeleteProfile
        ) { profile in
            Button("Delete \"\(profile.displayName)\"", role: .destructive) {
                navigation.pendingDeleteProfile = nil
                Task { await manager.deleteProfile(id: profile.id) }
            }
            Button("Cancel", role: .cancel) {
                navigation.pendingDeleteProfile = nil
            }
        } message: { profile in
            let isActive = manager.state.isConnected && manager.state.activeProfileID == profile.id
            if isActive {
                Text("This will disconnect \"\(profile.displayName)\" and permanently remove \(profile.interfaceName).conf from local storage.")
            } else {
                Text("This will permanently remove \"\(profile.displayName)\" and \(profile.interfaceName).conf from local storage.")
            }
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            DotfilesWindowDragArea()
                .frame(height: DotfilesDesignTokens.toolbarHeight)

            DotfilesSidebarBrandHeader(
                title: "VPN Settings",
                systemImage: "shield",
                theme: theme
            )
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 12)

            VStack(alignment: .leading, spacing: 2) {
                DotfilesSectionHeader("Settings", style: .sidebar, theme: theme)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 3)

                ForEach(VPNSettingsTab.allCases) { tab in
                    DotfilesSidebarRow(
                        title: tab.title,
                        systemImage: tab.systemImage,
                        isSelected: navigation.selectedTab == tab,
                        theme: theme
                    ) {
                        navigation.selectedTab = tab
                    }
                }
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 12)

            sidebarFooter
        }
        .frame(width: DotfilesDesignTokens.sidebarCompactWidth)
        .background(theme.bgDimColor)
    }

    private var sidebarFooter: some View {
        let countLabel = "\(manager.profiles.count) local \(manager.profiles.count == 1 ? "profile" : "profiles")"

        return VStack(alignment: .leading, spacing: 3) {
            if manager.state.isTransitioning {
                HStack(spacing: 7) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(manager.state.statusLabel)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(statusForegroundColor)
                        .lineLimit(1)
                }
            } else if manager.state.isConnected {
                DotfilesStatusIndicator(
                    manager.activeProfile.map { "Connected · \($0.displayName)" } ?? "Connected",
                    semantic: .green,
                    theme: theme
                )
            } else if isErrorState {
                DotfilesStatusIndicator(
                    "Connection error",
                    semantic: .red,
                    textColor: statusForegroundColor,
                    theme: theme
                )
            } else {
                HStack(spacing: 7) {
                    Image(systemName: "shield")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.fgMutedColor)
                        .accessibilityHidden(true)
                    Text(countLabel)
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("VPN, \(manager.state.statusLabel), \(countLabel)")
    }

    // MARK: - Detail Canvas

    private var detailArea: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DotfilesDesignTokens.detailSectionSpacing) {
                statusBannerSection

                switch navigation.selectedTab {
                case .profiles:
                    profilesPane
                case .backend:
                    backendPane
                case .general:
                    generalPane
                }
            }
            .padding(DotfilesDesignTokens.detailPagePadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(theme.bgColor)
    }

    private var statusSemantic: DotfilesSemanticColor {
        switch manager.state {
        case .connected: return .green
        case .connecting, .disconnecting: return .orange
        case .error: return .red
        case .disconnected: return .neutral
        }
    }

    private var statusForegroundColor: Color {
        switch manager.state {
        case .connected: return theme.statusForegroundColor(for: .green)
        case .connecting, .disconnecting: return theme.statusForegroundColor(for: .orange)
        case .error: return theme.statusForegroundColor(for: .red)
        case .disconnected: return theme.fgMutedColor
        }
    }

    private var statusSystemImage: String {
        switch manager.state {
        case .connected: return "checkmark.shield.fill"
        case .connecting, .disconnecting: return "arrow.triangle.2.circlepath"
        case .error: return "exclamationmark.shield.fill"
        case .disconnected: return "shield"
        }
    }

    private var activeBannerMessage: String? {
        if let error = manager.lastError, !error.isEmpty {
            return error
        }
        if let notice = manager.lastNotice, !notice.isEmpty {
            return notice
        }
        return nil
    }

    internal static func postAccessibilityAnnouncement(_ message: String) {
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )
    }

    @ViewBuilder
    private var statusBannerSection: some View {
        if let error = manager.lastError {
            DotfilesBannerCard(
                message: error,
                systemImage: "exclamationmark.triangle.fill",
                semantic: .red,
                theme: theme,
                onDismiss: { manager.clearBanner() }
            )
        } else if let notice = manager.lastNotice {
            DotfilesBannerCard(
                message: notice,
                systemImage: "checkmark.circle.fill",
                semantic: .green,
                theme: theme,
                onDismiss: { manager.clearBanner() }
            )
        }
    }

    // MARK: - Profiles Pane

    @ViewBuilder
    private var profilesPane: some View {
        connectionStatusSection
        profilesListSection
    }

    private var connectionStatusSection: some View {
        DotfilesGroupedSection(
            "Connection",
            theme: theme,
            contentHorizontalPadding: DotfilesDesignTokens.rowHorizontalPadding,
            contentVerticalPadding: 4
        ) {
            HStack(alignment: .center, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: statusSystemImage)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(statusForegroundColor)
                        .frame(width: 20, height: 20)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        if case .connected(let info) = manager.state, let active = manager.activeProfile {
                            Text("Connected to \(active.displayName)")
                                .font(DotfilesTypography.bodyMedium)
                                .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                let duration = VPNFormatters.formatDuration(since: info.connectedAt, now: context.date)
                                let parts = [
                                    active.protocolKind.shortBadge,
                                    info.utunInterface,
                                    active.summary.primaryAddress,
                                    duration
                                ].compactMap { $0 }
                                Text(parts.joined(separator: "  ·  "))
                                    .font(DotfilesTypography.secondary)
                                    .monospacedDigit()
                                    .foregroundStyle(theme.fgMutedColor)
                            }
                        } else if case .connecting(let id) = manager.state {
                            let targetName = manager.profiles.first(where: { $0.id == id })?.displayName
                            Text(targetName.map { "Connecting to \($0)…" } ?? "Connecting…")
                                .font(DotfilesTypography.bodyMedium)
                                .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                            Text("Establishing WireGuard tunnel…")
                                .font(DotfilesTypography.secondary)
                                .foregroundStyle(theme.fgMutedColor)
                        } else if case .disconnecting(let id) = manager.state {
                            let targetName = (manager.profiles.first(where: { $0.id == id }) ?? manager.activeProfile)?.displayName
                            Text(targetName.map { "Disconnecting \($0)…" } ?? "Disconnecting…")
                                .font(DotfilesTypography.bodyMedium)
                                .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                            Text("Tearing down WireGuard tunnel…")
                                .font(DotfilesTypography.secondary)
                                .foregroundStyle(theme.fgMutedColor)
                        } else if let selected = manager.selectedProfile {
                            Text("Ready to connect to \(selected.displayName)")
                                .font(DotfilesTypography.bodyMedium)
                                .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                            Text("\(selected.protocolKind.shortBadge)  ·  \(selected.summary.routingMode.label)  ·  \(selected.interfaceName).conf")
                                .font(DotfilesTypography.secondary)
                                .foregroundStyle(theme.fgMutedColor)
                        } else {
                            Text(manager.state.statusLabel)
                                .font(DotfilesTypography.bodyMedium)
                                .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                            Text("Import a WireGuard profile to connect.")
                                .font(DotfilesTypography.secondary)
                                .foregroundStyle(theme.fgMutedColor)
                        }
                    }
                }
                .accessibilityElement(children: .combine)

                Spacer(minLength: 10)

                if manager.state.isConnected {
                    Button {
                        Task { await manager.disconnect() }
                    } label: {
                        Label("Disconnect", systemImage: "power")
                    }
                    .buttonStyle(SuiteButtonStyle(.dangerSubtle, theme: theme))
                    .disabled(manager.state.isTransitioning)
                } else if case .connecting = manager.state {
                    Button {
                    } label: {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Connecting…")
                        }
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))
                    .disabled(true)
                } else if case .disconnecting = manager.state {
                    Button {
                    } label: {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Disconnecting…")
                        }
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))
                    .disabled(true)
                } else if let target = manager.selectedProfile {
                    Button {
                        Task { await manager.connect(profileID: target.id) }
                    } label: {
                        Label("Connect", systemImage: "power")
                    }
                    .buttonStyle(SuiteButtonStyle(.primary, theme: theme))
                    .disabled(manager.state.isTransitioning || !manager.toolchain.isReady)
                }
            }
            .padding(.vertical, 10)

            if !manager.toolchain.isReady {
                cardDivider
                HStack(spacing: 8) {
                    Label(
                        "Missing WireGuard tools: \(manager.toolchain.missingTools.joined(separator: ", "))",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(DotfilesTypography.secondary)
                    .foregroundStyle(theme.statusForegroundColor(for: .orange))

                    Spacer(minLength: 8)

                    Button("Inspect Toolchain") {
                        navigation.selectedTab = .backend
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                }
                .padding(.vertical, 8)
            }

            if case .connected(let info) = manager.state {
                cardDivider
                if let telemetry = info.telemetry, telemetry.hasDetailedStats {
                    HStack(alignment: .top, spacing: 14) {
                        DotfilesMetricColumn(
                            label: "Received",
                            value: VPNFormatters.formatBytes(telemetry.rxBytes),
                            subtitle: VPNFormatters.formatRate(telemetry.rxBytesPerSecond),
                            theme: theme
                        )

                        DotfilesDivider(theme: theme, axis: .vertical, subtle: true)
                            .frame(height: 44)

                        DotfilesMetricColumn(
                            label: "Sent",
                            value: VPNFormatters.formatBytes(telemetry.txBytes),
                            subtitle: VPNFormatters.formatRate(telemetry.txBytesPerSecond),
                            theme: theme
                        )

                        DotfilesDivider(theme: theme, axis: .vertical, subtle: true)
                            .frame(height: 44)

                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            DotfilesMetricColumn(
                                label: "Handshake",
                                value: VPNFormatters.formatHandshakeAge(telemetry.latestHandshake, now: context.date),
                                subtitle: telemetry.utunInterface,
                                theme: theme
                            )
                        }
                    }
                    .padding(.vertical, 12)

                    if let endpoint = telemetry.endpoint {
                        cardDivider
                        keyValueRow("Endpoint", value: endpoint, monospaced: true, selectable: true)
                            .padding(.vertical, 8)
                    }
                } else {
                    HStack(spacing: 10) {
                        Text("Enable Seamless Mode in WireGuard for live RX/TX transfer statistics and handshake info.")
                            .font(DotfilesTypography.secondary)
                            .foregroundStyle(theme.fgMutedColor)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 8)

                        Button("WireGuard") {
                            navigation.selectedTab = .backend
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    }
                    .padding(.vertical, 8)
                }
            }
        }
    }

    @ViewBuilder
    private var profilesListSection: some View {
        if manager.profiles.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                DotfilesSectionHeader("Profiles", style: .group, theme: theme)
                    .padding(.horizontal, 1)

                DotfilesCardSurface(theme: theme, padding: 20) {
                    VStack(spacing: 10) {
                        Image(systemName: "shield.slash")
                            .font(.title2)
                            .foregroundStyle(theme.fgMutedColor)
                            .accessibilityHidden(true)
                        Text("No VPN Profiles Imported")
                            .font(DotfilesTypography.pageTitle)
                            .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                        Text("Import a standard WireGuard .conf file or an OpenSSL-encrypted .conf.enc profile. Decrypted profiles are stored locally with 0600 permissions.")
                            .font(DotfilesTypography.body)
                            .foregroundStyle(theme.fgMutedColor)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 420)
                        Button(action: onImportProfile) {
                            Label("Import Profile…", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(SuiteButtonStyle(.primary, size: .regular, theme: theme))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
            }
        } else {
            DotfilesGroupedSection(
                "Profiles",
                theme: theme,
                contentHorizontalPadding: DotfilesDesignTokens.rowHorizontalPadding,
                contentVerticalPadding: 4
            ) {
                ForEach(Array(manager.profiles.enumerated()), id: \.element.id) { idx, profile in
                    if idx > 0 {
                        cardDivider
                    }
                    profileRowContent(profile)
                        .padding(.vertical, 10)
                }
            }
        }
    }

    private func profileRowContent(_ profile: VPNProfile) -> some View {
        let isActive = manager.state.isConnected && manager.state.activeProfileID == profile.id
        let isConnectingThis = manager.state == .connecting(profile.id)
        let isDisconnectingThis = manager.state == .disconnecting(profile.id)
        let isTransitioningThis = isConnectingThis || isDisconnectingThis
        let isDefault = manager.config.defaultProfileID == profile.id
        let isRenaming = navigation.renamingProfileID == profile.id
        let trimmedRename = navigation.renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 10) {
            if isRenaming {
                HStack(alignment: .top, spacing: 10) {
                    profileStateIcon(
                        isActive: isActive,
                        isTransitioning: isTransitioningThis
                    )
                    .padding(.top, 5)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            VPNFocusableTextField(
                                text: Binding(
                                    get: { navigation.renameDraft },
                                    set: { navigation.renameDraft = $0 }
                                ),
                                placeholder: "Profile name",
                                theme: theme,
                                isSecure: false,
                                autoFocus: true,
                                selectAllOnFocus: true,
                                accessibilityLabel: "Rename \(profile.displayName)",
                                onSubmit: {
                                    guard !trimmedRename.isEmpty else { return }
                                    manager.renameProfile(id: profile.id, newName: trimmedRename)
                                    navigation.cancelRename()
                                },
                                onCancel: {
                                    navigation.cancelRename()
                                }
                            )
                            .frame(minWidth: 160, maxWidth: .infinity)

                            Button("Save") {
                                guard !trimmedRename.isEmpty else { return }
                                manager.renameProfile(id: profile.id, newName: trimmedRename)
                                navigation.cancelRename()
                            }
                            .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
                            .disabled(trimmedRename.isEmpty)

                            Button("Cancel") {
                                navigation.cancelRename()
                            }
                            .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                        }

                        Text("Interface: \(profile.interfaceName).conf")
                            .font(DotfilesTypography.mono)
                            .foregroundStyle(theme.fgSubtleColor)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 10) {
                        profileIdentityBlock(
                            profile,
                            isActive: isActive,
                            isTransitioning: isTransitioningThis,
                            isDefault: isDefault,
                            fixedTitleWidth: true
                        )
                        Spacer(minLength: 10)
                        profileActionCluster(
                            profile,
                            isActive: isActive,
                            isConnectingThis: isConnectingThis,
                            isDisconnectingThis: isDisconnectingThis,
                            isDefault: isDefault
                        )
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        profileIdentityBlock(
                            profile,
                            isActive: isActive,
                            isTransitioning: isTransitioningThis,
                            isDefault: isDefault,
                            fixedTitleWidth: false
                        )
                        profileActionCluster(
                            profile,
                            isActive: isActive,
                            isConnectingThis: isConnectingThis,
                            isDisconnectingThis: isDisconnectingThis,
                            isDefault: isDefault
                        )
                    }
                }
            }

            if !isRenaming && hasMetadataRows(profile) {
                VStack(alignment: .leading, spacing: 6) {
                    if !profile.summary.addresses.isEmpty {
                        keyValueRow(
                            "Address",
                            value: profile.summary.addresses.joined(separator: ", "),
                            monospaced: true,
                            selectable: true
                        )
                    }
                    if let endpoint = profile.summary.primaryEndpoint {
                        keyValueRow("Endpoint", value: endpoint, monospaced: true, selectable: true)
                    }
                    if !profile.summary.dnsServers.isEmpty {
                        keyValueRow(
                            "DNS",
                            value: profile.summary.dnsServers.joined(separator: ", "),
                            monospaced: true,
                            selectable: true
                        )
                    }
                    if !profile.summary.allAllowedIPs.isEmpty {
                        keyValueRow(
                            "Allowed IPs",
                            value: profile.summary.allAllowedIPs.joined(separator: ", "),
                            monospaced: true,
                            selectable: true
                        )
                    }
                    if let mtu = profile.summary.mtu {
                        keyValueRow("MTU", value: "\(mtu)", monospaced: true)
                    }
                    if let sourcePath = profile.sourcePath {
                        keyValueRow(
                            "Source",
                            value: VPNPaths.prettyPath(sourcePath),
                            monospaced: true,
                            mutedValue: true,
                            selectable: true
                        )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.paneRadius, style: .continuous)
                        .fill(theme.bgColor.opacity(theme.isDark ? 0.55 : 0.65))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.paneRadius, style: .continuous)
                        .strokeBorder(theme.subtleDividerColor, lineWidth: 1)
                )
            }
        }
    }

    private func profileStateIcon(isActive: Bool, isTransitioning: Bool) -> some View {
        let symbolName = isTransitioning
            ? "arrow.triangle.2.circlepath"
            : (isActive ? "checkmark.shield.fill" : "shield")
        let iconColor = isTransitioning
            ? theme.statusForegroundColor(for: .orange)
            : (isActive ? theme.statusForegroundColor(for: .green) : theme.fgMutedColor)

        return Image(systemName: symbolName)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(iconColor)
            .frame(width: 18, height: 18)
            .accessibilityHidden(true)
    }

    private func profileIdentityBlock(
        _ profile: VPNProfile,
        isActive: Bool,
        isTransitioning: Bool,
        isDefault: Bool,
        fixedTitleWidth: Bool
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            profileStateIcon(isActive: isActive, isTransitioning: isTransitioning)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(profile.displayName)
                        .font(DotfilesTypography.bodyMedium)
                        .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: fixedTitleWidth, vertical: false)

                    if isDefault {
                        Text("· Default")
                            .font(DotfilesTypography.secondary)
                            .foregroundStyle(theme.fgMutedColor)
                            .fixedSize()
                    }
                }

                HStack(spacing: 6) {
                    Text("\(profile.summary.routingMode.label)  ·  \(profile.protocolKind.shortBadge)  ·  \(profile.interfaceName).conf")
                        .font(DotfilesTypography.secondary)
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: fixedTitleWidth, vertical: false)

                    if profile.importedFromEncrypted {
                        HStack(spacing: 3) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 9))
                                .accessibilityHidden(true)
                            Text("Encrypted")
                                .font(DotfilesTypography.secondary)
                        }
                        .foregroundStyle(theme.fgSubtleColor)
                        .fixedSize()
                    }
                }
            }
        }
    }

    private func profileActionCluster(
        _ profile: VPNProfile,
        isActive: Bool,
        isConnectingThis: Bool,
        isDisconnectingThis: Bool,
        isDefault: Bool
    ) -> some View {
        HStack(spacing: 6) {
            if isActive {
                DotfilesStatusIndicator(
                    "Active",
                    semantic: .green,
                    textColor: theme.statusForegroundColor(for: .green),
                    theme: theme
                )
                .padding(.trailing, 4)

                Button("Disconnect") {
                    Task { await manager.disconnect() }
                }
                .buttonStyle(SuiteButtonStyle(.dangerSubtle, size: .compact, theme: theme))
                .disabled(manager.state.isTransitioning)
            } else if isConnectingThis {
                Button {
                } label: {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Connecting…")
                    }
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                .disabled(true)
            } else if isDisconnectingThis {
                Button {
                } label: {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Disconnecting…")
                    }
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                .disabled(true)
            } else {
                Button(manager.state.isConnected ? "Switch" : "Connect") {
                    Task { await manager.connect(profileID: profile.id) }
                }
                .buttonStyle(
                    SuiteButtonStyle(
                        manager.state.isConnected ? .secondary : .primary,
                        size: .compact,
                        theme: theme
                    )
                )
                .disabled(manager.state.isTransitioning || !manager.toolchain.isReady)
            }

            if !isDefault {
                Button("Set Default") {
                    manager.setDefaultProfile(id: profile.id)
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
            }

            DotfilesIconButton(
                systemName: "pencil",
                tooltip: "Rename Profile",
                accessibilityLabel: "Rename \(profile.displayName)",
                size: .inline,
                surface: .bg1,
                theme: theme
            ) {
                navigation.renameDraft = profile.displayName
                navigation.renamingProfileID = profile.id
            }

            DotfilesIconButton(
                systemName: "folder",
                tooltip: "Reveal Config in Finder",
                accessibilityLabel: "Reveal \(profile.displayName) config in Finder",
                size: .inline,
                surface: .bg1,
                theme: theme
            ) {
                let confURL = manager.store.configFileURL(for: profile)
                NSWorkspace.shared.activateFileViewerSelecting([confURL])
            }

            DotfilesIconButton(
                systemName: "trash",
                tooltip: "Delete Profile",
                accessibilityLabel: "Delete \(profile.displayName)",
                isDestructive: true,
                size: .inline,
                surface: .bg1,
                theme: theme
            ) {
                navigation.pendingDeleteProfile = profile
            }
            .disabled(manager.state.isTransitioning)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func hasMetadataRows(_ profile: VPNProfile) -> Bool {
        !profile.summary.addresses.isEmpty
            || profile.summary.primaryEndpoint != nil
            || !profile.summary.dnsServers.isEmpty
            || !profile.summary.allAllowedIPs.isEmpty
            || profile.summary.mtu != nil
            || profile.sourcePath != nil
    }

    // MARK: - WireGuard Backend Pane

    @ViewBuilder
    private var backendPane: some View {
        DotfilesGroupedSection(
            "Seamless mode",
            theme: theme,
            contentHorizontalPadding: DotfilesDesignTokens.rowHorizontalPadding,
            contentVerticalPadding: 4
        ) {
            DotfilesSettingRow(
                manager.toolchain.seamlessHelperInstalled ? "Seamless Mode Active" : "Standard Admin Prompt Mode",
                subtitle: manager.toolchain.seamlessHelperInstalled
                    ? "Installed at \(SeamlessHelperInstaller.helperPath) with \(SeamlessHelperInstaller.sudoersPath) for zero-prompt toggling and live RX/TX telemetry."
                    : "Without the helper, macOS prompts for Touch ID or your password on every Connect/Disconnect and live transfer stats are unavailable.",
                systemImage: manager.toolchain.seamlessHelperInstalled ? "checkmark.seal.fill" : "lock.shield",
                theme: theme
            ) {
                if manager.toolchain.seamlessHelperInstalled {
                    Button {
                        Task { await manager.uninstallSeamlessHelper() }
                    } label: {
                        HStack(spacing: 6) {
                            if manager.isInstallingHelper {
                                ProgressView().controlSize(.small)
                            }
                            Text(manager.isInstallingHelper ? "Removing…" : "Uninstall Helper")
                        }
                    }
                    .buttonStyle(SuiteButtonStyle(.dangerSubtle, theme: theme))
                    .disabled(manager.isInstallingHelper)
                } else {
                    Button {
                        Task { await manager.installSeamlessHelper() }
                    } label: {
                        HStack(spacing: 6) {
                            if manager.isInstallingHelper {
                                ProgressView().controlSize(.small)
                            }
                            Text(manager.isInstallingHelper ? "Installing…" : "Install Helper")
                        }
                    }
                    .buttonStyle(SuiteButtonStyle(.primary, theme: theme))
                    .disabled(manager.isInstallingHelper || !manager.toolchain.isReady)
                }
            }
        }

        DotfilesGroupedSection(
            "WireGuard toolchain",
            theme: theme,
            contentHorizontalPadding: DotfilesDesignTokens.rowHorizontalPadding,
            contentVerticalPadding: 4
        ) {
            Button {
                manager.refreshToolchain()
            } label: {
                Label("Re-check", systemImage: "arrow.clockwise")
            }
            .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
            .accessibilityLabel("Re-check Toolchain")
        } content: {
            toolRow("wg-quick", path: manager.toolchain.wgQuickPath, showsTopDivider: false)
            toolRow("wg", path: manager.toolchain.wgPath, showsTopDivider: true)
            toolRow("wireguard-go", path: manager.toolchain.wireguardGoPath, showsTopDivider: true)
            toolRow("Homebrew bash", path: manager.toolchain.bashPath, showsTopDivider: true)
            toolRow("OpenSSL", path: manager.toolchain.opensslPath, showsTopDivider: true)
        }
    }

    private func toolRow(_ name: String, path: String?, showsTopDivider: Bool) -> some View {
        DotfilesSettingRow(
            name,
            showsTopDivider: showsTopDivider,
            theme: theme
        ) {
            HStack(spacing: 8) {
                Text(path ?? "Not found")
                    .font(DotfilesTypography.mono)
                    .foregroundStyle(path != nil ? theme.fgMutedColor : theme.statusForegroundColor(for: .orange))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Image(systemName: path != nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(
                        path != nil
                            ? theme.statusForegroundColor(for: .green)
                            : theme.statusForegroundColor(for: .orange)
                    )
                    .accessibilityLabel(path != nil ? "Installed" : "Missing")
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - General Pane

    @ViewBuilder
    private var generalPane: some View {
        let defaultName = manager.profiles.first(where: { $0.id == manager.config.defaultProfileID })?.displayName

        DotfilesGroupedSection(
            "Startup & behavior",
            theme: theme,
            contentHorizontalPadding: DotfilesDesignTokens.rowHorizontalPadding,
            contentVerticalPadding: 4
        ) {
            toggleRow(
                "Launch at Login",
                systemImage: "power",
                isOn: Binding(
                    get: { manager.config.launchAtLogin },
                    set: { onToggleLaunchAtLogin($0) }
                )
            )
            toggleRow(
                "Auto-connect default profile on launch",
                subtitle: defaultName.map { "Default profile · \($0)" },
                systemImage: "shield",
                showsTopDivider: true,
                isOn: Binding(
                    get: { manager.config.autoConnectOnLaunch },
                    set: { manager.updateSettings(autoConnectOnLaunch: $0) }
                )
            )
            toggleRow(
                "Disconnect active tunnel on quit",
                systemImage: "rectangle.portrait.and.arrow.right",
                showsTopDivider: true,
                isOn: Binding(
                    get: { manager.config.disconnectOnQuit },
                    set: { manager.updateSettings(disconnectOnQuit: $0) }
                )
            )
        }

        DotfilesGroupedSection(
            "Configuration",
            theme: theme,
            contentHorizontalPadding: DotfilesDesignTokens.rowHorizontalPadding,
            contentVerticalPadding: 4
        ) {
            DotfilesSettingRow(
                "Config File",
                systemImage: "doc.badge.gearshape",
                theme: theme
            ) {
                Text(VPNPaths.prettyPath(manager.store.configFileURL))
                    .font(DotfilesTypography.mono)
                    .foregroundStyle(theme.fgMutedColor)
                    .textSelection(.enabled)
                    .multilineTextAlignment(.trailing)
            }

            DotfilesSettingRow(
                "Profiles Folder",
                subtitle: VPNPaths.prettyPath(manager.store.profilesDirectory),
                systemImage: "folder",
                showsTopDivider: true,
                theme: theme
            ) {
                Button("Open Profiles Folder") {
                    try? manager.store.ensureDirectoriesExist()
                    NSWorkspace.shared.open(manager.store.profilesDirectory)
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
            }
        }
    }

    // MARK: - Shared Row Helpers

    private var cardDivider: some View {
        DotfilesDivider(theme: theme, subtle: true)
    }

    private func toggleRow(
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
            theme: theme
        ) {
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityLabel(title)
        }
    }

    private func keyValueRow(
        _ label: String,
        value: String,
        monospaced: Bool = false,
        mutedValue: Bool = false,
        selectable: Bool = false
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(DotfilesTypography.secondary)
                .foregroundStyle(theme.fgMutedColor)
                .frame(width: 96, alignment: .leading)

            Spacer(minLength: 8)

            Group {
                if selectable {
                    Text(value)
                        .textSelection(.enabled)
                } else {
                    Text(value)
                }
            }
            .font(monospaced ? DotfilesTypography.mono : DotfilesTypography.secondary)
            .monospacedDigit()
            .foregroundStyle(mutedValue ? theme.fgMutedColor : theme.fgOnSurfaceRaisedColor)
            .multilineTextAlignment(.trailing)
        }
    }
}
